-- ============================================================
-- Automatic confirmation of Berrah School receipts (no teacher step)
-- The student uploads the photo, picks his group and how many rounds he paid:
-- the subscription opens at once until the end of the last paid round.
-- The teacher can still cancel a receipt afterwards (revoke_school_receipt).
-- ============================================================

-- Round that follows p_round_id in the same group (created if missing).
-- Rounds are consecutive: same weekday as the round start, same length.
create or replace function public.bs_next_round(p_round_id uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare r record; s date; nid uuid;
begin
  select * into r from public.school_rounds where id = p_round_id;
  if not found then return null; end if;
  s := r.ends_on + 1;
  while extract(dow from s) <> extract(dow from r.starts_on) loop s := s + 1; end loop;
  select id into nid from public.school_rounds where group_name = r.group_name and starts_on = s limit 1;
  if nid is null then
    insert into public.school_rounds(group_name, round_no, starts_on, ends_on)
    values (r.group_name, case when r.round_no is null then null else r.round_no + 1 end, s, s + (r.ends_on - r.starts_on))
    returning id into nid;
  end if;
  return nid;
end $$;

drop function if exists public.submit_school_receipt(text,text,int,text);
create or replace function public.submit_school_receipt(p_receipt_no text, p_group text, p_amount int, p_receipt_url text, p_rounds int default 1)
returns json language plpgsql security definer set search_path = public as $$
declare u record; rid uuid; n int; today date; cov date; cur uuid; cur_r record; ids uuid[]; i int; last_end date; exp timestamptz;
begin
  if auth.uid() is null then return json_build_object('ok',false,'error','not_logged_in'); end if;
  select * into u from public.users where auth_user_id::text = auth.uid()::text limit 1;
  if not found then return json_build_object('ok',false,'error','no_profile'); end if;
  if coalesce(trim(p_receipt_no),'') = '' then return json_build_object('ok',false,'error','no_receipt_no'); end if;
  if exists(select 1 from public.school_receipts where receipt_no = trim(p_receipt_no) and status <> 'rejected') then
    return json_build_object('ok',false,'error','duplicate');
  end if;
  n := least(greatest(coalesce(p_rounds,1),1),6);
  today := (now() at time zone 'Africa/Algiers')::date;
  -- last day already covered by an active subscription (a new receipt pays the following round)
  if coalesce(u.has_active_subscription,false) and u.subscription_expires_at > now() then
    cov := (u.subscription_expires_at at time zone 'Africa/Algiers')::date - 1;
  end if;

  select id into cur from public.school_rounds
   where group_name = p_group and ends_on >= today and (cov is null or ends_on > cov)
   order by starts_on limit 1;
  if cur is null then
    select id into cur from public.school_rounds where group_name = p_group order by starts_on desc limit 1;
    if cur is null then
      -- group has no rounds yet: keep it for the teacher
      insert into public.school_receipts(auth_uid, phone, student_name, receipt_no, group_name, amount, receipt_url)
      values (auth.uid(), u.phone, trim(coalesce(u.name,'')||' '||coalesce(u.lastname,'')), trim(p_receipt_no), p_group, p_amount, p_receipt_url)
      returning id into rid;
      return json_build_object('ok',true,'id',rid,'auto',false);
    end if;
    for i in 1..60 loop
      select * into cur_r from public.school_rounds where id = cur;
      exit when cur_r.ends_on >= today and (cov is null or cur_r.ends_on > cov);
      cur := public.bs_next_round(cur);
    end loop;
  end if;

  ids := array[cur];
  for i in 2..n loop
    cur := public.bs_next_round(cur);
    ids := ids || cur;
  end loop;
  select max(ends_on) into last_end from public.school_rounds where id = any(ids);
  exp := ((last_end + 1)::timestamp at time zone 'Africa/Algiers');

  update public.users set has_active_subscription = true,
         subscription_expires_at = greatest(coalesce(subscription_expires_at, now()), exp)
   where auth_user_id::text = auth.uid()::text;
  insert into public.school_receipts(auth_uid, phone, student_name, receipt_no, group_name, amount, receipt_url,
         status, round_id, round_ids, expires_at, admin_note, reviewed_at)
  values (auth.uid(), u.phone, trim(coalesce(u.name,'')||' '||coalesce(u.lastname,'')), trim(p_receipt_no), p_group, p_amount, p_receipt_url,
         'approved', ids[1], ids, exp, 'تأكيد آلي', now())
  returning id into rid;
  return json_build_object('ok',true,'id',rid,'auto',true,'expires_at',exp,'rounds',n);
end $$;
grant execute on function public.submit_school_receipt(text,text,int,text,int) to authenticated;
grant execute on function public.bs_next_round(uuid) to authenticated;

-- Teacher cancels a receipt that was confirmed automatically (fake / wrong photo)
create or replace function public.revoke_school_receipt(p_id uuid, p_note text default '')
returns json language plpgsql security definer set search_path = public as $$
declare r record; other timestamptz;
begin
  if not public.bs_is_teacher() then return json_build_object('ok',false,'error','forbidden'); end if;
  select * into r from public.school_receipts where id = p_id for update;
  if not found then return json_build_object('ok',false,'error','not_found'); end if;
  if r.status <> 'approved' then return json_build_object('ok',false,'error','not_approved'); end if;
  update public.school_receipts set status='rejected', admin_note=coalesce(nullif(p_note,''),'أُلغي من طرف الأستاذ'), reviewed_at=now() where id=p_id;
  select max(expires_at) into other from public.school_receipts where auth_uid = r.auth_uid and status='approved' and id <> p_id;
  update public.users set subscription_expires_at = other,
         has_active_subscription = coalesce(other > now(), false)
   where auth_user_id::text = r.auth_uid::text and subscription_expires_at = r.expires_at;
  return json_build_object('ok',true);
end $$;
grant execute on function public.revoke_school_receipt(uuid,text) to authenticated;
