-- ============================================================
-- رسائل براح — one-to-one voice & video calls (WebRTC)
-- Signalling goes through these tables (RLS: only the two people
-- in the call can read them). Audio/video flows peer to peer.
-- Rule: a call is allowed only when the caller or the callee is a teacher.
-- Requires sql/chat.sql. Safe to re-run.
-- ============================================================

create table if not exists public.chat_calls (
  id uuid primary key default gen_random_uuid(),
  chat_id uuid not null references public.chats(id) on delete cascade,
  caller uuid not null,
  callee uuid not null,
  kind text not null check (kind in ('audio','video')),
  status text not null default 'ringing' check (status in ('ringing','accepted','declined','missed','ended','busy','failed')),
  offer jsonb,
  answer jsonb,
  created_at timestamptz default now(),
  accepted_at timestamptz,
  ended_at timestamptz
);
create index if not exists chat_calls_callee_idx on public.chat_calls(callee, created_at desc);
create index if not exists chat_calls_caller_idx on public.chat_calls(caller, created_at desc);

create table if not exists public.chat_call_ice (
  id bigserial primary key,
  call_id uuid not null references public.chat_calls(id) on delete cascade,
  from_user uuid not null,
  to_user uuid not null,
  candidate jsonb not null,
  created_at timestamptz default now()
);
create index if not exists chat_call_ice_call_idx on public.chat_call_ice(call_id);

alter table public.chat_calls enable row level security;
alter table public.chat_call_ice enable row level security;
drop policy if exists calls_read on public.chat_calls;
create policy calls_read on public.chat_calls for select to authenticated using (caller = auth.uid() or callee = auth.uid());
drop policy if exists ice_read on public.chat_call_ice;
create policy ice_read on public.chat_call_ice for select to authenticated using (to_user = auth.uid() or from_user = auth.uid());
grant select on public.chat_calls, public.chat_call_ice to authenticated;

create or replace function public.chat_user_is_teacher(p_uid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select u.is_teacher from users u where u.auth_user_id::text = p_uid::text limit 1), false);
$$;

-- Who may call in this private chat? (used by the page to show/hide the buttons)
create or replace function public.chat_can_call(p_chat uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists(
    select 1 from chats c
    join chat_members me on me.chat_id = c.id and me.user_id = auth.uid()
    join chat_members o on o.chat_id = c.id and o.user_id <> auth.uid()
    where c.id = p_chat and c.kind = 'dm'
      and (public.chat_user_is_teacher(auth.uid()) or public.chat_user_is_teacher(o.user_id))
      and not exists(select 1 from chat_blocks b where (b.blocker = auth.uid() and b.blocked = o.user_id)
                                                or (b.blocker = o.user_id and b.blocked = auth.uid())));
$$;

create or replace function public.chat_call_start(p_chat uuid, p_kind text, p_offer jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare other uuid; v uuid;
begin
  if not public.chat_can_call(p_chat) then raise exception 'call_not_allowed'; end if;
  if p_kind not in ('audio','video') then raise exception 'bad_kind'; end if;
  select user_id into other from chat_members where chat_id = p_chat and user_id <> auth.uid() limit 1;
  -- close my own stale ringing calls
  update chat_calls set status = 'missed', ended_at = now()
   where caller = auth.uid() and status = 'ringing';
  -- callee already in a live call → busy
  if exists(select 1 from chat_calls where (caller = other or callee = other)
              and (status = 'accepted' and ended_at is null and accepted_at > now() - interval '4 hours'
                   or status = 'ringing' and created_at > now() - interval '60 seconds')) then
    insert into chat_calls(chat_id, caller, callee, kind, status, ended_at)
      values (p_chat, auth.uid(), other, p_kind, 'busy', now()) returning id into v;
    return v;
  end if;
  insert into chat_calls(chat_id, caller, callee, kind, offer) values (p_chat, auth.uid(), other, p_kind, p_offer)
    returning id into v;
  return v;
end $$;

create or replace function public.chat_call_answer(p_call uuid, p_answer jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  update chat_calls set status = 'accepted', answer = p_answer, accepted_at = now()
   where id = p_call and callee = auth.uid() and status = 'ringing';
  if not found then raise exception 'call_gone'; end if;
end $$;

create or replace function public.chat_call_ice_add(p_call uuid, p_candidate jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare c chat_calls;
begin
  select * into c from chat_calls where id = p_call and (caller = auth.uid() or callee = auth.uid());
  if c.id is null or c.status not in ('ringing','accepted') then return; end if;
  insert into chat_call_ice(call_id, from_user, to_user, candidate)
    values (p_call, auth.uid(), case when c.caller = auth.uid() then c.callee else c.caller end, p_candidate);
end $$;

-- p_status: 'declined' (callee), 'missed' (caller gave up / timeout), 'ended' (either), 'failed'
create or replace function public.chat_call_end(p_call uuid, p_status text) returns void
language plpgsql security definer set search_path = public as $$
declare c chat_calls; secs int; txt text;
begin
  select * into c from chat_calls where id = p_call and (caller = auth.uid() or callee = auth.uid()) for update;
  if c.id is null or c.status not in ('ringing','accepted') then return; end if;
  if c.status = 'accepted' then p_status := case when p_status = 'failed' then 'failed' else 'ended' end;
  elsif p_status not in ('declined','missed','failed') then p_status := 'missed'; end if;
  update chat_calls set status = p_status, ended_at = now() where id = p_call;
  delete from chat_call_ice where call_id = p_call;
  secs := case when c.accepted_at is not null then extract(epoch from now() - c.accepted_at)::int else 0 end;
  txt := case c.kind when 'video' then '🎥 مكالمة فيديو' else '📞 مكالمة صوتية' end ||
         case when c.accepted_at is not null then ' · ' || (secs / 60) || ':' || lpad((secs % 60)::text, 2, '0')
              when p_status = 'declined' then ' · مرفوضة'
              else ' · فائتة' end;
  insert into chat_messages(chat_id, sender, kind, body) values (c.chat_id, c.caller, 'system', txt);
  update chats set last_message_at = now() where id = c.chat_id;
end $$;

revoke all on function public.chat_user_is_teacher(uuid), public.chat_can_call(uuid),
  public.chat_call_start(uuid,text,jsonb), public.chat_call_answer(uuid,jsonb),
  public.chat_call_ice_add(uuid,jsonb), public.chat_call_end(uuid,text) from public, anon;
grant execute on function public.chat_can_call(uuid), public.chat_call_start(uuid,text,jsonb),
  public.chat_call_answer(uuid,jsonb), public.chat_call_ice_add(uuid,jsonb), public.chat_call_end(uuid,text)
  to authenticated;

alter table public.chat_calls replica identity full;
do $$ begin
  begin alter publication supabase_realtime add table public.chat_calls; exception when others then null; end;
  begin alter publication supabase_realtime add table public.chat_call_ice; exception when others then null; end;
end $$;
