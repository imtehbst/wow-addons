-- ThornsNag: when you're in a group and the tank doesn't have Thorns (or it is
-- about to run out), shows a Thorns button with the tank's name and plays a
-- sound once. Click the button to cast Thorns on the tank. Hidden in combat.
--
-- Who counts as the tank, first match wins:
--   1. the player you set with /thorns tank
--   2. anyone whose group role is Tank
--   3. anyone in Bear / Dire Bear Form, Defensive Stance or Righteous Fury
--      (only when they have no role set at all)
--
-- Forever runs on the modern client: unit and aura data can be "secret" (hidden
-- from addons) at times. When it is, ThornsNag simply doesn't remind you.

local _, playerClass = UnitClass("player")
if playerClass ~= "DRUID" then return end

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

local db -- ThornsNagDB, set on ADDON_LOADED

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

local function isTank(unit)
  local name = unitName(unit)
  if db.tank and name == db.tank then return true end
  if UnitGroupRolesAssigned then
    local ok, role = pcall(UnitGroupRolesAssigned, unit)
    role = ok and plain(role) or nil
    if role == "TANK" then return true end
    if role == "HEALER" or role == "DAMAGER" then return false end
  end
  return findBuff(unit, TANK_IDS, TANK_NAMES) == true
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
local lastCast = {}  -- tank name -> GetTime() of your last Thorns on them
local sentTo = {}    -- cast GUID -> target name, between SENT and SUCCEEDED
local buttonUnit     -- who the Thorns button last pointed at

local function isThornsSpell(spellID)
  spellID = plain(spellID)
  if spellID and THORNS_IDS[spellID] then return true end
  local n = spellID and spellName(spellID)
  return n ~= nil and THORNS_NAMES[n] == true
end

local casts = CreateFrame("Frame")
casts:RegisterUnitEvent("UNIT_SPELLCAST_SENT", "player")
casts:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
casts:SetScript("OnEvent", function(_, event, _, a2, a3, a4)
  if event == "UNIT_SPELLCAST_SENT" then
    -- (unit, targetName, castGUID, spellID)
    local target, guid = plain(a2), plain(a3)
    if guid and isThornsSpell(a4) then sentTo[guid] = target end
  else
    -- (unit, castGUID, spellID)
    local guid = plain(a2)
    if not isThornsSpell(a3) then return end
    local target = guid and sentTo[guid]
    if guid then sentTo[guid] = nil end
    if not target or target == "" then
      -- fall back to whoever the button was pointing at
      target = buttonUnit and unitName(buttonUnit)
    end
    if target then
      lastCast[(target:match("^([^%-]+)"))] = GetTime() -- drop any "-Realm"
    end
  end
end)

-- "missing", "low" or nil, from your own casts only
local function fromOwnCasts(name)
  local t = name and lastCast[name]
  if not t then return "missing" end
  local left = THORNS_DURATION - (GetTime() - t)
  if left <= 0 then lastCast[name] = nil return "missing" end
  if left < REFRESH then return "low" end
  return nil
end

-- the first tank in the group who needs Thorns, plus "missing" / "low" /
-- "guess" (buffs hidden, going by your own casts), or nil
local function tankNeedingThorns()
  for _, unit in ipairs(groupUnits()) do
    local name = unitName(unit)
    if name and plain(UnitIsDeadOrGhost(unit)) then lastCast[name] = nil end -- buffs drop on death
    if reachable(unit) and isTank(unit) then
      local has, expires = findBuff(unit, THORNS_IDS, THORNS_NAMES)
      if has == false then return unit, "missing" end
      if has and expires and expires > 0 and expires - GetTime() < REFRESH then return unit, "low" end
      if has == nil then
        local why = fromOwnCasts(name)
        if why == "missing" then return unit, "guess" end
        if why == "low" then return unit, "low" end
      end
    end
  end
  return nil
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
label:SetPoint("TOP", btn, "BOTTOM", 0, -4)

-- Shift-drag to move it
btn:SetMovable(true)
btn:SetClampedToScreen(true)
btn:RegisterForDrag("LeftButton")
btn:SetScript("OnDragStart", function(self)
  if IsShiftKeyDown() and not InCombatLockdown() then self:StartMoving() end
end)
btn:SetScript("OnDragStop", function(self)
  self:StopMovingOrSizing()
  local p, _, rp, x, y = self:GetPoint()
  db.point = { p, rp, x, y }
end)

btn:SetScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  GameTooltip:AddLine("ThornsNag")
  GameTooltip:AddLine("Click to cast " .. THORNS .. " on the tank.", 1, 1, 1)
  GameTooltip:AddLine("Shift-drag to move.", 0.7, 0.7, 0.7)
  GameTooltip:Show()
end)
btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

local function placeButton()
  if InCombatLockdown() then return end
  btn:ClearAllPoints()
  local pt = db.point
  if pt then btn:SetPoint(pt[1], UIParent, pt[2], pt[3], pt[4])
  else btn:SetPoint("CENTER", UIParent, "CENTER", 0, 180) end
end

-------------------------------------------------------------------------------
-- Updating
-------------------------------------------------------------------------------

local alertedFor -- tank we already played the sound for

local function update()
  if not db or InCombatLockdown() then return end
  local unit, why
  if db.enabled ~= false then unit, why = tankNeedingThorns() end
  if unit and inThornsRange(unit) == false then
    -- tank still needs Thorns but is too far away: hide, and don't replay the
    -- sound when they come back in range
    btn:Hide()
    return
  end
  if unit then
    local name = unitName(unit) or "the tank"
    btn:SetAttribute("unit", unit)
    buttonUnit = unit
    if why == "low" then
      label:SetText(THORNS .. " running low on " .. name)
    elseif why == "guess" then
      label:SetText("No " .. THORNS .. " from you on " .. name)
    else
      label:SetText("No " .. THORNS .. " on " .. name)
    end
    btn:Show()
    if db.sound ~= false and alertedFor ~= name then
      PlaySound((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959)
    end
    alertedFor = name
  else
    btn:Hide()
    alertedFor = nil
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

local function isGroupUnit(unit)
  return type(unit) == "string" and (unit == "player" or unit:find("^party%d") or unit:find("^raid%d")) and true or false
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:RegisterEvent("PLAYER_ROLES_ASSIGNED")
events:RegisterEvent("UNIT_AURA")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function(_, event, arg1)
  if event == "ADDON_LOADED" then
    if arg1 ~= "ThornsNag" then return end
    ThornsNagDB = ThornsNagDB or {}
    db = ThornsNagDB
    placeButton()
    C_Timer.NewTicker(1, queueUpdate) -- catches range changes and Thorns running low
  elseif event == "PLAYER_REGEN_DISABLED" then
    -- this fires just before combat lockdown starts, so hiding is still allowed
    btn:Hide()
  elseif event == "UNIT_AURA" then
    if isGroupUnit(arg1) then queueUpdate() end
  else
    queueUpdate()
  end
end)

-------------------------------------------------------------------------------
-- /thorns
-------------------------------------------------------------------------------

local function say(msg) print("|cff7fd34eThornsNag:|r " .. msg) end

local function status()
  local lines = {}
  lines[#lines + 1] = "Reminders " .. ((db.enabled ~= false) and "on" or "off") .. ", sound " .. ((db.sound ~= false) and "on" or "off") .. "."
  lines[#lines + 1] = db.tank and ("Tank set by hand: " .. db.tank) or "Tank: worked out from roles and forms."
  if not IsInGroup() then
    lines[#lines + 1] = "You're not in a group."
  else
    local tanks = {}
    for _, unit in ipairs(groupUnits()) do
      if isTank(unit) then
        local has = findBuff(unit, THORNS_IDS, THORNS_NAMES)
        local state = (has == true and "has Thorns") or (has == false and "no Thorns") or "can't see their buffs"
        if has == nil then
          local t = lastCast[unitName(unit) or ""]
          state = state .. (t and string.format(", your Thorns cast %d min ago", math.floor((GetTime() - t) / 60)) or ", you haven't cast Thorns on them")
        end
        local r = inThornsRange(unit)
        state = state .. ((r == true and ", in range") or (r == false and ", out of range") or ", range unknown")
        tanks[#tanks + 1] = (unitName(unit) or unit) .. " (" .. state .. ")"
      end
    end
    lines[#lines + 1] = (#tanks > 0) and ("Tanks found: " .. table.concat(tanks, ", ")) or "No tank found in your group."
  end
  if aurasSecret() then lines[#lines + 1] = "Buff data is hidden from addons right now." end
  for _, l in ipairs(lines) do say(l) end
end

SLASH_THORNSNAG1 = "/thorns"
SLASH_THORNSNAG2 = "/thornsnag"
SlashCmdList["THORNSNAG"] = function(msg)
  if not db then return end
  local cmd = (msg or ""):lower():match("^%s*(%S*)")
  if cmd == "tank" then
    local name = UnitExists("target") and unitName("target") or nil
    if name then
      db.tank = name
      say("Tank set to " .. name .. ". Type /thorns tank with no target to go back to automatic.")
    else
      db.tank = nil
      say("Tank cleared. Going by roles and forms again.")
    end
  elseif cmd == "sound" then
    db.sound = (db.sound == false)
    say("Sound " .. (db.sound and "on" or "off") .. ".")
  elseif cmd == "on" or cmd == "off" then
    db.enabled = (cmd == "on")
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
    return
  else
    status()
    say("Type /thorns help for commands.")
    return
  end
  queueUpdate()
end
