-- MoonclothCD: remembers when each character's Mooncloth cooldown ends (account-wide)
-- and lists them all in one small movable window. /mooncd toggles it.
local SPELL = 18560            -- Mooncloth (Tailoring)
local DEFAULT_CD = 4 * 86400   -- Forever: "only once every 4 days"
local me = UnitName("player") .. "-" .. GetRealmName()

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

-- Seconds left on this character's cooldown per the client, or nil if it shows none
local function ClientLeft()
  local ok, start, duration
  if C_Spell and C_Spell.GetSpellCooldown then
    local info
    ok, info = pcall(C_Spell.GetSpellCooldown, SPELL)
    if ok and type(info) == "table" then start, duration = info.startTime, info.duration end
  elseif GetSpellCooldown then
    ok, start, duration = pcall(GetSpellCooldown, SPELL)
  end
  if type(start) == "number" and type(duration) == "number" and start > 0 and duration > 2 then
    return start + duration - GetTime()
  end
end

local function Fmt(sec)
  if sec <= 0 then return "|cff40ff40READY|r" end
  local d, h, m = math.floor(sec / 86400), math.floor(sec % 86400 / 3600), math.floor(sec % 3600 / 60)
  if d > 0 then return string.format("%dd %dh", d, h) end
  if h > 0 then return string.format("%dh %dm", h, m) end
  return string.format("%dm", math.max(m, 1))
end

local function Refresh()
  local now, rows = time(), {}
  for name, ready in pairs(MoonclothCDDB.chars) do rows[#rows + 1] = { name = name, ready = ready } end
  table.sort(rows, function(a, b) return a.ready < b.ready end)
  local lines = { "|cffd0a0ffMooncloth|r" }
  for _, r in ipairs(rows) do
    local short = r.name:gsub("%-" .. GetRealmName():gsub("%p", "%%%0") .. "$", "")
    lines[#lines + 1] = short .. ":  " .. Fmt(r.ready - now)
  end
  if #rows == 0 then lines[#lines + 1] = "|cff999999No cooldown seen yet|r" end
  text:SetText(table.concat(lines, "\n"))
  f:SetSize(math.max(140, text:GetStringWidth() + 16), text:GetStringHeight() + 16)
end

local function Record(left)
  MoonclothCDDB.chars[me] = time() + math.floor(left)
  Refresh()
end

local function Check()
  local left = ClientLeft()
  if left and left > 0 then Record(left) end
end

f:RegisterEvent("PLAYER_LOGIN")
f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
f:RegisterEvent("SPELL_UPDATE_COOLDOWN")
f:SetScript("OnEvent", function(_, event, _, _, spellID)
  if event == "PLAYER_LOGIN" then
    MoonclothCDDB = MoonclothCDDB or {}
    MoonclothCDDB.chars = MoonclothCDDB.chars or {}
    if MoonclothCDDB.hidden then f:Hide() end
    Check(); Refresh()
    C_Timer.NewTicker(30, Refresh)
    local ready = {}
    for name, t in pairs(MoonclothCDDB.chars) do if t <= time() then ready[#ready + 1] = name end end
    if #ready > 0 then print("|cffd0a0ffMoonclothCD:|r ready on " .. table.concat(ready, ", ")) end
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    -- spellID can be a secret value in combat on Forever; pcall keeps the compare safe
    local ok, hit = pcall(function() return spellID == SPELL end)
    if ok and hit then Record(ClientLeft() or DEFAULT_CD) end
  elseif MoonclothCDDB then
    Check()
  end
end)

SLASH_MOONCLOTHCD1 = "/mooncd"
SlashCmdList.MOONCLOTHCD = function(msg)
  local cmd, arg = msg:match("^(%S*)%s*(.-)$")
  if cmd == "forget" and arg ~= "" then
    for name in pairs(MoonclothCDDB.chars) do
      if name:lower() == arg:lower() or name:lower():match("^(.-)%-") == arg:lower() then
        MoonclothCDDB.chars[name] = nil
        print("|cffd0a0ffMoonclothCD:|r forgot " .. name)
      end
    end
    Refresh()
  elseif cmd == "reset" then
    f:ClearAllPoints(); f:SetPoint("CENTER", UIParent, "CENTER", 0, 200); f:Show()
    MoonclothCDDB.hidden = nil
  else
    f:SetShown(not f:IsShown())
    MoonclothCDDB.hidden = not f:IsShown() or nil
    print("|cffd0a0ffMoonclothCD:|r /mooncd = show/hide, /mooncd forget <name>, /mooncd reset = move back to centre")
  end
end
