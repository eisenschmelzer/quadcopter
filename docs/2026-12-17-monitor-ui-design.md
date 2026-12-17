# Monitor-UI und Tempomat für den Pilotrechner — Design

Stand: 2026-12-17

## Wozu

Beim Fliegen schaust du schräg von oben (45° und steiler) auf den Copter. Die wichtigen Werte sollen
deshalb auf einem flach liegenden Monitor auf einen Blick lesbar sein. Für längere Strecken
willst du nicht dauernd W halten, sondern eine Vorwärtsgeschwindigkeit einstellen und laufen lassen
(Tempomat). Zum Nachregeln stehst du auf, stellst dich vor den Hauptmonitor und tippst die Werte an.
Das ersetzt das Durchblättern mit Tab und den Pfeiltasten. Die Tasten bleiben trotzdem erhalten.

## Ziele

1. **Tempomat vorwärts** (Tasten am Typewriter):
   - **R**: Sollwert +10 %. Ist der Tempomat aus, startet er mit 1 Block/s.
   - **V**: Sollwert −10 %. Ist der Tempomat aus, startet er mit 1 Block/s und senkt sofort auf 0,9.
     So kommst du auch unter 1 Block/s. (Umsetzung: V teilt durch 1,1, Start ergibt 0,91.)
   - Gehaltene Taste: Jede Tasten-Wiederholung zählt wie ein weiteres Tippen, falls der Typewriter
     Wiederholungen schickt.
   - **S** schaltet den Tempomat aus. Der Copter bremst dann und hält die Stelle wie bisher.
   - **W** überstimmt den Tempomat, solange du sie hältst (volle Geschwindigkeit). Danach gilt wieder
     der Tempomat.
   - Grenzen: höchstens vMax aus dem Flugrechner (heute 8, später höher einstellbar), mindestens
     0,1 Block/s.
2. **Hauptmonitor** (Advanced Monitor, 2 breit × 4 lang, liegt flach auf dem Boden), zwei Ansichten:
   - **Flugansicht**: senkrechter Geschwindigkeitsbalken auf logarithmischer Skala. Der Balken
     füllt sich mit der Ist-Geschwindigkeit vorwärts, ein Strich markiert den Sollwert. Daneben
     Status und die wichtigsten Werte.
   - **Menü** (Antippen): alle einstellbaren Reglerwerte mit −/+ ändern, speichern,
     Schwebe-RPM übernehmen, Log an/aus.
3. **Horizont-Monitor** (Advanced Monitor 1×1, vorne neben dem Typewriter): runder künstlicher
   Horizont mit Kompassring (N/O/S/W), sonst nichts.
4. **Farben**: Dunkelgrün und Bronze wie am Copter. Die 16 Monitorfarben werden dafür umdefiniert.

## Nicht-Ziele

- Keine Änderung am Flugrechner (fc.lua). Der Tempomat lebt ganz im Pilotrechner (Weg A).
- EIN/AUS und NOT-AUS gibt es nicht im Touch-Menü, sondern nur auf den Tasten. So kann ein
  versehentliches Antippen den Copter nicht abschalten.
- Kein Umfärben der Computer-Blöcke. Das erlaubt CC: Tweaked nicht, nur Turtles, Disketten und
  Pocket Computer lassen sich färben.

## Anti-Ziele (wäre ein Fehlschlag, auch wenn es läuft)

- Die Steuerbefehle werden langsamer oder stocken, weil das Zeichnen zu lange dauert.
- Der Copter fliegt weiter, wenn der Pilotrechner ausfällt. Weg A schließt das aus: Ohne Befehle
  bremst der Flugrechner nach 0,6 s.
- Die Anzeige flackert beim Neuzeichnen.

## Randbedingungen

- **CC: Tweaked:**
  - Advanced Monitore haben 16 frei definierbare Farben (`setPaletteColour`).
  - Antippen erzeugt das Ereignis `monitor_touch` mit dem Monitornamen und dem Zeichenfeld.
  - Die Zeichen 128–159 zeigen 2×3 Klötzchen pro Zeichenfeld.
- **Monitorgrößen bei Textgröße 0,5:**
  - 2×4-Monitor: etwa 36 × 52 Zeichen.
  - 1×1-Monitor: 15 × 10 Zeichen. Mit den Klötzchen sind das 30 × 30 quadratische Punkte.
- **Ausrichtung:** Ein flach liegender Monitor dreht seinen Text nach der Blickrichtung beim
  Aufstellen. Das lässt sich nicht per Programm ändern. Steht der Text falsch herum, muss der
  Monitor neu gesetzt werden.
- **Daten:** Der Flugrechner schickt 20× pro Sekunde Messwerte. Die Liste der Reglerwerte mit
  Schlüssel, Bezeichnung, Wert und Schrittweite kommt über `cfg`, darunter auch vMax.
- **Steuerbefehle:** Der Pilotrechner schickt `stick` mit fwd zwischen −1 und 1. Der Flugrechner
  rechnet fwd × vMax.

## Ansätze

- **A (gewählt): Tempomat im Pilotrechner.** Er schickt den Sollwert als `fwd = Soll / vMax`.
  - Der Flugrechner bleibt unverändert.
  - Fällt der Pilot aus, bremst der Copter.
  - Nachteil: Der Pilotrechner braucht den aktuellen vMax. Den hat er aus `cfg`.
- **B (verworfen): Tempomat im Flugrechner.** Der Copter würde ohne Pilotrechner weiterfliegen.
  Außerdem müsste fc.lua geändert werden.
- Du hast A gewählt.

## Aufbau

Alles kommt in **pilot.lua**, damit es eine Datei zum Hochladen bleibt. Die bisherige Textanzeige
auf dem Bildschirm des Pilotrechners selbst bleibt erhalten. Der Tempomat kommt dort als eine
Zeile dazu.

### Monitore zuordnen

- `pilot setup` fragt nacheinander: „Tippe den Hauptmonitor an“, dann „Tippe den
  Horizont-Monitor an“. Jeder Monitor lässt sich mit Enter überspringen. Die Namen landen in
  pilot.cfg als `monitor` und `horizon`.
- Ohne Eintrag zeigt der jeweilige Monitor nichts an.
- Das alte `monitor`-Feld bleibt gültig. `"-"` bedeutet weiterhin: kein Monitor.

### Flugansicht (Hauptmonitor, etwa 36 × 52, Hochformat)

```
 PILOT  [EIN]        20 Hz  Pilot ok
 -----------------------------------
  8 -|######|   TEMPOMAT  AN
     |######|   Soll   3.2 Bl/s
  4 -|######|   Ist    3.1 Bl/s
     |======|<- Soll-Strich
  2 -|######|   seitl  0.0
     |######|
  1 -|######|   Hoehe  112.4
     |######|   Ziel   112.0
 .5 -|######|   Steig   +0.1
     |      |
.25 -|      |   Kurs   046 NO
     +------+   Nick  -2.1  Roll 0.3
   rueckw. 0.0
                Getriebe 64/256
                Heck L 0% R 0%
                Lava 981/962 mB
                Schwebe 34.8 RPM
                Log aus
 -----------------------------------
  Hinweiszeile (Notiz vom Flugrechner)
 -----------------------------------
 [        MENUE        ]
```

- **Balken:**
  - Etwa 8 Zeichen breit und so hoch wie möglich.
  - Skala logarithmisch von 0,25 bis vMax. Teilstriche bei 0,25 · 0,5 · 1 · 2 · 4 · 8 · 16 …,
    soweit sie unter vMax liegen. vMax steht oben.
  - Die Füllung in Bronze ist die Ist-Geschwindigkeit vorwärts (vf).
  - Der Sollwert ist ein heller Strich quer über den Balken. Bei Tempomat aus und ohne W gibt es
    keinen Strich. Bei gehaltenem W liegt er bei vMax. Mit den 2×3-Klötzchen ist der Balken
    3-mal feiner aufgelöst als Zeichenzeilen.
  - Rückwärtsfahrt: kleine Zeile unter dem Balken, „rückw. x.x“.
- **Farben:**
  - Hintergrund dunkelgrün.
  - Rahmen und Überschriften Bronze.
  - Werte in hellem Sand.
  - EIN grün, AUS Bronze, NOT-AUS und „kein Flugrechner“ rot.
- **Bildwiederholung:** 5× pro Sekunde, in einem unsichtbaren Puffer gezeichnet und dann auf
  einmal angezeigt (`window` mit `setVisible`). So flackert nichts.

### Menü (Hauptmonitor, antippen)

```
 MENUE                    [ZURUECK]
 -----------------------------------
 Lage kp            0.66  [-] [+]
 Lage ki            0.10  [-] [+]
 Lage kd            0.50  [-] [+]
 ...
 vMax (Bl/s)        8     [-] [+]
 ...
 -----------------------------------
 [SPEICHERN] [SCHWEBE UEB.] [LOG AN]
```

- Eine Zeile pro Wert. Heute sind es 22 Werte, das passt in etwa 52 Zeilen. Werden es mehr,
  kommen Blätter-Knöpfe dazu.
- −/+ schickt `adjust` wie die Pfeiltasten: ±10 % oder die eingestellte Schrittweite.
- Der zuletzt angetippte Wert wird hervorgehoben, und die Pfeiltasten am Typewriter wirken
  ebenfalls auf ihn.
- „SPEICHERN“ schickt `save`, „SCHWEBE ÜB.“ schickt `hover`, „LOG“ schaltet das Log.
- Rückmeldung: Die Notiz vom Flugrechner erscheint unten. Der neue Wert kommt über `cfg` zurück.
- Die Schrift darf klein sein, du stehst dafür vor dem Monitor. Knöpfe sind mindestens 3 Zeichen
  breit.
- Nach 30 s ohne Antippen springt das Menü zurück zur Flugansicht.

### Horizont (1×1, 30 × 30 Punkte)

- **Kreis:** Radius etwa 14 Punkte, außerhalb schwarz bzw. dunkelster Ton.
- **Himmel und Boden:** oben dunkles Blaugrün, unten Bronze-Braun.
- **Horizontlinie:**
  - verschiebt sich mit dem Nick, etwa 2° pro Punkt, also ±28° bis zum Rand;
  - kippt mit dem Roll.
  - Die Vorzeichen folgen der Konvention im Flugrechner: Nase runter heißt negativer Nick,
    rechts runter heißt positiver Roll.
- **Copter-Symbol:** in der Mitte fest, hell.
- **Kompassring:** N, O, S, W auf dem Kreisrand. Er dreht mit dem Kurs, oben ist immer die
  Flugrichtung. N wird rot hervorgehoben.
- **Kurszahl:** in einer Ecke, zum Beispiel „046“.
- **Ohne Flugrechner:** Bei fehlenden Daten (über 1 s keine Messwerte) wird alles grau, und
  „---“ erscheint.
- **Bildwiederholung:** 10× pro Sekunde.

### Tempomat im Detail

- Zustand: `cruise = nil` (aus) oder eine Zahl in Block/s.
- Schickt `fwd`:
  - W gehalten: 1.
  - S gehalten: −1, das Drücken hat den Tempomat bereits ausgeschaltet.
  - Tempomat an: `cruise / vMax`.
  - sonst 0.
- vMax kommt aus der Reglerliste (`cfg`, Schlüssel `vMax`). Bis die Liste da ist, wird 8
  angenommen.
- Ändert sich vMax, bleibt der Sollwert in Block/s gleich. Liegt er danach über vMax, wird er auf
  vMax begrenzt.
- R und V werden im Pilotrechner ausgewertet, der Flugrechner ignoriert sie. Ein Tempomat-Wechsel
  wird sofort gesendet, nicht erst beim nächsten Takt.

### Flexible Größe (Nachtrag, freigegeben)

Das Layout passt sich an die Monitorgröße an:
- **Hochformat:** zum Beispiel 2 × 4. Balken links, Werte rechts darunter.
- **Querformat:** zum Beispiel 4 breit × 3 hoch. Balken links, Werte in zwei Spalten rechts daneben.
- **Größere Monitore:** Die Textgröße wird automatisch so groß gewählt, wie es das Layout noch
  zulässt. Ein 4 × 3 zeigt also alles und dabei größer.
- **Menü:** Es nutzt bei Bedarf zwei Spalten.

## Was beim Bauen offen bleibt

- Genaue Farbwerte. Vorschlag:

  | Rolle | Farbe |
  |---|---|
  | Hintergrund | #0E1F17 |
  | Fläche | #163A28 |
  | Grün | #2E7D4F |
  | Hellgrün | #7FC79A |
  | Bronze | #B0803F |
  | helle Bronze | #D9A85B |
  | dunkle Bronze | #6B4A23 |
  | Text | #E6DCC3 |
  | Rot | #C0392B |
  | Himmel | #24543F |
  | Boden | #5A3D1E |

- Feinlayout, wenn der Monitor doch eine andere Größe hat. Das Layout richtet sich nach
  `getSize()` und muss auch auf anderen Größen lesbar bleiben.
- Prüfung im Simulator: Advanced Monitore, `setPaletteColour`, `blit` und `monitor_touch` müssen
  dafür im Simulator nachgebaut werden.
