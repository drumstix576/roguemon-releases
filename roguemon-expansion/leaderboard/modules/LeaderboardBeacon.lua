local self = {}

-- Reads gLeaderboardEventBeacon (filled by the ROM's
-- RgmnTrackerEmitLeaderboardEvent): the canonical signature buffer, its length
-- and the u32 CRC32 the ROM computed over it. The ROM writes all three BEFORE
-- the seqno bump on gRgmnTrackerEvent, so a read after a LEADERBOARD-mode bump
-- sees exactly what the ROM signed.
--
-- The buffer is signature version 2, documented in
--   rom/include/leaderboard_signature.h
-- and in the leaderboard's signature.ts. The wire payload sends every signed
-- field as decoded here, so the backend's signature check compares the ROM
-- against itself and only fails if the payload was altered in transit.

-- string.unpack format of the version 2 buffer, field by field in order.
-- Spaces are ignored by string.unpack.
local V2_FORMAT = "<"
    .. " B"       -- signature_version
    .. " I4"      -- rom_uid
    .. " B B B B" -- event_action, initial_type, is_classic, badges_collected
    .. " i2 I2"   -- current_segment, current_trainer
    .. " I2 B B"  -- pokemon_id, is_shiny, level
    .. " I4"      -- total_exp
    .. " I2 I2 I2 I2 I2 I2" -- hp (max HP), atk, def, spa, spd, spe
    .. " B I2"    -- nature, ability_id
    .. " I2 I2 I2 I2" -- move_1_id .. move_4_id
    .. " I2 I2 B" -- hp_cap, hp_heals, hp_heal_num
    .. " B B"     -- status_cap, status_heals
    .. " I2 I4"   -- held_item, score_delta
    .. " I2 i8"   -- hp_current, rom_seed
    .. " I4 I2 B" -- event_seq, api_count, terminate_reason
    .. " s1"      -- release_tag (u8 length, then the bytes)

local SIGNATURE_VERSION = 2

-- Map LeaderboardEventAction enum codes (matching EVENT_ACTION_CODE in
-- signature.ts) to the wire-format strings the leaderboard's Zod schema
-- expects.
self.ACTION_NAMES = {
    [0] = "battle_started",
    [1] = "battle_completed",
    [2] = "full_clear",
    [3] = "win",
    [4] = "loss",
}

-- LeaderboardTerminateReason codes (rom/include/leaderboard_signature.h,
-- TERMINATE_REASON_CODE in signature.ts). 0 is "not a terminating event".
-- END_RUN_LEADERBOARD takes the code as arg0.
self.TERMINATE_REASON_CODES = {
    api            = 1,
    savestate      = 2,
    battle_retry   = 3,
    log_view       = 4,
    open_book      = 5,
    time_machine   = 6,
    crash_recovery = 7,
}

self.TERMINATE_REASON_NAMES = {}
for name, code in pairs(self.TERMINATE_REASON_CODES) do
    self.TERMINATE_REASON_NAMES[code] = name
end

-- Decode the beacon. Returns a table keyed by the wire-payload field names
-- of every signed field, plus `event_signature`. Errors if the buffer is not
-- a version 2 layout of exactly the length the ROM recorded.
function self.read()
    local addr = GameSettings.leaderboardEventBeaconAddr
    local length = Memory.readbyte(addr + GameSettings.leaderboardBeaconLengthOffset)
    assert(length <= GameSettings.leaderboardBeaconBufferMax,
        string.format("[Leaderboard] Beacon length %d exceeds buffer size %d",
            length, GameSettings.leaderboardBeaconBufferMax))

    local bytes = {}
    for i = 0, length - 1 do
        bytes[i + 1] = string.char(Memory.readbyte(addr + i))
    end
    local buffer = table.concat(bytes)

    local e = {}
    local nextPos
    e.signature_version,
    e.rom_uid,
    e.event_action, e.initial_type, e.is_classic, e.badges_collected,
    e.current_segment, e.current_trainer,
    e.pokemon_id, e.is_shiny, e.level,
    e.total_exp,
    e.hp, e.atk, e.def, e.spa, e.spd, e.spe,
    e.nature, e.ability_id,
    e.move_1_id, e.move_2_id, e.move_3_id, e.move_4_id,
    e.hp_cap, e.hp_heals, e.hp_heal_num,
    e.status_cap, e.status_heals,
    e.held_item, e.score_delta,
    e.hp_current, e.rom_seed,
    e.event_seq, e.api_count, e.terminate_reason,
    e.release_tag,
    nextPos = string.unpack(V2_FORMAT, buffer)

    assert(e.signature_version == SIGNATURE_VERSION,
        string.format("[Leaderboard] Beacon signature version %d, expected %d",
            e.signature_version, SIGNATURE_VERSION))
    assert(nextPos == length + 1,
        string.format("[Leaderboard] Beacon decoded %d of %d bytes", nextPos - 1, length))

    -- Wire encodings: decimal strings for the ids, booleans for the flags,
    -- the reason by name (absent when the event does not terminate the run).
    e.rom_uid = tostring(e.rom_uid)
    e.rom_seed = tostring(e.rom_seed)
    e.is_classic = (e.is_classic ~= 0)
    e.is_shiny = (e.is_shiny ~= 0)
    e.event_action = self.ACTION_NAMES[e.event_action]
    if e.terminate_reason == 0 then
        e.terminate_reason = nil
    else
        local code = e.terminate_reason
        e.terminate_reason = self.TERMINATE_REASON_NAMES[code]
        assert(e.terminate_reason ~= nil,
            string.format("[Leaderboard] Unknown terminate reason code %d", code))
    end

    local sig = Memory.readdword(addr + GameSettings.leaderboardBeaconSignatureOffset)
    e.event_signature = string.format("%08x", sig)
    return e
end

return self
