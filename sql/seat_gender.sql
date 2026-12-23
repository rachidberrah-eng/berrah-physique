-- ============================================================
-- Seat booking: boys / girls. The student says once (first visit) whether he is a boy or a girl;
-- the seat map then shows girls' seats in pink and boys' seats in blue.
-- Run ONCE in Supabase SQL Editor after sql/seat_booking.sql.
-- ============================================================
create table if not exists public.seat_profiles (
  code_key text primary key,
  gender   text not null check (gender in ('m','f')),
  set_at   timestamptz not null default now()
);
alter table public.seat_profiles enable row level security;
drop policy if exists seat_profiles_teacher on public.seat_profiles;
create policy seat_profiles_teacher on public.seat_profiles for all to authenticated
  using (public.bs_is_teacher()) with check (public.bs_is_teacher());

-- set once by the student (a later change is made by the teacher in the table)
create or replace function public.seat_set_gender(p_code text, p_gender text)
returns json language plpgsql security definer set search_path = public as $$
declare s record;
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  if p_gender not in ('m','f') then return json_build_object('ok', false, 'error', 'bad_gender'); end if;
  insert into public.seat_profiles(code_key, gender) values (s.code_key, p_gender) on conflict (code_key) do nothing;
  return json_build_object('ok', true, 'gender', (select gender from public.seat_profiles where code_key = s.code_key));
end $$;
revoke all on function public.seat_set_gender(text, text) from public;
grant execute on function public.seat_set_gender(text, text) to anon, authenticated;

-- seat_get + gender of the student + girls' seats among the taken ones
create or replace function public.seat_get(p_code text, p_date date default null, p_slot text default null)
returns json language plpgsql stable security definer set search_path = public as $$
declare s record; d date; sl text; slots text[]; dates date[] := public.bs_seat_dates();
        mine smallint; mine_slot text; taken int[]; taken_f int[]; g text;
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  select p.gender into g from public.seat_profiles p where p.code_key = s.code_key;
  slots := public.bs_seat_slots(s.grp);
  d := coalesce(p_date, dates[1]);
  if d is null or not (d = any(dates)) then
    return json_build_object('ok', false, 'error', 'closed', 'dates', dates, 'name', public.bs_first_name(s.full_name), 'gender', g);
  end if;
  select b.seat, b.slot into mine, mine_slot from public.seat_bookings b where b.session_date = d and b.code_key = s.code_key;
  sl := coalesce(case when p_slot = any(slots) then p_slot end, mine_slot, slots[1]);
  select coalesce(array_agg(b.seat order by b.seat), '{}'),
         coalesce(array_agg(b.seat order by b.seat) filter (where p.gender = 'f'), '{}')
    into taken, taken_f
    from public.seat_bookings b left join public.seat_profiles p on p.code_key = b.code_key
   where b.session_date = d and b.slot = sl and b.code_key <> s.code_key;
  return json_build_object('ok', true, 'name', public.bs_first_name(s.full_name), 'grp', s.grp, 'gender', g,
    'date', d, 'dates', dates, 'slot', sl, 'slots', slots,
    'mine', case when mine_slot = sl then mine end, 'mine_seat', mine, 'mine_slot', mine_slot,
    'taken', taken, 'taken_f', taken_f);
end $$;

-- first name: keep compound first names whole (نور الدين، عبد الرحمان، سيف الإسلام ...)
create or replace function public.bs_first_name(p text) returns text
language sql immutable as $$
  select coalesce(
    substring(regexp_replace(trim(coalesce(p,'')), '\s+', ' ', 'g')
              from '((?:عبد|ابو|أبو) \S+|\S+ (?:الدين|الله|الإسلام|الاسلام|الحق|الرحمان|الرحمن)|\S+)$'),
    trim(coalesce(p,'')))
$$;
