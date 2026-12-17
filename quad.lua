-- quad.lua - Lageregelung fuer den Quadcopter
-- CC: Tweaked + CC: Sable (Lage) + Create: Avionics (Speed Controller ueber das Schiff)
--
-- Aufruf:
--   quad setup       Speed Controller und Heck-Thruster suchen und zuordnen
--   quad setup heck  nur die Heck-Thruster zuordnen
--   quad         Fliegen (startet AUS)
--   quad tune    Regler einstellen (startet AUS)
--
-- Tasten beim Fliegen. Sie kommen von der Tastatur des Computers oder von einem Linked
-- Typewriter auf dem Schiff (der braucht keine Kabel, der Avionics Controller reicht ihn durch).
--   F (oder Enter) EIN (haelt Hoehe und Lage)
--   Shift + F     AUS (alle Rotoren auf 0, wie NOT-AUS)
--   W / S         nach vorne / hinten neigen (solange gedrueckt)
--   A / D         nach links / rechts neigen
--   Leertaste     steigen (solange gedrueckt)
--   Shift links   sinken
--   Q / E         nach links / rechts drehen (ueber die Heck-Thruster)
--   Pfeil hoch    Zielhoehe +1 Block
--   Pfeil runter  Zielhoehe -1 Block
--   L             Mess-Log quad_log.csv starten / stoppen
--   Backspace     NOT-AUS (alle Rotoren auf 0)
--   Ende (End)    Rotoren aus und Programm beenden
--
-- Tasten bei 'quad tune' (schwebt nur, keine Neigung per Tastatur):
--   F (oder Enter) EIN
--   Shift + F     AUS
--   Pfeil hoch    Zielhoehe +1 Block
--   Pfeil runter  Zielhoehe -1 Block
--   Komma / Punkt Zielkurs -15 / +15 Grad (zum Einstellen des Kursreglers)
--   Tab           naechsten Reglerwert zum Einstellen waehlen
--   Pfeil links   gewaehlten Wert verkleinern (-10 %)
--   Pfeil rechts  gewaehlten Wert vergroessern (+10 %)
--   0             gewaehlten Reglerwert auf 0 setzen
--   H             gemittelte Schwebedrehzahl als hoverRpm uebernehmen
--   S             Reglerwerte in quad.cfg speichern
--   L             Mess-Log quad_log.csv starten / stoppen
--   Backspace     NOT-AUS (alle Rotoren auf 0)
--   Q oder Ende   Rotoren aus und Programm beenden
--
-- Anzeige: Steht ein Monitor auf dem Schiff, erscheint die Anzeige zusaetzlich dort.
--
-- Untersetzung: Zwischen Speed Controller und Rotor darf je ein Getriebe sitzen, entweder
--   Analog Transmission (Simulated): gearSignal 0-15, kommt ohne Kabel ueber den Avionics Controller
--   Redstone Transmission (Create Propulsion): wird auf gearShift/256 gestellt
-- Das Programm stellt die Getriebe beim Start ein und prueft die Uebersetzung. Alle Drehzahlen in quad.cfg und im Regler sind
-- Rotor-Drehzahlen, die Speed Controller bekommen entsprechend mehr.
--
-- Einstellungen stehen in quad.cfg (wird beim ersten Start angelegt): edit quad.cfg

local CONFIG_FILE = "quad.cfg"
local CORNERS = { "FL", "FR", "BL", "BR" }
local CORNER_NAME = { FL = "vorne links", FR = "vorne rechts", BL = "hinten links", BR = "hinten rechts" }

-- Mischer: Nick-Korrektur vorne +, hinten - / Roll-Korrektur links +, rechts -
local PITCH_ARM = { FL = 1, FR = 1, BL = -1, BR = -1 }
local ROLL_ARM = { FL = 1, FR = -1, BL = 1, BR = -1 }

local DEFAULTS = {
  front = "north",    -- wohin die Nase beim Assemblieren zeigte: north / south / east / west
  cwSign = 1,         -- 1: positive Drehzahl = Clockwise. Drehen ALLE falsch herum: -1
  rotors = {          -- dir: 1 = Clockwise, 0 = CounterClockwise
    FL = { name = "", dir = 1 },
    FR = { name = "", dir = 1 },
    BL = { name = "", dir = 0 },
    BR = { name = "", dir = 0 },
  },
  hoverRpm = 128,     -- Schaetzwert der Schwebedrehzahl am Rotor, der I-Anteil der Hoehe gleicht den Rest aus
  minRpm = 1,         -- Grenzen der Rotor-Drehzahl. Nicht 0: Create zaehlt jedes Anhalten/Anlaufen
                      -- als "Flackern" und zerstoert bei zu vielen davon den Block.
  maxRpm = 256,
  gearShift = 256,    -- Untersetzung Speed Controller -> Rotor: Rotor = Controller * gearShift / 256
                      -- 256 = ohne Untersetzung. Gefundene Redstone Transmissions werden darauf gestellt.
  gearSignal = 13,    -- Analog Transmission: Signal 0-15. Welle -> Zahnrad: (15 - x) / 16, 13 = 1/8 = gearShift 32
  gearManual = false, -- true: Untersetzung ist von Hand eingestellt (ohne CC-Verbindung zu den Getrieben)
  maxAttCorr = 64,    -- groesste RPM-Korrektur durch die Lageregelung
  maxTilt = 40,       -- Grad. Staerker gekippt: Not-Aus
  pitchSign = 1,      -- -1, falls die Nick-Anzeige falsch herum ist
  rollSign = 1,       -- -1, falls die Roll-Anzeige falsch herum ist
  dFilter = 0.6,      -- Glaettung der Drehraten fuer den D-Anteil: 1 = aus, kleiner = staerker
  -- Steuerung beim Fliegen
  cmdTilt = 10,       -- Grad Neigung bei W/A/S/D
  tiltRate = 30,      -- Grad/s, so schnell folgt die Soll-Neigung der Taste
  climbRate = 2,      -- Bloecke/s mit Leertaste / Shift
  yawRate = 30,       -- Grad/s Kursaenderung mit Q/E
  monitor = "",       -- Monitor fuer die Anzeige: "" = ersten gefundenen nehmen, "-" = keinen, sonst sein Name
  monitorScale = 0.5, -- Textgroesse auf dem Monitor: 0.5 bis 5
  -- Regler: Winkel in Grad, Hoehe in Bloecken, Ausgabe in RPM
  -- Ausgelegt am Log vom 17.12.2026 ohne Fangseile: Rotoren reagieren mit ca. 0,5 s Verzoegerung.
  -- Mit Seilen getunte Werte (kp 3) schaukeln ohne Seile auf (+-7 Grad, 2 s Periode).
  pitch = { kp = 0.4, ki = 0.1, kd = 0.25, iLimit = 5 },
  roll = { kp = 0.4, ki = 0.1, kd = 0.25, iLimit = 5 },
  -- Gieren geht nicht ueber die Rotoren: Propeller schieben in Sable nur entlang ihrer Achse und
  -- erzeugen kein Rueckdrehmoment. Darum zwei Thruster im Heck, quer zur Flugrichtung.
  -- right: der Thruster, der die Nase nach rechts dreht (seine Flamme zeigt nach rechts),
  -- left: umgekehrt. Zuordnen mit 'quad setup heck'.
  tail = { left = "", right = "" },
  tailMax = 1,        -- hoechster Schub der Heck-Thruster, 0 bis 1
  -- Kursregler: Abweichung in Grad -> Schub 0 bis 1 (positiv = rechter Thruster)
  heading = { kp = 0.05, ki = 0.01, kd = 0.05, iLimit = 0.3 },
  -- iZone: I-Anteil integriert nur, wenn die Abweichung kleiner ist (gegen Aufschaukeln beim Steigen)
  alt = { kp = 4, ki = 0.4, kd = 6, iLimit = 80, iZone = 1 },
}

---------------------------------------------------------------- Hilfsfunktionen

local function copy(t)
  if type(t) ~= "table" then return t end
  local r = {}
  for k, v in pairs(t) do r[k] = copy(v) end
  return r
end

local function merge(base, over)
  local r = copy(base)
  if type(over) ~= "table" then return r end
  for k, v in pairs(over) do
    if type(v) == "table" and type(r[k]) == "table" then r[k] = merge(r[k], v) else r[k] = v end
  end
  return r
end

local function loadConfig()
  if not fs.exists(CONFIG_FILE) then return copy(DEFAULTS) end
  local f = fs.open(CONFIG_FILE, "r")
  local text = f.readAll()
  f.close()
  local t = textutils.unserialize(text)
  if type(t) ~= "table" then error(CONFIG_FILE .. " ist fehlerhaft", 0) end
  return merge(DEFAULTS, t)
end

local function saveConfig(cfg)
  local f = fs.open(CONFIG_FILE, "w")
  f.write(textutils.serialize(cfg))
  f.close()
end

local function clamp(x, lo, hi)
  if x < lo then return lo elseif x > hi then return hi end
  return x
end

local function wrap180(a) return (a + 180) % 360 - 180 end

local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end

local function cross(a, b)
  return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] }
end

-- Vektor v mit dem Einheitsquaternion (x, y, z, w) drehen
local function rotate(x, y, z, w, v)
  local u = { x, y, z }
  local t = cross(u, v)
  t = { 2 * t[1], 2 * t[2], 2 * t[3] }
  local c = cross(u, t)
  return { v[1] + w * t[1] + c[1], v[2] + w * t[2] + c[2], v[3] + w * t[3] + c[3] }
end

local FRONT = { north = { 0, 0, -1 }, south = { 0, 0, 1 }, east = { 1, 0, 0 }, west = { -1, 0, 0 } }
local UP = { 0, 1, 0 }

---------------------------------------------------------------- Regler

local function newPid(gains) return { g = gains, i = 0 } end

-- err = Soll - Ist, rate = Aenderung des Istwerts pro Sekunde (D auf den Messwert)
local function pidStep(p, err, rate, dt)
  local g = p.g
  if not g.iZone or g.iZone <= 0 or math.abs(err) < g.iZone then
    p.i = clamp(p.i + g.ki * err * dt, -g.iLimit, g.iLimit)
  end
  return g.kp * err + p.i - g.kd * rate
end

---------------------------------------------------------------- Live-Tuning

local function round3(v) return math.floor(v * 1000 + 0.5) / 1000 end

-- Nick und Roll werden gemeinsam eingestellt (der Quadcopter ist symmetrisch)
local function attParam(key)
  return {
    label = "Lage " .. key,
    get = function(c) return c.pitch[key] end,
    set = function(c, v) c.pitch[key] = v; c.roll[key] = v end,
  }
end

local function altParam(key)
  return {
    label = "Hoehe " .. key,
    get = function(c) return c.alt[key] end,
    set = function(c, v) c.alt[key] = v end,
  }
end

local function headParam(key)
  return {
    label = "Kurs " .. key,
    get = function(c) return c.heading[key] end,
    set = function(c, v) c.heading[key] = v end,
  }
end

local TUNE = {
  attParam("kp"), attParam("ki"), attParam("kd"),
  altParam("kp"), altParam("ki"), altParam("kd"),
  headParam("kp"), headParam("ki"), headParam("kd"),
  -- Schrittweite: eine Stufe des Speed Controllers, auf den Rotor umgerechnet
  { label = "hoverRpm", step = function(c) return c.gearShift / 256 end, min = 0, max = 256,
    get = function(c) return c.hoverRpm end, set = function(c, v) c.hoverRpm = v end },
  { label = "dFilter", step = 0.05, min = 0.05, max = 1,
    get = function(c) return c.dFilter end, set = function(c, v) c.dFilter = v end },
}

local function adjust(cfg, param, up)
  local v = param.get(cfg)
  local step = param.step
  if type(step) == "function" then step = step(cfg) end
  if step then
    v = v + (up and step or -step)
  elseif v == 0 then
    v = up and 0.1 or 0
  else
    v = up and v * 1.1 or v / 1.1
    if v < 0.01 then v = 0 end
  end
  if param.min then v = clamp(v, param.min, param.max) end
  param.set(cfg, round3(v))
end

---------------------------------------------------------------- Sensorik

-- Lage aus CC: Sable. Nick: Nase hoch positiv, Roll: rechte Seite runter positiv,
-- Kurs: 0 = Norden, 90 = Osten.
local function readState(cfg, fwd, right)
  local pose = sublevel.getLogicalPose()
  local q = pose.orientation
  local x, y, z, w = q.v.x, q.v.y, q.v.z, q.a
  local n = math.sqrt(x * x + y * y + z * z + w * w)
  x, y, z, w = x / n, y / n, z / n, w / n

  local upBody = rotate(-x, -y, -z, w, UP)   -- Welt-oben im Fahrzeugsystem
  local fwdWorld = rotate(x, y, z, w, fwd)   -- Nase im Weltsystem
  return {
    pitch = math.deg(math.asin(clamp(dot(upBody, fwd), -1, 1))) * cfg.pitchSign,
    roll = math.deg(math.asin(clamp(-dot(upBody, right), -1, 1))) * cfg.rollSign,
    tilt = math.deg(math.acos(clamp(upBody[2], -1, 1))),
    heading = math.deg(math.atan2(fwdWorld[1], -fwdWorld[3])),
    y = pose.position.y,
  }
end

---------------------------------------------------------------- Speed Controller

local function findControllers()
  local found = {}
  for _, name in ipairs(peripheral.getNames()) do
    local ok, methods = pcall(peripheral.getMethods, name)
    if ok and methods then
      for _, m in ipairs(methods) do
        if m == "setTargetSpeed" then
          found[#found + 1] = name
          break
        end
      end
    end
  end
  table.sort(found)
  return found
end

-- setTargetSpeed laeuft auf dem Server-Thread und kostet je Aufruf einen Tick.
-- Darum alle Aufrufe parallel absetzen, dann dauert es fuer alle zusammen nur einen Tick.
local function setSpeeds(list)
  local tasks = {}
  for _, e in ipairs(list) do
    local name, rpm = e[1], e[2]
    tasks[#tasks + 1] = function() peripheral.call(name, "setTargetSpeed", rpm) end
  end
  if #tasks > 0 then parallel.waitForAll(table.unpack(tasks)) end
end

local function pname(p) return p.quadName or peripheral.getName(p) end

-- Alle Analog Transmissions suchen. Create Avionics meldet sie als 'analog_transmission',
-- Gadgets & Gizmos als 'analogue_transmission' (ohne Abfrage von Faktor und Drehzahl).
-- Welcher Mod den Block bekommt, haengt von der Ladereihenfolge ab, darum beide annehmen.
local function findAnalogGears()
  local list, seen = {}, {}
  for _, t in ipairs({ "analog_transmission", "analogue_transmission" }) do
    for _, g in ipairs({ peripheral.find(t) }) do
      local name = peripheral.getName(g)
      if not seen[name] then
        seen[name] = true
        if g.getRotationModifier then
          list[#list + 1] = g
        else
          -- Faktor aus dem Signal berechnen (Welle -> Zahnrad, wie im Spiel gemessen)
          list[#list + 1] = {
            quadName = name,
            setSignal = g.setSignal,
            getSignal = g.getSignal,
            getRotationModifier = function()
              local s = g.getSignal()
              return s == 0 and 1 or (15 - s) / 16
            end,
          }
        end
      end
    end
  end
  return list
end

-- Analog Transmissions auf gearSignal stellen und pruefen, ob ihre Uebersetzung
-- zu gearShift passt.
local function setupAnalogGears(cfg, gears)
  local signal = cfg.gearSignal
  if type(signal) ~= "number" or signal ~= math.floor(signal) or signal < 0 or signal > 15 then
    error("gearSignal muss eine ganze Zahl von 0 bis 15 sein.", 0)
  end
  for _, g in ipairs(gears) do g.setSignal(signal) end
  sleep(0.2)
  for _, g in ipairs(gears) do
    if g.getSignal() ~= signal then
      error(("Analog Transmission %s steht auf Signal %s statt %d. Kurz warten und neu starten.")
        :format(pname(g), tostring(g.getSignal()), signal), 0)
    end
    local mod = g.getRotationModifier()
    if math.abs(mod * 256 - cfg.gearShift) > 0.5 then
      error(("Analog Transmission %s: Signal %d ergibt Faktor %.4f = %.1f/256, gearShift ist %s. "
        .. "gearShift anpassen oder Getriebe umdrehen."):format(pname(g), g.getSignal(), mod,
        mod * 256, tostring(cfg.gearShift)), 0)
    end
  end
  return #gears, gears
end

-- Getriebe zwischen Speed Controller und Rotor einstellen.
-- Gibt die Anzahl gefundener Getriebe zurueck.
local function setupGears(cfg)
  local analog = findAnalogGears()
  local gears = { peripheral.find("redstone_transmission") }
  if #analog > 0 and #gears > 0 then
    error("Analog und Redstone Transmissions gefunden. Bitte nur eine Sorte verwenden.", 0)
  end
  if #analog > 0 then
    if #analog ~= #CORNERS then
      error(("%d Analog Transmissions gefunden, erwartet %d (eine je Rotor) oder keine.")
        :format(#analog, #CORNERS), 0)
    end
    local n = setupAnalogGears(cfg, analog)
    return n, analog
  end
  if #gears == 0 then return 0 end
  if #gears ~= #CORNERS then
    error(("%d Redstone Transmissions gefunden, erwartet %d (eine je Rotor) oder keine.")
      :format(#gears, #CORNERS), 0)
  end
  local shift = math.floor(cfg.gearShift + 0.5)
  if shift ~= cfg.gearShift or shift < 1 or shift > 256 then
    error("gearShift muss mit Redstone Transmissions eine ganze Zahl von 1 bis 256 sein.", 0)
  end
  for _, g in ipairs(gears) do
    -- Erst der Modus: im Direkt-Modus wuerde setShiftLevel als Redstone-Staerke 0-15 gelesen
    g.setTransmissionMode("incremental")
    g.setShiftLevel(shift)
  end
  sleep(0.2)
  for _, g in ipairs(gears) do
    if g.getShiftLevel() ~= shift then
      error(("Redstone Transmission %s steht auf %d statt %d. Kurz warten und neu starten.")
        :format(peripheral.getName(g), g.getShiftLevel(), shift), 0)
    end
  end
  return #gears
end

---------------------------------------------------------------- Heck-Thruster

-- Beide Mods melden ihre Thruster als 'thruster':
--   Gadgets & Gizmos (createthrusters): setThrottle(0..1), stufenlos und ohne Tick-Kosten
--   Create Propulsion: setPower(0..15), nur 16 Stufen, kostet einen Tick (darum parallel senden)
local function findThrusters()
  local names = {}
  for _, p in ipairs({ peripheral.find("thruster") }) do names[#names + 1] = peripheral.getName(p) end
  table.sort(names)
  return names
end

-- Einheitliche Huelle: init(), task(x) mit x = 0..1 liefert eine Funktion zum parallelen Senden
-- (oder nil, wenn sich nichts aendert), fuel() gibt Fuellstand und Tankgroesse in mB.
local function wrapThruster(name)
  local p = peripheral.wrap(name)
  if not p then error("Heck-Thruster '" .. name .. "' nicht gefunden. 'quad setup heck' ausfuehren.", 0) end
  local t = { name = name, last = nil, acc = 0 }
  if p.setThrottle and p.setControlMode then
    t.kind = "Gadgets"
    t.init = function() p.setControlMode("computer"); p.setThrottle(0); t.last = 0 end
    t.task = function(x)
      x = math.floor(clamp(x, 0, 1) * 1000 + 0.5) / 1000
      if x == t.last then return nil end
      t.last = x
      return function() p.setThrottle(x) end
    end
    t.fuel = function() return p.getFuel(), p.getFuelCapacity() end
  elseif p.setPower then
    t.kind = "Propulsion"
    t.init = function() p.setPower(0); t.last = 0; t.acc = 0 end
    t.task = function(x)
      -- Zwischenwerte durch Wechseln zwischen benachbarten Stufen (im Mittel = x)
      x = clamp(x, 0, 1) * 15
      if x <= 0 then
        t.acc = 0
      else
        t.acc = t.acc + x
      end
      local level = clamp(math.floor(t.acc + 0.5), 0, 15)
      t.acc = t.acc - level
      if level == t.last then return nil end
      t.last = level
      return function() p.setPower(level) end
    end
    t.fuel = function() return p.getFuelAmountMb(), p.getFuelCapacityMb() end
  else
    error("'" .. name .. "' ist kein bekannter Thruster (weder Gadgets & Gizmos noch Create Propulsion).", 0)
  end
  return t
end

-- Heck-Thruster nacheinander kurz zuenden und fragen, wohin die Flamme zeigt.
local function setupTail(cfg)
  local names = findThrusters()
  print()
  if #names == 0 then
    print("Keine Thruster gefunden. Ohne Heck-Thruster laesst sich nicht drehen.")
    return
  end
  print(#names .. " Thruster gefunden. Jeder zuendet kurz mit halbem Schub.")
  local found = {}
  for _, name in ipairs(names) do
    local t = wrapThruster(name)
    t.init()
    print()
    print("Teste " .. name .. " (" .. t.kind .. ") ...")
    local task = t.task(0.5)
    if task then task() end
    sleep(1.5)
    t.init()
    write("Flamme zeigt nach R(echts) / L(inks), Enter = keiner: ")
    local answer = string.upper(read() or "")
    if answer == "R" then found.right = name elseif answer == "L" then found.left = name end
  end
  cfg.tail.right = found.right or ""
  cfg.tail.left = found.left or ""
  print()
  print("Nase nach rechts: " .. (found.right or "-"))
  print("Nase nach links:  " .. (found.left or "-"))
  if not (found.right and found.left) then print("Zum Drehen braucht es beide.") end
end

---------------------------------------------------------------- Setup

local function setup(part)
  local cfg = loadConfig()
  if not (sublevel and sublevel.isInPlotGrid()) then
    print("Warnung: Der Computer sitzt nicht auf einer assemblierten Contraption.")
  end
  if part == "heck" then
    setupTail(cfg)
    saveConfig(cfg)
    print("Gespeichert in " .. CONFIG_FILE .. ".")
    return
  end
  local found = findControllers()
  if #found == 0 then
    print("Keine Speed Controller gefunden.")
    print("Contraption assembliert? Pruefe: lua -> peripheral.getNames()")
    return
  end
  print(#found .. " Speed Controller gefunden.")
  local zeros = {}
  for _, name in ipairs(found) do zeros[#zeros + 1] = { name, 0 } end
  setSpeeds(zeros)

  local assigned = {}
  for _, name in ipairs(found) do
    print()
    print("Teste " .. name .. " mit 32 RPM ...")
    setSpeeds({ { name, 32 } })
    write("Welcher Rotor dreht? FL/FR/BL/BR, Enter = keiner: ")
    local answer = string.upper(read() or "")
    setSpeeds({ { name, 0 } })
    if CORNER_NAME[answer] then
      cfg.rotors[answer].name = name
      assigned[answer] = true
    end
  end

  print()
  for _, c in ipairs(CORNERS) do
    local r = cfg.rotors[c]
    local mark = assigned[c] and "" or "  (nicht neu zugeordnet)"
    print(("%s %-13s %s  dir=%d%s"):format(c, CORNER_NAME[c], r.name ~= "" and r.name or "-", r.dir, mark))
  end
  setupTail(cfg)
  saveConfig(cfg)
  print()
  print("Gespeichert in " .. CONFIG_FILE .. ". Drehrichtung, Front usw.: edit " .. CONFIG_FILE)
end

-- Einbaurichtung der Analog Transmissions pruefen: Der Speed Controller muss auf die Welle
-- treiben, der Rotor am Zahnrad haengen. Falsch herum wuerde das Getriebe uebersetzen statt
-- untersetzen. Dazu laufen die Controller kurz mit 16 RPM (Rotor ca. 2 RPM).
local TEST_RPM = 16
local function checkAnalogDirection(cfg, gears)
  for _, g in ipairs(gears) do
    -- Ohne Drehzahl-Abfrage (Gadgets & Gizmos) laesst sich die Richtung nicht pruefen
    if not g.getOutputSpeed then return false end
  end
  local list = {}
  for _, c in ipairs(CORNERS) do
    local r = cfg.rotors[c]
    list[#list + 1] = { r.name, TEST_RPM * ((r.dir == 1) and cfg.cwSign or -cfg.cwSign) }
  end
  setSpeeds(list)
  sleep(1)
  local wrong = {}
  for _, g in ipairs(gears) do
    local expected = TEST_RPM * g.getRotationModifier()
    if math.abs(g.getOutputSpeed()) > expected * 1.5 + 0.5 then wrong[#wrong + 1] = pname(g) end
  end
  for _, e in ipairs(list) do e[2] = 0 end
  setSpeeds(list)
  if #wrong > 0 then
    error("Analog Transmission falsch herum eingebaut (Controller muss auf die Welle, Rotor ans Zahnrad): "
      .. table.concat(wrong, ", "), 0)
  end
  return true
end

---------------------------------------------------------------- Regelung

-- Anzeige-Monitor suchen (auf dem Schiff kommt er ohne Kabel ueber den Avionics Controller)
local function findMonitor(cfg)
  if cfg.monitor == "-" then return nil end
  local mon
  if cfg.monitor ~= "" then
    if not peripheral.isPresent(cfg.monitor) then
      error("Monitor '" .. cfg.monitor .. "' nicht gefunden. In " .. CONFIG_FILE .. ' monitor = "" setzen.', 0)
    end
    mon = peripheral.wrap(cfg.monitor)
  else
    mon = peripheral.find("monitor")
  end
  if mon then pcall(mon.setTextScale, cfg.monitorScale) end
  return mon
end

-- mode: "fly" (Steuerung per Tastatur / Typewriter) oder "tune" (Regler einstellen)
local function run(mode)
  local tuning = mode == "tune"
  local cfg = loadConfig()
  if not fs.exists(CONFIG_FILE) then saveConfig(cfg) end
  if not sublevel then error("Die API 'sublevel' (CC: Sable) fehlt.", 0) end
  if not sublevel.isInPlotGrid() then error("Der Computer sitzt nicht auf einer assemblierten Contraption.", 0) end
  local fwd = FRONT[cfg.front]
  if not fwd then error("front in " .. CONFIG_FILE .. " muss north, south, east oder west sein.", 0) end
  local right = cross(fwd, UP)
  for _, c in ipairs(CORNERS) do
    local r = cfg.rotors[c]
    if r.name == "" or not peripheral.isPresent(r.name) then
      error(("Rotor %s (%s) nicht gefunden: '%s'. Erst 'quad setup' ausfuehren."):format(c, CORNER_NAME[c], r.name), 0)
    end
  end

  if cfg.gearShift <= 0 or cfg.gearShift > 256 then
    error("gearShift in " .. CONFIG_FILE .. " muss zwischen 1 und 256 liegen.", 0)
  end
  local gearCount, analogGears = setupGears(cfg)
  if gearCount == 0 and cfg.gearShift ~= 256 and not cfg.gearManual then
    -- Sonst wuerden die Rotoren um den Faktor 256/gearShift zu schnell drehen
    error("gearShift ist " .. tostring(cfg.gearShift) .. ", aber keine Redstone Transmission am Netz. "
      .. "Getriebe per Wired Modem anschliessen oder gearManual = true setzen.", 0)
  end
  local dirChecked = true
  if analogGears then dirChecked = checkAnalogDirection(cfg, analogGears) end
  local gearFactor = 256 / cfg.gearShift   -- Controller-Drehzahl je Rotor-Drehzahl
  local monitor = findMonitor(cfg)
  local typewriter = peripheral.find("linked_typewriter")

  -- Heck-Thruster: beide oder keiner
  local tail
  if cfg.tail.left ~= "" or cfg.tail.right ~= "" then
    if cfg.tail.left == "" or cfg.tail.right == "" then
      error("Nur ein Heck-Thruster zugeordnet. 'quad setup heck' ausfuehren.", 0)
    end
    tail = { left = wrapThruster(cfg.tail.left), right = wrapThruster(cfg.tail.right) }
  end
  local fuel = {}   -- Fuellstand der Heck-Thruster in mB

  local pids = { pitch = newPid(cfg.pitch), roll = newPid(cfg.roll), yaw = newPid(cfg.heading), alt = newPid(cfg.alt) }
  local target = { y = 0, heading = 0, pitch = 0, roll = 0, headingRate = 0 }
  local held = {}   -- gerade gedrueckte Tasten (Fliegen)
  local lastSent = {}
  local armed, running = false, true
  local armRequest, stopRequest = false, true   -- beim Start einmal alles auf 0
  local status = "AUS"
  local tuneIndex = 1
  local message
  if gearCount > 0 then
    message = ("%d Getriebe auf %d/256 gestellt"):format(gearCount, cfg.gearShift)
  elseif cfg.gearShift ~= 256 then
    message = ("Untersetzung von Hand: %s/256"):format(tostring(cfg.gearShift))
  else
    message = ""
  end
  if not dirChecked then
    message = message .. " (Einbaurichtung nicht pruefbar)"
  end
  if not tuning and not typewriter then
    message = message .. (message ~= "" and ", " or "") .. "kein Typewriter"
  end
  if not tail then
    message = message .. (message ~= "" and ", " or "") .. "kein Heck ('quad setup heck')"
  end
  local hoverAvg = nil          -- ueber ca. 5 s gemittelte Grunddrehzahl = geschaetzte Schwebedrehzahl
  local HOVER_AVG_TIME = 5
  local logFile, logRequest, logLines = nil, false, 0
  local LOG_FILE = "quad_log.csv"

  local function toggleLog(now)
    if logFile then
      logFile.close()
      logFile = nil
      message = "Log gestoppt: " .. logLines .. " Zeilen in " .. LOG_FILE
    else
      logFile = fs.open(LOG_FILE, "w")
      logFile.writeLine("t;armed;pitch;roll;heading;y;targetY;vz;uPitch;uRoll;uYaw;uAlt;FL;FR;BL;BR;"
        .. "att_kp;att_ki;att_kd;alt_kp;alt_ki;alt_kd;hoverRpm;dFilter;gearShift;tPitch;tRoll;tHeading;"
        .. "tailL;tailR;head_kp;head_ki;head_kd")
      logLines = 0
      message = "Log laeuft -> " .. LOG_FILE
    end
  end

  -- Liste der noetigen setTargetSpeed-Aufrufe (nur geaenderte Werte).
  -- rpms sind Rotor-Drehzahlen, gesendet wird die Controller-Drehzahl.
  local function changes(rpms, force)
    local list = {}
    for _, c in ipairs(CORNERS) do
      local r = cfg.rotors[c]
      local sign = (r.dir == 1) and cfg.cwSign or -cfg.cwSign
      local v = clamp(math.floor(rpms[c] * gearFactor + 0.5), 0, 256) * sign
      if force or v ~= lastSent[c] then
        lastSent[c] = v
        list[#list + 1] = { r.name, v }
      end
    end
    return list
  end

  local pending = {}   -- im naechsten Tick zusammen mit dem Lesen der Lage senden
  local tailOut = { left = 0, right = 0 }   -- zuletzt verlangter Schub 0..1

  -- Schub der Heck-Thruster als Sendeauftraege an pending anhaengen. u > 0: Nase nach rechts.
  local function tailTasks(u)
    if not tail then return end
    tailOut.right, tailOut.left = math.max(u, 0), math.max(-u, 0)
    for _, side in ipairs({ "left", "right" }) do
      local task = tail[side].task(tailOut[side])
      if task then pending[#pending + 1] = task end
    end
  end

  local function stopAll()
    pending = {}
    local tasks = {}
    for _, e in ipairs(changes({ FL = 0, FR = 0, BL = 0, BR = 0 }, true)) do
      local name, rpm = e[1], e[2]
      tasks[#tasks + 1] = function() peripheral.call(name, "setTargetSpeed", rpm) end
    end
    if tail then
      tailOut.left, tailOut.right = 0, 0
      tasks[#tasks + 1] = tail.left.init
      tasks[#tasks + 1] = tail.right.init
    end
    parallel.waitForAll(table.unpack(tasks))
  end

  local function draw(t, lines)
    t.clear()
    for i, line in ipairs(lines) do
      t.setCursorPos(1, i)
      t.write(line)
    end
  end

  local function show(s, hz)
    local lines = {
      (tuning and "Quadcopter TUNING [" or "Quadcopter [") .. status .. "]",
      ("Nick %7.2f  Soll %6.1f"):format(s.pitch, target.pitch),
      ("Roll %7.2f  Soll %6.1f"):format(s.roll, target.roll),
      ("Kurs %7.1f  Ziel %7.1f"):format(s.heading, target.heading),
      ("Hoehe %7.2f  Ziel %7.2f"):format(s.y, target.y),
      ("Steigen %6.2f Bl/s  Schwebe ~%s RPM"):format(s.vz or 0,
        hoverAvg and ("%.2f"):format(hoverAvg) or "?"),
      ("Contr.FL %4d   FR %4d  Getr. %s/256"):format(lastSent.FL or 0, lastSent.FR or 0,
        tostring(cfg.gearShift)),
      ("     BL %4d   BR %4d"):format(lastSent.BL or 0, lastSent.BR or 0),
      ("Regeltakt %.0f Hz   Log %s"):format(hz, logFile and "AN" or "aus"),
      tail and ("Heck L %3.0f%% R %3.0f%%  Lava %s/%s"):format(tailOut.left * 100, tailOut.right * 100,
        fuel.left and ("%d"):format(math.floor(fuel.left)) or "?", fuel.right and ("%d mB"):format(math.floor(fuel.right)) or "?")
        or "Heck: keine Thruster",
    }
    if tuning then
      local p = TUNE[tuneIndex]
      lines[#lines + 1] = ("Tuning: %s = %s"):format(p.label, tostring(p.get(cfg)))
      lines[#lines + 1] = message
      lines[#lines + 1] = "F EIN  Shift+F AUS  Hoch/Runter Hoehe"
      lines[#lines + 1] = "Tab Wert  Links/Rechts aendern  0 Null"
      lines[#lines + 1] = "H Schwebe-RPM  S speichern  L Log"
      lines[#lines + 1] = "Backspace NOT-AUS  Q Ende"
    else
      lines[#lines + 1] = message
      lines[#lines + 1] = "F EIN  Shift+F AUS  W/S/A/D neigen"
      lines[#lines + 1] = "Leer/Shift Hoehe  Q/E drehen"
      lines[#lines + 1] = "L Log  Backspace NOT-AUS  Ende"
    end
    draw(term, lines)
    if monitor then pcall(draw, monitor, lines) end
  end

  -- Soll-Werte aus den gehaltenen Tasten nachfuehren (nur beim Fliegen)
  local function stick(dt)
    local function axis(minus, plus)
      return ((held[plus] and 1 or 0) - (held[minus] and 1 or 0))
    end
    local function follow(cur, want)
      local step = cfg.tiltRate * dt
      return cur + clamp(want - cur, -step, step)
    end
    -- Nick: Nase hoch positiv, also W (vor) = Nase runter. Roll: rechte Seite runter positiv.
    target.pitch = follow(target.pitch, axis(keys.w, keys.s) * cfg.cmdTilt)
    target.roll = follow(target.roll, axis(keys.a, keys.d) * cfg.cmdTilt)
    target.y = target.y + axis(keys.leftShift, keys.space) * cfg.climbRate * dt
    -- Ohne Heck-Thruster laeuft der Zielkurs nicht weg
    target.headingRate = tail and axis(keys.q, keys.e) * cfg.yawRate or 0
    target.heading = wrap180(target.heading + target.headingRate * dt)
  end

  local function control()
    local prev, lastT
    local rpms = { FL = 0, FR = 0, BL = 0, BR = 0 }
    local rate = { pitch = 0, roll = 0, heading = 0, vz = 0 }   -- geglaettete Raten
    local loops, hz, hzT, frame = 0, 0, os.clock(), 0
    while running do
      -- getLogicalPose und setTargetSpeed laufen beide auf dem Server-Thread und kosten
      -- je einen Tick. Parallel abgesetzt dauern sie zusammen nur einen Tick -> 20 Hz.
      local s
      local tasks = { function() s = readState(cfg, fwd, right) end }
      for _, e in ipairs(pending) do
        if type(e) == "function" then   -- Heck-Thruster
          tasks[#tasks + 1] = e
        else                            -- Speed Controller: { Name, Drehzahl }
          local name, rpm = e[1], e[2]
          tasks[#tasks + 1] = function() peripheral.call(name, "setTargetSpeed", rpm) end
        end
      end
      pending = {}
      if tail and frame % 40 == 0 then   -- Lava-Fuellstand alle 2 s mitlesen
        for _, side in ipairs({ "left", "right" }) do
          tasks[#tasks + 1] = function()
            local ok, amount = pcall(tail[side].fuel)
            fuel[side] = ok and amount or nil
          end
        end
      end
      parallel.waitForAll(table.unpack(tasks))

      local now = os.clock()
      local dt = lastT and (now - lastT) or 0
      local uP, uR, uY, uA = 0, 0, 0, 0

      if logRequest then
        logRequest = false
        toggleLog(now)
      end

      if stopRequest then
        stopRequest = false
        armed = false
        -- held bleibt: Wer Shift+F drueckt und Shift noch haelt, soll mit F nicht gleich wieder starten
        stopAll()
      end

      if armRequest then
        armRequest = false
        held = {}   -- haengengebliebene Tasten vergessen (z. B. Typewriter mit Escape verlassen)
        target.y, target.heading = s.y, s.heading
        target.pitch, target.roll, target.headingRate = 0, 0, 0
        for _, p in pairs(pids) do p.i = 0 end
        armed = true
        status = "EIN"
      end

      if prev and dt > 0 then
        local a = clamp(cfg.dFilter, 0.05, 1)
        rate.pitch = rate.pitch + a * ((s.pitch - prev.pitch) / dt - rate.pitch)
        rate.roll = rate.roll + a * ((s.roll - prev.roll) / dt - rate.roll)
        rate.heading = rate.heading + a * (wrap180(s.heading - prev.heading) / dt - rate.heading)
        rate.vz = rate.vz + a * ((s.y - prev.y) / dt - rate.vz)
        s.vz = rate.vz

        if armed and (math.abs(s.pitch) > cfg.maxTilt or math.abs(s.roll) > cfg.maxTilt) then
          armed = false
          status = "NOT-AUS: zu stark gekippt"
          stopAll()
        elseif armed then
          if not tuning then stick(dt) end
          local m = cfg.maxAttCorr
          uP = clamp(pidStep(pids.pitch, target.pitch - s.pitch, rate.pitch, dt), -m, m)
          uR = clamp(pidStep(pids.roll, target.roll - s.roll, rate.roll, dt), -m, m)
          -- Kurs: D auf die Aenderung der Abweichung, damit Q/E nicht gegen die Daempfung arbeiten
          if tail then
            local tm = clamp(cfg.tailMax, 0, 1)
            uY = clamp(pidStep(pids.yaw, wrap180(target.heading - s.heading), rate.heading - target.headingRate, dt),
              -tm, tm)
          end
          uA = pidStep(pids.alt, target.y - s.y, rate.vz, dt)
          -- Im Mittel ueber mehrere Schwingungen ist die Grunddrehzahl die Schwebedrehzahl
          local lift = cfg.hoverRpm + uA
          hoverAvg = hoverAvg and (hoverAvg + (lift - hoverAvg) * math.min(1, dt / HOVER_AVG_TIME)) or lift
          local base = lift / math.max(0.7, math.cos(math.rad(s.tilt)))
          for _, c in ipairs(CORNERS) do
            rpms[c] = clamp(base + uP * PITCH_ARM[c] + uR * ROLL_ARM[c], cfg.minRpm, cfg.maxRpm)
          end
          pending = changes(rpms, false)
          tailTasks(uY)
        end
      end
      prev, lastT = s, now

      if logFile then
        logFile.writeLine(table.concat({
          ("%.2f"):format(now), armed and 1 or 0,
          ("%.3f"):format(s.pitch), ("%.3f"):format(s.roll), ("%.2f"):format(s.heading),
          ("%.3f"):format(s.y), ("%.2f"):format(target.y), ("%.3f"):format(s.vz or 0),
          ("%.2f"):format(uP), ("%.2f"):format(uR), ("%.2f"):format(uY), ("%.2f"):format(uA),
          lastSent.FL or 0, lastSent.FR or 0, lastSent.BL or 0, lastSent.BR or 0,
          cfg.pitch.kp, cfg.pitch.ki, cfg.pitch.kd, cfg.alt.kp, cfg.alt.ki, cfg.alt.kd,
          cfg.hoverRpm, cfg.dFilter, cfg.gearShift,
          ("%.2f"):format(target.pitch), ("%.2f"):format(target.roll), ("%.2f"):format(target.heading),
          ("%.3f"):format(tailOut.left), ("%.3f"):format(tailOut.right),
          cfg.heading.kp, cfg.heading.ki, cfg.heading.kd,
        }, ";"))
        logLines = logLines + 1
        if logLines % 20 == 0 then logFile.flush() end
      end

      loops = loops + 1
      if now - hzT >= 1 then
        hz = loops / (now - hzT)
        loops, hzT = 0, now
      end
      frame = frame + 1
      if frame % 5 == 0 then show(s, hz) end
    end
  end

  -- Tasten, die in beiden Betriebsarten gelten. Gibt true zurueck, wenn die Taste verbraucht ist.
  local function shiftDown() return held[keys.leftShift] or held[keys.rightShift] end

  local function commonKey(key)
    if key == keys.f then
      if shiftDown() then
        status = "AUS (Shift+F)"
        stopRequest = true
      elseif not armed then
        armRequest = true
      end
    elseif key == keys.enter then
      if not armed then armRequest = true end
    elseif key == keys.up then
      target.y = target.y + 1
    elseif key == keys.down then
      target.y = target.y - 1
    elseif key == keys.l then
      logRequest = true
    elseif key == keys.backspace then
      status = "NOT-AUS (Taste)"
      stopRequest = true
    elseif key == keys["end"] then
      running = false
    else
      return false
    end
    return true
  end

  -- Fliegen: W/A/S/D, Leertaste, Shift, Q/E wirken, solange sie gedrueckt sind.
  -- Der Linked Typewriter schickt dieselben key/key_up-Ereignisse wie die Tastatur.
  local function flyInput()
    while running do
      local ev, key = os.pullEvent()
      if ev == "key" then
        if not commonKey(key) then held[key] = true end
      elseif ev == "key_up" then
        held[key] = nil
      end
    end
  end

  local function tuneInput()
    while running do
      local ev, key = os.pullEvent()
      if ev == "key_up" then
        held[key] = nil
      elseif ev ~= "key" then
        -- andere Ereignisse ignorieren
      elseif key == keys.leftShift or key == keys.rightShift then
        held[key] = true   -- nur fuer Shift+F
      elseif commonKey(key) then
        -- erledigt
      elseif key == keys.comma or key == keys.period then
        if tail then
          target.heading = wrap180(target.heading + (key == keys.period and 15 or -15))
        else
          message = "Kein Heck: Kurs laesst sich nicht aendern"
        end
      elseif key == keys.tab then
        tuneIndex = tuneIndex % #TUNE + 1
      elseif key == keys.left or key == keys.right then
        adjust(cfg, TUNE[tuneIndex], key == keys.right)
      elseif key == keys.zero and not TUNE[tuneIndex].step then
        TUNE[tuneIndex].set(cfg, 0)
      elseif key == keys.h and hoverAvg then
        -- Schaetzwert uebernehmen, I-Anteil so verschieben, dass die Drehzahl nicht springt
        local step = cfg.gearShift / 256   -- eine Controller-Stufe
        local new = round3(math.floor(hoverAvg / step + 0.5) * step)
        pids.alt.i = pids.alt.i - (new - cfg.hoverRpm)
        cfg.hoverRpm = new
        message = "hoverRpm = " .. new .. " (S zum Speichern)"
      elseif key == keys.s then
        saveConfig(cfg)
        message = "Gespeichert in " .. CONFIG_FILE
      elseif key == keys.q then
        running = false
      end
    end
  end

  local ok, err = pcall(parallel.waitForAny, control, tuning and tuneInput or flyInput)
  armed = false
  if logFile then logFile.close() end
  stopAll()
  term.clear()
  term.setCursorPos(1, 1)
  local text = ok and "Rotoren aus. Programm beendet." or tostring(err)
  if monitor then pcall(draw, monitor, { text }) end
  if not ok then printError(err) else print(text) end
end

---------------------------------------------------------------- Start

local args = { ... }
if args[1] == "setup" and (args[2] == nil or args[2] == "heck") then
  setup(args[2])
elseif args[1] == "tune" then
  run("tune")
elseif args[1] == nil then
  run("fly")
else
  print("Aufruf: quad | quad tune | quad setup | quad setup heck")
end
