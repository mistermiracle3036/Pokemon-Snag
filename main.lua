-- Pokemon Snag -- "Introduction to Thievery"
--
-- The Nugget Bridge opening is trikus's idea, suggested in the
-- gen1recomp Discord: rather than inventing a character to hand out the
-- quest, use the TEAM ROCKET grunt who already asks whether you want to
-- join, and let saying yes actually mean something. That is the whole
-- design -- vanilla asks the question and then ignores the answer, so
-- the hook was already written and just needed following through. It
-- replaced an earlier opening built around the VIRIDIAN_CITY girl.
--
-- The TEAM ROCKET recruiter at the end of NUGGET BRIDGE (ROUTE_24,
-- TEXT_ROUTE24_COOLTRAINER_M1) hands out the NUGGET, asks whether
-- you'd like to join TEAM ROCKET, and battles you regardless of the
-- answer -- vanilla ignores it entirely, replying "Arrgh! You are not
-- convinced?" either way.
--
-- This mod leaves all of that untouched and takes over only his
-- POST-DEFEAT line, which vanilla spends on a single lament about his
-- dreams of Team Rocket. Beat him and the recruitment becomes real:
-- your first assignment from the boss is an oddly-coloured MEOWTH a
-- PICNICKER is holding.
--
-- Gate: beating him. Because he stays talkable forever once defeated
-- (confirmed from data/scripts/story4.lua's battleOrDone branch),
-- declining costs nothing -- the offer is still there next time.
--
-- Everything below is confirmed against the engine's own dev source
-- (src/battle/BattleState.lua, src/script/Commands.lua,
-- src/pokemon/Stats.lua, src/mods/Schemas.lua, data/scripts/
-- flavor/viridian_city.lua, data/scripts/story.lua) or against real
-- shipped mods (Quest System, Custom Pokeballs, Team Rocket Returns,
-- Trainer Rematch, and now Shiny Pokemon for the optional shiny
-- integration).

local MapScripts = require("src.script.MapScripts")
local Flags = require("src.script.Flags")

return function(mod)

  -- ONE version local for the whole mod, declared before the Gen 1/Gen 2
  -- split so both arms report the same number. It used to be declared
  -- inside the `if GEN2` arm only (0.14.17-0.14.38), which left
  -- `mod.exports.version` NIL on a Red boot -- the load line printed
  -- "Pokemon Snag nil loaded" and BattleState._snagQuestWrapped, the
  -- stamp that answers "which code is live", was stamped nil. Keep this
  -- at the top; keep it equal to manifest.json.
  local VERSION = "0.17.49"
  mod.exports.version = VERSION

  -- In-game artist credits (0.17.12): START -> CREDITS.
  -- lib/credits.lua is SHARED code (Credits-Book/lib/credits.lua, library
  -- v8 since 0.17.31) and lib/credits_data.lua is GENERATED from sprites/REGISTRY.json
  -- (exchange/credits_table.py --mod Pokemon-Snag); both are byte-for-byte
  -- copies and neither may be edited here. The library elects one CREDITS
  -- row across every embedding mod. In addition to THIRD_PARTY_NOTICES.md,
  -- not instead of it. No save key, option or dependency.
  do
    local function module(path)
      return assert(load(assert(mod:read(path)), "@" .. mod.id .. "/" .. path))()
    end
    local ok, err = pcall(function()
      module("lib/credits.lua").attach(mod, module("lib/credits_data.lua"))
    end)
    if not ok then
      pcall(require("src.mods.Runtime").reportError, "snag_quest",
        "credits screen: " .. tostring(err))
    end
  end

  -- A line that hands over an item ends in Crystal's own item jingle
  -- (0.17.20; exchange/decisions/2026-11-07-gifts-play-the-
  -- vanilla-jingle.md). lib/gift_jingle.lua is the SHARED helper
  -- (exchange/shared/gift_jingle.lua), a byte-for-byte copy that is never
  -- edited here. Snag always adds the item ITSELF first (its pay-once and
  -- full-bag guards are older than the helper and stay as they are) and
  -- then calls GiftLine.say for the line that names it, so nothing below
  -- ever uses the helper's own Bag.add. No wording changes anywhere.
  local GiftLine = {}
  do
    local ok, lib = pcall(function()
      return assert(load(assert(mod:read("lib/gift_jingle.lua")),
        "@" .. mod.id .. "/lib/gift_jingle.lua"))()
    end)
    if ok and type(lib) == "table" then
      GiftLine.lib = lib
    else
      pcall(require("src.mods.Runtime").reportError, "snag_quest",
        "gift jingle: " .. tostring(lib))
    end
  end

  -- Plain pages, then `done`. No pages: `done` straight away.
  function GiftLine.pages(pages, done)
    if #pages == 0 then
      if done then done() end
      return
    end
    local rows = {}
    for _, page in ipairs(pages) do rows[#rows + 1] = { "text", page } end
    mod.world:queueScript(rows, { onDone = function()
      if done then done() end
    end })
  end

  -- The item is ALREADY in the bag. Shows `line` with the jingle on its
  -- last page, then `done`. If the helper is missing or refuses, the line
  -- still shows, silently: a gift is never left unannounced.
  function GiftLine.say(_, itemId, line, done)
    local lib = GiftLine.lib
    if lib then
      local ok, shown = pcall(lib.say, mod, itemId, line, { onDone = done })
      if ok and shown then return end
    end
    GiftLine.pages({ line }, done)
  end

  -- The same line with the jingle only when something was handed over this
  -- time (`gave`); otherwise the plain line, exactly as before 0.17.20.
  function GiftLine.line(gave, itemId, line, done)
    if gave then return GiftLine.say(mod, itemId, line, done) end
    GiftLine.pages({ line }, done)
  end

  -- A \f-paged voice line whose item is named part-way through: the jingle
  -- lands on the LAST page containing `word`, and later pages follow plain.
  function GiftLine.named(itemId, text, word, done)
    local pages = {}
    for page in (text .. "\f"):gmatch("(.-)\f") do pages[#pages + 1] = page end
    local at = #pages
    for i = #pages, 1, -1 do
      if pages[i]:find(word, 1, true) then at = i; break end
    end
    local rest = {}
    for i = at + 1, #pages do rest[#rest + 1] = pages[i] end
    GiftLine.say(mod, itemId, table.concat(pages, "\f", 1, at), function()
      GiftLine.pages(rest, done)
    end)
  end

  -- A quest mark is a BOUNTY, not merchandise (0.14.41).  The fence's ordinary
  -- valuation was built for opportunistic theft -- formerly base 1, with
  -- bonuses only for a high level, rare species or VIP owner -- so the first
  -- contract target, a level 16 YANMA with a catch rate of 75 owned by a BUG
  -- CATCHER, priced out at exactly 1 ball.  A job the player chose, tracked
  -- across a city and spent balls on paid the same as a mon grabbed in passing.
  --
  -- A bounty therefore has a FLOOR rather than a bonus: at least this many,
  -- with the ordinary bonuses stacking on top to the usual cap of 5.  A floor
  -- keeps one dial instead of two and means a later, tougher mark is still
  -- worth more than an early one.
  local BOUNTY_FLOOR = 3

  -- And nothing is worth only one ball (0.14.42). Giving up a Pokemon is the
  -- most expensive thing the player can do at a fence -- it leaves the party
  -- for good -- and one ball back could not even repeat the throw that caught
  -- it. 0.15.16 makes that minimum the actual base so every earned bonus keeps
  -- its value; a level 45 rarity from a Gym Leader remains worth more than a
  -- common one off a Youngster.
  --
  -- This does NOT address the real complaint behind it.  Snagging at full HP
  -- is ~catchRate/3 out of 256 per throw (src/battle/gen2/Catching.lua:301),
  -- so a 45-catch-rate target is about 6% a ball and the player may reload
  -- rather than spend. Valuation changes the drain, not the catch wall.
  local MIN_PAYOUT = 2

  -- Shared fence valuation. The guaranteed two-ball minimum is the BASE, not
  -- a floor applied after bonuses: applying it last swallowed the first bonus,
  -- so a low-level rarity or VIP paid exactly the same as a common Pokemon.
  -- Gold stamps snagVip at encounter time; the legacy Gen 1 path may still
  -- supply a class table for old captured Pokemon.
  local function computeSnagPayoutBreakdown(game, mon, vipClasses)
    local detail = {
      base = MIN_PAYOUT,
      levelBonus = 0,
      rarityBonus = 0,
      vipBonus = 0,
      bountyFloor = mon and mon.snagBounty == true,
    }
    local lv = tonumber(mon and (mon.snagLevel or mon.level)) or 1
    if lv >= 25 then detail.levelBonus = detail.levelBonus + 1 end
    if lv >= 45 then detail.levelBonus = detail.levelBonus + 1 end
    local data = game and game.data
    local def = data and data.pokemon and mon and data.pokemon[mon.species]
    if def and tonumber(def.catchRate) and def.catchRate <= 45 then
      detail.rarityBonus = 1
    end
    local vip = mon and mon.snagVip == true
    if not vip and vipClasses and mon and mon.snagFrom then
      vip = vipClasses[mon.snagFrom] == true
    end
    if vip then detail.vipBonus = 1 end
    local n = detail.base + detail.levelBonus
      + detail.rarityBonus + detail.vipBonus
    if detail.bountyFloor and n < BOUNTY_FLOOR then
      n = BOUNTY_FLOOR
    end
    detail.uncapped = n
    detail.total = math.min(5, n)
    detail.capped = n > detail.total
    return detail
  end

  local function computeSnagPayout(game, mon, vipClasses)
    return computeSnagPayoutBreakdown(game, mon, vipClasses).total
  end

  -- GOLD PRIVATE TEST PATH (0.14.17): keep the existing Kanto quest code
  -- completely out of a Gold boot. Gold has a parallel BattleState/World
  -- implementation and, more importantly for this mod, the old Kanto
  -- trainer/map-script registrations are not meaningful on Gold. The first
  -- Gold milestone is deliberately much smaller: SNAG BALL in a Gold mart,
  -- then let Gold's own capture pipeline catch a trainer Pokemon.
  local GameVersion = require("src.core.GameVersion")
  local GEN2 = GameVersion.generation() == 2

  if GEN2 then
    local Runtime = require("src.mods.Runtime")
    local Bag = require("src.inventory.Bag")
    local Mon = require("src.battle.gen2.Mon")
    local Boxes = require("src.core.gen2.Boxes")

    -- Every Snag choice is a Trainer Journey style response
    -- instead of a separate screen (0.17.8). This shim keeps ListMenu's
    -- interface -- new(game, title, items, opts) -> a screen to push, with
    -- opts.onChoose(item, list) and list:close() -- so no call site changes
    -- shape. With Trainer Journey's check UI (dialogue_ui_version >= 3) the
    -- screen is TJ's own makeCheckMenu, and each item's `reply` is the line
    -- the player says (a row with no reply shows its label). TJ pops its menu
    -- itself before onChoose (TJ main.lua makeCheckMenu) and hands back the
    -- SAME row table, so item.value survives; the list passed on is a no-op
    -- closer. No stat rows: these are ordinary responses, never checks that
    -- could pass or fail. Without Trainer Journey -- or if its menu cannot be
    -- built -- the original ListMenu screen is used exactly as before.
    local RawListMenu = require("src.ui.ListMenu")
    local function tjChoiceApi()
      local h = mod.find("trainer_journey")
      local api = h and h.exports and h.exports.trainer_journey
      if api and type(api.makeCheckMenu) == "function"
          and (tonumber(api.dialogue_ui_version) or 0) >= 3 then
        return api
      end
      return nil
    end
    local NO_CLOSE = { close = function() end }
    local ListMenu = {}
    function ListMenu.new(game, title, items, opts)
      opts = opts or {}
      local api = tjChoiceApi()
      if api then
        local rows = {}
        for i, item in ipairs(items or {}) do
          -- action (0.17.14) is the row's word in Journey's
          -- check strip (contract check-row-word): Journey cuts a label
          -- over 8 letters to its first word, so "THE TOOL?" read "THE".
          rows[i] = { action = item.action, reply = item.reply,
            label = item.label, value = item.value, stakes = item.stakes }
        end
        local ok, menu = pcall(api.makeCheckMenu, game, {
          game = game, title = title, rows = rows,
          onChoose = function(row)
            if opts.onChoose then opts.onChoose(row, NO_CLOSE) end
          end,
          onCancel = function()
            if opts.onCancel then opts.onCancel(NO_CLOSE) end
          end,
        })
        if ok and menu then return menu end
      end
      return RawListMenu.new(game, title, items, opts)
    end
    -- The YES/NO confirmations, the same way: ChoiceBox.new(game,
    -- onChoose(yes), { defaultNo }) keeps its interface. The safe answer is
    -- the first row (TJ's cursor starts on row 1), matching defaultNo, and B
    -- answers no, as the engine's ChoiceBox does.
    local RawChoiceBox = require("src.ui.ChoiceBox")
    local SnagChoiceBox = {}
    function SnagChoiceBox.new(game, onChoose, opts)
      opts = opts or {}
      local api = tjChoiceApi()
      if api then
        local yes = { reply = opts.yesReply or "Yes.", label = "YES", value = true }
        local no = { reply = opts.noReply or "No.", label = "NO", value = false }
        local ok, menu = pcall(api.makeCheckMenu, game, {
          game = game, rows = opts.defaultNo and { no, yes } or { yes, no },
          onChoose = function(row) onChoose(row and row.value == true) end,
          onCancel = function() onChoose(false) end,
        })
        if ok and menu then return menu end
      end
      return RawChoiceBox.new(game, onChoose, opts)
    end

    local MAP = "ROUTE_29"
    local I = {} -- intro/menu and optional career helpers; legacy save keys stay.

    ------------------------------------------------------------------
    -- HELD PROPERTY (0.17.25 for the loan sale; every other
    -- removal in 0.17.26). A POKEMON that is given away hands its held item back
    -- first, and it may not go if that leaves no HEALTHY POKEMON.
    -- Boxes.releaseFromParty / Boxes.release drop the POKEMON (and its mail
    -- slot) and return nothing to the bag, so every path that takes a
    -- POKEMON from the player goes through these four first. They live on
    -- I because it is declared before R, Z and F.
    ------------------------------------------------------------------
    function I.healthyBesides(party, mon)
      for _, other in ipairs(party or {}) do
        if other ~= mon and type(other) == "table" and other.isEgg ~= true
            and (tonumber(other.hp) or 0) > 0 then
          return true
        end
      end
      return false
    end

    -- A letter has text the bag cannot hold, so a POKEMON carrying MAIL is
    -- never taken: the player takes the MAIL off it first, as at the PC.
    function I.holdsMail(mon)
      local item = type(mon) == "table" and mon.item or nil
      if item == nil then return false end
      local ok, Mail = pcall(require, "src.core.gen2.Mail")
      if ok and type(Mail) == "table" and type(Mail.monHoldsMail) == "function" then
        return Mail.monHoldsMail(mon) == true
      end
      -- every Gen 2 mail item id ends in MAIL (FLOWER_MAIL ... MIRAGE_MAIL)
      return type(item) == "string" and item:find("MAIL", 1, true) ~= nil
    end

    -- true, itemId|nil -- the item (if any) is now in the BAG and off the
    -- POKEMON. false, "mail" | "bag" -- nothing changed.
    function I.takeHeld(save, mon)
      if I.holdsMail(mon) then return false, "mail" end
      local held = type(mon) == "table" and mon.item or nil
      if held == nil then return true, nil end
      -- gift_jingle: exempt (hand-back of the departing POKEMON's own held item, not a gift)
      if Bag.add(save, held, 1, mod.game and mod.game.data) ~= true then
        return false, "bag"
      end
      mon.item = nil
      return true, held
    end

    -- 0.17.32: turn a speaker to face the player, the same
    -- way every other Snag NPC already does (NPCs talk and turn).
    -- The Route 36 fence, PROTON and the repeat-job mark never did.
    function I.faceMe(mapId, name)
      local cur = mod.world:current()
      local opposite = { up = "down", down = "up", left = "right", right = "left" }
      local h = mod.world:npc(mapId, name)
      if h and cur and cur.facing then pcall(h.face, h, opposite[cur.facing]) end
    end

    -- Undo I.takeHeld when the removal after it did not happen.
    function I.putHeldBack(save, mon, held)
      if held == nil then return end
      Bag.remove(save, held, 1, mod.game and mod.game.data)
      mon.item = held
    end

    ------------------------------------------------------------------
    -- THE DAY-CARE (0.17.32 review findings confirmed in
    -- the engine). A POKEMON in the Day-Care is still the player's, but it
    -- sits in save.dayCare.man/lady.mon (src/core/gen2/Breeding.lua
    -- Breeding.dayCare / Breeding.deposit), outside the party and the PC
    -- that every job search walked. So a job whose target was there read
    -- as LOST and could be closed for nothing.
    ------------------------------------------------------------------
    function I.inDayCare(match)
      local save = mod.game and mod.game.save
      local dc = save and save.dayCare
      if type(dc) ~= "table" then return nil end
      for _, side in ipairs({ "man", "lady" }) do
        local mon = type(dc[side]) == "table" and dc[side].mon or nil
        if type(mon) == "table" and match(mon) then return mon end
      end
      return nil
    end

    -- Breeding.withdraw rebuilds the POKEMON with Mon.new from a handful of
    -- fields, so every field Snag writes (snagged, snagFrom, snagBounty,
    -- snagRepeatJobId, snagZapdosJob ...) was dropped on the way out: a
    -- stolen POKEMON came back clean and a job target stopped counting.
    -- Carry Snag's own snag* fields across. Other mods' fields are theirs. Stash-originals, so a reload
    -- never stacks a second wrap.
    do
      local okB, Breeding = pcall(require, "src.core.gen2.Breeding")
      if okB and type(Breeding) == "table" and type(Breeding.withdraw) == "function" then
        Breeding._snagOriginals = Breeding._snagOriginals
          or { withdraw = Breeding.withdraw }
        local originalWithdraw = Breeding._snagOriginals.withdraw
        Breeding.withdraw = function(data, save, which, ...)
          local side = Breeding.side and Breeding.side(save, which)
          local before = side and side.mon
          local carry
          if type(before) == "table" then
            for k, v in pairs(before) do
              if type(k) == "string" and k:sub(1, 4) == "snag" then
                carry = carry or {}
                carry[k] = v
              end
            end
          end
          local results = { originalWithdraw(data, save, which, ...) }
          if results[1] and carry and save and save.party then
            local rebuilt = save.party[#save.party]
            if type(rebuilt) == "table" and rebuilt ~= before then
              for k, v in pairs(carry) do
                if rebuilt[k] == nil then rebuilt[k] = v end
              end
            end
          end
          return unpack(results)
        end
      end
    end
    local FENCE_MAP = "ROUTE_36"
    local FENCE_NAME = "SNAG_VIOLET_FENCE"
    -- Sudowoodo itself is at (35,9) in vanilla Gold.  First-pass fence
    -- placement is a few tiles southeast on the Violet-side approach; tune
    -- by device feedback if the collision layout wants a neighboring cell.
    local FENCE_X, FENCE_Y = 42, 10
    local SAILOR_NAME = "SNAG_INTRO_SAILOR"
    local GIRL_NAME = "SNAG_INTRO_GIRL"

    -- First real contract: a Goldenrod broker lets the player choose the
    -- KIND of mark rather than prescribing one Pokemon.  Coordinates are
    -- deliberately fixed calibration points, like the Cherrygrove/Route 36
    -- NPCs, so device feedback can tune them by exact tile offsets.
    local GOLDENROD_MAP = "GOLDENROD_MAGNET_TRAIN_STATION"
    local GOLDENROD_CITY_MAP = "GOLDENROD_CITY"
    local MARK_MAP = "GOLDENROD_UNDERGROUND"
    local BROKER_NAME = "SNAG_GOLDENROD_BROKER"
    local CLUE_NAME = "SNAG_GOLDENROD_WITNESS"
    local MARK_NAME = "SNAG_GOLDENROD_MARK"
    local BROKER_X, BROKER_Y = 4, 12
    local CLUE_X, CLUE_Y = 8, 24
    local MARK_X, MARK_Y = 2, 19
    local CONTRACT_NONE, CONTRACT_ACTIVE, CONTRACT_DONE = 0, 1, 2

    -- Contract #2: Ecruteak changes the player's decision from Pokemon type
    -- to trainer archetype/risk. Each lead has its own destination.
    local ECRUTEAK_MAP = "ECRUTEAK_CITY"
    local ECRUTEAK_CONTACT_NAME = "SNAG_ECRUTEAK_CONTACT"
    local ECRUTEAK_WITNESS_NAME = "SNAG_ECRUTEAK_WITNESS"
    local ECRUTEAK_MARK_NAME = "SNAG_ECRUTEAK_MARK"
    local ECRUTEAK_CONTACT_X, ECRUTEAK_CONTACT_Y = 27, 24
    local ECRUTEAK_WITNESS_X, ECRUTEAK_WITNESS_Y = 16, 23

    -- Contract #3: the Olivine foreman makes LOCATION the player's choice.
    -- Coordinates come from Gold Dev Kit 0.1.5 dumps captured on device:
    -- the city waterfront and port platform are broad, while the upper
    -- gangway is two cells wide. The one-cell lower gangway is never used.
    local OLIVINE_MAP = "OLIVINE_CITY"
    local OLIVINE_PORT_MAP = "OLIVINE_PORT"
    -- 0.15.6: the MAGNETON job moved off the port. Two of the three routes
    -- were both on OLIVINE_PORT, close enough that choosing between them
    -- barely changed where you went -- the whole point of this contract is
    -- that the CHOICE is a location. The lighthouse is a genuinely separate
    -- destination and the target suits it.
    local OLIVINE_LIGHTHOUSE_MAP = "OLIVINE_LIGHTHOUSE_1F"
    local OLIVINE_CONTACT_NAME = "SNAG_OLIVINE_FOREMAN"
    -- A sound recordist over from the GOLDENROD radio station (0.15.6).
    -- Tile (17,13) shares block id 1 AND quadrant (1,1) with the
    -- foreman's device-calibrated tile (15,23), and Gold collision is per
    -- block quadrant, so it is standable by the same argument rather than
    -- by guess. Clear of all eleven OLIVINE_CITY warps and of every
    -- vanilla object. Confirm with Position Reporter anyway.
    local OLIVINE_WITNESS_NAME = "SNAG_OLIVINE_WITNESS"
    local OLIVINE_WITNESS_X, OLIVINE_WITNESS_Y = 17, 13
    local OLIVINE_MARK_NAME = "SNAG_OLIVINE_MARK"
    -- 0.15.9: moved from (15,23), which sat four tiles from the vanilla
    -- sailor at (17,21). His walk can sit across the road down to the port
    -- long enough to wall the player out of reaching the foreman at all --
    -- a wait, not a softlock, but a bad one to hit on the way into a
    -- contract. Device-calibrated; (9,25) also shares the
    -- old tile's block id and quadrant, so the collision argument holds.
    local OLIVINE_CONTACT_X, OLIVINE_CONTACT_Y = 9, 25

    local MOVE_STANDING_DOWN = 6
    local MOVE_STANDING_UP = 7
    local MOVE_STANDING_LEFT = 8
    local INTRO_LEVEL = 5
    local STAGE_NEW, STAGE_ARMED, STAGE_DONE = 0, 1, 2

    local GIRL_SEEN = "SNAG_G2_GIRL_SEEN"
    local GIRL_WIN  = "SNAG_G2_GIRL_WIN"
    local GIRL_LOSS = "SNAG_G2_GIRL_LOSS"

    ------------------------------------------------------------------
    -- ZAPDOS JOB (0.15.10 first pass).
    --
    -- Gold's EVENT_TEAM_ROCKET_DISBANDED is numeric at runtime.  The
    -- generated FlagNames table identifies it as 1889, and the Radio Tower
    -- script sets that exact event immediately after Archer's farewell.
    -- WorldAPI:getFlag is the supported live query; no map or vanilla NPC is
    -- patched by this arc.
    ------------------------------------------------------------------
    local Z = {
      DISBANDED_FLAG = 1889,
      BASE_CLEARED_FLAG = 1754,
      NONE = 0, GRUNT_M = 1, GRUNT_F = 2, PROTON = 3, CAUGHT = 4, RESOLVED = 5,
      GRUNT_M_MAP = "TEAM_ROCKET_BASE_B1F",
      GRUNT_F_MAP = "TEAM_ROCKET_BASE_B2F",
      PROTON_MAP = "TEAM_ROCKET_BASE_B3F",
      GRUNT_M_NAME = "SNAG_ZAPDOS_GRUNT_M",
      GRUNT_F_NAME = "SNAG_ZAPDOS_GRUNT_F",
      PROTON_NAME = "SNAG_ZAPDOS_PROTON",
      carriers = {}, battleActive = false, battleName = nil, cleanupPending = false,
    }

    ------------------------------------------------------------------
    -- CIANWOOD SEWERS (0.15.11 first demo).
    --
    -- The city entrance is a runtime NPC at a cell verified by a
    -- 2026-08-20 Position Reporter dump. The interior is a new mod-owned map,
    -- assembled at game.ready from the user's extracted UNDERGROUND tileset;
    -- no ROM blocks ship in this mod and CIANWOOD_CITY itself is never patched.
    ------------------------------------------------------------------
    local S = {
      MAP = "SNAG_CIANWOOD_SEWERS",
      CITY_MAP = "CIANWOOD_CITY",
      SOURCE_MAP = "GOLDENROD_UNDERGROUND_WAREHOUSE",
      LOOKOUT_NAME = "SNAG_SEWER_LOOKOUT",
      PETREL_NAME = "SNAG_SEWER_PETREL",
      FOE_NAME = "SNAG_SEWER_FOE",
      SPEC_A_NAME = "SNAG_SEWER_SPEC_A",
      SPEC_B_NAME = "SNAG_SEWER_SPEC_B",
      EXIT_NAME = "SNAG_SEWER_EXIT",
      -- CHAMPION keeps its original 3 on purpose: the stage is persisted,
      -- so a save sitting mid-circuit when this version lands must still
      -- read as "collect your purse".  New stages take fresh numbers.
      IDLE = 0, SEMI = 1, FINAL = 2, CHAMPION = 3, PURSE = 4, HOUSE = 5,
      fronts = { ARIANA = "ariana_front.png", PETREL = "petrel_front.png" },
      vips = { ARIANA = true, BRUNO = true, PETREL = true },
      CITY_LOOKOUT = { x = 26, y = 44 },
      CITY_RETURN = { x = 25, y = 44, facing = "right" },
      cells = {
        arrival = { x = 10, y = 13 }, petrel = { x = 10, y = 14 },
        foe = { x = 10, y = 5 }, specA = { x = 6, y = 8 },
        specB = { x = 14, y = 8 }, exit = { x = 3, y = 14 },
      },
      spawned = {}, carriers = {}, battleActive = false, battleKey = nil,
      cleanupPending = false, scopedTeam = nil,
    }
    S.roster = {
      GRUNT = {
        name = "ROCKET GRUNT", class = "GRUNTM", member = "SNAG_SEWER_GRUNT",
        sprite = "SPRITE_ROCKET", palette = 11, seen = "SNAG_SEWER_GRUNT_SEEN",
        win = "SNAG_SEWER_GRUNT_WIN", loss = "SNAG_SEWER_GRUNT_LOSS",
        party = {
          { species = "RATICATE", delta = -1 },
          { species = "GOLBAT", delta = 0 },
          { species = "MUK", delta = 1 },
        },
      },
      ARIANA = {
        name = "ARIANA", class = "EXECUTIVEF", member = "SNAG_SEWER_ARIANA",
        sprite = "SPRITE_SNAG_ARIANA", seen = "SNAG_SEWER_ARIANA_SEEN",
        win = "SNAG_SEWER_ARIANA_WIN", loss = "SNAG_SEWER_ARIANA_LOSS",
        party = {
          { species = "ARBOK", delta = 0 },
          { species = "VILEPLUME", delta = 1 },
          { species = "MURKROW", delta = 1 },
        },
      },
      -- The house itself.  Never entered into the draw (see S.newDraw) --
      -- he is reachable only as the optional double-or-nothing round once
      -- the card is clear.
      PETREL = {
        name = "PETREL", class = "EXECUTIVEM",
        member = "SNAG_SEWER_PETREL_HOUSE",
        -- Vanilla grunt art: the custom petrel.png was Nintendo-derived
        -- and is quarantined.  His battle-front stays custom.
        sprite = "SPRITE_ROCKET", palette = 11, seen = "SNAG_SEWER_PETREL_SEEN",
        win = "SNAG_SEWER_PETREL_WIN", loss = "SNAG_SEWER_PETREL_LOSS",
        party = {
          { species = "WEEZING", delta = 1 },
          { species = "RATICATE", delta = 2 },
          { species = "CROBAT", delta = 3 },
        },
      },
      BRUNO = {
        name = "BRUNO", class = "BRUNO", member = "SNAG_SEWER_BRUNO",
        sprite = "SPRITE_BRUNO", seen = "SNAG_SEWER_BRUNO_SEEN",
        win = "SNAG_SEWER_BRUNO_WIN", loss = "SNAG_SEWER_BRUNO_LOSS",
        party = {
          { species = "HITMONTOP", delta = 0 },
          { species = "HITMONCHAN", delta = 1 },
          { species = "MACHAMP", delta = 2 },
        },
      },
    }

    -- Every cell below is inherited from a vanilla object hidden by
    -- EVENT_TEAM_ROCKET_BASE_POPULATION after the Mahogany story clear:
    -- B1F's scientist (18,12), B2F's grunt (25,13), and B3F's scientist
    -- (25,12).  They are derived standable cells, not guessed placements.
    Z.actors = {
      [Z.GRUNT_M_NAME] = {
        map = Z.GRUNT_M_MAP, x = 18, y = 12,
        sprite = "SPRITE_ROCKET", class = "GRUNTM",
        member = "SNAG_REMNANT_M", stage = Z.GRUNT_M,
        seen = "SNAG_ZAP_GRUNT_M_SEEN", win = "SNAG_ZAP_GRUNT_M_WIN",
        loss = "SNAG_ZAP_GRUNT_M_LOSS",
        party = {
          { species = "RATICATE", level = 36 },
          { species = "MURKROW", level = 37 },
          { species = "HOUNDOUR", level = 36 },
        },
      },
      [Z.GRUNT_F_NAME] = {
        map = Z.GRUNT_F_MAP, x = 25, y = 13,
        sprite = "SPRITE_ROCKET_GIRL", class = "GRUNTF",
        member = "SNAG_REMNANT_F", stage = Z.GRUNT_F,
        seen = "SNAG_ZAP_GRUNT_F_SEEN", win = "SNAG_ZAP_GRUNT_F_WIN",
        loss = "SNAG_ZAP_GRUNT_F_LOSS",
        party = {
          { species = "ARBOK", level = 38 },
          { species = "VILEPLUME", level = 39 },
          { species = "MURKROW", level = 38 },
        },
      },
      [Z.PROTON_NAME] = {
        map = Z.PROTON_MAP, x = 25, y = 12,
        sprite = "SPRITE_SNAG_PROTON", class = "EXECUTIVEM",
        member = "SNAG_PROTON", stage = Z.PROTON,
        seen = "SNAG_ZAP_PROTON_SEEN", win = "SNAG_ZAP_PROTON_WIN",
        loss = "SNAG_ZAP_PROTON_LOSS",
        party = {
          { species = "CROBAT", level = 42 },
          { species = "WEEZING", level = 43 },
          { species = "ZAPDOS", level = 45 },
        },
      },
    }

    -- Voice is data: remnants blurt out the money problem; Proton never
    -- jokes and is the only one who names the disbandment plainly.
    do
    local REMNANT_VOICE = {
      maleSeen = "TEAM's gone.\nWe still got bills",
      maleWin = "No uniform.\nNo retirement.",
      maleLoss = "That bird buys us\na new life.",
      femaleSeen = "We saw your score.\nHand over the mon.",
      femaleWin = "No sale. No exit.",
      femaleLoss = "Buyer pays tonight\nWe eat tomorrow.",
    }
    local PROTON_VOICE = {
      seen = "ARCHER quit.\nI did not.",
      win = "The sale is dead.\nSo is my cell.",
      loss = "Slow. Clean. Final\nJust as planned.",
    }
    local SEWER_VOICE = {
      gruntSeen = "GRUNT: Pit rules.\nNo clean teams.",
      gruntWin = "GRUNT: Rigged!\nCount it again.",
      gruntLoss = "GRUNT: Finally!\nA real payday.",
      arianaSeen = "ARIANA: Three mons\nTry to keep up.",
      arianaWin = "ARIANA: Crude.\nBut effective.",
      arianaLoss = "ARIANA: Planned.\nKnow your place.",
      brunoSeen = "BRUNO: No cameras.\nWe train in peace.",
      brunoWin = "BRUNO: Strong team\nWrong arena.",
      brunoLoss = "BRUNO: Good match.\nCall it training.",
      petrelSeen = "PETREL: The house\nplays for itself.",
      petrelWin = "PETREL: The house\nfolds. Take it.",
      petrelLoss = "PETREL: House wins\nas the house does.",
    }

    mod.content.text:register("SNAG_ZAP_GRUNT_M_SEEN", REMNANT_VOICE.maleSeen)
    mod.content.text:register("SNAG_ZAP_GRUNT_M_WIN", REMNANT_VOICE.maleWin)
    mod.content.text:register("SNAG_ZAP_GRUNT_M_LOSS", REMNANT_VOICE.maleLoss)
    mod.content.text:register("SNAG_ZAP_GRUNT_F_SEEN", REMNANT_VOICE.femaleSeen)
    mod.content.text:register("SNAG_ZAP_GRUNT_F_WIN", REMNANT_VOICE.femaleWin)
    mod.content.text:register("SNAG_ZAP_GRUNT_F_LOSS", REMNANT_VOICE.femaleLoss)
    mod.content.text:register("SNAG_ZAP_PROTON_SEEN", PROTON_VOICE.seen)
    mod.content.text:register("SNAG_ZAP_PROTON_WIN", PROTON_VOICE.win)
    mod.content.text:register("SNAG_ZAP_PROTON_LOSS", PROTON_VOICE.loss)
    mod.content.text:register("SNAG_SEWER_GRUNT_SEEN", SEWER_VOICE.gruntSeen)
    mod.content.text:register("SNAG_SEWER_GRUNT_WIN", SEWER_VOICE.gruntWin)
    mod.content.text:register("SNAG_SEWER_GRUNT_LOSS", SEWER_VOICE.gruntLoss)
    mod.content.text:register("SNAG_SEWER_ARIANA_SEEN", SEWER_VOICE.arianaSeen)
    mod.content.text:register("SNAG_SEWER_ARIANA_WIN", SEWER_VOICE.arianaWin)
    mod.content.text:register("SNAG_SEWER_ARIANA_LOSS", SEWER_VOICE.arianaLoss)
    mod.content.text:register("SNAG_SEWER_BRUNO_SEEN", SEWER_VOICE.brunoSeen)
    mod.content.text:register("SNAG_SEWER_BRUNO_WIN", SEWER_VOICE.brunoWin)
    mod.content.text:register("SNAG_SEWER_BRUNO_LOSS", SEWER_VOICE.brunoLoss)
    mod.content.text:register("SNAG_SEWER_PETREL_SEEN", SEWER_VOICE.petrelSeen)
    mod.content.text:register("SNAG_SEWER_PETREL_WIN", SEWER_VOICE.petrelWin)
    mod.content.text:register("SNAG_SEWER_PETREL_LOSS", SEWER_VOICE.petrelLoss)

    local function registerZapdosSprite(id, file, palette, paletteId, trueColor)
      mod.content.sprites:register(id, {
        id = id, image = mod.path .. "/assets/" .. file,
        frames = 6, walker = true, spriteType = "WALKING_SPRITE",
        palette = palette, paletteId = paletteId,
        -- SpriteRenderer draws a trueColor image as-is in gbc colour mode
        -- and falls back to the OBJ bake (palette/paletteId) otherwise --
        -- the same registration Kanto Contests uses for its canonical_color
        -- sheets.
        trueColor = trueColor or nil,
      })
    end
    -- 0.17.11: PROTON and ARIANA are the approved
    -- sprites/canonical_color sheets byte-for-byte, registered as Kanto
    -- Contests does (same palette fallback, trueColor).
    registerZapdosSprite("SPRITE_SNAG_PROTON", "proton.png", "PAL_OW_PINK", 4,
      true)
    -- The rank-and-file grunts use Gold's own SPRITE_ROCKET and
    -- SPRITE_ROCKET_GIRL. Only the named executives need custom art.
    registerZapdosSprite("SPRITE_SNAG_ARIANA", "ariana.png",
      "PAL_OW_RED", 0, true)
    -- Boxing room C's VIP seat (0.17.2).
    --  sprites/canonical_color/giovanni.png byte-for-byte (SirWhibbles,
    -- cleared), registered exactly as Kanto Contests and Indigo register
    -- theirs: PAL_OW_BROWN / 3, trueColor.
    registerZapdosSprite("SPRITE_SNAG_GIOVANNI", "giovanni.png",
      "PAL_OW_BROWN", 3, true)
    -- 0.17.19: every Pokemon a mod puts in the world is
    -- anima-nel art, never Crystal's own overworld.
    -- assets/grimer_anima.png is anima-nel converted/gen1/normal/
    -- 088_grimer.png unchanged (sha256 e2e02d9e), registered as Chance
    -- Encounters registers its anima sheets: trueColor, PAL_OW_RED fallback
    -- (Grimer's vanilla sheet default).
    registerZapdosSprite("SPRITE_SNAG_GRIMER", "grimer_anima.png",
      "PAL_OW_RED", 0, true)

    -- Private member rows preserve every vanilla trainer and give these three
    -- battles their own displayed names.  Runtime trainer.party substitution
    -- below owns the actual teams; these rows are safe fallbacks only.
    local zapdosAppends = { GRUNTM = {}, GRUNTF = {}, EXECUTIVEM = {} }
    for _, actor in pairs(Z.actors) do
      local fallback = {}
      for _, spec in ipairs(actor.party) do
        fallback[#fallback + 1] = { species = spec.species, level = spec.level }
      end
      zapdosAppends[actor.class][#zapdosAppends[actor.class] + 1] = {
        id = actor.member,
        name = actor == Z.actors[Z.PROTON_NAME] and "PROTON" or "GRUNT",
        trainerType = "TRAINERTYPE_NORMAL",
        party = fallback,
      }
    end
    for class, rows in pairs(zapdosAppends) do
      mod.content.trainers:patch(class, { trainers = { __append = rows } })
    end

    -- Private carriers only. The live teams are constructed with Gold's
    -- Mon.new path in this mod's positively-scoped trainer.party hook; no
    -- shared trainer member or vanilla party is replaced.
    local sewerAppends =
      { GRUNTM = {}, EXECUTIVEF = {}, EXECUTIVEM = {}, BRUNO = {} }
    for _, foe in pairs(S.roster) do
      local fallback = {}
      for _, spec in ipairs(foe.party) do
        fallback[#fallback + 1] = { species = spec.species, level = 30 }
      end
      sewerAppends[foe.class][#sewerAppends[foe.class] + 1] = {
        id = foe.member, name = foe.name,
        trainerType = "TRAINERTYPE_NORMAL", party = fallback,
      }
    end
    for class, rows in pairs(sewerAppends) do
      mod.content.trainers:patch(class, { trainers = { __append = rows } })
    end
    end

    -- Gold intro quest text.  The sailor is mod-owned dialogue; the girl's
    -- three rows are VM text keys consumed by the cart's trainer script.
    mod.content.text:register(GIRL_SEEN,
      "He sent you? Fine.\nMEOWTH, show them!")
    mod.content.text:register(GIRL_WIN,
      "I paid for those\ngoods! Ask him!")
    mod.content.text:register(GIRL_LOSS,
      "His debts aren't\nyour business.")

    local CONTRACTS = {
      NATU = {
        key = "NATU", label = "PSYCHIC", species = "NATU", level = 16,
        class = "PSYCHIC_T", sprite = "SPRITE_SUPER_NERD",
        seen = "SNAG_G2_NATU_SEEN", win = "SNAG_G2_NATU_WIN",
        loss = "SNAG_G2_NATU_LOSS",
        clue1 = "Strange bird.\nStares through ya.",
        clue2 = "Look around\nGOLDENROD.",
        gossip = {
          "Odd little bird.\nJust stared at me.",
          "Couldn't even fly.\nHopped down below.",
        },
        after1 = "I saw that coming.",
        after2 = "Still hurts.",
      },
      AIPOM = {
        key = "AIPOM", label = "NORMAL", species = "AIPOM", level = 16,
        class = "POKEFANM", sprite = "SPRITE_POKEFAN_M",
        seen = "SNAG_G2_AIPOM_SEEN", win = "SNAG_G2_AIPOM_WIN",
        loss = "SNAG_G2_AIPOM_LOSS",
        clue1 = "Little thief.\nHandy tail.",
        clue2 = "Look around\nGOLDENROD.",
        gossip = {
          "Saw a POKEMON\nhang by its tail!",
          "Then it followed\na guy downstairs.",
        },
        after1 = "My collection!",
        after2 = "That was my best!",
      },
      YANMA = {
        key = "YANMA", label = "BUG", species = "YANMA", level = 16,
        class = "BUG_CATCHER", sprite = "SPRITE_BUG_CATCHER",
        seen = "SNAG_G2_YANMA_SEEN", win = "SNAG_G2_YANMA_WIN",
        loss = "SNAG_G2_YANMA_LOSS",
        clue1 = "Fast wings.\nHard to find.",
        clue2 = "Look around\nGOLDENROD.",
        gossip = {
          "Something smashed\na window nearby!",
          "Big BUG flew down\ntoward the stairs.",
        },
        after1 = "That took weeks",
        after2 = "to catch!",
      },
    }

    mod.content.text:register("SNAG_G2_NATU_SEEN", "I knew you'd\ncome for NATU.")
    mod.content.text:register("SNAG_G2_NATU_WIN", "I knew you'd\nthrow that BALL.")
    mod.content.text:register("SNAG_G2_NATU_LOSS", "Just as NATU\nforesaw.")
    mod.content.text:register("SNAG_G2_AIPOM_SEEN", "You've never seen\none like AIPOM!")
    mod.content.text:register("SNAG_G2_AIPOM_WIN", "Hey! That's part\nof my collection!")
    mod.content.text:register("SNAG_G2_AIPOM_LOSS", "AIPOM is one of\nmy best!")
    mod.content.text:register("SNAG_G2_YANMA_SEEN", "Took me WEEKS\nto catch YANMA!")
    mod.content.text:register("SNAG_G2_YANMA_WIN", "No! My YANMA!")
    mod.content.text:register("SNAG_G2_YANMA_LOSS", "Worth the hunt!")

    local ECRUTEAK_CONTRACTS = {
      SMEARGLE = {
        key = "SMEARGLE", label = "PERFORMER", target = "SMEARGLE",
        class = "KIMONO_GIRL", sprite = "SPRITE_KIMONO_GIRL",
        map = "DANCE_THEATER", x = 1, y = 10,
        seen = "SNAG_G2_SMEARGLE_SEEN", win = "SNAG_G2_SMEARGLE_WIN",
        loss = "SNAG_G2_SMEARGLE_LOSS",
        pitch1 = "PERFORMER.", pitch2 = "Should be easy.",
        gossip = {
          "Paint all over\nthe THEATER floor!",
          "That POKEMON used\nits own tail!",
        },
        party = {
          { species = "SMEARGLE", level = 20 },
          { species = "CLEFAIRY", level = 18 },
        },
        after1 = "My masterpiece!",
        after2 = "You took it!",
      },
      MISDREAVUS = {
        key = "MISDREAVUS", label = "MYSTIC", target = "MISDREAVUS",
        class = "SAGE", sprite = "SPRITE_SAGE",
        map = "ECRUTEAK_CITY", x = 7, y = 8,
        seen = "SNAG_G2_MISDREAVUS_SEEN", win = "SNAG_G2_MISDREAVUS_WIN",
        loss = "SNAG_G2_MISDREAVUS_LOSS",
        pitch1 = "MYSTIC.", pitch2 = "Battles well.",
        gossip = {
          "Awful wailing by\nthe BURNED TOWER.",
          "Some GHOST scared\nhalf the street.",
        },
        party = {
          { species = "GASTLY", level = 20 },
          { species = "MISDREAVUS", level = 22 },
          { species = "HAUNTER", level = 21 },
        },
        after1 = "The crying ends.",
        after2 = "So did my luck.",
      },
      GIRAFARIG = {
        key = "GIRAFARIG", label = "COLLECTOR", target = "GIRAFARIG",
        class = "POKEMANIAC", sprite = "SPRITE_POKEFAN_M",
        map = "ROUTE_38_ECRUTEAK_GATE", x = 4, y = 5,
        seen = "SNAG_G2_GIRAFARIG_SEEN", win = "SNAG_G2_GIRAFARIG_WIN",
        loss = "SNAG_G2_GIRAFARIG_LOSS",
        pitch1 = "COLLECTOR.", pitch2 = "Guards his finds.",
        gossip = {
          "That POKEMON had\nface on its tail!",
          "It tried to bite\nby the west gate.",
        },
        party = {
          { species = "DUNSPARCE", level = 21 },
          { species = "GIRAFARIG", level = 23 },
          { species = "PORYGON", level = 22 },
        },
        after1 = "My rarest find!",
        after2 = "Give it back!",
      },
    }

    mod.content.text:register("SNAG_G2_SMEARGLE_SEEN",
      "My SMEARGLE made\nthis latest work!")
    mod.content.text:register("SNAG_G2_SMEARGLE_WIN",
      "My masterpiece!")
    mod.content.text:register("SNAG_G2_SMEARGLE_LOSS",
      "Art wins again!")
    mod.content.text:register("SNAG_G2_MISDREAVUS_SEEN",
      "MISDREAVUS hears\nyou coming.")
    mod.content.text:register("SNAG_G2_MISDREAVUS_WIN",
      "The spirits knew.")
    mod.content.text:register("SNAG_G2_MISDREAVUS_LOSS",
      "You were warned.")
    mod.content.text:register("SNAG_G2_GIRAFARIG_SEEN",
      "Rare GIRAFARIG.\nDon't touch.")
    mod.content.text:register("SNAG_G2_GIRAFARIG_WIN",
      "My collection!")
    mod.content.text:register("SNAG_G2_GIRAFARIG_LOSS",
      "Hands off!")

    local OLIVINE_CONTRACTS = {
      WATERFRONT = {
        key = "WATERFRONT", label = "WATERFRONT", target = "CORSOLA",
        class = "FISHER", sprite = "SPRITE_FISHING_GURU",
        map = OLIVINE_MAP, x = 24, y = 23,
        seen = "SNAG_G2_CORSOLA_SEEN", win = "SNAG_G2_CORSOLA_WIN",
        loss = "SNAG_G2_CORSOLA_LOSS",
        lead1 = "WATERFRONT.", lead2 = "East end.\nOpen ground.",
        gossip = {
          "Taping waves out\neast. Got a click.",
          "Something coral\nclicked back.",
        },
        party = {
          { species = "KRABBY", level = 24 },
          { species = "CORSOLA", level = 26 },
          { species = "POLIWHIRL", level = 24 },
        },
        after1 = "Years of growth",
        after2 = "gone in a blink.",
      },
      -- The KEY stays "CUSTOMS" even though nothing the player sees says so.
      -- g2_contract3_choice stores this string, and olivineChoice() validates
      -- it against this table -- so renaming the key would make a save that is
      -- mid-contract read back nil, leaving the stage ACTIVE with no chosen
      -- route and no mark to find. Only `label` and the copy are player-facing.
      --
      -- Tile (12,2) on OLIVINE_LIGHTHOUSE_1F is standable, not a guess: the
      -- vanilla SPRITE_SAILOR stands at (8,2), which is the SAME quadrant
      -- (x,y both even) of the SAME block id (39) in the imported map data,
      -- and block collision on Gold is per quadrant. It is clear of all five
      -- warps -- the OLIVINE_CITY door at (10,17)/(11,17) and the 2F stairs at
      -- (3,11)/(16,13)/(17,13) -- and of both vanilla objects. Still worth a
      -- Position Reporter confirmation on device, since every other placement
      -- in this contract was calibrated that way and this one was derived.
      CUSTOMS = {
        key = "CUSTOMS", label = "LIGHTHOUSE", target = "MAGNETON",
        class = "SCIENTIST", sprite = "SPRITE_SCIENTIST",
        map = OLIVINE_LIGHTHOUSE_MAP, x = 12, y = 2,
        seen = "SNAG_G2_MAGNETON_SEEN", win = "SNAG_G2_MAGNETON_WIN",
        loss = "SNAG_G2_MAGNETON_LOSS",
        lead1 = "THE LIGHTHOUSE.", lead2 = "Ground floor.\nNorth wall.",
        gossip = {
          "Bad interference\nby the LIGHTHOUSE.",
          "Ruined my tape.\nAll static.",
        },
        party = {
          { species = "VOLTORB", level = 24 },
          { species = "MAGNETON", level = 26 },
          { species = "KOFFING", level = 24 },
        },
        after1 = "Months of data.",
        after2 = "Gone with it.",
      },
      GANGWAY = {
        key = "GANGWAY", label = "GANGWAY", target = "QWILFISH",
        class = "SAILOR", sprite = "SPRITE_SAILOR",
        map = OLIVINE_PORT_MAP, x = 10, y = 10,
        seen = "SNAG_G2_QWILFISH_SEEN", win = "SNAG_G2_QWILFISH_WIN",
        loss = "SNAG_G2_QWILFISH_LOSS",
        lead1 = "GANGWAY.", lead2 = "Upper bridge.\nOne lane.",
        gossip = {
          "Up on the gangway\nsomething hissed.",
          "Like air leaving\na balloon.",
        },
        party = {
          { species = "TENTACOOL", level = 24 },
          { species = "QWILFISH", level = 26 },
          { species = "KRABBY", level = 24 },
        },
        after1 = "Off my own deck.",
        after2 = "That's a first.",
      },
    }

    -- Choice-menu rows are built FROM the contract tables (0.15.6).
    --
    -- Each menu used to carry its own hardcoded copy of the labels, which is
    -- the same string written in two places -- and the LIGHTHOUSE rename
    -- proved the trap immediately: the table said LIGHTHOUSE, the menu still
    -- offered CUSTOMS, and nothing failed because both were valid strings.
    -- The label now has one home. `key` remains the stored save value, so
    -- renaming a label can never move what a save holds.
    --
    -- The order is explicit because `pairs` is unordered and these menus must
    -- not reshuffle between visits.
    local CONTRACT_ORDER = { "NATU", "AIPOM", "YANMA" }
    local ECRUTEAK_ORDER = { "SMEARGLE", "MISDREAVUS", "GIRAFARIG" }
    local OLIVINE_ORDER = { "WATERFRONT", "CUSTOMS", "GANGWAY" }

    ------------------------------------------------------------------
    -- REPEATABLE NETWORK JOBS (0.15.13 first pass).
    --
    -- The broker builds three deterministic dossiers from target, carrier,
    -- location, and terms. The current formula repeats after three completed
    -- jobs: nine fixed combinations, rather than independent field choices.
    -- The chosen fields and a monotonically increasing job id are saved,
    -- so reloads never reroll a
    -- job or allow the wrong same-species Pokemon to satisfy its turn-in.
    ------------------------------------------------------------------
    local R = {
      NONE = 0, ACTIVE = 1, CAUGHT = 2,
      MARK_NAME = "SNAG_REPEAT_MARK",
      battleActive = false, cleanupPending = false,
      targets = {
        "NATU", "AIPOM", "YANMA", "SMEARGLE", "MISDREAVUS",
        "GIRAFARIG", "CORSOLA", "MAGNETON", "QWILFISH",
      },
      carriers = { "SMEARGLE", "MISDREAVUS", "GIRAFARIG" },
      terms = {
        KEEP = { label = "KEEP", payout = 3 },
        DELIVER = { label = "DELIVER", payout = 6 },
        RELEASE = { label = "RELEASE", payout = 0 },
      },
      locations = {
        { key = "UNDERGROUND", label = "GOLDENROD", map = MARK_MAP,
          x = MARK_X, y = MARK_Y },
        { key = "THEATER", label = "THEATER", map = "DANCE_THEATER",
          x = 1, y = 10 },
        { key = "ECRUTEAK", label = "ECRUTEAK", map = "ECRUTEAK_CITY",
          x = 7, y = 8 },
        { key = "WEST_GATE", label = "WEST GATE",
          map = "ROUTE_38_ECRUTEAK_GATE", x = 4, y = 5 },
        { key = "WATERFRONT", label = "WATERFRONT", map = OLIVINE_MAP,
          x = 24, y = 23 },
        { key = "GANGWAY", label = "GANGWAY", map = OLIVINE_PORT_MAP,
          x = 10, y = 10 },
      },
    }

    mod.content.text:register("SNAG_REPEAT_SEEN", "You after my\nPOKEMON?")
    mod.content.text:register("SNAG_REPEAT_WIN", "That BALL!\nYou're a thief!")
    mod.content.text:register("SNAG_REPEAT_LOSS", "Wrong mark.\nWalk away.")

    -- `reply` (0.17.8): how the player names the option in a Trainer Journey
    -- style response, e.g. "The %s lead." -> "The PSYCHIC lead."
    local function menuItems(order, contracts, reply)
      local items = {}
      for _, key in ipairs(order) do
        local c = contracts[key]
        if c then
          items[#items + 1] = { label = c.label, value = key,
            reply = reply and string.format(reply, c.label) or nil }
        end
      end
      return items
    end

    mod.content.text:register("SNAG_G2_CORSOLA_SEEN",
      "Took years to\ngrow that coral.")
    mod.content.text:register("SNAG_G2_CORSOLA_WIN",
      "You'll never grow\none of your own!")
    mod.content.text:register("SNAG_G2_CORSOLA_LOSS",
      "Fish your own\nreef.")
    mod.content.text:register("SNAG_G2_MAGNETON_SEEN",
      "Three magnets,\none mind. Careful.")
    mod.content.text:register("SNAG_G2_MAGNETON_WIN",
      "My readings!\nMonths of them!")
    mod.content.text:register("SNAG_G2_MAGNETON_LOSS",
      "Static ruins\neverything here.")
    mod.content.text:register("SNAG_G2_QWILFISH_SEEN",
      "Mind the spines.\nIt bites back.")
    mod.content.text:register("SNAG_G2_QWILFISH_WIN",
      "Hope it stings\nyou on the way!")
    mod.content.text:register("SNAG_G2_QWILFISH_LOSS",
      "Off my gangway.")

    -- Gold item registration.  This build deliberately does NOT stock marts:
    -- the intro is supposed to hand the player exactly one SNAG BALL.
    local SNAG_BALL_TIERS = {
      SNAG_BALL = {
        name = "SNAG BALL", multiplier = 1.0, price = 10000,
        description = "Steals a POKeMON.\nNormal catch rate.",
      },
      HEIST_BALL = {
        name = "HEIST BALL", multiplier = 2.0, price = 20000,
        description = "Steals a POKeMON.\nGood catch rate.",
      },
      KINGPIN_BALL = {
        name = "KINGPIN BALL", guaranteed = true, price = 0,
        description = "Steals a POKeMON.\nNever misses.",
      },
      -- 0.17.37:
      --  Team Rocket's snag balls and MEWTWO's CLONE BALL. Every
      -- rule keyed on this table (snag throw, snagGuard, fences, the valve's
      -- count, pokemon.caught provenance) covers them as it covers SNAG BALL.
      -- TEAM R BALL: SNAG BALL odds, sold by PETREL at 10,000 (Desk Q1 "10,000").
      -- TEAM R GREAT: Great Ball odds (1.5x, catch.rate hook below), PROTON's
      -- job reward. CLONE BALL: SNAG BALL odds, once per save, the Sewers
      -- circuit prize. Price 0 = never sold back (Desk: "never sold or sold
      -- back for money"). The BAG prints names from column 8 of 20, so a
      -- name is at most 12 letters: "TEAM R GREAT" (Desk 2026-11-30, "TEAM R
      -- GREAT"; dialogue keeps "TEAM R GREAT BALL.").
      TEAM_R_BALL = {
        name = "TEAM R BALL", multiplier = 1.0, price = 10000,
        description = "Steals a POKeMON.\nNormal catch rate.",
      },
      TEAM_R_GREAT_BALL = {
        name = "TEAM R GREAT", multiplier = 1.5, price = 0,
        description = "Steals a POKeMON.\nGreat catch rate.",
      },
      CLONE_BALL = {
        name = "CLONE BALL", multiplier = 1.0, price = 0,
        description = "Steals a POKeMON.\nNormal catch rate.",
      },
    }
    for id, tier in pairs(SNAG_BALL_TIERS) do
      mod.content.items:register(id, {
        id = id, name = tier.name, price = tier.price, tossable = true,
        description = tier.description,
      })
    end
    -- Trophy Case 0.1.1 is an empty presentation spike and publishes no
    -- registration API.  Keep the release reward as a real, inert key item so
    -- a future Trophy Case contract can display it without inventing an API.
    mod.content.items:register("OPEN_WATER_TAPE", {
      id = "OPEN_WATER_TAPE", name = "SEA SONG TAPE", price = 0,
      tossable = false,
      description = "Song from open sea\nNo station airs it",
    })

    local function stage()
      return tonumber(mod.save:get("g2_intro_stage", STAGE_NEW)) or STAGE_NEW
    end
    local function setStage(v) mod.save:set("g2_intro_stage", v) end
    local function rewardClaimed()
      return mod.save:get("g2_intro_rewarded", false) == true
    end
    local function setRewardClaimed(v)
      mod.save:set("g2_intro_rewarded", v and true or false)
    end
    local function contractStage()
      return tonumber(mod.save:get("g2_contract1_stage", CONTRACT_NONE)) or CONTRACT_NONE
    end
    local function setContractStage(v) mod.save:set("g2_contract1_stage", v) end
    local function contractChoice()
      local v = mod.save:get("g2_contract1_choice", "")
      return CONTRACTS[v] and v or nil
    end
    local function setContractChoice(v)
      mod.save:set("g2_contract1_choice", CONTRACTS[v] and v or "")
    end
    local function contractRewarded()
      return mod.save:get("g2_contract1_rewarded", false) == true
    end
    local function setContractRewarded(v)
      mod.save:set("g2_contract1_rewarded", v and true or false)
    end
    local function ecruteakStage()
      return tonumber(mod.save:get("g2_contract2_stage", CONTRACT_NONE)) or CONTRACT_NONE
    end
    local function setEcruteakStage(v) mod.save:set("g2_contract2_stage", v) end
    local function ecruteakChoice()
      local v = mod.save:get("g2_contract2_choice", "")
      return ECRUTEAK_CONTRACTS[v] and v or nil
    end
    local function setEcruteakChoice(v)
      mod.save:set("g2_contract2_choice", ECRUTEAK_CONTRACTS[v] and v or "")
    end
    local function ecruteakRewarded()
      return mod.save:get("g2_contract2_rewarded", false) == true
    end
    local function setEcruteakRewarded(v)
      mod.save:set("g2_contract2_rewarded", v and true or false)
    end
    -- The Ecruteak payout is TWO items -- the flat fee and the HEIST BALL --
    -- so it needs two flags.  One flag covering both means a full BALL pocket
    -- on the tier ball leaves the whole payout unclaimed, and the fee pays out
    -- again on every visit: a farm, gated on nothing but keeping the bag full.
    local function ecruteakFeePaid()
      return mod.save:get("g2_contract2_feepaid", false) == true
    end
    local function setEcruteakFeePaid(v)
      mod.save:set("g2_contract2_feepaid", v and true or false)
    end
    -- 0.15.2 gives the tier reward its own durable receipt. Older builds
    -- reused g2_contract2_rewarded across the GREAT/HEIST transition, so an
    -- upgraded save could collect the new five-ball fee while being treated
    -- as though its HEIST BALL had already been handed over. If that legacy
    -- flag is set and a HEIST BALL is still in the bag, record the migration
    -- without duplicating it. If none is present, owe one replacement. This
    -- can replace a HEIST BALL an old player already used, but only once; that
    -- player-favouring edge is safer than permanently withholding the tier.
    local function ecruteakHeistPaid()
      if mod.save:get("g2_contract2_heistpaid_v2", false) == true then
        return true
      end
      if ecruteakRewarded() then
        local inv = mod.game and mod.game.save and mod.game.save.inventory
        if type(inv) == "table" and (tonumber(inv.HEIST_BALL) or 0) > 0 then
          mod.save:set("g2_contract2_heistpaid_v2", true)
          return true
        end
      end
      return false
    end
    local function setEcruteakHeistPaid(v)
      local paid = v and true or false
      mod.save:set("g2_contract2_heistpaid_v2", paid)
      -- Keep the legacy receipt current for downgrade/save compatibility.
      setEcruteakRewarded(paid)
    end
    local function olivineStage()
      return tonumber(mod.save:get("g2_contract3_stage", CONTRACT_NONE)) or CONTRACT_NONE
    end
    local function setOlivineStage(v) mod.save:set("g2_contract3_stage", v) end
    local function olivineChoice()
      local v = mod.save:get("g2_contract3_choice", "")
      return OLIVINE_CONTRACTS[v] and v or nil
    end
    local function setOlivineChoice(v)
      mod.save:set("g2_contract3_choice", OLIVINE_CONTRACTS[v] and v or "")
    end
    local function olivineRewarded()
      return mod.save:get("g2_contract3_rewarded", false) == true
    end
    local function setOlivineRewarded(v)
      mod.save:set("g2_contract3_rewarded", v and true or false)
    end
    local function olivineHeistPaid()
      return mod.save:get("g2_contract3_heistpaid", false) == true
    end
    local function setOlivineHeistPaid(v)
      mod.save:set("g2_contract3_heistpaid", v and true or false)
    end

    local errs

    function R.stage()
      return tonumber(mod.save:get("g2_repeat_stage", R.NONE)) or R.NONE
    end
    function R.setStage(v)
      mod.save:set("g2_repeat_stage", tonumber(v) or R.NONE)
    end
    function R.completed()
      return tonumber(mod.save:get("g2_repeat_completed", 0)) or 0
    end
    -- 0.17.7 (cleanup): the RELEASE HEART
    -- award, the THIEF career and the fence's CAREER bonus were all gated on
    -- Trainer Journey api_version == 1, so on every Journey since 0.6 they
    -- never ran. DELETED rather than converted: deleting changes nothing a
    -- player sees, and Journey rewards are redesigned in Snag 2.0 stage 3
    -- (briefs/SNAG_2_0_STAGE1.md). Old save keys g2_repeat_heart_* are left
    -- in place, unread.
    function R.jobId()
      return tonumber(mod.save:get("g2_repeat_job_id", 0)) or 0
    end
    function R.contract()
      if R.stage() == R.NONE then return nil end
      local target = mod.save:get("g2_repeat_target", "")
      local carrier = mod.save:get("g2_repeat_carrier", "")
      local locationKey = mod.save:get("g2_repeat_location", "")
      local termsKey = mod.save:get("g2_repeat_terms", "")
      local targetOk = false
      for _, species in ipairs(R.targets) do
        if species == target then targetOk = true; break end
      end
      local carrierOk = false
      for _, key in ipairs(R.carriers) do
        if key == carrier then carrierOk = true; break end
      end
      local location
      for _, row in ipairs(R.locations) do
        if row.key == locationKey then location = row; break end
      end
      local terms = R.terms[termsKey]
      if not (targetOk and carrierOk and location and terms) then return nil end
      return {
        id = R.jobId(), target = target, carrier = carrier,
        location = location, termsKey = termsKey, terms = terms,
      }
    end
    function R.eligible()
      return contractStage() == CONTRACT_DONE and contractRewarded()
        and ecruteakStage() == CONTRACT_DONE and ecruteakFeePaid()
        and ecruteakHeistPaid() and olivineStage() == CONTRACT_DONE
        and olivineRewarded() and olivineHeistPaid()
    end
    function R.offer(slot)
      local n = R.completed()
      local target = R.targets[((n * 3 + slot - 1) % #R.targets) + 1]
      local carrier = R.carriers[((n + slot - 2) % #R.carriers) + 1]
      local location = R.locations[((n * 2 + slot - 2) % #R.locations) + 1]
      local termKeys = { "KEEP", "DELIVER", "RELEASE" }
      local termsKey = termKeys[((n + slot * 2 - 2) % #termKeys) + 1]
      return { target = target, carrier = carrier, location = location,
        termsKey = termsKey, terms = R.terms[termsKey] }
    end
    function R.accept(offer)
      if R.stage() ~= R.NONE or not offer then return false end
      local id = tonumber(mod.save:get("g2_repeat_serial", 0)) or 0
      id = id + 1
      mod.save:set("g2_repeat_serial", id)
      mod.save:set("g2_repeat_job_id", id)
      mod.save:set("g2_repeat_target", offer.target)
      mod.save:set("g2_repeat_carrier", offer.carrier)
      mod.save:set("g2_repeat_location", offer.location.key)
      mod.save:set("g2_repeat_terms", offer.termsKey)
      R.setStage(R.ACTIVE)
      return true
    end
    function R.clear()
      R.setStage(R.NONE)
      mod.save:set("g2_repeat_target", "")
      mod.save:set("g2_repeat_carrier", "")
      mod.save:set("g2_repeat_location", "")
      mod.save:set("g2_repeat_terms", "")
    end
    -- A job can only be settled with the EXACT Pokemon that was snagged for
    -- it.  Sell that mon at a fence, release it from the PC, or never manage
    -- to take it at all, and there is nothing left to settle with: the
    -- broker kept redirecting to a status screen with no exit and no further
    -- job could ever be taken -- and R.completed() never reached the ZAPDOS
    -- gate.  So the broker can close the file himself.  No payout, no
    -- completion credit: ABANDONING MUST NOT COUNT TOWARDS
    -- g2_repeat_completed, which is that gate.
    function R.abandon()
      if R.stage() == R.NONE then return false end
      R.clear()
      R.cleanupPending = true
      return true
    end

    function Z.stage()
      return tonumber(mod.save:get("g2_zapdos_stage", Z.NONE)) or Z.NONE
    end
    function Z.setStage(v) mod.save:set("g2_zapdos_stage", v) end
    function Z.outcome()
      local value = mod.save:get("g2_zapdos_outcome", "")
      return (value == "KEEP" or value == "SELL" or value == "RELEASE")
        and value or nil
    end
    function Z.setOutcome(v)
      mod.save:set("g2_zapdos_outcome",
        (v == "KEEP" or v == "SELL" or v == "RELEASE") and v or "")
    end
    function Z.clueSeen(place)
      return mod.save:get("g2_zapdos_clue_" .. place, false) == true
    end
    function Z.setClueSeen(place)
      mod.save:set("g2_zapdos_clue_" .. place, true)
    end
    function Z.allClues()
      return Z.clueSeen("goldenrod") and Z.clueSeen("ecruteak")
        and Z.clueSeen("olivine")
    end
    function Z.kingpinIssued()
      return mod.save:get("g2_zapdos_kingpin_issued", false) == true
    end
    function Z.setKingpinIssued(v)
      mod.save:set("g2_zapdos_kingpin_issued", v and true or false)
    end
    function Z.rocketDisbanded()
      if not (mod.world and mod.world.getFlag) then return false end
      local ok, value = pcall(mod.world.getFlag, mod.world,
        Z.DISBANDED_FLAG)
      return ok and value == true
    end
    function Z.baseCleared()
      if not (mod.world and mod.world.getFlag) then return false end
      local ok, value = pcall(mod.world.getFlag, mod.world, Z.BASE_CLEARED_FLAG)
      return ok and value == true
    end
    function Z.eligible()
      return olivineStage() == CONTRACT_DONE and olivineRewarded()
        and olivineHeistPaid() and R.completed() >= 2
        and Z.rocketDisbanded() and Z.baseCleared()
    end
    function Z.witnessVisible()
      if not Z.eligible() then return false end
      return Z.stage() ~= Z.RESOLVED or Z.outcome() == "RELEASE"
    end

    local introBattleActive = false
    local contractBattleActive = false
    local contractCleanupPending = false
    local ecruteakBattleActive = false
    local ecruteakCleanupPending = false
    local olivineBattleActive = false
    local olivineCleanupPending = false
    local cleanupPending = false
    local girlClassIx, girlMemberIx
    local contractCarriers = {}
    local ecruteakCarriers = {}
    local olivineCarriers = {}
    local giveSnagBalls
    local battlers

    -- Gold VIP provenance.  Keep this list conservative: the rival, all 16
    -- Gym Leaders, the Elite Four/Champion, and Red.  The value is stamped on
    -- the Pokemon at snag time so later fence payouts never depend on the
    -- source trainer still existing.
    local GOLD_VIP_CLASSES = {
      RIVAL1 = true, RIVAL2 = true,
      FALKNER = true, WHITNEY = true, BUGSY = true, MORTY = true,
      PRYCE = true, JASMINE = true, CHUCK = true, CLAIR = true,
      BROCK = true, MISTY = true, LT_SURGE = true, ERIKA = true,
      JANINE = true, SABRINA = true, BLAINE = true, BLUE = true,
      WILL = true, KOGA = true, BRUNO = true, KAREN = true,
      CHAMPION = true, RED = true,
    }
    local activeTrainer = nil

    local function resolveTrainerClassName(classIx)
      local classes = mod.game and mod.game.data and mod.game.data.gen2Trainers
          and mod.game.data.gen2Trainers.classes
      if type(classes) ~= "table" then return nil end
      for name, row in pairs(classes) do
        if type(row) == "table" and row.index == classIx then return name end
      end
      return nil
    end

    local function resolveTrainerMemberName(className, memberIx)
      local classes = mod.game and mod.game.data and mod.game.data.gen2Trainers
          and mod.game.data.gen2Trainers.classes
      local row = classes and className and classes[className]
      local tr = row and row.trainers and row.trainers[memberIx]
      return tr and tr.name or nil
    end

    -- Declared BEFORE its first use. `errs` used to be defined below
    -- trainerIsVip, which in Lua means the call inside trainerIsVip
    -- compiled to a GLOBAL read of `errs` (nil) rather than the local --
    -- so the one line that reports a broken snag.vip hook would itself
    -- have thrown "attempt to call a nil value". Confirmed from the
    -- bytecode: it was the only global read in the whole file.
    errs = function(fmt, ...)
      local ok, msg = pcall(string.format, fmt, ...)
      pcall(Runtime.reportError, "snag_quest", ok and msg or tostring(fmt))
    end

    -- Compatibility seam for mods that create their own important trainers.
    -- Another mod may:
    --   mod.hooks:wrap("snag.vip", function(next_, vip, ctx)
    --     vip = next_(vip, ctx)
    --     if ctx.npc and ctx.npc.def.name == "MY_BOSS" then return true end
    --     return vip
    --   end)
    -- The answer is captured at encounter time and saved on the stolen mon.
    local function trainerIsVip(ctx)
      local base = GOLD_VIP_CLASSES[ctx.trainerClass] == true
      if Runtime.wantsHook("snag.vip") then
        local ok, value = pcall(Runtime.call, "snag.vip",
          function(v) return v end, base, ctx)
        if ok then return value == true end
        errs("VIP HOOK ERR")
      end
      return base
    end

    mod.exports.owns = mod.exports.owns or {}
    mod.exports.owns.monFields =
      { "snagged", "snagFrom", "snagLevel", "snagVip", "snagBounty",
        "snagZapdosJob", "snagRepeatJobId", "snagRepeatTerms" }
    mod.exports.owns.items =
      { "SNAG_BALL", "HEIST_BALL", "KINGPIN_BALL", "OPEN_WATER_TAPE",
        "TEAM_R_BALL", "TEAM_R_GREAT_BALL", "CLONE_BALL" }
    mod.exports.owns.sprites =
      { "SPRITE_SNAG_PROTON",
        "SPRITE_SNAG_ARIANA" }
    mod.exports.owns.runtimeObjects =
      { Z.GRUNT_M_NAME, Z.GRUNT_F_NAME, Z.PROTON_NAME,
        S.LOOKOUT_NAME, S.PETREL_NAME, S.FOE_NAME, S.SPEC_A_NAME,
        S.SPEC_B_NAME, S.EXIT_NAME, R.MARK_NAME }
    mod.exports.owns.maps = { S.MAP }
    mod.exports.owns.ballPalettesGen2 =
      { "SNAG_BALL", "HEIST_BALL", "KINGPIN_BALL",
        "TEAM_R_BALL", "TEAM_R_GREAT_BALL", "CLONE_BALL" }
    mod.exports.vipClasses = GOLD_VIP_CLASSES
    -- TEAM R / TEAM R GR / CLONE: the Balls agent's draft colours, unchanged
    -- (exchange/outbox/too-many-balls/drafts-2026-11-24/balls.json).
    mod.exports.ballColors = {
      SNAG_BALL = { body = { 40, 36, 40 }, accent = { 216, 48, 40 } },
      HEIST_BALL = { body = { 36, 40, 56 }, accent = { 232, 176, 48 } },
      KINGPIN_BALL = { body = { 248, 240, 216 }, accent = { 232, 176, 48 } },
      TEAM_R_BALL = { body = { 48, 48, 56 }, accent = { 224, 224, 232 } },
      TEAM_R_GREAT_BALL = { body = { 96, 96, 104 }, accent = { 216, 40, 40 } },
      CLONE_BALL = { body = { 152, 120, 200 }, accent = { 240, 240, 248 } },
    }
    -- Gold's module-local ball-to-palette table only covers cartridge balls.
    -- Pokemon Snag therefore owns the mapping and palette rows for its three
    -- ids. Rows are { highlight, light/accent, main body, outline }; Too Many
    -- Balls' on-device work confirmed that the third entry is the dominant
    -- body tone.
    local GOLD_BALL_PALETTES = {
      SNAG_BALL = {
        name = "PAL_SQ_SNAG",
        row = { {255,255,255}, {216,48,40}, {40,36,40}, {24,24,24} },
      },
      HEIST_BALL = {
        name = "PAL_SQ_HEIST",
        row = { {255,255,255}, {232,176,48}, {36,40,56}, {24,24,24} },
      },
      KINGPIN_BALL = {
        name = "PAL_SQ_KINGPIN",
        row = { {255,255,255}, {232,176,48}, {248,240,216}, {24,24,24} },
      },
      TEAM_R_BALL = {
        name = "PAL_SQ_TEAMR",
        row = { {255,255,255}, {224,224,232}, {48,48,56}, {24,24,24} },
      },
      TEAM_R_GREAT_BALL = {
        name = "PAL_SQ_TEAMRGR",
        row = { {255,255,255}, {216,40,40}, {96,96,104}, {24,24,24} },
      },
      CLONE_BALL = {
        name = "PAL_SQ_CLONE",
        row = { {255,255,255}, {240,240,248}, {152,120,200}, {24,24,24} },
      },
    }
    mod.exports.ballPalettesGen2 = GOLD_BALL_PALETTES

    local goldPaletteRows, goldPaletteNames = {}, {}
    for ballId, palette in pairs(GOLD_BALL_PALETTES) do
      goldPaletteRows[palette.name] = palette.row
      goldPaletteNames[ballId] = palette.name
    end
    mod.content.palettes:patch("battleObjects", goldPaletteRows)

    -- The registry supplies the palette values, but Gold's ball-id mapping is
    -- module-local. Intercept only our ids and forward every other ball to the
    -- function that was present when Snag first loaded. Stash-originals makes
    -- a hot reload rebuild this wrapper instead of stacking another copy.
    local GoldBattleState = require("src.ui.gen2.BattleState")
    GoldBattleState._snagQuestPaletteOriginals =
      GoldBattleState._snagQuestPaletteOriginals
      or { ballPalette = GoldBattleState.ballPalette }
    local downstreamBallPalette =
      GoldBattleState._snagQuestPaletteOriginals.ballPalette
    GoldBattleState.ballPalette = function(self, itemId)
      return goldPaletteNames[itemId] or downstreamBallPalette(self, itemId)
    end

    -- Existing species value remains shared; optional Gen 2 career premiums
    -- are added after its cap and apply only to an advertised quest mark.
    local function snagPayoutBreakdown(mon)
      return computeSnagPayoutBreakdown(mod.game, mon, nil)
    end
    local function snagPayout(mon)
      return snagPayoutBreakdown(mon).total
    end
    mod.exports.snagPayout = snagPayout
    mod.exports.snagPayoutBreakdown = snagPayoutBreakdown

    local function monName(mon)
      if not mon then return "POKEMON" end
      if mon.nickname and mon.nickname ~= "" then return mon.nickname end
      local data = mod.game and mod.game.data
      local def = data and data.pokemon and data.pokemon[mon.species]
      return (def and def.name) or mon.species or "POKEMON"
    end

    local function contractTargetLine(c)
      local species = c and (c.target or c.species) or "POKEMON"
      return "Take " .. species .. "."
    end

    local function objectNamed(world, mapId, name)
      local def = world and world.maps and world.maps[mapId]
      for _, obj in ipairs(def and def.objects or {}) do
        if obj.name == name then return obj end
      end
      return nil
    end

    -- Did this A press land on `obj`?  Engine 0.3.50+ emits "npc" for an
    -- unscripted runtime actor with ev.target = the live object (x,y is the
    -- faced cell); older engines emit "none" with only the faced cell.
    -- "npc" matches by target identity, and only for this mod's own runtime
    -- object with no scriptKey, so a native script never gets a second
    -- conversation on top (JQP 0.23.2 suite_runtime.lua
    -- matchesInteractedActor).  trainer is NOT rejected: the engine only
    -- reaches its "npc" arm for a trainer def it has refused (beaten) and
    -- starts nothing there -- the post-battle lines depend on that.
    local function pressed(ev, obj)
      if not (ev and obj) then return false end
      if ev.kind == "npc" then
        return ev.target ~= nil and ev.target.def == obj
          and obj.runtime == true and obj.owner == mod.id
          and not obj.scriptKey
      end
      return ev.kind == "none" and ev.x == obj.x and ev.y == obj.y
    end
    local function pressKind(ev)
      return ev and (ev.kind == "none" or ev.kind == "npc")
    end

    local function removeNamed(world, mapId, name)
      local obj = objectNamed(world, mapId, name)
      if not obj then return end
      local id = mapId .. "_obj_" .. tostring(obj.index)
      pcall(function() mod.world:removeNpc(id) end)
    end

    local function walkable(map, x, y)
      local ok, res = pcall(map.isWalkableCell, map, x, y)
      return ok and res == true
    end

    local function usable(world, x, y)
      local map = world and world.map
      if not map or not walkable(map, x, y) then return false end
      if world:npcAt(x, y) then return false end
      local okWarp, warp = pcall(map.warpAtCell, map, x, y)
      if okWarp and warp then return false end
      local p = world.player
      if p and p.cellX == x and p.cellY == y then return false end
      return true
    end

    -- A fixed spawn cell is a guess about a map we do not own: another mod
    -- may have put an NPC there, and vanilla NPCs wander.  Rather than
    -- stacking two sprites on one tile, take the nearest cell that passes
    -- `usable`.  Ring order is deterministic so a given collision always
    -- degrades to the same tile, which keeps device reports reproducible.
    local SHIFT_RING = {
      { 0, 0 },
      { 0, -1 }, { 1, 0 }, { 0, 1 }, { -1, 0 },
      { 1, -1 }, { 1, 1 }, { -1, 1 }, { -1, -1 },
      { 0, -2 }, { 2, 0 }, { 0, 2 }, { -2, 0 },
    }

    -- Returns x, y of the cell actually used, or nil if the whole ring is
    -- blocked.  Callers MUST handle nil by not spawning -- a caller that
    -- spawns anyway has defeated the point.
    --
    -- mapId is NOT optional.  `usable` answers about world.map, the map the
    -- player is standing on, and three spawners below are called from a
    -- ListMenu while the player is somewhere else entirely: the Goldenrod
    -- broker sends a mark to GOLDENROD_UNDERGROUND, the Ecruteak contact to
    -- DANCE_THEATER, the Olivine foreman to OLIVINE_LIGHTHOUSE_1F.  Shifting
    -- those against the wrong map's collision refused two of them outright
    -- and moved the third a tile off for good.  When the target map is not
    -- live there is nothing to measure, so hand back the fixed cell and
    -- behave exactly as the mod did before 0.16.0.
    local function placeOrShift(world, mapId, x, y)
      if not (world and x and y) then return nil end
      if not (world.map and world.map.id == mapId) then return x, y end
      for _, d in ipairs(SHIFT_RING) do
        local cx, cy = x + d[1], y + d[2]
        if usable(world, cx, cy) then return cx, cy end
      end
      return nil
    end

    -- Crystal ROUTE_29 dev-kit dump, 2026-09-07: both are open road cells.
    -- Clear of Stantler's western bundle (6,10) and the grotto at (54,7).
    -- CONFIRM on device: reachability and neighboring mods' moving actors.
    -- Legacy actor names stay stable; the sailor now plays the middleman.
    local SAILOR_X, SAILOR_Y = 40, 11
    local function sailorCell(world)
      if not (world and world.map) then return nil end
      return SAILOR_X, SAILOR_Y
    end

    local function ensureSailor(world)
      if objectNamed(world, MAP, SAILOR_NAME) then return true end
      local x, y = sailorCell(world)
      if not x then return false end
      x, y = placeOrShift(world, MAP, x, y)
      if not x then errs("SAILOR SPAWN\nno free cell"); return false end
      local id, err = mod.world:spawnNpc(MAP, {
        name = SAILOR_NAME, sprite = "SPRITE_SAILOR",
        x = x, y = y, movement = MOVE_STANDING_DOWN,
      })
      if not id then errs("SAILOR SPAWN\n%s", tostring(err)); return false end
      return true
    end

    local function ensureFence(world)
      if objectNamed(world, FENCE_MAP, FENCE_NAME) then return true end
      local x, y = placeOrShift(world, FENCE_MAP, FENCE_X, FENCE_Y)
      if not x then errs("FENCE SPAWN\nno free cell"); return false end
      local id, err = mod.world:spawnNpc(FENCE_MAP, {
        name = FENCE_NAME, sprite = "SPRITE_SUPER_NERD",
        x = x, y = y, movement = MOVE_STANDING_UP,
      })
      if not id then errs("FENCE SPAWN\n%s", tostring(err)); return false end
      return true
    end

    local function ensureBroker(world)
      if objectNamed(world, GOLDENROD_MAP, BROKER_NAME) then return true end
      local x, y = placeOrShift(world, GOLDENROD_MAP, BROKER_X, BROKER_Y)
      if not x then errs("BROKER SPAWN\nno free cell"); return false end
      local id, err = mod.world:spawnNpc(GOLDENROD_MAP, {
        name = BROKER_NAME, sprite = "SPRITE_SUPER_NERD",
        x = x, y = y, movement = MOVE_STANDING_DOWN,
      })
      if not id then errs("BROKER SPAWN\n%s", tostring(err)); return false end
      return true
    end

    local function ensureClueNpc(world)
      if objectNamed(world, GOLDENROD_CITY_MAP, CLUE_NAME) then return true end
      local x, y = placeOrShift(world, GOLDENROD_CITY_MAP, CLUE_X, CLUE_Y)
      if not x then errs("CLUE SPAWN\nno free cell"); return false end
      local id, err = mod.world:spawnNpc(GOLDENROD_CITY_MAP, {
        name = CLUE_NAME, sprite = "SPRITE_TEACHER",
        x = x, y = y, movement = MOVE_STANDING_DOWN,
      })
      if not id then errs("CLUE SPAWN\n%s", tostring(err)); return false end
      return true
    end

    local function resolveContractCarrier(key)
      local c = CONTRACTS[key]
      if not c then return false end
      local td = mod.game and mod.game.data and mod.game.data.gen2Trainers
      local cls = td and td.classes and td.classes[c.class]
      if not (cls and cls.index and cls.trainers and cls.trainers[1]) then
        return false
      end
      contractCarriers[key] = { classIx = cls.index, memberIx = 1 }
      return true
    end

    local function armContractMark(world)
      local key = contractChoice()
      local c = key and CONTRACTS[key]
      local carrier = key and contractCarriers[key]
      local obj = objectNamed(world, MARK_MAP, MARK_NAME)
      if not (c and carrier and obj) then return false end
      obj.trainer = {
        class = carrier.classIx, member = carrier.memberIx,
        seenText = c.seen, winText = c.win, lossText = c.loss,
      }
      return true
    end

    local function ensureContractMark(world)
      if contractStage() ~= CONTRACT_ACTIVE then return true end
      -- 0.17.30: only spawn while standing on the mark's own
      -- map. Taking the job from the broker used to spawn the mark at once,
      -- off-map, where placeOrShift cannot measure and hands back the fixed
      -- cell -- so it skipped the free-cell search and could land on another
      -- mod's NPC. The map.entered and world.stepped handlers below spawn
      -- it on arrival, with the search.
      if not (world and world.map and world.map.id == MARK_MAP) then
        return true
      end
      local key = contractChoice()
      local c = key and CONTRACTS[key]
      local carrier = key and contractCarriers[key]
      if not (c and carrier) then
        errs("GLD MARK\nno carrier")
        return false
      end
      local obj = objectNamed(world, MARK_MAP, MARK_NAME)
      if obj then
        if not obj.trainer then armContractMark(world) end
        return true
      end
      local x, y = placeOrShift(world, MARK_MAP, MARK_X, MARK_Y)
      if not x then errs("MARK SPAWN\nno free cell"); return false end
      local id, err = mod.world:spawnNpc(MARK_MAP, {
        name = MARK_NAME, sprite = c.sprite,
        x = x, y = y, movement = MOVE_STANDING_DOWN,
        trainer = {
          class = carrier.classIx, member = carrier.memberIx,
          seenText = c.seen, winText = c.win, lossText = c.loss,
        },
      })
      if not id then errs("MARK SPAWN\n%s", tostring(err)); return false end
      return true
    end

    local function ensureEcruteakContact(world)
      if objectNamed(world, ECRUTEAK_MAP, ECRUTEAK_CONTACT_NAME) then return true end
      local x, y = placeOrShift(world, ECRUTEAK_MAP,
        ECRUTEAK_CONTACT_X, ECRUTEAK_CONTACT_Y)
      if not x then errs("ECR CONTACT\nno free cell"); return false end
      local id, err = mod.world:spawnNpc(ECRUTEAK_MAP, {
        name = ECRUTEAK_CONTACT_NAME, sprite = "SPRITE_GENTLEMAN",
        x = x, y = y,
        movement = MOVE_STANDING_DOWN,
      })
      if not id then errs("ECR CONTACT\n%s", tostring(err)); return false end
      return true
    end

    local function ensureEcruteakWitness(world)
      if objectNamed(world, ECRUTEAK_MAP, ECRUTEAK_WITNESS_NAME) then return true end
      local x, y = placeOrShift(world, ECRUTEAK_MAP,
        ECRUTEAK_WITNESS_X, ECRUTEAK_WITNESS_Y)
      if not x then errs("ECR WITNESS\nno free cell"); return false end
      local id, err = mod.world:spawnNpc(ECRUTEAK_MAP, {
        name = ECRUTEAK_WITNESS_NAME, sprite = "SPRITE_GRAMPS",
        x = x, y = y,
        movement = MOVE_STANDING_DOWN,
      })
      if not id then errs("ECR WITNESS\n%s", tostring(err)); return false end
      return true
    end

    local function resolveEcruteakCarrier(key)
      local c = ECRUTEAK_CONTRACTS[key]
      if not c then return false end
      local td = mod.game and mod.game.data and mod.game.data.gen2Trainers
      local cls = td and td.classes and td.classes[c.class]
      if not (cls and cls.index and cls.trainers and cls.trainers[1]) then
        return false
      end
      ecruteakCarriers[key] = { classIx = cls.index, memberIx = 1 }
      return true
    end

    local function armEcruteakMark(world)
      local key = ecruteakChoice()
      local c = key and ECRUTEAK_CONTRACTS[key]
      local carrier = key and ecruteakCarriers[key]
      local obj = c and objectNamed(world, c.map, ECRUTEAK_MARK_NAME)
      if not (c and carrier and obj) then return false end
      obj.trainer = {
        class = carrier.classIx, member = carrier.memberIx,
        seenText = c.seen, winText = c.win, lossText = c.loss,
      }
      return true
    end

    local function ensureEcruteakMark(world)
      if ecruteakStage() ~= CONTRACT_ACTIVE then return true end
      local key = ecruteakChoice()
      local c = key and ECRUTEAK_CONTRACTS[key]
      local carrier = key and ecruteakCarriers[key]
      if not (c and carrier) then
        errs("ECR MARK\nno carrier")
        return false
      end
      local obj = objectNamed(world, c.map, ECRUTEAK_MARK_NAME)
      if obj then
        if not obj.trainer then armEcruteakMark(world) end
        return true
      end
      -- 0.17.30: spawn only while on the mark's own map, so
      -- the free-cell search runs; see ensureContractMark.
      if not (world and world.map and world.map.id == c.map) then
        return true
      end
      local x, y = placeOrShift(world, c.map, c.x, c.y)
      if not x then errs("ECR MARK\nno free cell"); return false end
      local id, err = mod.world:spawnNpc(c.map, {
        name = ECRUTEAK_MARK_NAME, sprite = c.sprite,
        x = x, y = y, movement = MOVE_STANDING_DOWN,
        trainer = {
          class = carrier.classIx, member = carrier.memberIx,
          seenText = c.seen, winText = c.win, lossText = c.loss,
        },
      })
      if not id then errs("ECR MARK\n%s", tostring(err)); return false end
      return true
    end

    local function ensureOlivineContact(world)
      if objectNamed(world, OLIVINE_MAP, OLIVINE_CONTACT_NAME) then return true end
      local x, y = placeOrShift(world, OLIVINE_MAP,
        OLIVINE_CONTACT_X, OLIVINE_CONTACT_Y)
      if not x then errs("OLI CONTACT\nno free cell"); return false end
      local id, err = mod.world:spawnNpc(OLIVINE_MAP, {
        name = OLIVINE_CONTACT_NAME, sprite = "SPRITE_SAILOR",
        x = x, y = y,
        movement = MOVE_STANDING_DOWN,
      })
      if not id then errs("OLI CONTACT\n%s", tostring(err)); return false end
      return true
    end

    local function ensureOlivineWitness(world)
      if objectNamed(world, OLIVINE_MAP, OLIVINE_WITNESS_NAME) then return true end
      local x, y = placeOrShift(world, OLIVINE_MAP,
        OLIVINE_WITNESS_X, OLIVINE_WITNESS_Y)
      if not x then errs("OLV WITNESS\nno free cell"); return false end
      local id, err = mod.world:spawnNpc(OLIVINE_MAP, {
        name = OLIVINE_WITNESS_NAME, sprite = "SPRITE_ROCKER",
        x = x, y = y,
        movement = MOVE_STANDING_DOWN,
      })
      if not id then errs("OLV WITNESS\n%s", tostring(err)); return false end
      return true
    end

    local function resolveOlivineCarrier(key)
      local c = OLIVINE_CONTRACTS[key]
      if not c then return false end
      local td = mod.game and mod.game.data and mod.game.data.gen2Trainers
      local cls = td and td.classes and td.classes[c.class]
      if not (cls and cls.index and cls.trainers and cls.trainers[1]) then
        return false
      end
      olivineCarriers[key] = { classIx = cls.index, memberIx = 1 }
      return true
    end

    local function armOlivineMark(world)
      local key = olivineChoice()
      local c = key and OLIVINE_CONTRACTS[key]
      local carrier = key and olivineCarriers[key]
      local obj = c and objectNamed(world, c.map, OLIVINE_MARK_NAME)
      if not (c and carrier and obj) then return false end
      obj.trainer = {
        class = carrier.classIx, member = carrier.memberIx,
        seenText = c.seen, winText = c.win, lossText = c.loss,
      }
      return true
    end

    local function ensureOlivineMark(world)
      if olivineStage() ~= CONTRACT_ACTIVE then return true end
      local key = olivineChoice()
      local c = key and OLIVINE_CONTRACTS[key]
      local carrier = key and olivineCarriers[key]
      if not (c and carrier) then
        errs("OLI MARK\nno carrier")
        return false
      end
      local obj = objectNamed(world, c.map, OLIVINE_MARK_NAME)
      if obj then
        if not obj.trainer then armOlivineMark(world) end
        return true
      end
      -- 0.17.32: spawn only on the mark's own map, so the
      -- free-cell search runs -- the guard 0.17.30 gave the GOLDENROD and
      -- ECRUTEAK marks, missed here.
      if not (world and world.map and world.map.id == c.map) then
        return true
      end
      local x, y = placeOrShift(world, c.map, c.x, c.y)
      if not x then errs("OLI MARK\nno free cell"); return false end
      local id, err = mod.world:spawnNpc(c.map, {
        name = OLIVINE_MARK_NAME, sprite = c.sprite,
        x = x, y = y, movement = MOVE_STANDING_DOWN,
        trainer = {
          class = carrier.classIx, member = carrier.memberIx,
          seenText = c.seen, winText = c.win, lossText = c.loss,
        },
      })
      if not id then errs("OLI MARK\n%s", tostring(err)); return false end
      return true
    end

    local function repeatCarrier(contract)
      local source = contract and ECRUTEAK_CONTRACTS[contract.carrier]
      local carrier = contract and ecruteakCarriers[contract.carrier]
      return source, carrier
    end

    function R.armMark(world)
      local c = R.contract()
      local _, carrier = repeatCarrier(c)
      local obj = c and objectNamed(world, c.location.map, R.MARK_NAME)
      if not (c and carrier and obj) then return false end
      obj.trainer = {
        class = carrier.classIx, member = carrier.memberIx,
        seenText = "SNAG_REPEAT_SEEN", winText = "SNAG_REPEAT_WIN",
        lossText = "SNAG_REPEAT_LOSS",
      }
      return true
    end

    function R.ensureMark(world)
      local c = R.contract()
      if not c or R.stage() ~= R.ACTIVE then return true end
      local source, carrier = repeatCarrier(c)
      if not (source and carrier) then return false end

      -- These are all mod-owned actors. A repeat job can reuse their verified
      -- cells only after the three story contracts and rewards are complete.
      removeNamed(world, c.location.map, MARK_NAME)
      removeNamed(world, c.location.map, ECRUTEAK_MARK_NAME)
      removeNamed(world, c.location.map, OLIVINE_MARK_NAME)

      local obj = objectNamed(world, c.location.map, R.MARK_NAME)
      if obj then
        if not obj.trainer then R.armMark(world) end
        return true
      end
      local x, y = placeOrShift(world, c.location.map,
        c.location.x, c.location.y)
      if not x then errs("REPEAT MARK\nno free cell"); return false end
      local id, err = mod.world:spawnNpc(c.location.map, {
        name = R.MARK_NAME, sprite = source.sprite,
        x = x, y = y, movement = MOVE_STANDING_DOWN,
        trainer = {
          class = carrier.classIx, member = carrier.memberIx,
          seenText = "SNAG_REPEAT_SEEN", winText = "SNAG_REPEAT_WIN",
          lossText = "SNAG_REPEAT_LOSS",
        },
      })
      if not id then errs("REPEAT MARK\n%s", tostring(err)); return false end
      return true
    end

    function R.sync(world, mapId)
      local c = R.contract()
      for _, location in ipairs(R.locations) do
        if not c or R.stage() == R.NONE
            or location.map ~= c.location.map then
          removeNamed(world, location.map, R.MARK_NAME)
        end
      end
      if c and mapId == c.location.map then
        if R.stage() == R.ACTIVE then
          R.ensureMark(world)
        elseif R.stage() == R.CAUGHT then
          removeNamed(world, c.location.map, R.MARK_NAME)
        end
      end
      R.cleanupPending = false
    end

    function R.findJobMon()
      local save = mod.game and mod.game.save
      local wanted = R.jobId()
      if not save or wanted < 1 then return nil end
      for i, mon in ipairs(save.party or {}) do
        if mon and tonumber(mon.snagRepeatJobId) == wanted then
          return mon, "party", i
        end
      end
      for boxIndex = 1, Boxes.NUM_BOXES do
        local box = save.boxes and save.boxes[boxIndex]
        for slot, mon in ipairs(box or {}) do
          if mon and tonumber(mon.snagRepeatJobId) == wanted then
            return mon, "box", boxIndex, slot
          end
        end
      end
      return nil
    end

    -- 0.17.32: the job's target, if it is in the Day-Care.
    function R.inDayCare()
      local wanted = R.jobId()
      if wanted < 1 then return nil end
      return I.inDayCare(function(mon)
        return tonumber(mon.snagRepeatJobId) == wanted
      end)
    end

    function R.canRemoveJobMon()
      local mon, where = R.findJobMon()
      if not mon then return false, "missing" end
      -- 0.17.26: never one carrying a letter, and the party
      -- must keep a HEALTHY POKEMON (a fainted one used to count).
      if I.holdsMail(mon) then return false, "mail" end
      if where == "box" then return true end
      local party = mod.game and mod.game.save and mod.game.save.party
      return I.healthyBesides(party, mon), "last"
    end

    function R.removeJobMon()
      local allowed, reason = R.canRemoveJobMon()
      if not allowed then return false, reason end
      local _, where, a, b = R.findJobMon()
      local save = mod.game and mod.game.save
      if not (save and where) then return false, "missing" end
      if where == "party" then
        return Boxes.releaseFromParty(save, a) == true
      end
      return Boxes.release(save, a, b) == true
    end

    function R.finish()
      local c = R.contract()
      local mon = R.findJobMon()
      if not (c and mon and R.stage() == R.CAUGHT) then
        return false, "missing"
      end
      if c.termsKey ~= "KEEP" then
        local canRemove, reason = R.canRemoveJobMon()
        if not canRemove then return false, reason end
      end
      -- 0.17.26: a POKEMON that is handed over gives its
      -- held item back first; a full BAG settles nothing.
      local save = mod.game and mod.game.save
      local held
      if c.termsKey ~= "KEEP" then
        local took, what = I.takeHeld(save, mon)
        if not took then return false, what end
        held = what
      end
      if c.terms.payout > 0 and not giveSnagBalls(c.terms.payout) then
        I.putHeldBack(save, mon, held)
        return false, "bag"
      end
      if c.termsKey ~= "KEEP" then
        local removed, reason = R.removeJobMon()
        if not removed then
          I.putHeldBack(save, mon, held)
          -- 0.17.28: no hand-over, no pay. The payout just
          -- above is taken back so a refused removal cannot leave the
          -- player paid and still holding the target.
          if c.terms.payout > 0 then
            Bag.remove(save, "SNAG_BALL", c.terms.payout,
              mod.game and mod.game.data)
          end
          return false, reason or "remove"
        end
      end
      mod.save:set("g2_repeat_completed", R.completed() + 1)
      R.clear()
      R.cleanupPending = true
      return true, c
    end

    function Z.resolveCarrier(name)
      local actor = Z.actors[name]
      if not actor then return false end
      local td = mod.game and mod.game.data and mod.game.data.gen2Trainers
      local cls = td and td.classes and td.classes[actor.class]
      if not (cls and cls.index and cls.trainers) then return false end
      for i, row in ipairs(cls.trainers) do
        if row.id == actor.member then
          Z.carriers[name] = { classIx = cls.index, memberIx = i }
          return true
        end
      end
      return false
    end

    function Z.armActor(world, name)
      local actor = Z.actors[name]
      local carrier = Z.carriers[name]
      local obj = actor and objectNamed(world, actor.map, name)
      if not (actor and carrier and obj) then return false end
      obj.trainer = {
        class = carrier.classIx, member = carrier.memberIx,
        seenText = actor.seen, winText = actor.win, lossText = actor.loss,
      }
      return true
    end

    function Z.expectedActor(mapId)
      local s = Z.stage()
      if s == Z.GRUNT_M and mapId == Z.GRUNT_M_MAP then
        return Z.GRUNT_M_NAME
      elseif s == Z.GRUNT_F and mapId == Z.GRUNT_F_MAP then
        return Z.GRUNT_F_NAME
      elseif (s == Z.PROTON or s == Z.CAUGHT)
          and mapId == Z.PROTON_MAP then
        return Z.PROTON_NAME
      end
      return nil
    end

    function Z.ensureActor(world, mapId)
      for name, actor in pairs(Z.actors) do
        if actor.map == mapId and name ~= Z.expectedActor(mapId) then
          removeNamed(world, mapId, name)
        end
      end
      local name = Z.expectedActor(mapId)
      if not name then return true end
      local actor = Z.actors[name]
      local carrier = Z.carriers[name]
      if not (actor and carrier) then return false end
      local obj = objectNamed(world, mapId, name)
      if obj then
        if Z.stage() == Z.CAUGHT then
          obj.trainer = nil
        elseif not obj.trainer then
          Z.armActor(world, name)
        end
        return true
      end
      local trainer
      if Z.stage() ~= Z.CAUGHT then
        trainer = {
          class = carrier.classIx, member = carrier.memberIx,
          seenText = actor.seen, winText = actor.win, lossText = actor.loss,
        }
      end
      local x, y = placeOrShift(world, mapId, actor.x, actor.y)
      if not x then errs("ZAPDOS SPAWN\nno free cell"); return false end
      local id, err = mod.world:spawnNpc(mapId, {
        name = name, sprite = actor.sprite,
        x = x, y = y, movement = MOVE_STANDING_DOWN,
        trainer = trainer,
      })
      if not id then errs("ZAPDOS SPAWN\n%s", tostring(err)); return false end
      return true
    end

    function Z.giveKingpinBall()
      local game = mod.game
      local save, data = game and game.save, game and game.data
      if not (save and save.inventory and data) then return false end
      -- gift_jingle: exempt (a job tool lent for PROTON's fight only, see Z.syncKingpin)
      return Bag.add(save, "KINGPIN_BALL", 1, data) == true
    end

    ------------------------------------------------------------------
    -- THE KINGPIN BALL EXISTS ONLY IN PROTON'S FIGHT (0.17.34).
    --  Before, the FOREMAN put it in the BAG, where it caught
    -- anything; thrown at any other POKEMON it was gone and the ZAPDOS job
    -- could never end. Now one rule, checked whenever the world settles:
    -- the BAG holds exactly one KINGPIN BALL while PROTON's fight is on and
    -- the ZAPDOS is not yet caught, and none at any other time. Thrown at
    -- CROBAT or WEEZING it is blocked and returned (throwBallAtTrainer).
    -- An old save that holds one has it taken back here and gets it again
    -- in the fight; one already thrown away elsewhere is lent again too.
    ------------------------------------------------------------------
    function Z.kingpinWanted()
      return Z.battleActive == true and Z.battleName == Z.PROTON_NAME
        and Z.kingpinIssued() and Z.stage() == Z.PROTON
    end
    function Z.syncKingpin()
      local game = mod.game
      local save, data = game and game.save, game and game.data
      if not (save and save.inventory and data) then return end
      local held = tonumber(save.inventory.KINGPIN_BALL) or 0
      local want = Z.kingpinWanted() and 1 or 0
      if held > want then
        Bag.remove(save, "KINGPIN_BALL", held - want, data)
      elseif held < want then
        Z.giveKingpinBall()
      end
    end

    -- 0.17.32: the job's bird, if it is in the Day-Care.
    function Z.inDayCare()
      return I.inDayCare(function(mon) return mon.snagZapdosJob == true end)
    end

    function Z.findJobMon()
      local save = mod.game and mod.game.save
      if not save then return nil end
      for i, mon in ipairs(save.party or {}) do
        if mon and mon.snagZapdosJob == true then
          return mon, "party", i
        end
      end
      for boxIndex = 1, Boxes.NUM_BOXES do
        local box = save.boxes and save.boxes[boxIndex]
        for slot, mon in ipairs(box or {}) do
          if mon and mon.snagZapdosJob == true then
            return mon, "box", boxIndex, slot
          end
        end
      end
      return nil
    end

    function Z.canRemoveJobMon()
      local mon, where = Z.findJobMon()
      if not mon then return false, "missing" end
      -- 0.17.26: never one carrying a letter, and the party
      -- must keep a HEALTHY POKEMON (a fainted one used to count).
      if I.holdsMail(mon) then return false, "mail" end
      if where == "box" then return true end
      local party = mod.game and mod.game.save and mod.game.save.party
      if not I.healthyBesides(party, mon) then return false, "last" end
      return true
    end

    function Z.removeJobMon()
      local allowed, reason = Z.canRemoveJobMon()
      if not allowed then return false, reason end
      local _, where, a, b = Z.findJobMon()
      local save = mod.game and mod.game.save
      if not (save and where) then return false end
      if where == "party" then
        return Boxes.releaseFromParty(save, a) == true
      end
      return Boxes.release(save, a, b) == true
    end

    function S.stage()
      return tonumber(mod.save:get("g2_sewer_stage", S.IDLE)) or S.IDLE
    end
    function S.setStage(value)
      mod.save:set("g2_sewer_stage", tonumber(value) or S.IDLE)
    end
    function S.draw()
      local out = {}
      local value = mod.save:get("g2_sewer_draw", "")
      for key in tostring(value):gmatch("[^|]+") do
        if S.roster[key] then out[#out + 1] = key end
      end
      return #out == 3 and out or nil
    end
    function S.setDraw(keys)
      mod.save:set("g2_sewer_draw",
        type(keys) == "table" and table.concat(keys, "|") or "")
    end
    -- "house" = beat the house match, "housed" = lost it.  Losing the
    -- double is not washing out of the card and must not say that it is.
    S.AFTER = { lose = true, semi = true, final = true,
      house = true, housed = true }
    function S.afterBattle()
      local value = mod.save:get("g2_sewer_after", "")
      return S.AFTER[value] and value or nil
    end
    function S.setAfterBattle(value)
      mod.save:set("g2_sewer_after", S.AFTER[value] and value or "")
    end
    function S.wins()
      return tonumber(mod.save:get("g2_sewer_wins", 0)) or 0
    end
    function S.eligible()
      return olivineStage() == CONTRACT_DONE and olivineRewarded()
        and olivineHeistPaid()
    end
    function S.shortName(key)
      return key == "GRUNT" and "GRUNT" or key or "FOE"
    end
    function S.currentKey()
      local draw = S.draw()
      local s = S.stage()
      if not draw then return nil end
      if s == S.SEMI then return draw[1] end
      if s == S.FINAL then return draw[2] end
      if s == S.HOUSE then return "PETREL" end
      return nil
    end

    function S.chooseMapBlocks(base, tileset)
      local Permissions = require("src.world.gen2.Permissions")
      local floors, walls = {}, {}
      for _, id in ipairs(base.blocks or {}) do
        local quad = tileset.collision and tileset.collision[id + 1]
        if quad then
          local allWalk, anyWalk = true, false
          for i = 1, 4 do
            local yes = Permissions.isWalkable(quad[i]) == true
            allWalk = allWalk and yes
            anyWalk = anyWalk or yes
          end
          if allWalk then floors[id] = (floors[id] or 0) + 1 end
          if not anyWalk then walls[id] = (walls[id] or 0) + 1 end
        end
      end
      local function mostUsed(rows)
        local best, count = nil, -1
        for id, n in pairs(rows) do
          if n > count then best, count = id, n end
        end
        return best
      end
      return mostUsed(floors), mostUsed(walls)
    end

    ------------------------------------------------------------------
    -- BOXING ROOM C (A-0082 stage 2, 0.17.0): the native room proof.
    --
    -- ring_c_room.lua is GENERATED (docs/ring_c/build_ring_c.py) from the
    -- room package's layered native pieces. It is the shared room
    -- description (contract `snag-ring-room`, exchange/CONTRACTS.md) AND the
    -- runtime tileset/map. Its tileset image is built at install by
    -- transforms.lua from the player's own Crystal sheets, so no ROM art
    -- ships. Crystal only: the recipe is measured against Crystal's 128x128
    -- sheets and skips anything else, so Gold/Silver keep the old room.
    --
    -- The ring entry is Blackthorn Gym's mechanism (changeblock + a re-apply
    -- on entry): block (4,6) has a CLOSED and an OPEN variant that differ
    -- only in the gap cell (9,12). The map data is CLOSED, block edits are
    -- never saved (World:replaceBlock keeps them in blockEdits), and entry
    -- re-closes it, so a reload or an interrupted beat always comes back
    -- closed with both ways out intact.
    ------------------------------------------------------------------
    local RING = {
      HAND_NAME = "SNAG_RING_HAND",
      -- New anchors on C, not the old room's coordinates: arrival just inside
      -- the door, PETREL at the foot of the ring stair, the doorman by the
      -- door, the foe inside on the east canvas, spectators ringside in the
      -- side stands. `move` is the facing (engine MOVE_STANDING_*).
      cells = {
        arrival = { x = 9, y = 16 }, petrel = { x = 11, y = 14, move = 8 },
        foe = { x = 11, y = 9, move = 8 }, specA = { x = 4, y = 7, move = 9 },
        specB = { x = 15, y = 7, move = 8 }, exit = { x = 11, y = 16, move = 8 },
      },
      busy = false,
    }
    -- engine/src/script/gen2/Movement.lua: step = 0x0c + direction
    -- (down 0, up 1, left 2, right 3); 0x47 ends the stream.
    local RING_STEP = { down = 0x0c, up = 0x0d, left = 0x0e, right = 0x0f }
    local RING_MOVE_END = 0x47
    local MOVE_STANDING_RIGHT = 9    -- engine src/world/gen2/Npc.lua MOVE

    function RING.room()
      if RING._room ~= nil then return RING._room or nil end
      RING._room = false
      local okRead, text = pcall(function() return mod:read("ring_c_room.lua") end)
      if not okRead or type(text) ~= "string" then
        errs("RING ROOM\nunreadable")
        return nil
      end
      local chunk, err = load(text, "@" .. tostring(mod.path) .. "/ring_c_room.lua")
      if not chunk then
        errs("RING ROOM\n%s", tostring(err))
        return nil
      end
      local okRun, room = pcall(chunk)
      if not okRun or type(room) ~= "table" or not room.runtime then
        errs("RING ROOM\nbad data")
        return nil
      end
      RING._room = room
      return room
    end

    function RING.active()
      return GameVersion.engine() == "crystal" and RING.room() ~= nil
    end

    -- Contract `snag-ring-room` (exchange/CONTRACTS.md): the
    -- shared description for a renderer, WITHOUT `runtime` (Snag's engine
    -- data, not part of the contract). A deep copy per call, so a reader can
    -- never write into the records Snag plays from. Readers check
    -- `contract` and `version`; Snag never checks who reads it.
    local function ringCopy(v)
      if type(v) ~= "table" then return v end
      local out = {}
      for k, x in pairs(v) do out[k] = ringCopy(x) end
      return out
    end
    mod.exports.ringRoom = function()
      local room = RING.room()
      if not room then return nil end
      local out = {}
      for k, v in pairs(room) do
        if k ~= "runtime" then out[k] = ringCopy(v) end
      end
      return out
    end

    -- [DEV] option, stage 2 only: the package drew the room in INDOOR, the
    -- vanilla Rocket Base is DUNGEON; compare them on device.
    function RING.environment()
      local v = mod.options and mod.options:get("dev_ring_palette")
      return v == "DUNGEON" and "DUNGEON" or "INDOOR"
    end
    -- The Gen 1 arm's options are defined below its own `return`, so this is
    -- the Gen 2 arm's only definition. Choice rows are read positionally:
    -- { displayLabel, storedValue }. Read at game.ready (installMap), so a
    -- change applies from the next launch.
    mod.options:define({
      { key = "dev_ring_palette", type = "choice",
        label = "[DEV] Ring palette",
        choices = { { "INDOOR", "INDOOR" }, { "DUNGEON", "DUNGEON" } },
        default = "INDOOR" },
    })

    -- Static crowd for the inhabited proof: vanilla walkers with the palette
    -- the cart gives each (sprites/VANILLA_OBJ_PALETTES.json `recommended`).
    -- Non-interactive, a density sample of the board's 71 records -- not 71
    -- characters. Seat lists come from the room records.
    local RING_CROWD = {
      { "SPRITE_GENTLEMAN", 9 }, { "SPRITE_SUPER_NERD", 9 },
      { "SPRITE_FISHER", 10 }, { "SPRITE_BIKER", 11 },
      { "SPRITE_COOLTRAINER_M", 8 }, { "SPRITE_POKEFAN_M", 11 },
      { "SPRITE_BEAUTY", 9 }, { "SPRITE_SAILOR", 9 },
      { "SPRITE_GRAMPS", 11 }, { "SPRITE_LASS", 10 },
      { "SPRITE_YOUNGSTER", 9 }, { "SPRITE_COOLTRAINER_F", 8 },
    }
    local RING_FACING = {
      down = MOVE_STANDING_DOWN, up = MOVE_STANDING_UP,
      left = MOVE_STANDING_LEFT, right = MOVE_STANDING_RIGHT,
    }

    function RING.staticObjects(room)
      local objects = {}
      local function add(sprite, palette, x, y, facing)
        objects[#objects + 1] = {
          index = #objects + 1, sprite = sprite, palette = palette or 0,
          movement = RING_FACING[facing] or MOVE_STANDING_DOWN,
          radius = { x = 0, y = 0 }, sight = 0, type = 0,
          x = x, y = y, eventFlag = 65535, hours = { -1, -1 },
        }
      end
      -- Giovanni on the VIP sofa; the empty seats round him are the staging
      -- (his dark suit vanishes in a full row). Watching only -- no talk, no
      -- effect on valuation or credit (order: decorative VIP seating).
      local vip = room.anchors.vip
      add("SPRITE_SNAG_GIOVANNI", 0, vip.x, vip.y, vip.facing)
      -- a small Pokemon standing behind the near rope (stage 2 proof item);
      -- Grimer is a stand-in (the cart had no Koffing/Meowth walker); since
      -- 0.17.19 it is anima-nel's Grimer, not the cart's
      local near = room.anchors.nearRope
      add("SPRITE_SNAG_GRIMER", 0, near.x, near.y, "down")
      -- 0.17.32 (confirmed): west seat 19 is (4,7), the cell
      -- the first ringside speaker (RING.cells.specA) stands on, so two
      -- people shared a tile and A found the crowd member, not the speaker.
      -- A seat on any named actor's cell is left empty; one figure was
      -- drawn there either way.
      local taken = {}
      for _, cell in pairs(RING.cells or {}) do
        if type(cell) == "table" and cell.x and cell.y then
          taken[cell.x .. "," .. cell.y] = true
        end
      end
      local n = 0
      for _, side in ipairs({ "north", "west", "east", "south" }) do
        for i, slot in ipairs(room.crowdSlots[side] or {}) do
          -- every third seat: enough to read as a crowd, cheap on the phone
          if i % 3 == 1 and not taken[slot.x .. "," .. slot.y] then
            n = n + 1
            local who = RING_CROWD[(n - 1) % #RING_CROWD + 1]
            add(who[1], who[2], slot.x, slot.y, slot.facing)
          end
        end
      end
      return objects
    end

    -- The room description stays the shared record; the engine gets its own
    -- copies so nothing the World does to a def writes back into it.
    function RING.install(maps, tilesets, def)
      local room = RING.room()
      local rt = room.runtime
      local ts = {}
      for k, v in pairs(rt.tileset) do ts[k] = v end
      ts.generation = 2
      tilesets[ts.id] = ts
      local world = mod.world:overworld()
      if world and world.tilesets then world.tilesets[ts.id] = ts end
      local blocks = {}
      for i, b in ipairs(rt.blocks) do blocks[i] = b end
      def.tileset, def.tilesetId = ts.id, nil
      def.blocks, def.borderBlock = blocks, rt.borderBlock
      def.environment = RING.environment()
      def.objects = RING.staticObjects(room)
      return true
    end

    function RING.gapBlockId(open)
      local room = RING.room()
      return room and (open and room.runtime.gapOpenBlock
        or room.runtime.gapClosedBlock)
    end

    function RING.setGap(open)
      local room = RING.room()
      if not room then return false end
      local g = room.anchors.gap.block
      local ok, done = pcall(function()
        return mod.world:replaceBlock(g.x, g.y, RING.gapBlockId(open))
      end)
      return ok and done
    end

    -- Entry re-closes the ropes if a live edit somehow survived, and drops a
    -- stale busy latch (a beat cut off by a warp or a reload).
    function RING.reapply(world)
      RING.busy = false
      local room = RING.room()
      if not (room and world and world.map and world.map.blocks) then return end
      local g = room.anchors.gap.block
      local index = g.y * world.map.width + g.x + 1
      if world.map.blocks[index] ~= RING.gapBlockId(false) then
        RING.setGap(false)
      end
    end

    function RING.objectId(name)
      local id = S.spawned[name]
      local n = id and tonumber(tostring(id):match("_obj_(%d+)$"))
      return n and n + 1 or nil      -- World:objectEntity: index = id - 1
    end

    -- World:beginMovement is the cart's applymovement: it freezes every
    -- other object and World:busy() holds the player's input until the
    -- stream ends. pcall'd, because a failed walk must never strand anyone.
    function RING.walk(objectId, dirs, onDone)
      local world = mod.world:overworld()
      if not (objectId and world and world.beginMovement) then return false end
      local bytes = {}
      for _, d in ipairs(dirs) do bytes[#bytes + 1] = RING_STEP[d] end
      bytes[#bytes + 1] = RING_MOVE_END
      return (pcall(world.beginMovement, world, objectId, bytes, onDone))
    end

    local function ringPlayerCell()
      local world = mod.world:overworld()
      local p = world and world.player
      if not p then return nil end
      return p.cellX, p.cellY
    end

    -- The held-rope beat, in: the hand at (10,13) holds the gap, the player
    -- climbs (9,14) -> (9,13) -> (9,12) -> (9,11), the hand steps back to
    -- (10,14) and the rope closes; he then returns to his post.
    function RING.enter()
      if RING.busy then return false end
      local x, y = ringPlayerCell()
      local path
      if x == 10 and y == 14 then path = { "left", "up", "up", "up" }
      elseif x == 9 and y == 14 then path = { "up", "up", "up" }
      elseif x == 9 and y == 13 then path = { "up", "up" }
      end
      if not path then return false end
      RING.busy = true
      RING.setGap(true)
      local function done()
        RING.setGap(false)
        RING.busy = false
      end
      local walked = RING.walk(0, path, function()
        local hand = RING.objectId(RING.HAND_NAME)
        local stepped = RING.walk(hand, { "down" }, function()
          RING.setGap(false)
          if not RING.walk(hand, { "up" }, function() RING.busy = false end) then
            RING.busy = false
          end
        end)
        if not stepped then done() end
      end)
      if not walked then
        done()
        mod.world:warpTo(S.MAP, 9, 11, "up")
      end
      return true
    end

    -- Out: from (9,11) or (10,11), facing the closed gap.
    function RING.leave()
      if RING.busy then return false end
      local x, y = ringPlayerCell()
      local path
      if x == 9 and y == 11 then path = { "down", "down", "down" }
      elseif x == 10 and y == 11 then path = { "left", "down", "down", "down" }
      end
      if not path then return false end
      RING.busy = true
      RING.setGap(true)
      local walked = RING.walk(0, path, function()
        RING.setGap(false)
        RING.busy = false
      end)
      if not walked then
        RING.setGap(false)
        RING.busy = false
        mod.world:warpTo(S.MAP, 9, 14, "down")
      end
      return true
    end

    function RING.talkHand()
      local x, y = ringPlayerCell()
      if not ((x == 10 and y == 14) or (x == 9 and y == 13)) then
        mod.world:queueScript({ { "text", "HAND: Ropes stay\nshut for now." } })
        return true
      end
      mod.world:queueScript({
        { "text", "HAND: I hold the\nropes. Going in?" },
      }, { onDone = function()
        local game = mod.game
        if not (game and game.stack) then return end
        game.stack:push(ListMenu.new(game, "THE RING", {
          { label = "STEP IN", value = "IN", reply = "Hold it open. I'm going in." },
          { label = "NOT YET", value = "NO", reply = "Not yet." },
        }, {
          kind = "snag.ring_entry",
          onChoose = function(item, list)
            list:close()
            if item and item.value == "IN" then RING.enter() end
          end,
        }))
      end })
      return true
    end

    function RING.talkGap()
      -- 0.17.32 (review finding, confirmed): the faced cell
      -- (9,12)/(10,12) is also faced from OUTSIDE the ring, from (9,13) or
      -- (11,12), where RING.leave refuses -- so the hand offered a way out
      -- that never came. Only from the two inside cells it can leave from.
      local x, y = ringPlayerCell()
      if not (y == 11 and (x == 9 or x == 10)) then return false end
      mod.world:queueScript({
        { "text", "HAND: Out? I've\ngot the rope." },
      }, { onDone = function() RING.leave() end })
      return true
    end

    function S.installMap(game)
      local data = game and game.data
      local maps = data and data.gen2Maps
      local tilesets = data and data.gen2Tilesets
      local base = maps and maps[S.SOURCE_MAP]
      local city = maps and maps[S.CITY_MAP]
      local tileset = base and tilesets and tilesets[base.tileset]
      if not (maps and base and city and tileset) then
        errs("SEWER MAP\nsource missing")
        return false
      end
      local floorBlock, wallBlock = S.chooseMapBlocks(base, tileset)
      if floorBlock == nil or wallBlock == nil then
        errs("SEWER MAP\nblocks missing")
        return false
      end
      local width, height, blocks = 10, 9, {}
      for by = 0, height - 1 do
        for bx = 0, width - 1 do
          local boundary = bx == 0 or by == 0
            or bx == width - 1 or by == height - 1
          blocks[#blocks + 1] = boundary and wallBlock or floorBlock
        end
      end
      maps[S.MAP] = {
        id = S.MAP, label = "CianwoodSewers", generation = 2,
        index = 1001, width = width, height = height,
        tileset = base.tileset, tilesetId = base.tilesetId,
        blocks = blocks, borderBlock = wallBlock,
        environment = base.environment, environmentId = base.environmentId,
        landmark = city.landmark, music = base.music,
        phoneService = false, palette = base.palette,
        fishGroup = base.fishGroup, connections = {}, warps = {},
        coordEvents = {}, bgEvents = {}, objects = {},
        sceneScripts = {}, callbacks = {}, source = "mod:snag_quest",
      }
      -- Same venue, same lookout, same map id: on Crystal the room inside is
      -- boxing room C and the actors stand on its anchors instead.
      if RING.active() and RING.install(maps, tilesets, maps[S.MAP]) then
        S.cells = RING.cells
      end
      local world = mod.world:overworld()
      if world and world.maps then world.maps[S.MAP] = maps[S.MAP] end
      return true
    end

    function S.resolveCarriers()
      local td = mod.game and mod.game.data and mod.game.data.gen2Trainers
      for key, foe in pairs(S.roster) do
        local cls = td and td.classes and td.classes[foe.class]
        local found
        for i, row in ipairs(cls and cls.trainers or {}) do
          if row.id == foe.member then
            S.carriers[key] = { classIx = cls.index, memberIx = i }
            found = true
            break
          end
        end
        if not found then errs("SEWER CARRIER\n%s missing", key) end
      end
    end

    function S.selectTeam()
      local save = mod.game and mod.game.save
      local indices = {}
      for i, mon in ipairs(save and save.party or {}) do
        if mon and mon.snagged == true and mon.isEgg ~= true then
          indices[#indices + 1] = i
          if #indices == 3 then break end
        end
      end
      if #indices < 3 then return nil end
      S.scopedTeam = indices
      return indices
    end

    function S.partyForBattle()
      local save = mod.game and mod.game.save
      local party = save and save.party
      local indices = S.scopedTeam or S.selectTeam()
      if not (party and indices and #indices == 3) then return nil end
      local out = {}
      for _, index in ipairs(indices) do
        local mon = party[index]
        if not (mon and mon.snagged == true and mon.isEgg ~= true) then
          -- 0.17.32: the party changed between rounds.
          -- Pick three stolen POKEMON again from the party as it is now,
          -- rather than giving up and letting the whole party in. Fewer
          -- than three left is still open (row filed): stopping a battle
          -- the engine has already begun needs its own design and a line.
          S.scopedTeam = nil
          local again = S.selectTeam()
          if not again then return nil end
          out = {}
          for _, i in ipairs(again) do out[#out + 1] = party[i] end
          return out
        end
        out[#out + 1] = mon
      end
      return out
    end

    function S.healTeam()
      for _, mon in ipairs(S.partyForBattle() or {}) do
        local maxHp = mon.stats and mon.stats.hp or mon.maxHp or mon.hp
        if maxHp then mon.hp = maxHp end
        mon.status = nil
        for _, move in ipairs(mon.moves or {}) do
          move.pp = move.maxPp or move.pp
        end
      end
    end

    function S.anchorLevel()
      local level = 28
      for _, mon in ipairs(S.partyForBattle() or {}) do
        level = math.max(level, tonumber(mon.level) or 1)
      end
      return math.min(55, level)
    end

    function S.newDraw()
      local keys = { "GRUNT", "ARIANA", "BRUNO" }
      for i = #keys, 2, -1 do
        local j = math.random(i)
        keys[i], keys[j] = keys[j], keys[i]
      end
      return keys
    end

    function S.beginRun()
      if not S.selectTeam() then return false end
      S.healTeam()
      S.setDraw(S.newDraw())
      mod.save:set("g2_sewer_double", 0)
      S.setStage(S.SEMI)
      S.setAfterBattle(nil)
      S.cleanupPending = true
      return true
    end

    function S.removeActor(world, mapId, name)
      local id = S.spawned[name]
      S.spawned[name] = nil
      if id then pcall(function() mod.world:removeNpc(id) end) end
      removeNamed(world, mapId, name)
    end

    function S.spawnActor(mapId, def)
      local id, err = mod.world:spawnNpc(mapId, def)
      if not id then
        errs("SEWER SPAWN\n%s", tostring(err))
        return false
      end
      S.spawned[def.name] = id
      return true
    end

    function S.syncCity(world)
      if not (world and world.map and world.map.id == S.CITY_MAP) then
        return false
      end
      if not S.eligible() then
        S.removeActor(world, S.CITY_MAP, S.LOOKOUT_NAME)
        return true
      end
      if objectNamed(world, S.CITY_MAP, S.LOOKOUT_NAME) then return true end
      local spots = {
        S.CITY_LOOKOUT, { x = 27, y = 44 }, { x = 26, y = 45 },
      }
      local spot
      for _, candidate in ipairs(spots) do
        if usable(world, candidate.x, candidate.y) then spot = candidate break end
      end
      if not spot then return false end
      return S.spawnActor(S.CITY_MAP, {
        name = S.LOOKOUT_NAME, sprite = "SPRITE_ROCKET_GIRL",
        x = spot.x, y = spot.y, movement = MOVE_STANDING_LEFT,
      })
    end

    function S.makeTrainer(key)
      local foe, carrier = S.roster[key], S.carriers[key]
      if not (foe and carrier) then return nil end
      return {
        class = carrier.classIx, member = carrier.memberIx,
        seenText = foe.seen, winText = foe.win, lossText = foe.loss,
      }
    end

    function S.syncInterior(world)
      if not (world and world.map and world.map.id == S.MAP) then return false end
      for _, name in ipairs({ S.PETREL_NAME, S.FOE_NAME, S.SPEC_A_NAME,
          S.SPEC_B_NAME, S.EXIT_NAME, RING.HAND_NAME }) do
        S.removeActor(world, S.MAP, name)
      end
      -- During the house match PETREL is down in the pit as the foe, so his
      -- host actor must not also stand at the rail.
      if S.stage() ~= S.HOUSE then
        S.spawnActor(S.MAP, {
          name = S.PETREL_NAME, sprite = "SPRITE_ROCKET", palette = 11,
          x = S.cells.petrel.x, y = S.cells.petrel.y,
          movement = S.cells.petrel.move or MOVE_STANDING_UP, sewerRole = "petrel",
        })
      end
      S.spawnActor(S.MAP, {
        name = S.EXIT_NAME, sprite = "SPRITE_ROCKET", palette = 11,
        x = S.cells.exit.x, y = S.cells.exit.y,
        movement = S.cells.exit.move or MOVE_STANDING_LEFT, sewerRole = "exit",
      })
      -- Room C's ring hand: SPRITE_BLACK_BELT is the package's stand-in, not
      -- a new canonical role; palette 11
      -- is the cart's own for that sprite (VANILLA_OBJ_PALETTES.json).
      if S.cells == RING.cells then
        local hand = RING.room().anchors.ringHand
        S.spawnActor(S.MAP, {
          name = RING.HAND_NAME, sprite = "SPRITE_BLACK_BELT", palette = 11,
          x = hand.x, y = hand.y, movement = MOVE_STANDING_LEFT,
          sewerRole = "ring_hand",
        })
      end

      local current = S.currentKey()
      if current then
        local foe = S.roster[current]
        S.spawnActor(S.MAP, {
          name = S.FOE_NAME, sprite = foe.sprite, palette = foe.palette,
          x = S.cells.foe.x, y = S.cells.foe.y,
          movement = S.cells.foe.move or MOVE_STANDING_DOWN, sewerKey = current,
          trainer = S.makeTrainer(current),
        })
      end

      local spectators = {}
      for _, key in ipairs(S.draw() or { "ARIANA", "BRUNO", "GRUNT" }) do
        if key ~= current then spectators[#spectators + 1] = key end
      end
      for i, name in ipairs({ S.SPEC_A_NAME, S.SPEC_B_NAME }) do
        local key = spectators[i]
        local foe = key and S.roster[key]
        local cell = i == 1 and S.cells.specA or S.cells.specB
        if foe then
          S.spawnActor(S.MAP, {
            name = name, sprite = foe.sprite, palette = foe.palette,
            x = cell.x, y = cell.y,
            movement = cell.move or MOVE_STANDING_DOWN, sewerKey = key,
          })
        end
      end
      return true
    end

    function S.announceDraw()
      local draw = S.draw()
      if not draw then return false end
      mod.world:queueScript({
        { "text", "PETREL: Four slots\nTwo rounds." },
        { "text", "YOU vs " .. S.shortName(draw[1]) .. "\n"
          .. S.shortName(draw[2]) .. " vs " .. S.shortName(draw[3]) },
        { "text", "First three stolen\nmons do the work." },
        { "text", "PETREL: Yes.\nThat is BRUNO." },
        { "text", "He calls it\ncross-training." },
      })
      return true
    end

    function S.openEntryMenu()
      local game = mod.game
      if not (game and game.stack) then return false end
      local menu
      menu = ListMenu.new(game, "SEWER CIRCUIT", {
        { label = "ENTER", value = "ENTER", reply = "Put me on the card." },
        { label = "NOT NOW", value = "LEAVE", reply = "Not now." },
      }, {
        kind = "snag.sewer_entry",
        onChoose = function(item, list)
          list:close()
          if item and item.value == "ENTER" then
            if S.beginRun() then
              S.syncInterior(mod.world:overworld())
              S.announceDraw()
            else
              mod.world:queueScript({
                { "text", "Need three stolen\nmons in the party." },
              })
            end
          else
            S.offerShop()
          end
        end,
      })
      game.stack:push(menu)
      return true
    end

    -- 0.17.37: PETREL sells TEAM R BALLs at 10,000 (the
    -- item's own price; Desk Q1 "10,000"). Offered whenever the player does
    -- not step onto the card. The line is approved (Desk "Keep all three"):
    -- locked. The engine's own mart (src/ui/gen2/MartMenu.lua MartMenu.new:
    -- opts.marts.lists[martId + 1] is the shelf) does the money, quantity,
    -- full-BAG and not-enough-money handling in the game's own words.
    S.SHOP = { lists = { { "TEAM_R_BALL" } }, default = { "TEAM_R_BALL" } }
    function S.openShop()
      local game = mod.game
      if not (game and game.stack and game.data
          and game.data.items and game.data.items.TEAM_R_BALL) then
        return false
      end
      local MartMenu = require("src.ui.gen2.MartMenu")
      local ok, menu = pcall(MartMenu.new, game,
        { marts = S.SHOP, martId = 0, martType = "STANDARD" })
      if not ok or not menu then errs("PETREL SHOP\n%s", tostring(menu)); return false end
      game.stack:push(menu)
      return true
    end
    function S.offerShop()
      mod.world:queueScript({
        { "text", "PETREL: Rocket\nstock. Buying?" },
      }, {
        onDone = function()
          local game = mod.game
          if not (game and game.stack) then return end
          game.stack:push(SnagChoiceBox.new(game, function(yes)
            if yes then S.openShop() end
          end, { defaultNo = true }))
        end,
      })
      return true
    end

    -- 0.17.37: the CLONE BALL is paid once per save.
    S.CLONE_FLAG = "g2_sewer_clone_paid"
    function S.cloneDue()
      return mod.save:get(S.CLONE_FLAG, false) ~= true
    end

    function S.talkPetrel()
      local s = S.stage()
      if s == S.IDLE then
        if not S.selectTeam() then
          mod.world:queueScript({
            { "text", "PETREL: Three\nstolen mons only." },
            -- 0.17.30: the pit takes any POKEMON marked
            -- snagged, and a Shadow rescue is marked too, which no line
            -- said. FOR TESTING -- NOT
            -- approved.
            { "text", "Rescued ones count\ntoo. Stolen twice." },
            { "text", "First three stolen\nmons take the pit." },
          }, { onDone = function() S.offerShop() end })
          return true
        end
        local first = S.wins() > 0 and "PETREL: Again?\nCrowd knows you."
          or "PETREL: Welcome.\nWet circuit rules."
        mod.world:queueScript({
          { "text", first },
          { "text", "Three stolen mons.\nTwo rounds. No law" },
        }, { onDone = function() S.openEntryMenu() end })
        return true
      elseif s == S.SEMI or s == S.FINAL then
        -- Unreachable today (setDraw(nil) is always paired with IDLE) but
        -- unexitable if a roster key is ever renamed: the host would say
        -- "Talk to FOE." forever.  Nothing is owed mid-card, so void it.
        if not S.currentKey() then
          S.setStage(S.IDLE)
          S.setDraw(nil)
          S.setAfterBattle(nil)
          S.scopedTeam = nil
          S.cleanupPending = true
          mod.world:queueScript({
            { "text", "PETREL: Card's\nvoid. Start over." },
          })
          return true
        end
        local label = S.shortName(S.currentKey())
        local title = s == S.SEMI and "PETREL: Semifinal."
          or "PETREL: The final."
        mod.world:queueScript({
          { "text", title .. "\nTalk to " .. label .. "." },
        })
        return true
      elseif s == S.PURSE then
        mod.world:queueScript({
          { "text", "PETREL: Card is\nclear. Your purse." },
          { "text", "One HEIST BALL now\nor two. Fight me." },
        }, { onDone = function() S.openHouseMenu() end })
        return true
      elseif s == S.CHAMPION then
        local game = mod.game
        local save, data = game and game.save, game and game.data
        if not (save and data) then return false end
        local doubled = tonumber(mod.save:get("g2_sewer_double", 0)) == 1
        -- 0.17.37: the first purse also pays ONE CLONE BALL
        -- per save. Both go in or neither (the flag is written only after
        -- both landed), so a full BALL pocket is retried whole and the
        -- CLONE BALL can never be paid twice or lost.
        local cloneDue = S.cloneDue()
        -- gift_jingle: exempt (line + jingle follow below through GiftLine.say)
        if cloneDue and Bag.add(save, "CLONE_BALL", 1, data) ~= true then
          mod.world:queueScript({
            { "text", "PETREL: BALL bag\nneeds room." },
          })
          return true
        end
        -- gift_jingle: exempt (line + jingle follow below through GiftLine.say)
        if Bag.add(save, "HEIST_BALL", doubled and 2 or 1, data) ~= true then
          if cloneDue then Bag.remove(save, "CLONE_BALL", 1, data) end
          mod.world:queueScript({
            { "text", "PETREL: BALL bag\nneeds room." },
          })
          return true
        end
        if cloneDue then mod.save:set(S.CLONE_FLAG, true) end
        mod.save:set("g2_sewer_wins", S.wins() + 1)
        mod.save:set("g2_sewer_double", 0)
        S.setStage(S.IDLE)
        S.setDraw(nil)
        S.setAfterBattle(nil)
        S.scopedTeam = nil
        S.cleanupPending = true
        GiftLine.say(mod, "HEIST_BALL",
          doubled and "PETREL: You beat\nthe house. Two."
            or "PETREL: Champion.\nOne HEIST BALL.",
          function()
            GiftLine.pages({ "House keeps quiet.\nPurse is yours." }, function()
              -- Line approved 2026-11-30: locked.
              if cloneDue then
                GiftLine.say(mod, "CLONE_BALL", "Circuit's yours.\nOne CLONE BALL.")
              end
            end)
          end)
        return true
      end
      return false
    end

    -- Double or nothing.  Declining routes straight back through the
    -- CHAMPION payout above rather than duplicating the Bag.add guard.
    function S.openHouseMenu()
      local game = mod.game
      if not (game and game.stack) then return false end
      local menu
      menu = ListMenu.new(game, "THE HOUSE", {
        { action = "PURSE", label = "TAKE PURSE", value = "PURSE", reply = "I'll take the purse." },
        { action = "FIGHT", label = "FIGHT PETREL", value = "HOUSE", reply = "Double or nothing. Let's go." },
      }, {
        kind = "snag.sewer_house",
        onChoose = function(item, list)
          list:close()
          if item and item.value == "HOUSE" then
            S.setStage(S.HOUSE)
            S.healTeam()
            S.cleanupPending = true
            S.syncInterior(mod.world:overworld())
            mod.world:queueScript({
              { "text", "PETREL: Then step\ndown to the water." },
            })
          else
            S.setStage(S.CHAMPION)
            S.talkPetrel()
          end
        end,
      })
      game.stack:push(menu)
      return true
    end

    function S.talkSpectator(key)
      local rows = key == "BRUNO" and {
          { "text", "BRUNO: I heard\nthis pit had bite." },
        } or key == "ARIANA" and {
          { "text", "ARIANA: He calls\nit cross-training." },
        } or {
          { "text", "That's BRUNO.\nFrom the LEAGUE!" },
        }
      mod.world:queueScript(rows)
      return true
    end

    function S.talkLookout()
      mod.world:queueScript({
        { "text", "LOOKOUT: Three\nstolen fighters?" },
        { "text", "Drain is open.\nNo clean teams." },
        { "warp", S.MAP, S.cells.arrival.x, S.cells.arrival.y, "up" },
      })
      return true
    end

    function S.talkExit()
      -- room C has a door, not a ladder
      local line = S.cells == RING.cells and "GRUNT: Fresh air?\nI'll get the door."
        or "GRUNT: Fresh air?\nUse the ladder."
      mod.world:queueScript({
        { "text", line },
        { "warp", S.CITY_MAP, S.CITY_RETURN.x, S.CITY_RETURN.y,
          S.CITY_RETURN.facing },
      })
      return true
    end

    function S.installPartyScope()
      local ok, err = pcall(function()
        local World = require("src.world.gen2.World")
        World._snagSewerOriginals = World._snagSewerOriginals
          or { startBattle = World.startBattle }
        local original = World._snagSewerOriginals.startBattle
        if type(original) ~= "function" then error("startBattle missing") end
        World.startBattle = function(self, opts, onDone)
          if S.battleActive then
            local party = S.partyForBattle()
            if party and #party == 3 then
              opts = opts or {}
              opts.party = party
              -- Battle.new keeps this very table (src/battle/gen2/Battle.lua
              -- self.party = opts.party), so the menus below can show it.
              S.battleParty = party
            end
          end
          return original(self, opts, onDone)
        end
      end)
      if not ok then errs("SEWER PARTY\n%s", tostring(err)) end
      -- 0.17.39 (conflict review, confirmed at engine
      -- v0.4.8): BattleState:openShiftParty (src/ui/gen2/BattleState.lua, the
      -- SHIFT-style "switch?" between enemy POKEMON) opens Gen2PartyMenu with
      -- no `party`, so PartyMenu.new falls back to save.party and the row
      -- picked is then used as an index into the round's three entrants
      -- (Battle:shiftSwitch). Picking row 3 sent out entrant 3, not the
      -- POKEMON shown. While a round is live, a battle party menu that came
      -- without a party shows the round's party, as the regular switch menu
      -- already does. Same shape as Indigo's own fix for its battles.
      local ok2, err2 = pcall(function()
        local PartyMenu = require("src.ui.gen2.PartyMenu")
        PartyMenu._snagOriginals = PartyMenu._snagOriginals
          or { new = PartyMenu.new }
        local originalNew = PartyMenu._snagOriginals.new
        if type(originalNew) ~= "function" then error("PartyMenu.new missing") end
        PartyMenu.new = function(game, opts)
          if S.battleActive and S.battleParty and type(opts) == "table"
              and opts.battle and opts.party == nil then
            local scoped = {}
            for k, v in pairs(opts) do scoped[k] = v end
            scoped.party = S.battleParty
            opts = scoped
          end
          return originalNew(game, opts)
        end
      end)
      if not ok2 then errs("SEWER MENU\n%s", tostring(err2)) end
    end

    function S.handleBattleEnd(result)
      if not S.battleActive then return false end
      local stageNow = S.stage()
      S.battleActive = false
      S.battleKey = nil
      S.battleParty = nil
      local world = mod.world:overworld()
      local foe = world and objectNamed(world, S.MAP, S.FOE_NAME)
      if foe then foe.trainer = nil end
      S.healTeam()
      if result ~= "win" then
        S.setStage(S.IDLE)
        S.setDraw(nil)
        S.setAfterBattle(stageNow == S.HOUSE and "housed" or "lose")
        S.scopedTeam = nil
      elseif stageNow == S.SEMI then
        S.setStage(S.FINAL)
        S.setAfterBattle("semi")
      elseif stageNow == S.FINAL then
        S.setStage(S.PURSE)
        S.setAfterBattle("final")
      elseif stageNow == S.HOUSE then
        S.setStage(S.CHAMPION)
        mod.save:set("g2_sewer_double", 1)
        S.setAfterBattle("house")
      end
      S.cleanupPending = true
      return true
    end

    S.installPartyScope()

    local function giveHeistBalls(n)
      local game = mod.game
      local save, data = game and game.save, game and game.data
      if not (save and save.inventory and data) then return false end
      -- gift_jingle: exempt (helper: the caller plays the line through GiftLine.say)
      return Bag.add(save, "HEIST_BALL", n or 1, data) == true
    end

    -- Stationary collector: no sight cone. World:interactBody starts Gold's
    -- trainer script only when the player deliberately talks to her.
    local function spawnGirlForAmbush(world)
      -- 0.17.32: the job is ARMED whenever this runs, so the
      -- lass must be a trainer. After a snag she is left standing defanged
      -- (no trainer) for her aftermath lines; quitting to the title without
      -- saving and continuing an earlier ARMED save kept that defanged
      -- object, and she could no longer be battled. Replace her.
      local existing = objectNamed(world, MAP, GIRL_NAME)
      if existing and existing.trainer then return true end
      if existing then removeNamed(world, MAP, GIRL_NAME) end
      if not (world and world.map and world.map.id == MAP) then return false end
      local x, y = placeOrShift(world, MAP, 48, 13)
      if not x then errs("INTRO MARK\nno free cell"); return false end
      local id, err = mod.world:spawnNpc(MAP, {
        name = GIRL_NAME, sprite = "SPRITE_LASS",
        x = x, y = y, movement = MOVE_STANDING_DOWN, sight = 0,
        trainer = {
          class = girlClassIx, member = girlMemberIx,
          seenText = GIRL_SEEN, winText = GIRL_WIN, lossText = GIRL_LOSS,
        },
      })
      if not id then errs("GIRL SPAWN\n%s", tostring(err)); return false end
      return true
    end

    -- Exactly one ball for the intro.
    --
    -- 0.14.40: this used to Bag.remove the player's ENTIRE SNAG BALL stack
    -- first, to normalize a leftover stack from the private test builds
    -- that stocked Gold marts.  Those builds are gone and marts are not
    -- stocked on Gold, so the only thing that line can do now is destroy
    -- balls belonging to someone carrying a save from one of them.  Adding
    -- is enough; the intro is gated on STAGE_NEW and cannot repeat.
    local function giveOneSnagBall()
      local game = mod.game
      local save, data = game and game.save, game and game.data
      if not (save and save.inventory and data) then return false end
      -- The two re-issues of a spent tool (F.talk, the sailor's ARMED talk)
      -- announce it through I.reissued (0.17.22).
      -- gift_jingle: exempt (helper: the caller plays the line through GiftLine.say)
      return Bag.add(save, "SNAG_BALL", 1, data) == true
    end

    -- Completing a contract pays a flat fee on top of whatever the mark
    -- itself fences for (0.14.41).  Finishing the Goldenrod job used to pay
    -- literally nothing -- the broker congratulated the player and that was
    -- the whole reward -- so a contract cost balls and returned none.
    local CONTRACT_REWARD_BALLS = 5

    giveSnagBalls = function(n)
      local game = mod.game
      local save, data = game and game.save, game and game.data
      if not (save and save.inventory and data) then return false end
      -- gift_jingle: exempt (helper: the caller plays the line through GiftLine.say)
      return Bag.add(save, "SNAG_BALL", n, data) == true
    end

    local function giveRewardSnagBalls()
      return giveSnagBalls(5)
    end

    ------------------------------------------------------------------
    -- THE DEAD-END VALVE (0.14.40).
    --
    -- Every Snag Ball on Gold comes from a finite list: one from the
    -- sailor, five from his reward, one HEIST BALL from Ecruteak.  After
    -- that the fence is the only source, and it pays for a SNAGGED
    -- Pokemon -- so it costs a ball to earn balls.  Miss with the last
    -- one holding nothing stolen and the questline is over permanently,
    -- with no recovery path in the game.  Gold marts are deliberately
    -- not stocked, so Red's mart safety net does not exist here.
    --
    -- Reported from device play, 2026-08-13.
    --
    -- The fix is a valve, not an economy: the fence hands over exactly
    -- one base ball when the player has NOTHING to act with.  Both
    -- halves of that test matter --
    --
    --   * count every tier, not just SNAG_BALL.  A player holding a
    --     HEIST BALL is not stuck, and firing for them would hand out a
    --     free ball on every visit.
    --   * "sellable" means the fence would actually take it: the sale
    --     path below refuses to leave the player with no Pokemon
    --     (#party < 2), so a lone snagged mon is NOT a way out and must
    --     not suppress the valve.  Getting this wrong leaves the player
    --     exactly as stuck as before, which is the failure this whole
    --     change exists to remove.
    --
    -- It can fire repeatedly -- throw the free ball, miss, walk back,
    -- get another.  That is the point and it is not farmable: it only
    -- ever fires at total zero, so nothing can be accumulated.
    ------------------------------------------------------------------
    local function snagBallsHeld()
      local inv = mod.game and mod.game.save and mod.game.save.inventory
      if type(inv) ~= "table" then return 0 end
      local n = 0
      for id in pairs(SNAG_BALL_TIERS) do
        -- A KINGPIN BALL reserved for a live ZAPDOS job is not stock the
        -- player can spend -- the foreman's own line says "Save that BALL.
        -- It is for ZAPDOS." -- exactly as isReservedMon treats the job's
        -- target.  Counting it made a player holding only that ball read as
        -- not dead-ended, so the valve withheld the courtesy ball and pushed
        -- them toward the one throw that ends the arc for good.
        if not (id == "KINGPIN_BALL" and Z.kingpinIssued()
            and Z.stage() ~= Z.NONE and Z.stage() ~= Z.RESOLVED) then
          n = n + (tonumber(inv[id]) or 0)
        end
      end
      return n
    end

    -- What can actually FIGHT, not what fills a party slot (0.15.8). An egg
    -- occupies a slot and cannot battle, so it must never be what keeps a
    -- player "not empty" -- see the note on hasSellableSnaggedMon below.
    battlers = function(party, excluding)
      local n = 0
      for _, mon in ipairs(party or {}) do
        if mon ~= excluding and type(mon) == "table" and mon.isEgg ~= true then
          n = n + 1
        end
      end
      return n
    end

    ------------------------------------------------------------------
    -- SHADOW OPENING (0.17.3). Ruling: exchange/decisions/
    -- 2026-10-27-shadow-opening-split.md; contract `shadow-opening` in
    -- exchange/CONTRACTS.md (names approved 2026-10-27).
    --
    -- ONLY when shadow_pokemon is active, the Route 29 middleman is the fence
    -- who sends you after RUI instead of the lass -- never by name: the player
    -- learns it from her. Every Rui scene
    -- (loan, theft battle, refusal catch-up, recruitment, checks) is Shadow
    -- Pokemon's; Snag recasts the fence, grants its Balls and reads the REAL
    -- Meowth as proof. mod.find is asked at TALK time, never at load: Shadow
    -- Pokemon hard-depends on Snag, so it loads after this file runs. Without
    -- it, 0.17.2's opening (the lass) runs unchanged -- approved, so locked.
    --
    -- Shadow writes, Snag reads: mon.storyId == "shadow_pokemon:rui_meowth"
    -- (Rui's one Meowth, whether lent or stolen) and mon.onLoanFrom == "rui"
    -- (while lent). Snag writes, Shadow reads: getFenceJob() below. Snag never
    -- writes either mon field and never takes the Meowth: the fence LOOKS.
    ------------------------------------------------------------------
    local RUI_STORY = "shadow_pokemon:rui_meowth"
    local F = {}
    function F.shadowActive() return mod.find("shadow_pokemon") ~= nil end
    local function fget(key, default) return mod.save:get("g2_fence_" .. key, default) end
    local function fset(key, v) mod.save:set("g2_fence_" .. key, v) end
    -- The kind of job is fixed when it is TAKEN: a Rui job stays one if Shadow
    -- Pokemon leaves, and a FINISHED lass job stays a lass job if it arrives.
    function F.ruiJob() return fget("mode", "") == "rui" end
    -- 0.17.44:
    --  a lass job taken but not done, on a save that now has Shadow
    -- Pokemon, goes back to untaken, so the fence offers RUI's job instead and
    -- no lass waits on ROUTE 29. A finished lass job (STAGE_DONE) is kept.
    -- Asked at runtime only (map entry, press): Shadow loads after Snag.
    -- 0.17.45:
    --  a FINISHED lass job is reopened instead. The intro
    -- stage and reward stay DONE (Snag's later chain keys off them), the
    -- player keeps the lass's MEOWTH and 5 BALLs, and the Rui job runs on
    -- its own fence keys (g2_fence_rstage / g2_fence_rdone) through
    -- F.jstage/F.jrewarded below, with RUI's fee payable on top.
    function F.reopened() return fget("reopened", false) == true end
    function F.jstage()
      if F.reopened() then return tonumber(fget("rstage", STAGE_NEW)) or STAGE_NEW end
      return stage()
    end
    function F.setJstage(v)
      if F.reopened() then fset("rstage", v) else setStage(v) end
    end
    function F.jrewarded()
      if F.reopened() then return fget("rdone", false) == true end
      return rewardClaimed()
    end
    function F.setJrewarded()
      if F.reopened() then fset("rdone", true) else setRewardClaimed(true) end
    end
    function F.convertLass()
      if F.ruiJob() or F.reopened() or not F.shadowActive() then return false end
      local s = stage()
      if s == STAGE_ARMED then setStage(STAGE_NEW); return true end
      if s == STAGE_DONE then fset("reopened", true); return true end
      return false
    end
    -- Contract fence-job-kind (field name approved
    -- 2026-12-01): "rui", "lass" or nil before any job. A lass job seen
    -- by Shadow Pokemon reads nil (0.17.45: finished ones too): it is
    -- converted on the next ROUTE 29 entry or press, whichever mod's
    -- map.entered listener runs first, so RUI is placed as on a new game.
    function F.kind()
      if F.ruiJob() then return "rui" end
      if F.reopened() then return nil end
      local s = stage()
      if s == STAGE_ARMED or s == STAGE_DONE then
        return (not F.shadowActive()) and "lass" or nil
      end
      return nil
    end
    function F.isRui(mon) return type(mon) == "table" and mon.storyId == RUI_STORY end
    -- A Shadow taken with a SNAG BALL is a RESCUE, not a theft (contract
    -- shadow-pokemon-flag: Snag reads mon.shadow to tell them apart). It stays
    -- one after purification, so purified/shadowFrom count too (Shadow
    -- Pokemon, opening chunk B, 0.17.5): never fence stock, no bounty, no job.
    function F.isRescue(mon)
      return type(mon) == "table" and (mon.shadow == true
        or mon.purified == true or mon.shadowFrom ~= nil)
    end
    -- 0.17.47 (REQUESTS 1528 Q3b; developer via the Desk 2026-12-04, option A,
    -- ledger aura-trainer-1528): Too Many Balls' AURA BALL and AURA BALL+ are a
    -- snag throw ONLY at a trainer's Shadow Pokemon (shadow-pokemon-flag:
    -- mon.shadow == true), and then count as a snag under every rule below. At
    -- an ordinary trainer Pokemon they get the game's own block, like any
    -- non-snag ball. Deliberately NOT in SNAG_BALL_TIERS: that table (and the
    -- snagBallIds export built from it) means "can take ANY trainer Pokemon".
    -- Snag never calls openHeart; Too Many Balls does, on pokemon.caught.
    F.AURA = { AURA_BALL = true, AURA_BALL_OC = true }
    function F.auraSnag(itemId, mon)
      return F.AURA[itemId] == true and type(mon) == "table" and mon.shadow == true
    end
    -- Durable, set once, never cleared (contract). proofWith: "loan"/"snagged".
    function F.facts()
      local with = fget("proofWith", "")
      return {
        accepted = fget("accepted", false) == true,
        refused = fget("refused", false) == true,
        proofShown = fget("proofShown", false) == true,
        proofWith = with ~= "" and with or nil,
        proofPaid = fget("proofPaid", false) == true,
        soldRuiMeowth = fget("soldRuiMeowth", false) == true,
        kind = F.kind(),
      }
    end
    function F.findRui()
      local save = mod.game and mod.game.save
      if not save then return nil end
      for i, mon in ipairs(save.party or {}) do
        if F.isRui(mon) then return mon, "party", i end
      end
      for boxIndex = 1, Boxes.NUM_BOXES do
        for slot, mon in ipairs(save.boxes and save.boxes[boxIndex] or {}) do
          if F.isRui(mon) then return mon, "box", boxIndex, slot end
        end
      end
      -- 0.17.32: the Day-Care too, or a deposited MEOWTH
      -- read as gone and the fence closed the job with no fee.
      local dc = I.inDayCare(F.isRui)
      if dc then return dc, "daycare" end
      return nil
    end
    -- Contract read side for Shadow Pokemon. Published both as a plain export
    -- and under exports.snag_quest, the spelling the contract uses.
    mod.exports.getFenceJob = function() return F.facts() end
    mod.exports.snag_quest = mod.exports.snag_quest or {}
    mod.exports.snag_quest.getFenceJob = mod.exports.getFenceJob
    -- 0.17.42 (; contract snag-ball-ids, name approved
    -- 2026-12-01): the set of every ball Snag's snag
    -- rules cover, built from SNAG_BALL_TIERS so a ball added there is
    -- published with it. A fresh copy: a reader cannot change Snag's table.
    do
      local ids = {}
      for id in pairs(SNAG_BALL_TIERS) do ids[id] = true end
      mod.exports.snag_quest.snagBallIds = ids
    end

    -- A live job's target is spoken for.  Settling a repeat job or the
    -- ZAPDOS job needs that one Pokemon and no other, so no fence may buy
    -- it out from under the job.  This is a courtesy refusal, not the fix:
    -- the PC can still release it, which is why the broker can call a job
    -- off (R.abandon).
    local function isReservedMon(mon)
      if type(mon) ~= "table" then return false end
      -- Rui's lent Meowth is hers: no fence buys it (contract shadow-opening).
      if mon.onLoanFrom ~= nil then return true end
      -- A rescued Shadow, before or after purification, is never fence stock.
      if F.isRescue(mon) then return true end
      if mon.snagZapdosJob == true and Z.stage() ~= Z.RESOLVED then
        return true
      end
      local jobId = R.jobId()
      return R.stage() ~= R.NONE and jobId > 0
        and tonumber(mon.snagRepeatJobId) == jobId
    end

    -- "Sellable" must mean a sale would actually be ALLOWED, or the valve
    -- and the sale disagree and the player falls between them.  A reserved
    -- job target is NOT sellable, so a player holding only that one still
    -- counts as dead-ended and still gets the courtesy BALL.
    local function hasSellableSnaggedMon()
      -- 0.17.27: the SAME conditions the sale itself applies
      -- since 0.17.26 -- another HEALTHY POKEMON must stay behind and the
      -- candidate may not carry MAIL. This used to count any non-EGG party
      -- member whatever its HP and never looked at MAIL, so with no BALLs,
      -- one stolen POKEMON and only a fainted reserve (or MAIL on the
      -- candidate) the fence withheld the courtesy BALL as "you have goods"
      -- and then refused to buy them.
      local party = mod.game and mod.game.save and mod.game.save.party
      if type(party) ~= "table" then return false end
      for _, mon in ipairs(party) do
        if type(mon) == "table" and mon.snagged == true
            and not isReservedMon(mon) and not I.holdsMail(mon)
            and I.healthyBesides(party, mon) then
          return true
        end
      end
      return false
    end

    local function isDeadEnded()
      return snagBallsHeld() == 0 and not hasSellableSnaggedMon()
    end

    -- One-time retro-fit (0.14.41).  A mon snagged before this version carries
    -- no snagBounty field at all, so a mark already sitting in the player's
    -- party would still fence for the old price.  nil means "snagged before
    -- the field existed"; every mon snagged from here on gets an explicit
    -- true or false, so this can never fire for a new one.
    --
    -- Deliberately narrow: the contract must be COMPLETE and the species must
    -- be the one that contract advertised.  It can still be fooled by a mon of
    -- the same species snagged from an unrelated trainer on an old save, which
    -- is a few balls in the player's favour once, and is worth less than
    -- leaving a real bounty underpaid.
    local function ensureBountyFlag(mon)
      if not mon or mon.snagged ~= true then return end
      -- 0.15.16 migration: Gold's named intro target was accidentally stamped
      -- as ordinary merchandise. The exact shiny Lv.5 LASS Meowth signature
      -- makes this narrow enough to repair an existing test save without
      -- promoting unrelated Meowth caught later.
      local dvs = mon.dvs
      local introMeowth = stage() == STAGE_DONE and mon.species == "MEOWTH"
        and (tonumber(mon.snagLevel or mon.level) or 0) == INTRO_LEVEL
        and mon.snagFrom == "LASS" and type(dvs) == "table"
        and dvs.attack == 14 and dvs.defense == 10 and dvs.speed == 10
        and dvs.special == 10
      if introMeowth then
        mon.snagBounty = true
        return
      end
      if mon.snagBounty ~= nil then return end
      local c1 = CONTRACTS[contractChoice() or ""]
      local c2 = ECRUTEAK_CONTRACTS[ecruteakChoice() or ""]
      local c3 = OLIVINE_CONTRACTS[olivineChoice() or ""]
      local isMark =
        (c1 and contractStage() == CONTRACT_DONE and mon.species == c1.species)
        or (c2 and ecruteakStage() == CONTRACT_DONE and mon.species == c2.target)
        or (c3 and olivineStage() == CONTRACT_DONE and mon.species == c3.target)
      mon.snagBounty = isMark and true or false
    end

    -- Resolve one real LASS carrier from the live Gold trainer table.  The
    -- trainer's portrait/name/money/AI remain vanilla; trainer.party below
    -- replaces only her team with our shiny MEOWTH.
    local function resolveGirlCarrier()
      local td = mod.game and mod.game.data and mod.game.data.gen2Trainers
      local cls = td and td.classes and td.classes.LASS
      if not (cls and cls.index) then return false end
      for i, row in ipairs(cls.trainers or {}) do
        if row.id == "CARRIE" or row.name == "CARRIE" then
          girlClassIx, girlMemberIx = cls.index, i
          return true
        end
      end
      if cls.trainers and cls.trainers[1] then
        girlClassIx, girlMemberIx = cls.index, 1
        return true
      end
      return false
    end


    function I.say(pages, done)
      local rows = {}
      for _, page in ipairs(pages) do rows[#rows + 1] = { "text", page } end
      mod.world:queueScript(rows, { onDone = function(ok)
        if ok ~= false and done then done() end
      end })
    end

    -- A spent tutorial Ball replaced (0.17.22). No line of his
    -- names it, so the game says it, vanilla style, with the item jingle.
    -- CONFIRM: new wording
    -- (2026-11-10), not yet checked on device. Nothing re-issued: straight to `done`, as before.
    function I.reissued(gave, done)
      if not gave then return done() end
      local player = mod.game and mod.game.save and mod.game.save.player
      local name = player and type(player.name) == "string" and player.name or ""
      if name == "" or #name > 9 then name = "You" end -- 18 columns
      GiftLine.say(mod, "SNAG_BALL", name .. " received\nSNAG BALL!", done)
    end

    function I.lead()
      I.say({ "Need more work?\nTry ROUTE 36.",
        "Near SUDOWOODO.\nAsk for the fence.",
        "He buys stolen\nPOKEMON for BALLs." })
    end

    function I.afterMenu()
      local game = mod.game
      if not (game and game.stack) then return end
      game.stack:push(ListMenu.new(game, "YOUR NEXT MOVE", {
        { action = "KEEP", label = "KEEP MY POKEMON", value = "keep", reply = "I'm keeping my POKEMON. Any more work?" },
        { action = "SELL", label = "SELL POKEMON", value = "sell", reply = "I've got something to sell." },
        { action = "CAREER", label = "MY CAREER", value = "career", reply = "What about my career?" },
        { label = "LEAVE", value = "leave", reply = "That's all." },
      }, { onChoose = function(item, menu)
        menu:close()
        if item.value == "sell" then I.sell()
        elseif item.value == "keep" then I.lead()
        elseif item.value == "career" then
          -- The line every player has seen since Journey 0.6 (the career
          -- bonus is gone, 0.17.7). The row stays until decided.
          I.say({ "No career ledger.\nOrdinary pay." })
        end
      end, onCancel = function() end }))
    end

    function I.accept()
      if stage() ~= STAGE_NEW then return end
      if not girlClassIx and not resolveGirlCarrier() then
        errs("INTRO CARRIER\nLASS missing"); return
      end
      local world = mod.world:overworld()
      if not spawnGirlForAmbush(world) then
        I.say({ "Road's crowded.\nTry me again." }); return
      end
      -- New jobs receive one tool. Refusal/repeated status never gives one;
      -- failed/KO attempts reuse any remaining SNAG BALL before restocking.
      local inv = mod.game and mod.game.save and mod.game.save.inventory
      local gave = false
      if (tonumber(inv and inv.SNAG_BALL) or 0) < 1 then
        if not giveOneSnagBall() then
          removeNamed(world, MAP, GIRL_NAME)
          I.say({ "BALL pocket full.\nMake space first." }); return
        end
        gave = true
      end
      setStage(STAGE_ARMED)
      GiftLine.line(gave, "SNAG_BALL", "The job is yours.\nOne SNAG BALL.", function()
        I.say({ "Collector's east.\nTalk to the lass.",
          "Target: MEOWTH.\nShe has only one.",
          "This first catch\nis guaranteed.",
          "Later marks: lower\nHP, then throw.",
          "Bring proof back.\nYour fee: 5 BALLs." })
      end)
    end

    -- BRANCHING OPENING (0.17.49, REQUESTS 1600 note 44; lines approved by
    -- the developer via the Desk 2026-12-05, exchange/outbox/snag-intro-1600/
    -- DRAFT_LINES.md -- LOCKED). He names the lead Pokemon; an asked row
    -- drops out for this visit (F.asked, reset on map.entered); WHY ME?
    -- opens WHO IS SHE?, THE TOOL? opens WHY TRUST YOU?; after NO DEAL the
    -- next visit opens short (Rui job: g2_fence_refused, the contract field;
    -- lass job: its own g2_intro_refused, so the contract field keeps
    -- meaning the Rui job only).
    F.asked = {}
    function F.leadPages(pitch)
      local out = {}
      local party = mod.game and mod.game.save and mod.game.save.party
      for _, mon in ipairs(party or {}) do
        if type(mon) == "table" and mon.isEgg ~= true then
          out = { "Psst. You there.\nNice " .. monName(mon) .. ".",
            "Strong enough to\nwin a fight?" }
          break
        end
      end
      for _, p in ipairs(pitch) do out[#out + 1] = p end
      return out
    end
    function F.rows()
      local a, rows = F.asked, {}
      if not a.why then
        rows[#rows + 1] = { label = "WHY ME?", value = "why", reply = "Why me?" }
      elseif not a.who then
        rows[#rows + 1] = { label = "WHO IS SHE?", value = "who", reply = "Who is she?" }
      end
      if not a.tool then
        rows[#rows + 1] = { action = "TOOL", label = "THE TOOL?", value = "tool", reply = "What is this tool?" }
      elseif not a.trust then
        rows[#rows + 1] = { label = "WHY TRUST YOU?", value = "trust", reply = "Why trust you?" }
      end
      rows[#rows + 1] = { action = "ACCEPT", label = "TAKE THE JOB", value = "accept", reply = "I'll take the job." }
      rows[#rows + 1] = { label = "NO DEAL", value = "leave", reply = "No deal." }
      return rows
    end
    -- The follow-ups; true when the row was one of them (answered, re-menu).
    function F.followUp(value, lass, again)
      F.asked[value] = true
      if value == "who" then
        I.say({ lass and "Rich collector.\nNever pays." or "She sees things\nothers miss.",
          "Bad for business.\nMine, anyway." }, again)
      elseif value == "trust" then
        I.say({ "You don't. You\ntrust the BALL.",
          "The BALL comes\nfirst. Pay after." }, again)
      else
        return false
      end
      return true
    end
    F.BACK = { "Back again?\nThought it over?", "Same job. MEOWTH\nfor 5 BALLs." }

    function I.offerMenu()
      local game = mod.game
      if not (game and game.stack) then return end
      game.stack:push(ListMenu.new(game, "OUTSTANDING DEBT", F.rows(),
      { onChoose = function(item, menu)
        menu:close()
        if item.value == "why" or item.value == "tool" then F.asked[item.value] = true end
        if F.followUp(item.value, true, I.offerMenu) then return end
        if item.value == "accept" then I.accept()
        elseif item.value == "why" then
          I.say({ "She knows my face.\nNot yours.",
            "You're a trainer.\nShe'll battle you.",
            "Take her MEOWTH.\nKeep it or sell.",
            "Your fee: 5 BALLs.\nSale pays extra." }, I.offerMenu)
        elseif item.value == "tool" then
          I.say({ "Old ROCKET kit.\nThey left debts.",
            "And useful scraps.\nThis is one.",
            "A SNAG BALL takes\na trainer's mon.",
            "Not borrowing.\nNot a rescue." }, I.offerMenu)
        else
          mod.save:set("g2_intro_refused", true)
          I.say({ "No deal? Fine.\nKeep walking." })
        end
      end, onCancel = function() end }))
    end

    -- The fence, when Shadow Pokemon is active (see F above). Same four-entry
    -- menu as 0.17.2. NO DEAL records `refused`; cancelling or walking away
    -- records nothing, so a revisit simply offers again, and only TAKE THE
    -- JOB ever grants the tutorial Ball (no accidental acceptance).
    function F.accept()
      if F.ruiJob() or F.jstage() ~= STAGE_NEW then return end
      local inv = mod.game and mod.game.save and mod.game.save.inventory
      local gave = false
      if (tonumber(inv and inv.SNAG_BALL) or 0) < 1 then
        if not giveOneSnagBall() then
          I.say({ "BALL pocket full.\nMake space first." }); return
        end
        gave = true
      end
      fset("mode", "rui")
      fset("accepted", true)
      F.setJstage(STAGE_ARMED)
      GiftLine.line(gave, "SNAG_BALL", "The job is yours.\nOne SNAG BALL.", function()
        I.say({ "The woman's east\nof here. Find her.",
          "Target: MEOWTH.\nShe has only one.",
          "This first catch\nis guaranteed.",
          "Show it to me.\nYour fee: 5 BALLs." })
      end)
    end

    function F.offerMenu()
      local game = mod.game
      if not (game and game.stack) then return end
      game.stack:push(ListMenu.new(game, "OUTSTANDING DEBT", F.rows(),
      { onChoose = function(item, menu)
        menu:close()
        if item.value == "why" or item.value == "tool" then F.asked[item.value] = true end
        if F.followUp(item.value, false, F.offerMenu) then return end
        if item.value == "accept" then F.accept()
        elseif item.value == "why" then
          I.say({ "She knows my face.\nNot yours.",
            "You're a trainer.\nShe'll battle you.",
            "I want proof. Show\nme her MEOWTH.",
            "Your fee: 5 BALLs.\nSale pays extra." }, F.offerMenu)
        elseif item.value == "tool" then
          I.say({ "Old ROCKET kit.\nThey left debts.",
            "And useful scraps.\nThis is one.",
            "A SNAG BALL takes\na trainer's mon.",
            "Not borrowing.\nNot a rescue." }, F.offerMenu)
        else
          fset("refused", true)
          I.say({ "No deal? Fine.\nKeep walking." })
        end
      end, onCancel = function() end }))
    end

    -- Pay once. The stage moves and the chain opens only when the Balls are
    -- actually in the Bag; a full pocket leaves proofShown set and the pay
    -- pending, so the next talk pays without asking for the Meowth again.
    function F.pay()
      if fget("proofPaid", false) == true then I.afterMenu(); return end
      if not giveRewardSnagBalls() then
        errs("REWARD BALLS\nBAG FULL")
        I.say({ "No room for pay.\nCome back later." })
        return
      end
      fset("proofPaid", true)
      F.setJstage(STAGE_DONE)
      F.setJrewarded()
      -- He lets slip who he sells to. Shadow Pokemon reads proofPaid as the
      -- player knowing the fence's customer (Rui's DEDUCTION row), so this is
      -- said exactly when, and only when, proofPaid is set (0.17.4).
      GiftLine.say(mod, "SNAG_BALL", "Five SNAG BALLs.\nAs promised.", function()
        I.say({ "My buyer pays well\nfor odd POKEMON.",
          "Strange fellow.\nStrange clothes." }, I.afterMenu)
      end)
    end

    function F.talk()
      if not F.ruiJob() then
        if fget("refused", false) == true then I.say(F.BACK, F.offerMenu); return end
        I.say(F.leadPages({ "Got time for work?\nNot honest work.",
          "A woman out east.\nAsks questions.",
          "I want her MEOWTH\ntaken off her.",
          "That's theft.\nYour choice.",
          "Show it to me.\nI pay 5 BALLs." }), F.offerMenu)
        return
      end
      if F.jrewarded() then I.afterMenu(); return end
      if fget("proofShown", false) == true then F.pay(); return end
      local mon, where = F.findRui()
      local kind = mon and (mon.onLoanFrom == "rui" and "loan"
        or (mon.snagged == true and "snagged")) or nil
      if mon and where == "party" and kind then
        -- The fence only LOOKS: the Meowth stays with the player either way.
        fset("proofShown", true)
        fset("proofWith", kind)
        I.say({ "That's her MEOWTH.\nGood work.",
          kind == "snagged" and "Keep it, or sell\nit to me later."
            or "Hang on to it.\nI've seen enough." }, F.pay)
        return
      end
      if mon and where == "box" then
        I.say({ "In your PC? Bring\nthe MEOWTH here." })
        return
      end
      if mon and where == "daycare" then
        -- His existing page, true here as well; no new words.
        I.say({ "Bring her MEOWTH.\nShow it to me." })
        return
      end
      if F.jstage() == STAGE_DONE then
        -- Stolen, then gone without ever being shown (sold, released,
        -- traded). Close the job with no proof pay rather than strand the
        -- rest of Snag behind a Pokemon the player no longer has.
        F.setJrewarded()
        I.say({ "No MEOWTH to show?\nThen no fee.",
          "Still want work?\nTry ROUTE 36." })
        return
      end
      -- Taken, not done: a spent tool is re-issued exactly as the lass job
      -- does (failed or KO'd attempts), never a second one on top.
      local inv = mod.game and mod.game.save and mod.game.save.inventory
      local gave = false
      if (tonumber(inv and inv.SNAG_BALL) or 0) < 1 then
        if not giveOneSnagBall() then
          I.say({ "BALL pocket full.\nMake space first." }); return
        end
        gave = true
      end
      I.reissued(gave, function()
        I.say({ "Found her yet?\nShe's to the east.",
          "Bring her MEOWTH.\nShow it to me." })
      end)
    end

    ------------------------------------------------------------------
    -- LARRY'S LENT POKEMON (0.17.21; contract
    -- `adoption-loan-sale` in exchange/CONTRACTS.md; sheet
    -- exchange/outbox/quest-cleanup/07b-a-home-for-each-walk-them-home.md
    -- section 7b. Lines, prices and both names approved
    -- 2026-11-10 -- locked).
    --
    -- Johto Quest Pack lends one of LARRY's three into the party and marks
    -- it mon.onLoanFrom = "larry". The ROUTE 29 sailor, and only he, offers
    -- CASH for it: when the player steps beside him (once a visit) or talks
    -- to him. This is the ONE way a lent POKEMON is ever bought --
    -- isReservedMon above still refuses every onLoanFrom mon at every fence,
    -- RUI's MEOWTH included. It pays money and no SNAG BALLs, so it opens
    -- nothing and skips no theft.
    --
    -- A sale keeps the invariants runFenceSale protects: the lent POKEMON is
    -- never the last one (no offer at all then); the slot is re-verified
    -- after the menus; the money lands BEFORE the POKEMON leaves, and is
    -- taken back if the release fails; Boxes.releaseFromParty, never a bare
    -- table.remove (held mail). Each sale appends { key, species, mon, day }
    -- to a list in mod.save that is written once per sale and never cleared;
    -- getFenceSales() returns copies. JQP and Shadow Pokemon read it ungated.
    ------------------------------------------------------------------
    -- (fields on F, not locals: this function is at Lua's 200-local limit)
    F.LOAN_LENDER = "larry"
    F.LOAN_SALES_KEY = "g2_fence_loans"
    F.MAX_MONEY = 999999 -- engine/src/script/gen2/Vm.lua givemoney

    -- Plain data only, so the record survives the save file and no reader
    -- can reach the live table.
    function F.copyValue(v, seen)
      local t = type(v)
      if t == "function" or t == "userdata" or t == "thread" then return nil end
      if t ~= "table" then return v end
      seen = seen or {}
      if seen[v] then return seen[v] end
      local out = {}
      seen[v] = out
      for k, x in pairs(v) do
        local key = F.copyValue(k, seen)
        if key ~= nil then out[key] = F.copyValue(x, seen) end
      end
      return out
    end

    -- 0.17.25: a POKEMON that is given away hands its held item back
    -- first, and it may not go if that leaves no HEALTHY POKEMON. 0.17.21
    -- counted a fainted one as "another battler" and let a held item or a
    -- letter vanish with the sale (Boxes.releaseFromParty drops the mon and
    -- its mail slot and returns nothing to the bag). The checks themselves
    -- are the shared ones on I (HELD PROPERTY, near the top) since 0.17.26.
    F.healthyBesides = I.healthyBesides
    F.holdsMail = I.holdsMail

    function F.loanMon()
      local party = mod.game and mod.game.save and mod.game.save.party
      for i, mon in ipairs(party or {}) do
        if type(mon) == "table" and mon.onLoanFrom == F.LOAN_LENDER then
          -- never the player's last healthy POKEMON, never one carrying a
          -- letter: then there is no offer at all
          if not F.healthyBesides(party, mon) or F.holdsMail(mon) then
            return nil
          end
          return mon, i
        end
      end
      return nil
    end

    function F.loanPrice(mon)
      return mon.species == "SLAKOTH" and 1200 or 800
    end

    function F.loanSales()
      local list = mod.save:get(F.LOAN_SALES_KEY, nil)
      return type(list) == "table" and list or {}
    end

    -- true, price | false, why. Nothing is paid, removed or recorded on false.
    function F.loanSell(mon, index)
      local save = mod.game and mod.game.save
      local party = save and save.party
      if not (party and type(save.player) == "table") then return false, "save" end
      if party[index] ~= mon or mon.onLoanFrom ~= F.LOAN_LENDER then
        return false, "changed"
      end
      if not F.healthyBesides(party, mon) then return false, "last" end
      -- The held item goes back to the BAG before anything else. A full
      -- BAG or a letter stops the sale with nothing paid, removed or
      -- recorded.
      local took, held = I.takeHeld(save, mon)
      if not took then return false, held end
      local price = F.loanPrice(mon)
      -- The copy is taken AFTER the item came off: the item is the
      -- player's again, so a reader that hands this POKEMON back (Shadow
      -- Pokemon) cannot duplicate it.
      local record = {
        -- JQP writes no key of its own; the contract derives it.
        key = F.LOAN_LENDER .. ":" .. tostring(mon.species),
        species = mon.species,
        mon = F.copyValue(mon),
        day = math.floor(os.time() / 86400),
      }
      local cash = tonumber(save.player.money) or 0
      save.player.money = math.min(cash + price, F.MAX_MONEY)
      if Boxes.releaseFromParty(save, index) ~= true then
        save.player.money = cash
        I.putHeldBack(save, mon, held)
        errs("LOAN SALE\nslot %d empty", index)
        return false, "release"
      end
      local list = F.loanSales()
      list[#list + 1] = record
      mod.save:set(F.LOAN_SALES_KEY, list)
      return true, price
    end

    mod.exports.snag_quest.getFenceSales = function()
      return F.copyValue(F.loanSales())
    end
    mod.exports.getFenceSales = mod.exports.snag_quest.getFenceSales

    function F.loanQuote(mon)
      local game = mod.game
      I.say({ mon.species == "SLAKOTH" and "1200, the SLAKOTH."
        or "800 for that one." }, function()
        if not (game and game.stack) then return end
        -- NO DEAL first: the cursor starts on the row that changes nothing,
        -- as the fences' own YES/NO does (defaultNo).
        game.stack:push(ListMenu.new(game, monName(mon), {
          { label = "NO DEAL", value = "leave", reply = "No deal." },
          { action = "SELL", label = "SELL IT", value = "sell", reply = "Sell it." },
        }, { onChoose = function(item, menu)
          menu:close()
          if item.value ~= "sell" then
            I.say({ "No deal? Fine.\nKeep walking." }); return
          end
          local now, index = F.loanMon()
          if now ~= mon or not F.loanSell(mon, index) then
            I.say({ "No deal? Fine.\nKeep walking." }); return
          end
          I.say({ "Pleasure.\nYou never saw me.",
            "I never saw it.\nIt never saw us." })
        end, onCancel = function() end }))
      end)
    end

    -- false when there is nothing to offer for; the caller carries on.
    function F.loanOffer()
      local mon = F.loanMon()
      if not mon then return false end
      local game = mod.game
      if not (game and game.stack) then return false end
      F.loanOffered = true
      I.say({ "That's one of the\nADOPTION ones?",
        "Special, those.\nNot from here.",
        "I tried to get in.\nGot thrown out.",
        "They caught me\npricing the lot.",
        "Got a home? Sure.\nHomes are free.",
        "I pay cash. More\nfor the SLAKOTH." }, function()
        game.stack:push(ListMenu.new(game, monName(mon), {
          { action = "HOW MUCH", label = "HOW MUCH?", value = "price", reply = "How much?" },
          { action = "NOT MINE", label = "NOT MINE", value = "leave", reply = "It's not mine to sell." },
        }, { onChoose = function(item, menu)
          menu:close()
          if item.value == "price" then F.loanQuote(mon)
          else I.say({ "No deal? Fine.\nKeep walking." }) end
        end, onCancel = function() end }))
      end)
      return true
    end

    -- Walking past: once a visit, on the step that lands beside him.
    mod.events:on("map.entered", function(ev)
      if ev and ev.mapId == MAP then F.loanOffered = false; F.asked = {} end
    end)
    mod.events:on("world.stepped", function(ev)
      if not ev or ev.mapId ~= MAP or F.loanOffered then return end
      if not (ev.x and ev.y) or not F.loanMon() then return end
      local ok, err = pcall(function()
        local world = mod.world:overworld()
        local sailor = world and objectNamed(world, MAP, SAILOR_NAME)
        if not sailor then return end
        local dx, dy = ev.x - sailor.x, ev.y - sailor.y
        if math.abs(dx) + math.abs(dy) ~= 1 then return end
        local h = mod.world:npc(MAP, SAILOR_NAME)
        if h then
          pcall(h.face, h, dx > 0 and "right" or dx < 0 and "left"
            or dy > 0 and "down" or "up")
        end
        F.loanOffer()
      end)
      if not ok then errs("LOAN OFFER\n%s", tostring(err)) end
    end)

    ------------------------------------------------------------------
    -- THE OFFICER IN ELM'S LAB (0.17.24)").
    --
    -- His speech is one vanilla text ("I heard a POKeMON was stolen
    -- here..."), which the script VM reads from data.gen2Text by key
    -- (src/script/gen2/Vm.lua Vm:showText -> self.text[textKey]; World
    -- loads that table through dataTable("gen2Text"), v0.4.0). The key
    -- differs per game (Crystal "1e:60f0"), so the entry is found by its
    -- own opening words and two pages are added after his first. Nothing
    -- vanilla is removed. Idempotent; no save state. Wording approved
    -- 2026-11-12: locked.
    ------------------------------------------------------------------
    F.OFFICER_ADD = "Thefts are way up\nall over JOHTO.\f"
      .. "It started with\nthose SNAG BALLs.\f"
    function F.officerLine(text)
      if type(text) ~= "table" then return false end
      for key, body in pairs(text) do
        if type(body) == "string" and body:find("^I heard a POK")
            and body:find("was stolen here", 1, true) then
          if body:find("SNAG BALLs", 1, true) then return true end
          local cut = body:find("\f", 1, true)
          if not cut then return false end
          text[key] = body:sub(1, cut) .. F.OFFICER_ADD .. body:sub(cut + 1)
          return true
        end
      end
      return false
    end
    -- game.ready, and again on entering the lab in case the text table was
    -- not loaded yet at game.ready.
    mod.events:on("map.entered", function(ev)
      if not ev or ev.mapId ~= "ELMS_LAB" then return end
      local world = mod.world:overworld()
      local data = mod.game and mod.game.data
      pcall(F.officerLine, (world and world.text) or (data and data.gen2Text))
    end)

    -- 0.17.34: outside PROTON's fight the BAG holds no
    -- KINGPIN BALL; checked on load and on every map entry, so a fight that
    -- ended without its battle.ended (a crash, a reset) cannot leave one.
    mod.events:on("map.entered", function()
      local ok, err = pcall(Z.syncKingpin)
      if not ok then errs("KINGPIN SYNC\n%s", tostring(err)) end
    end)

    mod.events:on("game.ready", function(p)
      local game = p and p.game
      pcall(F.officerLine, game and game.data and game.data.gen2Text)
      pcall(Z.syncKingpin)
      local kantoBalls = mod.find("kanto_balls")
      local api = kantoBalls and kantoBalls.exports
      if api and type(api.requestBallSlots) == "function" then
        -- One slot per Snag ball id (0.17.37: six with the three).
        api.requestBallSlots(6)
      end
      if game and game.data and game.data.items then
        for ballId in pairs(SNAG_BALL_TIERS) do
          local def = game.data.items[ballId]
          if def then def.pocket = "BALL" end
        end
        local tape = game.data.items.OPEN_WATER_TAPE
        if tape then tape.pocket = "KEY_ITEM" end
      end
      local colours = mod.find("pokeball_colors")
      local colourApi = colours and colours.exports
      if colourApi and type(colourApi.colors) == "table" then
        for id, colour in pairs(mod.exports.ballColors) do
          if colourApi.colors[id] == nil then colourApi.colors[id] = colour end
        end
      end
      if not resolveGirlCarrier() then errs("GIRL CARRIER\nLASS missing") end
      for key in pairs(CONTRACTS) do
        if not resolveContractCarrier(key) then
          errs("MARK CARRIER\n%s missing", key)
        end
      end
      for key in pairs(ECRUTEAK_CONTRACTS) do
        if not resolveEcruteakCarrier(key) then
          errs("ECR CARRIER\n%s missing", key)
        end
      end
      for key in pairs(OLIVINE_CONTRACTS) do
        if not resolveOlivineCarrier(key) then
          errs("OLI CARRIER\n%s missing", key)
        end
      end
      if R.stage() ~= R.NONE and not R.contract() then
        errs("REPEAT JOB\ninvalid save")
        R.clear()
      end
      for name in pairs(Z.actors) do
        if not Z.resolveCarrier(name) then
          errs("ZAP CARRIER\n%s missing", name)
        end
      end
      S.installMap(game)
      S.resolveCarriers()
    end)

    -- Cianwood itself remains vanilla.  Entering either relevant map only
    -- reconciles this mod's own actors; the doorway is the lookout's script.
    mod.events:on("map.entered", function(ev)
      if not ev then return end
      local world = mod.world:overworld()
      if not world then return end
      if ev.mapId == S.CITY_MAP then
        S.syncCity(world)
      elseif ev.mapId == S.MAP then
        if S.cells == RING.cells then RING.reapply(world) end
        S.syncInterior(world)
      end
    end)

    mod.events:on("map.entered", function(ev)
      if not ev or not R.eligible() then return end
      local world = mod.world:overworld()
      if world then R.sync(world, ev.mapId) end
    end)

    -- Route 29 placement/recovery. Accepted jobs are persistent: re-create
    -- the stationary collector after travel/load, never reset acceptance.
    mod.events:on("map.entered", function(ev)
      if not ev then return end
      local ok, err = pcall(function()
        local world = mod.world:overworld()
        if not world then return end

        -- Retire only Snag's old actors; Stantler and vanilla objects stay.
        removeNamed(world, "CHERRYGROVE_CITY", GIRL_NAME)
        removeNamed(world, "CHERRYGROVE_CITY", SAILOR_NAME)
        -- After a successful intro, leave both actors standing on Route 29
        -- for the rest of that visit. Clean up off-map; the completed
        -- collector stays gone, while the middleman returns as a fence.
        if ev.mapId ~= MAP then
          if stage() == STAGE_DONE then
            removeNamed(world, MAP, GIRL_NAME)
            if rewardClaimed() then
              removeNamed(world, MAP, SAILOR_NAME)
            end
            if ev.mapId == FENCE_MAP then ensureFence(world) end
            if rewardClaimed() and ev.mapId == GOLDENROD_MAP then
              ensureBroker(world)
            end
            if rewardClaimed() and ev.mapId == GOLDENROD_CITY_MAP
                and (contractStage() == CONTRACT_ACTIVE
                  or Z.witnessVisible()) then
              ensureClueNpc(world)
            elseif rewardClaimed() and ev.mapId == GOLDENROD_CITY_MAP
                and contractStage() == CONTRACT_DONE then
              removeNamed(world, GOLDENROD_CITY_MAP, CLUE_NAME)
            elseif contractStage() == CONTRACT_DONE
                and ev.mapId ~= GOLDENROD_CITY_MAP
                and not Z.witnessVisible() then
              removeNamed(world, GOLDENROD_CITY_MAP, CLUE_NAME)
            end
            if rewardClaimed() and ev.mapId == MARK_MAP then
              if contractStage() == CONTRACT_ACTIVE then
                ensureContractMark(world)
              elseif contractStage() == CONTRACT_DONE then
                removeNamed(world, MARK_MAP, MARK_NAME)
              end
            elseif contractStage() == CONTRACT_DONE and ev.mapId ~= MARK_MAP then
              -- Let a successfully snagged mark remain for aftermath dialogue
              -- until the player actually leaves the Underground.
              removeNamed(world, MARK_MAP, MARK_NAME)
            end

            -- Ecruteak contract #2 unlocks only after the Goldenrod target was
            -- actually snagged. Contact persists; witness/mark are job state.
            if contractStage() == CONTRACT_DONE then
              local ec = ECRUTEAK_CONTRACTS[ecruteakChoice() or ""]
              if ev.mapId == ECRUTEAK_MAP then
                ensureEcruteakContact(world)
                if ecruteakStage() == CONTRACT_ACTIVE
                    or Z.witnessVisible() then
                  ensureEcruteakWitness(world)
                elseif ecruteakStage() == CONTRACT_DONE then
                  removeNamed(world, ECRUTEAK_MAP, ECRUTEAK_WITNESS_NAME)
                end
              end
              if ec and ev.mapId == ec.map then
                if ecruteakStage() == CONTRACT_ACTIVE then
                  ensureEcruteakMark(world)
                elseif ecruteakStage() == CONTRACT_DONE then
                  -- Keep the completed mark until the player leaves this map.
                end
              elseif ec and ecruteakStage() == CONTRACT_DONE then
                removeNamed(world, ec.map, ECRUTEAK_MARK_NAME)
              end
            end

            -- Olivine opens only after both halves of Ecruteak's payout are
            -- collected. The foreman persists and becomes a fence; the mark
            -- exists only while its chosen route is active or for the single
            -- post-snag conversation before the player leaves that map.
            if ecruteakStage() == CONTRACT_DONE
                and ecruteakFeePaid() and ecruteakHeistPaid() then
              local oc = OLIVINE_CONTRACTS[olivineChoice() or ""]
              if ev.mapId == OLIVINE_MAP then
                ensureOlivineContact(world)
                if olivineStage() == CONTRACT_ACTIVE
                    or Z.witnessVisible() then
                  ensureOlivineWitness(world)
                else
                  removeNamed(world, OLIVINE_MAP, OLIVINE_WITNESS_NAME)
                end
              end
              if oc and ev.mapId == oc.map then
                if olivineStage() == CONTRACT_ACTIVE then
                  ensureOlivineMark(world)
                elseif olivineStage() == CONTRACT_DONE then
                  removeNamed(world, oc.map, OLIVINE_MARK_NAME)
                end
              elseif oc and olivineStage() == CONTRACT_DONE then
                removeNamed(world, oc.map, OLIVINE_MARK_NAME)
              end
            end
          end
          return
        end

        ensureSailor(world)
        F.convertLass()
        -- a Rui job has no lass: Rui is Shadow Pokemon's NPC (shadow-opening)
        if stage() == STAGE_ARMED and not F.ruiJob() then spawnGirlForAmbush(world) end
      end)
      if not ok then errs("ENTER\n%s", tostring(err)) end
    end)

    -- Runtime-only actors are recreated whenever the relevant cleared base
    -- floor becomes active. A saved issued receipt wins over a missing stage
    -- write, so a crash between the two cannot duplicate the one KINGPIN BALL.
    mod.events:on("map.entered", function(ev)
      if not ev then return end
      if ev.mapId ~= Z.GRUNT_M_MAP and ev.mapId ~= Z.GRUNT_F_MAP
          and ev.mapId ~= Z.PROTON_MAP then return end
      local ok, err = pcall(function()
        if Z.kingpinIssued() and Z.stage() == Z.NONE then
          Z.setStage(Z.GRUNT_M)
        end
        local world = mod.world:overworld()
        if world then Z.ensureActor(world, ev.mapId) end
      end)
      if not ok then errs("ZAP ENTER\n%s", tostring(err)) end
    end)

    -- Deliberate job acceptance. Reading the pitch or cancelling the menu
    -- never spawns the collector, issues a tool, or starts a battle.
    mod.events:on("world.interacted", function(ev)
      if not pressKind(ev) or ev.mapId ~= MAP then return end
      local world = mod.world:overworld()
      local sailor = objectNamed(world, MAP, SAILOR_NAME)
      local girl = objectNamed(world, MAP, GIRL_NAME)
      local isSailor = pressed(ev, sailor)
      local isGirl = pressed(ev, girl)
      if not isSailor and not isGirl then return end

      local cur = mod.world:current()
      local opposite = { up = "down", down = "up", left = "right", right = "left" }
      local who = isSailor and SAILOR_NAME or GIRL_NAME
      local h = mod.world:npc(MAP, who)
      if h and cur and cur.facing then pcall(h.face, h, opposite[cur.facing]) end

      -- LARRY's lent POKEMON in the party: that is what he talks about
      -- (0.17.21, contract adoption-loan-sale). Nothing lent: unchanged.
      -- Once a visit (0.17.43 finding 2): after the offer was
      -- made, by walk-by or press, the next press is his usual talk, so a
      -- declined offer no longer hides RUI's job or the MEOWTH proof.
      if isSailor and not F.loanOffered and F.loanOffer() then return end

      -- Shadow opening: a Rui job, or a fresh one while Shadow Pokemon is
      -- active, is the fence's conversation. Asked here, at talk time. A lass
      -- job already taken stays on the 0.17.2 path below, untouched -- unless
      -- it is unfinished and Shadow is on: then it converts first (0.17.44).
      if isSailor then F.convertLass() end
      if isSailor and (F.ruiJob() or (F.jstage() == STAGE_NEW and F.shadowActive())) then
        F.talk()
        return
      end

      -- After the successful snag both NPCs remain in town until the player
      -- leaves, so give each of them a short aftermath line instead of
      -- leaving inert scenery behind.
      if stage() == STAGE_DONE then
        if isSailor and not rewardClaimed() then
          -- 0.17.20: the Balls land just before the page that names them, so
          -- that page carries the jingle. A full pocket now answers before
          -- "Five SNAG BALLs." instead of after it; nothing is paid either way.
          mod.world:queueScript({
            { "text", "She says she paid?\nThat's her story." },
          }, {
            onDone = function()
              local ok, err = pcall(function()
                if rewardClaimed() then return end
                if not giveRewardSnagBalls() then
                  errs("REWARD BALLS\nBAG FULL")
                  I.say({ "No room for pay.\nCome back later." })
                  return
                end
                setRewardClaimed(true)
                GiftLine.say(mod, "SNAG_BALL", "You did the job.\nFive SNAG BALLs.", function()
                  I.say({ "MEOWTH is yours.\nSelling is extra." }, I.afterMenu)
                end)
              end)
              if not ok then errs("SAILOR REWARD\n%s", tostring(err)) end
            end,
          })
          return
        end

        if isSailor then
          I.afterMenu()
        else
          -- 0.17.30: "You got your cut" was said as soon as
          -- the MEOWTH was taken, before the sailor had paid (or after a
          -- full BAG refused the fee). FOR TESTING -- "Go ask him" is NOT
          -- approved. The shipped line is approved and stays for the paid
          -- case.
          mod.world:queueScript({
            { "text", "I paid him! You\nnever asked me." },
            { "text", rewardClaimed() and "You got your cut.\nNow leave."
              or "Go ask him for\nyour cut. Go on." },
          })
        end
        return
      end

      -- Talking to the armed collector uses Gold's own trainer script.
      if not isSailor then return end
      if stage() == STAGE_ARMED then
        local inv = mod.game and mod.game.save and mod.game.save.inventory
        local gave = false
        if (tonumber(inv and inv.SNAG_BALL) or 0) < 1 then
          if not giveOneSnagBall() then
            I.say({ "BALL pocket full.\nMake space first." }); return
          end
          gave = true
        end
        spawnGirlForAmbush(world)
        I.reissued(gave, function()
          I.say({ "Your target is\nthe lass's MEOWTH.",
            "East along here.\nTalk when ready.",
            "Throw a SNAG BALL.\nThen come back." })
        end)
        return
      end
      if mod.save:get("g2_intro_refused", false) == true then
        I.say(F.BACK, I.offerMenu); return
      end
      I.say(F.leadPages({ "Got time for work?\nNot honest work.",
        "A collector took\nmy goods. No pay.",
        "I want her MEOWTH\ntaken in return.",
        "That's theft.\nYour choice.",
        "Five SNAG BALLs.\nKeep it or sell." }), I.offerMenu)
    end)

    ------------------------------------------------------------------
    -- ONE sale flow, spoken by different people (0.14.43).
    --
    -- The first dialogue is only an invitation; once it closes, Gold's real
    -- Gen2PartyMenu is opened through World:selectPartyMon.  Selecting a mon
    -- is an offer, not an irreversible sale: valid stolen mons get a quoted
    -- payout and an explicit YES/NO before anything is removed.
    --
    -- This is extracted rather than copied because of what it protects, all
    -- of which is easy to get subtly wrong and expensive when it is:
    --
    --   * the player's last Pokemon is never sellable (#party < 2);
    --   * the slot is RE-VERIFIED after the confirmation box, because the
    --     party can move while a menu is open;
    --   * payment lands BEFORE the Pokemon is removed, so a full BALL pocket
    --     costs the player nothing instead of eating the mon;
    --   * the dead-end valve runs first, so every fence is a way out rather
    --     than only the one the player happens to be standing next to.
    --
    -- A new fence is therefore a VOICE table and a gate.  It is never a
    -- second copy of this function -- two copies drift, and the copy that
    -- drifts is the one that loses somebody's Pokemon.
    ------------------------------------------------------------------
    local function runFenceSale(voice)
      if isDeadEnded() then
        local game = mod.game
        local save, data = game and game.save, game and game.data
        if not (save and save.inventory and data) then return end
        -- gift_jingle: exempt (line + jingle follow below through GiftLine.named)
        if Bag.add(save, "SNAG_BALL", 1, data) ~= true then
          mod.world:queueScript({ { "text", voice.valveFull } })
          return
        end
        GiftLine.named("SNAG_BALL", voice.valveGive, "SNAG")
        return
      end

      mod.world:queueScript({ { "text", voice.invite } }, {
        onDone = function()
          local w = mod.world:overworld()
          local game = mod.game
          local save = game and game.save
          if not (w and save and save.party) then return end
          if battlers(save.party) < 2 then
            mod.world:queueScript({ { "text", voice.lastMon } })
            return
          end
          w:selectPartyMon("choose", function(index, picked)
            if not index or not picked then return end
            -- A rescued Shadow (before or after purification) gets its own
            -- refusal, ahead of
            -- the not-stolen line so an ordinary-Ball rescue hears it too.
            if F.isRescue(picked) then
              local rows = {}
              for _, page in ipairs(voice.rescued or { voice.reserved }) do
                rows[#rows + 1] = { "text", page }
              end
              mod.world:queueScript(rows)
              return
            end
            if picked.snagged ~= true then
              mod.world:queueScript({ { "text", voice.notSnagged } })
              return
            end
            if isReservedMon(picked) then
              mod.world:queueScript({ { "text", voice.reserved } })
              return
            end
            -- 0.17.26: a letter stays with its owner, and
            -- the sale may not leave the party without a healthy POKEMON
            -- (a fainted one used to count as "another").
            if I.holdsMail(picked) then
              mod.world:queueScript({ { "text", voice.mail } })
              return
            end
            if not I.healthyBesides(save.party, picked) then
              mod.world:queueScript({ { "text", voice.lastMon } })
              return
            end
            ensureBountyFlag(picked)
            local detail = snagPayoutBreakdown(picked)
            local n = detail.total
            local name = monName(picked)
            local quoteRows = { { "text", "BASE: " .. detail.base } }
            if detail.levelBonus > 0 then
              quoteRows[#quoteRows + 1] = {
                "text", "LEVEL: +" .. detail.levelBonus }
            end
            if detail.rarityBonus > 0 then
              quoteRows[#quoteRows + 1] = { "text", "RARITY: +1" }
            end
            if detail.vipBonus > 0 then
              quoteRows[#quoteRows + 1] = { "text", "VIP: +1" }
            end
            if detail.bountyFloor then
              quoteRows[#quoteRows + 1] = { "text", "BOUNTY FLOOR: 3" }
            end
            if detail.capped then
              quoteRows[#quoteRows + 1] = { "text", "VALUE CAP: 5" }
            end
            quoteRows[#quoteRows + 1] = { "text", string.format(
              voice.quote, name, n, n == 1 and "" or "s") }
            mod.world:queueScript(quoteRows, {
              onDone = function()
                local ChoiceBox = SnagChoiceBox
                local g = mod.game
                if not (g and g.stack) then return end
                g.stack:push(ChoiceBox.new(g, function(yes)
                  if not yes then
                    mod.world:queueScript({ { "text", voice.declined } })
                    return
                  end
                  local party = g.save and g.save.party
                  if not party or not I.healthyBesides(party, picked)
                      or party[index] ~= picked then
                    mod.world:queueScript({ { "text", voice.changed } })
                    return
                  end
                  -- 0.17.26: its held item goes back to the
                  -- BAG before anything is paid. No room, or a letter: no
                  -- sale, nothing paid, nothing taken.
                  local took, held = I.takeHeld(g.save, picked)
                  if not took then
                    mod.world:queueScript({ { "text",
                      held == "mail" and voice.mail or voice.noRoom } })
                    return
                  end
                  -- Pay first. If the BALL pocket cannot take the reward,
                  -- the Pokemon never leaves the party.
                  -- gift_jingle: exempt (voice.done below goes through GiftLine.named)
                  if Bag.add(g.save, "SNAG_BALL", n, g.data) ~= true then
                    I.putHeldBack(g.save, picked, held)
                    mod.world:queueScript({ { "text", voice.noRoom } })
                    return
                  end
                  -- Boxes.releaseFromParty, never a bare table.remove: it
                  -- also runs Mail.removeSlot, which shifts the slot-keyed
                  -- held-mail table up behind the departing mon
                  -- (src/core/gen2/Boxes.lua -> src/core/gen2/Mail.lua).
                  -- A direct remove left every later letter attached to the
                  -- wrong Pokemon. Same helper the repeat/Zapdos settlements
                  -- already use. It can only return false when party[index]
                  -- is nil, which was checked just above with nothing
                  -- yielding between -- so a false here is a real fault and
                  -- goes to [ERRS], not to a dialogue line that never fires.
                  if Boxes.releaseFromParty(g.save, index) ~= true then
                    -- 0.17.32: no sale, no pay. Take back
                    -- the Balls and put the held item back on the POKEMON,
                    -- as R.finish and F.loanSell do, and say nothing of a
                    -- deal that did not happen.
                    Bag.remove(g.save, "SNAG_BALL", n, g.data)
                    I.putHeldBack(g.save, picked, held)
                    errs("FENCE RELEASE\nslot %d empty", index)
                    return
                  elseif F.isRui(picked) then
                    -- contract shadow-opening: Rui remembers the sale
                    fset("soldRuiMeowth", true)
                  end
                  GiftLine.named("SNAG_BALL", string.format(
                    voice.done, n, n == 1 and "" or "s"), "SNAG")
                end, { defaultNo = true, yesReply = "Deal. It's yours.", noReply = "No, I'll keep it." }))
              end,
            })
          end)
        end,
      })
    end

    -- The Route 36 fence: a professional, and the only one who was ever in
    -- this business for its own sake.
    local ROUTE36_VOICE = {
      invite = "FENCE: I deal in\nspecial POKEMON.\f"
        .. "Show me something\nyou... acquired.",
      lastMon = "FENCE: You nuts?\nKeep one POKEMON.\f"
        .. "No partner, no\nmerchandise.",
      -- Three of these were over the 18-column line width and had been
      -- soft-wrapping in game since 0.14.38 (0.14.44).  `quote` overflowed
      -- only for a long nickname, which is why it survived testing: the
      -- name sat after "FENCE: " on the same line, so a 10-character
      -- nickname made 20.  It gets its own box now, the way the broker and
      -- contact voices do.  Wording is otherwise unchanged.
      notSnagged = "FENCE: That one's\nclean.\fI only buy hot\ngoods.",
      reserved = "FENCE: That one's\nspoken for.",
      rescued = { "FENCE: Something's\noff with that one.", "You can keep it." },
      quote = "%s...\fI can do %d SNAG\nBALL%s. Deal?",
      declined = "FENCE: Your call.\nI'll be around.",
      changed = "FENCE: Something\nchanged. No deal.",
      noRoom = "FENCE: No room for\nmy payment.\fClear some space.",
      -- mail: approved 2026-11-13 (Desk card pick A), all four voices: locked
      mail = "FENCE: It's got\nMAIL on it.\fTake the MAIL off.\nThen we talk.",
      done = "FENCE: Done.\f%d SNAG BALL%s.\nForget we met.",
      valveFull = "FENCE: Your BAG's\nfull. Clear space.",
      valveGive = "FENCE: No BALLs,\nno goods.\f"
        .. "You're no use to\nme like that.\f"
        .. "Here. One SNAG\nBALL. On credit.\f"
        .. "Don't waste it.",
    }

    -- The opening teaches the very same guarded sale used by later fences.
    -- Selection, price confirmation, last-battler and full-bag checks remain
    -- centralized. No intro-only removal path or bonus payout receipt.
    I.sell = function() runFenceSale(ROUTE36_VOICE) end

    -- The broker treats every sale as another staff transaction.
    local BROKER_VOICE = {
      invite = "BROKER: Got stock?\nLet's talk terms.",
      lastMon = "BROKER: One left?\nThat one stays.\f"
        .. "No partner, no\ncontracts.",
      notSnagged = "BROKER: Clean.\nNot on my ledger.",
      reserved = "BROKER: That one's\non the ledger.",
      rescued = { "BROKER: Something\nis off with it.", "You can keep it." },
      quote = "%s.\fBROKER: %d SNAG\nBALL%s. Approve?",
      declined = "BROKER: Held back.\nWe'll revisit.",
      changed = "BROKER: Inventory\nchanged. Again.",
      noRoom = "BROKER: BAG full.\nMake room first.",
      mail = "BROKER: It carries\nMAIL. Remove it.",
      done = "BROKER: Transfer\napproved.\f%d SNAG BALL%s.\nGood work.",
      valveFull = "BROKER: BAG full.\nMake room first.",
      valveGive = "BROKER: No stock,\nno BALLs.\f"
        .. "Advance: one SNAG\nBALL.\f"
        .. "Pay it back in\nresults.",
    }

    -- The contact buys leverage and makes clear that refusal is temporary.
    local CONTACT_VOICE = {
      invite = "CONTACT: Goods?\nShow me. Quietly.",
      lastMon = "CONTACT: Last one?\nNo.\f"
        .. "You need a partner\nto take anything.",
      notSnagged = "CONTACT: Clean.\nWorthless to me.",
      reserved = "CONTACT: Spoken\nfor. Not that one.",
      rescued = { "CONTACT: That one?\nSomething's off.", "You can keep it." },
      quote = "%s.\fCONTACT: %d SNAG\nBALL%s. Decide.",
      declined = "CONTACT: Refused.\nFor now.",
      changed = "CONTACT: Changed.\nStart again.",
      noRoom = "CONTACT: BAG full.\nClear it.",
      mail = "CONTACT: MAIL?\nTake it off first.",
      done = "CONTACT: Accepted.\f%d SNAG BALL%s.\nYou saw nothing.",
      valveFull = "CONTACT: BAG full.\nClear it.",
      valveGive = "CONTACT: Empty?\nPathetic.\f"
        .. "One SNAG BALL.\nA final courtesy.\f"
        .. "Bring me something\nworth my time.",
    }

    -- The foreman speaks like a shipping boss: every sale is cargo moved.
    local FOREMAN_VOICE = {
      invite = "FOREMAN: Cargo?\nI can move it.",
      lastMon = "FOREMAN: Last one?\nKeep your crew.\f"
        .. "No hands, no\ncargo.",
      notSnagged = "FOREMAN: Papers on\nthat one. No.",
      reserved = "FOREMAN: That's\nconsigned cargo.",
      rescued = { "FOREMAN: Something\nis off with it.", "You can keep it." },
      quote = "%s.\fFOREMAN: %d SNAG\nBALL%s. Loading?",
      declined = "FOREMAN: Hold it.\nDock stays open.",
      changed = "FOREMAN: Manifest\nchanged. No deal.",
      noRoom = "FOREMAN: BAG full.\nClear deck space.",
      mail = "FOREMAN: No MAIL\non my cargo.",
      done = "FOREMAN: Shipped.\f%d SNAG BALL%s.\nJob closed.",
      valveFull = "FOREMAN: BAG full.\nClear deck space.",
      valveGive = "FOREMAN: No BALLs?\nNothing to ship.\f"
        .. "One SNAG BALL.\nOff the books.\f"
        .. "Bring me something\nworth shipping.",
    }

    local function repeatDossierRows(c)
      local reward = c.termsKey == "RELEASE" and "PAY: NO BALLS"
        or string.format("PAY: %d SNAG BALLs", c.terms.payout)
      local rows = {
        { "text", "MARK: " .. c.target },
        { "text", "CARRIER: " .. ECRUTEAK_CONTRACTS[c.carrier].label },
        { "text", "PLACE: " .. c.location.label },
        { "text", "TERMS: " .. c.terms.label },
        { "text", reward },
      }
      if c.termsKey == "RELEASE" then
        rows[#rows + 1] = { "text", "REWARD: NONE" }
      end
      return rows
    end

    -- The only exit from a job whose target no longer exists.  Offered
    -- whenever the job mon cannot be found -- which is every ACTIVE job
    -- (nothing has been snagged yet, so a freelancer may walk away from a
    -- job they do not like) and a CAUGHT job whose target was sold or
    -- released.  KEEP JOB is first so the cursor never rests on the
    -- destructive row.
    function R.openAbandonMenu()
      local g = mod.game
      if not (g and g.stack) then return end
      local menu
      menu = ListMenu.new(g, "JOB", {
        { label = "KEEP JOB", value = "KEEP", reply = "I'm still on it." },
        { action = "CALL OFF", label = "CALL IT OFF", value = "DROP", reply = "Call it off." },
      }, {
        kind = "snag.repeat.abandon",
        onChoose = function(item, list)
          list:close()
          if not item or item.value ~= "DROP" then return end
          mod.world:queueScript({
            { "text", "BROKER: Drop it?\nNo pay. No credit." },
          }, {
            onDone = function()
              local ChoiceBox = SnagChoiceBox
              local game = mod.game
              if not (game and game.stack) then return end
              game.stack:push(ChoiceBox.new(game, function(yes)
                if not yes then return end
                if not R.abandon() then return end
                mod.world:queueScript({
                  { "text", "BROKER: Closed.\nBoard's open." },
                })
              end, { defaultNo = true, yesReply = "Drop it.", noReply = "No, I'm still on it." }))
            end,
          })
        end,
      })
      g.stack:push(menu)
    end

    function R.openStatus()
      local c = R.contract()
      if not c then
        mod.world:queueScript({ { "text", "BROKER: No job\non your ledger." } })
        return
      end
      -- 0.17.32: a target in the Day-Care is secured, not
      -- lost; settling it still needs it in the party or PC, and R.finish
      -- answers that with the broker's existing "not in storage" line.
      local mon = R.findJobMon() or R.inDayCare()
      local rows = repeatDossierRows(c)
      rows[#rows + 1] = { "text", R.stage() == R.CAUGHT
        and (mon and "TARGET SECURED.\nReturn to broker."
          or "TARGET LOST.\nCall it off?")
        or "JOB: ACTIVE\nTarget only." }
      mod.world:queueScript(rows, {
        onDone = function()
          if not (R.findJobMon() or R.inDayCare()) then R.openAbandonMenu(); return end
          if R.stage() ~= R.CAUGHT then return end
          local ChoiceBox = SnagChoiceBox
          local g = mod.game
          if not (g and g.stack) then return end
          g.stack:push(ChoiceBox.new(g, function(yes)
            if not yes then return end
            local ok, why = R.finish()
            if ok then
              local result = c.termsKey == "KEEP"
                  and "BROKER: Proof\naccepted."
                or c.termsKey == "DELIVER"
                  and "BROKER: Package\nreceived."
                or "BROKER: Release\nlogged."
              if c.termsKey == "RELEASE" then
                mod.world:queueScript({
                  { "text", result },
                  { "text", "PAY: NO BALLS" },
                  { "text", "REWARD: NONE" },
                })
              else
                -- R.finish has already paid; the PAY page carries the jingle.
                GiftLine.pages({ result }, function()
                  GiftLine.line(c.terms.payout > 0, "SNAG_BALL",
                    string.format("PAY: %d SNAG BALLs", c.terms.payout))
                end)
              end
            elseif why == "last" then
              mod.world:queueScript({ { "text",
                "BROKER: Keep one\nother battler." } })
            elseif why == "bag" then
              mod.world:queueScript({ { "text",
                "BROKER: BAG full.\nMake room first." } })
            elseif why == "mail" then
              -- approved 2026-11-13 (Desk card pick A): locked
              mod.world:queueScript({ { "text",
                "BROKER: It carries\nMAIL. Remove it." } })
            else
              mod.world:queueScript({ { "text",
                "BROKER: Target\nnot in storage." } })
            end
          end, { defaultNo = true, yesReply = "Here it is. Settle up.", noReply = "Not yet." }))
        end,
      })
    end

    function R.openOffers()
      if R.stage() ~= R.NONE then R.openStatus(); return end
      mod.world:queueScript({
        { "text", "BROKER: Three jobs\non today's board." },
        { "text", "Read the terms.\nTarget only." },
      }, {
        onDone = function()
          local g = mod.game
          if not (g and g.stack) then return end
          local items = {}
          for slot = 1, 3 do
            local offer = R.offer(slot)
            -- JOB n is the word in Journey's check strip
            -- (2026-11-06): MISDREAVUS and GIRAFARIG do
            -- not fit 8 letters; the reply beside it names the Pokemon.
            items[#items + 1] = { action = "JOB " .. slot,
              label = offer.target, value = slot,
              reply = "The " .. offer.target .. " job." }
          end
          local menu
          menu = ListMenu.new(g, "JOB DOSSIERS", items, {
            kind = "snag.repeat.offers",
            onChoose = function(item, list)
              list:close()
              local offer = item and R.offer(item.value)
              if not offer then return end
              mod.world:queueScript(repeatDossierRows(offer), {
                onDone = function()
                  local ChoiceBox = SnagChoiceBox
                  local game = mod.game
                  if not (game and game.stack) then return end
                  game.stack:push(ChoiceBox.new(game, function(yes)
                    if not yes then return end
                    if not R.accept(offer) then return end
                    mod.world:queueScript({
                      { "text", "BROKER: Logged.\nTarget only." },
                      { "text", "Go to " .. offer.location.label .. "." },
                    })
                  end, { defaultNo = true, yesReply = "I'll take this job.", noReply = "Not this one." }))
                end,
              })
            end,
          })
          g.stack:push(menu)
        end,
      })
    end

    function R.openBroker()
      local items = {
        { label = "SELL", value = "SELL", reply = "I've got something to sell." },
        { label = R.stage() == R.NONE and "JOBS" or "STATUS",
          value = "JOBS", reply = R.stage() == R.NONE and "Got any jobs?"
            or "How's my job going?" },
        { label = "LEAVE", value = "LEAVE", reply = "That's all." },
      }
      local g = mod.game
      if not (g and g.stack) then return end
      local menu
      menu = ListMenu.new(g, "BROKER", items, {
        kind = "snag.repeat.broker",
        onChoose = function(item, list)
          list:close()
          if not item or item.value == "LEAVE" then return end
          if item.value == "SELL" then runFenceSale(BROKER_VOICE)
          else R.openOffers() end
        end,
      })
      g.stack:push(menu)
    end

    function Z.talkWitness(place)
      if not Z.witnessVisible() then return false end
      local released = Z.stage() == Z.RESOLVED
        and Z.outcome() == "RELEASE"
      local rows
      if place == "goldenrod" then
        rows = released and {
          { "text", "Sky over the docks\nis blue again." },
          { "text", "No night crates.\nStorm has passed." },
        } or {
          { "text", "Night crates moved\nNo marks. No names" },
          { "text", "Sky over the sea\nwent yellow-green." },
        }
      elseif place == "ecruteak" then
        rows = released and {
          { "text", "Old verse ends.\nSea's guard sleeps" },
        } or {
          { "text", "Old tower verse.\nCage the lightning" },
          { "text", "Sea's guard wakes.\nOld water stirs." },
        }
      elseif place == "olivine" then
        rows = released and {
          { "text", "The sea went quiet\nMy tape did too." },
        } or {
          { "text", "Caught a song from\nopen water." },
          { "text", "No station knows\nwhat made it." },
        }
      end
      if not rows then return false end
      mod.world:queueScript(rows, {
        onDone = function()
          if not released then Z.setClueSeen(place) end
        end,
      })
      return true
    end

    function Z.handleForeman()
      if not Z.eligible() or Z.stage() == Z.RESOLVED then
        return false
      end
      local s = Z.stage()
      if s == Z.NONE then
        if not Z.allClues() then
          mod.world:queueScript({
            { "text", "FOREMAN: Three\ntown reports" },
            { "text", "See what locals\nsaw and heard." },
          })
          return true
        end
        mod.world:queueScript({
          { "text", "FOREMAN: Old crew.\nMAHOGANY base." },
          { "text", "They boxed thunder\nBuyer pays tonight" },
        }, {
          -- 0.17.20: the Ball lands just before the page that names it, so
          -- that page carries the jingle (a full pocket answers in its place).
          onDone = function()
            local line = "One KINGPIN BALL.\nIt does not miss."
            -- 0.17.35: his own line, added here
            -- (2026-11-27): locked.
            local save = "Save that BALL.\nIt is for ZAPDOS."
            if Z.kingpinIssued() then
              if Z.stage() == Z.NONE then
                Z.setStage(Z.GRUNT_M)
              end
              GiftLine.pages({ line, save })
              return
            end
            -- 0.17.34:
            --  the BALL is
            -- promised here and handed over when PROTON's fight starts
            -- (Z.syncKingpin). Nothing goes in the BAG now, so a full BAG
            -- can no longer stop the job; the line keeps its jingle.
            Z.setKingpinIssued(true)
            Z.setStage(Z.GRUNT_M)
            GiftLine.say(mod, "KINGPIN_BALL", line, function()
              GiftLine.pages({ save })
            end)
          end,
        })
        return true
      elseif s == Z.GRUNT_M then
        mod.world:queueScript({
          { "text", "FOREMAN: First\nfloor. Old lab." },
          { "text", "MAHOGANY base.\nMove quiet." },
        })
      elseif s == Z.GRUNT_F then
        mod.world:queueScript({
          { "text", "FOREMAN: Second\nfloor. East hall." },
        })
      elseif s == Z.PROTON then
        mod.world:queueScript({
          { "text", "FOREMAN: PROTON.\nBottom floor." },
          { "text", "Save that BALL.\nIt is for ZAPDOS." },
        })
      elseif s == Z.CAUGHT then
        -- 0.17.30 (dialogue audit): "Bird's yours" was said
        -- on the stage alone, so it was false once the player had released
        -- the job's ZAPDOS (PROTON already handles that through Z.openLost).
        -- FOR TESTING -- the two "No bird?" pages are
        -- NOT approved yet. The shipped pages below are approved and stay.
        if not (Z.findJobMon() or Z.inDayCare()) then
          mod.world:queueScript({
            { "text", "FOREMAN: No bird?\nThen no deal." },
            { "text", "Tell PROTON. He\ncloses the file." },
          })
          return true
        end
        mod.world:queueScript({
          { "text", "FOREMAN: Bird's\nyours. Settle it." },
          { "text", "Finish where you\ntook it." },
        })
      end
      return true
    end

    function Z.setResolved(outcome)
      Z.setOutcome(outcome)
      Z.setStage(Z.RESOLVED)
      local world = mod.world:overworld()
      if world then Z.ensureActor(world, Z.PROTON_MAP) end
    end

    -- The ZAPDOS job settles with the EXACT bird that was snagged for it.
    -- Release that bird from the PC and all three Z.finish* paths bail on
    -- Z.findJobMon(), leaving the stage at CAUGHT forever: PROTON repeated
    -- "the bird is gone", the FOREMAN kept saying settle it, and
    -- evidence.zapdos -- gated on RESOLVED -- could never fire.  Identical
    -- shape to the repeat broker's dead ledger and the same fix (R.abandon).
    -- Closing the file resolves the STAGE and nothing else: no payout, no
    -- OUTCOME, so the Trainer Journey signal stays dark, the witnesses stay
    -- hidden (Z.witnessVisible) and no fence reservation lingers
    -- (isReservedMon reads RESOLVED).
    function Z.abandon()
      if Z.stage() ~= Z.CAUGHT then return false end
      -- 0.17.32: a bird in the Day-Care is not lost.
      if Z.findJobMon() or Z.inDayCare() then return false end
      Z.setOutcome(nil)
      Z.setStage(Z.RESOLVED)
      -- The same actor cleanup a real finish runs (Z.setResolved): with the
      -- stage past CAUGHT, Z.expectedActor returns nil for B3F and
      -- Z.ensureActor removes PROTON.  cleanupPending is the net for a nil
      -- overworld here -- with no expected actor on that map, world.stepped
      -- would otherwise never look at it again.
      local world = mod.world:overworld()
      if world then Z.ensureActor(world, Z.PROTON_MAP) end
      Z.cleanupPending = true
      return true
    end

    -- The only exit from a job whose bird no longer exists.  LEAVE IT is
    -- first so the cursor never rests on the irreversible row, and the
    -- confirm defaults to NO.  PROTON stays the silent defeated actor he was
    -- written as -- this scene narrates, like every other line in the
    -- outcome flow.
    function Z.openLost()
      mod.world:queueScript({
        { "text", "The crate is empty\nThe bird is gone." },
      }, {
        onDone = function()
          local g = mod.game
          if not (g and g.stack) then return end
          local menu
          menu = ListMenu.new(g, "THE JOB", {
            { label = "LEAVE IT", value = "LEAVE", reply = "Leave it for now." },
            { action = "CLOSE", label = "CLOSE THE FILE", value = "CLOSE", reply = "Close the file." },
          }, {
            kind = "snag.zapdos_lost",
            onChoose = function(item, list)
              list:close()
              if not item or item.value ~= "CLOSE" then return end
              mod.world:queueScript({
                { "text", "Close the file?\nNo pay. No word." },
              }, {
                onDone = function()
                  local ChoiceBox = SnagChoiceBox
                  local game = mod.game
                  if not (game and game.stack) then return end
                  game.stack:push(ChoiceBox.new(game, function(yes)
                    if not yes then return end
                    if not Z.abandon() then return end
                    mod.world:queueScript({
                      { "text", "The file closes.\nNothing is owed." },
                    })
                  end, { defaultNo = true, yesReply = "Close it.", noReply = "Leave it open." }))
                end,
              })
            end,
          })
          g.stack:push(menu)
        end,
      })
      return true
    end

    function Z.finishKeep()
      local mon = Z.findJobMon()
      if not mon then
        mod.world:queueScript({ { "text", "The bird is gone.\nNo choice remains." } })
        return false
      end
      Z.setResolved("KEEP")
      mod.world:queueScript({
        { "text", "Keep the bird.\nNo payment follows" },
        { "text", "The weather eases\nover the sea." },
      })
      return true
    end

    -- 0.17.26. Both lines approved 2026-11-13 (Desk card
    -- pick A): locked. The bird's held item goes back to the BAG just
    -- before it leaves; the two payments above it keep their own paid
    -- flags, so a full BAG here is retried without paying twice.
    Z.MAIL_LINE = "It carries MAIL.\nTake it off first."
    function Z.takeHeld(save, mon)
      local took, what = I.takeHeld(save, mon)
      if took then return true, what end
      mod.world:queueScript({ { "text", what == "mail" and Z.MAIL_LINE
        or "No room in BAG.\nClear some space." } })
      return false
    end

    function Z.finishSell()
      local mon = Z.findJobMon()
      if not mon then
        mod.world:queueScript({ { "text", "The bird is gone.\nNo deal to make." } })
        return false
      end
      local removable, reason = Z.canRemoveJobMon()
      if not removable then
        if reason == "last" then
          mod.world:queueScript({ { "text", "Keep one partner.\nThen decide." } })
        elseif reason == "mail" then
          mod.world:queueScript({ { "text", Z.MAIL_LINE } })
        end
        return false
      end
      local game = mod.game
      local save, data = game and game.save, game and game.data
      if not (save and data) then return false end
      -- 0.17.28: the held item comes off FIRST. 0.17.26 took
      -- it after the two payments, so a full item pocket left the player
      -- paid and still holding the bird. A payment that fails below puts
      -- the item back on the bird.
      local took, heldItem = Z.takeHeld(save, mon)
      if not took then return false end
      -- 0.17.32 (review finding, confirmed): both halves
      -- are paid or neither. 0.17.28 set the SNAG half's flag before trying
      -- the HEIST half, so a full HEIST pocket left the player holding the
      -- bird AND twenty SNAG BALLs. Now each half is added, the flags are
      -- written only once the bird has actually left, and any failure takes
      -- back what this call added. An old save with one flag already set
      -- keeps that half as paid, exactly as before.
      local snagDue = mod.save:get("g2_zapdos_sell_snag_paid", false) ~= true
      local heistDue = mod.save:get("g2_zapdos_sell_heist_paid", false) ~= true
      local addedSnag, addedHeist = false, false
      local greatDue = Z.greatDue()
      local addedGreat = false
      local function undo()
        if addedSnag then Bag.remove(save, "SNAG_BALL", 20, data) end
        if addedHeist then Bag.remove(save, "HEIST_BALL", 10, data) end
        if addedGreat then Bag.remove(save, "TEAM_R_GREAT_BALL", 1, data) end
        I.putHeldBack(save, mon, heldItem)
      end
      if snagDue then
        -- gift_jingle: exempt (the settlement line below goes through GiftLine.line)
        if Bag.add(save, "SNAG_BALL", 20, data) ~= true then
          undo()
          mod.world:queueScript({ { "text", "No BALL room.\nClear your BAG." } })
          return false
        end
        addedSnag = true
      end
      if heistDue then
        -- gift_jingle: exempt (the settlement line below goes through GiftLine.line)
        if Bag.add(save, "HEIST_BALL", 10, data) ~= true then
          undo()
          mod.world:queueScript({ { "text", "No HEIST room.\nClear your BAG." } })
          return false
        end
        addedHeist = true
      end
      if greatDue then
        if not Z.addGreat(save, data) then
          undo()
          mod.world:queueScript({ { "text", "No BALL room.\nClear your BAG." } })
          return false
        end
        addedGreat = true
      end
      if not Z.removeJobMon() then
        undo()
        errs("ZAPDOS SELL\nmon missing")
        return false
      end
      if addedSnag then mod.save:set("g2_zapdos_sell_snag_paid", true) end
      if addedHeist then mod.save:set("g2_zapdos_sell_heist_paid", true) end
      if addedGreat then mod.save:set(Z.GREAT_FLAG, true) end
      local paidNow = addedSnag or addedHeist
      Z.setResolved("SELL")
      -- One jingle for the whole settlement, on the page that names it.
      GiftLine.pages({ "One call. No names\nThe bird is gone." }, function()
        GiftLine.line(paidNow, "SNAG_BALL", "Twenty SNAG BALLs.\nTen HEIST BALLs.",
          function() Z.sayGreat(addedGreat) end)
      end)
      return true
    end

    -- 0.17.37: finishing PROTON's job pays one TEAM R GREAT
    -- BALL, once per save, on SELL or RELEASE (KEEP's approved line is "No
    -- payment follows"; Desk 2026-11-30, "SELL and RELEASE only"). Added inside each
    -- finish's all-or-nothing sequence; the flag is written only once the
    -- bird has left. The line is approved (Desk "Keep all three"): locked.
    Z.GREAT_FLAG = "g2_zapdos_trgreat_paid"
    function Z.greatDue()
      return mod.save:get(Z.GREAT_FLAG, false) ~= true
    end
    function Z.addGreat(save, data)
      -- gift_jingle: exempt (the line follows through Z.sayGreat)
      return Bag.add(save, "TEAM_R_GREAT_BALL", 1, data) == true
    end
    function Z.sayGreat(gave)
      if not gave then return end
      GiftLine.say(mod, "TEAM_R_GREAT_BALL", "You earned this.\nTEAM R GREAT BALL.")
    end

    function Z.finishRelease()
      local mon = Z.findJobMon()
      if not mon then
        mod.world:queueScript({ { "text", "The bird is gone.\nNo bird to release" } })
        return false
      end
      local removable, reason = Z.canRemoveJobMon()
      if not removable then
        if reason == "last" then
          mod.world:queueScript({ { "text", "Keep one partner.\nThen decide." } })
        elseif reason == "mail" then
          mod.world:queueScript({ { "text", Z.MAIL_LINE } })
        end
        return false
      end
      local game = mod.game
      local save, data = game and game.save, game and game.data
      if not (save and data) then return false end
      -- 0.17.28: held item first, as in Z.finishSell.
      local took, heldItem = Z.takeHeld(save, mon)
      if not took then return false end
      local gaveTape = false
      local tapeDue = mod.save:get("g2_zapdos_tape_paid", false) ~= true
      if tapeDue then
        local held = save.inventory
          and (tonumber(save.inventory.OPEN_WATER_TAPE) or 0) > 0
        -- gift_jingle: exempt (the tape line below goes through GiftLine.line)
        if not held and Bag.add(save, "OPEN_WATER_TAPE", 1, data) ~= true then
          I.putHeldBack(save, mon, heldItem)
          mod.world:queueScript({ { "text", "No KEY ITEM room.\nClear your BAG." } })
          return false
        end
        gaveTape = not held
      end
      -- 0.17.37: the TEAM R GREAT BALL, all or nothing
      -- with the tape.
      local gaveGreat = false
      if Z.greatDue() then
        if not Z.addGreat(save, data) then
          if gaveTape then Bag.remove(save, "OPEN_WATER_TAPE", 1, data) end
          I.putHeldBack(save, mon, heldItem)
          mod.world:queueScript({ { "text", "No BALL room.\nClear your BAG." } })
          return false
        end
        gaveGreat = true
      end
      if not Z.removeJobMon() then
        -- 0.17.32: no release, no tape.
        if gaveTape then Bag.remove(save, "OPEN_WATER_TAPE", 1, data) end
        if gaveGreat then Bag.remove(save, "TEAM_R_GREAT_BALL", 1, data) end
        I.putHeldBack(save, mon, heldItem)
        errs("ZAP RELEASE\nmon missing")
        return false
      end
      if tapeDue then mod.save:set("g2_zapdos_tape_paid", true) end
      if gaveGreat then mod.save:set(Z.GREAT_FLAG, true) end
      Z.setResolved("RELEASE")
      GiftLine.pages({ "The crate opens.\nZAPDOS takes wing.",
        "The storm breaks.\nThe sea goes still" }, function()
        GiftLine.line(gaveTape, "OPEN_WATER_TAPE", "SEA SONG TAPE.\nNo station airs it",
          function() Z.sayGreat(gaveGreat) end)
      end)
      return true
    end

    -- 0.17.32 (review finding, confirmed): the outcome is
    -- remembered only once something of it has been paid. It used to be
    -- written BEFORE Z.finishSell / Z.finishRelease checked the bird could
    -- go, so a refusal (last healthy POKEMON, MAIL, full BAG) locked every
    -- later talk into that same outcome and KEEP could never be picked.
    function Z.settle(choice)
      Z.setOutcome(choice)
      local ok
      if choice == "SELL" then ok = Z.finishSell() else ok = Z.finishRelease() end
      if not ok then
        local paid = mod.save:get("g2_zapdos_sell_snag_paid", false) == true
          or mod.save:get("g2_zapdos_sell_heist_paid", false) == true
          or mod.save:get("g2_zapdos_tape_paid", false) == true
        if not paid then Z.setOutcome(nil) end
      end
      return ok
    end

    function Z.openOutcome()
      -- The lost-bird check comes BEFORE the pending dispatch: a SELL or
      -- RELEASE that stalled on a full BAG leaves the outcome set, so that
      -- dispatch would re-enter Z.finishSell/finishRelease and only repeat
      -- their own dead line.  Both roads out of a lost bird end here.
      -- 0.17.32: a bird in the Day-Care is not lost, and
      -- cannot be settled until it is back. 0.17.33: one narrated page,
      -- approved 2026-11-27: locked.
      if not Z.findJobMon() then
        if Z.inDayCare() then
          mod.world:queueScript({
            { "text", "The crate waits.\nBring the bird." },
          })
          return true
        end
        return Z.openLost()
      end
      local pending = Z.outcome()
      if pending == "SELL" then return Z.settle("SELL") end
      if pending == "RELEASE" then return Z.settle("RELEASE") end
      mod.world:queueScript({
        { "text", "The bird is yours.\nWhat happens now?" },
      }, {
        onDone = function()
          local g = mod.game
          if not (g and g.stack) then return end
          local menu
          menu = ListMenu.new(g, "THE BIRD'S FATE", {
            { label = "KEEP", value = "KEEP", reply = "I'm keeping the bird." },
            { label = "SELL", value = "SELL", reply = "Sell it." },
            { label = "RELEASE", value = "RELEASE", reply = "Let it go." },
          }, {
            kind = "snag.zapdos_outcome",
            onChoose = function(item, list)
              list:close()
              local choice = item and item.value
              if choice == "KEEP" then
                Z.finishKeep()
              elseif choice == "SELL" then
                Z.settle("SELL")
              elseif choice == "RELEASE" then
                Z.settle("RELEASE")
              end
            end,
          })
          g.stack:push(menu)
        end,
      })
      return true
    end

    -- Goldenrod contract #1.  The broker introduces the first real choice:
    -- PSYCHIC/NORMAL/BUG.  The choice is durable for this contract and spawns
    -- one real trainer mark elsewhere in the city.  There is no free ball and
    -- no guaranteed catch here: this is the first normal Snag job.
    mod.events:on("world.interacted", function(ev)
      if not pressKind(ev) then return end
      if ev.mapId ~= GOLDENROD_MAP
          and ev.mapId ~= GOLDENROD_CITY_MAP
          and ev.mapId ~= MARK_MAP then return end
      if stage() ~= STAGE_DONE or not rewardClaimed() then return end
      local world = mod.world:overworld()
      local broker = objectNamed(world, GOLDENROD_MAP, BROKER_NAME)
      local clue = objectNamed(world, GOLDENROD_CITY_MAP, CLUE_NAME)
      local mark = objectNamed(world, MARK_MAP, MARK_NAME)
      local isBroker = ev.mapId == GOLDENROD_MAP
          and pressed(ev, broker)
      local isClue = ev.mapId == GOLDENROD_CITY_MAP
          and pressed(ev, clue)
      local isMark = ev.mapId == MARK_MAP
          and pressed(ev, mark)
      if not isBroker and not isClue and not isMark then return end

      local cur = mod.world:current()
      local opposite = { up = "down", down = "up", left = "right", right = "left" }
      local who = isBroker and BROKER_NAME or (isClue and CLUE_NAME or MARK_NAME)
      local whoMap = isBroker and GOLDENROD_MAP
          or (isClue and GOLDENROD_CITY_MAP or MARK_MAP)
      local h = mod.world:npc(whoMap, who)
      if h and cur and cur.facing then pcall(h.face, h, opposite[cur.facing]) end

      if isClue then
        if Z.talkWitness("goldenrod") then return end
        local c = CONTRACTS[contractChoice() or ""]
        if contractStage() == CONTRACT_ACTIVE and c and c.gossip then
          mod.world:queueScript({
            { "text", c.gossip[1] },
            { "text", c.gossip[2] },
          })
        else
          mod.world:queueScript({
            { "text", "Busy city today.\nOdd sights too." },
          })
        end
        return
      end

      if isMark then
        if contractStage() == CONTRACT_DONE then
          local c = CONTRACTS[contractChoice() or ""]
          if c then
            mod.world:queueScript({
              { "text", c.after1 },
              { "text", c.after2 },
            })
          end
        end
        -- Active marks are trainers; Gold owns their interaction before this
        -- kind="none" path, so reaching here means they are currently defanged.
        return
      end

      if contractStage() == CONTRACT_DONE then
        if not contractRewarded() then
          mod.world:queueScript({
            { "text", "BROKER: Good work.\nYour call now." },
            { "text", "Keep it, or bring\nit back to me." },
          }, {
            -- 0.17.20: paid just before the page that names the fee, so that
            -- page carries the jingle (a full pocket answers in its place).
            onDone = function()
              if contractRewarded() then return end
              if not giveSnagBalls(CONTRACT_REWARD_BALLS) then
                mod.world:queueScript({ { "text",
                  "BROKER: Clear your\nBAG. I'll hold it." } })
                return
              end
              setContractRewarded(true)
              GiftLine.say(mod, "SNAG_BALL", "Five SNAG BALLs.\nYou earned them.")
            end,
          })
        else
          if R.eligible() then R.openBroker()
          else runFenceSale(BROKER_VOICE) end
        end
        return
      end

      local chosen = contractChoice()
      if contractStage() == CONTRACT_ACTIVE and chosen then
        local c = CONTRACTS[chosen]
        mod.world:queueScript({
          { "text", "BROKER: Your mark\nis still out." },
          { "text", contractTargetLine(c) },
          { "text", c.clue1 },
          { "text", c.clue2 },
        })
        return
      end

      mod.world:queueScript({
        { "text", "BROKER: I hear\nabout TRAINERS." },
        { "text", "What kind of mark\ndo you want?" },
      }, {
        onDone = function()
          local g = mod.game
          if not (g and g.stack) then return end
          local items = menuItems(CONTRACT_ORDER, CONTRACTS, "The %s lead.")
          local menu
          menu = ListMenu.new(g, "CHOOSE A LEAD", items, {
            kind = "snag.contract",
            onChoose = function(item, list)
              list:close()
              local key = item and item.value
              local c = key and CONTRACTS[key]
              if not c then return end
              setContractChoice(key)
              setContractStage(CONTRACT_ACTIVE)
              local w = mod.world:overworld()
              if w then ensureContractMark(w) end
              mod.world:queueScript({
                { "text", "BROKER: Good.\nI know someone." },
                { "text", contractTargetLine(c) },
                { "text", c.clue1 },
                { "text", c.clue2 },
              })
            end,
          })
          g.stack:push(menu)
        end,
      })
    end)

    -- Ecruteak contract #2: choose the TRAINER archetype, follow neutral
    -- town gossip, then decide what to steal from a multi-Pokemon party.
    mod.events:on("world.interacted", function(ev)
      if not pressKind(ev) then return end
      if contractStage() ~= CONTRACT_DONE then return end

      local ec = ECRUTEAK_CONTRACTS[ecruteakChoice() or ""]
      local allowed = ev.mapId == ECRUTEAK_MAP or (ec and ev.mapId == ec.map)
      if not allowed then return end

      local world = mod.world:overworld()
      local contact = objectNamed(world, ECRUTEAK_MAP, ECRUTEAK_CONTACT_NAME)
      local witness = objectNamed(world, ECRUTEAK_MAP, ECRUTEAK_WITNESS_NAME)
      local mark = ec and objectNamed(world, ec.map, ECRUTEAK_MARK_NAME)

      local isContact = ev.mapId == ECRUTEAK_MAP
          and pressed(ev, contact)
      local isWitness = ev.mapId == ECRUTEAK_MAP
          and pressed(ev, witness)
      local isMark = ec and ev.mapId == ec.map
          and pressed(ev, mark)
      if not isContact and not isWitness and not isMark then return end

      local cur = mod.world:current()
      local opposite = { up = "down", down = "up", left = "right", right = "left" }
      local who = isContact and ECRUTEAK_CONTACT_NAME
          or (isWitness and ECRUTEAK_WITNESS_NAME or ECRUTEAK_MARK_NAME)
      local whoMap = isContact and ECRUTEAK_MAP
          or (isWitness and ECRUTEAK_MAP or (ec and ec.map))
      local h = whoMap and mod.world:npc(whoMap, who)
      if h and cur and cur.facing then pcall(h.face, h, opposite[cur.facing]) end

      if isWitness then
        if Z.talkWitness("ecruteak") then return end
        if ecruteakStage() == CONTRACT_ACTIVE and ec and ec.gossip then
          mod.world:queueScript({
            { "text", ec.gossip[1] },
            { "text", ec.gossip[2] },
          })
        else
          mod.world:queueScript({
            { "text", "Odd tales today.\nNothing new here." },
          })
        end
        return
      end

      if isMark then
        if ecruteakStage() == CONTRACT_DONE and ec then
          mod.world:queueScript({
            { "text", ec.after1 },
            { "text", ec.after2 },
          })
        end
        return
      end

      if ecruteakStage() == CONTRACT_DONE then
        if not (ecruteakFeePaid() and ecruteakHeistPaid()) then
          -- Each half claimed independently, so a bag that fills partway
          -- through leaves exactly the unpaid half owed. 0.17.20: each half
          -- is paid just before the page that names it, so that page carries
          -- the jingle (a full pocket answers in its place).
          local function heistHalf()
            if ecruteakHeistPaid() then return end
            if not giveHeistBalls(1) then
              mod.world:queueScript({ { "text",
                "CONTACT: No room\nfor a HEIST BALL." } })
              return
            end
            setEcruteakHeistPaid(true)
            GiftLine.say(mod, "HEIST_BALL", "One more thing.\nHEIST BALL.", function()
              GiftLine.pages({ "Better odds.\nSave it for later." })
            end)
          end
          GiftLine.pages({ "CONTACT: Nice.\nYou are moving up." }, function()
            if ecruteakFeePaid() then return heistHalf() end
            if not giveSnagBalls(CONTRACT_REWARD_BALLS) then
              mod.world:queueScript({ { "text",
                "CONTACT: No room.\nClear your BAG." } })
              return
            end
            setEcruteakFeePaid(true)
            GiftLine.say(mod, "SNAG_BALL", "Five SNAG BALLs\nfor the job.", heistHalf)
          end)
        else
          runFenceSale(CONTACT_VOICE)
        end
        return
      end

      if ecruteakStage() == CONTRACT_ACTIVE and ec then
        mod.world:queueScript({
          { "text", "CONTACT: Your mark\nis still around." },
          { "text", contractTargetLine(ec) },
          { "text", ec.pitch1 },
          { "text", ec.pitch2 },
          { "text", "Ask around town." },
        })
        return
      end

      mod.world:queueScript({
        { "text", "CONTACT: I heard\nof three marks." },
        { "text", "PERFORMER.\nShould be easy." },
        { "text", "MYSTIC.\nBattles well." },
        { "text", "COLLECTOR.\nGuards his finds." },
        { "text", "What kind of mark\ndo you want?" },
      }, {
        onDone = function()
          local g = mod.game
          if not (g and g.stack) then return end
          local items = menuItems(ECRUTEAK_ORDER, ECRUTEAK_CONTRACTS, "The %s.")
          local menu
          menu = ListMenu.new(g, "CHOOSE A MARK", items, {
            kind = "snag.contract2",
            onChoose = function(item, list)
              list:close()
              local key = item and item.value
              local c = key and ECRUTEAK_CONTRACTS[key]
              if not c then return end
              setEcruteakChoice(key)
              setEcruteakStage(CONTRACT_ACTIVE)
              local w = mod.world:overworld()
              if w then
                ensureEcruteakWitness(w)
                ensureEcruteakMark(w)
              end
              mod.world:queueScript({
                { "text", "CONTACT: Good.\n" .. contractTargetLine(c) },
                { "text", "Ask around town." },
              })
            end,
          })
          g.stack:push(menu)
        end,
      })
    end)

    -- Olivine contract #3: choose WHERE to intercept the shipment. The
    -- foreman pays the completed job first, then becomes a permanent fence.
    mod.events:on("world.interacted", function(ev)
      if not pressKind(ev) then return end
      if ecruteakStage() ~= CONTRACT_DONE
          or not ecruteakFeePaid() or not ecruteakHeistPaid() then return end

      local oc = OLIVINE_CONTRACTS[olivineChoice() or ""]
      local allowed = ev.mapId == OLIVINE_MAP or (oc and ev.mapId == oc.map)
      if not allowed then return end

      local world = mod.world:overworld()
      local contact = objectNamed(world, OLIVINE_MAP, OLIVINE_CONTACT_NAME)
      local witness = objectNamed(world, OLIVINE_MAP, OLIVINE_WITNESS_NAME)
      local mark = oc and objectNamed(world, oc.map, OLIVINE_MARK_NAME)
      local isContact = ev.mapId == OLIVINE_MAP
          and pressed(ev, contact)
      local isWitness = ev.mapId == OLIVINE_MAP
          and pressed(ev, witness)
      local isMark = oc and ev.mapId == oc.map
          and pressed(ev, mark)
      if not isContact and not isWitness and not isMark then return end

      local cur = mod.world:current()
      local opposite = { up = "down", down = "up", left = "right", right = "left" }
      local who = isContact and OLIVINE_CONTACT_NAME
          or (isWitness and OLIVINE_WITNESS_NAME or OLIVINE_MARK_NAME)
      local whoMap = (isContact or isWitness) and OLIVINE_MAP
          or (oc and oc.map)
      local h = whoMap and mod.world:npc(whoMap, who)
      if h and cur and cur.facing then pcall(h.face, h, opposite[cur.facing]) end

      if isWitness then
        if Z.talkWitness("olivine") then return end
        if olivineStage() == CONTRACT_ACTIVE and oc and oc.gossip then
          mod.world:queueScript({
            { "text", "Recording for the\nGOLDENROD RADIO." },
            { "text", oc.gossip[1] },
            { "text", oc.gossip[2] },
          })
        else
          mod.world:queueScript({
            { "text", "Just harbour noise\ntoday. No good." },
          })
        end
        return
      end

      if isMark then
        if olivineStage() == CONTRACT_DONE and oc then
          mod.world:queueScript({
            { "text", oc.after1 },
            { "text", oc.after2 },
          })
        end
        return
      end

      if isContact and Z.handleForeman() then return end

      if olivineStage() == CONTRACT_DONE then
        if not (olivineRewarded() and olivineHeistPaid()) then
          -- Pay each half independently. An upgraded save whose five-ball
          -- fee was already claimed receives only the three new HEIST
          -- BALLs, and a full pocket cannot duplicate either half.
          -- 0.17.20: each half is paid just before the page that names it,
          -- so that page carries the jingle (a full pocket answers in its
          -- place).
          local function tail()
            GiftLine.pages({ "Bring future cargo\nback to me." })
          end
          local function heistHalf()
            if olivineHeistPaid() then return tail() end
            if not giveHeistBalls(3) then
              mod.world:queueScript({ { "text",
                "FOREMAN: No room\nfor HEIST BALLs." } })
              return
            end
            setOlivineHeistPaid(true)
            GiftLine.say(mod, "HEIST_BALL", "Three HEIST BALLs.\nHazard pay.", tail)
          end
          GiftLine.pages({ "FOREMAN: Clean.\nRoute's clear." }, function()
            if olivineRewarded() then return heistHalf() end
            if not giveSnagBalls(CONTRACT_REWARD_BALLS) then
              mod.world:queueScript({ { "text",
                "FOREMAN: BAG full.\nClear deck space." } })
              return
            end
            setOlivineRewarded(true)
            GiftLine.say(mod, "SNAG_BALL", "Five SNAG BALLs.\nDock rate.", heistHalf)
          end)
        else
          runFenceSale(FOREMAN_VOICE)
        end
        return
      end

      if olivineStage() == CONTRACT_ACTIVE and oc then
        mod.world:queueScript({
          { "text", "FOREMAN: Shipment\nstill moving." },
          { "text", contractTargetLine(oc) },
          { "text", oc.lead1 },
          { "text", oc.lead2 },
        })
        return
      end

      mod.world:queueScript({
        { "text", "FOREMAN: Three\nroutes are open." },
        { "text", "WATERFRONT.\nOpen ground." },
        { "text", "THE LIGHTHOUSE.\nQuiet inside." },
        { "text", "GANGWAY.\nTight passage." },
        { "text", "Pick the route.\nMake the grab." },
      }, {
        onDone = function()
          local g = mod.game
          if not (g and g.stack) then return end
          local items = menuItems(OLIVINE_ORDER, OLIVINE_CONTRACTS, "The %s route.")
          local menu
          menu = ListMenu.new(g, "CHOOSE A ROUTE", items, {
            kind = "snag.contract3",
            onChoose = function(item, list)
              list:close()
              local key = item and item.value
              local c = key and OLIVINE_CONTRACTS[key]
              if not c then return end
              setOlivineChoice(key)
              setOlivineStage(CONTRACT_ACTIVE)
              local w = mod.world:overworld()
              if w then ensureOlivineMark(w) end
              mod.world:queueScript({
                { "text", "FOREMAN: Good.\n" .. contractTargetLine(c) },
                { "text", "Cover that route." },
                { "text", c.lead1 },
                { "text", c.lead2 },
              })
            end,
          })
          g.stack:push(menu)
        end,
      })
    end)

    mod.events:on("world.interacted", function(ev)
      if not pressKind(ev) or ev.mapId ~= FENCE_MAP then return end
      if stage() ~= STAGE_DONE then return end
      local world = mod.world:overworld()
      local fence = objectNamed(world, FENCE_MAP, FENCE_NAME)
      if not pressed(ev, fence) then return end
      I.faceMe(FENCE_MAP, FENCE_NAME)
      runFenceSale(ROUTE36_VOICE)
    end)

    -- After the guaranteed snag, Proton remains as the silent defeated actor
    -- long enough to anchor the first post-theft outcome choice.
    mod.events:on("world.interacted", function(ev)
      if not pressKind(ev) or ev.mapId ~= Z.PROTON_MAP then
        return
      end
      if Z.stage() ~= Z.CAUGHT then return end
      local world = mod.world:overworld()
      local proton = objectNamed(world, Z.PROTON_MAP, Z.PROTON_NAME)
      if not pressed(ev, proton) then return end
      I.faceMe(Z.PROTON_MAP, Z.PROTON_NAME)
      Z.openOutcome()
    end)

    mod.events:on("world.interacted", function(ev)
      if not pressKind(ev) or not R.eligible() then return end
      local c = R.contract()
      if not c or ev.mapId ~= c.location.map then return end
      local world = mod.world:overworld()
      local mark = objectNamed(world, c.location.map, R.MARK_NAME)
      if not pressed(ev, mark) then return end
      I.faceMe(c.location.map, R.MARK_NAME)
      if R.stage() == R.CAUGHT then
        mod.world:queueScript({ { "text", "You got the target\nLeave me alone." } })
      end
    end)

    -- The auto-start girl's battle is identified by OUR object, not by every
    -- LASS in the game.  This flag scopes the shiny party and guaranteed catch
    -- to this single scripted intro encounter.
    mod.events:on("world.trainer_engaged", function(ev)
      local npc = ev and ev.npc
      local classIx = ev and ev.trainerClass
      local memberIx = ev and ev.partyIndex
      local className = resolveTrainerClassName(classIx)
      local memberName = resolveTrainerMemberName(className, memberIx)
      local world = mod.world:overworld()
      local ctx = {
        game = mod.game, world = world, npc = npc,
        mapId = world and world.map and world.map.id or nil,
        trainerClass = className, classIndex = classIx,
        trainerName = memberName, memberIndex = memberIx,
        trainerEvent = ev and ev.trainerEvent, sight = ev and ev.sight,
      }
      ctx.vip = trainerIsVip(ctx)
      activeTrainer = ctx

      if npc and npc.def and npc.def.name == GIRL_NAME
          and stage() == STAGE_ARMED then
        introBattleActive = true
      elseif npc and npc.def and npc.def.name == MARK_NAME
          and contractStage() == CONTRACT_ACTIVE then
        contractBattleActive = true
      elseif npc and npc.def and npc.def.name == ECRUTEAK_MARK_NAME
          and ecruteakStage() == CONTRACT_ACTIVE then
        ecruteakBattleActive = true
      elseif npc and npc.def and npc.def.name == OLIVINE_MARK_NAME
          and olivineStage() == CONTRACT_ACTIVE then
        olivineBattleActive = true
      elseif npc and npc.def and npc.def.name == R.MARK_NAME
          and R.stage() == R.ACTIVE then
        R.battleActive = true
        -- Repeat jobs are retryable and never consume the player's blackout.
        if world and world.scriptVars then world.scriptVars[0x03] = 1 end
      elseif npc and npc.def and Z.actors[npc.def.name]
          and Z.stage() == Z.actors[npc.def.name].stage then
        Z.battleActive = true
        Z.battleName = npc.def.name
        if Z.battleName == Z.PROTON_NAME then
          ctx.vip = true
        end
        -- 0.17.34: the KINGPIN BALL is handed over as PROTON's fight begins.
        Z.syncKingpin()
      elseif npc and npc.def and npc.def.name == S.FOE_NAME
          and S.currentKey() == npc.def.sewerKey then
        S.battleActive = true
        S.battleKey = npc.def.sewerKey
        ctx.vip = S.vips[S.battleKey] == true
        -- Make a circuit loss retryable instead of blacking the player out.
        if world and world.scriptVars then world.scriptVars[0x03] = 1 end
      end
    end)

    -- Scope custom fronts to these three already-created battle screens. The
    -- shared GRUNT/EXECUTIVE class portraits remain untouched everywhere else.
    do
      local ok, err = pcall(function()
        local BattleState = require("src.ui.gen2.BattleState")
        local Assets = require("src.render.Assets")
        BattleState._snagZapdosOriginals = BattleState._snagZapdosOriginals or {}
        BattleState._snagZapdosOriginals.new =
          BattleState._snagZapdosOriginals.new or BattleState.new
        local original = BattleState._snagZapdosOriginals.new
        BattleState.new = function(game, opts)
          local state = original(game, opts)
          -- Only the named executives override their front pic; the
          -- grunts fall through to their vanilla trainer class art.
          local file = Z.battleActive
              and (Z.battleName == Z.PROTON_NAME and "proton_front.png")
            or (S.battleActive and S.fronts[S.battleKey])
            or nil
          if file and state then
            local path = mod.path .. "/assets/" .. file
            local loaded, image = pcall(Assets.image, path)
            if loaded and image then
              state.enemyTrainerImage = image
              state.enemyTrainerPath = path
              state.enemyTrainerTrueColor = true
              state.showEnemyTrainer = true
            else
              errs("ZAP PIC\n%s", tostring(image))
            end
          end
          return state
        end
      end)
      if not ok then errs("ZAP PICS\n%s", tostring(err)) end
    end

    mod.hooks:wrap("trainer.party", function(next_, class, member, party)
      local base = next_()
      if not Z.battleActive or not Z.battleName then return base end
      local actor = Z.actors[Z.battleName]
      local carrier = Z.carriers[Z.battleName]
      if not (actor and carrier) then return base end
      if class ~= actor.class and class ~= carrier.classIx then return base end
      local data = mod.game and mod.game.data
      if not data then return base end
      local out = {}
      for _, spec in ipairs(actor.party or {}) do
        local mon = Mon.new(data, spec.species, spec.level)
        if not mon then return base end
        out[#out + 1] = mon
      end
      return #out > 0 and out or base
    end)

    -- The circuit uses fresh Mon.new teams, never a party copied from Indigo
    -- Conference or a replacement of a shared Gold trainer member.
    mod.hooks:wrap("trainer.party", function(next_, class, member, party)
      local base = next_()
      if not S.battleActive or not S.battleKey then return base end
      local foe = S.roster[S.battleKey]
      local carrier = S.carriers[S.battleKey]
      if not (foe and carrier) then return base end
      if class ~= foe.class and class ~= carrier.classIx then return base end
      local data = mod.game and mod.game.data
      if not data then return base end
      local anchor, out = S.anchorLevel(), {}
      for _, spec in ipairs(foe.party or {}) do
        local level = math.max(1, math.min(100, anchor + (spec.delta or 0)))
        local mon = Mon.new(data, spec.species, level)
        if not mon then return base end
        out[#out + 1] = mon
      end
      return #out == 3 and out or base
    end)

    -- Real shiny Gen 2 MEOWTH: the Lake of Rage shiny DV pattern (14/10/10/10),
    -- not a cosmetic sprite override.  A caught mon therefore remains shiny.
    mod.hooks:wrap("trainer.party", function(next_, class, member, party)
      local base = next_()
      if not introBattleActive then return base end
      if class ~= "LASS" and class ~= girlClassIx then return base end
      local data = mod.game and mod.game.data
      local mon = data and Mon.new(data, "MEOWTH", INTRO_LEVEL, {
        dvs = { attack = 14, defense = 10, speed = 10, special = 10 },
      })
      if not mon then return base end
      return { mon }
    end)

    -- Goldenrod contract party substitution.  The carrier supplies a genuine
    -- Gold trainer identity/portrait/money/AI; only the party is replaced.
    mod.hooks:wrap("trainer.party", function(next_, class, member, party)
      local base = next_()
      if not contractBattleActive then return base end
      local key = contractChoice()
      local c = key and CONTRACTS[key]
      local carrier = key and contractCarriers[key]
      if not (c and carrier) then return base end
      if class ~= c.class and class ~= carrier.classIx then return base end
      local data = mod.game and mod.game.data
      local mon = data and Mon.new(data, c.species, c.level)
      if not mon then return base end
      return { mon }
    end)

    -- Ecruteak archetype parties. Unlike Goldenrod, these trainers carry
    -- multiple Pokemon, so the player can inspect/steal something other than
    -- the advertised target and the battle continues after a successful snag.
    mod.hooks:wrap("trainer.party", function(next_, class, member, party)
      local base = next_()
      if not ecruteakBattleActive then return base end
      local key = ecruteakChoice()
      local c = key and ECRUTEAK_CONTRACTS[key]
      local carrier = key and ecruteakCarriers[key]
      if not (c and carrier) then return base end
      if class ~= c.class and class ~= carrier.classIx then return base end
      local data = mod.game and mod.game.data
      if not data then return base end
      local out = {}
      for _, spec in ipairs(c.party or {}) do
        local mon = Mon.new(data, spec.species, spec.level)
        if not mon then return base end
        out[#out + 1] = mon
      end
      return #out > 0 and out or base
    end)

    -- Olivine route parties use real Gold trainer identities, with comparable
    -- three-Pokemon protection regardless of which interception map was chosen.
    mod.hooks:wrap("trainer.party", function(next_, class, member, party)
      local base = next_()
      if not olivineBattleActive then return base end
      local key = olivineChoice()
      local c = key and OLIVINE_CONTRACTS[key]
      local carrier = key and olivineCarriers[key]
      if not (c and carrier) then return base end
      if class ~= c.class and class ~= carrier.classIx then return base end
      local data = mod.game and mod.game.data
      if not data then return base end
      local out = {}
      for _, spec in ipairs(c.party or {}) do
        local mon = Mon.new(data, spec.species, spec.level)
        if not mon then return base end
        out[#out + 1] = mon
      end
      return #out > 0 and out or base
    end)

    -- Repeat marks use a fresh three-Pokemon party. The advertised target is
    -- always the middle member and the only catch that completes the job.
    mod.hooks:wrap("trainer.party", function(next_, class, member, party)
      local base = next_()
      if not R.battleActive then return base end
      local c = R.contract()
      local source, carrier = repeatCarrier(c)
      if not (c and source and carrier) then return base end
      if class ~= source.class and class ~= carrier.classIx then return base end
      local protectors = {
        SMEARGLE = { "CLEFAIRY", "MR_MIME" },
        MISDREAVUS = { "GASTLY", "HAUNTER" },
        GIRAFARIG = { "DUNSPARCE", "PORYGON" },
      }
      local pair = protectors[c.carrier]
      local data = mod.game and mod.game.data
      if not (pair and data) then return base end
      local level = math.max(28, math.min(55, 28 + R.completed()))
      local out = {}
      for _, species in ipairs({ pair[1], c.target, pair[2] }) do
        local mon = Mon.new(data, species, level)
        if not mon then return base end
        out[#out + 1] = mon
      end
      return out
    end)

    -- Intro exception: this ONE SNAG BALL against this ONE shiny MEOWTH is a
    -- guaranteed catch.  Normal Snag Balls everywhere else keep their normal
    -- odds and behavior.
    mod.hooks:wrap("catch.rate", function(next_, ball, mon, def, o)
      if Z.battleActive and Z.battleName == Z.PROTON_NAME
          and type(o) == "table" and o.species == "ZAPDOS"
          and ball ~= "KINGPIN_BALL" then
        return false, 0
      end
      if ball == "KINGPIN_BALL" then
        return true, 255
      end
      if introBattleActive and ball == "SNAG_BALL"
          and type(o) == "table" and o.species == "MEOWTH" then
        return true, 255
      end
      -- Shadow opening: the same tutorial guarantee, for Rui's one Meowth in
      -- place of the lass's (contract shadow-opening). `mon` is the target
      -- (engine src/battle/gen2/Catching.lua Catching.attempt: opts.mon).
      if ball == "SNAG_BALL" and F.isRui(mon) and F.ruiJob() then
        return true, 255
      end
      -- HEIST 2.0x; TEAM R GREAT 1.5x, Great Ball odds.
      local boost = (ball == "HEIST_BALL" and 2.0)
        or (ball == "TEAM_R_GREAT_BALL" and 1.5) or nil
      if boost and type(o) == "table" then
        local boosted = {}
        for k, v in pairs(o) do boosted[k] = v end
        boosted.catchRate = math.min(255,
          math.floor((tonumber(o.catchRate) or 45) * boost))
        return next_(ball, mon, def, boosted)
      end
      return next_(ball, mon, def, o)
    end)

    -- Gold trainer snag mechanic, including the 0.14.21 continuation fix.
    do
      local BattleState = require("src.ui.gen2.BattleState")
      BattleState._snagGoldOriginals = BattleState._snagGoldOriginals or {
        throwBallAtTrainer = BattleState.throwBallAtTrainer,
        useItem = BattleState.useItem,
        advanceQueue = BattleState.advanceQueue,
      }
      local originals = BattleState._snagGoldOriginals

      BattleState.advanceQueue = function(self)
        local event = self.queue and self.queue[1]
        if event and event.kind == "snag-replace" then
          table.remove(self.queue, 1)
          -- 0.17.10: the engine parks a finished keepSprites
          -- throw in self.anim so a caught ball stays drawn (BattleState
          -- update loop + drawObjects, v0.3.96). A wild catch ends the battle
          -- there; a snag keeps it going, so drop the parked ball before the
          -- faint/EXP/move-learn screens or it draws over them.
          local parked = self.anim
          if parked and parked.animId == "ANIM_THROW_POKE_BALL"
              and parked.keepSprites and parked:done() then
            self.anim = nil
          end
          -- 0.17.48 (REQUESTS 1600 note 27, starred): since engine v0.4.6
          -- clearCaptureScreen leaves `captureScreen = "cleared"` and nothing
          -- resets it (src/ui/gen2/BattleState.lua v0.4.8: drawPics,
          -- drawEnemyHud, drawPlayerHud and drawBottom all return while it is
          -- set). A wild catch ends the battle there; a snag that leaves the
          -- trainer more Pokemon kept it, so both battlers, the HUD and the
          -- text box vanished until the battle ended (BEA's TYROGUE). The
          -- capture-clear event always runs before this one, so the screen
          -- is over: drop the leftover state. An active "naming"/"dexpic"
          -- screen is never touched.
          if self.captureScreen == "cleared" then
            self.captureScreen = nil
            self.captureFade = nil
            self.dexPicMon = nil
          end
          local battle = self.battle
          if battle and battle.enemy then
            local caught = battle.enemy
            local ghost = {}
            for k, v in pairs(caught) do ghost[k] = v end
            ghost.hp = 0
            local replaced = false
            for i, mon in ipairs(battle.enemyParty or {}) do
              if mon == caught then
                battle.enemyParty[i] = ghost
                battle.enemyIndex = i
                replaced = true
                break
              end
            end
            if not replaced then
              local i = battle.enemyIndex or 1
              battle.enemyParty[i] = ghost
              battle.enemyIndex = i
            end
            battle.enemy = ghost
            battle._snagReplacing = true
            battle.over = false
            battle.outcome = nil
            -- 0.17.48 (REQUESTS 1600 note 16): the ghost's faint pays the
            -- snag's EXP as an ordinary faint (Battle.lua resolveFaints ->
            -- awardExperience), but Battle:caught had left caughtHandled set,
            -- and Modern Battles' EXP. SHARE skips the bench whenever it is
            -- set (its guard against a WILD catch's silent award). The catch
            -- is finished, and the next throw clears it anyway (below), so
            -- clear it now: a snag pays EXP. SHARE like a knockout.
            battle.caughtHandled = nil
            battle:resolveFaints()
            self:pushAll(battle:takeEvents())
            return self:advanceQueue()
          end
          return self:advanceQueue()
        end
        if event and event.kind == "faint" and event.side == "enemy"
            and self.battle and self.battle._snagReplacing then
          table.remove(self.queue, 1)
          self.battle._snagReplacing = nil
          -- 0.17.23: this swallowed faint is where the engine
          -- would have blanked the enemy HUD -- the end of its faint slide,
          -- `self.showEnemyHud = false` (src/ui/gen2/BattleState.lua, the
          -- faintSlide arm, v0.4.0). Skipping the slide left the snagged
          -- POKEMON's name, level and HP bar up, and the switch prompt then
          -- drew the trainer's ball row on top of them. The next send-out
          -- turns the HUD back on (finishSendOut), as after any faint.
          self.showEnemyHud = false
          return self:advanceQueue()
        end
        return originals.advanceQueue(self)
      end

      BattleState.throwBallAtTrainer = function(self, itemId)
        if not SNAG_BALL_TIERS[itemId]
            and not F.auraSnag(itemId, self.battle and self.battle.enemy) then
          return originals.throwBallAtTrainer(self, itemId)
        end
        -- Snag guard (contract `snag-guard`, exchange/CONTRACTS.md).
        --   Another mod marks an opponent it built with
        -- `mon.snagGuard = "<its mod id>"` when that Pokemon must never enter
        -- the player's save (IPC's expanded species need IPC to exist).  Read
        -- whenever present, never gated on who wrote it.  `battle.enemy` IS
        -- the party table the writer marked (src/battle/gen2/Battle.lua
        -- Battle.new: self.enemy = self.enemyParty[self.enemyIndex], and
        -- enemyParty is what the trainer.party hook returned).  The original
        -- is the vanilla block -- "The trainer blocked the BALL!" / "Don't be
        -- a thief!", consumeItem, turn spent (src/ui/gen2/BattleState.lua
        -- throwBallAtTrainer).  The guard is invisible, so the player made
        -- no mistake: give the one ball back.  The turn stays spent.  This
        -- also returns before the catch.rate hook, so a KINGPIN BALL's
        -- unconditional catch never runs on a guarded target -- and the
        -- KINGPIN, which has no reissue, comes back too.
        local guarded = self.battle and self.battle.enemy
        -- 0.17.34: the KINGPIN BALL is for PROTON's ZAPDOS
        -- only. At anything else it takes the same path as a guarded
        -- target: the game's own block ("The trainer blocked the BALL!"),
        -- turn spent, the BALL put back.
        local kingpinMiss = itemId == "KINGPIN_BALL"
          and not (guarded and guarded.species == "ZAPDOS"
            and Z.battleActive and Z.battleName == Z.PROTON_NAME)
        if guarded and (guarded.snagGuard or kingpinMiss) then
          local result = originals.throwBallAtTrainer(self, itemId)
          local game = mod.game
          if self.save and game and game.data then
            -- Silent by ruling
            -- (2026-11-10): the refund is the plan's own call. CONFIRM on
            -- WHAT_TO_CHECK.
            -- gift_jingle: exempt (refund of the player's own blocked ball, not a gift)
            Bag.add(self.save, itemId, 1, game.data)
          end
          return result
        end
        local wasWild = self.battle and self.battle.wild
        if self.battle then self.battle.wild = true end
        -- 0.17.32 (review findings, confirmed in the engine):
        -- (1) useItem's storage gate (full party AND full box) returns before
        -- it writes self.ballThrow, so the previous snag's `caught = true`
        -- was read below and the next foe was removed as if caught, with
        -- nothing stored and no ball spent. Clear it so only THIS throw's
        -- result counts. (2) Battle:caught sets caughtHandled once per
        -- battle and returns early ever after, so a second snag in the same
        -- fight skipped untransform: a transformed DITTO was kept as the
        -- species it copied. Each snag is its own catch.
        self.ballThrow = nil
        if self.battle then self.battle.caughtHandled = nil end
        local ok, err = pcall(originals.useItem, self, itemId)
        if self.battle then self.battle.wild = wasWild end
        if not ok then return originals.throwBallAtTrainer(self, itemId) end
        if self.ballThrow and self.ballThrow.caught and self.battle
            and self.battle.trainer then
          self.battle.over = false
          self.battle.outcome = nil
          self.queue[#self.queue + 1] = { kind = "snag-replace" }
        end
        return err
      end
    end

    mod.events:on("pokemon.caught", function(payload)
      if not payload or not payload.mon then return end
      if not SNAG_BALL_TIERS[payload.ball]
          and not F.auraSnag(payload.ball, payload.mon) then return end
      -- A snag is a THEFT, so it only exists in a trainer battle.  The engine
      -- lets a Snag-tier ball be thrown at a wild Pokemon like any other ball
      -- (src/ui/gen2/BattleState.lua useItem sends the wild arm straight to
      -- Catching.attempt), and that catch is legitimate -- it is just not
      -- stolen from anyone, so none of the provenance below applies to it.
      -- `battle.trainer` is the test: src/battle/gen2/Battle.lua Battle.new
      -- assigns `self.trainer = opts.trainer`, nil for every wild encounter.
      -- Do NOT test `battle.wild`: throwBallAtTrainer above forces
      -- `self.battle.wild = true` for the duration of its useItem call, and
      -- pushCaught -> Runtime.emit("pokemon.caught") runs synchronously
      -- INSIDE that call, so `wild` reads true during a real snag.  Mirrors
      -- Gen 1, where the markers are written inside a throwBall wrap already
      -- gated on `self.kind == "trainer"`.
      if not (payload.battle and payload.battle.trainer) then return end
      local mon = payload.mon
      mon.snagged = true
      -- 0.17.32: a scripted battle that raises no
      -- world.trainer_engaged leaves activeTrainer unset, and the Gen 2
      -- battle carries its class as battle.trainer.classId (World:
      -- startScriptedBattle opts.trainer), never battle.opponentClass, so
      -- those snags read "trainer" and lost their VIP credit.
      local scriptedClass = payload.battle and payload.battle.trainer
        and payload.battle.trainer.classId
      -- 0.17.41 (trainer.party review finding 5,
      -- confirmed at engine v0.4.8): talking to an already-beaten trainer
      -- still emits world.trainer_engaged (World.lua beaten-flag branch) but
      -- starts no battle, so activeTrainer outlived it; a scripted match with
      -- no engage of its own (WCS NESSA, class MISTY) then stamped that
      -- earlier trainer's class and no VIP. The engaged context only counts
      -- when it is the trainer of THIS battle: battle.trainer.classId is the
      -- class constant (World.lua opts.trainer.classId), the same form
      -- resolveTrainerClassName gives.
      local engaged = activeTrainer
      if engaged and scriptedClass and engaged.trainerClass ~= scriptedClass then
        engaged = nil
      end
      mon.snagFrom = (engaged and engaged.trainerClass)
          or scriptedClass
          or (payload.battle and payload.battle.opponentClass) or "trainer"
      mon.snagLevel = mon.level
      mon.snagVip = engaged and engaged.vip == true
        or (not engaged and scriptedClass ~= nil
          and GOLD_VIP_CLASSES[scriptedClass] == true) or false
      -- Explicit false, never nil: nil is how a mon snagged before 0.14.41 is
      -- recognised for the one-time retro-fit at the fence.  A mark's OTHER
      -- party members are fair game but are not the bounty, so only the
      -- advertised species is stamped below.
      mon.snagBounty = false
      -- A Shadow rescue keeps the origin above (taken from a trainer, so it
      -- counts for future snagged-only arenas) but is no bounty and completes
      -- no job, so it can never earn THIEF credit (contract shadow-pokemon-
      -- flag; Shadow Pokemon chunk B, Naps's Teddiursa).
      if F.isRescue(mon) then return end
      if introBattleActive and mon.species == "MEOWTH" and stage() == STAGE_ARMED then
        -- The sailor named this exact target, so it is a bounty like every
        -- later advertised mark rather than ordinary fence merchandise.
        mon.snagBounty = true
        setStage(STAGE_DONE)
        -- Do not despawn the sailor/girl here.  They remain for the rest of
        -- this Route 29 visit and are removed after the player leaves it.
        cleanupPending = false
      end
      -- Shadow opening: Rui's Meowth taken in her (Shadow Pokemon's) trainer
      -- battle through this same Snag route. The fence named it, so it is a
      -- bounty exactly like the lass's; the theft also opens the Route 36
      -- fence (STAGE_DONE), and the 5-Ball fee still waits for the proof.
      if F.isRui(mon) and F.ruiJob() and F.jstage() == STAGE_ARMED then
        mon.snagBounty = true
        F.setJstage(STAGE_DONE)
      end
      if contractBattleActive and contractStage() == CONTRACT_ACTIVE then
        local c = CONTRACTS[contractChoice() or ""]
        if c and mon.species == c.species then
          mon.snagBounty = true
          setContractStage(CONTRACT_DONE)
          contractCleanupPending = false
        end
      end
      if ecruteakBattleActive and ecruteakStage() == CONTRACT_ACTIVE then
        local c = ECRUTEAK_CONTRACTS[ecruteakChoice() or ""]
        if c and mon.species == c.target then
          mon.snagBounty = true
          setEcruteakStage(CONTRACT_DONE)
          ecruteakCleanupPending = false
        end
      end
      if olivineBattleActive and olivineStage() == CONTRACT_ACTIVE then
        local c = OLIVINE_CONTRACTS[olivineChoice() or ""]
        if c and mon.species == c.target then
          mon.snagBounty = true
          setOlivineStage(CONTRACT_DONE)
          olivineCleanupPending = false
        end
      end
      if R.battleActive and R.stage() == R.ACTIVE then
        local c = R.contract()
        if c and mon.species == c.target then
          mon.snagBounty = true
          mon.snagRepeatJobId = c.id
          mon.snagRepeatTerms = c.termsKey
          R.setStage(R.CAUGHT)
          R.cleanupPending = false
        end
      end
      if Z.battleActive and Z.battleName == Z.PROTON_NAME
          and Z.stage() == Z.PROTON and mon.species == "ZAPDOS"
          and payload.ball == "KINGPIN_BALL" then
        mon.snagBounty = true
        mon.snagVip = true
        mon.snagZapdosJob = true
        Z.setStage(Z.CAUGHT)
        Z.cleanupPending = false
      end
    end)

    -- No world mutation during battle teardown.  Defang is only a field write;
    -- physical cleanup happens on the first normal world step afterwards.
    mod.events:on("battle.ended", function(ev)
      local wasIntro = introBattleActive
      local wasContract = contractBattleActive
      local wasEcruteak = ecruteakBattleActive
      local wasOlivine = olivineBattleActive
      local wasRepeat = R.battleActive
      local wasZapdos = Z.battleActive
      local zapdosName = Z.battleName
      local battleResult = ev and ev.result
      activeTrainer = nil

      if wasIntro then
        local world = mod.world:overworld()
        local obj = objectNamed(world, MAP, GIRL_NAME)
        if obj then obj.trainer = nil end
        introBattleActive = false
        if stage() ~= STAGE_DONE then
          setStage(STAGE_ARMED)
          cleanupPending = true
        end
      end

      if wasContract then
        local world = mod.world:overworld()
        local obj = objectNamed(world, MARK_MAP, MARK_NAME)
        contractBattleActive = false
        if contractStage() == CONTRACT_DONE then
          -- Keep the mark around, but harmless, for one aftermath conversation.
          if obj then obj.trainer = nil end
        else
          -- A KO/loss is not contract completion. Re-arm on the next normal
          -- world step so the player can retry without losing the chosen lead.
          contractCleanupPending = true
        end
      end

      if wasEcruteak then
        local world = mod.world:overworld()
        local c = ECRUTEAK_CONTRACTS[ecruteakChoice() or ""]
        local obj = c and objectNamed(world, c.map, ECRUTEAK_MARK_NAME)
        ecruteakBattleActive = false
        if ecruteakStage() == CONTRACT_DONE then
          if obj then obj.trainer = nil end
        else
          ecruteakCleanupPending = true
        end
      end

      if wasOlivine then
        local world = mod.world:overworld()
        local c = OLIVINE_CONTRACTS[olivineChoice() or ""]
        local obj = c and objectNamed(world, c.map, OLIVINE_MARK_NAME)
        olivineBattleActive = false
        if olivineStage() == CONTRACT_DONE then
          if obj then obj.trainer = nil end
        else
          olivineCleanupPending = true
        end
      end

      if wasRepeat then
        local world = mod.world:overworld()
        local c = R.contract()
        local obj = c and objectNamed(world, c.location.map, R.MARK_NAME)
        R.battleActive = false
        if R.stage() == R.CAUGHT then
          if obj then obj.trainer = nil end
        else
          R.cleanupPending = true
        end
      end

      if wasZapdos and zapdosName then
        local world = mod.world:overworld()
        local actor = Z.actors[zapdosName]
        local obj = actor and objectNamed(world, actor.map, zapdosName)
        Z.battleActive = false
        Z.battleName = nil
        -- 0.17.34: an unused KINGPIN BALL leaves with the fight.
        Z.syncKingpin()
        if zapdosName == Z.GRUNT_M_NAME and battleResult == "win" then
          Z.setStage(Z.GRUNT_F)
          if obj then obj.trainer = nil end
        elseif zapdosName == Z.GRUNT_F_NAME and battleResult == "win" then
          Z.setStage(Z.PROTON)
          if obj then obj.trainer = nil end
        elseif zapdosName == Z.PROTON_NAME
            and Z.stage() == Z.CAUGHT then
          if obj then obj.trainer = nil end
        end
        Z.cleanupPending = true
      end
    end)

    mod.events:on("battle.ended", function(ev)
      S.handleBattleEnd(ev and ev.result)
    end)

    -- 0.17.38 (conflict review, confirmed at engine
    -- v0.4.8): a soft reset (A+B+START+SELECT) runs Game2:softReset
    -- (src/core/Game2.lua:385-390), which drops the stack and the world but
    -- never emits battle.ended, and mods are not reloaded. Every flag above
    -- stayed set into the next CONTINUE, so the next unrelated battle ran
    -- Snag's startBattle wrapper (S.partyForBattle overwrote opts.party,
    -- fighting beside Indigo's own wrapper) and its battle.ended wrote that
    -- battle's result into the Sewers circuit or the ZAPDOS job. The save on
    -- disk is from before that fight, so the flags are simply cleared: no
    -- outcome is applied for a battle that never finished. save.loading is
    -- emitted by Game2:continueGame before the world stands; save.created
    -- covers NEW GAME after a reset.
    function S.clearBattleFlags()
      activeTrainer = nil
      introBattleActive = false
      contractBattleActive = false
      ecruteakBattleActive = false
      olivineBattleActive = false
      R.battleActive = false
      Z.battleActive = false
      Z.battleName = nil
      S.battleActive = false
      S.battleKey = nil
      S.battleParty = nil
      S.scopedTeam = nil
    end
    mod.events:on("save.loading", function() S.clearBattleFlags() end)
    mod.events:on("save.created", function() S.clearBattleFlags() end)

    mod.events:on("world.interacted", function(ev)
      if not pressKind(ev) then return end
      local world = mod.world:overworld()
      if not world then return end
      -- 0.17.15: whoever you talk to turns to face you first (NPC rule,
      -- 2026-11-05). Their standing facing is only their resting
      -- pose. NPC:facePlayer (engine gen2/Npc.lua, v0.4.0) leaves a
      -- fixed-facing or one-pose sprite alone, as the cart does.
      local function talked(e, obj)
        if not pressed(e, obj) then return false end
        local npc = e.kind == "npc" and e.target or nil
        if not npc then
          -- the faced-cell event carries no NPC; find the live one
          for _, n in ipairs(world.npcs or {}) do
            if n.def == obj then npc = n break end
          end
        end
        if npc and npc.facePlayer and world.player then
          pcall(npc.facePlayer, npc, world.player)
        end
        return true
      end
      if ev.mapId == S.CITY_MAP then
        local lookout = objectNamed(world, S.CITY_MAP, S.LOOKOUT_NAME)
        if talked(ev, lookout) then
          S.talkLookout()
        end
        return
      end
      if ev.mapId ~= S.MAP then return end
      local petrel = objectNamed(world, S.MAP, S.PETREL_NAME)
      local exit = objectNamed(world, S.MAP, S.EXIT_NAME)
      local specA = objectNamed(world, S.MAP, S.SPEC_A_NAME)
      local specB = objectNamed(world, S.MAP, S.SPEC_B_NAME)
      if S.cells == RING.cells then
        local hand = objectNamed(world, S.MAP, RING.HAND_NAME)
        if talked(ev, hand) then
          RING.talkHand()
          return
        end
        -- from inside, A on the closed rope above the stair (9,12)/(10,12)
        if ev.kind == "none" and ev.y == 12 and (ev.x == 9 or ev.x == 10) then
          RING.talkGap()
          return
        end
      end
      if talked(ev, petrel) then
        S.talkPetrel()
      elseif talked(ev, exit) then
        S.talkExit()
      elseif talked(ev, specA) then
        S.talkSpectator(specA.sewerKey)
      elseif talked(ev, specB) then
        S.talkSpectator(specB.sewerKey)
      end
    end)

    mod.events:on("world.stepped", function(ev)
      if not ev or (ev.mapId ~= S.CITY_MAP and ev.mapId ~= S.MAP) then return end
      local world = mod.world:overworld()
      if not world then return end
      if ev.mapId == S.CITY_MAP then
        S.syncCity(world)
        return
      end
      -- Room C's door mat (9-10,17) is a real way out: stepping on it leaves
      -- exactly as the doorman's script does. The doorman stays as well, so
      -- the room never depends on this one event to be escapable.
      if S.cells == RING.cells and ev.y == 17 and (ev.x == 9 or ev.x == 10)
          and not RING.busy then
        mod.world:queueScript({
          { "warp", S.CITY_MAP, S.CITY_RETURN.x, S.CITY_RETURN.y,
            S.CITY_RETURN.facing },
        })
        return
      end
      -- The interior has no warps and no connections, so the EXIT grunt's
      -- script is the ONLY way back to CIANWOOD -- an Escape Rope is refused
      -- too (the environment is DUNGEON, but the lookout's script warp sets
      -- no backupWarp for World:escapeRopeTarget to use).  syncInterior
      -- otherwise runs on map.entered and on cleanupPending alone, so one
      -- failed spawnNpc would seal the room.  Re-ensure on the step.
      if not objectNamed(world, S.MAP, S.EXIT_NAME) then
        S.cleanupPending = true
      end
      if S.cleanupPending then
        S.syncInterior(world)
        S.cleanupPending = false
      end
      local after = S.afterBattle()
      if not after then return end
      S.setAfterBattle(nil)
      local line = after == "lose" and "PETREL: Out early.\nTry another card."
        or after == "semi" and "PETREL: One down.\nFinal is ready."
        or after == "housed" and "PETREL: All mine.\nPurse and pride."
        or after == "house" and "PETREL: Two BALLS.\nCome and take em."
        or "PETREL: Card done.\nCome and see me."
      mod.world:queueScript({ { "text", line } })
    end)

    mod.events:on("world.stepped", function(ev)
      if not ev then return end
      local world = mod.world:overworld()
      if not world then return end
      if ev.mapId == "CHERRYGROVE_CITY" then
        removeNamed(world, "CHERRYGROVE_CITY", GIRL_NAME)
        removeNamed(world, "CHERRYGROVE_CITY", SAILOR_NAME)
      end
      if ev.mapId ~= MAP then return end
      if cleanupPending then
        removeNamed(world, MAP, GIRL_NAME)
        cleanupPending = false
      end
      ensureSailor(world)
      F.convertLass()
      if stage() == STAGE_ARMED and not F.ruiJob() then spawnGirlForAmbush(world) end
    end)

    mod.events:on("world.stepped", function(ev)
      if not ev then return end
      if ev.mapId ~= Z.GRUNT_M_MAP and ev.mapId ~= Z.GRUNT_F_MAP
          and ev.mapId ~= Z.PROTON_MAP then return end
      if not Z.cleanupPending and not Z.expectedActor(ev.mapId) then
        return
      end
      local world = mod.world:overworld()
      if not world then return end
      Z.ensureActor(world, ev.mapId)
      Z.cleanupPending = false
    end)

    mod.events:on("world.stepped", function(ev)
      if not ev then return end
      if ev.mapId ~= GOLDENROD_MAP
          and ev.mapId ~= GOLDENROD_CITY_MAP
          and ev.mapId ~= MARK_MAP then return end
      local world = mod.world:overworld()
      if not world then return end

      -- Reconcile even when installed while already standing on either map.
      if stage() == STAGE_DONE and rewardClaimed() then
        if ev.mapId == GOLDENROD_MAP then ensureBroker(world) end
        if ev.mapId == GOLDENROD_CITY_MAP then
          if contractStage() == CONTRACT_ACTIVE or Z.witnessVisible() then
            ensureClueNpc(world)
          elseif contractStage() == CONTRACT_DONE then
            removeNamed(world, GOLDENROD_CITY_MAP, CLUE_NAME)
          end
        end
        if ev.mapId == MARK_MAP and contractStage() == CONTRACT_ACTIVE then
          ensureContractMark(world)
        end
      end

      if contractCleanupPending and ev.mapId == MARK_MAP then
        if contractStage() == CONTRACT_ACTIVE then
          ensureContractMark(world)
          armContractMark(world)
        end
        contractCleanupPending = false
      end
    end)

    mod.events:on("world.stepped", function(ev)
      if not ev or contractStage() ~= CONTRACT_DONE then return end
      local world = mod.world:overworld()
      if not world then return end
      local c = ECRUTEAK_CONTRACTS[ecruteakChoice() or ""]

      if ev.mapId == ECRUTEAK_MAP then
        ensureEcruteakContact(world)
        if ecruteakStage() == CONTRACT_ACTIVE or Z.witnessVisible() then
          ensureEcruteakWitness(world)
        end
      end

      if c and ev.mapId == c.map and ecruteakStage() == CONTRACT_ACTIVE then
        ensureEcruteakMark(world)
      end

      if ecruteakCleanupPending and c and ev.mapId == c.map then
        if ecruteakStage() == CONTRACT_ACTIVE then
          ensureEcruteakMark(world)
          armEcruteakMark(world)
        end
        ecruteakCleanupPending = false
      end
    end)

    mod.events:on("world.stepped", function(ev)
      if not ev or ecruteakStage() ~= CONTRACT_DONE
          or not ecruteakFeePaid() or not ecruteakHeistPaid() then return end
      local world = mod.world:overworld()
      if not world then return end
      local c = OLIVINE_CONTRACTS[olivineChoice() or ""]

      if ev.mapId == OLIVINE_MAP then
        ensureOlivineContact(world)
        -- The recordist is only in town while there is a job running; she
        -- packs up once the contract is done, like the other two witnesses.
        if olivineStage() == CONTRACT_ACTIVE or Z.witnessVisible() then
          ensureOlivineWitness(world)
        else
          removeNamed(world, OLIVINE_MAP, OLIVINE_WITNESS_NAME)
        end
      end
      if c and ev.mapId == c.map and olivineStage() == CONTRACT_ACTIVE then
        ensureOlivineMark(world)
      end

      if olivineCleanupPending and c and ev.mapId == c.map then
        if olivineStage() == CONTRACT_ACTIVE then
          ensureOlivineMark(world)
          armOlivineMark(world)
        end
        olivineCleanupPending = false
      end
    end)

    mod.events:on("world.stepped", function(ev)
      if not ev or not R.eligible() then return end
      local c = R.contract()
      local relevant = c and ev.mapId == c.location.map
      if not relevant and not R.cleanupPending then return end
      local world = mod.world:overworld()
      if not world then return end
      R.sync(world, ev.mapId)
      if relevant and R.stage() == R.ACTIVE then R.armMark(world) end
    end)

    mod.log:info("Pokemon Snag %s loaded (Gold)", VERSION)
    return
  end

  ----------------------------------------------------------------------
  -- EVERYTHING BELOW THIS LINE IS GEN 1 ONLY.
  --
  -- The `if GEN2` arm above ends in a bare `return` that exits this
  -- entry function, so nothing from here down executes on a Gold boot.
  --
  -- gen2check is a static scanner and cannot see that early return, so
  -- it reports MK402 (`require "src.script.Commands"` has no Gen 2
  -- adapter) and MK409 ("PartyMenu" is a Gen 1 screen id) against lines
  -- below this comment. Those findings are STRUCTURALLY UNREACHABLE on
  -- Gold, not bugs, and gen2check will report them on every release
  -- forever. `games: ["gen1", "gen2"]` in the manifest is accurate.
  --
  -- The one thing that would invalidate this: restructuring away from
  -- the single early-return split. If the `if GEN2` block ever stops
  -- ending in an unconditional `return`, re-verify every finding --
  -- they become real.
  ----------------------------------------------------------------------

  local QUEST_ID       = "snag_quest.jessies_meowth"
  local FLAG_STARTED   = "MOD_SNAG_QUEST_GIRL_STARTED"
  local FLAG_DONE      = "MOD_SNAG_QUEST_GIRL_DONE"
  local TRAINER_CLASS  = "OPP_SNAG_QUEST_PICNICKER"
  local PARTY_INDEX    = 1
  local MEOWTH_LEVEL   = 8
  -- Intro quest ball economy: exactly one ball to do the job with -- the
  -- catch is guaranteed, so one is genuinely enough -- and a starting
  -- float handed over when MEOWTH is turned in.
  --
  -- 0.14.7 fixed two things here. QUEST_REWARD_BALLS was declared and
  -- then never used: neither success branch had a give_item row, so the
  -- reward was silently ZERO and the player finished the quest with an
  -- empty bag. The quest ball is spent on MEOWTH, so they were left with
  -- no way to snag anything and no way to reach a fence (fences only pay
  -- for snagged Pokemon), i.e. the mod's whole loop was unreachable
  -- without buying a 10,000 ball first. The dialogue made it worse by
  -- saying "keep the spare BALL" about a ball that no longer existed.
  --
  -- The float is 5 rather than 1 because every snag AFTER the quest rolls
  -- normal odds (snagAttempt just calls ctx.vanillaAttempt; the
  -- guaranteed catch is scoped to this quest's own trainer class and
  -- species), so a single ball is one failed roll away from stuck again.
  -- Five is still tight enough that the fences and the marts matter.
  --
  -- NOTE: the success dialogue names this number in words. Change both.
  local QUEST_BALL_COUNT  = 1
  local QUEST_REWARD_BALLS = 5

  -- Snagging mid-trainer-battle: what happens after the catch lands.
  -- Confirmed schema shape from src/mods/ManagerState.lua's
  -- buildOptionRows: a toggle row is { key, type = "toggle", label,
  -- default }, and mod.options:get(key) (confirmed from
  -- src/mods/Loader.lua) always reads the live value -- falling back
  -- to the schema's own default until the player changes it in the
  -- mod manager -- so this is read fresh at the point of use below
  -- rather than cached, and a mid-session toggle takes effect on the
  -- very next snag.
  mod.options:define({
    { key = "continue_battle_after_snag", type = "toggle",
      label = "Continue battle after snag", default = true },
    -- Where new Snag Balls come from after the quest. Confirmed choice-row
    -- shape from src/mods/ManagerState.lua's buildOptionRows: `choices` is
    -- a list of { displayLabel, storedValue } pairs, and the stored value
    -- is what mod.options:get returns.
    { key = "snag_ball_sources", type = "choice",
      label = "Get new Snag Balls",
      choices = { { "BOTH", "both" }, { "MART", "mart" }, { "FENCES", "fences" } },
      default = "both" },
    { key = "dev_replay_meowth_quest", type = "toggle",
      label = "[DEV] Replay intro quest", default = false },
  })
  local function continueBattleAfterSnag()
    return mod.options:get("continue_battle_after_snag") == true
  end
  -- Read live at point of use so switching sources mid-session applies
  -- immediately. Anything other than the three known values is treated as
  -- "both" rather than silently disabling every source.
  local function snagBallSource()
    local v = mod.options:get("snag_ball_sources")
    if v == "mart" or v == "fences" then return v end
    return "both"
  end
  local function martsEnabled()
    local v = snagBallSource()
    return v == "both" or v == "mart"
  end
  local function fencesEnabled()
    local v = snagBallSource()
    return v == "both" or v == "fences"
  end
  -- Dev toggle: when on, the recruiter's dialogue treats the quest as not-done
  -- regardless of FLAG_DONE's real value, dropping straight into the
  -- "started" branch (the turn-in/rematch loop) rather than replaying
  -- the whole intro every time -- enough to re-fight the picnicker and
  -- re-turn-in MEOWTH repeatedly for testing. It doesn't clear
  -- FLAG_STARTED or FLAG_DONE themselves, so turning it back off leaves
  -- the quest exactly as done as it was.
  -- (questDoneForReal itself is defined below hasFlag -- see the note
  -- there; defining it above hasFlag was the 0.9.0 regression.)
  -- ON (default as of 0.7.3, confirmed working by live testing across
  --   0.7.1's freeze fix and 0.7.2's sprite fix) -- the fight continues
  --   with the trainer's next Pokemon: the caught mon is kept, the
  --   trainer sends out their next one, correctly visible, no freeze.
  --   See CHANGELOG.md 0.5.3-0.7.2 for the debugging history.
  --
  -- OFF -- the battle ends immediately as a normal WIN (victory music,
  --   trainer defeat text, prize money) instead of continuing. The
  --   snagged Pokemon is kept either way, since storeCaughtMon's own
  --   Party.add/Boxes.deposit runs before this choice is even made.

  local function hasFlag(game, name) return Flags.get(game.save, name) == true end
  local function setFlag(game, name) Flags.set(game.save, name) end

  -- MUST stay below hasFlag. Lua resolves an undeclared name at compile
  -- time as a GLOBAL lookup, so while this sat ABOVE hasFlag's `local
  -- function` declaration it compiled to a global `hasFlag` that is nil
  -- at runtime: every call threw "attempt to call a nil value", the
  -- script runner caught and swallowed it, and the whole talk script
  -- aborted -- the NPC turned to face the player and no text box ever
  -- appeared. (0.9.0 regression, fixed in 0.9.2.)
  local function questDoneForReal(game)
    return hasFlag(game, FLAG_DONE)
      and mod.options:get("dev_replay_meowth_quest") ~= true
  end

  ----------------------------------------------------------------------
  -- 1. Snag Ball -- item + ball record (Custom Pokeballs' shape,
  --    confirmed field-for-field against src/mods/Schemas.lua's R.items
  --    and R.balls: items take id/name/price/ball/tossable only, no
  --    sellable/pocket field exists).
  ----------------------------------------------------------------------
  local function snagAttempt(ctx)
    return ctx.vanillaAttempt()  -- stock 1x odds -- the value is WHERE it works
  end

  mod.content.balls:register("SNAG_BALL", {
    randMax = 255, hpFactor = 12, wobbleFactor = 255,
    -- Ultra/Master-tier presentation: the fancier toss arc and the
    -- OBJ-palette flicker. Both are real engine fields on the ball
    -- record (confirmed from src/mods/Schemas.lua's R.balls, and from
    -- src/battle/Catching.lua where MASTER_BALL/ULTRA_BALL use exactly
    -- this pair), so this applies for everyone -- it is NOT a
    -- pokeball_colors feature and does not depend on that mod.
    --
    -- Without pokeball_colors: the stock Ultra/Master flicker colours.
    -- With it: the same arc and flicker recoloured to its Team Rocket
    -- palette -- and it's this flicker that makes its complemented-
    -- palette ("f0x") branch reachable for SNAG_BALL at all; with the
    -- plain TOSS_ANIM used before, that branch could never fire here.
    --
    -- NOTE FOR pokeball_colors: snag_quest now owns tossAnim/flicker
    -- for this ball. Per that mod's own coordination rule, don't also
    -- patch them from there or the last-folded op wins silently.
    tossAnim = "ULTRATOSS_ANIM",
    flicker = true,
    attempt = snagAttempt,
  })
  mod.content.items:register("SNAG_BALL", {
    id = "SNAG_BALL", name = "SNAG BALL", price = 10000,
    tossable = true, ball = "SNAG_BALL",
    description = "Steals a POKeMON.\nNormal catch rate.",
  })
  require("src.inventory.ItemEffects").BALLS["SNAG_BALL"] = true

  ----------------------------------------------------------------------
  -- 2. Let SNAG_BALL be thrown at a trainer's Pokemon, and make the
  --    quest's own Meowth shiny on the way in.
  --
  --    Confirmed from src/battle/BattleState.lua: throwBall(ball)
  --    gates on self.kind ~= "wild"; this patches it to run the
  --    engine's own wild-catch body (catchAttempt, ballChain,
  --    storeCaughtMon, ...) verbatim for SNAG_BALL against a trainer,
  --    just without that outer check. self.oppClass is set directly
  --    on the battle instance by BOTH BattleState.newTrainer call
  --    sites (the scripted start_battle command AND normal sight-
  --    triggered engagement), confirmed from source -- it's reliable
  --    everywhere. An earlier draft instead tracked the trainer via
  --    the world.trainer_engaged event, which turned out to fire ONLY
  --    from the sight-triggered path
  --    (src/world/OverworldController.lua) and never from
  --    Commands.start_battle -- which is exactly how this quest's own
  --    grunt fight is started, so the shiny check never once fired.
  --    The quest MEOWTH's shiny DVs are applied when the battle is
  --    CREATED (see the newTrainer wrap in install() below), not at
  --    catch time -- an earlier version set them only as the ball
  --    landed, so the mon fought the whole battle in its normal colours
  --    and only turned shiny once caught. The DVs satisfy
  --    src/pokemon/Stats.lua's real Stats.isShiny check, which is
  --    engine-native and not something the Shiny Pokemon mod owns. If
  --    that mod (id SHINY_POKEMON) is installed, its own
  --    exports.makeShinyDVs is used instead so its visuals recognize
  --    the mon the same way they would any other shiny; if it's not
  --    installed, the Pokemon is still genuinely shiny by data, just
  --    undecorated.
  --
  --    CROSS-AUTHOR BOUNDARY (revised 0.14.8). SHINY_POKEMON is another
  --    author's mod, so ownership cannot be negotiated the way it can
  --    between this project's own mods -- there is no shared exports.owns
  --    to declare, and their internals may change in any release. The
  --    line that matters is not "engine field vs their field", which is
  --    what 0.14.6 got wrong; it is INPUT CONTRACT vs INTERNAL STATE:
  --
  --      write  mon.dvs / mon.stats / mon.hp -- engine-native truth
  --      write  mon.shiny -- their detector reads it off arbitrary mons,
  --             so it is how a mod declares "this one is shiny"
  --      call   exports.makeShinyDVs -- their published API
  --      NEVER  battler.shiny, battler._shinySpriteApplied -- battler-
  --             scoped internals only their own code writes
  --
  --    0.14.6 dropped mon.shiny on the theory that anything not
  --    engine-native was off limits, and the quest MEOWTH lost its
  --    colours on device. Restored in 0.14.8. Same posture as with
  --    pokeball_colors, where this mod registers into exports.colors --
  --    a table that mod exposes for the purpose -- rather than writing
  --    its records directly.
  ----------------------------------------------------------------------
  local function shinyDVs()
    local shinyMod = mod.find("SHINY_POKEMON")
    if shinyMod and shinyMod.exports and shinyMod.exports.makeShinyDVs then
      local ok, dvs = pcall(shinyMod.exports.makeShinyDVs, love.math and love.math.random or math.random)
      if ok and dvs then return dvs end
    end
    -- fallback: engine-native shiny per src/pokemon/Stats.lua's
    -- isShiny (defense/speed/special == 10, attack in a fixed set)
    return { hp = 10, attack = 2, defense = 10, speed = 10, special = 10 }
  end

  local function install(game, deps)
    deps = deps or {}
    local BattleState = deps.battleState or require("src.battle.BattleState")
    local Runtime = deps.runtime or require("src.mods.Runtime")
    local Strings = deps.strings or require("src.core.Strings")
    local Stats = deps.stats or require("src.pokemon.Stats")

    -- HOT-RELOAD SAFETY (0.9.4). This used to guard with a plain
    -- `if BattleState._snagQuestWrapped then return end` sentinel, which
    -- was wrong in a way that silently ate mod updates: the sentinel
    -- lives on the ENGINE MODULE TABLE, and Lua's module cache persists
    -- for the whole game process. Reloading or re-enabling the mod
    -- without fully restarting the game meant install() saw the sentinel
    -- left by the PREVIOUS version, returned immediately, and left that
    -- previous version's wrapped functions live -- so a freshly-updated
    -- mod appeared to change nothing at all.
    --
    -- Instead: stash the true originals once, then always rebuild the
    -- wrappers from those originals. Re-running install() now replaces
    -- the previous wrapper rather than skipping (no stacking, since we
    -- never wrap a wrapper) and a mod update takes effect without a
    -- restart.
    BattleState._snagQuestOriginals = BattleState._snagQuestOriginals or {
      throwBall = BattleState.throwBall,
      newTrainer = BattleState.newTrainer,
    }
    local originals = BattleState._snagQuestOriginals
    BattleState._snagQuestWrapped = mod.exports.version

    -- Make the quest grunt's MEOWTH shiny for the WHOLE battle, not
    -- just at the moment it's caught.
    --
    -- Confirmed from src/battle/BattleState.lua's newTrainer: it builds
    -- self.enemyParty by running Pokemon.new per slot and then
    -- OVERWRITING each mon's dvs with the fixed trainerDvs constant
    -- (recomputing stats and hp from it), and only after that does
    -- self.enemy = makeBattler(..., self.enemyParty[1], ...). So the
    -- DVs have to be replaced after newTrainer has finished, not via
    -- the trainer.party hook -- that hook fires earlier (on the party
    -- DEFINITION, before any mon exists) and its work would just be
    -- overwritten by the trainerDvs assignment.
    --
    -- makeBattler holds a reference to the same mon table rather than
    -- copying it, so patching the mon here is visible through
    -- battle.enemy.mon too -- which is what the sprite/palette code
    -- reads. This runs synchronously inside the newTrainer call, before
    -- the battle has drawn a single frame.
    local vanillaNewTrainer = originals.newTrainer
    -- 0.17.32 (confirmed): the engine takes a fourth
    -- argument (BattleState.newTrainer(game, oppClass, partyIndex, opts),
    -- src/battle/BattleState.lua), which this wrap dropped, so every trainer
    -- battle that passed playerPartyIndices lost them while Snag was loaded.
    BattleState.newTrainer = function(g, oppClass, partyIndex, ...)
      local battle = vanillaNewTrainer(g, oppClass, partyIndex, ...)
      if oppClass == TRAINER_CLASS and battle and battle.enemyParty then
        for _, mon in ipairs(battle.enemyParty) do
          if mon.species == "MEOWTH" then
            mon.dvs = shinyDVs()
            mon.stats = Stats.calc(g.data.pokemon[mon.species], mon.level, mon.dvs)
            mon.hp = mon.stats.hp
            -- mon.shiny is the Shiny Pokemon mod's INPUT MARKER, and this
            -- mod is expected to set it. Restored in 0.14.8 after 0.14.6
            -- removed it and the quest MEOWTH lost its colours on device
            -- (the name marker still drew, so detection was fine; the
            -- recolour bake was not happening).
            --
            -- 0.14.6's reasoning was half right and the conclusion was
            -- wrong. `mon.shiny` is genuinely not an engine field --
            -- nothing in src/ or data/ reads or writes it, and the
            -- engine's own truth is Stats.isShiny(mon.dvs), which the
            -- DVs above already satisfy. But "not an engine field" does
            -- not make it private to that mod. Their detector READS it
            -- off arbitrary Pokemon:
            --     isShinyMon(mon) = mon.shiny or Stats.isShiny(mon.dvs)
            -- A field another mod reads as input is part of its input
            -- contract, not its internal state -- so setting it is how a
            -- mod is supposed to say "this one is shiny", and it is the
            -- documented integration point for exactly this.
            --
            -- The fields that ARE theirs alone stay untouched:
            -- battler.shiny and battler._shinySpriteApplied, both
            -- underscore/battler-scoped and written only by their own
            -- ensureShinyBattler. This mod never writes those, and the
            -- 0.14.6 note about not patching around their missing
            -- newTrainer path still stands.
            --
            -- Verified against SHINY_POKEMON 1.0.8.
            mon.shiny = true
          end
        end
      end
      return battle
    end

    local vanillaThrowBall = originals.throwBall
    BattleState.throwBall = function(self, ball)
      if not (ball == "SNAG_BALL" and self.kind == "trainer") then
        return vanillaThrowBall(self, ball)
      end
      -- Snag guard (contract `snag-guard`; see the Gold arm).  The enemy
      -- battler's `.mon` is the party table itself (makeBattler stores
      -- `mon = mon`, src/battle/BattleState.lua), so a writer's mark on its
      -- party row is visible here.  Vanilla throwBall at a trainer IS the
      -- block.  BagMenu already removed the ball before calling throwBall
      -- (src/ui/BagMenu.lua `consume` then `battle:throwBall`), so the
      -- refund puts that one back.
      local guarded = self.enemy and self.enemy.mon
      if guarded and guarded.snagGuard then
        local result = vanillaThrowBall(self, ball)
        local save = self.game and self.game.save
        if save and self.data then
          require("src.inventory.Bag").add(save, ball, 1, self.data)
        end
        return result
      end
      -- verbatim copy of BattleState:throwBall's wild-catch body,
      -- reached without the self.kind == "wild" check
      self:sayAuto(self:romText("_ItemUseText001", "%s used\n%s!",
        self.game.save.player.name, self.data.items[ball].name))
      self:act(function()
        require("src.core.Sound").play(self.data, "Ball_Toss")
        if self.ghost or self.noCatch then
          self:animNext(self:tossAnimFor(ball), true, nil, ball)
          self:sayNext(Strings("It dodged the\nthrown BALL!"))
          self:sayNext(Strings("This POKéMON\ncan't be caught!"))
          self:act(function()
            self:executeAction(self.enemy, self.player, self:enemyAction())
          end)
          self:queueResidual(self.player, self.enemy)
          self:act(function() self:endOfTurn() end)
          return
        end
        self.lastBall = ball
        local caught, shakes = self:catchAttempt(ball)
        -- Guaranteed catch, but ONLY for the intro quest's Meowth.
        -- Scoped to this mod's own trainer class (OPP_SNAG_QUEST_
        -- PICNICKER), which nothing else in the game or this mod ever
        -- uses, plus a species check -- so no ordinary snag anywhere
        -- else is affected. `true, 3` is exactly what the engine's own
        -- guaranteed-catch path returns (Catching.lua's autoCatch
        -- branch and both of stockAttempt's success returns), so the
        -- ball animation plays the normal three-wobble catch rather
        -- than anything special-cased.
        if self.oppClass == TRAINER_CLASS and self.enemy.mon.species == "MEOWTH" then
          caught, shakes = true, 3
        end
        Runtime.emit("battle.ball_thrown", {
          battle = self, ball = ball, caught = caught, shakes = shakes,
        })
        self.nextInsert = (self.nextInsert or 0) + 1
        table.insert(self.queue, self.nextInsert, { wait = 20 })
        self:ballChain(self:tossAnimFor(ball), caught, shakes, ball)
        if caught then
          -- (the quest MEOWTH's shiny DVs are set at battle creation
          -- in the newTrainer wrap above, so they're already on the mon
          -- being caught here -- nothing to do at catch time)
          self.enemy.mon.snagged = true
          self.enemy.mon.snagFrom = self.oppClass
          self.enemy.mon.snagLevel = self.enemy.mon.level
          -- A persistent marker, not just an event-time signal. Ball ==
          -- SNAG_BALL on the pokemon.caught event (emitted by
          -- storeCaughtMon below) is enough for another mod to react
          -- to a snag AS IT HAPPENS, but storeCaughtMon's own stampOT
          -- call immediately overwrites OT with the player -- so a
          -- snagged mon becomes data-identical to a wild catch the
          -- moment the battle ends, with no way to identify it again
          -- later (a save reload, a trade, a ribbon page opened
          -- afterward). Party.add/Boxes.deposit (confirmed from
          -- src/pokemon/Party.lua and src/pokemon/Boxes.lua) both just
          -- table.insert the same mon reference, no copy, so this
          -- field rides along into the party/box exactly as set here,
          -- for the life of the Pokemon.
          self:actNext(function()
            require("src.core.Sound").play(self.data, "Caught_Mon")
          end)
          -- 0.17.32: the engine's own catch line
          -- (BattleState:caughtText, _ItemUseBallText05), whose third line
          -- waits for A (\v); the private copy used \n and scrolled
          -- "caught!" past before it could be read. Same words.
          self:sayNext(self:caughtText())
          self:act(function()
            self:storeCaughtMon()
            -- storeCaughtMon (confirmed from src/battle/BattleState.lua)
            -- always ends the battle -- correct for a wild encounter,
            -- where there's only ever one mon, but wrong for snagging
            -- ONE of a trainer's several: the fight should continue with
            -- their next living Pokemon, exactly like a normal faint
            -- does. self:onFaint(battler) is the real, only entry point
            -- into that path (confirmed from source: every faint goes
            -- through it, and it does its own setup -- fainted/
            -- faintQueued flags, the battle.fainted event, faint sound/
            -- slide queueing -- before its own tail end calls
            -- self:enemyMonFainted() for a non-player battler). Calling
            -- enemyMonFainted() directly, skipping that setup, crashed
            -- when the trainer tried to switch: this fix routes through
            -- onFaint properly instead. storeCaughtMon's own battle-
            -- ending flags are cleared first so onFaint's own eventual
            -- result/afterQueue decision is the one that sticks. The
            -- caught mon is pulled out of self.enemyParty by reference
            -- first so the next-mon scan can't pick the same mon back
            -- up (it's still sitting in the player's own party at this
            -- point, at full HP -- reusing that same table object as
            -- the enemy's "fainted" mon would zero the player's copy
            -- too, so it's removed from the roster instead of zeroed).
            if self.kind == "trainer" then
              for i, mon in ipairs(self.enemyParty) do
                if mon == self.enemy.mon then
                  table.remove(self.enemyParty, i)
                  break
                end
              end
              if not continueBattleAfterSnag() then
                -- Stable path: end the fight as a proper win rather
                -- than storeCaughtMon's own "caught" ending. The
                -- Pokemon is already in the party/box by now, and a
                -- "win" result routes through the normal victory
                -- sequence the overworld expects from a trainer
                -- battle (money, defeat text, endBattleText) instead
                -- of a wild-catch ending a trainer fight never
                -- normally produces.
                self.result = "win"
                self.afterQueue = "finish"
                return
              end
              -- storeCaughtMon set result="caught"/afterQueue="finish"
              -- to end the battle; both are cleared so the faint path's
              -- own decision is the one that sticks. afterQueue must
              -- become "menu", NOT nil: enemyMonFainted's switch exit
              -- returns early without setting it (the normal caller,
              -- endOfTurn, has already done so), while its victory exit
              -- sets "finish" itself -- so nil left the queue draining
              -- into neither branch. That fix was correct as far as it
              -- went, but did not resolve the freeze on its own.
              self.result = nil
              self.afterQueue = "menu"
              -- THE STRUCTURAL FIX (0.7.1), from live testing that
              -- finally isolated the freeze: it only happens when a
              -- player mon LEVELS UP from the snag, and even without a
              -- level-up the replacement mon comes out with no sprite.
              -- Root cause: in a real faint the enemy mon's hp is 0 by
              -- the time the faint pipeline runs, and everything
              -- downstream (the faint anim chain, the send-out grow-in,
              -- awardExp's level-up HUD rows) is built on that. Our
              -- caught mon still had FULL hp -- and worse, it's the
              -- same table now sitting in the player's party, so the
              -- pipeline was reading (and risking writes to) the
              -- player's own new Pokemon. Swapping the enemy battler's
              -- mon for a shallow CLONE with hp = 0 makes the pipeline
              -- see exactly what a real faint looks like, and fully
              -- decouples the player's copy from everything the rest
              -- of the battle does.
              local caughtMon = self.enemy.mon
              local ghost = {}
              for k, v in pairs(caughtMon) do ghost[k] = v end
              ghost.hp = 0
              self.enemy.mon = ghost
              if self.enemy.shownHP ~= nil then self.enemy.shownHP = 0 end
              -- Seamlessness: onFaint emits a "<mon> fainted!" line,
              -- which is wrong for a capture. That row is queued
              -- synchronously inside onFaint via self:sayNext, so
              -- swapping sayNext just for the duration of that call
              -- drops exactly that one message and nothing else.
              local realSayNext = self.sayNext
              rawset(self, "sayNext", function(selfRef, text)
                if type(text) == "string" and text:find("fainted!", 1, true) then
                  return
                end
                return realSayNext(selfRef, text)
              end)
              local ok, err = pcall(function() self:onFaint(self.enemy) end)
              -- THE SPRITE FIX (0.7.2): the catch animation hides the
              -- enemy pic (ballChain -> SE_HIDE_ENEMY_MON_PIC sets
              -- self.enemyHidden = true; the draw at the bottom of
              -- BattleState.lua renders the enemy only when NOT
              -- enemyHidden). A wild catch ends the battle right there,
              -- so vanilla never needs to clear it -- and a faint never
              -- sets it, which is why faint-switches always rendered
              -- fine. Queue the unhide as a row of our own: rows queued
              -- here land AFTER everything onFaint just queued, so it
              -- runs once the new mon's send-out has begun -- and as a
              -- bonus, the ghost's queued faint slide plays while the
              -- pic is still hidden, so there's no weird visual of the
              -- just-caught mon sliding away.
              if ok then
                self:act(function() self.enemyHidden = false end)
              end
              -- restore by REMOVING the instance-level override so the
              -- class method on the metatable takes over again, rather
              -- than leaving a permanent instance copy of it behind
              rawset(self, "sayNext", nil)
              if not ok then
                -- never let a cosmetic wrapper strand the battle: if
                -- anything above threw, fall back to ending the fight
                -- cleanly rather than idling in "messages" forever
                mod.log:warn("snag_quest: faint handoff failed (%s); ending battle",
                  tostring(err))
                self.result = "win"
                self.afterQueue = "finish"
              end
            end
          end)
        else
          self:sayNext(self:ballMissMessage(shakes))
          self:act(function()
            self:executeAction(self.enemy, self.player, self:enemyAction())
          end)
          self:queueResidual(self.player, self.enemy)
          self:act(function() self:endOfTurn() end)
        end
      end)
    end
  end
  mod.events:on("game.ready", function(payload)
    if payload and payload.game then install(payload.game) end
  end)

  ----------------------------------------------------------------------
  -- 3. Sell Snag Balls in marts, once the quest is done and the
  --    "Sell Snag Balls in marts" option is on (default ON).
  --
  --    Confirmed pattern from Custom Pokeballs' own shipped source:
  --    a mart's stock is a plain array of item ids read off
  --    Data:textEntry(mapLabel, textConst).mart, and
  --    mod.content.text_pointers:patch(mapId, { [const] = { mart =
  --    { __append = ids } } }) is how a mod normally extends a shelf.
  --    That's a static, always-on append, though -- there's no
  --    per-save condition built into it. To gate this on quest
  --    completion and the option toggle, this wraps Data:textEntry
  --    itself (the plain lookup function every mart-opening code path
  --    calls, confirmed from src/core/Data.lua and both of its real
  --    callers in src/world/OverworldController.lua and
  --    src/script/Commands.lua) and appends SNAG_BALL to a COPY of the
  --    entry only when the condition holds -- the underlying data
  --    table is never mutated, so this is fully reversible if the
  --    option gets turned back off mid-save.
  --
  --    SNAG_BALL_MARTS is the exact same mart list Custom Pokeballs
  --    stocks GREAT_BALL/ULTRA_BALL at -- "the same rules as custom
  --    balls" the way Snag Balls were asked to follow.
  ----------------------------------------------------------------------
  local SNAG_BALL_MARTS = {
    CeladonMart2F = { "TEXT_CELADONMART2F_CLERK1" },
    LavenderMart = { "TEXT_LAVENDERMART_CLERK" },
    SaffronMart = { "TEXT_SAFFRONMART_CLERK" },
    FuchsiaMart = { "TEXT_FUCHSIAMART_CLERK" },
    CinnabarMart = { "TEXT_CINNABARMART_CLERK" },
    IndigoPlateauLobby = { "TEXT_INDIGOPLATEAULOBBY_CLERK" },
  }

  local currentGameRef = nil
  mod.events:on("game.ready", function(payload)
    if payload and payload.game then currentGameRef = payload.game end
  end)

  local function sellSnagBallsUnlocked()
    return currentGameRef ~= nil
      and martsEnabled()
      and hasFlag(currentGameRef, FLAG_DONE)
  end

  do
    local Data = require("src.core.Data")
    -- 0.17.32 (both reviews; a hard rule): stash the
    -- original once and rewrap every load, never an "already wrapped"
    -- sentinel, which kept the FIRST load's closures (options, game
    -- reference) live after a reload.
    Data._snagQuestMartOriginals = Data._snagQuestMartOriginals
      or { textEntry = Data.textEntry }
    do
      local vanillaTextEntry = Data._snagQuestMartOriginals.textEntry
      Data.textEntry = function(self, mapLabel, textConst)
        local entry = vanillaTextEntry(self, mapLabel, textConst)
        local consts = SNAG_BALL_MARTS[mapLabel]
        if entry and entry.mart and consts then
          local matches = false
          for _, c in ipairs(consts) do
            if c == textConst then matches = true break end
          end
          if matches and sellSnagBallsUnlocked() then
            local copy = {}
            for k, v in pairs(entry) do copy[k] = v end
            local martCopy, stocked = {}, false
            for i, id in ipairs(entry.mart) do
              martCopy[i] = id
              if id == "SNAG_BALL" then stocked = true end
            end
            -- 0.17.40: order-proof -- if another mod (e.g.
            -- Pokeball Colors' DEV all-balls list) already put SNAG BALL on
            -- this shelf, it is not listed twice.
            if not stocked then martCopy[#martCopy + 1] = "SNAG_BALL" end
            copy.mart = martCopy
            return copy
          end
        end
        return entry
      end
    end
  end

  ----------------------------------------------------------------------
  -- 3b. The fence: the Game Corner gambler who buys snagged Pokemon
  --     for Snag Balls. Vendor NPC is the real
  --     TEXT_GAMECORNER_MIDDLE_AGED_MAN2 (map GAME_CORNER, both
  --     confirmed from data/scripts/flavor/game_corner.lua +
  --     story3.lua) -- canonically the gambler whose whole vanilla
  --     line is "Darn! I need more coins for the POKeMON I want!", so
  --     a man that desperate for a Pokemon fencing yours is barely
  --     even a retcon. His vanilla 20-coins handout is preserved via
  --     base_talk until the Meowth quest is done.
  --
  --     Payout (deliberately conservative, hard cap 5):
  --       1 base
  --       +1 level >= 25, +1 more level >= 45  (snagLevel, i.e. the
  --          level it was STOLEN at -- training it up after the fact
  --          doesn't raise the price)
  --       +1 rare species (catchRate <= 45; field name confirmed from
  --          src/battle/Catching.lua's targetDef.catchRate)
  --       +1 VIP provenance (snagFrom is the rival, a gym leader, the
  --          Elite Four, or Giovanni; class ids confirmed from
  --          data/scripts/victories.lua / ai_classes.lua)
  ----------------------------------------------------------------------
  local VIP_CLASSES = {
    OPP_RIVAL1 = true, OPP_RIVAL2 = true, OPP_RIVAL3 = true,
    OPP_BROCK = true, OPP_MISTY = true, OPP_LT_SURGE = true,
    OPP_ERIKA = true, OPP_KOGA = true, OPP_SABRINA = true,
    OPP_BLAINE = true, OPP_GIOVANNI = true,
    OPP_LORELEI = true, OPP_BRUNO = true, OPP_AGATHA = true,
    OPP_LANCE = true,
  }

  local function snagPayout(game, mon)
    return computeSnagPayout(game, mon, VIP_CLASSES)
  end

  -- 0.17.28. Gen 1 has no eggs and no held items, so
  -- "another healthy POKEMON" is HP alone. Kept on mod.exports (private,
  -- underscore) rather than a new local: this function is at Lua's
  -- 200-local limit.
  mod.exports._healthyBesidesGen1 = function(party, mon)
    for _, other in ipairs(party or {}) do
      if other ~= mon and type(other) == "table"
          and (tonumber(other.hp) or 0) > 0 then
        return true
      end
    end
    return false
  end

  mod.content.commands:register("snag_quest:sell_snagged", {
    foreground = true,
    fn = function(ctx)
      local Screens = require("src.ui.Screens")
      local Commands = require("src.script.Commands")
      local party = ctx.save and ctx.save.party
      local runner = ctx.runner

      -- never let the fence empty the party
      if type(party) ~= "table" or #party < 2 then
        ctx.lastCheck = false
        return
      end

      local picked
      Screens.push(ctx.game, "PartyMenu", {
        pickOnly = true,
        onCancel = function() runner:resume() end,
        onSwitch = function(mon) picked = mon; runner:resume() end,
      })
      runner:yield()

      if not picked or picked.snagged ~= true then
        ctx.lastCheck = false
        return
      end

      local n = snagPayout(ctx.game, picked)
      -- 0.17.32: an empty nickname printed a blank name.
      local name = (picked.nickname ~= nil and picked.nickname ~= "" and picked.nickname)
        or ctx.game.data.pokemon[picked.species].name
      Commands.ask(ctx, string.format(
        "Heh... that\n%s.\fHot goods, right?\nI can\vtell. For that\vone:\v%d SNAG\vBALL%s.\fDeal?",
        name, n, n == 1 and "" or "s"))
      if not ctx.lastCheck then
        return
      end

      local slot
      for i, mon in ipairs(party) do
        if mon == picked then slot = i break end
      end
      -- 0.17.28: another POKEMON with HP must stay behind;
      -- the size guard above counted a fainted one.
      if not slot or not mod.exports._healthyBesidesGen1(party, picked) then
        ctx.lastCheck = false
        return
      end
      -- Pay FIRST, then remove. Commands.give_item
      -- (src/script/Commands.lua) returns math.huge when Bag.add refuses --
      -- a full pocket for a new item, or a stack that would pass 99
      -- (src/inventory/Bag.lua) -- and shows its own "You can't carry any
      -- more items!" box before returning. Removing first meant a full bag
      -- cost the player the Pokemon, paid nothing, and still reported the
      -- sale as done. Mirrors runFenceSale on Gen 2. The false path falls
      -- through fenceRows to spec.refuse, so no new line is needed.
      if Commands.give_item(ctx, "SNAG_BALL", n, false) then
        ctx.lastCheck = false
        return
      end
      table.remove(party, slot)
      ctx.lastCheck = true
    end,
  })

  ----------------------------------------------------------------------
  -- The merchant system. Every fence shares one script shape; a town
  -- only supplies its own map, text constant(s), badge gate and lines.
  --
  -- Badge gate: badges live in the save inventory keyed by badge id
  -- (confirmed from src/inventory/Badges.lua -- Badges.itemFor(entry)
  -- is entry.item or entry.id, and Badges.count reads
  -- save.inventory[thatKey]), so a specific badge is a plain inventory
  -- lookup. nil badge = no badge requirement.
  --
  -- Every merchant also requires the Meowth quest to be done: before
  -- that the player has no Snag Balls, no snagged Pokemon, and no
  -- reason to know the word "snag" -- so pre-quest they just say their
  -- ordinary vanilla line via base_talk, same as pre-badge.
  ----------------------------------------------------------------------
  -- 0.14.1: test the badge by TRUTHINESS, not `> 0`.
  --
  -- This used to read `(inv[badgeId] or 0) > 0`, which assumes the stored
  -- value is a number. Every badge test in the engine instead just checks
  -- whether the key is set -- Badges.count (src/inventory/Badges.lua),
  -- the gate guard at OverworldController:1561, the gym statue at :2067,
  -- data/scripts/flavor/viridian_city.lua. This mod was the only place
  -- comparing numerically.
  --
  -- If the value is anything non-numeric, `value > 0` raises "attempt to
  -- compare <type> with number". The script runner catches that, the talk
  -- aborts before its first text row, and the NPC turns to face the player
  -- and says nothing -- reported on device against 0.14.0 for BOTH
  -- badge-gated fences (PEWTER, VERMILION) while both ungated ones
  -- (CELADON, the recruiter) were fine. That split is exactly this row:
  -- it is the only command the failing scripts run that the working ones
  -- don't.
  --
  -- Truthiness matches the engine everywhere and removes the throw site
  -- whatever the stored value turns out to be.
  mod.content.commands:register("snag_quest:check_badge", function(ctx, badgeId)
    local inv = ctx.save and ctx.save.inventory
    ctx.lastCheck = (inv and inv[badgeId]) and true or false
  end)

  -- Fences answer to BOTH the quest gate and the "Get new Snag Balls"
  -- source setting -- the questline's own dialogue deliberately does not, so
  -- setting sources to MART never breaks the questline itself.
  mod.content.commands:register("snag_quest:check_fence_open", function(ctx)
    ctx.lastCheck = questDoneForReal(ctx.game) and fencesEnabled()
  end)

  -- Concatenate row chunks into one flat script. Used to splice fenceRows
  -- into a script that also has other branches (the recruiter's).
  local function concatRows(...)
    local out = {}
    for _, chunk in ipairs({ ... }) do
      for _, row in ipairs(chunk) do out[#out + 1] = row end
    end
    return out
  end

  -- The transaction itself, as script rows: offer, pick, pay or decline.
  --
  -- Factored out of registerMerchant in 0.14.0 so the Nugget Bridge
  -- recruiter can be a fence too. He CANNOT go through registerMerchant:
  -- he already owns a talk entry for his own text constant (the whole
  -- questline), and two contributions for one map+constant do not merge
  -- -- buildView takes a single winner per TEXT constant
  -- (src/script/MapScripts.lua) and drops the loser silently. So the
  -- rows are shared instead of the registration, and his questline
  -- script splices them into its own post-quest branch.
  --
  -- `tag` suffixes the labels so two copies can coexist in one script:
  -- ScriptRunner.validate rejects a duplicate label outright, and
  -- scanLabels would otherwise resolve every jump to the first copy.
  --
  -- spec = { intro, refuse, sold }
  local function fenceRows(spec, tag)
    local soldLabel = "snagsold_" .. tag
    local doneLabel = "snagdone_" .. tag
    return {
      { "show_text", spec.intro },
      { "snag_quest:sell_snagged" },
      { "jump_if_true", soldLabel },
      -- covers cancel / refusal / non-snagged pick / would-empty-the-
      -- party alike with one catch-all line
      { "show_text", spec.refuse },
      { "jump", doneLabel },

      { "label", soldLabel },
      { "show_text", spec.sold },

      { "label", doneLabel },
    }
  end

  -- spec = { map, texts = { ... }, badge = "BOULDERBADGE" or nil,
  --          intro, refuse, sold, fallback }
  local function registerMerchant(spec)
    local talk = {}
    for _, textConst in ipairs(spec.texts) do
      local rows = {
        { "snag_quest:check_fence_open" },
        { "jump_if_false", "base" },
      }
      if spec.badge then
        rows[#rows + 1] = { "snag_quest:check_badge", spec.badge }
        rows[#rows + 1] = { "jump_if_false", "base" }
      end
      for _, row in ipairs(fenceRows(spec, "merchant")) do
        rows[#rows + 1] = row
      end
      local tail = {
        { "jump", "end" },

        { "label", "base" },
        -- A vanilla NPC falls back to its own original dialogue. A
        -- mod-spawned NPC has no vanilla line to fall back TO -- so
        -- spec.fallback supplies one, otherwise base_talk would find
        -- nothing and the NPC would just turn and say nothing (the
        -- classic swallowed-script-error signature, but for a benign
        -- reason).
        spec.fallback
          and { "show_text", spec.fallback }
          or  { "snag_quest:base_talk", spec.map, textConst },
        { "label", "end" },
      }
      for _, row in ipairs(tail) do rows[#rows + 1] = row end
      talk[textConst] = rows
    end
    mod.content.map_scripts:register(spec.map, { talk = talk, priority = 500 })
  end

  -- CELADON -- the Game Corner gambler.
  --
  -- Two text constants for one physical NPC: this coin-giver has a
  -- DIFFERENT internal name depending on which base game the data was
  -- built from -- confirmed straight from
  -- data/scripts/flavor/game_corner.lua's own comment: "Yellow keeps
  -- all three giveaways with the same events and amounts but renames
  -- the objects and their text labels: ... CLERK2 ->
  -- MIDDLE_AGED_MAN2 ... The Red/Blue keys above never match [in
  -- Yellow]". Registering only MIDDLE_AGED_MAN2 (Yellow's name) meant
  -- this never fired at all on a Red/Blue save. Both are covered now.
  -- No badge gate: the Game Corner is already deep enough in.
  --
  -- VOICE (0.14.0): the fences are deliberately NOT one organization.
  -- The sailor and the Nugget Bridge recruiter are TEAM ROCKET; the
  -- gambler and the Pewter man are independents who happen to buy stolen
  -- goods. The opener below says so out loud -- he clocks who you work
  -- for and makes a point of not working for them -- so the black market
  -- reads wider than one gang and Rocket membership isn't the only
  -- reason anyone deals with you.
  registerMerchant({
    map = "GAME_CORNER",
    texts = { "TEXT_GAMECORNER_MIDDLE_AGED_MAN2", "TEXT_GAMECORNER_CLERK2" },
    badge = nil,
    intro = "Heh. I know that\nlook.\fROCKET's new\nerrand runner.\fRelax -- I don't\nwork for them.\vI just like what\vfalls off their\vtrucks.\fGot something\nfor me?",
    refuse = "No deal? Fine,\nfine.\fBut only POKeMON\nwith...\va certain history.\vYou know the kind.",
    sold = "Heh heh...\npleasure\vdoing business.\fBring me more like\nthat\vand we'll talk\vagain.",
  })

  -- PEWTER -- the man who explains that traded Pokemon disobey without
  -- badges. Map and text constant read off the RUNNING game with the
  -- NPC Inspector dev tool rather than guessed:
  -- PEWTER_NIDORAN_HOUSE / TEXT_PEWTERNIDORANHOUSE_MIDDLE_AGED_MAN.
  -- (He shares the Nidoran's house; the engine's own flavor script for
  -- that map defines only TEXT_PEWTERNIDORANHOUSE_NIDORAN, so this NPC
  -- is unscripted in the base game and nothing is being overridden.)
  -- Gated on the BOULDERBADGE so he stays vanilla until Brock is beaten.
  --
  -- YELLOW: verified. The NPC Inspector was run on a real Yellow save
  -- and reported the SAME map id and text constant as Red, so one
  -- entry covers both. Worth noting for future merchants: the Yellow
  -- object renames are per-map (the Game Corner coin-giver is renamed;
  -- this NPC and TEXT_VIRIDIANCITY_GIRL are not), so a rename must be
  -- checked per NPC rather than assumed either way.
  --
  -- VOICE (0.14.0): rewritten to make him the mod's blunt collector
  -- rather than a criminal -- indifference, not villainy. He is the
  -- best-matched NPC in the mod precisely because his VANILLA line is
  -- about traded Pokemon disobeying without badges, and this mod's whole
  -- premise is the direct answer to it; the intro now states that
  -- contradiction and says he wants specimens, not accomplices. Like the
  -- gambler he is an independent, not TEAM ROCKET -- hence the opening
  -- disclaimer about who you run with.
  registerMerchant({
    map = "PEWTER_NIDORAN_HOUSE",
    texts = { "TEXT_PEWTERNIDORANHOUSE_MIDDLE_AGED_MAN" },
    badge = "BOULDERBADGE",
    intro = "I don't care who\nyou run with.\vI care about the\vPOKeMON.\fA traded one won't\nobey without\vBADGES.\fA stolen one obeys\nanybody.\vThat shouldn't be\vtrue.\fI'd like more of\nthem to study.",
    refuse = "No? Suit yourself.\fThe offer stands,\nif\vyou come by\vsomething\vwith an\vinteresting\vpast.",
    sold = "Fascinating. No\nBADGES,\vno hesitation.\fBring me another\nand\vI'll pay the same.",
  })

  ----------------------------------------------------------------------
  -- VERMILION -- the sailor guarding the S.S. ANNE gangway (0.14.0).
  --
  -- Both of the risky details here were checked against the engine
  -- source before this was written, not assumed:
  --
  -- 1. data/scripts/story.lua's M.VERMILION_CITY gives this sailor BOTH
  --    a `talk` entry AND an `onStep` trigger, and the onStep is the one
  --    that matters for boarding: standing on cell (18,30) facing down
  --    runs the S.S. TICKET check and walks the player back up without
  --    one. That hook is a separate key on the same contribution and is
  --    NOT touched by registering a talk -- MapScripts merges talk per
  --    TEXT constant and chains onStep independently
  --    (src/script/MapScripts.lua buildView), so taking over the talk
  --    path leaves boarding the ship exactly as it was.
  -- 2. The engine's own comment on that block reads "The sailor himself
  --    never hides" -- confirmed still true in the source in this repo.
  --    He persists after the ship departs, which is the whole reason he
  --    can be a permanent fence rather than a window that closes.
  --
  -- His base talk is a ROW LIST, not a Lua handler -- which is what
  -- forced the base_talk fix further down this file. Before the
  -- pre-badge path would have thrown on calling a table.
  --
  -- THUNDERBADGE-gated (badge id confirmed from data/scripts/gyms.lua
  -- and victories.lua). That gate also orders the fiction for free: the
  -- badge is behind LT.SURGE, LT.SURGE is behind the S.S. ANNE, so by
  -- the time he starts buying, the ship has sailed and his vanilla
  -- ticket dialogue has nothing left to do anyway.
  --
  -- YELLOW: verified (0.14.3). Checked against the engine's own symbol
  -- tables, tools/rom_manifest.json and tools/rom_manifest_yellow.json:
  -- maps.VERMILION_CITY.objects carries
  -- { name = "VERMILIONCITY_SAILOR1", text = "TEXT_VERMILIONCITY_SAILOR1" }
  -- in BOTH, so this NPC is not one of Yellow's per-map renames and one
  -- entry covers both versions. (The same pass re-confirmed the Route 24
  -- recruiter and the Pewter man as identical, and the Game Corner
  -- coin-giver as genuinely renamed -- which is why that one alone
  -- registers two constants.)
  --
  -- VOICE: Rocket, like the recruiter -- a dock hand who moves cargo and
  -- has stopped counting it. Deliberately a different register from the
  -- two independents above.
  ----------------------------------------------------------------------
  registerMerchant({
    map = "VERMILION_CITY",
    texts = { "TEXT_VERMILIONCITY_SAILOR1" },
    badge = "THUNDERBADGE",
    intro = "So you're the new\none.\fWord came down the\ndocks before you\vdid.\fForty crates on\nthe manifest.\vI counted\vthirty-eight.\fThat's how this\nworks. You stop\vcounting.\fGot something\naboard nobody\vlogged?",
    refuse = "Then don't waste\nmy shift, rookie.\fCome back when\nyou're carrying\vsomething without\vpaperwork.",
    sold = "No name, no\ntrainer, no\vquestions.\fManifest says it\nwas never here.\v...Tell your boss\vthe docks are\vstill quiet.",
  })

  ----------------------------------------------------------------------
  -- Sprite probing for the mod's own spawned NPCs.
  --
  -- (0.14.0 removed the Cerulean fence that this helper was first written
  -- for -- see the CHANGELOG. The Route 24 recruiter stand-in below still
  -- spawns, and still needs it.)
  --
  -- An unknown sprite id makes NPC.new assert, and that assert is
  -- SWALLOWED inside an event handler -- the NPC simply never appears,
  -- with no error anywhere. So probe for one that actually exists
  -- instead of hardcoding, and prefer the Rocket look if present.
  local function rocketSprite(game)
    local sprites = game and game.data and game.data.sprites
    if not sprites then return nil end
    local candidates = {
      "SPRITE_ROCKET", "SPRITE_ROCKET_GRUNT", "SPRITE_BLACK_HAIR_BOY_1",
      "SPRITE_GENTLEMAN", "SPRITE_MIDDLE_AGED_MAN",
    }
    for _, id in ipairs(candidates) do
      if sprites[id] then return id end
    end
    -- last resort: any sprite at all, so he's at least visible and
    -- talkable while the right id gets sorted out
    for id in pairs(sprites) do return id end
    return nil
  end

  ----------------------------------------------------------------------
  -- 4. Turn the Meowth in. Confirmed pattern lifted directly from the
  --    engine's own Commands.trade (src/script/Commands.lua): push a
  --    pickOnly PartyMenu, yield the script coroutine, resume on pick
  --    or cancel. Any MEOWTH in the party qualifies, not just a
  --    specifically-tagged one -- if the player already had a
  --    different Meowth, that one works too.
  ----------------------------------------------------------------------
  mod.content.commands:register("snag_quest:turn_in_meowth", {
    foreground = true,
    fn = function(ctx)
      local Screens = require("src.ui.Screens")
      local party = ctx.save.party
      local runner = ctx.runner
      -- Never empty the party (0.15.8). This path had no size guard at all,
      -- unlike the fence beside it -- so handing over a MEOWTH that was the
      -- player's only Pokemon left them with none, which no vanilla script
      -- can do. Checked BEFORE the picker opens, so the player is not asked
      -- to choose and then refused. Gen 1 has no eggs, so a slot count is
      -- the whole question here; the Gold arm counts battlers instead.
      if type(party) ~= "table" or #party < 2 then
        ctx.lastCheck = false
        return
      end
      -- 0.17.28. The reward is a give_item row AFTER this
      -- command, and Commands.give_item halts the script when the bag
      -- refuses (src/script/Commands.lua, the Bag.add guard), so a full bag
      -- took the MEOWTH and paid nothing, with FLAG_DONE never set. Room
      -- for the reward is proven BEFORE the picker opens, by adding the
      -- Balls and taking them straight back out; with no room the engine's
      -- own bag-full text shows and the script ends ("end" halts it,
      -- src/script/ScriptRunner.lua), exactly as give_item itself would.
      -- Nothing is picked and nothing is taken.
      --
      -- 0.17.32 (confirmed): the check now runs AFTER a MEOWTH
      -- is picked -- before the pick it also ended the script for a player
      -- with no MEOWTH, who should be offered the one-Ball rematch -- and it
      -- no longer mutates the bag: add-then-remove could split a stack (98
      -- SNAG BALLs became 94 + 4 in two slots). The bag's three save fields
      -- are copied first and restored exactly after the trial add.
      local Bag = require("src.inventory.Bag")
      local data = ctx.game and ctx.game.data
      local function copy(v)
        if type(v) ~= "table" then return v end
        local out = {}
        for k, x in pairs(v) do out[k] = copy(x) end
        return out
      end
      -- Restored IN PLACE, so anything holding the save's own tables still
      -- holds the right ones.
      local function restore(live, snap)
        if type(live) ~= "table" then return snap end
        for k in pairs(live) do live[k] = nil end
        for k, v in pairs(snap or {}) do live[k] = v end
        return live
      end
      local function roomForReward()
        local save = ctx.save
        local inv, order, stacks = copy(save.inventory), copy(save.bagOrder),
          copy(save.bagStacks)
        -- gift_jingle: exempt (a trial add, undone on the next lines: room check only)
        local ok = Bag.add(save, "SNAG_BALL", QUEST_REWARD_BALLS, data) == true
        save.inventory = restore(save.inventory, inv)
        save.bagOrder = restore(save.bagOrder, order)
        save.bagStacks = restore(save.bagStacks, stacks)
        return ok
      end
      local picked
      Screens.push(ctx.game, "PartyMenu", {
        pickOnly = true,
        onCancel = function() runner:resume() end,
        onSwitch = function(mon) picked = mon; runner:resume() end,
      })
      runner:yield()
      if not picked or picked.species ~= "MEOWTH" then
        ctx.lastCheck = false
        return
      end
      local slot
      for i, mon in ipairs(party) do
        if mon == picked then slot = i break end
      end
      -- Another POKEMON with HP must stay behind
      -- (2026-11-12); the size guard above counted a fainted one.
      if not slot or not mod.exports._healthyBesidesGen1(party, picked) then
        ctx.lastCheck = false
        return
      end
      if not roomForReward() then
        require("src.script.Commands").show_text(ctx,
          (data and data.text and data.text._BagFullText)
          or "You can't carry\nany more items!")
        return "end"
      end
      table.remove(party, slot)
      ctx.lastCheck = true
    end,
  })

  mod.content.commands:register("snag_quest:complete", function(ctx)
    setFlag(ctx.game, FLAG_DONE)
  end)

  ----------------------------------------------------------------------
  -- 5. The quest's own trainer -- one Meowth, nothing else on their
  --    team (mod.content.trainers:register's confirmed shape: id,
  --    name, basePic, baseMoney, parties -- only level/species per
  --    slot, per Schemas.lua's R.trainers).
  ----------------------------------------------------------------------
  -- Confirmed real Gen 1 sprite/data id: pokered's internal constant
  -- for this class is JR_TRAINER_F (localized as "Picnicker" starting
  -- in later games; the pokered disassembly this engine is built on
  -- predates that rename). basePic borrows the real class's sprite;
  -- name is just our own flavor string.
  mod.content.trainers:register(TRAINER_CLASS, {
    id = TRAINER_CLASS, name = "PICNICKER", basePic = "OPP_JR_TRAINER_F", baseMoney = 30,
    parties = { { { species = "MEOWTH", level = MEOWTH_LEVEL } } },
  })

  ----------------------------------------------------------------------
  -- 7. Dialogue: the Nugget Bridge recruiter, taken over only AFTER
  --    he has been beaten. Everything before that -- the NUGGET, the
  --    recruitment pitch, the battle -- stays vanilla, reached through
  --    base_talk.
  ----------------------------------------------------------------------
  -- Hand a talk back to whatever the engine would have done with it.
  --
  -- MapScripts.baseTalk returns the BASE contribution's talk value for
  -- this constant, and that value has three possible shapes -- confirmed
  -- from OverworldState:showMapText (src/world/OverworldController.lua),
  -- which is the single funnel every NPC talk goes through:
  --
  --   function  a Lua talk handler; called with (game, ow, npc, onDone).
  --             The Game Corner coin-giver is one of these
  --             (data/scripts/flavor/game_corner.lua's coinGiver).
  --   table     a { "command", ... } row list, run by the ScriptRunner.
  --             The Vermilion sailor is one of these (data/scripts/
  --             story.lua M.VERMILION_CITY.talk).
  --   nil       no ported script at all; showMapText falls through to
  --             Game.data:resolveText(mapLabel, textConst) and shows the
  --             plain ROM text. The Pewter man is one of these -- the
  --             engine's flavor script for his map defines only the
  --             NIDORAN.
  --
  -- Until 0.14.0 this handled ONLY the function shape: a row list was
  -- called as if it were a function (error -> swallowed by the runner ->
  -- the NPC turns to face you and says nothing) and nil returned early
  -- with no text at all. That mattered from 0.14.0 on because the
  -- Vermilion sailor's base talk is the S.S. ANNE ticket check, and
  -- because it silently ate the Pewter man's vanilla line for every
  -- player who had not yet earned the BOULDERBADGE.
  --
  -- NOTE: registering a talk for a constant means showMapText's own
  -- resolveText fallback is never reached -- our rows win outright -- so
  -- reproducing all three shapes here is the only way a gated-off branch
  -- can look untouched.
  local function baseTalkCommand(ctx, mapId, textId)
    local base = MapScripts.baseTalk(mapId, textId)
    if type(base) == "function" then
      local runner = ctx.runner
      base(ctx.game, ctx.overworld, ctx.npc, function() runner:resume() end)
      runner:yield()
      return
    end
    if type(base) == "table" then
      -- ScriptRunner:exec is a plain synchronous row loop on the CURRENT
      -- coroutine (src/script/ScriptRunner.lua), so blocking rows inside
      -- the base script yield and resume on our own runner exactly as
      -- they would have if the engine had dispatched them itself. The
      -- base rows are indexed from 1 of their OWN list, so vanilla's
      -- hand-numbered jump targets still resolve.
      ctx.runner:exec(base, ctx)
      return
    end
    -- No ported script: show the ROM text the engine would have shown.
    -- Commands.show_text resolves an object TEXT_ constant through
    -- ctx.overworld.map.def.label when it isn't a bare text key
    -- (confirmed from src/script/Commands.lua), which is exactly
    -- showMapText's own fallback.
    --
    -- Resolve FIRST and only speak if something came back. show_text's
    -- last resort is `text = textId`, i.e. it prints whatever string it
    -- was handed -- fine for the hand-ported scripts that pass literal
    -- dialogue, but here textId is a TEXT_ constant, so an unresolvable
    -- one would put the raw "TEXT_PEWTERNIDORANHOUSE_MIDDLE_AGED_MAN"
    -- in a dialogue box. showMapText's own miss path prints nothing and
    -- just logs, so staying silent is what vanilla would have done.
    local data = ctx.game and ctx.game.data
    if not data then return end
    local resolved = data.text and data.text[textId]
    if not resolved and ctx.overworld then
      resolved = data:resolveText(ctx.overworld.map.def.label, textId)
    end
    if not resolved then return end
    require("src.script.Commands").show_text(ctx, textId)
  end
  mod.content.commands:register("snag_quest:base_talk", { foreground = true, fn = baseTalkCommand })

  -- Custom check instead of a raw check_flag row, so the dev toggle can
  -- override what "done" means for dialogue-branching purposes without
  -- touching FLAG_DONE itself (see questDoneForReal above).
  mod.content.commands:register("snag_quest:check_quest_done", function(ctx)
    ctx.lastCheck = questDoneForReal(ctx.game)
  end)

  -- Was this trainer already beaten? Confirmed from the engine's own
  -- Route 24 script (data/scripts/story4.lua): it branches on
  -- ow:trainerDefeated(npc), and the same overworld/npc are on ctx.
  mod.content.commands:register("snag_quest:check_defeated", function(ctx)
    local ow, npc = ctx.overworld, ctx.npc
    ctx.lastCheck = (ow and npc and ow:trainerDefeated(npc)) and true or false
  end)

  ----------------------------------------------------------------------
  -- The recruiter at the end of Nugget Bridge (ROUTE_24).
  --
  -- Vanilla (data/scripts/story4.lua): first talk hands over the NUGGET,
  -- asks "would you like to join TEAM ROCKET?", then battles you --
  -- and IGNORES the answer, replying "Arrgh! You are not convinced?"
  -- either way. After he's beaten he just laments his dreams of Team
  -- Rocket forever.
  --
  -- All of that is left completely untouched: until he's defeated, this
  -- delegates straight to the vanilla handler via base_talk. The mod
  -- only takes over his POST-DEFEAT line, which vanilla wastes on a
  -- one-liner. Beating him is the interview; the offer comes after.
  --
  -- That also solves "what if I say no": he is talkable forever once
  -- beaten, so declining just leaves the offer open. Come back and
  -- talk again.
  ----------------------------------------------------------------------
  -- The recruiter's own fence lines (0.14.0).
  --
  -- He is the fourth fence, and the only one who is not registered
  -- through registerMerchant -- see the note on fenceRows for why he
  -- can't be. Design decisions, deliberate:
  --   * NO badge gate. Finishing the first job IS the credential, and in
  --     practice this lands later than CASCADEBADGE anyway.
  --   * Standard payout, no VIP bonus of his own -- snagPayout is
  --     unchanged and he pays exactly what the other three pay.
  -- He replaces the CASCADEBADGE-gated Cerulean grunt that 0.13.1 spawned
  -- in CERULEAN_CITY; that NPC is gone as of this version.
  --
  -- These rows go in the post-quest branch, so they compose with the
  -- questline instead of overwriting it: pre-quest he still recruits,
  -- mid-quest he still takes the MEOWTH and re-arms the PICNICKER
  -- rematch, and only the "done" branch changes. The Celadon hint that
  -- used to live in that branch is GONE rather than kept alongside --
  -- with him buying, sending the player to another city to sell was
  -- redundant. The MART hint still stands in when fences are switched
  -- off, so the branch never points at a closed door.
  local RECRUITER_FENCE = {
    intro = "The boss remembers\ngood work.\fI'm still posted\nhere. I still pay.\vCarrying anything\vthat isn't yours?",
    refuse = "Nothing? Then get\nback out there.\fThe BALLs don't\nrestock\vthemselves.",
    sold = "Good. I'll log it\nas never arriving.\fKeep this up and\nthe boss learns\vyour name.",
  }
  local DONE_MART_HINT = "The boss remembers\ngood work.\fThe bigger MARTS\nstock SNAG BALLs\vnow, if you can\vafford them."

  local ROUTE24_TALK = concatRows({
    { "snag_quest:check_defeated" },
    { "jump_if_false", "vanilla" },

    { "snag_quest:check_quest_done" },
    { "jump_if_true", "done" },
    { "check_flag", FLAG_STARTED },
    { "jump_if_true", "started" },

    { "ask", "Hah! You floored\nme.\fTEAM ROCKET could\nuse\vsomeone who hits\vlike\vthat.\f...I'm serious.\nStill interested?" },
    { "jump_if_false", "declined" },
    -- 0.17.32 (both reviews, confirmed): the Ball first,
    -- then the flag. give_item halts the script on a full bag
    -- (Commands.give_item), so the old order left FLAG_STARTED set with no
    -- Ball given and no fight, and every later talk asked for the MEOWTH.
    { "give_item", "SNAG_BALL", QUEST_BALL_COUNT, false },
    { "set_flag", FLAG_STARTED },
    { "show_text", "Then consider the\ninterview passed.\fFirst mission,\nstraight\vfrom the boss.\fThere's a\nPICNICKER near\vhere with a MEOWTH\vthat\vcame out... wrong.\vWrong colour.\fThe boss wants to\nsee it.\fHere. One SNAG\nBALL.\vDon't ask where we\vget\vthem." },
    { "start_battle", "trainer", TRAINER_CLASS, PARTY_INDEX },
    { "jump", "started" },

    { "label", "started" },
    { "show_text", "Well? Where's the\nMEOWTH?" },
    { "snag_quest:turn_in_meowth" },
    { "jump_if_true", "success" },
    { "ask", "No MEOWTH, no\npromotion.\fWant another crack\nat\vthat PICNICKER?" },
    { "jump_if_false", "end" },
    { "give_item", "SNAG_BALL", QUEST_BALL_COUNT, false },
    { "show_text", "Another BALL.\nThese\varen't free, you\vknow." },
    { "start_battle", "trainer", TRAINER_CLASS, PARTY_INDEX },
    { "jump", "started" },

    { "label", "success" },
    { "show_text", "...That's the one.\fLook at the colour\non it.\vThe boss will want\vto see this\vpersonally." },
    -- The reward. 0.14.7: this give_item did not exist, so the payout was
    -- zero -- see the QUEST_BALL_COUNT note at the top of the file. The
    -- count is named in words in the line below; keep the two in step.
    { "give_item", "SNAG_BALL", QUEST_REWARD_BALLS, false },
    { "show_text", "First mission,\nclean work.\fThe boss pays\nhis people.\fTake these. Five\nSNAG BALLs.\vThey don't come\vcheap, so don't\vwaste them.\fAnd word gets\naround.\vCertain people\vwill trade you\vmore of them...\vif you bring them\vthe right kind of\vPOKeMON." },
    -- Sets up the sprite change (0.14.5). This branch is on the VANILLA
    -- recruiter only, and it is the last thing he says before BILL removes
    -- him for good -- so the grunt standing in his spot afterwards, in
    -- actual TEAM ROCKET colours, reads as him keeping his word rather
    -- than as a different NPC appearing from nowhere.
    --
    -- It cannot go on the stand-in: by then the change has already
    -- happened, and the stand-in's own lines are written as a different
    -- grunt regardless. Deliberately placed AFTER the mission is turned
    -- in rather than at recruitment, so it lands as a parting beat.
    { "show_text", "One more thing.\nMy bridge shift is\vdone.\fI can finally get\nout of these\vcivilian clothes.\fYou'll know me\nwhen you see me." },
    { "snag_quest:complete" },
    { "jump", "end" },

    { "label", "done" },
    { "snag_quest:check_fence_open" },
    { "jump_if_false", "done_mart" },
  }, fenceRows(RECRUITER_FENCE, "recruiter"), {
    { "jump", "end" },

    { "label", "done_mart" },
    { "show_text", DONE_MART_HINT },
    { "jump", "end" },

    { "label", "declined" },
    { "show_text", "Heh. Think it\nover.\fI'm not going\nanywhere." },
    { "jump", "end" },

    { "label", "vanilla" },
    { "snag_quest:base_talk", "ROUTE_24", "TEXT_ROUTE24_COOLTRAINER_M1" },
    { "label", "end" },
  })

  mod.content.map_scripts:register("ROUTE_24", {
    talk = { TEXT_ROUTE24_COOLTRAINER_M1 = ROUTE24_TALK },
    priority = 500,
  })

  ----------------------------------------------------------------------
  -- Keeping the recruiter around.
  --
  -- The vanilla recruiter is NOT removed by beating him -- he stays and
  -- laments his dreams of Team Rocket. What removes him is BILL:
  -- data/scripts/story.lua hides ROUTE24_COOLTRAINER_M1 permanently on
  -- EVENT_LEFT_BILLS_HOUSE_AFTER_HELPING (leaving Bill's house with the
  -- S.S. Ticket), which is vanilla Gen 1 behaviour and has nothing to do
  -- with the battle.
  --
  -- That leaves two populations: players who still have him, and players
  -- past Bill for whom he is gone forever -- including anyone who never
  -- fought him, since he has no trainer header and sight never engages
  -- him. So once the vanilla object is hidden, this mod spawns its own
  -- Rocket in the same spot, permanently, with its own text key.
  --
  -- The stand-in does NOT require beating him: that fight is either
  -- already done or no longer possible. He is otherwise the same
  -- contact -- mission giver, turn-in, and post-quest hint -- and is a
  -- natural home for a future fence.
  ----------------------------------------------------------------------
  local ROUTE24_ROCKET = {
    map   = "ROUTE_24",
    name  = "SNAG_ROUTE24_ROCKET",
    text  = "TEXT_SNAG_ROUTE24_ROCKET",
    -- His vanilla tile. story4.lua's onStep fires when the player stands
    -- on (10,15) "in front of the recruiter", so he stands at (10,14).
    -- Nudge if he ends up misplaced.
    x = 10,
    y = 14,
    facing = "DOWN",
  }

  local function route24RocketWanted(game)
    -- only once vanilla has removed its own copy, so the two never
    -- coexist and the original keeps its nugget/battle content
    return game and game.save and game.save.flags
      and game.save.flags.EVENT_LEFT_BILLS_HOUSE_AFTER_HELPING == true
  end

  local function ensureRoute24Rocket(game)
    if not (game and mod.world and mod.world.spawnNpc) then return end
    if not route24RocketWanted(game) then return end
    if mod.world.npc then
      local existing, why = mod.world:npc(ROUTE24_ROCKET.map, ROUTE24_ROCKET.name)
      if existing then return end
      -- 0.17.32 (confirmed): from a map that is neither
      -- Route 24 nor next to it, WorldAPI:npc answers "map is not live"
      -- (src/world/WorldAPI.lua), not "absent" -- and every such map entry
      -- spawned one more recruiter on the same tile. Only spawn when the
      -- map can actually be looked at.
      if why == "map is not live" then return end
    end
    local sprite = rocketSprite(game)
    if not sprite then return end
    mod.world:spawnNpc(ROUTE24_ROCKET.map, {
      name = ROUTE24_ROCKET.name,
      sprite = sprite,
      x = ROUTE24_ROCKET.x,
      y = ROUTE24_ROCKET.y,
      movement = "STAY",
      range = ROUTE24_ROCKET.facing,
      text = ROUTE24_ROCKET.text,
    })
    mod.log:info("spawned Route 24 recruiter stand-in at %d,%d",
      ROUTE24_ROCKET.x, ROUTE24_ROCKET.y)
  end

  local function safeEnsureRoute24(game)
    local ok, err = pcall(ensureRoute24Rocket, game)
    if not ok then
      mod.log:warn("snag_quest: Route 24 spawn failed: %s", tostring(err))
    end
  end

  mod.events:on("map.entered", function(payload)
    safeEnsureRoute24((payload and payload.game) or currentGameRef)
  end)
  mod.events:on("game.ready", function(payload)
    local game = payload and payload.game
    if game then safeEnsureRoute24(game) end
  end)

  -- Same script as the vanilla takeover, minus the beat-him-first gate.
  --
  -- He is a fence in BOTH forms on purpose. These two objects are the
  -- same character -- which one the player meets depends only on whether
  -- BILL has hidden the vanilla one yet -- so a player pre-BILL who
  -- finishes the quest gets the same buyer a player post-BILL does. Only
  -- making the stand-in a fence would have left the pre-BILL recruiter
  -- pointing at CELADON for a service he himself provides three steps
  -- later.
  local ROUTE24_STANDIN_TALK = concatRows({
    { "snag_quest:check_quest_done" },
    { "jump_if_true", "done" },
    { "check_flag", FLAG_STARTED },
    { "jump_if_true", "started" },

    { "ask", "...You're the one\nwho\vcame over the\vbridge.\fTEAM ROCKET's been\nwatching. We could\vuse\vsomeone like you.\vInterested?" },
    { "jump_if_false", "declined" },
    -- 0.17.32: Ball first, then the flag (see the vanilla recruiter above).
    { "give_item", "SNAG_BALL", QUEST_BALL_COUNT, false },
    { "set_flag", FLAG_STARTED },
    { "show_text", "Then here's your\nfirst\vjob, straight from\vthe\vboss.\fThere's a\nPICNICKER near\vhere with a MEOWTH\vthat\vcame out... wrong.\vWrong colour.\fThe boss wants to\nsee it.\fHere. One SNAG\nBALL.\vDon't ask where we\vget\vthem." },
    { "start_battle", "trainer", TRAINER_CLASS, PARTY_INDEX },
    { "jump", "started" },

    { "label", "started" },
    { "show_text", "Well? Where's the\nMEOWTH?" },
    { "snag_quest:turn_in_meowth" },
    { "jump_if_true", "success" },
    { "ask", "No MEOWTH, no\npromotion.\fWant another crack\nat\vthat PICNICKER?" },
    { "jump_if_false", "end" },
    { "give_item", "SNAG_BALL", QUEST_BALL_COUNT, false },
    { "show_text", "Another BALL.\nThese\varen't free, you\vknow." },
    { "start_battle", "trainer", TRAINER_CLASS, PARTY_INDEX },
    { "jump", "started" },

    { "label", "success" },
    { "show_text", "...That's the one.\fLook at the colour\non it.\vThe boss will want\vto see this\vpersonally." },
    -- Same reward as the vanilla recruiter's branch (0.14.7); it was
    -- missing here too. Count named in words below -- keep in step.
    { "give_item", "SNAG_BALL", QUEST_REWARD_BALLS, false },
    { "show_text", "First job, clean\nwork.\fThe boss pays\nhis people.\fTake these. Five\nSNAG BALLs.\vThey don't come\vcheap, so don't\vwaste them.\fAnd word gets\naround.\vCertain people\vwill trade you\vmore of them...\vif you bring them\vthe right kind of\vPOKeMON." },
    { "snag_quest:complete" },
    { "jump", "end" },

    { "label", "done" },
    { "snag_quest:check_fence_open" },
    { "jump_if_false", "done_mart" },
  }, fenceRows(RECRUITER_FENCE, "standin"), {
    { "jump", "end" },

    { "label", "done_mart" },
    { "show_text", DONE_MART_HINT },
    { "jump", "end" },

    { "label", "declined" },
    { "show_text", "Heh. Think it\nover.\fI'm not going\nanywhere." },
    { "label", "end" },
  })

  mod.content.map_scripts:register(ROUTE24_ROCKET.map, {
    talk = { [ROUTE24_ROCKET.text] = ROUTE24_STANDIN_TALK },
    priority = 500,
  })

  ----------------------------------------------------------------------
  -- Cross-mod contract. Declared in code rather than in a handoff note,
  -- so another mod can check it at runtime instead of a human relaying
  -- a message between two agents that both go stale.
  --
  -- OWNS: everything about the SNAG_BALL record -- its registration,
  -- catch behaviour, tossAnim and flicker. Another mod patching those
  -- fields will fight this one silently (last folded op wins), so
  -- read `owns` below and back off rather than patching.
  --
  -- OPEN: the colour. pokeball_colors keys its palette off ball id and
  -- exposes `exports.colors` for exactly this, so this mod registers
  -- its OWN colour there instead of that mod hardcoding an entry for
  -- us. That inverts the dependency: renaming, recolouring or adding a
  -- second ball here needs no change there, ever.
  ----------------------------------------------------------------------
  mod.exports.owns = {
    balls = { SNAG_BALL = { "tossAnim", "flicker", "attempt", "record" } },
    monFields = { "snagged", "snagFrom", "snagLevel" },
  }
  -- Team Rocket colours: near-black body, red "R" accent.
  mod.exports.ballColors = {
    SNAG_BALL = { body = { 40, 36, 40 }, accent = { 216, 48, 40 } },
  }

  mod.events:on("game.ready", function()
    -- Registered on game.ready, not at load: mod.find can't see a mod
    -- that hasn't loaded yet, and load order between two independent
    -- mods isn't guaranteed either way. By game.ready both exist, and
    -- this still lands well before anything draws a ball.
    local pbc = mod.find("pokeball_colors")
    if not (pbc and pbc.exports and pbc.exports.colors) then return end
    for ballId, colour in pairs(mod.exports.ballColors) do
      -- Only fill a gap; never clobber a colour that mod already ships
      -- (its entry and ours are the same palette today, and if a future
      -- version of theirs deliberately differs, theirs should win).
      if pbc.exports.colors[ballId] == nil then
        pbc.exports.colors[ballId] = colour
        mod.log:info("registered %s colour with pokeball_colors", ballId)
      end
    end
  end)

  mod.log:info("Pokemon Snag %s loaded", VERSION)
end
