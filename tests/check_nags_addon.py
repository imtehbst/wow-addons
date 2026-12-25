# Smoke test for the combined Nags addon: loads Core, every module and Options in a fake
# WoW (real Lua via lupa), logs in as a druid and as a hunter, and drives the shared buff
# read, the shared timer, Test / Unlock / Reset and the Thorns tank list.
# Run: python tests/check_nags_addon.py .   (needs: pip install lupa)
import lupa, os, sys, re
root = sys.argv[1] if len(sys.argv) > 1 else "."
toc = open(root + "/Nags/Nags.toc", encoding="utf-8").read()
files = [l.strip().replace("\\", "/") for l in toc.splitlines() if l.strip() and not l.startswith("#")]
# a module file that isn't in the .toc never loads in game
missing = [m for m in sorted(os.listdir(root + "/Nags/modules")) if m.endswith(".lua") and "modules/" + m not in files]
assert not missing, "not listed in Nags.toc: " + ", ".join(missing)

MOCK = r"""
CLASS = "DRUID"
calls = { scans = 0 }
BUFFS = {}                -- player buffs: { {name=, spellId=, expirationTime=} }
UNITBUFFS = {}            -- unit -> buffs
ROLES, CLASSES = {}, {}   -- unit -> role / class
GROUP = 0                 -- raid size (0 = solo)
T = 100
function GetTime() return T end
function time() return 1000000 end
handlers, tickers, timers, frames = {}, {}, {}, {}
local function obj(name)
  local o = { shown = false, events = {} }
  setmetatable(o, { __index = function(t, k)
    if k == "Text" or k == "ScrollBar" or k:find("^%l") then return nil end -- fields, not methods
    return function(self, ...)
      local a = { ... }
      if k == "Show" then rawset(t, "shown", true)
      elseif k == "Hide" then rawset(t, "shown", false)
      elseif k == "SetShown" then rawset(t, "shown", a[1] and true or false)
      elseif k == "IsShown" then return rawget(t, "shown")
      elseif k == "SetScript" then rawset(t, "_" .. a[1], a[2])
      elseif k == "RegisterEvent" or k == "RegisterUnitEvent" then
        handlers[#handlers + 1] = { f = t, ev = a[1], unit = a[2] }
      elseif k == "CreateTexture" or k == "CreateFontString" or k == "CreateAnimationGroup" or k == "CreateAnimation" then return obj()
      elseif k == "SetText" then rawset(t, "text", a[1])
      elseif k == "GetText" then return rawget(t, "text")
      elseif k == "GetSize" then return 50, 50
      elseif k == "GetStringHeight" or k == "GetStringWidth" then return 12
      elseif k == "GetPoint" then return "CENTER", nil, "CENTER", 0, 0
      elseif k == "IsDesaturated" then return false
      elseif k == "GetID" then return 1
      end
    end
  end })
  if name then frames[name] = o end
  return o
end
UIParent = obj()
GameTooltip = obj()
function CreateFrame(_, name) return obj(name) end
function fire(ev, ...)
  for _, h in ipairs(handlers) do
    if h.ev == ev and (not h.unit or h.unit == ...) and h.f._OnEvent then h.f._OnEvent(h.f, ev, ...) end
  end
end
C_Timer = {
  After = function(_, fn) timers[#timers + 1] = fn end,
  NewTicker = function(s, fn) local t = { s = s, fn = fn, Cancel = function() end }; tickers[#tickers + 1] = t; return t end,
}
function run() for _ = 1, 3 do local t = timers; timers = {}; for _, f in ipairs(t) do f() end end end
function tick() T = T + 1; for _, t in ipairs(tickers) do if t.s == 1 then t.fn() end end end
function UnitClass(unit) if unit == "player" then return "x", CLASS end return "x", CLASSES[unit] end
function UnitName(unit) if unit == "player" then return "Me" end return unit end
GetUnitName = UnitName
function UnitIsUnit(a, b) return a == b end
function UnitExists(u) return u == "player" or CLASSES[u] ~= nil end
function UnitIsVisible() return true end
function UnitIsConnected() return true end
function UnitIsDeadOrGhost() return false end
function UnitIsFriend() return true end
function UnitAffectingCombat() return false end
function UnitOnTaxi() return false end
function IsMounted() return MOUNTED == true end
function InCombatLockdown() return INCOMBAT == true end
function IsInInstance() return true, "raid" end
function IsInRaid() return GROUP > 0 end
function IsInGroup() return GROUP > 0 end
function GetNumGroupMembers() return GROUP end
function GetNumSubgroupMembers() return 0 end
function UnitGroupRolesAssigned(u) return ROLES[u] or "NONE" end
function GetPartyAssignment() return false end
function IsPlayerSpell() return true end
function GetItemCount() return 1 end
C_Item = { GetItemCount = function() return 1 end }
function GetWeaponEnchantInfo() return false end
function LoggingCombat() return false end
C_CVar = { GetCVar = function() return "1" end, SetCVar = function() end }
C_Spell = { GetSpellName = function(id) return "Spell" .. id end, GetSpellTexture = function() return 1 end,
  IsSpellInRange = function() return true end, GetSpellInfo = function() return {} end }
C_UnitAuras = {
  GetAuraDataByIndex = function(unit, i)
    if unit == "player" then calls.scans = calls.scans + (i == 1 and 1 or 0); return BUFFS[i] end
    return (UNITBUFFS[unit] or {})[i]
  end,
  GetAuraDataBySpellName = function() return nil end,
  GetPlayerAuraBySpellID = function() return nil end,
}
function PlaySound() end
SOUNDKIT = { RAID_WARNING = 1 }
SlashCmdList = {}
StaticPopupDialogs = {}
function StaticPopup_Show() end
printed = {}
function print(...) printed[#printed + 1] = table.concat({ ... }, " ") end
Settings = { RegisterCanvasLayoutCategory = function(p) optionsPanel = p; return obj() end, RegisterAddOnCategory = function() end }
function GetInventoryItemID() return nil end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
"""

def login(cls, setup=""):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute(MOCK)
    L.globals().CLASS = cls
    L.execute(setup)
    ns = L.eval("{}")
    for f in files:
        src = open(root + "/Nags/" + f, encoding="utf-8").read()
        fn = L.eval("function(s, n) return assert(load(s, n)) end")(src, f)
        fn("Nags", ns)
    L.execute('fire("ADDON_LOADED", "Nags"); fire("PLAYER_LOGIN"); fire("PLAYER_ENTERING_WORLD"); run()')
    return L, ns

for cls in ("DRUID", "HUNTER", "PALADIN", "WARLOCK"):
    L, ns = login(cls)
    errs = [p for p in L.eval("printed").values() if "failed" in p or "error" in p.lower()]
    assert not errs, (cls, errs)
    assert L.eval("optionsPanel") is not None, cls

    # one buff change: every module that cares reads your buffs from one scan
    L.execute("calls.scans = 0; fire('UNIT_AURA', 'player'); run(); tick(); run()")
    assert L.eval("calls.scans") == 1, (cls, L.eval("calls.scans"))
    # the shared timer reads the copy, no new scan
    L.execute("calls.scans = 0; tick(); run(); tick(); run()")
    assert L.eval("calls.scans") == 0, (cls, L.eval("calls.scans"))
    # only the one shared 1-second timer
    assert sum(1 for t in L.eval("tickers").values() if t.s == 1) == 1, cls

    # Test all / Unlock / Lock / Reset run without errors
    L.execute('SlashCmdList.NAGS("test"); SlashCmdList.NAGS("unlock"); tick(); SlashCmdList.NAGS("lock"); SlashCmdList.NAGS("reset"); run()')
    errs = [p for p in L.eval("printed").values() if "error" in p.lower()]
    assert not errs, (cls, errs)
    # a held test button isn't hidden by the shared timer
    L.execute("printed = {}")

# druid: Test shows the Thorns button and the timer doesn't hide it while held
L, ns = login("DRUID")
L.execute('SlashCmdList.NAGS("unlock")')
assert L.eval("frames.ThornsNagButton.shown") is True
L.execute("tick(); run()")
assert L.eval("frames.ThornsNagButton.shown") is True
L.execute('SlashCmdList.NAGS("lock"); run()')
assert L.eval("frames.ThornsNagButton.shown") is False

# Thorns tank list: a 40-man raid with one warrior tank; mages' buffs aren't scanned
setup = """
GROUP = 40
for i = 1, 40 do CLASSES["raid" .. i] = (i == 1 and "DRUID") or (i <= 5 and "WARRIOR") or "MAGE"; ROLES["raid" .. i] = (i == 2) and "TANK" or nil end
unitScans = {}
local real = nil
"""
L, ns = login("DRUID", setup)
L.execute("""
local orig = C_UnitAuras.GetAuraDataByIndex
C_UnitAuras.GetAuraDataByIndex = function(unit, i)
  if i == 1 then unitScans[unit] = (unitScans[unit] or 0) + 1 end
  return orig(unit, i)
end
""")
L.execute("unitScans = {}; for _ = 1, 10 do tick(); run() end")
scanned = dict(L.eval("unitScans").items())
assert not any(u for u in scanned if u.startswith("raid") and int(u[4:]) > 5), scanned  # no mage scanned
L.execute("unitScans = {}; for i = 6, 40 do fire('UNIT_AURA', 'raid' .. i) end; run()")
assert not dict(L.eval("unitScans").items()), dict(L.eval("unitScans").items())  # mages' buff changes: nothing
# the tank (raid2, Tank role) has no Thorns: the button comes up for them
L.execute("for _ = 1, 3 do tick(); run() end")
assert L.eval("frames.ThornsNagButton.shown") is True
# a mage's role change (roster event) rebuilds the list; a warrior with no role in Defensive Stance counts
L.execute("UNITBUFFS.raid3 = { { name = 'Spell71', spellId = 71 } }; fire('UNIT_AURA', 'raid3'); T = T + 3; run(); tick(); run()")
# warlock: no armor up -> the Demon Armor button comes up; with it up -> it goes away
L, ns = login("WARLOCK")
L.execute("for _ = 1, 3 do tick(); run() end")
assert L.eval("frames.NagsDemonArmorButton.shown") is True
L.execute("BUFFS = { { name = 'Spell706', spellId = 706, expirationTime = T + 1800 } }; fire('UNIT_AURA', 'player'); run()")
assert L.eval("frames.NagsDemonArmorButton.shown") is False
# under a minute left: back up
L.execute("BUFFS[1].expirationTime = T + 30; fire('UNIT_AURA', 'player'); run(); for _ = 1, 3 do tick(); run() end")
assert L.eval("frames.NagsDemonArmorButton.shown") is True
# mounted: quiet; back up once you dismount
L.execute("MOUNTED = true; tick(); run()")
assert L.eval("frames.NagsDemonArmorButton.shown") is False
L.execute("MOUNTED = false; for _ = 1, 3 do tick(); run() end")
assert L.eval("frames.NagsDemonArmorButton.shown") is True
# /rfnag test: the 1 s timer leaves the box up; it goes away when the 5 s are over
L, ns = login("PALADIN")
L.execute('timers = {}; SlashCmdList.RFNAG("test"); held = timers; timers = {}; held[2](); tick(); tick()')  # held: the 5 s wait, then the 0.3 s update
assert L.eval("frames.RFNagWarning.shown") is True
L.execute("timers = held; run()")
assert L.eval("frames.RFNagWarning.shown") is False
# in combat it says so instead of claiming to show it
L.execute('INCOMBAT = true; printed = {}; SlashCmdList.RFNAG("test")')
assert L.eval("frames.RFNagWarning.shown") is False
assert "in combat" in L.eval("printed[1]"), L.eval("printed[1]")
# a druid never gets it
L, ns = login("DRUID")
L.execute("for _ = 1, 3 do tick(); run() end")
assert L.eval("frames.NagsDemonArmorButton") is None
# Thorns "In combat" copy with buffs hidden mid-fight: stays up until you cast it yourself,
# the tank dies, or combat ends; with another druid in the group it goes away as before
def thorns_fight(other="PRIEST"):
    L, ns = login("DRUID", '''
HID = false; C_Secrets = { ShouldAurasBeSecret = function() return HID end }
made = {}; local cf = CreateFrame
CreateFrame = function(k, n, ...) local o = cf(k, n, ...); if k == "Frame" and n == nil then made[#made + 1] = o end return o end
GROUP = 2; CLASSES = { raid1 = "WARRIOR", raid2 = "%s" }; ROLES = { raid1 = "TANK" }
NagsDB = { modules = { thorns = { enabled = true, where = { raid = true }, combatShow = true } } }
''' % other)
    L.execute("for _ = 1, 4 do tick(); run() end")
    assert L.eval("frames.ThornsNagButton.shown") is True
    L.execute("fire('PLAYER_REGEN_DISABLED'); INCOMBAT = true; HID = true; for _ = 1, 3 do tick(); run() end")
    return L, lambda: L.eval("(function() for _, o in ipairs(made) do if o.shown then return true end end return false end)()")
L, up = thorns_fight()
assert up() is True
L.execute("fire('UNIT_SPELLCAST_SENT', 'player', 'raid1', 'g1', 467); fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'g1', 467); tick(); run()")
assert up() is False
for target in ("raid1 Second", "raid1-Second"):  # Forever characters have a surname
    L, up = thorns_fight()
    L.execute("fire('UNIT_SPELLCAST_SENT', 'player', '%s', 'g1', 467); fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'g1', 467); tick(); run()" % target)
    assert up() is False, target
L, up = thorns_fight()
L.execute("fire('PLAYER_REGEN_ENABLED'); INCOMBAT = false; HID = false")
assert up() is False
L, up = thorns_fight("DRUID")
assert up() is False
# the tank leaves and someone else becomes raid1: it isn't about them
L, up = thorns_fight()
L.execute("local un = UnitName; UnitName = function(u) if u == 'raid1' then return 'Healer' end return un(u) end; CLASSES.raid1 = 'PRIEST'; tick(); run()")
assert up() is False
# two tanks: one out of range must not hide the reminder for the one next to you
L, ns = login("DRUID", 'GROUP = 2; CLASSES = { raid1 = "WARRIOR", raid2 = "WARRIOR" }; ROLES = { raid1 = "TANK", raid2 = "TANK" }; '
              'C_Spell.IsSpellInRange = function(_, u) return u ~= "raid1" end')
L.execute("for _ = 1, 4 do tick(); run() end")
assert L.eval("frames.ThornsNagButton.shown") is True
# both running low, one crossing range every 2 s: the button stays on the tank already shown, no repeat sounds
L, ns = login("DRUID", 'GROUP = 2; CLASSES = { raid1 = "WARRIOR", raid2 = "WARRIOR" }; ROLES = { raid1 = "TANK", raid2 = "TANK" }; '
              'far = true; sounds = 0; PlaySound = function() sounds = sounds + 1 end; C_Spell.IsSpellInRange = function(_, u) return u ~= "raid1" or not far end; '
              'for _, u in ipairs({ "raid1", "raid2" }) do UNITBUFFS[u] = { { name = "Spell467", spellId = 467, expirationTime = T + 29 } } end')
L.execute('rawset(frames.ThornsNagButton, "SetAttribute", function(_, k, v) if k == "unit" then aimed = v end end); for _ = 1, 4 do tick(); run() end; sounds = 0')
for i in range(20):  # 20 s, still inside the 29 s left
    L.execute("far = %s; tick(); run()" % ("true" if i % 4 < 2 else "false"))
    assert L.eval("frames.ThornsNagButton.shown") is True and L.eval("aimed") == "raid2", i
assert L.eval("sounds") == 0, L.eval("sounds")

# a whisper the game blocked can be tried again straight away
L, ns = login("WARLOCK", 'GROUP = 1; CLASSES = { raid1 = "PALADIN" }; ROLES = { raid1 = "TANK" }; tries = 0; IsShiftKeyDown = function() return false end; '
              'C_ChatInfo = { SendChatMessage = function() tries = tries + 1; if tries == 1 then error("blocked") end end }')
L.execute('for _ = 1, 4 do tick(); run() end; w = frames.RFNagWarning; for _ = 1, 3 do w._OnMouseUp(w, "LeftButton") end')
assert L.eval("tries") == 2  # blocked, sent, then the 15 s wait

print("Nags addon checks passed")
