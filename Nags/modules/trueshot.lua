local _, NS = ...

NS.Register("trueshot", {
  title = "Trueshot Aura reminder",
  desc = "Talented but no Trueshot Aura up: a button that casts it. Tick In combat to also see it (not clickable) in fights. Was TrueshotNag (/tsnag).",
  class = "HUNTER", old = "TrueshotNag", oldDB = "TrueshotNagDB",
}, function(ctx)
  -- TrueshotNag: hunter with the Trueshot Aura talent and no Trueshot Aura up ->
  -- shows a Trueshot Aura button and plays a sound once (like ThornsNag). Click it to cast.
  -- Out of combat only: Forever hides your own buffs from addons in combat, and a
  -- secure (clickable) button can't be shown then anyway. Copy of AspectNag's pattern.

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

  -- Trueshot Aura ranks: 1-3 (classic), 4 (TBC)
  local RANKS = { 19506, 20905, 20906, 27066 }
  local IDS = {}
  for _, id in ipairs(RANKS) do IDS[id] = true end
  local TRUESHOT = spellName(RANKS[1]) or "Trueshot Aura"

  local function aurasSecret()
    if C_Secrets and C_Secrets.ShouldAurasBeSecret then
      local ok, v = pcall(C_Secrets.ShouldAurasBeSecret)
      return ok and v == true
    end
    return false
  end

  -- true: Trueshot Aura is up / false: it isn't / nil: can't tell (buffs hidden)
  local function hasAura()
    if aurasSecret() then return nil end
    local unknown = false
    for i = 1, 40 do
      local name, id
      if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
        if not ok then return nil end
        if not a then break end
        name, id = a.name, a.spellId
      elseif UnitBuff then
        local ok, n, _, _, _, _, _, _, _, _, sid = pcall(UnitBuff, "player", i)
        if not ok then return nil end
        if not n then break end
        name, id = n, sid
      else
        return nil
      end
      name, id = plain(name), plain(id)
      if (id and IDS[id]) or (name and name == TRUESHOT) then return true end
      if not name and not id then unknown = true end
    end
    if unknown then return nil end
    return false
  end

  -- Talented = the spell is in your spellbook. Unlike AspectNag, "can't check" means no:
  -- it's a talent, so don't nag a hunter who may not have it.
  local function talented()
    if IsPlayerSpell then
      for _, id in ipairs(RANKS) do
        if IsPlayerSpell(id) then return true end
      end
      return false
    end
    if C_Spell and C_Spell.GetSpellInfo then
      local ok, info = pcall(C_Spell.GetSpellInfo, TRUESHOT)
      return ok and type(info) == "table"
    end
    return false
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
  -- The button (secure, so clicking it can cast the aura)
  -------------------------------------------------------------------------------

  local btn = CreateFrame("Button", "TrueshotNagButton", UIParent, "SecureActionButtonTemplate")
  btn:SetSize(52, 52)
  btn:SetFrameStrata("HIGH")
  btn:RegisterForClicks("AnyUp", "AnyDown")
  btn:SetAttribute("type", "spell")
  btn:SetAttribute("spell", TRUESHOT)
  btn:Hide()

  local icon = btn:CreateTexture(nil, "ARTWORK")
  icon:SetAllPoints()
  icon:SetTexture(spellIcon(RANKS[1]) or 132329)
  btn:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")

  local label = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  local stand = NS.CombatStandIn(ctx, btn, icon, label) -- plain copy for in combat (Core)
  label:SetPoint("TOP", btn, "BOTTOM", 0, -4)
  label:SetText("No " .. TRUESHOT .. "!")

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
    GameTooltip:AddLine("TrueshotNag")
    GameTooltip:AddLine("Click to cast " .. TRUESHOT .. ".", 1, 1, 1)
    GameTooltip:AddLine("Shift-drag to move.", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

  local function placeButton()
    if InCombatLockdown() then return end
    btn:ClearAllPoints()
    local pt = db.point
    if pt then btn:SetPoint(pt[1], UIParent, pt[2], pt[3], pt[4])
    else btn:SetPoint("CENTER", UIParent, "CENTER", -70, 120) end -- left of AspectNag's spot
  end

  -------------------------------------------------------------------------------
  -- Updating
  -------------------------------------------------------------------------------

  local alerted = false
  local missingSince -- the "missing" reading must hold a moment (loading screens)
  local CONFIRM = 1.5

  local function update()
    if not db or (InCombatLockdown() and not ctx.CombatShow()) then return end
    local need = ctx.Allowed() and not quietNow() and talented() and hasAura() == false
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
      stand.Hide(hasAura() == true or not ctx.Allowed())
      if hasAura() == true then alerted = false end -- replay the sound next time it drops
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
  events:RegisterUnitEvent("UNIT_AURA", "player")
  events:SetScript("OnEvent", function(_, event, arg1)
    if event == "PLAYER_REGEN_DISABLED" then
      -- the in-combat stand-in hides the button (or swaps in its plain copy)
    else
      queueUpdate()
    end
  end)

  -------------------------------------------------------------------------------
  -- /trueshotnag
  -------------------------------------------------------------------------------

  local function say(msg) print("|cffabd473TrueshotNag:|r " .. msg) end

  SLASH_TRUESHOTNAG1 = "/trueshotnag"
  SLASH_TRUESHOTNAG2 = "/tsnag"
  SlashCmdList["TRUESHOTNAG"] = function(msg)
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
      local a = hasAura()
      say("Reminder " .. (ctx.IsEnabled() and "on" or "off") .. ", sound " .. ((db.sound ~= false) and "on" or "off")
        .. ". Talented: " .. (talented() and "yes" or "no")
        .. ". Aura up right now: " .. ((a == true and "yes") or (a == false and "no") or "can't tell (buffs hidden)") .. ".")
      say("/tsnag on|off   /tsnag sound   /tsnag reset   (shift-drag the button to move it)")
    end
    queueUpdate()
  end

  placeButton()
  C_Timer.NewTicker(1, queueUpdate) -- also finishes the CONFIRM wait
  ctx.OnChange(queueUpdate)

end)
