-- Card photo: also return the student's full name and group so the phone can build "my card" (own data only).
create or replace function public.seat_photo_get(p_code text)
returns json language plpgsql stable security definer set search_path = public as $$
declare s record; r record;
begin
  select * into s from public.bs_seat_student(p_code);
  if s.code_key is null then return json_build_object('ok', false, 'error', 'unknown_code'); end if;
  select * into r from public.seat_photos where code_key = s.code_key;
  return json_build_object('ok', true, 'status', r.status, 'img', r.img, 'full_name', s.full_name, 'grp', s.grp, 'code', lpad(s.code_key, 13, '0'));
end $$;
