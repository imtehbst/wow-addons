local _, NS = ...

NS.Register("palaura", {
  title = "Paladin aura warning",
  desc = "You, or a paladin in your group, have no aura on (Devotion, Retribution...): a red box, click it to whisper them. /auranag",
  combat = true,
}, function(ctx)
  -- Every paladin near you should have one of their auras on. Checked once a second.
  --
  -- Auras reach the whole group, so a buff on a paladin only counts as theirs when the
  -- game says they cast it. If the only aura on them is another paladin's (two running
  -- the same one show as a single buff), or buffs are hidden, it stays quiet rather
  -- than guess. Paladins have Devotion Aura from level 1, so there's no level check;
  -- on your own paladin it waits until you know an aura.

  local plain, db = NS.plain, ctx.db

  NS.PALADIN_AURAS = { -- every rank, first rank first
    { 465, 10290, 643, 10291, 1032, 10292, 10293 }, -- Devotion
    { 7294, 10298, 10299, 10300, 10301 },           -- Retribution
    { 19746 },                                      -- Concentration
    { 19876, 19895, 19896 },                        -- Shadow Resistance
    { 19888, 19897, 19898 },                        -- Frost Resistance
    { 19891, 19899, 19900 },                        -- Fire Resistance
    { 20218 },                                      -- Sanctity
  }
  local AURA_IDS, AURA_NAMES = {}, {}
  for _, ids in ipairs(NS.PALADIN_AURAS) do
    for _, id in ipairs(ids) do
      AURA_IDS[id] = true
      local n = NS.spellName(id)
      if n then AURA_NAMES[n] = true end
    end
  end

  local function is(fn, unit) -- true / false / nil when the game won't say
    local ok, v = pcall(fn, unit)
    if ok then return plain(v) end
  end

  local function sameUnit(a, b)
    local ok, v = pcall(UnitIsUnit, a, b)
    return ok and plain(v) and true or false
  end

  local function unitAuras(unit)
    if sameUnit(unit, "player") then return NS.playerAuras() end
    local c = { list = {} }
    if NS.aurasSecret() then c.hidden = true return c end
    for i = 1, 40 do
      local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, "HELPFUL")
      if not ok then c.hidden = true return c end
      if not a then break end
      local name, id = plain(a.name), plain(a.spellId)
      if not name and not id then c.unknown = true
      else c.list[#c.list + 1] = { name = name, id = id, source = plain(a.sourceUnit) } end
    end
    return c
  end

  -- true: their own aura is on / false: none / nil: can't tell
  local function hasAura(unit)
    local c = unitAuras(unit)
    if c.hidden then return nil end
    local unsure = c.unknown
    for _, a in ipairs(c.list) do
      local known = (a.id and AURA_IDS[a.id]) or (a.name and AURA_NAMES[a.name])
      local mine = a.source and sameUnit(a.source, unit)
      -- one of theirs called "... Aura" that isn't in the list: something Forever added
      if mine and (known or (a.name and a.name:find(" Aura$"))) then return true end
      if known then unsure = true end
    end
    if unsure then return nil end
    return false
  end

  NS.hasPaladinAura = hasAura -- the Paladin reminder uses it for you

  local function knowsAura()
    if not IsPlayerSpell then return true end
    for id in pairs(AURA_IDS) do
      if IsPlayerSpell(id) then return true end
    end
    return false
  end

  local function units()
    local list = {}
    if IsInRaid() then
      for i = 1, GetNumGroupMembers() do list[i] = "raid" .. i end -- includes you
    else
      list[1] = "player"
      if IsInGroup() then
        for i = 1, GetNumSubgroupMembers() do list[#list + 1] = "party" .. i end
      end
    end
    return list
  end

  local function isPaladin(unit)
    local ok, _, class = pcall(UnitClass, unit)
    return ok and plain(class) == "PALADIN"
  end

  local alerted = {} -- name -> true once the sound has played for this time

  local function unitName(unit, realm)
    local ok, n = pcall(realm and GetUnitName or UnitName, unit, realm)
    return ok and plain(n) or nil
  end

  local function worthChecking(unit)
    if not UnitExists(unit) or not isPaladin(unit) then return false end
    if is(UnitIsConnected, unit) == false or is(UnitIsDeadOrGhost, unit) then return false end
    if sameUnit(unit, "player") then
      if NS.ownPaladinCovered and NS.ownPaladinCovered("aura") then -- the Paladin reminder has it
        alerted[unitName(unit, true) or unit] = nil -- so the box sounds again if it takes over in a fight
        return false
      end
      return not is(UnitOnTaxi, "player") and knowsAura()
    end
    return is(UnitIsVisible, unit) == true -- too far away: no buff data
  end

  -------------------------------------------------------------------------------
  -- The red box
  -------------------------------------------------------------------------------

  local W, H = 230, 44
  local warn = CreateFrame("Frame", "NagsPalAuraWarning", UIParent)
  warn:SetSize(W, H)
  warn:SetFrameStrata("HIGH")
  warn:Hide()
  local bg = warn:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0.25, 0, 0, 0.85)
  local icon = warn:CreateTexture(nil, "ARTWORK")
  icon:SetSize(H - 6, H - 6)
  icon:SetPoint("LEFT", 3, 0)
  icon:SetTexture(NS.spellIcon(465) or 135893)
  icon:SetDesaturated(true)
  local text = warn:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  text:SetPoint("LEFT", icon, "RIGHT", 6, 0)
  text:SetPoint("RIGHT", -4, 0)
  text:SetJustifyH("LEFT")
  text:SetTextColor(1, 0.3, 0.3)

  warn:SetMovable(true)
  warn:SetClampedToScreen(true)
  warn:EnableMouse(true)
  warn:RegisterForDrag("LeftButton")
  local dragging
  warn:SetScript("OnDragStart", function(self) if IsShiftKeyDown() then dragging = true; self:StartMoving() end end)
  warn:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    C_Timer.After(0, function() dragging = nil end) -- the click that ends a drag isn't a whisper
    local p, _, rp, x, y = self:GetPoint()
    db.point = { p, rp, x, y }
  end)

  local whisperTo -- the paladin the box names first; nil when that's you, or in a test
  warn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Nags: Paladin aura")
    if whisperTo then GameTooltip:AddLine("Click to whisper " .. whisperTo .. " a reminder.", 0.7, 1, 0.7)
    else GameTooltip:AddLine("Turn on one of your auras.", 1, 1, 1) end
    GameTooltip:AddLine("Shift-drag to move.", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  warn:SetScript("OnLeave", function() GameTooltip:Hide() end)

  local say = NS.sayer("Paladin aura")
  local whispered = {} -- name -> when, so a double click doesn't spam
  warn:SetScript("OnMouseUp", function(_, button)
    if button ~= "LeftButton" or dragging or IsShiftKeyDown() then return end
    local to = whisperTo
    if not to then return end
    if whispered[to] and GetTime() - whispered[to] < 15 then return end
    local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
    local ok = send and pcall(send, "Hey, you have no paladin aura on!", "WHISPER", nil, to)
    if ok then whispered[to] = GetTime()
    else say("Couldn't whisper " .. to .. " right now (the game blocked it, try out of combat).") end
  end)

  local function place()
    warn:ClearAllPoints()
    local pt = db.point
    if pt then warn:SetPoint(pt[1], UIParent, pt[2], pt[3], pt[4])
    else warn:SetPoint("CENTER", UIParent, "CENTER", 0, 250) end -- just above the Righteous Fury box
  end

  -------------------------------------------------------------------------------
  -- Updating
  -------------------------------------------------------------------------------

  local CONFIRM = 2       -- "none" must hold a moment (loading screens, swapping auras)
  local since = {}        -- name -> when their aura was first seen missing

  local function update()
    if ctx.testing then return end -- held up by Test / Unlock on the options page
    local now, missing, names, ring = GetTime(), {}, {}, false
    local seen = {}
    if ctx.Allowed() then
      for _, u in ipairs(units()) do
        if worthChecking(u) then
          local name = unitName(u, true) or u
          local has = hasAura(u)
          if has == false then
            seen[name] = since[name] or now
            if now - seen[name] >= CONFIRM then
              missing[#missing + 1] = u
              names[#names + 1] = sameUnit(u, "player") and "You" or unitName(u) or "Paladin"
              if not alerted[name] then ring = true; alerted[name] = true end
            end
          elseif has then
            alerted[name] = nil -- replay the sound next time it drops
          end
        end
      end
    end
    since = seen
    if #missing == 0 then warn:Hide() return end
    local shown = #names > 2 and (names[1] .. " +" .. (#names - 1)) or table.concat(names, ", ")
    text:SetText(shown .. ": no aura!")
    whisperTo = not sameUnit(missing[1], "player") and unitName(missing[1], true) or nil
    warn:Show()
    if ring and db.sound ~= false then PlaySound((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959) end
  end

  SLASH_AURANAG1 = "/auranag"
  SlashCmdList["AURANAG"] = function(msg)
    local cmd = (msg or ""):lower():match("^%s*(%S*)")
    if cmd == "on" or cmd == "off" then
      ctx.SetEnabled(cmd == "on")
      say("Warning " .. cmd .. ".")
    elseif cmd == "sound" then
      db.sound = (db.sound == false)
      say("Sound " .. (db.sound and "on" or "off") .. ".")
    elseif cmd == "reset" then
      ctx.Reset()
      say("Moved back to its starting spot.")
    elseif cmd == "test" then
      if not ctx.Test() then say("Can't show the test in combat. Try again after the fight.") end
    else
      say("Warning " .. (ctx.IsEnabled() and "on" or "off") .. ", sound " .. ((db.sound ~= false) and "on" or "off") .. ".")
      for _, u in ipairs(units()) do
        if worthChecking(u) then
          local h = hasAura(u)
          say((unitName(u) or u) .. ": " .. ((h and "aura on") or (h == false and "no aura") or "can't tell"))
        end
      end
      say("/auranag on|off   /auranag sound   /auranag test   /auranag reset")
    end
    update()
  end

  place()

  -- options page: Sound box, Test, Unlock (shift-drag while shown), Reset position
  ctx.soundKey = "sound"
  local function hold(seconds)
    whisperTo = nil
    return NS.HoldButton(ctx, warn, text, "Test: no aura!", seconds, update)
  end
  ctx.Test = function() return hold(5) end
  ctx.Unlock = function(on)
    if on then hold(nil) elseif ctx.release then ctx.release() end
  end
  ctx.Reset = function() db.point = nil; place() end
  NS.Every(ctx, update) -- Core's shared 1 s timer
  ctx.OnChange(update)
end)
