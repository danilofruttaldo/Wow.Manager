"""Patch locale di Naowh Forever: linguette professioni al loro posto.

Naowh aggancia alla propria finestra solo ProfessionsOverviewTab; le linguette
delle singole professioni (ProfessionsFrame.rightProfessionTabs) dovrebbero
seguirla, perche' Blizzard le incatena a lei, ma in gioco restano sul bordo
della finestra Blizzard, sotto quella di Naowh. La patch le rincatena a ogni
aggancio, le rimette in fila se qualcuno le sposta e le restituisce com'erano
allo sgancio. Alla prima correzione scrive in chat a cosa erano agganciate.

Uso: python naowh-tabs-patch.py "<_forever_>/Interface/AddOns" [--dry]
Idempotente: se la patch c'e' gia' non tocca niente.
"""
import os
import sys

MARK = "-- WM patch: tab chain"

OLD_DOCK_END = """    local outline = on and not tabsLeft
    if head.SetIgnoreParentAlpha then head:SetIgnoreParentAlpha(on) end"""

NEW_DOCK_END = """    ChainTabs(on, head, tabs)
    local outline = on and not tabsLeft
    if head.SetIgnoreParentAlpha then head:SetIgnoreParentAlpha(on) end"""

OLD_DOCK_START = "local function DockTabs(on)\n"

NEW_FUNCS = MARK + """
local tabPoints, tabHooked, tabWarned = {}, {}, false
local function ChainTabs(on, head, tabs)
    placing = true
    for i, tab in ipairs(tabs) do
        local prev = i == 1 and head or tabs[i - 1]
        if on then
            local _, rel = tab:GetPoint(1)
            if not tabPoints[tab] then tabPoints[tab] = Points(tab) end
            if rel ~= prev and not tabWarned then
                tabWarned = true
                local name = rel and (rel.GetDebugName and rel:GetDebugName() or rel:GetName()) or "nil"
                print("|cff66ccffWM patch Naowh:|r linguetta " .. i .. " agganciata a " .. tostring(name) .. ", rimessa in fila")
            end
            tab:ClearAllPoints()
            tab:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -2)
        elseif tabPoints[tab] then
            tab:ClearAllPoints()
            for _, pt in ipairs(tabPoints[tab]) do tab:SetPoint(unpack(pt)) end
            tabPoints[tab] = nil
        end
    end
    placing = false
end

local function OnTabPlaced(tab)
    if placing or not savedTabPoints then return end
    local head = ProfessionsFrame.ProfessionsOverviewTab
    local tabs = ProfessionsFrame.rightProfessionTabs or EMPTY
    for i, t in ipairs(tabs) do
        if t == tab then
            local _, rel = tab:GetPoint(1)
            if rel ~= (i == 1 and head or tabs[i - 1]) or tab:GetNumPoints() ~= 1 then ChainTabs(true, head, tabs) end
            return
        end
    end
end

"""

OLD_HOOK = """    if head then hooksecurefunc(head, "SetPoint", OnHeadTabPlaced) end
"""
NEW_HOOK = """    if head then hooksecurefunc(head, "SetPoint", OnHeadTabPlaced) end
    for _, tab in ipairs(ProfessionsFrame.rightProfessionTabs or EMPTY) do
        if not tabHooked[tab] then
            tabHooked[tab] = true
            hooksecurefunc(tab, "SetPoint", OnTabPlaced)
        end
    end
"""


def main():
    addons = sys.argv[1]
    dry = "--dry" in sys.argv
    path = os.path.join(addons, "NaowhForever_Professions", "UI", "Takeover.lua")
    raw = open(path, "rb").read()
    crlf = b"\r\n" in raw
    text = raw.decode("utf-8").replace("\r\n", "\n")
    if MARK in text:
        print("gia' applicata")
        return
    for old in (OLD_DOCK_END, OLD_DOCK_START, OLD_HOOK):
        if text.count(old) != 1:
            sys.exit("ancora non trovata (Naowh e' cambiato, rivedi la patch): " + old.splitlines()[0])
    text = text.replace(OLD_DOCK_END, NEW_DOCK_END)
    text = text.replace(OLD_DOCK_START, NEW_FUNCS + OLD_DOCK_START)
    text = text.replace(OLD_HOOK, NEW_HOOK)
    try:
        import lupa
        lua = lupa.LuaRuntime()
        ok = lua.eval("function(s) local f, e = load(s); return f ~= nil, e end")(text)
        if not ok[0]:
            sys.exit("sintassi Lua non valida: " + str(ok[1]))
        print("sintassi Lua ok")
    except ImportError:
        print("lupa assente: sintassi non controllata")
    if dry:
        print("prova a vuoto: niente scritto")
        return
    out = text.replace("\n", "\r\n") if crlf else text
    open(path, "wb").write(out.encode("utf-8"))
    print("scritto", path)


if __name__ == "__main__":
    main()
