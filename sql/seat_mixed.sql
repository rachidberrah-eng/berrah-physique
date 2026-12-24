-- ============================================================
-- Seats: the girls-only / boys-only table rule is removed (teacher's choice, Dec 2026).
-- Kept: the front tables (rows 1–3) fill first. Run ONCE in Supabase SQL Editor.
-- ============================================================
create or replace function public.bs_seat_allowed(p_date date, p_slot text, p_gender text, p_me text)
returns int[] language sql stable security definer set search_path = public as $$
  with occ as (
    select b.seat from public.seat_bookings b
     where b.session_date = p_date and b.slot = p_slot and b.code_key <> coalesce(p_me, '')),
  cand as (
    select n as seat, ((n - 1) % 20) / 4 + 1 as rw, (n > 20)::int as side, (n - 1) % 4 + 1 as place
      from generate_series(1, 40) n
     where not exists (select 1 from occ where occ.seat = n))
  select coalesce(array_agg(seat order by rw, side, place), '{}')
    from cand
   where rw <= 3 or not exists (select 1 from cand c2 where c2.rw <= 3)
$$;
