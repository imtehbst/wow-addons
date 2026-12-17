-- Nags options page: Esc > Options > AddOns > Nags, or /nags.
-- One row per module (only the ones for your class), each with on/off,
-- Raid / Dungeon / Open world, and In combat / Out of combat where the module
-- can alert in combat. Reminders with a click-to-cast button get one "In combat"
-- box instead: the game locks those buttons in combat, so a plain copy shows.

local _, NS = ...

local ZONES = { { "raid", "Raid" }, { "dungeon", "Dungeon" }, { "world", "Open world" } }

local function check(parent, x, y, label, get, set)
  local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  cb:SetSize(24, 24)
  cb:SetPoint("TOPLEFT", x, y)
  if cb.Text then cb.Text:SetText("") end
  local t = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  t:SetPoint("LEFT", cb, "RIGHT", 1, 0)
  t:SetText(label)
  cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
  cb.Refresh = function() cb:SetChecked(get() and true or false) end
  return cb
end

local function waitingOn(info)
  local top = info.parent or info
  for _, name in ipairs(NS.waiting) do
    if name == top.old then return name end
  end
end

function NS.BuildOptions()
  if NS.panel then return end
  local panel = CreateFrame("Frame")
  panel.name = "Nags"
  NS.panel = panel

  local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 16, -16)
  title:SetText("Nags")
  local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
  sub:SetPoint("RIGHT", panel, "RIGHT", -16, 0)
  sub:SetJustifyH("LEFT")
  sub:SetText("Reminders and proc alerts in one addon. Only the parts for your class are listed. "
    .. "Use the buttons to see every alert, move them (Unlock, then shift-drag the buttons or drag the arcs) "
    .. "or put them back. The old slash commands (/thorns, /procping, /rfnag...) still work.")

  -- Test all / Unlock all / Reset positions
  local unlockBtn
  local x = 0
  for _, b in ipairs({
    { "Test all", function() NS.TestAll() end },
    { "Unlock all", function()
      NS.SetUnlocked(not NS.unlocked)
      unlockBtn:SetText(NS.unlocked and "Lock all" or "Unlock all")
    end },
    { "Reset positions", function() NS.ResetAll() end },
  }) do
    local w = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    w:SetSize(130, 22)
    w:SetPoint("TOPLEFT", sub, "BOTTOMLEFT", x, -10)
    w:SetText(b[1])
    w:SetScript("OnClick", b[2])
    if b[1] == "Unlock all" then unlockBtn = w end
    x = x + 136
  end
  NS.unlockButton = unlockBtn

  local scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", sub, "BOTTOMLEFT", 0, -42)
  scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -30, 12)
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(600, 10)
  scroll:SetScrollChild(content)

  -- one entry per toggle: modules and their sub-toggles (Clearcasting)
  local rows = {}
  for _, info in ipairs(NS.modules) do
    if info.active then
      rows[#rows + 1] = info
      for _, s in ipairs(info.subs or {}) do rows[#rows + 1] = s end
    end
  end

  local boxes = {}
  local y = 0
  for _, info in ipairs(rows) do
    local ctx = info.ctx
    local s = ctx.settings
    local changed = function() ctx.Changed() end

    local name = content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    name:SetPoint("TOPLEFT", 0, y)
    name:SetText(info.title)

    local w = waitingOn(info)
    if w then
      local warn = content:CreateFontString(nil, "ARTWORK", "GameFontRedSmall")
      warn:SetPoint("LEFT", name, "RIGHT", 8, 0)
      warn:SetText("(waiting: old " .. w .. " is still loaded, /reload to switch over)")
    end

    local desc = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    desc:SetPoint("TOPLEFT", 0, y - 16)
    desc:SetWidth(580)
    desc:SetJustifyH("LEFT")
    desc:SetText(info.desc or "")
    local descH = math.max(12, desc:GetStringHeight() or 12)

    local by = y - 20 - descH
    boxes[#boxes + 1] = check(content, 0, by, "On",
      function() return s.enabled ~= false end,
      function(v) s.enabled = v; changed() end)
    for i, z in ipairs(ZONES) do
      local key = z[1]
      boxes[#boxes + 1] = check(content, 55 + (i - 1) * 75, by, z[2],
        function() return s.where[key] end,
        function(v) s.where[key] = v or nil; changed() end)
    end
    if info.combat then
      boxes[#boxes + 1] = check(content, 290, by, "In combat",
        function() return s.inCombat ~= false end,
        function(v) s.inCombat = v; changed() end)
      boxes[#boxes + 1] = check(content, 380, by, "Out of combat",
        function() return s.outCombat ~= false end,
        function(v) s.outCombat = v; changed() end)
    elseif info.standIn then
      -- click-to-cast reminder: in combat it shows as a plain (not clickable) copy
      boxes[#boxes + 1] = check(content, 290, by, "In combat (not clickable)",
        function() return s.combatShow == true end,
        function(v) s.combatShow = v or nil; changed() end)
    else
      local note = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
      note:SetPoint("TOPLEFT", 295, by - 6)
      note:SetText(info.note or "out of combat only (click-to-cast button)")
    end
    if ctx.soundKey then
      local key = ctx.soundKey
      boxes[#boxes + 1] = check(content, 490, by, "Sound",
        function() return ctx.db[key] ~= false end,
        function(v) ctx.db[key] = v; changed() end)
    end
    y = by - 34
  end
  if #rows == 0 then
    local none = content:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    none:SetPoint("TOPLEFT", 0, 0)
    none:SetText("Nothing in Nags applies to this class.")
    y = -20
  end
  content:SetHeight(-y + 10)

  panel:SetScript("OnShow", function()
    for _, b in ipairs(boxes) do b.Refresh() end
    unlockBtn:SetText(NS.unlocked and "Lock all" or "Unlock all")
  end)


  if Settings and Settings.RegisterCanvasLayoutCategory then
    local cat = Settings.RegisterCanvasLayoutCategory(panel, "Nags")
    Settings.RegisterAddOnCategory(cat)
    NS.category = cat
  elseif InterfaceOptions_AddCategory then
    InterfaceOptions_AddCategory(panel)
  end
end

local function openOptions()
  if NS.category and Settings and Settings.OpenToCategory then
    local ok = pcall(Settings.OpenToCategory, NS.category:GetID())
    if ok then return end
  end
  if InterfaceOptionsFrame_OpenToCategory and NS.panel then
    InterfaceOptionsFrame_OpenToCategory(NS.panel)
    return
  end
  NS.say("open Esc > Options > AddOns > Nags.")
end

SLASH_NAGS1 = "/nags"
SlashCmdList["NAGS"] = function(msg)
  local cmd = (msg or ""):lower():match("^%s*(%S*)")
  if cmd == "test" then
    NS.TestAll()
    NS.say("showing every alert for a few seconds.")
  elseif cmd == "unlock" or cmd == "lock" then
    NS.SetUnlocked(cmd == "unlock")
    if NS.unlockButton then NS.unlockButton:SetText(NS.unlocked and "Lock all" or "Unlock all") end
    NS.say(NS.unlocked and "unlocked: shift-drag the buttons, drag the arcs (mouse wheel sizes them). /nags lock when done."
      or "locked.")
  elseif cmd == "reset" then
    NS.ResetAll()
    NS.say("everything moved back to its starting spot.")
  elseif cmd == "log" then
    if NS.logStatus then NS.logStatus() else NS.say("Auto combat log isn't running.") end
  elseif cmd == "status" then
    NS.say("zone: " .. NS.zoneKind() .. ", in combat: " .. tostring(NS.inCombat()) .. ".")
    for _, info in ipairs(NS.modules) do
      if info.active then
        local list = { info }
        for _, s in ipairs(info.subs or {}) do list[#list + 1] = s end
        for _, m in ipairs(list) do
          local w = waitingOn(m)
          print("   " .. m.title .. ": " .. (w and ("waiting on old " .. w)
            or (m.ctx.IsEnabled() and (m.ctx.Allowed() and "on, active here" or "on, not active here") or "off")))
        end
      end
    end
  else
    openOptions()
  end
end
