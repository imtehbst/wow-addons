# Self-check for TrueshotNag and OilNag class/talent gating. Run: python tests/check_nags.py .
import lupa, sys
root = sys.argv[1]
TS = open(root + "/TrueshotNag/TrueshotNag.lua", encoding="utf-8").read()
OIL = open(root + "/OilNag/OilNag.lua", encoding="utf-8").read()
MOCK = r"""
CLASS, KNOWN, BUFFS, sounds, created = "HUNTER", {}, {}, 0, {}
function UnitClass() return "Hunter", CLASS end
local function obj(name)
  local o = { shown = false }
  setmetatable(o, { __index = function(t, k) return function(self, ...)
    if k == "Show" then rawset(t, "shown", true) elseif k == "Hide" then rawset(t, "shown", false)
    elseif k == "SetScript" then local n, fn = ...; rawset(t, "_" .. n, fn)
    elseif k == "CreateTexture" or k == "CreateFontString" then return obj() end
  end end })
  if name then created[name] = o end
  return o
end
UIParent = obj()
function CreateFrame(_, name) local o = obj(name); evframe = o; return o end
function IsPlayerSpell(id) return KNOWN[id] == true end
C_Spell = { GetSpellName = function(id) if id == 19506 then return "Trueshot Aura" end end, GetSpellTexture = function() return 1 end }
C_UnitAuras = { GetAuraDataByIndex = function(_, i) return BUFFS[i] end }
function UnitIsDeadOrGhost() return false end
function UnitOnTaxi() return false end
function IsMounted() return false end
function InCombatLockdown() return false end
T = 100
function GetTime() return T end
timers = {}
C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end, NewTicker = function() end }
function run() local t = timers; timers = {}; for _, f in ipairs(t) do f() end end
function PlaySound() sounds = sounds + 1 end
SOUNDKIT = { RAID_WARNING = 1 }
SlashCmdList = {}
function tick() evframe._OnEvent(evframe, "UNIT_AURA"); run(); T = T + 2; evframe._OnEvent(evframe, "UNIT_AURA"); run() end
"""
def rt(src, cls):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute(MOCK); L.globals().CLASS = cls
    L.execute(src)
    return L

# not a hunter: addon does nothing
L = rt(TS, "DRUID"); assert L.eval("created.TrueshotNagButton") is None
L = rt(TS, "HUNTER")
L.execute('evframe._OnEvent(evframe, "ADDON_LOADED", "TrueshotNag")')
b = "created.TrueshotNagButton.shown"
L.execute("tick()"); assert L.eval(b) is False  # not talented: nothing
L.execute("KNOWN[20906] = true; tick()"); assert L.eval(b) is True and L.eval("sounds") == 1
L.execute('BUFFS = { { name = "Trueshot Aura", spellId = 20906 } }; tick()'); assert L.eval(b) is False
L.execute("BUFFS = {}; tick()"); assert L.eval(b) is True and L.eval("sounds") == 2
L.execute('C_Secrets = { ShouldAurasBeSecret = function() return true end }; tick()'); assert L.eval(b) is False  # can't tell: hide
# OilNag: druid loads, hunter doesn't
assert rt(OIL, "HUNTER").eval("created.OilNagButton") is None
assert rt(OIL, "DRUID").eval("created.OilNagButton") is not None
print("nag checks passed")
