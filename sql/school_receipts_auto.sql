-- ============================================================
-- Automatic confirmation of Berrah School receipts (no teacher step)
-- The student uploads the photo, picks his group and how many rounds he paid:
-- the subscription opens at once until the end of the last paid round.
-- The teacher can still cancel a receipt afterwards (revoke_school_receipt).
-- ============================================================

-- Minimum receipt amount per round (DA)
alter table public.school_rounds add column if not exists min_amount int;
update public.school_rounds set min_amount = 3000 where round_no = 5 and min_amount is null;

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
    insert into public.school_rounds(group_name, round_no, starts_on, ends_on, min_amount)
    values (r.group_name, case when r.round_no is null then null else r.round_no + 1 end, s, s + (r.ends_on - r.starts_on), r.min_amount)
    returning id into nid;
  end if;
  return nid;
end $$;

drop function if exists public.submit_school_receipt(text,text,int,text);
drop function if exists public.submit_school_receipt(text,text,int,text,int);
-- The student types the round number written on the receipt: that round (and the following
-- ones if he paid several) of his group opens at once. An ended round is refused.
create or replace function public.submit_school_receipt(p_receipt_no text, p_group text, p_amount int, p_receipt_url text, p_round_no int, p_rounds int default 1)
returns json language plpgsql security definer set search_path = public as $$
declare u record; rid uuid; n int; today date; cur uuid; r record; ids uuid[]; i int; last_end date; exp timestamptz; need int;
begin
  if auth.uid() is null then return json_build_object('ok',false,'error','not_logged_in'); end if;
  select * into u from public.users where auth_user_id::text = auth.uid()::text limit 1;
  if not found then return json_build_object('ok',false,'error','no_profile'); end if;
  if coalesce(trim(p_receipt_no),'') = '' then return json_build_object('ok',false,'error','no_receipt_no'); end if;
  if p_round_no is null or p_round_no < 1 then return json_build_object('ok',false,'error','no_round_no'); end if;
  if exists(select 1 from public.school_receipts where receipt_no = trim(p_receipt_no) and status <> 'rejected') then
    return json_build_object('ok',false,'error','duplicate');
  end if;
  n := least(greatest(coalesce(p_rounds,1),1),6);
  today := (now() at time zone 'Africa/Algiers')::date;

  select id into cur from public.school_rounds where group_name = p_group and round_no = p_round_no order by starts_on limit 1;
  if cur is null then
    -- a future round not created yet: build the consecutive rounds up to it (at most 6 ahead)
    select * into r from public.school_rounds where group_name = p_group and round_no is not null order by round_no desc limit 1;
    if not found then return json_build_object('ok',false,'error','no_rounds_for_group'); end if;
    if p_round_no < r.round_no or p_round_no > r.round_no + 6 then return json_build_object('ok',false,'error','round_not_found'); end if;
    cur := r.id;
    for i in 1..(p_round_no - r.round_no) loop cur := public.bs_next_round(cur); end loop;
  end if;
  select * into r from public.school_rounds where id = cur;
  if r.ends_on < today then return json_build_object('ok',false,'error','round_ended','ends_on',r.ends_on); end if;

  ids := array[cur];
  for i in 2..n loop
    cur := public.bs_next_round(cur);
    ids := ids || cur;
  end loop;
  select max(ends_on), coalesce(sum(min_amount),0) into last_end, need from public.school_rounds where id = any(ids);
  if coalesce(p_amount,0) < need then
    return json_build_object('ok',false,'error','amount_too_low','need',need);
  end if;
  exp := ((last_end + 1)::timestamp at time zone 'Africa/Algiers');

  perform set_config('app.trusted_update','true',true);  -- allowed by protect_sensitive_user_columns
  update public.users set has_active_subscription = true,
         subscription_expires_at = greatest(coalesce(subscription_expires_at, now()), exp)
   where auth_user_id::text = auth.uid()::text;
  insert into public.school_receipts(auth_uid, phone, student_name, receipt_no, group_name, amount, receipt_url,
         status, round_id, round_ids, expires_at, admin_note, reviewed_at)
  values (auth.uid(), u.phone, trim(coalesce(u.name,'')||' '||coalesce(u.lastname,'')), trim(p_receipt_no), p_group, p_amount, p_receipt_url,
         'approved', ids[1], ids, exp, 'تأكيد آلي — الجولة ' || p_round_no, now())
  returning id into rid;
  return json_build_object('ok',true,'id',rid,'auto',true,'expires_at',exp,'rounds',n,'round_no',p_round_no);
end $$;
grant execute on function public.submit_school_receipt(text,text,int,text,int,int) to authenticated;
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
  perform set_config('app.trusted_update','true',true);
  update public.users set subscription_expires_at = other,
         has_active_subscription = coalesce(other > now(), false)
   where auth_user_id::text = r.auth_uid::text and subscription_expires_at = r.expires_at;
  return json_build_object('ok',true);
end $$;
grant execute on function public.revoke_school_receipt(uuid,text) to authenticated;
