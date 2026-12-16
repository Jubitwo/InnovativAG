/* Innovativ AG – gemeinsame Funktionen für alle Seiten
 * - api(): Aufrufe an die Datenbank (Supabase) oder an den Demo-Speicher
 * - Hilfsfunktionen: Anmelde-Token, sichere Textausgabe, Bild verkleinern
 */
(function () {
  "use strict";

  const CFG = window.IAG_CONFIG || {};
  const DEMO = !CFG.supabaseUrl || !CFG.supabaseKey;

  const FEHLER = {
    FALSCHES_PASSWORT: "Das Passwort stimmt nicht.",
    ZU_VIELE_VERSUCHE: "Zu viele falsche Versuche. Bitte in 15 Minuten noch einmal probieren.",
    NICHT_EINGERICHTET: "Das AG-Passwort ist noch nicht eingerichtet. Bitte bei der Lehrkraft melden.",
    NICHT_ANGEMELDET: "Deine Anmeldung ist abgelaufen. Bitte neu anmelden.",
    PROJEKT_GESPERRT: "Bitte das Projekt mit dem Passwort neu öffnen.",
    PROJEKT_FEHLT: "Dieses Projekt gibt es nicht (mehr).",
    KONFLIKT: "Jemand anderes hat das Projekt inzwischen gespeichert.",
    PASSWORT_ZU_KURZ: "Das Passwort ist zu kurz.",
    TITEL_UNGUELTIG: "Bitte einen Projekttitel mit mindestens 2 Zeichen eingeben.",
    NETZWERK: "Keine Verbindung zur Datenbank. Bitte Internetverbindung prüfen."
  };

  function fehler(code, hinweis) {
    const e = new Error(hinweis || FEHLER[code] || code);
    e.code = code;
    return e;
  }

  // ---------------------------------------------------------------
  // Datenbank-Aufruf
  // ---------------------------------------------------------------
  async function api(fn, args) {
    let res;
    if (DEMO) {
      res = Demo.call(fn, args || {});
    } else {
      let r;
      try {
        const headers = { "Content-Type": "application/json", apikey: CFG.supabaseKey };
        if (CFG.supabaseKey.startsWith("eyJ")) headers.Authorization = "Bearer " + CFG.supabaseKey;
        r = await fetch(CFG.supabaseUrl.replace(/\/$/, "") + "/rest/v1/rpc/" + fn, {
          method: "POST", headers, body: JSON.stringify(args || {})
        });
      } catch (e) {
        throw fehler("NETZWERK");
      }
      const text = await r.text();
      let data = null;
      try { data = text ? JSON.parse(text) : null; } catch (e) { data = null; }
      if (!r.ok) {
        const code = (data && data.message) || "FEHLER_" + r.status;
        throw fehler(code, data && data.hint);
      }
      res = data;
    }
    if (res && typeof res === "object" && !Array.isArray(res) && res.fehler) throw fehler(res.fehler);
    return res;
  }

  // ---------------------------------------------------------------
  // Anmeldung (nur für diesen Browser-Tab; endet beim Schließen)
  // ---------------------------------------------------------------
  const KEY = "iag-sitzung";
  const sitzung = {
    get() { try { return JSON.parse(sessionStorage.getItem(KEY)) || null; } catch (e) { return null; } },
    set(s) { sessionStorage.setItem(KEY, JSON.stringify(s)); },
    clear() { sessionStorage.removeItem(KEY); sessionStorage.removeItem("iag-zugaenge"); }
  };
  const zugaenge = {
    all() { try { return JSON.parse(sessionStorage.getItem("iag-zugaenge")) || {}; } catch (e) { return {}; } },
    get(id) { return this.all()[id] || null; },
    set(id, z) { const a = this.all(); a[id] = z; sessionStorage.setItem("iag-zugaenge", JSON.stringify(a)); },
    del(id) { const a = this.all(); delete a[id]; sessionStorage.setItem("iag-zugaenge", JSON.stringify(a)); }
  };

  // ---------------------------------------------------------------
  // Hilfen
  // ---------------------------------------------------------------
  function esc(s) {
    return String(s == null ? "" : s).replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
  }
  function sichereUrl(u) {
    u = String(u || "").trim();
    if (!u) return "";
    if (!/^https?:\/\//i.test(u)) u = "https://" + u;
    try { const x = new URL(u); return (x.protocol === "http:" || x.protocol === "https:") ? x.href : ""; } catch (e) { return ""; }
  }
  function datum(iso) {
    if (!iso) return "";
    const d = new Date(iso);
    return isNaN(d) ? "" : d.toLocaleDateString("de-DE", { day: "2-digit", month: "2-digit", year: "numeric" });
  }
  function uid() {
    return (crypto.randomUUID ? crypto.randomUUID() : Date.now().toString(36) + Math.random().toString(36).slice(2));
  }
  const STATUS = [
    { id: "idee", name: "Idee" },
    { id: "planung", name: "Planung" },
    { id: "umsetzung", name: "Umsetzung" },
    { id: "abschluss", name: "Abschluss" }
  ];
  const BEREICHE = ["3D-Druck", "3D-Modellierung", "Lasercutting", "Lasergravur", "Drohnenflug", "Film & Video", "Schülerfirma / Auftrag", "Sonstiges"];
  function statusName(id) { const s = STATUS.find(x => x.id === id); return s ? s.name : id; }

  // Bild auf dem Gerät verkleinern, bevor es hochgeladen wird
  function dateiLesen(file) {
    return new Promise((ok, nein) => {
      const r = new FileReader();
      r.onload = () => ok(r.result);
      r.onerror = () => nein(new Error("Die Datei konnte nicht gelesen werden."));
      r.readAsDataURL(file);
    });
  }
  async function bildVerkleinern(file, max, typ, qualitaet) {
    if (!file || !/^image\//.test(file.type)) throw new Error("Bitte eine Bilddatei auswählen.");
    const src = await dateiLesen(file);
    const img = await new Promise((ok, nein) => {
      const i = new Image();
      i.onload = () => ok(i);
      i.onerror = () => nein(new Error("Dieses Bildformat kann der Browser nicht öffnen. Bitte JPG oder PNG verwenden."));
      i.src = src;
    });
    const w0 = img.naturalWidth || img.width || max, h0 = img.naturalHeight || img.height || max;
    const f = Math.min(1, max / Math.max(w0, h0));
    const c = document.createElement("canvas");
    c.width = Math.max(1, Math.round(w0 * f));
    c.height = Math.max(1, Math.round(h0 * f));
    const ctx = c.getContext("2d");
    if (typ === "image/jpeg") { ctx.fillStyle = "#fff"; ctx.fillRect(0, 0, c.width, c.height); }
    ctx.drawImage(img, 0, 0, c.width, c.height);
    return c.toDataURL(typ, qualitaet);
  }
  async function logoVorbereiten(file) {
    if (file.type === "image/svg+xml" && file.size < 300000) return dateiLesen(file);
    const transparent = /png|webp|svg|gif/.test(file.type);
    let data = await bildVerkleinern(file, 600, transparent ? "image/png" : "image/jpeg", 0.9);
    if (data.length > 650000) data = await bildVerkleinern(file, 400, transparent ? "image/png" : "image/jpeg", 0.85);
    if (data.length > 650000) throw new Error("Das Logo ist zu groß. Bitte eine kleinere Datei verwenden.");
    return data;
  }

  // ---------------------------------------------------------------
  // Logo & Name aus den Einstellungen in die Seite übernehmen
  // ---------------------------------------------------------------
  let oeffentlichCache = null;
  async function oeffentlich(neu) {
    if (!oeffentlichCache || neu) oeffentlichCache = api("iag_oeffentlich").catch(() => ({ einstellungen: {}, projekte: [], offline: true }));
    return oeffentlichCache;
  }
  async function brandingAnwenden() {
    if (DEMO) {
      const b = document.createElement("div");
      b.className = "demo-banner";
      b.textContent = "Demo-Modus: Noch keine Datenbank verbunden – alles wird nur in diesem Browser gespeichert. (AG-Passwort: demo · Lehrkraft: lehrkraft / demo1234 · Beispielprojekt: 1234)";
      document.body.prepend(b);
    }
    const d = await oeffentlich();
    const e = d.einstellungen || {};
    if (e.logo) document.querySelectorAll("[data-iag-logo]").forEach(img => { img.src = e.logo; });
    if (e.ag_name) document.querySelectorAll("[data-iag-name]").forEach(el => { el.textContent = e.ag_name; });
    return d;
  }

  // ---------------------------------------------------------------
  // DEMO-Speicher (nur zum Ausprobieren ohne Datenbank)
  // Bildet dieselben Funktionen wie supabase/setup.sql nach.
  // ---------------------------------------------------------------
  const Demo = (function () {
    const LS = "iag-demo-v1";
    function start() {
      const pid = uid();
      return {
        einstellungen: {},
        ag_pw: "demo",
        lehrkraefte: [{ id: uid(), name: "Demo-Lehrkraft", benutzername: "lehrkraft", pw: "demo1234" }],
        sitzungen: {}, zugaenge: {}, bilder: [],
        projekte: [{
          id: pid, titel: "Beispiel: Schlüsselanhänger mit Schullogo", bereich: "Lasergravur", status: "planung",
          betreuung: "Demo-Lehrkraft", kurzbeschreibung: "Gravierte Holz-Schlüsselanhänger für den Weihnachtsmarkt.",
          daten: {
            team: [{ name: "Lena", klasse: "8a", rolle: "Grafik" }, { name: "Tom", klasse: "8b", rolle: "Laser bedienen" }],
            ziel: "50 Schlüsselanhänger aus Pappelsperrholz mit graviertem Schullogo.",
            auftrag: "Weihnachtsmarkt der Schule",
            ablauf: [
              { id: uid(), text: "Idee und Ziel aufschreiben", wer: "Alle", bis: "", erledigt: true },
              { id: uid(), text: "Entwurf als Vektorgrafik erstellen", wer: "Lena", bis: "", erledigt: false },
              { id: uid(), text: "Probestück lasern", wer: "Tom", bis: "", erledigt: false }
            ],
            material: [{ id: uid(), was: "Pappelsperrholz 3 mm", menge: "2 Platten", kosten: "8", status: "da" }],
            logbuch: [], links: [], reflexion: ""
          },
          titelbild_id: null, oeffentlich: false, archiviert: false, pw: "1234", version: 1,
          erstellt: new Date().toISOString(), geaendert: new Date().toISOString()
        }]
      };
    }
    function laden() { try { return JSON.parse(localStorage.getItem(LS)) || start(); } catch (e) { return start(); } }
    function sichern(s) {
      try { localStorage.setItem(LS, JSON.stringify(s)); }
      catch (e) { throw fehler("SPEICHER_VOLL", "Der Demo-Speicher dieses Browsers ist voll. Bitte Bilder löschen."); }
    }
    const rolle = (s, t) => (s.sitzungen[t] || {}).rolle || null;
    const lkName = (s, t) => ((s.lehrkraefte || []).find(l => l.id === (s.sitzungen[t] || {}).lk) || {}).name || "Lehrkraft";
    const nurLk = (s, t) => { if (rolle(s, t) !== "lehrkraft") throw fehler("NICHT_ANGEMELDET", "Bitte als Lehrkraft neu anmelden."); };
    const pruefPw = (p, n) => { if (!p || p.length < (n || 4)) throw fehler("PASSWORT_ZU_KURZ", "Das Passwort braucht mindestens " + (n || 4) + " Zeichen."); };
    const projAus = (s, z) => { const id = s.zugaenge[z]; if (!id || !s.projekte.find(p => p.id === id)) throw fehler("PROJEKT_GESPERRT"); return id; };
    const kurz = p => ({ id: p.id, titel: p.titel, bereich: p.bereich, status: p.status, betreuung: p.betreuung,
      kurzbeschreibung: p.kurzbeschreibung, team_anzahl: (p.daten.team || []).length,
      team: (p.daten.team || []).filter(t => t.name).map(t => t.name + (t.klasse ? " (" + t.klasse + ")" : "")), oeffentlich: p.oeffentlich,
      archiviert: p.archiviert, erstellt: p.erstellt, geaendert: p.geaendert });
    const neuerZugang = (s, id) => { const z = uid(); s.zugaenge[z] = id; return z; };

    const F = {
      iag_oeffentlich(a, s) {
        return { einstellungen: s.einstellungen, eingerichtet: true,
          projekte: s.projekte.filter(p => p.oeffentlich && !p.archiviert).map(p => ({
            titel: p.titel, bereich: p.bereich, status: p.status, kurzbeschreibung: p.kurzbeschreibung,
            bild: (s.bilder.find(b => b.id === p.titelbild_id && b.projekt_id === p.id) || {}).daten || null })) };
      },
      iag_ag_anmelden(a, s) {
        if (a.p_passwort !== s.ag_pw) return { fehler: "FALSCHES_PASSWORT" };
        const t = uid(); s.sitzungen[t] = { rolle: "ag" }; return { token: t, rolle: "ag" };
      },
      iag_lehrkraft_anmelden(a, s) {
        const l = s.lehrkraefte.find(x => x.benutzername.toLowerCase() === String(a.p_benutzername || "").trim().toLowerCase());
        if (!l || l.pw !== a.p_passwort) return { fehler: "FALSCHES_PASSWORT" };
        const t = uid(); s.sitzungen[t] = { rolle: "lehrkraft", lk: l.id }; return { token: t, rolle: "lehrkraft", name: l.name };
      },
      iag_abmelden(a, s) { delete s.sitzungen[a.p_token]; return { ok: true }; },
      iag_sitzung(a, s) {
        const x = s.sitzungen[a.p_token];
        return { rolle: x ? x.rolle : null, name: x && x.lk ? (s.lehrkraefte.find(l => l.id === x.lk) || {}).name : null };
      },
      iag_projekte_liste(a, s) {
        const r = rolle(s, a.p_token); if (!r) throw fehler("NICHT_ANGEMELDET");
        return s.projekte.filter(p => r === "lehrkraft" || !p.archiviert)
          .sort((x, y) => (x.archiviert - y.archiviert) || (y.geaendert > x.geaendert ? 1 : -1)).map(kurz);
      },
      iag_projekt_anlegen(a, s) {
        if (!rolle(s, a.p_token)) throw fehler("NICHT_ANGEMELDET");
        if (!a.p_titel || a.p_titel.trim().length < 2) throw fehler("TITEL_UNGUELTIG");
        pruefPw(a.p_passwort);
        const p = { id: uid(), titel: a.p_titel.trim(), bereich: a.p_bereich || "Sonstiges", status: "idee", betreuung: a.p_betreuung || "",
          kurzbeschreibung: "", daten: { team: [], ablauf: [], material: [], logbuch: [], links: [] }, titelbild_id: null,
          oeffentlich: false, archiviert: false, pw: a.p_passwort, version: 1, erstellt: new Date().toISOString(), geaendert: new Date().toISOString() };
        s.projekte.push(p);
        return { id: p.id, zugang: neuerZugang(s, p.id) };
      },
      iag_projekt_oeffnen(a, s) {
        const r = rolle(s, a.p_token); if (!r) throw fehler("NICHT_ANGEMELDET");
        const p = s.projekte.find(x => x.id === a.p_projekt && (r === "lehrkraft" || !x.archiviert));
        if (!p) throw fehler("PROJEKT_FEHLT");
        if (r !== "lehrkraft" && a.p_passwort !== p.pw) return { fehler: "FALSCHES_PASSWORT" };
        return { zugang: neuerZugang(s, p.id) };
      },
      iag_projekt_laden(a, s) {
        const id = projAus(s, a.p_zugang); const p = s.projekte.find(x => x.id === id);
        const { pw, ...rest } = p;
        return Object.assign(JSON.parse(JSON.stringify(rest)), { bilder: s.bilder.filter(b => b.projekt_id === id) });
      },
      iag_projekt_speichern(a, s) {
        const id = projAus(s, a.p_zugang); const p = s.projekte.find(x => x.id === id); const f = a.p_felder || {};
        if (p.version !== a.p_version) return { fehler: "KONFLIKT" };
        if (!f.titel || f.titel.trim().length < 2) throw fehler("TITEL_UNGUELTIG");
        Object.assign(p, { titel: f.titel.trim().slice(0, 120), bereich: f.bereich || "Sonstiges",
          status: STATUS.some(x => x.id === f.status) ? f.status : "idee", betreuung: f.betreuung || "",
          kurzbeschreibung: (f.kurzbeschreibung || "").slice(0, 400), daten: f.daten || {},
          titelbild_id: s.bilder.some(b => b.id === f.titelbild_id && b.projekt_id === id) ? f.titelbild_id : null,
          version: p.version + 1, geaendert: new Date().toISOString() });
        return { version: p.version };
      },
      iag_bild_hinzufuegen(a, s) {
        const id = projAus(s, a.p_zugang);
        if (s.bilder.filter(b => b.projekt_id === id).length >= 20) throw fehler("ZU_VIELE_BILDER", "Höchstens 20 Bilder pro Projekt.");
        const b = { id: uid(), projekt_id: id, daten: a.p_daten, beschriftung: a.p_beschriftung || "", erstellt: new Date().toISOString() };
        s.bilder.push(b); return { id: b.id };
      },
      iag_bild_loeschen(a, s) {
        const id = projAus(s, a.p_zugang);
        s.bilder = s.bilder.filter(b => !(b.id === a.p_bild && b.projekt_id === id));
        const p = s.projekte.find(x => x.id === id); if (p.titelbild_id === a.p_bild) p.titelbild_id = null;
        return { ok: true };
      },
      iag_projekt_passwort_aendern(a, s) {
        const id = projAus(s, a.p_zugang); pruefPw(a.p_neu); s.projekte.find(x => x.id === id).pw = a.p_neu; return { ok: true };
      },
      iag_v_einstellungen_setzen(a, s) { nurLk(s, a.p_token); Object.assign(s.einstellungen, a.p_werte); return { ok: true }; },
      iag_v_ag_passwort_setzen(a, s) {
        nurLk(s, a.p_token); pruefPw(a.p_neu); s.ag_pw = a.p_neu;
        Object.keys(s.sitzungen).forEach(t => { if (s.sitzungen[t].rolle === "ag") delete s.sitzungen[t]; });
        return { ok: true };
      },
      iag_v_projekt_setzen(a, s) {
        nurLk(s, a.p_token); const p = s.projekte.find(x => x.id === a.p_projekt);
        if (p) { if (a.p_archiviert != null) p.archiviert = a.p_archiviert; if (a.p_oeffentlich != null) p.oeffentlich = a.p_oeffentlich; }
        return { ok: true };
      },
      iag_v_projekt_passwort(a, s) {
        nurLk(s, a.p_token); pruefPw(a.p_neu); const p = s.projekte.find(x => x.id === a.p_projekt); if (p) p.pw = a.p_neu; return { ok: true };
      },
      iag_v_projekt_loeschen(a, s) {
        nurLk(s, a.p_token); s.projekte = s.projekte.filter(x => x.id !== a.p_projekt);
        s.bilder = s.bilder.filter(b => b.projekt_id !== a.p_projekt); return { ok: true };
      },
      iag_v_lehrkraefte(a, s) {
        nurLk(s, a.p_token); const ich = s.sitzungen[a.p_token].lk;
        return s.lehrkraefte.map(l => ({ id: l.id, name: l.name, benutzername: l.benutzername, ich: l.id === ich }));
      },
      iag_v_lehrkraft_anlegen(a, s) {
        nurLk(s, a.p_token); pruefPw(a.p_passwort, 8);
        if (!a.p_name || !a.p_benutzername || a.p_benutzername.trim().length < 3) throw fehler("ANGABEN_FEHLEN", "Name und Benutzername (mind. 3 Zeichen) angeben.");
        if (s.lehrkraefte.some(l => l.benutzername.toLowerCase() === a.p_benutzername.trim().toLowerCase())) throw fehler("BENUTZER_VORHANDEN", "Diesen Benutzernamen gibt es schon.");
        s.lehrkraefte.push({ id: uid(), name: a.p_name.trim(), benutzername: a.p_benutzername.trim(), pw: a.p_passwort }); return { ok: true };
      },
      iag_v_lehrkraft_passwort(a, s) {
        nurLk(s, a.p_token); pruefPw(a.p_neu, 8); const l = s.lehrkraefte.find(x => x.id === a.p_id); if (l) l.pw = a.p_neu; return { ok: true };
      },
      iag_v_mitglieder(a, s) {
        nurLk(s, a.p_token); s.mitglieder = s.mitglieder || [];
        return s.mitglieder.slice().sort((x, y) => (x.aktiv === y.aktiv ? 0 : x.aktiv ? -1 : 1) || x.klasse.localeCompare(y.klasse) || x.nachname.localeCompare(y.nachname));
      },
      iag_v_mitglied_speichern(a, s) {
        nurLk(s, a.p_token); s.mitglieder = s.mitglieder || []; const d = a.p_daten || {};
        if (!String(d.vorname || "").trim()) throw fehler("ANGABEN_FEHLEN", "Bitte mindestens den Vornamen eintragen.");
        const m = { vorname: d.vorname.trim(), nachname: (d.nachname || "").trim(), klasse: (d.klasse || "").trim(), rolle: (d.rolle || "").trim(),
          eintritt: d.eintritt || null, aktiv: d.aktiv !== false };
        if (a.p_id) { Object.assign(s.mitglieder.find(x => x.id === a.p_id) || {}, m); return { id: a.p_id }; }
        m.id = uid(); s.mitglieder.push(m); return { id: m.id };
      },
      iag_v_mitglied_loeschen(a, s) {
        nurLk(s, a.p_token); s.mitglieder = (s.mitglieder || []).filter(x => x.id !== a.p_id);
        s.anwesenheit = (s.anwesenheit || []).filter(x => x.mitglied_id !== a.p_id); return { ok: true };
      },
      iag_v_anwesenheit(a, s) {
        nurLk(s, a.p_token); const an = s.anwesenheit || [];
        return (s.mitglieder || []).map(m => ({ mitglied_id: m.id, vorname: m.vorname, nachname: m.nachname, klasse: m.klasse,
          status: (an.find(x => x.mitglied_id === m.id && x.datum === a.p_datum) || {}).status || null, aktiv: m.aktiv }))
          .filter(x => x.aktiv || x.status).map(({ aktiv, ...r }) => r);
      },
      iag_v_anwesenheit_setzen(a, s) {
        nurLk(s, a.p_token); s.anwesenheit = s.anwesenheit || []; let n = 0;
        (a.p_eintraege || []).forEach(e => {
          if (!e.status || s.anwesenheit.some(x => x.mitglied_id === e.mitglied_id && x.datum === a.p_datum)) return;
          s.anwesenheit.push({ datum: a.p_datum, mitglied_id: e.mitglied_id, status: e.status, erfasst_von: lkName(s, a.p_token), erfasst_am: new Date().toISOString() }); n++;
        });
        return { ok: true, neu: n };
      },
      iag_v_anwesenheit_eintragen(a, s) {
        nurLk(s, a.p_token); s.anwesenheit = s.anwesenheit || []; s.anw_log = s.anw_log || [];
        const m = (s.mitglieder || []).find(x => x.id === a.p_mitglied);
        if (!m) throw fehler("NICHT_GEFUNDEN", "Dieses Mitglied gibt es nicht mehr.");
        const i = s.anwesenheit.findIndex(x => x.mitglied_id === a.p_mitglied && x.datum === a.p_datum);
        const alt = i >= 0 ? s.anwesenheit[i].status : null, neu = a.p_status || null;
        if (alt === neu) return { ok: true };
        if (alt !== (a.p_alt || null)) throw fehler("KONFLIKT", "Dieser Eintrag wurde inzwischen von jemand anderem geändert. Die Tabelle wird neu geladen.");
        const lk = lkName(s, a.p_token), jetzt = new Date().toISOString();
        if (!alt) { s.anwesenheit.push({ datum: a.p_datum, mitglied_id: a.p_mitglied, status: neu, erfasst_von: lk, erfasst_am: jetzt }); return { ok: true }; }
        if (!a.p_bestaetigt) throw fehler("BESTAETIGUNG_NOETIG", "Ein bestehender Eintrag kann nur nach Bestätigung geändert werden.");
        if (neu) Object.assign(s.anwesenheit[i], { status: neu, erfasst_von: lk, erfasst_am: jetzt }); else s.anwesenheit.splice(i, 1);
        s.anw_log.unshift({ zeit: jetzt, lehrkraft: lk, datum: a.p_datum, mitglied: (m.vorname + " " + (m.nachname || "")).trim(), alt, neu });
        return { ok: true };
      },
      iag_v_anwesenheit_raster(a, s) {
        nurLk(s, a.p_token);
        return { mitglieder: (s.mitglieder || []).filter(m => m.aktiv).map(m => ({ id: m.id, vorname: m.vorname, nachname: m.nachname, klasse: m.klasse }))
            .sort((x, y) => (x.klasse || "").localeCompare(y.klasse || "") || (x.nachname || "").localeCompare(y.nachname || "")),
          eintraege: (s.anwesenheit || []).filter(x => x.datum >= a.p_von && x.datum <= a.p_bis) };
      },
      iag_v_anwesenheit_protokoll(a, s) { nurLk(s, a.p_token); return s.anw_log || []; },
      iag_v_anwesenheit_uebersicht(a, s) {
        nurLk(s, a.p_token); const an = s.anwesenheit || [];
        return { termine: [...new Set(an.map(x => x.datum))].sort().reverse(), eintraege: an,
          mitglieder: (s.mitglieder || []).map(m => ({ id: m.id, vorname: m.vorname, nachname: m.nachname, klasse: m.klasse, aktiv: m.aktiv,
            anwesend: an.filter(x => x.mitglied_id === m.id && x.status === "anwesend").length,
            entschuldigt: an.filter(x => x.mitglied_id === m.id && x.status === "entschuldigt").length,
            fehlt: an.filter(x => x.mitglied_id === m.id && x.status === "fehlt").length })) };
      },
      iag_v_finanzen(a, s) {
        nurLk(s, a.p_token);
        return (s.finanzen || []).slice().sort((x, y) => x.datum.localeCompare(y.datum) || x.erstellt.localeCompare(y.erstellt))
          .map(({ beleg, ...f }) => Object.assign(f, { hat_beleg: !!beleg, projekt: (s.projekte.find(p => p.id === f.projekt_id) || {}).titel || null }));
      },
      iag_v_finanz_speichern(a, s) {
        nurLk(s, a.p_token); s.finanzen = s.finanzen || []; const d = a.p_daten || {};
        const betrag = Math.round(parseFloat(d.betrag) * 100) / 100;
        if (!["einnahme", "ausgabe"].includes(d.art)) throw fehler("ANGABEN_FEHLEN", "Bitte Einnahme oder Ausgabe wählen.");
        if (!(betrag > 0)) throw fehler("BETRAG_UNGUELTIG", "Bitte einen Betrag größer als 0 eintragen.");
        if (!String(d.beschreibung || "").trim() || d.beschreibung.trim().length < 2) throw fehler("ANGABEN_FEHLEN", "Bitte eine Beschreibung eintragen.");
        const lk = s.lehrkraefte.find(l => l.id === s.sitzungen[a.p_token].lk) || {};
        const f = { datum: d.datum || new Date().toISOString().slice(0, 10), art: d.art, betrag, beschreibung: d.beschreibung.trim(),
          kategorie: (d.kategorie || "").trim(), projekt_id: d.projekt_id || null };
        if (a.p_id) { const alt = s.finanzen.find(x => x.id === a.p_id); Object.assign(alt, f); if ("beleg" in d) alt.beleg = d.beleg || null; return { id: a.p_id }; }
        Object.assign(f, { id: uid(), beleg: d.beleg || null, erfasst_von: lk.name || "", erstellt: new Date().toISOString() });
        s.finanzen.push(f); return { id: f.id };
      },
      iag_v_finanz_beleg(a, s) { nurLk(s, a.p_token); return { beleg: ((s.finanzen || []).find(x => x.id === a.p_id) || {}).beleg || null }; },
      iag_v_finanz_loeschen(a, s) { nurLk(s, a.p_token); s.finanzen = (s.finanzen || []).filter(x => x.id !== a.p_id); return { ok: true }; },
      iag_planung_liste(a, s) {
        if (!rolle(s, a.p_token)) throw fehler("NICHT_ANGEMELDET");
        return (s.planung || []).slice().sort((x, y) => x.start_monat.localeCompare(y.start_monat)).map(pl => {
          const p = s.projekte.find(x => x.id === pl.projekt_id);
          return Object.assign({}, pl, { projekt_id: p ? p.id : null, projekt_titel: p ? p.titel : null, projekt_status: p ? p.status : null, projekt_archiviert: p ? p.archiviert : null });
        });
      },
      iag_v_planung_speichern(a, s) {
        nurLk(s, a.p_token); s.planung = s.planung || []; const d = a.p_daten || {};
        if (!d.titel || d.titel.trim().length < 2) throw fehler("TITEL_UNGUELTIG", "Bitte einen Titel mit mindestens 2 Zeichen eintragen.");
        if (!/^\d{4}-\d{2}$/.test(d.start_monat || "")) throw fehler("ANGABEN_FEHLEN", "Bitte Start- und Endmonat wählen.");
        const start = d.start_monat + "-01", ende = (d.end_monat || d.start_monat) + "-01";
        if (ende < start) throw fehler("ANGABEN_FEHLEN", "Der Endmonat liegt vor dem Startmonat.");
        const pl = { titel: d.titel.trim(), bereich: d.bereich || "Sonstiges", beschreibung: d.beschreibung || "", start_monat: start, end_monat: ende };
        if (a.p_id) { Object.assign(s.planung.find(x => x.id === a.p_id), pl); return { id: a.p_id }; }
        pl.id = uid(); pl.projekt_id = null; s.planung.push(pl); return { id: pl.id };
      },
      iag_v_planung_loeschen(a, s) { nurLk(s, a.p_token); s.planung = (s.planung || []).filter(x => x.id !== a.p_id); return { ok: true }; },
      iag_planung_anlegen(a, s) {
        if (!rolle(s, a.p_token)) throw fehler("NICHT_ANGEMELDET");
        const pl = (s.planung || []).find(x => x.id === a.p_planung);
        if (!pl) throw fehler("PROJEKT_FEHLT");
        if (pl.projekt_id && s.projekte.some(p => p.id === pl.projekt_id)) throw fehler("BEREITS_ANGELEGT", "Für dieses Vorhaben wurde schon ein Projekt angelegt.");
        const r = F.iag_projekt_anlegen({ p_token: a.p_token, p_titel: pl.titel, p_bereich: pl.bereich, p_betreuung: "", p_passwort: a.p_passwort }, s);
        const p = s.projekte.find(x => x.id === r.id);
        p.kurzbeschreibung = pl.beschreibung;
        p.daten.team = (a.p_team || []).filter(t => (t.name || "").trim()).map(t => ({ name: t.name.trim(), klasse: (t.klasse || "").trim(), rolle: "" }));
        const e = new Date(pl.end_monat); e.setMonth(e.getMonth() + 1); e.setDate(0);
        p.daten.termin = pl.end_monat.slice(0, 8) + String(e.getDate()).padStart(2, "0");
        pl.projekt_id = p.id;
        return r;
      },
      iag_startseite_fotos(a, s) { return (s.fotos || []).map(({ id, daten, beschriftung }) => ({ id, daten, beschriftung })); },
      iag_v_foto_hinzufuegen(a, s) {
        nurLk(s, a.p_token); s.fotos = s.fotos || [];
        if (s.fotos.length >= 6) throw fehler("ZU_VIELE_BILDER", "Höchstens 6 Fotos auf der Startseite. Bitte erst eins löschen.");
        const f = { id: uid(), daten: a.p_daten, beschriftung: a.p_beschriftung || "" }; s.fotos.push(f); return { id: f.id };
      },
      iag_v_foto_loeschen(a, s) { nurLk(s, a.p_token); s.fotos = (s.fotos || []).filter(x => x.id !== a.p_id); return { ok: true }; },
      iag_v_wiki(a, s) { nurLk(s, a.p_token); return { geraete: (s.geraete || []).slice().sort((x, y) => x.name.localeCompare(y.name)), teile: (s.teile || []).slice().sort((x, y) => x.bezeichnung.localeCompare(y.bezeichnung)) }; },
      iag_v_geraet_speichern(a, s) {
        nurLk(s, a.p_token); s.geraete = s.geraete || []; const d = a.p_daten || {};
        if (!d.name || d.name.trim().length < 2) throw fehler("ANGABEN_FEHLEN", "Bitte einen Gerätenamen eintragen (z. B. 3D-Drucker Harald).");
        const g = { name: d.name.trim(), hersteller: d.hersteller || "", typ: d.typ || "", seriennummer: d.seriennummer || "", standort: d.standort || "", notiz: d.notiz || "" };
        if (a.p_id) { Object.assign(s.geraete.find(x => x.id === a.p_id), g); return { id: a.p_id }; }
        g.id = uid(); s.geraete.push(g); return { id: g.id };
      },
      iag_v_geraet_loeschen(a, s) {
        nurLk(s, a.p_token); s.geraete = (s.geraete || []).filter(x => x.id !== a.p_id);
        (s.teile || []).forEach(t => { if (t.geraet_id === a.p_id) t.geraet_id = null; }); return { ok: true };
      },
      iag_v_teil_speichern(a, s) {
        nurLk(s, a.p_token); s.teile = s.teile || []; const d = a.p_daten || {};
        if (!d.bezeichnung || d.bezeichnung.trim().length < 2) throw fehler("ANGABEN_FEHLEN", "Bitte eine Bezeichnung für das Teil eintragen.");
        const zahl = v => v === "" || v == null ? null : Number(String(v).replace(",", "."));
        const t = { geraet_id: d.geraet_id || null, bezeichnung: d.bezeichnung.trim(), artikelnummer: d.artikelnummer || "", haendler: d.haendler || "",
          link: d.link ? (/^https?:\/\//i.test(d.link) ? d.link : "https://" + d.link) : "", preis: zahl(d.preis), packung: d.packung || "",
          bestand: zahl(d.bestand), mindestbestand: zahl(d.mindestbestand), zuletzt_bestellt: d.zuletzt_bestellt || null, notiz: d.notiz || "" };
        if ([t.preis, t.bestand, t.mindestbestand].some(v => v !== null && isNaN(v))) throw fehler("ANGABEN_FEHLEN", "Bitte Preis, Bestand und Mindestbestand als Zahlen eintragen.");
        if (a.p_id) { Object.assign(s.teile.find(x => x.id === a.p_id), t); return { id: a.p_id }; }
        t.id = uid(); s.teile.push(t); return { id: t.id };
      },
      iag_v_teil_loeschen(a, s) { nurLk(s, a.p_token); s.teile = (s.teile || []).filter(x => x.id !== a.p_id); return { ok: true }; },
      iag_protokolle_liste(a, s) {
        if (!rolle(s, a.p_token)) throw fehler("NICHT_ANGEMELDET");
        return { regeln: s.einstellungen.regeln || null, protokolle: (s.protokolle || []).slice().sort((x, y) => y.datum.localeCompare(x.datum)) };
      },
      iag_protokoll_speichern(a, s) {
        if (!rolle(s, a.p_token)) throw fehler("NICHT_ANGEMELDET"); s.protokolle = s.protokolle || []; const d = a.p_daten || {};
        const pr = { datum: d.datum || new Date().toISOString().slice(0, 10), ziele: d.ziele || "", fortschritte: d.fortschritte || "", offen: d.offen || "",
          probleme: d.probleme || "", loesungen: d.loesungen || "", naechste: d.naechste || "", verfasst_von: d.verfasst_von || "", geaendert: new Date().toISOString() };
        if (a.p_id) { Object.assign(s.protokolle.find(x => x.id === a.p_id), pr); return { id: a.p_id }; }
        pr.id = uid(); s.protokolle.push(pr); return { id: pr.id };
      },
      iag_v_protokoll_loeschen(a, s) { nurLk(s, a.p_token); s.protokolle = (s.protokolle || []).filter(x => x.id !== a.p_id); return { ok: true }; },
      iag_v_konten(a, s) { nurLk(s, a.p_token); return (s.konten || []).slice().sort((x, y) => x.dienst.localeCompare(y.dienst)); },
      iag_v_konto_speichern(a, s) {
        nurLk(s, a.p_token); s.konten = s.konten || []; const d = a.p_daten || {};
        if (!d.dienst || d.dienst.trim().length < 2) throw fehler("ANGABEN_FEHLEN", "Bitte den Dienst eintragen (z. B. Bambu Lab).");
        const k = { dienst: d.dienst.trim(), login: d.login || "", link: d.link ? (/^https?:\/\//i.test(d.link) ? d.link : "https://" + d.link) : "", hinweis: d.hinweis || "" };
        if (a.p_id) { Object.assign(s.konten.find(x => x.id === a.p_id), k); return { id: a.p_id }; }
        k.id = uid(); s.konten.push(k); return { id: k.id };
      },
      iag_v_konto_loeschen(a, s) { nurLk(s, a.p_token); s.konten = (s.konten || []).filter(x => x.id !== a.p_id); return { ok: true }; },
      iag_v_lehrkraft_entfernen(a, s) {
        nurLk(s, a.p_token);
        if (s.sitzungen[a.p_token].lk === a.p_id) throw fehler("NICHT_SICH_SELBST", "Du kannst dich nicht selbst entfernen.");
        s.lehrkraefte = s.lehrkraefte.filter(x => x.id !== a.p_id); return { ok: true };
      }
    };
    return {
      call(fn, args) {
        if (!F[fn]) throw fehler("UNBEKANNT", "Unbekannte Funktion " + fn);
        const s = laden();
        const r = F[fn](args, s);
        sichern(s);
        return JSON.parse(JSON.stringify(r));
      }
    };
  })();

  // Impressum/Datenschutz-Links aus config.js einsetzen (nur wenn eingetragen)
  function rechtlichesAnwenden() {
    const R = window.IAG_RECHTLICHES || {};
    let gesetzt = false;
    document.querySelectorAll("[data-link]").forEach(a => {
      const wert = String(R[a.dataset.link] || "").trim();
      if (/^[\w-]+\.html$/.test(wert)) { a.href = wert; gesetzt = true; return; } // eigene Seite, gleicher Tab
      const u = sichereUrl(wert);
      if (u) { a.href = u; a.target = "_blank"; a.rel = "noopener"; gesetzt = true; } else { a.remove(); }
    });
    document.querySelectorAll(".rechtliches").forEach(el => { el.hidden = !gesetzt; });
  }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", rechtlichesAnwenden);
  else rechtlichesAnwenden();

  // ---------------------------------------------------------------
  // Jahresplan: Schuljahr September bis Juli, Balken pro Vorhaben
  // ---------------------------------------------------------------
  const MONATE = ["Sep", "Okt", "Nov", "Dez", "Jan", "Feb", "Mär", "Apr", "Mai", "Jun", "Jul"];
  function schuljahrJetzt() { const d = new Date(); return d.getMonth() >= 7 ? d.getFullYear() : d.getFullYear() - 1; } // ab August neues Schuljahr
  function schuljahrName(j) { return j + "/" + String(j + 1).slice(2); }
  // Monat (YYYY-MM-DD) → Spaltenindex 0..10 im Schuljahr j, sonst -1/11
  function spalte(datumText, j) {
    const y = +datumText.slice(0, 4), m = +datumText.slice(5, 7);
    return (y - j) * 12 + (m - 9);
  }
  function monatWert(j, i) { const m = 9 + i, y = j + (m > 12 ? 1 : 0); return y + "-" + String(((m - 1) % 12) + 1).padStart(2, "0"); }
  function jahresplanHtml(liste, j, optionen) {
    optionen = optionen || {};
    const jetzt = new Date(), aktuell = spalte(jetzt.toISOString().slice(0, 10), j);
    const zeilen = liste.map(pl => ({ pl, a: spalte(pl.start_monat, j), e: spalte(pl.end_monat, j) }))
      .filter(z => z.e >= 0 && z.a <= 10);
    const kopf = MONATE.map((m, i) => `<div class="jp-monat${i === aktuell ? " jetzt" : ""}" style="grid-column:${i + 1}">${m}</div>`).join("");
    const rumpf = zeilen.map(({ pl, a, e }) => {
      const von = Math.max(0, a), bis = Math.min(10, e);
      const angelegt = !!pl.projekt_id;
      const status = angelegt ? (pl.projekt_archiviert ? "Archiviert" : statusName(pl.projekt_status)) : "Anstehend";
      return `<div class="jp-zeile">
        <div class="jp-titel"><strong>${esc(pl.titel)}</strong><span>${esc(pl.bereich)}</span></div>
        <div class="jp-spur">${MONATE.map((_, i) => `<span class="jp-zelle${i === aktuell ? " jetzt" : ""}" style="grid-column:${i + 1}"></span>`).join("")}
          <button type="button" class="jp-balken ${angelegt ? "angelegt" : "anstehend"}" data-plan="${esc(pl.id)}" style="grid-column:${von + 1} / ${bis + 2}"
            title="${esc(pl.titel)} – ${esc(status)}${pl.beschreibung ? ": " + esc(pl.beschreibung) : ""}">${esc(status)}${!angelegt && optionen.anlegenText ? " · " + esc(optionen.anlegenText) : ""}</button>
        </div></div>`;
    }).join("");
    return `<div class="jahresplan"><div class="jp-zeile jp-kopf"><div class="jp-titel"></div><div class="jp-spur">${kopf}</div></div>${rumpf ||
      '<p class="muted small" style="padding:14px 0">Für dieses Schuljahr ist noch nichts geplant.</p>'}</div>`;
  }

  window.IAG = { MONATE, schuljahrJetzt, schuljahrName, monatWert, spalte, jahresplanHtml, DEMO, api, sitzung, zugaenge, esc, sichereUrl, datum, uid, STATUS, BEREICHE, statusName,
    bildVerkleinern, logoVorbereiten, oeffentlich, brandingAnwenden, FEHLER };
})();
