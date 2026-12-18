-- ============================================================
-- رسائل براح — phone notifications (Web Push) for calls and messages
-- push_config holds the VAPID key pair. The edge function «chat-push»
-- creates it itself on first use; nobody can read it from the browser
-- (RLS on, no policies). Requires chat.sql and chat_calls.sql. Safe to re-run.
-- ============================================================
create table if not exists public.push_config (
  id int primary key check (id = 1),
  public_key text not null,
  private_key text not null,
  created_at timestamptz default now()
);
alter table public.push_config enable row level security;
revoke all on public.push_config from anon, authenticated;

create table if not exists public.push_subscriptions (
  endpoint text primary key,
  user_id uuid not null,
  p256dh text not null,
  auth text not null,
  user_agent text,
  created_at timestamptz default now(),
  last_ok timestamptz
);
create index if not exists push_subscriptions_user_idx on public.push_subscriptions(user_id);
alter table public.push_subscriptions enable row level security;
drop policy if exists push_own on public.push_subscriptions;
create policy push_own on public.push_subscriptions for select to authenticated using (user_id = auth.uid());

create or replace function public.chat_push_save(p_endpoint text, p_p256dh text, p_auth text, p_ua text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not_logged_in'; end if;
  if p_endpoint !~ '^https://' or length(p_endpoint) > 1000 then raise exception 'bad_endpoint'; end if;
  insert into push_subscriptions(endpoint, user_id, p256dh, auth, user_agent)
    values (p_endpoint, auth.uid(), p_p256dh, p_auth, left(p_ua, 300))
  on conflict (endpoint) do update set user_id = excluded.user_id, p256dh = excluded.p256dh,
    auth = excluded.auth, user_agent = excluded.user_agent;
end $$;

create or replace function public.chat_push_remove(p_endpoint text) returns void
language sql security definer set search_path = public as $$
  delete from push_subscriptions where endpoint = p_endpoint and user_id = auth.uid();
$$;

revoke all on function public.chat_push_save(text,text,text,text), public.chat_push_remove(text) from public, anon;
grant execute on function public.chat_push_save(text,text,text,text), public.chat_push_remove(text) to authenticated;
