-- Berrah Circuit: annual licence keys (3000 DA / year, 2 devices per key, 14-day free trial handled in the app).
-- The year starts at the first activation. Keys are created by the teacher (is_teacher) from berrah.app/circuit-keys/.
begin;
create table if not exists public.circuit_licenses (
  id bigint generated always as identity primary key,
  license_key text not null unique,
  holder text not null,
  phone text,
  note text,
  months int not null default 12 check (months between 1 and 60),
  max_devices int not null default 2 check (max_devices between 1 and 10),
  expires_at timestamptz,             -- null until the first activation
  revoked boolean not null default false,
  created_at timestamptz not null default now()
);
create table if not exists public.circuit_activations (
  license_id bigint not null references public.circuit_licenses(id) on delete cascade,
  device_id text not null check (length(device_id) between 16 and 80),
  device_name text,
  activated_at timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  primary key (license_id, device_id)
);
alter table public.circuit_licenses enable row level security;
alter table public.circuit_activations enable row level security;
revoke all on public.circuit_licenses from anon, authenticated;
revoke all on public.circuit_activations from anon, authenticated;

create or replace function public.circuit_is_teacher() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.users u where u.auth_user_id = auth.uid() and coalesce(u.is_teacher, false));
$$;
revoke all on function public.circuit_is_teacher() from public, anon;

-- App side: activate this device, or re-check it (p_activate = false only checks, never adds a device).
create or replace function public.circuit_activate(p_key text, p_device text, p_device_name text, p_activate boolean default true)
returns jsonb language plpgsql security definer set search_path = public as $$
declare l public.circuit_licenses; n int;
begin
  select * into l from public.circuit_licenses where license_key = upper(trim(p_key));
  if not found then return jsonb_build_object('ok', false, 'error', 'bad_key'); end if;
  if l.revoked then return jsonb_build_object('ok', false, 'error', 'revoked'); end if;
  if l.expires_at is not null and l.expires_at < now() then
    return jsonb_build_object('ok', false, 'error', 'expired', 'expires', l.expires_at); end if;
  if p_device is null or length(p_device) not between 16 and 80 then
    return jsonb_build_object('ok', false, 'error', 'bad_device'); end if;
  if exists (select 1 from public.circuit_activations where license_id = l.id and device_id = p_device) then
    update public.circuit_activations set last_seen = now() where license_id = l.id and device_id = p_device;
  else
    if not p_activate then return jsonb_build_object('ok', false, 'error', 'device_removed'); end if;
    select count(*) into n from public.circuit_activations where license_id = l.id;
    if n >= l.max_devices then
      return jsonb_build_object('ok', false, 'error', 'too_many_devices', 'max', l.max_devices); end if;
    insert into public.circuit_activations (license_id, device_id, device_name)
    values (l.id, p_device, left(coalesce(p_device_name, ''), 80));
    if l.expires_at is null then
      update public.circuit_licenses set expires_at = now() + make_interval(months => l.months)
      where id = l.id returning * into l;
    end if;
  end if;
  return jsonb_build_object('ok', true, 'holder', l.holder, 'expires', l.expires_at);
end $$;
revoke all on function public.circuit_activate(text, text, text, boolean) from public;
grant execute on function public.circuit_activate(text, text, text, boolean) to anon, authenticated;

-- Teacher side.
create or replace function public.circuit_key_create(p_holder text, p_phone text, p_note text, p_months int default 12)
returns jsonb language plpgsql security definer set search_path = public as $$
declare k text; alphabet text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; b bytea; i int;
begin
  if not public.circuit_is_teacher() then return jsonb_build_object('ok', false, 'error', 'not_teacher'); end if;
  if coalesce(trim(p_holder), '') = '' then return jsonb_build_object('ok', false, 'error', 'holder'); end if;
  loop
    b := extensions.gen_random_bytes(16); k := 'BC';
    for i in 0..15 loop
      if i % 4 = 0 then k := k || '-'; end if;
      k := k || substr(alphabet, (get_byte(b, i) % 32) + 1, 1);
    end loop;
    exit when not exists (select 1 from public.circuit_licenses where license_key = k);
  end loop;
  insert into public.circuit_licenses (license_key, holder, phone, note, months)
  values (k, trim(p_holder), nullif(trim(coalesce(p_phone, '')), ''), nullif(trim(coalesce(p_note, '')), ''), coalesce(p_months, 12));
  return jsonb_build_object('ok', true, 'key', k);
end $$;

create or replace function public.circuit_keys_list()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.circuit_is_teacher() then return jsonb_build_object('ok', false, 'error', 'not_teacher'); end if;
  return jsonb_build_object('ok', true, 'keys', coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', l.id, 'key', l.license_key, 'holder', l.holder, 'phone', l.phone, 'note', l.note,
      'months', l.months, 'expires', l.expires_at, 'revoked', l.revoked, 'created', l.created_at,
      'devices', (select coalesce(jsonb_agg(jsonb_build_object('name', a.device_name, 'at', a.activated_at, 'seen', a.last_seen)
                   order by a.activated_at), '[]'::jsonb) from public.circuit_activations a where a.license_id = l.id))
      order by l.created_at desc)
    from public.circuit_licenses l), '[]'::jsonb));
end $$;

-- p_action: 'extend' (adds p_months to the current end, or to now if expired), 'revoke', 'unrevoke', 'reset_devices'
create or replace function public.circuit_key_action(p_id bigint, p_action text, p_months int default 12)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.circuit_is_teacher() then return jsonb_build_object('ok', false, 'error', 'not_teacher'); end if;
  if p_action = 'extend' then
    update public.circuit_licenses set expires_at =
      case when expires_at is null then null else greatest(expires_at, now()) + make_interval(months => coalesce(p_months, 12)) end,
      months = case when expires_at is null then months + coalesce(p_months, 12) else months end
    where id = p_id;
  elsif p_action = 'revoke' then update public.circuit_licenses set revoked = true where id = p_id;
  elsif p_action = 'unrevoke' then update public.circuit_licenses set revoked = false where id = p_id;
  elsif p_action = 'reset_devices' then delete from public.circuit_activations where license_id = p_id;
  else return jsonb_build_object('ok', false, 'error', 'action'); end if;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.circuit_key_create(text, text, text, int) from public, anon;
revoke all on function public.circuit_keys_list() from public, anon;
revoke all on function public.circuit_key_action(bigint, text, int) from public, anon;
grant execute on function public.circuit_key_create(text, text, text, int) to authenticated;
grant execute on function public.circuit_keys_list() to authenticated;
grant execute on function public.circuit_key_action(bigint, text, int) to authenticated;
commit;
