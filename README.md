# Cyklus

Privat menstruationskalender — [cyklus.bronimo.dk](https://cyklus.bronimo.dk). Samme opsætning som Indkøb og budgetoverblik: én `index.html` (ingen build),
klar til GitHub Pages, data i Supabase (projektet `budgetoverblik`, tabellerne `cycle_*`), login med samme konto.

**Adgang:** kun e-mails i `allowed_users` (Rune og Lærke) kan bruge appen. Første gang: skriv e-mail + ny adgangskode og tryk "Opret konto", bekræft via mailen og log ind.

**Data er private:** RLS kræver `user_id = auth.uid()` (og at e-mailen står i `allowed_users`), så andre i familien kan ikke se dine registreringer — medmindre du selv deler.

**Deling:** Under Indstillinger → *Del min cyklus* kan man give et familiemedlem læseadgang (fx Lærke → Rune). Modtageren åbner automatisk den delte cyklus, kan se kalender, forudsigelser, historik, symptomer, humør og noter, men kan ikke registrere eller ændre noget (kun SELECT i RLS). Man kan skifte til sin egen cyklus under Indstillinger → *Vis cyklus for*. Modtageren kan også slå **påmindelser om den delte cyklus** til og fra (Indstillinger → Påmindelser om …), med egne valg for hvornår — fx "🩸 Lærkes menstruation ventes om 2 dage". Påmindelserne stopper af sig selv, hvis delingen slås fra.

## Funktioner
- **Overblik:** cyklus-ring med dagens cyklusdag, fase (menstruation, follikelfase, frugtbar, ægløsning, lutealfase, forsinket) og nedtælling til næste menstruation (± usikkerhed)
- **De næste 7 dage:** forudsigelse af humør og symptomer ud fra egne mønstre — emoji for det mest sandsynlige humør, fordeling (godt/lavt/neutralt/træt), sikkerhed (●●●) og typiske symptomer, plus en opsummering ("Fra fredag plejer dit humør at være lavere …"). Tryk på en dag for detaljer. Kalenderen viser en lille emoji for forventet humør på kommende dage
- Hurtig registrering af dagens blødning med ét tryk (ingen, plet, let, middel, kraftig)
- Uge-strip med 3 dage før og efter i dag
- **Dagsregistrering:** blødning, smerter, humør, symptomer, temperatur og note
- **Kalender:** registreret blødning (farvet efter styrke), forventede menstruationer (stiplet), frugtbart vindue og ægløsning, prik ved noter/symptomer, swipe mellem måneder
- **Historik:** gns. cykluslængde og menstruationslængde, variation/regelmæssighed, søjle pr. cyklus med anslået ægløsning, "typisk menstruation" (blødning og smerte pr. dag) og hyppigste symptomer
- **Symptomer & humør (Historik):**
  - *Det ser vi i dine data* — automatiske indsigter, fx "Hovedpine kommer typisk på dag 25–27, i lutealfasen"
  - *Symptomer gennem cyklussen* — heatmap pr. symptom og cyklusdag med fasebånd (menstruation, follikel, ægløsning, luteal); tryk for detaljer
  - *Humør i hver fase* — fordeling af godt/lavt/neutralt/træt humør i hver af de 4 faser
  - *Dag for dag* — de seneste cyklusser side om side med blødning, symptomer og humør
- **Egne symptomer og humør:** Indstillinger → Registrering. Tilføj egne med ikon (vælg fra listen eller brug enhver emoji), omdøb, skift ikon, sortér og skjul standardvalg. Humør placeres i en gruppe (godt/lavt/neutralt/træt), som graferne bruger. Omdøbte symptomer rettes også i historikken
- Hurtig indtastning af tidligere menstruationer (startdato + antal dage)
- Indstillinger: standard-cykluslængde, menstruationslængde og lutealfase (bruges indtil der er nok data), tema, CSV-eksport
- **Push-påmindelser** (Indstillinger → Påmindelser): X dage før næste menstruation (1–7, standard 2), på den forventede dag, hvis den er forsinket (efter 3 og 7 dage) og når det frugtbare vindue starter. Valgfri diskret tekst på låseskærmen. Plus **"Husk at registrere"**: én påmindelse om dagen, hvis man ikke har registreret noget inden et selvvalgt klokkeslæt (standard 18:00, i kvarterer) — tryk på beskeden åbner dagens registrering. Viser de kommende påmindelser + testbesked
- Lys/mørk tilstand, kan installeres på hjemmeskærmen (PWA), viser gemte data offline. Registreringer uden net gemmes i en kø på telefonen og sendes, når der er forbindelse

## Sådan beregnes forudsigelsen
- En menstruation = sammenhængende dage med mindst let blødning (huller på op til 2 dage samles; pletblødning lige før/efter tæller med)
- Cykluslængde = gennemsnit af de seneste 6 cyklusser (15–60 dage); ellers standardværdien
- Næste menstruation = seneste start + gns. cykluslængde
- Ægløsning = næste start − lutealfase (standard 14 dage); frugtbart vindue = 5 dage før til 1 dag efter

**Humør-forudsigelse:** første halvdel af cyklussen sammenlignes med samme cyklusdag i tidligere cyklusser, anden halvdel med samme antal dage før næste menstruation (PMS følger næste start, ikke cykluslængden). Nabodage tæller halvt. Der vises kun en forudsigelse, når mindst 2 tidligere cyklusser har humør registreret omkring dagen.

Estimater — ikke prævention.

## Påmindelser — sådan virker det
pg_cron (`cyklus-push-daily`, kl. 07:05 UTC) kalder edge-funktionen `cyklus-push` med en hemmelig nøgle fra `cycle_push_cron`.
Funktionen beregner forudsigelsen på serveren (samme algoritme som appen) for hver bruger med tilmeldte telefoner og sender
dagens påmindelser. `cycle_push_log` sikrer, at hver påmindelse kun sendes én gang. VAPID-nøglerne deles med Indkøb. "Husk at registrere" tjekkes af `cyklus-push-tick` hvert kvarter.

## Database
Se `supabase/schema.sql` og `supabase/functions/cyklus-push`.
