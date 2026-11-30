-- MoonclothCD: remembers when each character's profession cooldowns end (account-wide)
-- and lists them all in one small movable window. /mooncd toggles it.
-- Tracks Mooncloth, the Salt Shaker, Dedicated Study (Legacy talent) and every transmute.
local MOONCLOTH = 18560
local SALT_SHAKER = 15846      -- item; its cooldown is an item cooldown
local DEFAULT_CD = { Mooncloth = 4 * 86400, ["Dedicated Study"] = 23 * 3600 }
local NO_CD = { ["Transmute: Elemental Fire"] = true }
local me = UnitName("player") .. "-" .. GetRealmName()
local db -- MoonclothCDDB

local f = CreateFrame("Frame", "MoonclothCDFrame", UIParent, "BackdropTemplate")
f:SetSize(200, 40)
f:SetPoint("CENTER", UIParent, "CENTER", 0, 200)
f:SetBackdrop({ bgFile = "Interface\Tooltips\UI-Tooltip-Background",
  edgeFile = "Interface\Tooltips\UI-Tooltip-Border", edgeSize = 12,
  insets = { left = 3, right = 3, top = 3, bottom = 3 } })
f:SetBackdropColor(0, 0, 0, 0.75)
f:SetMovable(true); f:EnableMouse(true); f:SetClampedToScreen(true)
f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", f.StartMoving)
f:SetScript("OnDragStop", function(s) s:StopMovingOrSizing(); s:SetUserPlaced(true) end)
local text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
text:SetPoint("TOPLEFT", 8, -8); text:SetJustifyH("LEFT")

-- Seconds left from a (start, duration) pair, or nil when there is no real cooldown
local function Left(start, duration)
  if type(start) == "number" and type(duration) == "number" and start > 0 and duration > 2 then
    return start + duration - GetTime()
  end
end

local function SpellLeft(id)
  if C_Spell and C_Spell.GetSpellCooldown then
    local ok, info = pcall(C_Spell.GetSpellCooldown, id)
    if ok and type(info) == "table" then return Left(info.startTime, info.duration) end
  elseif GetSpellCooldown then
    local ok, s, d = pcall(GetSpellCooldown, id)
    if ok then return Left(s, d) end
  end
end

local function ItemLeft(id)
  local fn = (C_Container and C_Container.GetItemCooldown) or (C_Item and C_Item.GetItemCooldown) or GetItemCooldown
  if not fn then return end
  local ok, s, d = pcall(fn, id)
  if ok then return Left(s, d) end
end

local function SpellName(id)
  if C_Spell and C_Spell.GetSpellName then return C_Spell.GetSpellName(id) end
  return (GetSpellInfo(id))
end

-- Window label for a tracked spell name ("Transmute: Arcanite" -> "Arcanite")
local function Label(name) return (name:gsub("^Transmute: ", "")) end

local function Fmt(sec)
  if sec <= 0 then return "|cff40ff40READY|r" end
  local d, h, m = math.floor(sec / 86400), math.floor(sec % 86400 / 3600), math.floor(sec % 3600 / 60)
  if d > 0 then return string.format("%dd %dh", d, h) end
  if h > 0 then return string.format("%dh %dm", h, m) end
  return string.format("%dm", math.max(m, 1))
end

local function Sorted(t)
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys)
  return keys
end

local function Refresh()
  local now, realm = time(), "%-" .. GetRealmName():gsub("%p", "%%%0") .. "$"
  local lines = { "|cffd0a0ffProfession cooldowns|r" }
  for _, char in ipairs(Sorted(db.chars)) do
    lines[#lines + 1] = "|cffffd100" .. char:gsub(realm, "") .. "|r"
    for _, name in ipairs(Sorted(db.chars[char])) do
      lines[#lines + 1] = "   " .. Label(name) .. ":  " .. Fmt(db.chars[char][name] - now)
    end
  end
  if #lines == 1 then lines[2] = "|cff999999No cooldown seen yet|r" end
  text:SetText(table.concat(lines, "\n"))
  f:SetSize(math.max(140, text:GetStringWidth() + 16), text:GetStringHeight() + 16)
end

local function Record(name, left)
  db.chars[me] = db.chars[me] or {}
  db.chars[me][name] = time() + math.floor(left)
  Refresh()
end

-- Read every cooldown this character can report: known spell IDs plus the Salt Shaker
local function Check()
  for name, id in pairs(db.ids) do
    local left = SpellLeft(id)
    if left and left > 0 then Record(name, left) end
  end
  local left = ItemLeft(SALT_SHAKER)
  if left and left > 0 then Record("Salt Shaker", left) end
end

local function Tracked(name)
  return name and not NO_CD[name] and (name == "Mooncloth" or name == "Dedicated Study" or name:find("^Transmute") ~= nil)
end

f:RegisterEvent("PLAYER_LOGIN")
f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
f:RegisterEvent("SPELL_UPDATE_COOLDOWN")
f:RegisterEvent("BAG_UPDATE_COOLDOWN")
f:SetScript("OnEvent", function(_, event, _, _, spellID)
  if event == "PLAYER_LOGIN" then
    MoonclothCDDB = MoonclothCDDB or {}
    db = MoonclothCDDB
    db.chars = db.chars or {}
    db.ids = db.ids or {}
    db.ids.Mooncloth = MOONCLOTH
    for char, v in pairs(db.chars) do -- 1.0 saved one number per character (Mooncloth)
      if type(v) == "number" then db.chars[char] = { Mooncloth = v } end
    end
    if db.hidden then f:Hide() end
    Check(); Refresh()
    C_Timer.NewTicker(30, Refresh)
    local ready = {}
    for _, char in ipairs(Sorted(db.chars)) do
      for _, name in ipairs(Sorted(db.chars[char])) do
        if db.chars[char][name] <= time() then ready[#ready + 1] = char:match("^[^-]+") .. " " .. Label(name) end
      end
    end
    if #ready > 0 then print("|cffd0a0ffMoonclothCD:|r ready: " .. table.concat(ready, ", ")) end
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    -- spellID can be a secret value in combat on Forever; pcall keeps it safe
    local ok, name = pcall(SpellName, spellID)
    if ok and type(name) == "string" and Tracked(name) then
      db.ids[name] = spellID -- remembered so later logins can read its cooldown
      C_Timer.After(0.5, function() -- the cooldown starts just after the cast event
        Record(name, SpellLeft(spellID) or DEFAULT_CD[name] or 86400)
      end)
    end
  elseif db then
    Check()
  end
end)

SLASH_MOONCLOTHCD1 = "/mooncd"
SlashCmdList.MOONCLOTHCD = function(msg)
  local cmd, arg = msg:match("^(%S*)%s*(.-)$")
  if cmd == "forget" and arg ~= "" then
    for char in pairs(db.chars) do
      if char:lower() == arg:lower() or char:lower():match("^(.-)%-") == arg:lower() then
        db.chars[char] = nil
        print("|cffd0a0ffMoonclothCD:|r forgot " .. char)
      end
    end
    Refresh()
  elseif cmd == "reset" then
    f:ClearAllPoints(); f:SetPoint("CENTER", UIParent, "CENTER", 0, 200); f:Show()
    db.hidden = nil
  else
    f:SetShown(not f:IsShown())
    db.hidden = not f:IsShown() or nil
    print("|cffd0a0ffMoonclothCD:|r /mooncd = show/hide, /mooncd forget <name>, /mooncd reset = move back to centre")
  end
end
