-- pilot.lua - Pilotrechner fuer den Quadcopter
-- Schickt die Steuerbefehle an den Flugrechner (fc.lua) und zeigt seine Messwerte.
-- Das Programm darf jederzeit beendet werden: Der Flugrechner bremst dann ab und haelt die Stelle.
--
-- Aufruf:
--   pilot          Pilotprogramm starten
--   pilot setup    Monitore zuordnen: erst den Hauptmonitor antippen, dann den Horizont-Monitor
--   pilot monitore alle Monitore mit Name und Groesse auflisten (jeder zeigt seine Nummer)
--
-- Monitore (Advanced Monitor, Farben Dunkelgruen/Bronze):
--   Hauptmonitor   Flugansicht mit Geschwindigkeitsbalken (log. Skala, Strich = Soll) und Werten.
--                  Unten "MENUE" antippen: Reglerwerte mit [-]/[+] aendern, speichern, Log.
--                  Die Textgroesse passt sich der Monitorgroesse an.
--   Horizont       kuenstlicher Horizont mit Kompassring (oben = Flugrichtung)
--   Update         Oben rechts steht ein Symbol (update.lua): grau = aktuell, gelb = neue Version im
--                  GitHub-Repo (Abfrage beim Start und alle 5 min). Antippen -> Fenster mit PRUEFEN
--                  (sofort nachsehen) und UPDATE: Flug- und Pilotrechner laden die neue Version und
--                  starten neu, auch im Flug (Live-Patch, kurzes Wackeln).
--
-- Tasten (Tastatur oder Linked Typewriter, die Tasten muessen im Typewriter belegt sein):
--   F / Strg+F    EIN / AUS (am Flugrechner selbst: Enter / Ende)
--   Backspace     NOT-AUS
--   W / S         vorwaerts / rueckwaerts fliegen (solange gedrueckt). W ueberstimmt den Tempomat.
--   Num+ / Num-   Tempomat vorwaerts +10 % / -10 % (startet bei 1 Block/s, ohne Obergrenze;
--                 max. Geschw. gilt nur fuer W).
--                 Halten wiederholt und wird dabei schneller (auch Pfeiltasten).
--                 (nicht R/V: dort liegen viele Mod-Tasten, der Typewriter blockiert nur die erste)
--   S             schaltet den Tempomat aus
--   A / D         nach links / rechts fliegen
--   Leertaste     steigen
--   Shift links   sinken
--   Q / E         nach links / rechts drehen
--   Pfeil hoch    Zielhoehe +1 Block, Pfeil runter -1 Block
--   L             Mess-Log quad_log.csv starten / stoppen
--   Tab           naechsten Reglerwert waehlen, Shift+Tab vorherigen
--   Pfeil links / rechts   gewaehlten Wert verkleinern / vergroessern (-/+ 10 %)
--   0             gewaehlten Wert auf 0
--   H             Schwebedrehzahl sofort uebernehmen (der Flugrechner lernt sie auch selbst)
--   K             Reglerwerte im Flugrechner speichern (fc.cfg)
--   Strg+Q        Pilotprogramm beenden (der Quadcopter haelt die Stelle)
--
-- Einstellungen in pilot.cfg: net und channel muessen zum Flugrechner passen.

local CONFIG_FILE = "pilot.cfg"
local LOG_FILE = "quad_log.csv"
local PATCH_FILE = "pilot.patch"   -- Zustand beim Live-Update
local CHECK_EVERY = 300            -- s zwischen zwei Update-Abfragen
local PROTOCOL = "quadfc1"
local DEFAULTS = {
  net = "quad",        -- wie in fc.cfg
  channel = 4711,      -- wie in fc.cfg
  monitor = "-",       -- Hauptmonitor: "-" = keiner, "" = ersten gefundenen, sonst sein Name ('pilot setup')
  horizon = "-",       -- Horizont-Monitor: "-" = keiner, sonst sein Name ('pilot setup')
  sendRate = 10,       -- Befehle je Sekunde
}

local function loadConfig()
  local cfg = {}
  for k, v in pairs(DEFAULTS) do cfg[k] = v end
  if fs.exists(CONFIG_FILE) then
    local f = fs.open(CONFIG_FILE, "r")
    local t = textutils.unserialize(f.readAll())
    f.close()
    if type(t) ~= "table" then error(CONFIG_FILE .. " ist fehlerhaft", 0) end
    for k, v in pairs(t) do cfg[k] = v end
  else
    local f = fs.open(CONFIG_FILE, "w")
    f.write(textutils.serialize(cfg))
    f.close()
  end
  return cfg
end

local function readFile(name)
  local f = fs.open(name, "r")
  if not f then return nil end
  local text = f.readAll()
  f.close()
  return text
end

local function writeFile(name, text)
  local f = fs.open(name, "w")
  f.write(text)
  f.close()
end

-- update.lua als Bibliothek laden (nil, wenn es sie nicht gibt)
local function loadUpdater()
  if not fs.exists("update.lua") then return nil end
  local fn = loadfile("update.lua")
  if not fn then return nil end
  local ok, m = pcall(fn, "lib")
  return ok and type(m) == "table" and m or nil
end

local function saveConfig(cfg)
  local f = fs.open(CONFIG_FILE, "w")
  f.write(textutils.serialize(cfg))
  f.close()
end

local function fmt(v, f) if type(v) ~= "number" then return "?" end return (f or "%.1f"):format(v) end

---------------------------------------------------------------- Monitor-UI
-- Farben: die 16 Monitorfarben werden umdefiniert (nur auf den Monitoren, nicht am Rechner).
-- Index = Blit-Zeichen 0..f
local PAL = {
  ["0"] = 0xE6DCC3,  -- Text (Sand)
  ["1"] = 0xB0803F,  -- Bronze
  ["2"] = 0xD9A85B,  -- helle Bronze
  ["3"] = 0x6B4A23,  -- dunkle Bronze
  ["4"] = 0x2C6157,  -- Himmel
  ["5"] = 0x5A3D1E,  -- Boden
  ["6"] = 0x7FC79A,  -- Hellgruen
  ["7"] = 0x2E7D4F,  -- Gruen
  ["8"] = 0x163A28,  -- Flaeche
  ["9"] = 0x55615A,  -- Grau (keine Daten)
  ["a"] = 0xC0392B,  -- Rot
  ["b"] = 0xE0C040,  -- Gelb
  ["c"] = 0xFFFFFF,  -- Weiss (Symbole)
  ["d"] = 0x9DA89F,  -- Text gedimmt
  ["e"] = 0x08120D,  -- Rahmen ausserhalb des Horizonts
  ["f"] = 0x0E1F17,  -- Hintergrund
}
local K = { text = "0", bronze = "1", lbronze = "2", dbronze = "3", sky = "4", ground = "5", lgreen = "6",
  green = "7", panel = "8", grey = "9", red = "a", yellow = "b", white = "c", dim = "d", frame = "e", bg = "f" }
local HEXS = "0123456789abcdef"

local function setPalette(mon)
  for c, v in pairs(PAL) do
    local i = HEXS:find(c, 1, true) - 1
    pcall(mon.setPaletteColour, 2 ^ i, v)
  end
end

-- Zeichenpuffer: Zeichen + Vorder-/Hintergrund je Zelle, ausgegeben mit einer blit-Zeile je Zeile.
-- Nur geaenderte Zeilen werden geschickt, deshalb flackert nichts.
local function newCanvas(w, h)
  local cv = { w = w, h = h, ch = {}, fg = {}, bg = {}, sent = {} }
  function cv.clear(bg)
    for y = 1, h do
      cv.ch[y], cv.fg[y], cv.bg[y] = {}, {}, {}
      for x = 1, w do cv.ch[y][x], cv.fg[y][x], cv.bg[y][x] = " ", K.text, bg or K.bg end
    end
  end
  function cv.put(x, y, c, fg, bg)
    if y >= 1 and y <= h and x >= 1 and x <= w then
      cv.ch[y][x] = c
      if fg then cv.fg[y][x] = fg end
      if bg then cv.bg[y][x] = bg end
    end
  end
  function cv.text(x, y, s, fg, bg)
    s = tostring(s)
    for i = 1, #s do cv.put(x + i - 1, y, s:sub(i, i), fg, bg) end
  end
  function cv.fill(x, y, fw, fh, bg)
    for yy = y, y + fh - 1 do for xx = x, x + fw - 1 do cv.put(xx, yy, " ", nil, bg) end end
  end
  -- 2x3-Kloetzchen: pixel(px, py) liefert die Farbe des Punkts (Punkte 1-basiert).
  -- Ein Zeichenfeld kann nur zwei Farben; prio (z.B. der Soll-Strich) bleibt dabei immer sichtbar.
  function cv.pixels(x0, y0, cw, chh, pixel, prio)
    for cy = 0, chh - 1 do
      for cx = 0, cw - 1 do
        local p, count = {}, {}
        for i = 0, 5 do
          local c = pixel(cx * 2 + (i % 2) + 1, cy * 3 + math.floor(i / 2) + 1)
          p[i + 1] = c
          count[c] = (count[c] or 0) + 1
        end
        -- zwei haeufigste Farben; seltene dritte Farben bekommen die naechste davon
        local first, second
        for c, n in pairs(count) do
          if not first or n > count[first] then second = first; first = c
          elseif not second or n > count[second] then second = c end
        end
        if prio and count[prio] and first ~= prio then second = prio end
        local bgc = p[6]
        if bgc ~= first and bgc ~= second then bgc = first end
        local fgc = (bgc == first) and (second or first) or first
        local bits = 0
        for i = 1, 5 do if p[i] == fgc and fgc ~= bgc then bits = bits + 2 ^ (i - 1) end end
        cv.put(x0 + cx, y0 + cy, string.char(128 + bits), fgc, bgc)
      end
    end
  end
  function cv.flush(mon, force)
    for y = 1, h do
      local t, f, b = table.concat(cv.ch[y]), table.concat(cv.fg[y]), table.concat(cv.bg[y])
      local key = t .. f .. b
      if force or cv.sent[y] ~= key then
        mon.setCursorPos(1, y)
        mon.blit(t, f, b)
        cv.sent[y] = key
      end
    end
  end
  cv.clear()
  return cv
end

-- Grosse Schrift aus 2x3-Kloetzchen: 3x5 Punkte je Zeichen. Mit Faktor k ist jeder Punkt k x k
-- Kloetzchen gross; ein Zeichen belegt dann 2k Spalten und 2k Zeilen (k = 1: etwa doppelte
-- Textgroesse). Der Punkt ist nur halb so breit.
local BIG = {
  ["0"] = { "111", "101", "101", "101", "111" }, ["1"] = { "010", "110", "010", "010", "111" },
  ["2"] = { "111", "001", "111", "100", "111" }, ["3"] = { "111", "001", "111", "001", "111" },
  ["4"] = { "101", "101", "111", "001", "001" }, ["5"] = { "111", "100", "111", "001", "111" },
  ["6"] = { "111", "100", "111", "101", "111" }, ["7"] = { "111", "001", "001", "010", "010" },
  ["8"] = { "111", "101", "111", "101", "111" }, ["9"] = { "111", "101", "111", "001", "111" },
  ["-"] = { "000", "000", "111", "000", "000" }, [" "] = { "000", "000", "000", "000", "000" },
  ["Y"] = { "101", "101", "010", "010", "010" }, ["R"] = { "110", "101", "110", "101", "101" },
  ["P"] = { "110", "101", "110", "100", "100" }, ["M"] = { "101", "111", "111", "101", "101" },
  ["/"] = { "001", "001", "010", "100", "100" },
  ["."] = { "0", "0", "0", "0", "1" },
}
local function bigWidth(s)
  local n = 0
  for i = 1, #s do n = n + ((s:sub(i, i) == ".") and 1 or 2) end
  return n
end
local function bigText(cv, x, y, s, fg, bg, k)
  k = k or 1
  local cols, px = bigWidth(s) * k, {}   -- px[spalte] = Glyphe + Spalte darin
  for i = 1, #s do
    local g = BIG[s:sub(i, i)] or BIG[" "]
    for c = 1, #g[1] do px[#px + 1] = { g, c } end
    px[#px + 1] = false                  -- Abstand
  end
  cv.pixels(x, y, cols, 2 * k, function(pxX, pxY)
    local e, r = px[math.floor((pxX - 1) / k) + 1], math.floor((pxY - 1) / k) + 1
    if e and r <= 5 and e[1][r]:sub(e[2], e[2]) == "1" then return fg end
    return bg
  end)
end
-- Zahl gross: mit einer Nachkommastelle, wenn sie in die Breite passt
local function bigNum(v, width, k)
  if type(v) ~= "number" then return "---" end
  local s = ("%.1f"):format(v)
  if bigWidth(s) * (k or 1) > width then s = ("%.0f"):format(v) end
  return s
end

local function f1(v, fmtS) if type(v) ~= "number" then return "---" end return (fmtS or "%.1f"):format(v) end
local COMPASS8 = { "N", "NO", "O", "SO", "S", "SW", "W", "NW" }
local function compass(h)
  if type(h) ~= "number" then return "--" end
  return COMPASS8[math.floor(((h % 360) + 22.5) / 45) % 8 + 1]
end

-- Logarithmische Skala 0,25 .. vMax -> 0..1
local function logFrac(v, vmax)
  if type(v) ~= "number" or v <= 0.25 then return 0 end
  local lo, hi = math.log(0.25), math.log(math.max(vmax, 0.5))
  return math.max(0, math.min(1, (math.log(v) - lo) / (hi - lo)))
end

-- Layout der Flugansicht fuer w x h Zeichen, nil wenn es nicht passt
local INFO_LINES = 15
local function flightLayout(w, h)
  local labelW = 3
  local barW = math.max(3, math.min(12, math.floor((w - labelW) * 0.25)))
  if w - (labelW + barW + 3) < 20 then barW = 3 end   -- schmale Monitore: Werte gehen vor
  local infoX = labelW + barW + 4
  local infoW = w - infoX + 1
  local midTop, midBot = 3, h - 2
  local rows = midBot - midTop + 1
  local cols = math.max(1, math.floor(infoW / 24))
  if infoW < 20 or rows < math.ceil(INFO_LINES / cols) or rows < 8 then return nil end
  return { w = w, h = h, labelW = labelW, barX = labelW + 2, barW = barW, infoX = infoX, infoW = infoW,
    cols = cols, colW = math.floor(infoW / cols), midTop = midTop, midBot = midBot, rows = rows }
end

-- Groesste Textgroesse, bei der das Layout passt (0,5 als Rueckfall)
-- Kompakt (schmale Monitore wie 2x4): Balken links, rechts nur Hoehe/Ziel, Getriebe und Schwebe-RPM,
-- dafuer grosse Schrift
-- k = Groesse der grossen Ziffern (siehe bigText). Rechts braucht "105.3" 9k Spalten,
-- untereinander stehen 4 Werte (je 2k Zeilen) plus 3 kleine Ueberschriften und 2 Abstaende.
local function compactLayout(w, h, k)
  local labelW, need = 3, 9 * k
  local barW = math.min(12, w - labelW - 3 - need)
  if barW < 3 then return nil end
  local infoX = labelW + barW + 4
  local infoW = w - infoX + 1
  local midTop, midBot = 3, h - 2
  local rows = midBot - midTop + 1
  if rows < 8 * k + 5 then return nil end
  local lab = (rows >= 8 * k + 7) and 2 or 1   -- Ueberschriften Y/RPM gross, wenn Platz ist
  return { compact = true, k = k, lab = lab, w = w, h = h, labelW = labelW, barX = labelW + 2, barW = barW,
    infoX = infoX, infoW = infoW, midTop = midTop, midBot = midBot, rows = rows }
end

-- Flugansicht: Kompaktansicht mit moeglichst grossen Ziffern (Textgroesse x Ziffernfaktor).
-- Textgroesse mindestens 1, damit Kopfzeile und MENUE lesbar bleiben; 0,5 nur als Rueckfall.
local function pickFlightScale(mon)
  local best
  for _, minS in ipairs({ 1, 0.5 }) do
    for s = 5, minS, -0.5 do
      mon.setTextScale(s)
      local w, h = mon.getSize()
      for k = 6, 1, -1 do
        local L = compactLayout(w, h, k)
        if L then
          if not best or s * k > best.score + 1e-9 then best = { s = s, L = L, score = s * k } end
          break
        end
      end
    end
    if best then break end
  end
  if best then
    mon.setTextScale(best.s)
    return best.L
  end
  mon.setTextScale(0.5)
  return flightLayout(mon.getSize())
end

local function gearText(m)
  if type(m.gearShift) ~= "number" then return "---" end
  return ("%g/16"):format(math.floor(m.gearShift / 16 * 10 + 0.5) / 10)
end

local function drawFlight(cv, L, d)
  cv.clear(K.bg)
  local m, online = d.tel or {}, d.online
  -- Kopf
  local st, stc = "KEIN FLUGRECHNER", K.red
  if online then
    st = m.status or "?"
    stc = st == "NOTLAUF" and K.yellow or m.armed and K.lgreen or (tostring(st):find("NOT") and K.red or K.bronze)
  end
  cv.fill(1, 1, L.w, 1, K.panel)
  local right = online and (f1(m.hz, "%.0f") .. " Hz") or ""
  local hits = {}
  local icon = d.upd and d.upd.lib
  if icon then right = right .. "    " end   -- Platz fuer das Update-Symbol
  if L.compact then
    if not online then st = "KEIN FC" end
    cv.text(2, 1, tostring(st):sub(1, L.w - #right - 3), stc, K.panel)
  else
    cv.text(2, 1, "PILOT", K.lbronze, K.panel)
    cv.text(8, 1, "[" .. st .. "]", stc, K.panel)
  end
  cv.text(L.w - #right, 1, right, K.dim, K.panel)
  if icon then
    -- Update-Symbol in der Ecke oben rechts (3 breit, damit es sich gut antippen laesst)
    -- gelb = neue Version da, sonst unauffaellig (Antippen oeffnet trotzdem das Fenster)
    if d.upd.newer then cv.text(L.w - 2, 1, " \24 ", K.bg, K.yellow) else cv.text(L.w - 2, 1, " \24 ", K.dim, K.dbronze) end
    hits[#hits + 1] = { x1 = L.w - 2, x2 = L.w, y = 1, action = "upd" }
  end
  for x = 1, L.w do cv.put(x, 2, "\140", K.dbronze, K.bg) end

  -- Balken: Ist vorwaerts (Fuellung), Soll (Strich), log 0,25..vMax
  local vmax = d.vMax
  local need = math.max(d.cruise or 0, (online and m.vf) or 0)
  while vmax < need do vmax = vmax * 2 end   -- Skala waechst mit, wenn der Tempomat ueber vMax geht
  local bx, bw, top, bot = L.barX, L.barW, L.midTop + 1, L.midBot - 1
  local rows = bot - top + 1
  local hp = rows * 3
  local vf = online and m.vf or nil
  local fillPx = math.floor(logFrac(vf, vmax) * hp + 0.5)
  local soll = d.fwdSoll   -- Bl/s oder nil
  local sollPx = soll and math.max(1, math.floor(logFrac(soll, vmax) * hp + 0.5)) or nil
  local fillC = online and K.bronze or K.grey
  cv.pixels(bx, top, bw, rows, function(px, py)
    local fromBot = hp - py + 1
    if sollPx and fromBot == sollPx then return K.white end
    if fromBot <= fillPx then return fillC end
    return K.panel
  end, K.white)
  -- Rahmen und Skala
  for y = top, bot do cv.put(bx - 1, y, "\149", K.dbronze, K.bg); cv.put(bx + bw, y, "\149", K.dbronze, K.bg) end
  local ticks, v = {}, 0.25
  while v < vmax * 0.95 do ticks[#ticks + 1] = v; v = v * 2 end
  ticks[#ticks + 1] = vmax
  local lastY
  for i = #ticks, 1, -1 do local tv = ticks[i]
    local y = bot - math.floor(logFrac(tv, vmax) * (rows - 1) + 0.5)
    if tv <= 0.25 then y = bot end
    if not lastY or y - lastY >= 2 then   -- zu dicht an der letzten Marke: weglassen
      lastY = y
      local lab = tv < 1 and (("%.2f"):format(tv):gsub("^0", ""):gsub("0$", ""))
        or tv >= 1000 and ("%gk"):format(math.floor(tv / 100) / 10)
        or ("%g"):format(math.floor(tv * 10 + 0.5) / 10)
      cv.text(L.labelW - #lab + 1, y, lab, K.dim, K.bg)
    end
  end
  if sollPx then
    local y = bot - math.floor((sollPx - 1) / 3)
    cv.put(bx - 1, y, "\16", K.white, K.bg)
    cv.put(bx + bw, y, "\17", K.white, K.bg)
  end
  cv.text(math.max(1, bx + math.floor((bw - 4) / 2)), L.midTop, "Bl/s", K.dim, K.bg)
  if online and type(m.vf) == "number" and m.vf < -0.05 then
    cv.text(1, L.midBot, ("rw %.1f"):format(-m.vf):sub(1, L.infoX - 2), K.yellow, K.bg)
  end

  -- Werte
  local function val(c) return online and c or K.grey end
  if L.compact then
    -- Hoehe, Getriebe und RPM gross (Faktor k), Ueberschriften gross oder klein je nach Platz
    local x, W, k, lab = L.infoX, L.infoW, L.k or 1, L.lab or 1
    local used = 8 * k + 1 + 2 * lab
    local gap = math.max(1, math.min(3 * k, math.floor((L.rows - used) / 2)))
    local function label(y, t)
      if lab == 2 then bigText(cv, x, y, t, K.lbronze, K.bg) else cv.text(x, y, t:sub(1, W), K.lbronze, K.bg) end
    end
    local y = L.midTop
    label(y, "Y"); y = y + lab
    bigText(cv, x, y, bigNum(online and m.y, W, k), val(K.white), K.bg, k); y = y + 2 * k
    bigText(cv, x, y, bigNum(online and m.holdY, W, k), val(K.dim), K.bg, k); y = y + 2 * k + gap
    cv.text(x, y, ("Getriebe"):sub(1, W), K.lbronze, K.bg); y = y + 1
    local g = online and gearText(m) or "---"
    if bigWidth(g) * k > W then g = g:gsub("/16$", "") end
    bigText(cv, x, y, g, val(K.text), K.bg, k); y = y + 2 * k + gap
    label(y, "RPM"); y = y + lab
    bigText(cv, x, y, bigNum(online and m.hoverRpm, W, k), val(K.text), K.bg, k)
  else
  local items = {
    { "TEMPOMAT", d.cruise and "AN" or "aus", d.cruise and K.lgreen or K.bronze },
    { "Soll", soll and ("%.2f Bl/s"):format(soll) or "-", K.white },
    { "Ist", f1(vf, "%.2f") .. " Bl/s", val(K.lbronze) },
    { "seitl.", f1(online and m.vr, "%.2f") .. " Bl/s", val(K.text) },
    { "Hoehe", f1(online and m.y), val(K.text) },
    { "Ziel", f1(online and m.holdY), val(K.text) },
    { "Steigen", f1(online and m.vy, "%+.1f"), val(K.text) },
    { "Kurs", online and (("%03.0f "):format((m.heading or 0) % 360) .. compass(m.heading)) or "---", val(K.text) },
    { "Nick/Roll", online and (f1(m.pitch) .. " / " .. f1(m.roll)) or "---", val(K.text) },
    { "Getriebe", online and gearText(m) or "---", val(K.text) },
    { "Heck L/R", online and (("%3.0f%%/%3.0f%%"):format((m.tailL or 0) * 100, (m.tailR or 0) * 100)) or "---", val(K.text) },
    { "Lava", online and (f1(m.fuelL, "%.0f") .. "/" .. f1(m.fuelR, "%.0f")) or "---", val(K.text) },
    { "Schwebe", f1(online and m.hoverRpm) .. " RPM", val(K.text) },
    { "Pos", online and (f1(m.x, "%.0f") .. " " .. f1(m.z, "%.0f")) or "---", val(K.text) },
    { "Log", d.logOn and "AN" or "aus", d.logOn and K.lgreen or K.dim },
  }
  local perCol = math.ceil(#items / L.cols)
  local gap = math.max(1, math.min(3, math.floor(L.rows / perCol)))   -- bei viel Platz Leerzeilen
  for i, it in ipairs(items) do
    local col = math.floor((i - 1) / perCol)
    local row = (i - 1) % perCol
    local x = L.infoX + col * L.colW
    local y = L.midTop + row * gap
    local labW = math.min(9, L.colW - 11)
    cv.text(x, y, it[1]:sub(1, labW), K.dim, K.bg)
    cv.text(x + labW + 1, y, tostring(it[2]):sub(1, L.colW - labW - 1), it[3], K.bg)
  end
  end

  -- Hinweis und Menue-Knopf
  local msg = d.note ~= "" and d.note or (online and m.msg or "") or ""
  cv.text(2, L.h - 1, tostring(msg):sub(1, L.w - 2), K.lbronze, K.bg)
  cv.fill(1, L.h, L.w, 1, K.bronze)
  local lab = "MENUE"
  cv.text(math.floor((L.w - #lab) / 2) + 1, L.h, lab, K.bg, K.bronze)
  hits[#hits + 1] = { x1 = 1, x2 = L.w, y = L.h, action = "menu" }
  return hits
end

-- Update-Fenster: was im Repo liegt, was installiert ist, Knopf UPDATE
local function drawUpdate(cv, w, h, d)
  cv.clear(K.bg)
  local u = d.upd or {}
  local hits = {}
  local function button(x, y, label, action, fg, bg)
    cv.text(x, y, label, fg or K.bg, bg or K.bronze)
    hits[#hits + 1] = { x1 = x, x2 = x + #label - 1, y = y, action = action }
    return x + #label + 1
  end
  cv.fill(1, 1, w, 1, K.panel)
  cv.text(2, 1, "UPDATE", K.lbronze, K.panel)
  button(w - 9, 1, " ZURUECK ", "back")
  for x = 1, w do cv.put(x, 2, "\140", K.dbronze, K.bg) end
  local y = 3
  local function line(t, c)
    if y <= h - 4 then cv.text(2, y, tostring(t):sub(1, w - 2), c or K.text, K.bg) end
    y = y + 1
  end
  if not u.lib then
    line("update.lua fehlt auf dem Pilotrechner", K.yellow)
  elseif u.avail then
    line(("Im Repo:       Version %d"):format(u.avail.version), K.white)
  else
    line(u.err and ("Repo nicht erreichbar: " .. u.err) or "Repo: wird abgefragt ...", K.yellow)
  end
  line(("Pilotrechner:  Version %d"):format(u.ver or 0), K.text)
  if not d.online then
    line("Flugrechner:   nicht verbunden", K.grey)
  elseif not u.fcUpd then
    line("Flugrechner:   ohne Update-Funktion: einmal 'update', dann fc neu starten", K.yellow)
  else
    line(("Flugrechner:   Version %d"):format(u.fcVer or 0), K.text)
  end
  y = y + 1
  if u.avail and type(u.avail.note) == "string" then
    for para in (u.avail.note .. "\n"):gmatch("(.-)\n") do
      repeat
        line(para:sub(1, w - 2), K.lbronze)
        para = para:sub(w - 1)
      until para == ""
    end
  end
  cv.text(2, h - 2, ("Live-Patch: Rotoren laufen weiter, kurzes Wackeln."):sub(1, w - 2), K.dim, K.bg)
  cv.text(2, h - 1, tostring(d.note ~= "" and d.note or u.state or ""):sub(1, w - 2), K.lbronze, K.bg)
  local x = 1
  if u.lib then
    if u.newer then x = button(x, h, " UPDATE ", "doupdate", K.bg, K.lgreen) end
    x = button(x, h, " PRUEFEN ", "check")
    if not u.newer and u.avail then cv.text(x, h, "alles aktuell", K.lgreen, K.bg) end
  end
  return hits
end

-- Menue: Reglerwerte mit [-] [+], Knoepfe unten
local function drawMenu(cv, w, h, d)
  cv.clear(K.bg)
  local hits = {}
  local function button(x, y, label, action, fg, bg)
    cv.text(x, y, label, fg or K.bg, bg or K.bronze)
    hits[#hits + 1] = { x1 = x, x2 = x + #label - 1, y = y, action = action }
    return x + #label + 1
  end
  cv.fill(1, 1, w, 1, K.panel)
  cv.text(2, 1, "MENUE  Reglerwerte", K.lbronze, K.panel)
  button(w - 9, 1, " ZURUECK ", "back")
  for x = 1, w do cv.put(x, 2, "\140", K.dbronze, K.bg) end
  local tune = d.tune
  if not tune then
    cv.text(2, 4, "warte auf Flugrechner ...", K.dim, K.bg)
  else
    local colW = math.max(32, math.floor(w / math.max(1, math.floor(w / 34))))
    local cols = math.max(1, math.floor(w / colW))
    local rowsAvail = h - 6
    -- bei viel Platz jede zweite Zeile frei: groessere Abstaende zum Antippen
    local gapR = (rowsAvail >= math.ceil(#tune / cols) * 2) and 2 or 1
    local slots = math.floor(rowsAvail / gapR)
    local perPage = slots * cols
    local pages = math.max(1, math.ceil(#tune / perPage))
    d.page = math.max(1, math.min(d.page or 1, pages))
    local first = (d.page - 1) * perPage + 1
    for i = first, math.min(#tune, first + perPage - 1) do
      local e = tune[i]
      local k = i - first
      local col, row = math.floor(k / slots), k % slots
      local x, y = 1 + col * colW, 3 + row * gapR
      local sel = (i == d.selected)
      local bg = sel and K.panel or K.bg
      cv.fill(x, y, colW - 1, 1, bg)
      local v = e.value
      local vs = type(v) == "number" and (("%.4g"):format(v)) or tostring(v)
      cv.text(x + 1, y, tostring(e.label):sub(1, colW - 18), sel and K.lbronze or K.text, bg)
      cv.text(x + colW - 17, y, ("%7s"):format(vs:sub(1, 7)), K.white, bg)
      button(x + colW - 9, y, "[-]", { "adjust", i, -1 }, K.text, K.dbronze)
      button(x + colW - 5, y, "[+]", { "adjust", i, 1 }, K.text, K.green)
    end
    if pages > 1 then
      button(1, h - 2, " < ", "prev")
      button(w - 2, h - 2, " > ", "next")
      cv.text(5, h - 2, (("Seite %d/%d"):format(d.page, pages)):sub(1, math.max(0, w - 8)), K.dim, K.bg)
    end
  end
  cv.text(2, h - 1, tostring(d.note or ""):sub(1, w - 2), K.lbronze, K.bg)
  local x = 1
  x = button(x, h, " SPEICHERN ", "save", K.bg, K.lgreen)
  x = button(x, h, " SCHWEBE ", "hover")
  button(x, h, d.logOn and " LOG AUS " or " LOG AN ", "log")
  return hits
end

-- Kuenstlicher Horizont mit Kompassring
local function drawHorizon(cv, w, h, d)
  cv.clear(K.frame)
  local m, online = d.tel or {}, d.online
  local pw, ph = w * 2, h * 3
  local cx, cy = pw / 2 + 0.5, ph / 2 + 0.5
  local R = math.min(pw, ph) / 2 - 1
  local roll = math.rad(online and m.roll or 0)
  local pitch = online and m.pitch or 0
  local o = pitch / 2   -- 2 Grad je Punkt; Nase hoch -> Horizont tiefer
  local ux, uy = -math.sin(roll), -math.cos(roll)   -- "oben" der Welt auf dem Schirm
  local p0x, p0y = -ux * o, -uy * o
  local sky, ground = online and K.sky or K.grey, online and K.ground or K.panel
  cv.pixels(1, 1, w, h, function(px, py)
    local dx, dy = px - cx, py - cy
    if dx * dx + dy * dy > R * R then return K.frame end
    -- Copter-Symbol: Fluegel links/rechts, Punkt in der Mitte
    local ady = math.abs(dy)
    if ady < 0.6 and ((math.abs(dx) >= R * 0.25 and math.abs(dx) <= R * 0.6) or math.abs(dx) < 0.6) then return K.yellow end
    if (dx - p0x) * ux + (dy - p0y) * uy > 0 then return sky end
    return ground
  end, K.yellow)
  -- Kompass: Buchstaben auf dem Rand, oben = Flugrichtung
  local hd = online and m.heading or 0
  for _, c in ipairs({ { "N", 0 }, { "O", 90 }, { "S", 180 }, { "W", 270 } }) do
    local rel = math.rad(c[2] - hd)
    local x = cx + (R - 1) * math.sin(rel)
    local y = cy - (R - 1) * math.cos(rel)
    local col = math.floor((x - 1) / 2) + 1
    local row = math.floor((y - 1) / 3) + 1
    col = math.max(1, math.min(w, col)); row = math.max(1, math.min(h, row))
    cv.put(col, row, c[1], c[1] == "N" and K.red or K.lbronze, K.frame)
  end
  cv.text(1, 1, online and ("%03.0f"):format(hd % 360) or "---", online and K.white or K.grey, K.frame)
  if not online then cv.text(math.floor(w / 2) - 1, math.ceil(h / 2), "---", K.red, K.frame) end
end

---------------------------------------------------------------- Monitore zuordnen

-- Zeigen zwei Monitornamen auf denselben Bildschirm? (manche Schiffs-Peripherien haben mehrere Namen)
-- Test: Textgroesse ueber b aendern und schauen, ob sich die Groesse von a mitaendert.
local function sameMonitor(a, b)
  if a == b then return true end
  local ok, same = pcall(function()
    a.setTextScale(0.5)
    local w0 = a.getSize()
    b.setTextScale(1)
    local w1 = a.getSize()
    b.setTextScale(0.5)
    return w1 ~= w0
  end)
  return ok and same
end

local function monitorNames()
  local list = {}
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.getType(n) == "monitor" then list[#list + 1] = n end
  end
  return list
end

local function labelMonitor(m, line1, line2, bg)
  pcall(function()
    m.setTextScale(0.5)
    m.setBackgroundColour(bg or colours.black)
    m.setTextColour(colours.white)
    m.clear()
    m.setCursorPos(1, 1)
    m.write(line1)
    if line2 then m.setCursorPos(1, 2) m.write(line2) end
  end)
end

-- 'pilot monitore': alle Monitore mit Name, Groesse und doppelten Namen auflisten
local function listMonitors()
  local names = monitorNames()
  local cols = { colours.red, colours.green, colours.blue, colours.orange, colours.purple, colours.cyan, colours.brown }
  for i, n in ipairs(names) do
    local m = peripheral.wrap(n)
    labelMonitor(m, "#" .. i, n, cols[(i - 1) % #cols + 1])
    local ok, w, h = pcall(m.getSize)
    local alias = {}
    for j, o in ipairs(names) do
      if j ~= i and sameMonitor(m, peripheral.wrap(o)) then alias[#alias + 1] = o end
    end
    print(("#%d %s  %sx%s%s"):format(i, n, ok and w or "?", ok and h or "?",
      #alias > 0 and ("  = derselbe wie " .. table.concat(alias, ", ")) or ""))
  end
  print("Jeder Monitor zeigt jetzt seine Nummer.")
end

local function setup()
  local cfg = loadConfig()
  local function ask(what)
    print("Tippe den " .. what .. " an (Rechtsklick auf den Monitor).")
    print("Taste N = keiner.")
    for _, n in ipairs(monitorNames()) do
      if n ~= cfg.monitor or what == "Hauptmonitor" then labelMonitor(peripheral.wrap(n), what .. "?", n) end
    end
    while true do
      local e, a = os.pullEvent()
      if e == "monitor_touch" then print("  -> " .. a) return a end
      if e == "key" and a == keys.n then print("  -> keiner") return "-" end
    end
  end
  cfg.monitor = "-"
  cfg.monitor = ask("Hauptmonitor")
  if cfg.monitor ~= "-" then labelMonitor(peripheral.wrap(cfg.monitor), "HAUPTMONITOR", cfg.monitor, colours.green) end
  while true do
    cfg.horizon = ask("Horizont-Monitor")
    if cfg.horizon == "-" or cfg.monitor == "-" then break end
    if cfg.horizon ~= cfg.monitor and not sameMonitor(peripheral.wrap(cfg.horizon), peripheral.wrap(cfg.monitor)) then break end
    print("Das ist der Hauptmonitor (ggf. unter anderem Namen). Bitte den kleinen antippen.")
    labelMonitor(peripheral.wrap(cfg.monitor), "HAUPTMONITOR", cfg.monitor, colours.green)
  end
  for _, n in ipairs(monitorNames()) do labelMonitor(peripheral.wrap(n), "") end
  if cfg.monitor ~= "-" then labelMonitor(peripheral.wrap(cfg.monitor), "HAUPTMONITOR", cfg.monitor, colours.green) end
  if cfg.horizon ~= "-" then labelMonitor(peripheral.wrap(cfg.horizon), "HORIZONT", cfg.horizon, colours.blue) end
  saveConfig(cfg)
  print("Hauptmonitor: " .. cfg.monitor .. "   Horizont: " .. cfg.horizon)
  print("Gespeichert in " .. CONFIG_FILE .. ". Start mit: pilot")
end

local function run(patchStart)
  local cfg = loadConfig()
  local modem = peripheral.find("modem", function(_, m) return not m.isWireless() end)
  if not modem then error("Kein Wired Modem am Pilotrechner.", 0) end
  modem.open(cfg.channel)

  local held = {}
  local tel, telT = nil, -100
  local tune, tuneIndex, cfgVersion = nil, 1, nil
  local note = ""
  local logFile, logLines = nil, 0
  local running = true

  -- Update (update.lua): Abfrage im Hintergrund, Live-Patch auf Knopfdruck
  local upd = loadUpdater()
  local myVer = upd and upd.localVersion() or 0
  local avail, updErr, updState = nil, nil, nil   -- Stand im Repo / letzter Fehler / Fortschritt
  local checkNow, updWanted, patchDl = false, false, nil   -- checkNow: true / "fresh" (ueber Commit-ID)
  local patch
  if patchStart then
    patch = textutils.unserialize(readFile(PATCH_FILE) or "")
    if type(patch) ~= "table" then patch = nil end
  end
  if fs.exists(PATCH_FILE) then fs.delete(PATCH_FILE) end

  local function send(msg)
    msg.proto, msg.net, msg.from = PROTOCOL, cfg.net, "pilot"
    modem.transmit(cfg.channel, cfg.channel, msg)
  end

  local function axis(minus, plus) return (held[plus] and 1 or 0) - (held[minus] and 1 or 0) end
  local function shiftDown() return held[keys.leftShift] or held[keys.rightShift] end
  local function ctrlDown() return held[keys.leftCtrl] or held[keys.rightCtrl] end

  -- Tempomat vorwaerts: Num+ +10 %, Num- -10 % (geteilt durch 1,1, damit R und V sich aufheben), S aus
  local cruise = nil   -- Soll in Bloecken/s oder nil = aus
  if patch then
    -- Live-Update: Tempomat, Log und gewaehlten Wert der vorigen Version uebernehmen
    cruise = tonumber(patch.cruise)
    tuneIndex = tonumber(patch.tuneIndex) or 1
    if patch.log then
      logFile = fs.open(LOG_FILE, "a")
      logLines = tonumber(patch.logLines) or 0
    end
    note = ("Update aktiv: Pilot Version %d"):format(myVer)
  end
  local function vMax()
    if tune then
      for _, e in ipairs(tune) do
        if e.key == "vMax" and tonumber(e.value) and tonumber(e.value) > 0 then return tonumber(e.value) end
      end
    end
    return 8
  end
  local function cruiseStep(up)
    local v = cruise or 1
    if cruise or not up then v = up and v * 1.1 or v / 1.1 end
    cruise = math.max(0.1, math.min(1000, v))   -- 1000 Bl/s nur gegen Zahlenueberlauf
  end

  local function stick()
    local fwd = axis(keys.s, keys.w)
    if fwd == 0 and not held[keys.w] and not held[keys.s] and cruise then
      fwd = cruise / vMax()   -- darf > 1 sein, der Flugrechner laesst das vorwaerts zu
    end
    return { type = "stick", fwd = fwd, right = axis(keys.a, keys.d),
      up = axis(keys.leftShift, keys.space), turn = axis(keys.q, keys.e) }
  end

  local COLS = { "t", "armed", "pitch", "roll", "heading", "x", "y", "z", "vf", "vr", "vy", "rateH",
    "tPitch", "tRoll", "tvf", "tvr", "tvz", "tYaw", "holdY", "holdH", "uP", "uR", "coll", "uY",
    "FL", "FR", "BL", "BR", "gearShift", "tailL", "tailR", "press", "hz", "hoverRpm" }

  local function toggleLog()
    if logFile then
      logFile.close()
      logFile = nil
      note = "Log gestoppt: " .. logLines .. " Zeilen in " .. LOG_FILE
    else
      logFile = fs.open(LOG_FILE, "w")
      logFile.writeLine(table.concat(COLS, ";"))
      logLines = 0
      cfgVersion = nil   -- Reglerwerte beim naechsten Telegramm ins Log schreiben
      send({ type = "getcfg" })
      note = "Log laeuft -> " .. LOG_FILE
    end
  end

  local function logTel(m)
    if not logFile then return end
    local row = {}
    for i, k in ipairs(COLS) do
      local v = m[k]
      if type(v) == "boolean" then v = v and 1 or 0
      elseif type(v) == "number" then v = (i == 1) and ("%.2f"):format(v) or ("%.3f"):format(v)
      elseif v == nil then v = "" end
      row[i] = tostring(v)
    end
    logFile.writeLine(table.concat(row, ";"))
    logLines = logLines + 1
    if logLines % 20 == 0 then logFile.flush() end
  end

  local function logCfg()
    if not logFile or not tune then return end
    local parts = {}
    for _, e in ipairs(tune) do parts[#parts + 1] = e.key .. "=" .. tostring(e.value) end
    logFile.writeLine("#cfg " .. table.concat(parts, " "))
  end

  local function draw(t, lines)
    t.clear()
    for i, line in ipairs(lines) do
      t.setCursorPos(1, i)
      t.write(line)
    end
  end

  local function show()
    local m = tel or {}
    local online = os.clock() - telT < 1
    local lines = {
      ("Pilot [%s]%s"):format(online and (m.status or "?") or "kein Flugrechner",
        online and m.gotoMode and " Ziel" or ""),
      ("Nick %6s  Roll %6s  Kurs %6s"):format(fmt(m.pitch), fmt(m.roll), fmt(m.heading)),
      ("Hoehe %7s  Ziel %7s  Steigen %5s"):format(fmt(m.y), fmt(m.holdY), fmt(m.vy)),
      ("Geschw. vor %5s  rechts %5s"):format(fmt(m.vf), fmt(m.vr)),
      ("Pos %s %s  Stelle %s"):format(fmt(m.x), fmt(m.z), m.holdX and "gehalten" or "-"),
      ("Rotor-Getriebe %s/256  Wechsel %s"):format(fmt(m.gearShift, "%.0f"), fmt(m.gears, "%.0f")),
      ("Heck L %3s%% R %3s%%  Lava %s/%s mB"):format(fmt((m.tailL or 0) * 100, "%.0f"), fmt((m.tailR or 0) * 100, "%.0f"),
        fmt(m.fuelL, "%.0f"), fmt(m.fuelR, "%.0f")),
      ("Schwebe %s RPM (gelernt)  Takt %s Hz  Log %s"):format(fmt(m.hoverRpm, "%.1f"), fmt(m.hz, "%.0f"), logFile and "AN" or "aus"),
    }
    lines[#lines + 1] = cruise and ("Tempomat AN  %.2f Bl/s"):format(cruise) or "Tempomat aus"
    if tune and tune[tuneIndex] then
      local e = tune[tuneIndex]
      lines[#lines + 1] = ("Regler: %s = %s"):format(e.label, tostring(e.value))
    else
      lines[#lines + 1] = "Regler: (warte auf Flugrechner)"
    end
    lines[#lines + 1] = note
    lines[#lines + 1] = m.msg or ""
    if avail and (avail.version > myVer or (m.ver or 0) < avail.version) then
      lines[#lines + 1] = ("Update auf Version %d da: Symbol oben rechts am Hauptmonitor"):format(avail.version)
    end
    lines[#lines + 1] = "F EIN  Strg+F AUS  Bksp NOT-AUS"
    lines[#lines + 1] = "WASD fliegen  Leer/Shift Hoehe  Q/E drehen"
    lines[#lines + 1] = "Num+/Num- Tempomat  S Tempomat aus"
    lines[#lines + 1] = "Tab Wert  Links/Rechts  0  H Schwebe  K speichern"
    lines[#lines + 1] = "L Log  Strg+Q: Pilot beenden"
    draw(term, lines)
  end

  -- Monitore: Hauptmonitor (Flugansicht/Menue) und Horizont
  local ui = { view = "flight", page = 1, menuT = 0, hits = {} }
  local mainMon, mainName, mainCv, mainL
  local horMon, horName, horCv
  local function findMain()
    if cfg.monitor == "-" then return nil end
    if cfg.monitor == "" then
      for _, n in ipairs(peripheral.getNames()) do
        if peripheral.getType(n) == "monitor" and n ~= cfg.horizon then return n end
      end
      return nil
    end
    return peripheral.isPresent(cfg.monitor) and cfg.monitor or nil
  end
  local function setView(v)
    ui.view = v
    ui.menuT = os.clock()
    if not mainMon then return end
    local ok = pcall(function()
      if v ~= "flight" then mainMon.setTextScale(0.5) end
      local L = (v == "flight") and pickFlightScale(mainMon) or nil
      local w, h = mainMon.getSize()
      mainL = L
      mainCv = newCanvas(w, h)
      mainCv.force = true
    end)
    if not ok then mainMon = nil end
  end
  local function attachMonitors()
    local n = findMain()
    if n and n ~= mainName then
      mainName, mainMon = n, peripheral.wrap(n)
      pcall(setPalette, mainMon)
      setView(ui.view)
    elseif not n then
      mainName, mainMon = nil, nil
    end
    local hn = (cfg.horizon ~= "-" and peripheral.isPresent(cfg.horizon)) and cfg.horizon or nil
    if hn and hn ~= horName then
      horName, horMon = hn, peripheral.wrap(hn)
      if mainMon and sameMonitor(horMon, mainMon) then
        -- Horizont-Name zeigt auf den Hauptmonitor: nicht drueberzeichnen
        note = "Horizont = Hauptmonitor! 'pilot setup' neu"
        horName, horMon, hn = nil, nil, nil
        cfg.horizon = "-"
        setView(ui.view)
        return
      end
      local ok = pcall(function()
        setPalette(horMon)
        horMon.setTextScale(0.5)
        local w, h = horMon.getSize()
        horCv = newCanvas(w, h)
        horCv.force = true
      end)
      if not ok then horName, horMon = nil, nil end
      if mainMon then setView(ui.view) end   -- der Test oben hat die Textgroesse verstellt
    elseif not hn then
      horName, horMon = nil, nil
    end
  end
  local function uiData()
    local soll
    if held[keys.w] then soll = vMax() elseif not held[keys.s] then soll = cruise end
    local online = os.clock() - telT < 1
    local fcUpd = online and tel and tel.upd == true
    local fcVer = fcUpd and tonumber(tel.ver) or 0
    local newer = avail and (avail.version > myVer or (online and fcVer < avail.version))
    local u = { lib = upd ~= nil, avail = avail, err = updErr, state = updState, ver = myVer,
      fcVer = fcVer, fcUpd = fcUpd, newer = newer and true or false }
    return { tel = tel, online = online, vMax = vMax(), cruise = cruise, fwdSoll = soll,
      logOn = logFile ~= nil, note = note, tune = tune, selected = tuneIndex, page = ui.page, upd = u }
  end
  local function drawMain()
    if not mainMon or not mainCv then return end
    local ok = pcall(function()
      local w, h = mainCv.w, mainCv.h
      local d = uiData()
      if ui.view == "menu" then
        ui.hits = drawMenu(mainCv, w, h, d)
        ui.page = d.page
      elseif ui.view == "update" then
        ui.hits = drawUpdate(mainCv, w, h, d)
      else
        ui.hits = drawFlight(mainCv, mainL or { w = w, h = h, labelW = 4, barX = 6, barW = 3, infoX = 13,
          infoW = math.max(1, w - 12), cols = 1, colW = math.max(1, w - 12), midTop = 3, midBot = h - 2,
          rows = math.max(1, h - 4) }, d)
      end
      mainCv.flush(mainMon, mainCv.force)
      mainCv.force = false
    end)
    if not ok then mainName, mainMon = nil, nil end
  end
  local function drawHor()
    if not horMon or not horCv then return end
    local ok = pcall(function()
      drawHorizon(horCv, horCv.w, horCv.h, uiData())
      horCv.flush(horMon, horCv.force)
      horCv.force = false
    end)
    if not ok then horName, horMon = nil, nil end
  end
  local function touch(name, x, y)
    if name ~= mainName then return end
    ui.menuT = os.clock()
    for _, hit in ipairs(ui.hits) do
      if hit.y == y and x >= hit.x1 and x <= hit.x2 then
        local a = hit.action
        if a == "menu" then setView("menu")
        elseif a == "back" then setView("flight")
        elseif a == "prev" then ui.page = ui.page - 1
        elseif a == "next" then ui.page = ui.page + 1
        elseif a == "save" then send({ type = "save" })
        elseif a == "hover" then send({ type = "hover" })
        elseif a == "log" then toggleLog()
        elseif a == "upd" then setView("update")
        elseif a == "check" then checkNow = "fresh"; updState = "frage Repo ab ..."
        elseif a == "doupdate" then
          -- beide Rechner laden ihre Dateien selbst; der Flugrechner haelt dabei weiter die Lage
          note = ""
          updState = "Update gestartet ..."
          send({ type = "update" })
          updWanted = true
        elseif type(a) == "table" and a[1] == "adjust" and tune and tune[a[2]] then
          tuneIndex = a[2]
          send({ type = "adjust", key = tune[a[2]].key, dir = a[3] })
        end
        break
      end
    end
    drawMain()
  end

  local function key(k)
    if k == keys.numPadAdd or k == keys.numPadSubtract then
      cruiseStep(k == keys.numPadAdd)
    elseif k == keys.s then
      cruise = nil
      return false   -- S zaehlt ausserdem als gehaltene Taste (rueckwaerts)
    elseif k == keys.f then
      send({ type = ctrlDown() and "off" or "arm" })
    elseif k == keys.q and ctrlDown() then
      running = false
    elseif k == keys.backspace then
      send({ type = "estop" })
    elseif k == keys.up or k == keys.down then
      send({ type = "nudge", dy = k == keys.up and 1 or -1 })
    elseif k == keys.l then
      toggleLog()
    elseif k == keys.tab then
      if tune then tuneIndex = (tuneIndex - 1 + (shiftDown() and -1 or 1)) % #tune + 1 end
    elseif k == keys.left or k == keys.right then
      if tune then send({ type = "adjust", key = tune[tuneIndex].key, dir = k == keys.right and 1 or -1 }) end
    elseif k == keys.zero then
      if tune then send({ type = "zero", key = tune[tuneIndex].key }) end
    elseif k == keys.h then
      send({ type = "hover" })
    elseif k == keys.k then
      send({ type = "save" })
    else
      return false
    end
    return true
  end

  send({ type = "getcfg" })
  attachMonitors()
  local attachT, mainT = os.clock(), 0
  local period = 1 / math.max(1, cfg.sendRate)
  local timer = os.startTimer(period)
  local drawT = 0
  local lastStick
  local function sendIfChanged()
    local s = stick()
    local sig = s.fwd .. s.right .. s.up .. s.turn
    if sig ~= lastStick then lastStick = sig; send(s) end
  end

  -- Eigene Tastenwiederholung: Der Linked Typewriter schickt keine Wiederholungen, und sein
  -- drittes key-Argument heisst dort "Eintrag aktiv", nicht "wiederholt". Deshalb gilt ein key
  -- nur dann als Wiederholung, wenn die Taste schon gehalten ist; solche werden ignoriert.
  -- Gehaltene Tasten wiederholt der Pilot selbst: nach 0,4 s, dann immer schneller.
  local REPEAT = { [keys.numPadAdd] = true, [keys.numPadSubtract] = true, [keys.up] = true,
    [keys.down] = true, [keys.left] = true, [keys.right] = true }
  local REP_DELAY, REP_FIRST, REP_FASTER, REP_MIN = 0.4, 0.25, 0.85, 0.05
  local rep, repTimer = nil, nil

  local function loop()
  while running do
    local ev = table.pack(os.pullEvent())
    local e = ev[1]
    if e == "key" then
      local k = ev[2]
      if not held[k] then
        held[k] = true
        key(k)
        if REPEAT[k] then
          rep = { k = k, nextT = os.clock() + REP_DELAY, n = 0 }
          repTimer = os.startTimer(0.05)
        end
      end
    elseif e == "key_up" then
      held[ev[2]] = nil
      if rep and rep.k == ev[2] then rep = nil end
    elseif e == "timer" and ev[2] == repTimer then
      repTimer = nil
      if rep and held[rep.k] then
        local now = os.clock()
        if now >= rep.nextT - 0.001 then
          key(rep.k)
          sendIfChanged()
          rep.nextT = now + math.max(REP_MIN, REP_FIRST * REP_FASTER ^ rep.n)
          rep.n = rep.n + 1
        end
        repTimer = os.startTimer(0.05)
      end
    elseif e == "timer" and ev[2] == timer then
      timer = os.startTimer(period)
      send(stick())
      local now = os.clock()
      if now - drawT >= 0.25 then drawT = now; show() end
      if now - attachT >= 2 then attachT = now; attachMonitors() end
      if ui.view ~= "flight" and now - ui.menuT > 30 then setView("flight") end
      drawHor()                                              -- 10x je Sekunde
      if now - mainT >= 0.2 then mainT = now; drawMain() end -- 5x je Sekunde
    elseif e == "monitor_touch" then
      touch(ev[2], ev[3], ev[4])
    elseif e == "peripheral" or e == "peripheral_detach" then
      attachMonitors()
    elseif e == "modem_message" then
      local m = ev[5]
      if type(m) == "table" and m.proto == PROTOCOL and m.net == cfg.net and m.from == "fc" then
        if m.type == "tel" then
          tel, telT = m, os.clock()
          -- Notlauf / gelandet: Tempomat aus, sonst faehrt er nach dem Abfangen/Abheben ungewollt los
          if m.status == "NOTLAUF" or m.status == "GELANDET" then cruise = nil end
          if m.cfgVersion and m.cfgVersion ~= cfgVersion then send({ type = "getcfg" }) end
          logTel(m)
        elseif m.type == "cfg" then
          tune = m.tune
          cfgVersion = m.version
          if tuneIndex > #tune then tuneIndex = 1 end
          logCfg()
        elseif m.type == "note" then
          note = m.text or ""
        end
      end
    end
    -- Tastenwechsel sofort senden, nicht erst beim naechsten Takt
    if e == "key" or e == "key_up" then sendIfChanged() end
    if patchDl then break end   -- eigenes Update geladen: neu starten
  end
  end

  -- Hintergrund: Repo abfragen und auf Knopfdruck die Pilot-Dateien laden (blockiert die Steuerung nicht)
  local function updater()
    local checkT = os.startTimer(3)
    local first = true
    while true do
      local e, a = os.pullEvent()
      if e == "timer" and a == checkT then checkNow = first and "fresh" or true; first = false end
      if upd and checkNow then
        local fresh = checkNow == "fresh"
        checkNow = false
        local ok, info, err = pcall(upd.check, fresh)
        if ok and info then
          avail, updErr = info, nil
          if updState == "frage Repo ab ..." then updState = ("Repo: Version %d (gerade abgefragt)"):format(info.version) end
        else
          updErr = tostring(ok and err or info)
          if updState == "frage Repo ab ..." then updState = nil end
        end
        checkT = os.startTimer(CHECK_EVERY)
      end
      if upd and updWanted then
        updWanted = false
        updState = "Pilot laedt Update ..."
        local ok, dl, err = pcall(upd.download, "pilot")
        if ok and dl then
          if not avail or avail.version < dl.version then avail = { version = dl.version, note = dl.note, files = {} } end
          if dl.version ~= myVer then
            updState = ("Pilot: Version %d geladen, startet neu"):format(dl.version)
            patchDl = dl
          else
            updState = "Pilot ist schon aktuell"
          end
        else
          updState = "Pilot-Update fehlgeschlagen: " .. tostring(ok and err or dl)
        end
      end
    end
  end

  parallel.waitForAny(loop, updater)

  if patchDl then
    -- Live-Update: Zustand sichern, neue Dateien schreiben, neu starten. Der Flugrechner haelt
    -- in der kurzen Pause (unter cmdTimeout) einfach den letzten Steuerbefehl.
    send(stick())
    if logFile then logFile.close() end
    writeFile(PATCH_FILE, textutils.serialize({ cruise = cruise, log = logFile ~= nil, logLines = logLines,
      tuneIndex = tuneIndex }))
    upd.install(patchDl)
    return "patch"
  end

  send({ type = "stick", fwd = 0, right = 0, up = 0, turn = 0 })
  if logFile then logFile.close() end
  term.clear()
  term.setCursorPos(1, 1)
  print("Pilot beendet. Der Flugrechner haelt die Stelle.")
  for _, mon in ipairs({ mainMon or false, horMon or false }) do
    if mon then
      pcall(function()
        mon.setBackgroundColour(colours.black)
        mon.clear()
        mon.setCursorPos(1, 1)
        mon.setTextColour(colours.orange)
        mon.write("Pilot beendet")
      end)
    end
  end
end

local args = { ... }
if args[1] == "setup" then
  setup()
elseif args[1] == "monitore" then
  listMonitors()
elseif args[1] == nil or args[1] == "patch" then
  local patchStart = args[1] == "patch"
  local t0 = os.clock()
  local ok, r = pcall(run, patchStart)
  if not ok then
    -- Neue Version stuerzt kurz nach dem Update ab: zurueck zur vorigen (nicht bei Strg+T)
    if patchStart and os.clock() - t0 < 30 and r ~= "Terminated" then
      printError(r)
      local upd = loadUpdater()
      if upd and upd.rollback() then
        print("Neue Version laeuft nicht - zurueck zur vorigen.")
        return shell.run("pilot", "patch")
      end
    end
    error(r, 0)
  end
  if r == "patch" then return shell.run("pilot", "patch") end
else
  print("Aufruf: pilot | pilot setup | pilot monitore")
end
