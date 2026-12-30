local self = {}

function self.drawButton(button, ...)
    if button and button.boxColors == nil then
        button.boxColors = { "Upper box border", "Upper box background" }
    end
    local original = _G.__roguemonCoreOriginals and _G.__roguemonCoreOriginals["Drawing.drawButton"]
    if original then
        -- isShinyIcon is set only on the icon buttons that show one specific mon (Graphics.setShinyIconPath)
        local graphics = Roguemon.Core.Graphics
        graphics.drawingShinyIcon = button ~= nil and button.isShinyIcon ~= nil and button:isShinyIcon()
        original(button, ...)
        graphics.drawingShinyIcon = false
    end
end

-- The ROM marks a shiny trainer mon with a yellow ball in the battle-start row of
-- six (palette index 12, 255/230/57). The same colour is used here so the two
-- indicators read as one thing, and it is applied by tinting whichever list the
-- ball would otherwise use, so the Master Ball shape against Giovanni and the
-- faded fainted styling both survive.
local SHINY_BALL_COLOR = 0xFFFFE639
local SHINY_BALL_COLOR_FAINTED = 0x22FFE639

local shinyColorLists
local function getShinyColorLists()
    if not shinyColorLists then
        local function tint(base, color)
            local out = {}
            for i, c in ipairs(base) do
                out[i] = c
            end
            out[2] = color   -- index 2 is the ball's upper half in every list
            return out
        end
        shinyColorLists = {
            normal  = tint(TrackerScreen.PokeBalls.ColorList, SHINY_BALL_COLOR),
            master  = tint(TrackerScreen.PokeBalls.ColorListMasterBall, SHINY_BALL_COLOR),
            fainted = tint(TrackerScreen.PokeBalls.ColorListFainted, SHINY_BALL_COLOR_FAINTED),
        }
    end
    return shinyColorLists
end

--- Picks the colour list for one opposing team ball.
--- @param pokemon table The tracked mon for that slot (may be empty)
--- @param againstGiovanni boolean
--- @param fainted boolean
local function ballColorList(pokemon, againstGiovanni, fainted)
    if pokemon.isShiny then
        local shiny = getShinyColorLists()
        if fainted then
            return shiny.fainted
        end
        return againstGiovanni and shiny.master or shiny.normal
    end
    if fainted then
        return TrackerScreen.PokeBalls.ColorListFainted
    end
    return againstGiovanni and TrackerScreen.PokeBalls.ColorListMasterBall
        or TrackerScreen.PokeBalls.ColorList
end

-- Distance from one team ball to the next. The drawn ball can be wider (PixelFont
-- bakes a shadow into it), so neighbouring balls overlap by their shadow.
local TEAM_BALL_PITCH = 9
-- Extra pixels between one trainer's balls and the next trainer's.
local TRAINER_BALL_GAP = 4
-- Against two trainers each gets at most half the party (PARTY_SIZE / 2 in the
-- ROM's CreateNPCTrainerPartyFromTrainer): the first trainer's enemy slots are
-- 1-3, the second's 4-6.
local TWO_TRAINER_SLOTS = 3

--- Left edges, relative to the row start, of the balls of each trainer's group,
--- in drawing order. Balls sit TEAM_BALL_PITCH apart with TRAINER_BALL_GAP more
--- between groups; when the last ball would end past availableWidth the pitch
--- shrinks so it ends inside it. Empty groups take no space.
---@param groupSizes table number of balls per trainer, in drawing order
---@param ballWidth number drawn width of one ball
---@param availableWidth number
---@return table offsets
function self.trainerBallOffsets(groupSizes, ballWidth, availableWidth)
	local sizes = {}
	local total = 0
	for _, n in ipairs(groupSizes) do
		if n > 0 then
			sizes[#sizes + 1] = n
			total = total + n
		end
	end
	local offsets = {}
	if total == 0 then
		return offsets
	end
	local gaps = TRAINER_BALL_GAP * (#sizes - 1)
	local pitch = TEAM_BALL_PITCH
	if total > 1 and pitch * (total - 1) + gaps + ballWidth > availableWidth then
		pitch = (availableWidth - gaps - ballWidth) / (total - 1)
	end
	local ball = 0
	for group, n in ipairs(sizes) do
		for _ = 1, n do
			offsets[#offsets + 1] = math.floor(ball * pitch + (group - 1) * TRAINER_BALL_GAP)
			ball = ball + 1
		end
	end
	return offsets
end

--- One trainer's enemy team slots, firstSlot..firstSlot+TWO_TRAINER_SLOTS-1,
--- that hold a Pokemon, last slot first to match the in-game team display.
local function filledEnemySlots(firstSlot)
	local slots = {}
	for i = firstSlot + TWO_TRAINER_SLOTS - 1, firstSlot, -1 do
		local pokemon = Tracker.getPokemon(i, false) or {}
		if PokemonData.isValid(pokemon.pokemonID) then
			slots[#slots + 1] = i
		end
	end
	return slots
end

--- Against two trainers, each trainer's balls as its own group: the first
--- trainer's, then the second's. Group sizes are the parties the ROM built,
--- since a trainer brings at most half its team here.
local function drawTwoTrainerTeamPokeballs(x, y, shadowcolor, image, againstGiovanni)
	local groups = {
		filledEnemySlots(1),
		filledEnemySlots(1 + TWO_TRAINER_SLOTS),
	}
	local slots = {}
	for _, group in ipairs(groups) do
		for _, slot in ipairs(group) do
			slots[#slots + 1] = slot
		end
	end
	local ballWidth = #image[1]
	-- The row ends where the Trainer Details button begins.
	local availableWidth = TrackerScreen.Buttons.TrainerDetails.box[1] - x - 1
	local offsets = self.trainerBallOffsets({ #groups[1], #groups[2] }, ballWidth, availableWidth)
	for i, slot in ipairs(slots) do
		local pokemon = Tracker.getPokemon(slot, false)
		local colorList = ballColorList(pokemon, againstGiovanni, pokemon.curHP <= 0)
		Drawing.drawImageAsPixels(image, x + offsets[i], y, colorList, shadowcolor)
	end
end

function self.drawTrainerTeamPokeballs(x, y, shadowcolor)
	local image
	local againstGiovanni = TrainerData.isGiovanni(Battle.opposingTrainerId)
	if againstGiovanni then
		image = Constants.PixelImages.MASTERBALL_SMALL
	else
		image = Constants.PixelImages.POKEBALL_SMALL
	end

	if Roguemon.Core.Battle.isTwoOpponentBattle() then
		drawTwoTrainerTeamPokeballs(x, y, shadowcolor, image, againstGiovanni)
		return
	end

	local drawnFirstBall = false
	local offsetX = 0
	local partySize = Battle.opposingTrainerPartySize or 0
	if partySize <= 0 then
		for i=6, 1, -1 do -- Reverse order to match in-game team display
			local pokemon = Tracker.getPokemon(i, false) or {}
			if PokemonData.isValid(pokemon.pokemonID) then
				local colorList = ballColorList(pokemon, againstGiovanni, pokemon.curHP <= 0)
				Drawing.drawImageAsPixels(image, x + offsetX, y, colorList, shadowcolor)
				drawnFirstBall = true
			end
			-- Used to left-align the pokeballs, but allows for leaving spaces for doubles battles
			-- In-game it's displayed as "_00_00" but this will now show "00_00" instead of "0000"
			if drawnFirstBall then
				offsetX = offsetX + TEAM_BALL_PITCH
			end
		end
		return
	end

	partySize = math.min(partySize, 6)
	for i=partySize, 1, -1 do -- Reverse order to match in-game team display
		local pokemon = Tracker.getPokemon(i, false) or {}
		local fainted = PokemonData.isValid(pokemon.pokemonID) and pokemon.curHP <= 0
		local colorList = ballColorList(pokemon, againstGiovanni, fainted)
		Drawing.drawImageAsPixels(image, x + offsetX, y, colorList, shadowcolor)
		-- Used to left-align the pokeballs, but allows for leaving spaces for doubles battles
		-- In-game it's displayed as "_00_00" but this will now show "00_00" instead of "0000"
		offsetX = offsetX + TEAM_BALL_PITCH
	end
end

return self
