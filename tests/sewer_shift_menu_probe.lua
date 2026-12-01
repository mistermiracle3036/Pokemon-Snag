-- Sewers circuit SHIFT menu shows the round's party, 0.17.39.
-- Engine v0.4.8 BattleState:openShiftParty opens Gen2PartyMenu with no
-- `party`, so it fell back to save.party while Battle:shiftSwitch reads the
-- picked row against the round's three entrants. Runs the REAL wrapper from
-- main.lua against a fake PartyMenu:
--   * live round + battle menu with no party -> the round's party;
--   * the caller's opts table is not modified;
--   * a menu that already names its party, a field menu, or no live round
--     are passed through untouched;
--   * the wrapper is stash-originals (a reload does not stack it).
-- usage, from the repo root: luajit tests/sewer_shift_menu_probe.lua [main.lua]
local f = assert(io.open(arg[1] or "main.lua", "rb")); local src = f:read("*a"); f:close()
local fails, passes = 0, 0
local function check(label, ok)
  if ok then passes = passes + 1 else fails = fails + 1; print("FAIL " .. label) end
end

local a = assert(src:find("      local ok2, err2 = pcall(function()", 1, true), "SHIFT menu wrapper not found")
local b = assert(src:find("      if not ok2 then", a, true), "end of SHIFT menu wrapper not found")
local body = src:sub(a, b - 1)

local seen
local base = function(_, opts) seen = opts; return "menu" end
local PartyMenu = { new = base }
local errors = {}
local entrants = { { name = "A" }, { name = "B" }, { name = "C" } }
local S = { battleActive = true, battleParty = entrants }
local env = setmetatable({
  S = S, errs = function(...) errors[#errors + 1] = string.format(...) end,
  require = function(name) assert(name == "src.ui.gen2.PartyMenu", name); return PartyMenu end,
}, { __index = _G })
local function install() assert(load(body, "wrapper", "t", env))() end
install()

local shift = { prompt = "which", battle = true }
check("returns the menu", PartyMenu.new("game", shift) == "menu")
check("live round: menu shows the round's party", seen and seen.party == entrants)
check("live round: other options kept", seen.prompt == "which" and seen.battle == true)
check("caller's opts untouched", shift.party == nil)

local own = { battle = true, party = { "x" } }
PartyMenu.new("game", own)
check("a menu that names its party keeps it", seen == own)

local field = { prompt = "choose" }
PartyMenu.new("game", field)
check("field menu untouched", seen == field and seen.party == nil)

S.battleActive = false
local after = { battle = true }
PartyMenu.new("game", after)
check("no live round: untouched", seen == after and seen.party == nil)

S.battleActive = true; S.battleParty = nil
local noParty = { battle = true }
PartyMenu.new("game", noParty)
check("round without a recorded party: untouched", seen == noParty)

-- Reload: a second install must wrap the ORIGINAL, not the wrapper.
S.battleParty = entrants
install()
check("stash keeps the original", PartyMenu._snagOriginals.new == base)
local again = { battle = true }
PartyMenu.new("game", again)
check("after reload: still scoped once", seen.party == entrants)
check("no install errors", #errors == 0)

print(("%d passed, %d failed"):format(passes, fails))
print(fails == 0 and "ALL PASS" or "FAILED")
os.exit(fails == 0 and 0 or 1)
