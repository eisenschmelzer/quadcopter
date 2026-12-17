-- geraete.lua - alle angeschlossenen Geraete mit Typ, Befehlen und aktuellen Werten in eine Datei
-- Aufruf: geraete            alle Geraete -> geraete.txt
--         geraete <typ>      nur Geraete dieses Typs, z. B.  geraete navigation_table
-- Danach: edit geraete.txt zum Blaettern, up geraete.txt zum Hochladen fuer Claude.
--
-- Abgefragt werden nur Befehle ohne Argumente, die mit get, has oder is anfangen (nur lesen).

local OUT_FILE = "geraete.txt"
local only = ...

local function show(v)
  if type(v) == "table" then
    local ok, s = pcall(textutils.serialize, v, { compact = true })
    return ok and s or tostring(v)
  end
  return tostring(v)
end

local out = {}
local function add(s) out[#out + 1] = s end
add(("Geraete am %s (Rechner %d)"):format(os.date("%Y-%m-%d %H:%M"), os.getComputerID()))

local names = peripheral.getNames()
table.sort(names)
-- Die Befehlsliste je Typ nur einmal (z. B. 8 Monitor-Bloecke), die Werte fuer jedes Geraet
local seenType = {}
local count, typesCount = 0, {}
for _, n in ipairs(names) do
  local t = peripheral.getType(n)
  if not only or t == only then
    count = count + 1
    typesCount[t] = (typesCount[t] or 0) + 1
    local methods = peripheral.getMethods(n) or {}
    table.sort(methods)
    add("")
    add(("== %s  [%s]"):format(n, t))
    if seenType[t] then
      add("   (Befehle wie " .. seenType[t] .. ")")
    else
      seenType[t] = n
      add("   Befehle: " .. table.concat(methods, " "))
    end
    do
      for _, m in ipairs(methods) do
        if m:match("^get") or m:match("^has") or m:match("^is") then
          local ok, a, b, c = pcall(peripheral.call, n, m)
          if ok then
            local vals = { show(a) }
            if b ~= nil then vals[2] = show(b) end
            if c ~= nil then vals[3] = show(c) end
            add(("   %s() = %s"):format(m, table.concat(vals, ", ")))
          else
            add(("   %s() -> %s"):format(m, tostring(a):sub(1, 80)))
          end
        end
      end
    end
  end
end

local f = fs.open(OUT_FILE, "w")
f.write(table.concat(out, "\n") .. "\n")
f.close()

local types = {}
for t, k in pairs(typesCount) do types[#types + 1] = ("%s x%d"):format(t, k) end
table.sort(types)
print(("%d Geraete: %s"):format(count, table.concat(types, ", ")))
print(("-> %d Zeilen in %s.  Blaettern: edit %s   Hochladen: up %s"):format(#out, OUT_FILE, OUT_FILE, OUT_FILE))
