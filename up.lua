-- up.lua - Datei (z. B. das Mess-Log) ins Internet hochladen und den Code anzeigen
-- Aufruf: up              laedt quad_log.csv hoch
--         up <datei>
--
-- Gibt es die Datei .gist_token (GitHub-Token nur mit dem Recht "Gists: Read and write"),
-- kommt die Datei zuerst als geheimes GitHub-Gist hoch: alle Teile als Dateien in EINEM Gist.
-- Je Dateiname gibt es ein eigenes festes Gist (ID in .gist_<datei>, fuer das Log .gist_id):
-- jedes weitere 'up' derselben Datei ueberschreibt DASSELBE Gist (GitHub behaelt alte Staende
-- als Revisionen). 'up neu' legt ein neues Gist an.
-- Sonst / bei Fehler der Reihe nach pastes.dev, dpaste.com, paste.rs und pastebin.com, mit der
-- genauen Fehlermeldung. Grosse Dateien werden in Teile zu 400 KB zerlegt.

local args = { ... }
local newGist = args[1] == "neu"
if newGist then table.remove(args, 1) end
local path = args[1] or "quad_log.csv"
if not http then error("HTTP ist auf diesem Server abgeschaltet.", 0) end
if not fs.exists(path) then error(path .. " gibt es nicht.", 0) end

local f = fs.open(path, "r")
local text = f.readAll()
f.close()
print(("%s: %d KB"):format(path, math.ceil(#text / 1024)))

local PART = 400 * 1024   -- sicher unter der Pastebin-Grenze

-- An Zeilenenden zerlegen, damit jeder Teil fuer sich lesbar bleibt
local parts = {}
local pos = 1
while pos <= #text do
  local stop = math.min(pos + PART - 1, #text)
  if stop < #text then
    local nl = text:sub(pos, stop):match(".*()\n")
    if nl then stop = pos + nl - 1 end
  end
  parts[#parts + 1] = text:sub(pos, stop)
  pos = stop + 1
end

local function readBody(h)
  if not h then return "" end
  local body = h.readAll() or ""
  h.close()
  return body
end

local function pastebin(name, body)
  local key = "0ec2eb25b6166c0c27a394ae118ad829"   -- der Schluessel von CC: Tweakeds pastebin-Programm
  local h, err, errH = http.post("https://pastebin.com/api/api_post.php",
    "api_option=paste&api_dev_key=" .. key .. "&api_paste_format=text&api_paste_name="
      .. textutils.urlEncode(name) .. "&api_paste_code=" .. textutils.urlEncode(body))
  if not h then
    local detail = readBody(errH)
    return nil, tostring(err) .. (detail ~= "" and (" - " .. detail) or "")
  end
  local answer = readBody(h)
  local code = answer:match("^https?://pastebin%.com/(%w+)%s*$")
  if code then return "Pastebin-Code " .. code end
  return nil, answer
end

local function failed(err, errH)
  local detail = readBody(errH)
  return nil, tostring(err) .. (detail ~= "" and (" - " .. detail:sub(1, 200)) or "")
end

local function pastesdev(body)
  local h, err, errH = http.post("https://api.pastes.dev/post", body, { ["Content-Type"] = "text/plain" })
  if not h then return failed(err, errH) end
  local answer = readBody(h)
  local key = answer:match('"key"%s*:%s*"([%w_-]+)"')
  if key then return "pastes.dev/" .. key end
  return nil, answer
end

local function dpaste(body)
  local h, err, errH = http.post("https://dpaste.com/api/v2/",
    "expiry_days=7&content=" .. textutils.urlEncode(body))
  if not h then return failed(err, errH) end
  local answer = readBody(h)
  local url = answer:match("(https?://dpaste%.com/%w+)")
  if url then return url end
  return nil, answer
end

local function pasters(body)
  local h, err, errH = http.post("https://paste.rs/", body)
  if not h then
    local detail = readBody(errH)
    return nil, tostring(err) .. (detail ~= "" and (" - " .. detail) or "")
  end
  local status = h.getResponseCode and h.getResponseCode() or 200
  local answer = readBody(h)
  local url = answer:match("^(https?://paste%.rs/%w+)")
  if not url then return nil, answer end
  if status == 206 then return nil, "paste.rs hat den Teil abgeschnitten (zu gross): " .. url end
  return url
end

-- ---------- GitHub-Gist ----------
-- Das Token steht nur in .gist_token und wird nie angezeigt.
local TOKEN_FILE = ".gist_token"
local token
if fs.exists(TOKEN_FILE) then
  local tf = fs.open(TOKEN_FILE, "r")
  token = (tf.readAll() or ""):match("^%s*(%S+)")   -- ohne Leerzeichen und Zeilenende
  tf.close()
  if not token then printError(TOKEN_FILE .. " ist leer - Gist wird uebersprungen.") end
end

-- JSON-Text selbst bauen (gsub ist bei 400 KB viel schneller als zeichenweises Escapen)
local JSON_ESC = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
local function jsonString(s)
  return '"' .. s:gsub('[%c"\\]', function(c)
    return JSON_ESC[c] or ("\\u%04x"):format(c:byte())
  end) .. '"'
end

-- Zeile 1 die ID, danach die Dateinamen im Gist (die alten werden beim Ueberschreiben geloescht).
-- Ein Gist je hochgeladener Datei, damit z. B. geraete.txt nicht das Flug-Log ersetzt.
local ID_FILE = fs.getName(path) == "quad_log.csv" and ".gist_id" or (".gist_" .. fs.getName(path))
local fixedId, oldNames = nil, {}
if token and not newGist and fs.exists(ID_FILE) then
  local f = fs.open(ID_FILE, "r")
  fixedId = (f.readLine() or ""):match("^%s*(%x+)%s*$")
  for line in f.readLine do if line ~= "" then oldNames[#oldNames + 1] = line end end
  f.close()
end

local gistId, gistOff
local baseName = fs.getName(path)
local function gistFileName(i)
  if #parts == 1 then return baseName end
  local stem, ext = baseName:match("^(.-)(%.[^.]*)$")
  if not stem or stem == "" then stem, ext = baseName, "" end
  return ("%s_teil%d%s"):format(stem, i, ext)
end

-- Teil 1 legt ein geheimes Gist an, jeder weitere Teil kommt als neue Datei dazu (PATCH).
local function gist(name, body, i)
  if gistOff then return nil, "uebersprungen (siehe Fehler bei Teil 1)" end
  local files = "{" .. jsonString(gistFileName(i)) .. ':{"content":' .. jsonString(body) .. "}}"
  local req = {
    headers = {
      ["Authorization"] = "Bearer " .. token,
      ["Accept"] = "application/vnd.github+json",
      ["X-GitHub-Api-Version"] = "2022-11-28",
      ["Content-Type"] = "application/json",
      ["User-Agent"] = "cc-log-upload",
    },
  }
  local desc = '"description":' .. jsonString(("%s vom %s (%d Teil(e))"):format(baseName, os.date("%Y-%m-%d %H:%M"), #parts))
  if gistId then
    req.url = "https://api.github.com/gists/" .. gistId
    req.method = "PATCH"
    req.body = '{"files":' .. files .. "}"
  elseif fixedId then
    -- festes Gist ueberschreiben: Teil 1 rein, alte Dateien mit anderem Namen raus
    local keep, del = {}, {}
    for k = 1, #parts do keep[gistFileName(k)] = true end
    for _, n in ipairs(oldNames) do
      if not keep[n] then del[#del + 1] = "," .. jsonString(n) .. ":null" end
    end
    req.url = "https://api.github.com/gists/" .. fixedId
    req.method = "PATCH"
    req.body = "{" .. desc .. ',"files":' .. files:sub(1, -2) .. table.concat(del) .. "}}"
  else
    req.url = "https://api.github.com/gists"
    req.body = "{" .. desc .. ',"public":false,"files":' .. files .. "}"
  end
  local h, err, errH = http.post(req)
  if not h and not gistId and fixedId and tostring(err):find("Not Found") then
    -- festes Gist gibt es nicht mehr (geloescht): neues anlegen
    printError("  Gist " .. fixedId .. " gibt es nicht mehr, lege ein neues an")
    readBody(errH)
    fixedId, oldNames = nil, {}
    return gist(name, body, i)
  end
  if not h then
    if not gistId then gistOff = true end   -- Anlegen klappt nicht (z. B. Token falsch): nicht jeden Teil neu versuchen
    return failed(err, errH)
  end
  local answer = readBody(h)
  local id = answer:match('"url"%s*:%s*"https://api%.github%.com/gists/(%x+)"')
  if not id then return nil, "unerwartete Antwort: " .. answer:sub(1, 200) end
  gistId = id
  return "Gist " .. id
end

local SERVICES = {
  { "pastes.dev", function(name, body) return pastesdev(body) end },
  { "dpaste.com", function(name, body) return dpaste(body) end },
  { "paste.rs", function(name, body) return pasters(body) end },
  { "pastebin", pastebin },
}
if token then table.insert(SERVICES, 1, { "GitHub-Gist", gist }) end

local results = {}
for i, body in ipairs(parts) do
  local name = #parts > 1 and ("%s Teil %d/%d"):format(path, i, #parts) or path
  local ok, err
  for _, sv in ipairs(SERVICES) do
    write(name .. ": " .. sv[1] .. " ... ")
    ok, err = sv[2](name, body, i)
    if ok then print("ok") break end
    print("fehlgeschlagen")
    printError("  " .. tostring(err))
  end
  if not ok then error("Hochladen fehlgeschlagen. Die Meldungen oben bitte an Claude schicken.", 0) end
  results[#results + 1] = ok
end

print()
if gistId then
  -- ID und Dateinamen merken: das naechste 'up' ueberschreibt dieses Gist
  local names = {}
  for i, r in ipairs(results) do
    if r == "Gist " .. gistId then names[#names + 1] = gistFileName(i) end
  end
  local f = fs.open(ID_FILE, "w")
  f.write(gistId .. "\n" .. table.concat(names, "\n") .. "\n")
  f.close()
  -- Alle Teile, die im Gist gelandet sind, stehen unter einer einzigen ID
  local n = 0
  for _, r in ipairs(results) do if r == "Gist " .. gistId then n = n + 1 end end
  print(("Gist-ID: %s  (%d von %d Teil(en))"):format(gistId, n, #results))
  print("https://gist.github.com/" .. gistId)
end
for i, r in ipairs(results) do
  if not (gistId and r == "Gist " .. gistId) then
    print((#results > 1 and ("Teil %d: "):format(i) or "") .. r)
  end
end
