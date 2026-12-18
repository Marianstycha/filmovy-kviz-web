-- =====================================================================
-- Filmový kvíz — patch POŘÁDNÝCH melodií (2026-12-18)
-- Idempotentní: lze spouštět opakovaně. Mění jen ukázkové ostré kolo id 1.
--
-- Co se mění: OBSAH souborů assets/media/melodie-01..03.mp3 na webu.
-- Dřív to byly ~30s ukázky z Wikimedia prodloužené opakováním na 40 s.
-- Nově jsou to SOUVISLÉ úseky (bez opakování) z oficiálních
-- soundtrackových nahrávek na YouTube (ověřeno přes oEmbed):
--   melodie-01: Hedvigino téma (Harry Potter) — John Williams - Topic,
--               dodáno Atlantic Records, video wtHra9tFISY, úsek 0:00–0:58
--   melodie-02: hlavní téma Jurského parku — John Williams - Topic,
--               dodáno Universal Music Group, video AA_jatsA8JA, úsek 1:20–2:20
--   melodie-03: My Heart Will Go On (Titanic) — CelineDionVEVO
--               (Official Audio), video mNsm2P0l_7Y, úsek 0:55–1:55
-- Soubory: MP3 192k, 58–60 s, hlasitost sjednocená (loudnorm -16 LUFS),
-- veškerá metadata odstraněna, neutrální názvy — žádná nápověda.
--
-- Cesty v databázi (assets/media/melodie-0X.mp3, typ 'audio') se NEMĚNÍ,
-- protože soubory leží na stejných adresách — patch je proto jen znovu
-- potvrzuje a zároveň přepíše texty/možnosti/odpovědi melodií do
-- kanonické podoby ze seedu (pro případ ručních zásahů ve Správě).
-- =====================================================================

-- Melodie 1 — Harry Potter a Kámen mudrců (Hedvigino téma)
update public.kviz_questions q
set media_type = 'audio',
    media_url = 'assets/media/melodie-01.mp3',
    text = 'Z jakého filmu je melodie, která právě zní z plátna?',
    options = '["Pán prstenů","Harry Potter a Kámen mudrců","Hvězdné války","Piráti z Karibiku"]'::jsonb,
    correct_index = 1,
    explanation = 'Znělo Hedvigino téma Johna Williamse z Harryho Pottera.',
    points = 3
from public.kviz_themes t
where q.theme_id = t.id and t.round_id = 1 and t.position = 5 and q.position = 1;

-- Melodie 2 — Jurský park (hlavní téma)
update public.kviz_questions q
set media_type = 'audio',
    media_url = 'assets/media/melodie-02.mp3',
    text = 'Z jakého filmu je melodie, která právě zní z plátna?',
    options = '["Jurský park","King Kong","Čelisti","Indiana Jones"]'::jsonb,
    correct_index = 0,
    explanation = 'Znělo hlavní téma Johna Williamse z Jurského parku.',
    points = 3
from public.kviz_themes t
where q.theme_id = t.id and t.round_id = 1 and t.position = 5 and q.position = 2;

-- Melodie 3 — Titanic (My Heart Will Go On)
update public.kviz_questions q
set media_type = 'audio',
    media_url = 'assets/media/melodie-03.mp3',
    text = 'Ze kterého filmu je píseň, která právě zní z plátna?',
    options = '["Top Gun","Titanic","Armageddon","Pearl Harbor"]'::jsonb,
    correct_index = 1,
    explanation = 'Zněla My Heart Will Go On od Céline Dion z Titanicu.',
    points = 3
from public.kviz_themes t
where q.theme_id = t.id and t.round_id = 1 and t.position = 5 and q.position = 3;

-- Pojistka: melodické otázky musí mít 3 body, zapsanou správnou odpověď
-- (correct_index 0–3), 4 možnosti a vysvětlení; jinak patch skončí chybou.
do $$
declare v_bad int;
begin
  select count(*) into v_bad
  from public.kviz_questions q
  join public.kviz_themes t on t.id = q.theme_id
  where t.round_id = 1 and t.position = 5
    and (q.correct_index is null or q.correct_index not between 0 and 3
         or coalesce(trim(q.explanation), '') = ''
         or jsonb_array_length(q.options) <> 4
         or q.points <> 3
         or q.media_type <> 'audio'
         or q.media_url not like 'assets/media/melodie-0%.mp3');
  if v_bad > 0 then
    raise exception 'kviz_melodie_patch: % melodií kola 1 není v pořádku', v_bad;
  end if;
end $$;

-- Kontrolní výpis po patchi
select t.position as tema_pozice, t.name as tema, q.position as otazka_pozice,
       q.media_type, q.media_url, q.points, q.correct_index,
       q.options ->> q.correct_index as spravna_odpoved
from public.kviz_questions q
join public.kviz_themes t on t.id = q.theme_id
where t.round_id = 1 and t.position = 5
order by q.position;
