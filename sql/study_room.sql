-- «قاعة المراجعة المباشرة»: study minutes log + weekly leaderboard (subscribers only).
begin;
create table if not exists public.study_minutes (
  id bigserial primary key,
  auth_uid uuid not null,
  subject text not null,
  minutes int not null check (minutes between 1 and 60),
  day date not null default (now() at time zone 'Africa/Algiers')::date,
  created_at timestamptz not null default now()
);
create index if not exists study_minutes_day on public.study_minutes(day);
create index if not exists study_minutes_uid on public.study_minutes(auth_uid, day);
alter table public.study_minutes enable row level security;
revoke all on public.study_minutes from anon, authenticated;

-- who am I (name for the room) + access check
create or replace function public.study_me()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare u record; today int; week int;
begin
  if auth.uid() is null then return jsonb_build_object('ok', false, 'error', 'login'); end if;
  if not public.lesson_has_sub() then return jsonb_build_object('ok', false, 'error', 'no_sub'); end if;
  select name, lastname, level, coalesce(is_teacher,false) as is_teacher into u from public.users where auth_user_id = auth.uid() limit 1;
  select coalesce(sum(minutes),0) into today from public.study_minutes where auth_uid = auth.uid() and day = (now() at time zone 'Africa/Algiers')::date;
  select coalesce(sum(minutes),0) into week from public.study_minutes where auth_uid = auth.uid() and day >= date_trunc('week', (now() at time zone 'Africa/Algiers'))::date;
  return jsonb_build_object('ok', true, 'name', trim(coalesce(u.name,'') || ' ' || left(coalesce(u.lastname,''),1) || case when coalesce(u.lastname,'')<>'' then '.' else '' end),
    'level', u.level, 'teacher', coalesce(u.is_teacher,false), 'today', today, 'week', week);
end $$;

-- log up to 60 minutes per call, at most 16 hours a day
create or replace function public.study_log(p_subject text, p_minutes int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare today int;
begin
  if auth.uid() is null or not public.lesson_has_sub() then return jsonb_build_object('ok', false); end if;
  if p_minutes is null or p_minutes < 1 then return jsonb_build_object('ok', false); end if;
  select coalesce(sum(minutes),0) into today from public.study_minutes where auth_uid = auth.uid() and day = (now() at time zone 'Africa/Algiers')::date;
  if today >= 960 then return jsonb_build_object('ok', false, 'error', 'cap'); end if;
  insert into public.study_minutes(auth_uid, subject, minutes)
  values (auth.uid(), left(coalesce(nullif(trim(p_subject),''),'مراجعة'), 40), least(p_minutes, 60, 960 - today));
  return jsonb_build_object('ok', true);
end $$;

-- top 20 this week (first name + initial only)
create or replace function public.study_leaderboard()
returns table(name text, minutes int) language sql stable security definer set search_path = public as $$
  select trim(coalesce(u.name,'') || ' ' || left(coalesce(u.lastname,''),1) || case when coalesce(u.lastname,'')<>'' then '.' else '' end), sum(s.minutes)::int
  from public.study_minutes s left join public.users u on u.auth_user_id = s.auth_uid
  where s.day >= date_trunc('week', (now() at time zone 'Africa/Algiers'))::date and public.lesson_has_sub()
    and not coalesce(u.is_teacher, false)
  group by s.auth_uid, u.name, u.lastname
  order by 2 desc limit 20;
$$;

revoke all on function public.study_me(), public.study_log(text,int), public.study_leaderboard() from public, anon;
grant execute on function public.study_me(), public.study_log(text,int), public.study_leaderboard() to authenticated;
commit;
