-- Students of the physics GROUPS, as oEcole lists them (pushed by the receipts bridge, read-only on oEcole).
-- Lets the door screen, the seat page and the cards know a student who has no receipt yet.
create table if not exists public.school_students (
  code_key  text primary key,
  stu_id    bigint,
  code      text,
  full_name text,
  groupe    text,
  synced_at timestamptz not null default now()
);
alter table public.school_students enable row level security;
drop policy if exists school_students_teacher_read on public.school_students;
create policy school_students_teacher_read on public.school_students for select to authenticated using (public.bs_is_teacher());

create or replace function public.bridge_push_students(p_token text, p_rows jsonb)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare th text; n int;
begin
  th := encode(extensions.digest(coalesce(p_token,''), 'sha256'), 'hex');
  if not exists(select 1 from public.school_bridge_tokens where token_hash = th) then
    return json_build_object('ok',false,'error','bad_token');
  end if;
  if jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) > 20000 then
    return json_build_object('ok',false,'error','bad_rows');
  end if;
  -- an empty list never wipes the table (a failed read on the school PC must not remove everyone)
  if jsonb_array_length(p_rows) = 0 then return json_build_object('ok',true,'students',0,'kept',true); end if;
  delete from public.school_students s
   where not exists(select 1 from jsonb_array_elements(p_rows) x where public.bs_code_key(x->>'code') = s.code_key);
  insert into public.school_students(code_key, stu_id, code, full_name, groupe, synced_at)
  select distinct on (public.bs_code_key(x->>'code'))
         public.bs_code_key(x->>'code'), nullif(x->>'stu_id','')::bigint, x->>'code',
         nullif(btrim(x->>'full_name'),''), nullif(btrim(x->>'groupe'),''), now()
    from jsonb_array_elements(p_rows) x
   where public.bs_code_key(x->>'code') is not null and length(public.bs_code_key(x->>'code')) >= 6
   order by public.bs_code_key(x->>'code'), (x->>'groupe') desc
  on conflict (code_key) do update set stu_id = excluded.stu_id, code = excluded.code, full_name = excluded.full_name,
    groupe = excluded.groupe, synced_at = now();
  select count(*) into n from public.school_students;
  insert into public.school_bridge_state(key, value) values ('students_synced_at', now())
  on conflict (key) do update set value = now();
  return json_build_object('ok',true,'students',n);
end $$;
revoke all on function public.bridge_push_students(text,jsonb) from public;
grant execute on function public.bridge_push_students(text,jsonb) to anon, authenticated;

-- a student is found from his receipts first, else from the groups list
create or replace function public.bs_seat_student(p_code text)
returns table(code_key text, full_name text, grp text)
language sql stable security definer set search_path = public as $$
  select * from (
    select public.bs_code_key(r.student_code), r.student_name, public.bs_seat_group(r.group_name)
      from public.school_receipts_registry r
     where r.deleted_at is null
       and public.bs_code_key(r.student_code) = public.bs_code_key(p_code)
       and length(public.bs_code_key(p_code)) >= 6
     order by r.paid_on desc nulls last, r.pushed_at desc
     limit 1) a
  union all
  select * from (
    select s.code_key, s.full_name, public.bs_seat_group(s.groupe)
      from public.school_students s
     where s.code_key = public.bs_code_key(p_code) and length(s.code_key) >= 6
       and not exists(select 1 from public.school_receipts_registry r
                       where r.deleted_at is null and public.bs_code_key(r.student_code) = public.bs_code_key(p_code))
     limit 1) b
  limit 1
$$;
revoke all on function public.bs_seat_student(text) from public, anon, authenticated;
