-- =====================================================================
-- Innovativ AG – Datenbank-Einrichtung für Supabase
-- =====================================================================
-- So benutzen: In Supabase links „SQL Editor“ öffnen → „New query“ →
-- den GESAMTEN Inhalt dieser Datei einfügen → „Run“.
-- Die Datei darf mehrfach ausgeführt werden (z. B. nach einem Update);
-- vorhandene Projekte und Einstellungen bleiben erhalten.
--
-- Sicherheitsprinzip:
--   * Die Tabellen sind von außen NICHT direkt lesbar oder schreibbar.
--   * Die Webseite darf nur die unten freigegebenen Funktionen aufrufen.
--   * Jede Funktion prüft selbst Passwort bzw. Sitzung.
--   * Passwörter werden nur als bcrypt-Hash gespeichert, nie im Klartext.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- ---------------------------------------------------------------------
-- Tabellen
-- ---------------------------------------------------------------------
create table if not exists public.iag_einstellungen (
  schluessel text primary key,
  wert       text not null default ''
);

create table if not exists public.iag_lehrkraefte (
  id            uuid primary key default gen_random_uuid(),
  name          text not null,
  benutzername  text not null unique,
  passwort_hash text not null,
  erstellt      timestamptz not null default now()
);

create table if not exists public.iag_sitzungen (
  token_hash   text primary key,
  rolle        text not null check (rolle in ('ag', 'lehrkraft')),
  lehrkraft_id uuid references public.iag_lehrkraefte(id) on delete cascade,
  ablauf       timestamptz not null
);

create table if not exists public.iag_projekte (
  id               uuid primary key default gen_random_uuid(),
  titel            text not null,
  bereich          text not null default 'Sonstiges',
  status           text not null default 'idee'
                   check (status in ('idee', 'planung', 'umsetzung', 'abschluss')),
  betreuung        text not null default '',
  kurzbeschreibung text not null default '',
  daten            jsonb not null default '{}'::jsonb,
  titelbild_id     uuid,
  oeffentlich      boolean not null default false,
  archiviert       boolean not null default false,
  passwort_hash    text not null,
  version          integer not null default 1,
  erstellt         timestamptz not null default now(),
  geaendert        timestamptz not null default now()
);

create table if not exists public.iag_bilder (
  id          uuid primary key default gen_random_uuid(),
  projekt_id  uuid not null references public.iag_projekte(id) on delete cascade,
  daten       text not null,           -- verkleinertes Bild als data:image/jpeg;base64,...
  beschriftung text not null default '',
  erstellt    timestamptz not null default now()
);
create index if not exists iag_bilder_projekt on public.iag_bilder(projekt_id);

create table if not exists public.iag_projekt_zugaenge (
  token_hash text primary key,
  projekt_id uuid not null references public.iag_projekte(id) on delete cascade,
  ablauf     timestamptz not null
);

create table if not exists public.iag_fehlversuche (
  schluessel text not null,
  zeit       timestamptz not null default now()
);
create index if not exists iag_fehlversuche_idx on public.iag_fehlversuche(schluessel, zeit);

-- Tabellen gegen direkten Zugriff von außen sperren
alter table public.iag_einstellungen    enable row level security;
alter table public.iag_lehrkraefte      enable row level security;
alter table public.iag_sitzungen        enable row level security;
alter table public.iag_projekte         enable row level security;
alter table public.iag_bilder           enable row level security;
alter table public.iag_projekt_zugaenge enable row level security;
alter table public.iag_fehlversuche     enable row level security;

revoke all on public.iag_einstellungen, public.iag_lehrkraefte, public.iag_sitzungen,
              public.iag_projekte, public.iag_bilder, public.iag_projekt_zugaenge,
              public.iag_fehlversuche
  from anon, authenticated;

-- ---------------------------------------------------------------------
-- Interne Hilfsfunktionen (von außen NICHT aufrufbar)
-- ---------------------------------------------------------------------
create or replace function public.iag__hash(p_text text) returns text
language sql immutable set search_path = public, extensions as $$
  select encode(extensions.digest(p_text, 'sha256'), 'hex')
$$;

create or replace function public.iag__neuer_token() returns text
language sql volatile set search_path = public, extensions as $$
  select encode(extensions.gen_random_bytes(32), 'hex')
$$;

-- true = gesperrt (zu viele Fehlversuche in den letzten 15 Minuten)
create or replace function public.iag__gesperrt(p_schluessel text, p_max integer) returns boolean
language sql stable set search_path = public as $$
  select count(*) >= p_max from public.iag_fehlversuche
  where schluessel = p_schluessel and zeit > now() - interval '15 minutes'
$$;

create or replace function public.iag__fehlversuch(p_schluessel text) returns void
language sql set search_path = public as $$
  insert into public.iag_fehlversuche(schluessel) values (p_schluessel);
  delete from public.iag_fehlversuche where zeit < now() - interval '1 day';
$$;

-- Liefert die Rolle einer gültigen Sitzung ('ag' / 'lehrkraft') oder null
create or replace function public.iag__rolle(p_token text) returns text
language sql stable set search_path = public as $$
  select rolle from public.iag_sitzungen
  where token_hash = public.iag__hash(coalesce(p_token, '')) and ablauf > now()
$$;

create or replace function public.iag__lehrkraft_id(p_token text) returns uuid
language sql stable set search_path = public as $$
  select lehrkraft_id from public.iag_sitzungen
  where token_hash = public.iag__hash(coalesce(p_token, '')) and ablauf > now()
    and rolle = 'lehrkraft'
$$;

create or replace function public.iag__lehrkraft_name(p_token text) returns text
language sql stable set search_path = public as $$
  select coalesce((select name from public.iag_lehrkraefte where id = public.iag__lehrkraft_id(p_token)), 'Lehrkraft')
$$;

create or replace function public.iag__nur_lehrkraft(p_token text) returns void
language plpgsql stable set search_path = public as $$
begin
  if public.iag__rolle(p_token) is distinct from 'lehrkraft' then
    raise exception 'NICHT_ANGEMELDET' using hint = 'Bitte als Lehrkraft neu anmelden.';
  end if;
end $$;

-- Projekt-ID zu einem gültigen Projektzugang (oder Fehler)
create or replace function public.iag__projekt_aus_zugang(p_zugang text) returns uuid
language plpgsql stable set search_path = public as $$
declare v_id uuid;
begin
  select projekt_id into v_id from public.iag_projekt_zugaenge
  where token_hash = public.iag__hash(coalesce(p_zugang, '')) and ablauf > now();
  if v_id is null then
    raise exception 'PROJEKT_GESPERRT' using hint = 'Bitte das Projekt mit Passwort neu öffnen.';
  end if;
  return v_id;
end $$;

create or replace function public.iag__pw_pruefen(p_pw text) returns void
language plpgsql immutable as $$
begin
  if p_pw is null or length(p_pw) < 4 or length(p_pw) > 100 then
    raise exception 'PASSWORT_ZU_KURZ' using hint = 'Das Passwort braucht mindestens 4 Zeichen.';
  end if;
end $$;

create or replace function public.iag__bcrypt(p_pw text) returns text
language sql volatile set search_path = public, extensions as $$
  select extensions.crypt(p_pw, extensions.gen_salt('bf', 10))
$$;

create or replace function public.iag__pw_ok(p_pw text, p_hash text) returns boolean
language sql stable set search_path = public, extensions as $$
  select p_hash is not null and p_pw is not null and extensions.crypt(p_pw, p_hash) = p_hash
$$;

-- Kurzform eines Projekts für Listen (ohne Inhalte, ohne Passwort)
create or replace function public.iag__projekt_kurz(p public.iag_projekte) returns json
language sql stable set search_path = public as $$
  select json_build_object(
    'id', p.id, 'titel', p.titel, 'bereich', p.bereich, 'status', p.status,
    'betreuung', p.betreuung, 'kurzbeschreibung', p.kurzbeschreibung,
    'team_anzahl', coalesce(jsonb_array_length(case when jsonb_typeof(p.daten->'team') = 'array' then p.daten->'team' end), 0),
    -- Teilnehmende (nur Vorname + Klasse) für die Projektliste im AG-Bereich
    'team', coalesce((select json_agg(trim(coalesce(t->>'name', '') ||
                       case when coalesce(t->>'klasse', '') <> '' then ' (' || (t->>'klasse') || ')' else '' end))
                      from jsonb_array_elements(case when jsonb_typeof(p.daten->'team') = 'array' then p.daten->'team' else '[]'::jsonb end) t
                      where coalesce(t->>'name', '') <> ''), '[]'::json),
    'oeffentlich', p.oeffentlich, 'archiviert', p.archiviert,
    'erstellt', p.erstellt, 'geaendert', p.geaendert)
$$;

-- ---------------------------------------------------------------------
-- Öffentliche Funktionen (ohne Anmeldung)
-- ---------------------------------------------------------------------
-- Daten für die Hauptseite: Texte, Logo, freigegebene Projekte (ohne Namen)
create or replace function public.iag_oeffentlich() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'einstellungen', coalesce((select json_object_agg(schluessel, wert) from public.iag_einstellungen
                               where schluessel <> 'ag_passwort_hash'), '{}'::json),
    'eingerichtet', exists(select 1 from public.iag_lehrkraefte),
    'projekte', coalesce((select json_agg(json_build_object(
          'titel', p.titel, 'bereich', p.bereich, 'status', p.status,
          'kurzbeschreibung', p.kurzbeschreibung,
          'bild', (select b.daten from public.iag_bilder b where b.id = p.titelbild_id and b.projekt_id = p.id))
        order by p.geaendert desc)
      from public.iag_projekte p where p.oeffentlich and not p.archiviert), '[]'::json))
$$;

-- AG-Bereich: Anmeldung mit dem gemeinsamen AG-Passwort
create or replace function public.iag_ag_anmelden(p_passwort text) returns json
language plpgsql volatile security definer set search_path = public as $$
declare v_hash text; v_token text;
begin
  if public.iag__gesperrt('ag', 30) then
    return json_build_object('fehler', 'ZU_VIELE_VERSUCHE');
  end if;
  select wert into v_hash from public.iag_einstellungen where schluessel = 'ag_passwort_hash';
  if v_hash is null or v_hash = '' then
    return json_build_object('fehler', 'NICHT_EINGERICHTET');
  end if;
  if not public.iag__pw_ok(p_passwort, v_hash) then
    perform public.iag__fehlversuch('ag');
    return json_build_object('fehler', 'FALSCHES_PASSWORT');
  end if;
  delete from public.iag_sitzungen where ablauf < now();
  v_token := public.iag__neuer_token();
  insert into public.iag_sitzungen(token_hash, rolle, ablauf)
    values (public.iag__hash(v_token), 'ag', now() + interval '12 hours');
  return json_build_object('token', v_token, 'rolle', 'ag');
end $$;

-- Verwaltung: Anmeldung als Lehrkraft
create or replace function public.iag_lehrkraft_anmelden(p_benutzername text, p_passwort text) returns json
language plpgsql volatile security definer set search_path = public as $$
declare v_lk public.iag_lehrkraefte; v_token text; v_key text;
begin
  v_key := 'lk:' || lower(trim(coalesce(p_benutzername, '')));
  if public.iag__gesperrt(v_key, 10) then
    return json_build_object('fehler', 'ZU_VIELE_VERSUCHE');
  end if;
  select * into v_lk from public.iag_lehrkraefte where lower(benutzername) = lower(trim(p_benutzername));
  if v_lk.id is null or not public.iag__pw_ok(p_passwort, v_lk.passwort_hash) then
    perform public.iag__fehlversuch(v_key);
    return json_build_object('fehler', 'FALSCHES_PASSWORT');
  end if;
  delete from public.iag_sitzungen where ablauf < now();
  v_token := public.iag__neuer_token();
  insert into public.iag_sitzungen(token_hash, rolle, lehrkraft_id, ablauf)
    values (public.iag__hash(v_token), 'lehrkraft', v_lk.id, now() + interval '8 hours');
  return json_build_object('token', v_token, 'rolle', 'lehrkraft', 'name', v_lk.name);
end $$;

create or replace function public.iag_abmelden(p_token text) returns json
language sql volatile security definer set search_path = public as $$
  delete from public.iag_sitzungen where token_hash = public.iag__hash(coalesce(p_token, ''));
  select json_build_object('ok', true);
$$;

create or replace function public.iag_sitzung(p_token text) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('rolle', public.iag__rolle(p_token),
    'name', (select name from public.iag_lehrkraefte where id = public.iag__lehrkraft_id(p_token)))
$$;

-- ---------------------------------------------------------------------
-- AG-Bereich (Schüler und Lehrkräfte)
-- ---------------------------------------------------------------------
create or replace function public.iag_projekte_liste(p_token text) returns json
language plpgsql stable security definer set search_path = public as $$
declare v_rolle text := public.iag__rolle(p_token);
begin
  if v_rolle is null then
    raise exception 'NICHT_ANGEMELDET' using hint = 'Bitte neu anmelden.';
  end if;
  return coalesce((select json_agg(public.iag__projekt_kurz(p) order by p.archiviert, p.geaendert desc)
                   from public.iag_projekte p
                   where v_rolle = 'lehrkraft' or not p.archiviert), '[]'::json);
end $$;

create or replace function public.iag__zugang_erzeugen(p_projekt uuid) returns text
language plpgsql volatile set search_path = public as $$
declare v_token text := public.iag__neuer_token();
begin
  delete from public.iag_projekt_zugaenge where ablauf < now();
  insert into public.iag_projekt_zugaenge(token_hash, projekt_id, ablauf)
    values (public.iag__hash(v_token), p_projekt, now() + interval '12 hours');
  return v_token;
end $$;

create or replace function public.iag_projekt_anlegen(p_token text, p_titel text, p_bereich text,
                                                      p_betreuung text, p_passwort text) returns json
language plpgsql volatile security definer set search_path = public as $$
declare v_id uuid;
begin
  if public.iag__rolle(p_token) is null then
    raise exception 'NICHT_ANGEMELDET' using hint = 'Bitte neu anmelden.';
  end if;
  if length(trim(coalesce(p_titel, ''))) < 2 or length(p_titel) > 120 then
    raise exception 'TITEL_UNGUELTIG' using hint = 'Der Projekttitel braucht 2 bis 120 Zeichen.';
  end if;
  perform public.iag__pw_pruefen(p_passwort);
  if (select count(*) from public.iag_projekte) >= 500 then
    raise exception 'ZU_VIELE_PROJEKTE' using hint = 'Bitte alte Projekte in der Verwaltung löschen.';
  end if;
  insert into public.iag_projekte(titel, bereich, betreuung, passwort_hash, daten)
    values (trim(p_titel), left(coalesce(nullif(trim(p_bereich), ''), 'Sonstiges'), 60),
            left(coalesce(trim(p_betreuung), ''), 120), public.iag__bcrypt(p_passwort),
            jsonb_build_object('team', '[]'::jsonb, 'ablauf', '[]'::jsonb, 'material', '[]'::jsonb,
                               'logbuch', '[]'::jsonb, 'links', '[]'::jsonb))
    returning id into v_id;
  return json_build_object('id', v_id, 'zugang', public.iag__zugang_erzeugen(v_id));
end $$;

-- Projekt öffnen: Schüler brauchen AG-Sitzung + Projektpasswort,
-- Lehrkräfte nur ihre Sitzung.
create or replace function public.iag_projekt_oeffnen(p_token text, p_projekt uuid, p_passwort text) returns json
language plpgsql volatile security definer set search_path = public as $$
declare v_rolle text := public.iag__rolle(p_token); v_hash text; v_key text := 'p:' || coalesce(p_projekt::text, '');
begin
  if v_rolle is null then
    raise exception 'NICHT_ANGEMELDET' using hint = 'Bitte neu anmelden.';
  end if;
  select passwort_hash into v_hash from public.iag_projekte
    where id = p_projekt and (v_rolle = 'lehrkraft' or not archiviert);
  if v_hash is null then
    raise exception 'PROJEKT_FEHLT' using hint = 'Dieses Projekt gibt es nicht (mehr).';
  end if;
  if v_rolle <> 'lehrkraft' then
    if public.iag__gesperrt(v_key, 10) then
      return json_build_object('fehler', 'ZU_VIELE_VERSUCHE');
    end if;
    if not public.iag__pw_ok(p_passwort, v_hash) then
      perform public.iag__fehlversuch(v_key);
      return json_build_object('fehler', 'FALSCHES_PASSWORT');
    end if;
  end if;
  return json_build_object('zugang', public.iag__zugang_erzeugen(p_projekt));
end $$;

create or replace function public.iag_projekt_laden(p_zugang text) returns json
language plpgsql stable security definer set search_path = public as $$
declare v_id uuid := public.iag__projekt_aus_zugang(p_zugang); p public.iag_projekte;
begin
  select * into p from public.iag_projekte where id = v_id;
  return json_build_object(
    'id', p.id, 'titel', p.titel, 'bereich', p.bereich, 'status', p.status,
    'betreuung', p.betreuung, 'kurzbeschreibung', p.kurzbeschreibung, 'daten', p.daten,
    'titelbild_id', p.titelbild_id, 'oeffentlich', p.oeffentlich, 'archiviert', p.archiviert,
    'version', p.version, 'erstellt', p.erstellt, 'geaendert', p.geaendert,
    'bilder', coalesce((select json_agg(json_build_object('id', b.id, 'daten', b.daten,
                         'beschriftung', b.beschriftung, 'erstellt', b.erstellt) order by b.erstellt)
                        from public.iag_bilder b where b.projekt_id = v_id), '[]'::json));
end $$;

-- Speichern mit Versionsprüfung: Hat jemand anderes zwischendurch
-- gespeichert, kommt KONFLIKT zurück und nichts wird überschrieben.
create or replace function public.iag_projekt_speichern(p_zugang text, p_version integer, p_felder jsonb) returns json
language plpgsql volatile security definer set search_path = public as $$
declare v_id uuid := public.iag__projekt_aus_zugang(p_zugang); v_neu integer; v_status text; v_bild uuid;
begin
  if length(p_felder::text) > 200000 then
    raise exception 'ZU_GROSS' using hint = 'Das Projekt enthält zu viel Text.';
  end if;
  v_status := coalesce(p_felder->>'status', 'idee');
  if v_status not in ('idee', 'planung', 'umsetzung', 'abschluss') then v_status := 'idee'; end if;
  if length(trim(coalesce(p_felder->>'titel', ''))) < 2 then
    raise exception 'TITEL_UNGUELTIG' using hint = 'Der Projekttitel braucht mindestens 2 Zeichen.';
  end if;
  v_bild := nullif(p_felder->>'titelbild_id', '')::uuid;
  if v_bild is not null and not exists(select 1 from public.iag_bilder where id = v_bild and projekt_id = v_id) then
    v_bild := null;
  end if;
  update public.iag_projekte set
      titel = left(trim(p_felder->>'titel'), 120),
      bereich = left(coalesce(nullif(trim(p_felder->>'bereich'), ''), 'Sonstiges'), 60),
      status = v_status,
      betreuung = left(coalesce(p_felder->>'betreuung', ''), 120),
      kurzbeschreibung = left(coalesce(p_felder->>'kurzbeschreibung', ''), 400),
      daten = coalesce(p_felder->'daten', '{}'::jsonb),
      titelbild_id = v_bild,
      version = version + 1,
      geaendert = now()
    where id = v_id and version = p_version
    returning version into v_neu;
  if v_neu is null then
    return json_build_object('fehler', 'KONFLIKT');
  end if;
  return json_build_object('version', v_neu);
end $$;

create or replace function public.iag_bild_hinzufuegen(p_zugang text, p_daten text, p_beschriftung text) returns json
language plpgsql volatile security definer set search_path = public as $$
declare v_id uuid := public.iag__projekt_aus_zugang(p_zugang); v_bild uuid;
begin
  if p_daten is null or p_daten !~ '^data:image/(jpeg|png|webp);base64,' then
    raise exception 'BILD_UNGUELTIG' using hint = 'Nur JPG-, PNG- oder WebP-Bilder.';
  end if;
  if length(p_daten) > 900000 then
    raise exception 'BILD_ZU_GROSS' using hint = 'Das Bild ist zu groß.';
  end if;
  if (select count(*) from public.iag_bilder where projekt_id = v_id) >= 20 then
    raise exception 'ZU_VIELE_BILDER' using hint = 'Höchstens 20 Bilder pro Projekt. Bitte erst eins löschen.';
  end if;
  insert into public.iag_bilder(projekt_id, daten, beschriftung)
    values (v_id, p_daten, left(coalesce(p_beschriftung, ''), 200)) returning id into v_bild;
  update public.iag_projekte set geaendert = now() where id = v_id;
  return json_build_object('id', v_bild);
end $$;

create or replace function public.iag_bild_loeschen(p_zugang text, p_bild uuid) returns json
language plpgsql volatile security definer set search_path = public as $$
declare v_id uuid := public.iag__projekt_aus_zugang(p_zugang);
begin
  delete from public.iag_bilder where id = p_bild and projekt_id = v_id;
  update public.iag_projekte set titelbild_id = null where id = v_id and titelbild_id = p_bild;
  return json_build_object('ok', true);
end $$;

create or replace function public.iag_projekt_passwort_aendern(p_zugang text, p_neu text) returns json
language plpgsql volatile security definer set search_path = public as $$
declare v_id uuid := public.iag__projekt_aus_zugang(p_zugang);
begin
  perform public.iag__pw_pruefen(p_neu);
  update public.iag_projekte set passwort_hash = public.iag__bcrypt(p_neu) where id = v_id;
  return json_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------------
-- Verwaltung (nur Lehrkräfte)
-- ---------------------------------------------------------------------
create or replace function public.iag_v_einstellungen_setzen(p_token text, p_werte jsonb) returns json
language plpgsql volatile security definer set search_path = public as $$
declare k text; v text;
begin
  perform public.iag__nur_lehrkraft(p_token);
  for k, v in select key, value from jsonb_each_text(p_werte) loop
    if k not in ('logo', 'ag_name', 'slogan', 'einleitung', 'ueber_uns',
                 'kontakt', 'termine', 'aktuelles', 'preise', 'regeln') then
      raise exception 'UNBEKANNTE_EINSTELLUNG' using hint = k;
    end if;
    if k = 'logo' then
      if v <> '' and v !~ '^data:image/(png|jpeg|webp|svg\+xml);base64,' then
        raise exception 'BILD_UNGUELTIG' using hint = 'Das Logo muss ein PNG-, JPG-, WebP- oder SVG-Bild sein.';
      end if;
      if length(v) > 700000 then
        raise exception 'BILD_ZU_GROSS' using hint = 'Das Logo ist zu groß.';
      end if;
    elsif length(v) > 5000 then
      raise exception 'ZU_GROSS' using hint = k;
    end if;
    insert into public.iag_einstellungen(schluessel, wert) values (k, coalesce(v, ''))
      on conflict (schluessel) do update set wert = excluded.wert;
  end loop;
  return json_build_object('ok', true);
end $$;

create or replace function public.iag_v_ag_passwort_setzen(p_token text, p_neu text) returns json
language plpgsql volatile security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  perform public.iag__pw_pruefen(p_neu);
  insert into public.iag_einstellungen(schluessel, wert) values ('ag_passwort_hash', public.iag__bcrypt(p_neu))
    on conflict (schluessel) do update set wert = excluded.wert;
  -- alle bisherigen Schüler-Sitzungen beenden
  delete from public.iag_sitzungen where rolle = 'ag';
  return json_build_object('ok', true);
end $$;

create or replace function public.iag_v_projekt_setzen(p_token text, p_projekt uuid,
                                                       p_archiviert boolean, p_oeffentlich boolean) returns json
language plpgsql volatile security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  update public.iag_projekte set
      archiviert = coalesce(p_archiviert, archiviert),
      oeffentlich = coalesce(p_oeffentlich, oeffentlich)
    where id = p_projekt;
  return json_build_object('ok', true);
end $$;

create or replace function public.iag_v_projekt_passwort(p_token text, p_projekt uuid, p_neu text) returns json
language plpgsql volatile security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  perform public.iag__pw_pruefen(p_neu);
  update public.iag_projekte set passwort_hash = public.iag__bcrypt(p_neu) where id = p_projekt;
  delete from public.iag_projekt_zugaenge where projekt_id = p_projekt;
  return json_build_object('ok', true);
end $$;

create or replace function public.iag_v_projekt_loeschen(p_token text, p_projekt uuid) returns json
language plpgsql volatile security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  delete from public.iag_projekte where id = p_projekt;
  return json_build_object('ok', true);
end $$;

create or replace function public.iag_v_lehrkraefte(p_token text) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  return coalesce((select json_agg(json_build_object('id', id, 'name', name, 'benutzername', benutzername,
                     'ich', id = public.iag__lehrkraft_id(p_token)) order by name)
                   from public.iag_lehrkraefte), '[]'::json);
end $$;

create or replace function public.iag_v_lehrkraft_anlegen(p_token text, p_name text, p_benutzername text, p_passwort text) returns json
language plpgsql volatile security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  if length(trim(coalesce(p_name, ''))) < 2 or length(trim(coalesce(p_benutzername, ''))) < 3 then
    raise exception 'ANGABEN_FEHLEN' using hint = 'Name (mind. 2) und Benutzername (mind. 3 Zeichen) angeben.';
  end if;
  if length(coalesce(p_passwort, '')) < 8 then
    raise exception 'PASSWORT_ZU_KURZ' using hint = 'Lehrkraft-Passwörter brauchen mindestens 8 Zeichen.';
  end if;
  if exists(select 1 from public.iag_lehrkraefte where lower(benutzername) = lower(trim(p_benutzername))) then
    raise exception 'BENUTZER_VORHANDEN' using hint = 'Diesen Benutzernamen gibt es schon.';
  end if;
  insert into public.iag_lehrkraefte(name, benutzername, passwort_hash)
    values (trim(p_name), trim(p_benutzername), public.iag__bcrypt(p_passwort));
  return json_build_object('ok', true);
end $$;

create or replace function public.iag_v_lehrkraft_passwort(p_token text, p_id uuid, p_neu text) returns json
language plpgsql volatile security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  if length(coalesce(p_neu, '')) < 8 then
    raise exception 'PASSWORT_ZU_KURZ' using hint = 'Lehrkraft-Passwörter brauchen mindestens 8 Zeichen.';
  end if;
  update public.iag_lehrkraefte set passwort_hash = public.iag__bcrypt(p_neu) where id = p_id;
  -- andere Sitzungen dieser Lehrkraft beenden (eigene bleibt bestehen)
  delete from public.iag_sitzungen where lehrkraft_id = p_id
    and token_hash <> public.iag__hash(p_token);
  return json_build_object('ok', true);
end $$;

create or replace function public.iag_v_lehrkraft_entfernen(p_token text, p_id uuid) returns json
language plpgsql volatile security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  if p_id = public.iag__lehrkraft_id(p_token) then
    raise exception 'NICHT_SICH_SELBST' using hint = 'Du kannst dich nicht selbst entfernen.';
  end if;
  delete from public.iag_lehrkraefte where id = p_id;
  return json_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------------
-- Mitglieder, Anwesenheit, Finanzen (nur Lehrkräfte)
-- ---------------------------------------------------------------------
create table if not exists public.iag_mitglieder (
  id        uuid primary key default gen_random_uuid(),
  vorname   text not null,
  nachname  text not null default '',
  klasse    text not null default '',
  rolle     text not null default '',
  eintritt  date,
  aktiv     boolean not null default true,
  erstellt  timestamptz not null default now()
);

create table if not exists public.iag_anwesenheit (
  datum       date not null,
  mitglied_id uuid not null references public.iag_mitglieder(id) on delete cascade,
  status      text not null check (status in ('anwesend', 'entschuldigt', 'fehlt')),
  primary key (datum, mitglied_id)
);

create table if not exists public.iag_finanzen (
  id           uuid primary key default gen_random_uuid(),
  datum        date not null default current_date,
  art          text not null check (art in ('einnahme', 'ausgabe')),
  betrag       numeric(10, 2) not null check (betrag > 0),
  beschreibung text not null,
  kategorie    text not null default '',
  projekt_id   uuid references public.iag_projekte(id) on delete set null,
  beleg        text,                    -- Foto des Belegs als data:image/jpeg;base64,...
  erfasst_von  text not null default '',
  erstellt     timestamptz not null default now()
);

-- Wer hat einen Anwesenheits-Eintrag zuletzt gesetzt, und Änderungsprotokoll (nicht löschbar über die Seite)
alter table public.iag_anwesenheit add column if not exists erfasst_von text;
alter table public.iag_anwesenheit add column if not exists erfasst_am timestamptz;
create table if not exists public.iag_anwesenheit_log (
  id          bigserial primary key,
  zeit        timestamptz not null default now(),
  lehrkraft   text not null,
  datum       date not null,
  mitglied_id uuid,              -- bewusst ohne Verknüpfung: das Protokoll bleibt, auch wenn ein Mitglied gelöscht wird
  mitglied    text not null,
  alt         text,
  neu         text
);

alter table public.iag_mitglieder  enable row level security;
alter table public.iag_anwesenheit enable row level security;
alter table public.iag_finanzen    enable row level security;
alter table public.iag_anwesenheit_log enable row level security;
revoke all on public.iag_mitglieder, public.iag_anwesenheit, public.iag_finanzen, public.iag_anwesenheit_log from anon, authenticated;

-- Mitglieder
create or replace function public.iag_v_mitglieder(p_token text) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  return coalesce((select json_agg(json_build_object('id', id, 'vorname', vorname, 'nachname', nachname,
             'klasse', klasse, 'rolle', rolle, 'eintritt', eintritt, 'aktiv', aktiv)
             order by not aktiv, klasse, nachname, vorname) from public.iag_mitglieder), '[]'::json);
end $$;

create or replace function public.iag_v_mitglied_speichern(p_token text, p_id uuid, p_daten jsonb) returns json
language plpgsql volatile security definer set search_path = public as $$
declare v_id uuid;
begin
  perform public.iag__nur_lehrkraft(p_token);
  if length(trim(coalesce(p_daten->>'vorname', ''))) < 1 then
    raise exception 'ANGABEN_FEHLEN' using hint = 'Bitte mindestens den Vornamen eintragen.';
  end if;
  if p_id is null then
    insert into public.iag_mitglieder(vorname, nachname, klasse, rolle, eintritt, aktiv)
      values (left(trim(p_daten->>'vorname'), 60), left(trim(coalesce(p_daten->>'nachname', '')), 60),
              left(trim(coalesce(p_daten->>'klasse', '')), 20), left(trim(coalesce(p_daten->>'rolle', '')), 80),
              nullif(p_daten->>'eintritt', '')::date, coalesce((p_daten->>'aktiv')::boolean, true))
      returning id into v_id;
  else
    update public.iag_mitglieder set
        vorname = left(trim(p_daten->>'vorname'), 60),
        nachname = left(trim(coalesce(p_daten->>'nachname', '')), 60),
        klasse = left(trim(coalesce(p_daten->>'klasse', '')), 20),
        rolle = left(trim(coalesce(p_daten->>'rolle', '')), 80),
        eintritt = nullif(p_daten->>'eintritt', '')::date,
        aktiv = coalesce((p_daten->>'aktiv')::boolean, true)
      where id = p_id returning id into v_id;
  end if;
  return json_build_object('id', v_id);
end $$;

create or replace function public.iag_v_mitglied_loeschen(p_token text, p_id uuid) returns json
language plpgsql volatile security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  delete from public.iag_mitglieder where id = p_id;
  return json_build_object('ok', true);
end $$;

-- Anwesenheit eines Tages: alle aktiven Mitglieder (und an dem Tag erfasste ehemalige)
create or replace function public.iag_v_anwesenheit(p_token text, p_datum date) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  return coalesce((select json_agg(json_build_object('mitglied_id', m.id, 'vorname', m.vorname,
             'nachname', m.nachname, 'klasse', m.klasse, 'status', a.status)
             order by m.klasse, m.nachname, m.vorname)
           from public.iag_mitglieder m
           left join public.iag_anwesenheit a on a.mitglied_id = m.id and a.datum = p_datum
           where m.aktiv or a.status is not null), '[]'::json);
end $$;

-- „Alle anwesend“: füllt nur noch leere Felder eines Termins; bestehende Einträge bleiben unberührt
create or replace function public.iag_v_anwesenheit_setzen(p_token text, p_datum date, p_eintraege jsonb) returns json
language plpgsql volatile security definer set search_path = public as $$
declare e jsonb; v_lk text; v_n int := 0; v_c int;
begin
  perform public.iag__nur_lehrkraft(p_token);
  v_lk := public.iag__lehrkraft_name(p_token);
  if p_datum is null then raise exception 'ANGABEN_FEHLEN' using hint = 'Bitte ein Datum wählen.'; end if;
  for e in select * from jsonb_array_elements(coalesce(p_eintraege, '[]'::jsonb)) loop
    if coalesce(e->>'status', '') = '' then continue; end if;
    if e->>'status' not in ('anwesend', 'entschuldigt', 'fehlt') then
      raise exception 'ANGABEN_FEHLEN' using hint = 'Unbekannter Anwesenheits-Status.';
    end if;
    insert into public.iag_anwesenheit(datum, mitglied_id, status, erfasst_von, erfasst_am)
      select p_datum, m.id, e->>'status', v_lk, now() from public.iag_mitglieder m where m.id = (e->>'mitglied_id')::uuid
      on conflict (datum, mitglied_id) do nothing;
    get diagnostics v_c = row_count; v_n := v_n + v_c;
  end loop;
  return json_build_object('ok', true, 'neu', v_n);
end $$;

-- Ein einzelnes Feld setzen. Leeres Feld: sofort. Bestehenden Eintrag ändern/entfernen: nur mit p_bestaetigt
-- und nur, wenn p_alt noch dem gespeicherten Stand entspricht. Jede Änderung landet im Protokoll.
create or replace function public.iag_v_anwesenheit_eintragen(p_token text, p_datum date, p_mitglied uuid,
  p_status text, p_alt text, p_bestaetigt boolean) returns json
language plpgsql volatile security definer set search_path = public as $$
declare v_alt text; v_neu text := nullif(p_status, ''); v_lk text; v_name text;
begin
  perform public.iag__nur_lehrkraft(p_token);
  v_lk := public.iag__lehrkraft_name(p_token);
  if p_datum is null or p_mitglied is null then raise exception 'ANGABEN_FEHLEN' using hint = 'Termin und Mitglied fehlen.'; end if;
  if v_neu is not null and v_neu not in ('anwesend', 'entschuldigt', 'fehlt') then
    raise exception 'ANGABEN_FEHLEN' using hint = 'Unbekannter Anwesenheits-Status.';
  end if;
  select trim(vorname || ' ' || coalesce(nachname, '')) into v_name from public.iag_mitglieder where id = p_mitglied;
  if v_name is null then raise exception 'NICHT_GEFUNDEN' using hint = 'Dieses Mitglied gibt es nicht mehr.'; end if;
  select status into v_alt from public.iag_anwesenheit where datum = p_datum and mitglied_id = p_mitglied for update;
  if v_alt is not distinct from v_neu then return json_build_object('ok', true); end if;
  if v_alt is distinct from nullif(p_alt, '') then
    raise exception 'KONFLIKT' using hint = 'Dieser Eintrag wurde inzwischen von jemand anderem geändert. Die Tabelle wird neu geladen.';
  end if;
  if v_alt is null then
    insert into public.iag_anwesenheit(datum, mitglied_id, status, erfasst_von, erfasst_am) values (p_datum, p_mitglied, v_neu, v_lk, now());
    return json_build_object('ok', true);
  end if;
  if not coalesce(p_bestaetigt, false) then
    raise exception 'BESTAETIGUNG_NOETIG' using hint = 'Ein bestehender Eintrag kann nur nach Bestätigung geändert werden.';
  end if;
  if v_neu is null then
    delete from public.iag_anwesenheit where datum = p_datum and mitglied_id = p_mitglied;
  else
    update public.iag_anwesenheit set status = v_neu, erfasst_von = v_lk, erfasst_am = now()
      where datum = p_datum and mitglied_id = p_mitglied;
  end if;
  insert into public.iag_anwesenheit_log(lehrkraft, datum, mitglied_id, mitglied, alt, neu)
    values (v_lk, p_datum, p_mitglied, v_name, v_alt, v_neu);
  return json_build_object('ok', true);
end $$;

-- Raster: aktive Mitglieder und alle Einträge in einem Zeitraum
create or replace function public.iag_v_anwesenheit_raster(p_token text, p_von date, p_bis date) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  return json_build_object(
    'mitglieder', coalesce((select json_agg(json_build_object('id', m.id, 'vorname', m.vorname, 'nachname', m.nachname, 'klasse', m.klasse)
                    order by m.klasse, m.nachname, m.vorname) from public.iag_mitglieder m where m.aktiv), '[]'::json),
    'eintraege', coalesce((select json_agg(json_build_object('datum', a.datum, 'mitglied_id', a.mitglied_id, 'status', a.status,
                    'erfasst_von', a.erfasst_von, 'erfasst_am', a.erfasst_am))
                  from public.iag_anwesenheit a where a.datum between p_von and p_bis), '[]'::json));
end $$;

-- Änderungsprotokoll (neueste zuerst)
create or replace function public.iag_v_anwesenheit_protokoll(p_token text) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  return coalesce((select json_agg(json_build_object('zeit', l.zeit, 'lehrkraft', l.lehrkraft, 'datum', l.datum,
             'mitglied', l.mitglied, 'alt', l.alt, 'neu', l.neu) order by l.zeit desc, l.id desc)
           from (select * from public.iag_anwesenheit_log order by zeit desc, id desc limit 1000) l), '[]'::json);
end $$;

-- Übersicht: erfasste Termine und Zählung je Mitglied
create or replace function public.iag_v_anwesenheit_uebersicht(p_token text) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  return json_build_object(
    'termine', coalesce((select json_agg(d order by d desc) from (select distinct datum d from public.iag_anwesenheit) x), '[]'::json),
    'mitglieder', coalesce((select json_agg(json_build_object('id', z.id, 'vorname', z.vorname, 'nachname', z.nachname,
          'klasse', z.klasse, 'aktiv', z.aktiv, 'anwesend', z.anwesend, 'entschuldigt', z.entschuldigt, 'fehlt', z.fehlt)
          order by z.klasse, z.nachname, z.vorname)
        from (select m.id, m.vorname, m.nachname, m.klasse, m.aktiv,
                     count(*) filter (where a.status = 'anwesend') as anwesend,
                     count(*) filter (where a.status = 'entschuldigt') as entschuldigt,
                     count(*) filter (where a.status = 'fehlt') as fehlt
              from public.iag_mitglieder m left join public.iag_anwesenheit a on a.mitglied_id = m.id
              group by m.id) z), '[]'::json),
    'eintraege', coalesce((select json_agg(json_build_object('datum', datum, 'mitglied_id', mitglied_id, 'status', status))
                           from public.iag_anwesenheit), '[]'::json));
end $$;

-- Finanzen
create or replace function public.iag_v_finanzen(p_token text) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  return coalesce((select json_agg(json_build_object('id', f.id, 'datum', f.datum, 'art', f.art, 'betrag', f.betrag,
             'beschreibung', f.beschreibung, 'kategorie', f.kategorie, 'projekt_id', f.projekt_id,
             'projekt', p.titel, 'hat_beleg', f.beleg is not null, 'erfasst_von', f.erfasst_von)
             order by f.datum, f.erstellt)
           from public.iag_finanzen f left join public.iag_projekte p on p.id = f.projekt_id), '[]'::json);
end $$;

create or replace function public.iag_v_finanz_speichern(p_token text, p_id uuid, p_daten jsonb) returns json
language plpgsql volatile security definer set search_path = public as $$
declare v_id uuid; v_betrag numeric; v_art text; v_projekt uuid; v_name text;
begin
  perform public.iag__nur_lehrkraft(p_token);
  v_art := p_daten->>'art';
  if v_art not in ('einnahme', 'ausgabe') then
    raise exception 'ANGABEN_FEHLEN' using hint = 'Bitte Einnahme oder Ausgabe wählen.';
  end if;
  begin
    v_betrag := round((p_daten->>'betrag')::numeric, 2);
  exception when others then v_betrag := null; end;
  if v_betrag is null or v_betrag <= 0 or v_betrag > 100000 then
    raise exception 'BETRAG_UNGUELTIG' using hint = 'Bitte einen Betrag größer als 0 eintragen.';
  end if;
  if length(trim(coalesce(p_daten->>'beschreibung', ''))) < 2 then
    raise exception 'ANGABEN_FEHLEN' using hint = 'Bitte eine Beschreibung eintragen.';
  end if;
  v_projekt := nullif(p_daten->>'projekt_id', '')::uuid;
  if v_projekt is not null and not exists(select 1 from public.iag_projekte where id = v_projekt) then v_projekt := null; end if;
  if p_daten ? 'beleg' and coalesce(p_daten->>'beleg', '') <> '' then
    if p_daten->>'beleg' !~ '^data:image/(jpeg|png|webp);base64,' then
      raise exception 'BILD_UNGUELTIG' using hint = 'Der Beleg muss ein Foto (JPG/PNG) sein.';
    end if;
    if length(p_daten->>'beleg') > 900000 then
      raise exception 'BILD_ZU_GROSS' using hint = 'Das Belegfoto ist zu groß.';
    end if;
  end if;
  select name into v_name from public.iag_lehrkraefte where id = public.iag__lehrkraft_id(p_token);
  if p_id is null then
    insert into public.iag_finanzen(datum, art, betrag, beschreibung, kategorie, projekt_id, beleg, erfasst_von)
      values (coalesce(nullif(p_daten->>'datum', '')::date, current_date), v_art, v_betrag,
              left(trim(p_daten->>'beschreibung'), 200), left(trim(coalesce(p_daten->>'kategorie', '')), 60),
              v_projekt, nullif(p_daten->>'beleg', ''), coalesce(v_name, ''))
      returning id into v_id;
  else
    update public.iag_finanzen set
        datum = coalesce(nullif(p_daten->>'datum', '')::date, datum), art = v_art, betrag = v_betrag,
        beschreibung = left(trim(p_daten->>'beschreibung'), 200),
        kategorie = left(trim(coalesce(p_daten->>'kategorie', '')), 60), projekt_id = v_projekt,
        beleg = case when p_daten ? 'beleg' then nullif(p_daten->>'beleg', '') else beleg end
      where id = p_id returning id into v_id;
  end if;
  return json_build_object('id', v_id);
end $$;

create or replace function public.iag_v_finanz_beleg(p_token text, p_id uuid) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  return json_build_object('beleg', (select beleg from public.iag_finanzen where id = p_id));
end $$;

create or replace function public.iag_v_finanz_loeschen(p_token text, p_id uuid) returns json
language plpgsql volatile security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  delete from public.iag_finanzen where id = p_id;
  return json_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------------
-- Jahresplanung (Lehrkräfte planen, AG-Mitglieder sehen und legen an)
-- ---------------------------------------------------------------------
create table if not exists public.iag_planung (
  id           uuid primary key default gen_random_uuid(),
  titel        text not null,
  bereich      text not null default 'Sonstiges',
  beschreibung text not null default '',
  start_monat  date not null,          -- jeweils der 1. des Monats
  end_monat    date not null,
  projekt_id   uuid references public.iag_projekte(id) on delete set null,
  erstellt     timestamptz not null default now(),
  check (end_monat >= start_monat)
);
alter table public.iag_planung enable row level security;
revoke all on public.iag_planung from anon, authenticated;

create or replace function public.iag_planung_liste(p_token text) returns json
language plpgsql stable security definer set search_path = public as $$
declare v_rolle text := public.iag__rolle(p_token);
begin
  if v_rolle is null then
    raise exception 'NICHT_ANGEMELDET' using hint = 'Bitte neu anmelden.';
  end if;
  return coalesce((select json_agg(json_build_object('id', pl.id, 'titel', pl.titel, 'bereich', pl.bereich,
             'beschreibung', pl.beschreibung, 'start_monat', pl.start_monat, 'end_monat', pl.end_monat,
             'projekt_id', pl.projekt_id, 'projekt_titel', p.titel, 'projekt_status', p.status,
             'projekt_archiviert', p.archiviert)
             order by pl.start_monat, pl.titel)
           from public.iag_planung pl left join public.iag_projekte p on p.id = pl.projekt_id), '[]'::json);
end $$;

create or replace function public.iag_v_planung_speichern(p_token text, p_id uuid, p_daten jsonb) returns json
language plpgsql volatile security definer set search_path = public as $$
declare v_id uuid; v_start date; v_ende date;
begin
  perform public.iag__nur_lehrkraft(p_token);
  if length(trim(coalesce(p_daten->>'titel', ''))) < 2 then
    raise exception 'TITEL_UNGUELTIG' using hint = 'Bitte einen Titel mit mindestens 2 Zeichen eintragen.';
  end if;
  begin
    v_start := date_trunc('month', (p_daten->>'start_monat' || '-01')::date)::date;
    v_ende  := date_trunc('month', (coalesce(nullif(p_daten->>'end_monat', ''), p_daten->>'start_monat') || '-01')::date)::date;
  exception when others then
    raise exception 'ANGABEN_FEHLEN' using hint = 'Bitte Start- und Endmonat wählen.';
  end;
  if v_ende < v_start then
    raise exception 'ANGABEN_FEHLEN' using hint = 'Der Endmonat liegt vor dem Startmonat.';
  end if;
  if p_id is null then
    insert into public.iag_planung(titel, bereich, beschreibung, start_monat, end_monat)
      values (left(trim(p_daten->>'titel'), 120), left(coalesce(nullif(trim(p_daten->>'bereich'), ''), 'Sonstiges'), 60),
              left(coalesce(p_daten->>'beschreibung', ''), 400), v_start, v_ende)
      returning id into v_id;
  else
    update public.iag_planung set
        titel = left(trim(p_daten->>'titel'), 120),
        bereich = left(coalesce(nullif(trim(p_daten->>'bereich'), ''), 'Sonstiges'), 60),
        beschreibung = left(coalesce(p_daten->>'beschreibung', ''), 400),
        start_monat = v_start, end_monat = v_ende
      where id = p_id returning id into v_id;
  end if;
  return json_build_object('id', v_id);
end $$;

create or replace function public.iag_v_planung_loeschen(p_token text, p_id uuid) returns json
language plpgsql volatile security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  delete from public.iag_planung where id = p_id;   -- ein bereits angelegtes Projekt bleibt bestehen
  return json_build_object('ok', true);
end $$;

-- Geplantes Vorhaben als neues Projekt anlegen (AG-Mitglieder und Lehrkräfte)
create or replace function public.iag_planung_anlegen(p_token text, p_planung uuid, p_passwort text, p_team jsonb) returns json
language plpgsql volatile security definer set search_path = public as $$
declare pl public.iag_planung; v_r json; v_id uuid; v_team jsonb;
begin
  if public.iag__rolle(p_token) is null then
    raise exception 'NICHT_ANGEMELDET' using hint = 'Bitte neu anmelden.';
  end if;
  select * into pl from public.iag_planung where id = p_planung for update;
  if pl.id is null then
    raise exception 'PROJEKT_FEHLT' using hint = 'Dieses geplante Projekt gibt es nicht (mehr).';
  end if;
  if pl.projekt_id is not null then
    raise exception 'BEREITS_ANGELEGT' using hint = 'Für dieses Vorhaben wurde schon ein Projekt angelegt.';
  end if;
  v_r := public.iag_projekt_anlegen(p_token, pl.titel, pl.bereich, '', p_passwort);
  v_id := (v_r->>'id')::uuid;
  v_team := coalesce((select jsonb_agg(jsonb_build_object('name', left(trim(t->>'name'), 40),
                         'klasse', left(trim(coalesce(t->>'klasse', '')), 10), 'rolle', ''))
                      from jsonb_array_elements(case when jsonb_typeof(p_team) = 'array' then p_team else '[]'::jsonb end) t
                      where length(trim(coalesce(t->>'name', ''))) > 0), '[]'::jsonb);
  update public.iag_projekte set
      kurzbeschreibung = left(pl.beschreibung, 400),
      daten = jsonb_set(jsonb_set(daten, '{team}', v_team), '{termin}', to_jsonb(to_char((pl.end_monat + interval '1 month' - interval '1 day')::date, 'YYYY-MM-DD')))
    where id = v_id;
  update public.iag_planung set projekt_id = v_id where id = pl.id;
  return v_r;
end $$;

-- ---------------------------------------------------------------------
-- Startseiten-Fotos (Lehrkräfte laden hoch, öffentlich sichtbar)
-- ---------------------------------------------------------------------
create table if not exists public.iag_startseite_fotos (
  id           uuid primary key default gen_random_uuid(),
  daten        text not null,
  beschriftung text not null default '',
  erstellt     timestamptz not null default now()
);
alter table public.iag_startseite_fotos enable row level security;
revoke all on public.iag_startseite_fotos from anon, authenticated;

create or replace function public.iag_startseite_fotos() returns json
language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(json_build_object('id', id, 'daten', daten, 'beschriftung', beschriftung) order by erstellt), '[]'::json)
  from public.iag_startseite_fotos
$$;

create or replace function public.iag_v_foto_hinzufuegen(p_token text, p_daten text, p_beschriftung text) returns json
language plpgsql volatile security definer set search_path = public as $$
declare v_id uuid;
begin
  perform public.iag__nur_lehrkraft(p_token);
  if p_daten is null or p_daten !~ '^data:image/(jpeg|png|webp);base64,' then
    raise exception 'BILD_UNGUELTIG' using hint = 'Nur JPG-, PNG- oder WebP-Bilder.';
  end if;
  if length(p_daten) > 600000 then
    raise exception 'BILD_ZU_GROSS' using hint = 'Das Foto ist zu groß.';
  end if;
  if (select count(*) from public.iag_startseite_fotos) >= 6 then
    raise exception 'ZU_VIELE_BILDER' using hint = 'Höchstens 6 Fotos auf der Startseite. Bitte erst eins löschen.';
  end if;
  insert into public.iag_startseite_fotos(daten, beschriftung) values (p_daten, left(coalesce(p_beschriftung, ''), 120))
    returning id into v_id;
  return json_build_object('id', v_id);
end $$;

create or replace function public.iag_v_foto_loeschen(p_token text, p_id uuid) returns json
language plpgsql volatile security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  delete from public.iag_startseite_fotos where id = p_id;
  return json_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------------
-- Bestellteile-Wiki: Geräte und ihre Ersatz-/Verbrauchsteile (nur Lehrkräfte)
-- ---------------------------------------------------------------------
create table if not exists public.iag_geraete (
  id           uuid primary key default gen_random_uuid(),
  name         text not null,
  hersteller   text not null default '',
  typ          text not null default '',
  seriennummer text not null default '',
  standort     text not null default '',
  notiz        text not null default '',
  erstellt     timestamptz not null default now()
);
create table if not exists public.iag_teile (
  id               uuid primary key default gen_random_uuid(),
  geraet_id        uuid references public.iag_geraete(id) on delete set null,
  bezeichnung      text not null,
  artikelnummer    text not null default '',
  haendler         text not null default '',
  link             text not null default '',
  preis            numeric(10, 2),
  packung          text not null default '',
  bestand          integer,
  mindestbestand   integer,
  zuletzt_bestellt date,
  notiz            text not null default '',
  erstellt         timestamptz not null default now()
);
alter table public.iag_geraete enable row level security;
alter table public.iag_teile   enable row level security;
revoke all on public.iag_geraete, public.iag_teile from anon, authenticated;

create or replace function public.iag_v_wiki(p_token text) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  return json_build_object(
    'geraete', coalesce((select json_agg(json_build_object('id', id, 'name', name, 'hersteller', hersteller, 'typ', typ,
                 'seriennummer', seriennummer, 'standort', standort, 'notiz', notiz) order by name) from public.iag_geraete), '[]'::json),
    'teile', coalesce((select json_agg(json_build_object('id', id, 'geraet_id', geraet_id, 'bezeichnung', bezeichnung,
                 'artikelnummer', artikelnummer, 'haendler', haendler, 'link', link, 'preis', preis, 'packung', packung,
                 'bestand', bestand, 'mindestbestand', mindestbestand, 'zuletzt_bestellt', zuletzt_bestellt, 'notiz', notiz)
                 order by bezeichnung) from public.iag_teile), '[]'::json));
end $$;

create or replace function public.iag_v_geraet_speichern(p_token text, p_id uuid, p_daten jsonb) returns json
language plpgsql volatile security definer set search_path = public as $$
declare v_id uuid;
begin
  perform public.iag__nur_lehrkraft(p_token);
  if length(trim(coalesce(p_daten->>'name', ''))) < 2 then
    raise exception 'ANGABEN_FEHLEN' using hint = 'Bitte einen Gerätenamen eintragen (z. B. 3D-Drucker Harald).';
  end if;
  if p_id is null then
    insert into public.iag_geraete(name, hersteller, typ, seriennummer, standort, notiz)
      values (left(trim(p_daten->>'name'), 80), left(trim(coalesce(p_daten->>'hersteller', '')), 80),
              left(trim(coalesce(p_daten->>'typ', '')), 80), left(trim(coalesce(p_daten->>'seriennummer', '')), 80),
              left(trim(coalesce(p_daten->>'standort', '')), 80), left(coalesce(p_daten->>'notiz', ''), 1000))
      returning id into v_id;
  else
    update public.iag_geraete set
        name = left(trim(p_daten->>'name'), 80), hersteller = left(trim(coalesce(p_daten->>'hersteller', '')), 80),
        typ = left(trim(coalesce(p_daten->>'typ', '')), 80), seriennummer = left(trim(coalesce(p_daten->>'seriennummer', '')), 80),
        standort = left(trim(coalesce(p_daten->>'standort', '')), 80), notiz = left(coalesce(p_daten->>'notiz', ''), 1000)
      where id = p_id returning id into v_id;
  end if;
  return json_build_object('id', v_id);
end $$;

create or replace function public.iag_v_geraet_loeschen(p_token text, p_id uuid) returns json
language plpgsql volatile security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  delete from public.iag_geraete where id = p_id;   -- zugehörige Teile bleiben als „allgemein“ erhalten
  return json_build_object('ok', true);
end $$;

create or replace function public.iag_v_teil_speichern(p_token text, p_id uuid, p_daten jsonb) returns json
language plpgsql volatile security definer set search_path = public as $$
declare v_id uuid; v_preis numeric; v_link text; v_bestand integer; v_min integer; v_geraet uuid; v_datum date;
begin
  perform public.iag__nur_lehrkraft(p_token);
  if length(trim(coalesce(p_daten->>'bezeichnung', ''))) < 2 then
    raise exception 'ANGABEN_FEHLEN' using hint = 'Bitte eine Bezeichnung für das Teil eintragen.';
  end if;
  begin
    v_preis := round(nullif(replace(trim(p_daten->>'preis'), ',', '.'), '')::numeric, 2);
    v_bestand := nullif(trim(p_daten->>'bestand'), '')::integer;
    v_min := nullif(trim(p_daten->>'mindestbestand'), '')::integer;
    v_datum := nullif(p_daten->>'zuletzt_bestellt', '')::date;
  exception when others then
    raise exception 'ANGABEN_FEHLEN' using hint = 'Bitte Preis, Bestand und Mindestbestand als Zahlen eintragen.';
  end;
  if v_preis is not null and (v_preis < 0 or v_preis > 100000) then
    raise exception 'BETRAG_UNGUELTIG' using hint = 'Der Preis ist ungültig.';
  end if;
  v_link := trim(coalesce(p_daten->>'link', ''));
  if v_link <> '' and v_link !~* '^https?://' then v_link := 'https://' || v_link; end if;
  v_geraet := nullif(p_daten->>'geraet_id', '')::uuid;
  if v_geraet is not null and not exists(select 1 from public.iag_geraete where id = v_geraet) then v_geraet := null; end if;
  if p_id is null then
    insert into public.iag_teile(geraet_id, bezeichnung, artikelnummer, haendler, link, preis, packung, bestand, mindestbestand, zuletzt_bestellt, notiz)
      values (v_geraet, left(trim(p_daten->>'bezeichnung'), 120), left(trim(coalesce(p_daten->>'artikelnummer', '')), 80),
              left(trim(coalesce(p_daten->>'haendler', '')), 80), left(v_link, 500), v_preis,
              left(trim(coalesce(p_daten->>'packung', '')), 80), v_bestand, v_min, v_datum, left(coalesce(p_daten->>'notiz', ''), 1000))
      returning id into v_id;
  else
    update public.iag_teile set
        geraet_id = v_geraet, bezeichnung = left(trim(p_daten->>'bezeichnung'), 120),
        artikelnummer = left(trim(coalesce(p_daten->>'artikelnummer', '')), 80), haendler = left(trim(coalesce(p_daten->>'haendler', '')), 80),
        link = left(v_link, 500), preis = v_preis, packung = left(trim(coalesce(p_daten->>'packung', '')), 80),
        bestand = v_bestand, mindestbestand = v_min, zuletzt_bestellt = v_datum, notiz = left(coalesce(p_daten->>'notiz', ''), 1000)
      where id = p_id returning id into v_id;
  end if;
  return json_build_object('id', v_id);
end $$;

create or replace function public.iag_v_teil_loeschen(p_token text, p_id uuid) returns json
language plpgsql volatile security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  delete from public.iag_teile where id = p_id;
  return json_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------------
-- Protokolle (Wochenübersicht): AG-Mitglieder und Lehrkräfte schreiben,
-- nur Lehrkräfte löschen. Regeln (Einstellung 'regeln') für den Projektbereich.
-- ---------------------------------------------------------------------
create table if not exists public.iag_protokolle (
  id            uuid primary key default gen_random_uuid(),
  datum         date not null default current_date,
  ziele         text not null default '',
  fortschritte  text not null default '',
  offen         text not null default '',
  probleme      text not null default '',
  loesungen     text not null default '',
  naechste      text not null default '',
  verfasst_von  text not null default '',
  erstellt      timestamptz not null default now(),
  geaendert     timestamptz not null default now()
);
alter table public.iag_protokolle enable row level security;
revoke all on public.iag_protokolle from anon, authenticated;

create or replace function public.iag_protokolle_liste(p_token text) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if public.iag__rolle(p_token) is null then
    raise exception 'NICHT_ANGEMELDET' using hint = 'Bitte neu anmelden.';
  end if;
  return json_build_object(
    'regeln', (select wert from public.iag_einstellungen where schluessel = 'regeln'),
    'protokolle', coalesce((select json_agg(json_build_object('id', id, 'datum', datum, 'ziele', ziele, 'fortschritte', fortschritte,
        'offen', offen, 'probleme', probleme, 'loesungen', loesungen, 'naechste', naechste, 'verfasst_von', verfasst_von,
        'geaendert', geaendert) order by datum desc, erstellt desc) from public.iag_protokolle), '[]'::json));
end $$;

create or replace function public.iag_protokoll_speichern(p_token text, p_id uuid, p_daten jsonb) returns json
language plpgsql volatile security definer set search_path = public as $$
declare v_id uuid; v_datum date;
begin
  if public.iag__rolle(p_token) is null then
    raise exception 'NICHT_ANGEMELDET' using hint = 'Bitte neu anmelden.';
  end if;
  if length(p_daten::text) > 20000 then
    raise exception 'ZU_GROSS' using hint = 'Das Protokoll ist zu lang.';
  end if;
  begin v_datum := coalesce(nullif(p_daten->>'datum', '')::date, current_date);
  exception when others then raise exception 'ANGABEN_FEHLEN' using hint = 'Bitte ein gültiges Datum wählen.'; end;
  if p_id is null then
    insert into public.iag_protokolle(datum, ziele, fortschritte, offen, probleme, loesungen, naechste, verfasst_von)
      values (v_datum, coalesce(p_daten->>'ziele', ''), coalesce(p_daten->>'fortschritte', ''), coalesce(p_daten->>'offen', ''),
              coalesce(p_daten->>'probleme', ''), coalesce(p_daten->>'loesungen', ''), coalesce(p_daten->>'naechste', ''),
              left(coalesce(p_daten->>'verfasst_von', ''), 120))
      returning id into v_id;
  else
    update public.iag_protokolle set datum = v_datum, ziele = coalesce(p_daten->>'ziele', ''),
        fortschritte = coalesce(p_daten->>'fortschritte', ''), offen = coalesce(p_daten->>'offen', ''),
        probleme = coalesce(p_daten->>'probleme', ''), loesungen = coalesce(p_daten->>'loesungen', ''),
        naechste = coalesce(p_daten->>'naechste', ''), verfasst_von = left(coalesce(p_daten->>'verfasst_von', ''), 120),
        geaendert = now()
      where id = p_id returning id into v_id;
  end if;
  return json_build_object('id', v_id);
end $$;

create or replace function public.iag_v_protokoll_loeschen(p_token text, p_id uuid) returns json
language plpgsql volatile security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  delete from public.iag_protokolle where id = p_id;
  return json_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------------
-- Konten der AG (nur Lehrkräfte) – bewusst OHNE Passwörter
-- ---------------------------------------------------------------------
create table if not exists public.iag_konten (
  id        uuid primary key default gen_random_uuid(),
  dienst    text not null,
  login     text not null default '',
  link      text not null default '',
  hinweis   text not null default '',
  erstellt  timestamptz not null default now()
);
alter table public.iag_konten enable row level security;
revoke all on public.iag_konten from anon, authenticated;

create or replace function public.iag_v_konten(p_token text) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  return coalesce((select json_agg(json_build_object('id', id, 'dienst', dienst, 'login', login, 'link', link, 'hinweis', hinweis) order by dienst)
                   from public.iag_konten), '[]'::json);
end $$;

create or replace function public.iag_v_konto_speichern(p_token text, p_id uuid, p_daten jsonb) returns json
language plpgsql volatile security definer set search_path = public as $$
declare v_id uuid; v_link text;
begin
  perform public.iag__nur_lehrkraft(p_token);
  if length(trim(coalesce(p_daten->>'dienst', ''))) < 2 then
    raise exception 'ANGABEN_FEHLEN' using hint = 'Bitte den Dienst eintragen (z. B. Bambu Lab).';
  end if;
  v_link := trim(coalesce(p_daten->>'link', ''));
  if v_link <> '' and v_link !~* '^https?://' then v_link := 'https://' || v_link; end if;
  if p_id is null then
    insert into public.iag_konten(dienst, login, link, hinweis)
      values (left(trim(p_daten->>'dienst'), 80), left(trim(coalesce(p_daten->>'login', '')), 120), left(v_link, 300), left(coalesce(p_daten->>'hinweis', ''), 500))
      returning id into v_id;
  else
    update public.iag_konten set dienst = left(trim(p_daten->>'dienst'), 80), login = left(trim(coalesce(p_daten->>'login', '')), 120),
        link = left(v_link, 300), hinweis = left(coalesce(p_daten->>'hinweis', ''), 500)
      where id = p_id returning id into v_id;
  end if;
  return json_build_object('id', v_id);
end $$;

create or replace function public.iag_v_konto_loeschen(p_token text, p_id uuid) returns json
language plpgsql volatile security definer set search_path = public as $$
begin
  perform public.iag__nur_lehrkraft(p_token);
  delete from public.iag_konten where id = p_id;
  return json_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------------
-- Ersteinrichtung (nur im SQL-Editor ausführbar, NICHT über die Webseite)
-- ---------------------------------------------------------------------
create or replace function public.iag_ersteinrichtung(p_name text, p_benutzername text,
                                                      p_passwort text, p_ag_passwort text) returns text
language plpgsql volatile security definer set search_path = public as $$
begin
  if length(coalesce(p_passwort, '')) < 8 then
    raise exception 'Das Lehrkraft-Passwort braucht mindestens 8 Zeichen.';
  end if;
  perform public.iag__pw_pruefen(p_ag_passwort);
  insert into public.iag_lehrkraefte(name, benutzername, passwort_hash)
    values (trim(p_name), trim(p_benutzername), public.iag__bcrypt(p_passwort))
    on conflict (benutzername) do update set passwort_hash = excluded.passwort_hash, name = excluded.name;
  insert into public.iag_einstellungen(schluessel, wert) values ('ag_passwort_hash', public.iag__bcrypt(p_ag_passwort))
    on conflict (schluessel) do update set wert = excluded.wert;
  return 'Fertig: Lehrkraft „' || trim(p_benutzername) || '“ und AG-Passwort sind eingerichtet.';
end $$;

-- ---------------------------------------------------------------------
-- Rechte: Standardmäßig darf niemand eine Funktion aufrufen ...
-- ---------------------------------------------------------------------
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p
           join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'iag%' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
  end loop;
end $$;

-- ... außer diesen Funktionen, die die Webseite braucht:
grant execute on function
  public.iag_oeffentlich(),
  public.iag_ag_anmelden(text),
  public.iag_lehrkraft_anmelden(text, text),
  public.iag_abmelden(text),
  public.iag_sitzung(text),
  public.iag_projekte_liste(text),
  public.iag_projekt_anlegen(text, text, text, text, text),
  public.iag_projekt_oeffnen(text, uuid, text),
  public.iag_projekt_laden(text),
  public.iag_projekt_speichern(text, integer, jsonb),
  public.iag_bild_hinzufuegen(text, text, text),
  public.iag_bild_loeschen(text, uuid),
  public.iag_projekt_passwort_aendern(text, text),
  public.iag_v_einstellungen_setzen(text, jsonb),
  public.iag_v_ag_passwort_setzen(text, text),
  public.iag_v_projekt_setzen(text, uuid, boolean, boolean),
  public.iag_v_projekt_passwort(text, uuid, text),
  public.iag_v_projekt_loeschen(text, uuid),
  public.iag_v_lehrkraefte(text),
  public.iag_v_lehrkraft_anlegen(text, text, text, text),
  public.iag_v_lehrkraft_passwort(text, uuid, text),
  public.iag_v_lehrkraft_entfernen(text, uuid),
  public.iag_v_mitglieder(text),
  public.iag_v_mitglied_speichern(text, uuid, jsonb),
  public.iag_v_mitglied_loeschen(text, uuid),
  public.iag_v_anwesenheit(text, date),
  public.iag_v_anwesenheit_setzen(text, date, jsonb),
  public.iag_v_anwesenheit_eintragen(text, date, uuid, text, text, boolean),
  public.iag_v_anwesenheit_raster(text, date, date),
  public.iag_v_anwesenheit_protokoll(text),
  public.iag_v_anwesenheit_uebersicht(text),
  public.iag_v_finanzen(text),
  public.iag_v_finanz_speichern(text, uuid, jsonb),
  public.iag_v_finanz_beleg(text, uuid),
  public.iag_v_finanz_loeschen(text, uuid),
  public.iag_planung_liste(text),
  public.iag_v_planung_speichern(text, uuid, jsonb),
  public.iag_v_planung_loeschen(text, uuid),
  public.iag_planung_anlegen(text, uuid, text, jsonb),
  public.iag_startseite_fotos(),
  public.iag_v_foto_hinzufuegen(text, text, text),
  public.iag_v_foto_loeschen(text, uuid),
  public.iag_v_wiki(text),
  public.iag_v_geraet_speichern(text, uuid, jsonb),
  public.iag_v_geraet_loeschen(text, uuid),
  public.iag_v_teil_speichern(text, uuid, jsonb),
  public.iag_v_teil_loeschen(text, uuid),
  public.iag_protokolle_liste(text),
  public.iag_protokoll_speichern(text, uuid, jsonb),
  public.iag_v_protokoll_loeschen(text, uuid),
  public.iag_v_konten(text),
  public.iag_v_konto_speichern(text, uuid, jsonb),
  public.iag_v_konto_loeschen(text, uuid)
to anon, authenticated;

-- iag_ersteinrichtung bleibt bewusst gesperrt (nur SQL-Editor).
