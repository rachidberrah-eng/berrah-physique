-- Door: a student without a booking gets a RANDOM free seat (front rows first).
-- No two students can ever get the same seat: unique index on (date, slot, seat).
do $u$ begin
  if exists (select 1 from public.seat_bookings group by session_date, slot, seat having count(*) > 1) then
    raise exception 'duplicate seats already exist; fix them first';
  end if;
end $u$;
create unique index if not exists seat_bookings_one_per_seat on public.seat_bookings(session_date, slot, seat);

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
    -- random free seat (front rows first, as bs_seat_allowed already filters)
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
