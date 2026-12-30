local SCREEN = _G["BattleDetailsScreen"]

SCREEN.Addresses.offsetWishStructWeatherDuration = 0x24

-- Override WeatherToNameKey for expansion bit layout:
-- Bit 0=Rain, 1=RainPrimal, 2=RainDownpour, 3=Sun, 4=SunPrimal,
-- 5=Sandstorm, 6=Hail, 7=Snow, 8=Fog, 9=StrongWinds
SCREEN.Maps.WeatherToNameKey = {
    [1] = "WeatherRain",        -- Rain / Rain Primal (bits 0-1)
    [2] = "WeatherRain",        -- Rain Downpour (bit 2)
    [3] = "WeatherSunlight",    -- Sun (bit 3)
    [4] = "WeatherSunlight",    -- Sun Primal (bit 4)
    [5] = "WeatherSandstorm",   -- Sandstorm (bit 5)
    [6] = "WeatherHail",        -- Hail (bit 6)
    [7] = "WeatherSnow",        -- Snow (bit 7)
    [8] = "WeatherFog",         -- Fog (bit 8)
    [9] = "WeatherStrongWinds", -- Strong Winds (bit 9)
    ["default"] = "WeatherDefault",
}

-- Add resource strings for weather types not in the core tracker
Resources[SCREEN.Key].WeatherSnow = "Snow"
Resources[SCREEN.Key].WeatherFog = "Fog"
Resources[SCREEN.Key].WeatherStrongWinds = "Strong Winds"

SCREEN.RoguemonGameFuncs = {}

function SCREEN.RoguemonGameFuncs.readWeather()
    local weatherWord = Memory.readword(GameSettings.gBattleWeather)
    local weatherTurns = Memory.readbyte(GameSettings.gWishFutureKnock + SCREEN.Addresses.offsetWishStructWeatherDuration)

    if weatherWord == 0 then
        SCREEN.Data.WeatherKey = SCREEN.Maps.WeatherToNameKey["default"]
        SCREEN.Data.WeatherTurns = 0
        return
    end

    local weatherBitIndex = 0
    local temp = weatherWord
    for _ = 1, 99999, 1 do
        temp = Utils.bit_rshift(temp, 1)
        weatherBitIndex = weatherBitIndex + 1
        if temp <= 1 then
            break
        end
    end
    SCREEN.Data.WeatherKey = SCREEN.Maps.WeatherToNameKey[weatherBitIndex] or SCREEN.Maps.WeatherToNameKey["default"]

    if weatherTurns > 0 then
        SCREEN.Data.WeatherTurns = weatherTurns
        table.insert(SCREEN.Data.FieldDetails, SCREEN.IBattleDetail:new({
            Value = weatherTurns,
            getText = function(self)
                return string.format("%s %s: %s",
                    Resources[SCREEN.Key].TextWeatherTurns,
                    Resources[SCREEN.Key].TextTurnsRemaining,
                    self.Value
                )
            end,
        }))
    else
        SCREEN.Data.WeatherTurns = 0
        table.insert(SCREEN.Data.FieldDetails, SCREEN.IBattleDetail:new({
            getText = function(self)
                return string.format("%s: %s",
                    Resources[SCREEN.Key].TextWeather,
                    Resources[SCREEN.Key][SCREEN.Data.WeatherKey] or Constants.BLANKLINE
                )
            end,
        }))
    end
end

-- Override: collapse status2/status3 handling into a single reader for the expansion.
-- The expansion keeps these effects as bit-fields of struct Volatiles inside
-- struct BattlePokemon; read each one through the generated layout
-- (core/VolatileLayout.lua) rather than fixed masks.
function SCREEN.RoguemonGameFuncs.readStatus2(index)
    if not index or index < 0 or index > 3 then
        return
    end
    local VL = Roguemon.Core.VolatileLayout
    local base = GameSettings.gBattleMons + index * GameSettings.sizeofBattlePokemon

    local MON_DETAILS = SCREEN.Data.PerMonDetails[index]
    if not MON_DETAILS then
        SCREEN.Data.PerMonDetails[index] = {}
        MON_DETAILS = SCREEN.Data.PerMonDetails[index]
    end

    local function _getSourceMon(sourceIndex)
        local sourceMonIndex = Battle.Combatants[Battle.IndexMap[sourceIndex] or -1] or -1
        local sourcePokemon = Tracker.getPokemon(sourceMonIndex, sourceIndex % 2 == 0) or {}
        if not PokemonData.isValid(sourcePokemon.pokemonID) then
            return nil
        end
        return sourcePokemon
    end

    local function readVol(name)
        local f = VL.fields[name]
        local raw = Memory.readdword(base + f.unitOffset)
        return (raw >> f.shift) & ((1 << f.width) - 1)
    end
    local function isSet(name)
        return readVol(name) ~= 0
    end
    local function addMove(moveId, fallbackText)
        table.insert(MON_DETAILS, SCREEN.IBattleDetail:new({
            MoveId = moveId,
            getText = function() return Resources.Game.MoveNames[moveId] or fallbackText or Constants.BLANKLINE end,
        }))
    end
    local function addText(text)
        table.insert(MON_DETAILS, SCREEN.IBattleDetail:new({ getText = function() return text end, }))
    end

    local bideTurns = readVol("bideTurns")

    if isSet("confusionTurns") then
        addText(Resources[SCREEN.Key].EffectConfused)
    end
    -- FLINCHED / CANNOT ACT
    if isSet("flinched") then
        addText(Resources[SCREEN.Key].EffectCannotAct)
    end
    if isSet("uproarTurns") then
        addMove(MoveData.Values.UproarId or 253)
    end
    -- BIDE
    if bideTurns ~= 0 then
        table.insert(MON_DETAILS, SCREEN.IBattleDetail:new({
            Value = bideTurns,
            MoveId = MoveData.Values.BideId or 117,
            getText = function(self)
                return string.format("%s: %s %s%s",
                    Resources.Game.MoveNames[MoveData.Values.BideId or 117] or Constants.BLANKLINE,
                    self.Value,
                    Resources[SCREEN.Key].TextTurn,
                    (self.Value == 1 and "" or "s")
                )
            end,
        }))
    end
    -- MUST ATTACK (thrash/petal dance, etc.)
    if isSet("multipleTurns") and bideTurns == 0 then
        addText(Resources[SCREEN.Key].EffectMustAttack)
    end
    -- TRAPPED / WRAPPED: wrappedBy holds the trapping battler.
    if isSet("wrapped") then
        local sourcePokemon = _getSourceMon(readVol("wrappedBy"))
        table.insert(MON_DETAILS, SCREEN.IBattleDetail:new({
            Value = sourcePokemon and sourcePokemon.pokemonID or 0,
            PokemonId = sourcePokemon and sourcePokemon.pokemonID or nil,
            getText = function(self)
                -- IBattleDetail:new stores a missing source as 0.
                if PokemonData.isValid(self.PokemonId) then
                    return string.format("%s (%s)", Resources[SCREEN.Key].EffectTrapped, PokemonData.Pokemon[self.PokemonId].name)
                end
                return Resources[SCREEN.Key].EffectTrapped
            end,
        }))
    end
    -- INFATUATION (simplified: show generic attract)
    if isSet("infatuation") then
        addMove(MoveData.Values.AttactId or 213)
    end
    if isSet("focusEnergy") then
        addMove(MoveData.Values.FocusEnergyId or 116)
    end
    if isSet("torment") then
        addMove(MoveData.Values.TormentId or 259)
    end
    if isSet("rage") then
        addMove(MoveData.Values.RageId or 99)
    end
    if isSet("destinyBond") then
        addMove(MoveData.Values.DestinyBondId or 194)
    end
    -- CANNOT ESCAPE
    if isSet("escapePrevention") then
        addText(Resources[SCREEN.Key].EffectCannotEscape)
    end
    -- CURSE (ghost)
    if isSet("cursed") then
        addMove(MoveData.Values.CurseId or 174)
    end
    -- FORESIGHT / MIRACLE EYE analog
    if isSet("foresight") or isSet("miracleEye") then
        addMove(MoveData.Values.ForesightId or 193)
    end
    if isSet("defenseCurl") then
        addMove(MoveData.Values.DefenseCurlId or 111)
    end
    -- SEMI-INVULNERABLE (Fly/Dig/Dive/etc.)
    do
        local states = VL.semiInvulnerableStates
        local state = readVol("semiInvulnerable")
        local key = nil
        if state == states.STATE_UNDERGROUND then key = "EffectUnderground" end
        if state == states.STATE_UNDERWATER then key = "EffectUnderwater" end
        if state == states.STATE_ON_AIR then key = "EffectAirborne" end
        if key then
            addText(Resources[SCREEN.Key][key] or Constants.BLANKLINE)
        end
    end
    -- MUD/WATER SPORT (field effects)
    if isSet("mudSport") then
        local id = MoveData.Values.MudSportId or 300
        table.insert(SCREEN.Data.FieldDetails, SCREEN.IBattleDetail:new({
            MoveId = id,
            getText = function() return Resources.Game.MoveNames[id] or Constants.BLANKLINE end,
        }))
    end
    if isSet("waterSport") then
        local id = MoveData.Values.WaterSportId or 346
        table.insert(SCREEN.Data.FieldDetails, SCREEN.IBattleDetail:new({
            MoveId = id,
            getText = function() return Resources.Game.MoveNames[id] or Constants.BLANKLINE end,
        }))
    end
    if isSet("electrified") then
        addText(Resources[SCREEN.Key].EffectElectrified or "Electrified")
    end
    if isSet("saltCure") then addText("Salt Cure") end
    if isSet("syrupBomb") then addText("Syrup Bomb") end
    if isSet("glaiveRush") then addText("Glaive Rush") end
    -- LEECH SEED: leechSeed holds the seeding battler + 1 (LEECHSEEDED_BY).
    local leechSeed = readVol("leechSeed")
    if leechSeed ~= 0 then
        local sourcePokemon = _getSourceMon(leechSeed - 1)
        local id = MoveData.Values.LeechSeedId or 73
        table.insert(MON_DETAILS, SCREEN.IBattleDetail:new({
            Value = sourcePokemon and sourcePokemon.pokemonID or 0,
            PokemonId = sourcePokemon and sourcePokemon.pokemonID or nil,
            MoveId = id,
            getText = function(self)
                if PokemonData.isValid(self.PokemonId) then
                    return string.format("%s (%s)", Resources.Game.MoveNames[id] or Constants.BLANKLINE, PokemonData.Pokemon[self.PokemonId].name)
                end
                return Resources.Game.MoveNames[id] or Constants.BLANKLINE
            end,
        }))
    end
    if isSet("lockOn") then
        SCREEN.Data.LockOnInEffect = true
    end
    if isSet("perishSong") then
        SCREEN.Data.PerishSongInEffect = true
    end
    if isSet("minimize") then
        addMove(MoveData.Values.MinimizeId or 107)
    end
    -- INGRAIN
    -- Charge: from gen 9 the volatile alone marks it; chargeTimer stays 0.
    if isSet("charge") then
        addMove(MoveData.Values.ChargeId or 268)
    end
    if isSet("root") then
        addMove(MoveData.Values.IngrainId)
    end
    if isSet("yawn") then
        table.insert(MON_DETAILS, SCREEN.IBattleDetail:new({
            MoveId = MoveData.Values.YawnId or 281,
            getText = function() return Resources[SCREEN.Key].EffectDrowsy end,
        }))
    end
    if isSet("imprison") then
        addMove(MoveData.Values.ImprisonId or 286)
    end
    if isSet("grudge") then
        addMove(MoveData.Values.GrudgeId or 288)
    end
    if isSet("gastroAcid") then
        addMove(MoveData.Values.GastroAcidId or 380, "Gastro Acid")
    end
    if isSet("smackDown") then addText("Smack Down") end
    if isSet("telekinesis") then addText("Telekinesis") end
    if isSet("miracleEye") then addText("Miracle Eye") end
    if isSet("magnetRise") then addText("Magnet Rise") end
    if isSet("healBlock") then addText("Heal Block") end
    if isSet("aquaRing") then addText("Aqua Ring") end
    if isSet("laserFocus") then addText("Laser Focus") end
    if isSet("powerTrick") then addText("Power Trick") end
    if isSet("noRetreat") then addText("No Retreat") end
end

-- Override: the expansion keeps gSideStatuses as u32 per side with its own bit
-- set, and struct SideTimer with u16 timers and a 4-bit spikesAmount. Every
-- position comes from the ROM config.
function SCREEN.RoguemonGameFuncs.readSideStatuses(index)
    if not index or index < 0 or index > 1 then
        return
    end
    local SIDE_DETAILS = SCREEN.Data.PerSideDetails[index]
    if not SIDE_DETAILS then
        SCREEN.Data.PerSideDetails[index] = {}
        SIDE_DETAILS = SCREEN.Data.PerSideDetails[index]
    end

    local sideStatuses = Memory.readdword(GameSettings.gSideStatuses + index * GameSettings.sideStatusEntrySize)
    local timersBase = GameSettings.gSideTimers + index * GameSettings.sideTimerEntrySize

    local function addTimed(statusBit, timerOffset, moveId)
        if Utils.bit_and(sideStatuses, statusBit) == 0 then
            return
        end
        table.insert(SIDE_DETAILS, SCREEN.IBattleDetail:new({
            Value = Memory.readword(timersBase + timerOffset),
            MoveId = moveId,
            getText = function(self)
                return string.format("%s: %s %s%s %s",
                    Resources.Game.MoveNames[moveId] or Constants.BLANKLINE,
                    self.Value,
                    Resources[SCREEN.Key].TextTurn,
                    (self.Value == 1 and "" or "s"),
                    Resources[SCREEN.Key].TextTurnsRemaining
                )
            end,
        }))
    end

    addTimed(GameSettings.sideStatusReflect, GameSettings.sideTimerReflectOffset, MoveData.Values.ReflectId or 115)
    addTimed(GameSettings.sideStatusLightScreen, GameSettings.sideTimerLightScreenOffset, MoveData.Values.LightScreenId or 113)
    -- SPIKES: the expansion has no side-status bit for Spikes; the layer count is the state.
    local spikes = Utils.bit_and(Memory.readbyte(timersBase + GameSettings.sideTimerSpikesOffset), GameSettings.sideTimerSpikesMask)
    if spikes ~= 0 then
        local id = MoveData.Values.SpikesId or 191
        table.insert(SIDE_DETAILS, SCREEN.IBattleDetail:new({
            Value = spikes,
            MoveId = id,
            getText = function(self)
                return string.format("%s: %s", Resources.Game.MoveNames[id] or Constants.BLANKLINE, self.Value)
            end,
        }))
    end
    addTimed(GameSettings.sideStatusSafeguard, GameSettings.sideTimerSafeguardOffset, MoveData.Values.SafeguardId or 219)
    addTimed(GameSettings.sideStatusMist, GameSettings.sideTimerMistOffset, MoveData.Values.MistId or 54)
end

-- Stub function since status2 and status3 are combined in expansion
function SCREEN.RoguemonGameFuncs.readStatus3(_) end

function SCREEN.RoguemonGameFuncs.readDisableStruct(index)
    local structSize = GameSettings.disableStructEntrySize
    if not (GameSettings.gDisableStructs and structSize) then
        return
    end
    local base = GameSettings.gDisableStructs + index * structSize

    local MON_DETAILS = SCREEN.Data.PerMonDetails[index] or {}
    SCREEN.Data.PerMonDetails[index] = MON_DETAILS

    local function addDetail(text, moveId, value)
        table.insert(MON_DETAILS, SCREEN.IBattleDetail:new({
            MoveId = moveId,
            getText = function() return text end,
            Value = value and value or -99999
        }))
    end

    local function read8(off) return Memory.readbyte(base + off) end
    local function read16(off) return Memory.readword(base + off) end

    -- Disable
    local disableTimer = read16(GameSettings.disableTimerOffset)
    local disabledMove = read16(GameSettings.disabledMoveOffset)
    if disableTimer and disableTimer > 0 and disabledMove and MoveData.isValid(disabledMove) then
        addDetail(Resources.Game.MoveNames[disabledMove] or Constants.BLANKLINE, disabledMove, disableTimer)
    end

    -- Encore
    local encoreTimer = read16(GameSettings.encoreTimerOffset)
    local encoredMove = read16(GameSettings.encoredMoveOffset)
    if encoreTimer and encoreTimer > 0 and encoredMove and MoveData.isValid(encoredMove) then
        addDetail(Resources[SCREEN.Key].EffectEncore or "Encore", encoredMove, encoreTimer)
    end

    -- Perish Song
    local perishTimer = read16(GameSettings.perishSongTimerOffset)
    if perishTimer and perishTimer > 0 then
        addDetail(string.format("%s: %d", Resources[SCREEN.Key].EffectPerishCount, perishTimer), MoveData.Values.PerishSongId, perishTimer)
        SCREEN.Data.PerishSongInEffect = true
    end

    -- Substitute
    local subHP = read8(GameSettings.substituteHPOffset)
    if subHP and subHP > 0 then
        addDetail(Resources.Game.MoveNames[MoveData.Values.SubstituteId], MoveData.Values.SubstituteId)
    end

    -- Taunt
    local tauntTimer = read16(GameSettings.tauntTimerOffset)
    if tauntTimer and tauntTimer > 0 then
        addDetail(Resources.Game.MoveNames[MoveData.Values.TauntId], MoveData.Values.TauntId, tauntTimer)
    end

    -- Rollout
    local rolloutTimer = read16(GameSettings.rolloutTimerOffset)
    if rolloutTimer and rolloutTimer > 0 then
        addDetail(Resources.Game.MoveNames[MoveData.Values.RolloutId], MoveData.Values.RolloutId, rolloutTimer)
    end

    -- Fury Cutter
    local fury = read8(GameSettings.furyCutterCounterOffset)
    if fury and fury > 0 then
        addDetail(Resources.Game.MoveNames[MoveData.Values.FuryCutterId], MoveData.Values.FuryCutterId)
    end

    -- Stockpile (counter only; before/after stats are not surfaced in UI)
    local protect_stock = read8(GameSettings.protectUsesOffset)
    local stockpileCounter = (protect_stock >> 4) & 0xF
    if stockpileCounter > 0 then
        addDetail(string.format("Stockpile x%d", stockpileCounter), nil)
    end

    -- Protect uses (optional)
    local protectUses = protect_stock & 0xF
    if protectUses > 0 then
        addDetail(string.format("%s (%d)", Resources[SCREEN.Key].EffectProtectUses, protectUses), MoveData.Values.ProtectId)
    end

    -- Charge timer
    local mimic_charge = read8(GameSettings.mimickedMovesOffset)
    local chargeTimer = (mimic_charge >> 4) & 0xF
    if chargeTimer > 0 then
        addDetail(Resources.Game.MoveNames[MoveData.Values.ChargeId], MoveData.Values.ChargeId)
    end

    -- Recharge (Hyper Beam)
    local rechargeTimer = read8(GameSettings.rechargeTimerOffset)
    if rechargeTimer > 0 then
        addDetail(Resources[SCREEN.Key].EffectCannotAct, MoveData.Values.HyperBeamId)
    end

    -- Embargo
    local embargoTimer = read16(GameSettings.embargoTimerOffset)
    if embargoTimer and embargoTimer > 0 then
        addDetail("Embargo", MoveData.Values.EmbargoId)
    end

    -- Slow Start
    local slowStartTimer = read16(GameSettings.slowStartTimerOffset)
    if slowStartTimer and slowStartTimer > 0 then
        addDetail("Slow Start", nil)
    end
end

function SCREEN.RoguemonGameFuncs.readWishStruct(index)
    if not index or index < 0 or index > 3 then
        return
    end
    local MON_DETAILS = SCREEN.Data.PerMonDetails[index]
    if not MON_DETAILS then
        SCREEN.Data.PerMonDetails[index] = {}
        MON_DETAILS = SCREEN.Data.PerMonDetails[index]
    end

    local function _getSourceMon(sourceIndex)
        local sourceMonIndex = Battle.Combatants[Battle.IndexMap[sourceIndex] or -1] or -1
        local sourcePokemon = Tracker.getPokemon(sourceMonIndex, sourceIndex % 2 == 0) or {}
        if not PokemonData.isValid(sourcePokemon.pokemonID) then
            return nil
        end
        return sourcePokemon
    end

    -- struct WishFutureKnock holds per-battler arrays; the generated layout gives
    -- each array's offset and element size.
    local WFK = Roguemon.Core.VolatileLayout.wishFutureKnock
    local base = GameSettings.gWishFutureKnock
    local function readElement(member, i)
        local addr = base + member.offset + i * member.size
        if member.size == 2 then
            return Memory.readword(addr)
        end
        return Memory.readbyte(addr)
    end

    -- FUTURE SIGHT: futureSightBattlerIndex is the caster's battler index.
    local futureSightCounter = readElement(WFK.futureSightCounter, index)
    if futureSightCounter ~= 0 then
        local sourcePokemon = _getSourceMon(readElement(WFK.futureSightBattlerIndex, index))
        if sourcePokemon then
            table.insert(MON_DETAILS, SCREEN.IBattleDetail:new({
                Value = {
                    futureSightCounter,
                    sourcePokemon.pokemonID,
                },
                PokemonId = sourcePokemon.pokemonID,
                getText = function(self)
                    return string.format("%s: %s %s%s %s (%s)",
                        Resources[SCREEN.Key].EffectFutureSight,
                        self.Value[1],
                        Resources[SCREEN.Key].TextTurn,
                        (self.Value[1] == 1 and "" or "s"),
                        Resources[SCREEN.Key].TextTurnsRemaining,
                        PokemonData.Pokemon[self.Value[2]].name
                    )
                end,
            }))
        end
    end
    -- WISH: wishPartyId is the caster's 0-based party slot on this battler's side.
    local wishCounter = readElement(WFK.wishCounter, index)
    if wishCounter ~= 0 then
        local sourcePokemon = Tracker.getPokemon(readElement(WFK.wishPartyId, index) + 1, index % 2 == 0) or {}
        if PokemonData.isValid(sourcePokemon.pokemonID) then
            table.insert(MON_DETAILS, SCREEN.IBattleDetail:new({
                Value = {
                    wishCounter,
                    sourcePokemon.pokemonID,
                },
                MoveId = MoveData.Values.WishId or 273,
                PokemonId = sourcePokemon.pokemonID,
                getText = function(self)
                    return string.format("%s: %s %s%s %s (%s)",
                        Resources.Game.MoveNames[MoveData.Values.WishId or 273] or Constants.BLANKLINE,
                        self.Value[1],
                        Resources[SCREEN.Key].TextTurn,
                        (self.Value[1] == 1 and "" or "s"),
                        Resources[SCREEN.Key].TextTurnsRemaining,
                        PokemonData.Pokemon[self.Value[2]].name
                    )
                end,
            }))
        end
    end
    -- KNOCK OFF: knockedOffMons[side] has bit (party slot) set for each mon whose
    -- item was knocked off.
    local slot = Battle.Combatants[Battle.IndexMap[index] or -1]
    if slot and (readElement(WFK.knockedOffMons, index % 2) & (1 << (slot - 1))) ~= 0 then
        table.insert(MON_DETAILS, SCREEN.IBattleDetail:new({
            MoveId = MoveData.Values.KnockOffId or 282,
            getText = function(self)
                return Resources.Game.MoveNames[MoveData.Values.KnockOffId or 282] or Constants.BLANKLINE
            end,
        }))
    end
end
return SCREEN.RoguemonGameFuncs
