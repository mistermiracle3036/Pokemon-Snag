-- Soft reset leaves no battle flag set, 0.17.38.
-- Game2:softReset (engine v0.4.8 src/core/Game2.lua:385-390) drops the world
-- without emitting battle.ended, so every flag Snag raises when a trainer
-- engages must be cleared again on save.loading / save.created.
--   * every `<flag> = true` raised in the world.trainer_engaged handler is
--     cleared in S.clearBattleFlags (a NEW flag added there without a reset
--     fails this probe);
--   * S.clearBattleFlags really clears them when run;
--   * save.loading and save.created both call it.
-- usage, from the repo root: luajit tests/soft_reset_flags_probe.lua [main.lua]
local f = assert(io.open(arg[1] or "main.lua", "rb")); local src = f:read("*a"); f:close()
local fails, passes = 0, 0
local function check(label, ok)
  if ok then passes = passes + 1 else fails = fails + 1; print("FAIL " .. label) end
end

-- The engage handler: from its registration to the next handler.
local a = assert(src:find('mod.events:on("world.trainer_engaged"', 1, true), "engage handler not found")
local b = assert(src:find("\n    end)\n", a, true), "end of engage handler not found")
local engage = src:sub(a, b)
local raised = {}
for name in engage:gmatch("([%w_%.]+)%s*=%s*true") do
  if name:find("[bB]attleActive$") then raised[name] = true end
end
check("engage handler raises some flags", next(raised) ~= nil)

local c = assert(src:find("    function S.clearBattleFlags()", 1, true), "S.clearBattleFlags not found")
local d = assert(src:find("\n    end\n", c, true), "end of S.clearBattleFlags not found")
local body = src:sub(c, d + #"\n    end\n")
for name in pairs(raised) do
  check("cleared on reset: " .. name, body:find("\n%s*" .. name:gsub("%.", "%%.") .. "%s*=%s*false") ~= nil)
end

-- Run it: every flag up, then reset.
local env = {
  S = { battleActive = true, battleKey = "A", scopedTeam = { 1, 2, 3 } },
  R = { battleActive = true }, Z = { battleActive = true, battleName = "SNAG_ZAP_PROTON" },
  activeTrainer = {}, introBattleActive = true, contractBattleActive = true,
  ecruteakBattleActive = true, olivineBattleActive = true,
}
local chunk = assert(load(body, "clearBattleFlags", "t", env)); chunk()
env.S.clearBattleFlags()
check("S.battleActive cleared", env.S.battleActive == false)
check("S.battleKey cleared", env.S.battleKey == nil)
check("S.scopedTeam cleared", env.S.scopedTeam == nil)
check("Z.battleActive cleared", env.Z.battleActive == false)
check("Z.battleName cleared", env.Z.battleName == nil)
check("R.battleActive cleared", env.R.battleActive == false)
check("activeTrainer cleared", env.activeTrainer == nil)
for _, k in ipairs({ "introBattleActive", "contractBattleActive", "ecruteakBattleActive", "olivineBattleActive" }) do
  check(k .. " cleared", env[k] == false)
end

check("save.loading resets", src:find('mod.events:on("save.loading", function() S.clearBattleFlags() end)', 1, true) ~= nil)
check("save.created resets", src:find('mod.events:on("save.created", function() S.clearBattleFlags() end)', 1, true) ~= nil)

print(("%d passed, %d failed"):format(passes, fails))
print(fails == 0 and "ALL PASS" or "FAILED")
os.exit(fails == 0 and 0 or 1)
