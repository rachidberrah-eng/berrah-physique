-- ============================================================
-- Seat booking at Berrah School, like choosing a seat on a plane.
-- The student opens berrah.app/seat on the phone, types the number on the school card,
-- and picks a session time and a seat. Groups A and B may come to either the 08:00 or the 14:00 session;
-- the special group has its own 18:00 session. At the door the entrance screen
-- shows the booked seat (seat_door); a student without a booking gets the first free seat.
-- Students and groups come from the oEcole registry already pushed by the bridge
-- (school_receipts_registry.student_code / student_name / group_name): no new personal data.
-- Room: 10 tables of 4 seats (5 on the right, 5 on the left) = seats 1..40
--   right tables 1..5 = seats 1..20, left tables 1..5 = seats 21..40 (table 1 = front).
-- Run ONCE in Supabase SQL Editor (project exouvznkkgptvgqanawf).
-- ============================================================

-- digits only, without leading zeros: "0508329938146" == "508329938146"
create or replace function public.bs_code_key(p text) returns text
language sql immutable as $$
  select nullif(ltrim(regexp_replace(coalesce(p,''), '[^0-9]', '', 'g'), '0'), '')
$$;

-- oEcole group name -> seat group: '3AS-A', '3AS-B', '3AS-E' (special), '2AS-A' ...
create or replace function public.bs_seat_group(p text) returns text
language sql immutable as $$
  with g as (select regexp_replace(trim(coalesce(p,'')), '\s+R[0-9]+$', '') as s)
  select case
    when s ~ 'الثالثة' then '3AS-' when s ~ 'الثانية' then '2AS-' when s ~ 'الأولى|الاولى' then '1AS-' else '' end
    || case when s ~ 'خاص' then 'E'
            else coalesce(substring(s from '([A-Z])\s*(خاص)?$'), substring(s from 'physique\s+([A-Z])'), '?') end
  from g
$$;

-- one student per card number, from the latest receipt
create or replace function public.bs_seat_student(p_code text)
returns table(code_key text, full_name text, grp text)
language sql stable security definer set search_path = public as $$
  select public.bs_code_key(r.student_code), r.student_name, public.bs_seat_group(r.group_name)
    from public.school_receipts_registry r
   where r.deleted_at is null
     and public.bs_code_key(r.student_code) = public.bs_code_key(p_code)
     and public.bs_code_key(p_code) is not null
     and length(public.bs_code_key(p_code)) >= 6
   order by r.paid_on desc nulls last, r.pushed_at desc
   limit 1
$$;
revoke all on function public.bs_seat_student(text) from public, anon, authenticated;

create table if not exists public.seat_bookings (
  session_date date     not null,
  slot         text     not null,                 -- '08:00' | '14:00' | '18:00' | other group key
  seat         smallint not null check (seat between 1 and 40),
  code_key     text     not null,
  full_name    text,
  grp          text,
  source       text     not null default 'phone',   -- 'phone' | 'door'
  created_at   timestamptz not null default now(),
  primary key (session_date, slot, seat),
  unique (session_date, code_key)                  -- one session per student per day
);
alter table public.seat_bookings enable row level security;
drop policy if exists seat_teacher_read on public.seat_bookings;
create policy seat_teacher_read on public.seat_bookings for select to authenticated using (public.bs_is_teacher());
-- no write policy: only the functions below write

-- sessions a group may attend; the first one is its own
create or replace function public.bs_seat_slots(p_grp text) returns text[]
language sql immutable as $$
  select case p_grp when '3AS-A' then array['08:00','14:00']
                    when '3AS-B' then array['14:00','08:00']
                    when '3AS-E' then array['18:00']
                    else array[p_grp] end
$$;

-- today in Algeria
create or replace function public.bs_today_dz() returns date
language sql stable as $$ select (now() at time zone 'Africa/Algiers')::date $$;

-- session days open for booking: Friday and Saturday, from today, within 7 days
create or replace function public.bs_seat_dates() returns date[]
language sql stable as $$
  select coalesce(array_agg(d order by d), '{}')
    from generate_series(public.bs_today_dz(), public.bs_today_dz() + 6, interval '1 day') g(t),
         lateral (select g.t::date as d) x
   where extract(isodow from d) in (5, 6)
$$;

create or replace function public.bs_first_name(p text) returns text
language sql immutable as $$
  -- oEcole writes "LAST First"; keep the last word as the first name
  select coalesce(nullif(regexp_replace(trim(coalesce(p,'')), '^.*\s', ''), ''), trim(coalesce(p,'')))
$$;

-- Map of one session for the student (no names of others: only which seats are taken)
create or replace function public.seat_get(p_code text, p_date date default null, p_slot text default null)
returns json language plpgsql stable security definer set search_path = public as $$
declare s record; d date; sl text; slots text[]; dates date[] := public.bs_seat_dates();
        mine smallint; mine_slot text; taken int[];
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  slots := public.bs_seat_slots(s.grp);
  d := coalesce(p_date, dates[1]);
  if d is null or not (d = any(dates)) then
    return json_build_object('ok', false, 'error', 'closed', 'dates', dates, 'name', public.bs_first_name(s.full_name));
  end if;
  select b.seat, b.slot into mine, mine_slot from public.seat_bookings b where b.session_date = d and b.code_key = s.code_key;
  sl := coalesce(case when p_slot = any(slots) then p_slot end, mine_slot, slots[1]);
  select coalesce(array_agg(b.seat order by b.seat), '{}') into taken
    from public.seat_bookings b where b.session_date = d and b.slot = sl and b.code_key <> s.code_key;
  return json_build_object('ok', true, 'name', public.bs_first_name(s.full_name), 'grp', s.grp,
    'date', d, 'dates', dates, 'slot', sl, 'slots', slots,
    'mine', case when mine_slot = sl then mine end, 'mine_seat', mine, 'mine_slot', mine_slot, 'taken', taken);
end $$;

-- Book (or move) the seat. One session and one seat per student per day.
create or replace function public.seat_book(p_code text, p_date date, p_slot text, p_seat int)
returns json language plpgsql security definer set search_path = public as $$
declare s record;
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  if p_seat is null or p_seat < 1 or p_seat > 40 then return json_build_object('ok', false, 'error', 'bad_seat'); end if;
  if p_date is null or not (p_date = any(public.bs_seat_dates())) then return json_build_object('ok', false, 'error', 'closed'); end if;
  if p_slot is null or not (p_slot = any(public.bs_seat_slots(s.grp))) then return json_build_object('ok', false, 'error', 'bad_slot'); end if;
  perform pg_advisory_xact_lock(hashtext(p_date::text || p_slot));
  if exists(select 1 from public.seat_bookings b where b.session_date = p_date and b.slot = p_slot
             and b.seat = p_seat and b.code_key <> s.code_key) then
    return json_build_object('ok', false, 'error', 'taken');
  end if;
  delete from public.seat_bookings b where b.session_date = p_date and b.code_key = s.code_key;
  insert into public.seat_bookings(session_date, slot, seat, code_key, full_name, grp, source)
  values (p_date, p_slot, p_seat, s.code_key, s.full_name, s.grp, 'phone');
  return json_build_object('ok', true, 'seat', p_seat, 'slot', p_slot);
end $$;

-- Free my seat for that day
create or replace function public.seat_cancel(p_code text, p_date date)
returns json language plpgsql security definer set search_path = public as $$
declare s record;
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  delete from public.seat_bookings b where b.session_date = p_date and b.code_key = s.code_key;
  return json_build_object('ok', true);
end $$;

-- Entrance screen: the card is scanned -> today's seat; without a booking, the first free seat from the front
-- of the group's own session (front tables first, alternating right/left: right 1, left 1, right 2, left 2 ...)
create or replace function public.seat_door(p_code text)
returns json language plpgsql security definer set search_path = public as $$
declare s record; d date := public.bs_today_dz(); st smallint; sl text; src text := 'phone';
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  select b.seat, b.slot, b.source into st, sl, src from public.seat_bookings b
   where b.session_date = d and b.code_key = s.code_key;
  if st is null then
    sl := (public.bs_seat_slots(s.grp))[1];
    perform pg_advisory_xact_lock(hashtext(d::text || sl));
    select x.seat into st
      from (select t, side, p, (case when side = 0 then 0 else 20 end + (t - 1) * 4 + p)::smallint as seat
              from generate_series(1,5) t, generate_series(0,1) side, generate_series(1,4) p) x
     where not exists(select 1 from public.seat_bookings b where b.session_date = d and b.slot = sl and b.seat = x.seat)
     order by x.t, x.side, x.p limit 1;
    if st is null then return json_build_object('ok', false, 'error', 'full', 'name', public.bs_first_name(s.full_name)); end if;
    insert into public.seat_bookings(session_date, slot, seat, code_key, full_name, grp, source)
    values (d, sl, st, s.code_key, s.full_name, s.grp, 'door');
    src := 'door';
  end if;
  return json_build_object('ok', true, 'name', public.bs_first_name(s.full_name), 'grp', s.grp, 'slot', sl,
    'seat', st, 'table', ((st - 1) % 20) / 4 + 1, 'side', case when st <= 20 then 'right' else 'left' end,
    'place', (st - 1) % 4 + 1, 'booked', src = 'phone');
end $$;

-- Teacher: who sits where in one session
create or replace function public.seat_board(p_date date, p_slot text)
returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not public.bs_is_teacher() then return json_build_object('ok', false, 'error', 'forbidden'); end if;
  return json_build_object('ok', true, 'seats', coalesce((select json_agg(json_build_object('seat', b.seat, 'name', b.full_name, 'grp', b.grp, 'source', b.source) order by b.seat)
    from public.seat_bookings b where b.session_date = p_date and b.slot = p_slot), '[]'::json));
end $$;

revoke all on function public.seat_get(text, date, text), public.seat_book(text, date, text, int), public.seat_cancel(text, date),
                       public.seat_door(text), public.seat_board(date, text) from public;
grant execute on function public.seat_get(text, date, text), public.seat_book(text, date, text, int), public.seat_cancel(text, date),
                          public.seat_door(text) to anon, authenticated;
grant execute on function public.seat_board(date, text) to authenticated;
