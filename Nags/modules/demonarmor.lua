local _, NS = ...

NS.Register("demonarmor", {
  title = "Demon Skin / Demon Armor reminder",
  desc = "No Demon Skin or Demon Armor up (or under a minute left): a button that casts Demon Skin, or Demon Armor once you know it. Tick In combat to also see it (not clickable) in fights. /demonskin",
  class = "WARLOCK",
}, function(ctx)
  -- Warlock armor reminder: when you have no Demon Skin / Demon Armor (or Fel
  -- Armor, where the game has it) up, or it has less than a minute left, shows a
  -- button that casts Demon Armor (Demon Skin before you learn it) and plays a
  -- sound once. Same secure-button pattern as the Aspect reminder.

  -- (class check: done by the core, this module only runs on a warlock)

  local plain, spellName, spellIcon = NS.plain, NS.spellName, NS.spellIcon

  local SKIN_RANKS  = { 687, 696 }
  local ARMOR_RANKS = { 706, 1086, 11733, 11734, 11735, 27260, 47793, 47889 }
  local FEL_RANKS   = { 28176, 28189, 47892, 47893 }

  local SKIN  = spellName(687) or "Demon Skin"
  local ARMOR = spellName(706) or "Demon Armor"
  local FEL   = spellName(28176) or "Fel Armor"

  local ARMOR_IDS, ARMOR_NAMES = {}, { [SKIN] = true, [ARMOR] = true, [FEL] = true }
  for _, list in ipairs({ SKIN_RANKS, ARMOR_RANKS, FEL_RANKS }) do
    for _, id in ipairs(list) do
      ARMOR_IDS[id] = true
      local n = spellName(id)
      if n then ARMOR_NAMES[n] = true end
    end
  end

  local REFRESH = 60 -- remind again when the armor has less than this many seconds left

  -- true, expirationTime: up / false: none / nil: can't tell (buffs hidden)
  local function armorBuff()
    return NS.hasPlayerBuff(ARMOR_IDS, ARMOR_NAMES)
  end

  local function knowsAny(ids)
    if not IsPlayerSpell then return nil end
    for _, id in ipairs(ids) do
      if IsPlayerSpell(id) then return true end
    end
    return false
  end

  -- the armor to cast: Demon Armor once you have it, Demon Skin before that
  local function bestArmor()
    if knowsAny(ARMOR_RANKS) ~= false then return ARMOR, 706 end -- known, or can't check: assume yes
    if knowsAny(SKIN_RANKS) then return SKIN, 687 end
    return nil
  end

  local function quietNow()
    if plain(UnitIsDeadOrGhost("player")) then return true end
    if plain(UnitOnTaxi("player")) then return true end
    if plain(IsMounted()) then return true end
    if UnitHasVehicleUI and plain(UnitHasVehicleUI("player")) then return true end
    return false
  end

  local db = ctx.db

  -------------------------------------------------------------------------------
  -- The button (secure, so clicking it can cast the armor)
  -------------------------------------------------------------------------------

  local btn = CreateFrame("Button", "NagsDemonArmorButton", UIParent, "SecureActionButtonTemplate")
  btn:SetSize(52, 52)
  btn:SetFrameStrata("HIGH")
  btn:RegisterForClicks("AnyUp", "AnyDown")
  btn:SetAttribute("type", "spell")
  btn:Hide()

  local icon = btn:CreateTexture(nil, "ARTWORK")
  icon:SetAllPoints()
  btn:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")

  local label = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  local stand = NS.CombatStandIn(ctx, btn, icon, label) -- plain copy for in combat (Core)
  label:SetPoint("TOP", btn, "BOTTOM", 0, -4)

  local spell = ARMOR
  -- point the button at the best armor you know (only out of combat: secure attributes lock in fights)
  local function setSpell()
    if InCombatLockdown() then return end
    local name, id = bestArmor()
    spell = name or ARMOR
    btn:SetAttribute("spell", spell)
    icon:SetTexture(spellIcon(id or 706) or 136185)
  end
  setSpell()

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
    GameTooltip:AddLine("Nags: Demon Armor")
    GameTooltip:AddLine("Click to cast " .. spell .. ".", 1, 1, 1)
    GameTooltip:AddLine("Shift-drag to move.", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

  local function placeButton()
    if InCombatLockdown() then return end
    btn:ClearAllPoints()
    local pt = db.point
    if pt then btn:SetPoint(pt[1], UIParent, pt[2], pt[3], pt[4])
    else btn:SetPoint("CENTER", UIParent, "CENTER", 0, 120) end -- same spot as the hunter's Aspect button
  end

  -------------------------------------------------------------------------------
  -- Updating
  -------------------------------------------------------------------------------

  local alerted = false
  local missingSince -- the "no armor" reading must hold a moment (loading screens)
  local CONFIRM = 1.5

  -- "missing", "low" or nil (fine, or can't tell)
  local function need()
    local has, expires = armorBuff()
    if has == false then return "missing" end
    if has and type(expires) == "number" and expires > 0 and expires - GetTime() < REFRESH then return "low" end
    return nil
  end

  local function update()
    if ctx.testing then return end -- held up by Test / Unlock on the options page
    if not db or (InCombatLockdown() and not ctx.CombatShow()) then return end
    local why = ctx.Allowed() and not quietNow() and bestArmor() and need() or nil
    if why then
      missingSince = missingSince or GetTime()
      if GetTime() - missingSince < CONFIRM then why = nil end
    else
      missingSince = nil
    end
    if why then
      label:SetText(why == "low" and (spell .. " running low!") or ("No " .. spell .. "!"))
      stand.Show()
      if not alerted and db.sound ~= false then
        PlaySound((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959)
      end
      alerted = true
    else
      local fine = armorBuff() == true and need() == nil
      stand.Hide(fine or quietNow() or not ctx.Allowed())
      if fine then alerted = false end -- replay the sound next time it drops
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
  events:RegisterEvent("PLAYER_REGEN_DISABLED")
  events:RegisterEvent("PLAYER_REGEN_ENABLED")
  events:RegisterEvent("SPELLS_CHANGED")
  NS.OnPlayerAura(queueUpdate) -- your buffs changed (Core reads them once for every module)
  events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_DISABLED" then
      -- the in-combat stand-in hides the button (or swaps in its plain copy)
      return
    end
    if event == "SPELLS_CHANGED" or event == "PLAYER_REGEN_ENABLED" or event == "PLAYER_ENTERING_WORLD" then
      setSpell() -- learned Demon Armor, or a change that was held back in combat
    end
    queueUpdate()
  end)

  -------------------------------------------------------------------------------
  -- /demonarmor
  -------------------------------------------------------------------------------

  local say = NS.sayer("Demon Armor")

  SLASH_NAGSDEMONARMOR1 = "/demonarmor"
  SLASH_NAGSDEMONARMOR2 = "/demonskin"
  SLASH_NAGSDEMONARMOR3 = "/danag"
  SlashCmdList["NAGSDEMONARMOR"] = function(msg)
    if not db then return end
    local cmd = (msg or ""):lower():match("^%s*(%S*)")
    if cmd == "on" or cmd == "off" then
      ctx.SetEnabled(cmd == "on")
      say("Reminder " .. cmd .. ".")
    elseif cmd == "sound" then
      db.sound = (db.sound == false)
      say("Sound " .. (db.sound and "on" or "off") .. ".")
    elseif cmd == "reset" then
      db.point = nil
      placeButton()
      say("Button moved back to its starting spot.")
    else
      local has, expires = armorBuff()
      local state = (has == true and "yes") or (has == false and "no") or "can't tell (buffs hidden)"
      if has and type(expires) == "number" and expires > 0 then
        local left = math.max(0, expires - GetTime())
        state = state .. (left < 120 and string.format(" (%d sec left)", math.ceil(left))
          or string.format(" (%d min left)", math.ceil(left / 60)))
      end
      say("Reminder " .. (ctx.IsEnabled() and "on" or "off") .. ", sound " .. ((db.sound ~= false) and "on" or "off")
        .. ". Armor up right now: " .. state .. ". Button casts: " .. spell .. ".")
      say("/demonskin on|off   /demonskin sound   /demonskin reset   (shift-drag the button to move it)")
    end
    queueUpdate()
  end

  placeButton()

  -- options page: Sound box, Test, Unlock (shift-drag while shown), Reset position
  ctx.soundKey = "sound"
  ctx.Test = function() return NS.HoldButton(ctx, btn, label, "Demon Armor (test)", 5, queueUpdate) end
  ctx.Unlock = function(on)
    if on then NS.HoldButton(ctx, btn, label, "Demon Armor (test)", nil, queueUpdate)
    elseif ctx.release then ctx.release() end
  end
  ctx.Reset = function() db.point = nil; placeButton() end
  NS.Every(ctx, function() if not pending then update() end end) -- Core's shared 1 s timer; armor running low fires no event; also finishes the CONFIRM wait
  ctx.OnChange(queueUpdate)

end)
