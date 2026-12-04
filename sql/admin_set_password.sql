-- =====================================================================
-- berrah.app — the teacher sets a new password for a student
-- Run once in Supabase → SQL Editor (project exouvznkkgptvgqanawf).
-- Safe to run again.
--
-- Passwords stay hashed (bcrypt) in auth.users: nobody can read them.
-- Only an account with users.is_teacher = true can call this function.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

create or replace function public.admin_set_password(p_phone text, p_password text)
returns boolean
language plpgsql security definer set search_path = public, extensions, auth as $$
declare
  v_target uuid;
begin
  if not exists (select 1 from public.users where auth_user_id = auth.uid() and is_teacher = true) then
    raise exception 'not allowed';
  end if;
  if p_password is null or length(p_password) < 6 then
    raise exception 'password too short';
  end if;
  select auth_user_id into v_target from public.users where phone = p_phone limit 1;
  if v_target is null then
    raise exception 'student not found';
  end if;
  update auth.users
     set encrypted_password = extensions.crypt(p_password, extensions.gen_salt('bf')),
         updated_at = now()
   where id = v_target;
  return found;
end $$;
revoke all on function public.admin_set_password(text, text) from public, anon;
grant execute on function public.admin_set_password(text, text) to authenticated;
