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

-- Lass job finished (paid or not): kept as lass either way.
for _, rewarded in ipairs({ true, false }) do
  s = { g2_intro_stage = 2, g2_intro_rewarded = rewarded }
  F = run(s, true)
  check("lass done: kind lass", F.facts().kind == "lass")
  check("lass done: kept", F.convertLass() == false and s.g2_intro_stage == 2)
end

-- Other facts unchanged.
s = { g2_fence_mode = "rui", g2_fence_accepted = true, g2_fence_proofWith = "loan", g2_intro_stage = 1 }
local facts = run(s, true).facts()
check("facts: accepted/proofWith kept", facts.accepted == true and facts.proofWith == "loan")

print(("%d passed, %d failed"):format(passes, fails))
print(fails == 0 and "ALL PASS" or "FAILED")
os.exit(fails == 0 and 0 or 1)
