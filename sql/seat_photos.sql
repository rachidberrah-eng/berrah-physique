-- ============================================================
-- Student photo for the school card (Berrah School).
-- The student adds a photo on berrah.app/seat (card number), cropped in the phone to 300x360 (card frame 20x24 mm),
-- compressed JPEG (~20 KB). It stays "pending" until the teacher approves it on berrah.app/seat/photos.html.
-- Approved photos go on the printed card and on the entrance screen. Never public.
-- Run ONCE in Supabase SQL Editor.
-- ============================================================
create table if not exists public.seat_photos (
  code_key   text primary key,
  img        text not null,                         -- data:image/jpeg;base64,...
  status     text not null default 'pending' check (status in ('pending','approved','rejected')),
  updated_at timestamptz not null default now()
);
alter table public.seat_photos enable row level security;
drop policy if exists seat_photos_teacher on public.seat_photos;
create policy seat_photos_teacher on public.seat_photos for select to authenticated using (public.bs_is_teacher());

-- student: send / replace the photo (goes back to pending)
create or replace function public.seat_photo_set(p_code text, p_img text)
returns json language plpgsql security definer set search_path = public as $$
declare s record;
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  if p_img is null or p_img !~ '^data:image/jpeg;base64,[A-Za-z0-9+/=]+$' or length(p_img) > 150000 then
    return json_build_object('ok', false, 'error', 'bad_image');
  end if;
  insert into public.seat_photos(code_key, img, status, updated_at) values (s.code_key, p_img, 'pending', now())
  on conflict (code_key) do update set img = excluded.img, status = 'pending', updated_at = now();
  return json_build_object('ok', true, 'status', 'pending');
end $$;

-- student: my photo and its status
create or replace function public.seat_photo_get(p_code text)
returns json language plpgsql stable security definer set search_path = public as $$
declare s record; r record;
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  select * into r from public.seat_photos where code_key = s.code_key;
  return json_build_object('ok', true, 'status', r.status, 'img', r.img);
end $$;

-- teacher: list photos by status, with the student's name and group
create or replace function public.seat_photo_list(p_status text default 'pending')
returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not public.bs_is_teacher() then return json_build_object('ok', false, 'error', 'forbidden'); end if;
  return json_build_object('ok', true, 'items', coalesce((
    select json_agg(json_build_object('code', p.code_key, 'img', p.img, 'status', p.status, 'at', p.updated_at,
                    'name', st.full_name, 'grp', st.grp) order by p.updated_at desc)
      from public.seat_photos p
      left join lateral public.bs_seat_student(p.code_key) st on true
     where p.status = p_status), '[]'::json));
end $$;

-- teacher: approve / reject
create or replace function public.seat_photo_review(p_code text, p_status text)
returns json language plpgsql security definer set search_path = public as $$
begin
  if not public.bs_is_teacher() then return json_build_object('ok', false, 'error', 'forbidden'); end if;
  if p_status not in ('approved','rejected','pending') then return json_build_object('ok', false, 'error', 'bad_status'); end if;
  update public.seat_photos set status = p_status, updated_at = now() where code_key = public.bs_code_key(p_code);
  return json_build_object('ok', true);
end $$;

revoke all on function public.seat_photo_set(text, text), public.seat_photo_get(text),
                       public.seat_photo_list(text), public.seat_photo_review(text, text) from public;
grant execute on function public.seat_photo_set(text, text), public.seat_photo_get(text) to anon, authenticated;
grant execute on function public.seat_photo_list(text), public.seat_photo_review(text, text) to authenticated;
