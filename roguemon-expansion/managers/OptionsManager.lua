local self = {}

local function readMaskTmNames()
    local sb3 = Roguemon.Core and Roguemon.Core.Utils and Roguemon.Core.Utils.getSaveBlock3Addr
        and Roguemon.Core.Utils.getSaveBlock3Addr() or 0
    if sb3 == 0 then return false end
    local off = GameSettings.maskTmNamesOffset
    if not off then return false end
    return Memory.readbyte(sb3 + off) ~= 0
end

local function writeMaskTmNames(value)
    if not Roguemon.TrackerCommandManager then return end
    Roguemon.TrackerCommandManager.setMaskTmNames(value == true)
end

-- OPTION_DEFS entries either:
--   * have `default` (tdat-backed: stored in roguemon_options.tdat, mirrored in Options[key])
--   * have `valueGetter`/`valueSetter` (ROM-backed: read/written via the ROM, never touches .tdat)
-- `pageBreak = true` on an entry forces it (and any following entries until the next break)
-- onto the next page in the Options screen, regardless of fill state.
-- `confirmBeforeEnable = function() return ok end` is called by the Roguemon
-- Options screen when the user is toggling the entry OFF -> ON. Returning false
-- aborts the toggle; returning true (with any side effects already applied)
-- lets the toggle proceed. Use for one-click resolution of conflicts with
-- other settings (e.g. Open Book mode incompatibility with the leaderboard).
-- `disabledBy = function() return reason end` returns a short reason string
-- while the entry cannot be used at all, or nil when it is available. Unlike
-- confirmBeforeEnable (which only fires at the moment of a toggle) this is
-- evaluated on every draw, so it tracks state that changes outside the tracker
-- -- e.g. the ROM's rule-enforcement option. The screen greys the entry and
-- ignores clicks on it; the underlying Options value is left untouched, so the
-- player's preference is preserved for when the blocker clears.
local OPTION_DEFS = {
    { key = "Show reminders",           default = true },
    { key = "Show Egg reminders",       default = true,  parent = "Show reminders" },
    { key = "Show reminders over cap",  default = false, parent = "Show reminders" },
    { key = "Show item descriptions",   default = true,  parent = "Show reminders" },
    { key = "Enable Leaderboard",       default = true,
        disabledBy = function()
            if Roguemon.TrackerDataManager.areRulesEnforced() then return nil end
            return "needs ROM rules enforcement"
        end,
        confirmBeforeEnable = function()
            return Roguemon.Leaderboard
                and Roguemon.Leaderboard.confirmEnableWithOpenBookOff()
        end },
    { key = "Opt-out of Beta Release",  default = false },
    { key = "Display prizes on screen", default = true,  pageBreak = true },
    { key = "Display small prizes",     default = false, parent = "Display prizes on screen" },
    { key = "Display translucent prizes", default = false, parent = "Display prizes on screen" },
    { key = "Mask Gym TM names",        valueGetter = readMaskTmNames, valueSetter = writeMaskTmNames },
    { key = "Pixel-art icon shadows",   default = true },
}

function self.getOptionDefs()
    return OPTION_DEFS
end

function self.getValue(key)
    for _, def in ipairs(OPTION_DEFS) do
        if def.key == key then
            if def.valueGetter then
                return def.valueGetter()
            end
            return Options[key]
        end
    end
    return nil
end

function self.isEnabled(key)
    if self.getValue(key) == false then
        return false
    end
    for _, def in ipairs(OPTION_DEFS) do
        if def.key == key and def.parent then
            return self.getValue(def.parent) ~= false
        end
    end
    return true
end

function self.init()
    for _, def in ipairs(OPTION_DEFS) do
        if not def.valueGetter then
            Options[def.key] = def.default
        end
    end
    local saved = FileManager.readTableFromFile(Roguemon.Paths.SAVED_OPTIONS)
    if saved then
        for _, def in ipairs(OPTION_DEFS) do
            if not def.valueGetter and saved[def.key] ~= nil then
                Options[def.key] = saved[def.key]
            end
        end
    end
end

function self.save()
    local data = {}
    for _, def in ipairs(OPTION_DEFS) do
        if not def.valueGetter then
            data[def.key] = Options[def.key]
        end
    end
    FileManager.writeTableToFile(data, Roguemon.Paths.SAVED_OPTIONS)
end

function self.toggle(key)
    for _, def in ipairs(OPTION_DEFS) do
        if def.key == key then
            local newValue = not self.getValue(key)
            if def.valueSetter then
                def.valueSetter(newValue)
            else
                Options[key] = newValue
                self.save()
            end
            return newValue
        end
    end
end

return self
