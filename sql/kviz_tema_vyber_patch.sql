-- =====================================================================
-- FILMOVÝ KVÍZ — patch 19. 12. 2026: výběr tématu + návrat týmu
-- Spustit JEDNOU v SQL editoru projektu pokladní správy kin
-- (Lovable Cloud / Supabase). Idempotentní (CREATE OR REPLACE).
-- Přidává:
--   1) akci moderátora 'goto_theme' — přímý skok na libovolné téma
--      (payload: {"theme_index": 0..7}); bez patche umí konzole jen
--      postupný skok vpřed přes 'next_topic'.
--   2) RPC kviz_rejoin_team — tým, který omylem zavřel stránku, se vrátí
--      do svého týmu přes název týmu + telefon kapitána (vrací team_token;
--      telefon se NIKDE veřejně nezobrazuje, ověřuje se jen shoda).
-- Žádná data se nemažou ani nemění; ostatní akce zůstávají beze změny.
-- =====================================================================

-- ---------- 1) kviz_host_action + goto_theme ----------
create or replace function public.kviz_host_action(
  p_code text, p_round_id bigint, p_action text, p_payload jsonb default '{}'::jsonb)
returns jsonb language plpgsql as $$
declare
  v public.kviz_rounds%rowtype; v_theme public.kviz_themes%rowtype;
  v_theme_count int; v_q_count int; v_target int;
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
  elsif p_action = 'goto_theme' then
    -- přímý skok na libovolné téma (výběr moderátora v konzoli);
    -- odpovědi už uložené v databázi zůstávají, bodování se nemění
    v_target := nullif(p_payload ->> 'theme_index', '')::int;
    if v_target is null or v_target < 0 or v_target >= v_theme_count then
      return jsonb_build_object('error', 'bad_theme');
    end if;
    update public.kviz_rounds set live_phase = 'open',
      live_theme_index = v_target, live_question_index = 0,
      live_opened_at = now(), live_deadline_at = null where id = v.id;
  elsif p_action = 'finish' then
    update public.kviz_rounds set live_phase = 'finished', live_deadline_at = null where id = v.id;
  elsif p_action = 'pause' then
    update public.kviz_rounds set live_phase = 'waiting', live_deadline_at = null where id = v.id;
  else
    return jsonb_build_object('error', 'unknown_action');
  end if;
  return jsonb_build_object('ok', true);
end $$;

alter function public.kviz_host_action(text, bigint, text, jsonb) security definer set search_path = public;
grant execute on function public.kviz_host_action(text, bigint, text, jsonb) to anon, authenticated;

-- ---------- 2) návrat týmu přes název + telefon kapitána ----------
create or replace function public.kviz_rejoin_team(
  p_round_id bigint, p_name text, p_phone text)
returns jsonb language plpgsql as $$
declare v_team public.kviz_teams%rowtype; v_want text;
begin
  v_want := right(regexp_replace(coalesce(p_phone, ''), '\D', '', 'g'), 9);
  if coalesce(trim(p_name), '') = '' or length(v_want) < 9 then
    return jsonb_build_object('error', 'bad_input');
  end if;
  select * into v_team from public.kviz_teams
   where round_id = p_round_id and is_paper = false
     and lower(name) = lower(trim(p_name))
     and right(regexp_replace(coalesce(phone, ''), '\D', '', 'g'), 9) = v_want
   limit 1;
  if v_team.id is null then return jsonb_build_object('error', 'not_found'); end if;
  return jsonb_build_object('team_id', v_team.id, 'team_token', v_team.team_token, 'name', v_team.name);
end $$;

alter function public.kviz_rejoin_team(bigint, text, text) security definer set search_path = public;
grant execute on function public.kviz_rejoin_team(bigint, text, text) to anon, authenticated;

-- Kontrola po nasazení (má vrátit jeden řádek s oběma funkcemi):
-- select proname from pg_proc where proname in ('kviz_host_action','kviz_rejoin_team');
