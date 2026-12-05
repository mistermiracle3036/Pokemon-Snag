-- The Route 29 sailor's branching opening, 0.17.49 (REQUESTS 1600 note 44;
-- lines approved by the developer via the Desk 2026-12-05 and LOCKED:
-- exchange/outbox/snag-intro-1600/DRAFT_LINES.md).
-- Runs the REAL code from main.lua: the F.asked .. F.offerMenu block and
-- F.talk's not-yet-accepted branch, against a stub save, party and menu.
-- usage, from the repo root: luajit tests/branching_talk_probe.lua [main.lua]
-- Fails on 0.17.48 (the block does not exist there).
local f = assert(io.open(arg[1] or "main.lua", "rb")); local src = f:read("*a"); f:close()
local fails, passes = 0, 0
local function check(label, ok)
  if ok then passes = passes + 1 else fails = fails + 1; print("FAIL " .. label) end
end

local a = assert(src:find("    F.asked = {}\n", 1, true), "F.asked block not found (pre-0.17.49 build)")
local b = assert(src:find("    -- Pay once.", a, true), "end of F.offerMenu not found")
local block = src:sub(a, b - 1)
local t1 = assert(src:find("    function F.talk()\n", b, true), "F.talk not found")
local t2 = assert(src:find("      if F.jrewarded() then", t1, true), "F.talk branch end not found")
local talk = src:sub(t1, t2 - 1) .. "    end\n"
local l1 = assert(src:find("      if mod.save:get(\"g2_intro_refused\", false) == true then", 1, true),
  "lass opening not found")
local l2 = assert(src:find("I.offerMenu)\n", l1, true), "lass opening end not found")
local lass = src:sub(l1, l2 + #"I.offerMenu)\n" - 1)

local store, said, menu = {}, {}, nil
local party = {}
local mod = {
  save = { get = function(_, k, d) local v = store[k]; if v == nil then return d end return v end,
           set = function(_, k, v) store[k] = v end },
  game = { save = { party = party, inventory = {} },
           stack = { push = function(_, m) menu = m end } },
}
local ListMenu = { new = function(_, title, rows, opts)
  return { title = title, rows = rows, opts = opts, close = function() end } end }
local I, F = {}, {}
function I.say(pages, done) said[#said + 1] = pages; if done then done() end end
function I.accept() said[#said + 1] = "I.accept" end
function F.ruiJob() return false end
function F.jstage() return 0 end
local env = setmetatable({
  mod = mod, ListMenu = ListMenu, I = I, F = F, STAGE_NEW = 0,
  monName = function(m) return m.nickname end,
  fget = function(k, d) local v = store["g2_fence_" .. k]; if v == nil then return d end return v end,
  fset = function(k, v) store["g2_fence_" .. k] = v end,
  giveOneSnagBall = function() return true end,
  GiftLine = { line = function() end },
}, { __index = _G })
assert(load(block, "block", "t", env))()
assert(load(talk, "talk", "t", env))()
local lassChunk = assert(load("return function()\n" .. lass .. "\nend", "lass", "t", env))()

local function labels() local o = {} for _, r in ipairs(menu.rows) do o[#o + 1] = r.label end
  return table.concat(o, "|") end
local function choose(value)
  for _, r in ipairs(menu.rows) do
    if r.value == value then said = {}; menu.opts.onChoose(r, menu); return true end
  end
  return false
end
local function fits(pages)
  for _, p in ipairs(pages) do
    local n = 0
    for line in (p .. "\n"):gmatch("([^\n]*)\n") do n = n + 1; if #line > 18 then return false end end
    if n > 2 then return false end
  end
  return true
end

-- 1. First visit: he names the lead (skipping an egg), then the usual pitch.
party[1] = { isEgg = true, nickname = "EGG" }
party[2] = { nickname = "SANDSHREWX" } -- 10 letters, the longest name
F.talk()
local p = said[1]
check("lead page names the first non-egg", p[1] == "Psst. You there.\nNice SANDSHREWX.")
check("second new page", p[2] == "Strong enough to\nwin a fight?")
check("then the approved pitch, 7 pages", #p == 7 and p[3] == "Got time for work?\nNot honest work.")
check("every page fits 18x2 with a 10-letter name", fits(p))
check("menu: four rows", labels() == "WHY ME?|THE TOOL?|TAKE THE JOB|NO DEAL")

-- 2. Asked rows drop out; follow-ups open in their place.
choose("why")
check("WHY ME? answered", said[1][1] == "She knows my face.\nNot yours.")
check("WHY ME? -> WHO IS SHE?", labels() == "WHO IS SHE?|THE TOOL?|TAKE THE JOB|NO DEAL")
choose("who")
check("WHO IS SHE? (Rui job)", said[1][1] == "She sees things\nothers miss."
  and said[1][2] == "Bad for business.\nMine, anyway.")
check("WHO IS SHE? drops out", labels() == "THE TOOL?|TAKE THE JOB|NO DEAL")
choose("tool")
check("THE TOOL? -> WHY TRUST YOU?", labels() == "WHY TRUST YOU?|TAKE THE JOB|NO DEAL")
choose("trust")
check("WHY TRUST YOU?", said[1][1] == "You don't. You\ntrust the BALL."
  and said[1][2] == "The BALL comes\nfirst. Pay after.")
check("all asked: two rows", labels() == "TAKE THE JOB|NO DEAL")

-- 3. NO DEAL records the contract's refused; the next talk opens short.
choose("leave")
check("NO DEAL line", said[1][1] == "No deal? Fine.\nKeep walking.")
check("refused recorded", store.g2_fence_refused == true and store.g2_intro_refused == nil)
F.asked = {} -- map.entered: a new visit
said = {}; F.talk()
check("return opening", said[1][1] == "Back again?\nThought it over?"
  and said[1][2] == "Same job. MEOWTH\nfor 5 BALLs." and #said[1] == 2)
check("new visit: rows back", labels() == "WHY ME?|THE TOOL?|TAKE THE JOB|NO DEAL")

-- 4. Walking away (no NO DEAL) keeps the full opening; empty party skips the name.
store = {}; for k in pairs(party) do party[k] = nil end
said = {}; F.talk()
check("no lead: the 5 approved pages only", #said[1] == 5)

-- 5. The lass job: its own WHO IS SHE? and its own refused key.
F.asked = {}; store = {}
said = {}; lassChunk()
check("lass pitch reaches menu", menu and labels() == "WHY ME?|THE TOOL?|TAKE THE JOB|NO DEAL")
choose("why"); choose("who")
check("WHO IS SHE? (lass)", said[1][1] == "Rich collector.\nNever pays.")
choose("leave")
check("lass NO DEAL: own key, contract field untouched",
  store.g2_intro_refused == true and store.g2_fence_refused == nil)
said = {}; lassChunk()
check("lass return opening", said[1][1] == "Back again?\nThought it over?")
check("new pages all fit", fits({ "She sees things\nothers miss.", "Rich collector.\nNever pays.",
  "Bad for business.\nMine, anyway.", "You don't. You\ntrust the BALL.",
  "The BALL comes\nfirst. Pay after.", "Back again?\nThought it over?", "Same job. MEOWTH\nfor 5 BALLs." }))

print(("%d passed, %d failed"):format(passes, fails))
print(fails == 0 and "ALL PASS" or "FAILED")
os.exit(fails == 0 and 0 or 1)
