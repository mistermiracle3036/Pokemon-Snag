-- A snag is stamped with THIS battle's trainer, 0.17.41.
-- Talking to an already-beaten trainer emits world.trainer_engaged with no
-- battle after it (engine v0.4.8 World.lua beaten-flag branch), so Snag's
-- activeTrainer outlived it, and a scripted match with no engage of its own
-- (WCS NESSA, class MISTY) was stamped with the earlier trainer and no VIP.
-- Runs the REAL stamping lines from main.lua's pokemon.caught handler.
-- usage, from the repo root: luajit tests/stale_engage_probe.lua [main.lua]
local f = assert(io.open(arg[1] or "main.lua", "rb")); local src = f:read("*a"); f:close()
local fails, passes = 0, 0
local function check(label, ok)
  if ok then passes = passes + 1 else fails = fails + 1; print("FAIL " .. label) end
end
local a = assert(src:find("      local scriptedClass = payload.battle and payload.battle.trainer", 1, true), "start not found")
local b = assert(src:find("GOLD_VIP_CLASSES[scriptedClass] == true) or false\n", a, true), "end not found")
local body = src:sub(a, b + #"GOLD_VIP_CLASSES[scriptedClass] == true) or false\n")

local function stamp(activeTrainer, classId)
  local mon = {}
  local env = setmetatable({
    activeTrainer = activeTrainer, mon = mon,
    payload = { battle = { trainer = { classId = classId } } },
    GOLD_VIP_CLASSES = { MISTY = true, FALKNER = true },
  }, { __index = _G })
  assert(load(body, "stamp", "t", env))()
  return mon
end

-- Stale: a beaten YOUNGSTER was talked to, then NESSA (MISTY) is fought.
local m = stamp({ trainerClass = "YOUNGSTER", vip = false }, "MISTY")
check("stale engage: class is this battle's", m.snagFrom == "MISTY")
check("stale engage: VIP from this battle", m.snagVip == true)

-- Live: the engaged trainer IS this battle's trainer.
m = stamp({ trainerClass = "FALKNER", vip = true }, "FALKNER")
check("live engage: class kept", m.snagFrom == "FALKNER")
check("live engage: VIP kept", m.snagVip == true)
-- The snag.vip hook may make a non-VIP class a VIP; the engaged context keeps that.
m = stamp({ trainerClass = "LASS", vip = true }, "LASS")
check("live engage: hook VIP kept", m.snagVip == true)

-- No engage at all: the scripted class as before.
m = stamp(nil, "LASS")
check("no engage: scripted class", m.snagFrom == "LASS" and m.snagVip == false)

print(("%d passed, %d failed"):format(passes, fails))
print(fails == 0 and "ALL PASS" or "FAILED")
os.exit(fails == 0 and 0 or 1)
