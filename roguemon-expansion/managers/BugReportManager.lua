--- Writes a bug report folder a player can send in: savestates from the freeze
--- and from before it, the extension's recent log lines, the tracker's settings
--- and a summary of the run, the build and the software it runs on. Of the
--- randomizer log it takes only the first three lines, which a sealed log keeps
--- readable: the seed and settings rebuild the rest, and unsealing the log would
--- end a leaderboard run.

local BugReportManager = {}

BugReportManager.FOLDER = "bug_reports"
BugReportManager.RESTORE_POINTS_KEPT = 2
-- The bug report site's upload route (bugreport-site/ in the meta repo; its
-- .env names the same hosts as DEV_SITE_URL and PROD_SITE_URL). Working
-- copies and alphas send to the test site.
BugReportManager.UPLOAD_URLS = {
    test = "https://bugreport.ds576.co/api/reports",
    release = "https://bugreport.roguemon.gg/api/reports",
}
BugReportManager.UPLOAD_RESPONSE = "upload-response.json"
BugReportManager.UPLOAD_ID_FILE = "upload-id.txt"
BugReportManager.DESCRIPTION_FILE = "description.txt"
BugReportManager.DESCRIPTION_MAX = 2000
-- The newest log lines a report's transcript.txt keeps, and its byte limit:
-- under the report format's 128 KiB for transcript.txt (bugreport-site/
-- report-format.json in the meta repo), so an upload stays inside its total.
BugReportManager.TRANSCRIPT_LINES = 1000
BugReportManager.TRANSCRIPT_MAX_BYTES = 120 * 1024

function BugReportManager.folderName(romBaseName, time)
    return string.format("%s_%s", romBaseName, os.date("%Y%m%d-%H%M%S", time))
end

--- The n newest restore points, newest first, without reordering the time
--- machine's own list.
function BugReportManager.newestRestorePoints(points, n)
    local sorted = {}
    for _, rp in ipairs(points) do
        sorted[#sorted + 1] = rp
    end
    table.sort(sorted, function(a, b) return a.timestamp > b.timestamp end)
    local out = {}
    for i = 1, math.min(n, #sorted) do
        out[i] = sorted[i]
    end
    return out
end

--- The run's seed from the ROM's two config words, as the signed 64-bit
--- number the randomizer log prints.
function BugReportManager.romSeed(hi, lo)
    return (hi << 32) | (lo & 0xFFFFFFFF)
end

function BugReportManager.seedLine(romSeed, logSeed)
    if logSeed == nil then
        return string.format("seed: %d (no randomizer log seed)", romSeed)
    elseif logSeed == romSeed then
        return string.format("seed: %d (the randomizer log matches)", romSeed)
    end
    return string.format("seed: %d (the randomizer log is for seed %d, another run)", romSeed, logSeed)
end

local UTF8_BOM = "\239\187\191"

--- The randomizer version, seed and settings string from the first lines of a
--- randomizer log; a field the text does not have is nil.
function BugReportManager.parseLogHeader(text)
    if text:sub(1, 3) == UTF8_BOM then
        text = text:sub(4)
    end
    local header = {}
    local n = 0
    for line in text:gmatch("[^\r\n]+") do
        header.version = header.version or line:match("^Randomizer Version:%s*(.-)%s*$")
        header.seed = header.seed or math.tointeger(tonumber(line:match("^Random Seed:%s*(%-?%d+)%s*$")))
        header.settings = header.settings or line:match("^Settings String:%s*(%S+)%s*$")
        n = n + 1
        if n == 3 then
            break
        end
    end
    return header
end

--- Replaces the player's profile folder in paths with %USERPROFILE%, in either
--- slash style: a Windows path names the player's account.
function BugReportManager.redactUserPaths(text, profile)
    if profile == nil or profile == "" then
        return text
    end
    local function literal(str)
        return (str:gsub("%p", "%%%0"))
    end
    text = text:gsub(literal(profile), "%%USERPROFILE%%")
    return (text:gsub(literal((profile:gsub("\\", "/"))), "%%USERPROFILE%%"))
end

function BugReportManager.formatOptions(defs, getValue)
    local lines = {}
    for _, def in ipairs(defs) do
        lines[#lines + 1] = string.format("%s = %s\n", def.key, tostring(getValue(def.key)))
    end
    return table.concat(lines)
end

--- The report's summary text from the values write() gathers.
function BugReportManager.formatSummary(info)
    local others = #info.otherExtensions > 0 and table.concat(info.otherExtensions, ", ") or "none"
    local lines = {
        "RogueMon bug report",
        "made: " .. info.made,
        "",
        "[run]",
        info.seedLine,
        string.format("run: %s (ascension %d, type index %d)", info.run, info.ascension, info.typeIndex),
        "settings string: " .. (info.settingsString or "none (no randomizer log)"),
        "randomizer: " .. (info.randomizerVersion or "unknown (no randomizer log)"),
        "ROM version: " .. info.romVersion,
        string.format("ROM: %s, %d bytes, SHA-1 %s", info.romName, info.romSize, info.romHash),
        string.format("config stamp: 0x%08X (extension expects 0x%08X)", info.configStamp, info.configStampExpected),
        string.format("run stamp: 0x%08X", info.runStamp),
        "",
        "[software]",
        string.format("OS: %s (%s)", info.os, info.osVersion),
        "Java: " .. (info.java or "not found"),
        "BizHawk: " .. info.bizhawk,
        "tracker: " .. info.tracker,
        "RogueMon extension: " .. info.extension,
        "other extensions: " .. others,
        "",
        "[game]",
        "frame: " .. tostring(info.frame),
        "map: " .. tostring(info.map),
        "in battle: " .. tostring(info.inBattle),
        "",
        "[states]",
    }
    for _, line in ipairs(info.states) do
        lines[#lines + 1] = line
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "[RogueMon options]"
    return table.concat(lines, "\n") .. "\n" .. info.options
end

local function nameOf(entries, id)
    local entry = entries[id]
    return entry and entry.name or string.format("#%d", id)
end

--- What a raw tracker event line says, with names in place of ids; nil for
--- any other line, and for modes that carry no ids worth naming.
function BugReportManager.describeEvent(text)
    local mode, battler, a, b = text:match("^%[TrackerEvent%]%[raw%] seq=%d+ mode=(%d+) battler=(%d+) a=(%d+) b=(%d+)$")
    if mode == nil then
        return nil
    end
    mode, battler, a, b = tonumber(mode), tonumber(battler), tonumber(a), tonumber(b)
    local modes = Roguemon.Core.Battle.TrackerEventModes
    if mode == modes.MOVE_USED then
        return string.format("battler %d: %s used %s", battler, nameOf(PokemonData.Pokemon, a), nameOf(MoveData.Moves, b))
    elseif mode == modes.MOVE_REVEALED then
        return string.format("battler %d: %s was handed %s", battler, nameOf(PokemonData.Pokemon, a), nameOf(MoveData.Moves, b))
    elseif mode == modes.ABILITY_REVEALED then
        return string.format("battler %d: %s has %s", battler, nameOf(PokemonData.Pokemon, a), nameOf(AbilityData.Abilities, b))
    elseif mode == modes.DAMAGE_DEALT then
        return string.format("battler %d: %s did %d damage", battler, nameOf(MoveData.Moves, a), b)
    elseif mode == modes.STAT_CHANGED then
        return string.format("battler %d: stat stages changed", battler)
    elseif mode == modes.MOVE_LEARNED then
        return string.format("party slot %d learned %s at level %d", battler, nameOf(MoveData.Moves, a), b)
    end
    return nil
end

function BugReportManager.formatTranscript(entries)
    local lines = {}
    for _, entry in ipairs(entries) do
        local described = BugReportManager.describeEvent(entry.text)
        if described ~= nil then
            lines[#lines + 1] = string.format("%d\t%s\t= %s\n", entry.frame, entry.text, described)
        else
            lines[#lines + 1] = string.format("%d\t%s\n", entry.frame, entry.text)
        end
    end
    return table.concat(lines)
end

---- The newest whole lines of `text`, at most `maxLines` of them and
--- `maxBytes` bytes in all, under a note saying how many were kept when older
--- ones are cut.
function BugReportManager.newestLines(text, maxLines, maxBytes)
    local lines = {}
    for line in text:gmatch("[^\n]*\n") do
        lines[#lines + 1] = line
    end
    if #lines <= maxLines and #text <= maxBytes then
        return text
    end
    local kept, bytes = {}, 0
    -- The note's length for the largest count it can show.
    local noteBytes = #string.format("[older lines cut: the newest %d of %d kept]\n", #lines, #lines)
    for i = #lines, 1, -1 do
        if #kept == maxLines or bytes + #lines[i] + noteBytes > maxBytes then
            break
        end
        table.insert(kept, 1, lines[i])
        bytes = bytes + #lines[i]
    end
    return string.format("[older lines cut: the newest %d of %d kept]\n", #kept, #lines) .. table.concat(kept)
end

-- Saves each { id, path } in-memory state to its file. Saving one means
--- loading it, so the live state is kept aside first and loaded back last,
--- even when a save fails: the player's game must never be left on an old
--- state. The failure is raised again afterwards.
function BugReportManager.exportStates(states)
    local frozen = memorysavestate.savecorestate()
    local ok, err = pcall(function()
        for _, state in ipairs(states) do
            memorysavestate.loadcorestate(state.id)
            savestate.save(state.path, true)
        end
    end)
    memorysavestate.loadcorestate(frozen)
    memorysavestate.removestate(frozen)
    if not ok then
        error(err, 0)
    end
end

local function writeFile(path, data)
    local f, err = io.open(path, "wb")
    if not f then
        error(string.format("Could not write %s: %s", path, tostring(err)), 0)
    end
    f:write(data)
    f:close()
end

local function readFile(path)
    local f = io.open(path, "rb")
    if not f then
        return nil
    end
    local data = f:read("a")
    f:close()
    return data
end

-- The first line of `java -version`, run the way the tracker runs Java to
-- randomize (Options.PATHS["Java Path"], else "java" on the PATH); nil when it
-- does not run. Java prints its version to stderr.
local function javaVersion(scratchPath)
    local javaPath = Options.PATHS["Java Path"]
    if Utils.isNilOrEmpty(javaPath) then
        javaPath = "java"
    end
    local ok = FileManager.tryOsExecute(javaPath .. " -version", scratchPath)
    local err = readFile(scratchPath)
    os.remove(scratchPath)
    if not ok or err == nil then
        return nil
    end
    return err:match("^[^\r\n]+")
end

-- Enabled extensions other than RogueMon, as "name version", sorted.
local function otherExtensions()
    local out = {}
    for key, extension in pairs(CustomCode.ExtensionLibrary) do
        if extension.isEnabled and key ~= "RoguemonExpansion" then
            out[#out + 1] = string.format("%s %s", extension.selfObject.name, extension.selfObject.version)
        end
    end
    table.sort(out)
    return out
end

-- UTF-8 sequences the report format refuses in text (textForbidden in the meta
-- repo's bugreport-site/report-format.json): C0 controls but tab and line
-- breaks, DEL, C1 controls, bidi marks, embeddings and isolates, line
-- separators and the byte order mark. A pasted one would get the whole report
-- refused, and it means nothing in a description.
local FORBIDDEN_IN_TEXT = {
    "[%z\1-\8\11\12\14-\31\127]",
    "\194[\128-\159]",
    "\226\128[\142\143\168-\174]",
    "\226\129[\166-\169]",
    "\239\187\191",
}

--- The player's description as description.txt holds it, or nil for a blank
--- box: line endings normalized, characters the report format refuses
--- dropped, blank space trimmed, and anything past DESCRIPTION_MAX bytes cut
--- with a note saying so.
function BugReportManager.descriptionText(input)
    if input == nil then
        return nil
    end
    local text = input:gsub("\r\n", "\n"):gsub("\r", "\n")
    for _, pattern in ipairs(FORBIDDEN_IN_TEXT) do
        text = text:gsub(pattern, "")
    end
    text = text:match("^%s*(.-)%s*$")
    if text == "" then
        return nil
    end
    local max = BugReportManager.DESCRIPTION_MAX
    if #text > max then
        -- Back off to the start of a UTF-8 character.
        local cut = max
        while cut > 0 and (text:byte(cut + 1) or 0) >= 0x80 and (text:byte(cut + 1) or 0) < 0xC0 do
            cut = cut - 1
        end
        text = text:sub(1, cut) .. string.format("\n[cut at %d characters]", max)
    end
    return text .. "\n"
end

--- Saves the description box's text into the report, adding it to `files`.
function BugReportManager.saveDescription(folder, files, input)
    local text = BugReportManager.descriptionText(input)
    if text == nil then
        return
    end
    writeFile(folder .. FileManager.slash .. BugReportManager.DESCRIPTION_FILE, text)
    files[#files + 1] = BugReportManager.DESCRIPTION_FILE
end

--- The upload route for a ROM version.
function BugReportManager.uploadUrl(romVersion)
    if Roguemon.isWorkingCopyVersion(romVersion) or romVersion:find("alpha", 1, true) ~= nil then
        return BugReportManager.UPLOAD_URLS.test
    end
    return BugReportManager.UPLOAD_URLS.release
end

--- The curl command that uploads `files` from `folder`. It runs inside the
--- folder and names the files bare, so a player's path cannot break curl's
--- -F syntax (which reads ; and , in it).
function BugReportManager.uploadCommand(folder, files, url, osName)
    if folder:find('"', 1, true) then
        error("The report folder's path has a quote in it: " .. folder, 0)
    end
    local parts = {}
    if osName == "Windows" then
        parts[1] = string.format('cd /d "%s" && curl --ssl-no-revoke -sS', folder)
    else
        parts[1] = string.format('cd "%s" && curl -sS', folder)
    end
    parts[#parts + 1] = string.format('--max-time 60 -o "%s"', BugReportManager.UPLOAD_RESPONSE)
    for _, name in ipairs(files) do
        if not name:match("^[%w][%w%._%-]*$") then
            error("Not a plain file name: " .. name, 0)
        end
        parts[#parts + 1] = string.format('-F "file=@%s"', name)
    end
    parts[#parts + 1] = string.format('"%s"', url)
    return table.concat(parts, " ")
end

--- The report id from the server's answer, or nil and a message to show.
function BugReportManager.parseUploadResponse(text)
    if text == nil or text == "" then
        return nil, "No answer from the bug report server. Check your internet connection and try again."
    end
    local ok, decoded = pcall(FileManager.JsonLibrary.decode, text)
    if ok and type(decoded) == "table" then
        if type(decoded.id) == "string" then
            return decoded.id
        end
        if type(decoded.error) == "string" then
            return nil, "The bug report server refused the upload: " .. decoded.error
        end
    end
    return nil, "Unexpected answer from the bug report server:\n" .. text:sub(1, 300)
end

--- Writes the report and returns its folder path and the names of the files
--- in it. Raises on any failure.
function BugReportManager.write()
    local now = os.time()
    -- Named after the RogueMon ROM the tracker runs (roguemon_split).
    local romBaseName = Roguemon.Paths.ROGUEMON_ROM:match("([^/\\]+)%.gba$")
    local folder = FileManager.prependDir(BugReportManager.FOLDER .. FileManager.slash
        .. BugReportManager.folderName(romBaseName, now))
    FileManager.createFolder(folder)
    if not FileManager.folderExists(folder) then
        error("Could not create the folder " .. folder, 0)
    end
    local function inFolder(name)
        return folder .. FileManager.slash .. name
    end
    local profile = Main.OS == "Windows" and os.getenv("USERPROFILE") or os.getenv("HOME")

    client.screenshot(inFolder("screenshot.png"))
    savestate.save(inFolder("frozen.State"), true)
    local files = { "screenshot.png", "frozen.State" }

    local exports = {}
    local stateLines = { "frozen.State: when the report was made" }
    if GameOverScreen.battleStartSaveState ~= nil then
        exports[#exports + 1] = { id = GameOverScreen.battleStartSaveState, path = inFolder("battle-start.State") }
        stateLines[#stateLines + 1] = "battle-start.State: the start of the latest battle"
    else
        stateLines[#stateLines + 1] = "battle-start.State: none (no battle since the tracker started)"
    end
    if Options["Enable restore points"] then
        local newest = BugReportManager.newestRestorePoints(TimeMachineScreen.RestorePoints, BugReportManager.RESTORE_POINTS_KEPT)
        for i, rp in ipairs(newest) do
            local name = string.format("restore-point-%d.State", i)
            exports[#exports + 1] = { id = rp.id, path = inFolder(name) }
            stateLines[#stateLines + 1] = string.format("%s: \"%s\", made %d seconds before the report",
                name, rp.label, now - rp.timestamp)
        end
        if #newest == 0 then
            stateLines[#stateLines + 1] = "restore points: on, none made yet"
        end
    else
        stateLines[#stateLines + 1] = "restore points: off in the tracker's settings"
    end
    BugReportManager.exportStates(exports)
    for _, export in ipairs(exports) do
        files[#files + 1] = export.path:match("[^/\\]+$")
    end

    local transcript = BugReportManager.formatTranscript(Roguemon.Core.Utils.logRing:entries())
    transcript = BugReportManager.redactUserPaths(transcript, profile)
    writeFile(inFolder("transcript.txt"), BugReportManager.newestLines(transcript,
        BugReportManager.TRANSCRIPT_LINES, BugReportManager.TRANSCRIPT_MAX_BYTES))
    files[#files + 1] = "transcript.txt"

    local settingsPath = FileManager.prependDir(FileManager.Files.SETTINGS)
    local settings = readFile(settingsPath)
    if settings == nil then
        error("Could not read " .. settingsPath, 0)
    end
    writeFile(inFolder("tracker-settings.ini"), BugReportManager.redactUserPaths(settings, profile))
    files[#files + 1] = "tracker-settings.ini"

    local logHeader = BugReportManager.parseLogHeader(readFile(Roguemon.LogManager.getCurrentLogPath()) or "")
    local Environment = luanet.import_type("System.Environment")
    local summary = BugReportManager.formatSummary({
        made = os.date("%Y-%m-%d %H:%M:%S", now),
        seedLine = BugReportManager.seedLine(
            BugReportManager.romSeed(GameSettings.roguemonSeedHi, GameSettings.roguemonSeedLo), logHeader.seed),
        run = Roguemon.RunManager.getAscensionString(GameSettings.roguemonAscension, GameSettings.roguemonTypeStamp),
        ascension = GameSettings.roguemonAscension,
        typeIndex = GameSettings.roguemonTypeStamp,
        settingsString = logHeader.settings,
        randomizerVersion = logHeader.version,
        romVersion = GameSettings.roguemonVersionStr,
        romName = gameinfo.getromname(),
        romSize = memory.getmemorydomainsize("ROM"),
        romHash = gameinfo.getromhash(),
        configStamp = GameSettings.roguemonConfigStamp,
        configStampExpected = GameSettings.roguemonConfigStampExpected,
        runStamp = GameSettings.roguemonUidStamp,
        os = Main.OS,
        osVersion = Environment.OSVersion.VersionString,
        java = javaVersion(inFolder("java-version.txt")),
        bizhawk = client.getversion(),
        tracker = Main.TrackerVersion,
        extension = Roguemon.version,
        otherExtensions = otherExtensions(),
        frame = emu.framecount(),
        map = Program.GameData.mapId,
        inBattle = Battle.inActiveBattle(),
        states = stateLines,
        options = BugReportManager.formatOptions(Roguemon.OptionsManager.getOptionDefs(), Roguemon.OptionsManager.getValue),
    })
    writeFile(inFolder("report.txt"), summary)
    files[#files + 1] = "report.txt"

    return folder, files
end

--- Uploads a written report and returns its id. Raises with a message to show
--- on any failure.
function BugReportManager.upload(folder, files)
    local url = BugReportManager.uploadUrl(GameSettings.roguemonVersionStr)
    local responsePath = folder .. FileManager.slash .. BugReportManager.UPLOAD_RESPONSE
    local errorPath = folder .. FileManager.slash .. "upload-error.txt"
    os.remove(responsePath)
    local ok = FileManager.tryOsExecute(BugReportManager.uploadCommand(folder, files, url, Main.OS), errorPath)
    local curlError = readFile(errorPath)
    os.remove(errorPath)
    if not ok then
        error("The upload could not run:\n" .. (curlError or "curl gave no reason"), 0)
    end
    local id, message = BugReportManager.parseUploadResponse(readFile(responsePath))
    if id == nil then
        error(message, 0)
    end
    writeFile(folder .. FileManager.slash .. BugReportManager.UPLOAD_ID_FILE, id .. "\n")
    return id
end

--- Writes the report and tells the player where it is, or what went wrong.
function BugReportManager.writeAndShow()
    local ok, folder, files = pcall(BugReportManager.write)
    if not ok then
        Main.DisplayError("The bug report could not be written.\n\n" .. tostring(folder))
        return
    end
    Utils.printDebug("[BugReport] Written to %s", folder)
    local form = ExternalUI.BizForms.createForm("Bug report saved", 420, 330, 100, 20)
    form:createLabel("Your bug report is in this folder:", 15, 12, 380, 18)
    form:createTextBox(folder, 15, 32, 375, 40, "", true, false, "Vertical")
    form:createLabel("What happened? (optional)", 15, 80, 380, 18)
    local description = form:createTextBox("", 15, 100, 375, 80, "", true, false, "Vertical")
    form:createLabel("Upload sends its savestates, screenshot, log lines, settings (your folder paths"
        .. " removed) and your description to the RogueMon team, who keep them for 90 days. You get"
        .. " an ID to reference on Discord.", 15, 188, 380, 60)
    form:createButton("Upload", 15, 256, function()
        BugReportManager.saveDescription(folder, files, ExternalUI.BizForms.getText(description))
        ExternalUI.BizForms.destroyForm()
        BugReportManager.uploadAndShow(folder, files)
    end)
    form:createButton("Close", 110, 256, function()
        BugReportManager.saveDescription(folder, files, ExternalUI.BizForms.getText(description))
        ExternalUI.BizForms.destroyForm()
    end)
end

--- Uploads the report and shows its id, or what went wrong.
function BugReportManager.uploadAndShow(folder, files)
    local ok, result = pcall(BugReportManager.upload, folder, files)
    if not ok then
        Main.DisplayError("The bug report could not be uploaded. The folder is still there to zip and"
            .. " attach by hand.\n\n" .. tostring(result))
        return
    end
    Utils.printDebug("[BugReport] Uploaded as %s", result)
    local form = ExternalUI.BizForms.createForm("Bug report uploaded", 420, 180, 100, 20)
    form:createLabel("Uploaded. If you have additional context to provide, create a post on the Discord"
        .. " server's #bug-reporting channel and reference this ID:", 15, 12, 380, 48)
    form:createTextBox(result, 15, 64, 375, 24, "", false, false, "None")
    form:createButton("Close", 15, 100, function() ExternalUI.BizForms.destroyForm() end)
end

return BugReportManager
