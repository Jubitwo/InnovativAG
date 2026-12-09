# Einrichtung: Datenbank für Projektbereich und Verwaltung

Die Hauptseite und das Bestellformular funktionieren sofort. Der **Projektbereich** und die **Verwaltung** brauchen eine kleine Datenbank bei [Supabase](https://supabase.com) (kostenloser Tarif reicht). Solange keine Datenbank eingetragen ist, laufen die Seiten im **Demo-Modus**: Alles wird nur im eigenen Browser gespeichert und oben steht ein gelber Hinweis.

> **Hinweis:** Die Menünamen bei Supabase können sich mit der Zeit leicht ändern. Wenn ein Punkt anders heißt, nach dem sinngemäßen Begriff suchen.

## Vor dem Start: Datenschutz klären

Im Projektbereich werden Vornamen und Klassen von Schülerinnen und Schülern sowie Projektfotos gespeichert. Bitte vorher mit Schulleitung bzw. Datenschutzbeauftragter klären:

- ob die Nutzung von Supabase (Serverstandort Frankfurt, EU) erlaubt ist, ggf. mit Auftragsverarbeitungsvertrag (AVV/DPA) von Supabase,
- welche Angaben gespeichert werden dürfen (vorgesehen: nur Vorname + Klasse),
- ob Projektfotos mit Personen erlaubt sind.

## Schritt 1: Supabase-Projekt anlegen

1. Auf supabase.com ein Konto anlegen (am besten mit der dienstlichen E-Mail).
2. **New project** → Name z. B. `innovativ-ag`.
3. **Region: Central EU (Frankfurt)** wählen.
4. Ein sicheres Datenbank-Passwort vergeben und sicher aufbewahren (wird für die Seite nicht gebraucht).

## Schritt 2: Datenbank einrichten

1. Links **SQL Editor** öffnen → **New query**.
2. Den gesamten Inhalt von [`supabase/setup.sql`](../supabase/setup.sql) einfügen → **Run**.
   Es sollte „Success“ erscheinen. Die Datei darf später erneut ausgeführt werden (z. B. nach Updates), vorhandene Daten bleiben erhalten.
3. Eine **neue** Abfrage öffnen und diese Zeile anpassen und ausführen:

   ```sql
   select public.iag_ersteinrichtung('Herr Bickel', 'bickel', 'MeinLehrkraftPasswort', 'AG-Passwort-fuer-Schueler');
   ```

   - 1. Wert: angezeigter Name
   - 2. Wert: Benutzername für die Verwaltung
   - 3. Wert: Lehrkraft-Passwort (mind. 8 Zeichen)
   - 4. Wert: gemeinsames AG-Passwort für Schüler (mind. 4 Zeichen)

   Tipp: Danach beide Passwörter in der Verwaltung noch einmal ändern, damit sie nicht im Verlauf des SQL-Editors stehen.

## Schritt 3: Webseite mit der Datenbank verbinden

1. In Supabase **Project Settings → API** (bzw. „Data API“ / „API Keys“) öffnen.
2. Kopieren:
   - **Project URL** (z. B. `https://abcdefgh.supabase.co`)
   - den **öffentlichen** Schlüssel: „anon public“ oder „publishable“
3. Im Repository die Datei [`assets/config.js`](../assets/config.js) öffnen und beide Werte eintragen.

> ⚠️ **Niemals** den Schlüssel „service_role“ oder „secret“ eintragen. Der öffentliche Schlüssel darf in der Seite stehen: Er erlaubt nur die Funktionen, die in `setup.sql` ausdrücklich freigegeben sind.

## Schritt 4: Testen

1. `verwaltung.html` öffnen → mit Benutzername und Passwort anmelden.
2. Unter „Startseite & Logo“ ein Logo hochladen und die Texte prüfen.
3. `projekte.html` mit dem AG-Passwort öffnen, ein Testprojekt anlegen, auf einem zweiten Gerät öffnen.
4. Testprojekt in der Verwaltung wieder löschen.

## Wichtige Hinweise

- **Inaktivität:** Kostenlose Supabase-Projekte werden nach längerer Nichtnutzung (derzeit ca. 1 Woche) pausiert, z. B. in den Ferien. Dann im Supabase-Dashboard auf „Restore“ klicken. Daten gehen dabei nicht verloren.
- **Speicher:** Fotos werden auf ca. 1280 px verkleinert (meist 150–400 KB). Max. 20 Fotos pro Projekt. Der kostenlose Tarif bietet 500 MB Datenbank – das reicht für sehr viele Projekte.
- **Sicherung:** Zum Schuljahresende lohnt sich eine Projektmappe per „Drucken / als PDF“ für wichtige Projekte.
- **Sperre:** Nach zu vielen falschen Passwörtern wird die Anmeldung für 15 Minuten gesperrt (AG-Passwort 30, Projekt/Lehrkraft 10 Versuche).

## Wie die Sicherheit funktioniert

- Die Tabellen sind von außen gesperrt (Row Level Security ohne Freigaben, Rechte entzogen).
- Die Seite ruft nur bestimmte Datenbank-Funktionen auf. Jede prüft selbst Passwort bzw. Anmeldung.
- Passwörter werden nur als bcrypt-Hash gespeichert.
- Nach der Anmeldung gibt es ein zufälliges Sitzungs-Token (Schüler 12 h, Lehrkräfte 8 h, Projektzugang 12 h). Es liegt nur im aktuellen Browser-Tab.
- Speichern zwei Personen gleichzeitig, wird nichts überschrieben: Die zweite Person bekommt einen Hinweis und lädt neu.
