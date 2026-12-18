-- ============================================================
-- رسائل براح — Telegram-like chat inside berrah.app
-- Channels + groups (created by the teacher only), private messages
-- between all users, text / images / PDF / voice, reply, pin,
-- reactions, edit/delete, unread counters, report & block.
-- Run once in Supabase SQL Editor (project exouvznkkgptvgqanawf).
-- Safe to re-run.
-- ============================================================

-- ---------- tables ----------
create table if not exists public.chats (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('channel','group','dm')),
  title text,
  about text,
  invite_code text unique default substr(md5(random()::text || clock_timestamp()::text), 1, 10),
  dm_key text unique,
  pinned_message_id bigint,
  created_by uuid default auth.uid(),
  last_message_at timestamptz default now(),
  created_at timestamptz default now()
);

create table if not exists public.chat_members (
  chat_id uuid not null references public.chats(id) on delete cascade,
  user_id uuid not null,
  role text not null default 'member' check (role in ('owner','admin','member')),
  muted boolean not null default false,
  notify boolean not null default true,
  last_read_id bigint not null default 0,
  joined_at timestamptz default now(),
  primary key (chat_id, user_id)
);
create index if not exists chat_members_user_idx on public.chat_members(user_id);

create table if not exists public.chat_messages (
  id bigserial primary key,
  chat_id uuid not null references public.chats(id) on delete cascade,
  sender uuid not null,
  kind text not null default 'text' check (kind in ('text','image','file','voice','system')),
  body text,
  file_path text,
  file_name text,
  file_size bigint,
  duration real,
  reply_to bigint references public.chat_messages(id) on delete set null,
  edited_at timestamptz,
  deleted boolean not null default false,
  created_at timestamptz default now()
);
create index if not exists chat_messages_chat_idx on public.chat_messages(chat_id, id desc);

create table if not exists public.chat_reactions (
  message_id bigint not null references public.chat_messages(id) on delete cascade,
  chat_id uuid not null references public.chats(id) on delete cascade,
  user_id uuid not null,
  emoji text not null,
  primary key (message_id, user_id)
);

create table if not exists public.chat_blocks (
  blocker uuid not null,
  blocked uuid not null,
  created_at timestamptz default now(),
  primary key (blocker, blocked)
);

create table if not exists public.chat_reports (
  id bigserial primary key,
  message_id bigint references public.chat_messages(id) on delete set null,
  chat_id uuid references public.chats(id) on delete set null,
  reporter uuid not null,
  reason text,
  snapshot text,
  resolved boolean not null default false,
  created_at timestamptz default now()
);

-- ---------- helpers (security definer: no RLS recursion) ----------
create or replace function public.chat_role(p_chat uuid) returns text
language sql stable security definer set search_path = public as $$
  select case
    when exists(select 1 from chats c where c.id = p_chat and c.kind <> 'dm') and public.bs_is_teacher() then 'owner'
    else (select m.role from chat_members m where m.chat_id = p_chat and m.user_id = auth.uid())
  end;
$$;

create or replace function public.chat_is_member(p_chat uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.chat_role(p_chat) is not null;
$$;

create or replace function public.chat_name_of(p_uid uuid) returns text
language sql stable security definer set search_path = public as $$
  select coalesce(nullif(trim(coalesce(u.name,'') || ' ' || coalesce(u.lastname,'')), ''), 'مستخدم')
  from users u where u.auth_user_id::text = p_uid::text limit 1;
$$;

-- ---------- RLS ----------
alter table public.chats enable row level security;
alter table public.chat_members enable row level security;
alter table public.chat_messages enable row level security;
alter table public.chat_reactions enable row level security;
alter table public.chat_blocks enable row level security;
alter table public.chat_reports enable row level security;

drop policy if exists chats_read on public.chats;
create policy chats_read on public.chats for select to authenticated using (public.chat_is_member(id));

drop policy if exists cm_read on public.chat_members;
create policy cm_read on public.chat_members for select to authenticated
  using (user_id = auth.uid() or public.chat_role(chat_id) in ('owner','admin'));

drop policy if exists msg_read on public.chat_messages;
create policy msg_read on public.chat_messages for select to authenticated using (public.chat_is_member(chat_id));

drop policy if exists rx_read on public.chat_reactions;
create policy rx_read on public.chat_reactions for select to authenticated using (public.chat_is_member(chat_id));

drop policy if exists blk_read on public.chat_blocks;
create policy blk_read on public.chat_blocks for select to authenticated using (blocker = auth.uid());

drop policy if exists rep_read on public.chat_reports;
create policy rep_read on public.chat_reports for select to authenticated using (public.bs_is_teacher());
-- All writes go through the functions below (no insert/update/delete policies).

-- ---------- creating & managing chats (teacher only) ----------
create or replace function public.chat_create(p_kind text, p_title text, p_about text default '')
returns uuid language plpgsql security definer set search_path = public as $$
declare v uuid;
begin
  if not public.bs_is_teacher() then raise exception 'only_teacher'; end if;
  if p_kind not in ('channel','group') then raise exception 'bad_kind'; end if;
  if coalesce(trim(p_title),'') = '' then raise exception 'title_required'; end if;
  insert into chats(kind, title, about, created_by) values (p_kind, trim(p_title), p_about, auth.uid()) returning id into v;
  insert into chat_members(chat_id, user_id, role) values (v, auth.uid(), 'owner');
  insert into chat_messages(chat_id, sender, kind, body)
    values (v, auth.uid(), 'system', case when p_kind='channel' then 'تم إنشاء القناة' else 'تم إنشاء المجموعة' end);
  return v;
end $$;

create or replace function public.chat_update(p_chat uuid, p_title text, p_about text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.chat_role(p_chat) not in ('owner','admin') then raise exception 'forbidden'; end if;
  update chats set title = coalesce(nullif(trim(p_title),''), title), about = p_about
   where id = p_chat and kind <> 'dm';
end $$;

create or replace function public.chat_new_invite(p_chat uuid) returns text
language plpgsql security definer set search_path = public as $$
declare v text;
begin
  if public.chat_role(p_chat) not in ('owner','admin') then raise exception 'forbidden'; end if;
  v := substr(md5(random()::text || clock_timestamp()::text), 1, 10);
  update chats set invite_code = v where id = p_chat and kind <> 'dm';
  return v;
end $$;

create or replace function public.chat_delete(p_chat uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.bs_is_teacher() then raise exception 'forbidden'; end if;
  delete from chats where id = p_chat and kind <> 'dm';
end $$;

create or replace function public.chat_invite_info(p_code text)
returns json language sql stable security definer set search_path = public as $$
  select json_build_object('id', c.id, 'kind', c.kind, 'title', c.title, 'about', c.about,
           'members', (select count(*) from chat_members m where m.chat_id = c.id),
           'joined', exists(select 1 from chat_members m where m.chat_id = c.id and m.user_id = auth.uid()))
  from chats c where c.invite_code = p_code and c.kind <> 'dm';
$$;

create or replace function public.chat_join(p_code text) returns uuid
language plpgsql security definer set search_path = public as $$
declare c chats;
begin
  if auth.uid() is null then raise exception 'not_logged_in'; end if;
  select * into c from chats where invite_code = p_code and kind <> 'dm';
  if c.id is null then raise exception 'bad_link'; end if;
  insert into chat_members(chat_id, user_id) values (c.id, auth.uid()) on conflict do nothing;
  return c.id;
end $$;

create or replace function public.chat_leave(p_chat uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  delete from chat_members where chat_id = p_chat and user_id = auth.uid() and role <> 'owner';
end $$;

create or replace function public.chat_add_members(p_chat uuid, p_users uuid[]) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if public.chat_role(p_chat) not in ('owner','admin') then raise exception 'forbidden'; end if;
  insert into chat_members(chat_id, user_id)
    select p_chat, u from unnest(p_users) u
    where exists(select 1 from users x where x.auth_user_id::text = u::text)
    on conflict do nothing;
  get diagnostics n = row_count;
  return n;
end $$;

create or replace function public.chat_set_member(p_chat uuid, p_user uuid, p_action text)
returns void language plpgsql security definer set search_path = public as $$
declare r text := public.chat_role(p_chat);
begin
  if r not in ('owner','admin') then raise exception 'forbidden'; end if;
  if exists(select 1 from chat_members where chat_id = p_chat and user_id = p_user and role = 'owner') then
    raise exception 'cannot_change_owner'; end if;
  if p_action = 'remove' then delete from chat_members where chat_id = p_chat and user_id = p_user;
  elsif p_action = 'mute' then update chat_members set muted = true where chat_id = p_chat and user_id = p_user;
  elsif p_action = 'unmute' then update chat_members set muted = false where chat_id = p_chat and user_id = p_user;
  elsif p_action = 'admin' and r = 'owner' then update chat_members set role = 'admin' where chat_id = p_chat and user_id = p_user;
  elsif p_action = 'member' and r = 'owner' then update chat_members set role = 'member' where chat_id = p_chat and user_id = p_user;
  else raise exception 'bad_action'; end if;
end $$;

create or replace function public.chat_members_list(p_chat uuid)
returns table(user_id uuid, name text, role text, muted boolean, is_teacher boolean)
language plpgsql stable security definer set search_path = public as $$
declare k text; r text := public.chat_role(p_chat);
begin
  select kind into k from chats where id = p_chat;
  if r is null or (k = 'channel' and r = 'member') then raise exception 'forbidden'; end if;
  return query
    select m.user_id, public.chat_name_of(m.user_id), m.role, m.muted,
           coalesce((select u.is_teacher from users u where u.auth_user_id::text = m.user_id::text limit 1), false)
    from chat_members m where m.chat_id = p_chat
    order by case m.role when 'owner' then 0 when 'admin' then 1 else 2 end, 2;
end $$;

-- ---------- private messages ----------
create or replace function public.chat_open_dm(p_other uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare k text; v uuid;
begin
  if auth.uid() is null then raise exception 'not_logged_in'; end if;
  if p_other = auth.uid() then raise exception 'self'; end if;
  if not exists(select 1 from users x where x.auth_user_id::text = p_other::text) then raise exception 'no_user'; end if;
  k := least(auth.uid()::text, p_other::text) || ':' || greatest(auth.uid()::text, p_other::text);
  select id into v from chats where dm_key = k;
  if v is null then
    insert into chats(kind, dm_key, invite_code) values ('dm', k, null) returning id into v;
    insert into chat_members(chat_id, user_id) values (v, auth.uid()), (v, p_other) on conflict do nothing;
  end if;
  return v;
end $$;

create or replace function public.chat_search_users(p_q text)
returns table(user_id uuid, name text, level text, is_teacher boolean)
language sql stable security definer set search_path = public as $$
  select u.auth_user_id::uuid, public.chat_name_of(u.auth_user_id::uuid), u.level, coalesce(u.is_teacher,false)
  from users u
  where auth.uid() is not null and u.auth_user_id is not null
    and u.auth_user_id::text <> auth.uid()::text
    and length(trim(coalesce(p_q,''))) >= 2
    and (coalesce(u.name,'') || ' ' || coalesce(u.lastname,'') || ' ' || coalesce(u.lastname,'') || ' ' || coalesce(u.name,''))
        ilike '%' || trim(p_q) || '%'
  order by coalesce(u.is_teacher,false) desc, 2
  limit 30;
$$;

create or replace function public.chat_block(p_user uuid, p_on boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_on then insert into chat_blocks(blocker, blocked) values (auth.uid(), p_user) on conflict do nothing;
  else delete from chat_blocks where blocker = auth.uid() and blocked = p_user; end if;
end $$;

-- ---------- messages ----------
create or replace function public.chat_send(p_chat uuid, p_kind text, p_body text,
  p_file_path text default null, p_file_name text default null, p_file_size bigint default null,
  p_duration real default null, p_reply_to bigint default null)
returns bigint language plpgsql security definer set search_path = public as $$
declare c chats; r text := public.chat_role(p_chat); me chat_members; v bigint; other uuid;
begin
  if r is null then raise exception 'not_member'; end if;
  if p_kind not in ('text','image','file','voice') then raise exception 'bad_kind'; end if;
  if p_kind = 'text' and coalesce(trim(p_body),'') = '' then raise exception 'empty'; end if;
  if length(coalesce(p_body,'')) > 4000 then raise exception 'too_long'; end if;
  if p_file_path is not null and split_part(p_file_path, '/', 1) <> p_chat::text then raise exception 'bad_file'; end if;
  select * into c from chats where id = p_chat;
  select * into me from chat_members where chat_id = p_chat and user_id = auth.uid();
  if c.kind = 'channel' and r not in ('owner','admin') then raise exception 'channel_read_only'; end if;
  if r = 'member' and me.muted then raise exception 'muted'; end if;
  if c.kind = 'dm' then
    select user_id into other from chat_members where chat_id = p_chat and user_id <> auth.uid() limit 1;
    if exists(select 1 from chat_blocks b where (b.blocker = other and b.blocked = auth.uid())
                                         or (b.blocker = auth.uid() and b.blocked = other)) then
      raise exception 'blocked'; end if;
  end if;
  if p_reply_to is not null and not exists(select 1 from chat_messages where id = p_reply_to and chat_id = p_chat) then
    p_reply_to := null; end if;
  insert into chat_messages(chat_id, sender, kind, body, file_path, file_name, file_size, duration, reply_to)
    values (p_chat, auth.uid(), p_kind, nullif(trim(p_body),''), p_file_path, p_file_name, p_file_size, p_duration, p_reply_to)
    returning id into v;
  update chats set last_message_at = now() where id = p_chat;
  update chat_members set last_read_id = v where chat_id = p_chat and user_id = auth.uid();
  return v;
end $$;

create or replace function public.chat_edit(p_msg bigint, p_body text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(trim(p_body),'') = '' then raise exception 'empty'; end if;
  update chat_messages set body = trim(p_body), edited_at = now()
   where id = p_msg and sender = auth.uid() and not deleted and kind in ('text','image','file','voice');
  if not found then raise exception 'forbidden'; end if;
end $$;

create or replace function public.chat_delete_message(p_msg bigint) returns void
language plpgsql security definer set search_path = public as $$
declare m chat_messages;
begin
  select * into m from chat_messages where id = p_msg;
  if m.id is null then return; end if;
  if m.sender <> auth.uid() and coalesce(public.chat_role(m.chat_id),'') not in ('owner','admin') then
    raise exception 'forbidden'; end if;
  update chat_messages set deleted = true, body = null, file_path = null, file_name = null where id = p_msg;
  delete from chat_reactions where message_id = p_msg;
  update chats set pinned_message_id = null where id = m.chat_id and pinned_message_id = p_msg;
end $$;

create or replace function public.chat_pin(p_chat uuid, p_msg bigint) returns void
language plpgsql security definer set search_path = public as $$
declare k text; r text := public.chat_role(p_chat);
begin
  select kind into k from chats where id = p_chat;
  if r is null or (k <> 'dm' and r not in ('owner','admin')) then raise exception 'forbidden'; end if;
  if p_msg is not null and not exists(select 1 from chat_messages where id = p_msg and chat_id = p_chat and not deleted) then
    raise exception 'bad_message'; end if;
  update chats set pinned_message_id = p_msg where id = p_chat;
end $$;

create or replace function public.chat_react(p_msg bigint, p_emoji text) returns void
language plpgsql security definer set search_path = public as $$
declare c uuid;
begin
  select chat_id into c from chat_messages where id = p_msg and not deleted;
  if c is null or not public.chat_is_member(c) then raise exception 'forbidden'; end if;
  if p_emoji is null or p_emoji = '' then
    delete from chat_reactions where message_id = p_msg and user_id = auth.uid();
  elsif length(p_emoji) > 8 then raise exception 'bad_emoji';
  else
    insert into chat_reactions(message_id, chat_id, user_id, emoji) values (p_msg, c, auth.uid(), p_emoji)
    on conflict (message_id, user_id) do update set emoji = excluded.emoji;
  end if;
end $$;

create or replace function public.chat_mark_read(p_chat uuid, p_upto bigint) returns void
language sql security definer set search_path = public as $$
  update chat_members set last_read_id = greatest(last_read_id, p_upto)
   where chat_id = p_chat and user_id = auth.uid();
$$;

create or replace function public.chat_set_notify(p_chat uuid, p_on boolean) returns void
language sql security definer set search_path = public as $$
  update chat_members set notify = p_on where chat_id = p_chat and user_id = auth.uid();
$$;

create or replace function public.chat_report(p_msg bigint, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
declare m chat_messages;
begin
  select * into m from chat_messages where id = p_msg;
  if m.id is null or not public.chat_is_member(m.chat_id) then raise exception 'forbidden'; end if;
  insert into chat_reports(message_id, chat_id, reporter, reason, snapshot)
    values (p_msg, m.chat_id, auth.uid(), left(p_reason, 500),
            public.chat_name_of(m.sender) || ': ' || coalesce(m.body, '[' || m.kind || '] ' || coalesce(m.file_name,'')));
end $$;

create or replace function public.chat_reports_list()
returns table(id bigint, message_id bigint, chat_id uuid, chat_title text, reporter text, reason text,
              snapshot text, sender uuid, sender_name text, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.bs_is_teacher() then raise exception 'forbidden'; end if;
  return query
    select r.id, r.message_id, r.chat_id,
           coalesce(c.title, 'رسالة خاصة'), public.chat_name_of(r.reporter), r.reason, r.snapshot,
           m.sender, public.chat_name_of(m.sender), r.created_at
    from chat_reports r left join chats c on c.id = r.chat_id left join chat_messages m on m.id = r.message_id
    where not r.resolved order by r.id desc limit 200;
end $$;

create or replace function public.chat_resolve_report(p_id bigint, p_delete boolean) returns void
language plpgsql security definer set search_path = public as $$
declare mid bigint;
begin
  if not public.bs_is_teacher() then raise exception 'forbidden'; end if;
  select message_id into mid from chat_reports where id = p_id;
  if p_delete and mid is not null then
    update chat_messages set deleted = true, body = null, file_path = null, file_name = null where id = mid;
  end if;
  update chat_reports set resolved = true where id = p_id or (p_delete and message_id = mid);
end $$;

-- ---------- lists ----------
create or replace function public.chat_list()
returns table(id uuid, kind text, title text, about text, other_user uuid, role text, muted boolean, notify boolean,
              pinned_message_id bigint, invite_code text, last_read_id bigint, unread int,
              last_id bigint, last_kind text, last_body text, last_sender_name text, last_at timestamptz,
              members int, blocked boolean)
language sql stable security definer set search_path = public as $$
  with mine as (select m.* from chat_members m where m.user_id = auth.uid())
  select c.id, c.kind,
         case when c.kind = 'dm' then public.chat_name_of(o.user_id) else c.title end,
         c.about, o.user_id, mine.role, mine.muted, mine.notify, c.pinned_message_id,
         case when mine.role in ('owner','admin') then c.invite_code end,
         mine.last_read_id,
         (select count(*)::int from chat_messages x
           where x.chat_id = c.id and x.id > mine.last_read_id and x.sender <> auth.uid() and not x.deleted and x.kind <> 'system'),
         l.id, l.kind, l.body, case when l.id is not null then public.chat_name_of(l.sender) end, coalesce(l.created_at, c.created_at),
         (select count(*)::int from chat_members z where z.chat_id = c.id),
         exists(select 1 from chat_blocks b where b.blocker = auth.uid() and b.blocked = o.user_id)
  from mine
  join chats c on c.id = mine.chat_id
  left join lateral (select y.user_id from chat_members y where y.chat_id = c.id and y.user_id <> auth.uid() limit 1) o
         on c.kind = 'dm'
  left join lateral (select x.* from chat_messages x where x.chat_id = c.id and not x.deleted
                      order by x.id desc limit 1) l on true
  where c.kind <> 'dm' or l.id is not null or c.created_by = auth.uid()
  order by coalesce(l.created_at, c.created_at) desc;
$$;

create or replace function public.chat_unread_total() returns int
language sql stable security definer set search_path = public as $$
  select coalesce(sum((select count(*) from chat_messages x
           where x.chat_id = m.chat_id and x.id > m.last_read_id and x.sender <> auth.uid()
             and not x.deleted and x.kind <> 'system')), 0)::int
  from chat_members m where m.user_id = auth.uid() and m.notify;
$$;

create or replace function public.chat_profiles(p_ids uuid[])
returns table(user_id uuid, name text, is_teacher boolean)
language sql stable security definer set search_path = public as $$
  select u.auth_user_id::uuid, public.chat_name_of(u.auth_user_id::uuid), coalesce(u.is_teacher,false)
  from users u where auth.uid() is not null and u.auth_user_id::text = any(select x::text from unnest(p_ids) x);
$$;

-- ---------- grants ----------
revoke all on function public.chat_create(text,text,text), public.chat_update(uuid,text,text),
  public.chat_new_invite(uuid), public.chat_delete(uuid), public.chat_invite_info(text), public.chat_join(text),
  public.chat_leave(uuid), public.chat_add_members(uuid,uuid[]), public.chat_set_member(uuid,uuid,text),
  public.chat_members_list(uuid), public.chat_open_dm(uuid), public.chat_search_users(text),
  public.chat_block(uuid,boolean), public.chat_send(uuid,text,text,text,text,bigint,real,bigint),
  public.chat_edit(bigint,text), public.chat_delete_message(bigint), public.chat_pin(uuid,bigint),
  public.chat_react(bigint,text), public.chat_mark_read(uuid,bigint), public.chat_set_notify(uuid,boolean),
  public.chat_report(bigint,text), public.chat_reports_list(), public.chat_resolve_report(bigint,boolean),
  public.chat_list(), public.chat_unread_total(), public.chat_profiles(uuid[])
  from public, anon;
grant execute on function public.chat_create(text,text,text), public.chat_update(uuid,text,text),
  public.chat_new_invite(uuid), public.chat_delete(uuid), public.chat_invite_info(text), public.chat_join(text),
  public.chat_leave(uuid), public.chat_add_members(uuid,uuid[]), public.chat_set_member(uuid,uuid,text),
  public.chat_members_list(uuid), public.chat_open_dm(uuid), public.chat_search_users(text),
  public.chat_block(uuid,boolean), public.chat_send(uuid,text,text,text,text,bigint,real,bigint),
  public.chat_edit(bigint,text), public.chat_delete_message(bigint), public.chat_pin(uuid,bigint),
  public.chat_react(bigint,text), public.chat_mark_read(uuid,bigint), public.chat_set_notify(uuid,boolean),
  public.chat_report(bigint,text), public.chat_reports_list(), public.chat_resolve_report(bigint,boolean),
  public.chat_list(), public.chat_unread_total(), public.chat_profiles(uuid[])
  to authenticated;
grant select on public.chats, public.chat_members, public.chat_messages, public.chat_reactions, public.chat_blocks
  to authenticated;

-- ---------- realtime ----------
alter table public.chat_messages replica identity full;
alter table public.chat_reactions replica identity full;
do $$ begin
  begin alter publication supabase_realtime add table public.chat_messages; exception when others then null; end;
  begin alter publication supabase_realtime add table public.chat_reactions; exception when others then null; end;
  begin alter publication supabase_realtime add table public.chats; exception when others then null; end;
end $$;

-- ---------- storage: private bucket chat-media/<chat_id>/<file> ----------
insert into storage.buckets (id, name, public, file_size_limit)
values ('chat-media', 'chat-media', false, 20971520)
on conflict (id) do update set public = false, file_size_limit = 20971520;

drop policy if exists chat_media_read on storage.objects;
create policy chat_media_read on storage.objects for select to authenticated
  using (bucket_id = 'chat-media' and public.chat_is_member(((storage.foldername(name))[1])::uuid));

drop policy if exists chat_media_write on storage.objects;
create policy chat_media_write on storage.objects for insert to authenticated
  with check (bucket_id = 'chat-media' and public.chat_is_member(((storage.foldername(name))[1])::uuid));
