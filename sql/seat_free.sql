-- Seats: ALL seating conditions removed (Dec 2026).
-- Any free seat can be booked (no front-rows-first, no boy/girl step, no 30-minute cut-off).
-- Still true: one seat per student per day, a seat never goes to two students in one session.
create or replace function public.bs_seat_allowed(p_date date, p_slot text, p_gender text, p_me text)
returns int[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(n order by n), '{}') from generate_series(1, 40) n
   where not exists (select 1 from public.seat_bookings b
                      where b.session_date = p_date and b.slot = p_slot and b.seat = n
                        and b.code_key <> coalesce(p_me, ''))
$$;
-- booking stays open until the session is over (2 hours after it starts)
create or replace function public.bs_slot_closed(p_date date, p_slot text) returns boolean
language sql stable as $$
  select coalesce(now() > public.bs_slot_start(p_date, p_slot) + interval '2 hours', false)
$$;

create or replace function public.seat_book(p_code text, p_date date, p_slot text, p_seat int)
returns json language plpgsql security definer set search_path = public as $$
declare s record; g text; old_slot text;
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  select p.gender into g from public.seat_profiles p where p.code_key = s.code_key;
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
