# Quadcopter – Spickzettel

## Befehle

**Flugrechner** (läuft über startup.lua)

| Befehl | Wirkung |
|---|---|
| `fc` | Flugrechner starten |
| `fc setup` | Speed Controller und Heck-Thruster zuordnen |
| `fc setup heck` | nur die Heck-Thruster zuordnen |
| `fc autostart` / `fc autostart aus` | startup.lua anlegen / entfernen |
| `fc hover 37` | Schwebe-RPM vorgeben (lernt er sonst selbst) |

**Pilotrechner**

| Befehl | Wirkung |
|---|---|
| `pilot` | Pilotprogramm starten |
| `pilot setup` | Monitore zuordnen: erst Hauptmonitor antippen, dann Horizont. **N** = keiner |
| `pilot monitore` | alle Monitore mit Name und Größe auflisten |
| `up` / `up <datei>` | Mess-Log (quad_log.csv) bzw. Datei hochladen, immer ins selbe Gist (siehe unten) |
| `up neu` | neues Gist anlegen statt das alte zu überschreiben |

**Beide Rechner**

| Befehl | Wirkung |
|---|---|
| `update` | neue Version aus dem GitHub-Repo holen (danach `fc` / `pilot` neu starten) |
| `update pruefen` | nur anzeigen, welche Version im Repo liegt |
| `update zurueck` | vorige Version wiederherstellen (aus den `.bak`-Dateien) |
| `mit <befehl>` | Befehl ausführen und alles, was er anzeigt, nach `ausgabe.txt` schreiben (auch Weggescrolltes) |
| `geraete` / `geraete <typ>` | alle Geräte mit Typ, Befehlen und aktuellen Werten nach `geraete.txt` |
| `edit <datei>` | Datei ansehen und blättern (Pfeile, Bild hoch/runter), Strg → Exit |
| `up <datei>` | Datei hochladen, damit Claude sie lesen kann (jede Datei hat ihr eigenes Gist) |

Ausgaben lassen sich in CC nicht kopieren: stattdessen `mit …` oder `geraete`, dann `up ausgabe.txt`
bzw. `up geraete.txt` (nur auf dem Pilotrechner, dort liegt das Token) und Claude Bescheid sagen.

## Tasten

**Pilotrechner**

| Taste | Wirkung |
|---|---|
| F / Strg+F | EIN / AUS |
| Backspace | NOT-AUS (beide Rechner) |
| W / S | vor / zurück (solange gedrückt) mit „max. Geschw. W“, W überstimmt den Tempomat |
| A / D | links / rechts |
| Leertaste / Shift | steigen / sinken |
| Q / E | drehen links / rechts |
| Numpad + / Numpad − | Tempomat +10 % / −10 % (Start bei 1 Bl/s, keine Obergrenze außer 1000 Bl/s) |
| S | Tempomat aus |
| Pfeil hoch / runter | Zielhöhe ±1 Block |
| Tab / Shift+Tab | Reglerwert wählen |
| Pfeil links / rechts | gewählten Wert −/+ 10 % |
| 0 | gewählten Wert auf 0 |
| H | Schwebedrehzahl sofort übernehmen |
| K | Reglerwerte speichern (fc.cfg) |
| L | Mess-Log an / aus |
| Strg+Q | Pilotprogramm beenden (Copter hält die Stelle) |

**Flugrechner direkt:** Enter = EIN, Ende = AUS, Backspace = NOT-AUS.
**Überall:** Strg+T gedrückt halten = laufendes Programm abbrechen.

Numpad +/− und die Pfeiltasten wiederholen beim Halten: nach 0,4 s, dann immer schneller
(bis 20× pro Sekunde). Das macht der Pilot selbst – der Typewriter schickt keine Wiederholungen.

Der Linked Typewriter schickt jede Taste an **beide** Rechner. Er blockiert in Minecraft nur die
**erste** Belegung einer Taste – andere Mods auf derselben Taste lösen trotzdem aus
(deshalb Tempomat nicht auf R/V). Wackelkandidaten: H und K.

## Hauptmonitor (Touch)

- Unten **MENUE** antippen → Reglerwerte mit [-] / [+], der zuletzt angetippte Wert geht auch mit
  den Pfeiltasten.
- Unten im Menü: **SPEICHERN**, **SCHWEBE** (übernehmen), **LOG AN/AUS**, oben **ZURUECK**.
- Nach 30 s ohne Antippen zurück zur Flugansicht.
- Balken: Füllung = Ist-Geschwindigkeit, weißer Strich = Soll (log. Skala).

## Dateien auf den Rechnern

| Datei | Wo | Inhalt |
|---|---|---|
| fc.cfg | Flugrechner | Reglerwerte und Zuordnungen |
| fc.state | Flugrechner | EIN/AUS, übersteht Neustarts |
| fc.hover | Flugrechner | gelernte Schwebe-RPM |
| pilot.cfg | Pilotrechner | net, channel, Monitore (`monitor`, `horizon`) |
| quad_log.csv | Pilotrechner | Mess-Log (L), hochladen mit `up` |
| .gist_token | Pilotrechner | GitHub-Token nur für Gists (für `up`), geheim halten |
| .gist_id | Pilotrechner | ID des Log-Gists und seine Dateinamen (löschen = nächstes `up` legt ein neues an) |
| .gist_&lt;datei&gt; | Pilotrechner | dasselbe für andere hochgeladene Dateien, z. B. `.gist_geraete.txt` |
| ausgabe.txt / geraete.txt | beide | Mitschrift von `mit` / Bericht von `geraete` |
| .version | beide | installierte Programmversion |
| *.bak, .update_files | beide | vorige Version (für `update zurueck` und automatisches Zurück) |
| fc.patch / pilot.patch | Flug- / Pilotrechner | Zustand während eines Live-Updates (nur Sekunden lang da) |

## Log hochladen (`up`)

`up` versucht zuerst ein **geheimes GitHub-Gist** (nur wenn `.gist_token` da ist), dann
pastes.dev, dpaste.com, paste.rs, pastebin. Bei jedem Fehlschlag steht die genaue Meldung da.
Alle Teile (je 400 KB) landen als `quad_log_teil1.csv`, `_teil2` … in **einem** Gist.
Die ID merkt sich der Rechner in `.gist_id`: jedes weitere `up` überschreibt **dasselbe** Gist
(alte Logs bleiben als Revisionen auf GitHub erhalten). Claude die ID einmal schicken, danach
reicht „neues Log ist oben“.

**Token einrichten (einmalig):** github.com → Settings → Developer settings →
Personal access tokens → Fine-grained tokens → Generate new token. Ablaufdatum setzen,
Repository access: *Public repositories* (= keine Repo-Rechte), Permissions → **Account** →
**Gists: Read and write**, sonst nichts. Im Spiel auf dem Pilotrechner `edit .gist_token`,
Token einfügen (Strg+V), Strg → Save → Exit.

- Die Datei liegt auf dem Server: Admins und wer an den Rechner kommt, können sie lesen.
  Deshalb nur das Gist-Recht. Verdacht auf Missbrauch → Token auf GitHub löschen
  (Fine-grained tokens → Delete), neues anlegen.
- `401 Bad credentials` = Token falsch/abgelaufen, `403`/`404` = Gist-Recht fehlt.
- „Geheim“ heißt nur: nicht gelistet. Wer die ID hat, kann das Gist lesen.
  Alte Gists auf gist.github.com löschen.

**Für Claude (Log am PC lesen, ohne Anmeldung, kein `gh` nötig):**
```bash
curl -s -H "User-Agent: log-reader" https://api.github.com/gists/<ID> > gist.json
# Dateien aus files.*.raw_url einzeln laden (exakte Bytes):
curl -sL -o quad_log_teil1.csv "<raw_url>"
```
Das JSON hat den Inhalt auch direkt in `files.*.content` (bis 1 MB je Datei).
Ohne Token-Anmeldung: 60 API-Abrufe pro Stunde. Python-urllib scheitert hier am
Zertifikat – curl nehmen.

## Updates (GitHub-Repo)

Das Repo enthält fc.lua, pilot.lua, up.lua, update.lua und `version.txt` (Versionsnummer,
Notiz, welche Dateien auf welchen Rechner gehören). Lesen braucht kein Token.

**Im Flug (Live-Patch):** Oben rechts auf dem Hauptmonitor steht ein Symbol **↑**: grau = aktuell,
gelb = neue Version im Repo. Der Pilot fragt beim Start und alle 5 min nach; GitHub hält die
Datei bis zu 5 min im Zwischenspeicher. Antippen → Fenster mit Versionen und Notiz →
**PRUEFEN** fragt sofort (am Zwischenspeicher vorbei) nach, **UPDATE** erscheint, wenn es etwas
Neues gibt. Nach UPDATE:
1. Flug- und Pilotrechner laden ihre Dateien im Hintergrund (die Regelung läuft weiter) und
   prüfen, dass sie sich übersetzen lassen.
2. Der Flugrechner schreibt seinen Zustand nach `fc.patch` (Soll-Stelle, Zielhöhe, Kurs,
   I-Anteile, ungespeicherte Reglerwerte) und startet sich neu – **ohne die Rotoren anzufassen**
   (Speed Controller und Getriebe behalten ihre Einstellung). Die neue Version übernimmt den
   Zustand, ohne Selbsttest. Erwartung: kurzes Wackeln.
3. Der Pilot startet ebenfalls neu, Tempomat und Log laufen weiter.
4. Stürzt eine neue Version in den ersten 30 s ab, kommt automatisch die vorige zurück.

**Erstes Mal** (die laufenden Programme können noch kein Live-Update): gelandet, auf beiden
Rechnern das Programm beenden (Flugrechner: Strg+T halten – Rotoren gehen aus; Pilot: Strg+Q), dann
```
wget https://raw.githubusercontent.com/eisenschmelzer/quadcopter/main/update.lua update.lua
update
```
und `fc` bzw. `pilot` wieder starten.

**Für Claude (neue Version veröffentlichen):** im Repo-Ordner `quadcopter` die Dateien ändern,
in `version.txt` `version` hochzählen und `note` ausfüllen, committen, pushen. Commits nur mit
der GitHub-noreply-Adresse (die private E-Mail darf nicht ins öffentliche Repo).

## Fehlersuche

Nur Tasten anzeigen (ohne die Modem-Flut):
```lua
while true do print(os.pullEvent("key")) end
```

Alle Events außer Modem-Nachrichten:
```lua
while true do local e = {os.pullEvent()} if e[1] ~= "modem_message" then print(table.unpack(e)) end end
```

Angeschlossene Geräte auflisten:
```lua
for _, n in ipairs(peripheral.getNames()) do print(n, peripheral.getType(n)) end
```

- **Monitore spinnen / Horizont auf falschem Monitor:** Auf dem Schiff hat jeder Monitor-*Block*
  einen eigenen Namen. Nach Umbau oder Simulation aus/an: `pilot setup` neu.
- **Rotoren reagieren nicht:** `fc setup` (Namen können sich nach Umbau ändern).
- **„KEIN FC“ auf dem Monitor:** Flugrechner läuft nicht oder net/channel in pilot.cfg passen nicht.

## Notlauf und Landen (Flugrechner)

- **NOTLAUF** (gelb): ab 60° Schräglage ist die Lageregelung aus. W/A/S/D kippen direkt,
  Leertaste/Shift = mehr/weniger Schub, Q/E = Heck. Unter 40° übernimmt die Regelung wieder.
  Tempomat geht dabei aus. (Ersetzt den alten Notaus bei 40°.)
- **GELANDET**: steht er still und braucht deutlich weniger als Schwebe-Drehzahl (Boden),
  geht er nach 1 s in den Leerlauf (halbe Schwebe-Drehzahl), kein Regeln, Tempomat aus.
  **Leertaste** hebt ab. Fällt er (z. B. von einer Kante), regelt er sofort wieder.
- Werte in `fc.cfg`: manualIn 60, manualOut 40, landFrac 0.6, landTime 1, landIdle 0.5.

## Schwebe-RPM kaputt gelernt?

Steht im Menü „Schwebe-RPM“ ein viel zu kleiner Wert (z. B. 5 statt ~35), fliegt alles schlapp
und wackelig. Reparieren am Flugrechner: Strg+T, dann `fc hover 34.6`, dann `fc`.
Seit 17.12.: Lernen nur noch, wenn der Höhenregler zufrieden ist, und im Flug nie unter 75 %
des höchsten Werts. SCHWEBE/H wird am Boden, im Notlauf und bei unplausiblen Werten abgelehnt.
