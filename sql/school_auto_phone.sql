-- ============================================================
-- Automatic opening WITHOUT any request from the student.
-- When the bridge pushes a payment from oEcole3, the platform account whose phone
-- number equals the student's phone (or, if none, his parent's phone when exactly one
-- account has it) gets the subscription until the end of the paid round.
-- Same safety rule as the receipts: nothing opens if the student is in oEcole's
-- late-payment list, or if that list was not refreshed in the last 30 minutes.
-- Phones are compared on their last 9 digits (0770..., +213770..., 213770... are the same).
-- Run ONCE in Supabase SQL Editor (project exouvznkkgptvgqanawf), AFTER
-- sql/school_receipts_registry.sql, sql/school_arrears.sql and sql/school_receipts_auto.sql.
-- ============================================================

alter table public.school_receipts_registry add column if not exists student_phones text[];
alter table public.school_receipts_registry add column if not exists parent_phones text[];

create or replace function public.bs_phone_key(p text) returns text
language sql immutable as $$
  select case when length(d) >= 9 then right(d, 9) end
    from (select regexp_replace(coalesce(p,''), '[^0-9]', '', 'g') d) x
$$;

-- one line per payment opened automatically (also stops it from being applied twice)
create table if not exists public.school_auto_opens (
  receipt_no  text primary key,
  auth_uid    text,
  student     text,
  via         text,               -- 'student_phone' | 'parent_phone' | 'no_account' | 'ambiguous' | 'expired'
  expires_at  timestamptz,
  created_at  timestamptz not null default now()
);
alter table public.school_auto_opens enable row level security;
drop policy if exists sao_teacher_read on public.school_auto_opens;
create policy sao_teacher_read on public.school_auto_opens for select to authenticated using (public.bs_is_teacher());

create or replace function public.bs_auto_open_from_registry() returns int
language plpgsql security definer set search_path = public as $$
declare g record; last_sync timestamptz; uids text[]; how text; exp timestamptz; rend date; n int := 0; u text;
begin
  select value into last_sync from public.school_bridge_state where key = 'arrears_synced_at';
  if last_sync is null or last_sync < now() - interval '30 minutes' then return 0; end if;

  for g in select r.* from public.school_receipts_registry r
            where r.deleted_at is null and r.paid_on >= current_date - 60
              and (coalesce(cardinality(r.student_phones),0) > 0 or coalesce(cardinality(r.parent_phones),0) > 0)
              and not exists(select 1 from public.school_auto_opens o where o.receipt_no = r.receipt_no and o.via in ('student_phone','parent_phone','expired'))
  loop
    -- late payment: not now (it will be retried on the next sync, when the delay is cleared)
    if exists(select 1 from public.school_arrears a
               where (g.student_id is not null and a.stu_id = g.student_id)
                  or (g.student_id is null and g.student_code is not null and a.code = g.student_code)) then
      continue;
    end if;

    how := 'student_phone';
    select array_agg(distinct x.auth_user_id::text) into uids from public.users x
     where coalesce(x.is_teacher,false) = false and public.bs_phone_key(x.phone) is not null
       and public.bs_phone_key(x.phone) in (select public.bs_phone_key(t) from unnest(g.student_phones) t);
    if coalesce(cardinality(uids),0) = 0 then
      how := 'parent_phone';
      select array_agg(distinct x.auth_user_id::text) into uids from public.users x
       where coalesce(x.is_teacher,false) = false and public.bs_phone_key(x.phone) is not null
         and public.bs_phone_key(x.phone) in (select public.bs_phone_key(t) from unnest(g.parent_phones) t);
      if coalesce(cardinality(uids),0) > 1 then   -- a parent phone shared by several accounts (brothers): do not guess
        insert into public.school_auto_opens(receipt_no, student, via) values (g.receipt_no, g.student_name, 'ambiguous')
        on conflict (receipt_no) do update set via = 'ambiguous', created_at = now();
        continue;
      end if;
    end if;
    if coalesce(cardinality(uids),0) = 0 then
      insert into public.school_auto_opens(receipt_no, student, via) values (g.receipt_no, g.student_name, 'no_account')
      on conflict (receipt_no) do update set via = 'no_account', created_at = now();
      continue;
    end if;

    -- until the end of the paid round of that group, otherwise 30 days after the payment
    select max(r.ends_on) into rend from public.school_rounds r
     where r.round_no = g.rotation_number and public.bs_same_group(g.group_name, r.group_name)
       and r.starts_on >= g.paid_on - 60;
    exp := case when rend is not null then ((rend + 1)::timestamp at time zone 'Africa/Algiers')
                else ((g.paid_on + 30)::timestamp at time zone 'Africa/Algiers') end;
    if exp <= now() then
      insert into public.school_auto_opens(receipt_no, student, via, expires_at) values (g.receipt_no, g.student_name, 'expired', exp)
      on conflict (receipt_no) do update set via = 'expired', expires_at = exp, created_at = now();
      continue;
    end if;

    perform set_config('app.trusted_update','true',true);
    foreach u in array uids loop
      update public.users set has_active_subscription = true,
             subscription_expires_at = greatest(coalesce(subscription_expires_at, now()), exp)
       where auth_user_id::text = u;
    end loop;
    insert into public.school_auto_opens(receipt_no, auth_uid, student, via, expires_at)
    values (g.receipt_no, array_to_string(uids, ','), g.student_name, how, exp)
    on conflict (receipt_no) do update set auth_uid = excluded.auth_uid, via = excluded.via, expires_at = excluded.expires_at, created_at = now();
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function public.bs_auto_open_from_registry() from public, anon, authenticated;

-- The receipts push now also stores the phones and opens the matching accounts
create or replace function public.bridge_push_receipts(p_token text, p_rows jsonb, p_window_from date default null)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare th text; n int := 0; d int := 0; a int := 0; o int := 0; pid uuid;
begin
  th := encode(extensions.digest(coalesce(p_token,''), 'sha256'), 'hex');
  if not exists(select 1 from public.school_bridge_tokens where token_hash = th) then
    return json_build_object('ok',false,'error','bad_token');
  end if;
  if jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) > 5000 then
    return json_build_object('ok',false,'error','bad_rows');
  end if;

  insert into public.school_receipts_registry as t (receipt_no, student_name, group_name, amount, paid_on, rotation_number, source_id,
         student_id, student_code, student_phones, parent_phones, deleted_at, pushed_at)
  select distinct on (trim(x->>'receipt_no'))
         trim(x->>'receipt_no'), nullif(trim(x->>'student_name'),''), nullif(trim(x->>'group_name'),''),
         round((x->>'amount')::numeric)::int, (x->>'paid_on')::date,
         nullif(x->>'rotation_number','')::int, nullif(x->>'source_id','')::bigint,
         nullif(x->>'student_id','')::bigint, nullif(trim(x->>'student_code'),''),
         case when jsonb_typeof(x->'student_phones') = 'array' then array(select jsonb_array_elements_text(x->'student_phones')) end,
         case when jsonb_typeof(x->'parent_phones') = 'array' then array(select jsonb_array_elements_text(x->'parent_phones')) end,
         null, now()
    from jsonb_array_elements(p_rows) x
   where public.bs_receipt_key(x->>'receipt_no') is not null and (x->>'amount') is not null
   order by trim(x->>'receipt_no'), (x->>'source_id')::bigint desc nulls last
  on conflict (receipt_no) do update set
    student_name = excluded.student_name, group_name = excluded.group_name, amount = excluded.amount,
    paid_on = excluded.paid_on, rotation_number = excluded.rotation_number, source_id = excluded.source_id,
    student_id = excluded.student_id, student_code = excluded.student_code,
    student_phones = excluded.student_phones, parent_phones = excluded.parent_phones, deleted_at = null, pushed_at = now()
  where (t.student_name, t.group_name, t.amount, t.paid_on, t.rotation_number, t.source_id, t.student_id, t.student_code,
         t.student_phones, t.parent_phones, t.deleted_at)
        is distinct from (excluded.student_name, excluded.group_name, excluded.amount, excluded.paid_on, excluded.rotation_number,
                          excluded.source_id, excluded.student_id, excluded.student_code,
                          excluded.student_phones, excluded.parent_phones, null::timestamptz);
  get diagnostics n = row_count;

  if p_window_from is not null then
    update public.school_receipts_registry r set deleted_at = now()
     where r.source = 'oEcole3' and r.deleted_at is null and r.paid_on >= p_window_from
       and not exists(select 1 from jsonb_array_elements(p_rows) x where trim(x->>'receipt_no') = r.receipt_no);
    get diagnostics d = row_count;
  end if;

  for pid in select s.id from public.school_receipts s
              where s.status = 'pending' and s.created_at > now() - interval '60 days'
                and exists(select 1 from public.school_receipts_registry g
                            where g.receipt_key = public.bs_receipt_key(s.receipt_no) and g.deleted_at is null) loop
    if public.bs_try_auto_approve(pid) then a := a + 1; end if;
  end loop;

  o := public.bs_auto_open_from_registry();

  update public.school_bridge_tokens set last_used_at = now(), last_count = jsonb_array_length(p_rows) where token_hash = th;
  return json_build_object('ok',true,'upserted',n,'deleted',d,'approved',a,'opened',o);
end $$;
revoke all on function public.bridge_push_receipts(text,jsonb,date) from public;
grant execute on function public.bridge_push_receipts(text,jsonb,date) to anon, authenticated;

-- Teacher view: what was opened automatically, and who could not be matched
create or replace view public.school_auto_opens_report with (security_invoker = true) as
select o.created_at, o.student, o.via, o.expires_at, r.group_name, r.rotation_number, r.amount, o.receipt_no
  from public.school_auto_opens o left join public.school_receipts_registry r on r.receipt_no = o.receipt_no
 order by o.created_at desc;
