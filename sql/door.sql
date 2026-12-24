-- ============================================================
-- Entrance welcome screen (شاشة الباب)
-- The door PC «Opi» (barcode reader + oPi software) sends each new pass (card code) here with a bridge token.
-- For each pass we compute: name, seat (booking or automatic), debt (school_arrears), "session N of 8" (round calendar).
-- The screen page (teacher login) reads the latest passes.
-- Read-only towards oEcole3 / oPi: nothing is ever written back to them.
-- Run ONCE in Supabase SQL Editor.
-- ============================================================

-- rounds calendar: sessions are on Friday and Saturday; 8 sessions per round; off days (holidays) are skipped
create table if not exists public.school_rounds (
  round_no   int primary key,
  start_date date not null,
  off_dates  date[] not null default '{}'
);
alter table public.school_rounds enable row level security;
drop policy if exists sr_teacher on public.school_rounds;
create policy sr_teacher on public.school_rounds for all to authenticated using (public.bs_is_teacher()) with check (public.bs_is_teacher());
insert into public.school_rounds(round_no, start_date) values (6, date '2026-12-26') on conflict do nothing;

-- round and session number of a day (session is null when the day is not a session day of the round)
create or replace function public.bs_round_session(p_day date default null)
returns table(round_no int, session_no int) language plpgsql stable security definer set search_path = public as $$
declare d date := coalesce(p_day, public.bs_today_dz()); r public.school_rounds; n int := 0; x date;
begin
  select * into r from public.school_rounds where start_date <= d order by start_date desc limit 1;
  if r.round_no is null then return; end if;
  x := r.start_date;
  while x <= d loop
    if extract(isodow from x) in (5, 6) and not (x = any(r.off_dates)) then n := n + 1; end if;
    x := x + 1;
  end loop;
  -- after 8 sessions the next round starts by itself (a new row in school_rounds overrides it)
  if extract(isodow from d) in (5, 6) and not (d = any(r.off_dates)) and n >= 1 then
    round_no := r.round_no + (n - 1) / 8; session_no := (n - 1) % 8 + 1;
  else
    round_no := r.round_no + greatest(n - 1, 0) / 8; session_no := null;
  end if;
  return next;
end $$;

-- passes received from the door PC
create table if not exists public.door_events (
  id         bigserial primary key,
  code_key   text not null,
  scanned_at timestamptz not null,
  info       jsonb not null,
  created_at timestamptz not null default now()
);
create index if not exists door_events_created on public.door_events(created_at);
alter table public.door_events enable row level security;

-- the door PC sends one pass (p_pay = oPi's own HasToPay, used when the arrears list has no amount)
create or replace function public.door_push(p_token text, p_code text, p_at timestamptz default null, p_pay boolean default null)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare s record; seat json; debt numeric; rs record; info jsonb; k text; at timestamptz := least(coalesce(p_at, now()), now()); stale boolean;
begin
  if not exists (select 1 from public.school_bridge_tokens where token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex')) then
    return json_build_object('ok', false, 'error', 'bad_token');
  end if;
  k := public.bs_code_key(p_code);
  if k is null then return json_build_object('ok', false, 'error', 'bad_code'); end if;
  -- a pass older than 3 minutes (sent late after an internet cut) is kept for the record but not shown and gets no seat
  stale := at < now() - interval '3 minutes';
  -- the same card passed again within a minute: keep the first pass
  if exists (select 1 from public.door_events where code_key = k and scanned_at > at - interval '60 seconds' and scanned_at < at + interval '60 seconds') then
    return json_build_object('ok', true, 'dup', true);
  end if;
  select * into s from public.bs_seat_student(p_code);
  select sum(a.amount) into debt from public.school_arrears a where public.bs_code_key(a.code) = k;
  select * into rs from public.bs_round_session((at at time zone 'Africa/Algiers')::date);
  if s.code_key is not null and not stale then seat := public.seat_door(p_code); end if;
  info := jsonb_build_object(
    'known', s.code_key is not null, 'name', s.full_name, 'first', public.bs_first_name(s.full_name), 'grp', s.grp,
    'seat', seat, 'debt', coalesce(debt, 0), 'has_to_pay', coalesce(p_pay, false) or coalesce(debt, 0) > 0,
    'round', rs.round_no, 'session', rs.session_no, 'stale', stale);
  insert into public.door_events(code_key, scanned_at, info) values (k, at, info);
  delete from public.door_events where created_at < now() - interval '30 days';
  return json_build_object('ok', true, 'stale', stale);
end $$;

-- the screen (teacher session) reads passes newer than p_after
create or replace function public.door_latest(p_after bigint default 0)
returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not public.bs_is_teacher() then return json_build_object('ok', false, 'error', 'forbidden'); end if;
  return json_build_object('ok', true, 'today', (select row_to_json(x) from public.bs_round_session(public.bs_today_dz()) x),
    'items', coalesce((select json_agg(json_build_object('id', id, 'at', scanned_at, 'info', info,
        'img', (select p.img from public.seat_photos p where p.code_key = e.code_key and p.status = 'approved')) order by id)
      from (select * from public.door_events where id > coalesce(p_after, 0) and scanned_at > now() - interval '3 minutes' order by id desc limit 20) e), '[]'::json));
end $$;

revoke all on function public.bs_round_session(date) from public, anon;
revoke all on function public.door_push(text, text, timestamptz, boolean), public.door_latest(bigint) from public;
grant execute on function public.door_push(text, text, timestamptz, boolean) to anon, authenticated;
grant execute on function public.door_latest(bigint), public.bs_round_session(date) to authenticated;
