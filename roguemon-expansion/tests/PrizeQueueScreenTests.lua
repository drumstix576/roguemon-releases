local PrizeQueueScreenTests = {}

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

-- The ROM's task ids (enum RoguemonPrizeTaskId), as GameSettings publishes them.
local TASK_IDS = {
    prizeTaskSelectId = 0, prizeTaskChoiceId = 1, prizeTaskHyperId = 2, prizeTaskArmorId = 3,
    prizeTaskBoosterModeId = 4, prizeTaskBoosterMoveId = 5, prizeTaskRerollId = 6,
    prizeTaskInvestmentId = 7, prizeTaskTeraTypeId = 8, prizeTaskMintBoostId = 9,
    prizeTaskMintNerfId = 10, prizeTaskRoguestoneId = 11, prizeTaskClairvoyanceId = 12,
    prizeTaskEvResetId = 13,
}

local function queueState(taskId)
    if taskId == nil then
        return { queueCount = 0, queueHead = 0, queueTasks = {}, flowState = 0 }
    end
    return { queueCount = 1, queueHead = 0, queueTasks = { [1] = taskId }, flowState = 0 }
end

-- Runs handleQueueScreen(new, prev) on a freshly loaded PrizeManager with
-- `current` shown. Returns how often it opened the queue screen and how often
-- it went home.
local function handle(newTask, prevTask, current)
    local opened, home = 0, 0
    withRestores(function(stubField)
        for field, id in pairs(TASK_IDS) do
            stubField(GameSettings, field, id)
        end
        local screens = setmetatable({}, { __index = function(t, k) local s = { name = k }; rawset(t, k, s); return s end })
        stubField(Roguemon, "Screens", screens)
        stubField(Roguemon, "ScreenManager", {
            isNotificationActive = function() return false end,
            returnToHomeScreen = function() home = home + 1 end,
        })
        stubField(Roguemon, "TrackerDataManager", { isChecklistActive = function() return false end })
        stubField(Program, "currentScreen", current and screens[current] or nil)
        local pm = dofile(Roguemon.extensionDir .. "managers" .. FileManager.slash .. "PrizeManager.lua")
        stubField(pm, "openQueueScreen", function() opened = opened + 1 end)
        pm.handleQueueScreen(queueState(newTask), queueState(prevTask))
    end)
    return opened, home
end

-- Weakening Contract's task opens its screen as soon as it heads the queue,
-- as every other prize task with a screen does.
local function testEvResetOpensItsScreen()
    local opened = handle(TASK_IDS.prizeTaskEvResetId, nil, "TrackerScreen")
    assert(opened == 1, "Weakening Contract's screen opened " .. opened .. " times")
end

-- Clairvoyance, already listed, as the control.
local function testClairvoyanceOpensItsScreen()
    local opened = handle(TASK_IDS.prizeTaskClairvoyanceId, nil, "TrackerScreen")
    assert(opened == 1, "Clairvoyance's screen opened " .. opened .. " times")
end

-- When the task leaves the queue with its screen still up, the tracker goes home.
local function testEvResetScreenClosesWithItsTask()
    local _, home = handle(nil, TASK_IDS.prizeTaskEvResetId, "EvResetScreen")
    assert(home == 1, "went home " .. home .. " times")
end

function PrizeQueueScreenTests.run()
    local tests = Roguemon.Tests

    local results = {
        tests.runTest("Weakening Contract opens its screen", testEvResetOpensItsScreen),
        tests.runTest("Clairvoyance opens its screen", testClairvoyanceOpensItsScreen),
        tests.runTest("Weakening Contract's screen closes with its task", testEvResetScreenClosesWithItsTask),
    }

    local allPassed = true
    for _, ok in ipairs(results) do
        if not ok then
            allPassed = false
            break
        end
    end

    if not allPassed then
        Utils.printDebug("[WARN] PrizeQueueScreen tests completed with failures (see above)")
    else
        Utils.printDebug("[TEST] PrizeQueueScreen tests passed")
    end
end

return PrizeQueueScreenTests
