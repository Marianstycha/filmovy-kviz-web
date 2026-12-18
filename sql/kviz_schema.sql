-- =====================================================================
-- FILMOVÝ KVÍZ — veřejná webová verze (GitHub Pages + Supabase kin)
-- Tabulky kviz_* + RPC funkce. Spustit JEDNOU v SQL editoru projektu
-- pokladní správy kin (Lovable Cloud / Supabase). Bezpečné i opakovaně
-- (IF NOT EXISTS / OR REPLACE). Žádná data pokladny se nemění.
-- Pravidla: 8 témat × přesně 15 otázek (1.–5. lehké, 6.–15. těžké),
-- správná odpověď 1 bod, téma melodií 3 body — body počítá vždy server.
-- Admin kód Správy je 1950 (změna: uprav konstantu v kviz_check_code).
-- =====================================================================

create table if not exists public.kviz_rounds (
  id bigint generated always as identity primary key,
  title text not null,
  event_label text,
  is_sample boolean not null default false,
  is_rehearsal boolean not null default false,
  registration_open boolean not null default true,
  timer_seconds int not null default 30,
  live_phase text not null default 'waiting',  -- waiting|open|closed|reveal|standings|finished
  live_theme_index int not null default -1,
  live_question_index int not null default -1,
  live_opened_at timestamptz,
  live_deadline_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.kviz_themes (
  id bigint generated always as identity primary key,
  round_id bigint not null references public.kviz_rounds(id) on delete cascade,
  name text not null,
  position int not null,           -- 1..8
  is_melody boolean not null default false,
  unique (round_id, position)
);

create table if not exists public.kviz_questions (
  id bigint generated always as identity primary key,
  theme_id bigint not null references public.kviz_themes(id) on delete cascade,
  position int not null,           -- 1..15
  difficulty text not null default 'easy',  -- easy (1-5) | hard (6-15)
  text text not null,
  options jsonb not null,          -- pole 4 možností A-D
  correct_index int not null,      -- 0..3
  explanation text,
  points int not null default 1,   -- server: melodie 3, ostatní 1
  media_type text not null default 'text',  -- text|audio|video|image|emoji
  media_url text,
  unique (theme_id, position)
);

create table if not exists public.kviz_teams (
  id bigint generated always as identity primary key,
  round_id bigint not null references public.kviz_rounds(id) on delete cascade,
  name text not null,
  captain text,
  email text,
  phone text,
  is_paper boolean not null default false,
  team_token text not null default encode(gen_random_bytes(16), 'hex'),
  created_at timestamptz not null default now()
);

create table if not exists public.kviz_answers (
  id bigint generated always as identity primary key,
  team_id bigint not null references public.kviz_teams(id) on delete cascade,
  question_id bigint not null references public.kviz_questions(id) on delete cascade,
  chosen_index int,                -- null = bez odpovědi (jen papír)
  correct boolean not null default false,
  points_earned int not null default 0,
  answered_at timestamptz not null default now(),
  unique (team_id, question_id)
);

create table if not exists public.kviz_standings (
  id bigint generated always as identity primary key,
  round_id bigint not null references public.kviz_rounds(id) on delete cascade,
  theme_id bigint references public.kviz_themes(id) on delete cascade,
  snapshot jsonb not null,         -- pořadí po tématu
  created_at timestamptz not null default now()
);

-- Přístup jen přes RPC (SECURITY DEFINER). Přímý přístup k tabulkám anon nemá.
alter table public.kviz_rounds enable row level security;
alter table public.kviz_themes enable row level security;
alter table public.kviz_questions enable row level security;
alter table public.kviz_teams enable row level security;
alter table public.kviz_answers enable row level security;
alter table public.kviz_standings enable row level security;

-- ---------- pomocné ----------
create or replace function public.kviz_check_code(p_code text) returns boolean
language sql immutable as $$ select coalesce(p_code, '') = '1950' $$;

create or replace function public.kviz_current_round_id() returns bigint
language sql stable as $$
  select id from public.kviz_rounds order by id desc limit 1 $$;

create or replace function public.kviz_points_for(p_theme_id bigint) returns int
language sql stable as $$
  select case when is_melody then 3 else 1 end from public.kviz_themes where id = p_theme_id $$;

-- Pořadí: celkové body, pak body za dané téma, pak dřívější poslední odpověď
create or replace function public.kviz_compute_standings(p_round_id bigint, p_theme_id bigint default null)
returns jsonb language plpgsql stable as $$
declare v jsonb;
begin
  select coalesce(jsonb_agg(row_to_json(s)::jsonb order by s.total desc, s.theme_points desc, s.last_at asc), '[]'::jsonb)
  into v
  from (
    select t.id as team_id, t.name, t.is_paper,
      coalesce(sum(a.points_earned), 0) as total,
      coalesce(sum(a.points_earned) filter (where q.theme_id = p_theme_id), 0) as theme_points,
      max(a.answered_at) as last_at
    from public.kviz_teams t
    left join public.kviz_answers a on a.team_id = t.id
    left join public.kviz_questions q on q.id = a.question_id
    where t.round_id = p_round_id
    group by t.id, t.name, t.is_paper
  ) s;
  return v;
end $$;

-- ---------- veřejný stav hry (tým + plátno, bez tajemství) ----------
create or replace function public.kviz_get_state(p_round_id bigint default null)
returns jsonb language plpgsql stable as $$
declare
  v_round public.kviz_rounds%rowtype;
  v_theme public.kviz_themes%rowtype;
  v_q public.kviz_questions%rowtype;
  v_current jsonb := null;
  v_review jsonb := null;
  v_answered jsonb;
  v_answered_count int;
  v_teams_total int;
begin
  select * into v_round from public.kviz_rounds
   where id = coalesce(p_round_id, public.kviz_current_round_id());
  if v_round.id is null then return jsonb_build_object('error', 'no_round'); end if;

  if v_round.live_theme_index >= 0 then
    select * into v_theme from public.kviz_themes
     where round_id = v_round.id and position = v_round.live_theme_index + 1;
  end if;

  if v_theme.id is not null and v_round.live_question_index >= 0 then
    select * into v_q from public.kviz_questions
     where theme_id = v_theme.id and position = v_round.live_question_index + 1;
  end if;

  if v_q.id is not null then
    v_current := jsonb_build_object(
      'id', v_q.id, 'position', v_q.position, 'difficulty', v_q.difficulty,
      'text', v_q.text, 'options', v_q.options, 'points', v_q.points,
      'media_type', v_q.media_type, 'media_url', v_q.media_url,
      'theme_name', v_theme.name, 'theme_position', v_theme.position);
    -- správné odpovědi a vysvětlení až po odhalení celého tématu moderátorem
    if v_round.live_phase in ('reveal', 'standings', 'finished') then
      select coalesce(jsonb_agg(jsonb_build_object(
        'position', q.position, 'text', q.text, 'options', q.options,
        'correct_index', q.correct_index, 'explanation', q.explanation,
        'points', q.points, 'media_type', q.media_type, 'media_url', q.media_url,
        'distribution', (
          select coalesce(jsonb_agg(cnt), '[]'::jsonb) from (
            select a.chosen_index, count(*) as cnt
            from public.kviz_answers a join public.kviz_teams t on t.id = a.team_id
            where a.question_id = q.id and t.round_id = v_round.id
            group by a.chosen_index) d)
      ) order by q.position), '[]'::jsonb)
      into v_review
      from public.kviz_questions q where q.theme_id = v_theme.id;
    end if;
  end if;

  select coalesce(jsonb_agg(t.name order by a.answered_at), '[]'::jsonb), count(*)
    into v_answered, v_answered_count
    from public.kviz_answers a join public.kviz_teams t on t.id = a.team_id
   where a.question_id = v_q.id and t.is_paper = false;
  select count(*) into v_teams_total from public.kviz_teams
   where round_id = v_round.id and is_paper = false;

  return jsonb_build_object(
    'round', jsonb_build_object(
      'id', v_round.id, 'title', v_round.title, 'event_label', v_round.event_label,
      'is_sample', v_round.is_sample, 'is_rehearsal', v_round.is_rehearsal,
      'registration_open', v_round.registration_open,
      'timer_seconds', v_round.timer_seconds,
      'phase', v_round.live_phase,
      'theme_index', v_round.live_theme_index,
      'question_index', v_round.live_question_index,
      'deadline_at', v_round.live_deadline_at,
      'server_now', now()),
    'themes', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', th.id, 'name', th.name, 'position', th.position, 'is_melody', th.is_melody,
        'question_count', (select count(*) from public.kviz_questions q where q.theme_id = th.id)
      ) order by th.position), '[]'::jsonb)
      from public.kviz_themes th where th.round_id = v_round.id),
    'current_question', v_current,
    'topic_review', v_review,
    'answered_teams', coalesce(v_answered, '[]'::jsonb),
    'answered_count', coalesce(v_answered_count, 0),
    'teams_total', coalesce(v_teams_total, 0),
    'teams', (
      select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'is_paper', t.is_paper) order by t.created_at), '[]'::jsonb)
      from public.kviz_teams t where t.round_id = v_round.id),
    'standings', public.kviz_compute_standings(v_round.id, v_theme.id),
    'last_snapshot', (
      select s.snapshot from public.kviz_standings s
      where s.round_id = v_round.id order by s.id desc limit 1)
  );
end $$;

-- ---------- registrace týmu ----------
create or replace function public.kviz_register_team(
  p_round_id bigint, p_name text, p_captain text, p_email text, p_phone text)
returns jsonb language plpgsql as $$
declare v_round public.kviz_rounds%rowtype; v_team public.kviz_teams%rowtype;
begin
  select * into v_round from public.kviz_rounds where id = p_round_id;
  if v_round.id is null then return jsonb_build_object('error', 'no_round'); end if;
  if not v_round.registration_open then return jsonb_build_object('error', 'registration_closed'); end if;
  if coalesce(trim(p_name), '') = '' then return jsonb_build_object('error', 'name_required'); end if;
  if exists (select 1 from public.kviz_teams where round_id = p_round_id and lower(name) = lower(trim(p_name))) then
    return jsonb_build_object('error', 'name_taken');
  end if;
  insert into public.kviz_teams (round_id, name, captain, email, phone)
  values (p_round_id, trim(p_name), p_captain, p_email, p_phone)
  returning * into v_team;
  return jsonb_build_object('team_id', v_team.id, 'team_token', v_team.team_token, 'name', v_team.name);
end $$;

-- ---------- odpověď týmu (body počítá server, správnost se neprozrazuje) ----------
create or replace function public.kviz_submit_answer(
  p_team_id bigint, p_token text, p_question_id bigint, p_chosen int)
returns jsonb language plpgsql as $$
declare
  v_team public.kviz_teams%rowtype; v_q public.kviz_questions%rowtype;
  v_round public.kviz_rounds%rowtype; v_theme public.kviz_themes%rowtype;
begin
  select * into v_team from public.kviz_teams where id = p_team_id and team_token = p_token;
  if v_team.id is null then return jsonb_build_object('error', 'bad_team'); end if;
  if v_team.is_paper then return jsonb_build_object('error', 'paper_team'); end if;
  select * into v_q from public.kviz_questions where id = p_question_id;
  select * into v_theme from public.kviz_themes where id = v_q.theme_id;
  select * into v_round from public.kviz_rounds where id = v_team.round_id;
  -- jen právě otevřená otázka a jen do uzávěrky
  if v_round.live_phase <> 'open'
     or v_round.live_theme_index + 1 <> v_theme.position
     or v_round.live_question_index + 1 <> v_q.position then
    return jsonb_build_object('error', 'not_open');
  end if;
  if v_round.live_deadline_at is not null and now() > v_round.live_deadline_at then
    return jsonb_build_object('error', 'time_out');
  end if;
  if p_chosen is null or p_chosen < 0 or p_chosen > 3 then
    return jsonb_build_object('error', 'bad_choice');
  end if;
  insert into public.kviz_answers (team_id, question_id, chosen_index, correct, points_earned)
  values (p_team_id, p_question_id, p_chosen,
          p_chosen = v_q.correct_index,
          case when p_chosen = v_q.correct_index then v_q.points else 0 end)
  on conflict (team_id, question_id) do nothing;
  if not found then return jsonb_build_object('error', 'already_answered'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- ---------- moderátorské kroky (Plátno, kód 1950) ----------
create or replace function public.kviz_host_action(
  p_code text, p_round_id bigint, p_action text, p_payload jsonb default '{}'::jsonb)
returns jsonb language plpgsql as $$
declare
  v public.kviz_rounds%rowtype; v_theme public.kviz_themes%rowtype;
  v_theme_count int; v_q_count int;
begin
  if not public.kviz_check_code(p_code) then return jsonb_build_object('error', 'bad_code'); end if;
  select * into v from public.kviz_rounds where id = p_round_id;
  if v.id is null then return jsonb_build_object('error', 'no_round'); end if;
  select count(*) into v_theme_count from public.kviz_themes where round_id = v.id;

  if p_action = 'start' then
    update public.kviz_rounds set live_phase = 'open', live_theme_index = 0,
      live_question_index = 0, live_opened_at = now(), live_deadline_at = null where id = v.id;
  elsif p_action = 'start_timer' then
    update public.kviz_rounds set live_deadline_at = now() + make_interval(secs => v.timer_seconds),
      live_opened_at = now() where id = v.id;
  elsif p_action = 'close' then
    update public.kviz_rounds set live_phase = 'closed', live_deadline_at = null where id = v.id;
  elsif p_action = 'next_question' then
    select * into v_theme from public.kviz_themes where round_id = v.id and position = v.live_theme_index + 1;
    select count(*) into v_q_count from public.kviz_questions where theme_id = v_theme.id;
    if v.live_question_index + 2 > v_q_count then
      return jsonb_build_object('error', 'last_question_use_reveal');
    end if;
    update public.kviz_rounds set live_phase = 'open',
      live_question_index = live_question_index + 1,
      live_opened_at = now(), live_deadline_at = null where id = v.id;
  elsif p_action = 'reveal' then
    -- odhalení správných odpovědí celého tématu — jen ručně moderátorem
    update public.kviz_rounds set live_phase = 'reveal', live_deadline_at = null where id = v.id;
  elsif p_action = 'standings' then
    select * into v_theme from public.kviz_themes where round_id = v.id and position = v.live_theme_index + 1;
    insert into public.kviz_standings (round_id, theme_id, snapshot)
    values (v.id, v_theme.id, public.kviz_compute_standings(v.id, v_theme.id));
    update public.kviz_rounds set live_phase = 'standings' where id = v.id;
  elsif p_action = 'next_topic' then
    if v.live_theme_index + 2 > v_theme_count then
      update public.kviz_rounds set live_phase = 'finished', live_deadline_at = null where id = v.id;
    else
      update public.kviz_rounds set live_phase = 'open',
        live_theme_index = live_theme_index + 1, live_question_index = 0,
        live_opened_at = now(), live_deadline_at = null where id = v.id;
    end if;
  elsif p_action = 'finish' then
    update public.kviz_rounds set live_phase = 'finished', live_deadline_at = null where id = v.id;
  elsif p_action = 'pause' then
    update public.kviz_rounds set live_phase = 'waiting', live_deadline_at = null where id = v.id;
  else
    return jsonb_build_object('error', 'unknown_action');
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- ---------- Správa: úplný stav ----------
create or replace function public.kviz_admin_get_state(p_code text, p_round_id bigint default null)
returns jsonb language plpgsql stable as $$
declare v_round public.kviz_rounds%rowtype; v_pub jsonb;
begin
  if not public.kviz_check_code(p_code) then return jsonb_build_object('error', 'bad_code'); end if;
  select * into v_round from public.kviz_rounds where id = coalesce(p_round_id, public.kviz_current_round_id());
  if v_round.id is null then return jsonb_build_object('error', 'no_round'); end if;
  v_pub := public.kviz_get_state(v_round.id);
  return v_pub || jsonb_build_object(
    'rounds', (
      select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'title', r.title,
        'is_sample', r.is_sample, 'is_rehearsal', r.is_rehearsal) order by r.id), '[]'::jsonb)
      from public.kviz_rounds r),
    'admin_themes', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', th.id, 'name', th.name, 'position', th.position, 'is_melody', th.is_melody,
        'questions', (
          select coalesce(jsonb_agg(jsonb_build_object(
            'id', q.id, 'position', q.position, 'difficulty', q.difficulty, 'text', q.text,
            'options', q.options, 'correct_index', q.correct_index, 'explanation', q.explanation,
            'points', q.points, 'media_type', q.media_type, 'media_url', q.media_url
          ) order by q.position), '[]'::jsonb)
          from public.kviz_questions q where q.theme_id = th.id)
      ) order by th.position), '[]'::jsonb)
      from public.kviz_themes th where th.round_id = v_round.id),
    'admin_teams', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', t.id, 'name', t.name, 'captain', t.captain, 'email', t.email, 'phone', t.phone,
        'is_paper', t.is_paper, 'created_at', t.created_at,
        'answers', (
          select coalesce(jsonb_agg(jsonb_build_object(
            'question_id', a.question_id, 'chosen_index', a.chosen_index,
            'correct', a.correct, 'points_earned', a.points_earned) order by a.id), '[]'::jsonb)
          from public.kviz_answers a where a.team_id = t.id)
      ) order by t.created_at), '[]'::jsonb)
      from public.kviz_teams t where t.round_id = v_round.id)
  );
end $$;

-- ---------- Správa: kolo / téma / otázka ----------
create or replace function public.kviz_admin_create_round(
  p_code text, p_title text, p_event_label text, p_timer_seconds int default 30)
returns jsonb language plpgsql as $$
declare v_id bigint;
begin
  if not public.kviz_check_code(p_code) then return jsonb_build_object('error', 'bad_code'); end if;
  insert into public.kviz_rounds (title, event_label, timer_seconds)
  values (p_title, p_event_label, coalesce(p_timer_seconds, 30)) returning id into v_id;
  return jsonb_build_object('round_id', v_id);
end $$;

create or replace function public.kviz_admin_set_round(
  p_code text, p_round_id bigint, p_title text, p_event_label text,
  p_registration_open boolean, p_timer_seconds int)
returns jsonb language plpgsql as $$
begin
  if not public.kviz_check_code(p_code) then return jsonb_build_object('error', 'bad_code'); end if;
  update public.kviz_rounds set title = coalesce(p_title, title),
    event_label = coalesce(p_event_label, event_label),
    registration_open = coalesce(p_registration_open, registration_open),
    timer_seconds = coalesce(p_timer_seconds, timer_seconds)
  where id = p_round_id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.kviz_admin_save_theme(
  p_code text, p_round_id bigint, p_theme_id bigint, p_name text, p_position int, p_is_melody boolean)
returns jsonb language plpgsql as $$
declare v_id bigint;
begin
  if not public.kviz_check_code(p_code) then return jsonb_build_object('error', 'bad_code'); end if;
  if p_theme_id is not null then
    update public.kviz_themes set name = p_name, is_melody = coalesce(p_is_melody, is_melody)
    where id = p_theme_id;
    -- přebodování otázek tématu podle příznaku melodie
    update public.kviz_questions set points = case when p_is_melody then 3 else 1 end
    where theme_id = p_theme_id;
    return jsonb_build_object('ok', true, 'theme_id', p_theme_id);
  end if;
  if (select count(*) from public.kviz_themes where round_id = p_round_id) >= 8 then
    return jsonb_build_object('error', 'max_themes');
  end if;
  insert into public.kviz_themes (round_id, name, position, is_melody)
  values (p_round_id, p_name, p_position, coalesce(p_is_melody, false)) returning id into v_id;
  return jsonb_build_object('ok', true, 'theme_id', v_id);
end $$;

create or replace function public.kviz_admin_save_question(
  p_code text, p_theme_id bigint, p_question_id bigint, p_position int, p_text text,
  p_options jsonb, p_correct_index int, p_explanation text, p_media_type text, p_media_url text)
returns jsonb language plpgsql as $$
declare v_count int; v_pos int;
begin
  if not public.kviz_check_code(p_code) then return jsonb_build_object('error', 'bad_code'); end if;
  if jsonb_array_length(p_options) <> 4 then return jsonb_build_object('error', 'need_4_options'); end if;
  if p_question_id is not null then
    select position into v_pos from public.kviz_questions where id = p_question_id;
    update public.kviz_questions set text = p_text, options = p_options,
      correct_index = p_correct_index, explanation = p_explanation,
      media_type = coalesce(p_media_type, 'text'), media_url = p_media_url,
      points = public.kviz_points_for(p_theme_id),
      difficulty = case when v_pos <= 5 then 'easy' else 'hard' end
    where id = p_question_id;
    return jsonb_build_object('ok', true, 'question_id', p_question_id);
  end if;
  select count(*) into v_count from public.kviz_questions where theme_id = p_theme_id;
  if v_count >= 15 then return jsonb_build_object('error', 'max_15_questions'); end if;
  v_pos := coalesce(p_position, v_count + 1);
  insert into public.kviz_questions (theme_id, position, difficulty, text, options,
    correct_index, explanation, points, media_type, media_url)
  values (p_theme_id, v_pos, case when v_pos <= 5 then 'easy' else 'hard' end,
    p_text, p_options, p_correct_index, p_explanation,
    public.kviz_points_for(p_theme_id), coalesce(p_media_type, 'text'), p_media_url)
  returning id into p_question_id;
  return jsonb_build_object('ok', true, 'question_id', p_question_id);
end $$;

create or replace function public.kviz_admin_delete_question(p_code text, p_question_id bigint)
returns jsonb language plpgsql as $$
begin
  if not public.kviz_check_code(p_code) then return jsonb_build_object('error', 'bad_code'); end if;
  delete from public.kviz_questions where id = p_question_id;
  return jsonb_build_object('ok', true);
end $$;

-- ---------- Správa: papírové týmy ----------
create or replace function public.kviz_admin_register_paper_team(
  p_code text, p_round_id bigint, p_name text)
returns jsonb language plpgsql as $$
declare v_id bigint;
begin
  if not public.kviz_check_code(p_code) then return jsonb_build_object('error', 'bad_code'); end if;
  insert into public.kviz_teams (round_id, name, is_paper) values (p_round_id, trim(p_name), true)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'team_id', v_id);
end $$;

create or replace function public.kviz_admin_set_paper_answer(
  p_code text, p_team_id bigint, p_question_id bigint, p_chosen int)
returns jsonb language plpgsql as $$
declare v_team public.kviz_teams%rowtype; v_q public.kviz_questions%rowtype;
begin
  if not public.kviz_check_code(p_code) then return jsonb_build_object('error', 'bad_code'); end if;
  select * into v_team from public.kviz_teams where id = p_team_id;
  if v_team.id is null or not v_team.is_paper then return jsonb_build_object('error', 'not_paper_team'); end if;
  select * into v_q from public.kviz_questions where id = p_question_id;
  if p_chosen is null then
    delete from public.kviz_answers where team_id = p_team_id and question_id = p_question_id;
    return jsonb_build_object('ok', true, 'points_earned', 0);
  end if;
  insert into public.kviz_answers (team_id, question_id, chosen_index, correct, points_earned)
  values (p_team_id, p_question_id, p_chosen, p_chosen = v_q.correct_index,
          case when p_chosen = v_q.correct_index then v_q.points else 0 end)
  on conflict (team_id, question_id) do update
    set chosen_index = excluded.chosen_index, correct = excluded.correct,
        points_earned = excluded.points_earned, answered_at = now();
  return jsonb_build_object('ok', true,
    'points_earned', case when p_chosen = v_q.correct_index then v_q.points else 0 end);
end $$;

-- ---------- Správa: zkouška / reset / archiv ----------
create or replace function public.kviz_admin_start_rehearsal(p_code text, p_round_id bigint)
returns jsonb language plpgsql as $$
declare
  v_src public.kviz_rounds%rowtype; v_new_id bigint;
  th record; q record; v_new_theme bigint;
begin
  if not public.kviz_check_code(p_code) then return jsonb_build_object('error', 'bad_code'); end if;
  select * into v_src from public.kviz_rounds where id = p_round_id;
  if v_src.is_rehearsal then return jsonb_build_object('error', 'rehearsal_running'); end if;
  insert into public.kviz_rounds (title, event_label, is_sample, is_rehearsal, registration_open, timer_seconds)
  values (v_src.title || ' – ZKOUŠKA', v_src.event_label, v_src.is_sample, true, true, v_src.timer_seconds)
  returning id into v_new_id;
  for th in select * from public.kviz_themes where round_id = v_src.id order by position loop
    insert into public.kviz_themes (round_id, name, position, is_melody)
    values (v_new_id, th.name, th.position, th.is_melody) returning id into v_new_theme;
    for q in select * from public.kviz_questions where theme_id = th.id order by position loop
      insert into public.kviz_questions (theme_id, position, difficulty, text, options,
        correct_index, explanation, points, media_type, media_url)
      values (v_new_theme, q.position, q.difficulty, q.text, q.options,
        q.correct_index, q.explanation, q.points, q.media_type, q.media_url);
    end loop;
  end loop;
  return jsonb_build_object('ok', true, 'round_id', v_new_id);
end $$;

create or replace function public.kviz_admin_delete_round(p_code text, p_round_id bigint)
returns jsonb language plpgsql as $$
begin
  if not public.kviz_check_code(p_code) then return jsonb_build_object('error', 'bad_code'); end if;
  delete from public.kviz_rounds where id = p_round_id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.kviz_admin_reset_round(p_code text, p_round_id bigint)
returns jsonb language plpgsql as $$
begin
  if not public.kviz_check_code(p_code) then return jsonb_build_object('error', 'bad_code'); end if;
  delete from public.kviz_teams where round_id = p_round_id;
  delete from public.kviz_standings where round_id = p_round_id;
  update public.kviz_rounds set live_phase = 'waiting', live_theme_index = -1,
    live_question_index = -1, live_deadline_at = null, live_opened_at = null
  where id = p_round_id;
  return jsonb_build_object('ok', true);
end $$;

-- RPC smí volat kdokoli s publishable klíčem; logiku hlídají funkce výše.
grant execute on all functions in schema public to anon, authenticated;

-- =====================================================================
-- ---------- opravná část: RPC běží jako SECURITY DEFINER (anon jinak přes RLS nic nevidí) ----------
alter function public.kviz_check_code(text) security definer set search_path = public;
alter function public.kviz_current_round_id() security definer set search_path = public;
alter function public.kviz_points_for(bigint) security definer set search_path = public;
alter function public.kviz_compute_standings(bigint, bigint) security definer set search_path = public;
alter function public.kviz_get_state(bigint) security definer set search_path = public;
alter function public.kviz_register_team(bigint, text, text, text, text) security definer set search_path = public;
alter function public.kviz_submit_answer(bigint, text, bigint, int) security definer set search_path = public;
alter function public.kviz_host_action(text, bigint, text, jsonb) security definer set search_path = public;
alter function public.kviz_admin_get_state(text, bigint) security definer set search_path = public;
alter function public.kviz_admin_create_round(text, text, text, int) security definer set search_path = public;
alter function public.kviz_admin_set_round(text, bigint, text, text, boolean, int) security definer set search_path = public;
alter function public.kviz_admin_save_theme(text, bigint, bigint, text, int, boolean) security definer set search_path = public;
alter function public.kviz_admin_save_question(text, bigint, bigint, int, text, jsonb, int, text, text, text) security definer set search_path = public;
alter function public.kviz_admin_delete_question(text, bigint) security definer set search_path = public;
alter function public.kviz_admin_register_paper_team(text, bigint, text) security definer set search_path = public;
alter function public.kviz_admin_set_paper_answer(text, bigint, bigint, int) security definer set search_path = public;
alter function public.kviz_admin_start_rehearsal(text, bigint) security definer set search_path = public;
alter function public.kviz_admin_delete_round(text, bigint) security definer set search_path = public;
alter function public.kviz_admin_reset_round(text, bigint) security definer set search_path = public;
grant execute on all functions in schema public to anon, authenticated;

-- SEED: ukázkové kolo 19. 12. 2026 — 8 témat × 3 ukázkové otázky
-- (pozice 1–3, lehké; ostré otázky doplní Marian ve Správě na 15/téma).
-- Média melodií a fotografií jsou NAHRANÁ v balíčku webu (assets/media/,
-- neutrální názvy bez nápovědy, MP3 bez ID3 metadat) — melodie jsou
-- souvislé 58–60s úseky z oficiálních soundtrackových nahrávek na YouTube
-- (John Williams - Topic / Atlantic + Universal, CelineDionVEVO; ověřeno
-- přes YouTube oEmbed, bez opakování úseků), fotografie jsou skutečné
-- záběry z filmů z Wikimedia Commons;
-- trailery = oficiální YouTube
-- kanály studií (ověřeno přes YouTube oEmbed).
-- =====================================================================
do $$
declare
  v_round bigint; v_th bigint;
begin
  if exists (select 1 from public.kviz_rounds) then return; end if;
  insert into public.kviz_rounds (title, event_label, is_sample, registration_open, timer_seconds)
  values ('Filmový kvíz', 'Sobota 19. prosince 2026 · 19:30 · Kino Drahomíra', true, true, 30)
  returning id into v_round;

  -- 1. Český film
  insert into public.kviz_themes (round_id, name, position) values (v_round, 'Český film', 1) returning id into v_th;
  insert into public.kviz_questions (theme_id, position, difficulty, text, options, correct_index, explanation, points) values
  (v_th, 1, 'easy', 'Kdo režíroval film Obecná škola?', '["Jiří Menzel","Jan Svěrák","Zdeněk Svěrák","Jan Hřebejk"]', 1, 'Obecnou školu natočil Jan Svěrák podle scénáře svého otce Zdeňka.', 1),
  (v_th, 2, 'easy', 'Který český film získal Oscara za nejlepší cizojazyčný film?', '["Obecná škola","Kolja","Pelíšky","Musíme si pomáhat"]', 1, 'Kolja Jana Svěráka získal Oscara v roce 1997.', 1),
  (v_th, 3, 'easy', 'Kdo hrál Kroupu staršího ve filmu Marečku, podejte mi pero!?', '["Josef Kemr","Rudolf Hrušínský","Jiří Sovák","Vladimír Menšík"]', 2, 'Kroupu staršího nezapomenutelně ztvárnil Jiří Sovák.', 1);

  -- 2. Hollywood
  insert into public.kviz_themes (round_id, name, position) values (v_round, 'Hollywood', 2) returning id into v_th;
  insert into public.kviz_questions (theme_id, position, difficulty, text, options, correct_index, explanation, points) values
  (v_th, 1, 'easy', 'Kdo hrál Jacka Dawsona ve filmu Titanic?', '["Leonardo DiCaprio","Brad Pitt","Matt Damon","Tom Cruise"]', 0, 'Jacka si zahrál Leonardo DiCaprio.', 1),
  (v_th, 2, 'easy', 'Kdo režíroval Jurský park?', '["James Cameron","Steven Spielberg","Ridley Scott","Peter Jackson"]', 1, 'Jurský park natočil Steven Spielberg (1993).', 1),
  (v_th, 3, 'easy', 'Jak se jmenuje planeta, na které se odehrává Avatar?', '["Tatooine","Arrakis","Pandora","Krypton"]', 2, 'Děj Avatara se odehrává na Pandoře.', 1);

  -- 3. Pohádky a animace
  insert into public.kviz_themes (round_id, name, position) values (v_round, 'Pohádky a animace', 3) returning id into v_th;
  insert into public.kviz_questions (theme_id, position, difficulty, text, options, correct_index, explanation, points) values
  (v_th, 1, 'easy', 'Jak se jmenuje sněhulák z Ledového království?', '["Sven","Olaf","Kristoff","Hans"]', 1, 'Sněhulák se jmenuje Olaf.', 1),
  (v_th, 2, 'easy', 'Která pohádková hrdinka ztratí na plese střevíček?', '["Sněhurka","Šípková Růženka","Popelka","Zlatovláska"]', 2, 'Střevíček ztrácí Popelka.', 1),
  (v_th, 3, 'easy', 'Jak se jmenuje kovboj z Příběhu hraček (Toy Story)?', '["Buzz Rakeťák","Woody","Jessie","Forky"]', 1, 'Kovboj je Woody, Buzz je kosmonaut.', 1);

  -- 4. KVIFF – Karlovy Vary
  insert into public.kviz_themes (round_id, name, position) values (v_round, 'KVIFF – Karlovy Vary', 4) returning id into v_th;
  insert into public.kviz_questions (theme_id, position, difficulty, text, options, correct_index, explanation, points) values
  (v_th, 1, 'easy', 'Jak se jmenuje hlavní cena karlovarského festivalu?', '["Zlatá palma","Křišťálový glóbus","Zlatý medvěd","Český lev"]', 1, 'Hlavní cenou KVIFF je Křišťálový glóbus.', 1),
  (v_th, 2, 'easy', 'Která budova je srdcem festivalu a hlavním kinosálem?', '["Grandhotel Pupp","Hotel Thermal","Městské divadlo","Lázně I"]', 1, 'Centrem festivalu je Hotel Thermal s Velkým sálem.', 1),
  (v_th, 3, 'easy', 'Ve kterém roce se konal první ročník karlovarského festivalu?', '["1946","1959","1968","1994"]', 0, 'První ročník proběhl v roce 1946, část tehdy i v Mariánských Lázních.', 1);

  -- 5. Filmové melodie (3 body, audio)
  insert into public.kviz_themes (round_id, name, position, is_melody) values (v_round, 'Filmové melodie', 5, true) returning id into v_th;
  insert into public.kviz_questions (theme_id, position, difficulty, text, options, correct_index, explanation, points, media_type, media_url) values
  (v_th, 1, 'easy', 'Z jakého filmu je melodie, která právě zní z plátna?', '["Pán prstenů","Harry Potter a Kámen mudrců","Hvězdné války","Piráti z Karibiku"]', 1, 'Znělo Hedvigino téma Johna Williamse z Harryho Pottera.', 3, 'audio', 'assets/media/melodie-01.mp3'),
  (v_th, 2, 'easy', 'Z jakého filmu je melodie, která právě zní z plátna?', '["Jurský park","King Kong","Čelisti","Indiana Jones"]', 0, 'Znělo hlavní téma Johna Williamse z Jurského parku.', 3, 'audio', 'assets/media/melodie-02.mp3'),
  (v_th, 3, 'easy', 'Ze kterého filmu je píseň, která právě zní z plátna?', '["Top Gun","Titanic","Armageddon","Pearl Harbor"]', 1, 'Zněla My Heart Will Go On od Céline Dion z Titanicu.', 3, 'audio', 'assets/media/melodie-03.mp3');

  -- 6. Trailery (video, YouTube oficiální kanály)
  insert into public.kviz_themes (round_id, name, position) values (v_round, 'Trailery', 6) returning id into v_th;
  insert into public.kviz_questions (theme_id, position, difficulty, text, options, correct_index, explanation, points, media_type, media_url) values
  (v_th, 1, 'easy', 'Který film představuje trailer, který právě běží na plátně?', '["Duna: Část druhá","Oppenheimer","Barbie","Napoleon"]', 0, 'Běžel oficiální trailer Warner Bros. k Duně: Části druhé.', 1, 'video', 'https://www.youtube.com/embed/Way9Dexny3w'),
  (v_th, 2, 'easy', 'Který film představuje trailer, který právě běží na plátně?', '["Duna: Část druhá","Oppenheimer","Barbie","Zabijáci rozkvetlého měsíce"]', 1, 'Běžel trailer Universal Pictures k filmu Oppenheimer.', 1, 'video', 'https://www.youtube.com/embed/uYPbbksJxIg'),
  (v_th, 3, 'easy', 'Který film představuje trailer, který právě běží na plátně?', '["Wonka","Oppenheimer","Barbie","Duna: Část druhá"]', 2, 'Běžel hlavní trailer Warner Bros. k filmu Barbie.', 1, 'video', 'https://www.youtube.com/embed/pBk4NYhWNMM');

  -- 7. Fotografie z filmu (skutečné záběry, Wikimedia Commons)
  insert into public.kviz_themes (round_id, name, position) values (v_round, 'Fotografie z filmu', 7) returning id into v_th;
  insert into public.kviz_questions (theme_id, position, difficulty, text, options, correct_index, explanation, points, media_type, media_url) values
  (v_th, 1, 'easy', 'Z jakého filmu pochází fotografie na plátně?', '["Drákula","Nosferatu","Frankenstein","Kabinet doktora Caligariho"]', 1, 'Na záběru hrabě Orlok vstává z rakve — Nosferatu (1922).', 1, 'image', 'assets/media/foto-01.jpg'),
  (v_th, 2, 'easy', 'Z jakého filmu pochází fotografie na plátně?', '["Metropolis","Moderní doba","Křižník Potěmkin","Občan Kane"]', 0, 'Postava Smrti v katedrále — Metropolis Fritze Langa (1927).', 1, 'image', 'assets/media/foto-02.jpg'),
  (v_th, 3, 'easy', 'Z jakého filmu pochází fotografie na plátně?', '["Metropolis","Křižník Potěmkin","Nosferatu","Intolerance"]', 1, 'Slavný kočárek na oděských schodech — Křižník Potěmkin (1925).', 1, 'image', 'assets/media/foto-03.jpg');

  -- 8. Filmy v emoji
  insert into public.kviz_themes (round_id, name, position) values (v_round, 'Filmy v emoji', 8) returning id into v_th;
  insert into public.kviz_questions (theme_id, position, difficulty, text, options, correct_index, explanation, points, media_type) values
  (v_th, 1, 'easy', '🦁👑 Který film skrývají emoji?', '["Madagaskar","Lví král","Zootopia","Kniha džunglí"]', 1, 'Lev a koruna = Lví král.', 1, 'emoji'),
  (v_th, 2, 'easy', '🚢🧊❤️ Který film skrývají emoji?', '["Poseidon","Ledová archa","Titanic","Zamrzlá řeka"]', 2, 'Loď, ledovec a srdce = Titanic.', 1, 'emoji'),
  (v_th, 3, 'easy', '🕷️🕸️🌆 Který film skrývají emoji?', '["Batman","Spider-Man","Ant-Man","Superman"]', 1, 'Pavouk a město = Spider-Man.', 1, 'emoji');
end $$;
