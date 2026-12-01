-- Contract snag-ball-ids, 0.17.42: Snag publishes
-- mod.exports.snag_quest.snagBallIds = { [id] = true } for every key of
-- SNAG_BALL_TIERS. Runs the REAL export block, and checks the tier table in
-- main.lua still names the six balls the reader's fallback lists.
-- usage, from the repo root: luajit tests/snag_ball_ids_probe.lua [main.lua]
local f = assert(io.open(arg[1] or "main.lua", "rb")); local src = f:read("*a"); f:close()
local fails, passes = 0, 0
local function check(label, ok)
  if ok then passes = passes + 1 else fails = fails + 1; print("FAIL " .. label) end
end
local a = assert(src:find("      for id in pairs(SNAG_BALL_TIERS) do ids[id] = true end", 1, true), "export not found")
local s = assert(src:find("    do\n", a - 80, true), "block start not found")
local e = assert(src:find("    end\n", a, true), "block end not found")
local body = src:sub(s, e + #"    end\n")

local SIX = { "SNAG_BALL", "HEIST_BALL", "KINGPIN_BALL", "TEAM_R_BALL", "TEAM_R_GREAT_BALL", "CLONE_BALL" }
local tiers = {}
for _, id in ipairs(SIX) do tiers[id] = { name = id } end
local mod = { exports = { snag_quest = {} } }
assert(load(body, "export", "t", setmetatable({ mod = mod, SNAG_BALL_TIERS = tiers }, { __index = _G })))()
local set = mod.exports.snag_quest.snagBallIds
check("export is a table", type(set) == "table")
local n = 0
for k, v in pairs(set or {}) do n = n + 1; check(k .. " = true", v == true) end
check("six ids", n == 6)
for _, id in ipairs(SIX) do check("has " .. id, set and set[id] == true) end
check("a copy, not the tier table", set ~= tiers)

-- The real tier table still holds the six (a rename would leave the reader's fallback stale).
local t0 = assert(src:find("local SNAG_BALL_TIERS = {", 1, true))
local t1 = assert(src:find("\n    }\n", t0, true))
local tierSrc = src:sub(t0, t1)
for _, id in ipairs(SIX) do check("SNAG_BALL_TIERS has " .. id, tierSrc:find("\n      " .. id .. " = {", 1, true) ~= nil) end

print(("%d passed, %d failed"):format(passes, fails))
print(fails == 0 and "ALL PASS" or "FAILED")
os.exit(fails == 0 and 0 or 1)
