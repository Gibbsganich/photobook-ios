# Photobook – PDF-Fotobücher auf iPad und iPhone

Fotobücher im Format **DIN A4** (hoch oder quer) anlegen, bearbeiten und als PDF ausgeben.

## Bedienung

**Startseite:** Liste aller Fotobücher mit Vorschau der Titelseite. **+** legt ein neues an (Auswahl Hochformat, Hochformat randlos oder Querformat); je Buch gibt es Bearbeiten,
Teilen und Löschen.

**Bearbeiten:**

- **Links** die Seiten: hinzufügen, durch Ziehen oder mit den Pfeilen verschieben, löschen. Die Titelseite bleibt immer vorn.
- **Mitte** die gewählte Seite, der Text wird direkt darin bearbeitet.
- **Rechts** die Fotos der Mediathek, umschaltbar nach Album. Bereits verwendete Fotos haben einen Haken.
  - *Ziehen* (kurz gedrückt halten): Foto auf die Seite legen oder ersetzen; auf „Neue Seite“ gezogen entsteht eine neue Seite.
  - *Antippen*: füllt eine leere Seite, sonst wird eine neue Seite mit dem Foto angelegt.
- Foto auf der Seite gedrückt halten → „Foto entfernen“.

**Seitenaufbau Hochformat:** Foto (1 cm Rand, höchstens 19 cm hoch), Infozeile (Aufnahmezeit, Ort, Höhe über dem Meer), Kommentar.
Titelseite: Foto in der Mitte, darunter der Titel in großer Schrift. Lange Texte werden automatisch etwas kleiner gesetzt.

**Seitenaufbau Hochformat randlos:** Foto oben ohne Rand über die ganze Seitenbreite, die Infozeile steht in Weiß auf dem Foto,
darunter der Kommentar im verbleibenden Platz. 2:3-Fotos (hochkant) werden oben und unten leicht beschnitten, noch schmalere
(9:16) vollständig mit seitlichem Rand gezeigt. Auf der Titelseite steht der Titel unter dem Foto, bei hohen Fotos darauf.

**Seitenaufbau Querformat:** Foto über die volle Seitenhöhe, die Infozeile steht in Weiß am unteren Rand auf dem Foto, kein
Kommentar. 3:2-Fotos werden seitlich minimal beschnitten; breitere (16:9, Panorama) werden vollständig in die Breite eingepasst.
Auf der Titelseite steht der Titel unten auf dem Foto.

**PDF erstellen** zeigt das fertige PDF an (Druckqualität oder kleine Datei), zum Sichern in „Dateien“ oder Teilen.

## iPhone

Für die Fotodokumentation unterwegs, nur im Hochformat des Geräts. Jede Seite füllt den Bildschirm: oben das Foto mit den
Bilddetails am unteren Rand, darunter der Text. Wischen wechselt die Seite.

- **Oben rechts:** Fotos aus der Mediathek wählen (auch mehrere, je Foto eine Seite) oder mit der Kamera aufnehmen.
  Ort und Höhe einer Aufnahme stammen vom Standort des iPhones. Aufnahmen liegen nur im Fotobuch, nicht in der Mediathek.
- **Unten:** Seitenübersicht (verschieben, löschen), Seite löschen, PDF erstellen, neue Seite.
- Neue Bücher sind im Hochformat, weil nur dieses einen Textbereich hat. Das PDF sieht aus wie auf dem iPad.

## Abgleich über iCloud

Fotobücher werden zwischen allen Geräten mit derselben Apple-ID abgeglichen. Das Wolkensymbol auf der Startseite zeigt den Stand
und enthält den Schalter zum Ausschalten.

- Jedes Gerät hält seine Fotobücher weiter selbst vor; ohne Netz kann normal gearbeitet werden.
- Wurde dasselbe Fotobuch auf zwei Geräten gleichzeitig geändert, bleibt die zweite Fassung als „… (Kopie)“ erhalten.
- Gelöschte Fotobücher verschwinden auf allen Geräten, außer es wurde dort noch daran weitergearbeitet.
- Technik: `Sources/SyncEngine.swift` (Regeln, getestet durch `Tests/Sync/main.swift`), `Sources/CloudSync.swift` (iCloud).
- **Voraussetzung** (einmalig, developer.apple.com → Identifiers): iCloud-Container `iCloud.com.gibbsganich.photobook` anlegen, bei der
  App-ID `com.gibbsganich.photobook` **iCloud** aktivieren und diesen Container zuordnen.

## Technik

- Jedes Fotobuch liegt im Speicher der App (`Application Support/Books/<ID>/`): `book.json` und Kopien der Fotos
  (JPEG, längste Seite höchstens 3000 Pixel, in den randlosen Formaten 4000). Es bleibt bearbeitbar, auch wenn ein Foto in der Mediathek gelöscht wird.
- Ortsnamen liefert der Kartendienst von Apple; ohne Internet werden sie beim nächsten Öffnen des Fotobuchs nachgetragen.
- `Sources/PageLayout.swift` enthält alle Maße der Seite.
- `project.yml` – Projektbeschreibung für XcodeGen (das Xcode-Projekt wird beim Bauen erzeugt)

## App bauen und testen

- **„App bauen“** läuft bei jeder Änderung auf `main` und erzeugt eine unsignierte `Photobook.ipa` (Actions → Artifacts).
- **„App testen“** (von Hand) bedient die App auf einem simulierten iPad und stellt Bildschirmfotos und PDF bereit.
- **„TestFlight hochladen“** (von Hand). Einmalig vorher: App mit Bundle-ID `com.gibbsganich.photobook` in App Store
  Connect anlegen und die Secrets `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` hinterlegen.

Datenschutzerklärung: [DATENSCHUTZ.md](DATENSCHUTZ.md)

## Versionen

| Version | Änderungen |
|---|---|
| 1.4.0 | Neue Vorlage „Hochformat randlos“ (Auswahl auf dem iPad) |
| 1.3.0 | Abgleich der Fotobücher zwischen iPhone und iPad über iCloud |
| 1.2.0 | iPhone-Fassung für Fotodokumentation unterwegs, mit Kamera und Mehrfachauswahl |
| 1.1.0 | Querformat: Fotos so groß wie möglich, Infozeile auf dem Foto, kein Kommentar |
| 1.0.0 | Erste Version: Fotobücher verwalten, Seiten bearbeiten, Fotos aus der Mediathek, Fotoinfos, PDF |
