local _, NS = ...

NS.Register("oil", {
  title = "Mana oil reminder",
  desc = "No oil on your main hand: a button that applies Lesser Mana Oil. Tick In combat to also see it (not clickable) in fights. Was OilNag (/oilnag).",
  class = "DRUID", old = "OilNag", oldDB = "OilNagDB",
  where = { raid = true, dungeon = true },
}, function(ctx)
  -- OilNag: inside a dungeon or raid, when your main-hand weapon has no temporary
  -- enchant (oil, stone, poison...), shows a Lesser Mana Oil button and plays a
  -- sound once. Click it to put the oil on your main hand.
  -- Out of combat only: a secure (clickable) button can't be shown in combat.
  -- Same secure-button pattern as AspectNag / ThornsNag.

  -- (class check: done by the core, druid only)

  local OIL_ID = 20747 -- Lesser Mana Oil
  local MAIN_HAND = 16

  local issecret = issecretvalue or function() return false end
  local function plain(v)
    if issecret(v) then return nil end
    return v
  end

  local function oilName()
    local n = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(OIL_ID)
    return plain(n) or "Lesser Mana Oil"
  end

  local function oilCount()
    local f = (C_Item and C_Item.GetItemCount) or GetItemCount
    local ok, n = pcall(f, OIL_ID)
    return ok and plain(n) or 0
  end

  -- true: main hand has an oil/stone/etc / false: bare / nil: can't tell
  local function hasWeaponEnchant()
    if not GetWeaponEnchantInfo then return nil end
    local ok, has = pcall(GetWeaponEnchantInfo)
    if not ok then return nil end
    has = plain(has)
    if has == nil then return nil end
    return has and true or false
  end

  -- shortcut: any main-hand temporary enchant counts as "on", not only mana oil
  local function inDungeon()
    local inside, kind = IsInInstance()
    return plain(inside) and (kind == "party" or kind == "raid")
  end

  local function quietNow()
    if plain(UnitIsDeadOrGhost("player")) then return true end
    if not GetInventoryItemID("player", MAIN_HAND) then return true end -- no weapon equipped
    return false
  end

  local db = ctx.db

  -------------------------------------------------------------------------------
  -- The button (secure, so clicking it can use the oil on your weapon)
  -------------------------------------------------------------------------------

  local btn = CreateFrame("Button", "OilNagButton", UIParent, "SecureActionButtonTemplate")
  btn:SetSize(52, 52)
  btn:SetFrameStrata("HIGH")
  btn:RegisterForClicks("AnyUp", "AnyDown")
  btn:SetAttribute("type", "item")
  btn:SetAttribute("item", "item:" .. OIL_ID)
  btn:SetAttribute("target-slot", MAIN_HAND)
  btn:Hide()

  local icon = btn:CreateTexture(nil, "ARTWORK")
  icon:SetAllPoints()
  icon:SetTexture((C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(OIL_ID)) or 134139)
  btn:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")

  local label = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  local stand = NS.CombatStandIn(ctx, btn, icon, label) -- plain copy for in combat (Core)
  label:SetPoint("TOP", btn, "BOTTOM", 0, -4)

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
    GameTooltip:AddLine("Nags: Oil")
    GameTooltip:AddLine("Click to put " .. oilName() .. " on your main hand.", 1, 1, 1)
    GameTooltip:AddLine("In bags: " .. oilCount(), 1, 1, 1)
    GameTooltip:AddLine("Shift-drag to move.", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

  local function placeButton()
    if InCombatLockdown() then return end
    btn:ClearAllPoints()
    local pt = db.point
    if pt then btn:SetPoint(pt[1], UIParent, pt[2], pt[3], pt[4])
    else btn:SetPoint("CENTER", UIParent, "CENTER", 70, 120) end -- right of AspectNag's spot
  end

  -------------------------------------------------------------------------------
  -- Updating
  -------------------------------------------------------------------------------

  local alerted = false
  local missingSince -- the "no oil" reading must hold a moment (loading screens)
  local CONFIRM = 1.5

  local function update()
    if ctx.testing then return end -- held up by Test / Unlock on the options page
    if not db or (InCombatLockdown() and not ctx.CombatShow()) then return end
    local need = ctx.Allowed() and not quietNow() and hasWeaponEnchant() == false
    if need then
      missingSince = missingSince or GetTime()
      if GetTime() - missingSince < CONFIRM then need = false end
    else
      missingSince = nil
    end
    if need then
      local n = oilCount()
      label:SetText(n > 0 and "No oil on!" or "No oil on! (none in bags)")
      icon:SetDesaturated(n == 0)
      stand.Show()
      if not alerted and db.sound ~= false then
        PlaySound((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959)
      end
      alerted = true
    else
      stand.Hide(hasWeaponEnchant() == true or quietNow() or not ctx.Allowed())
      if hasWeaponEnchant() == true or not ctx.Allowed() then alerted = false end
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
  events:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
  events:RegisterUnitEvent("UNIT_INVENTORY_CHANGED", "player")
  events:SetScript("OnEvent", function(_, event, arg1)
    if event == "PLAYER_REGEN_DISABLED" then
      -- the in-combat stand-in hides the button (or swaps in its plain copy)
    else
      queueUpdate()
    end
  end)

  -------------------------------------------------------------------------------
  -- /oilnag
  -------------------------------------------------------------------------------

  local say = NS.sayer("Oil")

  SLASH_OILNAG1 = "/oilnag"
  SlashCmdList["OILNAG"] = function(msg)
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
      local e = hasWeaponEnchant()
      say("Reminder " .. (ctx.IsEnabled() and "on" or "off") .. ", sound " .. ((db.sound ~= false) and "on" or "off")
        .. ". In a dungeon: " .. (inDungeon() and "yes" or "no")
        .. ". Oil on main hand: " .. ((e == true and "yes") or (e == false and "no") or "can't tell")
        .. ". " .. oilName() .. " in bags: " .. oilCount() .. ".")
      say("/oilnag on|off   /oilnag sound   /oilnag reset   (shift-drag the button to move it)")
    end
    queueUpdate()
  end

  placeButton()

  -- options page: Sound box, Test, Unlock (shift-drag while shown), Reset position
  ctx.soundKey = "sound"
  ctx.Test = function() return NS.HoldButton(ctx, btn, label, "Oil (test)", 5, queueUpdate) end
  ctx.Unlock = function(on)
    if on then NS.HoldButton(ctx, btn, label, "Oil (test)", nil, queueUpdate)
    elseif ctx.release then ctx.release() end
  end
  ctx.Reset = function() db.point = nil; placeButton() end
  NS.Every(ctx, function() if not pending then update() end end) -- Core's shared 1 s timer; oil wearing off fires no event; also finishes the CONFIRM wait
  ctx.OnChange(queueUpdate)

end)
