-- ============================================================
-- berrah.app/live : free live sessions (YouTube Live, unlisted)
-- The video id is only given to registered, logged-in students.
-- Tables are closed to clients: everything goes through RPCs.
-- ============================================================

create table if not exists public.free_live_sessions (
  id           uuid primary key default gen_random_uuid(),
  title        text not null,
  description  text,
  starts_at    timestamptz not null,
  duration_min int not null default 90,
  youtube_id   text,
  offer_title  text,
  offer_url    text,
  created_at   timestamptz not null default now()
);

create table if not exists public.free_live_registrations (
  session_id uuid not null references public.free_live_sessions(id) on delete cascade,
  user_id    uuid not null,
  whatsapp   text not null,
  stream     text,
  consent    boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (session_id, user_id)
);

alter table public.free_live_sessions enable row level security;
alter table public.free_live_registrations enable row level security;
revoke all on public.free_live_sessions, public.free_live_registrations from anon, authenticated;

-- Current session: the one running now, else the next one, else the last one.
create or replace function public.live_current() returns json
language plpgsql stable security definer set search_path = public as $$
declare s record; reg boolean := false; teacher boolean := public.bs_is_teacher(); n int; ph text;
begin
  select * into s from free_live_sessions
   where starts_at + make_interval(mins => duration_min) > now()
   order by starts_at limit 1;
  if not found then
    select * into s from free_live_sessions order by starts_at desc limit 1;
  end if;
  if auth.uid() is not null then
    select coalesce(u.phone,'') into ph from users u where u.auth_user_id::text = auth.uid()::text limit 1;
  end if;
  if s.id is null then
    return json_build_object('session', null, 'logged_in', auth.uid() is not null, 'is_teacher', teacher, 'my_phone', ph);
  end if;
  if auth.uid() is not null then
    reg := exists(select 1 from free_live_registrations r where r.session_id = s.id and r.user_id = auth.uid());
  end if;
  select count(*) into n from free_live_registrations r where r.session_id = s.id;
  return json_build_object(
    'session', json_build_object(
      'id', s.id, 'title', s.title, 'description', s.description,
      'starts_at', s.starts_at, 'duration_min', s.duration_min,
      'offer_title', s.offer_title, 'offer_url', s.offer_url,
      'has_video', s.youtube_id is not null and s.youtube_id <> '',
      -- the video only for registered students, from 15 minutes before the start
      'youtube_id', case when teacher or (reg and now() >= s.starts_at - interval '15 minutes')
                         then s.youtube_id end,
      'registrations', case when teacher then n end),
    'registered', reg, 'logged_in', auth.uid() is not null,
    'is_teacher', teacher, 'my_phone', ph, 'now', now());
end $$;

create or replace function public.live_register(p_session uuid, p_whatsapp text, p_stream text, p_consent boolean)
returns json language plpgsql security definer set search_path = public as $$
declare w text;
begin
  if auth.uid() is null then raise exception 'not_logged_in'; end if;
  if not coalesce(p_consent, false) then raise exception 'consent_required'; end if;
  w := regexp_replace(coalesce(p_whatsapp,''), '[^0-9+]', '', 'g');
  if length(regexp_replace(w, '[^0-9]', '', 'g')) not between 9 and 15 then raise exception 'bad_phone'; end if;
  if not exists(select 1 from free_live_sessions where id = p_session) then raise exception 'not_found'; end if;
  insert into free_live_registrations(session_id, user_id, whatsapp, stream, consent)
  values (p_session, auth.uid(), w, left(coalesce(p_stream,''), 40), true)
  on conflict (session_id, user_id) do update set whatsapp = excluded.whatsapp, stream = excluded.stream, consent = true;
  return json_build_object('ok', true);
end $$;

create or replace function public.live_save(p_id uuid, p_title text, p_description text, p_starts_at timestamptz,
  p_duration_min int, p_youtube_id text, p_offer_title text, p_offer_url text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v uuid;
begin
  if not public.bs_is_teacher() then raise exception 'forbidden'; end if;
  if coalesce(trim(p_title),'') = '' then raise exception 'title_required'; end if;
  if p_starts_at is null then raise exception 'date_required'; end if;
  if p_youtube_id is not null and p_youtube_id <> '' and p_youtube_id !~ '^[A-Za-z0-9_-]{6,20}$' then raise exception 'bad_youtube'; end if;
  if p_offer_url is not null and p_offer_url <> '' and p_offer_url !~ '^https://' then raise exception 'bad_url'; end if;
  if p_id is null then
    insert into free_live_sessions(title, description, starts_at, duration_min, youtube_id, offer_title, offer_url)
    values (trim(p_title), nullif(trim(p_description),''), p_starts_at, greatest(15, least(coalesce(p_duration_min,90), 300)),
            nullif(p_youtube_id,''), nullif(trim(p_offer_title),''), nullif(p_offer_url,''))
    returning id into v;
  else
    update free_live_sessions set title = trim(p_title), description = nullif(trim(p_description),''), starts_at = p_starts_at,
           duration_min = greatest(15, least(coalesce(p_duration_min,90), 300)), youtube_id = nullif(p_youtube_id,''),
           offer_title = nullif(trim(p_offer_title),''), offer_url = nullif(p_offer_url,'')
     where id = p_id returning id into v;
    if v is null then raise exception 'not_found'; end if;
  end if;
  return v;
end $$;

create or replace function public.live_registrations_list(p_session uuid)
returns table(name text, whatsapp text, stream text, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.bs_is_teacher() then raise exception 'forbidden'; end if;
  return query
    select coalesce(nullif(trim(coalesce(u.name,'') || ' ' || coalesce(u.lastname,'')), ''), '—'), r.whatsapp, r.stream, r.created_at
      from free_live_registrations r left join users u on u.auth_user_id::text = r.user_id::text
     where r.session_id = p_session order by r.created_at;
end $$;

create or replace function public.live_delete(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.bs_is_teacher() then raise exception 'forbidden'; end if;
  delete from free_live_sessions where id = p_id;
end $$;

revoke all on function public.live_current(), public.live_register(uuid,text,text,boolean),
  public.live_save(uuid,text,text,timestamptz,int,text,text,text), public.live_registrations_list(uuid),
  public.live_delete(uuid) from public;
grant execute on function public.live_current() to anon, authenticated;
grant execute on function public.live_register(uuid,text,text,boolean), public.live_save(uuid,text,text,timestamptz,int,text,text,text),
  public.live_registrations_list(uuid), public.live_delete(uuid) to authenticated;
