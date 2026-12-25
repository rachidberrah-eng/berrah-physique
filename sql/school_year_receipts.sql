-- Receipts of the WHOLE school year (from 1 September), so students who paid several months
-- at the start of the year are known (door, seats, cards) and get the platform opened automatically.
create or replace function public.bs_school_year_start() returns date
language sql stable as $$
  select make_date(case when extract(month from public.bs_today_dz()) >= 8 then extract(year from public.bs_today_dz())::int
                        else extract(year from public.bs_today_dz())::int - 1 end, 9, 1)
$$;

create or replace function public.bs_auto_open_from_registry() returns int
language plpgsql security definer set search_path = public as $$
declare g record; last_sync timestamptz; uids text[]; how text; exp timestamptz; rend date; n int := 0; u text; nr int;
begin
  select value into last_sync from public.school_bridge_state where key = 'arrears_synced_at';
  if last_sync is null or last_sync < now() - interval '30 minutes' then return 0; end if;

  for g in select r.* from public.school_receipts_registry r
            where r.deleted_at is null and r.paid_on >= public.bs_school_year_start()
              and (coalesce(cardinality(r.student_phones),0) > 0 or coalesce(cardinality(r.parent_phones),0) > 0)
              and not exists(select 1 from public.school_auto_opens o where o.receipt_no = r.receipt_no and o.via in ('student_phone','parent_phone','expired'))
  loop
    -- late payment: not now (it will be retried on the next sync, when the delay is cleared)
    if exists(select 1 from public.school_arrears a
               where (g.student_id is not null and a.stu_id = g.student_id)
                  or (g.student_id is null and g.student_code is not null and a.code = g.student_code)) then
      continue;
    end if;

    how := 'student_phone';
    select array_agg(distinct x.auth_user_id::text) into uids from public.users x
     where coalesce(x.is_teacher,false) = false and public.bs_phone_key(x.phone) is not null
       and public.bs_phone_key(x.phone) in (select public.bs_phone_key(t) from unnest(g.student_phones) t);
    if coalesce(cardinality(uids),0) = 0 then
      how := 'parent_phone';
      select array_agg(distinct x.auth_user_id::text) into uids from public.users x
       where coalesce(x.is_teacher,false) = false and public.bs_phone_key(x.phone) is not null
         and public.bs_phone_key(x.phone) in (select public.bs_phone_key(t) from unnest(g.parent_phones) t);
      if coalesce(cardinality(uids),0) > 1 then   -- a parent phone shared by several accounts (brothers): do not guess
        insert into public.school_auto_opens(receipt_no, student, via) values (g.receipt_no, g.student_name, 'ambiguous')
        on conflict (receipt_no) do update set via = 'ambiguous', created_at = now();
        continue;
      end if;
    end if;
    if coalesce(cardinality(uids),0) = 0 then
      insert into public.school_auto_opens(receipt_no, student, via) values (g.receipt_no, g.student_name, 'no_account')
      on conflict (receipt_no) do update set via = 'no_account', created_at = now();
      continue;
    end if;

    -- until the end of the paid round of that group, otherwise 30 days after the payment
    -- a payment of several months (e.g. 6 months at the start of the year) covers several rounds:
    -- rounds covered = amount / the round's price (min_amount), at least 1
    select greatest(1, coalesce(floor(g.amount::numeric / nullif(max(r.min_amount), 0))::int, 1)) into nr from public.school_rounds r
     where r.round_no = g.rotation_number and public.bs_same_group(g.group_name, r.group_name)
       and r.starts_on >= g.paid_on - 60;
    select max(r.ends_on) into rend from public.school_rounds r
     where r.round_no between g.rotation_number and g.rotation_number + least(nr, 12) - 1
       and public.bs_same_group(g.group_name, r.group_name)
       and r.starts_on >= g.paid_on - 60;
    exp := case when rend is not null then ((rend + 1)::timestamp at time zone 'Africa/Algiers')
                else ((g.paid_on + 30)::timestamp at time zone 'Africa/Algiers') end;
    if exp <= now() then
      insert into public.school_auto_opens(receipt_no, student, via, expires_at) values (g.receipt_no, g.student_name, 'expired', exp)
      on conflict (receipt_no) do update set via = 'expired', expires_at = exp, created_at = now();
      continue;
    end if;

    perform set_config('app.trusted_update','true',true);
    foreach u in array uids loop
      update public.users set has_active_subscription = true,
             subscription_expires_at = greatest(coalesce(subscription_expires_at, now()), exp)
       where auth_user_id::text = u;
    end loop;
    insert into public.school_auto_opens(receipt_no, auth_uid, student, via, expires_at)
    values (g.receipt_no, array_to_string(uids, ','), g.student_name, how, exp)
    on conflict (receipt_no) do update set auth_uid = excluded.auth_uid, via = excluded.via, expires_at = excluded.expires_at, created_at = now();
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function public.bs_auto_open_from_registry() from public, anon, authenticated;

-- a whole year of receipts can be more than 5000 lines
create or replace function public.bridge_push_receipts(p_token text, p_rows jsonb, p_window_from date default null)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare th text; n int := 0; d int := 0; a int := 0; o int := 0; pid uuid;
begin
  th := encode(extensions.digest(coalesce(p_token,''), 'sha256'), 'hex');
  if not exists(select 1 from public.school_bridge_tokens where token_hash = th) then
    return json_build_object('ok',false,'error','bad_token');
  end if;
  if jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) > 20000 then
    return json_build_object('ok',false,'error','bad_rows');
  end if;

  insert into public.school_receipts_registry as t (receipt_no, student_name, group_name, amount, paid_on, rotation_number, source_id,
         student_id, student_code, student_phones, parent_phones, deleted_at, pushed_at)
  select distinct on (trim(x->>'receipt_no'))
         trim(x->>'receipt_no'), nullif(trim(x->>'student_name'),''), nullif(trim(x->>'group_name'),''),
         round((x->>'amount')::numeric)::int, (x->>'paid_on')::date,
         nullif(x->>'rotation_number','')::int, nullif(x->>'source_id','')::bigint,
         nullif(x->>'student_id','')::bigint, nullif(trim(x->>'student_code'),''),
         case when jsonb_typeof(x->'student_phones') = 'array' then array(select jsonb_array_elements_text(x->'student_phones')) end,
         case when jsonb_typeof(x->'parent_phones') = 'array' then array(select jsonb_array_elements_text(x->'parent_phones')) end,
         null, now()
    from jsonb_array_elements(p_rows) x
   where public.bs_receipt_key(x->>'receipt_no') is not null and (x->>'amount') is not null
   order by trim(x->>'receipt_no'), (x->>'source_id')::bigint desc nulls last
  on conflict (receipt_no) do update set
    student_name = excluded.student_name, group_name = excluded.group_name, amount = excluded.amount,
    paid_on = excluded.paid_on, rotation_number = excluded.rotation_number, source_id = excluded.source_id,
    student_id = excluded.student_id, student_code = excluded.student_code,
    student_phones = excluded.student_phones, parent_phones = excluded.parent_phones, deleted_at = null, pushed_at = now()
  where (t.student_name, t.group_name, t.amount, t.paid_on, t.rotation_number, t.source_id, t.student_id, t.student_code,
         t.student_phones, t.parent_phones, t.deleted_at)
        is distinct from (excluded.student_name, excluded.group_name, excluded.amount, excluded.paid_on, excluded.rotation_number,
                          excluded.source_id, excluded.student_id, excluded.student_code,
                          excluded.student_phones, excluded.parent_phones, null::timestamptz);
  get diagnostics n = row_count;

  if p_window_from is not null then
    update public.school_receipts_registry r set deleted_at = now()
     where r.source = 'oEcole3' and r.deleted_at is null and r.paid_on >= p_window_from
       and not exists(select 1 from jsonb_array_elements(p_rows) x where trim(x->>'receipt_no') = r.receipt_no);
    get diagnostics d = row_count;
  end if;

  for pid in select s.id from public.school_receipts s
              where s.status = 'pending' and s.created_at > now() - interval '60 days'
                and exists(select 1 from public.school_receipts_registry g
                            where g.receipt_key = public.bs_receipt_key(s.receipt_no) and g.deleted_at is null) loop
    if public.bs_try_auto_approve(pid) then a := a + 1; end if;
  end loop;

  o := public.bs_auto_open_from_registry();

  update public.school_bridge_tokens set last_used_at = now(), last_count = jsonb_array_length(p_rows) where token_hash = th;
  return json_build_object('ok',true,'upserted',n,'deleted',d,'approved',a,'opened',o);
end $$;
revoke all on function public.bridge_push_receipts(text,jsonb,date) from public;
grant execute on function public.bridge_push_receipts(text,jsonb,date) to anon, authenticated;
