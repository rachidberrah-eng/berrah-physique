-- ============================================================
-- Teacher dashboard for Berrah School (data pushed by the oEcole bridge, read-only)
-- + student's own late-payment status.
-- Run once in Supabase SQL Editor (after school_arrears.sql).
-- ============================================================

-- Teacher: everything the "🏫 المدرسة" tab needs, in one call
create or replace function public.bs_school_dashboard()
returns json language plpgsql stable security definer set search_path = public as $$
declare today date := (now() at time zone 'Africa/Algiers')::date;
begin
  if not public.bs_is_teacher() then return json_build_object('ok',false,'error','forbidden'); end if;
  return json_build_object(
    'ok', true,
    'today', today,
    'synced_at', (select value from public.school_bridge_state where key = 'arrears_synced_at'),
    'receipts_window_from', (select min(paid_on) from public.school_receipts_registry where deleted_at is null),
    'payments', (select coalesce(json_agg(json_build_object('no',receipt_no,'name',student_name,'group',group_name,
                   'amount',amount,'round',rotation_number,'date',paid_on,'stu',student_id) order by paid_on desc, receipt_no desc), '[]')
                 from public.school_receipts_registry where deleted_at is null and paid_on >= today - 13),
    'rounds', (select coalesce(json_agg(x order by x->>'group', (x->>'round')::int nulls last), '[]') from (
                 select json_build_object('group',group_name,'round',rotation_number,'n',count(*),'sum',sum(amount)) x
                   from public.school_receipts_registry where deleted_at is null group by group_name, rotation_number) t),
    'arrears', (select coalesce(json_agg(json_build_object('stu',stu_id,'code',code,'name',full_name,'groups',groups,
                   'amount',amount,'details',details) order by amount desc nulls last), '[]') from public.school_arrears),
    'students', (select coalesce(json_agg(json_build_object('stu',stu_id,'name',n,'group',g)), '[]') from (
                   select student_id stu_id, max(student_name) n, max(group_name) g from public.school_receipts_registry
                    where deleted_at is null and student_id is not null group by student_id
                   union all
                   select a.stu_id, a.full_name, split_part(a.groups,' R',1) from public.school_arrears a
                    where not exists(select 1 from public.school_receipts_registry r where r.student_id = a.stu_id)) s),
    'users', (select coalesce(json_agg(json_build_object('name',trim(coalesce(name,'')||' '||coalesce(lastname,'')),
                 'phone',phone,'sub',has_active_subscription)), '[]') from public.users where not coalesce(is_teacher,false)),
    'links', (select coalesce(json_agg(json_build_object('stu',g.student_id,'phone',u.phone)), '[]') from (
                 select distinct g.student_id, s.auth_uid from public.school_receipts s
                   join public.school_receipts_registry g on g.receipt_key = public.bs_receipt_key(s.receipt_no)
                  where g.student_id is not null) g
                 join public.users u on u.auth_user_id::text = g.auth_uid::text)
  );
end $$;
revoke all on function public.bs_school_dashboard() from public, anon;
grant execute on function public.bs_school_dashboard() to authenticated;

-- Student: is the logged-in student in the late-payment list?
-- The student is identified by the receipts he already sent (receipt -> oEcole student).
create or replace function public.my_school_arrears()
returns json language sql stable security definer set search_path = public as $$
  select coalesce((select json_build_object('amount', a.amount, 'groups', a.groups, 'synced_at', a.synced_at)
     from public.school_arrears a
    where a.stu_id in (select g.student_id from public.school_receipts s
                         join public.school_receipts_registry g on g.receipt_key = public.bs_receipt_key(s.receipt_no)
                        where s.auth_uid::text = auth.uid()::text and g.student_id is not null)
    order by a.amount desc limit 1), json_build_object('amount', 0));
$$;
revoke all on function public.my_school_arrears() from public, anon;
grant execute on function public.my_school_arrears() to authenticated;
