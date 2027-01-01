-- BagDump: type /bagdump to list every item in your bags (and bank, if it is
-- open) plus your quest log, in a window you can copy from (Ctrl+A, Ctrl+C).
-- /bagdump check sorts your quest items into Delete / Keep / Check yourself,
-- using Questie's database when Questie is installed. Quest items also get a
-- one-line verdict in their tooltip.
-- Read-only: it never moves, sells or deletes anything.

local C = C_Container
local GetItemInfoFn = (C_Item and C_Item.GetItemInfo) or GetItemInfo

local function numSlots(bag)
  local f = (C and C.GetContainerNumSlots) or GetContainerNumSlots
  return (f and f(bag)) or 0
end

-- returns itemID, count, link  (handles both the old and the new container API)
local function slotItem(bag, slot)
  if C and C.GetContainerItemInfo then
    local info = C.GetContainerItemInfo(bag, slot)
    if not info then return nil end
    return info.itemID, info.stackCount or 1, info.hyperlink
  elseif GetContainerItemInfo then
    local _, count, _, _, _, _, link, _, _, itemID = GetContainerItemInfo(bag, slot)
    if not link and not itemID then return nil end
    if not itemID and link then itemID = tonumber(link:match("item:(%d+)")) end
    return itemID, count or 1, link
  end
end

-- returns isQuestItem, startsQuestID
local function slotQuestInfo(bag, slot)
  if C and C.GetContainerItemQuestInfo then
    local q = C.GetContainerItemQuestInfo(bag, slot)
    if type(q) == "table" then return q.isQuestItem, q.questID end
    return nil
  elseif GetContainerItemQuestInfo then
    local isQuestItem, questID = GetContainerItemQuestInfo(bag, slot)
    return isQuestItem, questID
  end
end

-- true while the bank window is open
local bankOpen = false
local watcher = CreateFrame("Frame")
watcher:RegisterEvent("BANKFRAME_OPENED")
watcher:RegisterEvent("BANKFRAME_CLOSED")
watcher:SetScript("OnEvent", function(_, event) bankOpen = (event == "BANKFRAME_OPENED") end)

local QUALITY = { [0] = "Poor", "Common", "Uncommon", "Rare", "Epic", "Legendary", "Artifact", "Heirloom" }

-- Some game versions answer for one container under two numbers (the keyring
-- showing up again as "the bank"), so a container whose contents exactly
-- repeat one already listed is skipped.
local seenContents = {}

local function dumpBag(lines, bag, label)
  local n = numSlots(bag)
  local out, sig = {}, {}
  for slot = 1, n do
    local ok, itemID, count, link = pcall(slotItem, bag, slot)
    if ok and itemID then
      local name, _, quality, _, _, itemType, itemSubType, _, _, _, sellPrice, classID = GetItemInfoFn(itemID)
      if not name and link then name = link:match("%[(.-)%]") end
      local flags = {}
      local okQ, isQuestItem, startsQuest = pcall(slotQuestInfo, bag, slot)
      if classID == 12 or (okQ and isQuestItem) then flags[#flags + 1] = "QUEST-ITEM" end
      if okQ and startsQuest and startsQuest ~= 0 then flags[#flags + 1] = "STARTS-QUEST:" .. tostring(startsQuest) end
      if sellPrice == 0 then flags[#flags + 1] = "no-vendor-price" end
      out[#out + 1] = string.format("%d | x%d | %s | %s / %s | %s | %s",
        itemID, count or 1, name or "(name not loaded - run /bagdump again)",
        itemType or "?", itemSubType or "?", QUALITY[quality or -1] or "?", table.concat(flags, " "))
      sig[#sig + 1] = slot .. ":" .. itemID .. "x" .. (count or 1)
    end
  end
  if #out == 0 then return false end
  local key = table.concat(sig, ",")
  if seenContents[key] then return false end -- same container under another number
  seenContents[key] = true
  lines[#lines + 1] = string.format("-- %s (container %d, %d slots) --", label, bag, n)
  for _, l in ipairs(out) do lines[#lines + 1] = l end
  return true
end

-- The game leaves quests in collapsed zones out of the list. Runs read() with every zone open,
-- then closes the ones that were closed (one at a time, bottom up, so the rows above don't move).
-- Opening and closing zones makes the game say the quest log changed: see logChanged below.
local reading = false
local logLook -- how the log looked when we had closed the zones again; nil if nothing was collapsed

local function isCollapsedZone(i)
  local title, _, _, isHeader, isCollapsed = GetQuestLogTitle(i)
  if title and isHeader and isCollapsed and isCollapsed ~= 0 then return title end
end

local function lookOfLog()
  local n, quests = GetNumQuestLogEntries()
  local t = { tostring(n), tostring(quests) } -- the second number also counts quests in collapsed zones
  for i = 1, n or 0 do
    local title, _, _, _, _, isComplete, _, questID = GetQuestLogTitle(i)
    t[#t + 1] = tostring(title) .. ":" .. tostring(questID) .. ":" .. tostring(isComplete) .. (isCollapsedZone(i) and "-" or "")
  end
  return table.concat(t, "|")
end

local function withZonesOpen(read)
  local closed = {}
  for i = 1, (GetNumQuestLogEntries() or 0) do
    local title = isCollapsedZone(i)
    if title then closed[title] = true end
  end
  if not next(closed) or not ExpandQuestHeader then
    logLook = nil
    return read()
  end
  reading = true
  pcall(ExpandQuestHeader, 0) -- 0 = all of them
  local ok, err = pcall(read)
  if CollapseQuestHeader then
    for i = (GetNumQuestLogEntries() or 0), 1, -1 do -- never 0: that would close every zone
      local title, _, _, isHeader = GetQuestLogTitle(i)
      if title and isHeader and closed[title] and not isCollapsedZone(i) then pcall(CollapseQuestHeader, i) end
    end
  end
  reading = false
  logLook = lookOfLog()
  if not ok then error(err, 0) end
end

local function dumpQuests(lines)
  lines[#lines + 1] = ""
  lines[#lines + 1] = "===== QUEST LOG ====="
  lines[#lines + 1] = "questID | level | title | status | objectives"
  local function objectivesOf(index, questID)
    local parts = {}
    if questID and C_QuestLog and C_QuestLog.GetQuestObjectives then
      local ok, objs = pcall(C_QuestLog.GetQuestObjectives, questID)
      if ok and type(objs) == "table" then
        for _, o in ipairs(objs) do if o.text then parts[#parts + 1] = o.text .. (o.finished and " (done)" or "") end end
      end
    end
    if #parts == 0 and GetNumQuestLeaderBoards and GetQuestLogLeaderBoard then
      for j = 1, (GetNumQuestLeaderBoards(index) or 0) do
        local text, _, finished = GetQuestLogLeaderBoard(j, index)
        if text then parts[#parts + 1] = text .. (finished and " (done)" or "") end
      end
    end
    return table.concat(parts, "; ")
  end

  if GetQuestLogTitle and GetNumQuestLogEntries then
    withZonesOpen(function()
      for i = 1, (GetNumQuestLogEntries() or 0) do
        local title, level, _, isHeader, _, isComplete, _, questID = GetQuestLogTitle(i)
        if title then
          if isHeader then
            lines[#lines + 1] = "-- " .. title .. " --"
          else
            local status = (isComplete == 1 or isComplete == true) and "COMPLETE (turn in)" or (isComplete == -1 and "FAILED" or "in progress")
            lines[#lines + 1] = string.format("%s | %s | %s | %s | %s", tostring(questID or "?"), tostring(level or "?"), title, status, objectivesOf(i, questID))
          end
        end
      end
    end)
  elseif C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
    local n = C_QuestLog.GetNumQuestLogEntries() or 0
    for i = 1, n do
      local info = C_QuestLog.GetInfo(i)
      if info and info.title then
        if info.isHeader then
          lines[#lines + 1] = "-- " .. info.title .. " --"
        elseif not info.isHidden then
          local done = C_QuestLog.IsComplete and C_QuestLog.IsComplete(info.questID)
          lines[#lines + 1] = string.format("%s | %s | %s | %s | %s", tostring(info.questID or "?"), tostring(info.level or "?"), info.title,
            done and "COMPLETE (turn in)" or "in progress", objectivesOf(i, info.questID))
        end
      end
    end
  else
    lines[#lines + 1] = "(could not read the quest log on this game version)"
  end
end

local function buildText()
  local lines = {}
  lines[#lines + 1] = string.format("BagDump | %s-%s | level %s %s | client %s",
    UnitName("player") or "?", GetRealmName and GetRealmName() or "?", tostring(UnitLevel("player") or "?"),
    (UnitClass("player")) or "?", (GetBuildInfo and (GetBuildInfo())) or "?")
  lines[#lines + 1] = ""
  lines[#lines + 1] = "===== BAGS ====="
  lines[#lines + 1] = "itemID | count | name | type / subtype | quality | flags"
  seenContents = {}
  local last = NUM_BAG_SLOTS or 4
  local BI = Enum and Enum.BagIndex or {}
  for bag = 0, last do dumpBag(lines, bag, bag == 0 and "Backpack" or ("Bag " .. bag)) end
  local keyring = KEYRING_CONTAINER or BI.Keyring
  if keyring then dumpBag(lines, keyring, "Keyring") end
  local extraTo = last + (NUM_BANKBAGSLOTS or 7) + 1
  if bankOpen then
    -- the bank can only be read while its window is open
    local bank = BANK_CONTAINER or BI.Bank or -1
    local any = false
    if bank ~= keyring then any = dumpBag(lines, bank, "Bank") or any end
    for bag = last + 1, extraTo do any = dumpBag(lines, bag, "Bank bag " .. (bag - last)) or any end
    if BI.Reagentbank then any = dumpBag(lines, BI.Reagentbank, "Reagent bank") or any end
    if not any then lines[#lines + 1] = "(the bank is open but nothing in it could be read - tell Claude)" end
  else
    -- anything readable here without the bank open is an extra bag you carry (or a bank bag the game remembers)
    for bag = last + 1, extraTo do dumpBag(lines, bag, "Extra bag " .. (bag - last) .. " (readable with the bank closed)") end
    lines[#lines + 1] = "(bank not included - open your bank and run /bagdump again to add it)"
  end
  dumpQuests(lines)
  return table.concat(lines, "\n")
end

-------------------------------------------------------------------------------
-- Quest item check (/bagdump check and the tooltip line)
-------------------------------------------------------------------------------

-- Questie's database, if Questie is installed and has finished loading.
-- Questie's internals aren't a published API, so every call is wrapped and any
-- failure just means "Questie couldn't tell us".
-- Checked against Questie for Forever (Nov 2026): QuestieDB.QueryItemSingle and
-- QueryQuestSingle are plain functions (id, field) bound to LibQuestieDB, and the
-- item fields are "relatedQuests" and "startQuest". We wait for Questie.started,
-- because before that the database hasn't had Questie's corrections applied and
-- the first read can compile a whole data file in one go.
local function questieDB()
  local q = _G.Questie
  if type(q) ~= "table" or q.started ~= true then return nil end
  local loader = _G.QuestieLoader
  if type(loader) ~= "table" or type(loader.ImportModule) ~= "function" then return nil end
  local ok, db = pcall(loader.ImportModule, loader, "QuestieDB")
  if ok and type(db) == "table" and type(db.QueryItemSingle) == "function" then return db end
  return nil
end

local function dbQuery(db, fn, id, key)
  if not db or type(db[fn]) ~= "function" then return nil end
  local ok, v = pcall(db[fn], id, key)
  if ok then return v end
  return nil
end

local function addIDs(out, v)
  if type(v) == "number" then out[v] = true
  elseif type(v) == "table" then for _, q in pairs(v) do if type(q) == "number" then out[q] = true end end end
end

-- quests Questie links to this item: ones that need it, and ones it starts
local function questieQuestsFor(db, itemID)
  local ids = {}
  addIDs(ids, dbQuery(db, "QueryItemSingle", itemID, "relatedQuests"))
  addIDs(ids, dbQuery(db, "QueryItemSingle", itemID, "startQuest"))
  return ids
end

-- Is this item one a quest in your log gave you to deliver, or needs without listing it as an
-- objective? The log's text never names those. Quest fields "sourceItemId" (one ID) and
-- "requiredSourceItems" (a list) checked in Questie's source, Dec 2026.
-- Returns the quest ID / false (no) / nil (can't tell: a quest Questie doesn't know, or a failed read)
local function logSourceQuest(db, inLog, itemID)
  local sure = true
  for q in pairs(inLog) do
    if type(dbQuery(db, "QueryQuestSingle", q, "name")) ~= "string" then sure = false end
    for _, key in ipairs({ "sourceItemId", "requiredSourceItems" }) do
      local ok, v = pcall(db.QueryQuestSingle, q, key)
      local ids = {}
      if ok then addIDs(ids, v) else sure = false end
      if ids[itemID] then return q end
    end
  end
  if sure then return false end
  return nil
end

local completedCache
local function isQuestDone(questID)
  if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
    local ok, v = pcall(C_QuestLog.IsQuestFlaggedCompleted, questID)
    if ok and v ~= nil then return v and true or false end
  end
  if IsQuestFlaggedCompleted then
    local ok, v = pcall(IsQuestFlaggedCompleted, questID)
    if ok and v ~= nil then return v and true or false end
  end
  if not completedCache and GetQuestsCompleted then
    local ok, t = pcall(GetQuestsCompleted)
    completedCache = (ok and type(t) == "table") and t or {}
  end
  return (completedCache and completedCache[questID]) and true or false
end

local function questName(db, questID)
  local n = dbQuery(db, "QueryQuestSingle", questID, "name")
  if type(n) ~= "string" and C_QuestLog and C_QuestLog.GetTitleForQuestID then
    local ok, t = pcall(C_QuestLog.GetTitleForQuestID, questID)
    if ok then n = t end
  end
  return (type(n) == "string" and n ~= "") and n or ("quest " .. questID)
end

-- what your quest log currently asks for: quest IDs, objective text (lower case), and
-- true if some of that text hasn't reached the game yet (it reads " : 0/1" with no name)
local function readQuestLog()
  local inLog, objectives, partial = {}, {}, nil
  local function add(text)
    if text:find("^%s*:") then partial = true end
    objectives[#objectives + 1] = text:lower()
  end
  local function addObjectives(index, questID)
    if questID and C_QuestLog and C_QuestLog.GetQuestObjectives then
      local ok, objs = pcall(C_QuestLog.GetQuestObjectives, questID)
      if ok and type(objs) == "table" then
        for _, o in ipairs(objs) do if o.text then add(o.text) end end
      end
    end
    if GetNumQuestLeaderBoards and GetQuestLogLeaderBoard and index then
      for j = 1, (GetNumQuestLeaderBoards(index) or 0) do
        local text = GetQuestLogLeaderBoard(j, index)
        if text then add(text) end
      end
    end
  end
  if GetQuestLogTitle and GetNumQuestLogEntries then
    withZonesOpen(function()
      for i = 1, (GetNumQuestLogEntries() or 0) do
        local title, _, _, isHeader, _, _, _, questID = GetQuestLogTitle(i)
        if title and not isHeader then
          if questID then inLog[questID] = true end
          addObjectives(i, questID)
        end
      end
    end)
  elseif C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
    for i = 1, (C_QuestLog.GetNumQuestLogEntries() or 0) do
      local info = C_QuestLog.GetInfo(i)
      if info and not info.isHeader and info.questID then
        inLog[info.questID] = true
        addObjectives(nil, info.questID)
      end
    end
  end
  if partial then logLook = nil end -- the next quest log update must read it again
  return inLog, objectives, partial
end

local function logNeedsName(objectives, name)
  if not name then return false end
  local n = name:lower()
  for _, o in ipairs(objectives) do
    if o:find(n, 1, true) then return true end
  end
  return false
end

-- verdict for one quest item: "DELETE", "KEEP" or "CHECK", plus a reason (and true if DELETE is because its quests are done)
local function decide(db, log, itemID, name, startsQuest)
  local inLog, objectives = log[1], log[2]
  if logNeedsName(objectives, name) then return "KEEP", "a quest in your log needs it" end

  local related = db and questieQuestsFor(db, itemID) or {}
  if startsQuest and startsQuest ~= 0 then related[startsQuest] = true end

  local any, open, done = false, {}, {}
  for q in pairs(related) do
    any = true
    if inLog[q] then return "KEEP", "for " .. questName(db, q) .. ", which is in your log" end
    if isQuestDone(q) then done[#done + 1] = questName(db, q) else open[#open + 1] = questName(db, q) end
  end

  if db then
    local source = logSourceQuest(db, inLog, itemID)
    if source then return "KEEP", "for " .. questName(db, source) .. ", which is in your log" end
    if source == nil and #open == 0 then return "CHECK", "Questie couldn't check every quest in your log, so one may still need it" end
  end

  if not any then
    if not db then
      return "CHECK", "no objective in your log names it, but you may be delivering it (install or enable Questie for a surer answer)"
    end
    if type(dbQuery(db, "QueryItemSingle", itemID, "name")) ~= "string" then
      return "CHECK", "nothing in your log needs it, but Questie doesn't know this item"
    end
    return "DELETE", "nothing in your log needs it, and Questie doesn't link it to any quest"
  end
  if #open == 0 then return "DELETE", "already done: " .. table.concat(done, ", "), true end
  return "CHECK", "for " .. table.concat(open, ", ") .. ", which you haven't done or picked up (could be repeatable)"
end

-- never say an item isn't needed while part of the quest log is still loading
local function verdictFor(db, log, itemID, name, startsQuest)
  local v, why, questsDone = decide(db, log, itemID, name, startsQuest)
  if v == "DELETE" and not (name and name ~= "") then return "CHECK", "its name hasn't loaded yet, try again in a moment" end
  if v == "DELETE" and log[3] then return "CHECK", "your quest log is still loading, try again in a moment" end
  return v, why, questsDone
end

local function isQuestItemID(itemID)
  local _, _, _, _, _, _, _, _, _, _, _, classID = GetItemInfoFn(itemID)
  return classID == 12
end

-- every container worth looking in: bags, keyring, and the bank while it is open
local function containersToCheck()
  local bags = {}
  for bag = 0, (NUM_BAG_SLOTS or 4) do bags[#bags + 1] = bag end
  local keyring = KEYRING_CONTAINER or (Enum and Enum.BagIndex and Enum.BagIndex.Keyring)
  if keyring then bags[#bags + 1] = keyring end
  local last = NUM_BAG_SLOTS or 4
  for bag = last + 1, last + (NUM_BANKBAGSLOTS or 7) + 1 do bags[#bags + 1] = bag end
  if bankOpen then bags[#bags + 1] = BANK_CONTAINER or -1 end
  return bags
end

local function buildCheck()
  local db = questieDB()
  completedCache = nil
  local log = { readQuestLog() }
  local groups = { DELETE = {}, CHECK = {}, KEEP = {} }
  local seen = {}
  for _, bag in ipairs(containersToCheck()) do
    for slot = 1, numSlots(bag) do
      local ok, itemID, _, link = pcall(slotItem, bag, slot)
      if ok and itemID and not seen[itemID] then
        local okQ, isQuestItem, startsQuest = pcall(slotQuestInfo, bag, slot)
        if (okQ and isQuestItem) or (okQ and startsQuest and startsQuest ~= 0) or isQuestItemID(itemID) then
          seen[itemID] = true
          local name = GetItemInfoFn(itemID) or (link and link:match("%[(.+)%]"))
          local v, why = verdictFor(db, log, itemID, name, okQ and startsQuest or nil)
          local g = groups[v]
          g[#g + 1] = string.format("%s (%d) - %s", name or "(name not loaded)", itemID, why)
        end
      end
    end
  end
  local lines = {}
  lines[#lines + 1] = "BagDump check - quest items in your bags" .. (bankOpen and " and bank" or "")
  lines[#lines + 1] = db and "Using Questie's database." or "Questie not found (or still loading): checking against your quest log only."
  lines[#lines + 1] = "Nothing is deleted for you. Read before you bin anything."
  local function section(title, list)
    lines[#lines + 1] = ""
    lines[#lines + 1] = string.format("===== %s (%d) =====", title, #list)
    table.sort(list)
    for _, l in ipairs(list) do lines[#lines + 1] = l end
    if #list == 0 then lines[#lines + 1] = "(none)" end
  end
  section("DELETE - not needed", groups.DELETE)
  section("CHECK YOURSELF", groups.CHECK)
  section("KEEP", groups.KEEP)
  return table.concat(lines, "\n")
end

-- A tooltip only knows the item, but which quest an item starts is only answered per bag slot.
-- Returns true if one of your containers holds the item, plus the quest it starts (nil if none).
local function findInBags(wantedID)
  local found = false
  for _, bag in ipairs(containersToCheck()) do
    for slot = 1, numSlots(bag) do
      local ok, itemID = pcall(slotItem, bag, slot)
      if ok and itemID == wantedID then
        local okQ, _, startsQuest = pcall(slotQuestInfo, bag, slot)
        if okQ then
          found = true
          if startsQuest and startsQuest ~= 0 then return true, startsQuest end
        end
      end
    end
  end
  return found, nil
end

-- one-line verdict in a quest item's tooltip (cached; refreshed when your quest log, bags or bank change)
local tipCache = {}
local logChanged = CreateFrame("Frame")
logChanged:RegisterEvent("QUEST_LOG_UPDATE")
logChanged:RegisterEvent("QUEST_TURNED_IN")
pcall(logChanged.RegisterEvent, logChanged, "QUEST_ACCEPTED")
pcall(logChanged.RegisterEvent, logChanged, "QUEST_REMOVED")
logChanged:RegisterEvent("BAG_UPDATE")
logChanged:RegisterEvent("BANKFRAME_OPENED")
logChanged:SetScript("OnEvent", function(_, event)
  -- Our own opening and closing of zones lands here too, maybe a moment later. Clearing the cache
  -- for it would read the log again, fold again, and so on for as long as a tooltip is up.
  if event == "QUEST_LOG_UPDATE" and (reading or (logLook and logLook == lookOfLog())) then return end
  tipCache = {}
end)

local COLOR = { DELETE = "|cffff6060", CHECK = "|cffffd040", KEEP = "|cff60ff60" }
local LABEL = { DELETE = "Not needed", CHECK = "Check yourself", KEEP = "Keep" }

local function addTooltipLine(tip, itemID)
  if not itemID or not isQuestItemID(itemID) then return end
  local entry = tipCache[itemID]
  if not entry then
    local ok, v, why = pcall(function()
      local inBags, startsQuest = findInBags(itemID)
      local verdict, reason, linked = verdictFor(questieDB(), { readQuestLog() }, itemID, (GetItemInfoFn(itemID)), startsQuest)
      -- not in your bags (loot window, chat link): the game can't say here whether it starts a quest
      if verdict == "DELETE" and not linked and not inBags then
        return "CHECK", "nothing in your log needs it, but it may start a quest"
      end
      return verdict, reason
    end)
    if not ok then return end
    entry = { v, why }
    tipCache[itemID] = entry
  end
  tip:AddLine(COLOR[entry[1]] .. "BagDump: " .. LABEL[entry[1]] .. "|r - " .. entry[2], 1, 1, 1, true)
  tip:Show()
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tip, data)
    if tip == GameTooltip and data and data.id then addTooltipLine(tip, data.id) end
  end)
elseif GameTooltip and GameTooltip.HookScript then
  pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipSetItem", function(tip)
    local _, link = tip:GetItem()
    local id = link and tonumber(link:match("item:(%d+)"))
    if id then addTooltipLine(tip, id) end
  end)
end

local function debugText()
  local db = questieDB()
  local lines = { "BagDump debug" }
  lines[#lines + 1] = "QuestieLoader found: " .. tostring(type(_G.QuestieLoader) == "table")
  lines[#lines + 1] = "Questie finished loading: " .. tostring(type(_G.Questie) == "table" and _G.Questie.started == true)
  lines[#lines + 1] = "QuestieDB usable: " .. tostring(db ~= nil)
  if db then
    local hs = 6948 -- Hearthstone, to see whether item lookups answer at all
    lines[#lines + 1] = "QueryItemSingle(6948, name): " .. tostring(dbQuery(db, "QueryItemSingle", hs, "name"))
    lines[#lines + 1] = "QueryItemSingle relatedQuests works: " .. tostring(dbQuery(db, "QueryItemSingle", 17696, "relatedQuests") ~= nil)
  end
  lines[#lines + 1] = "IsQuestFlaggedCompleted available: " .. tostring((C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted or IsQuestFlaggedCompleted) ~= nil)
  return table.concat(lines, "\n")
end

local frame, editBox
local function show(text)
  if not frame then
    frame = CreateFrame("Frame", "BagDumpFrame", UIParent)
    frame:SetSize(700, 480)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    local bg = frame:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0, 0, 0, 0.92)
    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, -10)
    title:SetText("BagDump - click in the text, press Ctrl+A then Ctrl+C, and paste it to Claude")
    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", 2, 2)
    local scroll = CreateFrame("ScrollFrame", "BagDumpScroll", frame, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 12, -34)
    scroll:SetPoint("BOTTOMRIGHT", -32, 12)
    editBox = CreateFrame("EditBox", "BagDumpEditBox", scroll)
    editBox:SetMultiLine(true)
    editBox:SetAutoFocus(false)
    editBox:SetFontObject(ChatFontNormal)
    editBox:SetWidth(640)
    editBox:SetMaxLetters(0)
    editBox:SetScript("OnEscapePressed", function() frame:Hide() end)
    scroll:SetScrollChild(editBox)
    if UISpecialFrames then tinsert(UISpecialFrames, "BagDumpFrame") end -- Esc closes it
  end
  editBox:SetText(text)
  frame:Show()
  editBox:SetFocus()
  editBox:HighlightText()
end

SLASH_BAGDUMP1 = "/bagdump"
SlashCmdList["BAGDUMP"] = function(msg)
  msg = (msg or ""):lower():match("^%s*(%S*)")
  local builder = (msg == "check" and buildCheck) or (msg == "debug" and debugText) or buildText
  local ok, text = pcall(builder)
  if not ok then
    print("|cffff5555BagDump error:|r " .. tostring(text) .. "  (copy this line to Claude)")
    return
  end
  show(text)
end
