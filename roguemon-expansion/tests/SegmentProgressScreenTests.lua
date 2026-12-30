local SegmentProgressScreenTests = {}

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

-- Two ordinary trainers (one mandatory) and two rival variants of different
-- sizes: the combined rival counts at its largest variant.
local TRAINERS = {
    { id = 101, mandatory = true, partySize = 3 },
    { id = 102, mandatory = false, partySize = 2 },
    { id = 201, mandatory = true, partySize = 4, rival = true },
    { id = 202, mandatory = true, partySize = 6, rival = true },
}
local EXPECTED_TOTAL = 3 + 2 + 6
local EXPECTED_MANDATORY = 3 + 6

-- partySize is a u8 in struct Trainer at offsetTrainerPartySize.
local function partySizeAddr(trainerId)
    return GameSettings.gTrainers + (trainerId * GameSettings.sizeofTrainer) + GameSettings.offsetTrainerPartySize
end

-- A freshly loaded screen over TRAINERS and no items. Only readbyte answers
-- with the party sizes, so a read of any other width gets the ROM's bytes.
local function withScreen(fn)
    withRestores(function(stubField)
        local sizeAt = {}
        local rivals = {}
        local undefeated = {}
        for _, t in ipairs(TRAINERS) do
            sizeAt[partySizeAddr(t.id)] = t.partySize
            rivals[t.id] = t.rival or false
            undefeated[#undefeated + 1] = { id = t.id, mandatory = t.mandatory }
        end
        local readbyte = Memory.readbyte
        stubField(Memory, "readbyte", function(addr)
            if sizeAt[addr] ~= nil then
                return sizeAt[addr]
            end
            return readbyte(addr)
        end)
        stubField(TrainerData, "isRival", function(id) return rivals[id] == true end)
        local screen = dofile(Roguemon.extensionDir .. "screens" .. FileManager.slash .. "SegmentProgressScreen.lua")
        screen.SegmentManager = {
            getUndefeatedTrainers = function() return undefeated end,
            getRemainingItems = function() return {} end,
        }
        fn(screen, stubField)
    end)
end

local function trainerEntries(screen)
    local byName = {}
    for _, entry in ipairs(screen.entries) do
        if entry.kind == "trainer" then
            byName[entry.name == "Rival" and "Rival" or entry.trainerId] = entry
        end
    end
    return byName
end

-- Each trainer row carries its party size; the combined rival its largest variant.
local function testRowsCarryPartySize()
    withScreen(function(screen)
        screen.rebuildEntries()
        local rows = trainerEntries(screen)
        assert(rows[101] and rows[101].partySize == 3, "trainer 101 party size " .. tostring(rows[101] and rows[101].partySize))
        assert(rows[102] and rows[102].partySize == 2, "trainer 102 party size " .. tostring(rows[102] and rows[102].partySize))
        assert(rows.Rival and rows.Rival.partySize == 6, "rival party size " .. tostring(rows.Rival and rows.Rival.partySize))
    end)
end

-- The remaining Pokemon: all undefeated parties, and the mandatory ones.
local function testPokemonTotals()
    withScreen(function(screen)
        screen.rebuildEntries()
        assert(screen.pokemonTotal == EXPECTED_TOTAL, "total " .. tostring(screen.pokemonTotal))
        assert(screen.pokemonMandatory == EXPECTED_MANDATORY, "mandatory " .. tostring(screen.pokemonMandatory))
    end)
end

-- Hiding the trainer rows leaves the counts as they were.
local function testTotalsWithTrainersHidden()
    withScreen(function(screen)
        screen.Buttons.ToggleTrainers.onClick()
        screen.rebuildEntries()
        assert(#screen.entries == 0, "rows with trainers hidden: " .. #screen.entries)
        assert(screen.trainerCount == 3, "trainer count " .. tostring(screen.trainerCount))
        assert(screen.pokemonTotal == EXPECTED_TOTAL, "total " .. tostring(screen.pokemonTotal))
        assert(screen.pokemonMandatory == EXPECTED_MANDATORY, "mandatory " .. tostring(screen.pokemonMandatory))
    end)
end

-- A trainer's name is read at offsetTrainerName in struct Trainer, the offset
-- RoguemonConfig publishes; any other offset gives another name here.
local function testNameReadAtConfigOffset()
    withScreen(function(screen, stubField)
        local offset = GameSettings.offsetTrainerName + 1
        stubField(GameSettings, "offsetTrainerName", offset)
        local nameAt = GameSettings.gTrainers + (101 * GameSettings.sizeofTrainer) + offset
        stubField(Utils, "readString", function(addr)
            return addr == nameAt and "AT CONFIG OFFSET" or "ELSEWHERE"
        end)
        screen.rebuildEntries()
        local row = trainerEntries(screen)[101]
        assert(row and row.name == "AT CONFIG OFFSET", "trainer 101 name " .. tostring(row and row.name))
    end)
end

-- The screen draws the Pokemon line and a Poke Ball per party Pokemon.
local function testDrawsPokemonLineAndBalls()
    withScreen(function(screen, stubField)
        local texts = {}
        local balls = 0
        stubField(Drawing, "drawText", function(x, y, text) texts[#texts + 1] = text end)
        local drawImageAsPixels = Drawing.drawImageAsPixels
        stubField(Drawing, "drawImageAsPixels", function(image, x, y, colors, ...)
            if #image == 7 and #image[1] == 7 and #colors == 6 then
                balls = balls + 1
            end
            return drawImageAsPixels(image, x, y, colors, ...)
        end)
        screen.drawScreen()
        local want = string.format("Pokemon: %d total, %d mand.", EXPECTED_TOTAL, EXPECTED_MANDATORY)
        local found = false
        for _, t in ipairs(texts) do
            if t == want then found = true end
        end
        assert(found, "no '" .. want .. "' line drawn")
        assert(balls == EXPECTED_TOTAL, "party balls drawn: " .. balls)
    end)
end

function SegmentProgressScreenTests.run()
    local tests = Roguemon.Tests

    local results = {
        tests.runTest("Remaining rows carry party sizes", testRowsCarryPartySize),
        tests.runTest("Remaining Pokemon totals", testPokemonTotals),
        tests.runTest("Remaining Pokemon totals with trainers hidden", testTotalsWithTrainersHidden),
        tests.runTest("Remaining draws the Pokemon line and party balls", testDrawsPokemonLineAndBalls),
        tests.runTest("Remaining reads trainer names at the config's offset", testNameReadAtConfigOffset),
    }

    for _, ok in ipairs(results) do
        if not ok then
            Utils.printDebug("[WARN] SegmentProgressScreen tests completed with failures (see above)")
            return false
        end
    end
    Utils.printDebug("[TEST] SegmentProgressScreen tests passed")
    return true
end

return SegmentProgressScreenTests
