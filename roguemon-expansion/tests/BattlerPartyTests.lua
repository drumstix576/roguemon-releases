local BattlerPartyTests = {}

-- A fake address for the battle type flags these tests read.
local BATTLE_TYPE_FLAGS = 0x02FF0100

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

-- An active battle; twoOpponents sets BATTLE_TYPE_TWO_OPPONENTS.
local function stubBattle(stubField, twoOpponents)
    local flags = twoOpponents and GameSettings.battleTypeTwoOpponents or 0
    stubField(Memory, "readdword", function(addr)
        if addr == BATTLE_TYPE_FLAGS then return flags end
        return 0
    end)
    stubField(GameSettings, "gBattleTypeFlags", BATTLE_TYPE_FLAGS)
    stubField(Battle, "inBattleScreen", true)
end

local function assertOffsets(actual, expected, label)
    local a, e = table.concat(actual, ","), table.concat(expected, ",")
    assert(a == e, string.format("%s: expected offsets %s, got %s", label, e, a))
end

local function testTwoOpponentBattle()
    withRestores(function(stubField)
        stubBattle(stubField, true)
        assert(Roguemon.Core.Battle.isTwoOpponentBattle(), "two opponents not seen")
        stubBattle(stubField, false)
        assert(not Roguemon.Core.Battle.isTwoOpponentBattle(), "one opponent read as two")
        stubBattle(stubField, true)
        stubField(Battle, "inBattleScreen", false)
        assert(not Roguemon.Core.Battle.isTwoOpponentBattle(), "two opponents seen outside battle")
    end)
end

-- Two trainers' balls sit one ball apart within a group, with a gap between
-- groups; an empty group takes no space.
local function testTrainerBallGroups()
    local layout = Roguemon.Core.Drawing.trainerBallOffsets
    assertOffsets(layout({ 3, 3 }, 10, 75), { 0, 9, 18, 31, 40, 49 }, "3+3")
    assertOffsets(layout({ 2, 1 }, 10, 75), { 0, 9, 22 }, "2+1")
    assertOffsets(layout({ 3, 0 }, 10, 75), { 0, 9, 18 }, "3+0")
    assertOffsets(layout({ 0, 0 }, 10, 75), {}, "0+0")
end

-- A row too narrow for its balls squeezes the pitch so the last ball still ends
-- inside it, keeping the gap and the order.
local function testTrainerBallsSqueezeToFit()
    local offsets = Roguemon.Core.Drawing.trainerBallOffsets({ 3, 3 }, 10, 50)
    assert(#offsets == 6, string.format("3+3 in 50: expected 6 balls, got %d", #offsets))
    assert(offsets[1] == 0, "3+3 in 50: first ball moved")
    assert(offsets[6] + 10 <= 50, string.format("3+3 in 50: last ball ends at %d, past 50", offsets[6] + 10))
    for i = 2, 6 do
        assert(offsets[i] > offsets[i - 1], string.format("3+3 in 50: ball %d not right of ball %d", i, i - 1))
    end
    local inGroup = offsets[3] - offsets[2]
    local acrossGroups = offsets[4] - offsets[3]
    assert(acrossGroups > inGroup, string.format("3+3 in 50: gap %d not wider than pitch %d", acrossGroups, inGroup))
end

-- Against two trainers the row draws the parties the ROM built, the first
-- trainer's enemy slots 1-3 then the second's 4-6, each last slot first, even
-- when the first trainer's data lists six.
local function testTwoTrainerRowDrawsBothParties()
    withRestores(function(stubField)
        stubBattle(stubField, true)
        stubField(Battle, "opposingTrainerPartySize", 6)
        stubField(TrainerData, "isGiovanni", function() return false end)
        local team = {}
        for _, slot in ipairs({ 1, 2, 3, 4, 5 }) do
            team[slot] = { pokemonID = slot, curHP = slot == 2 and 0 or 10 }
        end
        stubField(Tracker, "getPokemon", function(slot) return team[slot] end)
        stubField(PokemonData, "isValid", function(id) return id ~= nil end)
        local drawn = {}
        stubField(Drawing, "drawImageAsPixels", function(_, x, _, colorList)
            drawn[#drawn + 1] = { x = x, fainted = colorList == TrackerScreen.PokeBalls.ColorListFainted }
        end)
        local x = TrackerScreen.Buttons.TrainerDetails.box[1] - 76
        Roguemon.Core.Drawing.drawTrainerTeamPokeballs(x, 0, 0)
        local xs = {}
        for i, ball in ipairs(drawn) do xs[i] = ball.x - x end
        assertOffsets(xs, { 0, 9, 18, 31, 40 }, "two-trainer row")
        assert(drawn[2].fainted and not drawn[1].fainted, "the fainted first-trainer mon (slot 2) is the second ball")
    end)
end

-- While the AI is thinking, the team read leaves every battle address alone:
-- it would pick up the moves and party index of a battler being tried out.
local function testTeamReadWaitsForTheAi()
    withRestores(function(stubField)
        stubField(Battle, "inBattleScreen", true)
        local DEPTH_ADDR = 0x02FF0200
        stubField(GameSettings, "aiThinkingDepthAddr", DEPTH_ADDR)
        local otherReads = 0
        stubField(Memory, "readbyte", function(addr)
            if addr == DEPTH_ADDR then return 1 end
            otherReads = otherReads + 1
            return 0
        end)
        stubField(Memory, "readword", function() otherReads = otherReads + 1; return 0 end)
        stubField(Memory, "readdword", function() otherReads = otherReads + 1; return 0 end)
        Roguemon.Core.Program.updatePokemonTeams()
        assert(otherReads == 0, string.format("AI thinking: expected no memory reads, got %d", otherReads))
    end)
end

-- Outside battle the depth is not consulted, so a depth left up cannot stop
-- the party read.
local function testAiDepthIgnoredOutsideBattle()
    withRestores(function(stubField)
        stubField(Battle, "inBattleScreen", false)
        stubField(GameSettings, "aiThinkingDepthAddr", 0x02FF0200)
        stubField(Memory, "readbyte", function() return 1 end)
        assert(not Roguemon.Core.Battle.isAiThinking(), "outside battle: expected the AI depth ignored")
    end)
end

function BattlerPartyTests.run()
    local tests = {
        { name = "two-opponent battle comes from the battle type flags", fn = testTwoOpponentBattle },
        { name = "two trainers' team balls form groups", fn = testTrainerBallGroups },
        { name = "two trainers' team balls squeeze to fit", fn = testTrainerBallsSqueezeToFit },
        { name = "two-trainer row draws both parties", fn = testTwoTrainerRowDrawsBothParties },
        { name = "team read waits for the AI", fn = testTeamReadWaitsForTheAi },
        { name = "AI depth ignored outside battle", fn = testAiDepthIgnoredOutsideBattle },
    }

    local ok = true
    for _, t in ipairs(tests) do
        local res = Roguemon.Tests.runTest(t.name, t.fn)
        ok = ok and res
    end

    if not ok then
        Utils.printDebug("[WARN] BattlerParty tests completed with failures (see above)")
    else
        Utils.printDebug("[TEST] BattlerParty tests passed")
    end
    return ok
end

return BattlerPartyTests
