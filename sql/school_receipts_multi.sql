-- One receipt can pay several rounds in advance: access until the end of the last selected round
alter table public.school_receipts add column if not exists round_ids uuid[];
create or replace function public.review_school_receipt_multi(p_id uuid, p_action text, p_round_ids uuid[], p_note text default '')
returns json language plpgsql security definer set search_path = public as $$
declare r record; last_end date; n int; exp timestamptz;
begin
  if not public.bs_is_teacher() then return json_build_object('ok',false,'error','forbidden'); end if;
  select * into r from public.school_receipts where id = p_id for update;
  if not found then return json_build_object('ok',false,'error','not_found'); end if;
  if r.status <> 'pending' then return json_build_object('ok',false,'error','already_reviewed'); end if;
  if p_action = 'reject' then
    update public.school_receipts set status='rejected', admin_note=p_note, reviewed_at=now() where id=p_id;
    return json_build_object('ok',true);
  end if;
  select max(ends_on), count(*) into last_end, n from public.school_rounds where id = any(p_round_ids);
  if n = 0 or last_end is null then return json_build_object('ok',false,'error','no_round'); end if;
  exp := ((last_end + 1)::timestamp at time zone 'Africa/Algiers');
  update public.users set has_active_subscription = true,
         subscription_expires_at = greatest(coalesce(subscription_expires_at, now()), exp)
   where auth_user_id::text = r.auth_uid::text;
  update public.school_receipts set status='approved', round_id=p_round_ids[1], round_ids=p_round_ids, expires_at=exp,
         admin_note=p_note, reviewed_at=now() where id=p_id;
  return json_build_object('ok',true,'expires_at',exp,'rounds',n);
end $$;
grant execute on function public.review_school_receipt_multi(uuid,text,uuid[],text) to authenticated;
