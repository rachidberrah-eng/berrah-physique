-- ============================================================
-- A receipt typed by a student opens the subscription automatically ONLY if it belongs to him:
-- the receipt's student in oEcole must have the same phone (student or parent phone)
-- OR the same name (same words, any order) as the platform account.
-- Otherwise the receipt stays 'pending' with the note "الوصل باسم تلميذ آخر" for the teacher.
-- Run ONCE in Supabase SQL Editor AFTER sql/school_auto_phone.sql.
-- ============================================================

-- name key: Arabic letters unified, words sorted (so "براح جنة" = "جنة براح")
create or replace function public.bs_name_key(p text) returns text
language sql immutable as $$
  select string_agg(w, ' ' order by w) from (
    select w from regexp_split_to_table(
      translate(lower(regexp_replace(regexp_replace(coalesce(p,''), '[\u064B-\u065F\u0670\u0640]', '', 'g'), '[^ء-يa-zA-Z ]', ' ', 'g')), 'أإآةىؤئ', 'اااهيوي'), '\s+') w
    where w <> '') x
$$;

-- does the registry receipt belong to this platform account?
create or replace function public.bs_receipt_owner_ok(p_receipt_no text, p_auth_uid text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists(
    select 1 from public.school_receipts_registry g, public.users u
     where g.receipt_key = public.bs_receipt_key(p_receipt_no) and g.deleted_at is null
       and u.auth_user_id::text = p_auth_uid
       and (
         (public.bs_phone_key(u.phone) is not null and public.bs_phone_key(u.phone) in (
            select public.bs_phone_key(t) from unnest(coalesce(g.student_phones,'{}') || coalesce(g.parent_phones,'{}')) t))
         or (public.bs_name_key(g.student_name) is not null and public.bs_name_key(g.student_name) =
             public.bs_name_key(coalesce(u.name,'') || ' ' || coalesce(u.lastname,'')))
       ))
$$;
revoke all on function public.bs_receipt_owner_ok(text,text) from public, anon, authenticated;

-- Approve a PENDING receipt if it passes the rule AND belongs to the student. Returns true if approved.
create or replace function public.bs_try_auto_approve(p_id uuid) returns boolean
language plpgsql security definer set search_path = public as $$
declare r record; last_end date; exp timestamptz; chk record;
begin
  select * into r from public.school_receipts where id = p_id for update;
  if not found or r.status <> 'pending' or r.round_ids is null or cardinality(r.round_ids) = 0 then return false; end if;
  select * into chk from public.bs_registry_check2(r.receipt_no, r.group_name);
  if chk.reason = 'ok' and not public.bs_receipt_owner_ok(r.receipt_no, r.auth_uid::text) then
    chk.reason := 'other_student';
  end if;
  if chk.reason <> 'ok' then
    update public.school_receipts set admin_note = 'بانتظار المراجعة: ' ||
      case chk.reason when 'arrears' then 'التلميذ في قائمة التأخر في الدفع'
                      when 'not_in_registry' then 'رقم الوصل غير موجود في برنامج المدرسة'
                      when 'group_mismatch' then 'الوصل مسجل في فوج آخر'
                      when 'arrears_not_synced' then 'قائمة التأخر لم تُحدَّث (الجسر متوقف؟)'
                      when 'other_student' then 'الوصل باسم تلميذ آخر (الاسم والهاتف لا يطابقان الحساب)'
                      else chk.reason end
     where id = p_id;
    return false;
  end if;
  select max(ends_on) into last_end from public.school_rounds where id = any(r.round_ids);
  exp := ((last_end + 1)::timestamp at time zone 'Africa/Algiers');
  perform set_config('app.trusted_update','true',true);
  update public.users set has_active_subscription = true,
         subscription_expires_at = greatest(coalesce(subscription_expires_at, now()), exp)
   where auth_user_id::text = r.auth_uid::text;
  update public.school_receipts set status = 'approved', round_id = r.round_ids[1], expires_at = exp,
         verified_amount = chk.reg_amount, reviewed_at = now(),
         admin_note = 'تأكيد آلي (الوصل في برنامج المدرسة باسم التلميذ، ولا تأخر في الدفع) — الجولة ' || coalesce(r.req_round_no::text,'?')
   where id = p_id;
  return true;
end $$;
revoke all on function public.bs_try_auto_approve(uuid) from public, anon, authenticated;

-- Teacher check: receipts already approved automatically that do NOT belong to the account
create or replace view public.school_receipts_suspect with (security_invoker = true) as
select s.id, s.created_at, s.receipt_no, s.student_name as account_name, s.phone as account_phone,
       g.student_name as receipt_owner, s.group_name, s.expires_at
  from public.school_receipts s
  join public.school_receipts_registry g on g.receipt_key = public.bs_receipt_key(s.receipt_no) and g.deleted_at is null
 where s.status = 'approved' and s.admin_note like 'تأكيد آلي%'
   and not public.bs_receipt_owner_ok(s.receipt_no, s.auth_uid::text)
 order by s.created_at desc;
