local MoveDataTests = {
    moveb64 = "6CFTCMAhUwgBAAEUZAAjAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAQBAAAAAADLjhwI",
    moveStats = {
        moveAccuracy   = 0x64,
        moveCategoryId = 0x00,
        movePower      = 0x28,
        movePP         = 0x23,
        movePriority   = 0x00,
        moveType       = 0x01,
        -- ROGUEMON-TODO - Need to find another way to test these values since they're 
        -- pointers that change on recompile
        --moveName       = "Pound",
        --moveSummary    = "Pounds the foe with forelegs or tail.",
    },
    sizeofBattleMove = 0x30,
    gNumMoves = 848,
}

local function testParseMoveData()
    -- Utils.printDebug("[TEST] Testing parse move data")
    local res = {}
    local reqParams = {
        "gBattleMoves",
        "sizeofBattleMove",
        "moveInfoTypeCatPowerOffset",
        "moveInfoAccuracyTargetOffset",
        "moveInfoPpOffset",
        "moveInfoCategoryMask",
        "moveInfoCategoryShift",
        "moveInfoPowerMask",
        "moveInfoPowerShift",
        "moveInfoAccuracyMask",
    }
    for _,p in pairs(reqParams) do
        local val = GameSettings[p]
        assert(val ~= nil and (type(val) == "string" or val > 0), 
            string.format("GameSettings.%s is not defined", p)
        )
        res[p] = val
    end
    assert(GameSettings.moveInfoTypeShift == 0, "GameSettings.moveInfoTypeShift is expected to be 0")

    local buf = Roguemon.Core.Utils.base64_decode(MoveDataTests.moveb64)
    local b, w, d, s = Roguemon.LoaderUtils.readers(buf)
    local moveData = Roguemon.Core.MoveData
    local move = {}
    move.moveType, move.moveCategoryId, move.movePower, move.moveAccuracy, move.movePP, move.movePriority = moveData.parsePackedFields(buf, b, w)
    --move.moveName, move.moveSummary = moveData.parseMoveStrings(buf, d)
    res.moveStats = move

    return Roguemon.Tests.validateResults(MoveDataTests, res)
end

local function testGetTotal()
    -- Utils.printDebug("[TEST] Testing move count")
    local res = {}
    local reqParams = {
        "gNumMoves",
    }
    for _,p in pairs(reqParams) do
        local val = GameSettings[p]
        assert(val ~= nil and (type(val) == "string" or val > 0), 
            string.format("GameSettings.%s is not defined", p)
        )
        res[p] = val
    end

    local gnm = GameSettings.gNumMoves
    local total = MoveData.getTotal()
    assert(total == gnm - 1, string.format(
        "MoveData.getTotal() does not equal gNumMoves - 1: %d vs %d", total, gnm - 1
    ))
    assert(MoveData.Moves[gnm] == nil, string.format("Move %d, the first Z-move, is loaded", gnm))

    local count = #MoveData.Moves
    assert(count == total, string.format(
        "#MoveData.Moves does not equal MoveData.getTotal(): %d vs %d", count, total
    ))

    return Roguemon.Tests.validateResults(MoveDataTests, res)
end

local function testBuildMoves()
    -- Utils.printDebug("[TEST] Testing build moves")
    local res = {}
    local reqParams = {
        "gNumMoves",
    }
    for _,p in pairs(reqParams) do
        local val = GameSettings[p]
        assert(val ~= nil and (type(val) == "string" or val > 0), 
            string.format("GameSettings.%s is not defined", p)
        )
        res[p] = val
    end

    local movesCount = MoveData.getTotal()
    assert(#MoveData.Moves == movesCount, "Moves have not been loaded")
    
    MoveData.buildData(false)
    assert(#MoveData.Moves == movesCount, "Building move data (not forced) changes move count")

    MoveData.buildData(true)
    assert(#MoveData.Moves == movesCount, "Building move data (forced) changes move count")

    for i = 1, movesCount do
        local move = MoveData.Moves[i]
        assert(move.id == i, string.format("Move #%d ID mismatch", i))
        assert(Roguemon.Tests.isStringPrintable(move.name), string.format(
            "Move #%d name \"%s\" contains invalid characters", i, move.name
        ))
        assert(Roguemon.Tests.isStringPrintable(move.summary), string.format(
            "Move #%d summary \"%s\" contains invalid characters", i, move.summary
        ))
    end

    return Roguemon.Tests.validateResults(MoveDataTests, res)
end

-- Contact comes from the ROM's struct MoveInfo flag bits (GameSettings.moveContactBit).
-- Moves are found by name, never by a hardcoded id.
local function findMoveByName(name)
    for i = 1, GameSettings.gNumMoves do
        if MoveData.Moves[i] and MoveData.Moves[i].name == name then
            return MoveData.Moves[i]
        end
    end
    error(string.format("Move \"%s\" not found", name))
end

local function testContactFlag()
    for _, name in ipairs({ "Crabhammer", "Anchor Shot", "Tackle" }) do
        assert(findMoveByName(name).iscontact == true, string.format("%s should be a contact move", name))
    end
    for _, name in ipairs({ "Surf", "Ember" }) do
        assert(findMoveByName(name).iscontact == false, string.format("%s should not be a contact move", name))
    end
    assert(findMoveByName("Mach Punch").punchingMove == true, "Mach Punch should be a punching move")
    assert(findMoveByName("Bite").bitingMove == true, "Bite should be a biting move")
    assert(findMoveByName("Water Pulse").pulseMove == true, "Water Pulse should be a pulse move")
    assert(findMoveByName("Hyper Voice").soundMove == true, "Hyper Voice should be a sound move")
    assert(findMoveByName("Slash").slicingMove == true, "Slash should be a slicing move")
    assert(findMoveByName("Tackle").punchingMove == false, "Tackle should not be a punching move")
    return true
end

function MoveDataTests.run()
    Utils.printDebug("[TEST] Running move data tests")
    local tests = Roguemon.Tests

    local results = {
        tests.runTest("parse move data", testParseMoveData),
        tests.runTest("get move count", testGetTotal),
        tests.runTest("build move data", testBuildMoves),
        tests.runTest("move contact and synergy flags", testContactFlag),
    }

    local allPassed = true
    for _, ok in ipairs(results) do
        if not ok then
            allPassed = false
            break
        end
    end

    if not allPassed then
        Utils.printDebug("[WARN] Move data tests completed with failures (see above)")
    else
        Utils.printDebug("[TEST] Move data tests passed")
    end
end

return MoveDataTests
