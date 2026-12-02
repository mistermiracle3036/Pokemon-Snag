-- LARRY's loan offer is made once a visit, 0.17.43 ( finding 2).
-- With a lent POKEMON in the party the sailor's press returned on
-- F.loanOffer() every time, so declining just repeated the offer and RUI's
-- job talk (and its MEOWTH proof) could never be reached.
-- Runs the REAL press lines from main.lua's sailor world.interacted handler.
-- usage, from the repo root: luajit tests/loan_offer_once_probe.lua [main.lua]
local f = assert(io.open(arg[1] or "main.lua", "rb")); local src = f:read("*a"); f:close()
local fails, passes = 0, 0
local function check(label, ok)
  if ok then passes = passes + 1 else fails = fails + 1; print("FAIL " .. label) end
end
local a = assert(src:find("      if isSailor and [^\n]*F%.loanOffer%(%) then return end"), "loan line not found")
local b = assert(src:find("        F.talk()\n        return\n      end\n", a, true), "talk branch not found")
local body = src:sub(a, b + #"        F.talk()\n        return\n      end\n" - 1)

local F = { loanOffered = false }
local log = {}
function F.loanOffer() F.loanOffered = true; log[#log + 1] = "offer"; return true end
function F.talk() log[#log + 1] = "talk" end
function F.ruiJob() return true end
function F.shadowActive() return true end
function F.convertLass() return false end -- 0.17.44; tested in fence_kind_probe
local chunk = assert(load("return function()\n" .. body .. "\nreturn 'fell'\nend", "press", "t",
  setmetatable({ F = F, isSailor = true, stage = function() return 2 end, STAGE_NEW = 1 },
    { __index = _G })))()

chunk()
check("first press: offer", log[1] == "offer" and #log == 1)
chunk()
check("second press (offer declined): RUI talk", log[2] == "talk" and #log == 2)

-- Walk-by already offered this visit: the first press is the talk.
F.loanOffered = true; log = {}
chunk()
check("walk-by offered: press talks", log[1] == "talk" and #log == 1)

-- New visit (map.entered resets the flag): offered again.
F.loanOffered = false; log = {}
chunk()
check("new visit: offer again", log[1] == "offer")

print(("%d passed, %d failed"):format(passes, fails))
print(fails == 0 and "ALL PASS" or "FAILED")
os.exit(fails == 0 and 0 or 1)
