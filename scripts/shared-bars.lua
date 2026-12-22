-- WowManagerBarre: tutte le barre azione uguali fra le due spec (WoW Forever, doppia spec).
--
-- Il gioco tiene un set di barre per ogni gruppo di talenti. Questo addon ne fa uno solo:
-- registra quello che metti sulle barre (slot 1-180) e, quando cambi spec o esci da una
-- schermata di caricamento, rimette tutto com'era. Le differenze fra spec si fanno con le
-- macro ([spec:1] / [spec:2]), che restano uguali in entrambe.
--
-- Installazione: cartella Interface/AddOns/WowManagerBarre con WowManagerBarre.toc e
-- WowManagerBarre.lua (questo file), poi RIAVVIO del client (un addon nuovo il /reload non
-- lo vede). Al primo login il set di riferimento e' quello della spec attiva in quel momento.
--
-- Comandi: /wmbarre salva = prendi le barre attuali come riferimento
--          /wmbarre stato = quanti slot sono registrati
--
-- Riguardi:
--  * mai in combattimento (PlaceAction e' vietato) e mai col cursore pieno: rimanda;
--  * una spell che la spec non conosce non si puo' piazzare: lo slot resta com'e' e lo dice;
--  * il bug di Forever che svuota le barre al login o al cambio spec: se in mezzo secondo si
--    svuotano 12 o piu' slot registrati, non lo registra come una tua modifica ma rimette
--    le barre (e cosi' fa anche a ogni schermata di caricamento).

local SLOT_MAX = 180
local SVUOTATI_BUG = 12

local DB
local quiete = math.huge -- fino a quando (GetTime) ignorare i cambi di slot
local sporchi, flushPrevisto = {}, false
local inAttesa = false

local function Avviso(msg)
  print("|cff33ff99WowManagerBarre|r: " .. msg)
end

local function Leggi(slot)
  if not HasAction(slot) then return nil end
  local t, id, sub = GetActionInfo(slot)
  if t == "macro" then
    return { t = "macro", id = id, n = GetActionText(slot) }
  elseif t == "spell" or t == "item" or t == "summonmount" or t == "equipmentset" then
    return { t = t, id = id }
  end
  return { t = t or "?", id = id, ignoto = true }
end

local function Uguale(a, b)
  if a == nil or b == nil then return a == b end
  if a.t ~= b.t then return false end
  if a.t == "macro" and a.n and b.n then return a.n == b.n end
  return a.id == b.id
end

local PickSpell = (C_Spell and C_Spell.PickupSpell) or PickupSpell
local PickItem = (C_Item and C_Item.PickupItem) or PickupItem

-- Mette sul cursore l'azione v; true se il cursore ora e' pieno.
local function Prendi(v)
  if v.t == "spell" then
    PickSpell(v.id)
  elseif v.t == "item" then
    PickItem(v.id)
  elseif v.t == "macro" then
    local idx = v.n and GetMacroIndexByName(v.n) or 0
    PickupMacro(idx > 0 and idx or v.id)
  elseif v.t == "summonmount" then
    local spell = select(2, C_MountJournal.GetMountInfoByID(v.id))
    if not spell then return false end
    PickSpell(spell)
  elseif v.t == "equipmentset" then
    local sid = C_EquipmentSet.GetEquipmentSetID(v.id)
    if not sid then return false end
    C_EquipmentSet.PickupEquipmentSet(sid)
  else
    return false
  end
  return GetCursorInfo() ~= nil
end

local function Fotografa()
  DB.slot = {}
  for slot = 1, SLOT_MAX do DB.slot[slot] = Leggi(slot) end
  DB.fatto = true
end

local Applica
Applica = function()
  if not DB.fatto then return end
  if InCombatLockdown() then inAttesa = true; return end
  if GetCursorInfo() then C_Timer.After(1, Applica); return end
  inAttesa = false
  quiete = math.huge
  local saltati = 0
  for slot = 1, SLOT_MAX do
    local voluto = DB.slot[slot]
    if not Uguale(voluto, Leggi(slot)) then
      if voluto == nil then
        PickupAction(slot)
        ClearCursor()
      elseif not voluto.ignoto and Prendi(voluto) then
        PlaceAction(slot)
        ClearCursor()
      else
        ClearCursor()
        saltati = saltati + 1
      end
    end
  end
  quiete = GetTime() + 2
  if saltati > 0 then
    Avviso(saltati .. " slot non rimessi (spell non nota in questa spec o tipo non gestito): restano come li ha la spec.")
  end
end

local function Flush()
  flushPrevisto = false
  local persi = 0
  for slot in pairs(sporchi) do
    if DB.slot[slot] and not HasAction(slot) then persi = persi + 1 end
  end
  if persi >= SVUOTATI_BUG then
    wipe(sporchi)
    Avviso(persi .. " slot svuotati insieme: e' il bug delle barre, le rimetto.")
    Applica()
    return
  end
  for slot in pairs(sporchi) do DB.slot[slot] = Leggi(slot) end
  wipe(sporchi)
end

local function DopoCambio(ritardo)
  quiete = math.huge
  wipe(sporchi)
  C_Timer.After(ritardo, function()
    if not DB.fatto then
      Fotografa()
      Avviso("barre di questa spec prese come riferimento per entrambe.")
      quiete = GetTime() + 1
    else
      Applica()
      -- Seconda passata: se il gioco carica le barre della spec in ritardo, non devono
      -- restare (ne' finire registrate come una tua modifica).
      quiete = math.huge
      C_Timer.After(3, Applica)
    end
  end)
end

local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("ACTIONBAR_SLOT_CHANGED")
f:RegisterEvent("PLAYER_REGEN_ENABLED")
for _, ev in ipairs({ "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_SPECIALIZATION_CHANGED" }) do
  if not pcall(f.RegisterEvent, f, ev) then Avviso("evento " .. ev .. " non disponibile.") end
end

f:SetScript("OnEvent", function(_, event, arg1)
  if event == "ADDON_LOADED" then
    if arg1 == "WowManagerBarre" then
      WowManagerBarreDB = WowManagerBarreDB or {}
      DB = WowManagerBarreDB
      DB.slot = DB.slot or {}
    end
  elseif event == "PLAYER_ENTERING_WORLD" then
    DopoCambio(3)
  elseif event == "ACTIVE_TALENT_GROUP_CHANGED" or event == "PLAYER_SPECIALIZATION_CHANGED" then
    if arg1 == nil or arg1 == "player" or type(arg1) == "number" then DopoCambio(1) end
  elseif event == "PLAYER_REGEN_ENABLED" then
    if inAttesa then Applica() end
  elseif event == "ACTIONBAR_SLOT_CHANGED" then
    local slot = arg1
    if not DB or not DB.fatto or GetTime() < quiete then return end
    if type(slot) ~= "number" or slot < 1 or slot > SLOT_MAX then return end
    sporchi[slot] = true
    if not flushPrevisto then
      flushPrevisto = true
      C_Timer.After(0.5, Flush)
    end
  end
end)

SLASH_WOWMANAGERBARRE1 = "/wmbarre"
SlashCmdList.WOWMANAGERBARRE = function(msg)
  msg = (msg or ""):lower()
  if msg == "salva" then
    if InCombatLockdown() then Avviso("non in combattimento."); return end
    Fotografa()
    Avviso("barre attuali prese come riferimento.")
  else
    local n = 0
    for _ in pairs(DB.slot) do n = n + 1 end
    Avviso(n .. " slot registrati. /wmbarre salva = prendi le barre attuali come riferimento.")
  end
end
