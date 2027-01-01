local _, NS = ...

NS.Register("thorns", {
  title = "Thorns reminder",
  desc = "Your group's tank has no Thorns (or it's running low): a button that casts it on them. Tick In combat to also see it (not clickable) in fights. Was ThornsNag (/thorns).",
  class = "DRUID", old = "ThornsNag", oldDB = "ThornsNagDB",
  subs = {
    {
      key = "clearcasting",
      title = "Clearcasting alert",
      desc = "Omen of Clarity procs: a pulsing icon and a sound. /thorns ooc for move, test and sound.",
      combat = true,
    },
  },
}, function(ctx)
  -- ThornsNag: when you're in a group and the tank doesn't have Thorns (or it is
  -- about to run out), shows a Thorns button with the tank's name and plays a
  -- sound once. Click the button to cast Thorns on the tank. Hidden in combat.
  --
  -- Who counts as the tank, first match wins:
  --   1. the player you set with /thorns tank
  --   2. anyone set as Main Tank on the raid frames (even with a DPS role)
  --   3. anyone whose group role is Tank
  --   4. anyone in Bear / Dire Bear Form, Defensive Stance or Righteous Fury
  --      (only when they have no role set at all)
  --
  -- Forever runs on the modern client: unit and aura data can be "secret" (hidden
  -- from addons) at times. When it is, ThornsNag simply doesn't remind you.

  -- (class check: done by the core, this module only runs on a druid)

  -------------------------------------------------------------------------------
  -- Helpers
  -------------------------------------------------------------------------------

  local issecret = issecretvalue or function() return false end
  local function plain(v)
    if issecret(v) then return nil end
    return v
  end

  local function spellName(id)
    local ok, n
    if C_Spell and C_Spell.GetSpellName then ok, n = pcall(C_Spell.GetSpellName, id)
    elseif GetSpellInfo then ok, n = pcall(GetSpellInfo, id) end
    return ok and plain(n) or nil
  end

  local function spellIcon(id)
    local ok, t
    if C_Spell and C_Spell.GetSpellTexture then ok, t = pcall(C_Spell.GetSpellTexture, id)
    elseif GetSpellTexture then ok, t = pcall(GetSpellTexture, id) end
    return ok and t or nil
  end

  local function idsAndNames(ids)
    local byID, byName = {}, {}
    for _, id in ipairs(ids) do
      byID[id] = true
      local n = spellName(id)
      if n then byName[n] = true end
    end
    return byID, byName
  end

  local THORNS_ID = 467
  local THORNS = spellName(THORNS_ID) or "Thorns"
  local THORNS_IDS, THORNS_NAMES = idsAndNames({ 467, 782, 1075, 8914, 9756, 9910 })
  THORNS_NAMES[THORNS] = true
  -- Bear Form, Dire Bear Form, Defensive Stance, Righteous Fury
  local TANK_IDS, TANK_NAMES = idsAndNames({ 5487, 9634, 71, 25780 })

  local REFRESH = 30 -- remind again when Thorns has less than this many seconds left

  -- false only below level 6, where Thorns is learned: Forever may use other spell IDs, and then
  -- "not known" must not silence the reminder for every druid
  local function knowsThorns()
    for id in pairs(THORNS_IDS) do
      local ok, known = pcall(IsPlayerSpell, id)
      if not ok or issecret(known) or known then return true end
    end
    local ok, level = pcall(UnitLevel, "player")
    level = ok and plain(level) or nil
    return not (level and level > 0 and level < 6)
  end

  local db = ctx.db
  local ccCtx = ctx.info.subs[1].ctx -- the Clearcasting alert's own on/off and zone/combat boxes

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

  -- true, expirationTime  : the unit has one of these buffs
  -- false                 : it doesn't
  -- nil                   : can't tell (buff data hidden or the lookup failed)
  local function findBuff(unit, ids, names)
    if aurasSecret() then return nil end
    -- a unit too far away to be drawn has no buff data at all, which would look
    -- like "no buffs": don't trust that
    if not UnitIsUnit(unit, "player") and plain(UnitIsVisible(unit)) ~= true then return nil end
    -- direct lookup by name first (catches the buff even if the scan misses it)
    if C_UnitAuras and C_UnitAuras.GetAuraDataBySpellName then
      for n in pairs(names) do
        local ok, a = pcall(C_UnitAuras.GetAuraDataBySpellName, unit, n, "HELPFUL")
        if ok and type(a) == "table" and not issecret(a) then return true, plain(a.expirationTime) end
      end
    end
    -- your own buffs: Core's shared read (one scan per change for every module)
    if UnitIsUnit(unit, "player") then
      local has, expires = NS.hasPlayerBuff(ids, names)
      return has, expires
    end
    local unknown = false
    for i = 1, 40 do
      local name, id, expires
      if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, "HELPFUL")
        if not ok then return nil end
        if not a then break end
        name, id, expires = a.name, a.spellId, a.expirationTime
      elseif UnitBuff then
        local ok, n, _, _, _, _, e, _, _, _, sid = pcall(UnitBuff, unit, i)
        if not ok then return nil end
        if not n then break end
        name, id, expires = n, sid, e
      else
        return nil
      end
      name, id, expires = plain(name), plain(id), plain(expires)
      if (id and ids[id]) or (name and names[name]) then return true, expires end
      if not name and not id then unknown = true end
    end
    if unknown then return nil end
    return false
  end

  -------------------------------------------------------------------------------
  -- Finding the tank
  -------------------------------------------------------------------------------

  local function groupUnits()
    local units = {}
    if IsInRaid() then
      for i = 1, GetNumGroupMembers() do units[#units + 1] = "raid" .. i end
    elseif IsInGroup() then
      units[1] = "player"
      for i = 1, GetNumSubgroupMembers() do units[#units + 1] = "party" .. i end
    end
    return units
  end

  local TANKY = { WARRIOR = true, DRUID = true, PALADIN = true }

  local function unitClass(unit)
    local ok, _, class = pcall(UnitClass, unit)
    return ok and plain(class) or nil
  end

  -- a role picked in the group finder / raid frames (any of them)
  local function hasRole(unit)
    if GetPartyAssignment then
      local ok, mt = pcall(GetPartyAssignment, "MAINTANK", unit)
      if ok and plain(mt) then return true end
    end
    if UnitGroupRolesAssigned then
      local ok, role = pcall(UnitGroupRolesAssigned, unit)
      role = ok and plain(role) or nil
      if role == "TANK" or role == "HEALER" or role == "DAMAGER" then return true end
    end
    return false
  end

  local function isTank(unit)
    local name = unitName(unit)
    if db.tank and name == db.tank then return true end
    -- Main Tank on the raid frames counts, whatever role they picked
    if GetPartyAssignment then
      local ok, mt = pcall(GetPartyAssignment, "MAINTANK", unit)
      if ok and plain(mt) then return true end
    end
    if UnitGroupRolesAssigned then
      local ok, role = pcall(UnitGroupRolesAssigned, unit)
      role = ok and plain(role) or nil
      if role == "TANK" then return true end
      if role == "HEALER" or role == "DAMAGER" then return false end
    end
    -- no role: only a class that can tank is worth a look at its form / stance
    if not TANKY[unitClass(unit) or ""] then return false end
    return findBuff(unit, TANK_IDS, TANK_NAMES) == true
  end

  -- The tank list, kept between checks instead of going through the whole raid
  -- every second. Rebuilt when the group, roles or Main Tank change, or (at most
  -- every 2 s) when a warrior, druid or paladin with no role changes form or
  -- stance, or couldn't be seen last time.
  local tankList, watch, druidElse, formsChanged, builtAt = nil, {}, false, false, 0

  local function rebuildTanks()
    tankList, watch, druidElse, formsChanged = {}, {}, false, false
    for _, unit in ipairs(groupUnits()) do
      local class = unitClass(unit)
      local me = UnitIsUnit(unit, "player")
      if class == "DRUID" and not me then druidElse = true end
      if isTank(unit) then tankList[#tankList + 1] = unit end
      if TANKY[class or ""] and not hasRole(unit) then
        watch[unit] = true -- their buffs decide: look again when they change
        if not me and plain(UnitIsVisible(unit)) ~= true then formsChanged = true end -- too far to tell yet
      end
    end
    builtAt = GetTime()
  end

  local function tanks()
    if not tankList or (formsChanged and GetTime() - builtAt >= 2) then rebuildTanks() end
    return tankList
  end

  local function reachable(unit)
    if not UnitExists(unit) then return false end
    if plain(UnitIsConnected(unit)) == false then return false end
    if plain(UnitIsDeadOrGhost(unit)) then return false end
    return true
  end

  local THORNS_RANGE = 30 -- yards

  local function show(v)
    if issecret(v) then return "secret" end
    return tostring(v)
  end

  local function yesNo(v)
    if v == true or v == 1 then return true end
    if v == false or v == 0 then return false end
    return nil
  end

  -- Each range check, as true / false / nil (nil = the game won't say), plus the
  -- raw values for /thorns debug. Tried in order; the first real answer wins.
  local function rangeChecks(unit)
    local results = {}
    local function add(label, answer, raw) results[#results + 1] = { label, answer, raw } end

    -- 1. Thorns' own range
    if C_Spell and C_Spell.IsSpellInRange then
      local ok, r = pcall(C_Spell.IsSpellInRange, THORNS, unit)
      if not ok or plain(r) == nil then ok, r = pcall(C_Spell.IsSpellInRange, THORNS_ID, unit) end
      local v = nil
      if ok then v = plain(r) end
      add("IsSpellInRange", yesNo(v),
        ok and show(r) or "error")
    end
    -- 2. exact distance (open world only; blocked in instances)
    if UnitDistanceSquared then
      local ok, d2, checked = pcall(UnitDistanceSquared, unit)
      local d, c = ok and plain(d2) or nil, ok and plain(checked) or nil
      local answer = nil
      if c and type(d) == "number" then answer = d <= THORNS_RANGE * THORNS_RANGE end
      add("UnitDistanceSquared", answer,
        ok and ((type(d) == "number" and string.format("%.0f", math.sqrt(d)) or show(d2)) .. " yd, checked=" .. show(checked)) or "error")
    end
    -- 3. follow distance (28 yd), only allowed outside combat
    if CheckInteractDistance and not InCombatLockdown() then
      local ok, r = pcall(CheckInteractDistance, unit, 4)
      local v = nil
      if ok then v = plain(r) end
      add("CheckInteractDistance", yesNo(v),
        ok and show(r) or "error")
    end
    -- 4. party-frame range (about 40 yd)
    if UnitInRange then
      local ok, inRange, checked = pcall(UnitInRange, unit)
      local answer = nil
      if ok and plain(checked) then answer = yesNo(plain(inRange)) end
      add("UnitInRange", answer, ok and ("inRange=" .. show(inRange) .. ", checked=" .. show(checked)) or "error")
    end
    return results
  end

  -- true / false, or nil if no check gives an answer
  local function inThornsRange(unit)
    if UnitIsUnit(unit, "player") then return true end
    for _, r in ipairs(rangeChecks(unit)) do
      if r[2] ~= nil then return r[2], r[1] end
    end
    return nil
  end

  -- the first tank in the group who needs Thorns, plus "missing" or "low", or nil
  -------------------------------------------------------------------------------
  -- Your own Thorns casts. Some places (dungeons, at least) hide other players'
  -- buffs from addons, but your own casts are never hidden, so when the tank's
  -- buffs can't be read we go by when you last put Thorns on them.
  -------------------------------------------------------------------------------

  local THORNS_DURATION = 600 -- seconds (10 minutes)
  -- tank name -> time() of your last Thorns on them. Saved, so a /reload or
  -- relog mid-dungeon doesn't forget who you already buffed.
  db.casts = type(db.casts) == "table" and db.casts or {}
  local lastCast = db.casts
  for n, t in pairs(lastCast) do -- drop old entries (and any from before this format)
    if type(t) ~= "number" or time() - t > 600 or t > time() then lastCast[n] = nil end
  end
  local seenUntil = {}   -- tank name -> expirationTime of Thorns we last saw on them (any caster)
  local pending          -- the Thorns cast in flight: { target, guid, at }
  local buttonUnit       -- who the Thorns button last pointed at

  local function isThornsSpell(spellID)
    spellID = plain(spellID)
    if spellID and THORNS_IDS[spellID] then return true end
    local n = spellID and spellName(spellID)
    return n ~= nil and THORNS_NAMES[n] == true
  end

  -- a friendly name we can read for this unit, or nil
  local function friendName(unit)
    if not UnitExists(unit) or plain(UnitIsFriend("player", unit)) ~= true then return nil end
    return unitName(unit)
  end

  local function remember(target)
    if type(target) ~= "string" or target == "" then return false end
    local name = target:match("^([^%-%s]+)") or target -- first name only, as UnitName gives it: drop any surname or "-Realm"
    lastCast[name] = time()
    seenUntil[name] = nil -- that end time was the old Thorns'
    return true
  end

  local casts = CreateFrame("Frame")
  casts:RegisterUnitEvent("UNIT_SPELLCAST_SENT", "player")
  casts:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
  casts:SetScript("OnEvent", function(_, event, _, a2, a3, a4)
    if db.castDebug then
      print("|cff66c8ffNags|r |cffffd100Thorns cast:|r " .. event .. "  " .. show(a2) .. "  " .. show(a3) .. "  " .. show(a4))
    end
    if event == "UNIT_SPELLCAST_SENT" then
      -- (unit, targetName, castGUID, spellID)
      if not isThornsSpell(a4) then return end
      -- the target name can be hidden in instances, so note who it was most
      -- likely aimed at too: mouseover (raid frames), the button, your target
      local target = plain(a2)
      if not target or target == "" then
        target = friendName("mouseover") or (buttonUnit and unitName(buttonUnit)) or friendName("target")
      end
      pending = { target = target, guid = plain(a3), at = GetTime() }
    else
      -- (unit, castGUID, spellID). In instances the spell ID or cast GUID can
      -- come through hidden; then a Thorns sent in the last 3 seconds counts.
      if not pending or GetTime() - pending.at > 3 then pending = nil return end
      local guid = plain(a2)
      local match = (guid and pending.guid and guid == pending.guid)
        or isThornsSpell(a3)
        or ((not guid or not pending.guid) and plain(a3) == nil)
      if not match then return end
      local target = pending.target
      pending = nil
      if not remember(target) and db.castDebug then
        print("|cff66c8ffNags|r |cffffd100Thorns cast:|r Thorns went off but the game hid who it was on.")
      end
    end
  end)

  -- "missing", "low" or nil, from your own casts only
  local function fromOwnCasts(name)
    local seen = name and seenUntil[name]
    if seen then
      local left = seen - GetTime()
      if left >= REFRESH then return nil end
      if left > 0 then return "low" end
      seenUntil[name] = nil
    end
    local t = name and lastCast[name]
    if not t then return "missing" end
    local left = THORNS_DURATION - (time() - t)
    if left <= 0 then lastCast[name] = nil return "missing" end
    if left < REFRESH then return "low" end
    return nil
  end

  -- the first tank in the group who needs Thorns, plus "missing" / "low" /
  -- "guess" (buffs hidden, going by your own casts), or nil
  local missingSince = {} -- tank name -> GetTime() we first saw them without Thorns

  local function otherDruid()
    tanks()
    return druidElse
  end

  local alertedFor -- tank we already played the sound for

  -- in range first, so a tank far away doesn't hide the one next to you; stays on the tank already shown
  local function tankNeedingThornsNow()
    local near, nearWhy, far, farWhy
    for _, unit in ipairs(tanks()) do
      local need
      local name = unitName(unit)
      if name and plain(UnitIsDeadOrGhost(unit)) then lastCast[name] = nil; seenUntil[name] = nil end -- buffs drop on death
      if reachable(unit) then
        local has, expires = findBuff(unit, THORNS_IDS, THORNS_NAMES)
        if has and name and expires and expires > 0 then seenUntil[name] = expires end
        if has == false and name then seenUntil[name] = nil end
        if has == false then need = "missing" end
        if has and expires and expires > 0 and expires - GetTime() < REFRESH then need = "low" end
        if has == nil then
          local why = fromOwnCasts(name)
          -- a guess can't see Thorns from another druid, so only guess when
          -- you're the group's only druid, and not mid-fight
          if why == "missing" and not otherDruid() and not InCombatLockdown() then need = "guess" end
          if why == "low" then need = "low" end
        end
      end
      if need then
        local current = name and (name == alertedFor or missingSince[name])
        if inThornsRange(unit) == false then
          if current or not far then far, farWhy = unit, need end
        elseif current then return unit, need
        elseif not near then near, nearWhy = unit, need end
      end
    end
    if near then return near, nearWhy end
    return far, farWhy
  end

  -- Same, but "missing" has to hold for a couple of seconds first: right after a
  -- loading screen, joining a group or the tank coming into view, their buffs
  -- can read as empty for a moment.
  local CONFIRM = 1.5
  local function tankNeedingThorns()
    local unit, why = tankNeedingThornsNow()
    local name = unit and unitName(unit)
    if why ~= "missing" and why ~= "guess" then
      wipe(missingSince)
      return unit, why
    end
    if not name then return unit, why end
    for n in pairs(missingSince) do if n ~= name then missingSince[n] = nil end end
    local since = missingSince[name]
    if not since then missingSince[name] = GetTime() return nil end
    if GetTime() - since < CONFIRM then return nil end
    return unit, why
  end

  -------------------------------------------------------------------------------
  -- The button (secure, so clicking it can cast Thorns on the tank)
  -------------------------------------------------------------------------------

  local btn = CreateFrame("Button", "ThornsNagButton", UIParent, "SecureActionButtonTemplate")
  btn:SetSize(52, 52)
  btn:SetPoint("CENTER", UIParent, "CENTER", 0, 180)
  btn:SetFrameStrata("HIGH")
  btn:RegisterForClicks("AnyUp", "AnyDown")
  btn:SetAttribute("type", "spell")
  btn:SetAttribute("spell", THORNS)
  btn:Hide()

  local icon = btn:CreateTexture(nil, "ARTWORK")
  icon:SetAllPoints()
  icon:SetTexture(spellIcon(THORNS_ID) or 136104)
  btn:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")

  local label = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  local stand = NS.CombatStandIn(ctx, btn, icon, label) -- plain copy for in combat (Core)
  label:SetPoint("TOP", btn, "BOTTOM", 0, -4)

  -- Shift-drag to move it
  NS.ShiftDrag(btn, db)

  btn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Nags: Thorns")
    GameTooltip:AddLine("Click to cast " .. THORNS .. " on the tank.", 1, 1, 1)
    GameTooltip:AddLine("Shift-drag to move.", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

  local function placeButton() NS.PlaceButton(btn, db, 0, 180) end

  -------------------------------------------------------------------------------
  -- Updating
  -------------------------------------------------------------------------------

  local buttonName -- their name: raid1 can become someone else mid-fight

  local function update()
    if ctx.testing then return end -- held up by Test / Unlock on the options page
    if not db or (InCombatLockdown() and not ctx.CombatShow()) then return end
    local unit, why
    if ctx.Allowed() and knowsThorns() then unit, why = tankNeedingThorns() end
    if unit and inThornsRange(unit) == false then
      -- tank still needs Thorns but is too far away: hide, and don't replay the
      -- sound when they come back in range
      stand.Hide(true)
      return
    end
    if unit then
      local name = unitName(unit) or "the tank"
      if not InCombatLockdown() then btn:SetAttribute("unit", unit) end
      buttonUnit, buttonName = unit, unitName(unit)
      if why == "low" then
        label:SetText(THORNS .. " running low on " .. name)
      elseif why == "guess" then
        label:SetText("No " .. THORNS .. " from you on " .. name)
      else
        label:SetText("No " .. THORNS .. " on " .. name)
      end
      stand.Show()
      if db.sound ~= false and alertedFor ~= name then
        PlaySound((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959)
      end
      alertedFor = name
    else
      -- Buffs hidden mid-fight: keep the plain copy up until you cast Thorns yourself, or the
      -- tank dies or leaves. Not with another druid around: their Thorns can't be seen either.
      local unsure = InCombatLockdown() and aurasSecret() and ctx.Allowed() and buttonName
        and unitName(buttonUnit) == buttonName
        and reachable(buttonUnit) and not otherDruid() and fromOwnCasts(buttonName) ~= nil
      stand.Hide(not unsure)
      if not unsure then alertedFor = nil end
    end
  end

  local pending = false
  local function queueUpdate()
    if pending then return end
    pending = true
    C_Timer.After(0.3, function()
      pending = false
      update()
    end)
  end

  local function isListed(unit)
    for _, u in ipairs(tankList or {}) do if u == unit then return true end end
    return false
  end

  -------------------------------------------------------------------------------
  -- Omen of Clarity: a Clearcasting alert. This is a plain (not secure) frame,
  -- so unlike the Thorns button it can show during combat.
  -------------------------------------------------------------------------------

  local CC_ID = 16870
  local CC_NAME = spellName(CC_ID) or "Clearcasting"
  local CC_IDS, CC_NAMES = { [CC_ID] = true }, { [CC_NAME] = true }

  -- true, expirationTime / false / nil (can't tell), plus which check answered
  local function clearcasting()
    local direct
    if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
      local ok, a = pcall(C_UnitAuras.GetPlayerAuraBySpellID, CC_ID)
      if ok and not issecret(a) then
        if type(a) == "table" then return true, plain(a.expirationTime), "GetPlayerAuraBySpellID" end
        direct = false
      end
    end
    local has, exp = findBuff("player", CC_IDS, CC_NAMES)
    if has then return true, exp, "buff scan" end
    if has == false or direct == false then return false, nil, (direct == false) and "GetPlayerAuraBySpellID" or "buff scan" end
    return nil, nil, "nothing could tell"
  end

  local cc = CreateFrame("Frame", "ThornsNagClearcasting", UIParent)
  cc:SetSize(56, 56)
  cc:SetFrameStrata("HIGH")
  cc:SetClampedToScreen(true)
  cc:SetMovable(true)
  cc:EnableMouse(false) -- clicks pass straight through it
  cc:Hide()

  local ccIcon = cc:CreateTexture(nil, "ARTWORK")
  ccIcon:SetAllPoints()
  ccIcon:SetTexture(spellIcon(CC_ID) or 136170)

  local ccLabel = cc:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
  ccLabel:SetPoint("TOP", cc, "BOTTOM", 0, -4)
  ccLabel:SetTextColor(0.55, 0.85, 1)
  local CC_LABEL = CC_NAME:upper() .. "!"
  ccLabel:SetText(CC_LABEL)

  local ccTimer = cc:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
  ccTimer:SetPoint("CENTER")

  local pulse = cc:CreateAnimationGroup()
  pulse:SetLooping("BOUNCE")
  local fade = pulse:CreateAnimation("Alpha")
  fade:SetFromAlpha(1)
  fade:SetToAlpha(0.45)
  fade:SetDuration(0.5)

  local ccActive, ccExpires, ccMoving, ccTesting = false, nil, false, false
  local ccContainer -- Blizzard aura container, set up by buildCCContainer below
  local updateCC -- defined below

  -- the countdown number changes once a second; set the text only when it does
  local ccShownSecs
  local function setCCSecs(n)
    if ccShownSecs ~= n then
      ccShownSecs = n
      ccTimer:SetText(n > 0 and tostring(n) or "")
    end
  end
  cc:SetScript("OnUpdate", function()
    if not ccExpires then setCCSecs(0) return end
    local left = ccExpires - GetTime()
    setCCSecs(left > 0 and math.ceil(left) or 0)
    if left < -1 and not ccMoving then updateCC() end -- missed the removal somehow
  end)

  cc:RegisterForDrag("LeftButton")
  cc:SetScript("OnDragStart", function(self) if ccMoving then self:StartMoving() end end)
  cc:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local p, _, rp, x, y = self:GetPoint()
    db.ccPoint = { p, rp, x, y }
  end)

  local function placeCC()
    cc:ClearAllPoints()
    local pt = db and db.ccPoint
    if pt then cc:SetPoint(pt[1], UIParent, pt[2], pt[3], pt[4])
    else cc:SetPoint("CENTER", UIParent, "CENTER", 0, -140) end
  end

  local function showCC(expires, withSound)
    ccExpires = expires
    if not cc:IsShown() then
      cc:Show()
      pulse:Play()
      if withSound and db.oocSound ~= false then
        PlaySound((SOUNDKIT and (SOUNDKIT.MAP_PING or SOUNDKIT.RAID_WARNING)) or 8959)
      end
    end
  end

  local function hideCC()
    pulse:Stop()
    cc:Hide()
    ccExpires = nil
  end

  updateCC = function()
    if ccMoving or ccTesting then return end -- any buff change would cut a test short
    if ccContainer then
      local on = ccCtx.Allowed()
      pcall(ccContainer.SetEnabled, ccContainer, on)
      if on then ccContainer:Show() else ccContainer:Hide() end
    end
    if not ccCtx.Allowed() then
      ccActive = false
      hideCC()
      return
    end
    local has, exp = clearcasting()
    if has and ccContainer then
      -- the container already shows the icon; we only add the sound
      if not ccActive and db.oocSound ~= false then
        PlaySound((SOUNDKIT and (SOUNDKIT.MAP_PING or SOUNDKIT.RAID_WARNING)) or 8959)
      end
      ccActive = true
    elseif has then
      showCC((type(exp) == "number" and exp > 0) and exp or nil, not ccActive)
      ccActive = true
    elseif ccActive or cc:IsShown() then
      ccActive = false
      hideCC()
    end
  end

  local function moveCC()
    ccMoving, ccTesting = not ccMoving, false
    if ccMoving then
      cc:EnableMouse(true)
      ccExpires = nil
      ccLabel:SetText("Drag me, then /thorns ooc move")
      cc:Show()
      pulse:Stop()
    else
      cc:EnableMouse(false)
      ccLabel:SetText(CC_LABEL)
      hideCC()
      ccActive = false
      updateCC()
    end
    return ccMoving
  end

  local function testCC()
    if ccMoving then return end
    ccActive, ccTesting = true, true
    showCC(GetTime() + 5, true)
    C_Timer.After(5.2, function()
      ccTesting = false
      if ccMoving then return end
      ccActive = false
      hideCC()
      updateCC() -- in case a real proc is up
    end)
  end

  -- Blizzard aura container: Forever hides your own buffs from addons in combat,
  -- but an aura container can still show a frame while you have a given buff.
  -- Blizzard shows and hides it; our code never learns the buff is there, so
  -- this part can't play a sound. (Same thing Plater and DBM use.)
  local HAS_AURA_CONTAINERS = C_XMLUtil and C_XMLUtil.GetTemplateInfo
    and C_XMLUtil.GetTemplateInfo("CustomAuraContainerTemplate") and true or false
  local CC_CONTAINER_IDS = { [16870] = true, [135700] = true } -- Clearcasting (classic / modern IDs)

  local function buildCCContainer()
    if ccContainer or not HAS_AURA_CONTAINERS then return end
    if C_AddOns and C_AddOns.IsAddOnLoaded and not C_AddOns.IsAddOnLoaded("Blizzard_AuraContainer") then
      pcall(C_AddOns.LoadAddOn, "Blizzard_AuraContainer")
    end
    if db and type(db.ccSeenIDs) == "table" then
      for id in pairs(db.ccSeenIDs) do CC_CONTAINER_IDS[id] = true end
    end
    local ok, c = pcall(CreateFrame, "AuraContainer", "ThornsNagCCContainer", UIParent, "CustomAuraContainerTemplate")
    if not ok or not c then return end
    c:SetSize(56, 56)
    c:SetPoint("CENTER", cc, "CENTER") -- follows the (usually hidden) cc frame, so /thorns ooc move moves it
    c:SetFrameStrata("HIGH")
    pcall(c.SetEnabled, c, false)
    if c.SetEditModePreviewEnabled then pcall(c.SetEditModePreviewEnabled, c, false) end
    local added = pcall(c.AddAuraSlot, c, "clearcasting", "HELPFUL", {
      candidateFilters = { includeSpellIDs = CC_CONTAINER_IDS },
      -- the slot frame is locked once this returns, so everything is built here
      initializeFrame = function(slot)
        slot:SetMouseMotionEnabled(false)
        slot:SetMouseClickEnabled(false)
        slot:SetSize(56, 56)
        slot:SetPoint("CENTER", c, "CENTER")
        local icon = slot:CreateTexture(nil, "ARTWORK")
        icon:SetAllPoints()
        icon:SetTexture(spellIcon(CC_ID) or 136170)
        local label = slot:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
        label:SetPoint("TOP", slot, "BOTTOM", 0, -4)
        label:SetTextColor(0.55, 0.85, 1)
        label:SetText(CC_LABEL)
        local ag = icon:CreateAnimationGroup()
        ag:SetLooping("BOUNCE")
        local a = ag:CreateAnimation("Alpha")
        a:SetFromAlpha(1)
        a:SetToAlpha(0.45)
        a:SetDuration(0.5)
        if slot.AddAuraShownAnimation then slot:AddAuraShownAnimation(ag) end -- Blizzard plays it while shown
        -- countdown on the icon, if this client supports it
        if slot.SetDurationText and C_DurationUtil and C_DurationUtil.CreateDurationTextBinding then
          pcall(function()
            local fs = slot:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
            fs:SetPoint("CENTER")
            local binding = C_DurationUtil.CreateDurationTextBinding()
            binding:SetFontString(fs)
            slot:SetDurationText(fs, { binding = binding })
          end)
        end
      end,
    })
    if not added then return end
    pcall(c.SetUnit, c, "player")
    pcall(c.SetEnabled, c, true)
    c:Show()
    ccContainer = c
  end

  -- tell the container about the IDs we know now (after learning a new one)
  local function refreshCCContainerFilter()
    if not ccContainer then return end
    local filters = { includeSpellIDs = CC_CONTAINER_IDS }
    if ccContainer.SetAuraSlotCandidateFilters then
      pcall(ccContainer.SetAuraSlotCandidateFilters, ccContainer, "clearcasting", filters)
    end
    pcall(ccContainer.SetUnit, ccContainer, "player") -- nudge it to re-check
  end

  -- When the game does let us read buffs, remember Clearcasting's real spell ID
  -- (in case Forever's differs), so the container knows it from next login.
  local function learnCCSpellID()
    if not db then return end
    local c = NS.playerAuras()
    if c.hidden then return end
    for _, a in ipairs(c.list) do
      local name, id = a.name, a.id
      if (name == CC_NAME or name == "Clearcasting") and id and not CC_CONTAINER_IDS[id] then
        db.ccSeenIDs = db.ccSeenIDs or {}
        db.ccSeenIDs[id] = true
        CC_CONTAINER_IDS[id] = true
        CC_IDS[id] = true
        refreshCCContainerFilter()
        print("|cff66c8ffNags|r |cffffd100Thorns:|r learned Clearcasting's spell ID (" .. id .. "). If the icon doesn't show yet, /reload once.")
      end
    end
  end

  local ccEvents = CreateFrame("Frame")
  ccEvents:RegisterEvent("PLAYER_ENTERING_WORLD")
  local function ccChanged()
    learnCCSpellID()
    updateCC()
  end
  ccEvents:SetScript("OnEvent", ccChanged)
  NS.OnPlayerAura(ccChanged) -- your buffs changed (Core reads them once for every module)

  local events = CreateFrame("Frame")
  events:RegisterEvent("PLAYER_ENTERING_WORLD")
  events:RegisterEvent("GROUP_ROSTER_UPDATE")
  events:RegisterEvent("PLAYER_ROLES_ASSIGNED")
  events:RegisterEvent("UNIT_AURA")
  events:RegisterEvent("PLAYER_REGEN_DISABLED")
  events:RegisterEvent("PLAYER_REGEN_ENABLED")
  events:SetScript("OnEvent", function(_, event, arg1)
    if event == "PLAYER_REGEN_DISABLED" then
      -- the in-combat stand-in hides the button (or swaps in its plain copy)
    elseif event == "UNIT_AURA" then
      -- only the tanks' buffs matter, and the forms of anyone who might be tanking
      if watch[arg1] then formsChanged = true end
      if watch[arg1] or (tankList and isListed(arg1)) then queueUpdate() end
    else
      -- group, roles or zone changed: work the tanks out again
      if event ~= "PLAYER_REGEN_ENABLED" then tankList = nil end
      queueUpdate()
    end
  end)

  -------------------------------------------------------------------------------
  -- /thorns
  -------------------------------------------------------------------------------

  local say = NS.sayer("Thorns")

  local function status()
    local lines = {}
    lines[#lines + 1] = "Reminders " .. (ctx.IsEnabled() and "on" or "off") .. ", sound " .. ((db.sound ~= false) and "on" or "off") .. "."
    lines[#lines + 1] = db.tank and ("Tank set by hand: " .. db.tank) or "Tank: worked out from Main Tank, roles and forms."
    if not IsInGroup() then
      lines[#lines + 1] = "You're not in a group."
    else
      local tanks = {}
      for _, unit in ipairs(groupUnits()) do
        if isTank(unit) then
          local has = findBuff(unit, THORNS_IDS, THORNS_NAMES)
          local state = (has == true and "has Thorns") or (has == false and "no Thorns") or "can't see their buffs"
          if plain(UnitIsVisible(unit)) ~= true and not UnitIsUnit(unit, "player") then state = state .. " (too far to see)" end
          if has == nil then
            local t = lastCast[unitName(unit) or ""]
            state = state .. (t and string.format(", your Thorns cast %d min ago", math.floor((time() - t) / 60)) or ", you haven't cast Thorns on them")
          end
          local r = inThornsRange(unit)
          state = state .. ((r == true and ", in range") or (r == false and ", out of range") or ", range unknown")
          tanks[#tanks + 1] = (unitName(unit) or unit) .. " (" .. state .. ")"
        end
      end
      lines[#lines + 1] = (#tanks > 0) and ("Tanks found: " .. table.concat(tanks, ", ")) or "No tank found in your group."
    end
    if aurasSecret() then lines[#lines + 1] = "Buff data is hidden from addons right now." end
    local has, _, via = clearcasting()
    lines[#lines + 1] = "Clearcasting alert " .. (ccCtx.IsEnabled() and "on" or "off") .. ", sound " .. ((db.oocSound ~= false) and "on" or "off")
      .. ". Clearcasting right now: " .. ((has == true and "yes") or (has == false and "no") or "can't tell") .. " (" .. via .. ")."
    lines[#lines + 1] = ccContainer and "Clearcasting icon: Blizzard aura container (shows in combat; sound only when buffs are readable)."
      or (HAS_AURA_CONTAINERS and "Clearcasting icon: aura container failed to set up, using addon-only alert.")
      or "Clearcasting icon: addon-only alert (no aura containers on this client)."
    for _, l in ipairs(lines) do say(l) end
  end

  SLASH_THORNSNAG1 = "/thorns"
  SLASH_THORNSNAG2 = "/thornsnag"
  SlashCmdList["THORNSNAG"] = function(msg)
    if not db then return end
    local cmd, arg = (msg or ""):lower():match("^%s*(%S*)%s*(%S*)")
    if cmd == "ooc" or cmd == "cc" then
      if arg == "sound" then
        db.oocSound = (db.oocSound == false)
        say("Clearcasting sound " .. (db.oocSound and "on" or "off") .. ".")
      elseif arg == "move" then
        if moveCC() then say("Drag the Clearcasting icon where you want it, then type /thorns ooc move again to lock it.")
        else say("Clearcasting icon locked.") end
      elseif arg == "test" then
        testCC()
        say("Showing the Clearcasting alert for 5 seconds.")
      elseif arg == "reset" then
        db.ccPoint = nil
        placeCC()
        say("Clearcasting icon moved back to its starting spot.")
      elseif arg == "debug" then
        say("In combat: " .. tostring(InCombatLockdown()) .. ". Buff data hidden: " .. tostring(aurasSecret()) .. ".")
        local ids = {}
        for id in pairs(CC_CONTAINER_IDS) do ids[#ids + 1] = tostring(id) end
        say("Aura container: " .. (ccContainer and ("set up, shown=" .. tostring(ccContainer:IsShown())) or "not set up")
          .. ". Watching spell IDs: " .. table.concat(ids, ", "))
        say("Your buffs right now:")
        local any = false
        if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
          for i = 1, 40 do
            local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
            if not ok or not a then break end
            any = true
            print("   " .. show(a.name) .. "  (spell ID " .. show(a.spellId) .. ")")
          end
        end
        if not any then print("   (none, or the game won't list them)") end
        learnCCSpellID()
      elseif arg == "on" or arg == "off" then
        ccCtx.SetEnabled(arg == "on")
        say("Clearcasting alert " .. arg .. ".")
        updateCC()
      else
        say("Clearcasting alert is " .. (ccCtx.IsEnabled() and "ON" or "OFF") .. ", sound " .. ((db.oocSound ~= false) and "on" or "off") .. ".")
        say("/thorns ooc on|off   /thorns ooc test   /thorns ooc move   /thorns ooc sound   /thorns ooc reset   /thorns ooc debug")
      end
      return
    elseif cmd == "tank" then
      tankList = nil
      local name = UnitExists("target") and unitName("target") or nil
      if name then
        db.tank = name
        say("Tank set to " .. name .. ". Type /thorns tank with no target to go back to automatic.")
      else
        db.tank = nil
        say("Tank cleared. Going by roles and forms again.")
      end
    elseif cmd == "castdebug" then
      db.castDebug = not db.castDebug or nil
      say("Cast logging " .. (db.castDebug and "on: cast Thorns once and paste the green lines." or "off."))
      return
    elseif cmd == "sound" then
      db.sound = (db.sound == false)
      say("Sound " .. (db.sound and "on" or "off") .. ".")
    elseif cmd == "on" or cmd == "off" then
      ctx.SetEnabled(cmd == "on")
      say("Reminders " .. cmd .. ".")
    elseif cmd == "reset" then
      db.point = nil
      placeButton()
      say("Button moved back to the middle of the screen.")
    elseif cmd == "debug" then
      if not IsInGroup() then say("Join a group first.") return end
      for _, unit in ipairs(groupUnits()) do
        if not UnitIsUnit(unit, "player") then
          local tank = isTank(unit) and " (tank)" or ""
          say((unitName(unit) or unit) .. tank .. ":")
          for _, r in ipairs(rangeChecks(unit)) do
            local a = (r[2] == true and "in range") or (r[2] == false and "OUT of range") or "no answer"
            print("   " .. r[1] .. ": " .. a .. "  [" .. tostring(r[3]) .. "]")
          end
          local final, by = inThornsRange(unit)
          print("   => " .. ((final == true and "in range") or (final == false and "out of range") or "unknown") .. (by and (" (from " .. by .. ")") or ""))
        end
      end
      say("In combat right now: " .. tostring(InCombatLockdown()))
      return
    elseif cmd == "help" then
      say("/thorns - status   /thorns tank - set your target as the tank (no target: automatic)")
      say("/thorns sound - sound on/off   /thorns on|off - reminders   /thorns reset - move the button back")
      say("/thorns ooc - Clearcasting alert status   /thorns ooc on|off|test|move|sound|reset")
      return
    else
      status()
      say("Type /thorns help for commands.")
      return
    end
    queueUpdate()
  end

  -- carried-over setting: Clearcasting alert was switched off in ThornsNag
  if db.ooc == false and not db.oocMoved then ccCtx.SetEnabled(false) end
  db.oocMoved = true

  placeButton()

  -- options page: Sound box, Test, Unlock (shift-drag while shown), Reset position
  ctx.soundKey = "sound"
  ctx.Test = function() return NS.HoldButton(ctx, btn, label, THORNS .. " (test)", 5, queueUpdate) end
  ctx.Unlock = function(on)
    if on then NS.HoldButton(ctx, btn, label, THORNS .. " (test)", nil, queueUpdate)
    elseif ctx.release then ctx.release() end
  end
  ctx.Reset = function() db.point = nil; placeButton() end
  placeCC()
  buildCCContainer()
  updateCC()
  NS.Every(ctx, function() if not pending then update() end end) -- Core's shared 1 s timer; catches range changes and Thorns running low
  ctx.OnChange(queueUpdate)
  ccCtx.OnChange(updateCC)

  -- options page, Clearcasting row: Sound box, Test, Unlock (drag), Reset position
  ccCtx.soundKey = "oocSound"
  ccCtx.Test = testCC
  ccCtx.Unlock = function(on) if (on and true or false) ~= ccMoving then moveCC() end end
  ccCtx.Reset = function() db.ccPoint = nil; placeCC() end

end)
