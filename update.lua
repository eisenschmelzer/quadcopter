-- update.lua - neue Programmversionen aus dem GitHub-Repo holen
--
-- Aufruf auf dem CC-Rechner:
--   update            neue Version fuer diesen Rechner laden und installieren
--                     (danach fc bzw. pilot neu starten; im Flug geht es live ueber den Pilot)
--   update fc         / update pilot   Rolle von Hand waehlen (sonst: wer fc.lua / pilot.lua hat)
--   update pruefen    nur anzeigen, welche Version im Repo liegt
--   update zurueck    vorige Version wiederherstellen (.bak)
--
-- Im Flug: Symbol oben rechts auf dem Hauptmonitor antippen -> UPDATE. Flug- und Pilotrechner
-- laden ihre Dateien, sichern ihren Zustand und starten neu, die Rotoren laufen dabei weiter.
--
-- Erstinstallation (auf beiden Rechnern):
--   wget https://raw.githubusercontent.com/eisenschmelzer/quadcopter/main/update.lua update.lua
--   update
--
-- Im Repo liegt version.txt (Lua-Tabelle): { version = 7, note = "Was ist neu",
--   files = { fc = { "fc.lua", "update.lua" }, pilot = { "pilot.lua", "up.lua", "update.lua" } } }
-- Fuer fc.lua / pilot.lua als Bibliothek: loadfile("update.lua")("lib")

local REPO = "eisenschmelzer/quadcopter"   -- GitHub-Repo: Besitzer/Name
local BRANCH = "main"
local VERSION_FILE = ".version"
local LIST_FILE = ".update_files"   -- welche Dateien das letzte Update geschrieben hat (fuer zurueck)
local RAW = "https://raw.githubusercontent.com/"
local UA = "cc-quad-update"

local M = { repo = REPO }

local function readFile(name)
  local f = fs.open(name, "rb")
  if not f then return nil end
  local text = f.readAll()
  f.close()
  return text
end

local function writeFile(name, text)
  local f = fs.open(name, "wb")
  f.write(text)
  f.close()
end

local function get(url, accept)
  local h, err, errH = http.get({ url = url, binary = true,
    headers = { ["User-Agent"] = UA, ["Accept"] = accept } })
  if not h then
    local detail = ""
    if errH then detail = errH.readAll() or ""; errH.close() end
    return nil, tostring(err) .. (detail ~= "" and (" - " .. detail:sub(1, 150)) or "")
  end
  local body = h.readAll() or ""
  h.close()
  return body
end

local function parseInfo(text)
  local t = textutils.unserialize(text or "")
  if type(t) ~= "table" or type(t.version) ~= "number" or type(t.files) ~= "table" then
    return nil, "version.txt im Repo ist fehlerhaft"
  end
  return t
end

local function configured()
  if REPO:find("^OWNER/") then return nil, "REPO in update.lua ist nicht eingetragen" end
  if not http then return nil, "HTTP ist auf diesem Server abgeschaltet" end
  return true
end

-- Installierte Version auf diesem Rechner (0 = unbekannt)
function M.localVersion() return tonumber(readFile(VERSION_FILE) or "") or 0 end

-- Commit-ID des neuesten Stands (GitHub-API, nicht zwischengespeichert; 60 Abfragen/h je Server)
local function latestRef()
  local sha, err = get("https://api.github.com/repos/" .. REPO .. "/commits/" .. BRANCH, "application/vnd.github.sha")
  sha = sha and sha:match("^%s*(%x+)%s*$")
  if sha then return sha end
  return nil, "Commit-ID nicht abrufbar (" .. tostring(err) .. ")"
end

-- Nachsehen, was im Repo liegt. Normal: ueber den Zwischenspeicher von GitHub (kann bis 5 min
-- alt sein, kostet aber nichts). fresh = true: ueber die Commit-ID, sofort aktuell.
function M.check(fresh)
  local ok, err = configured()
  if not ok then return nil, err end
  local ref = BRANCH
  if fresh then ref = latestRef() or BRANCH end
  local body, gerr = get(RAW .. REPO .. "/" .. ref .. "/version.txt")
  if not body then return nil, gerr end
  return parseInfo(body)
end

-- Alle Dateien einer Rolle ("fc" / "pilot") laden und pruefen, noch nichts schreiben.
-- Alles kommt von genau einem Commit, damit nie alte und neue Dateien gemischt werden.
function M.download(role)
  local ok, err = configured()
  if not ok then return nil, err end
  local ref, warn = BRANCH, nil
  local sha, serr = latestRef()
  if sha then ref = sha else warn = serr .. ", nehme " .. BRANCH end
  local vt, verr = get(RAW .. REPO .. "/" .. ref .. "/version.txt")
  if not vt then return nil, "version.txt: " .. verr end
  local info, ierr = parseInfo(vt)
  if not info then return nil, ierr end
  local list = info.files[role]
  if type(list) ~= "table" or #list == 0 then return nil, "version.txt nennt keine Dateien fuer " .. tostring(role) end
  local files = {}
  for _, name in ipairs(list) do
    -- nur einfache Dateinamen im Hauptordner (kein ../startup.lua o. ae.)
    if type(name) ~= "string" or not name:match("^[%w_%-]+%.lua$") then
      return nil, "ungueltiger Dateiname in version.txt: " .. tostring(name)
    end
    local body, ferr = get(RAW .. REPO .. "/" .. ref .. "/" .. name)
    if not body then return nil, name .. ": " .. ferr end
    if #body < 10 then return nil, name .. " ist leer" end
    local fn, cerr = load(body, "=" .. name)
    if not fn then return nil, name .. " laesst sich nicht uebersetzen: " .. tostring(cerr) end
    files[#files + 1] = { name = name, body = body }
  end
  return { version = info.version, note = info.note, ref = ref, files = files, warn = warn }
end

-- Geladene Dateien schreiben. Die alten kommen nach <name>.bak (auch .version).
function M.install(dl)
  local names = {}
  for _, f in ipairs(dl.files) do names[#names + 1] = f.name end
  names[#names + 1] = VERSION_FILE
  for _, n in ipairs(names) do
    if fs.exists(n .. ".bak") then fs.delete(n .. ".bak") end
    if fs.exists(n) then fs.copy(n, n .. ".bak") end
  end
  for _, f in ipairs(dl.files) do writeFile(f.name, f.body) end
  writeFile(VERSION_FILE, tostring(dl.version))
  writeFile(LIST_FILE, table.concat(names, "\n"))
end

-- Vorige Version zurueck. Die .bak-Dateien werden dabei verbraucht: kein endloses Hin und Her.
function M.rollback()
  local list = readFile(LIST_FILE)
  if not list then return false end
  local any = false
  for n in list:gmatch("[^\n]+") do
    if fs.exists(n .. ".bak") then
      if fs.exists(n) then fs.delete(n) end
      fs.move(n .. ".bak", n)
      any = true
    end
  end
  fs.delete(LIST_FILE)
  return any
end

---------------------------------------------------------------- Aufruf von der Shell

local args = { ... }
if args[1] == "lib" then return M end

local function role()
  if args[1] == "fc" or args[1] == "pilot" then return args[1] end
  local fc, pilot = fs.exists("fc.lua"), fs.exists("pilot.lua")
  if fc and not pilot then return "fc" end
  if pilot and not fc then return "pilot" end
  error("Welcher Rechner ist das? 'update fc' oder 'update pilot'", 0)
end

if args[1] == "pruefen" then
  local info, err = M.check(true)
  if not info then error("Pruefen fehlgeschlagen: " .. tostring(err), 0) end
  print(("Repo: Version %d, hier: Version %d"):format(info.version, M.localVersion()))
  if info.note then print(info.note) end
elseif args[1] == "zurueck" then
  if M.rollback() then
    print("Vorige Version wiederhergestellt (jetzt Version " .. M.localVersion() .. "). fc / pilot neu starten.")
  else
    print("Keine vorige Version gespeichert.")
  end
elseif args[1] == nil or args[1] == "fc" or args[1] == "pilot" then
  local r = role()
  print("Lade Version fuer den " .. (r == "fc" and "Flugrechner" or "Pilotrechner") .. " ...")
  local dl, err = M.download(r)
  if not dl then error("Update fehlgeschlagen: " .. tostring(err), 0) end
  if dl.warn then printError(dl.warn) end
  M.install(dl)
  print(("Version %d installiert (vorher %s)."):format(dl.version, tostring(tonumber(readFile(VERSION_FILE .. ".bak") or "") or "keine")))
  if dl.note then print(dl.note) end
  print((r == "fc" and "fc" or "pilot") .. " neu starten, damit die neue Version laeuft.")
else
  print("Aufruf: update | update fc | update pilot | update pruefen | update zurueck")
end
