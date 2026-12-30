local BallMasterTests = {}

local BATTLE_MONS = 0x1000
local STAT_STAGES_OFFSET = 0x18
local ABILITY_OFFSET = 0x20
local NEUTRAL = 6
local MAX_STAGE = 12
local MIN_STAGE = 0
local CONTRARY = 126
local STENCH = 1
local BALL_MASTER_ITEM = 500
local POKE_BALL = 4

local function withRestores(fn)
    local restores = {}
    local function stubGlobal(key, value)
        local old = _G[key]
        _G[key] = value
        restores[#restores + 1] = function() _G[key] = old end
        return value
    end
    local ok, err = xpcall(function() fn(stubGlobal) end, debug.traceback)
    for i = #restores, 1, -1 do restores[i]() end
    if not ok then error(err) end
end

-- Throws one ball from the tracker, the player's stat stages (index 1-7)
-- starting at `startStages` and its ability `abilityId` (Stench if nil).
-- aiThinking makes the foe's AI count as thinking (Battle.isAiThinking).
-- Returns use()'s result, the stages after, and how many balls were spent.
local function throw(startStages, abilityId, aiThinking)
    local result, stages, ballsSpent
    local extensionDir = Roguemon.extensionDir
    withRestores(function(stubGlobal)
        local ram = {}
        for i = 0, 7 do
            ram[BATTLE_MONS + STAT_STAGES_OFFSET + i] = startStages[i] or NEUTRAL
        end
        ram[BATTLE_MONS + ABILITY_OFFSET] = abilityId or STENCH
        ballsSpent = 0

        stubGlobal("GameSettings", {
            gBattleMons = BATTLE_MONS,
            offsetBattlePokemonStatStages = STAT_STAGES_OFFSET,
            battleMonAbilityOffset = ABILITY_OFFSET,
        })
        stubGlobal("Memory", {
            readbyte = function(addr) return ram[addr] end,
            readword = function(addr) return ram[addr] end,
            writebyte = function(addr, value) ram[addr] = value end,
        })
        stubGlobal("Roguemon", {
            PrizeManager = {
                buildData = function() end,
                PrizeDefsByName = { ["Ball Master"] = { grants = { BALL_MASTER_ITEM } } },
            },
            ItemManager = {
                Pocket = { PokeBalls = 2, Roguemon = 3 },
                readPocket = function() return { { id = POKE_BALL, quantity = 5 } } end,
                hasRoguemonItem = function(itemId) return itemId == BALL_MASTER_ITEM end,
                removePocketItem = function(_, ballId, count)
                    assert(ballId == POKE_BALL and count == 1, "Expected one Poke Ball spent")
                    ballsSpent = ballsSpent + 1
                    return true
                end,
            },
            Core = { Battle = { isAiThinking = function() return aiThinking == true end } },
        })
        stubGlobal("Battle", { inActiveBattle = function() return true end })
        stubGlobal("Program", { redraw = function() end })
        stubGlobal("Utils", { printDebug = function() end })
        stubGlobal("MiscData", { Items = {} })
        stubGlobal("AbilityData", {
            Abilities = { [STENCH] = { name = "Stench" }, [CONTRARY] = { name = "Contrary" } },
            getTotal = function() return CONTRARY end,
        })

        local manager = dofile(extensionDir .. "managers/BallMasterManager.lua")
        result = manager.use()
        stages = {}
        for i = 1, 7 do
            stages[i] = ram[BATTLE_MONS + STAT_STAGES_OFFSET + i]
        end
    end)
    return result, stages, ballsSpent
end

local function changedStages(stages, start)
    local total = 0
    for i = 1, 7 do
        total = total + stages[i] - (start[i] or NEUTRAL)
    end
    return total
end

local function allAt(stage)
    local t = {}
    for i = 1, 7 do t[i] = stage end
    return t
end

local function testRaisesOneStat()
    local start = {}
    local ok, stages, balls = throw(start)
    assert(ok == true, "Expected the throw to succeed")
    assert(changedStages(stages, start) == 1, "Expected one stage raised")
    assert(balls == 1, "Expected one ball spent")
    return true
end

-- The foe's AI restores gBattleMons when it is done thinking, which would
-- undo the throw, so a throw then is refused and no ball spent.
local function testRefusedWhileTheAiThinks()
    local start = {}
    local ok, stages, balls = throw(start, nil, true)
    assert(ok == false, "Expected the throw to be refused")
    assert(changedStages(stages, start) == 0, "Expected no stat changed")
    assert(balls == 0, "Expected no ball spent")
    return true
end

-- Nothing below +6 is left, so the throw is refused and no ball spent.
local function testRefusedWhenAllAtPlusSix()
    local start = allAt(MAX_STAGE)
    local ok, stages, balls = throw(start)
    assert(ok == false, "Expected the throw to be refused")
    assert(changedStages(stages, start) == 0, "Expected no stat changed")
    assert(balls == 0, "Expected no ball spent")
    return true
end

-- A stat at -6 is the lowest stage, not an unset one: it rises to -5.
local function testRaisesAStatAtMinusSix()
    local start = allAt(MAX_STAGE)
    start[3] = MIN_STAGE
    local ok, stages = throw(start)
    assert(ok == true, "Expected the throw to succeed")
    assert(stages[3] == MIN_STAGE + 1, "Expected the stat at -6 to rise to -5, got " .. tostring(stages[3]))
    return true
end

-- Contrary turns the raise into a drop, as it does for a ball thrown in battle.
local function testContraryLowersOneStat()
    local start = {}
    local ok, stages, balls = throw(start, CONTRARY)
    assert(ok == true, "Expected the throw to succeed")
    assert(changedStages(stages, start) == -1, "Expected one stage lowered under Contrary")
    assert(balls == 1, "Expected one ball spent")
    return true
end

-- Under Contrary a stat at +6 can still fall, so it is a target.
local function testContraryLowersAMaxedStat()
    local start = allAt(MAX_STAGE)
    local ok, stages = throw(start, CONTRARY)
    assert(ok == true, "Expected the throw to succeed")
    assert(changedStages(stages, start) == -1, "Expected one stat lowered from +6")
    return true
end

-- Under Contrary nothing at -6 can fall, so the throw is refused and no ball spent.
local function testContraryRefusedWhenAllAtMinusSix()
    local start = allAt(MIN_STAGE)
    local ok, stages, balls = throw(start, CONTRARY)
    assert(ok == false, "Expected the throw to be refused")
    assert(changedStages(stages, start) == 0, "Expected no stat changed")
    assert(balls == 0, "Expected no ball spent")
    return true
end

function BallMasterTests.run()
    local tests = Roguemon.Tests

    local results = {
        tests.runTest("ball master raises one stat", testRaisesOneStat),
        tests.runTest("ball master is refused when all are at +6", testRefusedWhenAllAtPlusSix),
        tests.runTest("ball master raises a stat at -6", testRaisesAStatAtMinusSix),
        tests.runTest("ball master under contrary lowers one stat", testContraryLowersOneStat),
        tests.runTest("ball master under contrary lowers a stat at +6", testContraryLowersAMaxedStat),
        tests.runTest("ball master under contrary is refused when all are at -6", testContraryRefusedWhenAllAtMinusSix),
        tests.runTest("ball master is refused while the foe's AI thinks", testRefusedWhileTheAiThinks),
    }

    for _, ok in ipairs(results) do
        if not ok then
            Utils.printDebug("[WARN] BallMaster tests completed with failures (see above)")
            return false
        end
    end
    Utils.printDebug("[TEST] BallMaster tests passed")
    return true
end

return BallMasterTests
