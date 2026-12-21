-- رسائل براح: علامات القراءة (21 Dec 2026). Safe to re-run.
-- DM: ✓ sent / ✓✓ read. Group: who read each message. Channel: view count.
begin;

-- kind of a chat, readable inside policies without RLS recursion
create or replace function public.chat_kind_of(p_chat uuid) returns text
language sql stable security definer set search_path = public as $$
  select kind from chats where id = p_chat;
$$;

-- Members of a DM or a group may see each other's member row (last_read_id),
-- which also lets Realtime send them the read updates. Channels stay private.
drop policy if exists cm_read on public.chat_members;
create policy cm_read on public.chat_members for select to authenticated
  using (user_id = auth.uid()
         or public.chat_role(chat_id) in ('owner','admin')
         or (public.chat_kind_of(chat_id) in ('dm','group') and public.chat_is_member(chat_id)));

-- Only write when the read position really moves (fewer Realtime events).
create or replace function public.chat_mark_read(p_chat uuid, p_upto bigint) returns void
language sql security definer set search_path = public as $$
  update chat_members set last_read_id = p_upto
   where chat_id = p_chat and user_id = auth.uid() and last_read_id < p_upto;
$$;

-- Read positions of the other members. User ids only in DMs and groups;
-- in channels only the numbers (for the view counter).
create or replace function public.chat_read_state(p_chat uuid)
returns table (user_id uuid, last_read_id bigint)
language sql stable security definer set search_path = public as $$
  select case when c.kind in ('dm','group') then m.user_id end, m.last_read_id
  from chat_members m join chats c on c.id = m.chat_id
  where m.chat_id = p_chat and m.user_id <> auth.uid() and public.chat_is_member(p_chat);
$$;
revoke all on function public.chat_read_state(uuid) from public, anon;
grant execute on function public.chat_read_state(uuid) to authenticated;
revoke all on function public.chat_kind_of(uuid) from public, anon;
grant execute on function public.chat_kind_of(uuid) to authenticated;

do $$ begin
  begin alter publication supabase_realtime add table public.chat_members; exception when others then null; end;
end $$;

commit;
