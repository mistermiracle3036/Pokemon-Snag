-- AURA BALL / AURA BALL+ snag a trainer's SHADOW Pokemon only, 0.17.47
-- (REQUESTS 1528 Q3b; developer via the Desk 2026-12-04, option A).
-- Runs the REAL F.auraSnag from main.lua, and checks that the trainer-throw
-- gate and the pokemon.caught provenance both admit it, while snagBallIds
-- (any-trainer-Pokemon) does not list it.
-- usage, from the repo root: luajit tests/aura_snag_probe.lua [main.lua]
local f = assert(io.open(arg[1] or "main.lua", "rb")); local src = f:read("*a"); f:close()
local fails, passes = 0, 0
local function check(label, ok)
  if ok then passes = passes + 1 else fails = fails + 1; print("FAIL " .. label) end
end
local a = src:find("    F.AURA = {", 1, true)
check("F.AURA defined", a ~= nil)
if a then
  local b = assert(src:find("\n    end\n", a, true), "auraSnag end")
  local F = {}
  assert(load(src:sub(a, b + 8), "aura", "t", setmetatable({ F = F }, { __index = _G })))()
  check("AURA at Shadow: snag", F.auraSnag("AURA_BALL", { shadow = true }) == true)
  check("AURA+ at Shadow: snag", F.auraSnag("AURA_BALL_OC", { shadow = true }) == true)
  check("AURA at ordinary: no", F.auraSnag("AURA_BALL", { species = "RATTATA" }) == false)
  check("AURA at purified: no", F.auraSnag("AURA_BALL", { purified = true }) == false)
  check("other ball at Shadow: no", F.auraSnag("ULTRA_BALL", { shadow = true }) == false)
  check("no target: no", F.auraSnag("AURA_BALL", nil) == false)
end
-- Both rule sites use it.
local throw = src:find("BattleState.throwBallAtTrainer = function(self, itemId)", 1, true)
check("throw gate admits AURA at Shadow", throw ~= nil and src:sub(throw, throw + 300):find(
  "F.auraSnag(itemId, self.battle and self.battle.enemy)", 1, true) ~= nil)
local caught = src:find('mod.events:on("pokemon.caught", function(payload)\n      if not payload or not payload.mon then return end', 1, true)
check("caught provenance admits AURA at Shadow", caught ~= nil and src:sub(caught, caught + 300):find(
  "F.auraSnag(payload.ball, payload.mon)", 1, true) ~= nil)
-- Not an any-trainer snag ball.
local tiers = src:match("local SNAG_BALL_TIERS = (%b{})")
check("AURA not in SNAG_BALL_TIERS", tiers ~= nil and not tiers:find("AURA", 1, true))

print(("%d passed, %d failed"):format(passes, fails))
print(fails == 0 and "ALL PASS" or "FAILED")
os.exit(fails == 0 and 0 or 1)
