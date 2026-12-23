-- ============================================================
-- Seat page: log in with first name + family name (checked against the oEcole registry pushed by the bridge).
-- The first phone that logs in with a name keeps it; another phone with the same name must type the card number.
-- Run ONCE in Supabase SQL Editor.
-- ============================================================
create extension if not exists pgcrypto with schema extensions;

-- normalise an Arabic/Latin name for comparison
create or replace function public.bs_name_norm(p text) returns text
language sql immutable as $$
  select trim(regexp_replace(
           translate(lower(regexp_replace(coalesce(p,''), '[\u064B-\u0652\u0640]', '', 'g')),
                     'أإآٱةىؤئ', 'ااااهيوي'),
           '[^a-z0-9\u0621-\u064A ]+|\s+', ' ', 'g'))
$$;

create table if not exists public.seat_devices (
  code_key    text primary key,
  device_hash text not null,
  claimed_at  timestamptz not null default now()
);
alter table public.seat_devices enable row level security;
drop policy if exists seat_devices_teacher on public.seat_devices;
create policy seat_devices_teacher on public.seat_devices for all to authenticated
  using (public.bs_is_teacher()) with check (public.bs_is_teacher());

-- p_name: "first last" in any order; p_device: random id kept by the phone; p_grp: chosen when 2 students share the name
create or replace function public.seat_name_login(p_name text, p_device text, p_grp text default null)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare toks text[]; c record; n int; dh text; owner text;
begin
  toks := array_remove(string_to_array(public.bs_name_norm(p_name), ' '), '');
  if coalesce(array_length(toks, 1), 0) < 2 then return json_build_object('ok', false, 'error', 'need_full_name'); end if;
  if p_device is null or length(p_device) < 16 then return json_build_object('ok', false, 'error', 'bad_device'); end if;
  dh := encode(digest(p_device, 'sha256'), 'hex');
  create temp table if not exists _cand(code_key text, full_name text, grp text) on commit drop;
  truncate _cand;
  insert into _cand
  select distinct on (public.bs_code_key(r.student_code)) public.bs_code_key(r.student_code), r.student_name, public.bs_seat_group(r.group_name)
    from public.school_receipts_registry r
   where r.deleted_at is null and public.bs_code_key(r.student_code) is not null
     and (select bool_and(t = any(string_to_array(public.bs_name_norm(r.student_name), ' '))) from unnest(toks) t)
   order by public.bs_code_key(r.student_code), r.paid_on desc nulls last, r.pushed_at desc;
  if p_grp is not null then delete from _cand where grp is distinct from p_grp; end if;
  select count(*) into n from _cand;
  if n = 0 then return json_build_object('ok', false, 'error', 'not_found'); end if;
  if n > 1 then
    return json_build_object('ok', false, 'error', 'choose_group',
      'groups', (select json_agg(distinct grp) from _cand));
  end if;
  select * into c from _cand limit 1;
  select device_hash into owner from public.seat_devices where code_key = c.code_key;
  if owner is not null and owner <> dh then return json_build_object('ok', false, 'error', 'need_card'); end if;
  insert into public.seat_devices(code_key, device_hash) values (c.code_key, dh) on conflict (code_key) do nothing;
  return json_build_object('ok', true, 'code', c.code_key);
end $$;

revoke all on function public.seat_name_login(text, text, text) from public;
grant execute on function public.seat_name_login(text, text, text) to anon, authenticated;
