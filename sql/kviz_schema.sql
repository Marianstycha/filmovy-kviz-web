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

-- SEED: ostré kolo 19. 12. 2026 — KOMPLETNÍ sada 120 otázek
-- (8 témat × 15; pozice 1–5 lehké, 6–15 extrémně těžké; melodie 3 body,
-- ostatní 1 bod). Obsah = schválený návrh v2 po věcné kontrole.
-- Média melodií a fotografií jsou NAHRANÁ v balíčku webu (assets/media/,
-- neutrální názvy bez nápovědy, MP3 bez ID3 metadat; melodie jsou souvislé
-- úseky z oficiálních soundtrackových nahrávek, fotografie skutečné záběry
-- z filmů); trailery = oficiální YouTube kanály studií (ověřeno oEmbed).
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
  insert into public.kviz_questions (theme_id, position, difficulty, text, options, correct_index, explanation, points, media_type, media_url) values
  (v_th, 1, 'easy', 'Kdo hrál Bohuše ve filmu Dědictví aneb Kurvahošigutntág?', '["Bolek Polívka", "Josef Somr", "Pavel Zedníček", "Arnošt Goldflam"]', 0, 'Bohuše, který nečekaně zdědí jmění, ztvárnil Bolek Polívka.', 1, 'text', null),
  (v_th, 2, 'easy', 'Kdo režíroval film Pelíšky?', '["Jan Svěrák", "Jan Hřebejk", "Jiří Menzel", "David Ondříček"]', 1, 'Pelíšky (1999) natočil Jan Hřebejk podle scénáře Petra Jarchovského.', 1, 'text', null),
  (v_th, 3, 'easy', 'Která herečka hrála Popelku ve Třech oříšcích pro Popelku?', '["Libuše Šafránková", "Jana Brejchová", "Daniela Kolářová", "Marie Kyselková"]', 0, 'Popelku si v pohádce Václava Vorlíčka zahrála Libuše Šafránková.', 1, 'text', null),
  (v_th, 4, 'easy', 'Jak se jmenuje řidič Pávek ve Vesničko má středisková?', '["Otík", "Karel", "Josef", "Tonda"]', 1, 'Řidič se jmenuje Karel Pávek, hrál ho Marián Labuda; Otík byl jeho závozník.', 1, 'text', null),
  (v_th, 5, 'easy', 'Kdo hrál violoncellistu Louku ve filmu Kolja?', '["Zdeněk Svěrák", "Jiří Bartoška", "Josef Abrhám", "Bolek Polívka"]', 0, 'Louku hrál Zdeněk Svěrák, autor scénáře oscarového filmu svého syna Jana.', 1, 'text', null),
  (v_th, 6, 'hard', 'Kdo byl kameramanem filmu Ostře sledované vlaky?', '["Miroslav Ondříček", "Jaromír Šofr", "Jan Kališ", "Bedřich Baťka"]', 1, 'Za kamerou oscarového snímku Jiřího Menzela stál Jaromír Šofr.', 1, 'text', null),
  (v_th, 7, 'hard', 'Podle románu kterého autora vznikl Spalovač mrtvol?', '["Bohumil Hrabal", "Milan Kundera", "Josef Škvorecký", "Ladislav Fuks"]', 3, 'Předlohou filmu Juraje Herze je stejnojmenný román Ladislava Fukse.', 1, 'text', null),
  (v_th, 8, 'hard', 'Ve kterém roce měla premiéru Věra Chytilová se Sedmikráskami?', '["1966", "1963", "1969", "1972"]', 0, 'Sedmikrásky měly premiéru v roce 1966 a patří k vrcholům československé nové vlny.', 1, 'text', null),
  (v_th, 9, 'hard', 'Kdo ztvárnil Otíka ve Vesničko má středisková?', '["Marián Labuda", "Rudolf Hrušínský", "János Bán", "Petr Čepek"]', 2, 'Otíka Rákosníka hrál maďarský herec János Bán.', 1, 'text', null),
  (v_th, 10, 'hard', 'Kdo napsal scénář k filmu Vrchní, prchni?', '["Ladislav Smoljak", "Zdeněk Svěrák", "Jiří Menzel", "Jaroslav Papoušek"]', 1, 'Scénář napsal Zdeněk Svěrák, který si ve filmu zahrál i roli spisovatele Krásy.', 1, 'text', null),
  (v_th, 11, 'hard', 'Film Obchod na korze získal Oscara v kategorii…?', '["nejlepší režie", "nejlepší kamera", "nejlepší scénář", "nejlepší cizojazyčný film"]', 3, 'Obchod na korze Jána Kadára a Elmara Klose získal Oscara za nejlepší cizojazyčný film (1966).', 1, 'text', null),
  (v_th, 12, 'hard', 'Kdo režíroval film Marketa Lazarová?', '["Karel Kachyňa", "Vojtěch Jasný", "František Vláčil", "Evald Schorm"]', 2, 'Marketu Lazarovou natočil František Vláčil podle románu Vladislava Vančury.', 1, 'text', null),
  (v_th, 13, 'hard', 'Podle které knihy Bohumila Hrabala vznikly Slavnosti sněženek?', '["Ostře sledované vlaky", "Postřižiny", "Příliš hlučná samota", "Slavnosti sněženek"]', 3, 'Film Jiřího Menzela vychází ze stejnojmenné Hrabalovy knihy povídek Slavnosti sněženek.', 1, 'text', null),
  (v_th, 14, 'hard', 'Kdo režíroval Cestu do pravěku (1955)?', '["Jiří Trnka", "Hermína Týrlová", "Karel Zeman", "Břetislav Pojar"]', 2, 'Cestu do pravěku, průkopnický trikový film, natočil Karel Zeman.', 1, 'text', null),
  (v_th, 15, 'hard', 'Kdo složil hudbu k filmu Adéla ještě nevečeřela?', '["Karel Svoboda", "Petr Hapka", "Zdeněk Liška", "Luboš Fišer"]', 3, 'Hudbu k parodii Oldřicha Lipského složil Luboš Fišer.', 1, 'text', null);

  -- 2. Hollywood
  insert into public.kviz_themes (round_id, name, position) values (v_round, 'Hollywood', 2) returning id into v_th;
  insert into public.kviz_questions (theme_id, position, difficulty, text, options, correct_index, explanation, points, media_type, media_url) values
  (v_th, 1, 'easy', 'Kdo hrál Jacka ve filmu Titanic?', '["Brad Pitt", "Matt Damon", "Leonardo DiCaprio", "Tom Cruise"]', 2, 'Jacka Dawsona ztvárnil Leonardo DiCaprio.', 1, 'text', null),
  (v_th, 2, 'easy', 'Jak se jmenuje škola Harryho Pottera?', '["Kruval", "Krásnohůlky", "Bradavice", "Ilvermorny"]', 2, 'Harry studuje na Škole čar a kouzel v Bradavicích.', 1, 'text', null),
  (v_th, 3, 'easy', 'Kdo hrál Nea v Matrixu?', '["Keanu Reeves", "Johnny Depp", "Will Smith", "Nicolas Cage"]', 0, 'Nea, vlastním jménem Thomase Andersona, hrál Keanu Reeves.', 1, 'text', null),
  (v_th, 4, 'easy', 'Kdo režíroval Jurský park?', '["James Cameron", "Tim Burton", "Ridley Scott", "Steven Spielberg"]', 3, 'Jurský park natočil Steven Spielberg (1993).', 1, 'text', null),
  (v_th, 5, 'easy', 'Jak se civilně jmenuje Iron Man?', '["Steve Rogers", "Bruce Banner", "Clint Barton", "Tony Stark"]', 3, 'Iron Man je miliardář a vynálezce Tony Stark.', 1, 'text', null),
  (v_th, 6, 'hard', 'Kdo byl kameramanem filmu Občan Kane?', '["Gregg Toland", "John Alton", "James Wong Howe", "Stanley Cortez"]', 0, 'Průkopnickou kameru s velkou hloubkou ostrosti natočil Gregg Toland.', 1, 'text', null),
  (v_th, 7, 'hard', 'Který film získal prvního Oscara za nejlepší film (1929)?', '["Svítání", "Zpěvák jazzu", "Křídla (Wings)", "Dav"]', 2, 'Prvním držitelem Oscara za nejlepší film jsou válečná Křídla (Wings, 1927).', 1, 'text', null),
  (v_th, 8, 'hard', 'Kdo složil hudbu k filmu Psycho (1960)?', '["Max Steiner", "Bernard Herrmann", "Erich Wolfgang Korngold", "Franz Waxman"]', 1, 'Slavné smyčcové vřískání z Psycha složil Bernard Herrmann.', 1, 'text', null),
  (v_th, 9, 'hard', 'Kdo hrál Samuela „Sama“ Spadea v Maltézském sokolovi?', '["James Cagney", "Humphrey Bogart", "Edward G. Robinson", "George Raft"]', 1, 'Detektiva Sama Spadea ztvárnil Humphrey Bogart.', 1, 'text', null),
  (v_th, 10, 'hard', 'Která herečka získala nejvíce Oscarů za herectví?', '["Meryl Streep", "Ingrid Bergman", "Bette Davis", "Katharine Hepburn"]', 3, 'Katharine Hepburn získala rekordní čtyři Oscary za hlavní roli.', 1, 'text', null),
  (v_th, 11, 'hard', 'Kdo režíroval film Vertigo?', '["Billy Wilder", "John Ford", "Howard Hawks", "Alfred Hitchcock"]', 3, 'Vertigo (1958) natočil mistr napětí Alfred Hitchcock.', 1, 'text', null),
  (v_th, 12, 'hard', 'Ve kterém roce vyšel film Kmotr?', '["1970", "1972", "1974", "1976"]', 1, 'Kmotr Francise Forda Coppoly měl premiéru v roce 1972.', 1, 'text', null),
  (v_th, 13, 'hard', 'Kdo byl střihačem filmu Čelisti?', '["Thelma Schoonmaker", "Verna Fields", "Dede Allen", "Anne V. Coates"]', 1, 'Čelisti stříhala Verna Fields a za střih získala Oscara.', 1, 'text', null),
  (v_th, 14, 'hard', 'Který skladatel napsal hudbu k filmu Lawrence z Arábie?', '["Maurice Jarre", "Jerry Goldsmith", "Elmer Bernstein", "Miklós Rózsa"]', 0, 'Hudbu složil Maurice Jarre a získal za ni Oscara.', 1, 'text', null),
  (v_th, 15, 'hard', 'Kdo hrál Attica Finche ve filmu Jako zabít ptáčka?', '["James Stewart", "Henry Fonda", "Gregory Peck", "Spencer Tracy"]', 2, 'Attica Finche hrál Gregory Peck a za roli získal Oscara.', 1, 'text', null);

  -- 3. Pohádky a animace
  insert into public.kviz_themes (round_id, name, position) values (v_round, 'Pohádky a animace', 3) returning id into v_th;
  insert into public.kviz_questions (theme_id, position, difficulty, text, options, correct_index, explanation, points, media_type, media_url) values
  (v_th, 1, 'easy', 'Jak se jmenuje otec Simby ve Lvím králi?', '["Mufasa", "Scar", "Rafiki", "Timon"]', 0, 'Simbův otec, král Mufasa, zahyne po zradě svého bratra Scara.', 1, 'text', null),
  (v_th, 2, 'easy', 'Jaké zvíře je Nemo?', '["mořský koník", "klaun očkatý", "žralok", "tuňák"]', 1, 'Nemo je klaun očkatý, oranžová rybka s bílými pruhy.', 1, 'text', null),
  (v_th, 3, 'easy', 'Kdo vytvořil Krtečka?', '["Jiří Trnka", "Adolf Born", "Hermína Týrlová", "Zdeněk Miler"]', 3, 'Krtečka vymyslel a nakreslil Zdeněk Miler, poprvé se objevil v roce 1957.', 1, 'text', null),
  (v_th, 4, 'easy', 'Jak se jmenuje sestra Elsy v Ledovém království?', '["Merida", "Anna", "Vaiana", "Rapunzel"]', 1, 'Elsinou mladší sestrou je princezna Anna.', 1, 'text', null),
  (v_th, 5, 'easy', 'Kdo je věrný společník Shreka?', '["Osel", "Perníček", "Kocour v botách", "Lord Farquaad"]', 0, 'Shrekovým upovídaným společníkem je Osel.', 1, 'text', null),
  (v_th, 6, 'hard', 'Které studio natočilo Sněhurku a sedm trpaslíků (1937)?', '["Warner Bros.", "Walt Disney", "MGM", "Fleischer Studios"]', 1, 'První celovečerní animovaný film vznikl ve studiu Walt Disney.', 1, 'text', null),
  (v_th, 7, 'hard', 'Kdo namluvil v originále Woodyho v Toy Story?', '["Tim Allen", "Billy Crystal", "Tom Hanks", "Robin Williams"]', 2, 'Woodyho v originále mluví Tom Hanks; Buzze Rakeťáka Tim Allen.', 1, 'text', null),
  (v_th, 8, 'hard', 'Kdo režíroval japonský animovaný film Cesta do fantazie?', '["Mamoru Hosoda", "Makoto Šinkai", "Satoshi Kon", "Hajao Mijazaki"]', 3, 'Cestu do fantazie natočil Hajao Mijazaki ze studia Ghibli.', 1, 'text', null),
  (v_th, 9, 'hard', 'Ve kterém roce vznikl první celovečerní animovaný film Disneyho?', '["1940", "1937", "1942", "1934"]', 1, 'Sněhurka a sedm trpaslíků měla premiéru v roce 1937.', 1, 'text', null),
  (v_th, 10, 'hard', 'Kdo složil hudbu k filmu Kráska a zvíře (1991)?', '["Hans Zimmer", "Randy Newman", "Danny Elfman", "Alan Menken"]', 3, 'Hudbu a písně složil Alan Menken, texty napsal Howard Ashman.', 1, 'text', null),
  (v_th, 11, 'hard', 'Jak se jmenuje český animovaný film Jiřího Trnky z roku 1949 o císaři?', '["Staré pověsti české", "Bajaja", "Císařův slavík", "Špalíček"]', 2, 'Císařův slavík je Trnkova adaptace Andersenovy pohádky z roku 1949.', 1, 'text', null),
  (v_th, 12, 'hard', 'Který herec propůjčil v originále hlas lordu Farquaadovi ve Shrekovi?', '["Alan Rickman", "Jeremy Irons", "John Lithgow", "Tim Curry"]', 2, 'Záporáka lorda Farquaada v originále namluvil John Lithgow.', 1, 'text', null),
  (v_th, 13, 'hard', 'Který animovaný film jako první získal nominaci na Oscara za nejlepší film (1991)?', '["Lví král", "Aladin", "Malá mořská víla", "Kráska a zvíře"]', 3, 'Kráska a zvíře byla prvním animovaným filmem nominovaným na Oscara za nejlepší film.', 1, 'text', null),
  (v_th, 14, 'hard', 'Kdo vytvořil postavu Ferdy Mravence?', '["Ondřej Sekora", "Josef Lada", "Adolf Born", "Zdeněk Miler"]', 0, 'Ferdu Mravence vytvořil spisovatel a ilustrátor Ondřej Sekora.', 1, 'text', null),
  (v_th, 15, 'hard', 'Které studio stojí za filmem Wallace a Gromit: Prokletí králíkodlaka?', '["Pixar", "Laika", "Aardman", "DreamWorks"]', 2, 'Wallace a Gromit vznikají v britském studiu Aardman technikou stop motion.', 1, 'text', null);

  -- 4. KVIFF – Karlovy Vary
  insert into public.kviz_themes (round_id, name, position) values (v_round, 'KVIFF – Karlovy Vary', 4) returning id into v_th;
  insert into public.kviz_questions (theme_id, position, difficulty, text, options, correct_index, explanation, points, media_type, media_url) values
  (v_th, 1, 'easy', 'Ve kterém městě se KVIFF koná?', '["Mariánské Lázně", "Františkovy Lázně", "Karlovy Vary", "Luhačovice"]', 2, 'Festival se koná v Karlových Varech; úplně první ročník 1946 hostily Mariánské Lázně.', 1, 'text', null),
  (v_th, 2, 'easy', 'Jak se jmenuje hlavní cena festivalu?', '["Zlatý medvěd", "Křišťálový glóbus", "Zlatá palma", "Stříbrný lev"]', 1, 'Hlavní cenou je Křišťálový glóbus, udělovaný od roku 1948.', 1, 'text', null),
  (v_th, 3, 'easy', 'V jakém ročním období se festival obvykle koná?', '["na jaře", "v létě", "na podzim", "v zimě"]', 1, 'KVIFF probíhá tradičně začátkem léta, na přelomu června a července.', 1, 'text', null),
  (v_th, 4, 'easy', 'Který hotel je centrem festivalu?', '["Grandhotel Pupp", "Hotel Imperial", "Hotel Richmond", "Hotel Thermal"]', 3, 'Centrem festivalu je Hotel Thermal s Velkým sálem.', 1, 'text', null),
  (v_th, 5, 'easy', 'Co znamená zkratka KVIFF?', '["Karlovy Vary International Film Festival", "Karlovarský festival filmových fanoušků", "Klub varských filmových tvůrců", "Karlovy Vary Independent Film Forum"]', 0, 'KVIFF = Karlovy Vary International Film Festival.', 1, 'text', null),
  (v_th, 6, 'hard', 'Ve kterém roce se konal první ročník festivalu?', '["1948", "1950", "1946", "1956"]', 2, 'První ročník proběhl v roce 1946, soutěžní je festival od roku 1948.', 1, 'text', null),
  (v_th, 7, 'hard', 'Který film získal první Křišťálový glóbus v roce 1948?', '["Pád Berlína", "Poslední etapa", "Rozmarné léto", "Obžalovaný"]', 1, 'První glóbus získal polský film Poslední etapa (Ostatni etap) Wandy Jakubowské.', 1, 'text', null),
  (v_th, 8, 'hard', 'Který československý film vyhrál hlavní cenu v roce 1968?', '["Rozmarné léto", "Ostře sledované vlaky", "Sedmikrásky", "Hoří, má panenko"]', 0, 'V roce 1968 zvítězilo Rozmarné léto Jiřího Menzela.', 1, 'text', null),
  (v_th, 9, 'hard', 'Který český film získal Křišťálový glóbus v roce 2017?', '["Masaryk", "Po strništi bos", "Křižáček", "Bába z ledu"]', 2, 'V roce 2017 vyhrál Křižáček Václava Kadrnky.', 1, 'text', null),
  (v_th, 10, 'hard', 'Kdo režíroval vítězný film roku 2025 Raději zešílet v divočině?', '["Jiří Mádl", "Miro Remo", "Ondřej Provazník", "Adam Martinec"]', 1, 'Vítězný film 59. ročníku natočil slovenský dokumentarista Miro Remo.', 1, 'text', null),
  (v_th, 11, 'hard', 'Který film vyhrál 60. ročník KVIFF v roce 2026?', '["Sbormistr", "Mord", "Vlny", "Padlé ovoce"]', 3, 'Jubilejní 60. ročník vyhrálo myanmarsko-česko-francouzské drama Padlé ovoce.', 1, 'text', null),
  (v_th, 12, 'hard', 'Kdo režíroval vítězné Padlé ovoce (2026)?', '["Mark Cousins", "Stephan Komandarev", "Aung Phyoe", "Radu Jude"]', 2, 'Padlé ovoce je celovečerní debut myanmarského režiséra Aunga Phyoea.', 1, 'text', null),
  (v_th, 13, 'hard', 'Která karlovarská sklárna vyrábí sošku Křišťálového glóbu?', '["Moser", "Crystalex", "Rückl", "Bomma"]', 0, 'Sošky od roku 2000 vyrábí karlovarská sklárna Moser.', 1, 'text', null),
  (v_th, 14, 'hard', 'Do které kategorie FIAPF festival patří?', '["A", "B", "C", "D"]', 0, 'KVIFF je soutěžní festival nejvyšší kategorie A federace FIAPF.', 1, 'text', null),
  (v_th, 15, 'hard', 'Který film vyhrál KVIFF v roce 2024?', '["Lekce Blagy", "Raději zešílet v divočině", "Otec", "Náhlý záblesk hlubších věcí"]', 3, 'V roce 2024 zvítězil dokument Marka Cousinse Náhlý záblesk hlubších věcí.', 1, 'text', null);

  -- 5. Filmové melodie (3 body)
  insert into public.kviz_themes (round_id, name, position, is_melody) values (v_round, 'Filmové melodie', 5, true) returning id into v_th;
  insert into public.kviz_questions (theme_id, position, difficulty, text, options, correct_index, explanation, points, media_type, media_url) values
  (v_th, 1, 'easy', 'Z jakého filmu je melodie, která právě zní z plátna?', '["Pán prstenů", "Harry Potter a Kámen mudrců", "Letopisy Narnie", "Fantastická zvířata"]', 1, 'Znělo Hedvigino téma Johna Williamse z Harryho Pottera.', 3, 'audio', 'assets/media/melodie-01.mp3'),
  (v_th, 2, 'easy', 'Z jakého filmu je melodie, která právě zní z plátna?', '["Star Trek", "Avatar", "Star Wars", "Duna"]', 2, 'Zněl slavný Main Title Johna Williamse z Hvězdných válek.', 3, 'audio', 'assets/media/melodie-04.mp3'),
  (v_th, 3, 'easy', 'Ze kterého filmu je píseň, která právě zní z plátna?', '["Pearl Harbor", "Titanic", "Armageddon", "Pretty Woman"]', 1, 'Zněla My Heart Will Go On od Céline Dion z Titanicu.', 3, 'audio', 'assets/media/melodie-03.mp3'),
  (v_th, 4, 'easy', 'Z jakého filmu je melodie, která právě zní z plátna?', '["Mission: Impossible", "James Bond", "Agent bez minulosti", "Rychle a zběsile"]', 1, 'Znělo ikonické James Bond Theme, neodmyslitelné od agenta 007.', 3, 'audio', 'assets/media/melodie-05.mp3'),
  (v_th, 5, 'easy', 'Z jaké pohádky je píseň, která právě zní z plátna?', '["Pyšná princezna", "Byl jednou jeden král…", "Princezna se zlatou hvězdou", "Tři oříšky pro Popelku"]', 3, 'Zněla píseň Kdepak, ty ptáčku, hnízdo máš Karla Svobody a Karla Gotta z Tří oříšků pro Popelku.', 3, 'audio', 'assets/media/melodie-06.mp3'),
  (v_th, 6, 'hard', 'Kdo složil melodii, kterou právě slyšíte?', '["Ennio Morricone", "John Williams", "Hans Zimmer", "Howard Shore"]', 0, 'Hlavní téma Hodného, zlého a ošklivého složil Ennio Morricone.', 3, 'audio', 'assets/media/melodie-07.mp3'),
  (v_th, 7, 'hard', 'Z jakého filmu je melodie, která právě zní z plátna?', '["Nedotknutelní", "Choristé", "Amélie z Montmartru", "Umělec"]', 2, 'Zněla La Valse d''Amélie Yanna Tiersena z Amélie z Montmartru.', 3, 'audio', 'assets/media/melodie-08.mp3'),
  (v_th, 8, 'hard', 'Kdo složil hudbu, kterou právě slyšíte?', '["Danny Elfman", "Thomas Newman", "James Horner", "Alan Silvestri"]', 1, 'Skladbu Dead Already z Americké krásy složil Thomas Newman.', 3, 'audio', 'assets/media/melodie-09.mp3'),
  (v_th, 9, 'hard', 'Z jakého filmu je melodie, která právě zní z plátna?', '["Schindlerův seznam", "Pianista", "Život je krásný", "Chlapec v pruhovaném pyžamu"]', 0, 'Znělo hlavní téma Johna Williamse ze Schindlerova seznamu, housle Itzhak Perlman.', 3, 'audio', 'assets/media/melodie-10.mp3'),
  (v_th, 10, 'hard', 'Kdo složil hudbu, kterou právě slyšíte?', '["Jóhann Jóhannsson", "Max Richter", "Hans Zimmer", "Ludovico Einaudi"]', 2, 'Hudbu k Interstellaru, včetně varhanní No Time for Caution, složil Hans Zimmer.', 3, 'audio', 'assets/media/melodie-11.mp3'),
  (v_th, 11, 'hard', 'Z jakého filmu je píseň, která právě zní z plátna?', '["Whiplash", "Mamma Mia!", "Pomáda", "La La Land"]', 3, 'Zněla City of Stars z muzikálu La La Land.', 3, 'audio', 'assets/media/melodie-12.mp3'),
  (v_th, 12, 'hard', 'Kdo složil hudbu, kterou právě slyšíte?', '["Vangelis", "Jean-Michel Jarre", "Tangerine Dream", "Giorgio Moroder"]', 0, 'Závěrečné titulky Blade Runnera doprovází hudba Vangelise.', 3, 'audio', 'assets/media/melodie-13.mp3'),
  (v_th, 13, 'hard', 'Z jakého filmu je melodie, která právě zní z plátna?', '["Muž z Acapulca", "Četník ze Saint Tropez", "Fantomas", "Růžový panter"]', 3, 'Znělo slavné saxofonové téma Henryho Manciniho z Růžového pantera.', 3, 'audio', 'assets/media/melodie-14.mp3'),
  (v_th, 14, 'hard', 'Kdo složil hudbu, kterou právě slyšíte?', '["David Lynch", "Trent Reznor", "Clint Mansell", "Angelo Badalamenti"]', 3, 'Hlavní téma Modrého sametu složil Angelo Badalamenti.', 3, 'audio', 'assets/media/melodie-15.mp3'),
  (v_th, 15, 'hard', 'Z jakého filmu je melodie, která právě zní z plátna?', '["Gauneři", "Jackie Brown", "Pulp Fiction", "Kill Bill"]', 2, 'Zněla Misirlou Dicka Dalea, úvodní skladba Pulp Fiction.', 3, 'audio', 'assets/media/melodie-16.mp3');

  -- 6. Trailery
  insert into public.kviz_themes (round_id, name, position) values (v_round, 'Trailery', 6) returning id into v_th;
  insert into public.kviz_questions (theme_id, position, difficulty, text, options, correct_index, explanation, points, media_type, media_url) values
  (v_th, 1, 'easy', 'Který film představuje trailer, který právě běží na plátně?', '["Avatar", "Star Wars", "Duna", "Matrix"]', 2, 'Běžel trailer Duny (2021) Denise Villeneuvea.', 1, 'video', 'https://www.youtube.com/embed/8g18jFHCLXk'),
  (v_th, 2, 'easy', 'Který film představuje trailer, který právě běží na plátně?', '["Obecná škola", "Pupendo", "Kolja", "Pelíšky"]', 3, 'Běžel trailer Pelíšků Jana Hřebejka.', 1, 'video', 'https://www.youtube.com/embed/CwQOncE8O6k'),
  (v_th, 3, 'easy', 'Který film představuje trailer, který právě běží na plátně?', '["Titanic", "Avatar", "Terminátor", "Jurský park"]', 3, 'Běžel trailer Jurského parku Stevena Spielberga.', 1, 'video', 'https://www.youtube.com/embed/_jKEqDKpJLw'),
  (v_th, 4, 'easy', 'Který film představuje trailer, který právě běží na plátně?', '["Pán prstenů", "Harry Potter a Kámen mudrců", "Letopisy Narnie", "Hobit"]', 1, 'Běžel trailer Harryho Pottera a Kamene mudrců.', 1, 'video', 'https://www.youtube.com/embed/l91Km49W9qI'),
  (v_th, 5, 'easy', 'Který film představuje trailer, který právě běží na plátně?', '["Madagaskar", "Doba ledová", "Lví král", "Shrek"]', 2, 'Běžel trailer původního animovaného Lvího krále (1994).', 1, 'video', 'https://www.youtube.com/embed/lFzVJEksoDY'),
  (v_th, 6, 'hard', 'Kdo režíroval film z traileru, který právě běžel na plátně?', '["Christopher Nolan", "Denis Villeneuve", "Ridley Scott", "Alfonso Cuarón"]', 0, 'Počátek natočil Christopher Nolan.', 1, 'video', 'https://www.youtube.com/embed/JE9z-gy4De4'),
  (v_th, 7, 'hard', 'Ve kterém roce měl film z traileru premiéru?', '["1979", "1982", "1984", "1986"]', 0, 'Vetřelec Ridleyho Scotta měl premiéru v roce 1979.', 1, 'video', 'https://www.youtube.com/embed/OjfRhwn-4fw'),
  (v_th, 8, 'hard', 'Kdo hrál hlavní roli ve filmu z traileru?', '["Robert De Niro", "Marlon Brando", "Al Pacino", "Jack Nicholson"]', 1, 'Dona Vita Corleoneho v Kmotrovi hrál Marlon Brando.', 1, 'video', 'https://www.youtube.com/embed/UaVTIH8mujA'),
  (v_th, 9, 'hard', 'Kdo režíroval film z traileru, který právě běžel na plátně?', '["Miloš Forman", "Jiří Menzel", "Věra Chytilová", "Jan Němec"]', 0, 'Hoří, má panenko natočil Miloš Forman.', 1, 'video', 'https://www.youtube.com/embed/GfJI4LzLBUw'),
  (v_th, 10, 'hard', 'Který skladatel napsal hudbu k filmu z traileru?', '["John Williams", "Hans Zimmer", "Howard Shore", "James Horner"]', 2, 'Hudbu k Pánu prstenů složil Howard Shore.', 1, 'video', 'https://www.youtube.com/embed/_nZdmwHrcnw'),
  (v_th, 11, 'hard', 'Ve kterém roce měl film z traileru premiéru?', '["1995", "1996", "1993", "1994"]', 3, 'Pulp Fiction Quentina Tarantina mělo premiéru v roce 1994.', 1, 'video', 'https://www.youtube.com/embed/tGpTpVyI_OQ'),
  (v_th, 12, 'hard', 'Kdo hrál hlavní ženskou roli ve filmu z traileru?', '["Jodie Foster", "Sigourney Weaver", "Linda Hamilton", "Carrie Fisher"]', 1, 'Ellen Ripleyovou ve Vetřelcích hrála Sigourney Weaver.', 1, 'video', 'https://www.youtube.com/embed/Ahi3JNdCD2U'),
  (v_th, 13, 'hard', 'Kdo režíroval film z traileru, který právě běžel na plátně?', '["Petr Zelenka", "Jan Hřebejk", "David Ondříček", "Saša Gedeon"]', 2, 'Samotáře natočil David Ondříček.', 1, 'video', 'https://www.youtube.com/embed/701Mcww1bUc'),
  (v_th, 14, 'hard', 'Která země je hlavní koprodukční zemí filmu z traileru?', '["Francie", "Německo", "Itálie", "Velká Británie"]', 3, 'Trainspotting je britský film Dannyho Boyla.', 1, 'video', 'https://www.youtube.com/embed/KhGT6itWByA'),
  (v_th, 15, 'hard', 'Kdo byl kameramanem filmu z traileru?', '["Roger Deakins", "Hoyte van Hoytema", "Emmanuel Lubezki", "Wally Pfister"]', 1, 'Interstellar natáčel kameraman Hoyte van Hoytema.', 1, 'video', 'https://www.youtube.com/embed/2LqzF5WauAw');

  -- 7. Fotografie z filmu
  insert into public.kviz_themes (round_id, name, position) values (v_round, 'Fotografie z filmu', 7) returning id into v_th;
  insert into public.kviz_questions (theme_id, position, difficulty, text, options, correct_index, explanation, points, media_type, media_url) values
  (v_th, 1, 'easy', 'Z jakého filmu pochází fotografie na plátně?', '["Titanic", "Avatar", "Gladiátor", "Statečné srdce"]', 0, 'Jack a Rose na přídi Titanicu — nejslavnější záběr filmu Jamese Camerona.', 1, 'image', 'assets/media/foto-04.jpg'),
  (v_th, 2, 'easy', 'Z jakého filmu pochází fotografie na plátně?', '["Harry Potter", "Pán prstenů", "Hobit", "Letopisy Narnie"]', 1, 'Frodo a Sam na cestě do Mordoru — Společenstvo Prstenu.', 1, 'image', 'assets/media/foto-05.jpg'),
  (v_th, 3, 'easy', 'Z jakého filmu pochází fotografie na plátně?', '["Kolja", "Pelíšky", "Obecná škola", "Pupendo"]', 1, 'Rodina Šebkových u vánočního stromku v Pelíšcích.', 1, 'image', 'assets/media/foto-06.jpg'),
  (v_th, 4, 'easy', 'Z jakého filmu pochází fotografie na plátně?', '["Star Wars", "Star Trek", "Strážci Galaxie", "Avatar"]', 0, 'Darth Vader, temný pán ze Star Wars.', 1, 'image', 'assets/media/foto-07.jpg'),
  (v_th, 5, 'easy', 'Z jakého filmu pochází fotografie na plátně?', '["Pyšná princezna", "Tři oříšky pro Popelku", "Princezna se zlatou hvězdou", "Byl jednou jeden král…"]', 1, 'Popelka Libuše Šafránkové na koni v zasněženém lese.', 1, 'image', 'assets/media/foto-08.jpg'),
  (v_th, 6, 'hard', 'Kdo je na fotografii v roli?', '["Josef Kemr jako děda Komárek", "Vladimír Menšík jako Bohouš", "Rudolf Hrušínský jako Kopfrkingl", "Jiří Sovák jako Kroupa"]', 2, 'Roman Kopfrkingl v podání Rudolfa Hrušínského ve Spalovači mrtvol.', 1, 'image', 'assets/media/foto-09.jpg'),
  (v_th, 7, 'hard', 'Z jakého filmu pochází fotografie na plátně?', '["O slavnosti a hostech", "Marketa Lazarová", "Sedmikrásky", "Údolí včel"]', 2, 'Marie I a Marie II, hrdinky Sedmikrásek Věry Chytilové.', 1, 'image', 'assets/media/foto-10.jpg'),
  (v_th, 8, 'hard', 'Kdo režíroval film na fotografii?', '["Alfred Hitchcock", "Billy Wilder", "John Ford", "Orson Welles"]', 3, 'Občana Kanea natočil jako svůj debut Orson Welles.', 1, 'image', 'assets/media/foto-11.jpg'),
  (v_th, 9, 'hard', 'Z jakého filmu pochází fotografie na plátně?', '["Solaris", "Blade Runner", "2001: Vesmírná odysea", "Vetřelec"]', 2, 'Záběr z Vesmírné odysey Stanleyho Kubricka.', 1, 'image', 'assets/media/foto-12.jpg'),
  (v_th, 10, 'hard', 'Kdo je herec na fotografii?', '["Takashi Shimura", "Tatsuya Nakadai", "Ken Takakura", "Toshiro Mifune"]', 3, 'Toshiro Mifune jako Kikuchiyo v Sedmi samurajích Akiry Kurosawy.', 1, 'image', 'assets/media/foto-13.jpg'),
  (v_th, 11, 'hard', 'Z jakého filmu pochází fotografie na plátně?', '["Ostře sledované vlaky", "Rozmarné léto", "Slavnosti sněženek", "Postřižiny"]', 0, 'Výpravčí elév Miloš Hrma z Ostře sledovaných vlaků.', 1, 'image', 'assets/media/foto-14.jpg'),
  (v_th, 12, 'hard', 'Kdo byl kameramanem filmu na fotografii?', '["Gunnar Fischer", "Sven Nykvist", "Vilmos Zsigmond", "László Kovács"]', 1, 'Personu Ingmara Bergmana natáčel jeho dvorní kameraman Sven Nykvist.', 1, 'image', 'assets/media/foto-15.jpg'),
  (v_th, 13, 'hard', 'Z jakého filmu pochází fotografie na plátně?', '["Sladký život", "Amarcord", "8½", "Silnice"]', 0, 'Anita Ekbergová ve fontáně di Trevi — Sladký život Federica Felliniho.', 1, 'image', 'assets/media/foto-16.jpg'),
  (v_th, 14, 'hard', 'Kdo režíroval film na fotografii?', '["Jiří Trnka", "Hermína Týrlová", "Karel Zeman", "Břetislav Pojar"]', 2, 'Vynález zkázy natočil průkopník trikového filmu Karel Zeman.', 1, 'image', 'assets/media/foto-17.jpg'),
  (v_th, 15, 'hard', 'Z jakého filmu pochází fotografie na plátně?', '["Kabinet doktora Caligariho", "Nosferatu", "M – vrah mezi námi", "Metropolis"]', 3, 'Robotická Maria z Metropolis Fritze Langa (1927).', 1, 'image', 'assets/media/foto-18.jpg');

  -- 8. Filmy v emoji
  insert into public.kviz_themes (round_id, name, position) values (v_round, 'Filmy v emoji', 8) returning id into v_th;
  insert into public.kviz_questions (theme_id, position, difficulty, text, options, correct_index, explanation, points, media_type, media_url) values
  (v_th, 1, 'easy', '🚢🧊💑 Který film skrývají emoji?', '["Avatar", "Titanic", "Piráti z Karibiku", "Dokonalá bouře"]', 1, 'Loď, ledovec a pár = Titanic.', 1, 'emoji', null),
  (v_th, 2, 'easy', '🦁👑🌅 Který film skrývají emoji?', '["Madagaskar", "Kniha džunglí", "Lví král", "Tarzan"]', 2, 'Lev s korunou při východu slunce = Lví král.', 1, 'emoji', null),
  (v_th, 3, 'easy', '🧙‍♂️⚡🏰 Který film skrývají emoji?', '["Harry Potter", "Pán prstenů", "Letopisy Narnie", "Hobit"]', 0, 'Čaroděj, blesk (jizva) a hrad (Bradavice) = Harry Potter.', 1, 'emoji', null),
  (v_th, 4, 'easy', '🕷️🧑‍🎓🏙️ Který film skrývají emoji?', '["Spider-Man", "Batman", "Superman", "Iron Man"]', 0, 'Pavouk, student a město = Spider-Man.', 1, 'emoji', null),
  (v_th, 5, 'easy', '👻🚫🏙️ Který film skrývají emoji?', '["Muži v černém", "Stranger Things", "Krotitelé duchů", "Beetlejuice"]', 2, 'Duch v zákazu = Krotitelé duchů.', 1, 'emoji', null),
  (v_th, 6, 'hard', '🐑🔇🔍 Který film skrývají emoji?', '["Sedm", "Zodiac", "Hra", "Mlčení jehňátek"]', 3, 'Jehňátka a ticho = Mlčení jehňátek.', 1, 'emoji', null),
  (v_th, 7, 'hard', '🚀🌌⏳👨‍👧 Který film skrývají emoji?', '["Interstellar", "Gravitace", "Marťan", "Příchozí"]', 0, 'Cesta vesmírem, čas a otec s dcerou = Interstellar.', 1, 'emoji', null),
  (v_th, 8, 'hard', '🎹🎹🚢🌊 Který film skrývají emoji?', '["Pianista", "Zář", "Titanic", "Legenda o 1900"]', 3, 'Pianista na lodi = Legenda o 1900.', 1, 'emoji', null),
  (v_th, 9, 'hard', '🧑‍🦰✂️🏡❄️ Který film skrývají emoji?', '["Sweeney Todd", "Karlík a továrna na čokoládu", "Střihoruký Edward", "Ospalá díra"]', 2, 'Mladík s nůžkami místo rukou = Střihoruký Edward.', 1, 'emoji', null),
  (v_th, 10, 'hard', '🐀👨‍🍳🇫🇷 Který film skrývají emoji?', '["Šéf", "Ratatouille", "Julie a Julia", "Koření života"]', 1, 'Krysa kuchařem v Paříži = Ratatouille.', 1, 'emoji', null),
  (v_th, 11, 'hard', '🧓🏠🎈🎈🎈 Který film skrývají emoji?', '["Coco", "Vzhůru do oblak", "Duše", "Luca"]', 1, 'Dědeček a dům na baloncích = Vzhůru do oblak.', 1, 'emoji', null),
  (v_th, 12, 'hard', '🕵️‍♂️🌧️🚬🏙️ Který film skrývají emoji?', '["Blade Runner", "Chinatown", "L.A. – Přísně tajné", "Maltézský sokol"]', 0, 'Detektiv v deštivém noirovém městě = Blade Runner.', 1, 'emoji', null),
  (v_th, 13, 'hard', '👩‍🚀🛰️💥🌍 Který film skrývají emoji?', '["Apollo 13", "První člověk", "Marťan", "Gravitace"]', 3, 'Astronautka a havárie stanice nad Zemí = Gravitace.', 1, 'emoji', null),
  (v_th, 14, 'hard', '🧔‍♂️🌊🏐🏝️ Který film skrývají emoji?', '["Pí a jeho život", "Ostrov", "Modrá laguna", "Trosečník"]', 3, 'Muž s volejbalovým míčem Wilsonem na ostrově = Trosečník.', 1, 'emoji', null),
  (v_th, 15, 'hard', '🦇🌃🚔 Který film skrývají emoji?', '["Joker", "Batman začíná", "Temný rytíř", "Sebevražedný oddíl"]', 2, 'Netopýr nad nočním Gothamem = Temný rytíř.', 1, 'emoji', null);
end $$;
