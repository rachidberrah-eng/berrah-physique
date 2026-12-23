-- ============================================================
-- Seat booking + card photo + printed card: only from the student's own berrah.app account (logged in).
-- The account is linked to the school card through the student's own receipts (receipt -> oEcole student),
-- or, once, by typing the card number (first account to link a card keeps it).
-- The old code-based functions are no longer callable from the browser.
-- Run ONCE in Supabase SQL Editor (after card_orders.sql).
-- ============================================================
create table if not exists public.student_links (
  auth_uid  uuid primary key,
  code_key  text not null unique,
  linked_at timestamptz not null default now()
);
alter table public.student_links enable row level security;
drop policy if exists student_links_teacher on public.student_links;
create policy student_links_teacher on public.student_links for all to authenticated
  using (public.bs_is_teacher()) with check (public.bs_is_teacher());

-- the card (code_key) of the logged-in account, or null
create or replace function public.bs_my_code() returns text
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select code_key from public.student_links where auth_uid = auth.uid()),
    (select public.bs_code_key(g.student_code)
       from public.school_receipts s
       join public.school_receipts_registry g on g.receipt_key = public.bs_receipt_key(s.receipt_no)
      where s.auth_uid = auth.uid() and g.deleted_at is null and public.bs_code_key(g.student_code) is not null
      order by g.paid_on desc nulls last limit 1));
$$;

-- is this card already used by another account (link or receipts)?
create or replace function public.bs_code_taken(p_key text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists(select 1 from public.student_links where code_key = p_key and auth_uid <> auth.uid())
      or exists(select 1 from public.school_receipts s
                  join public.school_receipts_registry g on g.receipt_key = public.bs_receipt_key(s.receipt_no)
                 where public.bs_code_key(g.student_code) = p_key and s.auth_uid <> auth.uid());
$$;

-- link the account to a card number, once
create or replace function public.my_card_link(p_code text)
returns json language plpgsql security definer set search_path = public as $$
declare s record; k text;
begin
  if auth.uid() is null then return json_build_object('ok', false, 'error', 'login'); end if;
  if public.bs_my_code() is not null then return json_build_object('ok', true, 'already', true); end if;
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  if public.bs_code_taken(s.code_key) then return json_build_object('ok', false, 'error', 'taken'); end if;
  insert into public.student_links(auth_uid, code_key) values (auth.uid(), s.code_key);
  return json_build_object('ok', true);
end $$;

create or replace function public.bs_my_or_fail() returns text
language plpgsql stable security definer set search_path = public as $$
declare k text;
begin
  if auth.uid() is null then raise exception 'login'; end if;
  k := public.bs_my_code(); if k is null then raise exception 'not_linked'; end if;
  return k;
end $$;

create or replace function public.my_seat_get(p_date date default null, p_slot text default null)
returns json language plpgsql security definer set search_path = public as $$
declare k text := public.bs_my_code();
begin
  if auth.uid() is null then return json_build_object('ok', false, 'error', 'login'); end if;
  if k is null then return json_build_object('ok', false, 'error', 'not_linked'); end if;
  return public.seat_get(k, p_date, p_slot);
end $$;
create or replace function public.my_seat_book(p_date date, p_slot text, p_seat int)
returns json language sql security definer set search_path = public as $$ select public.seat_book(public.bs_my_or_fail(), p_date, p_slot, p_seat) $$;
create or replace function public.my_seat_cancel(p_date date)
returns json language sql security definer set search_path = public as $$ select public.seat_cancel(public.bs_my_or_fail(), p_date) $$;
create or replace function public.my_seat_set_gender(p_gender text)
returns json language sql security definer set search_path = public as $$ select public.seat_set_gender(public.bs_my_or_fail(), p_gender) $$;
create or replace function public.my_photo_get()
returns json language sql security definer set search_path = public as $$ select public.seat_photo_get(public.bs_my_or_fail()) $$;
create or replace function public.my_photo_set(p_img text)
returns json language sql security definer set search_path = public as $$ select public.seat_photo_set(public.bs_my_or_fail(), p_img) $$;
create or replace function public.my_card_order()
returns json language sql security definer set search_path = public as $$ select public.card_order(public.bs_my_or_fail()) $$;

revoke all on function public.bs_my_code(), public.bs_code_taken(text), public.bs_my_or_fail(), public.my_card_link(text),
  public.my_seat_get(date, text), public.my_seat_book(date, text, int), public.my_seat_cancel(date), public.my_seat_set_gender(text),
  public.my_photo_get(), public.my_photo_set(text), public.my_card_order() from public, anon;
grant execute on function public.my_card_link(text), public.my_seat_get(date, text), public.my_seat_book(date, text, int),
  public.my_seat_cancel(date), public.my_seat_set_gender(text), public.my_photo_get(), public.my_photo_set(text), public.my_card_order()
  to authenticated;

-- close the old doors: name login and card-number functions are no longer callable from the browser
revoke execute on function public.seat_name_login(text, text, text), public.seat_get(text, date, text), public.seat_book(text, date, text, int),
  public.seat_cancel(text, date), public.seat_set_gender(text, text), public.seat_photo_get(text), public.seat_photo_set(text, text),
  public.card_order(text) from public, anon, authenticated;
