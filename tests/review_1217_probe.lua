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

------------------------------------------------------------------ the KINGPIN BALL, PROTON's fight only (0.17.34)
do
  local body = section("    function Z.giveKingpinBall()",
    "    -- 0.17.32: the job's bird, if it is in the Day-Care.")
  local function world(o)
    o = o or {}
    local store = { g2_zapdos_kingpin_issued = o.issued ~= false }
    local save = { inventory = { KINGPIN_BALL = o.held } }
    local Z = { PROTON_NAME = "SNAG_ZAPDOS_PROTON", PROTON = 4, CAUGHT = 5,
      battleActive = o.inFight or false, battleName = o.inFight and "SNAG_ZAPDOS_PROTON" or nil }
    function Z.kingpinIssued() return store.g2_zapdos_kingpin_issued == true end
    function Z.stage() return o.stage or 4 end
    local env = setmetatable({ Z = Z, mod = { game = { save = save, data = {} } },
      Bag = {
        add = function(s, id, n)
          if o.full then return false end
          s.inventory[id] = (s.inventory[id] or 0) + n; return true
        end,
        remove = function(s, id, n)
          s.inventory[id] = (s.inventory[id] or 0) - n
          if s.inventory[id] <= 0 then s.inventory[id] = nil end
        end,
      } }, { __index = _G })
    local chunk = assert(loadstring(body, "=kingpin")); setfenv(chunk, env); chunk()
    return Z, save
  end
  local Z, save = world({ inFight = true })
  Z.syncKingpin()
  check("PROTON's fight: one KINGPIN in the BAG", save.inventory.KINGPIN_BALL, 1)
  Z.syncKingpin()
  check("PROTON's fight, synced twice: still one", save.inventory.KINGPIN_BALL, 1)
  Z.battleActive, Z.battleName = false, nil
  Z.syncKingpin()
  check("fight over, unused: gone from the BAG", save.inventory.KINGPIN_BALL, nil)
  Z, save = world({ held = 1 })
  Z.syncKingpin()
  check("old save holding one, outside the fight: taken back", save.inventory.KINGPIN_BALL, nil)
  Z, save = world({ held = 3, inFight = true })
  Z.syncKingpin()
  check("more than one somehow: trimmed to one in the fight", save.inventory.KINGPIN_BALL, 1)
  Z, save = world({ inFight = true, issued = false })
  Z.syncKingpin()
  check("not issued by the FOREMAN yet: none", save.inventory.KINGPIN_BALL, nil)
  Z, save = world({ inFight = true, stage = 5 })
  Z.syncKingpin()
  check("ZAPDOS already caught: none", save.inventory.KINGPIN_BALL, nil)
  Z, save = world({})
  Z.battleActive, Z.battleName = true, "SNAG_ZAPDOS_GRUNT_M"
  Z.syncKingpin()
  check("another Rocket's fight: none", save.inventory.KINGPIN_BALL, nil)
end

do -- thrown at CROBAT: blocked and returned; at ZAPDOS: a normal snag
  local body = "local BattleState = {}\n"
    .. section("      BattleState.throwBallAtTrainer = function(self, itemId)",
      "        return err\n      end\n")
    .. "        return err\n      end\nreturn BattleState\n"
  local function throw(species, protonFight)
    local calls, refunds = {}, 0
    local env = setmetatable({
      SNAG_BALL_TIERS = { SNAG_BALL = true, KINGPIN_BALL = true },
      Bag = { add = function() refunds = refunds + 1; return true end },
      mod = { game = { data = {} } },
      Z = { battleActive = protonFight, battleName = protonFight and "SNAG_ZAPDOS_PROTON" or nil,
        PROTON_NAME = "SNAG_ZAPDOS_PROTON" },
      originals = {
        throwBallAtTrainer = function() calls[#calls + 1] = "block" end,
        useItem = function(self) calls[#calls + 1] = "useItem"; self.ballThrow = { caught = true } end,
      },
    }, { __index = _G })
    local chunk = assert(loadstring(body, "=throw2")); setfenv(chunk, env)
    local BS = chunk()
    local state = { battle = { trainer = {}, enemy = { species = species } }, queue = {}, save = {} }
    BS.throwBallAtTrainer(state, "KINGPIN_BALL")
    return table.concat(calls, ","), refunds, #state.queue
  end
  local c, r, q = throw("CROBAT", true)
  check("KINGPIN at CROBAT: the game's block", c, "block")
  check("KINGPIN at CROBAT: the BALL comes back", r, 1)
  check("KINGPIN at CROBAT: nothing caught", q, 0)
  c, r, q = throw("ZAPDOS", true)
  check("KINGPIN at PROTON's ZAPDOS: thrown", c, "useItem")
  check("KINGPIN at PROTON's ZAPDOS: no refund", r, 0)
  check("KINGPIN at PROTON's ZAPDOS: snag queued", q, 1)
  c, r = throw("ZAPDOS", false)
  check("KINGPIN at a ZAPDOS outside PROTON's fight: blocked", c .. ":" .. r, "block:1")
end

print(("%d passed, %d failed"):format(passes, fails))
print(fails == 0 and "ALL PASS" or "FAILED")
os.exit(fails == 0 and 0 or 1)
