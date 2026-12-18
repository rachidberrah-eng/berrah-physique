-- ============================================================
-- رسائل براح — automatic clean-up of chat images and voice notes
-- older than 60 days (PDF files are kept). Every night at 02:30 UTC
-- pg_cron asks the edge function «chat-push» to delete the old files
-- from storage; the messages stay and show «انتهت صلاحية الملف».
-- The token that authorises the call is generated here and never
-- leaves the database. Requires chat_push.sql. Safe to re-run.
-- ============================================================
create extension if not exists pg_net;
create extension if not exists pg_cron;

alter table public.push_config add column if not exists cron_token text;
update public.push_config
   set cron_token = coalesce(cron_token, md5(random()::text || clock_timestamp()::text) || md5(random()::text))
 where id = 1;

create or replace function public.chat_media_cleanup_call() returns void
language plpgsql security definer set search_path = public as $$
declare tok text;
begin
  select cron_token into tok from push_config where id = 1;
  if tok is null then return; end if;
  perform net.http_post(
    url := 'https://exouvznkkgptvgqanawf.supabase.co/functions/v1/chat-push',
    headers := jsonb_build_object('Content-Type', 'application/json'),
    body := jsonb_build_object('action', 'cleanup', 'token', tok, 'days', 60));
end $$;
revoke all on function public.chat_media_cleanup_call() from public, anon, authenticated;

do $$ begin
  perform cron.unschedule(jobid) from cron.job where jobname = 'chat-media-cleanup';
  perform cron.schedule('chat-media-cleanup', '30 2 * * *', 'select public.chat_media_cleanup_call()');
end $$;
