-- BagDump: type /bagdump to list every item in your bags (and bank, if it is
-- open) plus your quest log, in a window you can copy from (Ctrl+A, Ctrl+C).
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
    if ExpandQuestHeader then pcall(ExpandQuestHeader, 0) end -- open collapsed zones so nothing is skipped
    local n = GetNumQuestLogEntries() or 0
    for i = 1, n do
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
SlashCmdList["BAGDUMP"] = function()
  local ok, text = pcall(buildText)
  if not ok then
    print("|cffff5555BagDump error:|r " .. tostring(text) .. "  (copy this line to Claude)")
    return
  end
  show(text)
end
