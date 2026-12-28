-- BERRAH LIVE STUDY — فضاء الدراسة المباشرة
-- Multi-room live study on top of the existing study room (study_minutes, study_me, study_log stay as they are).
-- New tables only: categories, rooms (created by the teacher), sessions (join/leave/duration), reports, bans, rules acceptance.
-- All access goes through security-definer RPCs; tables are closed to anon/authenticated.
begin;

create table if not exists public.study_room_categories (
  id text primary key,
  name text not null,
  icon text not null default '📚',
  sort int not null default 0,
  active boolean not null default true
);

create table if not exists public.study_rooms (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9-]{3,40}$'),
  name text not null check (char_length(name) between 2 and 60),
  category_id text not null references public.study_room_categories(id),
  kind text not null default 'silent' check (kind in ('silent','group')),   -- group = microphone allowed
  max_participants int not null default 16 check (max_participants between 2 and 50),
  sort int not null default 0,
  closed boolean not null default false,
  closed_reason text,
  created_by uuid,
  created_at timestamptz not null default now()
);

create table if not exists public.study_sessions (
  id uuid primary key default gen_random_uuid(),
  auth_uid uuid not null,
  room_id uuid not null references public.study_rooms(id) on delete cascade,
  mode text not null default 'free',
  joined_at timestamptz not null default now(),
  last_beat timestamptz not null default now(),
  left_at timestamptz,
  seconds int not null default 0
);
create index if not exists study_sessions_open on public.study_sessions(room_id) where left_at is null;
create index if not exists study_sessions_uid on public.study_sessions(auth_uid, joined_at desc);

create table if not exists public.study_reports (
  id bigserial primary key,
  reporter uuid not null,
  target uuid not null,
  room_id uuid references public.study_rooms(id) on delete set null,
  reason text not null check (char_length(reason) between 2 and 300),
  status text not null default 'open' check (status in ('open','done')),
  handled_by uuid,
  created_at timestamptz not null default now()
);

create table if not exists public.study_bans (
  auth_uid uuid primary key,
  until timestamptz not null,
  reason text,
  by_uid uuid,
  created_at timestamptz not null default now()
);

create table if not exists public.study_rules_accept (
  auth_uid uuid primary key,
  accepted_at timestamptz not null default now()
);

alter table public.study_room_categories enable row level security;
alter table public.study_rooms enable row level security;
alter table public.study_sessions enable row level security;
alter table public.study_reports enable row level security;
alter table public.study_bans enable row level security;
alter table public.study_rules_accept enable row level security;
revoke all on public.study_room_categories, public.study_rooms, public.study_sessions,
  public.study_reports, public.study_bans, public.study_rules_accept from anon, authenticated;

-- ---------- helpers ----------
create or replace function public.ls_is_teacher()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select is_teacher from public.users where auth_user_id = auth.uid() limit 1), false);
$$;

create or replace function public.ls_display_name(p_uid uuid)
returns text language sql stable security definer set search_path = public as $$
  select trim(coalesce(u.name,'') || ' ' || left(coalesce(u.lastname,''),1) || case when coalesce(u.lastname,'')<>'' then '.' else '' end)
  from public.users u where u.auth_user_id = p_uid limit 1;
$$;

-- a session counts as present while its heartbeat is younger than 2 minutes
create or replace function public.ls_close_stale()
returns void language sql security definer set search_path = public as $$
  update public.study_sessions set left_at = last_beat
  where left_at is null and last_beat < now() - interval '2 minutes';
$$;

-- ---------- students ----------
-- rooms + live counts (discovery page)
create or replace function public.ls_rooms()
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return jsonb_build_object('ok', false, 'error', 'login'); end if;
  if not public.lesson_has_sub() then return jsonb_build_object('ok', false, 'error', 'no_sub'); end if;
  perform public.ls_close_stale();
  return jsonb_build_object('ok', true,
    'rules', exists(select 1 from public.study_rules_accept where auth_uid = auth.uid()),
    'banned', (select until from public.study_bans where auth_uid = auth.uid() and until > now()),
    'online', (select count(distinct auth_uid) from public.study_sessions where left_at is null),
    'categories', coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name,'icon',icon) order by sort)
                   from public.study_room_categories where active), '[]'::jsonb),
    'rooms', coalesce((select jsonb_agg(jsonb_build_object('slug',r.slug,'name',r.name,'category',r.category_id,'kind',r.kind,
                     'max',r.max_participants,'count',
                     (select count(distinct s.auth_uid) from public.study_sessions s where s.room_id = r.id and s.left_at is null))
                   order by r.sort, r.name)
                   from public.study_rooms r join public.study_room_categories c on c.id = r.category_id
                   where not r.closed and c.active), '[]'::jsonb));
end $$;

create or replace function public.ls_accept_rules()
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return jsonb_build_object('ok', false); end if;
  insert into public.study_rules_accept(auth_uid) values (auth.uid()) on conflict do nothing;
  return jsonb_build_object('ok', true);
end $$;

-- join a room: checks subscription, ban, closed room, capacity; closes the user's other open sessions (no double counting)
create or replace function public.ls_join(p_slug text, p_mode text default 'free')
returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; n int; sid uuid; b timestamptz;
begin
  if auth.uid() is null then return jsonb_build_object('ok', false, 'error', 'login'); end if;
  if not public.lesson_has_sub() then return jsonb_build_object('ok', false, 'error', 'no_sub'); end if;
  if not exists(select 1 from public.study_rules_accept where auth_uid = auth.uid()) then return jsonb_build_object('ok', false, 'error', 'rules'); end if;
  select until into b from public.study_bans where auth_uid = auth.uid() and until > now();
  if b is not null then return jsonb_build_object('ok', false, 'error', 'banned', 'until', b); end if;
  select * into r from public.study_rooms where slug = p_slug;
  if not found or r.closed then return jsonb_build_object('ok', false, 'error', 'closed'); end if;
  perform public.ls_close_stale();
  update public.study_sessions set left_at = now() where auth_uid = auth.uid() and left_at is null;
  select count(distinct auth_uid) into n from public.study_sessions where room_id = r.id and left_at is null;
  if n >= r.max_participants and not public.ls_is_teacher() then return jsonb_build_object('ok', false, 'error', 'full'); end if;
  insert into public.study_sessions(auth_uid, room_id, mode) values (auth.uid(), r.id, left(coalesce(p_mode,'free'),20)) returning id into sid;
  return jsonb_build_object('ok', true, 'session', sid, 'room', jsonb_build_object('slug',r.slug,'name',r.name,'kind',r.kind,'category',r.category_id,'max',r.max_participants));
end $$;

-- heartbeat every 30 s: adds the elapsed time (capped at 90 s) so a reconnect never counts time twice
create or replace function public.ls_beat(p_session uuid, p_mode text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s record; add int;
begin
  select * into s from public.study_sessions where id = p_session and auth_uid = auth.uid();
  if not found then return jsonb_build_object('ok', false, 'error', 'session'); end if;
  if s.left_at is not null then return jsonb_build_object('ok', false, 'error', 'ended'); end if;
  if exists(select 1 from public.study_rooms where id = s.room_id and closed) then
    update public.study_sessions set left_at = now() where id = p_session;
    return jsonb_build_object('ok', false, 'error', 'closed');
  end if;
  if exists(select 1 from public.study_bans where auth_uid = auth.uid() and until > now()) then
    update public.study_sessions set left_at = now() where id = p_session;
    return jsonb_build_object('ok', false, 'error', 'banned');
  end if;
  add := least(90, greatest(0, extract(epoch from (now() - s.last_beat))::int));
  update public.study_sessions set last_beat = now(), seconds = seconds + add,
    mode = coalesce(left(p_mode,20), mode) where id = p_session;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.ls_leave(p_session uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s record; add int;
begin
  select * into s from public.study_sessions where id = p_session and auth_uid = auth.uid() and left_at is null;
  if not found then return jsonb_build_object('ok', true); end if;
  add := least(90, greatest(0, extract(epoch from (now() - s.last_beat))::int));
  update public.study_sessions set left_at = now(), last_beat = now(), seconds = seconds + add where id = p_session;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.ls_report(p_slug text, p_target uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare rid uuid; c int;
begin
  if auth.uid() is null or not public.lesson_has_sub() then return jsonb_build_object('ok', false); end if;
  if p_target is null or p_target = auth.uid() then return jsonb_build_object('ok', false); end if;
  select count(*) into c from public.study_reports where reporter = auth.uid() and created_at > now() - interval '1 hour';
  if c >= 5 then return jsonb_build_object('ok', false, 'error', 'limit'); end if;
  select id into rid from public.study_rooms where slug = p_slug;
  insert into public.study_reports(reporter, target, room_id, reason)
  values (auth.uid(), p_target, rid, left(coalesce(nullif(trim(p_reason),''),'سلوك غير لائق'), 300));
  return jsonb_build_object('ok', true);
end $$;

-- used by the livekit-token edge function (runs with the caller's JWT)
create or replace function public.ls_token_check(p_slug text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r record;
begin
  if auth.uid() is null or not public.lesson_has_sub() then return jsonb_build_object('ok', false, 'error', 'no_sub'); end if;
  if exists(select 1 from public.study_bans where auth_uid = auth.uid() and until > now()) then return jsonb_build_object('ok', false, 'error', 'banned'); end if;
  select * into r from public.study_rooms where slug = p_slug;
  if not found or r.closed then return jsonb_build_object('ok', false, 'error', 'closed'); end if;
  return jsonb_build_object('ok', true, 'kind', r.kind, 'teacher', public.ls_is_teacher(), 'name', public.ls_display_name(auth.uid()));
end $$;

-- ---------- teacher (admin) ----------
create or replace function public.ls_admin_overview()
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.ls_is_teacher() then return jsonb_build_object('ok', false, 'error', 'forbidden'); end if;
  perform public.ls_close_stale();
  return jsonb_build_object('ok', true,
    'categories', coalesce((select jsonb_agg(to_jsonb(c) order by c.sort) from public.study_room_categories c), '[]'::jsonb),
    'rooms', coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'slug',r.slug,'name',r.name,'category',r.category_id,'kind',r.kind,
        'max',r.max_participants,'sort',r.sort,'closed',r.closed,'closed_reason',r.closed_reason,
        'live', (select coalesce(jsonb_agg(distinct jsonb_build_object('uid',s.auth_uid,'name',public.ls_display_name(s.auth_uid))), '[]'::jsonb)
                 from public.study_sessions s where s.room_id = r.id and s.left_at is null)) order by r.sort, r.name)
        from public.study_rooms r), '[]'::jsonb),
    'reports', coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'reporter',public.ls_display_name(p.reporter),'target',p.target,
        'target_name',public.ls_display_name(p.target),'room',(select name from public.study_rooms where id = p.room_id),
        'reason',p.reason,'status',p.status,'at',p.created_at) order by p.created_at desc)
        from (select * from public.study_reports order by created_at desc limit 100) p), '[]'::jsonb),
    'bans', coalesce((select jsonb_agg(jsonb_build_object('uid',b.auth_uid,'name',public.ls_display_name(b.auth_uid),'until',b.until,'reason',b.reason))
        from public.study_bans b where b.until > now()), '[]'::jsonb),
    'stats', jsonb_build_object(
        'online', (select count(distinct auth_uid) from public.study_sessions where left_at is null),
        'today_users', (select count(distinct auth_uid) from public.study_sessions where joined_at >= (now() at time zone 'Africa/Algiers')::date::timestamp at time zone 'Africa/Algiers'),
        'week_users', (select count(distinct auth_uid) from public.study_sessions where joined_at > now() - interval '7 days'),
        'week_hours', (select round(coalesce(sum(seconds),0)/3600.0, 1) from public.study_sessions where joined_at > now() - interval '7 days'),
        'week_sessions', (select count(*) from public.study_sessions where joined_at > now() - interval '7 days'),
        'by_room', coalesce((select jsonb_agg(jsonb_build_object('name',r.name,'hours',x.h,'users',x.u) order by x.h desc)
            from (select room_id, round(sum(seconds)/3600.0,1) h, count(distinct auth_uid) u from public.study_sessions
                  where joined_at > now() - interval '7 days' group by room_id) x join public.study_rooms r on r.id = x.room_id), '[]'::jsonb)));
end $$;

create or replace function public.ls_admin_room_save(p_slug text, p_name text, p_category text, p_kind text, p_max int, p_sort int)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.ls_is_teacher() then return jsonb_build_object('ok', false, 'error', 'forbidden'); end if;
  insert into public.study_rooms(slug, name, category_id, kind, max_participants, sort, created_by)
  values (lower(p_slug), p_name, p_category, p_kind, coalesce(p_max,16), coalesce(p_sort,0), auth.uid())
  on conflict (slug) do update set name = excluded.name, category_id = excluded.category_id, kind = excluded.kind,
    max_participants = excluded.max_participants, sort = excluded.sort;
  return jsonb_build_object('ok', true);
exception when others then return jsonb_build_object('ok', false, 'error', sqlerrm);
end $$;

create or replace function public.ls_admin_room_close(p_slug text, p_closed boolean, p_reason text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.ls_is_teacher() then return jsonb_build_object('ok', false, 'error', 'forbidden'); end if;
  update public.study_rooms set closed = p_closed, closed_reason = case when p_closed then left(p_reason,200) end where slug = p_slug;
  if p_closed then
    update public.study_sessions s set left_at = now() from public.study_rooms r
    where r.id = s.room_id and r.slug = p_slug and s.left_at is null;
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.ls_admin_report_done(p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.ls_is_teacher() then return jsonb_build_object('ok', false, 'error', 'forbidden'); end if;
  update public.study_reports set status = 'done', handled_by = auth.uid() where id = p_id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.ls_admin_ban(p_uid uuid, p_days int, p_reason text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.ls_is_teacher() then return jsonb_build_object('ok', false, 'error', 'forbidden'); end if;
  if coalesce(p_days,0) <= 0 then
    delete from public.study_bans where auth_uid = p_uid;
  else
    insert into public.study_bans(auth_uid, until, reason, by_uid) values (p_uid, now() + make_interval(days => least(p_days, 3650)), left(p_reason,200), auth.uid())
    on conflict (auth_uid) do update set until = excluded.until, reason = excluded.reason, by_uid = excluded.by_uid;
    update public.study_sessions set left_at = now() where auth_uid = p_uid and left_at is null;
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.ls_admin_category_save(p_id text, p_name text, p_icon text, p_sort int, p_active boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.ls_is_teacher() then return jsonb_build_object('ok', false, 'error', 'forbidden'); end if;
  insert into public.study_room_categories(id, name, icon, sort, active) values (lower(p_id), p_name, coalesce(p_icon,'📚'), coalesce(p_sort,0), coalesce(p_active,true))
  on conflict (id) do update set name = excluded.name, icon = excluded.icon, sort = excluded.sort, active = excluded.active;
  return jsonb_build_object('ok', true);
exception when others then return jsonb_build_object('ok', false, 'error', sqlerrm);
end $$;

-- ---------- seed: 7 categories, one official room each (the physics room keeps the existing LiveKit room name) ----------
insert into public.study_room_categories(id, name, icon, sort) values
  ('silent','Silent Study · دراسة صامتة','🤫',1),
  ('focus','Deep Focus · تركيز عميق','🎯',2),
  ('bac','BAC Preparation · التحضير للباك','🎓',3),
  ('physics','Physics Study · الفيزياء','⚛️',4),
  ('math','Mathematics Study · الرياضيات','📐',5),
  ('group','Group Study · مراجعة جماعية','👥',6),
  ('night','Night Study · مراجعة ليلية','🌙',7)
on conflict (id) do nothing;

insert into public.study_rooms(slug, name, category_id, kind, max_participants, sort) values
  ('silent-room','القاعة الصامتة','silent','silent',30,1),
  ('deep-focus','تركيز عميق 50/10','focus','silent',20,2),
  ('bac-2027','التحضير لباك 2027','bac','silent',30,3),
  ('qaa-physics','قاعة الفيزياء','physics','silent',30,4),
  ('math-room','قاعة الرياضيات','math','silent',20,5),
  ('group-study','المراجعة الجماعية','group','group',8,6),
  ('night-study','المراجعة الليلية','night','silent',30,7)
on conflict (slug) do nothing;

revoke all on function public.ls_is_teacher(), public.ls_display_name(uuid), public.ls_close_stale(),
  public.ls_rooms(), public.ls_accept_rules(), public.ls_join(text,text), public.ls_beat(uuid,text), public.ls_leave(uuid),
  public.ls_report(text,uuid,text), public.ls_token_check(text), public.ls_admin_overview(),
  public.ls_admin_room_save(text,text,text,text,int,int), public.ls_admin_room_close(text,boolean,text),
  public.ls_admin_report_done(bigint), public.ls_admin_ban(uuid,int,text), public.ls_admin_category_save(text,text,text,int,boolean)
  from public, anon;
grant execute on function public.ls_rooms(), public.ls_accept_rules(), public.ls_join(text,text), public.ls_beat(uuid,text),
  public.ls_leave(uuid), public.ls_report(text,uuid,text), public.ls_token_check(text), public.ls_admin_overview(),
  public.ls_admin_room_save(text,text,text,text,int,int), public.ls_admin_room_close(text,boolean,text),
  public.ls_admin_report_done(bigint), public.ls_admin_ban(uuid,int,text), public.ls_admin_category_save(text,text,text,int,boolean)
  to authenticated;
commit;
