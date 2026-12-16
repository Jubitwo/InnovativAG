// =====================================================================
// Verbindung zur Datenbank (Supabase)
// =====================================================================
// Hier nach der Einrichtung die zwei Werte aus Supabase eintragen:
//   Supabase → Project Settings → API (bzw. „Data API“ / „API Keys“)
//   supabaseUrl: „Project URL“, z. B. "https://abcdefgh.supabase.co"
//   supabaseKey: der öffentliche Schlüssel („anon public“ oder „publishable“)
//
// Der öffentliche Schlüssel darf hier stehen – er erlaubt nur das, was in
// supabase/setup.sql ausdrücklich freigegeben ist. NIEMALS den
// „service_role“- oder „secret“-Schlüssel hier eintragen!
//
// Solange beide Werte leer sind, läuft die Seite im DEMO-MODUS:
// Alles wird nur im eigenen Browser gespeichert (zum Ausprobieren).
// =====================================================================
window.IAG_CONFIG = {
  supabaseUrl: "https://pxfrgrrdruhvadpwezex.supabase.co",
  supabaseKey: "sb_publishable_iW4TGz0vz86fb16yH_tIoA_eJAIYgbV"
};

// =====================================================================
// Impressum und Datenschutz (Pflicht für öffentliche Webseiten)
// Hier die Adressen der Seiten des Schulverbunds eintragen, z. B.
//   impressum: "https://www.beispiel-schule.de/impressum"
// Solange die Felder leer sind, werden die Links nicht angezeigt.
// =====================================================================
window.IAG_RECHTLICHES = {
  impressum: "impressum.html",                                      // eigene Seite mit Vermerk
  impressum_schule: "https://walterknollschulverbund.de/impressum/", // darauf bezieht sich impressum.html
  datenschutz: "https://walterknollschulverbund.de/datenschutz/"
};
