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
expect("plain quest item, no Questie: could be a delivery", g.tip(101), "Check yourself")
expect("item starting a finished quest", g.tip(102), "Not needed")
expect("item that is not in your bags", g.tip(104), "Check yourself")
expect("banked item while the bank is closed", g.tip(103), "Check yourself")
g.fire("BANKFRAME_OPENED")
expect("banked item names its quest once the bank opens", g.tip(103), "Quest9")
lua.execute("bags[0][4] = { id = 104 }")
g.fire("BAG_UPDATE")
expect("item in your bags, no Questie", g.tip(104), "you may be delivering it")
expect("/bagdump check agrees with the tooltip", g.check().split("CHECK YOURSELF")[1], "Torn Letter")
lua.execute("done[7] = true")
g.fire("QUEST_TURNED_IN")
expect("verdict refreshes when the quest is done", g.tip(100), "Not needed")

# With Questie: quest 20 (in the log) hands you item 101 to deliver and also needs item 105
lua = LuaRuntime(unpack_returned_tuples=True)
lua.execute(STUB)
lua.execute(r'''
names[105], names[106], names[107] = "Spare Key", "Finished Bone", "New Item"
bags[0] = { { id = 101 }, { id = 102, quest = 8 }, { id = 105 }, { id = 106 }, { id = 107 } }
log = { 20 }
C_QuestLog.GetNumQuestLogEntries = function() return #log end
C_QuestLog.GetInfo = function(i) return { title = "Quest" .. log[i], questID = log[i] } end
QUESTS = {
  [20] = { name = "Bone Delivery", sourceItemId = 101, requiredSourceItems = { 105 } },
  [21] = { name = "Other Quest" }, [8] = { name = "Old Quest" },
}
ITEMS = { [101] = { name = "Old Bone" }, [102] = { name = "Read Letter" }, [104] = { name = "Linked Letter" },
  [105] = { name = "Spare Key" }, [106] = { name = "Finished Bone", relatedQuests = { 8 } } }
Questie = { started = true }
local db = {
  QueryItemSingle = function(id, key) return ITEMS[id] and ITEMS[id][key] end,
  QueryQuestSingle = function(id, key)
    if broken and key == "sourceItemId" then error("no such field") end
    return QUESTS[id] and QUESTS[id][key]
  end,
}
QuestieLoader = { ImportModule = function() return db end }
''')
lua.execute(src)
g = lua.globals()
expect("delivery item for a quest in your log", g.tip(101), "Keep|r - for Bone Delivery")
expect("item a quest in your log needs without listing it", g.tip(105), "Keep|r - for Bone Delivery")
expect("item whose only quest is done", g.tip(106), "Not needed")
expect("item Questie doesn't know", g.tip(107), "Check yourself")
expect("linked item not in your bags", g.tip(104), "Check yourself")
lua.execute("bags[0][6] = { id = 104 }")
g.fire("BAG_UPDATE")
expect("verdict refreshes when the item reaches your bags", g.tip(104), "Not needed")
expect("/bagdump check keeps the delivery item", g.check().split("= KEEP")[1], "Old Bone")
lua.execute("log = { 21 }")
g.fire("QUEST_LOG_UPDATE")
expect("delivery quest gone from your log", g.tip(101), "Not needed")
lua.execute("log = { 21, 99 }")
g.fire("QUEST_LOG_UPDATE")
expect("a quest in your log Questie doesn't know", g.tip(101), "Check yourself")
expect("same, for an item whose own quest is done", g.tip(106), "Check yourself")
lua.execute("log = { 20 }; broken = true")
g.fire("QUEST_LOG_UPDATE")
expect("Questie can't answer the delivery question", g.tip(101), "Check yourself")

# Collapsed quest zones: read, then closed again just as they were, for /bagdump, /bagdump check and the tooltip.
# The game answers a fold with QUEST_LOG_UPDATE, straight away or a moment later; that must not set off another read.
ZONES = r"""
ZONES = {
  { name = "Ashenvale", quests = { { 30, "Old Bone" } } },
  { name = "Barrens", shut = true, quests = { { 31, "Spare Key" }, { 32, "Nothing" } } },
  { name = "Darkshore", quests = {} },
  { name = "Durotar", shut = true, quests = { { 33, "Finished Bone" } } },
}
names[105], names[106], names[107] = "Spare Key", "Finished Bone", "New Item"
bags[0] = { { id = 101 }, { id = 105 }, { id = 106 }, { id = 107 } }
folds, pending = 0, 0
function UnitName() return "Me" end
function UnitLevel() return 10 end
function UnitClass() return "Mage" end
local function rows()
  local t = {}
  for _, z in ipairs(ZONES) do
    t[#t + 1] = z
    if not z.shut then for _, q in ipairs(z.quests) do t[#t + 1] = q end end
  end
  return t
end
function GetNumQuestLogEntries()
  local n = 0
  for _, z in ipairs(ZONES) do n = n + #z.quests end
  return #rows(), n
end
function GetQuestLogTitle(i)
  local r = rows()[i]
  if not r then return end
  if r.quests then return r.name, 0, nil, true, r.shut and true or false, nil, nil, 0 end
  return "Quest" .. r[1], 10, nil, false, false, nil, nil, r[1]
end
function GetNumQuestLeaderBoards() return 1 end
function GetQuestLogLeaderBoard(_, i) if broken then error("bad read") end return rows()[i][2] .. ": 0/1", "item", false end
local function fold(i, shut)
  folds = folds + 1
  if i == 0 then
    if shut then wiped = true end
    for _, z in ipairs(ZONES) do z.shut = shut end
  else rows()[i].shut = shut end
  if LATE then pending = pending + 1 else fire("QUEST_LOG_UPDATE") end
end
function ExpandQuestHeader(i) fold(i, false) end
function CollapseQuestHeader(i) fold(i, true) end
function settle() while pending > 0 do pending = 0; fire("QUEST_LOG_UPDATE") end end
function state() local t = {} for _, z in ipairs(ZONES) do t[#t + 1] = z.shut and "-" or "+" end return table.concat(t) end
function dump() SlashCmdList["BAGDUMP"](""); return shown end
"""


def zones(extra=""):
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(STUB + ZONES + extra)
    lua.execute(src)
    return lua, lua.globals()


for late in ("false", "true"):
    when = "(update %s)" % ("a moment later" if late == "true" else "straight away")
    lua, g = zones("LATE = " + late)
    expect("/bagdump lists a quest in a collapsed zone " + when, g.dump(), "33 | 10 | Quest33")
    expect("/bagdump leaves the zones as they were " + when, g.state(), "+-+-")
    g.settle()
    expect("/bagdump check sees a collapsed zone's quest " + when, g.check().split("= KEEP")[1], "Finished Bone")
    expect("/bagdump check leaves the zones as they were " + when, g.state(), "+-+-")
    g.settle()
    expect("tooltip sees a collapsed zone's quest " + when, g.tip(105), "Keep")
    expect("tooltip leaves the zones as they were " + when, g.state(), "+-+-")
    lua.execute("folds = 0; for _ = 1, 20 do settle(); tip(105) end")
    expect("holding the mouse on the item doesn't read the log again " + when, "folds: %s." % g.folds, "folds: 0.")
    expect("never closes every zone at once " + when, str(g.wiped), "None")
    # real changes still refresh the verdict
    lua.execute('ZONES[1].quests[2] = { 40, "New Item" }; settle(); before = tip(107); fire("QUEST_LOG_UPDATE")')
    expect("a new quest refreshes the verdict " + when, g.tip(107), "Keep")
    lua.execute('settle(); ZONES[2].quests[1] = { 41, "Nothing" }; fire("QUEST_REMOVED")')
    expect("a quest swapped inside a collapsed zone refreshes it " + when, g.tip(105), "Check yourself")
    lua.execute('settle(); ZONES[2].shut = false; fire("QUEST_LOG_UPDATE")')
    g.tip(105)
    expect("a zone you opened yourself stays open " + when, g.state(), "+++-")

lua, g = zones("for _, z in ipairs(ZONES) do z.shut = nil end")
g.dump(), g.check(), g.tip(105)
expect("nothing collapsed: no folding at all", "folds: %s." % g.folds, "folds: 0.")
lua, g = zones("broken = true; print = function() end")
g.dump()
expect("zones are closed again even if the read fails", g.state(), "+-+-")

# objective text that hasn't loaded yet (" : 0/1") must not leave a wrong "Not needed" behind
for folded in (True, False):
    lua, g = zones("" if folded else "for _, z in ipairs(ZONES) do z.shut = nil end")
    when = "(a zone collapsed)" if folded else "(no zone collapsed)"
    lua.execute('''
      Questie = { started = true }
      QuestieLoader = { ImportModule = function() return {
        QueryItemSingle = function(_, key) return key == "name" and "Known" or nil end,
        QueryQuestSingle = function(_, key) return key == "name" and "Known" or nil end } end }
      realBoard = GetQuestLogLeaderBoard
      GetQuestLogLeaderBoard = function() return " : 0/1", "item", false end
    ''')
    expect("text still loading: not sure yet " + when, g.tip(105), "Check yourself")
    lua.execute('GetQuestLogLeaderBoard = realBoard; settle(); fire("QUEST_LOG_UPDATE")')
    expect("text loaded: the verdict corrects itself " + when, g.tip(105), "Keep")
# an item whose name hasn't reached the game yet can't be matched to your quests: never "delete" it
lua.execute('''
  GetQuestLogLeaderBoard = function() return "", "item", false end
  C_Container.GetContainerItemInfo = function(b, s) local i = bags[b][s]; return i and { itemID = i.id, stackCount = 1, hyperlink = i.id ~= 106 and "|Hitem:" .. i.id .. "|h[]|h" or nil } end
  names = {}
''')
expect("name still loading: not listed under DELETE", g.check().split("CHECK YOURSELF")[0], "(0)")
expect("name still loading: says so", g.check(), "name hasn't loaded")
sys.exit(1 if fails else 0)
