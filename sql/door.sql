-- ============================================================
-- Entrance welcome screen (شاشة الباب)
-- The door PC «Opi» (barcode reader + oPi software) sends each new pass (card code) here with a bridge token.
-- For each pass we compute: name, seat (booking or automatic), debt (school_arrears), "session N of 8" (school_rounds calendar).
-- The screen page (teacher login) reads the latest passes.
-- Read-only towards oEcole3 / oPi: nothing is ever written back to them.
-- Run ONCE in Supabase SQL Editor.
-- ============================================================

-- round and session number of a day, from the existing rounds calendar (public.school_rounds: group_name, round_no, starts_on, ends_on)
-- sessions are on Friday and Saturday; the session number counts them from starts_on; null when the day is not a session day of the round
create or replace function public.bs_round_session(p_day date default null, p_grp text default null)
returns table(round_no int, session_no int) language plpgsql stable security definer set search_path = public as $$
declare d date := coalesce(p_day, public.bs_today_dz()); r record; n int := 0; x date; letter text := upper(right(coalesce(p_grp, 'A'), 1));
begin
  select sr.round_no, sr.starts_on, sr.ends_on into r from public.school_rounds sr
   where sr.starts_on <= d and sr.group_name ilike '%physique ' || letter order by sr.starts_on desc limit 1;
  if r.round_no is null then
    select sr.round_no, sr.starts_on, sr.ends_on into r from public.school_rounds sr where sr.starts_on <= d order by sr.starts_on desc limit 1;
  end if;
  if r.round_no is null then return; end if;
  x := r.starts_on;
  while x <= d loop if extract(isodow from x) in (5, 6) then n := n + 1; end if; x := x + 1; end loop;
  round_no := r.round_no;
  session_no := case when extract(isodow from d) in (5, 6) and n between 1 and 8 and (r.ends_on is null or d <= r.ends_on) then n end;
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

-- the door PC sends one pass. The debt shown comes only from oEcole's late-payment list (school_arrears);
-- oPi's own HasToPay flag (p_pay) is kept for information only (it can be true for a student who owes nothing).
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
  -- the very same pass sent twice (same card, same second): keep one; a new pass of the same card is shown again
  if exists (select 1 from public.door_events where code_key = k and scanned_at between at - interval '1 second' and at + interval '1 second') then
    return json_build_object('ok', true, 'dup', true);
  end if;
  select * into s from public.bs_seat_student(p_code);
  select sum(a.amount) into debt from public.school_arrears a where public.bs_code_key(a.code) = k;
  select * into rs from public.bs_round_session((at at time zone 'Africa/Algiers')::date, s.grp);
  if s.code_key is not null and not stale then seat := public.seat_door(p_code); end if;
  info := jsonb_build_object(
    'known', s.code_key is not null, 'name', s.full_name, 'first', public.bs_first_name(s.full_name), 'grp', s.grp,
    'seat', seat, 'debt', coalesce(debt, 0), 'has_to_pay', coalesce(debt, 0) > 0, 'opi_pay', coalesce(p_pay, false),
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

revoke all on function public.bs_round_session(date, text) from public, anon;
revoke all on function public.door_push(text, text, timestamptz, boolean), public.door_latest(bigint) from public;
revoke execute on function public.door_latest(bigint) from anon;
grant execute on function public.door_push(text, text, timestamptz, boolean) to anon, authenticated;
grant execute on function public.door_latest(bigint), public.bs_round_session(date, text) to authenticated;
