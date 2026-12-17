-- fc.lua - Flugrechner fuer den Quadcopter
-- CC: Tweaked + CC: Sable (Lage, Position, Luftdruck) + Create: Avionics (Peripherie ueber das Schiff)
--
-- Der Flugrechner haelt den Quadcopter in der Luft: Lage, Hoehe, Position und Kurs. Er laeuft
-- immer (startup.lua) und nimmt Befehle vom Pilotrechner (pilot.lua) ueber das Kabelnetz an.
-- Kommt kein Befehl mehr (Pilotprogramm beendet, Rechner aus), bremst er ab und haelt die Stelle.
--
-- Aufruf:
--   fc               Flugrechner starten
--   fc setup         Speed Controller und Heck-Thruster zuordnen
--   fc setup heck    nur die Heck-Thruster zuordnen
--   fc autostart     startup.lua anlegen (Flugrechner startet mit dem Computer)
--   fc autostart aus startup.lua entfernen
--   fc hover 37      Schwebe-RPM vorgeben (sonst lernt der Flugrechner sie im Flug selbst)
--
-- Live-Update (update.lua): Auf Befehl vom Pilotrechner laedt der Flugrechner die neue Version,
-- schreibt seinen Zustand (Soll-Stelle, Hoehe, Kurs, Regler-Speicher, ungespeicherte Reglerwerte)
-- nach fc.patch und startet sich neu, OHNE die Rotoren anzufassen: Speed Controller und
-- Getriebe behalten ihre Einstellung. Die neue Version uebernimmt den Zustand (ohne Selbsttest).
-- Stuerzt sie in den ersten 30 s ab, kommt automatisch die vorige Version zurueck.
--
-- Tasten direkt am Flugrechner (Tastatur oder Linked Typewriter), gehen auch ohne Pilotrechner:
--   Enter        EIN (haelt Lage, Hoehe, Position und Kurs)
--   Ende         AUS (Rotoren auf 0)
--   Backspace    NOT-AUS (Rotoren auf 0)
-- (Der Pilotrechner nimmt F / Strg+F. Der Linked Typewriter schickt jede Taste an beide Rechner.)
--   Ctrl + T     Programm abbrechen (gedrueckt halten), Rotoren gehen aus
--
-- Der Zustand EIN/AUS steht in der Datei fc.state und bleibt ueber Neustarts erhalten. War der
-- Flugrechner EIN (Server-Neustart, Chunk entladen), ist er beim naechsten Start sofort wieder EIN
-- und haelt die Stelle.
--
-- Getriebe: Analog Transmissions (Simulated) zwischen Speed Controller und Rotor. Mit
-- gearAuto = true waehlt der Flugrechner die Uebersetzung selbst: hochschalten, wenn die Drehzahl
-- knapp wird, zurueckschalten nach einigen Sekunden mit viel Reserve (Hysterese). Kleine
-- Uebersetzung = feinere Drehzahlstufen und damit ruhigere Lage.
--
-- Einstellungen stehen in fc.cfg (wird beim ersten Start angelegt, Werte aus quad.cfg werden
-- uebernommen). Regler lassen sich im Flug vom Pilotrechner aus einstellen.

local CONFIG_FILE = "fc.cfg"
local HOVER_FILE = "fc.hover"   -- gelernte Schwebedrehzahl
local STATE_FILE = "fc.state"
local PATCH_FILE = "fc.patch"   -- Zustand beim Live-Update
local OLD_CONFIG = "quad.cfg"
local PROTOCOL = "quadfc1"
local CORNERS = { "FL", "FR", "BL", "BR" }
local CORNER_NAME = { FL = "vorne links", FR = "vorne rechts", BL = "hinten links", BR = "hinten rechts" }

-- Mischer: Nick-Korrektur vorne +, hinten - / Roll-Korrektur links +, rechts -
local PITCH_ARM = { FL = 1, FR = 1, BL = -1, BR = -1 }
local ROLL_ARM = { FL = 1, FR = -1, BL = 1, BR = -1 }

local DEFAULTS = {
  net = "quad",        -- Name des Fluggeraets, muss im Pilotrechner gleich sein
  channel = 4711,      -- Kanal im Kabelnetz, muss im Pilotrechner gleich sein
  front = "north",     -- wohin die Nase beim Assemblieren zeigte: north / south / east / west
  cwSign = 1,          -- 1: positive Drehzahl = Clockwise. Drehen ALLE falsch herum: -1
  rotors = {           -- dir: 1 = Clockwise, 0 = CounterClockwise
    FL = { name = "", dir = 1 },
    FR = { name = "", dir = 1 },
    BL = { name = "", dir = 0 },
    BR = { name = "", dir = 0 },
  },
  -- Schweben: Rotor-Drehzahl beim Luftdruck pressureRef. Der Flugrechner rechnet auf die
  -- aktuelle Hoehe um (duennere Luft weiter oben = mehr Drehzahl) und lernt nach.
  hoverRpm = 14.8,
  hoverLearn = 3,      -- s: so schnell lernt der Flugrechner die Schwebedrehzahl nach (0 = aus)
  attHover = 14.8,     -- Schwebe-RPM, fuer die die Regler-Werte gelten. Schwerer = mehr Schwebe-RPM:
                       -- Lage- und Hoehenregler werden im Verhaeltnis hoverRpm / attHover verstaerkt.
  pressureRef = 0.88,  -- Luftdruck, bei dem hoverRpm und die Lage-Regler gelten (ca. y 95)
  climbRpm = 5.8,      -- zusaetzliche Rotor-Drehzahl je Block/s Steigen (der Luftstrom kostet Schub)
  minRpm = 1,          -- nie 0 im Flug: Create zaehlt Anhalten/Anlaufen als Flackern
  -- Getriebe (Analog Transmission): Rotor = Controller * (15 - Signal) / 16, Signal 0 = 1:1
  gearAuto = true,     -- Uebersetzung selbst waehlen
  gearSignals = { 13, 12, 11, 10, 9, 8, 7, 5, 0 },   -- erlaubte Signale fuer gearAuto
  gearSignal = 12,     -- feste Uebersetzung, wenn gearAuto = false
  gearShift = 48,      -- nur ohne Analog Transmissions: Untersetzung von Hand, Rotor = Controller * gearShift / 256
  gearUp = 0.85,       -- hochschalten, wenn ein Rotor mehr als 85 % der Hoechstdrehzahl braucht
  gearDown = 0.5,      -- zurueckschalten, wenn der kleinere Gang 2 s lang nur zu 50 % ausgelastet waere
  maxAttCorr = 24,     -- groesste RPM-Korrektur durch die Lageregelung
  manualIn = 60,       -- Grad Schraeglage: Lageregelung aus, NOTLAUF (Tasten steuern die Rotoren direkt)
  manualOut = 40,      -- Grad: darunter wieder normale Regelung
  landFrac = 0.6,      -- Landeerkennung: braucht der Hoehenregler weniger als dieser Teil der
  landTime = 1,        --   Schwebedrehzahl, steht still und das landTime Sekunden lang: GELANDET
  landIdle = 0.5,      -- Gelandet: Rotoren auf diesen Teil der Schwebedrehzahl (Leertaste: abheben)
  pitchSign = 1,       -- -1, falls die Nick-Anzeige falsch herum ist
  rollSign = 1,        -- -1, falls die Roll-Anzeige falsch herum ist
  dFilter = 0.6,       -- Glaettung der Drehraten fuer den D-Anteil: 1 = aus, kleiner = staerker
  vFilter = 0.5,       -- Glaettung der Geschwindigkeit
  -- Flugleistung
  vMax = 8,            -- Bloecke/s vorwaerts/seitwaerts bei voller Taste (W/A/S/D). Der Tempomat darf darueber.
  accMax = 5,          -- Bloecke/s^2 Beschleunigen und Bremsen waagerecht
  fwdLift = 1.7,       -- RPM je Bl/s Fahrtwind durch die Rotoren (Neigung x Fahrt), gegen Absacken
  vLead = 4,           -- Bl/s, so weit darf die Soll-Geschwindigkeit der echten vorauslaufen
  tiltMax = 30,        -- Grad, hoechste Neigung, die der Geschwindigkeitsregler verlangt (begrenzt die Hoechstgeschw.)
  tiltRate = 40,       -- Grad/s, so schnell darf sich die Soll-Neigung aendern
  climbMax = 8,        -- Bloecke/s Steigen
  sinkMax = 5,         -- Bloecke/s Sinken
  vzAcc = 12,          -- Bloecke/s^2 Aendern der Steiggeschwindigkeit
  yawRate = 30,        -- Grad/s Drehen
  yawAcc = 20,         -- Grad/s^2 Anfahren und Abbremsen der Drehung beim leichten Copter;
                       -- wird wie die Lageregelung durch das Massenverhaeltnis geteilt
  yawAuth = 32,        -- Grad/s^2 Drehbeschleunigung bei vollem Heckschub, leichter Copter
                       -- (schwer, 325 kpg: 13,7 gemessen = 32 / 2,36)
  cmdTimeout = 0.6,    -- s ohne Befehl vom Pilotrechner: Tasten gelten als losgelassen
  -- Lage: Winkel in Grad -> RPM. lead gleicht die Traegheit der Rotoren aus (s).
  pitch = { kp = 0.6, ki = 0.1, kd = 0.5, lead = 0.35, iLimit = 5 },
  roll = { kp = 0.6, ki = 0.1, kd = 0.5, lead = 0.35, iLimit = 5 },
  -- Geschwindigkeit (Bl/s) -> Neigung (Grad). kd daempft mit der gemessenen Neigung (Grad/Grad).
  vel = { kp = 4, ki = 0.2, kd = 0.5, iLimit = 8 },
  pos = { kp = 0.5, vMax = 3 },                 -- Abweichung (Bl) -> Geschwindigkeit beim Stellehalten
  vz = { kp = 1.5, ki = 0.3, iLimit = 25 },     -- Steiggeschwindigkeit (Bl/s) -> RPM. iLimit = Hoehen-Reserve
                                               -- (mal Massenfaktor): bei schneller Fahrt brauchen die Rotoren viel mehr
  alt = { kp = 0.6, vMax = 3 },                 -- Hoehenabweichung (Bl) -> Steiggeschwindigkeit
  -- Gieren ueber zwei Heck-Thruster (Propeller erzeugen in Sable kein Rueckdrehmoment).
  -- right: der Thruster, der die Nase nach rechts dreht. Zuordnen mit 'fc setup heck'.
  tail = { left = "", right = "" },
  tailMax = 1,                                  -- hoechster Schub der Heck-Thruster, 0 bis 1
  yaw = { kp = 0.05, ki = 0.01, iLimit = 0.2, ff = 0.02 },   -- Drehrate (Grad/s) -> Schub
  heading = { kp = 1.2 },                                    -- Kursabweichung (Grad) -> Drehrate
}

-- Was aus einer alten quad.cfg uebernommen wird
local IMPORT = { "front", "cwSign", "rotors", "tail", "tailMax", "pitchSign", "rollSign", "hoverRpm", "minRpm" }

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
    if type(v) == "table" and type(r[k]) == "table" and #v == 0 then r[k] = merge(r[k], v) else r[k] = copy(v) end
  end
  return r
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

local function loadConfig()
  if fs.exists(CONFIG_FILE) then
    local t = textutils.unserialize(readFile(CONFIG_FILE) or "")
    if type(t) ~= "table" then error(CONFIG_FILE .. " ist fehlerhaft", 0) end
    return merge(DEFAULTS, t), false
  end
  local cfg = copy(DEFAULTS)
  if fs.exists(OLD_CONFIG) then
    local old = textutils.unserialize(readFile(OLD_CONFIG) or "")
    if type(old) == "table" then
      for _, k in ipairs(IMPORT) do
        if old[k] ~= nil then
          cfg[k] = type(cfg[k]) == "table" and merge(cfg[k], old[k]) or copy(old[k])
        end
      end
      return cfg, true
    end
  end
  return cfg, false
end

local function saveConfig(cfg) writeFile(CONFIG_FILE, textutils.serialize(cfg)) end

local function clamp(x, lo, hi)
  if x < lo then return lo elseif x > hi then return hi end
  return x
end

local function approach(cur, want, step)
  return cur + clamp(want - cur, -step, step)
end

local function sign(x) return x > 0 and 1 or (x < 0 and -1 or 0) end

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
local GRAVITY = 11   -- Bloecke/s^2 in Sable (Overworld)

local function round3(v) return math.floor(v * 1000 + 0.5) / 1000 end

---------------------------------------------------------------- Einstellbare Werte (fuer den Pilotrechner)

-- key: Pfad in fc.cfg; "att.x" stellt Nick und Roll gemeinsam
local TUNE = {
  { key = "att.kp", label = "Lage kp" }, { key = "att.ki", label = "Lage ki" },
  { key = "att.kd", label = "Lage kd" }, { key = "att.lead", label = "Lage Vorhalt" },
  { key = "vel.kp", label = "Geschw. kp" }, { key = "vel.ki", label = "Geschw. ki" },
  { key = "vel.kd", label = "Geschw. kd (Daempfung)" },
  { key = "pos.kp", label = "Stelle kp" },
  { key = "vz.kp", label = "Steigen kp" }, { key = "vz.ki", label = "Steigen ki" },
  { key = "alt.kp", label = "Hoehe kp" },
  { key = "yaw.kp", label = "Drehrate kp" }, { key = "yaw.ki", label = "Drehrate ki" },
  { key = "yaw.ff", label = "Drehrate ff" }, { key = "heading.kp", label = "Kurs kp" },
  { key = "hoverRpm", label = "Schwebe-RPM", step = 0.1 },
  { key = "climbRpm", label = "RPM je Bl/s", step = 0.2 },
  { key = "vMax", label = "max. Geschw. W", step = 1 },
  { key = "climbMax", label = "max. Steigen", step = 1 },
  { key = "yawRate", label = "max. Drehrate", step = 5 },
  { key = "yawAcc", label = "Dreh-Beschleun." }, { key = "yawAuth", label = "Heck-Wirkung" },
  { key = "tiltMax", label = "max. Neigung", step = 2 },
  { key = "vz.iLimit", label = "Hoehen-Reserve", step = 2 },
  { key = "fwdLift", label = "RPM je Fahrtwind", step = 0.2 },
}

local function tuneGet(cfg, key)
  local a, b = key:match("^(%w+)%.(%w+)$")
  if a == "att" then return cfg.pitch[b] end
  if a then return cfg[a][b] end
  return cfg[key]
end

local function tuneSet(cfg, key, v)
  local a, b = key:match("^(%w+)%.(%w+)$")
  if a == "att" then cfg.pitch[b] = v; cfg.roll[b] = v
  elseif a then cfg[a][b] = v
  else cfg[key] = v end
end

local function tuneAdjust(cfg, key, dir)
  local entry
  for _, e in ipairs(TUNE) do if e.key == key then entry = e end end
  if not entry then return false end
  local v = tuneGet(cfg, key)
  if entry.step then
    v = math.max(0, v + dir * entry.step)
  elseif v == 0 then
    v = dir > 0 and 0.01 or 0
  else
    v = dir > 0 and v * 1.1 or v / 1.1
    if v < 0.001 then v = 0 end
  end
  tuneSet(cfg, key, round3(v))
  return true
end

---------------------------------------------------------------- Sensorik

-- Nick: Nase hoch positiv, Roll: rechte Seite runter positiv, Kurs: 0 = Norden, 90 = Osten.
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
    x = pose.position.x, y = pose.position.y, z = pose.position.z,
  }
end

-- Luftdruck (CC: Sable). Ohne die API: Sables Standardkurve mit Meereshoehe 63.
-- Achtung: getAirPressure laeuft im Hauptthread und kostet einen Tick. Deshalb nur selten und
-- parallel zu den anderen Aufrufen abfragen.
local function airPressure(s)
  if aerodynamics and aerodynamics.getAirPressure then
    local ok, p = pcall(aerodynamics.getAirPressure, s.x, s.y, s.z)
    if ok and type(p) == "number" and p > 0 then return p end
  end
  return math.exp(-0.004 * (s.y - 63))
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

-- Faktor einer Analog Transmission (Welle -> Zahnrad)
local function signalFactor(s) return s == 0 and 1 or (15 - s) / 16 end

-- Alle Analog Transmissions suchen. Create Avionics meldet sie als 'analog_transmission',
-- Gadgets & Gizmos als 'analogue_transmission' (ohne Abfrage von Faktor und Drehzahl).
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
          list[#list + 1] = {
            quadName = name,
            setSignal = g.setSignal,
            getSignal = g.getSignal,
            getRotationModifier = function() return signalFactor(g.getSignal()) end,
          }
        end
      end
    end
  end
  return list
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

local function wrapThruster(name)
  local p = peripheral.wrap(name)
  if not p then error("Heck-Thruster '" .. name .. "' nicht gefunden. 'fc setup heck' ausfuehren.", 0) end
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
      if x <= 0 then t.acc = 0 else t.acc = t.acc + x end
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

local function autostart(off)
  if off then
    fs.delete("startup.lua")
    print("startup.lua entfernt.")
  else
    writeFile("startup.lua", 'shell.run("fc")\n')
    print("startup.lua angelegt: Der Flugrechner startet jetzt mit dem Computer.")
  end
end

-- Einbaurichtung der Analog Transmissions pruefen: Der Speed Controller muss auf die Welle
-- treiben, der Rotor am Zahnrad haengen. Dazu laufen die Controller kurz mit 16 RPM.
local TEST_RPM = 16
local function checkAnalogDirection(cfg, gears)
  for _, g in ipairs(gears) do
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

---------------------------------------------------------------- Flugrechner

local function run(patchStart)
  local cfg, imported = loadConfig()
  if not fs.exists(CONFIG_FILE) then saveConfig(cfg) end
  if not sublevel then error("Die API 'sublevel' (CC: Sable) fehlt.", 0) end
  if not sublevel.isInPlotGrid() then error("Der Computer sitzt nicht auf einer assemblierten Contraption.", 0) end
  local fwd = FRONT[cfg.front]
  if not fwd then error("front in " .. CONFIG_FILE .. " muss north, south, east oder west sein.", 0) end
  local right = cross(fwd, UP)
  for _, c in ipairs(CORNERS) do
    local r = cfg.rotors[c]
    if r.name == "" or not peripheral.isPresent(r.name) then
      error(("Rotor %s (%s) nicht gefunden: '%s'. Erst 'fc setup' ausfuehren."):format(c, CORNER_NAME[c], r.name), 0)
    end
  end
  local modem = peripheral.find("modem", function(_, m) return not m.isWireless() end)
  if not modem then
    error("Kein Wired Modem am Flugrechner. Ohne Kabelnetz kein Pilotrechner.", 0)
  end
  modem.open(cfg.channel)

  local resume = (readFile(STATE_FILE) or "") == "armed"
  local learned = tonumber(readFile(HOVER_FILE) or "")
  if learned and learned > 0 then cfg.hoverRpm = learned end
  local savedHover = cfg.hoverRpm
  local message = imported and ("Werte aus " .. OLD_CONFIG .. " uebernommen") or ""
  local function note(text) message = text end

  -- Live-Update: Zustand der vorigen Version uebernehmen
  local upd = loadUpdater()
  local version = upd and upd.localVersion() or 0
  local patch
  if patchStart then
    patch = textutils.unserialize(readFile(PATCH_FILE) or "")
    if type(patch) ~= "table" then patch = nil end
  elseif fs.exists(PATCH_FILE) then
    fs.delete(PATCH_FILE)   -- alter Rest von einem Update
  end
  if patch then
    resume = patch.armed == true
    if type(patch.tune) == "table" then   -- im Flug verstellte, noch nicht gespeicherte Reglerwerte
      for _, e in ipairs(TUNE) do
        if type(patch.tune[e.key]) == "number" then tuneSet(cfg, e.key, patch.tune[e.key]) end
      end
    end
    if tonumber(patch.hoverRpm) then cfg.hoverRpm = tonumber(patch.hoverRpm) end
  end
  local patchT   -- os.clock() beim Uebernehmen: so lange gilt ein Absturz als Fehler des Updates

  -- Getriebe
  local gears = findAnalogGears()
  local gear = { list = {}, idx = 1, shift = cfg.gearShift, lastShift = -100, lowT = 0, count = 0 }
  if #gears > 0 then
    if #gears ~= #CORNERS then
      error(("%d Analog Transmissions gefunden, erwartet %d (eine je Rotor) oder keine."):format(#gears, #CORNERS), 0)
    end
    local list = cfg.gearAuto and cfg.gearSignals or { cfg.gearSignal }
    for _, s in ipairs(list) do
      if type(s) ~= "number" or s ~= math.floor(s) or s < 0 or s > 14 then
        error("Getriebe-Signale muessen ganze Zahlen von 0 bis 14 sein.", 0)
      end
      gear.list[#gear.list + 1] = { signal = s, shift = 256 * signalFactor(s) }
    end
    table.sort(gear.list, function(a, b) return a.shift < b.shift end)
    -- Startgang: der kleinste mit genug Reserve fuers Schweben, nach Neustart der eingestellte
    local current = gears[1].getSignal()
    gear.idx = nil
    for i, g in ipairs(gear.list) do
      if resume and g.signal == current then gear.idx = i end
    end
    if not gear.idx then
      local need = cfg.hoverRpm * 2
      gear.idx = #gear.list
      for i = #gear.list, 1, -1 do if gear.list[i].shift >= need then gear.idx = i end end
    end
    gear.shift = gear.list[gear.idx].shift
    local sig = gear.list[gear.idx].signal
    local tasks = {}
    for _, g in ipairs(gears) do tasks[#tasks + 1] = function() g.setSignal(sig) end end
    parallel.waitForAll(table.unpack(tasks))
    if not resume and not patch then
      sleep(0.2)
      for _, g in ipairs(gears) do
        if g.getSignal() ~= sig then
          error(("Analog Transmission %s steht auf %s statt %d."):format(pname(g), tostring(g.getSignal()), sig), 0)
        end
      end
      checkAnalogDirection(cfg, gears)
    end
  else
    gears = nil
    if cfg.gearShift <= 0 or cfg.gearShift > 256 then
      error("gearShift in " .. CONFIG_FILE .. " muss zwischen 1 und 256 liegen.", 0)
    end
  end

  -- Heck-Thruster: beide oder keiner
  local tail
  if cfg.tail.left ~= "" or cfg.tail.right ~= "" then
    if cfg.tail.left == "" or cfg.tail.right == "" then
      error("Nur ein Heck-Thruster zugeordnet. 'fc setup heck' ausfuehren.", 0)
    end
    tail = { left = wrapThruster(cfg.tail.left), right = wrapThruster(cfg.tail.right) }
  end
  local fuel = {}

  local armed, running = false, true
  local armRequest, stopRequest = resume, not resume
  local status = "AUS"
  local manual, landed, landT = false, false, 0   -- NOTLAUF / GELANDET
  local hoverRef = nil   -- hoechste Schwebe-RPM seit dem Einschalten: Lernen darf im Flug nicht weit darunter
  local held = {}
  local cfgVersion = 1

  -- Regler-Zustaende
  local att = { pitch = { i = 0 }, roll = { i = 0 } }
  local I = { f = 0, r = 0, vz = 0, yaw = 0 }
  local target = { pitch = 0, roll = 0 }      -- Soll-Neigung
  local tv = { f = 0, r = 0, vz = 0, yaw = 0 } -- Soll-Geschwindigkeiten (rampenbegrenzt)
  local hold = {}                              -- p = {x,z}, y, h: festzuhaltende Werte
  local gotoMode = false
  local cmd = { fwd = 0, right = 0, up = 0, turn = 0, t = -100 }
  local hoverAvg
  local learn = { rpm = 0, ay = 0, vy = 0 }
  local out = { uP = 0, uR = 0, coll = 0, uY = 0, rpm = { FL = 0, FR = 0, BL = 0, BR = 0 } }
  local lastSent = {}
  local tailOut = { left = 0, right = 0 }
  local pending = {}
  local patchDl, patchBusy   -- geladenes Update / Laden laeuft

  local function send(msg)
    msg.proto, msg.net, msg.from = PROTOCOL, cfg.net, "fc"
    modem.transmit(cfg.channel, cfg.channel, msg)
  end

  local function sendCfg()
    local list = {}
    for _, e in ipairs(TUNE) do list[#list + 1] = { key = e.key, label = e.label, value = tuneGet(cfg, e.key) } end
    send({ type = "cfg", tune = list, version = cfgVersion, hoverRpm = cfg.hoverRpm })
  end

  local function writeState(on) writeFile(STATE_FILE, on and "armed" or "off") end
  local function saveHover()
    if math.abs(cfg.hoverRpm - savedHover) >= 0.05 then
      writeFile(HOVER_FILE, tostring(round3(cfg.hoverRpm)))
      savedHover = cfg.hoverRpm
      cfgVersion = cfgVersion + 1   -- Pilotrechner zeigt den neuen Wert
    end
  end
  -- Masse-Faktor: schwerer = mehr Schwebe-RPM = jede RPM Korrektur wirkt schwaecher
  local function massGain() return clamp(cfg.hoverRpm / cfg.attHover, 0.3, 6) end

  -- Controller-Werte fuer die Rotor-Drehzahlen (nur geaenderte, oder alle mit force)
  local function changes(rpms, force)
    local list = {}
    for _, c in ipairs(CORNERS) do
      local r = cfg.rotors[c]
      local sgn = (r.dir == 1) and cfg.cwSign or -cfg.cwSign
      local v = 0
      if rpms[c] > 0 then v = clamp(math.floor(rpms[c] * 256 / gear.shift + 0.5), 1, 256) end
      v = v * sgn
      if force or v ~= lastSent[c] then
        lastSent[c] = v
        list[#list + 1] = { r.name, v }
      end
    end
    return list
  end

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

  -- Gangwahl mit Hysterese. need = hoechste verlangte Rotor-Drehzahl in diesem Takt.
  local function chooseGear(need, now, dt)
    if not gears or not cfg.gearAuto or #gear.list < 2 then return false end
    if now - gear.lastShift < 1 then return false end
    local cur = gear.list[gear.idx]
    local new = gear.idx
    if need > cfg.gearUp * cur.shift and gear.idx < #gear.list then
      new = #gear.list
      for i = #gear.list, gear.idx + 1, -1 do
        if gear.list[i].shift * cfg.gearUp * 0.8 >= need then new = i end
      end
      gear.lowT = 0
    elseif gear.idx > 1 and need < cfg.gearDown * gear.list[gear.idx - 1].shift then
      gear.lowT = gear.lowT + dt
      if gear.lowT >= 2 then new = gear.idx - 1; gear.lowT = 0 end
    else
      gear.lowT = 0
    end
    if new == gear.idx then return false end
    gear.idx = new
    gear.shift = gear.list[new].shift
    gear.lastShift = now
    gear.count = gear.count + 1
    local sig = gear.list[new].signal
    for _, g in ipairs(gears) do pending[#pending + 1] = function() g.setSignal(sig) end end
    return true
  end

  local function arm(s)
    held = {}
    for _, p in pairs(att) do p.i = 0; p.u = nil end
    for k in pairs(I) do I[k] = 0 end
    for k in pairs(tv) do tv[k] = 0 end
    target.pitch, target.roll = 0, 0
    learn = { rpm = cfg.hoverRpm, ay = 0, vy = 0 }
    hold = { p = { s.x, s.z }, y = s.y, h = s.heading }
    gotoMode = false
    manual, landed, landT = false, false, 0
    hoverRef = cfg.hoverRpm
    armed = true
    status = "EIN"
    writeState(true)
  end

  local function disarm(why)
    armed = false
    status = why
    writeState(false)
    saveHover()
    stopAll()
  end

  local function attStep(p, g, err, rate, dt)
    p.i = clamp(p.i + g.ki * err * dt, -g.iLimit, g.iLimit)
    local u = g.kp * err + p.i - g.kd * rate
    local v = u
    if p.u and dt > 0 then v = u + (g.lead or 0) * (u - p.u) / dt end
    p.u = u
    return v
  end

  local function draw(lines)
    term.clear()
    for i, line in ipairs(lines) do
      term.setCursorPos(1, i)
      term.write(line)
    end
  end

  local function control()
    local prev, lastT
    local rate = { pitch = 0, roll = 0, heading = 0, vx = 0, vy = 0, vz = 0 }
    local loops, hz, hzT, frame = 0, 0, os.clock(), 0
    local press = airPressure(readState(cfg, fwd, right))
    while running do
      local s
      local tasks = { function() s = readState(cfg, fwd, right) end }
      if prev and frame % 20 == 0 then
        tasks[#tasks + 1] = function() press = airPressure(prev) end
      end
      for _, e in ipairs(pending) do
        if type(e) == "function" then
          tasks[#tasks + 1] = e
        else
          local name, rpm = e[1], e[2]
          tasks[#tasks + 1] = function() peripheral.call(name, "setTargetSpeed", rpm) end
        end
      end
      pending = {}
      if tail and frame % 40 == 0 then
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
      local S = clamp(cfg.pressureRef / press, 0.3, 4)   -- duennere Luft: mehr Drehzahl je Korrektur

      if stopRequest then
        stopRequest = false
        disarm(status)   -- Rotoren immer auf 0, auch wenn schon AUS
      end
      if armRequest then
        armRequest = false
        arm(s)
        if resume then note("Nach Neustart weiter EIN"); resume = false end
      end
      if patch then
        -- Live-Update: Soll-Werte und Regler-Speicher der vorigen Version uebernehmen
        local p = patch
        patch = nil
        if armed then
          if type(p.hold) == "table" then hold = p.hold end
          for k, v in pairs(type(p.I) == "table" and p.I or {}) do if I[k] ~= nil then I[k] = v end end
          for k, v in pairs(type(p.tv) == "table" and p.tv or {}) do if tv[k] ~= nil then tv[k] = v end end
          for k, v in pairs(type(p.target) == "table" and p.target or {}) do if target[k] ~= nil then target[k] = v end end
          for k, v in pairs(type(p.att) == "table" and p.att or {}) do if att[k] then att[k].i = v end end
          gotoMode, manual, landed = p.gotoMode == true, p.manual == true, p.landed == true
          hoverRef = tonumber(p.hoverRef) or hoverRef
          if type(p.status) == "string" then status = p.status end
        end
        if type(p.cfgVersion) == "number" then cfgVersion = p.cfgVersion + 1 end   -- Pilot holt die Werte neu
        patchT = now
        fs.delete(PATCH_FILE)
        note(("Update aktiv: Version %d"):format(version))
      end

      if prev and dt > 0 then
        local a = clamp(cfg.dFilter, 0.05, 1)
        rate.pitch = rate.pitch + a * ((s.pitch - prev.pitch) / dt - rate.pitch)
        rate.roll = rate.roll + a * ((s.roll - prev.roll) / dt - rate.roll)
        rate.heading = rate.heading + a * (wrap180(s.heading - prev.heading) / dt - rate.heading)
        local b = clamp(cfg.vFilter, 0.05, 1)
        rate.vx = rate.vx + b * ((s.x - prev.x) / dt - rate.vx)
        rate.vy = rate.vy + b * ((s.y - prev.y) / dt - rate.vy)
        rate.vz = rate.vz + b * ((s.z - prev.z) / dt - rate.vz)
      end
      -- Richtungen in der Waagerechten: vorne / rechts nach Kurs
      local h = math.rad(s.heading)
      local fx, fz, rx, rz = math.sin(h), -math.cos(h), math.cos(h), math.sin(h)
      s.vf = rate.vx * fx + rate.vz * fz
      s.vr = rate.vx * rx + rate.vz * rz
      s.vy = rate.vy

      if armed and prev and dt > 0 then
        do
          local stick = cmd
          if now - cmd.t > cfg.cmdTimeout then stick = { fwd = 0, right = 0, up = 0, turn = 0 } end
          local active = stick.fwd ~= 0 or stick.right ~= 0 or stick.up ~= 0 or stick.turn ~= 0
          if active then gotoMode = false end

          -- NOTLAUF: ab manualIn Grad Schraeglage keine Regelung mehr, W/A/S/D kippen direkt,
          -- Leer/Shift mehr/weniger Schub, Q/E Heck. Unter manualOut Grad wieder normale Regelung.
          if manual and s.tilt < cfg.manualOut then
            manual = false
            status = "EIN"; note("Notlauf beendet, Regelung wieder an")
            target.pitch = clamp(s.pitch, -cfg.tiltMax, cfg.tiltMax)
            target.roll = clamp(s.roll, -cfg.tiltMax, cfg.tiltMax)
            for _, p in pairs(att) do p.i = 0; p.u = nil end
            I.f, I.r, I.yaw = 0, 0, 0
            -- senkrecht: sofort Fall stoppen (Log 4d1c6d0c: mit tv.vz = -24 blieben die Rotoren aus)
            tv.f, tv.r, tv.vz, tv.yaw = s.vf, s.vr, 0, rate.heading
            hold = {}
          elseif not manual and s.tilt > cfg.manualIn then
            manual, landed = true, false
            status = "NOTLAUF"; note(("NOTLAUF: %.0f Grad schraeg, Tasten steuern direkt"):format(s.tilt))
            hold = {}; gotoMode = false
          end

          local uP, uR, coll, uY
          if manual then
            local mc = cfg.maxAttCorr * massGain()
            uP = -clamp(stick.fwd, -1, 1) * mc           -- W: Nase runter (vorne langsamer)
            uR = clamp(stick.right, -1, 1) * mc          -- D: rechte Seite runter
            -- Kopfueber drueckt Schub nach unten (Log 4d1c6d0c: bis -71 Bl/s): ab 80 Grad weniger,
            -- ab 96 Grad nur noch 20 % - genug Unterschied zwischen den Rotoren zum Umdrehen
            local up = clamp((100 - s.tilt) / 20, 0.2, 1)
            coll = cfg.hoverRpm * S * up * (1 + 0.5 * clamp(stick.up, -1, 1))
            uY = tail and clamp(stick.turn, -1, 1) * clamp(cfg.tailMax, 0, 1) or 0
          elseif landed then
            -- GELANDET: nichts regeln (kein I-Anteil laeuft weg), Rotoren im Leerlauf
            uP, uR, uY = 0, 0, 0
            coll = cfg.hoverRpm * S * cfg.landIdle
            I.f, I.r, I.vz, I.yaw = 0, 0, 0, 0
            for _, p in pairs(att) do p.i = 0; p.u = nil end
            for k in pairs(tv) do tv[k] = 0 end
            target.pitch, target.roll = 0, 0
            hold = {}
            if stick.up > 0 or s.vy < -2 then
              landed, landT = false, 0
              status = "EIN"; note(stick.up > 0 and "Abheben" or "Gelandet, aber faellt: Regelung an")
            end
          else
            -- Waagerecht: Soll-Geschwindigkeit -> Soll-Neigung
            local gf, gr = 0, 0
            if stick.fwd ~= 0 or stick.right ~= 0 then
              hold.p = nil
              -- vorwaerts nach oben offen: der Tempomat schickt Vielfache von vMax
              gf, gr = clamp(stick.fwd, -1, 1000 / cfg.vMax) * cfg.vMax, clamp(stick.right, -1, 1) * cfg.vMax
            elseif not hold.p then
              -- bremsen, dann die Stelle festhalten
              if math.sqrt(s.vf ^ 2 + s.vr ^ 2) < 0.5 and math.abs(tv.f) + math.abs(tv.r) < 0.1 then
                hold.p = { s.x, s.z }
              end
            end
            if hold.p then
              local ex, ez = hold.p[1] - s.x, hold.p[2] - s.z
              gf, gr = cfg.pos.kp * (ex * fx + ez * fz), cfg.pos.kp * (ex * rx + ez * rz)
              local vm = gotoMode and cfg.vMax or cfg.pos.vMax
              local m = math.sqrt(gf * gf + gr * gr)
              if m > vm then gf, gr = gf * vm / m, gr * vm / m end
            end
            -- Die Soll-Rampe darf der echten Geschwindigkeit nicht davonlaufen: sonst steht bei
            -- Tempomat 189 und Ist 44 (Neigung am Anschlag) nach S noch 30 s lang "beschleunigen" an.
            tv.f = clamp(tv.f, s.vf - cfg.vLead, s.vf + cfg.vLead)
            tv.r = clamp(tv.r, s.vr - cfg.vLead, s.vr + cfg.vLead)
            local pf, pr = tv.f, tv.r
            tv.f = approach(tv.f, gf, cfg.accMax * dt)
            tv.r = approach(tv.r, gr, cfg.accMax * dt)
            local ef, er = tv.f - s.vf, tv.r - s.vr
            -- Vorsteuerung: die gewollte Beschleunigung gleich als Neigung (tan = a / g)
            local ffF = math.deg(math.atan((tv.f - pf) / dt / GRAVITY))
            local ffR = math.deg(math.atan((tv.r - pr) / dt / GRAVITY))
            -- Daempfung: die tatsaechliche Neigung ist die tatsaechliche Beschleunigung. Hinkt die
            -- Lage hinterher, nimmt der D-Anteil die Soll-Neigung frueher zurueck (kein Ueberschwingen).
            local kd = cfg.vel.kd or 0
            local wantF = cfg.vel.kp * ef + I.f + ffF + kd * (ffF + s.pitch)
            local wantR = cfg.vel.kp * er + I.r + ffR + kd * (ffR - s.roll)
            local m = math.sqrt(wantF * wantF + wantR * wantR)
            if m > cfg.tiltMax then
              wantF, wantR = wantF * cfg.tiltMax / m, wantR * cfg.tiltMax / m
            else
              I.f = clamp(I.f + cfg.vel.ki * ef * dt, -cfg.vel.iLimit, cfg.vel.iLimit)
              I.r = clamp(I.r + cfg.vel.ki * er * dt, -cfg.vel.iLimit, cfg.vel.iLimit)
            end
            -- Vorwaerts beschleunigen = Nase runter (Nick negativ), rechts = rechte Seite runter
            target.pitch = approach(target.pitch, -wantF, cfg.tiltRate * dt)
            target.roll = approach(target.roll, wantR, cfg.tiltRate * dt)

            -- Senkrecht: Soll-Steiggeschwindigkeit -> Grunddrehzahl
            local gz = 0
            if stick.up ~= 0 then
              hold.y = nil
              gz = stick.up > 0 and stick.up * cfg.climbMax or stick.up * cfg.sinkMax
            elseif not hold.y then
              if math.abs(s.vy) < 0.3 and math.abs(tv.vz) < 0.05 then hold.y = s.y end
            end
            if hold.y then gz = clamp(cfg.alt.kp * (hold.y - s.y), -cfg.alt.vMax, cfg.alt.vMax) end
            local pz = tv.vz
            tv.vz = approach(tv.vz, gz, cfg.vzAcc * dt)
            local ez = tv.vz - s.vy
            local M = massGain()
            -- Zieht der I-Anteil in die falsche Richtung (z. B. nach dem Abbremsen), schneller abbauen
            local kiz = cfg.vz.ki * M * ((ez * I.vz < 0) and 3 or 1)
            I.vz = clamp(I.vz + kiz * ez * dt, -cfg.vz.iLimit * M, cfg.vz.iLimit * M)
            local lift = cfg.hoverRpm + I.vz   -- Schwebedrehzahl beim Druck pressureRef
            -- Vorsteuerung: Beschleunigung a braucht lift * a / g mehr Drehzahl
            local ffz = lift * (tv.vz - pz) / dt / GRAVITY
            -- Fahrtwind: geneigt stroemt die Fahrt von vorn durch die Rotoren wie beim Steigen und
            -- kostet Schub (Log GbJHBBuc: 44 Bl/s bei 20 Grad brauchte ~25 RPM mehr)
            local inflow = math.max(0, s.vf * math.sin(math.rad(-s.pitch)) + s.vr * math.sin(math.rad(s.roll)))
            coll = (lift + cfg.vz.kp * M * ez + ffz) * S + cfg.climbRpm * math.max(tv.vz, 0)
              + (cfg.fwdLift or 0) * inflow
            coll = coll / math.max(0.7, math.cos(math.rad(s.tilt)))
            -- Landeerkennung: steht still und der Hoehenregler will deutlich weniger als Schweben
            -- (sitzt auf dem Boden, der I-Anteil wuerde sonst immer weiter runterlaufen)
            local effort = lift + cfg.vz.kp * M * ez
            -- Vergleich mit der Schwebe-RPM vom Einschalten: die gelernte koennte am Boden mitsinken
            if stick.up <= 0 and math.abs(s.vy) < 0.3 and effort < cfg.landFrac * (hoverRef or cfg.hoverRpm) then
              landT = landT + dt
              if landT >= cfg.landTime then
                landed, landT = true, 0
                I.vz = 0
                status = "GELANDET"; note("Gelandet - Leertaste hebt ab")
              end
            else
              landT = 0
            end
            hoverAvg = hoverAvg and (hoverAvg + (lift - hoverAvg) * math.min(1, dt / 2)) or lift

            -- Lage
            local mc = cfg.maxAttCorr * M
            uP = clamp(attStep(att.pitch, cfg.pitch, target.pitch - s.pitch, rate.pitch, dt) * S * M, -mc, mc)
            uR = clamp(attStep(att.roll, cfg.roll, target.roll - s.roll, rate.roll, dt) * S * M, -mc, mc)

            -- Kurs: Soll-Drehrate. Beim Loslassen den Anhaltepunkt aus dem Bremsweg festlegen.
            -- Ein schwerer Copter dreht traeger (das Heck schafft weniger Drehbeschleunigung):
            -- Beschleunigung durch M teilen, Verstaerkung mal M, wie bei der Lageregelung.
            uY = 0
            if tail then
              local yA = cfg.yawAcc / M                       -- geplante Dreh-Beschleunigung
              local auth = math.max(1, (cfg.yawAuth or 32) / M) -- was das Heck bei vollem Schub schafft
              local gy
              if stick.turn ~= 0 then
                hold.h = nil
                gy = clamp(stick.turn, -1, 1) * cfg.yawRate
              else
                if not hold.h then
                  hold.h = wrap180(s.heading + rate.heading * math.abs(rate.heading) / (2 * yA))
                end
                local e = wrap180(hold.h - s.heading)
                gy = sign(e) * math.min(cfg.yawRate, math.sqrt(2 * yA * math.abs(e)), cfg.heading.kp * math.abs(e))
              end
              local tvPrev = tv.yaw
              tv.yaw = approach(tv.yaw, gy, (stick.turn ~= 0 and 1 or 2) * yA * dt)
              local tvDot = (tv.yaw - tvPrev) / dt
              local ey = tv.yaw - rate.heading
              I.yaw = clamp(I.yaw + cfg.yaw.ki * M * ey * dt, -cfg.yaw.iLimit, cfg.yaw.iLimit)
              local tm = clamp(cfg.tailMax, 0, 1)
              uY = clamp(cfg.yaw.ff * tv.yaw + tvDot / auth + cfg.yaw.kp * M * ey + I.yaw, -tm, tm)
            end

          end

          -- Mischen, Gang waehlen, senden
          local rpms, need = {}, 0
          for _, c in ipairs(CORNERS) do
            local r = coll + uP * PITCH_ARM[c] + uR * ROLL_ARM[c]
            need = math.max(need, r)
            rpms[c] = r
          end
          local shifted = chooseGear(need, now, dt)
          local sum = 0
          for _, c in ipairs(CORNERS) do
            rpms[c] = clamp(rpms[c], cfg.minRpm, gear.shift)
            sum = sum + rpms[c]
          end
          -- Schwebedrehzahl lernen (Kraftgleichgewicht): mittlere Rotordrehzahl (mit Rotor-
          -- Traegheit), weniger Steigverlust, geteilt durch (1 + a/g), umgerechnet auf pressureRef.
          learn.rpm = learn.rpm + (sum / 4 - learn.rpm) * dt / (0.5 + dt)
          learn.ay = learn.ay + ((s.vy - learn.vy) / dt - learn.ay) * dt / (0.3 + dt)
          learn.vy = s.vy
          -- Nur fast waagerecht und ohne schnelle Fahrt: geneigt stroemt auch die Fahrt durch die Rotoren.
          -- nur wenn der Hoehenregler bekommt, was er will (am Boden will er runter und kommt nicht)
          if cfg.hoverLearn > 0 and not manual and not landed and stick.up == 0 and s.tilt < 8
            and math.abs(tv.vz) < 1 and math.abs(tv.vz - s.vy) < 1 and s.vf * s.vf + s.vr * s.vr < 4
            and math.abs(s.vy) < 3 and math.abs(learn.ay) < 4 then
            local eff = learn.rpm * math.cos(math.rad(s.tilt)) - cfg.climbRpm * math.max(s.vy, 0)
            local est = eff / S / (1 + learn.ay / GRAVITY)
            -- Nach unten hoechstens auf 75 % vom Einschaltwert: steht er unerkannt auf dem Boden,
            -- tragen die Rotoren weniger und das Lernen wuerde immer weiter sinken (Log mahXv7l4vx: 5 statt 35)
            local lo = math.max(1, 0.75 * (hoverRef or cfg.hoverRpm))
            cfg.hoverRpm = clamp(cfg.hoverRpm + (est - cfg.hoverRpm) * math.min(1, dt / cfg.hoverLearn), lo, 250)
            hoverRef = math.max(hoverRef or 0, cfg.hoverRpm)   -- Bezug: hoechster Wert dieses Flugs
          end
          local list = changes(rpms, shifted)
          for _, e in ipairs(list) do pending[#pending + 1] = e end
          tailTasks(uY)
          out.uP, out.uR, out.coll, out.uY, out.rpm, out.need = uP, uR, coll, uY, rpms, need
        end
      end
      prev, lastT = s, now

      loops = loops + 1
      if now - hzT >= 1 then
        hz = loops / (now - hzT)
        loops, hzT = 0, now
      end
      frame = frame + 1
      if frame % 600 == 0 then saveHover() end   -- etwa alle 30 s

      send({ type = "tel", t = now, armed = armed, status = status, msg = message,
        pitch = s.pitch, roll = s.roll, heading = s.heading, x = s.x, y = s.y, z = s.z,
        vf = s.vf, vr = s.vr, vy = s.vy, rateH = rate.heading, press = press,
        tPitch = target.pitch, tRoll = target.roll, tvf = tv.f, tvr = tv.r, tvz = tv.vz, tYaw = tv.yaw,
        holdY = hold.y, holdH = hold.h, holdX = hold.p and hold.p[1], holdZ = hold.p and hold.p[2],
        uP = out.uP, uR = out.uR, coll = out.coll, uY = out.uY,
        FL = lastSent.FL or 0, FR = lastSent.FR or 0, BL = lastSent.BL or 0, BR = lastSent.BR or 0,
        gearShift = gear.shift, gears = gear.count, tailL = tailOut.left, tailR = tailOut.right,
        fuelL = fuel.left, fuelR = fuel.right, hz = hz, hover = hoverAvg, hoverRpm = cfg.hoverRpm, cfgVersion = cfgVersion,
        pilot = now - cmd.t <= cfg.cmdTimeout, gotoMode = gotoMode, ver = version, upd = upd ~= nil })

      if patchDl then break end   -- Update geladen: raus, Rotoren bleiben wie sie sind

      if frame % 10 == 0 then
        draw({
          "Flugrechner [" .. status .. "]  Netz " .. cfg.net .. "/" .. cfg.channel .. "  v" .. version,
          ("Nick %6.1f  Roll %6.1f  Kurs %6.1f"):format(s.pitch, s.roll, s.heading),
          ("Pos %8.1f %7.1f %8.1f"):format(s.x, s.y, s.z),
          ("Geschw. vor %5.1f rechts %5.1f hoch %5.1f"):format(s.vf, s.vr, s.vy),
          ("Getriebe %d/256  Wechsel %d  Druck %.3f"):format(gear.shift, gear.count, press),
          ("Pilot %s  Takt %.0f Hz"):format(now - cmd.t <= cfg.cmdTimeout and "verbunden" or "keine Befehle", hz),
          message,
          "",
          "Enter EIN  Ende AUS  Backspace NOT-AUS",
          "Ctrl+T halten: beenden (Rotoren aus)",
        })
      end
    end
  end

  local function handleMessage(msg)
    if type(msg) ~= "table" or msg.proto ~= PROTOCOL or msg.net ~= cfg.net or msg.from == "fc" then return end
    local t = msg.type
    if t == "stick" then
      cmd = { fwd = tonumber(msg.fwd) or 0, right = tonumber(msg.right) or 0,
        up = tonumber(msg.up) or 0, turn = tonumber(msg.turn) or 0, t = os.clock() }
    elseif t == "goto" then
      if armed then
        hold.p = { tonumber(msg.x) or hold.p and hold.p[1] or 0, tonumber(msg.z) or hold.p and hold.p[2] or 0 }
        if tonumber(msg.y) then hold.y = tonumber(msg.y) end
        if tonumber(msg.heading) then hold.h = wrap180(tonumber(msg.heading)) end
        gotoMode = true
      end
    elseif t == "nudge" then
      if armed and tonumber(msg.dy) then hold.y = (hold.y or 0) + tonumber(msg.dy) end
    elseif t == "arm" then
      if not armed then armRequest = true end
    elseif t == "off" then
      if armed then status = "AUS (Pilot)"; stopRequest = true end
    elseif t == "estop" then
      status = "NOT-AUS (Pilot)"; stopRequest = true
    elseif t == "adjust" or t == "zero" then
      local ok
      if t == "zero" then
        ok = tuneAdjust(cfg, msg.key, 0)   -- prueft nur, ob es den Wert gibt
        if ok then tuneSet(cfg, msg.key, 0) end
      else
        ok = tuneAdjust(cfg, msg.key, (tonumber(msg.dir) or 1) > 0 and 1 or -1)
      end
      if ok then cfgVersion = cfgVersion + 1; sendCfg() end
    elseif t == "hover" then
      local new = hoverAvg and round3(hoverAvg)
      if not armed or landed or manual then
        note("SCHWEBE geht nur im ruhigen Flug (nicht AUS/gelandet/Notlauf)")
      elseif new and (new < 0.75 * cfg.hoverRpm or new > 1.5 * cfg.hoverRpm) then
        note(("SCHWEBE %.1f unplausibel (jetzt %.1f) - sonst 'fc hover <RPM>'"):format(new, cfg.hoverRpm))
      elseif new then
        I.vz = I.vz - (new - cfg.hoverRpm)
        cfg.hoverRpm = new
        saveHover()
        note("hoverRpm = " .. new .. " (gemerkt in " .. HOVER_FILE .. ")")
        sendCfg()
      end
    elseif t == "save" then
      saveConfig(cfg)
      note("Gespeichert in " .. CONFIG_FILE)
      send({ type = "note", text = "Gespeichert in " .. CONFIG_FILE })
    elseif t == "getcfg" then
      sendCfg()
    elseif t == "update" then
      if not upd then
        send({ type = "note", text = "Flugrechner: update.lua fehlt" })
      elseif not patchBusy then
        patchBusy = true
        os.queueEvent("quad_update")
      end
    end
  end

  -- Update im Hintergrund laden (die Regelung laeuft dabei weiter)
  local function updater()
    while true do
      os.pullEvent("quad_update")
      note("Update: lade ...")
      send({ type = "note", text = "Flugrechner laedt Update ..." })
      local ok, dl, err = pcall(upd.download, "fc")
      if ok and dl then
        patchDl = dl
        send({ type = "note", text = ("Flugrechner: Version %d geladen, startet neu"):format(dl.version) })
      else
        local text = "Flugrechner-Update fehlgeschlagen: " .. tostring(ok and err or dl)
        note(text)
        send({ type = "note", text = text })
        patchBusy = false
      end
    end
  end

  -- Alles, was die naechste Version zum Weiterfliegen braucht
  local function patchState()
    local tune = {}
    for _, e in ipairs(TUNE) do tune[e.key] = tuneGet(cfg, e.key) end
    return { armed = armed, hold = hold, I = I, tv = tv, target = target,
      att = { pitch = att.pitch.i, roll = att.roll.i }, gotoMode = gotoMode, manual = manual, landed = landed,
      hoverRef = hoverRef, hoverRpm = cfg.hoverRpm, status = status, tune = tune, cfgVersion = cfgVersion }
  end

  local function input()
    while running do
      local ev = table.pack(os.pullEvent())
      local e = ev[1]
      if e == "key" then
        local key = ev[2]
        if key == keys.enter or key == keys.numPadEnter then
          if not armed then armRequest = true end
        elseif key == keys["end"] then
          if armed then status = "AUS (Ende)"; stopRequest = true end
        elseif key == keys.backspace then
          status = "NOT-AUS (Taste)"
          stopRequest = true
        else
          held[key] = true
        end
      elseif e == "key_up" then
        held[ev[2]] = nil
      elseif e == "modem_message" then
        handleMessage(ev[5])
      end
    end
  end

  local ok, err = pcall(parallel.waitForAny, control, input, updater)
  if ok and patchDl then
    -- Live-Update: letzte Rotor-Befehle noch absetzen, Zustand sichern, neue Dateien schreiben.
    -- KEIN stopAll: Speed Controller und Getriebe behalten ihre Einstellung, bis die neue Version regelt.
    if #pending > 0 then
      local tasks = {}
      for _, e in ipairs(pending) do
        if type(e) == "function" then tasks[#tasks + 1] = e
        else local name, rpm = e[1], e[2]; tasks[#tasks + 1] = function() peripheral.call(name, "setTargetSpeed", rpm) end end
      end
      pcall(parallel.waitForAll, table.unpack(tasks))
    end
    writeFile(PATCH_FILE, textutils.serialize(patchState()))
    upd.install(patchDl)
    return "patch"
  end
  if not ok and patchT and os.clock() - patchT < 30 and err ~= "Terminated" and fs.exists("fc.lua.bak") then
    -- Neue Version stuerzt kurz nach dem Update ab: Zustand sichern, zur vorigen zurueck
    printError(err)
    writeFile(PATCH_FILE, textutils.serialize(patchState()))
    return "rollback"
  end
  armed = false
  writeState(false)
  stopAll()
  term.clear()
  term.setCursorPos(1, 1)
  if not ok then printError(err) else print("Flugrechner beendet, Rotoren aus.") end
  pcall(send, { type = "tel", armed = false, status = ok and "beendet" or ("Fehler: " .. tostring(err)), t = os.clock() })
end

---------------------------------------------------------------- Start

local args = { ... }
if args[1] == "setup" and (args[2] == nil or args[2] == "heck") then
  setup(args[2])
elseif args[1] == "autostart" then
  autostart(args[2] == "aus")
elseif args[1] == "hover" and tonumber(args[2]) then
  writeFile(HOVER_FILE, tostring(tonumber(args[2])))
  print("Schwebe-RPM " .. tonumber(args[2]) .. " gespeichert. Gilt beim naechsten Start von fc.")
elseif args[1] == nil or args[1] == "patch" then
  local patchStart = args[1] == "patch"
  local ok, r = pcall(run, patchStart)
  if not ok then
    if not patchStart or r == "Terminated" then error(r, 0) end
    printError(r)   -- neue Version startet gar nicht erst
    r = "rollback"
  end
  if r == "patch" then
    return shell.run("fc", "patch")   -- neue Version laden und starten
  elseif r == "rollback" then
    local upd = loadUpdater()
    if upd and upd.rollback() then
      print("Neue Version laeuft nicht - zurueck zur vorigen.")
      return shell.run("fc", "patch")
    end
    printError("Keine vorige Version gespeichert.")
  end
else
  print("Aufruf: fc | fc setup | fc setup heck | fc autostart | fc autostart aus | fc hover <RPM>")
end
