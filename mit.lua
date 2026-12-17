-- mit.lua - Ausgabe eines Befehls mitschreiben
-- Aufruf: mit <befehl> [argumente]     z. B.  mit geraete    oder  mit lua
--
-- Der Befehl laeuft ganz normal, alles was auf dem Bildschirm erscheint, landet zusaetzlich
-- in ausgabe.txt - auch was schon nach oben weggescrollt ist. Danach:
--   edit ausgabe.txt   zum Blaettern (Pfeiltasten, Bild hoch/runter), Strg -> Exit
--   up ausgabe.txt     hochladen, damit Claude es lesen kann

local OUT_FILE = "ausgabe.txt"
local args = { ... }
if #args == 0 then
  print("Aufruf: mit <befehl> [argumente]")
  print("Schreibt alles, was der Befehl anzeigt, nach " .. OUT_FILE .. ".")
  return
end

-- Virtueller Bildschirm ohne Hoehenbegrenzung: Zeile = offset + y
local parent = term.current()
local lines, offset = {}, 0

local function put(text)
  local x, y = parent.getCursorPos()
  local w = parent.getSize()
  if y < 1 or x > w then return end
  local i = offset + y
  local line = lines[i] or ""
  if #line < x - 1 then line = line .. (" "):rep(x - 1 - #line) end
  text = text:sub(1, math.max(0, w - x + 1))
  lines[i] = line:sub(1, x - 1) .. text .. line:sub(x + #text)
end

local rec = setmetatable({}, { __index = parent })
function rec.write(text)
  text = tostring(text)
  put(text)
  parent.write(text)
end
function rec.blit(text, fg, bg)
  put(text)
  parent.blit(text, fg, bg)
end
function rec.scroll(n)
  offset = offset + n
  parent.scroll(n)
end
function rec.clear()
  -- Was bisher zu sehen war, bleibt in der Mitschrift; die neue Seite beginnt darunter
  local _, h = parent.getSize()
  offset = math.max(offset + h, #lines)
  parent.clear()
end
function rec.clearLine()
  local _, y = parent.getCursorPos()
  lines[offset + y] = ""
  parent.clearLine()
end

local old = term.redirect(rec)
local ok, err = pcall(shell.run, table.unpack(args))
term.redirect(old)

-- Datei schreiben (Leerzeichen am Zeilenende weg, Luecken als Leerzeilen)
local last = 0
for i in pairs(lines) do if i > last then last = i end end
local out = {}
for i = 1, last do out[i] = (lines[i] or ""):gsub("%s+$", "") end
while #out > 0 and out[#out] == "" do out[#out] = nil end
local f = fs.open(OUT_FILE, "w")
f.write("> " .. table.concat(args, " ") .. "\n" .. table.concat(out, "\n") .. "\n")
f.close()

if not ok then printError(err) end
print(("-> %d Zeilen in %s.  Blaettern: edit %s   Hochladen: up %s"):format(#out, OUT_FILE, OUT_FILE, OUT_FILE))
