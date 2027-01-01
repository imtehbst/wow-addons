local _, NS = ...

NS.Register("paladin", {
  title = "Paladin reminder",
  desc = "On your own paladin: a button that comes up when Righteous Fury, your aura or a blessing is missing, and casts it when you click. /palnag",
  class = "PALADIN",
  subs = {
    { key = "paladin_rf", title = "   Righteous Fury", note = "part of the Paladin reminder",
      desc = "Left out while your group role is Healer or Damage. Untick a zone if you don't tank there." },
    { key = "paladin_aura", title = "   Aura", note = "part of the Paladin reminder",
      desc = "Casts the aura you last had on (Devotion Aura to start with)." },
    { key = "paladin_blessing", title = "   Blessing", note = "part of the Paladin reminder",
      desc = "Any blessing on you counts, from anyone. Casts the one you last put on yourself (Might to start with)." },
  },
}, function(ctx)
  -- One button for all three: it names everything that's missing and casts the first,
  -- then moves on to the next, so up to three clicks and you're buffed.
  -- Same secure-button pattern as the Demon Skin reminder: out of combat only, unless
  -- "In combat" is ticked (a plain copy). While this covers you, the Righteous Fury and
  -- aura boxes leave you out; in combat they still speak up as before.

  -- (class check: done by the core, this module only runs on a paladin)

  local plain, spellName, spellIcon = NS.plain, NS.spellName, NS.spellIcon
  local db = ctx.db
  local REFRESH = 60 -- also remind when less than this many seconds are left

  local function sub(key)
    for _, s in ipairs(ctx.info.subs) do if s.key == key then return s.ctx end end
  end

  -- every rank of each blessing, then its Greater version (which counts as the same one:
  -- the button casts the normal blessing, no Symbol of Kings needed)
  local BLESSINGS = {
    { 19740, 19834, 19835, 19836, 19837, 19838, 25291, 25782, 25916 }, -- Might
    { 19742, 19850, 19852, 19853, 19854, 25290, 25894, 25918 },        -- Wisdom
    { 20217, 25898 },                                                  -- Kings
    { 1038, 25895 },                                                   -- Salvation
    { 19977, 19978, 19979, 25890 },                                    -- Light
    { 20911, 20912, 20913, 20914, 25899 },                             -- Sanctuary
  }

  local function index(kinds) -- spell ID / name -> the first rank's ID
    local t = {}
    for _, ids in ipairs(kinds) do
      for _, id in ipairs(ids) do
        t[id] = ids[1]
        local n = spellName(id)
        if n then t[n] = ids[1] end
      end
    end
    return t
  end
  local BLESSING_OF, AURA_OF = index(BLESSINGS), index(NS.PALADIN_AURAS)

  local function knows(ids)
    if not IsPlayerSpell then return true end -- can't check: assume yes
    for _, id in ipairs(ids) do if IsPlayerSpell(id) then return true end end
    return false
  end

  -- the one you used last if you still know it, else the first you know
  local function pick(kinds, last)
    local first
    for _, ids in ipairs(kinds) do
      if knows(ids) then
        if ids[1] == last then return last end
        first = first or ids[1]
      end
    end
    return first
  end

  local RF_IDS, RF_NAMES = { [25780] = true }, { [spellName(25780) or "Righteous Fury"] = true }

  -- Protection, Freedom and Sacrifice are short: they don't count as being blessed
  local SHORT = {}
  for _, id in ipairs({ 1022, 5599, 10278, 1044, 6940, 20729 }) do
    SHORT[id] = true
    local n = spellName(id)
    if n then SHORT[n] = true end
  end
  local function isBlessing(a)
    if (a.id and BLESSING_OF[a.id]) or (a.name and BLESSING_OF[a.name]) then return true end
    if (a.id and SHORT[a.id]) or not a.name or SHORT[a.name] then return false end
    if not (a.name:find("^Blessing of") or a.name:find("^Greater Blessing of")) then return false end
    if not a.source then return true end -- one Forever might add, from who knows whom
    local ok, _, class = pcall(UnitClass, a.source)
    return not ok or plain(class) == nil or plain(class) == "PALADIN" -- not some shrine's "Blessing of ..."
  end

  -- the longest-lasting blessing on you decides: one running out doesn't matter while another is up
  local function blessed()
    local c = NS.playerAuras()
    if c.hidden then return nil end
    local best
    for _, a in ipairs(c.list) do
      if isBlessing(a) then
        local e = type(a.expires) == "number" and a.expires > 0 and a.expires or math.huge -- no timer: it just stays
        best = math.max(best or 0, e)
      end
    end
    if best then return true, best end
    if c.unknown then return nil end
    return false
  end

  -- your group role is healer or damage: Righteous Fury would only pull threat onto you
  local function notTanking()
    if not UnitGroupRolesAssigned then return false end
    local ok, role = pcall(UnitGroupRolesAssigned, "player")
    role = ok and plain(role) or nil
    return role == "HEALER" or role == "DAMAGER"
  end

  -- has() -> true, expirationTime / false / nil when it can't tell;  spell() -> ID to cast, nil if you know none;
  -- skip() -> true while it isn't your job
  local PARTS = {
    { ctx = sub("paladin_rf"), short = "Righteous Fury", skip = notTanking,
      has = function() return NS.hasPlayerBuff(RF_IDS, RF_NAMES) end,
      spell = function() return knows({ 25780 }) and 25780 or nil end },
    { ctx = sub("paladin_aura"), short = "aura",
      has = function() return NS.hasPaladinAura("player") end,
      spell = function() return pick(NS.PALADIN_AURAS, db.aura) end },
    { ctx = sub("paladin_blessing"), short = "blessing",
      has = blessed,
      spell = function() return pick(BLESSINGS, db.blessing) end },
  }

  -- remember which aura and blessing you use, so the button casts those
  local function learn()
    for _, a in ipairs(NS.playerAuras().list) do
      if a.source and plain(UnitIsUnit(a.source, "player")) then
        db.aura = AURA_OF[a.id] or AURA_OF[a.name] or db.aura
        db.blessing = BLESSING_OF[a.id] or BLESSING_OF[a.name] or db.blessing
      end
    end
  end

  local function quietNow()
    if plain(UnitIsDeadOrGhost("player")) then return true end
    if plain(UnitOnTaxi("player")) then return true end
    if plain(IsMounted()) then return true end
    if UnitHasVehicleUI and plain(UnitHasVehicleUI("player")) then return true end
    return false
  end

  -- the group warnings ask this before naming you ("rf" or "aura"): yes while the button
  -- does that job, and where you've unticked that part (you don't want to hear about it).
  -- Not while your role makes the button skip it: if you're the tank set by hand, the box has to speak up
  function NS.ownPaladinCovered(what)
    local part = PARTS[what == "rf" and 1 or 2]
    if not ctx.Allowed() then return false end
    if not part.ctx.Allowed() then return true end
    if part.skip and part.skip() then return false end
    return not InCombatLockdown() or ctx.CombatShow()
  end

  -------------------------------------------------------------------------------
  -- The button (secure, so clicking it can cast)
  -------------------------------------------------------------------------------

  local btn = CreateFrame("Button", "NagsPaladinButton", UIParent, "SecureActionButtonTemplate")
  btn:SetSize(52, 52)
  btn:SetFrameStrata("HIGH")
  btn:RegisterForClicks("AnyUp", "AnyDown")
  btn:SetAttribute("type", "spell")
  btn:SetAttribute("unit", "player") -- a blessing goes on you, not your target
  btn:Hide()

  local icon = btn:CreateTexture(nil, "ARTWORK")
  icon:SetAllPoints()
  icon:SetTexture(spellIcon(25780) or 135962)
  btn:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")

  local label = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  local stand = NS.CombatStandIn(ctx, btn, icon, label) -- plain copy for in combat (Core)
  label:SetPoint("TOP", btn, "BOTTOM", 0, -4)

  local casts -- name of the spell the button casts now
  local function setSpell(id)
    icon:SetTexture(spellIcon(id) or 135962)
    if InCombatLockdown() then return end -- locked in fights
    local name = spellName(id)
    if name and name ~= casts then
      casts = name
      btn:SetAttribute("spell", name)
    end
  end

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
    GameTooltip:AddLine("Nags: Paladin")
    if casts then GameTooltip:AddLine("Click to cast " .. casts .. ".", 1, 1, 1) end
    GameTooltip:AddLine("Shift-drag to move.", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

  local function placeButton()
    if InCombatLockdown() then return end
    btn:ClearAllPoints()
    local pt = db.point
    if pt then btn:SetPoint(pt[1], UIParent, pt[2], pt[3], pt[4])
    else btn:SetPoint("CENTER", UIParent, "CENTER", 0, 120) end -- same spot as the other classes' buttons
  end

  -------------------------------------------------------------------------------
  -- Updating
  -------------------------------------------------------------------------------

  local CONFIRM = 1.5 -- "missing" must hold a moment (loading screens, swapping auras)

  local function update()
    if ctx.testing then return end -- held up by Test / Unlock on the options page
    if InCombatLockdown() and not ctx.CombatShow() then return end
    learn()
    local now, quiet = GetTime(), quietNow() or not ctx.Allowed()
    local first, firstLow, gone, low, ring, unsure = nil, nil, {}, {}, false, false
    for _, p in ipairs(PARTS) do
      local id = not quiet and p.ctx.Allowed() and not (p.skip and p.skip()) and p.spell()
      local has, expires
      if id then has, expires = p.has() end
      local running = has and type(expires) == "number" and expires > 0 and expires - now < REFRESH
      if id and (has == false or running) then
        p.since = p.since or now
        if now - p.since >= CONFIRM then
          if running then firstLow = firstLow or id else first = first or id end -- missing goes before running low
          p.shown = true
          local list = running and low or gone
          list[#list + 1] = p.short
          if not p.alerted then ring = true; p.alerted = true end
        end
      else
        p.since = nil
        if has then p.alerted = nil end -- replay the sound next time it drops
        -- in a fight, "can't tell" keeps the copy up only for something it was already naming
        if not id or has or not InCombatLockdown() then p.shown = nil
        elseif p.shown then unsure = true end
      end
    end
    first = first or firstLow
    if first then
      setSpell(first)
      local lines = {}
      if #gone > 0 then lines[1] = "No " .. table.concat(gone, ", ") .. "!" end
      if #low > 0 then lines[#lines + 1] = "Running low: " .. table.concat(low, ", ") end
      label:SetText(table.concat(lines, "\n"))
      stand.Show()
      if ring and db.sound ~= false then PlaySound((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959) end
    else
      stand.Hide(not unsure)
    end
  end

  local pending = false
  local function queueUpdate()
    if pending then return end
    pending = true
    C_Timer.After(0.3, function() pending = false; update() end)
  end

  NS.OnPlayerAura(queueUpdate) -- your buffs changed (Core reads them once for every module)
  NS.Every(ctx, function() if not pending then update() end end) -- Core's shared 1 s timer: mounts, death, running low

  -------------------------------------------------------------------------------
  -- /palnag
  -------------------------------------------------------------------------------

  local say = NS.sayer("Paladin")

  SLASH_NAGSPALADIN1 = "/palnag"
  SlashCmdList["NAGSPALADIN"] = function(msg)
    local cmd = (msg or ""):lower():match("^%s*(%S*)")
    local part = ({ rf = PARTS[1], aura = PARTS[2], blessing = PARTS[3] })[cmd]
    if cmd == "on" or cmd == "off" then
      ctx.SetEnabled(cmd == "on")
      say("Reminder " .. cmd .. ".")
    elseif part then
      part.ctx.SetEnabled(not part.ctx.IsEnabled())
      say(part.short .. " reminder " .. (part.ctx.IsEnabled() and "on" or "off") .. ".")
    elseif cmd == "sound" then
      db.sound = (db.sound == false)
      say("Sound " .. (db.sound and "on" or "off") .. ".")
    elseif cmd == "reset" then
      ctx.Reset()
      say("Button moved back to its starting spot.")
    else
      say("Reminder " .. (ctx.IsEnabled() and "on" or "off") .. ", sound " .. ((db.sound ~= false) and "on" or "off") .. ".")
      for _, p in ipairs(PARTS) do
        local id, has = p.spell(), p.has()
        local skipped = id and p.skip and p.skip()
        say(p.short .. ": " .. (not p.ctx.IsEnabled() and "reminder off" or not id and "not learned yet"
          or skipped and "left out, your group role is healer or damage"
          or (has and "up") or (has == false and "missing") or "can't tell (buffs hidden, or it's another paladin's)")
          .. (id and not skipped and (". Button casts " .. (spellName(id) or "?")) or "") .. ".")
      end
      say("/palnag on|off   /palnag rf|aura|blessing   /palnag sound   /palnag reset   (shift-drag the button to move it)")
    end
    queueUpdate()
  end

  placeButton()

  -- options page: Sound box, Test, Unlock (shift-drag while shown), Reset position
  ctx.soundKey = "sound"
  ctx.Test = function() return NS.HoldButton(ctx, btn, label, "Paladin (test)", 5, queueUpdate) end
  ctx.Unlock = function(on)
    if on then NS.HoldButton(ctx, btn, label, "Paladin (test)", nil, queueUpdate)
    elseif ctx.release then ctx.release() end
  end
  ctx.Reset = function() db.point = nil; placeButton() end
  ctx.OnChange(queueUpdate)
  for _, p in ipairs(PARTS) do p.ctx.OnChange(queueUpdate) end
end)
