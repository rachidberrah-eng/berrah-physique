-- ============================================================
-- «اختبارات برج بوعريريج»: exams collected from the lycées of Bordj Bou Arreridj
-- One row per exam, grouped by lycée on the page. Teacher adds/removes them from the page.
-- ============================================================
create table if not exists public.bba_exams (
  id uuid primary key default gen_random_uuid(),
  lycee text not null,
  title text not null,
  level text,
  term text,
  school_year text,
  file_url text not null,
  created_at timestamptz default now()
);
alter table public.bba_exams enable row level security;
drop policy if exists bba_exams_read on public.bba_exams;
create policy bba_exams_read on public.bba_exams for select to authenticated using (true);
drop policy if exists bba_exams_write on public.bba_exams;
create policy bba_exams_write on public.bba_exams for all to authenticated using (public.bs_is_teacher()) with check (public.bs_is_teacher());

-- storage for exam files uploaded from the page (teacher only)
insert into storage.buckets (id, name, public) values ('exams','exams', true) on conflict (id) do nothing;
drop policy if exists exams_teacher_insert on storage.objects;
create policy exams_teacher_insert on storage.objects for insert to authenticated with check (bucket_id = 'exams' and public.bs_is_teacher());
drop policy if exists exams_teacher_delete on storage.objects;
create policy exams_teacher_delete on storage.objects for delete to authenticated using (bucket_id = 'exams' and public.bs_is_teacher());

insert into public.bba_exams (lycee, title, level, term, school_year, file_url)
select 'ثانوية محمد المقراني', 'اختبار الفصل الأول في العلوم الفيزيائية (3 ع ت + ر + تر)', '3 ثانوي', 'الفصل الأول', '2026/2027', '/exams/e-91f0c613be42536d/mokrani-3as-t1-2026.pdf'
where not exists (select 1 from public.bba_exams where file_url like '%mokrani-3as-t1-2026.pdf');
