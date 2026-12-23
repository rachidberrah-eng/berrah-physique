-- Card photos are approved at once (teacher's choice, Dec 2026); the student can change it any time.
create or replace function public.seat_photo_set(p_code text, p_img text)
returns json language plpgsql security definer set search_path = public as $$
declare s record;
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  if p_img is null or p_img !~ '^data:image/jpeg;base64,[A-Za-z0-9+/=]+$' or length(p_img) > 150000 then
    return json_build_object('ok', false, 'error', 'bad_image');
  end if;
  insert into public.seat_photos(code_key, img, status, updated_at) values (s.code_key, p_img, 'approved', now())
  on conflict (code_key) do update set img = excluded.img, status = 'approved', updated_at = now();
  return json_build_object('ok', true, 'status', 'approved');
end $$;
revoke execute on function public.seat_photo_set(text, text) from public, anon, authenticated;
update public.seat_photos set status = 'approved' where status = 'pending';
