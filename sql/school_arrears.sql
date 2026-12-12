-- ============================================================
-- Late-payment list of oEcole3 (التأخر في الدفع) + new auto-approval rule
-- Rule: a student receipt opens the subscription automatically when
--   1) its number exists in school_receipts_registry, in the same group, and
--   2) the oEcole student of that receipt is NOT in the late-payment list (school_arrears).
-- No amount condition. Otherwise the receipt stays 'pending' for the teacher.
-- The list is pushed by the bridge on the school PC (view NMRetardStudentView of oEcole).
-- If the list was not refreshed for 30 minutes, nothing is auto-approved (safety).
-- Run ONCE in Supabase SQL Editor AFTER sql/school_receipts_registry.sql,
-- then run sql/school_receipts_auto.sql again.
-- ============================================================

drop function if exists public.bs_registry_check(text,text,int);   -- old rule (amount)

-- who paid the receipt in oEcole
alter table public.school_receipts_registry add column if not exists student_id bigint;     -- STU_ID
alter table public.school_receipts_registry add column if not exists student_code text;     -- Code (n° dossier)

create table if not exists public.school_arrears (
  stu_id     bigint primary key,       -- STU_ID in oEcole
  code       text,
  full_name  text,
  groups     text,                     -- groups / rounds with a delay
  amount     numeric,                  -- total owed
  details    jsonb,
  synced_at  timestamptz not null default now()
);
alter table public.school_arrears enable row level security;
drop policy if exists sa_teacher_read on public.school_arrears;
create policy sa_teacher_read on public.school_arrears for select to authenticated using (public.bs_is_teacher());

-- last successful sync of the list
create table if not exists public.school_bridge_state (
  key   text primary key,
  value timestamptz
);
alter table public.school_bridge_state enable row level security;
drop policy if exists sbs_teacher_read on public.school_bridge_state;
create policy sbs_teacher_read on public.school_bridge_state for select to authenticated using (public.bs_is_teacher());

-- Bridge: replace the whole late-payment list.
-- p_rows: [{stu_id, code, full_name, groupe, type, rotation_number, mois, amount}, ...] (one row per delay)
create or replace function public.bridge_push_arrears(p_token text, p_rows jsonb)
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

  delete from public.school_arrears a
   where not exists(select 1 from jsonb_array_elements(p_rows) x where nullif(x->>'stu_id','')::bigint = a.stu_id);
  insert into public.school_arrears(stu_id, code, full_name, groups, amount, details, synced_at)
  select (x->>'stu_id')::bigint,
         max(x->>'code'), max(x->>'full_name'),
         string_agg(distinct concat_ws(' ', x->>'groupe', 'R' || (x->>'rotation_number'), x->>'mois'), ' | '),
         sum(coalesce((x->>'amount')::numeric, 0)),
         jsonb_agg(x), now()
    from jsonb_array_elements(p_rows) x
   where nullif(x->>'stu_id','') is not null
   group by 1
  on conflict (stu_id) do update set code = excluded.code, full_name = excluded.full_name, groups = excluded.groups,
    amount = excluded.amount, details = excluded.details, synced_at = now();
  select count(*) into n from public.school_arrears;

  insert into public.school_bridge_state(key, value) values ('arrears_synced_at', now())
  on conflict (key) do update set value = now();
  return json_build_object('ok',true,'students',n);
end $$;
revoke all on function public.bridge_push_arrears(text,jsonb) from public;
grant execute on function public.bridge_push_arrears(text,jsonb) to anon, authenticated;

-- Receipts push now also carries student_id / student_code
create or replace function public.bridge_push_receipts(p_token text, p_rows jsonb, p_window_from date default null)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare th text; n int := 0; d int := 0; a int := 0; pid uuid;
begin
  th := encode(extensions.digest(coalesce(p_token,''), 'sha256'), 'hex');
  if not exists(select 1 from public.school_bridge_tokens where token_hash = th) then
    return json_build_object('ok',false,'error','bad_token');
  end if;
  if jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) > 5000 then
    return json_build_object('ok',false,'error','bad_rows');
  end if;

  insert into public.school_receipts_registry as t (receipt_no, student_name, group_name, amount, paid_on, rotation_number, source_id, student_id, student_code, deleted_at, pushed_at)
  select distinct on (trim(x->>'receipt_no'))
         trim(x->>'receipt_no'), nullif(trim(x->>'student_name'),''), nullif(trim(x->>'group_name'),''),
         round((x->>'amount')::numeric)::int, (x->>'paid_on')::date,
         nullif(x->>'rotation_number','')::int, nullif(x->>'source_id','')::bigint,
         nullif(x->>'student_id','')::bigint, nullif(trim(x->>'student_code'),''), null, now()
    from jsonb_array_elements(p_rows) x
   where public.bs_receipt_key(x->>'receipt_no') is not null and (x->>'amount') is not null
   order by trim(x->>'receipt_no'), (x->>'source_id')::bigint desc nulls last
  on conflict (receipt_no) do update set
    student_name = excluded.student_name, group_name = excluded.group_name, amount = excluded.amount,
    paid_on = excluded.paid_on, rotation_number = excluded.rotation_number, source_id = excluded.source_id,
    student_id = excluded.student_id, student_code = excluded.student_code, deleted_at = null, pushed_at = now()
  where (t.student_name, t.group_name, t.amount, t.paid_on, t.rotation_number, t.source_id, t.student_id, t.student_code, t.deleted_at)
        is distinct from (excluded.student_name, excluded.group_name, excluded.amount, excluded.paid_on, excluded.rotation_number,
                          excluded.source_id, excluded.student_id, excluded.student_code, null::timestamptz);
  get diagnostics n = row_count;

  if p_window_from is not null then
    update public.school_receipts_registry r set deleted_at = now()
     where r.source = 'oEcole3' and r.deleted_at is null and r.paid_on >= p_window_from
       and not exists(select 1 from jsonb_array_elements(p_rows) x where trim(x->>'receipt_no') = r.receipt_no);
    get diagnostics d = row_count;
  end if;

  -- pending receipts: approve those that now pass (payment arrived, or delay cleared)
  for pid in select s.id from public.school_receipts s
              where s.status = 'pending' and s.created_at > now() - interval '60 days'
                and exists(select 1 from public.school_receipts_registry g
                            where g.receipt_key = public.bs_receipt_key(s.receipt_no) and g.deleted_at is null) loop
    if public.bs_try_auto_approve(pid) then a := a + 1; end if;
  end loop;

  update public.school_bridge_tokens set last_used_at = now(), last_count = jsonb_array_length(p_rows) where token_hash = th;
  return json_build_object('ok',true,'upserted',n,'deleted',d,'approved',a);
end $$;
revoke all on function public.bridge_push_receipts(text,jsonb,date) from public;
grant execute on function public.bridge_push_receipts(text,jsonb,date) to anon, authenticated;

-- Check a receipt: 'ok' or the reason it stays pending
-- (not_in_registry | group_mismatch | arrears | arrears_not_synced)
create or replace function public.bs_registry_check2(p_receipt_no text, p_group text,
       out reason text, out reg_amount int, out stu_id bigint)
language plpgsql stable security definer set search_path = public as $$
declare g record; last_sync timestamptz;
begin
  reason := 'not_in_registry';
  for g in select * from public.school_receipts_registry
            where receipt_key = public.bs_receipt_key(p_receipt_no) and deleted_at is null
            order by pushed_at desc loop
    if not public.bs_same_group(g.group_name, p_group) then
      if reason = 'not_in_registry' then reason := 'group_mismatch'; end if;
      continue;
    end if;
    reg_amount := g.amount; stu_id := g.student_id;
    select value into last_sync from public.school_bridge_state where key = 'arrears_synced_at';
    if last_sync is null or last_sync < now() - interval '30 minutes' then reason := 'arrears_not_synced'; return; end if;
    if exists(select 1 from public.school_arrears a
               where (g.student_id is not null and a.stu_id = g.student_id)
                  or (g.student_id is null and g.student_code is not null and a.code = g.student_code)) then
      reason := 'arrears'; return;
    end if;
    reason := 'ok'; return;
  end loop;
end $$;
revoke all on function public.bs_registry_check2(text,text) from public, anon, authenticated;

-- Approve a PENDING receipt if it passes the rule. Returns true if approved.
create or replace function public.bs_try_auto_approve(p_id uuid) returns boolean
language plpgsql security definer set search_path = public as $$
declare r record; last_end date; exp timestamptz; chk record;
begin
  select * into r from public.school_receipts where id = p_id for update;
  if not found or r.status <> 'pending' or r.round_ids is null or cardinality(r.round_ids) = 0 then return false; end if;
  select * into chk from public.bs_registry_check2(r.receipt_no, r.group_name);
  if chk.reason <> 'ok' then
    update public.school_receipts set admin_note = 'بانتظار المراجعة: ' ||
      case chk.reason when 'arrears' then 'التلميذ في قائمة التأخر في الدفع'
                      when 'not_in_registry' then 'رقم الوصل غير موجود في برنامج المدرسة'
                      when 'group_mismatch' then 'الوصل مسجل في فوج آخر'
                      when 'arrears_not_synced' then 'قائمة التأخر لم تُحدَّث (الجسر متوقف؟)'
                      else chk.reason end
     where id = p_id;
    return false;
  end if;
  select max(ends_on) into last_end from public.school_rounds where id = any(r.round_ids);
  exp := ((last_end + 1)::timestamp at time zone 'Africa/Algiers');
  perform set_config('app.trusted_update','true',true);  -- allowed by protect_sensitive_user_columns
  update public.users set has_active_subscription = true,
         subscription_expires_at = greatest(coalesce(subscription_expires_at, now()), exp)
   where auth_user_id::text = r.auth_uid::text;
  update public.school_receipts set status = 'approved', round_id = r.round_ids[1], expires_at = exp,
         verified_amount = chk.reg_amount, reviewed_at = now(),
         admin_note = 'تأكيد آلي (الوصل في برنامج المدرسة، ولا تأخر في الدفع) — الجولة ' || coalesce(r.req_round_no::text,'?')
   where id = p_id;
  return true;
end $$;
revoke all on function public.bs_try_auto_approve(uuid) from public, anon, authenticated;
