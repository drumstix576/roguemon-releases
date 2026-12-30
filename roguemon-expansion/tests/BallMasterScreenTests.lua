local BallMasterScreenTests = {}

local function withRestores(fn)
    local restores = {}
    local function stubField(tbl, key, value)
        local old = tbl[key]
        tbl[key] = value
        restores[#restores + 1] = function() tbl[key] = old end
        return value
    end
    local ok, err = xpcall(function() fn(stubField) end, debug.traceback)
    for i = #restores, 1, -1 do restores[i]() end
    if not ok then error(err) end
end

local NEUTRAL = 6

-- Runs fn(screen, calls) with the Ball Master screen loaded fresh against a
-- stubbed manager: the player's stages (index 1-7, as gBattleMons holds them)
-- are `stages`, and use() counts its calls.
local function withScreen(stages, fn, nature)
    withRestores(function(stubField)
        local calls = { use = 0, shown = nil }
        stubField(Roguemon, "BallMasterManager", {
            canUse = function() return true end,
            use = function() calls.use = calls.use + 1; return true end,
            getBallPocketCount = function() return 7 end,
            getPlayerStatStages = function() return stages end,
        })
        local inventory = { name = "SpecialRedeemScreen" }
        calls.inventory = inventory
        stubField(Roguemon, "Screens", { SpecialRedeemScreen = inventory })
        stubField(Program, "changeScreenView", function(screen) calls.shown = screen end)
        stubField(Program, "redraw", function() end)
        stubField(Battle, "getViewedPokemon", function()
            return { nature = nature or 0, stats = { hp = 100, atk = 50, def = 51, spa = 52, spd = 53, spe = 54 } }
        end)
        local screen = dofile(Roguemon.extensionDir .. "screens" .. FileManager.slash .. "BallMasterScreen.lua")
        Roguemon.Screens.BallMasterScreen = screen
        fn(screen, calls)
    end)
end

-- "Use" on Ball Master in the Inventory opens its screen and spends nothing.
local function testInventoryUseOpensTheScreen()
    withScreen({}, function(screen, calls)
        local BallMasterItem = dofile(Roguemon.extensionDir .. "items" .. FileManager.slash .. "BallMasterItem.lua")
        local item = setmetatable({ id = 500, quantity = 1 }, BallMasterItem)
        local result = item:handleClick()
        assert(calls.shown == screen, "the Ball Master screen did not open")
        assert(calls.use == 0, "a ball was spent: " .. calls.use)
        assert(result == "none", "the Inventory must not close or refresh over it: " .. tostring(result))
    end)
end

-- The screen's Use spends a ball and stays open, for the next one.
local function testUseSpendsABallAndStays()
    withScreen({}, function(screen, calls)
        screen.show()
        screen.Buttons.Use:onClick()
        screen.Buttons.Use:onClick()
        assert(calls.use == 2, "uses: " .. calls.use)
        assert(calls.shown == screen, "the screen closed")
    end)
end

-- Back returns to the Inventory; L+R presses Buttons.Back (core Input).
local function testBackReturnsToInventory()
    withScreen({}, function(screen, calls)
        assert(screen.Buttons.Back ~= nil, "no Back button")
        screen.Buttons.Back:onClick()
        assert(calls.shown == calls.inventory, "Back did not return to the Inventory")
    end)
end

-- The rows: ATK, DEF, SPA, SPD, SPE, ACC, EVA, from gBattleMons' stages 1, 2,
-- 4, 5, 3, 6, 7, each signed around neutral.
local function testRowsShowEachStage()
    local stages = { [0] = NEUTRAL, [1] = 7, [2] = 5, [3] = 12, [4] = 8, [5] = NEUTRAL, [6] = 0, [7] = 9 }
    withScreen(stages, function(screen)
        local rows = screen.getStatRows()
        local want = {
            { "ATK", 50, 1 }, { "DEF", 51, -1 }, { "SPA", 52, 2 }, { "SPD", 53, 0 },
            { "SPE", 54, 6 }, { "ACC", nil, -6 }, { "EVA", nil, 3 },
        }
        assert(#rows == #want, "rows: " .. #rows)
        for i, w in ipairs(want) do
            local row = rows[i]
            assert(row.label == w[1], string.format("row %d label %s", i, tostring(row.label)))
            assert(row.value == w[2], string.format("%s value %s", w[1], tostring(row.value)))
            assert(row.stage == w[3], string.format("%s stage %s", w[1], tostring(row.stage)))
        end
    end)
end

-- The nature marks its stats as the battle screen does (Utils.getNatureMultiplier):
-- Adamant (3) raises ATK and lowers SPA; ACC and EVA have no nature.
local ADAMANT = 3
local function testNatureMarksItsStats()
    withScreen({}, function(screen)
        local want = { ATK = "+", SPA = "-" }
        for _, row in ipairs(screen.getStatRows()) do
            assert(row.nature == want[row.label], string.format("%s nature %s", row.label, tostring(row.nature)))
        end
    end, ADAMANT)
end

function BallMasterScreenTests.run()
    local tests = Roguemon.Tests

    local results = {
        tests.runTest("Inventory Use opens the Ball Master screen", testInventoryUseOpensTheScreen),
        tests.runTest("Use spends a ball and stays", testUseSpendsABallAndStays),
        tests.runTest("Back returns to the Inventory", testBackReturnsToInventory),
        tests.runTest("rows show each stage", testRowsShowEachStage),
        tests.runTest("the nature marks its stats", testNatureMarksItsStats),
    }

    local allPassed = true
    for _, ok in ipairs(results) do
        if not ok then
            allPassed = false
            break
        end
    end

    if not allPassed then
        Utils.printDebug("[WARN] BallMasterScreen tests completed with failures (see above)")
    else
        Utils.printDebug("[TEST] BallMasterScreen tests passed")
    end
end

return BallMasterScreenTests
