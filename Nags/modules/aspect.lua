local _, NS = ...

NS.Register("aspect", {
  title = "Aspect reminder",
  desc = "No Aspect up: a button that casts Aspect of the Hawk. Tick In combat to also see it (not clickable) in fights. Was AspectNag (/aspectnag).",
  class = "HUNTER", old = "AspectNag", oldDB = "AspectNagDB",
}, function(ctx)
  -- AspectNag: when you have no Aspect up at all, shows an Aspect of the Hawk
  -- button and plays a sound once. Click it to cast Aspect of the Hawk.
  -- Any other Aspect (Monkey, Cheetah, Pack...) counts as "fine" - no reminder.
  -- Out of combat only: Forever hides your own buffs from addons in combat, and a
  -- secure (clickable) button can't be shown then anyway. Same pattern as ThornsNag.

  -- (class check: done by the core, this module only runs on a hunter)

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

  local HAWK_ID = 13165
  local HAWK = spellName(HAWK_ID) or "Aspect of the Hawk"

  -- Every Aspect (all ranks): Hawk, Monkey, Cheetah, Pack, Beast, Wild, Viper, Dragonhawk
  local ASPECT_IDS = {}
  for _, id in ipairs({ 13165, 14318, 14319, 14320, 14321, 14322, 25296, 27044,
                        13163, 5118, 13159, 13161, 20043, 20190, 27045, 34074, 61846, 61847 }) do
    ASPECT_IDS[id] = true
  end
  local ASPECT_NAMES = {}
  for id in pairs(ASPECT_IDS) do
    local n = spellName(id)
    if n then ASPECT_NAMES[n] = true end
  end

  -- also catches any Aspect Forever adds or renames, as long as it reads "Aspect of ..."
  local function isAspect(name, id)
    if id and ASPECT_IDS[id] then return true end
    if name and (ASPECT_NAMES[name] or name:find("^Aspect of")) then return true end
    return false
  end

  -- true: an Aspect is up / false: none / nil: can't tell (buffs hidden)
  local function hasAspect()
    return (NS.findPlayerBuff(isAspect))
  end

  local function knowsHawk()
    if IsPlayerSpell then
      for _, id in ipairs({ 13165, 14318, 14319, 14320, 14321, 14322, 25296, 27044 }) do
        if IsPlayerSpell(id) then return true end
      end
    end
    -- fallback: if the game can find the spell by name in your spellbook
    if C_Spell and C_Spell.GetSpellInfo then
      local ok, info = pcall(C_Spell.GetSpellInfo, HAWK)
      if ok and type(info) == "table" then return true end
    end
    return not IsPlayerSpell -- can't check at all: assume yes
  end

  -- times you don't need an Aspect
  local function quietNow()
    if plain(UnitIsDeadOrGhost("player")) then return true end
    if plain(UnitOnTaxi("player")) then return true end
    if plain(IsMounted()) then return true end
    if UnitHasVehicleUI and plain(UnitHasVehicleUI("player")) then return true end
    return false
  end

  local db = ctx.db

  -------------------------------------------------------------------------------
  -- The button (secure, so clicking it can cast the Aspect)
  -------------------------------------------------------------------------------

  local btn = CreateFrame("Button", "AspectNagButton", UIParent, "SecureActionButtonTemplate")
  btn:SetSize(52, 52)
  btn:SetFrameStrata("HIGH")
  btn:RegisterForClicks("AnyUp", "AnyDown")
  btn:SetAttribute("type", "spell")
  btn:SetAttribute("spell", HAWK)
  btn:Hide()

  local icon = btn:CreateTexture(nil, "ARTWORK")
  icon:SetAllPoints()
  icon:SetTexture(spellIcon(HAWK_ID) or 136076)
  btn:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")

  local label = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  local stand = NS.CombatStandIn(ctx, btn, icon, label) -- plain copy for in combat (Core)
  label:SetPoint("TOP", btn, "BOTTOM", 0, -4)
  label:SetText("No Aspect up!")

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
    GameTooltip:AddLine("Nags: Aspect")
    GameTooltip:AddLine("Click to cast " .. HAWK .. ".", 1, 1, 1)
    GameTooltip:AddLine("Shift-drag to move.", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

  local function placeButton()
    if InCombatLockdown() then return end
    btn:ClearAllPoints()
    local pt = db.point
    if pt then btn:SetPoint(pt[1], UIParent, pt[2], pt[3], pt[4])
    else btn:SetPoint("CENTER", UIParent, "CENTER", 0, 120) end -- a bit below ThornsNag's spot
  end

  -------------------------------------------------------------------------------
  -- Updating
  -------------------------------------------------------------------------------

  local alerted = false
  local missingSince -- the "no Aspect" reading must hold a moment (loading screens)
  local CONFIRM = 1.5

  local function update()
    if ctx.testing then return end -- held up by Test / Unlock on the options page
    if not db or (InCombatLockdown() and not ctx.CombatShow()) then return end
    local need = ctx.Allowed() and not quietNow() and knowsHawk() and hasAspect() == false
    if need then
      missingSince = missingSince or GetTime()
      if GetTime() - missingSince < CONFIRM then need = false end
    else
      missingSince = nil
    end
    if need then
      stand.Show()
      if not alerted and db.sound ~= false then
        PlaySound((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959)
      end
      alerted = true
    else
      stand.Hide(hasAspect() == true or quietNow() or not ctx.Allowed())
      if hasAspect() == true then alerted = false end -- replay the sound next time it drops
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
  events:RegisterEvent("PLAYER_MOUNT_DISPLAY_CHANGED")
  events:RegisterEvent("SPELLS_CHANGED")
  NS.OnPlayerAura(queueUpdate) -- your buffs changed (Core reads them once for every module)
  events:SetScript("OnEvent", function(_, event, arg1)
    if event == "PLAYER_REGEN_DISABLED" then
      -- the in-combat stand-in hides the button (or swaps in its plain copy)
    else
      queueUpdate()
    end
  end)

  -------------------------------------------------------------------------------
  -- /aspectnag
  -------------------------------------------------------------------------------

  local say = NS.sayer("Aspect")

  SLASH_ASPECTNAG1 = "/aspectnag"
  SLASH_ASPECTNAG2 = "/anag"
  SlashCmdList["ASPECTNAG"] = function(msg)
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
      local a = hasAspect()
      say("Reminder " .. (ctx.IsEnabled() and "on" or "off") .. ", sound " .. ((db.sound ~= false) and "on" or "off")
        .. ". Aspect up right now: " .. ((a == true and "yes") or (a == false and "no") or "can't tell (buffs hidden)") .. ".")
      say("/aspectnag on|off   /aspectnag sound   /aspectnag reset   (shift-drag the button to move it)")
    end
    queueUpdate()
  end

  placeButton()

  -- options page: Sound box, Test, Unlock (shift-drag while shown), Reset position
  ctx.soundKey = "sound"
  ctx.Test = function() return NS.HoldButton(ctx, btn, label, "Aspect (test)", 5, queueUpdate) end
  ctx.Unlock = function(on)
    if on then NS.HoldButton(ctx, btn, label, "Aspect (test)", nil, queueUpdate)
    elseif ctx.release then ctx.release() end
  end
  ctx.Reset = function() db.point = nil; placeButton() end
  NS.Every(ctx, function() if not pending then update() end end) -- Core's shared 1 s timer; also finishes the CONFIRM wait
  ctx.OnChange(queueUpdate)

end)
