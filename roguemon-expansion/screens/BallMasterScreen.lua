-- Ball Master in battle: throw balls one at a time and watch the stat stages
-- they raise, without going back to the battle screen between throws. Opened
-- by "Use" on Ball Master in the Inventory; Back (or L+R) returns there.

local self = {}

local BaseTempScreen = dofile(Roguemon.extensionDir .. "screens" .. FileManager.slash .. "BaseTempScreen.lua")
BaseTempScreen.mixin(self)

local MASTER_BALL_ICON = "master-ball.png"
local ICON_SIZE = 24
local ROW_TOP_Y = 50
local ROW_HEIGHT = 10
local NEUTRAL_STAGE = 6

-- The rows, in the battle screen's order, then the two it does not show. index
-- is the stat's place in gBattleMons' stat stages (the ROM's STAT_ order: Speed
-- before the special stats); key is the tracker's stat key, nil for the stats
-- that have no value.
local STAT_ROWS = {
    { label = "ATK", index = 1, key = "atk" },
    { label = "DEF", index = 2, key = "def" },
    { label = "SPA", index = 4, key = "spa" },
    { label = "SPD", index = 5, key = "spd" },
    { label = "SPE", index = 3, key = "spe" },
    { label = "ACC", index = 6 },
    { label = "EVA", index = 7 },
}

function self.show()
    Program.changeScreenView(self)
    Program.redraw(true)
end

--- Each row's label, the chosen mon's stat (nil for ACC and EVA), its stage
--- (-6 to +6) and its nature mark: "+" for the stat the nature raises, "-" for
--- the one it lowers, nil otherwise, as the battle screen marks them.
function self.getStatRows()
    local stages = Roguemon.BallMasterManager.getPlayerStatStages()
    local pokemon = Battle.getViewedPokemon(true)
    local rows = {}
    for _, def in ipairs(STAT_ROWS) do
        local nature
        if def.key and pokemon and pokemon.nature then
            local multiplier = Utils.getNatureMultiplier(def.key, pokemon.nature)
            if multiplier == 1.1 then
                nature = "+"
            elseif multiplier == 0.9 then
                nature = "-"
            end
        end
        rows[#rows + 1] = {
            label = def.label,
            value = def.key and pokemon and pokemon.stats and pokemon.stats[def.key] or nil,
            stage = stages and stages[def.index] and (stages[def.index] - NEUTRAL_STAGE) or 0,
            nature = nature,
        }
    end
    return rows
end

local function stageText(stage)
    if stage > 0 then
        return "+" .. stage
    end
    return tostring(stage)
end

-- The battle screen's nature colors: the label, and the value unless "Color
-- stat numbers by nature" is off.
local function natureColor(nature)
    if nature == "+" then
        return Theme.COLORS["Positive text"]
    elseif nature == "-" then
        return Theme.COLORS["Negative text"]
    end
    return Theme.COLORS["Default text"]
end

local function stageColor(stage)
    if stage > 0 then
        return Theme.COLORS["Positive text"]
    elseif stage < 0 then
        return Theme.COLORS["Negative text"]
    end
    return Theme.COLORS["Default text"]
end

function self.drawScreen()
    local canvas, suppressButtons = self.beginDraw()
    local x = canvas.x

    Drawing.drawText(x + 6, 8, "Ball Master", Theme.COLORS["Header text"], canvas.shadow)
    Drawing.drawImage(Roguemon.Paths.IMAGES_DIRECTORY .. MASTER_BALL_ICON, x + 4, 20, ICON_SIZE, ICON_SIZE)
    Drawing.drawText(x + 32, 28, string.format("Balls left: %d", Roguemon.BallMasterManager.getBallPocketCount()),
        Theme.COLORS["Default text"], canvas.shadow)

    for i, row in ipairs(self.getStatRows()) do
        local y = ROW_TOP_Y + (i - 1) * ROW_HEIGHT
        local labelColor = natureColor(row.nature)
        Drawing.drawText(x + 6, y, row.label, labelColor, canvas.shadow)
        -- The nature's superscript mark, where the battle screen draws it.
        if row.nature then
            local symbol = row.nature == "+" and "+" or Constants.BLANKLINE
            Drawing.drawText(x + 6 + 16, y - 1, symbol, labelColor, nil, 5, Constants.Font.FAMILY)
        end
        if row.value then
            local valueColor = Options["Color stat numbers by nature"] and labelColor or Theme.COLORS["Default text"]
            Drawing.drawNumber(x + 6 + 25, y, row.value, 3, valueColor, canvas.shadow)
        end
        Drawing.drawChevronsVerticalIntensity(x + 50, y + 4, row.stage, 3, 4, 2, 1, 2)
        Drawing.drawText(x + 58, y, stageText(row.stage), stageColor(row.stage), canvas.shadow)
    end

    self.Buttons.Use.textColor = Roguemon.BallMasterManager.canUse() and "Default text" or "Intermediate text"
    self.drawButtons(suppressButtons, self.Buttons)
end

self.Buttons = {
    Use = {
        type = Constants.ButtonTypes.FULL_BORDER,
        getText = function() return "Use" end,
        textColor = "Default text",
        boxColors = { "Default text" },
        box = { Constants.SCREEN.WIDTH + Constants.SCREEN.MARGIN + 6, ROW_TOP_Y + #STAT_ROWS * ROW_HEIGHT + 6, 22, 11 },
        onClick = function()
            if Roguemon.BallMasterManager.canUse() then
                Roguemon.BallMasterManager.use()
            end
            Program.redraw(true)
        end,
    },
    Back = Drawing.createUIElementBackButton(function()
        Program.changeScreenView(Roguemon.Screens.SpecialRedeemScreen)
    end, "Default text"),
}

function self.checkInput(xmouse, ymouse)
    Input.checkButtonsClicked(xmouse, ymouse, self.Buttons or {})
end

return self
