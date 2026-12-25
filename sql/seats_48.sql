-- Room: 12 tables of 4 seats (6 on the right, 6 on the left) = seats 1..48 (Dec 2026).
-- Numbering row by row from the front: row 1 = right table 1..4 then left table 5..8, row 2 = 9..16, ...
-- seat n: row = (n-1)/8 + 1, side = right when (n-1)%8 < 4, place = (n-1)%4 + 1 (place 1 at the right end).
do $c$ declare r record; begin
  for r in select conname from pg_constraint where conrelid = 'public.seat_bookings'::regclass and contype = 'c'
            and pg_get_constraintdef(oid) ilike '%seat%' loop
    execute format('alter table public.seat_bookings drop constraint %I', r.conname);
  end loop;
end $c$;
-- bookings already made (today and later) keep the same physical chair, renumbered
update public.seat_bookings set seat = 1000 + case when seat <= 20 then ((seat - 1) / 4) * 8 + (seat - 1) % 4 + 1
                                               else ((seat - 21) / 4) * 8 + 4 + (seat - 21) % 4 + 1 end
 where session_date >= public.bs_today_dz() and seat between 1 and 40;
update public.seat_bookings set seat = seat - 1000 where seat > 1000;
alter table public.seat_bookings add constraint seat_bookings_seat_check
  check (seat between 1 and 48);

create or replace function public.bs_seat_allowed(p_date date, p_slot text, p_gender text, p_me text)
returns int[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(n order by n), '{}') from generate_series(1, 48) n
   where not exists (select 1 from public.seat_bookings b
                      where b.session_date = p_date and b.slot = p_slot and b.seat = n
                        and b.code_key <> coalesce(p_me, ''))
$$;

create or replace function public.seat_book(p_code text, p_date date, p_slot text, p_seat int)
returns json language plpgsql security definer set search_path = public as $$
declare s record; g text; old_slot text;
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  select p.gender into g from public.seat_profiles p where p.code_key = s.code_key;
  if p_seat is null or p_seat < 1 or p_seat > 48 then return json_build_object('ok', false, 'error', 'bad_seat'); end if;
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
    'seat', st, 'table', (st - 1) / 8 + 1, 'side', case when (st - 1) % 8 < 4 then 'right' else 'left' end,
    'place', (st - 1) % 4 + 1, 'booked', src = 'phone');
end $$;
