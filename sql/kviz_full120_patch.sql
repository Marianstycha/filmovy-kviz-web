-- =====================================================================
-- FILMOVÝ KVÍZ — kompletní ostré kolo: 120 otázek (8 témat × 15)
-- Idempotentní: nahrazuje VŠECHNY otázky témat ostrého kola id 1 obsahem
-- návrhu v2 (pozice 1–5 lehké, 6–15 extrémně těžké; melodie 3 body,
-- ostatní 1 bod). Média: melodie a fotografie jako soubory v assets/media/
-- na webu, trailery oficiální YouTube embedy, emoji v textu otázky.
-- Spustit v SQL editoru projektu pokladní správy (Lovable Cloud).
-- POZOR: smazáním otázek se kaskádou smažou i odpovědi týmů kola 1
-- a resetuje se živý stav kola (fáze waiting) — spouštět před večerem,
-- ne během hry.
-- =====================================================================
begin;

do $$
begin
  if not exists (select 1 from public.kviz_rounds where id = 1) then
    raise exception 'kviz_full120: kolo id 1 neexistuje';
  end if;
  if (select count(*) from public.kviz_themes where round_id = 1) <> 8 then
    raise exception 'kviz_full120: kolo 1 nemá 8 témat';
  end if;
end $$;

delete from public.kviz_questions q
 using public.kviz_themes t
 where q.theme_id = t.id and t.round_id = 1;

delete from public.kviz_standings where round_id = 1;
update public.kviz_rounds
   set live_phase = 'waiting', live_theme_index = -1, live_question_index = -1,
       live_opened_at = null, live_deadline_at = null
 where id = 1;

insert into public.kviz_questions
  (theme_id, position, difficulty, text, options, correct_index, explanation, points, media_type, media_url)
select t.id, v.position, v.difficulty, v.text, v.options::jsonb, v.correct_index,
       v.explanation, v.points, v.media_type, v.media_url
  from public.kviz_themes t
  join (values
  (1, 1, 'easy', 'Kdo hrál Bohuše ve filmu Dědictví aneb Kurvahošigutntág?', '["Bolek Polívka", "Josef Somr", "Pavel Zedníček", "Arnošt Goldflam"]', 0, 'Bohuše, který nečekaně zdědí jmění, ztvárnil Bolek Polívka.', 1, 'text', null),
  (1, 2, 'easy', 'Kdo režíroval film Pelíšky?', '["Jan Svěrák", "Jan Hřebejk", "Jiří Menzel", "David Ondříček"]', 1, 'Pelíšky (1999) natočil Jan Hřebejk podle scénáře Petra Jarchovského.', 1, 'text', null),
  (1, 3, 'easy', 'Která herečka hrála Popelku ve Třech oříšcích pro Popelku?', '["Libuše Šafránková", "Jana Brejchová", "Daniela Kolářová", "Marie Kyselková"]', 0, 'Popelku si v pohádce Václava Vorlíčka zahrála Libuše Šafránková.', 1, 'text', null),
  (1, 4, 'easy', 'Jak se jmenuje řidič Pávek ve Vesničko má středisková?', '["Otík", "Karel", "Josef", "Tonda"]', 1, 'Řidič se jmenuje Karel Pávek, hrál ho Marián Labuda; Otík byl jeho závozník.', 1, 'text', null),
  (1, 5, 'easy', 'Kdo hrál violoncellistu Louku ve filmu Kolja?', '["Zdeněk Svěrák", "Jiří Bartoška", "Josef Abrhám", "Bolek Polívka"]', 0, 'Louku hrál Zdeněk Svěrák, autor scénáře oscarového filmu svého syna Jana.', 1, 'text', null),
  (1, 6, 'hard', 'Kdo byl kameramanem filmu Ostře sledované vlaky?', '["Miroslav Ondříček", "Jaromír Šofr", "Jan Kališ", "Bedřich Baťka"]', 1, 'Za kamerou oscarového snímku Jiřího Menzela stál Jaromír Šofr.', 1, 'text', null),
  (1, 7, 'hard', 'Podle románu kterého autora vznikl Spalovač mrtvol?', '["Bohumil Hrabal", "Milan Kundera", "Josef Škvorecký", "Ladislav Fuks"]', 3, 'Předlohou filmu Juraje Herze je stejnojmenný román Ladislava Fukse.', 1, 'text', null),
  (1, 8, 'hard', 'Ve kterém roce měla premiéru Věra Chytilová se Sedmikráskami?', '["1966", "1963", "1969", "1972"]', 0, 'Sedmikrásky měly premiéru v roce 1966 a patří k vrcholům československé nové vlny.', 1, 'text', null),
  (1, 9, 'hard', 'Kdo ztvárnil Otíka ve Vesničko má středisková?', '["Marián Labuda", "Rudolf Hrušínský", "János Bán", "Petr Čepek"]', 2, 'Otíka Rákosníka hrál maďarský herec János Bán.', 1, 'text', null),
  (1, 10, 'hard', 'Kdo napsal scénář k filmu Vrchní, prchni?', '["Ladislav Smoljak", "Zdeněk Svěrák", "Jiří Menzel", "Jaroslav Papoušek"]', 1, 'Scénář napsal Zdeněk Svěrák, který si ve filmu zahrál i roli spisovatele Krásy.', 1, 'text', null),
  (1, 11, 'hard', 'Film Obchod na korze získal Oscara v kategorii…?', '["nejlepší režie", "nejlepší kamera", "nejlepší scénář", "nejlepší cizojazyčný film"]', 3, 'Obchod na korze Jána Kadára a Elmara Klose získal Oscara za nejlepší cizojazyčný film (1966).', 1, 'text', null),
  (1, 12, 'hard', 'Kdo režíroval film Marketa Lazarová?', '["Karel Kachyňa", "Vojtěch Jasný", "František Vláčil", "Evald Schorm"]', 2, 'Marketu Lazarovou natočil František Vláčil podle románu Vladislava Vančury.', 1, 'text', null),
  (1, 13, 'hard', 'Podle které knihy Bohumila Hrabala vznikly Slavnosti sněženek?', '["Ostře sledované vlaky", "Postřižiny", "Příliš hlučná samota", "Slavnosti sněženek"]', 3, 'Film Jiřího Menzela vychází ze stejnojmenné Hrabalovy knihy povídek Slavnosti sněženek.', 1, 'text', null),
  (1, 14, 'hard', 'Kdo režíroval Cestu do pravěku (1955)?', '["Jiří Trnka", "Hermína Týrlová", "Karel Zeman", "Břetislav Pojar"]', 2, 'Cestu do pravěku, průkopnický trikový film, natočil Karel Zeman.', 1, 'text', null),
  (1, 15, 'hard', 'Kdo složil hudbu k filmu Adéla ještě nevečeřela?', '["Karel Svoboda", "Petr Hapka", "Zdeněk Liška", "Luboš Fišer"]', 3, 'Hudbu k parodii Oldřicha Lipského složil Luboš Fišer.', 1, 'text', null),
  (2, 1, 'easy', 'Kdo hrál Jacka ve filmu Titanic?', '["Brad Pitt", "Matt Damon", "Leonardo DiCaprio", "Tom Cruise"]', 2, 'Jacka Dawsona ztvárnil Leonardo DiCaprio.', 1, 'text', null),
  (2, 2, 'easy', 'Jak se jmenuje škola Harryho Pottera?', '["Kruval", "Krásnohůlky", "Bradavice", "Ilvermorny"]', 2, 'Harry studuje na Škole čar a kouzel v Bradavicích.', 1, 'text', null),
  (2, 3, 'easy', 'Kdo hrál Nea v Matrixu?', '["Keanu Reeves", "Johnny Depp", "Will Smith", "Nicolas Cage"]', 0, 'Nea, vlastním jménem Thomase Andersona, hrál Keanu Reeves.', 1, 'text', null),
  (2, 4, 'easy', 'Kdo režíroval Jurský park?', '["James Cameron", "Tim Burton", "Ridley Scott", "Steven Spielberg"]', 3, 'Jurský park natočil Steven Spielberg (1993).', 1, 'text', null),
  (2, 5, 'easy', 'Jak se civilně jmenuje Iron Man?', '["Steve Rogers", "Bruce Banner", "Clint Barton", "Tony Stark"]', 3, 'Iron Man je miliardář a vynálezce Tony Stark.', 1, 'text', null),
  (2, 6, 'hard', 'Kdo byl kameramanem filmu Občan Kane?', '["Gregg Toland", "John Alton", "James Wong Howe", "Stanley Cortez"]', 0, 'Průkopnickou kameru s velkou hloubkou ostrosti natočil Gregg Toland.', 1, 'text', null),
  (2, 7, 'hard', 'Který film získal prvního Oscara za nejlepší film (1929)?', '["Svítání", "Zpěvák jazzu", "Křídla (Wings)", "Dav"]', 2, 'Prvním držitelem Oscara za nejlepší film jsou válečná Křídla (Wings, 1927).', 1, 'text', null),
  (2, 8, 'hard', 'Kdo složil hudbu k filmu Psycho (1960)?', '["Max Steiner", "Bernard Herrmann", "Erich Wolfgang Korngold", "Franz Waxman"]', 1, 'Slavné smyčcové vřískání z Psycha složil Bernard Herrmann.', 1, 'text', null),
  (2, 9, 'hard', 'Kdo hrál Samuela „Sama“ Spadea v Maltézském sokolovi?', '["James Cagney", "Humphrey Bogart", "Edward G. Robinson", "George Raft"]', 1, 'Detektiva Sama Spadea ztvárnil Humphrey Bogart.', 1, 'text', null),
  (2, 10, 'hard', 'Která herečka získala nejvíce Oscarů za herectví?', '["Meryl Streep", "Ingrid Bergman", "Bette Davis", "Katharine Hepburn"]', 3, 'Katharine Hepburn získala rekordní čtyři Oscary za hlavní roli.', 1, 'text', null),
  (2, 11, 'hard', 'Kdo režíroval film Vertigo?', '["Billy Wilder", "John Ford", "Howard Hawks", "Alfred Hitchcock"]', 3, 'Vertigo (1958) natočil mistr napětí Alfred Hitchcock.', 1, 'text', null),
  (2, 12, 'hard', 'Ve kterém roce vyšel film Kmotr?', '["1970", "1972", "1974", "1976"]', 1, 'Kmotr Francise Forda Coppoly měl premiéru v roce 1972.', 1, 'text', null),
  (2, 13, 'hard', 'Kdo byl střihačem filmu Čelisti?', '["Thelma Schoonmaker", "Verna Fields", "Dede Allen", "Anne V. Coates"]', 1, 'Čelisti stříhala Verna Fields a za střih získala Oscara.', 1, 'text', null),
  (2, 14, 'hard', 'Který skladatel napsal hudbu k filmu Lawrence z Arábie?', '["Maurice Jarre", "Jerry Goldsmith", "Elmer Bernstein", "Miklós Rózsa"]', 0, 'Hudbu složil Maurice Jarre a získal za ni Oscara.', 1, 'text', null),
  (2, 15, 'hard', 'Kdo hrál Attica Finche ve filmu Jako zabít ptáčka?', '["James Stewart", "Henry Fonda", "Gregory Peck", "Spencer Tracy"]', 2, 'Attica Finche hrál Gregory Peck a za roli získal Oscara.', 1, 'text', null),
  (3, 1, 'easy', 'Jak se jmenuje otec Simby ve Lvím králi?', '["Mufasa", "Scar", "Rafiki", "Timon"]', 0, 'Simbův otec, král Mufasa, zahyne po zradě svého bratra Scara.', 1, 'text', null),
  (3, 2, 'easy', 'Jaké zvíře je Nemo?', '["mořský koník", "klaun očkatý", "žralok", "tuňák"]', 1, 'Nemo je klaun očkatý, oranžová rybka s bílými pruhy.', 1, 'text', null),
  (3, 3, 'easy', 'Kdo vytvořil Krtečka?', '["Jiří Trnka", "Adolf Born", "Hermína Týrlová", "Zdeněk Miler"]', 3, 'Krtečka vymyslel a nakreslil Zdeněk Miler, poprvé se objevil v roce 1957.', 1, 'text', null),
  (3, 4, 'easy', 'Jak se jmenuje sestra Elsy v Ledovém království?', '["Merida", "Anna", "Vaiana", "Rapunzel"]', 1, 'Elsinou mladší sestrou je princezna Anna.', 1, 'text', null),
  (3, 5, 'easy', 'Kdo je věrný společník Shreka?', '["Osel", "Perníček", "Kocour v botách", "Lord Farquaad"]', 0, 'Shrekovým upovídaným společníkem je Osel.', 1, 'text', null),
  (3, 6, 'hard', 'Které studio natočilo Sněhurku a sedm trpaslíků (1937)?', '["Warner Bros.", "Walt Disney", "MGM", "Fleischer Studios"]', 1, 'První celovečerní animovaný film vznikl ve studiu Walt Disney.', 1, 'text', null),
  (3, 7, 'hard', 'Kdo namluvil v originále Woodyho v Toy Story?', '["Tim Allen", "Billy Crystal", "Tom Hanks", "Robin Williams"]', 2, 'Woodyho v originále mluví Tom Hanks; Buzze Rakeťáka Tim Allen.', 1, 'text', null),
  (3, 8, 'hard', 'Kdo režíroval japonský animovaný film Cesta do fantazie?', '["Mamoru Hosoda", "Makoto Šinkai", "Satoshi Kon", "Hajao Mijazaki"]', 3, 'Cestu do fantazie natočil Hajao Mijazaki ze studia Ghibli.', 1, 'text', null),
  (3, 9, 'hard', 'Ve kterém roce vznikl první celovečerní animovaný film Disneyho?', '["1940", "1937", "1942", "1934"]', 1, 'Sněhurka a sedm trpaslíků měla premiéru v roce 1937.', 1, 'text', null),
  (3, 10, 'hard', 'Kdo složil hudbu k filmu Kráska a zvíře (1991)?', '["Hans Zimmer", "Randy Newman", "Danny Elfman", "Alan Menken"]', 3, 'Hudbu a písně složil Alan Menken, texty napsal Howard Ashman.', 1, 'text', null),
  (3, 11, 'hard', 'Jak se jmenuje český animovaný film Jiřího Trnky z roku 1949 o císaři?', '["Staré pověsti české", "Bajaja", "Císařův slavík", "Špalíček"]', 2, 'Císařův slavík je Trnkova adaptace Andersenovy pohádky z roku 1949.', 1, 'text', null),
  (3, 12, 'hard', 'Který herec propůjčil v originále hlas lordu Farquaadovi ve Shrekovi?', '["Alan Rickman", "Jeremy Irons", "John Lithgow", "Tim Curry"]', 2, 'Záporáka lorda Farquaada v originále namluvil John Lithgow.', 1, 'text', null),
  (3, 13, 'hard', 'Který animovaný film jako první získal nominaci na Oscara za nejlepší film (1991)?', '["Lví král", "Aladin", "Malá mořská víla", "Kráska a zvíře"]', 3, 'Kráska a zvíře byla prvním animovaným filmem nominovaným na Oscara za nejlepší film.', 1, 'text', null),
  (3, 14, 'hard', 'Kdo vytvořil postavu Ferdy Mravence?', '["Ondřej Sekora", "Josef Lada", "Adolf Born", "Zdeněk Miler"]', 0, 'Ferdu Mravence vytvořil spisovatel a ilustrátor Ondřej Sekora.', 1, 'text', null),
  (3, 15, 'hard', 'Které studio stojí za filmem Wallace a Gromit: Prokletí králíkodlaka?', '["Pixar", "Laika", "Aardman", "DreamWorks"]', 2, 'Wallace a Gromit vznikají v britském studiu Aardman technikou stop motion.', 1, 'text', null),
  (4, 1, 'easy', 'Ve kterém městě se KVIFF koná?', '["Mariánské Lázně", "Františkovy Lázně", "Karlovy Vary", "Luhačovice"]', 2, 'Festival se koná v Karlových Varech; úplně první ročník 1946 hostily Mariánské Lázně.', 1, 'text', null),
  (4, 2, 'easy', 'Jak se jmenuje hlavní cena festivalu?', '["Zlatý medvěd", "Křišťálový glóbus", "Zlatá palma", "Stříbrný lev"]', 1, 'Hlavní cenou je Křišťálový glóbus, udělovaný od roku 1948.', 1, 'text', null),
  (4, 3, 'easy', 'V jakém ročním období se festival obvykle koná?', '["na jaře", "v létě", "na podzim", "v zimě"]', 1, 'KVIFF probíhá tradičně začátkem léta, na přelomu června a července.', 1, 'text', null),
  (4, 4, 'easy', 'Který hotel je centrem festivalu?', '["Grandhotel Pupp", "Hotel Imperial", "Hotel Richmond", "Hotel Thermal"]', 3, 'Centrem festivalu je Hotel Thermal s Velkým sálem.', 1, 'text', null),
  (4, 5, 'easy', 'Co znamená zkratka KVIFF?', '["Karlovy Vary International Film Festival", "Karlovarský festival filmových fanoušků", "Klub varských filmových tvůrců", "Karlovy Vary Independent Film Forum"]', 0, 'KVIFF = Karlovy Vary International Film Festival.', 1, 'text', null),
  (4, 6, 'hard', 'Ve kterém roce se konal první ročník festivalu?', '["1948", "1950", "1946", "1956"]', 2, 'První ročník proběhl v roce 1946, soutěžní je festival od roku 1948.', 1, 'text', null),
  (4, 7, 'hard', 'Který film získal první Křišťálový glóbus v roce 1948?', '["Pád Berlína", "Poslední etapa", "Rozmarné léto", "Obžalovaný"]', 1, 'První glóbus získal polský film Poslední etapa (Ostatni etap) Wandy Jakubowské.', 1, 'text', null),
  (4, 8, 'hard', 'Který československý film vyhrál hlavní cenu v roce 1968?', '["Rozmarné léto", "Ostře sledované vlaky", "Sedmikrásky", "Hoří, má panenko"]', 0, 'V roce 1968 zvítězilo Rozmarné léto Jiřího Menzela.', 1, 'text', null),
  (4, 9, 'hard', 'Který český film získal Křišťálový glóbus v roce 2017?', '["Masaryk", "Po strništi bos", "Křižáček", "Bába z ledu"]', 2, 'V roce 2017 vyhrál Křižáček Václava Kadrnky.', 1, 'text', null),
  (4, 10, 'hard', 'Kdo režíroval vítězný film roku 2025 Raději zešílet v divočině?', '["Jiří Mádl", "Miro Remo", "Ondřej Provazník", "Adam Martinec"]', 1, 'Vítězný film 59. ročníku natočil slovenský dokumentarista Miro Remo.', 1, 'text', null),
  (4, 11, 'hard', 'Který film vyhrál 60. ročník KVIFF v roce 2026?', '["Sbormistr", "Mord", "Vlny", "Padlé ovoce"]', 3, 'Jubilejní 60. ročník vyhrálo myanmarsko-česko-francouzské drama Padlé ovoce.', 1, 'text', null),
  (4, 12, 'hard', 'Kdo režíroval vítězné Padlé ovoce (2026)?', '["Mark Cousins", "Stephan Komandarev", "Aung Phyoe", "Radu Jude"]', 2, 'Padlé ovoce je celovečerní debut myanmarského režiséra Aunga Phyoea.', 1, 'text', null),
  (4, 13, 'hard', 'Která karlovarská sklárna vyrábí sošku Křišťálového glóbu?', '["Moser", "Crystalex", "Rückl", "Bomma"]', 0, 'Sošky od roku 2000 vyrábí karlovarská sklárna Moser.', 1, 'text', null),
  (4, 14, 'hard', 'Do které kategorie FIAPF festival patří?', '["A", "B", "C", "D"]', 0, 'KVIFF je soutěžní festival nejvyšší kategorie A federace FIAPF.', 1, 'text', null),
  (4, 15, 'hard', 'Který film vyhrál KVIFF v roce 2024?', '["Lekce Blagy", "Raději zešílet v divočině", "Otec", "Náhlý záblesk hlubších věcí"]', 3, 'V roce 2024 zvítězil dokument Marka Cousinse Náhlý záblesk hlubších věcí.', 1, 'text', null),
  (5, 1, 'easy', 'Z jakého filmu je melodie, která právě zní z plátna?', '["Pán prstenů", "Harry Potter a Kámen mudrců", "Letopisy Narnie", "Fantastická zvířata"]', 1, 'Znělo Hedvigino téma Johna Williamse z Harryho Pottera.', 3, 'audio', 'assets/media/melodie-01.mp3'),
  (5, 2, 'easy', 'Z jakého filmu je melodie, která právě zní z plátna?', '["Star Trek", "Avatar", "Star Wars", "Duna"]', 2, 'Zněl slavný Main Title Johna Williamse z Hvězdných válek.', 3, 'audio', 'assets/media/melodie-04.mp3'),
  (5, 3, 'easy', 'Ze kterého filmu je píseň, která právě zní z plátna?', '["Pearl Harbor", "Titanic", "Armageddon", "Pretty Woman"]', 1, 'Zněla My Heart Will Go On od Céline Dion z Titanicu.', 3, 'audio', 'assets/media/melodie-03.mp3'),
  (5, 4, 'easy', 'Z jakého filmu je melodie, která právě zní z plátna?', '["Mission: Impossible", "James Bond", "Agent bez minulosti", "Rychle a zběsile"]', 1, 'Znělo ikonické James Bond Theme, neodmyslitelné od agenta 007.', 3, 'audio', 'assets/media/melodie-05.mp3'),
  (5, 5, 'easy', 'Z jaké pohádky je píseň, která právě zní z plátna?', '["Pyšná princezna", "Byl jednou jeden král…", "Princezna se zlatou hvězdou", "Tři oříšky pro Popelku"]', 3, 'Zněla píseň Kdepak, ty ptáčku, hnízdo máš Karla Svobody a Karla Gotta z Tří oříšků pro Popelku.', 3, 'audio', 'assets/media/melodie-06.mp3'),
  (5, 6, 'hard', 'Kdo složil melodii, kterou právě slyšíte?', '["Ennio Morricone", "John Williams", "Hans Zimmer", "Howard Shore"]', 0, 'Hlavní téma Hodného, zlého a ošklivého složil Ennio Morricone.', 3, 'audio', 'assets/media/melodie-07.mp3'),
  (5, 7, 'hard', 'Z jakého filmu je melodie, která právě zní z plátna?', '["Nedotknutelní", "Choristé", "Amélie z Montmartru", "Umělec"]', 2, 'Zněla La Valse d''Amélie Yanna Tiersena z Amélie z Montmartru.', 3, 'audio', 'assets/media/melodie-08.mp3'),
  (5, 8, 'hard', 'Kdo složil hudbu, kterou právě slyšíte?', '["Danny Elfman", "Thomas Newman", "James Horner", "Alan Silvestri"]', 1, 'Skladbu Dead Already z Americké krásy složil Thomas Newman.', 3, 'audio', 'assets/media/melodie-09.mp3'),
  (5, 9, 'hard', 'Z jakého filmu je melodie, která právě zní z plátna?', '["Schindlerův seznam", "Pianista", "Život je krásný", "Chlapec v pruhovaném pyžamu"]', 0, 'Znělo hlavní téma Johna Williamse ze Schindlerova seznamu, housle Itzhak Perlman.', 3, 'audio', 'assets/media/melodie-10.mp3'),
  (5, 10, 'hard', 'Kdo složil hudbu, kterou právě slyšíte?', '["Jóhann Jóhannsson", "Max Richter", "Hans Zimmer", "Ludovico Einaudi"]', 2, 'Hudbu k Interstellaru, včetně varhanní No Time for Caution, složil Hans Zimmer.', 3, 'audio', 'assets/media/melodie-11.mp3'),
  (5, 11, 'hard', 'Z jakého filmu je píseň, která právě zní z plátna?', '["Whiplash", "Mamma Mia!", "Pomáda", "La La Land"]', 3, 'Zněla City of Stars z muzikálu La La Land.', 3, 'audio', 'assets/media/melodie-12.mp3'),
  (5, 12, 'hard', 'Kdo složil hudbu, kterou právě slyšíte?', '["Vangelis", "Jean-Michel Jarre", "Tangerine Dream", "Giorgio Moroder"]', 0, 'Závěrečné titulky Blade Runnera doprovází hudba Vangelise.', 3, 'audio', 'assets/media/melodie-13.mp3'),
  (5, 13, 'hard', 'Z jakého filmu je melodie, která právě zní z plátna?', '["Muž z Acapulca", "Četník ze Saint Tropez", "Fantomas", "Růžový panter"]', 3, 'Znělo slavné saxofonové téma Henryho Manciniho z Růžového pantera.', 3, 'audio', 'assets/media/melodie-14.mp3'),
  (5, 14, 'hard', 'Kdo složil hudbu, kterou právě slyšíte?', '["David Lynch", "Trent Reznor", "Clint Mansell", "Angelo Badalamenti"]', 3, 'Hlavní téma Modrého sametu složil Angelo Badalamenti.', 3, 'audio', 'assets/media/melodie-15.mp3'),
  (5, 15, 'hard', 'Z jakého filmu je melodie, která právě zní z plátna?', '["Gauneři", "Jackie Brown", "Pulp Fiction", "Kill Bill"]', 2, 'Zněla Misirlou Dicka Dalea, úvodní skladba Pulp Fiction.', 3, 'audio', 'assets/media/melodie-16.mp3'),
  (6, 1, 'easy', 'Který film představuje trailer, který právě běží na plátně?', '["Avatar", "Star Wars", "Duna", "Matrix"]', 2, 'Běžel trailer Duny (2021) Denise Villeneuvea.', 1, 'video', 'https://www.youtube.com/embed/8g18jFHCLXk'),
  (6, 2, 'easy', 'Který film představuje trailer, který právě běží na plátně?', '["Obecná škola", "Pupendo", "Kolja", "Pelíšky"]', 3, 'Běžel trailer Pelíšků Jana Hřebejka.', 1, 'video', 'https://www.youtube.com/embed/CwQOncE8O6k'),
  (6, 3, 'easy', 'Který film představuje trailer, který právě běží na plátně?', '["Titanic", "Avatar", "Terminátor", "Jurský park"]', 3, 'Běžel trailer Jurského parku Stevena Spielberga.', 1, 'video', 'https://www.youtube.com/embed/_jKEqDKpJLw'),
  (6, 4, 'easy', 'Který film představuje trailer, který právě běží na plátně?', '["Pán prstenů", "Harry Potter a Kámen mudrců", "Letopisy Narnie", "Hobit"]', 1, 'Běžel trailer Harryho Pottera a Kamene mudrců.', 1, 'video', 'https://www.youtube.com/embed/l91Km49W9qI'),
  (6, 5, 'easy', 'Který film představuje trailer, který právě běží na plátně?', '["Madagaskar", "Doba ledová", "Lví král", "Shrek"]', 2, 'Běžel trailer původního animovaného Lvího krále (1994).', 1, 'video', 'https://www.youtube.com/embed/lFzVJEksoDY'),
  (6, 6, 'hard', 'Kdo režíroval film z traileru, který právě běžel na plátně?', '["Christopher Nolan", "Denis Villeneuve", "Ridley Scott", "Alfonso Cuarón"]', 0, 'Počátek natočil Christopher Nolan.', 1, 'video', 'https://www.youtube.com/embed/JE9z-gy4De4'),
  (6, 7, 'hard', 'Ve kterém roce měl film z traileru premiéru?', '["1979", "1982", "1984", "1986"]', 0, 'Vetřelec Ridleyho Scotta měl premiéru v roce 1979.', 1, 'video', 'https://www.youtube.com/embed/OjfRhwn-4fw'),
  (6, 8, 'hard', 'Kdo hrál hlavní roli ve filmu z traileru?', '["Robert De Niro", "Marlon Brando", "Al Pacino", "Jack Nicholson"]', 1, 'Dona Vita Corleoneho v Kmotrovi hrál Marlon Brando.', 1, 'video', 'https://www.youtube.com/embed/UaVTIH8mujA'),
  (6, 9, 'hard', 'Kdo režíroval film z traileru, který právě běžel na plátně?', '["Miloš Forman", "Jiří Menzel", "Věra Chytilová", "Jan Němec"]', 0, 'Hoří, má panenko natočil Miloš Forman.', 1, 'video', 'https://www.youtube.com/embed/GfJI4LzLBUw'),
  (6, 10, 'hard', 'Který skladatel napsal hudbu k filmu z traileru?', '["John Williams", "Hans Zimmer", "Howard Shore", "James Horner"]', 2, 'Hudbu k Pánu prstenů složil Howard Shore.', 1, 'video', 'https://www.youtube.com/embed/_nZdmwHrcnw'),
  (6, 11, 'hard', 'Ve kterém roce měl film z traileru premiéru?', '["1995", "1996", "1993", "1994"]', 3, 'Pulp Fiction Quentina Tarantina mělo premiéru v roce 1994.', 1, 'video', 'https://www.youtube.com/embed/tGpTpVyI_OQ'),
  (6, 12, 'hard', 'Kdo hrál hlavní ženskou roli ve filmu z traileru?', '["Jodie Foster", "Sigourney Weaver", "Linda Hamilton", "Carrie Fisher"]', 1, 'Ellen Ripleyovou ve Vetřelcích hrála Sigourney Weaver.', 1, 'video', 'https://www.youtube.com/embed/Ahi3JNdCD2U'),
  (6, 13, 'hard', 'Kdo režíroval film z traileru, který právě běžel na plátně?', '["Petr Zelenka", "Jan Hřebejk", "David Ondříček", "Saša Gedeon"]', 2, 'Samotáře natočil David Ondříček.', 1, 'video', 'https://www.youtube.com/embed/701Mcww1bUc'),
  (6, 14, 'hard', 'Která země je hlavní koprodukční zemí filmu z traileru?', '["Francie", "Německo", "Itálie", "Velká Británie"]', 3, 'Trainspotting je britský film Dannyho Boyla.', 1, 'video', 'https://www.youtube.com/embed/KhGT6itWByA'),
  (6, 15, 'hard', 'Kdo byl kameramanem filmu z traileru?', '["Roger Deakins", "Hoyte van Hoytema", "Emmanuel Lubezki", "Wally Pfister"]', 1, 'Interstellar natáčel kameraman Hoyte van Hoytema.', 1, 'video', 'https://www.youtube.com/embed/2LqzF5WauAw'),
  (7, 1, 'easy', 'Z jakého filmu pochází fotografie na plátně?', '["Titanic", "Avatar", "Gladiátor", "Statečné srdce"]', 0, 'Jack a Rose na přídi Titanicu — nejslavnější záběr filmu Jamese Camerona.', 1, 'image', 'assets/media/foto-04.jpg'),
  (7, 2, 'easy', 'Z jakého filmu pochází fotografie na plátně?', '["Harry Potter", "Pán prstenů", "Hobit", "Letopisy Narnie"]', 1, 'Frodo a Sam na cestě do Mordoru — Společenstvo Prstenu.', 1, 'image', 'assets/media/foto-05.jpg'),
  (7, 3, 'easy', 'Z jakého filmu pochází fotografie na plátně?', '["Kolja", "Pelíšky", "Obecná škola", "Pupendo"]', 1, 'Rodina Šebkových u vánočního stromku v Pelíšcích.', 1, 'image', 'assets/media/foto-06.jpg'),
  (7, 4, 'easy', 'Z jakého filmu pochází fotografie na plátně?', '["Star Wars", "Star Trek", "Strážci Galaxie", "Avatar"]', 0, 'Darth Vader, temný pán ze Star Wars.', 1, 'image', 'assets/media/foto-07.jpg'),
  (7, 5, 'easy', 'Z jakého filmu pochází fotografie na plátně?', '["Pyšná princezna", "Tři oříšky pro Popelku", "Princezna se zlatou hvězdou", "Byl jednou jeden král…"]', 1, 'Popelka Libuše Šafránkové na koni v zasněženém lese.', 1, 'image', 'assets/media/foto-08.jpg'),
  (7, 6, 'hard', 'Kdo je na fotografii v roli?', '["Josef Kemr jako děda Komárek", "Vladimír Menšík jako Bohouš", "Rudolf Hrušínský jako Kopfrkingl", "Jiří Sovák jako Kroupa"]', 2, 'Roman Kopfrkingl v podání Rudolfa Hrušínského ve Spalovači mrtvol.', 1, 'image', 'assets/media/foto-09.jpg'),
  (7, 7, 'hard', 'Z jakého filmu pochází fotografie na plátně?', '["O slavnosti a hostech", "Marketa Lazarová", "Sedmikrásky", "Údolí včel"]', 2, 'Marie I a Marie II, hrdinky Sedmikrásek Věry Chytilové.', 1, 'image', 'assets/media/foto-10.jpg'),
  (7, 8, 'hard', 'Kdo režíroval film na fotografii?', '["Alfred Hitchcock", "Billy Wilder", "John Ford", "Orson Welles"]', 3, 'Občana Kanea natočil jako svůj debut Orson Welles.', 1, 'image', 'assets/media/foto-11.jpg'),
  (7, 9, 'hard', 'Z jakého filmu pochází fotografie na plátně?', '["Solaris", "Blade Runner", "2001: Vesmírná odysea", "Vetřelec"]', 2, 'Záběr z Vesmírné odysey Stanleyho Kubricka.', 1, 'image', 'assets/media/foto-12.jpg'),
  (7, 10, 'hard', 'Kdo je herec na fotografii?', '["Takashi Shimura", "Tatsuya Nakadai", "Ken Takakura", "Toshiro Mifune"]', 3, 'Toshiro Mifune jako Kikuchiyo v Sedmi samurajích Akiry Kurosawy.', 1, 'image', 'assets/media/foto-13.jpg'),
  (7, 11, 'hard', 'Z jakého filmu pochází fotografie na plátně?', '["Ostře sledované vlaky", "Rozmarné léto", "Slavnosti sněženek", "Postřižiny"]', 0, 'Výpravčí elév Miloš Hrma z Ostře sledovaných vlaků.', 1, 'image', 'assets/media/foto-14.jpg'),
  (7, 12, 'hard', 'Kdo byl kameramanem filmu na fotografii?', '["Gunnar Fischer", "Sven Nykvist", "Vilmos Zsigmond", "László Kovács"]', 1, 'Personu Ingmara Bergmana natáčel jeho dvorní kameraman Sven Nykvist.', 1, 'image', 'assets/media/foto-15.jpg'),
  (7, 13, 'hard', 'Z jakého filmu pochází fotografie na plátně?', '["Sladký život", "Amarcord", "8½", "Silnice"]', 0, 'Anita Ekbergová ve fontáně di Trevi — Sladký život Federica Felliniho.', 1, 'image', 'assets/media/foto-16.jpg'),
  (7, 14, 'hard', 'Kdo režíroval film na fotografii?', '["Jiří Trnka", "Hermína Týrlová", "Karel Zeman", "Břetislav Pojar"]', 2, 'Vynález zkázy natočil průkopník trikového filmu Karel Zeman.', 1, 'image', 'assets/media/foto-17.jpg'),
  (7, 15, 'hard', 'Z jakého filmu pochází fotografie na plátně?', '["Kabinet doktora Caligariho", "Nosferatu", "M – vrah mezi námi", "Metropolis"]', 3, 'Robotická Maria z Metropolis Fritze Langa (1927).', 1, 'image', 'assets/media/foto-18.jpg'),
  (8, 1, 'easy', '🚢🧊💑 Který film skrývají emoji?', '["Avatar", "Titanic", "Piráti z Karibiku", "Dokonalá bouře"]', 1, 'Loď, ledovec a pár = Titanic.', 1, 'emoji', null),
  (8, 2, 'easy', '🦁👑🌅 Který film skrývají emoji?', '["Madagaskar", "Kniha džunglí", "Lví král", "Tarzan"]', 2, 'Lev s korunou při východu slunce = Lví král.', 1, 'emoji', null),
  (8, 3, 'easy', '🧙‍♂️⚡🏰 Který film skrývají emoji?', '["Harry Potter", "Pán prstenů", "Letopisy Narnie", "Hobit"]', 0, 'Čaroděj, blesk (jizva) a hrad (Bradavice) = Harry Potter.', 1, 'emoji', null),
  (8, 4, 'easy', '🕷️🧑‍🎓🏙️ Který film skrývají emoji?', '["Spider-Man", "Batman", "Superman", "Iron Man"]', 0, 'Pavouk, student a město = Spider-Man.', 1, 'emoji', null),
  (8, 5, 'easy', '👻🚫🏙️ Který film skrývají emoji?', '["Muži v černém", "Stranger Things", "Krotitelé duchů", "Beetlejuice"]', 2, 'Duch v zákazu = Krotitelé duchů.', 1, 'emoji', null),
  (8, 6, 'hard', '🐑🔇🔍 Který film skrývají emoji?', '["Sedm", "Zodiac", "Hra", "Mlčení jehňátek"]', 3, 'Jehňátka a ticho = Mlčení jehňátek.', 1, 'emoji', null),
  (8, 7, 'hard', '🚀🌌⏳👨‍👧 Který film skrývají emoji?', '["Interstellar", "Gravitace", "Marťan", "Příchozí"]', 0, 'Cesta vesmírem, čas a otec s dcerou = Interstellar.', 1, 'emoji', null),
  (8, 8, 'hard', '🎹🎹🚢🌊 Který film skrývají emoji?', '["Pianista", "Zář", "Titanic", "Legenda o 1900"]', 3, 'Pianista na lodi = Legenda o 1900.', 1, 'emoji', null),
  (8, 9, 'hard', '🧑‍🦰✂️🏡❄️ Který film skrývají emoji?', '["Sweeney Todd", "Karlík a továrna na čokoládu", "Střihoruký Edward", "Ospalá díra"]', 2, 'Mladík s nůžkami místo rukou = Střihoruký Edward.', 1, 'emoji', null),
  (8, 10, 'hard', '🐀👨‍🍳🇫🇷 Který film skrývají emoji?', '["Šéf", "Ratatouille", "Julie a Julia", "Koření života"]', 1, 'Krysa kuchařem v Paříži = Ratatouille.', 1, 'emoji', null),
  (8, 11, 'hard', '🧓🏠🎈🎈🎈 Který film skrývají emoji?', '["Coco", "Vzhůru do oblak", "Duše", "Luca"]', 1, 'Dědeček a dům na baloncích = Vzhůru do oblak.', 1, 'emoji', null),
  (8, 12, 'hard', '🕵️‍♂️🌧️🚬🏙️ Který film skrývají emoji?', '["Blade Runner", "Chinatown", "L.A. – Přísně tajné", "Maltézský sokol"]', 0, 'Detektiv v deštivém noirovém městě = Blade Runner.', 1, 'emoji', null),
  (8, 13, 'hard', '👩‍🚀🛰️💥🌍 Který film skrývají emoji?', '["Apollo 13", "První člověk", "Marťan", "Gravitace"]', 3, 'Astronautka a havárie stanice nad Zemí = Gravitace.', 1, 'emoji', null),
  (8, 14, 'hard', '🧔‍♂️🌊🏐🏝️ Který film skrývají emoji?', '["Pí a jeho život", "Ostrov", "Modrá laguna", "Trosečník"]', 3, 'Muž s volejbalovým míčem Wilsonem na ostrově = Trosečník.', 1, 'emoji', null),
  (8, 15, 'hard', '🦇🌃🚔 Který film skrývají emoji?', '["Joker", "Batman začíná", "Temný rytíř", "Sebevražedný oddíl"]', 2, 'Netopýr nad nočním Gothamem = Temný rytíř.', 1, 'emoji', null)
  ) v(theme_pos, position, difficulty, text, options, correct_index, explanation, points, media_type, media_url)
    on v.theme_pos = t.position
 where t.round_id = 1;

-- ---------- pojistka / kontrola po nasazení ----------
do $$
declare v_themes int; v_q int; v_bad int;
begin
  select count(*) into v_themes from public.kviz_themes where round_id = 1;
  if v_themes <> 8 then raise exception 'kviz_full120: kol 1 nemá 8 témat (má %)', v_themes; end if;
  select count(*) into v_q
    from public.kviz_questions q join public.kviz_themes t on t.id = q.theme_id
   where t.round_id = 1;
  if v_q <> 120 then raise exception 'kviz_full120: očekáváno 120 otázek, je %', v_q; end if;
  select count(*) into v_bad
    from public.kviz_questions q join public.kviz_themes t on t.id = q.theme_id
   where t.round_id = 1 and (
     (select count(*) from public.kviz_questions q2 where q2.theme_id = t.id) <> 15
     or q.correct_index not between 0 and 3
     or coalesce(trim(q.explanation), '') = ''
     or jsonb_array_length(q.options) <> 4
     or (t.is_melody and q.points <> 3)
     or (not t.is_melody and q.points <> 1)
     or (q.media_type in ('audio','video','image') and coalesce(q.media_url, '') = '')
     or (q.position <= 5 and q.difficulty <> 'easy')
     or (q.position > 5 and q.difficulty <> 'hard'));
  if v_bad > 0 then raise exception 'kviz_full120: % otázek nesplňuje pravidla', v_bad; end if;
end $$;

-- kontrolní výpis: počty otázek podle témat
select t.position, t.name, t.is_melody, count(q.id) as otazek,
       sum(q.points) as bodu_celkem
  from public.kviz_themes t
  left join public.kviz_questions q on q.theme_id = t.id
 where t.round_id = 1
 group by t.position, t.name, t.is_melody
 order by t.position;

commit;
