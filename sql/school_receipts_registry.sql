-- ============================================================
-- Registry of the real receipts printed by the school software (oEcole3, OptimIT)
-- Filled by the bridge on the school PC (bridge/oecole-bridge.ps1).
-- A student receipt opens the subscription automatically ONLY if its number is
-- found here, in the same group, with an amount >= the price of the paid rounds.
-- Run ONCE in Supabase SQL Editor (project exouvznkkgptvgqanawf),
-- BEFORE sql/school_receipts_auto.sql.
-- ============================================================
create extension if not exists pgcrypto with schema extensions;

-- Normalised receipt number: digits/letters only, upper case, without a "N°/No" prefix
-- and without leading zeros ("Nº 000123" == "123")
create or replace function public.bs_receipt_key(p text) returns text
language sql immutable as $$
  select nullif(ltrim(regexp_replace(upper(regexp_replace(coalesce(p,''), '[^0-9A-Za-z]', '', 'g')), '^NO?(?=[0-9])', ''), '0'), '')
$$;

-- Normalised group name for comparisons
create or replace function public.bs_group_key(p text) returns text
language sql immutable as $$
  select lower(regexp_replace(trim(coalesce(p,'')), '\s+', ' ', 'g'))
$$;

create table if not exists public.school_receipts_registry (
  receipt_no      text primary key,              -- "Reference" in oEcole (رقم الوصل)
  receipt_key     text generated always as (public.bs_receipt_key(receipt_no)) stored,
  student_name    text,
  group_name      text,                          -- group as written in oEcole
  amount          int not null,
  paid_on         date,
  rotation_number int,                           -- round number in oEcole (if any)
  source          text not null default 'oEcole3',
  source_id       bigint,                        -- PaiementStudent.Id in oEcole
  deleted_at      timestamptz,                   -- payment removed in oEcole
  pushed_at       timestamptz not null default now()
);
create index if not exists school_receipts_registry_key on public.school_receipts_registry (receipt_key);
create index if not exists school_receipts_registry_src on public.school_receipts_registry (source, source_id);
alter table public.school_receipts_registry enable row level security;
drop policy if exists srr_teacher_read on public.school_receipts_registry;
create policy srr_teacher_read on public.school_receipts_registry for select to authenticated using (public.bs_is_teacher());
-- no insert/update policy: only the bridge RPC below writes here

-- oEcole group name -> platform group name (only needed when the names differ)
create table if not exists public.school_group_map (
  oecole_group   text primary key,
  platform_group text not null
);
alter table public.school_group_map enable row level security;
drop policy if exists sgm_teacher on public.school_group_map;
create policy sgm_teacher on public.school_group_map for all to authenticated
  using (public.bs_is_teacher()) with check (public.bs_is_teacher());

-- Does the registry group (oEcole) correspond to the platform group?
create or replace function public.bs_same_group(p_registry_group text, p_platform_group text) returns boolean
language sql stable security definer set search_path = public as $$
  select public.bs_group_key(p_registry_group) = public.bs_group_key(p_platform_group)
      or exists(select 1 from public.school_group_map m
                 where public.bs_group_key(m.oecole_group) = public.bs_group_key(p_registry_group)
                   and public.bs_group_key(m.platform_group) = public.bs_group_key(p_platform_group));
$$;

-- Secret tokens of the bridge (only the sha256 is kept)
create table if not exists public.school_bridge_tokens (
  token_hash   text primary key,
  label        text,
  created_at   timestamptz default now(),
  last_used_at timestamptz,
  last_count   int
);
alter table public.school_bridge_tokens enable row level security;  -- no policy: not readable by clients

-- Teacher creates a token for the school PC; the clear token is shown only once
create or replace function public.bs_create_bridge_token(p_label text default 'school-pc')
returns json language plpgsql security definer set search_path = public, extensions as $$
declare t text;
begin
  if not public.bs_is_teacher() then return json_build_object('ok',false,'error','forbidden'); end if;
  t := encode(extensions.gen_random_bytes(32), 'hex');
  insert into public.school_bridge_tokens(token_hash, label) values (encode(extensions.digest(t, 'sha256'), 'hex'), p_label);
  return json_build_object('ok',true,'token',t);
end $$;
grant execute on function public.bs_create_bridge_token(text) to authenticated;

-- Pending receipts remember what the student asked for, so they can be approved later
alter table public.school_receipts add column if not exists req_round_no int;
alter table public.school_receipts add column if not exists req_rounds int;
alter table public.school_receipts add column if not exists verified_amount int;

-- Check a receipt against the registry. Returns 'ok' or the reason it stays pending.
create or replace function public.bs_registry_check(p_receipt_no text, p_group text, p_need int, out reason text, out reg_amount int)
language plpgsql stable security definer set search_path = public as $$
declare g record;
begin
  reason := 'not_in_registry'; reg_amount := null;
  for g in select * from public.school_receipts_registry
            where receipt_key = public.bs_receipt_key(p_receipt_no) and deleted_at is null
            order by amount desc loop
    if not public.bs_same_group(g.group_name, p_group) then
      if reason = 'not_in_registry' then reason := 'group_mismatch'; end if;
      continue;
    end if;
    reg_amount := greatest(coalesce(reg_amount, 0), g.amount);
    if p_need is null then reason := 'no_min_amount'; continue; end if;   -- round price not set: teacher decides
    if g.amount >= p_need then reason := 'ok'; return; end if;
    reason := 'amount_too_low';
  end loop;
end $$;

-- Approve a PENDING receipt if it is now confirmed by the registry. Returns true if approved.
create or replace function public.bs_try_auto_approve(p_id uuid) returns boolean
language plpgsql security definer set search_path = public as $$
declare r record; need int; nulls int; last_end date; exp timestamptz; chk record;
begin
  select * into r from public.school_receipts where id = p_id for update;
  if not found or r.status <> 'pending' or r.round_ids is null or cardinality(r.round_ids) = 0 then return false; end if;
  select max(ends_on), sum(min_amount), count(*) filter (where min_amount is null)
    into last_end, need, nulls from public.school_rounds where id = any(r.round_ids);
  if nulls > 0 then need := null; end if;
  select * into chk from public.bs_registry_check(r.receipt_no, r.group_name, need);
  if chk.reason <> 'ok' then
    update public.school_receipts set admin_note = 'بانتظار المراجعة: ' || chk.reason where id = p_id;
    return false;
  end if;
  exp := ((last_end + 1)::timestamp at time zone 'Africa/Algiers');
  perform set_config('app.trusted_update','true',true);  -- allowed by protect_sensitive_user_columns
  update public.users set has_active_subscription = true,
         subscription_expires_at = greatest(coalesce(subscription_expires_at, now()), exp)
   where auth_user_id::text = r.auth_uid::text;
  update public.school_receipts set status = 'approved', round_id = r.round_ids[1], expires_at = exp,
         verified_amount = chk.reg_amount, reviewed_at = now(),
         admin_note = 'تأكيد آلي (مطابق لسجل البرنامج) — الجولة ' || coalesce(r.req_round_no::text,'?')
   where id = p_id;
  return true;
end $$;
revoke all on function public.bs_try_auto_approve(uuid) from public, anon, authenticated;
revoke all on function public.bs_registry_check(text,text,int) from public, anon, authenticated;

-- Called by the bridge on the school PC (anon key + secret token).
-- p_rows: [{receipt_no, student_name, group_name, amount, paid_on, rotation_number, source_id}, ...]
-- p_window_from: if set, the rows are ALL the payments of oEcole since that date:
--   registry rows of that period missing from the list are marked deleted.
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

  insert into public.school_receipts_registry as t (receipt_no, student_name, group_name, amount, paid_on, rotation_number, source_id, deleted_at, pushed_at)
  select distinct on (trim(x->>'receipt_no'))
         trim(x->>'receipt_no'), nullif(trim(x->>'student_name'),''), nullif(trim(x->>'group_name'),''),
         round((x->>'amount')::numeric)::int, (x->>'paid_on')::date,
         nullif(x->>'rotation_number','')::int, nullif(x->>'source_id','')::bigint, null, now()
    from jsonb_array_elements(p_rows) x
   where public.bs_receipt_key(x->>'receipt_no') is not null and (x->>'amount') is not null
   order by trim(x->>'receipt_no'), (x->>'source_id')::bigint desc nulls last
  on conflict (receipt_no) do update set
    student_name = excluded.student_name, group_name = excluded.group_name, amount = excluded.amount,
    paid_on = excluded.paid_on, rotation_number = excluded.rotation_number, source_id = excluded.source_id,
    deleted_at = null, pushed_at = now()
  where (t.student_name, t.group_name, t.amount, t.paid_on, t.rotation_number, t.source_id, t.deleted_at)
        is distinct from (excluded.student_name, excluded.group_name, excluded.amount, excluded.paid_on, excluded.rotation_number, excluded.source_id, null::timestamptz);
  get diagnostics n = row_count;

  if p_window_from is not null then
    update public.school_receipts_registry r set deleted_at = now()
     where r.source = 'oEcole3' and r.deleted_at is null and r.paid_on >= p_window_from
       and not exists(select 1 from jsonb_array_elements(p_rows) x where trim(x->>'receipt_no') = r.receipt_no);
    get diagnostics d = row_count;
  end if;

  -- receipts sent by students before the payment reached the registry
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
