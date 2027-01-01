-- Nags core: one addon for all the reminder/alert modules that used to be
-- separate (ThornsNag, AspectNag, TrueshotNag, OilNag, CenserNag, RFNag,
-- ProcPing).
--
-- Each module registers itself with NS.Register(key, info, init). At login the
-- core decides which modules run (class), gives each one its saved data
-- (ctx.db) and a gate (ctx.Allowed()) that folds in the options page:
-- on/off, Raid / Dungeon / Open world, and for alerts that can show in combat,
-- In combat / Out of combat.
--
-- Old settings carry over: if an old addon is still enabled on the first login,
-- its saved settings are copied in, the old addon is turned off for this
-- character, and that module waits for the reload (so you don't get two of
-- everything). A popup offers the reload.

local ADDON, NS = ...
Nags = NS -- global handle for /dump and macros

-------------------------------------------------------------------------------
-- Shared helpers (were copied into every old addon)
-------------------------------------------------------------------------------

local issecret = issecretvalue or function() return false end
NS.issecret = issecret

function NS.plain(v)
  if issecret(v) then return nil end
  return v
end
local plain = NS.plain

function NS.show(v)
  if issecret(v) then return "secret" end
  return tostring(v)
end

function NS.spellName(id)
  local ok, n
  if C_Spell and C_Spell.GetSpellName then ok, n = pcall(C_Spell.GetSpellName, id)
  elseif GetSpellInfo then ok, n = pcall(GetSpellInfo, id) end
  return ok and plain(n) or nil
end

function NS.spellIcon(id)
  local ok, t
  if C_Spell and C_Spell.GetSpellTexture then ok, t = pcall(C_Spell.GetSpellTexture, id)
  elseif GetSpellTexture then ok, t = pcall(GetSpellTexture, id) end
  return ok and t or nil
end

function NS.aurasSecret()
  if C_Secrets and C_Secrets.ShouldAurasBeSecret then
    local ok, v = pcall(C_Secrets.ShouldAurasBeSecret)
    return ok and v == true
  end
  return false
end

function NS.inCombat()
  return InCombatLockdown() or plain(UnitAffectingCombat("player")) == true
end

-- "raid", "dungeon" or "world"
function NS.zoneKind()
  local inside, kind = IsInInstance()
  if plain(inside) then
    if kind == "raid" then return "raid" end
    if kind == "party" then return "dungeon" end
  end
  return "world"
end

function NS.say(msg) print("|cff66c8ffNags:|r " .. msg) end

-- Every module's chat line: "Nags: Thorns: ..." in one colour, so it's clear where it came from
function NS.sayer(part)
  return function(msg) print("|cff66c8ffNags|r |cffffd100" .. part .. ":|r " .. msg) end
end

-------------------------------------------------------------------------------
-- Your own buffs, read once per change and shared by every module
-------------------------------------------------------------------------------
-- Before, each module scanned your 40 buff slots on every UNIT_AURA. Now the
-- first module that asks after a change does one scan; the rest read the copy.
-- The copy is dropped on UNIT_AURA and when buffs may have become hidden or
-- visible (combat start/end, loading screens).

local auraCache

local function scanPlayer()
  local c = { list = {} }
  if NS.aurasSecret() then c.hidden = true return c end
  for i = 1, 40 do
    local name, id, expires, source
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
      local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
      if not ok then c.hidden = true return c end
      if not a then break end
      name, id, expires, source = a.name, a.spellId, a.expirationTime, a.sourceUnit
    elseif UnitBuff then
      local ok, n, _, _, _, _, e, src, _, _, sid = pcall(UnitBuff, "player", i)
      if not ok then c.hidden = true return c end
      if not n then break end
      name, id, expires, source = n, sid, e, src
    else
      c.hidden = true
      return c
    end
    name, id, expires = plain(name), plain(id), plain(expires)
    if not name and not id then c.unknown = true
    else c.list[#c.list + 1] = { name = name, id = id, expires = expires, source = plain(source) } end
  end
  return c
end

-- { list = { {name, id, expires, source}, ... }, hidden = true if unreadable, unknown = true if some were }
function NS.playerAuras()
  if not auraCache then auraCache = scanPlayer() end
  return auraCache
end

-- test(name, id) -> true for the buff you want.
-- Returns true, expirationTime, entry / false (not there) / nil (can't tell)
function NS.findPlayerBuff(test)
  local c = NS.playerAuras()
  if c.hidden then return nil end
  for _, a in ipairs(c.list) do
    if test(a.name, a.id) then return true, a.expires, a end
  end
  if c.unknown then return nil end
  return false
end

-- the common case: a set of spell IDs and/or a set of names
function NS.hasPlayerBuff(ids, names)
  return NS.findPlayerBuff(function(name, id)
    return (id and ids and ids[id]) or (name and names and names[name]) or false
  end)
end

local auraListeners = {}
-- fn runs (after the copy is dropped) whenever your buffs change
function NS.OnPlayerAura(fn) auraListeners[#auraListeners + 1] = fn end

local auraEvents = CreateFrame("Frame")
auraEvents:RegisterUnitEvent("UNIT_AURA", "player")
auraEvents:SetScript("OnEvent", function()
  auraCache = nil
  for _, fn in ipairs(auraListeners) do pcall(fn) end
end)

-------------------------------------------------------------------------------
-- One shared 1-second timer
-------------------------------------------------------------------------------
-- Modules that need a regular look (oil wearing off, Thorns running low, range)
-- hand their check to this instead of running their own timer. It only calls a
-- module that is switched on and ticked for the zone you're in.

local tickers = {}
function NS.Every(ctx, fn) tickers[#tickers + 1] = { ctx = ctx, fn = fn } end

C_Timer.NewTicker(1, function()
  if #tickers == 0 then return end
  local zone = NS.zoneKind()
  for _, t in ipairs(tickers) do
    local s = t.ctx.settings
    if s.enabled ~= false and s.where[zone] then
      local ok, err = pcall(t.fn)
      if not ok and NS.db and NS.db.debug then NS.say("tick error: " .. tostring(err)) end
    end
  end
end)

-------------------------------------------------------------------------------
-- Modules
-------------------------------------------------------------------------------

NS.modules = {}   -- in registration order
NS.byKey = {}
local db          -- NagsDB

local _, playerClass = UnitClass("player")

-- info fields:
--   title, desc        shown on the options page
--   class              "DRUID", "HUNTER"... or nil for any class
--   old, oldDB         old addon folder name and its saved-variable global
--   where              default zones, e.g. { raid = true, dungeon = true }
--   combat             true if it can alert in combat (gets the combat boxes)
--   subs               extra toggles inside the same module, each { key, title, desc, combat }
function NS.Register(key, info, init)
  info.key, info.init = key, init
  NS.modules[#NS.modules + 1] = info
  NS.byKey[key] = info
  for _, s in ipairs(info.subs or {}) do s.parent = info end
end

local ALL_ZONES = { raid = true, dungeon = true, world = true }

local function settingsFor(key, defaults)
  db.modules = db.modules or {}
  local s = db.modules[key]
  if not s then
    s = { enabled = true, where = {}, inCombat = true, outCombat = true }
    for z in pairs(defaults.where or ALL_ZONES) do s.where[z] = true end
    db.modules[key] = s
  end
  s.where = s.where or {}
  return s
end

-- the gate every module checks before showing anything
local function allowed(s, combatCapable)
  if s.enabled == false then return false end
  if not s.where[NS.zoneKind()] then return false end
  if combatCapable then
    if NS.inCombat() then return s.inCombat ~= false end
    return s.outCombat ~= false
  end
  return true
end

local function makeCtx(key, info, data)
  local s = settingsFor(key, info)
  local ctx = { key = key, info = info, db = data, settings = s, listeners = {} }
  function ctx.Allowed() return allowed(s, info.combat) end
  function ctx.IsEnabled() return s.enabled ~= false end
  -- click-to-cast reminders: "In combat" box (off unless you tick it)
  function ctx.CombatShow()
    return s.combatShow == true and s.enabled ~= false and s.where[NS.zoneKind()] and true or false
  end
  function ctx.SetEnabled(on)
    s.enabled = on and true or false
    ctx.Changed()
  end
  -- modules hook this to redraw when the options change
  function ctx.OnChange(fn) ctx.listeners[#ctx.listeners + 1] = fn end
  function ctx.Changed()
    for _, fn in ipairs(ctx.listeners) do pcall(fn) end
  end
  return ctx
end

-------------------------------------------------------------------------------
-- Moving and placing the click-to-cast buttons
-------------------------------------------------------------------------------
-- The game refuses to move a secure button in combat, so a drag still going when
-- a fight starts is ended (and saved) just before the lock, and a button that
-- should go back to its spot mid-fight (/thorns reset) does so when the fight ends.

local endDrag       -- ends the drag in progress, nil when there is none
local placeLater = {}

function NS.ShiftDrag(btn, saved)
  btn:SetMovable(true)
  btn:SetClampedToScreen(true)
  btn:RegisterForDrag("LeftButton")
  local function stop()
    endDrag = nil
    btn:StopMovingOrSizing()
    local p, _, rp, x, y = btn:GetPoint()
    saved.point = { p, rp, x, y }
  end
  btn:SetScript("OnDragStart", function()
    if IsShiftKeyDown() and not InCombatLockdown() then endDrag = stop; btn:StartMoving() end
  end)
  btn:SetScript("OnDragStop", function() if endDrag == stop then stop() end end)
end

-- to where it was dragged, else x, y from the middle of the screen
function NS.PlaceButton(btn, saved, x, y)
  if InCombatLockdown() then placeLater[btn] = function() NS.PlaceButton(btn, saved, x, y) end return end
  btn:ClearAllPoints()
  local pt = saved.point
  if pt then btn:SetPoint(pt[1], UIParent, pt[2], pt[3], pt[4])
  else btn:SetPoint("CENTER", UIParent, "CENTER", x, y) end
end

-------------------------------------------------------------------------------
-- In-combat stand-in for click-to-cast reminders
-------------------------------------------------------------------------------
-- The game locks secure (clickable) buttons in combat, so a reminder button
-- can't be shown or hidden then. When a reminder's "In combat" box is ticked,
-- a plain copy (same icon and text, not clickable) takes its place in combat.
-- It shows when the reminder is up as combat starts or comes up during the
-- fight, and stays until the module knows it's sorted or combat ends (your
-- own buffs are often hidden from addons in combat, so "can't tell" keeps it).
--
-- Use: local stand = NS.CombatStandIn(ctx, btn, icon, label)
--      stand.Show()   stand.Hide(sorted)   (sorted: true when it's really fixed)

function NS.CombatStandIn(ctx, btn, icon, label)
  ctx.info.standIn = true
  local f = CreateFrame("Frame", nil, UIParent)
  f:SetFrameStrata("HIGH")
  f:EnableMouse(false)
  f:Hide()
  local fIcon = f:CreateTexture(nil, "ARTWORK")
  fIcon:SetAllPoints()
  local fLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  fLabel:SetPoint("TOP", f, "BOTTOM", 0, -4)

  local function copy()
    fIcon:SetTexture(icon:GetTexture())
    fIcon:SetDesaturated(icon:IsDesaturated() and true or false)
    fLabel:SetText(label and label:GetText() or "")
  end

  -- position is copied before lockdown starts (buttons always sit on UIParent)
  local placed
  local function place()
    placed = true
    f:SetSize(btn:GetSize())
    local p, _, rp, x, y = btn:GetPoint()
    f:ClearAllPoints()
    local pt = ctx.db.point -- a /reload in mid-fight: the button isn't placed yet, its saved spot is known
    if p then f:SetPoint(p, UIParent, rp, x, y)
    elseif pt then f:SetPoint(pt[1], UIParent, pt[2], pt[3], pt[4])
    else f:SetPoint("CENTER") end
  end

  local stand = {}
  function stand.Show()
    if InCombatLockdown() then
      if not ctx.CombatShow() then return end
      if not placed then place() end -- a /reload in mid-fight: no combat start to do it
      copy()
      f:Show()
    else
      f:Hide()
      btn:Show()
    end
  end
  function stand.Hide(sorted)
    if InCombatLockdown() then
      if sorted or not ctx.CombatShow() then f:Hide() end
    else
      f:Hide()
      btn:Hide()
    end
  end

  local ev = CreateFrame("Frame")
  ev:RegisterEvent("PLAYER_REGEN_DISABLED") -- fires just before lockdown
  ev:RegisterEvent("PLAYER_REGEN_ENABLED")
  ev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_DISABLED" then
      place()
      if btn:IsShown() and ctx.CombatShow() then copy() f:Show() end
      btn:Hide()
    else
      f:Hide() -- the module's own update brings the real button back
    end
  end)
  ctx.OnChange(function()
    if InCombatLockdown() and not ctx.CombatShow() then f:Hide() end
  end)
  return stand
end

-------------------------------------------------------------------------------
-- Test / Unlock for the options page
-------------------------------------------------------------------------------
-- Shows a reminder's button (or box) on its own: for `seconds` (Test), or until
-- released (Unlock, so it can be shift-dragged). While held, the module's own
-- update leaves it alone (ctx.testing). Combat start releases it, since secure
-- buttons can't be shown or hidden then.
-- done() runs after release so the module puts things back as they should be.

function NS.HoldButton(ctx, btn, label, text, seconds, done)
  if InCombatLockdown() then return false end
  if ctx.release then ctx.release() end
  local token = {}
  ctx.testing = token
  local before = label and label:GetText() -- some modules only set their text once, at login
  if label and text then label:SetText(text) end
  btn:Show()
  ctx.release = function()
    if ctx.testing ~= token then return end
    ctx.testing, ctx.release = nil, nil
    if label and text then label:SetText(before or "") end
    if not InCombatLockdown() then btn:Hide() end
    if done then done() end
  end
  if seconds then
    C_Timer.After(seconds, function() if ctx.testing == token then ctx.release() end end)
  end
  return true
end

-- every module and sub-toggle that is running, in options-page order
function NS.activeCtxs()
  local list = {}
  for _, info in ipairs(NS.modules) do
    if info.ctx then
      list[#list + 1] = info.ctx
      for _, sub in ipairs(info.subs or {}) do if sub.ctx then list[#list + 1] = sub.ctx end end
    end
  end
  return list
end

NS.unlocked = false
function NS.TestAll()
  for _, c in ipairs(NS.activeCtxs()) do if c.Test then pcall(c.Test) end end
end
function NS.SetUnlocked(on)
  NS.unlocked = on and true or false
  for _, c in ipairs(NS.activeCtxs()) do if c.Unlock then pcall(c.Unlock, NS.unlocked) end end
end
function NS.ResetAll()
  for _, c in ipairs(NS.activeCtxs()) do if c.Reset then pcall(c.Reset) end end
end

-- pcall: the game throws an error (instead of returning false) when the addon
-- isn't installed at all, e.g. once the old folders are deleted
local function oldAddonLoaded(name)
  if not name then return false end
  local f = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
  if not f then return false end
  local ok, loaded = pcall(f, name)
  return ok and loaded and true or false
end

local function copyTable(t)
  if type(t) ~= "table" then return t end
  local c = {}
  for k, v in pairs(t) do c[k] = copyTable(v) end
  return c
end

NS.waiting = {} -- modules held back because their old addon is still on

local function startOne(info)
  info.active = true
  db.data = db.data or {}
  local old = info.oldDB and _G[info.oldDB]
  -- carry over the old addon's settings once (only readable while it's enabled)
  if type(old) == "table" and not (db.migrated and db.migrated[info.key]) then
    db.data[info.key] = copyTable(old)
    db.migrated = db.migrated or {}
    db.migrated[info.key] = true
    local s = settingsFor(info.key, info)
    if old.enabled == false then s.enabled = false end
    NS.say("copied your " .. info.old .. " settings.")
  end
  db.data[info.key] = db.data[info.key] or {}
  info.ctx = makeCtx(info.key, info, db.data[info.key])
  for _, sub in ipairs(info.subs or {}) do
    sub.ctx = makeCtx(sub.key, sub, db.data[info.key])
  end
  if oldAddonLoaded(info.old) then
    NS.waiting[#NS.waiting + 1] = info.old
  else
    local ok, err = pcall(info.init, info.ctx)
    if not ok then NS.say("|cffff6060" .. info.title .. " failed to start:|r " .. tostring(err)) end
  end
end

local function startModules()
  for _, info in ipairs(NS.modules) do
    if not info.class or info.class == playerClass then
      -- one module going wrong must never stop the others from starting
      local ok, err = pcall(startOne, info)
      if not ok then NS.say("|cffff6060" .. (info.title or info.key) .. " failed to start:|r " .. tostring(err)) end
    end
  end
  if #NS.waiting > 0 then NS.retireOldAddons() end
end

-- The old addons are still on for this character: turn them off for it (takes
-- effect on the next reload) and offer a one-click reload, so Nags takes over.
-- Until then the old ones keep working, so nothing shows twice.
local function disableAddOn(name)
  local me = UnitName("player")
  if C_AddOns and C_AddOns.DisableAddOn then return pcall(C_AddOns.DisableAddOn, name, me) end
  if DisableAddOn then return pcall(DisableAddOn, name, me) end
  return false
end

function NS.retireOldAddons()
  local done = {}
  for _, name in ipairs(NS.waiting) do
    if disableAddOn(name) then done[#done + 1] = name end
  end
  local list = table.concat(NS.waiting, ", ")
  if #done < #NS.waiting then
    NS.say("these old addons are still on, so their part of Nags is waiting: " .. list
      .. ". Untick them in the AddOns list (character select or Esc > AddOns) and reload.")
    return
  end
  NS.say("turned off the old " .. list .. " for this character. /reload to switch over to Nags.")
  StaticPopupDialogs["NAGS_RELOAD"] = {
    text = "Nags replaces your old reminder addons (%s).\n\nThey've been turned off for this character. Reload now to switch over?",
    button1 = "Reload", button2 = "Later",
    OnAccept = function() ReloadUI() end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
  }
  StaticPopup_Show("NAGS_RELOAD", list)
end

-- combat / zone changes: let every running module re-check its gate
local gate = CreateFrame("Frame")
gate:RegisterEvent("PLAYER_REGEN_DISABLED")
gate:RegisterEvent("PLAYER_REGEN_ENABLED")
gate:RegisterEvent("ZONE_CHANGED_NEW_AREA")
gate:RegisterEvent("PLAYER_ENTERING_WORLD")
gate:SetScript("OnEvent", function(_, event)
  auraCache = nil -- buffs can turn hidden / readable here
  if event == "PLAYER_REGEN_ENABLED" then
    local later = placeLater
    placeLater = {}
    for _, place in pairs(later) do place() end
  elseif event == "PLAYER_REGEN_DISABLED" then
    if endDrag then endDrag() end
    -- a held test / unlocked button can't stay up in combat
    if NS.unlocked then
      NS.SetUnlocked(false)
      if NS.unlockButton then NS.unlockButton:SetText("Unlock all") end
    end
    for _, c in ipairs(NS.activeCtxs()) do if c.release then pcall(c.release) end end
  end
  for _, info in ipairs(NS.modules) do
    if info.ctx then info.ctx.Changed() end
    for _, sub in ipairs(info.subs or {}) do if sub.ctx then sub.ctx.Changed() end end
  end
end)

local boot = CreateFrame("Frame")
boot:RegisterEvent("ADDON_LOADED")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function(_, event, arg1)
  if event == "ADDON_LOADED" then
    if arg1 ~= ADDON then return end
    NagsDB = NagsDB or {}
    db = NagsDB
    NS.db = db
  else
    -- every addon (old ones included) has loaded its saved settings by now
    startModules()
    if NS.BuildOptions then NS.BuildOptions() end
  end
end)
