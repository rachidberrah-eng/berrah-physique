-- ============================================================
-- Game «تحدي القذيفة»: weekly leaderboard, live class challenge, online duel.
-- Everything goes through security-definer functions; tables are closed to the browser.
-- Run ONCE in Supabase SQL Editor.
-- ============================================================

-- short public name of an account: first name + first letter of the family name
create or replace function public.bs_game_name(p_uid uuid) returns text
language sql stable security definer set search_path = public as $$
  select coalesce(nullif(trim(u.name), ''), 'تلميذ') || coalesce(' ' || left(nullif(trim(u.lastname), ''), 1) || '.', '')
    from public.users u where u.auth_user_id::text = p_uid::text limit 1;
$$;

-- ---------- 1. leaderboard ----------
create table if not exists public.game_stars (
  auth_uid uuid not null, level int not null check (level between 0 and 99), stars int not null check (stars between 1 and 3),
  updated_at timestamptz not null default now(), primary key (auth_uid, level));
create table if not exists public.game_star_log (
  id bigserial primary key, auth_uid uuid not null, gained int not null, at timestamptz not null default now());
create index if not exists game_star_log_at on public.game_star_log(at);
alter table public.game_stars enable row level security;
alter table public.game_star_log enable row level security;

-- save the best stars of a level; the weekly score counts only new stars
create or replace function public.game_save(p_level int, p_stars int)
returns json language plpgsql security definer set search_path = public as $$
declare old int;
begin
  if auth.uid() is null then return json_build_object('ok', false, 'error', 'login'); end if;
  if p_level not between 0 and 99 or p_stars not between 1 and 3 then return json_build_object('ok', false, 'error', 'bad'); end if;
  select stars into old from public.game_stars where auth_uid = auth.uid() and level = p_level;
  if old is null or p_stars > old then
    insert into public.game_stars(auth_uid, level, stars) values (auth.uid(), p_level, p_stars)
    on conflict (auth_uid, level) do update set stars = excluded.stars, updated_at = now();
    insert into public.game_star_log(auth_uid, gained) values (auth.uid(), p_stars - coalesce(old, 0));
  end if;
  return json_build_object('ok', true);
end $$;

-- top 10 of the week (since Monday, Algeria time) or of all time, plus my own rank
create or replace function public.game_top(p_scope text default 'week')
returns json language plpgsql stable security definer set search_path = public as $$
declare since timestamptz := (date_trunc('week', now() at time zone 'Africa/Algiers')) at time zone 'Africa/Algiers';
begin
  return (with s as (
      select auth_uid, sum(gained)::int score, max(at) last_at from public.game_star_log
       where p_scope <> 'week' or at >= since group by auth_uid having sum(gained) > 0),
    r as (select auth_uid, score, rank() over (order by score desc, last_at asc) rk from s)
    select json_build_object('ok', true, 'scope', p_scope,
      'top', coalesce((select json_agg(json_build_object('rank', rk, 'name', public.bs_game_name(auth_uid), 'score', score, 'me', auth_uid = auth.uid()) order by rk) from (select * from r order by rk limit 10) t), '[]'::json),
      'mine', (select json_build_object('rank', rk, 'score', score) from r where auth_uid = auth.uid())));
end $$;

-- ---------- 2. live class challenge ----------
create table if not exists public.live_rooms (
  code text primary key, host uuid not null, qset jsonb not null, idx int not null default -1,
  state text not null default 'lobby' check (state in ('lobby','q','reveal','end')), q_started timestamptz, created_at timestamptz not null default now());
create table if not exists public.live_players (
  code text not null references public.live_rooms(code) on delete cascade, auth_uid uuid not null, name text not null, score int not null default 0,
  joined_at timestamptz not null default now(), primary key (code, auth_uid));
create table if not exists public.live_answers (
  code text not null references public.live_rooms(code) on delete cascade, auth_uid uuid not null, idx int not null, correct boolean not null, ms int not null, pts int not null,
  primary key (code, auth_uid, idx));
alter table public.live_rooms enable row level security;
alter table public.live_players enable row level security;
alter table public.live_answers enable row level security;

create or replace function public.live_create(p_qset jsonb)
returns json language plpgsql security definer set search_path = public as $$
declare c text;
begin
  if not public.bs_is_teacher() then return json_build_object('ok', false, 'error', 'forbidden'); end if;
  if jsonb_typeof(p_qset) <> 'array' or jsonb_array_length(p_qset) not between 1 and 40 then return json_build_object('ok', false, 'error', 'bad'); end if;
  delete from public.live_rooms where created_at < now() - interval '1 day';
  loop c := lpad((floor(random() * 10000))::int::text, 4, '0'); exit when not exists (select 1 from public.live_rooms where code = c); end loop;
  insert into public.live_rooms(code, host, qset) values (c, auth.uid(), p_qset);
  return json_build_object('ok', true, 'code', c);
end $$;

create or replace function public.live_control(p_code text, p_action text)
returns json language plpgsql security definer set search_path = public as $$
declare r public.live_rooms;
begin
  select * into r from public.live_rooms where code = p_code;
  if r.code is null or r.host <> auth.uid() then return json_build_object('ok', false, 'error', 'forbidden'); end if;
  if p_action = 'next' then
    if r.idx + 1 >= jsonb_array_length(r.qset) then update public.live_rooms set state = 'end' where code = p_code;
    else update public.live_rooms set idx = r.idx + 1, state = 'q', q_started = now() where code = p_code; end if;
  elsif p_action = 'reveal' then update public.live_rooms set state = 'reveal' where code = p_code;
  elsif p_action = 'end' then update public.live_rooms set state = 'end' where code = p_code;
  else return json_build_object('ok', false, 'error', 'bad'); end if;
  return json_build_object('ok', true);
end $$;

create or replace function public.live_join(p_code text)
returns json language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return json_build_object('ok', false, 'error', 'login'); end if;
  if not exists (select 1 from public.live_rooms where code = p_code and state <> 'end') then return json_build_object('ok', false, 'error', 'no_room'); end if;
  insert into public.live_players(code, auth_uid, name) values (p_code, auth.uid(), coalesce(public.bs_game_name(auth.uid()), 'تلميذ'))
  on conflict (code, auth_uid) do nothing;
  return json_build_object('ok', true);
end $$;

-- state for the host (full) and for students (no answer until the reveal)
create or replace function public.live_state(p_code text)
returns json language plpgsql stable security definer set search_path = public as $$
declare r public.live_rooms; q jsonb; host boolean; mine record;
begin
  select * into r from public.live_rooms where code = p_code;
  if r.code is null then return json_build_object('ok', false, 'error', 'no_room'); end if;
  host := r.host = auth.uid();
  if not host and not exists (select 1 from public.live_players where code = p_code and auth_uid = auth.uid()) then return json_build_object('ok', false, 'error', 'not_joined'); end if;
  q := case when r.idx >= 0 then r.qset -> r.idx end;
  if q is not null and not host and r.state = 'q' then q := q - 'ans' - 'sol'; end if;
  select a.correct, a.pts into mine from public.live_answers a where a.code = p_code and a.auth_uid = auth.uid() and a.idx = r.idx;
  return json_build_object('ok', true, 'host', host, 'state', r.state, 'idx', r.idx, 'total', jsonb_array_length(r.qset), 'q', q,
    'elapsed', extract(epoch from now() - r.q_started),
    'answered', (select count(*) from public.live_answers where code = p_code and idx = r.idx),
    'players', (select count(*) from public.live_players where code = p_code),
    'my', json_build_object('answered', mine.correct is not null, 'correct', mine.correct, 'pts', mine.pts,
            'score', (select score from public.live_players where code = p_code and auth_uid = auth.uid())),
    'top', coalesce((select json_agg(json_build_object('name', name, 'score', score) order by score desc, joined_at) from (select * from public.live_players where code = p_code order by score desc, joined_at limit case when host or r.state <> 'q' then 10 else 0 end) t), '[]'::json));
end $$;

create or replace function public.live_answer(p_code text, p_idx int, p_value numeric default null, p_choice int default null)
returns json language plpgsql security definer set search_path = public as $$
declare r public.live_rooms; q jsonb; ok boolean; ms int; pts int; a numeric;
begin
  select * into r from public.live_rooms where code = p_code;
  if r.code is null or r.state <> 'q' or r.idx <> p_idx then return json_build_object('ok', false, 'error', 'closed'); end if;
  if not exists (select 1 from public.live_players where code = p_code and auth_uid = auth.uid()) then return json_build_object('ok', false, 'error', 'not_joined'); end if;
  q := r.qset -> r.idx; a := (q ->> 'ans')::numeric;
  if q ? 'ch' then ok := p_choice is not null and p_choice = a::int;
  else ok := p_value is not null and abs(p_value - a) <= greatest(0.03 * abs(a), 0.05); end if;
  ms := least(600000, (extract(epoch from now() - r.q_started) * 1000)::int);
  pts := case when ok then 500 + greatest(0, 500 - ms / 60) else 0 end;
  insert into public.live_answers(code, auth_uid, idx, correct, ms, pts) values (p_code, auth.uid(), p_idx, ok, ms, pts) on conflict do nothing;
  if not found then return json_build_object('ok', false, 'error', 'already'); end if;
  update public.live_players set score = score + pts where code = p_code and auth_uid = auth.uid();
  return json_build_object('ok', true, 'correct', ok, 'pts', pts);
end $$;

-- ---------- 3. online duel ----------
create table if not exists public.duel_rooms (
  code text primary key, seed int not null, p0 uuid not null, p1 uuid, n0 text, n1 text, first int not null default 0,
  shots jsonb not null default '[]'::jsonb, state text not null default 'wait' check (state in ('wait','play','end')),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now());
alter table public.duel_rooms enable row level security;

create or replace function public.duel_create()
returns json language plpgsql security definer set search_path = public as $$
declare c text; s int := (floor(random() * 2000000000))::int;
begin
  if auth.uid() is null then return json_build_object('ok', false, 'error', 'login'); end if;
  delete from public.duel_rooms where updated_at < now() - interval '1 day';
  loop c := lpad((floor(random() * 10000))::int::text, 4, '0'); exit when not exists (select 1 from public.duel_rooms where code = c); end loop;
  insert into public.duel_rooms(code, seed, p0, n0, first) values (c, s, auth.uid(), coalesce(public.bs_game_name(auth.uid()), 'لاعب 1'), (random() < .5)::int);
  return json_build_object('ok', true, 'code', c);
end $$;

create or replace function public.duel_join(p_code text)
returns json language plpgsql security definer set search_path = public as $$
declare r public.duel_rooms;
begin
  if auth.uid() is null then return json_build_object('ok', false, 'error', 'login'); end if;
  select * into r from public.duel_rooms where code = p_code;
  if r.code is null then return json_build_object('ok', false, 'error', 'no_room'); end if;
  if r.p0 = auth.uid() or r.p1 = auth.uid() then return json_build_object('ok', true); end if;
  if r.p1 is not null then return json_build_object('ok', false, 'error', 'full'); end if;
  update public.duel_rooms set p1 = auth.uid(), n1 = coalesce(public.bs_game_name(auth.uid()), 'لاعب 2'), state = 'play', updated_at = now() where code = p_code;
  return json_build_object('ok', true);
end $$;

create or replace function public.duel_state(p_code text)
returns json language plpgsql stable security definer set search_path = public as $$
declare r public.duel_rooms;
begin
  select * into r from public.duel_rooms where code = p_code;
  if r.code is null or auth.uid() is null or (r.p0 <> auth.uid() and r.p1 is distinct from auth.uid()) then return json_build_object('ok', false, 'error', 'no_room'); end if;
  return json_build_object('ok', true, 'seed', r.seed, 'me', case when r.p0 = auth.uid() then 0 else 1 end, 'names', json_build_array(r.n0, r.n1),
    'first', r.first, 'state', r.state, 'shots', r.shots);
end $$;

-- a shot: allowed only on my turn (turn = first, then alternating); the result is computed the same way on both phones
create or replace function public.duel_shot(p_code text, p_v numeric, p_a numeric, p_end boolean default false)
returns json language plpgsql security definer set search_path = public as $$
declare r public.duel_rooms; me int; turn int;
begin
  select * into r from public.duel_rooms where code = p_code for update;
  if r.code is null or r.state <> 'play' then return json_build_object('ok', false, 'error', 'closed'); end if;
  me := case when r.p0 = auth.uid() then 0 when r.p1 = auth.uid() then 1 else -1 end;
  turn := (r.first + jsonb_array_length(r.shots)) % 2;
  if me <> turn then return json_build_object('ok', false, 'error', 'not_your_turn'); end if;
  if p_v not between 5 and 45 or p_a not between 5 and 85 then return json_build_object('ok', false, 'error', 'bad'); end if;
  update public.duel_rooms set shots = shots || jsonb_build_array(jsonb_build_object('who', me, 'v', p_v, 'a', p_a)),
    state = case when p_end then 'end' else state end, updated_at = now() where code = p_code;
  return json_build_object('ok', true);
end $$;

revoke all on function public.bs_game_name(uuid) from public, anon, authenticated;
revoke all on function public.game_save(int, int), public.game_top(text), public.live_create(jsonb), public.live_control(text, text), public.live_join(text),
  public.live_state(text), public.live_answer(text, int, numeric, int), public.duel_create(), public.duel_join(text), public.duel_state(text),
  public.duel_shot(text, numeric, numeric, boolean) from public, anon;
grant execute on function public.game_save(int, int), public.game_top(text), public.live_create(jsonb), public.live_control(text, text), public.live_join(text),
  public.live_state(text), public.live_answer(text, int, numeric, int), public.duel_create(), public.duel_join(text), public.duel_state(text),
  public.duel_shot(text, numeric, numeric, boolean) to authenticated;
