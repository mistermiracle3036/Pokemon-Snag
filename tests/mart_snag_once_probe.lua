-- Red's marts list SNAG BALL once, 0.17.40. Runs the REAL
-- Data.textEntry wrapper from main.lua:
--   * a vanilla shelf gains one SNAG BALL;
--   * a shelf another mod already gave SNAG BALL keeps exactly one;
--   * the engine's own entry table is never modified.
-- usage, from the repo root: luajit tests/mart_snag_once_probe.lua [main.lua]
local f = assert(io.open(arg[1] or "main.lua", "rb")); local src = f:read("*a"); f:close()
local fails, passes = 0, 0
local function check(label, ok)
  if ok then passes = passes + 1 else fails = fails + 1; print("FAIL " .. label) end
end
local a = assert(src:find("      Data.textEntry = function(self, mapLabel, textConst)", 1, true), "wrapper not found")
local b = assert(src:find("\n        return entry\n      end\n", a, true), "end of wrapper not found")
local body = src:sub(a, b + #"\n        return entry\n      end\n")

local shelf
local env = setmetatable({
  Data = {},
  SNAG_BALL_MARTS = { LAVENDER_MART = { "TEXT_MART" } },
  sellSnagBallsUnlocked = function() return true end,
  vanillaTextEntry = function() return shelf end,
}, { __index = _G })
assert(load(body, "wrapper", "t", env))()
local function count(list, id)
  local n = 0
  for _, v in ipairs(list) do if v == id then n = n + 1 end end
  return n
end

shelf = { mart = { "POKE_BALL", "POTION" } }
local got = env.Data.textEntry(nil, "LAVENDER_MART", "TEXT_MART")
check("vanilla shelf: one SNAG BALL", count(got.mart, "SNAG_BALL") == 1)
check("vanilla shelf: engine entry untouched", count(shelf.mart, "SNAG_BALL") == 0)

shelf = { mart = { "POKE_BALL", "SNAG_BALL", "GREAT_BALL" } }
got = env.Data.textEntry(nil, "LAVENDER_MART", "TEXT_MART")
check("already stocked: still one SNAG BALL", count(got.mart, "SNAG_BALL") == 1)
check("already stocked: rest kept", #got.mart == 3)

print(("%d passed, %d failed"):format(passes, fails))
print(fails == 0 and "ALL PASS" or "FAILED")
os.exit(fails == 0 and 0 or 1)
