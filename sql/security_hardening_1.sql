-- Security hardening, step 1 (audit of 20 Dec 2026).
-- Safe for the current app: every query that index.html makes on these
-- tables is either the user's own row or a teacher screen.
begin;

-- 1) payment_requests: its policies existed but RLS was OFF, so the public
--    anon key could read/edit/delete every payment request.
alter table public.payment_requests enable row level security;
revoke all on public.payment_requests from anon;
drop policy if exists payment_requests_insert_own on public.payment_requests;
create policy payment_requests_insert_own on public.payment_requests
  for insert to authenticated
  with check (user_id = (select u.id from public.users u where u.auth_user_id = auth.uid()));

-- 2) users: any logged-in student could list every user (phones, balances...).
drop policy if exists users_select_authenticated on public.users;
drop policy if exists users_select_own_or_teacher on public.users;
create policy users_select_own_or_teacher on public.users
  for select to authenticated
  using (auth_user_id = auth.uid() or public.is_teacher());

-- 3) coupons: students could list every coupon code. Redemption goes through
--    a server function, and coupons_teacher_all keeps the teacher's access.
drop policy if exists coupons_select_authenticated on public.coupons;

-- 4) storage: receipt photos and exam-answer photos of all students were
--    readable by any logged-in user. Files are stored under "<phone>/...".
drop policy if exists receipts_select_authenticated on storage.objects;
drop policy if exists receipts_select_own_or_teacher on storage.objects;
create policy receipts_select_own_or_teacher on storage.objects
  for select to authenticated
  using (bucket_id = 'receipts' and (public.is_teacher() or
         (storage.foldername(name))[1] = (select u.phone from public.users u where u.auth_user_id = auth.uid())));
drop policy if exists receipts_insert_authenticated on storage.objects;
drop policy if exists receipts_insert_own on storage.objects;
create policy receipts_insert_own on storage.objects
  for insert to authenticated
  with check (bucket_id = 'receipts' and
         (storage.foldername(name))[1] = (select u.phone from public.users u where u.auth_user_id = auth.uid()));

drop policy if exists exam_answers_select_authenticated on storage.objects;
drop policy if exists exam_answers_select_own_or_teacher on storage.objects;
create policy exam_answers_select_own_or_teacher on storage.objects
  for select to authenticated
  using (bucket_id = 'exam-answers' and (public.is_teacher() or
         (storage.foldername(name))[1] = (select u.phone from public.users u where u.auth_user_id = auth.uid())));
drop policy if exists exam_answers_insert_authenticated on storage.objects;
drop policy if exists exam_answers_insert_own on storage.objects;
create policy exam_answers_insert_own on storage.objects
  for insert to authenticated
  with check (bucket_id = 'exam-answers' and
         (storage.foldername(name))[1] = (select u.phone from public.users u where u.auth_user_id = auth.uid()));

commit;
