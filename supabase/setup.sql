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
                 'kontakt', 'termine', 'aktuelles') then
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
  public.iag_v_lehrkraft_entfernen(text, uuid)
to anon, authenticated;

-- iag_ersteinrichtung bleibt bewusst gesperrt (nur SQL-Editor).
