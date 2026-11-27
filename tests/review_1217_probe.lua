-- (outside reviews of 0.17.31), the custody fixes in 0.17.32. Pre-phone save test:
-- each path decides whether a POKEMON or a reward reaches the save, so the REAL code from main.lua runs
-- against mocks.
--   * a snag throw refused by the storage gate does not reuse the previous snag's "caught" result;
--   * every snag throw starts a fresh Battle:caught (caughtHandled cleared);
--   * a Day-Care withdrawal keeps Snag's snag* fields; job searches see the Day-Care.
-- usage, from the repo root: luajit tests/review_1217_probe.lua [main.lua]
local f = assert(io.open(arg[1] or "main.lua", "rb")); local src = f:read("*a"); f:close()
local function section(first, last)
  local a = assert(src:find(first, 1, true), "start not found: " .. first)
  local b = assert(src:find(last, a + #first, true), "end not found: " .. last)
  return src:sub(a, b - 1)
end

local fails, passes = 0, 0
local function check(label, got, want)
  local ok = got == want
  if ok then passes = passes + 1 else fails = fails + 1 end
  if not ok then print(("FAIL %s\n   got  %s\n   want %s"):format(label, tostring(got), tostring(want))) end
end

------------------------------------------------------------------ the snag throw
do
  local body = "local BattleState = {}\n"
    .. section("      BattleState.throwBallAtTrainer = function(self, itemId)",
      "        return err\n      end\n")
    .. "        return err\n      end\nreturn BattleState\n"
  local function run(gate, before)
    local calls = {}
    local env = setmetatable({
      SNAG_BALL_TIERS = { SNAG_BALL = true },
      Bag = { add = function() return true end },
      mod = { game = { data = {} } },
      originals = {
        throwBallAtTrainer = function() calls[#calls + 1] = "block" end,
        useItem = function(self)
          calls[#calls + 1] = "useItem"
          -- the engine's storage gate returns BEFORE writing ballThrow
          if gate == "full" then return end
          self.ballThrow = { caught = gate == "caught" }
          if gate == "caught" then self.battle.caughtHandled = true end
        end,
      },
    }, { __index = _G })
    local chunk = assert(loadstring(body, "=throw")); setfenv(chunk, env)
    local BS = chunk()
    local state = { battle = { trainer = { classId = "LASS" }, enemy = {}, caughtHandled = before },
      queue = {}, save = {}, ballThrow = { caught = true } }
    BS.throwBallAtTrainer(state, "SNAG_BALL")
    return state
  end
  local s = run("full", true)
  check("storage full: no snag-replace from the previous catch", #s.queue, 0)
  check("storage full: ballThrow cleared", s.ballThrow, nil)
  s = run("caught", true)
  check("a real catch: snag-replace queued", s.queue[1] and s.queue[1].kind, "snag-replace")
  check("a real catch: this throw's caught ran (caughtHandled reset first)", s.battle.caughtHandled, true)
  s = run("miss", true)
  check("a miss: nothing queued", #s.queue, 0)
  check("a miss: caughtHandled cleared for the next snag", s.battle.caughtHandled, nil)
end

------------------------------------------------------------------ the Day-Care
do
  local body = section("    -- THE DAY-CARE (0.17.32", "    local FENCE_MAP")
  local Breeding = {}
  local save = { party = { { species = "CYNDAQUIL" } }, dayCare = { man = {}, lady = {} } }
  function Breeding.side(s, which) return s.dayCare[which == "lady" and "lady" or "man"] end
  -- the engine's withdraw: a fresh table from a few fields (src/core/gen2/Breeding.lua)
  Breeding.withdraw = function(data, s, which)
    local slot = Breeding.side(s, which)
    local mon = slot.mon
    if not mon then return false, "none" end
    local rebuilt = { species = mon.species, level = mon.level, item = mon.item }
    s.party[#s.party + 1] = rebuilt
    slot.mon = nil
    return true
  end
  local env = setmetatable({
    I = {}, mod = { game = { save = save } },
    require = function(name) assert(name == "src.core.gen2.Breeding", name); return Breeding end,
  }, { __index = _G })
  local chunk = assert(loadstring(body, "=daycare")); setfenv(chunk, env); chunk()
  local I = env.I
  save.dayCare.man.mon = { species = "RATTATA", level = 9, snagged = true, snagFrom = "LASS",
    snagRepeatJobId = 4, storyId = "other_mod:x" }
  check("in the Day-Care: found", I.inDayCare(function(m) return m.snagRepeatJobId == 4 end) ~= nil, true)
  check("in the Day-Care: not a match", I.inDayCare(function(m) return m.snagZapdosJob == true end), nil)
  check("withdraw: ok", Breeding.withdraw({}, save, "man"), true)
  local back = save.party[#save.party]
  check("withdraw: snagged kept", back.snagged, true)
  check("withdraw: snagFrom kept", back.snagFrom, "LASS")
  check("withdraw: job id kept", back.snagRepeatJobId, 4)
  check("withdraw: another mod's field is not Snag's to carry", back.storyId, nil)
  check("withdraw: the Day-Care is empty", save.dayCare.man.mon, nil)
  check("withdraw from an empty side: refused as before", Breeding.withdraw({}, save, "lady"), false)
  -- a reload rewraps without stacking
  local wrapped = Breeding.withdraw
  setfenv(chunk, env); chunk()
  check("reload: one wrap, from the stashed original", Breeding.withdraw ~= wrapped
    and Breeding._snagOriginals ~= nil, true)
  save.dayCare.lady.mon = { species = "MEOWTH", snagged = true }
  Breeding.withdraw({}, save, "lady")
  check("reload: still carries, once", save.party[#save.party].snagged, true)
  local none = setmetatable({ I = {}, mod = { game = { save = {} } },
    require = function() return Breeding end }, { __index = _G })
  local c2 = assert(loadstring(body, "=daycare2")); setfenv(c2, none); c2()
  check("no Day-Care in the save: nothing found, no error", none.I.inDayCare(function() return true end), nil)
end

print(("%d passed, %d failed"):format(passes, fails))
print(fails == 0 and "ALL PASS" or "FAILED")
os.exit(fails == 0 and 0 or 1)
