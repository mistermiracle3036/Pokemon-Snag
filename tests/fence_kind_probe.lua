-- fence-job-kind and the lass-save conversion, 0.17.44.
-- Pre-phone save test: runs the REAL F.ruiJob/F.convertLass/F.kind and
-- F.facts lines from main.lua against a fake save, for every job state.
-- usage, from the repo root: luajit tests/fence_kind_probe.lua [main.lua]
local f = assert(io.open(arg[1] or "main.lua", "rb")); local src = f:read("*a"); f:close()
local fails, passes = 0, 0
local function check(label, ok)
  if ok then passes = passes + 1 else fails = fails + 1; print("FAIL " .. label) end
end
local a = assert(src:find("    function F.ruiJob() return", 1, true), "ruiJob not found")
local b = assert(src:find("    function F.findRui()", a, true), "findRui not found")
local body = src:sub(a, b - 1)

local function run(store, shadowOn)
  local F = {}
  local env = setmetatable({
    F = F, STAGE_NEW = 0, STAGE_ARMED = 1, STAGE_DONE = 2, RUI_STORY = "x",
    fget = function(k, d) local v = store["g2_fence_" .. k]; if v == nil then return d end; return v end,
    stage = function() return tonumber(store.g2_intro_stage or 0) or 0 end,
    setStage = function(v) store.g2_intro_stage = v end,
    fset = function(k, v) store["g2_fence_" .. k] = v end,
    rewardClaimed = function() return store.g2_intro_rewarded == true end,
    setRewardClaimed = function(v) store.g2_intro_rewarded = v and true or false end,
  }, { __index = _G })
  F.shadowActive = function() return shadowOn end
  assert(load(body, "fence", "t", env))()
  return F
end

-- Nothing taken.
local s = {}
local F = run(s, true)
check("fresh: kind nil", F.facts().kind == nil)
check("fresh: no convert", F.convertLass() == false and (s.g2_intro_stage or 0) == 0)

-- Rui job taken.
s = { g2_fence_mode = "rui", g2_fence_accepted = true, g2_intro_stage = 1 }
F = run(s, true)
check("rui: kind rui", F.facts().kind == "rui")
check("rui: no convert", F.convertLass() == false and s.g2_intro_stage == 1)
F = run(s, false)
check("rui, Shadow gone: still rui", F.facts().kind == "rui")

-- Lass job taken, not done, Shadow OFF: unchanged (0.17.2 path, locked).
s = { g2_intro_stage = 1 }
F = run(s, false)
check("lass armed, no Shadow: kind lass", F.facts().kind == "lass")
check("lass armed, no Shadow: kept", F.convertLass() == false and s.g2_intro_stage == 1)

-- Lass job taken, not done, Shadow ON: reads nil, converts to untaken.
F = run(s, true)
check("lass armed, Shadow: kind nil", F.facts().kind == nil)
check("lass armed, Shadow: converts", F.convertLass() == true and s.g2_intro_stage == 0)
check("converted: second call no-op", F.convertLass() == false and s.g2_intro_stage == 0)
check("converted: no rui flags written", s.g2_fence_mode == nil and s.g2_fence_accepted == nil)

-- Lass job finished, Shadow OFF: kept as lass (0.17.2 path, locked).
s = { g2_intro_stage = 2, g2_intro_rewarded = true }
F = run(s, false)
check("lass done, no Shadow: kind lass", F.facts().kind == "lass")
check("lass done, no Shadow: kept", F.convertLass() == false and s.g2_fence_reopened == nil)

-- Lass job finished, Shadow ON (0.17.45, Desk "A: reopen it"): reopened on
-- the fence keys; the intro stage and reward (Snag's chain) never move.
for _, rewarded in ipairs({ true, false }) do
  s = { g2_intro_stage = 2, g2_intro_rewarded = rewarded }
  F = run(s, true)
  check("lass done, Shadow: kind nil before convert", F.facts().kind == nil)
  check("lass done, Shadow: reopens", F.convertLass() == true and s.g2_fence_reopened == true)
  check("reopened: intro stage kept", s.g2_intro_stage == 2 and s.g2_intro_rewarded == rewarded)
  check("reopened: job stage NEW", F.jstage() == 0 and F.jrewarded() == false)
  check("reopened: kind nil", F.facts().kind == nil)
  check("reopened: second convert no-op", F.convertLass() == false)
  -- Take RUI's job, steal, get paid: only the fence keys move.
  s.g2_fence_mode = "rui"; s.g2_fence_accepted = true
  F.setJstage(1)
  check("reopened accept: rstage armed, intro kept", s.g2_fence_rstage == 1 and s.g2_intro_stage == 2)
  check("reopened accept: kind rui", F.facts().kind == "rui")
  F.setJstage(2); F.setJrewarded()
  check("reopened paid: rdone, intro kept", s.g2_fence_rdone == true and F.jrewarded() == true
    and s.g2_intro_stage == 2 and s.g2_intro_rewarded == rewarded)
end

-- A plain Rui job (never a lass) still drives the intro stage, as before.
s = { g2_fence_mode = "rui", g2_fence_accepted = true }
F = run(s, true)
F.setJstage(1); check("plain rui: intro stage armed", s.g2_intro_stage == 1 and s.g2_fence_rstage == nil)
F.setJrewarded(); check("plain rui: intro rewarded", s.g2_intro_rewarded == true and s.g2_fence_rdone == nil)

-- The Rui job's own code goes through the job helpers, never the intro ones.
for _, fn in ipairs({ "function F.accept()", "function F.pay()", "function F.talk()" }) do
  local i = assert(src:find(fn, 1, true), fn)
  local j = src:find("\n    function ", i + 1, true) or #src
  local seg = src:sub(i, j)
  check(fn .. ": no direct setStage/setRewardClaimed/rewardClaimed()",
    not seg:find("setStage(", 1, true) and not seg:find("setRewardClaimed(", 1, true)
      and not seg:find("rewardClaimed()", 1, true))
end

-- Other facts unchanged.
s = { g2_fence_mode = "rui", g2_fence_accepted = true, g2_fence_proofWith = "loan", g2_intro_stage = 1 }
local facts = run(s, true).facts()
check("facts: accepted/proofWith kept", facts.accepted == true and facts.proofWith == "loan")

print(("%d passed, %d failed"):format(passes, fails))
print(fails == 0 and "ALL PASS" or "FAILED")
os.exit(fails == 0 and 0 or 1)
