-- ============================================================
-- Automatic confirmation of Berrah School receipts
-- The student uploads the photo, picks his group, the round number and how many rounds he paid.
-- The subscription opens at once ONLY if the receipt number exists in
-- public.school_receipts_registry (pushed from the school software oEcole3 by the bridge)
-- in the same group, with an amount >= min_amount of the paid rounds.
-- Otherwise the receipt stays 'pending' for the teacher (review_school_receipt_multi);
-- it is approved automatically later if the bridge pushes the matching payment.
-- The teacher can still cancel a receipt afterwards (revoke_school_receipt).
-- Run sql/school_receipts_registry.sql FIRST.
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
-- The student types the round number written on the receipt and how many rounds it pays.
-- An ended round is refused. The receipt is checked against the registry of the school software.
create or replace function public.submit_school_receipt(p_receipt_no text, p_group text, p_amount int, p_receipt_url text, p_round_no int, p_rounds int default 1)
returns json language plpgsql security definer set search_path = public as $$
declare u record; rid uuid; n int; today date; cur uuid; r record; ids uuid[]; i int; need int; nulls int; s record;
begin
  if auth.uid() is null then return json_build_object('ok',false,'error','not_logged_in'); end if;
  select * into u from public.users where auth_user_id::text = auth.uid()::text limit 1;
  if not found then return json_build_object('ok',false,'error','no_profile'); end if;
  if public.bs_receipt_key(p_receipt_no) is null then return json_build_object('ok',false,'error','no_receipt_no'); end if;
  if p_round_no is null or p_round_no < 1 then return json_build_object('ok',false,'error','no_round_no'); end if;
  if exists(select 1 from public.school_receipts
             where public.bs_receipt_key(receipt_no) = public.bs_receipt_key(p_receipt_no) and status <> 'rejected') then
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
  select sum(min_amount), count(*) filter (where min_amount is null) into need, nulls
    from public.school_rounds where id = any(ids);
  if nulls = 0 and coalesce(p_amount,0) < need then
    return json_build_object('ok',false,'error','amount_too_low','need',need);
  end if;

  -- always recorded as pending first; opened only if the school software confirms it
  insert into public.school_receipts(auth_uid, phone, student_name, receipt_no, group_name, amount, receipt_url,
         status, round_ids, req_round_no, req_rounds)
  values (auth.uid(), u.phone, trim(coalesce(u.name,'')||' '||coalesce(u.lastname,'')), trim(p_receipt_no), p_group, p_amount, p_receipt_url,
         'pending', ids, p_round_no, n)
  returning id into rid;

  if public.bs_try_auto_approve(rid) then
    select * into s from public.school_receipts where id = rid;
    return json_build_object('ok',true,'id',rid,'auto',true,'expires_at',s.expires_at,'rounds',n,'round_no',p_round_no);
  end if;
  -- the reason (not found / other group / amount) is kept in admin_note for the teacher only
  return json_build_object('ok',true,'id',rid,'auto',false,'pending',true,'round_no',p_round_no);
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
