# Filmový kvíz — veřejná webová verze

Veřejný web kvízu pro Kino Čas & Kino Drahomíra. **Žádná aplikace, žádný účet:**
soutěžící tým otevře odkaz v prohlížeči mobilu, přihlásí se a odpovídá.
Marian na PC otevře tentýž web — pohled **Plátno (jen obraz)** na projektor,
**Konzoli moderátora** (kód 1950) k řízení večera a **Správu** (kód 1950).

- Plánovaná veřejná adresa: **https://marianstycha.github.io/filmovy-kviz-web/**
- Frontend: statické soubory v tomto adresáři (GitHub Pages, účet kin `Marianstycha`,
  samostatný repozitář `filmovy-kviz-web` — nesouvisí s repem appky kin).
- Databáze: Supabase projekt pokladní správy kin (Lovable Cloud) — vlastní tabulky
  `kviz_*` a RPC funkce, frontend používá jen publishable klíč (`config.js`).
  Žádný tajný/service klíč ve frontendu ani v repu není a nesmí být.

## Kompletní sada 120 otázek (18. 12. 2026)

Ostré kolo má kompletních 8 témat × 15 otázek dle schváleného návrhu v2
(pozice 1–5 lehké, 6–15 extrémně těžké; melodie 3 body, ostatní 1 bod,
maximum večera 150 bodů). Nasazuje se idempotentním patchem
`sql/kviz_full120_patch.sql` (spustit v SQL editoru projektu; nahrazuje
všechny otázky kola id 1, na konci sám zkontroluje počty, body i média).
Stejný obsah je i v seedu `sql/kviz_schema.sql` pro čerstvou instalaci.
Média: 15 melodií jako soubory `assets/media/melodie-*.mp3` (souvislé
50–60s úseky z oficiálních soundtrackových nahrávek, bez metadat),
15 fotografií `assets/media/foto-04.jpg` až `foto-18.jpg` (skutečné záběry
z filmů, ≥1200 px), 15 trailerů jako oficiální YouTube embedy.
Pozn.: soubor `melodie-02.mp3` (Jurský park) v sadě v2 není použitý,
v balíčku zůstává; ukázkové `foto-01` až `foto-03` sada v2 také nepoužívá.

## Opravy 19. 12. 2026 (verze webu 2026-12-19.1)

Po ranní zkoušce Mariana opraveny 3 věci:
- **Odpočet v konzoli:** v konzoli moderátora je teď velký, průběžně aktualizovaný
  odpočet (zbývající sekundy), nejen stavový čip. Plátno i pohled týmu odpočet
  ukazují dál stejně.
- **Výběr tématu v konzoli:** nová karta „Témata večera“ — moderátor si sám volí,
  které téma se hraje dál (tlačítko „Hrát toto téma“), odehraná témata jsou
  označená. Bez SQL patche funguje skok vpřed (postupné kroky serveru), plný
  skok na libovolné téma (i zpět) zapne `sql/kviz_tema_vyber_patch.sql`
  (akce `goto_theme`) spuštěný v SQL editoru projektu kin.
- **Návrat týmu:** po registraci dostane tým osobní **návratový odkaz**
  (`#/tym?t=<id>&k=<token>`) — po omylem zavřené stránce se jím vrátí do svého
  týmu bez duplicity (funguje i při otevření do už načtené stránky). V pohledu
  týmu je odkaz s tlačítkem pro kopírování a tlačítko „Opustit tým“. Na
  registrační obrazovce je navíc návrat přes název týmu + telefon kapitána
  (RPC `kviz_rejoin_team` ze stejného SQL patche; bez patche se ukáže
  srozumitelná hláška a hlavní cesta je návratový odkaz).

## Opravy 19. 12. 2026 odpoledne (verze webu 2026-12-19.2)

Po Marianově dopoledním testu a jeho dalších požadavcích:
- **Patch `kviz_tema_vyber_patch.sql` je nasazený v databázi** — konzole umí
  přímý skok na libovolné téma i zpět (`goto_theme`) a návrat týmu přes
  název + telefon kapitána (`kviz_rejoin_team`) v databázi opravdu existuje.
- **Restart po skončení kvízu:** tlačítko „🔁 Začít znovu“ v konzoli (po
  dohrání) i ve Správě — výsledky skončeného kola se uloží do archivu
  (tabulka `kviz_archive`), týmy a body se vyčistí, kolo se vrátí do fáze
  čekání s otevřenou registrací. Otázky zůstávají. SQL:
  `sql/kviz_restart_melodie_patch.sql` (nasazeno).
- **Melodie bez nápověd a psanou formou:** u tématu Filmové melodie se
  nikde před odhalením neukazují možnosti A–D ani správná odpověď — na
  plátně, v pohledu týmu ani v konzoli. Týmy u melodií **píšou volným
  textem** název filmu (RPC `kviz_submit_text_answer`), moderátor po
  odhalení tématu v konzoli označí správné odpovědi (3 body, RPC
  `kviz_admin_grade_answer`). Soubory melodií mají neutrální názvy a žádná
  ID3 metadata (ověřeno ffprobe).
- **Stav hry je na serveru:** konzole i Správa po znovuotevření pokračují
  přesně tam, kde hra je (fáze/otázka/odpočet se načítají z databáze).

## Stav (18. 12. 2026)

Web je nasazený na GitHub Pages a databáze běží. Dne 18. 12. proběhla revize
„top exkluziv" (verze webu 2026-12-18.2):

- **Média jsou nahraná u nás:** melodie i fotografie leží v `assets/media/`
  s neutrálními názvy (`melodie-01.mp3`…, `foto-01.jpg`…) — žádné odkazy na
  Wikimedia ani jiné cizí weby. MP3 jsou bez ID3 metadat (název/interpret/
  album odstraněny, ověřeno ffprobe), fotografie bez EXIF/komentářů.
  Všechny 3 melodie jsou SOUVISLÉ úseky 58–60 s z oficiálních
  soundtrackových nahrávek na YouTube (ověřeno přes oEmbed): Hedvigino
  téma (John Williams - Topic / Atlantic Records, úsek 0:00–0:58),
  hlavní téma Jurského parku (John Williams - Topic / Universal Music
  Group, úsek 1:20–2:20) a My Heart Will Go On (CelineDionVEVO,
  Official Audio, úsek 0:55–1:55). Žádné opakování úseků (dřívější
  prodloužené ukázky z Wikimedia byly 18. 12. nahrazeny), hlasitost
  sjednocená loudnorm na −16 LUFS, metadata odstraněna. Idempotentní
  patch k tomu je `sql/kviz_melodie_patch.sql`.
  V databázi se na ně odkazuje relativními cestami — po nasazení frontendu
  je nutné v databázi spustit `sql/kviz_media_patch.sql` (idempotentní,
  mění jen ostré kolo id 1 a na konci zkontroluje, že každá otázka má
  zapsanou správnou odpověď a vysvětlení).
- **Žádné nápovědy:** texty melodických i fotografických otázek jsou obecné,
  názvy souborů neutrální, správná odpověď je až ve vysvětlení po odhalení
  celého tématu. Emoji otázky jsou jednoznačné (🦁👑 = Lví král apod.).
- **Fotografie velké:** na plátně přes téměř celou plochu (max 97 vw / 74 vh),
  v mobilu týmu přes celou šířku karty; dodávané soubory mají 1420–1600 px
  na šířku (u Nosferatu je Commons originál jen 355 px — záběr byl kvalitně
  zvětšen, scéna je i v malém náhledu jasně čitelná).
- **Opravy přihlašování (diagnostika 18. 12.):** formuláře jsou skutečné
  `<form>` (funguje Enter), kód se ořezává o mezery a odemčení se pamatuje
  pro relaci (sessionStorage), každé odeslání má viditelnou českou hlášku
  (validace, průběh „Přihlašuji tým…", mapované chyby serveru). Stránka se
  už nepřekresluje každé 2 s — dřív to restartovalo melodie/trailery na
  plátně a ve Správě mazalo rozepsané formuláře (hlavní příčina „nejde
  přidat tým"). Správa se obnovuje tlačítkem „Obnovit data" a po akcích.
  Hlavička stránky má no-cache a `config.js` se načítá s verzí v URL,
  aby se po aktualizaci nikomu nedržela stará verze.
- QA screenshoty všech pohledů (desktop + mobil) jsou v `qa-screenshots/`.

## Jak se používá

- **Tým:** otevře adresu (QR kód) → záložka „Jsem tým" → vyplní název týmu a kontakt →
  při otázce kliká A/B/C/D. Odpověď se zamkne, správnost se ukáže až po celém tématu.
- **Marian — plátno:** na PC otevře adresu v druhé záložce → „Plátno (jen obraz)" →
  záložku přetáhne na projektor a klávesou **F** přepne na celou obrazovku.
  Plátno **nepotřebuje žádný kód a neobsahuje žádná tlačítka** — diváci vidí jen
  otázku, média (melodie/trailery/fotky velké), odpočet, kdo už odpověděl, pořadí
  a vyhlášení vítěze. Synchronizuje se samo podle stavu hry (verze 2026-12-18.3).
- **Marian — konzole moderátora:** „Konzole moderátora" → kód **1950** → odsud se
  řídí celý večer (zahájit, odpočet, další otázka, ukončit odpovídání, odhalit
  téma, pořadí, vyhlásit vítěze, ukončit zkoušku/kvíz, spustit znovu) — tlačítky
  nebo klávesnicí (mezerník/Enter/→ = další krok, F = celá obrazovka). Konzole
  ukazuje stav hry a náhled aktuální otázky **včetně správné odpovědi** (jen pro
  moderátora) a funguje i z mobilu v sále.
- **Marian — správa:** „Správa" → kód **1950**: nastavení kola, témata a otázky
  (přesně 15 na téma, 1.–5. lehké, 6.–15. těžké hlídá databáze), papírové týmy
  (ruční registrace + zápis/oprava odpovědí), Kontrola médií (náhled a přehrání),
  zkouška večera jako kopie kola, archiv kol a export CSV.

## Pravidla zapsaná v databázi (server)

- 8 témat × přesně 15 otázek (16. otázku RPC odmítne), pozice 1–5 lehké / 6–15 těžké.
- Body počítá server: správná odpověď 1 bod, téma melodií (`is_melody`) 3 body.
- Odpočet (výchozí 30 s, nastavitelný u kola) běží ze serverového času uzávěrky —
  po vypršení server odpověď odmítne.
- Správné odpovědi a vysvětlení se veřejně objeví až ve fázi odhalení tématu,
  kterou spouští ručně moderátor; pořadí po každém tématu se ukládá jako snímek.
- Papírové týmy jsou ve stejném pořadí jako app/web týmy; na plátně se nepočítají
  do „odpovědělo X/Y".
- Zkouška = kopie kola (týmy/odpovědi zkoušky se nemíchají do ostrého kola);
  ukončení zkoušky = smazání její kopie.
