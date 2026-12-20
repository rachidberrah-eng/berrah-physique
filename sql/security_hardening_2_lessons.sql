-- Security hardening, step 2: lesson video and PDF links (20 Dec 2026).
-- Before: every logged-in user read lessons.youtube and lessons.pdf_url, and
-- lesson-pdfs was a public bucket, so the subscription could be bypassed.
-- After: links come only from lesson_media(), for the teacher, active
-- subscribers, buyers of the lesson, and free-preview lessons.
begin;

-- 1) Table reads: every column except the two links.
revoke select on public.lessons from anon, authenticated;
grant select (id, title, level, stream, unit, "order", price, hidden,
              is_free_preview, created_at, updated_at)
  on public.lessons to authenticated;

-- 2) Who may open a lesson's links.
create or replace function public.lesson_has_sub()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.users u
                 where u.auth_user_id = auth.uid()
                   and (coalesce(u.is_teacher, false)
                        or (coalesce(u.has_active_subscription, false)
                            and u.subscription_expires_at > now())));
$$;
revoke all on function public.lesson_has_sub() from public, anon;
grant execute on function public.lesson_has_sub() to authenticated;

create or replace function public.lesson_media(p_ids text[] default null)
returns table (id text, youtube text, pdf_url text)
language sql stable security definer set search_path = public as $$
  select l.id, l.youtube, l.pdf_url
  from public.lessons l
  where (p_ids is null or l.id = any (p_ids))
    and (coalesce(l.is_free_preview, false)
         or public.lesson_has_sub()
         or exists (select 1 from public.users u
                    where u.auth_user_id = auth.uid()
                      and l.id = any (u.purchased_lessons)));
$$;
revoke all on function public.lesson_media(text[]) from public;
grant execute on function public.lesson_media(text[]) to anon, authenticated;

-- 3) lesson-pdfs becomes private; files are opened with signed links.
update storage.buckets set public = false where id = 'lesson-pdfs';
drop policy if exists lesson_pdfs_public_read on storage.objects;
drop policy if exists lesson_pdfs_subscriber_read on storage.objects;
create policy lesson_pdfs_subscriber_read on storage.objects
  for select to authenticated
  using (bucket_id = 'lesson-pdfs' and public.lesson_has_sub());

commit;
