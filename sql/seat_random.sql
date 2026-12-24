-- Door: a student without a booking gets a RANDOM free seat (front rows first).
-- No two students can ever get the same seat: unique index on (date, slot, seat).
do $u$ begin
  if exists (select 1 from public.seat_bookings group by session_date, slot, seat having count(*) > 1) then
    raise exception 'duplicate seats already exist; fix them first';
  end if;
end $u$;
create unique index if not exists seat_bookings_one_per_seat on public.seat_bookings(session_date, slot, seat);

-- The session (slot) is chosen by the TIME of passing, not by the student's group:
-- a group-A student who comes to the 14:00 session (makeup) sits in the 14:00 seat map with group B.
create or replace function public.bs_slot_now() returns text
language sql stable as $$
  select case when (now() at time zone 'Africa/Algiers')::time < time '12:00' then '08:00'
              when (now() at time zone 'Africa/Algiers')::time < time '17:00' then '14:00'
              else '18:00' end $$;

create or replace function public.seat_door(p_code text)
returns json language plpgsql security definer set search_path = public as $$
declare s record; d date := public.bs_today_dz(); st smallint; sl text := public.bs_slot_now();
        bsl text; src text; g text; nm text; al int[];
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  nm := public.bs_first_name(s.full_name);
  select p.gender into g from public.seat_profiles p where p.code_key = s.code_key;
  perform pg_advisory_xact_lock(hashtext(d::text || sl));
  select b.seat, b.slot, b.source into st, bsl, src from public.seat_bookings b
   where b.session_date = d and b.code_key = s.code_key;
  if st is not null and bsl = sl then
    -- booked for this session: keep the booked seat
    update public.seat_bookings b set checked_in_at = coalesce(b.checked_in_at, now())
     where b.session_date = d and b.code_key = s.code_key;
  else
    -- no booking, or booked for another session today: free that seat and give a random free seat now
    delete from public.seat_bookings b where b.session_date = d and b.code_key = s.code_key;
    al := public.bs_seat_allowed(d, sl, g, s.code_key);
    st := case when cardinality(al) > 0 then al[1 + floor(random() * cardinality(al))::int] end;
    if st is null then return json_build_object('ok', false, 'error', 'full', 'name', nm); end if;
    insert into public.seat_bookings(session_date, slot, seat, code_key, full_name, grp, source, checked_in_at)
    values (d, sl, st, s.code_key, s.full_name, s.grp, 'door', now());
    src := 'door';
  end if;
  return json_build_object('ok', true, 'name', nm, 'grp', s.grp, 'slot', sl,
    'seat', st, 'table', ((st - 1) % 20) / 4 + 1, 'side', case when st <= 20 then 'right' else 'left' end,
    'place', (st - 1) % 4 + 1, 'booked', src = 'phone');
end $$;
