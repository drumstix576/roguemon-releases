local LeaderboardTests = {}

local function withRestores(fn)
    local restores = {}
    local function defer(restoreFn)
        restores[#restores + 1] = restoreFn
    end
    local function stubGlobal(key, value)
        local old = _G[key]
        _G[key] = value
        defer(function() _G[key] = old end)
        return value
    end
    local function stubField(tbl, key, value)
        local old = tbl[key]
        tbl[key] = value
        defer(function() tbl[key] = old end)
        return value
    end
    local ok, err = xpcall(function() fn(stubGlobal, stubField) end, debug.traceback)
    for i = #restores, 1, -1 do restores[i]() end
    if not ok then error(err) end
end

-- Puts the leaderboard in the "live run" state every DQ path branches on:
-- active uploader, credentials present, run not yet retired. Returns a `calls`
-- table recording the side effects each test asserts on.
local function stubActiveLeaderboard(stubField, opts)
    opts = opts or {}
    local lb = Roguemon.Leaderboard
    local calls = { endRun = 0, reasons = {}, popups = {}, savedDq = nil, clearedDq = 0 }

    -- Delegate to the REAL isLeaderboardEnabled and drive its two inputs
    -- (the player's opt-in and the ROM rules mirror) through their own stubs,
    -- so the production predicate is what the tests exercise.
    local realIsLeaderboardEnabled = lb.LeaderboardUtils.isLeaderboardEnabled

    stubField(Roguemon.TrackerDataManager, "areRulesEnforced",
        function() return opts.rulesEnforced ~= false end)
    stubField(Roguemon.OptionsManager, "isEnabled",
        function() return opts.enabled ~= false end)
    stubField(lb, "disabled", false)
    stubField(lb, "pendingRewindDq", opts.pendingRewindDq or false)
    stubField(lb, "UserInfo", { username = "tester", deviceToken = "token" })
    stubField(lb, "LeaderboardUtils", {
        isLeaderboardEnabled = realIsLeaderboardEnabled,
        checkFrameContinuity = function() return opts.continuous ~= false end,
        addPopup = function(message) table.insert(calls.popups, message) end,
    })
    stubField(Roguemon.TrackerCommandManager, "endRunOnLeaderboard", function(reason)
        calls.endRun = calls.endRun + 1
        table.insert(calls.reasons, reason)
        return true
    end)
    -- The pending-DQ file. RoguemonLeaderboard holds the FileIOManager table
    -- in an upvalue, so its fields are stubbed in place.
    stubField(lb.FileIOManager, "savePendingDq", function(uid, reason) calls.savedDq = reason end)
    stubField(lb.FileIOManager, "clearPendingDq", function() calls.clearedDq = calls.clearedDq + 1 end)
    stubField(Roguemon.Core.Utils, "getGameFlag", function() return opts.runEnded == true end)
    stubField(TrackerAPI, "getMapId", function() return opts.mapId or 100 end)

    return calls
end

-- The baseline must resync on the discontinuous sample too, otherwise a single
-- rewind reports on every poll until the frame counter climbs past its old high
-- water mark.
local function testFrameContinuityResyncsBaseline()
    withRestores(function(stubGlobal, _)
        local utils = Roguemon.Leaderboard.LeaderboardUtils
        local frame = 0
        stubGlobal("emu", { framecount = function() return frame end })
        stubGlobal("os", setmetatable({ time = function() return 1000 end }, { __index = os }))

        -- Resync the baseline: in a live session it holds the real frame count.
        utils.checkFrameContinuity()
        frame = 100
        assert(utils.checkFrameContinuity(), "Forward frame reported as a rewind")
        frame = 200
        assert(utils.checkFrameContinuity(), "Forward frame reported as a rewind")
        frame = 150
        assert(not utils.checkFrameContinuity(), "Backward frame not reported as a rewind")
        frame = 151
        assert(utils.checkFrameContinuity(), "Rewind reported twice; baseline did not resync")
    end)
    return true
end

-- The first sample only sets the baseline (a tracker reload mid-session is
-- not a rewind), and a forward jump faster than real time allows is a state
-- load: a savestate from later in the run, or one loaded right after BizHawk
-- restarted.
local function testFrameContinuityDetectsForwardJump()
    withRestores(function(stubGlobal, _)
        local utils = dofile(Roguemon.extensionDir .. "leaderboard" .. FileManager.slash
            .. "modules" .. FileManager.slash .. "LeaderboardUtils.lua")
        local frame = 500000
        local now = 1000
        stubGlobal("emu", { framecount = function() return frame end })
        stubGlobal("os", setmetatable({ time = function() return now end }, { __index = os }))

        assert(utils.checkFrameContinuity(), "First sample reported as a discontinuity")
        frame = frame + 30
        assert(utils.checkFrameContinuity(), "Normal poll reported as a discontinuity")
        frame = frame + 200000
        assert(not utils.checkFrameContinuity(), "Forward state load not reported")
        frame = frame + 30
        assert(utils.checkFrameContinuity(), "Forward jump reported twice; baseline did not resync")
        -- 100 s of real time at 60x speed is play, not a jump.
        now = now + 100
        frame = frame + 100 * 60 * 60
        assert(utils.checkFrameContinuity(), "Fast-forwarded play reported as a state load")
    end)
    return true
end

-- The beacon decoder reproduces the version 2 golden vector pinned by the
-- ROM's leaderboard_signature.c and the leaderboard's signature.test.ts.
local function testBeaconDecodesGoldenVector()
    withRestores(function(stubGlobal, stubField)
        local hex = "024de9354e04030001040066001900001a000000004d00240046003b0012002c000c"
            .. "d600ea021603e7020b032201fe00040503ab0100000000"
            .. "2800eb7e16820befddee070000000100010d76322e332e322d626574612e30"
        local base = 0x02030000
        local mem = {}
        local n = 0
        for byteHex in hex:gmatch("..") do
            mem[base + n] = tonumber(byteHex, 16)
            n = n + 1
        end
        stubField(GameSettings, "leaderboardEventBeaconAddr", base)
        stubField(GameSettings, "leaderboardBeaconLengthOffset", 200)
        stubField(GameSettings, "leaderboardBeaconSignatureOffset", 204)
        stubField(GameSettings, "leaderboardBeaconBufferMax", 91)
        mem[base + 200] = n
        stubGlobal("Memory", {
            readbyte = function(addr) return assert(mem[addr], "unmapped read") end,
            readdword = function(addr)
                assert(addr == base + 204, "unexpected dword read")
                return 0x954b7cd3
            end,
        })

        local e = Roguemon.Leaderboard.LeaderboardBeacon.read()

        assert(e.rom_uid == "1312155981", "rom_uid " .. tostring(e.rom_uid))
        assert(e.event_action == "loss", "event_action " .. tostring(e.event_action))
        assert(e.current_trainer == 102, "current_trainer " .. tostring(e.current_trainer))
        assert(e.pokemon_id == 25 and e.level == 26, "pokemon_id/level")
        assert(e.hp == 77 and e.hp_current == 40, "hp/hp_current")
        assert(e.move_4_id == 779 and e.held_item == 427, "move_4_id/held_item")
        assert(e.is_shiny == false and e.is_classic == false, "flags")
        assert(e.rom_seed == "-1234567890123456789", "rom_seed " .. tostring(e.rom_seed))
        assert(e.event_seq == 7 and e.api_count == 1, "event_seq/api_count")
        assert(e.terminate_reason == "api", "terminate_reason " .. tostring(e.terminate_reason))
        assert(e.release_tag == "v2.3.2-beta.0", "release_tag " .. tostring(e.release_tag))
        assert(e.event_signature == "954b7cd3", "event_signature " .. tostring(e.event_signature))
    end)
    return true
end

-- An unexplained savestate load retires the run through the shared ROM handler
-- rather than only silencing the uploader: `disabled` would gate onRomEvent out
-- before the ROM's own terminal LOSS could reach the backend.
local function testUnexpectedRewindEndsRun()
    withRestores(function(_, stubField)
        local lb = Roguemon.Leaderboard
        local calls = stubActiveLeaderboard(stubField, { continuous = false })

        lb.checkForFrameSkip()

        assert(calls.endRun == 1, string.format("Expected 1 end-run command, got %d", calls.endRun))
        assert(calls.reasons[1] == "savestate", "Expected terminate reason savestate")
        assert(#calls.popups == 1, string.format("Expected 1 popup, got %d", #calls.popups))
        assert(lb.disabled == false, "Savestate detection must not disable the leaderboard")
    end)
    return true
end

local function testUnexpectedRewindIgnoredWhenRunAlreadyEnded()
    withRestores(function(_, stubField)
        local calls = stubActiveLeaderboard(stubField, { continuous = false, runEnded = true })

        Roguemon.Leaderboard.checkForFrameSkip()

        assert(calls.endRun == 0, "Already-ended run should not be retired again")
        assert(#calls.popups == 0, "Already-ended run should not re-prompt")
    end)
    return true
end

-- The tower / randomizing maps rewind legitimately: RunManager.LoadNextRom
-- saves a state, reopens the ROM, and restores it.
local function testExemptMapsSkipDetection()
    withRestores(function(_, stubField)
        local calls = stubActiveLeaderboard(stubField, { continuous = false, mapId = 281 })

        Roguemon.Leaderboard.checkForFrameSkip()

        assert(calls.endRun == 0, "Randomizing map rewind should not retire the run")
        assert(#calls.popups == 0, "Randomizing map rewind should not popup")
    end)
    return true
end

-- A consented tracker rewind publishes on the poll AFTER the restore (the
-- command queue lives in EWRAM the restore overwrites), and is not also
-- reported as an unexplained load. Continuity is true here because crash
-- recovery restores a state whose frame count is ahead of a fresh session's.
local function testPendingRewindDqDrainsWithoutPopup()
    withRestores(function(_, stubField)
        local lb = Roguemon.Leaderboard
        local calls = stubActiveLeaderboard(stubField, { pendingRewindDq = "battle_retry", continuous = true })

        lb.checkForFrameSkip()

        assert(calls.endRun == 1, string.format("Expected 1 end-run command, got %d", calls.endRun))
        assert(calls.reasons[1] == "battle_retry", "Expected the latched terminate reason")
        assert(calls.clearedDq == 1, "Pending DQ file was not cleared")
        assert(#calls.popups == 0, "Consented rewind should not report an unexplained load")
        assert(lb.pendingRewindDq == false, "Pending rewind DQ latch was not drained")

        lb.checkForFrameSkip()
        assert(calls.endRun == 1, "Drained latch fired a second time")
    end)
    return true
end

-- Already-retired run: no prompt (nothing left to end) but the latch still
-- arms, because the restore can put the ROM back into a state where its
-- run-ended flag is clear.
local function testStateRestoreGateDefersPublishAndArmsLatch()
    withRestores(function(_, stubField)
        local lb = Roguemon.Leaderboard
        local calls = stubActiveLeaderboard(stubField, { runEnded = true })

        local proceed = lb.confirmStateRestoreWillEndRun("Retrying this battle", "Retry battle (end run)", "battle_retry")

        assert(proceed == true, "Restore should proceed when the run is already ended")
        assert(lb.pendingRewindDq == "battle_retry", "Restore gate did not arm the deferred DQ")
        assert(calls.savedDq == "battle_retry", "Deferred DQ was not saved to disk")
        assert(calls.endRun == 0, "Restore gate must defer the publish past the rewind")
    end)
    return true
end

local function testStateRestoreGateNoOpWhenLeaderboardInactive()
    withRestores(function(_, stubField)
        local lb = Roguemon.Leaderboard
        local calls = stubActiveLeaderboard(stubField, { enabled = false })

        local proceed = lb.confirmStateRestoreWillEndRun("Retrying this battle", "Retry battle (end run)", "battle_retry")

        assert(proceed == true, "Restore should proceed with the leaderboard off")
        assert(calls.savedDq == nil, "Inactive leaderboard should not save a DQ")
        assert(lb.pendingRewindDq == false, "Inactive leaderboard should not arm a DQ")
        assert(calls.endRun == 0, "Inactive leaderboard should not retire a run")
    end)
    return true
end

-- Rules enforcement off must make the tracker side inert on the same poll the
-- ROM's own gate latches, not merely grey the checkbox out.
local function testRulesOffDeactivatesLeaderboard()
    withRestores(function(_, stubField)
        local calls = stubActiveLeaderboard(stubField, { rulesEnforced = false, continuous = false })

        Roguemon.Leaderboard.checkForFrameSkip()

        assert(calls.endRun == 0, "Inactive leaderboard should not enqueue commands")
        assert(#calls.popups == 0, "Inactive leaderboard should not popup")
    end)
    return true
end

-- areRulesEnforced defaults to enforced until the ROM publishes any field
-- (changeCounter stays 0 on a cold-boot EWRAM mirror). A raw rulesEnforced=0
-- before that means "not derived yet", not "rules off", so it must read as
-- enforced, otherwise a mid-run reopen drops the leaderboard before the ROM's
-- overworld-idle derive pass runs. Once the ROM has published, the mirror is
-- authoritative.
local function testRulesEnforcedDefaultsToTrue()
    withRestores(function(_, stubField)
        local tdm = Roguemon.TrackerDataManager
        stubField(tdm, "State", {})
        assert(tdm.areRulesEnforced() == true, "Unread ROM state must default to enforced")
        stubField(tdm, "State", { rulesEnforced = 0 })
        assert(tdm.areRulesEnforced() == true, "Cold mirror (no publish yet) must default to enforced")
        stubField(tdm, "State", { rulesEnforced = 0, changeCounter = 7 })
        assert(tdm.areRulesEnforced() == false, "Published rulesEnforced=0 must read as not enforced")
        stubField(tdm, "State", { rulesEnforced = 1, changeCounter = 7 })
        assert(tdm.areRulesEnforced() == true, "Published rulesEnforced=1 must read as enforced")
    end)
    return true
end

function LeaderboardTests.run()
    Utils.printDebug("[TEST] Running leaderboard tests")
    local tests = Roguemon.Tests

    local results = {
        tests.runTest("frame continuity resyncs baseline", testFrameContinuityResyncsBaseline),
        tests.runTest("frame continuity detects forward jump", testFrameContinuityDetectsForwardJump),
        tests.runTest("beacon decodes golden vector", testBeaconDecodesGoldenVector),
        tests.runTest("unexpected rewind ends run", testUnexpectedRewindEndsRun),
        tests.runTest("rewind ignored when run already ended", testUnexpectedRewindIgnoredWhenRunAlreadyEnded),
        tests.runTest("exempt maps skip detection", testExemptMapsSkipDetection),
        tests.runTest("pending rewind DQ drains without popup", testPendingRewindDqDrainsWithoutPopup),
        tests.runTest("state restore gate defers publish", testStateRestoreGateDefersPublishAndArmsLatch),
        tests.runTest("state restore gate no-op when inactive", testStateRestoreGateNoOpWhenLeaderboardInactive),
        tests.runTest("rules off deactivates leaderboard", testRulesOffDeactivatesLeaderboard),
        tests.runTest("rules enforced defaults to true", testRulesEnforcedDefaultsToTrue),
    }

    local allPassed = true
    for _, ok in ipairs(results) do
        if not ok then
            allPassed = false
            break
        end
    end

    if not allPassed then
        Utils.printDebug("[WARN] Leaderboard tests completed with failures (see above)")
    else
        Utils.printDebug("[TEST] Leaderboard tests passed")
    end
end

return LeaderboardTests
