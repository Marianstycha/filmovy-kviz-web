-- =====================================================================
-- FILMOVÝ KVÍZ — patch 19. 12. 2026 č. 4: i EMOJI se píšou bez nápověd.
-- Marianovo zadání: „Ty emoji také bez nápověd." Emoji otázky se nově
-- odpovídají stejně jako melodie: tým píše název filmu volným textem,
-- žádné možnosti A–D se jako nápověda neukazují, systém sám nic
-- nehodnotí (0 bodů) — po odhalení tématu moderátor vidí správné názvy
-- a psané odpovědi týmů a body (1 za otázku) zapíše ručně.
-- Idempotentní (CREATE OR REPLACE). Nic nemaže, žádná změna schématu.
-- Mění jen 2 funkce:
--   1) kviz_submit_text_answer — povolí textovou odpověď i pro téma,
--      jehož název obsahuje „emoji" (vedle tématu melodií).
--   2) kviz_submit_answer — pro melodie a emoji vrátí chybu
--      'text_question', aby A–D nešlo odeslat ani obejitím aplikace.
-- =====================================================================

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
  if not (coalesce(v_theme.is_melody, false) or v_theme.name ilike '%emoji%')
    then return jsonb_build_object('error', 'not_melody'); end if;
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
  -- melodie a emoji se PÍŠOU textem — tlačítka A–D jsou u nich nápověda
  if coalesce(v_theme.is_melody, false) or v_theme.name ilike '%emoji%' then
    return jsonb_build_object('error', 'text_question');
  end if;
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

alter function public.kviz_submit_text_answer(bigint, text, bigint, text) security definer set search_path = public;
alter function public.kviz_submit_answer(bigint, text, bigint, int) security definer set search_path = public;
grant execute on function public.kviz_submit_text_answer(bigint, text, bigint, text) to anon, authenticated;
grant execute on function public.kviz_submit_answer(bigint, text, bigint, int) to anon, authenticated;
