local _, NS = ...

-- Auto combat log: turns /combatlog on when you enter a zone ticked on the
-- options page (Raid by default) and off again when you leave, but only if it
-- was this module that turned it on. Logging you start yourself is never
-- switched off. Also turns on Advanced Combat Logging, which Warcraft Logs
-- needs.

NS.Register("combatlog", {
  title = "Auto combat log",
  desc = "Turns /combatlog on when you enter a raid (or any zone ticked here) and off when you leave. "
    .. "Also switches on Advanced Combat Logging for Warcraft Logs. /nags log for status.",
  where = { raid = true },
  note = "works in and out of combat",
}, function(ctx)
  local db = ctx.db
  local say = function(msg) print("|cff66c8ffNags:|r " .. msg) end

  local function isLogging()
    local ok, on = pcall(LoggingCombat)
    return ok and on and true or false
  end

  local function setLogging(on)
    local ok = pcall(LoggingCombat, on)
    return ok and isLogging() == on
  end

  local function ensureAdvanced()
    if not (C_CVar and C_CVar.GetCVar) then return end
    if C_CVar.GetCVar("advancedCombatLogging") ~= "1" and not InCombatLockdown() then
      pcall(C_CVar.SetCVar, "advancedCombatLogging", "1")
    end
  end

  local function check()
    local want = ctx.Allowed()
    local logging = isLogging()
    if want and not logging then
      ensureAdvanced()
      if setLogging(true) then
        db.startedByUs = true
        say("combat logging |cff40ff40ON|r (" .. NS.zoneKind() .. ").")
      end
    elseif not want and logging and db.startedByUs then
      if setLogging(false) then
        say("combat logging |cffff6060OFF|r (left the " .. (db.lastKind or "instance") .. ").")
      end
      db.startedByUs = nil
    elseif not logging then
      db.startedByUs = nil -- you turned it off yourself
    end
    if want then db.lastKind = NS.zoneKind() end
  end

  -- the instance type isn't always settled on the loading screen, so look again shortly after
  local function soon()
    check()
    C_Timer.After(3, check)
  end

  local events = CreateFrame("Frame")
  events:RegisterEvent("PLAYER_ENTERING_WORLD")
  events:RegisterEvent("ZONE_CHANGED_NEW_AREA")
  events:SetScript("OnEvent", soon)
  ctx.OnChange(check)

  NS.logStatus = function()
    local adv = C_CVar and C_CVar.GetCVar and C_CVar.GetCVar("advancedCombatLogging") == "1"
    say("combat logging is " .. (isLogging() and "ON" or "OFF")
      .. (db.startedByUs and " (turned on by Nags)" or "")
      .. ". Advanced Combat Logging: " .. (adv and "on" or "off")
      .. ". Auto here: " .. (ctx.Allowed() and "yes" or "no") .. ".")
  end

  soon()
end)
