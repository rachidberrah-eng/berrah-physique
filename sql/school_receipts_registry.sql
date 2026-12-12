-- ============================================================
-- Registry of the real receipts printed by the school software (oEcole3, OptimIT)
-- Filled by the bridge on the school PC (bridge/oecole-bridge.ps1).
-- A student receipt opens the subscription automatically ONLY if its number is
-- found here, in the same group, and the student has no late payment (sql/school_arrears.sql).
-- Run ONCE in Supabase SQL Editor (project exouvznkkgptvgqanawf), in this order:
--   sql/school_receipts_registry.sql -> sql/school_arrears.sql -> sql/school_receipts_auto.sql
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

-- The auto-approval rule (bs_try_auto_approve) and the bridge RPCs are in sql/school_arrears.sql.
