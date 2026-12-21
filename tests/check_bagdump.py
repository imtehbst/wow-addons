# BagDump verdict check: loads the addon with a stand-in game API and reads the tooltip line and /bagdump check.
# Run: pip install lupa; python tests/check_bagdump.py .
import os, sys
try:
    from lupa.lua51 import LuaRuntime
except ImportError:
    from lupa import LuaRuntime

root = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else ".")
src = open(os.path.join(root, "BagDump", "BagDump.lua"), encoding="utf-8").read()

STUB = r'''
handlers, shown, line = {}, nil, nil
bags = { [0] = { { id = 100, quest = 7 }, { id = 101 }, { id = 102, quest = 8 } }, [-1] = { { id = 103, quest = 9 } } }
names = { [100] = "Torn Letter", [101] = "Old Bone", [102] = "Read Letter", [103] = "Banked Letter", [104] = "Linked Letter" }
done = { [8] = true }
NUM_BAG_SLOTS, NUM_BANKBAGSLOTS, BANK_CONTAINER, UISpecialFrames = 4, 7, -1, {}
tinsert = table.insert
local function widget()
  local w = { events = {} }
  setmetatable(w, { __index = function(_, k) return function(self, a, b)
    if k == "RegisterEvent" then self.events[a] = true
    elseif k == "SetScript" and a == "OnEvent" then handlers[#handlers + 1] = { self, b }
    elseif k == "SetText" then shown = a
    elseif k:find("^Create") then return widget() end
  end end })
  return w
end
CreateFrame = widget
function fire(event) for _, h in ipairs(handlers) do if h[1].events[event] then h[2](h[1], event) end end end
C_Container = {
  GetContainerNumSlots = function(b) return bags[b] and #bags[b] or 0 end,
  GetContainerItemInfo = function(b, s) local i = bags[b][s]; return i and { itemID = i.id, stackCount = 1 } end,
  GetContainerItemQuestInfo = function(b, s) return { isQuestItem = true, questID = bags[b][s].quest } end,
}
GetItemInfo = function(id) return names[id], nil, 1, 1, 1, "Quest", "Quest", 1, "", 1, 0, 12 end
C_QuestLog = {
  IsQuestFlaggedCompleted = function(q) return done[q] or false end,
  GetTitleForQuestID = function(q) return "Quest" .. q end,
  GetNumQuestLogEntries = function() return 0 end, GetInfo = function() end,
}
SlashCmdList, Enum = {}, { TooltipDataType = { Item = 0 } }
GameTooltip = { AddLine = function(_, t) line = t end, Show = function() end }
TooltipDataProcessor = { AddTooltipPostCall = function(_, f) post = f end }
function tip(id) line = nil; post(GameTooltip, { id = id }); return line end
function check() SlashCmdList["BAGDUMP"]("check"); return shown end
'''
lua = LuaRuntime(unpack_returned_tuples=True)
lua.execute(STUB)
lua.execute(src)
g = lua.globals()
fails = 0


def expect(what, got, want):
    global fails
    ok = want in (got or "")
    fails += not ok
    print("ok  " if ok else "FAIL", what, "" if ok else "- got: %r" % got)


expect("item starting an undone quest", g.tip(100), "Check yourself")
expect("plain quest item nobody needs", g.tip(101), "Not needed")
expect("item starting a finished quest", g.tip(102), "Not needed")
expect("item that is not in your bags", g.tip(104), "Check yourself")
expect("banked item while the bank is closed", g.tip(103), "Check yourself")
g.fire("BANKFRAME_OPENED")
expect("banked item names its quest once the bank opens", g.tip(103), "Quest9")
lua.execute("bags[0][4] = { id = 104 }")
g.fire("BAG_UPDATE")
expect("verdict refreshes when the item reaches your bags", g.tip(104), "Not needed")
expect("/bagdump check agrees with the tooltip", g.check().split("CHECK YOURSELF")[1], "Torn Letter")
lua.execute("done[7] = true")
g.fire("QUEST_TURNED_IN")
expect("verdict refreshes when the quest is done", g.tip(100), "Not needed")
sys.exit(1 if fails else 0)
