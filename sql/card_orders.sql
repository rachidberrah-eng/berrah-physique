-- ============================================================
-- Student cards: the digital card is free (downloaded on the phone); the printed (physical) card costs 500 DA,
-- is ordered from the platform and paid at school when collected.
-- Run ONCE in Supabase SQL Editor.
-- ============================================================
create table if not exists public.card_orders (
  code_key   text primary key,
  status     text not null default 'ordered' check (status in ('ordered','printed','delivered','cancelled')),
  price      int  not null default 500,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.card_orders enable row level security;
drop policy if exists card_orders_teacher on public.card_orders;
create policy card_orders_teacher on public.card_orders for select to authenticated using (public.bs_is_teacher());

-- student: order the printed card (needs a photo that is not rejected)
create or replace function public.card_order(p_code text)
returns json language plpgsql security definer set search_path = public as $$
declare s record; ph text;
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  select status into ph from public.seat_photos where code_key = s.code_key;
  if ph is null or ph = 'rejected' then return json_build_object('ok', false, 'error', 'need_photo'); end if;
  insert into public.card_orders(code_key) values (s.code_key)
  on conflict (code_key) do update set status = 'ordered', updated_at = now() where card_orders.status = 'cancelled';
  return json_build_object('ok', true, 'status', (select status from public.card_orders where code_key = s.code_key));
end $$;

-- photo + card info for the student, now with the printed-card order status
create or replace function public.seat_photo_get(p_code text)
returns json language plpgsql stable security definer set search_path = public as $$
declare s record; r record; o text;
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  select * into r from public.seat_photos where code_key = s.code_key;
  select status into o from public.card_orders where code_key = s.code_key;
  return json_build_object('ok', true, 'status', r.status, 'img', r.img, 'full_name', s.full_name, 'grp', s.grp,
                           'code', lpad(s.code_key, 13, '0'), 'order', o);
end $$;

-- teacher: orders list and status changes
create or replace function public.card_orders_list()
returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not public.bs_is_teacher() then return json_build_object('ok', false, 'error', 'forbidden'); end if;
  return json_build_object('ok', true, 'items', coalesce((
    select json_agg(json_build_object('code', o.code_key, 'status', o.status, 'price', o.price, 'at', o.created_at,
                    'name', st.full_name, 'grp', st.grp, 'photo', p.status) order by o.created_at)
      from public.card_orders o
      left join lateral public.bs_seat_student(o.code_key) st on true
      left join public.seat_photos p on p.code_key = o.code_key
     where o.status <> 'cancelled'), '[]'::json));
end $$;

create or replace function public.card_order_set(p_code text, p_status text)
returns json language plpgsql security definer set search_path = public as $$
begin
  if not public.bs_is_teacher() then return json_build_object('ok', false, 'error', 'forbidden'); end if;
  if p_status not in ('ordered','printed','delivered','cancelled') then return json_build_object('ok', false, 'error', 'bad_status'); end if;
  update public.card_orders set status = p_status, updated_at = now() where code_key = public.bs_code_key(p_code);
  return json_build_object('ok', true);
end $$;

revoke all on function public.card_order(text), public.card_orders_list(), public.card_order_set(text, text) from public;
grant execute on function public.card_order(text) to anon, authenticated;
grant execute on function public.card_orders_list(), public.card_order_set(text, text) to authenticated;
