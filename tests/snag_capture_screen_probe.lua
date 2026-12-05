-- A snag that leaves the trainer more Pokemon must not leave the battle
-- blank, 0.17.48 (REQUESTS 1600 note 27, starred: BEA's TYROGUE).
-- Engine v0.4.6+ clearCaptureScreen sets captureScreen = "cleared" and never
-- resets it; drawPics/drawEnemyHud/drawPlayerHud/drawBottom all return while
-- it is set. Runs the REAL snag-replace arm of Snag's advanceQueue wrapper.
-- usage, from the repo root: luajit tests/snag_capture_screen_probe.lua [main.lua]
local f = assert(io.open(arg[1] or "main.lua", "rb")); local src = f:read("*a"); f:close()
local fails, passes = 0, 0
local function check(label, ok)
  if ok then passes = passes + 1 else fails = fails + 1; print("FAIL " .. label) end
end
local a = assert(src:find("      BattleState.advanceQueue = function(self)", 1, true), "wrapper not found")
local b = assert(src:find("\n      BattleState.throwBallAtTrainer = function", a, true), "wrapper end not found")
local BattleState = {}
local env = setmetatable({ BattleState = BattleState,
  originals = { advanceQueue = function() return "original" end } }, { __index = _G })
assert(load(src:sub(a, b), "wrapper", "t", env))()

local function run(screen)
  local foe, next_ = { species = "TYROGUE", hp = 20 }, { species = "MACHOP", hp = 30 }
  local advanced = 0
  local self = {
    queue = { { kind = "snag-replace" } },
    captureScreen = screen, captureFade = nil, dexPicMon = foe,
    battle = { enemy = foe, enemyParty = { foe, next_ }, enemyIndex = 1, caughtHandled = true,
      resolveFaints = function(b) b.handledAtFaint = b.caughtHandled end,
      takeEvents = function() return {} end },
    pushAll = function() end,
    advanceQueue = function() advanced = advanced + 1 end,
  }
  BattleState.advanceQueue(self)
  return self, advanced
end

local s, adv = run("cleared")
check("cleared capture screen is reset", s.captureScreen == nil)
check("dex pic mon dropped", s.dexPicMon == nil)
check("snag still replaces the foe with a fainted ghost", s.battle.enemy.hp == 0
  and s.battle.enemy.species == "TYROGUE" and s.battle.enemyParty[2].species == "MACHOP")
check("queue carries on", adv == 1)
-- Note 16: the ghost's faint award must not see the catch flag, or Modern
-- Battles' EXP. SHARE pays the bench nothing.
check("faint EXP paid with caughtHandled clear", s.battle.handledAtFaint == nil)

s = run("naming")
check("an active naming screen is left alone", s.captureScreen == "naming")
s = run(nil)
check("no capture screen: unchanged", s.captureScreen == nil)

print(("%d passed, %d failed"):format(passes, fails))
print(fails == 0 and "ALL PASS" or "FAILED")
os.exit(fails == 0 and 0 or 1)
