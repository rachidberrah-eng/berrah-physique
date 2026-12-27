-- قاعة مراجعة الفيزياء v2: day streak, teacher dashboard, weekly parent report links.
begin;

-- consecutive study days ending today or yesterday (Algiers time)
create or replace function public.study_streak(p_uid uuid)
returns int language sql stable security definer set search_path = public as $$
  with d as (select distinct day from public.study_minutes where auth_uid = p_uid),
  r as (select day, (day + (row_number() over (order by day desc))::int) as k from d),
  top as (select day, k from r order by day desc limit 1)
  select coalesce((select count(*)::int from r, top where r.k = top.k
     and top.day >= (now() at time zone 'Africa/Algiers')::date - 1), 0);
$$;
revoke all on function public.study_streak(uuid) from public, anon, authenticated;

-- study_me now also returns the streak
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
    'level', u.level, 'teacher', coalesce(u.is_teacher,false), 'today', today, 'week', week, 'streak', public.study_streak(auth.uid()));
end $$;

-- teacher: every student with their study activity
create or replace function public.study_teacher_overview()
returns table(auth_uid uuid, name text, level text, stream text, phone text, today int, week int, month int, last_day date, streak int)
language plpgsql stable security definer set search_path = public as $$
declare t date := (now() at time zone 'Africa/Algiers')::date;
begin
  if not exists (select 1 from public.users where auth_user_id = auth.uid() and coalesce(is_teacher,false)) then
    raise exception 'teachers only';
  end if;
  return query
  select u.auth_user_id, trim(coalesce(u.name,'') || ' ' || coalesce(u.lastname,'')), u.level, coalesce(u.stream_name, u.stream), u.phone,
    coalesce(sum(s.minutes) filter (where s.day = t), 0)::int,
    coalesce(sum(s.minutes) filter (where s.day >= date_trunc('week', t)::date), 0)::int,
    coalesce(sum(s.minutes) filter (where s.day >= t - 29), 0)::int,
    max(s.day), public.study_streak(u.auth_user_id)
  from public.users u left join public.study_minutes s on s.auth_uid = u.auth_user_id
  where u.auth_user_id is not null and not coalesce(u.is_teacher,false)
  group by u.auth_user_id, u.name, u.lastname, u.level, u.stream_name, u.stream, u.phone;
end $$;

-- weekly report links (random token, valid 30 days)
create table if not exists public.study_report_links (
  token text primary key,
  auth_uid uuid not null,
  created_at timestamptz not null default now()
);
create index if not exists study_report_links_uid on public.study_report_links(auth_uid, created_at desc);
alter table public.study_report_links enable row level security;
revoke all on public.study_report_links from anon, authenticated;

create or replace function public.study_report_token(p_uid uuid)
returns text language plpgsql security definer set search_path = public as $$
declare tok text;
begin
  select token into tok from public.study_report_links where auth_uid = p_uid and created_at > now() - interval '23 days' order by created_at desc limit 1;
  if tok is null then
    tok := left(replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''), 32);
    insert into public.study_report_links(token, auth_uid) values (tok, p_uid);
  end if;
  return tok;
end $$;
revoke all on function public.study_report_token(uuid) from public, anon, authenticated;

-- a student asks for their own link; a teacher may ask for any student's
create or replace function public.study_report_link(p_uid uuid default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare target uuid := coalesce(p_uid, auth.uid());
begin
  if auth.uid() is null then return jsonb_build_object('ok', false); end if;
  if target <> auth.uid() and not exists (select 1 from public.users where auth_user_id = auth.uid() and coalesce(is_teacher,false)) then
    return jsonb_build_object('ok', false);
  end if;
  return jsonb_build_object('ok', true, 'token', public.study_report_token(target));
end $$;

-- the report itself (opened by the parent, no login): last 7 days
create or replace function public.study_report(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare uid uuid; u record; t date := (now() at time zone 'Africa/Algiers')::date; days jsonb; units jsonb; tot int; wk int; rnk int; cnt int;
begin
  select auth_uid into uid from public.study_report_links where token = p_token and created_at > now() - interval '30 days';
  if uid is null then return jsonb_build_object('ok', false); end if;
  select name, lastname into u from public.users where auth_user_id = uid limit 1;
  select jsonb_agg(jsonb_build_object('day', g::date, 'minutes', coalesce((select sum(minutes) from public.study_minutes where auth_uid = uid and day = g::date), 0)) order by g)
    into days from generate_series(t - 6, t, interval '1 day') g;
  select coalesce(jsonb_agg(jsonb_build_object('unit', subject, 'minutes', m) order by m desc), '[]'::jsonb) into units
    from (select subject, sum(minutes)::int m from public.study_minutes where auth_uid = uid and day >= t - 6 group by subject) x;
  select coalesce(sum(minutes),0) into tot from public.study_minutes where auth_uid = uid and day >= t - 6;
  -- rank among students over the same 7 days
  with w as (select s.auth_uid a, sum(s.minutes) m from public.study_minutes s join public.users x on x.auth_user_id = s.auth_uid
             where s.day >= t - 6 and not coalesce(x.is_teacher,false) group by s.auth_uid)
  select (select count(*) from w where m > tot) + 1, (select count(*) from w) into rnk, cnt;
  return jsonb_build_object('ok', true, 'name', trim(coalesce(u.name,'') || ' ' || coalesce(u.lastname,'')),
    'from', t - 6, 'to', t, 'days', days, 'units', units, 'total', tot,
    'streak', public.study_streak(uid), 'rank', case when tot > 0 then rnk end, 'students', cnt);
end $$;

revoke all on function public.study_teacher_overview(), public.study_report_link(uuid), public.study_report(text) from public, anon;
grant execute on function public.study_teacher_overview(), public.study_report_link(uuid) to authenticated;
grant execute on function public.study_report(text) to anon, authenticated;
grant execute on function public.study_me() to authenticated;
commit;
