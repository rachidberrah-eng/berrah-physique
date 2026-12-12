-- ============================================================
-- Automatic link: platform account <-> oEcole student
-- Once linked, every new oEcole receipt of that student opens his
-- subscription automatically (no receipt to type), with the same rule:
--   receipt in the registry, in the student's group, for an existing round
--   not yet ended, and the student NOT in the late-payment list.
-- Links come from: (1) receipts the student already sent (certain),
--                  (2) the teacher (one click in the 🏫 tab, for name matches).
-- Runs after every bridge sync (trigger on school_bridge_state).
-- Run once in Supabase SQL Editor after school_dashboard.sql.
-- ============================================================

create table if not exists public.school_student_links (
  auth_uid   uuid primary key,          -- platform account
  stu_id     bigint not null,           -- oEcole STU_ID
  source     text not null default 'receipt',   -- receipt | teacher
  created_at timestamptz not null default now()
);
create index if not exists school_student_links_stu on public.school_student_links (stu_id);
alter table public.school_student_links enable row level security;
drop policy if exists ssl_read on public.school_student_links;
create policy ssl_read on public.school_student_links for select to authenticated
  using (auth_uid = auth.uid() or public.bs_is_teacher());

-- (1) links from receipts already sent
create or replace function public.bs_link_from_receipts() returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  insert into public.school_student_links(auth_uid, stu_id, source)
  select distinct on (s.auth_uid) s.auth_uid, g.student_id, 'receipt'
    from public.school_receipts s
    join public.school_receipts_registry g on g.receipt_key = public.bs_receipt_key(s.receipt_no) and g.deleted_at is null
   where g.student_id is not null and s.status <> 'rejected'
   order by s.auth_uid, s.created_at desc
  on conflict (auth_uid) do nothing;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.bs_link_from_receipts() from public, anon, authenticated;

-- open subscriptions from new oEcole receipts of linked students
create or replace function public.bs_auto_open_linked() returns int
language plpgsql security definer set search_path = public as $$
declare g record; rd record; u record; today date := (now() at time zone 'Africa/Algiers')::date;
        last_sync timestamptz; exp timestamptz; n int := 0;
begin
  select value into last_sync from public.school_bridge_state where key = 'arrears_synced_at';
  if last_sync is null or last_sync < now() - interval '30 minutes' then return 0; end if;
  perform public.bs_link_from_receipts();

  for g in select r.*, l.auth_uid
             from public.school_receipts_registry r
             join public.school_student_links l on l.stu_id = r.student_id
            where r.deleted_at is null and r.rotation_number is not null and r.paid_on >= today - 60
              and not exists(select 1 from public.school_receipts s
                              where public.bs_receipt_key(s.receipt_no) = r.receipt_key)          -- not used yet
              and not exists(select 1 from public.school_arrears a where a.stu_id = r.student_id) -- no delay
  loop
    select * into rd from public.school_rounds s
     where s.round_no = g.rotation_number and public.bs_same_group(g.group_name, s.group_name)
     order by s.starts_on limit 1;
    if not found or rd.ends_on < today then continue; end if;
    select * into u from public.users where auth_user_id::text = g.auth_uid::text limit 1;
    if not found then continue; end if;

    exp := ((rd.ends_on + 1)::timestamp at time zone 'Africa/Algiers');
    insert into public.school_receipts(auth_uid, phone, student_name, receipt_no, group_name, amount, status,
           round_id, round_ids, req_round_no, req_rounds, expires_at, verified_amount, reviewed_at, admin_note)
    values (g.auth_uid, u.phone, trim(coalesce(u.name,'')||' '||coalesce(u.lastname,'')), g.receipt_no, rd.group_name,
           g.amount, 'approved', rd.id, array[rd.id], g.rotation_number, 1, exp, g.amount, now(),
           'فتح تلقائي (ربط الحساب بملف المدرسة) — الجولة ' || g.rotation_number)
    on conflict do nothing;
    if not found then continue; end if;
    perform set_config('app.trusted_update','true',true);
    update public.users set has_active_subscription = true,
           subscription_expires_at = greatest(coalesce(subscription_expires_at, now()), exp)
     where auth_user_id::text = g.auth_uid::text;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function public.bs_auto_open_linked() from public, anon, authenticated;

-- run after every bridge sync
create or replace function public.bs_after_bridge_sync() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  begin perform public.bs_auto_open_linked();
  exception when others then raise warning 'bs_auto_open_linked: %', sqlerrm;  -- never break the bridge sync
  end;
  return null;
end $$;
drop trigger if exists bs_after_bridge_sync on public.school_bridge_state;
create trigger bs_after_bridge_sync after insert or update on public.school_bridge_state
  for each statement execute function public.bs_after_bridge_sync();

-- teacher links accounts by hand (pairs from name matching)
create or replace function public.bs_link_students(p_pairs jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare n int; o int;
begin
  if not public.bs_is_teacher() then return json_build_object('ok',false,'error','forbidden'); end if;
  insert into public.school_student_links(auth_uid, stu_id, source)
  select u.auth_user_id::uuid, (x->>'stu')::bigint, 'teacher'
    from jsonb_array_elements(p_pairs) x join public.users u on u.phone = x->>'phone'
  on conflict (auth_uid) do update set stu_id = excluded.stu_id, source = 'teacher', created_at = now();
  get diagnostics n = row_count;
  o := public.bs_auto_open_linked();
  return json_build_object('ok',true,'linked',n,'opened',o);
end $$;
revoke all on function public.bs_link_students(jsonb) from public, anon;
grant execute on function public.bs_link_students(jsonb) to authenticated;

create or replace function public.bs_unlink_student(p_phone text) returns json
language plpgsql security definer set search_path = public as $$
begin
  if not public.bs_is_teacher() then return json_build_object('ok',false,'error','forbidden'); end if;
  delete from public.school_student_links l using public.users u where u.phone = p_phone and l.auth_uid::text = u.auth_user_id::text;
  return json_build_object('ok',true);
end $$;
revoke all on function public.bs_unlink_student(text) from public, anon;
grant execute on function public.bs_unlink_student(text) to authenticated;

-- dashboard + student status now use the links table
create or replace function public.my_school_arrears()
returns json language sql stable security definer set search_path = public as $$
  select json_build_object('linked', exists(select 1 from public.school_student_links where auth_uid::text = auth.uid()::text),
    'amount', coalesce((select a.amount from public.school_arrears a join public.school_student_links l on l.stu_id = a.stu_id
                          where l.auth_uid::text = auth.uid()::text limit 1), 0),
    'groups', (select a.groups from public.school_arrears a join public.school_student_links l on l.stu_id = a.stu_id
                where l.auth_uid::text = auth.uid()::text limit 1));
$$;

select public.bs_link_from_receipts() as linked_from_receipts;
