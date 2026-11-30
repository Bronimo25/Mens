# Cyklus

Privat menstruationskalender. Samme opsætning som Indkøb og budgetoverblik: én `index.html` (ingen build),
klar til GitHub Pages, data i Supabase (projektet `budgetoverblik`, tabellerne `cycle_*`), login med samme konto.

**Data er private:** RLS kræver `user_id = auth.uid()` (og at e-mailen står i `allowed_users`), så andre i familien kan ikke se dine registreringer.

## Funktioner
- **Overblik:** cyklus-ring med dagens cyklusdag, fase (menstruation, follikelfase, frugtbar, ægløsning, lutealfase, forsinket) og nedtælling til næste menstruation (± usikkerhed)
- Hurtig registrering af dagens blødning med ét tryk (ingen, plet, let, middel, kraftig)
- Uge-strip med 3 dage før og efter i dag
- **Dagsregistrering:** blødning, smerter, humør, symptomer, temperatur og note
- **Kalender:** registreret blødning (farvet efter styrke), forventede menstruationer (stiplet), frugtbart vindue og ægløsning, prik ved noter/symptomer, swipe mellem måneder
- **Historik:** gns. cykluslængde og menstruationslængde, variation/regelmæssighed, søjle pr. cyklus med anslået ægløsning, "typisk menstruation" (blødning og smerte pr. dag) og hyppigste symptomer
- Hurtig indtastning af tidligere menstruationer (startdato + antal dage)
- Indstillinger: standard-cykluslængde, menstruationslængde og lutealfase (bruges indtil der er nok data), tema, CSV-eksport
- Lys/mørk tilstand, kan installeres på hjemmeskærmen (PWA), viser gemte data offline

## Sådan beregnes forudsigelsen
- En menstruation = sammenhængende dage med mindst let blødning (huller på op til 2 dage samles; pletblødning lige før/efter tæller med)
- Cykluslængde = gennemsnit af de seneste 6 cyklusser (15–60 dage); ellers standardværdien
- Næste menstruation = seneste start + gns. cykluslængde
- Ægløsning = næste start − lutealfase (standard 14 dage); frugtbart vindue = 5 dage før til 1 dag efter

Estimater — ikke prævention.

## Database
Se `supabase/schema.sql`.
