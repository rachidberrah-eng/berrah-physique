-- «حصة اليوم»: one lesson PDF shown to subscribers; each new lesson replaces the old one.
begin;
create table if not exists public.hessa_today (
  id int primary key default 1 check (id = 1),
  title text not null,
  session_date date not null,
  pdf_b64 text not null,
  updated_at timestamptz not null default now()
);
alter table public.hessa_today enable row level security;
revoke all on public.hessa_today from anon, authenticated;

create or replace function public.hessa_get()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r public.hessa_today;
begin
  if auth.uid() is null then return jsonb_build_object('ok', false, 'error', 'login'); end if;
  if not public.lesson_has_sub() then return jsonb_build_object('ok', false, 'error', 'no_sub'); end if;
  select * into r from public.hessa_today where id = 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'empty'); end if;
  return jsonb_build_object('ok', true, 'title', r.title, 'date', r.session_date, 'pdf', r.pdf_b64);
end $$;
revoke all on function public.hessa_get() from public, anon;
grant execute on function public.hessa_get() to authenticated;

create or replace function public.hessa_set(p_title text, p_date date, p_pdf text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.users u where u.auth_user_id = auth.uid() and coalesce(u.is_teacher, false)) then
    return jsonb_build_object('ok', false, 'error', 'not_teacher'); end if;
  if p_pdf is null or length(p_pdf) > 8000000 or left(p_pdf, 4) <> 'JVBE' then
    return jsonb_build_object('ok', false, 'error', 'bad_pdf'); end if;
  insert into public.hessa_today (id, title, session_date, pdf_b64, updated_at)
  values (1, coalesce(nullif(trim(p_title), ''), 'حصة اليوم'), coalesce(p_date, current_date), p_pdf, now())
  on conflict (id) do update set title = excluded.title, session_date = excluded.session_date,
    pdf_b64 = excluded.pdf_b64, updated_at = now();
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.hessa_set(text, date, text) from public, anon;
grant execute on function public.hessa_set(text, date, text) to authenticated;
commit;
