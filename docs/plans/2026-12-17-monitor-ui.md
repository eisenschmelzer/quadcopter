# Monitor-UI und Tempomat — Bauplan

**Ziel:** Tempomat (R/V/S) und farbige Monitoranzeige (Flugansicht, Touch-Menü, Horizont) im Pilotrechner.

**Architektur:**
- Alles in `pilot.lua`.
- Eigener Zeichenpuffer, eine `blit`-Zeile pro Monitorzeile, daher kein Flackern und keine
  `window`-API.
- Der Horizont rechnet mit Punkten und gibt sie als 2×3-Klötzchen (Zeichen 128–159) aus.
- fc.lua bleibt unverändert.

**Spec:** `docs/2026-12-17-monitor-ui-design.md`

**Test:** CC-Simulator im Scratchpad (`mock2/`), Cobalt-Syntaxprüfung, HTML-Abbild der Monitore
zur Sichtkontrolle im Browser.

## Feste Werte

- **Tempomat:**
  - Startwert 1,0 Block/s, Schritt ×1,1 bzw. ÷1,1. V aus dem Aus-Zustand ergibt 0,9.
  - Grenzen 0,1 bis vMax. Ohne Reglerliste gilt vMax = 8.
- **Stick:** `fwd` = 1 bei W, −1 bei S, sonst Tempomat / vMax, ohne Tempomat 0.
- **Skala:** logarithmisch von 0,25 bis vMax.
- **Menü:** Textgröße 0,5, Rücksprung nach 30 s.
- **Bildwiederholung:** Flugansicht 5 Hz, Horizont 10 Hz.
- **Farben:** wie in der Spec, gesetzt per `setPaletteColour` nur auf den Monitoren.

## Worauf beim Prüfen achten

1. Vor dem ersten `cfg` sind keine Reglerwerte da: Das Menü zeigt „warte auf Flugrechner“, der
   Tempomat rechnet mit vMax = 8.
2. Der Flugrechner fehlt (keine Messwerte): Die Anzeigen zeigen „---“ und Rot, nichts stürzt ab.
3. Monitor fehlt oder wird abgebaut: Der Pilotrechner läuft weiter und Steuerbefehle gehen raus.
   Das Zeichnen läuft dafür unter `pcall`.
4. vMax wird gesenkt, während der Tempomat darüber liegt: Der Sollwert wird auf vMax begrenzt.
5. Andere Monitorgröße (4×3, 1×1, 3×2): Das Layout passt sich an und überschreibt keine Zeilen.

## Aufgaben

### 1. Simulator: Advanced Monitore
- Größe nach CC-Formel, `round((Bloecke − 0,3125) · 64 / (6 · Textgroesse))` für die Breite, mit
  9 statt 6 für die Höhe.
- Farben pro Zelle, `blit`, `setPaletteColour`, Ereignis `monitor_touch`.
- Monitore: `ship_monitor_0` (2×4), `ship_monitor_1` (1×1).
- HTML-Ausgabe pro Monitor.
- Erwartet: 2×4 bei 0,5 ergibt 36×52, 1×1 ergibt 15×10, 4×3 bei 1 ergibt 39×19.

### 2. Tempomat
- Testszenario `ui1.lua`. Es zeichnet `stick`-Nachrichten des Piloten mit auf und prüft:
  - R: fwd = 1/8.
  - R, R: fwd = 1,21/8.
  - V aus Aus: fwd = 0,9/8.
  - W halten: fwd = 1, danach wieder Tempomat.
  - S: fwd = −1 und Tempomat aus, beim Loslassen fwd = 0.
- Tasten-Wiederholung (`key` mit held = true) zählt wie Tippen.

### 3. `pilot setup` und Konfiguration
- Neue Felder in pilot.cfg: `monitor` (Haupt) und `horizon`. Das alte `"-"` bleibt „keiner“.
- Zuordnen per Antippen. Enter überspringt.
- Test: Szenario tippt erst Monitor 0, dann Monitor 1 an. In pilot.cfg stehen danach beide Namen.

### 4. Zeichenpuffer, Farben, Flugansicht mit automatischer Textgröße
- Die größte Textgröße wird gewählt, bei der das Layout passt:
  - Infospalte mindestens 24 Zeichen breit.
  - Genug Zeilen für 15 Infozeilen plus Kopf, Hinweis und Menüknopf.
  - Bei genug Breite werden es zwei Infospalten.
- Test:
  - 2×4 ergibt Textgröße 0,5, 4×3 ergibt 1.
  - HTML-Abbild ansehen: Balkenfüllung und Soll-Strich stimmen.

### 5. Touch-Menü
- Knöpfe als Trefferflächen.
- −/+ schickt `adjust`. SPEICHERN schickt `save`, SCHWEBE schickt `hover`, LOG schaltet das Log,
  ZURÜCK beendet das Menü.
- Test: Antippen von [+] bei „Lage kp“ erhöht den Wert im Flugrechner. Zurück-Knopf und
  30-s-Rücksprung funktionieren.

### 6. Horizont
- Kreis, Himmel und Boden, Nick-Verschiebung 2° pro Punkt, Roll-Drehung, Kompassbuchstaben auf
  dem Rand, Kurszahl.
- Test:
  - Bei Roll +20° liegt die Horizontlinie rechts tiefer als links.
  - Bei Kurs 90° steht „O“ oben.
  - HTML-Abbild ansehen.

### 7. Abschluss
- Syntaxprüfung.
- `scen1` (vollständiger Flug) ohne Fehler.
- Anzeige bei fehlendem Flugrechner.
