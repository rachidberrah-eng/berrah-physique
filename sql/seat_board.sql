-- Teacher print view of one session: who sits where, with boy/girl. Run ONCE in Supabase SQL Editor.
create or replace function public.seat_board(p_date date, p_slot text)
returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not public.bs_is_teacher() then return json_build_object('ok', false, 'error', 'forbidden'); end if;
  return json_build_object('ok', true, 'seats', coalesce((
    select json_agg(json_build_object('seat', b.seat, 'name', b.full_name, 'grp', b.grp, 'source', b.source, 'gender', p.gender) order by b.seat)
      from public.seat_bookings b left join public.seat_profiles p on p.code_key = b.code_key
     where b.session_date = p_date and b.slot = p_slot), '[]'::json));
end $$;
revoke all on function public.seat_board(date, text) from public, anon;
grant execute on function public.seat_board(date, text) to authenticated;
