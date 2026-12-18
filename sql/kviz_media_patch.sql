-- =====================================================================
-- Filmový kvíz — patch médií a kontrola odpovědí (2026-12-18)
-- Idempotentní: lze spouštět opakovaně. Mění jen ukázkové ostré kolo id 1.
-- Melodie a fotografie se nově načítají z vlastního hostingu webu
-- (assets/media/…, neutrální názvy bez nápovědy, MP3 bez ID3 metadat).
-- Trailery zůstávají oficiální YouTube embedy.
-- =====================================================================

-- Filmové melodie (téma pozice 5) → lokální MP3 bez metadat
update public.kviz_questions q
set media_type = 'audio',
    media_url = 'assets/media/melodie-0' || q.position || '.mp3'
from public.kviz_themes t
where q.theme_id = t.id and t.round_id = 1 and t.position = 5
  and q.position in (1, 2, 3);

-- Fotografie z filmu (téma pozice 7) → lokální JPG, velké zobrazení
update public.kviz_questions q
set media_type = 'image',
    media_url = 'assets/media/foto-0' || q.position || '.jpg'
from public.kviz_themes t
where q.theme_id = t.id and t.round_id = 1 and t.position = 7
  and q.position in (1, 2, 3);

-- Pojistka: žádná otázka ostrého kola nesmí zůstat bez zapsané správné
-- odpovědi (correct_index 0–3) a bez vysvětlení. Pokud by taková existovala,
-- patch skončí chybou a nic se tiše nepokazí.
do $$
declare v_bad int;
begin
  select count(*) into v_bad
  from public.kviz_questions q
  join public.kviz_themes t on t.id = q.theme_id
  where t.round_id = 1
    and (q.correct_index is null or q.correct_index not between 0 and 3
         or coalesce(trim(q.explanation), '') = ''
         or jsonb_array_length(q.options) <> 4);
  if v_bad > 0 then
    raise exception 'kviz_media_patch: % otázek kola 1 nemá správně zapsanou odpověď/vysvětlení', v_bad;
  end if;
end $$;

-- Kontrolní výpis po patchi (téma, pozice, typ, médium, index správné odpovědi)
select t.position as tema_pozice, t.name as tema, q.position as otazka_pozice,
       q.media_type, q.media_url, q.correct_index,
       q.options ->> q.correct_index as spravna_odpoved
from public.kviz_questions q
join public.kviz_themes t on t.id = q.theme_id
where t.round_id = 1 and q.media_type in ('audio', 'image')
order by t.position, q.position;
