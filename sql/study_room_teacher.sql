-- قاعة المراجعة: teacher flag in study_me, teachers excluded from the weekly board.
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

