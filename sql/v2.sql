-- Berrah Circuit licensing v2: accounts, server-set trial, keys, devices, signed licences.
-- New tables only (prefix circuit_); no existing berrah.app table is changed.
-- Core logic lives in circuit_srv_* functions callable only by service_role (the circuit-licence edge function,
-- which also holds the Ed25519 signing key in Vault). The teacher's admin functions check his auth uid.
begin;

-- backup of the v1 tables created on 2026-12-30 (empty), then remove v1
do $$ begin
  if to_regclass('public.circuit_licenses') is not null then
    execute 'create table if not exists public.circuit_bak_v1_licenses as table public.circuit_licenses';
    execute 'create table if not exists public.circuit_bak_v1_activations as table public.circuit_activations';
    execute 'alter table public.circuit_bak_v1_licenses enable row level security';
    execute 'alter table public.circuit_bak_v1_activations enable row level security';
  end if;
end $$;
drop function if exists public.circuit_activate(text, text, text, boolean);
drop function if exists public.circuit_key_create(text, text, text, int);
drop function if exists public.circuit_keys_list();
drop function if exists public.circuit_key_action(bigint, text, int);
drop function if exists public.circuit_is_teacher();
drop table if exists public.circuit_activations;
drop table if exists public.circuit_licenses;

create table if not exists public.circuit_settings (
  id int primary key default 1 check (id = 1),
  enforce boolean not null default false,       -- false: free for everyone, no sign-in
  trial_days int not null default 14,
  max_devices int not null default 2,
  updated_at timestamptz not null default now()
);
insert into public.circuit_settings (id) values (1) on conflict do nothing;

create table if not exists public.circuit_accounts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  trial_start timestamptz,
  trial_end timestamptz,
  blocked boolean not null default false,
  created_at timestamptz not null default now(),
  last_seen timestamptz
);

create table if not exists public.circuit_keys (
  id bigint generated always as identity primary key,
  license_key text not null unique,
  holder text not null,
  phone text,
  note text,
  months int not null default 12 check (months between 1 and 60),
  revoked boolean not null default false,
  created_at timestamptz not null default now(),
  used_by uuid references auth.users(id) on delete set null,
  used_at timestamptz,
  starts_at timestamptz,
  ends_at timestamptz
);
create index if not exists circuit_keys_used_by on public.circuit_keys(used_by);

create table if not exists public.circuit_devices (
  user_id uuid not null references auth.users(id) on delete cascade,
  device_id text not null check (length(device_id) between 16 and 100),
  name text,
  platform text,
  secret_hash text,                -- sha256 of the device secret; null once the device is removed
  created_at timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  removed_at timestamptz,
  primary key (user_id, device_id)
);

create table if not exists public.circuit_attempts (
  id bigint generated always as identity primary key,
  user_id uuid,
  ip text,
  ok boolean not null,
  at timestamptz not null default now()
);
create index if not exists circuit_attempts_at on public.circuit_attempts(at);

create table if not exists public.circuit_removals (
  user_id uuid not null,
  device_id text not null,
  at timestamptz not null default now()
);

create table if not exists public.circuit_links (
  code text primary key,
  secret_hash text not null,
  device_id text not null,
  device_name text,
  platform text,
  user_id uuid,
  created_at timestamptz not null default now(),
  approved_at timestamptz,
  consumed boolean not null default false
);

do $$ declare t text; begin
  foreach t in array array['circuit_settings','circuit_accounts','circuit_keys','circuit_devices','circuit_attempts','circuit_removals','circuit_links'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;

-- ---------- helpers ----------
create or replace function public.circuit_sha(t text) returns text
language sql immutable set search_path = public, extensions as $$ select encode(extensions.digest(t, 'sha256'), 'hex') $$;

create or replace function public.circuit_rand(n int) returns text  -- n chars, no 0/O/1/I
language plpgsql volatile set search_path = public, extensions as $$
declare a text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; b bytea := extensions.gen_random_bytes(n); r text := ''; i int;
begin for i in 0..n-1 loop r := r || substr(a, (get_byte(b, i) % 32) + 1, 1); end loop; return r; end $$;

create or replace function public.circuit_paid_until(p_uid uuid) returns timestamptz
language sql stable set search_path = public as $$
  select max(ends_at) from public.circuit_keys where used_by = p_uid and not revoked
$$;

-- the licence content (unsigned); the edge function signs it
create or replace function public.circuit_payload(p_uid uuid, p_device text) returns jsonb
language plpgsql volatile set search_path = public as $$
declare a public.circuit_accounts; s public.circuit_settings; paid timestamptz; plan text; exp timestamptz;
        who text; t timestamptz := now();
begin
  select * into s from public.circuit_settings where id = 1;
  select * into a from public.circuit_accounts where user_id = p_uid;
  if a.blocked then return jsonb_build_object('ok', false, 'error', 'blocked'); end if;
  paid := public.circuit_paid_until(p_uid);
  if paid is not null and paid > t then plan := 'paid'; exp := paid;
  else
    if a.trial_start is null then
      update public.circuit_accounts set trial_start = t, trial_end = t + make_interval(days => s.trial_days)
      where user_id = p_uid returning * into a;
    end if;
    if a.trial_end > t then plan := 'trial'; exp := a.trial_end;
    else plan := 'expired'; exp := greatest(a.trial_end, coalesce(paid, a.trial_end)); end if;
  end if;
  update public.circuit_accounts set last_seen = t where user_id = p_uid;
  select coalesce(nullif(u.raw_user_meta_data->>'full_name', ''), nullif(u.raw_user_meta_data->>'name', ''),
                  case when u.email like '%@berrah-physique.netlify.app' then split_part(u.email, '@', 1) else u.email end)
    into who from auth.users u where u.id = p_uid;
  return jsonb_build_object('ok', true, 'lic', jsonb_build_object(
    'v', 1, 'typ', 'lic', 'uid', p_uid, 'who', coalesce(who, ''), 'dev', p_device, 'plan', plan,
    'exp', floor(extract(epoch from exp) * 1000)::bigint,
    'iat', floor(extract(epoch from t) * 1000)::bigint,
    'chk', floor(extract(epoch from t + interval '30 days') * 1000)::bigint,
    'hard', floor(extract(epoch from t + interval '45 days') * 1000)::bigint));
end $$;

-- register (or re-use) a device for the account and give it a fresh secret
create or replace function public.circuit_bind_device(p_uid uuid, p_device text, p_name text, p_platform text) returns jsonb
language plpgsql volatile set search_path = public as $$
declare s public.circuit_settings; n int; sec text := public.circuit_rand(32) || public.circuit_rand(32);
begin
  if p_device is null or length(p_device) not between 16 and 100 then return jsonb_build_object('ok', false, 'error', 'bad_device'); end if;
  select * into s from public.circuit_settings where id = 1;
  insert into public.circuit_accounts (user_id) values (p_uid) on conflict do nothing;
  if (select blocked from public.circuit_accounts where user_id = p_uid) then return jsonb_build_object('ok', false, 'error', 'blocked'); end if;
  perform 1 from public.circuit_accounts where user_id = p_uid for update;   -- serialise device binding per account
  if not exists (select 1 from public.circuit_devices where user_id = p_uid and device_id = p_device and removed_at is null) then
    select count(*) into n from public.circuit_devices where user_id = p_uid and removed_at is null;
    if n >= s.max_devices then
      return jsonb_build_object('ok', false, 'error', 'too_many_devices', 'devices', (
        select jsonb_agg(jsonb_build_object('id', device_id, 'name', name, 'seen', last_seen) order by last_seen)
        from public.circuit_devices where user_id = p_uid and removed_at is null));
    end if;
  end if;
  insert into public.circuit_devices (user_id, device_id, name, platform, secret_hash)
  values (p_uid, p_device, left(coalesce(p_name, ''), 80), left(coalesce(p_platform, ''), 20), public.circuit_sha(sec))
  on conflict (user_id, device_id) do update set secret_hash = excluded.secret_hash, name = excluded.name,
    platform = excluded.platform, last_seen = now(), removed_at = null;
  return jsonb_build_object('ok', true, 'secret', sec);
end $$;

-- ---------- service-role entry points (edge function) ----------
-- first sign-in on a device (web: Supabase session)
create or replace function public.circuit_srv_signin(p_uid uuid, p_device text, p_name text, p_platform text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare b jsonb; p jsonb;
begin
  b := public.circuit_bind_device(p_uid, p_device, p_name, p_platform);
  if not (b->>'ok')::boolean then return b; end if;
  p := public.circuit_payload(p_uid, p_device);
  if not (p->>'ok')::boolean then return p; end if;
  return p || jsonb_build_object('secret', b->>'secret');
end $$;

-- device credentials -> account id, or null
create or replace function public.circuit_device_user(p_device text, p_secret text) returns uuid
language sql stable set search_path = public as $$
  select user_id from public.circuit_devices
  where device_id = p_device and removed_at is null and secret_hash = public.circuit_sha(coalesce(p_secret, ''))
  limit 1
$$;

create or replace function public.circuit_srv_refresh(p_device text, p_secret text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare u uuid := public.circuit_device_user(p_device, p_secret);
begin
  if u is null then return jsonb_build_object('ok', false, 'error', 'device_removed'); end if;
  update public.circuit_devices set last_seen = now() where user_id = u and device_id = p_device;
  return public.circuit_payload(u, p_device);
end $$;

create or replace function public.circuit_srv_activate(p_device text, p_secret text, p_key text, p_ip text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare u uuid := public.circuit_device_user(p_device, p_secret); k public.circuit_keys; st timestamptz; err text;
begin
  if u is null then return jsonb_build_object('ok', false, 'error', 'device_removed'); end if;
  if (select count(*) from public.circuit_attempts where user_id = u and not ok and at > now() - interval '1 hour') >= 5
     or (select count(*) from public.circuit_attempts where ip = p_ip and not ok and at > now() - interval '1 day') >= 20 then
    return jsonb_build_object('ok', false, 'error', 'too_many_attempts');
  end if;
  select * into k from public.circuit_keys where license_key = upper(regexp_replace(coalesce(p_key, ''), '\s', '', 'g')) for update;
  if not found then err := 'bad_key'; elsif k.revoked then err := 'revoked'; elsif k.used_by is not null and k.used_by <> u then err := 'key_used'; end if;
  if err is not null then
    insert into public.circuit_attempts (user_id, ip, ok) values (u, p_ip, false);
    return jsonb_build_object('ok', false, 'error', err);
  end if;
  if k.used_by is null then
    st := greatest(now(), coalesce(public.circuit_paid_until(u), now()));
    update public.circuit_keys set used_by = u, used_at = now(), starts_at = st, ends_at = st + make_interval(months => k.months)
    where id = k.id;
  end if;
  insert into public.circuit_attempts (user_id, ip, ok) values (u, p_ip, true);
  return public.circuit_payload(u, p_device);
end $$;

create or replace function public.circuit_srv_devices(p_device text, p_secret text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare u uuid := public.circuit_device_user(p_device, p_secret);
begin
  if u is null then return jsonb_build_object('ok', false, 'error', 'device_removed'); end if;
  return jsonb_build_object('ok', true,
    'removals_left', greatest(0, 2 - (select count(*) from public.circuit_removals where user_id = u and at > now() - interval '30 days'))::int,
    'devices', (select jsonb_agg(jsonb_build_object('id', device_id, 'name', name, 'platform', platform, 'since', created_at,
                                                   'seen', last_seen, 'me', device_id = p_device) order by created_at)
                from public.circuit_devices where user_id = u and removed_at is null));
end $$;

create or replace function public.circuit_srv_remove_device(p_device text, p_secret text, p_target text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare u uuid := public.circuit_device_user(p_device, p_secret);
begin
  if u is null then return jsonb_build_object('ok', false, 'error', 'device_removed'); end if;
  if (select count(*) from public.circuit_removals where user_id = u and at > now() - interval '30 days') >= 2 then
    return jsonb_build_object('ok', false, 'error', 'too_many_removals'); end if;
  update public.circuit_devices set removed_at = now(), secret_hash = null
  where user_id = u and device_id = p_target and removed_at is null;
  if not found then return jsonb_build_object('ok', false, 'error', 'no_device'); end if;
  insert into public.circuit_removals (user_id, device_id) values (u, p_target);
  return jsonb_build_object('ok', true);
end $$;

-- sign-in from Windows: the program shows a code, the teacher confirms it on berrah.app
create or replace function public.circuit_srv_link_start(p_device text, p_name text, p_platform text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c text; sec text := public.circuit_rand(32) || public.circuit_rand(32);
begin
  if p_device is null or length(p_device) not between 16 and 100 then return jsonb_build_object('ok', false, 'error', 'bad_device'); end if;
  delete from public.circuit_links where created_at < now() - interval '1 day';
  if (select count(*) from public.circuit_links where device_id = p_device and created_at > now() - interval '1 hour') >= 10 then
    return jsonb_build_object('ok', false, 'error', 'too_many_attempts'); end if;
  loop c := public.circuit_rand(8); exit when not exists (select 1 from public.circuit_links where code = c); end loop;
  insert into public.circuit_links (code, secret_hash, device_id, device_name, platform)
  values (c, public.circuit_sha(sec), p_device, left(coalesce(p_name, ''), 80), left(coalesce(p_platform, ''), 20));
  return jsonb_build_object('ok', true, 'code', c, 'secret', sec);
end $$;

create or replace function public.circuit_srv_link_poll(p_code text, p_secret text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare l public.circuit_links; r jsonb;
begin
  select * into l from public.circuit_links where code = upper(p_code) and secret_hash = public.circuit_sha(coalesce(p_secret, '')) for update;
  if not found or l.consumed or l.created_at < now() - interval '15 minutes' then return jsonb_build_object('ok', false, 'error', 'link_expired'); end if;
  if l.user_id is null then return jsonb_build_object('ok', false, 'error', 'pending'); end if;
  update public.circuit_links set consumed = true where code = l.code;
  r := public.circuit_srv_signin(l.user_id, l.device_id, l.device_name, l.platform);
  return r;
end $$;

-- called by the signed-in teacher on berrah.app/circuit-link (authenticated, not service role)
create or replace function public.circuit_link_approve(p_code text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare l public.circuit_links;
begin
  if auth.uid() is null then return jsonb_build_object('ok', false, 'error', 'login'); end if;
  select * into l from public.circuit_links where code = upper(trim(p_code)) for update;
  if not found or l.consumed or l.user_id is not null or l.created_at < now() - interval '15 minutes' then
    return jsonb_build_object('ok', false, 'error', 'link_expired'); end if;
  update public.circuit_links set user_id = auth.uid(), approved_at = now() where code = l.code;
  return jsonb_build_object('ok', true, 'device', l.device_name);
end $$;

-- public (no sign-in): is the subscription switched on?
create or replace function public.circuit_srv_policy() returns jsonb
language sql security definer set search_path = public as $$
  select jsonb_build_object('ok', true, 'pol', jsonb_build_object('v', 1, 'typ', 'pol', 'enforce', enforce,
    'iat', floor(extract(epoch from now()) * 1000)::bigint)) from public.circuit_settings where id = 1
$$;

-- signing key in Vault (service role only)
create or replace function public.circuit_srv_signing_key() returns text
language sql security definer set search_path = public, vault as $$
  select decrypted_secret from vault.decrypted_secrets where name = 'circuit_ed25519_private' limit 1
$$;
create or replace function public.circuit_srv_set_signing_key(p_jwk text) returns text
language plpgsql security definer set search_path = public, vault as $$
begin
  if exists (select 1 from vault.secrets where name = 'circuit_ed25519_private') then
    return (select decrypted_secret from vault.decrypted_secrets where name = 'circuit_ed25519_private' limit 1);
  end if;
  perform vault.create_secret(p_jwk, 'circuit_ed25519_private', 'Berrah Circuit licence signing key (Ed25519, JWK)');
  return p_jwk;
end $$;

-- ---------- admin (only the owner's account) ----------
create or replace function public.circuit_is_owner() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(auth.uid() = '45d021ec-fe65-4554-b772-81db4c886d89'::uuid, false)
$$;

create or replace function public.circuit_admin_overview() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.circuit_is_owner() then return jsonb_build_object('ok', false, 'error', 'not_owner'); end if;
  return jsonb_build_object('ok', true,
    'settings', (select to_jsonb(s) from public.circuit_settings s where id = 1),
    'keys', coalesce((select jsonb_agg(jsonb_build_object('id', k.id, 'key', k.license_key, 'holder', k.holder, 'phone', k.phone,
        'note', k.note, 'months', k.months, 'revoked', k.revoked, 'created', k.created_at, 'used_at', k.used_at,
        'starts', k.starts_at, 'ends', k.ends_at,
        'user', (select coalesce(u.raw_user_meta_data->>'full_name', u.email) from auth.users u where u.id = k.used_by))
        order by k.created_at desc) from public.circuit_keys k), '[]'::jsonb),
    'accounts', coalesce((select jsonb_agg(jsonb_build_object('uid', a.user_id,
        'who', coalesce(nullif(u.raw_user_meta_data->>'full_name', ''),
                        case when u.email like '%@berrah-physique.netlify.app' then split_part(u.email, '@', 1) else u.email end),
        'email', case when u.email like '%@berrah-physique.netlify.app' then null else u.email end,
        'trial_end', a.trial_end, 'paid_until', public.circuit_paid_until(a.user_id), 'blocked', a.blocked,
        'created', a.created_at, 'seen', a.last_seen,
        'devices', coalesce((select jsonb_agg(jsonb_build_object('id', d.device_id, 'name', d.name, 'platform', d.platform,
                     'since', d.created_at, 'seen', d.last_seen) order by d.created_at)
                   from public.circuit_devices d where d.user_id = a.user_id and d.removed_at is null), '[]'::jsonb))
        order by a.created_at desc)
      from public.circuit_accounts a join auth.users u on u.id = a.user_id), '[]'::jsonb));
end $$;

create or replace function public.circuit_admin_key_create(p_holder text, p_phone text, p_note text, p_months int default 12)
returns jsonb language plpgsql security definer set search_path = public as $$
declare k text;
begin
  if not public.circuit_is_owner() then return jsonb_build_object('ok', false, 'error', 'not_owner'); end if;
  if coalesce(trim(p_holder), '') = '' then return jsonb_build_object('ok', false, 'error', 'holder'); end if;
  loop
    k := public.circuit_rand(20);   -- 100 bits
    k := 'BC-' || substr(k,1,5) || '-' || substr(k,6,5) || '-' || substr(k,11,5) || '-' || substr(k,16,5);
    exit when not exists (select 1 from public.circuit_keys where license_key = k);
  end loop;
  insert into public.circuit_keys (license_key, holder, phone, note, months)
  values (k, trim(p_holder), nullif(trim(coalesce(p_phone, '')), ''), nullif(trim(coalesce(p_note, '')), ''), coalesce(p_months, 12));
  return jsonb_build_object('ok', true, 'key', k);
end $$;

-- 'extend' (+p_months), 'revoke', 'unrevoke'
create or replace function public.circuit_admin_key_action(p_id bigint, p_action text, p_months int default 12)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.circuit_is_owner() then return jsonb_build_object('ok', false, 'error', 'not_owner'); end if;
  if p_action = 'extend' then
    update public.circuit_keys set
      months = case when used_by is null then months + coalesce(p_months, 12) else months end,
      ends_at = case when used_by is null then null else greatest(ends_at, now()) + make_interval(months => coalesce(p_months, 12)) end
    where id = p_id;
  elsif p_action = 'revoke' then update public.circuit_keys set revoked = true where id = p_id;
  elsif p_action = 'unrevoke' then update public.circuit_keys set revoked = false where id = p_id;
  else return jsonb_build_object('ok', false, 'error', 'action'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- 'block', 'unblock', 'remove_device' (p_device)
create or replace function public.circuit_admin_account_action(p_uid uuid, p_action text, p_device text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.circuit_is_owner() then return jsonb_build_object('ok', false, 'error', 'not_owner'); end if;
  if p_action = 'block' then update public.circuit_accounts set blocked = true where user_id = p_uid;
  elsif p_action = 'unblock' then update public.circuit_accounts set blocked = false where user_id = p_uid;
  elsif p_action = 'remove_device' then
    update public.circuit_devices set removed_at = now(), secret_hash = null where user_id = p_uid and device_id = p_device and removed_at is null;
  else return jsonb_build_object('ok', false, 'error', 'action'); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.circuit_admin_set_enforce(p_on boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not public.circuit_is_owner() then return jsonb_build_object('ok', false, 'error', 'not_owner'); end if;
  update public.circuit_settings set enforce = p_on, updated_at = now() where id = 1;
  return jsonb_build_object('ok', true, 'enforce', p_on);
end $$;

-- ---------- grants ----------
do $$ declare f text; begin
  foreach f in array array[
    'circuit_sha(text)','circuit_rand(integer)','circuit_paid_until(uuid)','circuit_payload(uuid,text)',
    'circuit_bind_device(uuid,text,text,text)','circuit_device_user(text,text)',
    'circuit_srv_signin(uuid,text,text,text)','circuit_srv_refresh(text,text)','circuit_srv_activate(text,text,text,text)',
    'circuit_srv_devices(text,text)','circuit_srv_remove_device(text,text,text)','circuit_srv_link_start(text,text,text)',
    'circuit_srv_link_poll(text,text)','circuit_srv_policy()','circuit_srv_signing_key()','circuit_srv_set_signing_key(text)',
    'circuit_link_approve(text)','circuit_is_owner()','circuit_admin_overview()','circuit_admin_key_create(text,text,text,integer)',
    'circuit_admin_key_action(bigint,text,integer)','circuit_admin_account_action(uuid,text,text)','circuit_admin_set_enforce(boolean)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
  end loop;
  foreach f in array array[
    'circuit_srv_signin(uuid,text,text,text)','circuit_srv_refresh(text,text)','circuit_srv_activate(text,text,text,text)',
    'circuit_srv_devices(text,text)','circuit_srv_remove_device(text,text,text)','circuit_srv_link_start(text,text,text)',
    'circuit_srv_link_poll(text,text)','circuit_srv_policy()','circuit_srv_signing_key()','circuit_srv_set_signing_key(text)'] loop
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
  foreach f in array array[
    'circuit_link_approve(text)','circuit_admin_overview()','circuit_admin_key_create(text,text,text,integer)',
    'circuit_admin_key_action(bigint,text,integer)','circuit_admin_account_action(uuid,text,text)','circuit_admin_set_enforce(boolean)'] loop
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
commit;
