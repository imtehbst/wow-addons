local _, NS = ...

NS.Register("rf", {
  title = "Righteous Fury warning",
  desc = "Your paladin tank has no Righteous Fury: a red box, click it to whisper them. Was RFNag (/rfnag).",
  old = "RFNag", oldDB = "RFNagDB",
  combat = true,
}, function(ctx)
  -- RFNag: warns you when the paladin tank in your group doesn't have Righteous Fury.
  --
  -- Who counts as the paladin tank, first match wins:
  --   1. the player you set with /rfnag tank (target them first)
  --   2. a paladin whose group role is Tank
  --   3. if no paladin has a role set: any paladin in the group
  -- A paladin too low to know Righteous Fury (below level 10) is never warned about.
  --
  -- Forever hides other players' buffs from addons at times (in dungeons especially).
  --   Buffs readable -> red "No Righteous Fury" box + sound when it's missing.
  --   Buffs hidden   -> if the client lets a Blizzard aura container fade the red box out while
  --                     the paladin has RF, it's used; otherwise RFNag shows nothing until buffs
  --                     are readable again (user didn't want a green "RF on" box).

  local RF_IDS = { [25780] = true } -- Righteous Fury (classic)
  local RF_NAME = (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(25780)) or "Righteous Fury"
  local RF_ICON = (C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(25780)) or 135962

  local issecret = issecretvalue or function() return false end
  local function plain(v)
    if issecret(v) then return nil end
    return v
  end

  local db = ctx.db

  local function unitName(unit)
    local ok, n = pcall(UnitName, unit)
    return ok and plain(n) or nil
  end

  local function aurasSecret()
    if C_Secrets and C_Secrets.ShouldAurasBeSecret then
      local ok, v = pcall(C_Secrets.ShouldAurasBeSecret)
      return ok and v == true
    end
    return false
  end

  -- true: has RF / false: doesn't / nil: can't tell
  local function hasRF(unit)
    if aurasSecret() then return nil end
    if plain(UnitIsVisible(unit)) ~= true then return nil end -- too far away: no buff data
    local unknown = false
    for i = 1, 40 do
      local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, "HELPFUL")
      if not ok then return nil end
      if not a then break end
      local name, id = plain(a.name), plain(a.spellId)
      if (id and RF_IDS[id]) or name == RF_NAME then
        if id then RF_IDS[id] = true end -- learn Forever's ID for the container
        return true
      end
      if not name and not id then unknown = true end
    end
    if unknown then return nil end
    return false
  end

  local function groupUnits()
    local units = {}
    if IsInRaid() then
      for i = 1, GetNumGroupMembers() do units[#units + 1] = "raid" .. i end
    elseif IsInGroup() then
      units[1] = "player" -- you can be the paladin tank too (raid units already include you)
      for i = 1, GetNumSubgroupMembers() do units[#units + 1] = "party" .. i end
    end
    return units
  end

  local function isPaladin(unit)
    local ok, _, class = pcall(UnitClass, unit)
    return ok and plain(class) == "PALADIN"
  end

  local function role(unit)
    if not UnitGroupRolesAssigned then return nil end
    local ok, r = pcall(UnitGroupRolesAssigned, unit)
    r = ok and plain(r) or nil
    if r == "NONE" then return nil end
    return r
  end

  -- Paladins train Righteous Fury at level 10; before that there's nothing to warn about.
  local RF_LEVEL = 10
  local function tooLow(unit)
    if not isPaladin(unit) then return false end
    local ok, lvl = pcall(UnitLevel, unit)
    lvl = ok and plain(lvl) or nil
    if lvl and lvl > 0 and lvl < RF_LEVEL then return true end -- 0 / -1: the game doesn't know it
    if IsPlayerSpell and plain(UnitIsUnit(unit, "player")) then -- you: high enough, but not trained yet
      for id in pairs(RF_IDS) do
        if IsPlayerSpell(id) then return false end
      end
      return true
    end
    return false
  end

  local function findTank()
    local units, paladins, anyRole = groupUnits(), {}, false
    for _, u in ipairs(units) do
      if UnitExists(u) then
        if db.tank and unitName(u) == db.tank then return not tooLow(u) and u or nil end
        if isPaladin(u) then
          local r = role(u)
          if r == "TANK" then return not tooLow(u) and u or nil end
          if r then anyRole = true end
          if not tooLow(u) then paladins[#paladins + 1] = u end
        end
      end
    end
    if db.tank then return nil end -- the set tank isn't here
    if not anyRole and #paladins > 0 then return paladins[1] end
    return nil
  end

  local function alive(unit)
    if plain(UnitIsConnected(unit)) == false then return false end
    if plain(UnitIsDeadOrGhost(unit)) then return false end
    return true
  end

  -------------------------------------------------------------------------------
  -- Warning box (red) + aura container cover (green)
  -------------------------------------------------------------------------------

  local W, H = 230, 44

  local warn = CreateFrame("Frame", "RFNagWarning", UIParent)
  warn:SetSize(W, H)
  warn:SetFrameStrata("HIGH")
  warn:Hide()
  local bg = warn:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0.25, 0, 0, 0.85)
  local wicon = warn:CreateTexture(nil, "ARTWORK")
  wicon:SetSize(H - 6, H - 6)
  wicon:SetPoint("LEFT", 3, 0)
  wicon:SetTexture(RF_ICON)
  wicon:SetDesaturated(true)
  local wtext = warn:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  wtext:SetPoint("LEFT", wicon, "RIGHT", 6, 0)
  wtext:SetPoint("RIGHT", -4, 0)
  wtext:SetJustifyH("LEFT")
  wtext:SetTextColor(1, 0.3, 0.3)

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
  warn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Nags: Righteous Fury")
    GameTooltip:AddLine("Your paladin tank doesn't have " .. RF_NAME .. ".", 1, 1, 1)
    GameTooltip:AddLine("Click to whisper them a reminder.", 0.7, 1, 0.7)
    GameTooltip:AddLine("Shift-drag to move.", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  warn:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- Click: whisper the tank. A hardware click, so Blizzard allows it; cooldown stops double-click spam.
  local whisperTo          -- "Name" or "Name-Realm" of the tank the box is warning about (nil in test / when it's you)
  local lastWhisper = 0
  local WHISPER_CD = 15
  warn:SetScript("OnMouseUp", function(_, button)
    if button ~= "LeftButton" or dragging or IsShiftKeyDown() then return end
    if not whisperTo then print("|cff66c8ffNags|r |cffffd100Righteous Fury:|r No one to whisper (test box, or you're the tank).") return end
    if GetTime() - lastWhisper < WHISPER_CD then return end
    -- the modern client keeps chat in C_ChatInfo; it can also refuse addon chat in instance combat, so don't throw
    local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
    local ok = send and pcall(send, "Hey, your " .. RF_NAME .. " is off!", "WHISPER", nil, whisperTo)
    if ok then lastWhisper = GetTime() -- a blocked whisper can be tried again straight away
    else print("|cff66c8ffNags|r |cffffd100Righteous Fury:|r Couldn't whisper " .. whisperTo .. " right now (the game blocked it, try out of combat).") end
  end)

  local function placeWarn()
    warn:ClearAllPoints()
    local pt = db.point
    if pt then warn:SetPoint(pt[1], UIParent, pt[2], pt[3], pt[4])
    else warn:SetPoint("CENTER", UIParent, "CENTER", 0, 200) end
  end

  -- Child of the warning, so it is only ever visible while the warning is.
  local container, containerUnit, hideWorks
  local function buildContainer()
    if container then return end
    if not (C_XMLUtil and C_XMLUtil.GetTemplateInfo and C_XMLUtil.GetTemplateInfo("CustomAuraContainerTemplate")) then return end
    if C_AddOns and C_AddOns.IsAddOnLoaded and not C_AddOns.IsAddOnLoaded("Blizzard_AuraContainer") then
      pcall(C_AddOns.LoadAddOn, "Blizzard_AuraContainer")
    end
    if type(db.ids) == "table" then for id in pairs(db.ids) do RF_IDS[id] = true end end
    local ok, c = pcall(CreateFrame, "AuraContainer", "RFNagContainer", warn, "CustomAuraContainerTemplate")
    if not ok or not c then return end
    c:SetAllPoints(warn)
    c:SetFrameLevel(warn:GetFrameLevel() + 5)
    pcall(c.SetEnabled, c, false)
    if c.SetEditModePreviewEnabled then pcall(c.SetEditModePreviewEnabled, c, false) end
    local added = pcall(c.AddAuraSlot, c, "rf", "HELPFUL", {
      candidateFilters = { includeSpellIDs = RF_IDS },
      initializeFrame = function(slot) -- slot is locked after this returns
        slot:SetMouseMotionEnabled(false)
        slot:SetMouseClickEnabled(false)
        slot:SetAllPoints(c)
        -- Preferred: while RF is up Blizzard plays this animation, holding the whole
        -- warning (and this slot) at alpha 0, so nothing shows when all is well.
        local hide = warn:CreateAnimationGroup()
        hide:SetLooping("REPEAT")
        local a = hide:CreateAnimation("Alpha")
        a:SetFromAlpha(0)
        a:SetToAlpha(0)
        a:SetDuration(1)
        -- If the client refuses (it did on Forever, 2026-11-24), the container can't hide
        -- the warning, so RFNag stays quiet whenever buffs are hidden (see update()).
        hideWorks = slot.AddAuraShownAnimation and pcall(slot.AddAuraShownAnimation, slot, hide) and true or false
      end,
    })
    if not added then return end
    pcall(c.SetEnabled, c, true)
    c:Show()
    container = c
  end

  local function pointContainer(unit)
    if not container or containerUnit == unit then return end
    containerUnit = unit
    pcall(container.SetUnit, container, unit)
  end

  -------------------------------------------------------------------------------
  -- Updating
  -------------------------------------------------------------------------------

  local alertedFor
  local missingSince, missingFor -- since when, and who
  local CONFIRM = 2 -- the "missing" reading must hold a moment (loading screens, joining)

  local lastTank -- the tank unit from the last check; only their buff changes matter

  local function update()
    if ctx.testing then return end -- held up by Test / Unlock on the options page
    if not db then return end
    local tank = ctx.Allowed() and findTank() or nil
    lastTank = tank
    if tank and NS.ownPaladinCovered and plain(UnitIsUnit(tank, "player")) and NS.ownPaladinCovered("rf") then
      tank = nil -- that's you, and the Paladin reminder has it
    end
    if not tank or not alive(tank) or plain(UnitIsVisible(tank)) == false then
      warn:Hide(); missingSince = nil
      if not tank then alertedFor = nil end
      return
    end
    local name = unitName(tank) or "Tank"
    local has = hasRF(tank)
    if has == true then
      warn:Hide(); missingSince = nil; alertedFor = nil
      return
    end
    if missingFor ~= name then -- someone else is the tank now: theirs must hold a moment too
      warn:Hide(); missingSince = nil; missingFor = name
    end
    missingSince = missingSince or GetTime()
    if GetTime() - missingSince < CONFIRM then return end
    pointContainer(tank)
    if has == nil and not (container and hideWorks) then warn:Hide(); return end -- can't tell and no fallback
    wtext:SetText(name .. ": no " .. RF_NAME .. "!")
    if UnitIsUnit(tank, "player") then whisperTo = nil
    else
      local ok, full = pcall(GetUnitName, tank, true) -- adds -Realm for players from other realms
      whisperTo = ok and plain(full) or unitName(tank)
    end
    warn:Show()
    if has == false and alertedFor ~= name and db.sound ~= false then
      PlaySound((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959)
      alertedFor = name
    end
  end

  local pending = false
  local function queueUpdate()
    if pending then return end
    pending = true
    C_Timer.After(0.3, function() pending = false; update() end)
  end

  local events = CreateFrame("Frame")
  events:RegisterEvent("PLAYER_ENTERING_WORLD")
  events:RegisterEvent("GROUP_ROSTER_UPDATE")
  events:RegisterEvent("PLAYER_ROLES_ASSIGNED")
  events:RegisterEvent("UNIT_AURA")
  events:SetScript("OnEvent", function(_, event, arg1)
    do
      -- only the paladin tank's buffs matter (the shared 1 s check covers the rest)
      if event == "UNIT_AURA" and (not lastTank or arg1 ~= lastTank) then return end
      if event == "GROUP_ROSTER_UPDATE" then containerUnit = nil end -- unit tokens shift on roster changes
      queueUpdate()
    end
  end)

  -------------------------------------------------------------------------------
  -- /rfnag
  -------------------------------------------------------------------------------

  local say = NS.sayer("Righteous Fury")

  SLASH_RFNAG1 = "/rfnag"
  SlashCmdList["RFNAG"] = function(msg)
    if not db then return end
    local cmd = (msg or ""):lower():match("^%s*(%S*)")
    if cmd == "on" or cmd == "off" then
      ctx.SetEnabled(cmd == "on")
      say("Warning " .. cmd .. ".")
    elseif cmd == "sound" then
      db.sound = (db.sound == false)
      say("Sound " .. (db.sound and "on" or "off") .. ".")
    elseif cmd == "reset" then
      db.point = nil
      placeWarn()
      say("Moved back to its starting spot.")
    elseif cmd == "tank" then
      local n = UnitExists("target") and unitName("target")
      db.tank = n or nil
      say(n and ("Tank set to " .. n .. ". /rfnag tank with no target goes back to automatic.")
        or "Tank cleared: going by paladin + Tank role again.")
    elseif cmd == "test" then
      if ctx.Test() then say("Showing the warning for 5 seconds (shift-drag to move it).")
      else say("Can't show the test in combat. Try again after the fight.") end
    else
      local t = findTank()
      local h = t and hasRF(t)
      say("Warning " .. (ctx.IsEnabled() and "on" or "off") .. ", sound " .. ((db.sound ~= false) and "on" or "off")
        .. ". Paladin tank: " .. (t and (unitName(t) or t) or "none found")
        .. (t and (". " .. RF_NAME .. ": " .. ((h == true and "yes") or (h == false and "no") or "hidden from addons")) or "")
        .. ". Blizzard fallback: " .. ((container and hideWorks) and "ready" or "not available") .. ".")
      say("/rfnag on|off   /rfnag sound   /rfnag tank   /rfnag test   /rfnag reset")
    end
    -- remember learned RF IDs for the container next login
    db.ids = db.ids or {}
    for id in pairs(RF_IDS) do db.ids[id] = true end
    queueUpdate()
  end

  placeWarn()

  -- options page: Sound box, Test, Unlock (shift-drag while shown), Reset position
  ctx.soundKey = "sound"
  local function hold(seconds)
    whisperTo = nil
    return NS.HoldButton(ctx, warn, wtext, "Test: no " .. RF_NAME .. "!", seconds, queueUpdate)
  end
  ctx.Test = function() return hold(5) end
  ctx.Unlock = function(on)
    if on then hold(nil) elseif ctx.release then ctx.release() end
  end
  ctx.Reset = function() db.point = nil; placeWarn() end
  buildContainer()
  NS.Every(ctx, function() if not pending then update() end end) -- Core's shared 1 s timer; only while it is on here
  ctx.OnChange(queueUpdate)

end)
