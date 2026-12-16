-- Public registration form for intensive courses (berrah.app/dawra/)
-- Visitors insert through register_course(); only the teacher can read.
create table if not exists public.course_registrations (
  id            bigint generated always as identity primary key,
  course        text        not null default 'u1-dec-2026',
  full_name     text        not null,
  phone         text        not null,
  wilaya        text,
  stream        text        not null,
  grp           text        not null,
  school_student boolean    not null default false,
  school_card   text,
  pay_method    text        not null,
  amount        integer     not null,
  note          text,
  paid          boolean     not null default false,
  created_at    timestamptz not null default now()
);
create unique index if not exists course_registrations_uniq on public.course_registrations (course, phone);
alter table public.course_registrations enable row level security;
revoke all on public.course_registrations from anon, authenticated;

create or replace function public.register_course(
  p_name text, p_phone text, p_wilaya text, p_stream text, p_grp text,
  p_school boolean, p_card text, p_pay text, p_note text)
returns json
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_name  text := trim(regexp_replace(coalesce(p_name,''), '\s+', ' ', 'g'));
  v_phone text := regexp_replace(coalesce(p_phone,''), '[^0-9]', '', 'g');
  v_amount integer;
  v_cnt integer;
begin
  if length(v_name) < 5 or length(v_name) > 80 then return json_build_object('ok', false, 'error', 'name'); end if;
  if v_phone !~ '^0[567][0-9]{8}$' then return json_build_object('ok', false, 'error', 'phone'); end if;
  if p_stream not in ('sciences','math','tech-math') then return json_build_object('ok', false, 'error', 'stream'); end if;
  if p_grp not in ('normal','special') then return json_build_object('ok', false, 'error', 'grp'); end if;
  if p_pay not in ('ccp','baridimob') then return json_build_object('ok', false, 'error', 'pay'); end if;
  select count(*) into v_cnt from course_registrations where created_at > now() - interval '1 hour';
  if v_cnt > 300 then return json_build_object('ok', false, 'error', 'busy'); end if;
  v_amount := case when p_grp = 'special' then 5000 else 2000 end;
  if coalesce(p_school, false) then v_amount := v_amount / 2; end if;
  insert into course_registrations (full_name, phone, wilaya, stream, grp, school_student, school_card, pay_method, amount, note)
  values (v_name, v_phone, left(nullif(trim(p_wilaya),''), 40), p_stream, p_grp, coalesce(p_school,false),
          left(nullif(trim(p_card),''), 30), p_pay, v_amount, left(nullif(trim(p_note),''), 300))
  on conflict (course, phone) do update
    set full_name = excluded.full_name, wilaya = excluded.wilaya, stream = excluded.stream, grp = excluded.grp,
        school_student = excluded.school_student, school_card = excluded.school_card,
        pay_method = excluded.pay_method, amount = excluded.amount, note = excluded.note;
  return json_build_object('ok', true, 'amount', v_amount);
end;
$$;
revoke all on function public.register_course(text,text,text,text,text,boolean,text,text,text) from public;
grant execute on function public.register_course(text,text,text,text,text,boolean,text,text,text) to anon, authenticated;

create or replace function public.get_course_registrations()
returns json
language plpgsql
stable
security definer
set search_path to 'public'
as $$
begin
  if not exists (select 1 from users u where u.auth_user_id = auth.uid() and coalesce(u.is_teacher, false)) then
    raise exception 'forbidden';
  end if;
  return coalesce((select json_agg(r order by r.created_at desc) from course_registrations r), '[]'::json);
end;
$$;
revoke all on function public.get_course_registrations() from public;
grant execute on function public.get_course_registrations() to authenticated;

create or replace function public.set_course_registration_paid(p_id bigint, p_paid boolean)
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
begin
  if not exists (select 1 from users u where u.auth_user_id = auth.uid() and coalesce(u.is_teacher, false)) then
    raise exception 'forbidden';
  end if;
  update course_registrations set paid = coalesce(p_paid,false) where id = p_id;
end;
$$;
revoke all on function public.set_course_registration_paid(bigint, boolean) from public;
grant execute on function public.set_course_registration_paid(bigint, boolean) to authenticated;
