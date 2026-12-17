local _, NS = ...

NS.Register("censer", {
  title = "Arcane Censer reminder",
  desc = "No Magical Awareness and a censer in your bags: a button that uses it. Tick In combat to also see it (not clickable) in fights. Was CenserNag (/censernag).",
  old = "CenserNag", oldDB = "CenserNagDB",
  where = { raid = true, dungeon = true },
}, function(ctx)
  -- CenserNag: inside a dungeon or raid, when you don't have Magical Awareness and an
  -- Arcane Censer is in your bags, shows a button that uses the censer and plays a sound once.
  -- Out of combat only: a secure (clickable) button can't be shown in combat, and your own
  -- buffs are secret in combat on Forever anyway. Same pattern as OilNag / AspectNag.

  -- shortcut: matched by name (item/buff IDs unknown), English client only; swap to IDs if ever needed.
  local ITEM = "Arcane Censer"
  local BUFF = "Magical Awareness"

  local issecret = issecretvalue or function() return false end
  local function plain(v)
    if issecret(v) then return nil end
    return v
  end

  -- Forever can hide your own buffs from addons; then "missing" can't be trusted, so say nothing.
  local function aurasSecret()
    if C_Secrets and C_Secrets.ShouldAurasBeSecret then
      local ok, v = pcall(C_Secrets.ShouldAurasBeSecret)
      return ok and v == true
    end
    return false
  end

  local function itemCount()
    local f = (C_Item and C_Item.GetItemCount) or GetItemCount
    local ok, n = pcall(f, ITEM)
    return ok and plain(n) or 0
  end

  -- true: buff up / false: missing / nil: can't tell (Core's shared read of your buffs)
  local BUFF_NAMES = { [BUFF] = true }
  local function hasBuff()
    local r = NS.hasPlayerBuff(nil, BUFF_NAMES)
    if r ~= nil or aurasSecret() then return r end
    -- some buffs unreadable: ask for this one by name
    if not (C_UnitAuras and C_UnitAuras.GetAuraDataBySpellName) then return nil end
    local ok, aura = pcall(C_UnitAuras.GetAuraDataBySpellName, "player", BUFF, "HELPFUL")
    if not ok or issecret(aura) then return nil end
    return aura ~= nil
  end

  local function inDungeon()
    local inside, kind = IsInInstance()
    return plain(inside) and (kind == "party" or kind == "raid")
  end

  local db = ctx.db

  -------------------------------------------------------------------------------
  -- The button (secure, so clicking it can use the censer)
  -------------------------------------------------------------------------------

  local btn = CreateFrame("Button", "CenserNagButton", UIParent, "SecureActionButtonTemplate")
  btn:SetSize(52, 52)
  btn:SetFrameStrata("HIGH")
  btn:RegisterForClicks("AnyUp", "AnyDown")
  btn:SetAttribute("type", "item")
  btn:SetAttribute("item", ITEM)
  btn:Hide()

  local icon = btn:CreateTexture(nil, "ARTWORK")
  icon:SetAllPoints()
  icon:SetTexture(134400) -- question mark until the real icon is known
  btn:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")

  local function refreshIcon()
    local f = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if not f then return end
    local ok, _, _, _, _, tex = pcall(f, ITEM) -- 5th return = icon; works once the item is in bags
    if ok and plain(tex) then icon:SetTexture(tex) end
  end

  local label = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  local stand = NS.CombatStandIn(ctx, btn, icon, label) -- plain copy for in combat (Core)
  label:SetPoint("TOP", btn, "BOTTOM", 0, -4)
  label:SetText("No " .. BUFF .. "!")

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
    GameTooltip:AddLine("Nags: Censer")
    GameTooltip:AddLine("Click to use your " .. ITEM .. " (" .. BUFF .. ").", 1, 1, 1)
    GameTooltip:AddLine("Shift-drag to move.", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

  local function placeButton()
    if InCombatLockdown() then return end
    btn:ClearAllPoints()
    local pt = db.point
    if pt then btn:SetPoint(pt[1], UIParent, pt[2], pt[3], pt[4])
    else btn:SetPoint("CENTER", UIParent, "CENTER", -70, 120) end -- left of OilNag's spot
  end

  -------------------------------------------------------------------------------
  -- Updating
  -------------------------------------------------------------------------------

  local alerted = false
  local missingSince -- the "missing" reading must hold a moment (loading screens)
  local CONFIRM = 1.5

  local function update()
    if ctx.testing then return end -- held up by Test / Unlock on the options page
    if not db or (InCombatLockdown() and not ctx.CombatShow()) then return end
    local need = ctx.Allowed() and not plain(UnitIsDeadOrGhost("player"))
      and itemCount() > 0 and hasBuff() == false
    if need then
      missingSince = missingSince or GetTime()
      if GetTime() - missingSince < CONFIRM then need = false end
    else
      missingSince = nil
    end
    if need then
      refreshIcon()
      stand.Show()
      if not alerted and db.sound ~= false then
        PlaySound((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959)
      end
      alerted = true
    else
      stand.Hide(hasBuff() == true or itemCount() == 0 or not ctx.Allowed())
      if hasBuff() == true or not ctx.Allowed() then alerted = false end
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
  events:RegisterEvent("BAG_UPDATE_DELAYED")
  NS.OnPlayerAura(queueUpdate) -- your buffs changed (Core reads them once for every module)
  events:SetScript("OnEvent", function(_, event, arg1)
    if event == "PLAYER_REGEN_DISABLED" then
      -- the in-combat stand-in hides the button (or swaps in its plain copy)
    else
      queueUpdate()
    end
  end)

  -------------------------------------------------------------------------------
  -- /censernag
  -------------------------------------------------------------------------------

  local say = NS.sayer("Censer")

  SLASH_CENSERNAG1 = "/censernag"
  SlashCmdList["CENSERNAG"] = function(msg)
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
      local b = hasBuff()
      say("Reminder " .. (ctx.IsEnabled() and "on" or "off") .. ", sound " .. ((db.sound ~= false) and "on" or "off")
        .. ". In a dungeon: " .. (inDungeon() and "yes" or "no")
        .. ". " .. BUFF .. ": " .. ((b == true and "yes") or (b == false and "no") or "can't tell")
        .. ". " .. ITEM .. " in bags: " .. itemCount() .. ".")
      say("/censernag on|off   /censernag sound   /censernag reset   (shift-drag the button to move it)")
    end
    queueUpdate()
  end

  placeButton()

  -- options page: Sound box, Test, Unlock (shift-drag while shown), Reset position
  ctx.soundKey = "sound"
  ctx.Test = function() return NS.HoldButton(ctx, btn, label, "Censer (test)", 5, queueUpdate) end
  ctx.Unlock = function(on)
    if on then NS.HoldButton(ctx, btn, label, "Censer (test)", nil, queueUpdate)
    elseif ctx.release then ctx.release() end
  end
  ctx.Reset = function() db.point = nil; placeButton() end
  NS.Every(ctx, function() if not pending then update() end end) -- Core's shared 1 s timer; finishes the CONFIRM wait; catches anything events miss
  ctx.OnChange(queueUpdate)

end)
