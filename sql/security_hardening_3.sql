-- Security hardening, step 3 (20 Dec 2026).
begin;

-- 1) Zoom links: the table is read by the teacher screen only. Students get
--    sessions through get_public_live_sessions(), and the link now needs an
--    active subscription (or teacher), 30 min before to 2 h after the start.
drop policy if exists live_sessions_select_all on public.live_sessions;

create or replace function public.get_public_live_sessions()
returns json language sql stable security definer set search_path to 'public' as $function$
  with me as (
    select u.level, coalesce(u.is_teacher,false) as is_teacher
    from public.users u
    where auth.uid() is not null and u.auth_user_id = auth.uid() limit 1
  )
  select coalesce(json_agg(json_build_object(
    'id', s.id, 'title', s.title, 'scheduled_at', s.scheduled_at,
    'level', s.level, 'stream', s.stream,
    'meeting_link', case
       when now() between s.scheduled_at - interval '30 minutes' and s.scheduled_at + interval '120 minutes'
        and public.lesson_has_sub()
        and exists (select 1 from me where me.is_teacher or me.level = s.level or s.level is null or s.level = 'all')
       then s.meeting_link end
  ) order by s.scheduled_at), '[]'::json)
  from public.live_sessions s
  where s.scheduled_at > now() - interval '120 minutes';
$function$;

-- 2) Exercise bank (with solutions), lesson files and quizzes: subscribers and
--    the teacher only (the pages that use them already ask for a subscription).
drop policy if exists exercise_bank_select_all on public.exercise_bank;
create policy exercise_bank_select_sub on public.exercise_bank
  for select to authenticated using (public.lesson_has_sub());
drop policy if exists exercise_links_select_all on public.exercise_objective_links;
create policy exercise_links_select_sub on public.exercise_objective_links
  for select to authenticated using (public.lesson_has_sub());
drop policy if exists lesson_files_select_authenticated on public.lesson_files;
create policy lesson_files_select_sub on public.lesson_files
  for select to authenticated using (public.lesson_has_sub());
drop policy if exists quizzes_select_all on public.quizzes;
create policy quizzes_select_sub on public.quizzes
  for select to authenticated using (public.lesson_has_sub());

-- 3) Login by phone: at most 8 wrong passwords per phone in 15 minutes.
create table if not exists public.login_failures (
  phone text not null,
  at timestamptz not null default now()
);
create index if not exists login_failures_phone_at on public.login_failures (phone, at);
alter table public.login_failures enable row level security;
revoke all on public.login_failures from anon, authenticated;

create or replace function public.resolve_login_email(p_phone text, p_password text)
returns text language plpgsql security definer
set search_path to 'public', 'extensions', 'auth' as $function$
declare v_email text; v_hash text;
begin
  if (select count(*) from public.login_failures f
      where f.phone = p_phone and f.at > now() - interval '15 minutes') >= 8 then
    return null;
  end if;
  select a.email, a.encrypted_password into v_email, v_hash
  from public.users u join auth.users a on a.id = u.auth_user_id
  where u.phone = p_phone limit 1;
  if v_email is not null and v_hash is not null
     and extensions.crypt(p_password, v_hash) = v_hash then
    return v_email;
  end if;
  insert into public.login_failures(phone) values (p_phone);
  delete from public.login_failures where at < now() - interval '1 day';
  return null;
end $function$;

commit;
