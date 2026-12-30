-- A bug report carries the last lines the extension logged, so a freeze can be
-- read turn by turn. The lines are kept whether or not their topic prints to
-- the console: a player's install has TrackerEvent off.

local BugReportTests = {}

local function texts(ring)
    local out = {}
    for _, entry in ipairs(ring:entries()) do
        out[#out + 1] = entry.text
    end
    return table.concat(out, ",")
end

local function testRingKeepsNewestInOrder()
    local ring = Roguemon.Core.Utils.newLogRing(3)
    assert(texts(ring) == "", "A new ring is not empty: " .. texts(ring))
    ring:add(1, "a")
    ring:add(2, "b")
    assert(texts(ring) == "a,b", "Partly filled ring: " .. texts(ring))
    ring:add(3, "c")
    ring:add(4, "d")
    ring:add(5, "e")
    assert(texts(ring) == "c,d,e", "Full ring did not keep the newest three in order: " .. texts(ring))
    local entries = ring:entries()
    assert(entries[1].frame == 3 and entries[3].frame == 5, "Frames do not follow their lines")
    return true
end

local function testRingSkipsConsecutiveDuplicates()
    local ring = Roguemon.Core.Utils.newLogRing(5)
    ring:add(1, "a")
    ring:add(2, "a")
    ring:add(3, "b")
    ring:add(4, "a")
    assert(texts(ring) == "a,b,a", "Consecutive duplicate kept or a later repeat dropped: " .. texts(ring))
    return true
end

local function testPrintDebugRecordsFilteredLines()
    local utils = Roguemon.Core.Utils
    local ring = utils.logRing
    assert(ring ~= nil and ring.size == utils.LOG_RING_SIZE, "The extension has no log ring of LOG_RING_SIZE")

    local saved = utils.debugTopics.BugReportTest
    utils.debugTopics.BugReportTest = false
    utils.printDebug("[BugReportTest] hidden %d", 7)
    utils.debugTopics.BugReportTest = saved

    local entries = ring:entries()
    local last = entries[#entries]
    assert(last and last.text == "[BugReportTest] hidden 7",
        "A line with its topic off was not recorded: " .. tostring(last and last.text))
    assert(last.frame == emu.framecount(), "The line does not carry the frame it was logged on")

    utils.printDebug(">>>>>> [BugReportTest] too deep for the console")
    entries = ring:entries()
    assert(entries[#entries].text == ">>>>>> [BugReportTest] too deep for the console",
        "A line below the debug level was not recorded")
    return true
end

local function testFolderName()
    local mgr = Roguemon.BugReportManager
    local t = os.time({ year = 2026, month = 12, day = 19, hour = 14, min = 5, sec = 9 })
    local name = mgr.folderName("roguemon_split", t)
    assert(name == "roguemon_split_20261219-140509", "Folder name: " .. tostring(name))
    return true
end

local function testNewestRestorePoints()
    local mgr = Roguemon.BugReportManager
    local points = { { id = 1, timestamp = 10 }, { id = 2, timestamp = 30 }, { id = 3, timestamp = 20 } }
    local newest = mgr.newestRestorePoints(points, 2)
    assert(#newest == 2 and newest[1].id == 2 and newest[2].id == 3,
        "Did not pick the two newest, newest first")
    assert(points[1].id == 1 and points[2].id == 2 and points[3].id == 3,
        "Picking reordered the time machine's own list")
    assert(#mgr.newestRestorePoints({}, 2) == 0, "No restore points gave some")
    return true
end

local function testFormatTranscript()
    local mgr = Roguemon.BugReportManager
    local text = mgr.formatTranscript({ { frame = 5, text = "a" }, { frame = 9, text = "b" } })
    assert(text == "5\ta\n9\tb\n", "Transcript: " .. text)
    return true
end

-- Raw event lines carry ids; the report adds the names so a transcript reads
-- as the battle went.
local function testDescribeEvent()
    local mgr = Roguemon.BugReportManager
    local modes = Roguemon.Core.Battle.TrackerEventModes
    local species, move, ability = PokemonData.Pokemon[1].name, MoveData.Moves[1].name, AbilityData.Abilities[1].name
    local function raw(mode, battler, a, b)
        return string.format("[TrackerEvent][raw] seq=9 mode=%d battler=%d a=%d b=%d", mode, battler, a, b)
    end
    local cases = {
        { raw(modes.MOVE_USED, 0, 1, 1), string.format("battler 0: %s used %s", species, move) },
        { raw(modes.MOVE_REVEALED, 2, 1, 1), string.format("battler 2: %s was handed %s", species, move) },
        { raw(modes.ABILITY_REVEALED, 1, 1, 1), string.format("battler 1: %s has %s", species, ability) },
        { raw(modes.DAMAGE_DEALT, 1, 1, 37), string.format("battler 1: %s did 37 damage", move) },
        { raw(modes.STAT_CHANGED, 3, 0, 0), "battler 3: stat stages changed" },
        { raw(modes.MOVE_LEARNED, 4, 1, 20), string.format("party slot 4 learned %s at level 20", move) },
        { "[Startup] not an event", nil },
    }
    for _, case in ipairs(cases) do
        local got = mgr.describeEvent(case[1])
        assert(got == case[2], string.format("%s -> %s, expected %s", case[1], tostring(got), tostring(case[2])))
    end

    local text = mgr.formatTranscript({ { frame = 7, text = cases[1][1] } })
    assert(text == string.format("7\t%s\t= %s\n", cases[1][1], cases[1][2]), "Transcript line: " .. text)
    return true
end

-- The ROM holds the run's 64-bit seed as two words; the randomizer log prints
-- it as a signed decimal. A report flags a log from another run.
local function testSeedLine()
    local mgr = Roguemon.BugReportManager
    assert(mgr.romSeed(0x0000608B, 0xBD713814) == 106153295034388, "ROM seed words did not join")
    assert(mgr.romSeed(0xFFFFFFFF, 0xFFFFFFFE) == -2, "A negative seed did not join as Java's signed long")
    assert(mgr.seedLine(5, 5) == "seed: 5 (the randomizer log matches)", "Matching seeds: " .. mgr.seedLine(5, 5))
    assert(mgr.seedLine(5, 6) == "seed: 5 (the randomizer log is for seed 6, another run)",
        "Mismatched seeds: " .. mgr.seedLine(5, 6))
    assert(mgr.seedLine(5, nil) == "seed: 5 (no randomizer log seed)", "No log seed: " .. mgr.seedLine(5, nil))
    return true
end

-- The randomizer log's first three lines stay readable when it is sealed, and
-- they are all a report needs from it: the full log rebuilds from them.
local function testParseLogHeader()
    local mgr = Roguemon.BugReportManager
    local text = "\239\187\191Randomizer Version: 4.6.1\r\nRandom Seed: -42\r\nSettings String: 322ABC==\r\n\r\n--Sealed Log--\r\n"
    local header = mgr.parseLogHeader(text)
    assert(header.version == "4.6.1", "version: " .. tostring(header.version))
    assert(header.seed == -42, "seed: " .. tostring(header.seed))
    assert(header.settings == "322ABC==", "settings: " .. tostring(header.settings))
    local none = mgr.parseLogHeader("not a log\n")
    assert(none.version == nil and none.seed == nil and none.settings == nil, "A non-log gave header fields")
    return true
end

-- A Windows path names the player's account; the report keeps the rest.
local function testRedactUserPaths()
    local mgr = Roguemon.BugReportManager
    local profile = "C:\\Users\\Ash Ketchum"
    local text = "Source_ROM=C:\\Users\\Ash Ketchum\\Games\\rom.gba\nJava_Path=C:/Users/Ash Ketchum/jdk/bin/java\nOther=D:\\roms"
    local redacted = mgr.redactUserPaths(text, profile)
    assert(redacted == "Source_ROM=%USERPROFILE%\\Games\\rom.gba\nJava_Path=%USERPROFILE%/jdk/bin/java\nOther=D:\\roms",
        "Redacted: " .. redacted)
    assert(mgr.redactUserPaths(text, nil) == text, "No profile changed the text")
    assert(mgr.redactUserPaths("a%b", "a%") == "%USERPROFILE%b", "A profile with a pattern character was not taken literally")
    return true
end

local function testFormatOptions()
    local mgr = Roguemon.BugReportManager
    local defs = { { key = "Show reminders" }, { key = "Enable Leaderboard" } }
    local values = { ["Show reminders"] = true, ["Enable Leaderboard"] = false }
    local text = mgr.formatOptions(defs, function(key) return values[key] end)
    assert(text == "Show reminders = true\nEnable Leaderboard = false\n", "Options: " .. text)
    return true
end

-- The summary's layout, pinned: the reader tool and people both read it.
local function testFormatSummary()
    local mgr = Roguemon.BugReportManager
    local text = mgr.formatSummary({
        made = "2026-12-19 08:42:16",
        seedLine = "seed: 5 (the randomizer log matches)",
        run = "a1-ghost",
        ascension = 1,
        typeIndex = 7,
        settingsString = "322ABC==",
        randomizerVersion = "4.6.1",
        romVersion = "v2.3.4-beta.0",
        romName = "roguemon_split.gba",
        romSize = 33554432,
        romHash = "ABCDEF",
        configStamp = 0x2D9B4D24,
        configStampExpected = 0x2D9B4D24,
        runStamp = 0x12345678,
        os = "Windows",
        osVersion = "Microsoft Windows NT 10.0.19045.0",
        java = "openjdk version \"21.0.2\" 2024-01-16",
        bizhawk = "2.11.1",
        tracker = "9.4.0",
        extension = "v2.3.4-beta.0",
        otherExtensions = { "PixelFont 2.0", "Pivot Advisor 1.0" },
        frame = 1898,
        map = 17,
        inBattle = true,
        states = { "frozen.State: when the report was made" },
        options = "Show reminders = true\n",
    })
    local expected = table.concat({
        "RogueMon bug report",
        "made: 2026-12-19 08:42:16",
        "",
        "[run]",
        "seed: 5 (the randomizer log matches)",
        "run: a1-ghost (ascension 1, type index 7)",
        "settings string: 322ABC==",
        "randomizer: 4.6.1",
        "ROM version: v2.3.4-beta.0",
        "ROM: roguemon_split.gba, 33554432 bytes, SHA-1 ABCDEF",
        "config stamp: 0x2D9B4D24 (extension expects 0x2D9B4D24)",
        "run stamp: 0x12345678",
        "",
        "[software]",
        "OS: Windows (Microsoft Windows NT 10.0.19045.0)",
        "Java: openjdk version \"21.0.2\" 2024-01-16",
        "BizHawk: 2.11.1",
        "tracker: 9.4.0",
        "RogueMon extension: v2.3.4-beta.0",
        "other extensions: PixelFont 2.0, Pivot Advisor 1.0",
        "",
        "[game]",
        "frame: 1898",
        "map: 17",
        "in battle: true",
        "",
        "[states]",
        "frozen.State: when the report was made",
        "",
        "[RogueMon options]",
        "Show reminders = true",
        "",
    }, "\n")
    assert(text == expected, "Summary:\n" .. text)

    local bare = mgr.formatSummary({ made = "m", seedLine = "seed: 1 (no randomizer log seed)", run = "a0-typeless", ascension = 0, typeIndex = 0,
        romVersion = "v", romName = "r", romSize = 1, romHash = "h", configStamp = 1, configStampExpected = 1,
        runStamp = 0, os = "Linux", osVersion = "Unix 6.6", java = nil, bizhawk = "b", tracker = "t",
        extension = "e", otherExtensions = {}, frame = 1, map = 0, inBattle = false, states = {}, options = "" })
    assert(bare:find("\nsettings string: none (no randomizer log)\n", 1, true), "Missing log not said: " .. bare)
    assert(bare:find("\nrandomizer: unknown (no randomizer log)\n", 1, true), "Missing randomizer version not said")
    assert(bare:find("\nJava: not found\n", 1, true), "Missing Java not said")
    assert(bare:find("\nother extensions: none\n", 1, true), "No other extensions not said")
    return true
end

-- Exporting a state means loading it, so the frozen state has to come back
-- afterwards, even when an export fails partway.
local function withFakeStates(fn)
    local calls = {}
    local live = "frozen"
    local fakeMemory = {
        savecorestate = function() calls[#calls + 1] = "mem-save " .. live; return "id-" .. live end,
        loadcorestate = function(id) calls[#calls + 1] = "mem-load " .. id; live = id:gsub("^id%-", "") end,
        removestate = function(id) calls[#calls + 1] = "mem-remove " .. id end,
    }
    local fakeFile = {
        save = function(path)
            calls[#calls + 1] = "file-save " .. live .. " " .. path
            if path == "fail.State" then error("disk full") end
        end,
    }
    local savedMemory, savedFile = memorysavestate, savestate
    memorysavestate, savestate = fakeMemory, fakeFile
    local ok, err = pcall(fn)
    memorysavestate, savestate = savedMemory, savedFile
    return calls, live, ok, err
end

local function testExportStatesRestoresFrozen()
    local mgr = Roguemon.BugReportManager
    local calls, live, ok, err = withFakeStates(function()
        mgr.exportStates({ { id = "id-battle", path = "battle.State" }, { id = "id-rp1", path = "rp1.State" } })
    end)
    assert(ok, "Export failed: " .. tostring(err))
    local expected = table.concat({
        "mem-save frozen",
        "mem-load id-battle", "file-save battle battle.State",
        "mem-load id-rp1", "file-save rp1 rp1.State",
        "mem-load id-frozen", "mem-remove id-frozen",
    }, " | ")
    assert(table.concat(calls, " | ") == expected, "Export order: " .. table.concat(calls, " | "))
    assert(live == "frozen", "The frozen state is not live after the export")

    calls, live, ok, err = withFakeStates(function()
        mgr.exportStates({ { id = "id-battle", path = "fail.State" } })
    end)
    assert(not ok and tostring(err):find("disk full"), "A failed export did not raise its error: " .. tostring(err))
    assert(live == "frozen", "A failed export left an old state live")
    assert(calls[#calls] == "mem-remove id-frozen", "A failed export did not free the frozen copy")
    return true
end

-- FRLG's ROM and release Makefiles stamp an unreleased build "dev".
local function testWorkingCopyVersion()
    assert(Roguemon.isWorkingCopyVersion("dev"), "dev is not a working copy")
    assert(not Roguemon.isWorkingCopyVersion("v2.3.4-alpha.3"), "An alpha is a working copy")
    assert(not Roguemon.isWorkingCopyVersion("v2.3.4"), "A release is a working copy")
    return true
end

local function testUploadUrl()
    local m = Roguemon.BugReportManager
    assert(m.uploadUrl("dev") == m.UPLOAD_URLS.test, "A working copy does not send to the test site")
    assert(m.uploadUrl("v2.3.4-alpha.3") == m.UPLOAD_URLS.test, "An alpha does not send to the test site")
    assert(m.uploadUrl("v2.3.4-beta.0") == m.UPLOAD_URLS.release, "A beta does not send to the release site")
    assert(m.uploadUrl("v2.3.4") == m.UPLOAD_URLS.release, "A release does not send to the release site")
    return true
end

local function testUploadCommand()
    local m = Roguemon.BugReportManager
    local files = { "report.txt", "frozen.State" }
    local linux = m.uploadCommand("/home/p/my run/bug_reports/x", files, "https://h/api/reports", "Linux")
    local expected = 'cd "/home/p/my run/bug_reports/x" && curl -sS --max-time 60 -o "'
        .. m.UPLOAD_RESPONSE .. '" -F "file=@report.txt" -F "file=@frozen.State" "https://h/api/reports"'
    assert(linux == expected, "Linux command: " .. linux)
    local windows = m.uploadCommand("C:\\Users\\p\\bug_reports\\x", files, "https://h/api/reports", "Windows")
    assert(windows:find('^cd /d "C:\\Users\\p\\bug_reports\\x" && curl %-%-ssl%-no%-revoke %-sS ') ~= nil,
        "Windows command does not change drive and folder, or lacks --ssl-no-revoke: " .. windows)
    local ok = pcall(m.uploadCommand, "/x", { "../report.txt" }, "https://h", "Linux")
    assert(not ok, "A file name with a path was accepted")
    ok = pcall(m.uploadCommand, '/a"b', files, "https://h", "Linux")
    assert(not ok, "A folder with a quote was accepted")
    return true
end

local function testParseUploadResponse()
    local m = Roguemon.BugReportManager
    local id, err = m.parseUploadResponse('{"id":"20261219-hgbn7c0h3g"}')
    assert(id == "20261219-hgbn7c0h3g" and err == nil, "Id not read: " .. tostring(id) .. " " .. tostring(err))
    id, err = m.parseUploadResponse('{"error":"too many requests"}')
    assert(id == nil and err:find("too many requests", 1, true), "Server error not passed on: " .. tostring(err))
    id, err = m.parseUploadResponse(nil)
    assert(id == nil and err:find("No answer", 1, true), "Missing response not reported: " .. tostring(err))
    id, err = m.parseUploadResponse("")
    assert(id == nil and err:find("No answer", 1, true), "Empty response not reported: " .. tostring(err))
    id, err = m.parseUploadResponse("<html>error code: 1027</html>")
    assert(id == nil and err:find("error code: 1027", 1, true), "A page that is not JSON is not shown: " .. tostring(err))
    return true
end

local function testNewestLines()
    local m = Roguemon.BugReportManager
    assert(m.TRANSCRIPT_LINES == 1000, "The report keeps the newest 1000 lines")
    local short = "1\ta\n2\tb\n"
    assert(m.newestLines(short, 5, 100) == short, "A short transcript changed")
    local lines = {}
    for i = 1, 10 do
        lines[i] = string.format("%d\tline %d\n", i, i)
    end
    local text = table.concat(lines)
    local kept = m.newestLines(text, 3, 1000)
    assert(kept == "[older lines cut: the newest 3 of 10 kept]\n" .. lines[8] .. lines[9] .. lines[10],
        "Not the newest 3 lines with a note: " .. kept)
    -- The byte limit counts the note too, and never keeps part of a line.
    local byBytes = m.newestLines(text, 10, 70)
    assert(#byBytes <= 70, "Over the byte limit: " .. #byBytes)
    assert(byBytes:sub(-#lines[10]) == lines[10] and byBytes:find("^%[older lines cut: the newest %d+ of 10 kept%]\n"),
        "Not cut on whole lines: " .. byBytes)
    return true
end

local function testDescriptionText()
    local m = Roguemon.BugReportManager
    assert(m.descriptionText(nil) == nil, "No box text wrote a description")
    assert(m.descriptionText("  \r\n\t ") == nil, "A blank box wrote a description")
    local text = m.descriptionText("  The game froze\r\nafter the Safari Zone.\r\n\r\n")
    assert(text == "The game froze\nafter the Safari Zone.\n", "Not trimmed and normalized: " .. tostring(text))
    local long = m.descriptionText(string.rep("a", m.DESCRIPTION_MAX + 5))
    assert(long:sub(1, m.DESCRIPTION_MAX) == string.rep("a", m.DESCRIPTION_MAX), "The kept part changed")
    assert(long:find("[cut at " .. m.DESCRIPTION_MAX .. " characters]", 1, true) ~= nil,
        "A long description was cut without saying so: " .. long:sub(-60))
    assert(#long < m.DESCRIPTION_MAX + 60, "The cut text is still long")
    -- Characters the report format refuses (control, bidi, BOM) are dropped;
    -- tabs, line breaks and other text stay.
    local typed = "a\tb\27[31m c\0d\127e\194\155f \226\128\174g\226\128\142h\226\129\166i\239\187\191j caf\195\169 \230\151\165"
    local kept = m.descriptionText(typed)
    assert(kept == "a\tb[31m cdef ghij caf\195\169 \230\151\165\n", "Not stripped as the format needs: " .. kept)
    return true
end

function BugReportTests.run()
    Utils.printDebug("[TEST] Running bug report tests")
    local tests = Roguemon.Tests

    local results = {
        tests.runTest("log ring keeps the newest lines in order", testRingKeepsNewestInOrder),
        tests.runTest("log ring skips consecutive duplicates", testRingSkipsConsecutiveDuplicates),
        tests.runTest("printDebug records lines the console filters out", testPrintDebugRecordsFilteredLines),
        tests.runTest("report folder name", testFolderName),
        tests.runTest("newest restore points", testNewestRestorePoints),
        tests.runTest("transcript format", testFormatTranscript),
        tests.runTest("event lines get names", testDescribeEvent),
        tests.runTest("seed line flags a log from another run", testSeedLine),
        tests.runTest("log header", testParseLogHeader),
        tests.runTest("user paths are redacted", testRedactUserPaths),
        tests.runTest("RogueMon options", testFormatOptions),
        tests.runTest("summary layout", testFormatSummary),
        tests.runTest("state export puts the frozen state back", testExportStatesRestoresFrozen),
        tests.runTest("working copy version", testWorkingCopyVersion),
        tests.runTest("upload site by build", testUploadUrl),
        tests.runTest("upload command", testUploadCommand),
        tests.runTest("upload response", testParseUploadResponse),
        tests.runTest("description text", testDescriptionText),
        tests.runTest("newest transcript lines", testNewestLines),
    }

    for _, ok in ipairs(results) do
        if not ok then
            Utils.printDebug("[WARN] Bug report tests completed with failures (see above)")
            return false
        end
    end
    Utils.printDebug("[TEST] Bug report tests passed")
    return true
end

return BugReportTests
