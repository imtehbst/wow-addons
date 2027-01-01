local _, NS = ...

NS.Register("procs", {
  title = "Proc arcs (Insight, Blue Dragon)",
  desc = "Blue flame arcs that burn down while Insight (left) or Darkmoon Card: Blue Dragon (right) is up. Was ProcPing (/procping).",
  old = "ProcPing", oldDB = "ProcPingDB",
  combat = true,
}, function(ctx)
  -- ProcPing: a blue flame arc and a sound when Insight (the weapon enchant) or
  -- Darkmoon Card: Blue Dragon procs. Insight burns on the left, Blue Dragon on
  -- the right, and each arc burns away from the top down as the proc runs out.
  -- Built the same way as ThornsNag's Clearcasting alert.
  --
  -- Forever runs on the modern client and hides your own buffs from addons in
  -- combat. So there are two ways an alert can show:
  --   * Out of combat (buffs readable): ProcPing sees the buff itself.
  --   * In combat: a Blizzard aura container shows the arc for us. Our code
  --     never sees the buff, but the container plays our pulse animation when
  --     the arc appears, and that animation starting is what plays the sound.
  -- The container needs the buff's spell ID. Insight is new in Forever, so its ID
  -- is learned the first time it procs out of combat (cast a few heals outside a
  -- fight). After that it works in combat too.

  -------------------------------------------------------------------------------
  -- Helpers
  -------------------------------------------------------------------------------

  local issecret = issecretvalue or function() return false end
  local function plain(v)
    if issecret(v) then return nil end
    return v
  end

  local function show(v)
    if issecret(v) then return "secret" end
    return tostring(v)
  end

  local function spellName(id)
    local ok, n
    if C_Spell and C_Spell.GetSpellName then ok, n = pcall(C_Spell.GetSpellName, id)
    elseif GetSpellInfo then ok, n = pcall(GetSpellInfo, id) end
    return ok and plain(n) or nil
  end

  local function aurasSecret()
    if C_Secrets and C_Secrets.ShouldAurasBeSecret then
      local ok, v = pcall(C_Secrets.ShouldAurasBeSecret)
      return ok and v == true
    end
    return false
  end

  local say = NS.sayer("Procs")

  local db = ctx.db

  -------------------------------------------------------------------------------
  -- The procs
  -------------------------------------------------------------------------------

  local ARC_W, ARC_H = 110, 220
  local ARC_TEX = "Interface\\AddOns\\Nags\\arc"

  local PROCS = {
    {
      key = "insight",
      label = "INSIGHT!",
      names = { "Insight" },
      ids = {}, -- new in Forever: learned on the first out-of-combat proc
      duration = 10,
      sound = 12889, -- SOUNDKIT.ALARM_CLOCK_WARNING_3
      side = "left",
      offsetX = -210,
    },
    {
      key = "bluedragon",
      label = "BLUE DRAGON!",
      names = { "Aura of the Blue Dragon" },
      ids = { 23684 }, -- Aura of the Blue Dragon (classic ID; learned again if Forever's differs)
      duration = 15,
      sound = 8959, -- SOUNDKIT.RAID_WARNING
      side = "right",
      offsetX = 210,
    },
  }

  for _, p in ipairs(PROCS) do
    p.idSet, p.nameSet = {}, {}
    for _, id in ipairs(p.ids) do
      p.idSet[id] = true
      local n = spellName(id)
      if n then p.nameSet[n] = true end
    end
    for _, n in ipairs(p.names) do p.nameSet[n] = true end
  end

  local function hasIDs(p) return next(p.idSet) ~= nil end

  local function playProcSound(p)
    if not db or db.sound == false then return end
    local now = GetTime()
    if p.lastSound and now - p.lastSound < 2 then return end -- both paths can fire for one proc
    p.lastSound = now
    pcall(PlaySound, p.sound, "Master")
  end

  -- true, expirationTime / false / nil (can't tell)
  local function findProc(p)
    if aurasSecret() then return nil end
    if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
      for id in pairs(p.idSet) do
        local ok, a = pcall(C_UnitAuras.GetPlayerAuraBySpellID, id)
        if ok and type(a) == "table" and not issecret(a) then return true, plain(a.expirationTime) end
      end
    end
    -- Core's shared read of your buffs (one scan per change for every module)
    local has, expires = NS.hasPlayerBuff(p.idSet, p.nameSet)
    return has, expires
  end

  -------------------------------------------------------------------------------
  -- Frames: an addon-drawn arc per proc (used when buffs are readable and
  -- there's no container), and a Blizzard container per proc that sits on top of
  -- it. Each arc is moved and sized on its own: /procping move, then drag it and
  -- use the mouse wheel over it to resize.
  -------------------------------------------------------------------------------

  local MIN_SCALE, MAX_SCALE = 0.4, 3
  local moving = false

  local function scaleOf(p)
    local s = db and db.scale and db.scale[p.key]
    return (type(s) == "number" and s) or 1
  end

  local function applyScale(p)
    local s = scaleOf(p)
    p.frame:SetScale(s)
    if p.container then pcall(p.container.SetScale, p.container, s) end
  end

  local function setScale(p, s)
    s = math.max(MIN_SCALE, math.min(MAX_SCALE, s))
    db.scale = db.scale or {}
    db.scale[p.key] = s
    applyScale(p)
  end

  local function placeFrame(p)
    local f = p.frame
    f:ClearAllPoints()
    local pt = db and db.points and db.points[p.key]
    if pt then f:SetPoint(pt[1], UIParent, pt[2], pt[3], pt[4])
    else f:SetPoint("CENTER", UIParent, "CENTER", p.offsetX, -20) end -- either side of your character
  end

  -- Builds the look of one proc inside `parent`: the flame arc with the seconds
  -- left under it, and a soft-edged burn-down from the top. Used both for our own frame and inside Blizzard's container slot.
  -- Returns the visual; visual:SetLeft(seconds) redraws it.
  local FEATHER = 0.10 -- share of the arc height used for the soft burning edge

  local function buildVisual(parent, p)
    local v = {}
    local left = p.side == "left"
    local l, r = (left and 1 or 0), (left and 0 or 1) -- mirror the texture for the left side

    v.holder = CreateFrame("Frame", nil, parent)
    v.holder:SetAllPoints(parent)

    v.arc = v.holder:CreateTexture(nil, "ARTWORK")
    v.arc:SetTexture(ARC_TEX)
    v.arc:SetBlendMode("ADD")
    v.arc:SetPoint("BOTTOMLEFT")
    v.arc:SetPoint("BOTTOMRIGHT")

    v.edge = v.holder:CreateTexture(nil, "ARTWORK")
    v.edge:SetTexture(ARC_TEX)
    v.edge:SetBlendMode("ADD")
    v.edge:SetPoint("BOTTOMLEFT", v.arc, "TOPLEFT")
    v.edge:SetPoint("BOTTOMRIGHT", v.arc, "TOPRIGHT")
    if CreateColor then -- fades out upward, so the burn line isn't a hard cut
      pcall(v.edge.SetGradient, v.edge, "VERTICAL", CreateColor(1, 1, 1, 1), CreateColor(1, 1, 1, 0))
    end

    -- seconds left, under the arc's bottom tip (the tips curve in toward your character)
    v.timer = v.holder:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    v.timer:SetPoint("TOP", v.holder, "BOTTOM", (left and 1 or -1) * ARC_W * 0.27, 2)
    v.timer:SetTextColor(0.7, 0.88, 1)

    -- gentle flicker while it's up
    v.pulse = v.holder:CreateAnimationGroup()
    v.pulse:SetLooping("BOUNCE")
    local fl = v.pulse:CreateAnimation("Alpha")
    fl:SetFromAlpha(1)
    fl:SetToAlpha(0.72)
    fl:SetDuration(0.45)

    function v:SetFraction(frac)
      frac = math.max(0, math.min(1, frac))
      local fullH = ARC_H
      local h = fullH * frac
      if h < 0.5 then self.arc:Hide() self.edge:Hide() return end
      self.arc:Show()
      self.arc:SetHeight(h)
      -- texture's top is v=0; keep the bottom part, drop the burned top
      self.arc:SetTexCoord(l, r, 1 - frac, 1)
      local f = math.min(FEATHER, 1 - frac)
      if f > 0.005 then
        self.edge:Show()
        self.edge:SetHeight(fullH * f)
        self.edge:SetTexCoord(l, r, 1 - frac - f, 1 - frac)
      else
        self.edge:Hide()
      end
    end

    -- runs every frame while shown: the arc moves smoothly, but the number only
    -- changes once a second, so its text is set only when it changes
    function v:SetSecs(n) -- n: whole seconds, or 0 for blank
      if self.shownSecs ~= n then
        self.shownSecs = n
        self.timer:SetText(n > 0 and tostring(n) or "")
      end
    end
    function v:SetLeft(secs)
      if not secs then self:SetFraction(1) self:SetSecs(0) return end
      self:SetFraction(secs / p.duration)
      self:SetSecs(secs > 0 and math.ceil(secs) or 0)
    end

    v:SetFraction(1)
    return v
  end

  local update, hideFrame -- defined below (the arcs' OnUpdate calls both)

  for _, p in ipairs(PROCS) do
    local f = CreateFrame("Frame", "ProcPing_" .. p.key, UIParent)
    f:SetSize(ARC_W, ARC_H)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(false)
    f:Hide()
    f.v = buildVisual(f, p)
    f.border = f:CreateTexture(nil, "BACKGROUND")
    f.border:SetAllPoints()
    f.border:SetColorTexture(0, 0.4, 1, 0.25)
    f.border:Hide()
    f.moveText = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    f.moveText:SetPoint("BOTTOM", f, "TOP", 0, 4)
    f.moveText:Hide()
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) if moving then self:StartMoving() end end)
    f:SetScript("OnDragStop", function(self)
      self:StopMovingOrSizing()
      local pt, _, rp, x, y = self:GetPoint()
      db.points = db.points or {}
      db.points[p.key] = { pt, rp, x, y }
    end)
    f:SetScript("OnMouseWheel", function(_, delta)
      if not moving then return end
      setScale(p, scaleOf(p) + delta * 0.1)
      f.moveText:SetText(string.format("%s %d%%", p.label, scaleOf(p) * 100 + 0.5))
    end)
    f:SetScript("OnUpdate", function()
      if moving then return end
      if not p.endsAt then f.v:SetLeft(nil) return end
      local left = p.endsAt - GetTime()
      f.v:SetLeft(math.max(0, left))
      if left <= 0 then -- burned out: the procs have a fixed length
        p.testing = nil
        hideFrame(p)
        if p.active then p.burned = true end -- a real proc, not /procping test
        p.active = false
        update()
      end
    end)
    p.frame = f
    p.active = false
  end

  local function showFrame(p, endsAt)
    p.endsAt = endsAt
    if not p.frame:IsShown() then
      p.frame:Show()
      p.frame.v.pulse:Play()
    end
  end

  hideFrame = function(p)
    p.frame.v.pulse:Stop()
    p.frame:Hide()
    p.endsAt = nil
  end

  local HAS_AURA_CONTAINERS = C_XMLUtil and C_XMLUtil.GetTemplateInfo
    and C_XMLUtil.GetTemplateInfo("CustomAuraContainerTemplate") and true or false

  local function buildContainer(p)
    if p.container or not HAS_AURA_CONTAINERS or not hasIDs(p) then return end
    if C_AddOns and C_AddOns.IsAddOnLoaded and not C_AddOns.IsAddOnLoaded("Blizzard_AuraContainer") then
      pcall(C_AddOns.LoadAddOn, "Blizzard_AuraContainer")
    end
    local ok, c = pcall(CreateFrame, "AuraContainer", "ProcPingContainer_" .. p.key, UIParent, "CustomAuraContainerTemplate")
    if not ok or not c then return end
    c:SetSize(ARC_W, ARC_H)
    c:SetPoint("CENTER", p.frame, "CENTER") -- follows the arc when you move it
    c:SetFrameStrata("HIGH")
    pcall(c.SetEnabled, c, false)
    if c.SetEditModePreviewEnabled then pcall(c.SetEditModePreviewEnabled, c, false) end
    local added = pcall(c.AddAuraSlot, c, p.key, "HELPFUL", {
      candidateFilters = { includeSpellIDs = p.idSet },
      -- the slot frame is locked once this returns, so everything is built here
      initializeFrame = function(slot)
        slot:SetMouseMotionEnabled(false)
        slot:SetMouseClickEnabled(false)
        slot:SetSize(ARC_W, ARC_H)
        slot:SetPoint("CENTER", c, "CENTER")
        local v = buildVisual(slot, p)
        -- Blizzard starts this animation when the buff appears, even in combat.
        -- That's the only signal we get, so it starts the burn-down and the sound.
        v.pulse:SetScript("OnPlay", function()
          p.slotEndsAt = GetTime() + p.duration
          playProcSound(p)
        end)
        if slot.AddAuraShownAnimation then slot:AddAuraShownAnimation(v.pulse) end
        v.holder:SetScript("OnUpdate", function()
          if not p.slotEndsAt then v:SetLeft(nil) return end
          v:SetLeft(math.max(0, p.slotEndsAt - GetTime()))
        end)
      end,
    })
    if not added then return end
    pcall(c.SetUnit, c, "player")
    pcall(c.SetEnabled, c, true)
    c:Show()
    p.container = c
    applyScale(p)
  end

  local function refreshContainer(p)
    if not p.container then buildContainer(p) return end
    if p.container.SetAuraSlotCandidateFilters then
      pcall(p.container.SetAuraSlotCandidateFilters, p.container, p.key, { includeSpellIDs = p.idSet })
    end
    pcall(p.container.SetUnit, p.container, "player") -- nudge it to re-check
  end

  -- When buffs are readable, remember each proc's real spell ID so the container
  -- can catch it in combat from now on.
  local function learnIDs()
    if not db then return end
    local c = NS.playerAuras()
    if c.hidden then return end
    for _, a in ipairs(c.list) do
      local name, id = a.name, a.id
      if name and id then
        for _, p in ipairs(PROCS) do
          if p.nameSet[name] and not p.idSet[id] then
            db.seen = db.seen or {}
            db.seen[p.key] = db.seen[p.key] or {}
            db.seen[p.key][id] = true
            p.idSet[id] = true
            refreshContainer(p)
            say("learned " .. name .. "'s spell ID (" .. id .. "). It'll alert in combat now. If it doesn't, /reload once.")
          end
        end
      end
    end
  end

  update = function()
    if moving or not db then return end
    for _, p in ipairs(PROCS) do
      local on = ctx.Allowed() and not (db.off and db.off[p.key])
      if p.burned and findProc(p) == false then p.burned = nil end -- seen gone: the next one is a new proc
      if p.container then
        pcall(p.container.SetEnabled, p.container, on)
        if on then p.container:Show() else p.container:Hide() end
      end
      if not on then
        p.active = false
        if not p.testing then hideFrame(p) end
      else
        local has, exp = findProc(p)
        -- burned out, but the game hasn't dropped the buff yet: don't show it (and play its sound) again.
        -- With no end time to go by, that holds until the buff has been seen gone.
        if has then
          local timed = type(exp) == "number" and exp > 0
          if timed and exp > GetTime() then p.burned = nil
          elseif timed or p.burned then has = false end
        end
        if has then
          if not p.active then playProcSound(p) end
          local endsAt = (type(exp) == "number" and exp > 0) and exp
            or (p.active and (p.endsAt or p.slotEndsAt)) or (GetTime() + p.duration)
          p.slotEndsAt = endsAt
          if not p.container then showFrame(p, endsAt) end
          p.active = true
        elseif has == false then
          p.active = false
          if not p.testing then hideFrame(p) end -- any buff change would cut a test short
        end
        -- has == nil (in combat): leave things as they are; the container handles it
      end
    end
  end

  local function setMoving(on)
    moving = on
    for _, p in ipairs(PROCS) do
      p.testing = nil
      local f = p.frame
      f:EnableMouse(on)
      f:EnableMouseWheel(on)
      if on then
        p.endsAt = nil
        f.border:Show()
        f.moveText:SetText(string.format("%s %d%%", p.label, scaleOf(p) * 100 + 0.5))
        f.moveText:Show()
        f.v:SetLeft(nil)
        f:Show()
        f.v.pulse:Stop()
        if p.container then p.container:Hide() end
      else
        f.border:Hide()
        f.moveText:Hide()
        hideFrame(p)
        p.active = false
      end
    end
    if not on then update() end
  end

  local function test()
    if moving then return end
    for _, p in ipairs(PROCS) do
      p.lastSound = nil
      p.testing = true
      showFrame(p, GetTime() + p.duration)
      playProcSound(p)
    end
    C_Timer.After(PROCS[2].duration + 0.2, function()
      if moving then return end
      for _, p in ipairs(PROCS) do
        p.testing = nil
        hideFrame(p)
        p.active = false
      end
      update()
    end)
  end

  -------------------------------------------------------------------------------
  -- Events
  -------------------------------------------------------------------------------

  local events = CreateFrame("Frame")
  events:RegisterEvent("PLAYER_ENTERING_WORLD")
  events:RegisterEvent("PLAYER_REGEN_ENABLED")
  local function onChange()
    learnIDs()
    update()
  end
  events:SetScript("OnEvent", onChange)
  NS.OnPlayerAura(onChange) -- your buffs changed (Core reads them once for every module)

  -------------------------------------------------------------------------------
  -- /procping
  -------------------------------------------------------------------------------

  local function byKey(word)
    if word == "insight" then return PROCS[1] end
    if word == "dragon" or word == "bluedragon" or word == "bd" then return PROCS[2] end
  end

  SLASH_PROCPING1 = "/procping"
  SlashCmdList["PROCPING"] = function(msg)
    if not db then return end
    local cmd, arg = (msg or ""):lower():match("^%s*(%S*)%s*(%S*)")
    if cmd == "test" then
      test()
      say("Playing both alerts for their full length (Insight 10 sec, Blue Dragon 15 sec).")
    elseif cmd == "move" then
      setMoving(not moving)
      say(moving and "Drag each arc where you want it. Mouse wheel over an arc resizes it. Type /procping move again to lock." or "Locked.")
    elseif cmd == "size" then
      local which, pct = (msg or ""):lower():match("^%s*%S+%s*(%a*)%s*(%d*)")
      pct = tonumber(pct)
      local list = byKey(which) and { byKey(which) } or PROCS
      if not pct then
        for _, p in ipairs(list) do say(p.label .. " size " .. math.floor(scaleOf(p) * 100 + 0.5) .. "%.") end
        say("Set it with /procping size [insight|dragon] 150  (40 to 300).")
      else
        for _, p in ipairs(list) do setScale(p, pct / 100) end
        say("Size set to " .. math.floor(math.max(MIN_SCALE, math.min(MAX_SCALE, pct / 100)) * 100 + 0.5) .. "%.")
      end
    elseif cmd == "reset" then
      db.points, db.scale = nil, nil
      for _, p in ipairs(PROCS) do placeFrame(p) applyScale(p) end
      say("Arcs moved back to the starting spot at normal size.")
    elseif cmd == "sound" then
      db.sound = (db.sound == false)
      say("Sound " .. (db.sound and "on" or "off") .. ".")
    elseif cmd == "on" or cmd == "off" then
      local p = byKey(arg)
      if p then
        db.off = db.off or {}
        db.off[p.key] = (cmd == "off") or nil
        say((p.label:gsub("!", "")) .. " alert " .. cmd .. ".")
      else
        ctx.SetEnabled(cmd == "on")
        say("All alerts " .. cmd .. ".")
      end
      update()
    elseif cmd == "debug" then
      say("In combat: " .. tostring(InCombatLockdown()) .. ". Buff data hidden: " .. tostring(aurasSecret())
        .. ". Aura containers on this client: " .. tostring(HAS_AURA_CONTAINERS) .. ".")
      for _, p in ipairs(PROCS) do
        local ids = {}
        for id in pairs(p.idSet) do ids[#ids + 1] = tostring(id) end
        local has = findProc(p)
        say(p.label .. " watching IDs: " .. (#ids > 0 and table.concat(ids, ", ") or "none yet (needs one out-of-combat proc)")
          .. ". Container: " .. (p.container and "set up" or "not set up")
          .. ". Up right now: " .. ((has == true and "yes") or (has == false and "no") or "can't tell") .. ".")
      end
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
      learnIDs()
    else
      say("Alerts " .. (ctx.IsEnabled() and "ON" or "OFF") .. ", sound " .. ((db.sound ~= false) and "on" or "off") .. ".")
      say("/procping test   /procping move   /procping size [insight|dragon] <percent>   /procping reset   /procping sound")
      say("/procping on|off [insight|dragon]   /procping debug")
    end
  end

  if type(db.seen) == "table" then
    for _, p in ipairs(PROCS) do
      for id in pairs(db.seen[p.key] or {}) do p.idSet[id] = true end
    end
  end
  for _, p in ipairs(PROCS) do
    placeFrame(p)
    buildContainer(p)
    applyScale(p)
  end
  update()
  ctx.OnChange(update)

  -- options page: Sound box, Test, Unlock (drag / mouse-wheel size), Reset position and size
  ctx.soundKey = "sound"
  ctx.Test = test
  ctx.Unlock = function(on) if (on and true or false) ~= (moving and true or false) then setMoving(on) end end
  ctx.Reset = function()
    db.points, db.scale = nil, nil
    for _, p in ipairs(PROCS) do placeFrame(p) applyScale(p) end
  end

end)
