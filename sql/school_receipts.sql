-- ============================================================
-- Berrah School receipt => platform subscription (per round)
-- Run once in Supabase SQL Editor (project exouvznkkgptvgqanawf)
-- ============================================================

-- Teacher check (by auth uid)
create or replace function public.bs_is_teacher() returns boolean
language sql stable security definer set search_path = public as $$
  select exists(select 1 from public.users u
                where u.auth_user_id::text = auth.uid()::text and coalesce(u.is_teacher,false));
$$;

-- Rounds (جولات) per group: 8 sessions Fri+Sat
create table if not exists public.school_rounds (
  id uuid primary key default gen_random_uuid(),
  group_name text not null,
  round_no int,
  starts_on date not null,
  ends_on date not null,
  created_at timestamptz default now()
);
alter table public.school_rounds enable row level security;
drop policy if exists sr_read on public.school_rounds;
create policy sr_read on public.school_rounds for select to authenticated using (true);
drop policy if exists sr_write on public.school_rounds;
create policy sr_write on public.school_rounds for all to authenticated using (public.bs_is_teacher()) with check (public.bs_is_teacher());

-- Receipts photographed by students
create table if not exists public.school_receipts (
  id uuid primary key default gen_random_uuid(),
  auth_uid uuid not null default auth.uid(),
  phone text,
  student_name text,
  receipt_no text not null,
  group_name text,
  amount int,
  receipt_url text,
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  round_id uuid references public.school_rounds(id),
  expires_at timestamptz,
  admin_note text,
  created_at timestamptz default now(),
  reviewed_at timestamptz
);
create unique index if not exists school_receipts_no_uniq on public.school_receipts (receipt_no) where status <> 'rejected';
alter table public.school_receipts enable row level security;
drop policy if exists srec_own on public.school_receipts;
create policy srec_own on public.school_receipts for select to authenticated using (auth_uid = auth.uid() or public.bs_is_teacher());

-- Student submits a photographed receipt
create or replace function public.submit_school_receipt(p_receipt_no text, p_group text, p_amount int, p_receipt_url text)
returns json language plpgsql security definer set search_path = public as $$
declare u record; rid uuid;
begin
  if auth.uid() is null then return json_build_object('ok',false,'error','not_logged_in'); end if;
  select * into u from public.users where auth_user_id::text = auth.uid()::text limit 1;
  if not found then return json_build_object('ok',false,'error','no_profile'); end if;
  if coalesce(trim(p_receipt_no),'') = '' then return json_build_object('ok',false,'error','no_receipt_no'); end if;
  if exists(select 1 from public.school_receipts where receipt_no = trim(p_receipt_no) and status <> 'rejected') then
    return json_build_object('ok',false,'error','duplicate');
  end if;
  insert into public.school_receipts(auth_uid, phone, student_name, receipt_no, group_name, amount, receipt_url)
  values (auth.uid(), u.phone, trim(coalesce(u.name,'')||' '||coalesce(u.lastname,'')), trim(p_receipt_no), p_group, p_amount, p_receipt_url)
  returning id into rid;
  return json_build_object('ok',true,'id',rid);
end $$;

-- Teacher approves (opens everything until the end of the round) or rejects
create or replace function public.review_school_receipt(p_id uuid, p_action text, p_round_id uuid, p_note text default '')
returns json language plpgsql security definer set search_path = public as $$
declare r record; rd record; exp timestamptz;
begin
  if not public.bs_is_teacher() then return json_build_object('ok',false,'error','forbidden'); end if;
  select * into r from public.school_receipts where id = p_id for update;
  if not found then return json_build_object('ok',false,'error','not_found'); end if;
  if r.status <> 'pending' then return json_build_object('ok',false,'error','already_reviewed'); end if;
  if p_action = 'reject' then
    update public.school_receipts set status='rejected', admin_note=p_note, reviewed_at=now() where id=p_id;
    return json_build_object('ok',true);
  end if;
  select * into rd from public.school_rounds where id = p_round_id;
  if not found then return json_build_object('ok',false,'error','no_round'); end if;
  -- access until the end of the last session day (Algiers time)
  exp := ((rd.ends_on + 1)::timestamp at time zone 'Africa/Algiers');
  update public.users
     set has_active_subscription = true,
         subscription_expires_at = greatest(coalesce(subscription_expires_at, now()), exp)
   where auth_user_id::text = r.auth_uid::text;
  update public.school_receipts set status='approved', round_id=p_round_id, expires_at=exp, admin_note=p_note, reviewed_at=now() where id=p_id;
  return json_build_object('ok',true,'expires_at',exp);
end $$;

grant execute on function public.submit_school_receipt(text,text,int,text) to authenticated;
grant execute on function public.review_school_receipt(uuid,text,uuid,text) to authenticated;
grant execute on function public.bs_is_teacher() to authenticated;

-- First round given by the teacher: 3AS physique B started Fri 27 Nov 2026 (8 sessions Fri+Sat -> Sat 19 Dec)
insert into public.school_rounds(group_name, round_no, starts_on, ends_on)
select 'الثالثة ثانوي physique B', null, date '2026-11-27', date '2026-12-19'
where not exists (select 1 from public.school_rounds where group_name='الثالثة ثانوي physique B' and starts_on=date '2026-11-27');
insert into public.school_rounds(group_name, round_no, starts_on, ends_on)
select 'الثالثة ثانوي physique A', 5, date '2026-11-27', date '2026-12-19'
where not exists (select 1 from public.school_rounds where group_name='الثالثة ثانوي physique A' and starts_on=date '2026-11-27');
