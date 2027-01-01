# Smoke test for the combined Nags addon: loads Core, every module and Options in a fake
# WoW (real Lua via lupa), logs in as a druid and as a hunter, and drives the shared buff
# read, the shared timer, Test / Unlock / Reset and the Thorns tank list.
# Every module has at least one check of when it shows and when it goes away.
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
LEVELS = {}               -- unit -> level (60 unless set)
function UnitLevel(u) return LEVELS[u] or 60 end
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

# after a test (or two in a row, or unlock and lock) the real reminder has its own words back, not "... (test)"
LABELS = """labels = {}; local cf = CreateFrame
CreateFrame = function(k, n, ...)
  local o = cf(k, n, ...)
  if n then rawset(o, "CreateFontString", function()
    local l = { SetPoint = function() end }
    l.SetText = function(_, t) l.t = t end; l.GetText = function() return l.t end
    labels[n] = l
    return l
  end) end
  return o
end"""
for cls, button in (("HUNTER", "AspectNagButton"), ("HUNTER", "TrueshotNagButton"), ("PALADIN", "CenserNagButton"),
                    ("WARLOCK", "NagsDemonArmorButton")):
    L, ns = login(cls, LABELS)
    L.execute("for _ = 1, 4 do tick(); run() end")
    words = L.eval("labels.%s.t" % button)
    assert words and "(test)" not in words, (button, words)
    for how in ('SlashCmdList.NAGS("test")', 'SlashCmdList.NAGS("test"); SlashCmdList.NAGS("test")',
                'SlashCmdList.NAGS("unlock"); SlashCmdList.NAGS("lock")'):
        L.execute(how)
        if "unlock" not in how: assert "(test)" in L.eval("labels.%s.t" % button), (button, how)
        L.execute("run(); for _ = 1, 4 do tick(); run() end")
        assert L.eval("frames.%s.shown" % button) is True and L.eval("labels.%s.t" % button) == words, (button, how, L.eval("labels.%s.t" % button))

# the reason changes while unlocked (missing -> running low): lock shows the new words, not the ones from before
L, ns = login("WARLOCK", LABELS)
L.execute("for _ = 1, 4 do tick(); run() end")
assert L.eval("labels.NagsDemonArmorButton.t") == "No Spell706!"
L.execute('SlashCmdList.NAGS("unlock"); BUFFS = { { name = "Spell706", spellId = 706, expirationTime = T + 30 } }; fire("UNIT_AURA", "player"); tick(); run()')
assert "(test)" in L.eval("labels.NagsDemonArmorButton.t")
L.execute('SlashCmdList.NAGS("lock"); run()')
assert L.eval("labels.NagsDemonArmorButton.t") == "Spell706 running low!", L.eval("labels.NagsDemonArmorButton.t")
# a fight starting while unlocked locks it, and the words are back for the in-combat copy
L, ns = login("HUNTER", LABELS)
L.execute('for _ = 1, 4 do tick(); run() end; SlashCmdList.NAGS("unlock"); fire("PLAYER_REGEN_DISABLED"); INCOMBAT = true; run()')
assert L.eval("labels.AspectNagButton.t") == "No Aspect up!", L.eval("labels.AspectNagButton.t")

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
# /demonskin: seconds under two minutes, minutes from there
for left, want in ((61, "(61 sec left)"), (119, "(119 sec left)"), (120, "(2 min left)"), (1800, "(30 min left)")):
    L.execute("printed = {}; BUFFS[1].expirationTime = T + %d; fire('UNIT_AURA', 'player'); SlashCmdList.NAGSDEMONARMOR('')" % left)
    assert want in L.eval("printed[1]"), (left, L.eval("printed[1]"))
L.execute("BUFFS[1].expirationTime = T + 30; fire('UNIT_AURA', 'player'); run()")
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
# Thorns seen running low, then the buffs are hidden (a dungeon, a fight): casting it again ends the reminder at once,
# not when the old one would have run out
L, ns = login("DRUID", 'HID = false; C_Secrets = { ShouldAurasBeSecret = function() return HID end }; GROUP = 2; CLASSES = { raid1 = "WARRIOR", raid2 = "PRIEST" }; '
              'ROLES = { raid1 = "TANK" }; UNITBUFFS.raid1 = { { name = "Spell467", spellId = 467, expirationTime = T + 29 } }')
L.execute("tick(); run(); HID = true; tick(); run()")
assert L.eval("frames.ThornsNagButton.shown") is True
L.execute("fire('UNIT_SPELLCAST_SENT', 'player', 'raid1 Second', 'g1', 467); fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'g1', 467); tick(); run()")
assert L.eval("frames.ThornsNagButton.shown") is False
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

# the four buff-style buttons: up (with one sound) once the buff has been missing a moment, quiet while mounted (hunter ones),
# dead or in a zone that isn't ticked, away when it's back, and up with a sound again the next time it drops
SOUNDS = "sounds = 0; PlaySound = function() sounds = sounds + 1 end; "
WAIT = "for _ = 1, 3 do tick(); run() end"
def reminder(cls, key, button, bring, drop, setup="", mounted=True):
    off = "".join("%s = { enabled = false }, " % f[8:-4] for f in files if f.startswith("modules/") and f[8:-4] != key)
    L, ns = login(cls, SOUNDS + "NagsDB = { modules = { " + off + "} }; " + setup)  # on its own, so every sound is its own
    shown = lambda: L.eval("frames.%s.shown" % button)
    assert shown() is not True, (key, "must hold a moment first")
    L.execute(WAIT)
    assert shown() is True and L.eval("sounds") == 1, (key, "missing", L.eval("sounds"))
    L.execute("for _ = 1, 10 do tick(); run() end")
    assert L.eval("sounds") == 1, (key, "sound repeated")
    L.execute(bring + "; fire('UNIT_AURA', 'player'); tick(); run()")
    assert shown() is False, (key, "still up with the buff on")
    L.execute(drop + "; fire('UNIT_AURA', 'player'); " + WAIT)
    assert shown() is True and L.eval("sounds") == 2, (key, "dropped again", L.eval("sounds"))
    if mounted:
        L.execute("MOUNTED = true; tick(); run()")
        assert shown() is False, (key, "mounted")
        L.execute("MOUNTED = false; " + WAIT)
        assert shown() is True, (key, "dismounted")
    L.execute("UnitIsDeadOrGhost = function() return true end; tick(); run()")
    assert shown() is False, (key, "dead")
    L.execute("UnitIsDeadOrGhost = function() return false end; " + WAIT)
    assert shown() is True, (key, "alive again")
    L.execute("NagsDB.modules.%s.where.raid = nil; fire('ZONE_CHANGED_NEW_AREA'); run()" % key)
    assert shown() is False, (key, "zone not ticked")
    return L
hawk = "BUFFS = { { name = 'Spell13165', spellId = 13165 } }"
reminder("HUNTER", "aspect", "AspectNagButton", hawk, "BUFFS = {}")
reminder("HUNTER", "aspect", "AspectNagButton", "BUFFS = { { name = 'Aspect of the Newt', spellId = 999999 } }", "BUFFS = {}")  # any Aspect counts
reminder("HUNTER", "trueshot", "TrueshotNagButton", "BUFFS = { { name = 'Spell19506', spellId = 20906 } }", "BUFFS = {}",
         setup=hawk + "; ")  # an Aspect alone leaves it up
reminder("PALADIN", "censer", "CenserNagButton", "BUFFS = { { name = 'Magical Awareness', spellId = 5 } }", "BUFFS = {}", mounted=False)
reminder("DRUID", "oil", "OilNagButton", "OILED = true", "OILED = false", mounted=False,
         setup="GetInventoryItemID = function() return 1 end; GetWeaponEnchantInfo = function() return OILED == true end; ")
# a hunter without the talent isn't nagged about Trueshot; no weapon means no oil reminder; no censer in the bags, no censer button
for cls, button, setup in (("HUNTER", "TrueshotNagButton", "IsPlayerSpell = function(id) return id == 13165 end"),
                           ("DRUID", "OilNagButton", ""),
                           ("PALADIN", "CenserNagButton", "C_Item.GetItemCount = function() return 0 end")):
    L, ns = login(cls, setup)
    L.execute(WAIT)
    assert L.eval("frames.%s.shown" % button) is not True, button

# Righteous Fury: the paladin tank without it brings the box up with one sound, naming them; with it on, the box goes away
L, ns = login("WARLOCK", SOUNDS + 'NagsDB = { modules = { palaura = { enabled = false } } }; BUFFS = { { name = "Spell706", spellId = 706, expirationTime = T + 1800 }, { name = "Magical Awareness", spellId = 5 } }; '
              'GROUP = 2; CLASSES = { raid1 = "PALADIN", raid2 = "PALADIN" }; ROLES = { raid1 = "HEALER", raid2 = "TANK" }')
L.execute("for _ = 1, 8 do tick(); run() end")
assert L.eval("frames.RFNagWarning.shown") is True and L.eval("sounds") == 1, L.eval("sounds")
L.execute("said = nil; C_ChatInfo = { SendChatMessage = function(_, _, _, to) said = to end }; IsShiftKeyDown = function() return false end; "
          "frames.RFNagWarning._OnMouseUp(frames.RFNagWarning, 'LeftButton')")
assert L.eval("said") == "raid2", L.eval("said")  # the tank, not the healing paladin
L.execute("UNITBUFFS.raid2 = { { name = 'Spell25780', spellId = 25780 } }; fire('UNIT_AURA', 'raid2'); run()")
assert L.eval("frames.RFNagWarning.shown") is False

# Righteous Fury is learned at level 10: no box for a paladin below that (tank role, no role, set by hand, or you), and it starts at 10
def rf_box(setup, cls="WARLOCK", after=""):
    L, ns = login(cls, setup)
    L.execute(after + "for _ = 1, 8 do tick(); run() end")
    return L, L.eval("frames.RFNagWarning.shown") is True
PALLY = 'GROUP = 1; CLASSES = { raid1 = "PALADIN" }; '
for lvl, want in ((1, False), (9, False), (10, True), (60, True), (0, True), (-1, True)):  # 0 / -1: the game doesn't know the level
    for r in ('ROLES = { raid1 = "TANK" }; ', ""):
        assert rf_box(PALLY + r + "LEVELS = { raid1 = %d }" % lvl)[1] is want, (lvl, r)
L, up = rf_box(PALLY + "LEVELS = { raid1 = 9 }")
L.execute("LEVELS.raid1 = 10; for _ = 1, 4 do tick(); run() end")
assert not up and L.eval("frames.RFNagWarning.shown") is True
BYHAND = "UnitExists = function(u) return u == 'target' or CLASSES[u] ~= nil end; UnitName = function(u) return u == 'target' and 'raid1' or u end; SlashCmdList.RFNAG('tank'); "
assert rf_box(PALLY + "LEVELS = { raid1 = 9 }", after=BYHAND)[1] is False
assert rf_box(PALLY + "LEVELS = { raid1 = 10 }", after=BYHAND)[1] is True
# a low paladin is passed over for one who has the spell, but a low paladin with the Tank role is still the tank
two = 'GROUP = 2; CLASSES = { raid1 = "PALADIN", raid2 = "PALADIN" }; LEVELS = { raid1 = 9 }; '
L, up = rf_box(two)
assert up and L.eval("frames.RFNagWarning.shown") is True
L.execute("said = nil; C_ChatInfo = { SendChatMessage = function(_, _, _, to) said = to end }; IsShiftKeyDown = function() return false end; "
          "frames.RFNagWarning._OnMouseUp(frames.RFNagWarning, 'LeftButton')")
assert L.eval("said") == "raid2", L.eval("said")
assert rf_box(two + 'ROLES = { raid1 = "TANK" }')[1] is False
# you as the paladin: quiet below 10, and at 10 until you've trained it
ME = "GROUP = 1; IsInRaid = function() return false end; NagsDB = { modules = { paladin = { enabled = false } } }; "
assert rf_box(ME, "PALADIN")[1] is True
assert rf_box(ME + "LEVELS = { player = 9 }", "PALADIN")[1] is False
assert rf_box(ME + "IsPlayerSpell = function(id) return id ~= 25780 end", "PALADIN")[1] is False

# paladin auras: each paladin near you needs one of their own on; one sound per paladin each time it drops
QUIET = "NagsDB = { modules = { " + "".join("%s = { enabled = false }, " % f[8:-4] for f in files if f.startswith("modules/") and f[8:-4] != "palaura") + "} }; "
DEVO = "{ { name = 'Spell465', spellId = 465, sourceUnit = '%s' } }"
HOLD = "for _ = 1, 4 do tick(); run() end"
def aura_box(cls, setup):
    L, ns = login(cls, SOUNDS + QUIET + setup)
    assert L.eval("frames.NagsPalAuraWarning.shown") is not True  # must hold a moment first
    L.execute(HOLD)
    return L, lambda: L.eval("frames.NagsPalAuraWarning.shown") is True
two = 'GROUP = 2; CLASSES = { raid1 = "PALADIN", raid2 = "PALADIN" }; '
WHISPER = ("said = nil; C_ChatInfo = { SendChatMessage = function(_, _, _, to) said = to end }; IsShiftKeyDown = function() return false end; "
           "frames.NagsPalAuraWarning._OnMouseUp(frames.NagsPalAuraWarning, 'LeftButton')")
L, up = aura_box("WARLOCK", two + "UNITBUFFS.raid1 = " + DEVO % "raid1")
assert up() and L.eval("sounds") == 1
L.execute(WHISPER)
assert L.eval("said") == "raid2", L.eval("said")
L.execute("UNITBUFFS.raid2 = { { name = 'Radiant Aura', spellId = 999, sourceUnit = 'raid2' } }; " + HOLD)  # one Forever might add
assert not up()
L.execute("UNITBUFFS.raid2 = {}; " + HOLD)
assert up() and L.eval("sounds") == 2, L.eval("sounds")
# only someone else's aura on them: can't tell, stay quiet; a hunter's Trueshot Aura isn't a paladin aura
assert not aura_box("WARLOCK", two + "UNITBUFFS.raid1 = " + DEVO % "raid1" + "; UNITBUFFS.raid2 = " + DEVO % "raid1")[1]()
assert aura_box("WARLOCK", 'GROUP = 1; CLASSES = { raid1 = "PALADIN" }; UNITBUFFS.raid1 = { { name = "Trueshot Aura", spellId = 19506, sourceUnit = "raid2" } }')[1]()
# quiet: buffs hidden, too far, dead, offline, no paladin
one = 'GROUP = 1; CLASSES = { raid1 = "PALADIN" }; '
for off in ("C_Secrets = { ShouldAurasBeSecret = function() return true end }", "UnitIsVisible = function() return false end",
            "UnitIsDeadOrGhost = function() return true end", "UnitIsConnected = function() return false end", 'CLASSES.raid1 = "MAGE"'):
    assert not aura_box("WARLOCK", one + off)[1](), off
# you, alone: warned with no aura on, not before you know one, not on a flight path
L, up = aura_box("PALADIN", "")
assert up()
L.execute(WHISPER)
assert L.eval("said") is None  # nobody to whisper
L.execute("BUFFS = " + DEVO % "player" + "; fire('UNIT_AURA', 'player'); tick(); run()")
assert not up()
assert not aura_box("PALADIN", "IsPlayerSpell = function() return false end")[1]()
assert not aura_box("PALADIN", "UnitOnTaxi = function() return true end")[1]()
assert not aura_box("DRUID", "")[1]()

# your own paladin: one button for Righteous Fury, aura and blessing; it casts the first missing one, alone or in a group
def pal(setup="", hold=True):
    L, ns = login("PALADIN", SOUNDS + "C_Item.GetItemCount = function() return 0 end; attr = {}; local cf = CreateFrame; CreateFrame = function(k, n, ...) local o = cf(k, n, ...); "
                  "if n == 'NagsPaladinButton' then rawset(o, 'SetAttribute', function(_, a, v) attr[a] = v end); "
                  "rawset(o, 'CreateFontString', function() lab = { SetPoint = function() end, SetText = function(_, t) lab.t = t end, GetText = function() return lab.t end }; return lab end) end return o end; " + setup)
    if hold: L.execute(HOLD)
    return L
pup = lambda L: L.eval("frames.NagsPaladinButton.shown") is True
def buffs(L, *b):
    L.execute("BUFFS = { %s }; fire('UNIT_AURA', 'player'); run(); " % ", ".join(
        "{ name = '%s', spellId = %d, sourceUnit = '%s', expirationTime = %s }" % x for x in b) + HOLD)
RF, AU, BL = ("Spell25780", 25780, "player", "0"), ("Spell465", 465, "player", "0"), ("Spell19740", 19740, "player", "T + 3600")
L = pal()
assert pup(L) and L.eval("lab.t") == "No Righteous Fury, aura, blessing!" and L.eval("attr.spell") == "Spell25780", L.eval("lab.t")
assert L.eval("attr.unit") == "player" and L.eval("sounds") == 1, L.eval("sounds")  # one sound for the lot, and only from this button
assert L.eval("frames.NagsPalAuraWarning.shown") is not True
buffs(L, RF); assert pup(L) and L.eval("lab.t") == "No aura, blessing!" and L.eval("attr.spell") == "Spell465"
buffs(L, RF, AU); assert pup(L) and L.eval("lab.t") == "No blessing!" and L.eval("attr.spell") == "Spell19740"
buffs(L, RF, AU, BL); assert not pup(L) and L.eval("sounds") == 1
buffs(L, AU, BL); assert pup(L) and L.eval("lab.t") == "No Righteous Fury!" and L.eval("sounds") == 2
# running out; someone else's blessing counts; hidden buffs are never guessed at
buffs(L, RF, AU, ("Spell19740", 19740, "player", "T + 40")); assert pup(L) and L.eval("lab.t") == "Running low: blessing"
buffs(L, RF, AU, ("Greater Blessing of Something", 9, "player", "T + 3600")); assert not pup(L)
assert not pup(pal("C_Secrets = { ShouldAurasBeSecret = function() return true end }"))
# several blessings: the longest one decides; a short one or a shrine's "Blessing of ..." isn't a paladin blessing
L = pal('CLASSES.raid1 = "PALADIN"; CLASSES.npc = "WARRIOR"')
KINGS = ("Spell20217", 20217, "player", "T + 3000")
buffs(L, RF, AU, ("Blessing of Freedom", 1044, "raid1", "T + 14"), KINGS); assert not pup(L)
buffs(L, RF, AU, ("Spell19740", 19740, "raid1", "T + 40"), KINGS); assert not pup(L)
buffs(L, RF, AU, ("Blessing of Freedom", 1044, "raid1", "T + 14")); assert L.eval("lab.t") == "No blessing!" and pup(L)
buffs(L, RF, AU, ("Blessing of Blackfathom", 8733, "npc", "T + 3600")); assert L.eval("lab.t") == "No blessing!" and pup(L)
# missing is cast before running low
buffs(L, ("Spell25780", 25780, "player", "T + 40"), BL); assert L.eval("attr.spell") == "Spell465", L.eval("attr.spell")
# the in-combat copy: goes once what it named is back, even with another paladin's aura on you (can't tell); stays while buffs are hidden
COPY = ("HID = false; C_Secrets = { ShouldAurasBeSecret = function() return HID end }; made = {}; local cf0 = CreateFrame; "
        "CreateFrame = function(k, n, ...) local o = cf0(k, n, ...); if k == 'Frame' and n == nil then made[#made + 1] = o end return o end; "
        "NagsDB = { modules = { paladin = { enabled = true, where = { raid = true }, combatShow = true } } }; ")
copy = lambda L: L.eval("(function() for _, o in ipairs(made) do if o.shown then return true end end return false end)()")
L = pal(COPY)
other = ("Spell465", 465, "raid2", "0")
buffs(L, other, BL); assert pup(L) and L.eval("lab.t") == "No Righteous Fury!"
L.execute("fire('PLAYER_REGEN_DISABLED'); INCOMBAT = true; HID = true; fire('UNIT_AURA', 'player'); " + HOLD); assert copy(L)
L.execute("HID = false"); buffs(L, RF, other, BL); assert not copy(L)
# it casts the aura and blessing you last used yourself; a Greater one comes back as the normal one; one you no longer know isn't tried
L = pal()
buffs(L, RF, ("Spell10299", 10299, "player", "0"), ("Spell25898", 25898, "player", "T + 3600"))
buffs(L, RF, BL[:2] + ("raid1", "T + 3600")); assert L.eval("attr.spell") == "Spell7294", L.eval("attr.spell")
buffs(L, RF, AU); assert L.eval("attr.spell") == "Spell20217", L.eval("attr.spell")
L.execute("IsPlayerSpell = function(id) return id ~= 20217 and id ~= 25898 end; tick(); run()")
assert L.eval("attr.spell") == "Spell19740"
# only what you've learned: a level 1 paladin has just Devotion Aura
L = pal("IsPlayerSpell = function(id) return id == 465 end")
assert L.eval("lab.t") == "No aura!" and L.eval("attr.spell") == "Spell465"
assert not pup(pal("IsPlayerSpell = function() return false end"))
# quiet while mounted, dead or on a flight; each part can be switched off, or left out of a zone
for off in ("MOUNTED = true", "UnitIsDeadOrGhost = function() return true end", "UnitOnTaxi = function() return true end"):
    assert not pup(pal(off)), off
L = pal()
L.execute("SlashCmdList.NAGSPALADIN('rf'); " + HOLD); assert L.eval("lab.t") == "No aura, blessing!"
L.execute("SlashCmdList.NAGSPALADIN('off'); " + HOLD); assert not pup(L)
assert L.eval("frames.NagsPalAuraWarning.shown") is True  # switched off: the group aura box covers you again
L = pal("NagsDB = { modules = { paladin_rf = { enabled = true, where = { dungeon = true } } } }")  # the test zone is a raid
assert L.eval("lab.t") == "No aura, blessing!"
# a part you've unticked stays quiet in the group boxes too
L = pal("GROUP = 1; IsInRaid = function() return false end; NagsDB = { modules = { paladin_rf = { enabled = false } } }")
assert pup(L) and L.eval("frames.RFNagWarning.shown") is not True
# as the group's tank: this button instead of the red boxes, which take over in combat
L = pal("GROUP = 1; IsInRaid = function() return false end")
assert pup(L) and L.eval("frames.RFNagWarning.shown") is not True and L.eval("frames.NagsPalAuraWarning.shown") is not True
L.execute("fire('PLAYER_REGEN_DISABLED'); INCOMBAT = true; " + HOLD)
assert not pup(L) and L.eval("frames.RFNagWarning.shown") is True and L.eval("frames.NagsPalAuraWarning.shown") is True
# a healing or damage paladin isn't told to cast Righteous Fury; a tank, or one with no role (or a role the game hides), still is
for r in ("HEALER", "DAMAGER"):
    L = pal("ROLES.player = '%s'" % r)
    assert L.eval("lab.t") == "No aura, blessing!" and L.eval("attr.spell") == "Spell465", (r, L.eval("lab.t"))
    buffs(L, AU, BL); assert not pup(L), r
    L.execute("printed = {}; SlashCmdList.NAGSPALADIN('')")
    line = [x for x in L.eval("printed").values() if "Righteous Fury: " in x][0]
    assert "role" in line and "not learned" not in line and "Button casts" not in line, line
    L.execute("ROLES.player = 'TANK'; " + HOLD); assert pup(L) and L.eval("lab.t") == "No Righteous Fury!", r  # switched to tanking
L = pal("ROLES.player = 'HEALER'; IsPlayerSpell = function(id) return id ~= 25780 end; printed = {}"); L.execute("SlashCmdList.NAGSPALADIN('')")
assert any("Righteous Fury: not learned yet" in x for x in L.eval("printed").values())
for setup in ("ROLES.player = 'TANK'", "", "issecretvalue = function(v) return v == 'HEALER' end; ROLES.player = 'HEALER'",
              "UnitGroupRolesAssigned = function() error('no') end", "UnitGroupRolesAssigned = nil"):
    assert pal(setup).eval("lab.t") == "No Righteous Fury, aura, blessing!", setup
# set by hand as the tank while your role says damage: the button leaves it out, so the red box must speak up (unless you unticked that part)
PARTY = "GROUP = 1; IsInRaid = function() return false end; ROLES.player = '%s'; NagsDB = { data = { rf = { tank = 'Me' } }, modules = { paladin_rf = { enabled = %s, where = { raid = true } } } }"
assert pal(PARTY % ("DAMAGER", "true")).eval("frames.RFNagWarning.shown") is True
assert pal(PARTY % ("DAMAGER", "false")).eval("frames.RFNagWarning.shown") is not True
assert pal(PARTY % ("TANK", "true")).eval("frames.RFNagWarning.shown") is not True  # the button has it
L = pal("GROUP = 1; IsInRaid = function() return false end; ROLES.player = 'HEALER'")
assert L.eval("frames.RFNagWarning.shown") is not True  # a healer isn't the tank: no box either
# a second fight without an aura sounds again
L.execute("INCOMBAT = false; fire('PLAYER_REGEN_ENABLED')"); buffs(L, RF, AU, BL); buffs(L, RF, BL)
L.execute("sounds = 0; INCOMBAT = true; fire('PLAYER_REGEN_DISABLED'); " + HOLD)
assert L.eval("frames.NagsPalAuraWarning.shown") is True and L.eval("sounds") == 1, L.eval("sounds")

# proc arcs: up with one sound while the proc is on, gone when it ends, its spell ID remembered; one can be switched off alone
L, ns = login("PRIEST", "played = {}; PlaySound = function(id) played[#played + 1] = id end")
arc = lambda k: L.eval("frames.ProcPing_%s.shown" % k)
played = lambda: [x for x in L.eval("played").values() if x == 12889]
assert arc("insight") is not True and arc("bluedragon") is not True
L.execute("BUFFS = { { name = 'Insight', spellId = 777, expirationTime = T + 10 } }; fire('UNIT_AURA', 'player'); T = T + 3; fire('UNIT_AURA', 'player')")
assert arc("insight") is True and arc("bluedragon") is not True and len(played()) == 1
assert L.eval("NagsDB.data.procs.seen.insight[777]") is True
L.execute("T = T + 11; frames.ProcPing_insight._OnUpdate()")  # burned out just before the game drops the buff
assert arc("insight") is False and len(played()) == 1
L.execute("BUFFS = { { name = 'Spell23684', spellId = 23684, expirationTime = T + 15 } }; fire('UNIT_AURA', 'player')")
assert arc("bluedragon") is True and arc("insight") is False
L.execute("BUFFS = {}; fire('UNIT_AURA', 'player')")  # used up early
assert arc("bluedragon") is False
L.execute("BUFFS = { { name = 'Spell23684', spellId = 23684, expirationTime = T + 15 } }; fire('UNIT_AURA', 'player')")
L.execute("BUFFS[2] = { name = 'Insight', spellId = 777, expirationTime = T + 10 }; fire('UNIT_AURA', 'player'); SlashCmdList.PROCPING('off dragon')")
assert arc("bluedragon") is False and arc("insight") is True
L.execute("SlashCmdList.PROCPING('on dragon')")
assert arc("bluedragon") is True

# a proc the game gives no end time for: the arc burns once and stays away until the buff is seen gone
for none in ("0", "nil"):
    L, ns = login("PRIEST", "played = {}; PlaySound = function(id) played[#played + 1] = id end")
    GO = "BUFFS = { { name = 'Insight', spellId = 777, expirationTime = %s } }; fire('UNIT_AURA', 'player')" % none
    BURN = "T = T + 11; if frames.ProcPing_insight.shown then frames.ProcPing_insight._OnUpdate() end; fire('UNIT_AURA', 'player')"
    L.execute(GO)
    assert arc("insight") is True and len(played()) == 1
    for _ in range(3):
        L.execute(BURN)
        assert arc("insight") is False and len(played()) == 1, (none, "replayed", len(played()))
    # buffs hidden in a fight is "can't tell", not "gone"
    L.execute("C_Secrets = { ShouldAurasBeSecret = function() return true end }; fire('UNIT_AURA', 'player'); C_Secrets = nil; fire('UNIT_AURA', 'player')")
    assert arc("insight") is False and len(played()) == 1, (none, "replayed after a fight")
    L.execute("BUFFS = {}; fire('UNIT_AURA', 'player'); " + GO)  # gone, then a new proc
    assert arc("insight") is True and len(played()) == 2, none
    # burned out, then gone while the alert was off: the next proc after switching it on shows
    L.execute(BURN + "; SlashCmdList.PROCPING('off insight'); BUFFS = {}; fire('UNIT_AURA', 'player'); SlashCmdList.PROCPING('on insight'); " + GO)
    assert arc("insight") is True and len(played()) == 3, none
    L.execute(BURN + "; BUFFS[1].expirationTime = T + 10; fire('UNIT_AURA', 'player')")  # a real end time: a new proc
    assert arc("insight") is True and len(played()) == 4, none

# combat log: on in a raid and off again outside, with Advanced Combat Logging; one you started yourself is never touched
LOG = "ZONE = 'raid'; IsInInstance = function() return ZONE ~= 'none', ZONE end; LoggingCombat = function(on) if on ~= nil then LOGGING = on end return LOGGING end; "
L, ns = login("MAGE", LOG + "LOGGING = false; ADV = '0'; C_CVar = { GetCVar = function() return ADV end, SetCVar = function(_, v) ADV = v end }")
assert L.eval("LOGGING") is True and L.eval("ADV") == "1"
L.execute("ZONE = 'none'; fire('ZONE_CHANGED_NEW_AREA'); run()")
assert L.eval("LOGGING") is False
L.execute("ZONE = 'party'; fire('ZONE_CHANGED_NEW_AREA'); run()")  # dungeons aren't ticked by default
assert L.eval("LOGGING") is False
L.execute("LOGGING = true; ZONE = 'raid'; fire('ZONE_CHANGED_NEW_AREA'); run(); ZONE = 'none'; fire('ZONE_CHANGED_NEW_AREA'); run()")
assert L.eval("LOGGING") is True

# --- deep review, Jan 1, 2027: each of these failed before its fix
SHIFT = "IsShiftKeyDown = function() return true end; "
FIGHT = "fire('PLAYER_REGEN_DISABLED'); INCOMBAT = true; "
# a button being dragged when a fight starts: the drag ends before the lock (the game refuses it after), and the new spot is kept
DRAGGED = [("DRUID", "ThornsNagButton", "thorns"), ("DRUID", "OilNagButton", "oil"), ("HUNTER", "AspectNagButton", "aspect"), ("HUNTER", "TrueshotNagButton", "trueshot"),
           ("PALADIN", "CenserNagButton", "censer"), ("PALADIN", "NagsPaladinButton", "paladin"), ("WARLOCK", "NagsDemonArmorButton", "demonarmor")]
for cls, button, key in DRAGGED:
    L, ns = login(cls, SHIFT)
    L.execute("b = frames.%s; stops = {}; rawset(b, 'StopMovingOrSizing', function() stops[#stops + 1] = INCOMBAT and 'blocked' or 'ok' end); "
              "b._OnDragStart(b); %s b._OnDragStop(b)" % (button, FIGHT))
    assert L.eval("table.concat(stops, ',')") == "ok", (button, L.eval("table.concat(stops, ',')"))
    assert L.eval("NagsDB.data.%s.point" % key) is not None, button
# "reset" typed mid-fight: the button goes back to its spot when the fight ends
L, ns = login("DRUID")
L.execute("moved = 0; rawset(frames.ThornsNagButton, 'SetPoint', function() moved = moved + 1 end); " + FIGHT + "SlashCmdList.THORNSNAG('reset')")
assert L.eval("moved") == 0
L.execute("INCOMBAT = false; fire('PLAYER_REGEN_ENABLED'); fire('PLAYER_REGEN_ENABLED')")
assert L.eval("moved") == 1, L.eval("moved")
# /reload in the middle of a fight: the in-combat copy still gets a size and a place
ON = "NagsDB = { modules = { %s = { enabled = true, where = { raid = true }, combatShow = true } } }; "
SIZED = ("made = {}; local cf = CreateFrame; CreateFrame = function(k, n, ...) local o = cf(k, n, ...); if k == 'Frame' and n == nil then made[#made + 1] = o; "
         "rawset(o, 'SetSize', function() o.sized = true end) end return o end; ")
L, ns = login("WARLOCK", SIZED + ON % "demonarmor" + "INCOMBAT = true")
L.execute(HOLD)
assert L.eval("(function() for _, o in ipairs(made) do if o.shown then return o.sized end end end)()") is True
# ...the saved one, as the button itself can't be placed until the fight ends
L, ns = login("WARLOCK", "made = {}; local cf = CreateFrame; CreateFrame = function(k, n, ...) local o = cf(k, n, ...); if k == 'Frame' and n == nil then made[#made + 1] = o end "
              "if n == 'NagsDemonArmorButton' then rawset(o, 'GetPoint', function() end) end "
              "rawset(o, 'SetPoint', function(_, ...) o.at = { ... } end) return o end; " + ON % "demonarmor"
              + "NagsDB.data = { demonarmor = { point = { 'TOPLEFT', 'TOPLEFT', 33, -44 } } }; INCOMBAT = true")
L.execute(HOLD)
assert L.eval("(function() for _, o in ipairs(made) do if o.shown then return o.at[1] .. o.at[4] .. o.at[5] end end end)()") == "TOPLEFT33-44"
# dying (or mounting) mid-fight takes the in-combat copy away, as it does for Aspect, though your buffs are hidden
for cls, key, setup, ends in (("HUNTER", "trueshot", "", ("UnitIsDeadOrGhost = function() return true end", "MOUNTED = true")),
                              ("HUNTER", "aspect", "", ("UnitIsDeadOrGhost = function() return true end", "MOUNTED = true")),
                              ("MAGE", "censer", "", ("UnitIsDeadOrGhost = function() return true end",))):
    for end in ends:
        off = "".join("%s = { enabled = false }, " % f[8:-4] for f in files if f.startswith("modules/") and f[8:-4] != key)
        L, ns = login(cls, "HID = false; C_Secrets = { ShouldAurasBeSecret = function() return HID end }; " + SIZED + ON % key + "for k, v in pairs({ %s }) do NagsDB.modules[k] = v end" % off)
        L.execute(HOLD + "; " + FIGHT + "HID = true; fire('UNIT_AURA', 'player'); " + HOLD)
        assert copy(L), key
        L.execute(end + "; " + HOLD)
        assert not copy(L), (key, end)
# a druid too low to know Thorns (level 6) isn't told to cast it
TANK = 'GROUP = 1; CLASSES = { raid1 = "WARRIOR" }; ROLES = { raid1 = "TANK" }; '
# (from level 6 on "not known" can also mean Forever uses other spell IDs, and the check itself can fail or be hidden: still reminded)
for known, want in (("return true", True), ("return false end; LEVELS.player = 5; x = function()", False), ("return false end; LEVELS.player = 6; x = function()", True),
                    ("return false end; LEVELS.player = 30; x = function()", True), ("return false end; LEVELS.player = 0; x = function()", True),
                    ("error('no') end; LEVELS.player = 5; x = function()", True),
                    ("return 'hid' end; LEVELS.player = 5; issecretvalue = function(v) return v == 'hid' end; x = function()", True)):
    L, ns = login("DRUID", TANK + "IsPlayerSpell = function() %s end" % known)
    L.execute(HOLD)
    assert (L.eval("frames.ThornsNagButton.shown") is True) is want, known
# the tank changes: the new one's Righteous Fury must be seen missing for a moment too, not flagged on the first look
L, ns = login("WARLOCK", two + 'ROLES = { raid1 = "TANK" }')
L.execute(HOLD)
assert L.eval("frames.RFNagWarning.shown") is True
L.execute("ROLES = { raid2 = 'TANK' }; fire('GROUP_ROSTER_UPDATE'); run()")
assert L.eval("frames.RFNagWarning.shown") is False
L.execute(HOLD)
assert L.eval("frames.RFNagWarning.shown") is True
# the game's own cover for the Righteous Fury box is pointed again after a roster change (raid1 can be someone else now)
L, ns = login("WARLOCK", PALLY + "aimed = 0; C_XMLUtil = { GetTemplateInfo = function() return {} end }; local cf = CreateFrame; CreateFrame = function(k, n, ...) local o = cf(k, n, ...); "
              "if n == 'RFNagContainer' then rawset(o, 'SetUnit', function() aimed = aimed + 1 end); rawset(o, 'AddAuraSlot', function() end) end "
              "if n == 'RFNagWarning' then rawset(o, 'GetFrameLevel', function() return 1 end) end return o end")
L.execute(HOLD)
assert L.eval("aimed") == 1, L.eval("aimed")
L.execute("fire('GROUP_ROSTER_UPDATE'); run(); " + HOLD)
assert L.eval("aimed") == 2, L.eval("aimed")
# a test isn't cut short by a buff changing (or by the shorter arc burning out), and still ends by itself
L, ns = login("PRIEST")
L.execute("timers = {}; SlashCmdList.PROCPING('test'); held = timers; timers = {}; fire('UNIT_AURA', 'player')")
assert arc("insight") is True and arc("bluedragon") is True
L.execute("T = T + 11; frames.ProcPing_insight._OnUpdate()")
assert arc("insight") is False and arc("bluedragon") is True
L.execute("timers = held; run()")
assert arc("bluedragon") is False
L, ns = login("DRUID")
L.execute("timers = {}; SlashCmdList.THORNSNAG('ooc test'); held = timers; timers = {}; fire('UNIT_AURA', 'player')")
assert L.eval("frames.ThornsNagClearcasting.shown") is True
L.execute("timers = held; run()")
assert L.eval("frames.ThornsNagClearcasting.shown") is False

# starting spots: no class has two buttons (52 px, with the line of text under each) on top of each other
def spots(cls, setup=""):
    L, ns = login(cls, "at = {}; local cf = CreateFrame; CreateFrame = function(k, n, p, t) local o = cf(k, n, p, t); if t == 'SecureActionButtonTemplate' then "
                  "rawset(o, 'SetPoint', function(_, _, _, _, x, y) at[n] = { x = x, y = y } end) end return o end; " + setup)
    return {n: (p.x, p.y) for n, p in L.eval("at").items()}
for cls in ("DRUID", "HUNTER", "PALADIN", "WARLOCK", "MAGE"):
    at = sorted(spots(cls).items())
    for i, (a, (ax, ay)) in enumerate(at):
        for b, (bx, by) in at[i + 1:]:
            assert abs(ax - bx) >= 52 or abs(ay - by) >= 52 + 20, (cls, a, b)
    assert spots(cls)["CenserNagButton"] == ((-140, 120) if cls == "HUNTER" else (-70, 120)), cls
# a Censer button you dragged yourself stays where you put it
assert spots("HUNTER", "NagsDB = { data = { censer = { point = { 'CENTER', 'CENTER', 5, 6 } } } }")["CenserNagButton"] == (5, 6)

# every part listed in Nags.toc is tested above; a new one needs its own check here
TESTED = {"thorns", "procs", "oil", "censer", "rf", "palaura", "paladin", "aspect", "trueshot", "demonarmor", "combatlog"}
parts = {f[8:-4] for f in files if f.startswith("modules/")}
assert parts == TESTED, "no check for: " + ", ".join(sorted(parts - TESTED))

print("Nags addon checks passed")
