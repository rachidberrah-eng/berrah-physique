-- «الواجب المنزلي»: one homework shown on the platform; each new homework replaces the old one.
-- Visible to every logged-in student (homework is compulsory for the in-person groups).
begin;
create table if not exists public.homework_current (
  id int primary key default 1 check (id = 1),
  title text not null,
  due_date date,
  note text,
  files jsonb not null,          -- [{ "mime": "application/pdf" | "image/jpeg", "b64": "..." }, ...]
  updated_at timestamptz not null default now()
);
alter table public.homework_current enable row level security;
revoke all on public.homework_current from anon, authenticated;

create or replace function public.homework_get()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r public.homework_current;
begin
  if auth.uid() is null then return jsonb_build_object('ok', false, 'error', 'login'); end if;
  select * into r from public.homework_current where id = 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'empty'); end if;
  return jsonb_build_object('ok', true, 'title', r.title, 'due', r.due_date, 'note', r.note, 'files', r.files, 'updated', r.updated_at);
end $$;
revoke all on function public.homework_get() from public, anon;
grant execute on function public.homework_get() to authenticated;

create or replace function public.homework_set(p_title text, p_due date, p_note text, p_files jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare f jsonb; total bigint := 0;
begin
  if not exists (select 1 from public.users u where u.auth_user_id = auth.uid() and coalesce(u.is_teacher, false)) then
    return jsonb_build_object('ok', false, 'error', 'not_teacher'); end if;
  if p_files is null or jsonb_typeof(p_files) <> 'array' or jsonb_array_length(p_files) = 0 or jsonb_array_length(p_files) > 12 then
    return jsonb_build_object('ok', false, 'error', 'bad_files'); end if;
  for f in select * from jsonb_array_elements(p_files) loop
    if (f->>'mime') not in ('application/pdf', 'image/jpeg', 'image/png') then return jsonb_build_object('ok', false, 'error', 'bad_type'); end if;
    if (f->>'mime') = 'application/pdf' and left(f->>'b64', 4) <> 'JVBE' then return jsonb_build_object('ok', false, 'error', 'bad_pdf'); end if;
    total := total + length(f->>'b64');
  end loop;
  if total > 8000000 then return jsonb_build_object('ok', false, 'error', 'too_big'); end if;
  insert into public.homework_current (id, title, due_date, note, files, updated_at)
  values (1, coalesce(nullif(trim(p_title), ''), 'الواجب المنزلي'), p_due, nullif(trim(coalesce(p_note, '')), ''), p_files, now())
  on conflict (id) do update set title = excluded.title, due_date = excluded.due_date, note = excluded.note,
    files = excluded.files, updated_at = now();
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.homework_set(text, date, text, jsonb) from public, anon;
grant execute on function public.homework_set(text, date, text, jsonb) to authenticated;
commit;
