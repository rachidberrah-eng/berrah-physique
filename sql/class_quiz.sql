-- سؤال بداية الحصة: اختبار مباشر في القسم من الهاتف (Dec 2026). Safe to re-run.
-- The teacher shows the question on the class screen; students answer on their phones.
-- Correct answers never leave the server before the reveal.
begin;

create table if not exists public.class_quizzes (
  id uuid primary key default gen_random_uuid(),
  code text unique not null,
  title text not null,
  questions jsonb not null,            -- [{"q":text,"o":[text..],"a":index,"t":seconds}]
  current int not null default -1,
  state text not null default 'lobby' check (state in ('lobby','question','reveal','end')),
  q_started_at timestamptz,
  created_at timestamptz not null default now()
);
create table if not exists public.class_quiz_players (
  quiz_id uuid not null references public.class_quizzes(id) on delete cascade,
  user_id uuid not null,
  name text not null,
  joined_at timestamptz not null default now(),
  primary key (quiz_id, user_id)
);
create table if not exists public.class_quiz_answers (
  quiz_id uuid not null references public.class_quizzes(id) on delete cascade,
  user_id uuid not null,
  q int not null,
  choice int not null,
  ms int not null,
  points int not null default 0,
  created_at timestamptz not null default now(),
  primary key (quiz_id, user_id, q)
);
alter table public.class_quizzes enable row level security;
alter table public.class_quiz_players enable row level security;
alter table public.class_quiz_answers enable row level security;
revoke all on public.class_quizzes, public.class_quiz_players, public.class_quiz_answers from anon, authenticated;

-- scores of one quiz: [{user_id,name,score,correct}] best first
create or replace function public.cq_board(p_id uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by x.score desc, x.name), '[]'::jsonb) from (
    select p.user_id, p.name, coalesce(sum(a.points),0)::int score, count(*) filter (where a.points > 0)::int correct
    from class_quiz_players p left join class_quiz_answers a on a.quiz_id = p.quiz_id and a.user_id = p.user_id
    where p.quiz_id = p_id group by p.user_id, p.name) x;
$$;
revoke all on function public.cq_board(uuid) from public, anon, authenticated;

-- ---------- teacher ----------
create or replace function public.quiz_create(p_title text, p_questions jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_code text; v_id uuid; q jsonb;
begin
  if not public.is_teacher() then raise exception 'forbidden'; end if;
  if coalesce(trim(p_title),'') = '' then raise exception 'title_required'; end if;
  if jsonb_typeof(p_questions) <> 'array' or jsonb_array_length(p_questions) = 0 then raise exception 'no_questions'; end if;
  for q in select * from jsonb_array_elements(p_questions) loop
    if coalesce(q->>'q','') = '' or jsonb_array_length(q->'o') < 2 or jsonb_array_length(q->'o') > 4
       or (q->>'a')::int < 0 or (q->>'a')::int >= jsonb_array_length(q->'o') then raise exception 'bad_question'; end if;
  end loop;
  loop
    v_code := lpad((floor(random()*9000)+1000)::int::text, 4, '0');
    exit when not exists (select 1 from class_quizzes where code = v_code and state <> 'end');
  end loop;
  delete from class_quizzes where code = v_code;
  insert into class_quizzes(code, title, questions) values (v_code, trim(p_title), p_questions) returning id into v_id;
  return jsonb_build_object('id', v_id, 'code', v_code);
end $$;

create or replace function public.quiz_control(p_id uuid, p_action text) returns void
language plpgsql security definer set search_path = public as $$
declare z class_quizzes%rowtype;
begin
  if not public.is_teacher() then raise exception 'forbidden'; end if;
  select * into z from class_quizzes where id = p_id for update;
  if not found then raise exception 'not_found'; end if;
  if p_action = 'next' then
    if z.current + 1 >= jsonb_array_length(z.questions) then
      update class_quizzes set state = 'end' where id = p_id;
    else
      update class_quizzes set current = z.current + 1, state = 'question', q_started_at = now() where id = p_id;
    end if;
  elsif p_action = 'reveal' then
    update class_quizzes set state = 'reveal' where id = p_id and state = 'question';
  elsif p_action = 'end' then
    update class_quizzes set state = 'end' where id = p_id;
  else raise exception 'bad_action'; end if;
end $$;

create or replace function public.quiz_host_state(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare z class_quizzes%rowtype; v_q jsonb; v_counts jsonb;
begin
  if not public.is_teacher() then raise exception 'forbidden'; end if;
  select * into z from class_quizzes where id = p_id;
  if not found then raise exception 'not_found'; end if;
  if z.current >= 0 then
    v_q := z.questions -> z.current;
    select jsonb_agg(coalesce(c.n,0) order by i) into v_counts
      from generate_series(0, jsonb_array_length(v_q->'o')-1) i
      left join (select choice, count(*) n from class_quiz_answers where quiz_id = p_id and q = z.current group by choice) c on c.choice = i;
  end if;
  return jsonb_build_object(
    'id', z.id, 'code', z.code, 'title', z.title, 'state', z.state, 'current', z.current,
    'total', jsonb_array_length(z.questions), 'question', v_q, 'counts', v_counts,
    'elapsed_ms', case when z.q_started_at is null then null else (extract(epoch from now() - z.q_started_at)*1000)::int end,
    'answered', (select count(*) from class_quiz_answers where quiz_id = p_id and q = z.current),
    'players', (select coalesce(jsonb_agg(name order by joined_at), '[]'::jsonb) from class_quiz_players where quiz_id = p_id),
    'board', public.cq_board(p_id));
end $$;

create or replace function public.quiz_list() returns jsonb
language sql stable security definer set search_path = public as $$
  select case when public.is_teacher() then coalesce((select jsonb_agg(jsonb_build_object('id',id,'code',code,'title',title,'state',state,
    'total',jsonb_array_length(questions),'questions',questions,'created_at',created_at) order by created_at desc)
    from (select * from class_quizzes order by created_at desc limit 30) z), '[]'::jsonb) end;
$$;

-- ---------- student ----------
create or replace function public.quiz_join(p_code text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare z class_quizzes%rowtype; v_name text;
begin
  if auth.uid() is null then raise exception 'not_logged_in'; end if;
  select * into z from class_quizzes where code = trim(p_code) and state <> 'end' order by created_at desc limit 1;
  if not found then raise exception 'not_found'; end if;
  select nullif(trim(coalesce(u.name,'') || ' ' || coalesce(u.lastname,'')), '') into v_name from users u where u.auth_user_id = auth.uid();
  insert into class_quiz_players(quiz_id, user_id, name) values (z.id, auth.uid(), coalesce(v_name, 'تلميذ'))
    on conflict (quiz_id, user_id) do nothing;
  return jsonb_build_object('code', z.code, 'title', z.title);
end $$;

create or replace function public.quiz_state(p_code text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare z class_quizzes%rowtype; v_q jsonb; v_mine class_quiz_answers%rowtype; v_board jsonb; v_rank int; v_score int;
begin
  if auth.uid() is null then raise exception 'not_logged_in'; end if;
  select * into z from class_quizzes where code = trim(p_code) order by created_at desc limit 1;
  if not found or not exists (select 1 from class_quiz_players where quiz_id = z.id and user_id = auth.uid()) then raise exception 'not_found'; end if;
  if z.current >= 0 then
    v_q := z.questions -> z.current;
    select * into v_mine from class_quiz_answers where quiz_id = z.id and user_id = auth.uid() and q = z.current;
  end if;
  v_board := public.cq_board(z.id);
  select r.n, (r.e->>'score')::int into v_rank, v_score
    from jsonb_array_elements(v_board) with ordinality r(e, n) where (r.e->>'user_id')::uuid = auth.uid();
  return jsonb_build_object(
    'title', z.title, 'state', z.state, 'current', z.current, 'total', jsonb_array_length(z.questions),
    'q', case when v_q is null then null else jsonb_build_object('q', v_q->'q', 'o', v_q->'o', 't', coalesce((v_q->>'t')::int, 20)) end,
    'elapsed_ms', case when z.q_started_at is null then null else (extract(epoch from now() - z.q_started_at)*1000)::int end,
    'my_choice', v_mine.choice, 'my_points', v_mine.points,
    'answer', case when z.state in ('reveal','end') and v_q is not null then (v_q->>'a')::int end,
    'score', coalesce(v_score, 0), 'rank', v_rank, 'players', jsonb_array_length(v_board));
end $$;

create or replace function public.quiz_answer(p_code text, p_q int, p_choice int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare z class_quizzes%rowtype; v_q jsonb; v_t int; v_ms int; v_pts int;
begin
  if auth.uid() is null then raise exception 'not_logged_in'; end if;
  select * into z from class_quizzes where code = trim(p_code) order by created_at desc limit 1;
  if not found or not exists (select 1 from class_quiz_players where quiz_id = z.id and user_id = auth.uid()) then raise exception 'not_found'; end if;
  if z.state <> 'question' or z.current <> p_q then raise exception 'closed'; end if;
  v_q := z.questions -> z.current; v_t := coalesce((v_q->>'t')::int, 20);
  v_ms := (extract(epoch from now() - z.q_started_at)*1000)::int;
  if v_ms > v_t*1000 + 1500 then raise exception 'closed'; end if;
  if p_choice < 0 or p_choice >= jsonb_array_length(v_q->'o') then raise exception 'bad_choice'; end if;
  v_pts := case when p_choice = (v_q->>'a')::int then 500 + greatest(0, (500 * (1 - least(v_ms, v_t*1000)::numeric / (v_t*1000)))::int) else 0 end;
  insert into class_quiz_answers(quiz_id, user_id, q, choice, ms, points) values (z.id, auth.uid(), p_q, p_choice, v_ms, v_pts)
    on conflict (quiz_id, user_id, q) do nothing;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.quiz_create(text, jsonb), public.quiz_control(uuid, text), public.quiz_host_state(uuid), public.quiz_list(),
  public.quiz_join(text), public.quiz_state(text), public.quiz_answer(text, int, int) from public, anon;
grant execute on function public.quiz_create(text, jsonb), public.quiz_control(uuid, text), public.quiz_host_state(uuid), public.quiz_list(),
  public.quiz_join(text), public.quiz_state(text), public.quiz_answer(text, int, int) to authenticated;

commit;
