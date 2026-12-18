# Filmový kvíz — veřejná webová verze

Veřejný web kvízu pro Kino Čas & Kino Drahomíra. **Žádná aplikace, žádný účet:**
soutěžící tým otevře odkaz v prohlížeči mobilu, přihlásí se a odpovídá.
Marian na PC otevře tentýž web — pohled **Plátno** na projektor a **Správu** (kód 1950).

- Plánovaná veřejná adresa: **https://marianstycha.github.io/filmovy-kviz-web/**
- Frontend: statické soubory v tomto adresáři (GitHub Pages, účet kin `Marianstycha`,
  samostatný repozitář `filmovy-kviz-web` — nesouvisí s repem appky kin).
- Databáze: Supabase projekt pokladní správy kin (Lovable Cloud) — vlastní tabulky
  `kviz_*` a RPC funkce, frontend používá jen publishable klíč (`config.js`).
  Žádný tajný/service klíč ve frontendu ani v repu není a nesmí být.

## Stav (18. 12. 2026)

Hotové a ověřené lokálně: celý frontend (tým / plátno / správa), SQL skript
(tabulky + RPC + ukázkové kolo 8 témat × 3 otázky s ověřenými médii), QR kód
na veřejnou adresu (dekódováním ověřeno, že míří správně) v `~/workspace/kviz-qr-web/`.

**Zbývají 2 nasazovací kroky, které potřebují přihlášení Mariana** (tady v prostředí
není ani GitHub login, ani SQL přístup do Lovable Cloud — publishable klíč SQL neumí,
ověřeno: „Secret API key required"):

### Krok 1 — databáze (dělá Marian / Astro přes jeho Lovable projekt)
1. Otevřít projekt pokladní správy „Kino Drahomíra & Čas" v Lovable (příp. SQL editor
   jeho Supabase) a spustit **celý** soubor `sql/kviz_schema.sql`.
2. Skript je idempotentní: založí tabulky `kviz_rounds/themes/questions/teams/answers/standings`,
   RPC funkce a vloží ukázkové kolo (19. 12. 2026 19:30 Kino Drahomíra,
   přihlašování otevřené). Existující data pokladny nemění.
3. Ověření: po spuštění stránka přestane hlásit „Databáze kvízu zatím není nasazená".

### Krok 2 — zveřejnění webu (účet Marianstycha)
1. Na GitHubu (účet **Marianstycha** — nikdy M-Pack) založit nový veřejný repozitář
   `filmovy-kviz-web`.
2. Nahrát obsah tohoto adresáře (`index.html`, `config.js`, `assets/`, bez `sql/` nevadí,
   ale může zůstat) — nebo `git push` z tohoto připraveného adresáře.
3. Settings → Pages → Source: větev `main`, kořen `/`. Po chvíli běží adresa výše.
4. Ověření: otevřít adresu v anonymním okně — musí jít přihlásit tým bez jakéhokoli účtu.

## Jak se používá

- **Tým:** otevře adresu (QR kód) → záložka „Jsem tým" → vyplní název týmu a kontakt →
  při otázce kliká A/B/C/D. Odpověď se zamkne, správnost se ukáže až po celém tématu.
- **Marian — plátno:** na PC otevře adresu → „Plátno (PC)" → kód **1950** → ovládá večer
  tlačítky nebo klávesnicí (F = celá obrazovka, mezerník/Enter/→ = další krok).
  Na plátně běží otázka, média (melodie/trailery/fotky), odpočet a kdo už odpověděl.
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
