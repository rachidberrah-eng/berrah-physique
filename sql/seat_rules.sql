-- ============================================================
-- Seat booking rules (Berrah School), on top of seat_booking.sql + seat_gender.sql
--  1. No mixing at a table: the first student who sits at a table makes it a girls' or a boys' table.
--  2. Front tables first: tables 4 and 5 open only when no seat the student may take is left in tables 1-3.
--  3. Booking closes 30 minutes before the session (sessions with a known time: 08:00, 14:00, 18:00).
-- Run ONCE in Supabase SQL Editor.
-- ============================================================

alter table public.seat_bookings add column if not exists checked_in_at timestamptz;

-- start of a session ('08:00' on that day, Algeria time); null when the session has no fixed time
create or replace function public.bs_slot_start(p_date date, p_slot text) returns timestamptz
language sql immutable as $$
  select case when p_slot ~ '^\d\d:\d\d$' then ((p_date + p_slot::time) at time zone 'Africa/Algiers') end
$$;

-- booking closes 30 minutes before the start
create or replace function public.bs_slot_closed(p_date date, p_slot text) returns boolean
language sql stable as $$
  select coalesce(now() > public.bs_slot_start(p_date, p_slot) - interval '30 minutes', false)
$$;

-- seats this student may take now, front first (row 1..5, right before left, place 1..4)
create or replace function public.bs_seat_allowed(p_date date, p_slot text, p_gender text, p_me text)
returns int[] language sql stable security definer set search_path = public as $$
  with occ as (
    select b.seat, p.gender
      from public.seat_bookings b left join public.seat_profiles p on p.code_key = b.code_key
     where b.session_date = p_date and b.slot = p_slot and b.code_key <> coalesce(p_me, '')),
  tg as (select (seat - 1) / 4 as tbl, bool_or(gender = 'f') as hf, bool_or(gender = 'm') as hm from occ group by 1),
  cand as (
    select n as seat, ((n - 1) % 20) / 4 + 1 as rw, (n > 20)::int as side, (n - 1) % 4 + 1 as place
      from generate_series(1, 40) n
     where not exists (select 1 from occ where occ.seat = n)
       and not exists (select 1 from tg where tg.tbl = (n - 1) / 4
                        and ((p_gender = 'f' and tg.hm) or (p_gender = 'm' and tg.hf))))
  select coalesce(array_agg(seat order by rw, side, place), '{}')
    from cand
   where rw <= 3 or not exists (select 1 from cand c2 where c2.rw <= 3)
$$;

-- Map of one session for the student
create or replace function public.seat_get(p_code text, p_date date default null, p_slot text default null)
returns json language plpgsql stable security definer set search_path = public as $$
declare s record; d date; sl text; slots text[]; dates date[] := public.bs_seat_dates();
        mine smallint; mine_slot text; taken int[]; taken_f int[]; g text; allowed int[];
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  select p.gender into g from public.seat_profiles p where p.code_key = s.code_key;
  slots := public.bs_seat_slots(s.grp);
  d := coalesce(p_date, dates[1]);
  if d is null or not (d = any(dates)) then
    return json_build_object('ok', false, 'error', 'closed', 'dates', dates, 'name', public.bs_first_name(s.full_name), 'gender', g);
  end if;
  select b.seat, b.slot into mine, mine_slot from public.seat_bookings b
   where b.session_date = d and b.code_key = s.code_key;
  sl := coalesce(case when p_slot = any(slots) then p_slot end, mine_slot, slots[1]);
  select coalesce(array_agg(b.seat order by b.seat), '{}'),
         coalesce(array_agg(b.seat order by b.seat) filter (where p.gender = 'f'), '{}')
    into taken, taken_f
    from public.seat_bookings b left join public.seat_profiles p on p.code_key = b.code_key
   where b.session_date = d and b.slot = sl and b.code_key <> s.code_key
    ;
  allowed := public.bs_seat_allowed(d, sl, g, s.code_key);
  return json_build_object('ok', true, 'name', public.bs_first_name(s.full_name), 'grp', s.grp, 'gender', g,
    'date', d, 'dates', dates, 'slot', sl, 'slots', slots,
    'mine', case when mine_slot = sl then mine end, 'mine_seat', mine, 'mine_slot', mine_slot,
    'taken', taken, 'taken_f', taken_f, 'allowed', allowed,
    'closed', public.bs_slot_closed(d, sl));
end $$;

-- Book (or move) the seat, with all the rules
create or replace function public.seat_book(p_code text, p_date date, p_slot text, p_seat int)
returns json language plpgsql security definer set search_path = public as $$
declare s record; g text; old_slot text;
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  select p.gender into g from public.seat_profiles p where p.code_key = s.code_key;
  if g is null then return json_build_object('ok', false, 'error', 'no_gender'); end if;
  if p_seat is null or p_seat < 1 or p_seat > 40 then return json_build_object('ok', false, 'error', 'bad_seat'); end if;
  if p_date is null or not (p_date = any(public.bs_seat_dates())) then return json_build_object('ok', false, 'error', 'closed'); end if;
  if p_slot is null or not (p_slot = any(public.bs_seat_slots(s.grp))) then return json_build_object('ok', false, 'error', 'bad_slot'); end if;
  if public.bs_slot_closed(p_date, p_slot) then return json_build_object('ok', false, 'error', 'closed'); end if;
  select b.slot into old_slot from public.seat_bookings b where b.session_date = p_date and b.code_key = s.code_key;
  if old_slot is not null and old_slot <> p_slot and public.bs_slot_closed(p_date, old_slot) then
    return json_build_object('ok', false, 'error', 'closed');
  end if;
  perform pg_advisory_xact_lock(hashtext(p_date::text || p_slot));
  if exists(select 1 from public.seat_bookings b where b.session_date = p_date and b.slot = p_slot
             and b.seat = p_seat and b.code_key <> s.code_key) then
    return json_build_object('ok', false, 'error', 'taken');
  end if;
  if not (p_seat = any(public.bs_seat_allowed(p_date, p_slot, g, s.code_key))) then
    return json_build_object('ok', false, 'error', 'not_allowed');
  end if;
  delete from public.seat_bookings b where b.session_date = p_date and b.code_key = s.code_key;
  insert into public.seat_bookings(session_date, slot, seat, code_key, full_name, grp, source)
  values (p_date, p_slot, p_seat, s.code_key, s.full_name, s.grp, 'phone');
  return json_build_object('ok', true, 'seat', p_seat, 'slot', p_slot);
end $$;

-- Free my seat (not after the booking closes)
create or replace function public.seat_cancel(p_code text, p_date date)
returns json language plpgsql security definer set search_path = public as $$
declare s record; sl text;
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  select b.slot into sl from public.seat_bookings b where b.session_date = p_date and b.code_key = s.code_key;
  if sl is not null and public.bs_slot_closed(p_date, sl) then return json_build_object('ok', false, 'error', 'closed'); end if;
  delete from public.seat_bookings b where b.session_date = p_date and b.code_key = s.code_key;
  return json_build_object('ok', true);
end $$;

-- Entrance screen: scan -> check-in. No booking -> first seat allowed, front first.
create or replace function public.seat_door(p_code text)
returns json language plpgsql security definer set search_path = public as $$
declare s record; d date := public.bs_today_dz(); st smallint; sl text; src text; chk timestamptz; g text; nm text; al int[];
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  nm := public.bs_first_name(s.full_name);
  select p.gender into g from public.seat_profiles p where p.code_key = s.code_key;
  select b.seat, b.slot, b.source, b.checked_in_at into st, sl, src, chk from public.seat_bookings b
   where b.session_date = d and b.code_key = s.code_key;
  sl := coalesce(sl, (public.bs_seat_slots(s.grp))[1]);
  if st is not null then
    update public.seat_bookings b set checked_in_at = coalesce(b.checked_in_at, now())
     where b.session_date = d and b.code_key = s.code_key;
  else
    perform pg_advisory_xact_lock(hashtext(d::text || sl));
    al := public.bs_seat_allowed(d, sl, g, s.code_key);
    st := al[1];
    if st is null then return json_build_object('ok', false, 'error', 'full', 'name', nm); end if;
    insert into public.seat_bookings(session_date, slot, seat, code_key, full_name, grp, source, checked_in_at)
    values (d, sl, st, s.code_key, s.full_name, s.grp, 'door', now());
    src := 'door';
  end if;
  return json_build_object('ok', true, 'name', nm, 'grp', s.grp, 'slot', sl,
    'seat', st, 'table', ((st - 1) % 20) / 4 + 1, 'side', case when st <= 20 then 'right' else 'left' end,
    'place', (st - 1) % 4 + 1, 'booked', src = 'phone');
end $$;

revoke all on function public.seat_get(text, date, text), public.seat_book(text, date, text, int), public.seat_cancel(text, date),
                       public.seat_door(text) from public;
grant execute on function public.seat_get(text, date, text), public.seat_book(text, date, text, int), public.seat_cancel(text, date),
                          public.seat_door(text) to anon, authenticated;
