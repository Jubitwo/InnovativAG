# Innovativ AG – Webseite, Projektbereich und Verwaltung

Webseite der Innovativ AG am Walter Knoll Schulverbund: öffentliche Hauptseite, Bestellformular, passwortgeschützter Projektbereich für Schülerinnen und Schüler sowie Verwaltung für Lehrkräfte. Nutzbar auf Handy, Tablet und PC.

## Online öffnen

[jubitwo.github.io/InnovativAG](https://jubitwo.github.io/InnovativAG/)

## Seiten

| Datei | Für wen | Zweck |
|---|---|---|
| [index.html](./index.html) | alle | Hauptseite: Angebote, Arbeitsweise, Aktuelles, ausgewählte Projekte |
| [bestellung.html](./bestellung.html) | alle | Wunschzettel & Bestellung (öffnet eine vorbereitete E-Mail) |
| [impressum.html](./impressum.html) | alle | Impressum-Vermerk: eigenständige AG-Seite, verweist auf das Impressum der Schule |
| [projekte.html](./projekte.html) | AG-Mitglieder | Jahresplan ansehen und geplante Projekte anlegen; Projekte anlegen und bearbeiten: Team, Ablauf, Material & Kosten, Logbuch, Fotos & Links, Abschluss |
| [verwaltung.html](./verwaltung.html) | Lehrkräfte | Projekte, Jahresplanung, Bestellteile-Wiki, Mitgliederliste, Anwesenheit, Einnahmen & Ausgaben (mit Belegfoto und Excel-Export), Logo, Startseiten-Fotos, Preise und Texte, Passwörter, Lehrkräfte |

## Zugänge

- **Lehrkräfte:** Benutzername + Passwort (Verwaltung). Können jedes Projekt ohne Projektpasswort öffnen.
- **Schüler:** gemeinsames AG-Passwort für die Projektliste, dazu ein eigenes Passwort pro Projekt.
- **Außenstehende:** nur Hauptseite und Bestellformular.

## Einrichtung

Projektbereich und Verwaltung brauchen eine Supabase-Datenbank. Schritt-für-Schritt-Anleitung: [docs/EINRICHTUNG.md](./docs/EINRICHTUNG.md). Ohne Einrichtung laufen sie im Demo-Modus (Speicherung nur im eigenen Browser).

## Aufbau

- `assets/config.js` – Verbindung zur Datenbank (öffentliche Werte)
- `assets/iag.js` – gemeinsame Funktionen und Demo-Modus
- `assets/iag.css` – gemeinsames Design
- `supabase/setup.sql` – Tabellen und gesicherte Funktionen der Datenbank
- `images/` – Logos

## Dokumentation

- [Einrichtung der Datenbank](./docs/EINRICHTUNG.md)
- [Bestellformular: Felder, Ablauf, Datenschutzprüfung](./docs/README.md)
