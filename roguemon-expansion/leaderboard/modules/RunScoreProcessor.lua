local self = {}

function self.buildDataString(data)
  local str = ""
  for k, v in pairs(data) do
    str = str .. k .. "=" .. tostring(v) .. "&"
  end
  return string.sub(str, 1, -2)
end

-- Build and write the wire payload for a ROM-published leaderboard event.
--
-- `actionCode` is the LeaderboardEventAction enum value carried in
-- gRgmnTrackerEvent.battler. Every signed field, the CRC32 signature included,
-- is decoded from gLeaderboardEventBeacon: whatever the ROM signed is what
-- travels, so the backend's signature check passes unless the payload was
-- altered. Only the unsigned fields (auth, date, ascension, seed string, play
-- time and the completion flags) come from tracker state.
function self.collectAndWriteRunData(actionCode)
  local FileIOManager   = Roguemon.Leaderboard.FileIOManager
  local Beacon          = Roguemon.Leaderboard.LeaderboardBeacon
  local ROMInfo         = Roguemon.Leaderboard.ROMInfo
  local UserInfo        = Roguemon.Leaderboard.UserInfo

  local actionName = Beacon.ACTION_NAMES[actionCode]
  if actionName == nil then
    Utils.printDebug("[Leaderboard] Unknown event action %s, dropping", tostring(actionCode))
    return nil
  end

  local info = Beacon.read()
  assert(info.event_action == actionName,
    string.format("[Leaderboard] Beacon action %s does not match the event's %s",
      tostring(info.event_action), actionName))

  -- Auth (tracker-only; not signed). Prefer device_token; fall back to
  -- user_secret only if no token is configured. Sending device_token alone
  -- avoids triggering the deprecation warning on the backend.
  info.username      = UserInfo.username
  if UserInfo.deviceToken and UserInfo.deviceToken ~= "" then
    info.device_token = UserInfo.deviceToken
  else
    info.user_secret  = UserInfo.secret
  end
  info.current_date  = os.date("%Y-%m-%d")

  -- Run identity (unsigned)
  info.ascension     = ROMInfo.ascension
  info.seed          = ROMInfo.seed

  -- Progress (unsigned)
  info.play_time              = Program.GameTimer:getText()
  info.segment_just_completed = (actionName == "full_clear")
  info.is_complete            = (actionName == "win" or actionName == "loss")
  info.won                    = (actionName == "win")

  local dataString = self.buildDataString(info)
  Utils.printDebug("[Leaderboard] Uploading %s event: %s", actionName, dataString)
  FileIOManager.uploadEvent(dataString)
end

return self
