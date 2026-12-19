-- =====================================================================
-- FILMOVÝ KVÍZ — patch 19. 12. 2026 č. 2: restart kola s archivem
-- + melodie jako volná textová odpověď (hodnotí moderátor).
-- Idempotentní (CREATE OR REPLACE / IF NOT EXISTS). Nic nemaže.
-- Přidává:
--   1) tabulku kviz_archive + RPC kviz_admin_restart_round
--      (výsledky skončeného kola -> archiv, týmy/body pryč, kolo zpět
--       do fáze waiting s otevřenou registrací),
--   2) sloupec kviz_answers.answer_text + RPC kviz_submit_text_answer
--      (jen pro otázky melodického tématu) a kviz_admin_grade_answer
--      (moderátor po tématu označí správně/špatně, server dá 3/0 bodů),
--   3) is_melody do veřejného stavu a answer_text+id do admin stavu.
-- =====================================================================

create table if not exists public.kviz_archive (
  id bigint generated always as identity primary key,
  round_id bigint,
  title text,
  event_label text,
  snapshot jsonb not null,
  archived_at timestamptz not null default now()
);
alter table public.kviz_archive enable row level security;
alter table public.kviz_answers add column if not exists answer_text text;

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
      'theme_name', v_theme.name, 'theme_position', v_theme.position, 'is_melody', v_theme.is_melody);
    -- správné odpovědi a vysvětlení až po odhalení celého tématu moderátorem
    if v_round.live_phase in ('reveal', 'standings', 'finished') then
      select coalesce(jsonb_agg(jsonb_build_object(
        'position', q.position, 'text', q.text, 'options', q.options,
        'correct_index', q.correct_index, 'explanation', q.explanation,
        'points', q.points, 'media_type', q.media_type, 'media_url', q.media_url, 'is_melody', v_theme.is_melody,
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
            'id', a.id, 'question_id', a.question_id, 'chosen_index', a.chosen_index, 'answer_text', a.answer_text,
            'correct', a.correct, 'points_earned', a.points_earned) order by a.id), '[]'::jsonb)
          from public.kviz_answers a where a.team_id = t.id)
      ) order by t.created_at), '[]'::jsonb)
      from public.kviz_teams t where t.round_id = v_round.id)
  );
end $$;

-- ---------- restart kola: archiv výsledků + čistý nový běh ----------
create or replace function public.kviz_admin_restart_round(p_code text, p_round_id bigint)
returns jsonb language plpgsql as $$
declare
  v_round public.kviz_rounds%rowtype; v_archive_id bigint; v_snapshot jsonb;
begin
  if not public.kviz_check_code(p_code) then return jsonb_build_object('error', 'bad_code'); end if;
  select * into v_round from public.kviz_rounds where id = p_round_id;
  if v_round.id is null then return jsonb_build_object('error', 'no_round'); end if;
  v_snapshot := jsonb_build_object(
    'title', v_round.title, 'event_label', v_round.event_label,
    'phase_before', v_round.live_phase,
    'final_standings', public.kviz_compute_standings(v_round.id, null),
    'teams', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'name', t.name, 'captain', t.captain, 'is_paper', t.is_paper,
        'total_points', (select coalesce(sum(a2.points_earned),0) from public.kviz_answers a2 where a2.team_id = t.id),
        'answers', (
          select coalesce(jsonb_agg(jsonb_build_object(
            'question_id', a.question_id, 'chosen_index', a.chosen_index,
            'answer_text', a.answer_text, 'correct', a.correct,
            'points_earned', a.points_earned) order by a.id), '[]'::jsonb)
          from public.kviz_answers a where a.team_id = t.id)
      ) order by t.created_at), '[]'::jsonb)
      from public.kviz_teams t where t.round_id = v_round.id),
    'theme_snapshots', (
      select coalesce(jsonb_agg(s.snapshot order by s.id), '[]'::jsonb)
      from public.kviz_standings s where s.round_id = v_round.id)
  );
  insert into public.kviz_archive (round_id, title, event_label, snapshot)
  values (v_round.id, v_round.title, v_round.event_label, v_snapshot)
  returning id into v_archive_id;
  delete from public.kviz_teams where round_id = v_round.id;
  delete from public.kviz_standings where round_id = v_round.id;
  update public.kviz_rounds set live_phase = 'waiting', live_theme_index = -1,
    live_question_index = -1, live_deadline_at = null, live_opened_at = null,
    registration_open = true
  where id = v_round.id;
  return jsonb_build_object('ok', true, 'archive_id', v_archive_id);
end $$;

-- ---------- melodie: volná textová odpověď týmu ----------
create or replace function public.kviz_submit_text_answer(
  p_team_id bigint, p_token text, p_question_id bigint, p_text text)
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
  if not coalesce(v_theme.is_melody, false) then return jsonb_build_object('error', 'not_melody'); end if;
  if coalesce(trim(p_text), '') = '' then return jsonb_build_object('error', 'empty_text'); end if;
  if v_round.live_phase <> 'open'
     or v_round.live_theme_index + 1 <> v_theme.position
     or v_round.live_question_index + 1 <> v_q.position then
    return jsonb_build_object('error', 'not_open');
  end if;
  if v_round.live_deadline_at is not null and now() > v_round.live_deadline_at then
    return jsonb_build_object('error', 'time_out');
  end if;
  insert into public.kviz_answers (team_id, question_id, chosen_index, answer_text, correct, points_earned)
  values (p_team_id, p_question_id, null, trim(p_text), false, 0)
  on conflict (team_id, question_id) do update
    set answer_text = excluded.answer_text, chosen_index = null,
        correct = false, points_earned = 0, answered_at = now();
  return jsonb_build_object('ok', true);
end $$;

-- ---------- melodie: hodnocení textové odpovědi moderátorem ----------
create or replace function public.kviz_admin_grade_answer(
  p_code text, p_answer_id bigint, p_correct boolean)
returns jsonb language plpgsql as $$
declare v_pts int;
begin
  if not public.kviz_check_code(p_code) then return jsonb_build_object('error', 'bad_code'); end if;
  select q.points into v_pts from public.kviz_answers a
    join public.kviz_questions q on q.id = a.question_id where a.id = p_answer_id;
  if v_pts is null then return jsonb_build_object('error', 'no_answer'); end if;
  update public.kviz_answers set correct = coalesce(p_correct, false),
    points_earned = case when coalesce(p_correct, false) then v_pts else 0 end
  where id = p_answer_id;
  return jsonb_build_object('ok', true, 'points_earned', case when coalesce(p_correct, false) then v_pts else 0 end);
end $$;


-- ---------- nasazení: SECURITY DEFINER + práva ----------
alter function public.kviz_admin_restart_round(text, bigint) security definer set search_path = public;
alter function public.kviz_submit_text_answer(bigint, text, bigint, text) security definer set search_path = public;
alter function public.kviz_admin_grade_answer(text, bigint, boolean) security definer set search_path = public;
alter function public.kviz_get_state(bigint) security definer set search_path = public;
alter function public.kviz_admin_get_state(text, bigint) security definer set search_path = public;
grant execute on function public.kviz_admin_restart_round(text, bigint) to anon, authenticated;
grant execute on function public.kviz_submit_text_answer(bigint, text, bigint, text) to anon, authenticated;
grant execute on function public.kviz_admin_grade_answer(text, bigint, boolean) to anon, authenticated;

-- Kontrola po nasazení:
-- select proname from pg_proc where proname in
--   ('kviz_admin_restart_round','kviz_submit_text_answer','kviz_admin_grade_answer');
