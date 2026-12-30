local self = {}

-- The player's opt-in AND the ROM precondition. Rule enforcement is checked
-- here, not only on the options checkbox, so turning it off mid-run makes the
-- tracker side inert on the same poll the ROM's own gate latches — otherwise
-- the checkbox would grey out while isActive() kept forwarding events until
-- the next battle tripped the ROM gate.
function self.isLeaderboardEnabled()
  if not Roguemon.TrackerDataManager.areRulesEnforced() then return false end
  return Roguemon.OptionsManager.isEnabled("Enable Leaderboard") or false
end

local function openUrl(url)
  local isWindows = package.config:sub(1, 1) == "\\"
  if isWindows then
    os.execute(string.format('start "" "%s"', url))
  else
    os.execute(string.format('xdg-open "%s" &', url))
  end
end

local function saveCredentials(credentialKey)
  if credentialKey and credentialKey ~= "" then
    -- Decode base64 to get "username:devicetoken"
    local decoded = Roguemon.Core.Utils.base64_decode(credentialKey)
    if decoded and decoded:find(":") then
      local username, deviceToken = decoded:match("^(.+):(.+)$")
      Roguemon.Leaderboard.FileIOManager.saveUserInfo(username, deviceToken)
      Utils.printDebug("[Leaderboard] Credentials saved; re-initializing leaderboard")
      Roguemon.Leaderboard.init()
    end
  end
end

function self.addPopup(message)
  local padding = 16
  local buttonW = 80
  local rowH = 24
  local contentW = 400
  local labelH = 60

  local height = padding + labelH + rowH + padding
  local width = padding + contentW + padding

  local form = forms.newform(width, height, "Roguemon Leaderboard")

  if forms.setproperty then
    forms.setproperty(form, "MinimizeBox", false)
    forms.setproperty(form, "MaximizeBox", false)
  end

  forms.label(form, message, padding, padding, contentW, labelH)

  forms.button(form, "Close", function()
    forms.destroy(form)
  end, padding + contentW - buttonW, padding + labelH, buttonW, rowH - 4)

  return form
end

function self.showUserInfoForm()
  local padding = 16
  local buttonW = 140
  local rowH = 30

  local contentW = 360
  local formW = contentW + padding * 2

  local y = padding

  -- Estimated heights
  local welcomeH = 40
  local infoH = 40
  local labelH = 20

  local formH =
    padding + -- top
    welcomeH +
    rowH +
    padding +
    infoH +
    labelH +
    rowH +
    padding +
    rowH +
    padding

  local form = forms.newform(formW, formH, "Roguemon Leaderboard Setup")

  if forms.setproperty then
    forms.setproperty(form, "MinimizeBox", false)
    forms.setproperty(form, "MaximizeBox", false)
  end

  -- Welcome text
  local message =
    "Welcome to the Roguemon Leaderboard!\n" ..
    "Please visit roguemon.gg to create your account."

  forms.label(form, message, padding, y, contentW, welcomeH)

  y = y + welcomeH + 4

  -- Visit button
  forms.button(form, "Visit roguemon.gg", function()
    openUrl("https://roguemon.gg")
  end, 125, y, buttonW, rowH)

  y = y + rowH + padding

  -- Second message
  local message2 =
    "Once you have your credential key, you may enter it below.\n" ..
    "Otherwise, you may disable the leaderboard."

  forms.label(form, message2, padding, y, contentW, infoH)

  y = y + infoH

  -- Credential label
  forms.label(form, "Credential Key", padding, y, contentW, labelH)

  y = y + labelH

  -- Textbox
  local credentialKeyTextbox =
    forms.textbox(form, "", contentW, rowH, nil, padding, y)

  y = y + rowH + padding
  local x = 50

  -- Save button
  forms.button(form, "Save Credentials", function()
    local credentialKey = forms.gettext(credentialKeyTextbox)
    saveCredentials(credentialKey)
    forms.destroy(form)
  end, x, y, buttonW, rowH)

  x = x + buttonW + padding
  -- Disable button
  forms.button(form, "Disable Leaderboard", function()
    Roguemon.OptionsManager.toggle("Enable Leaderboard")
    forms.destroy(form)
  end, x, y, buttonW, rowH)

  return form
end

function self.showUserInfoForm2()
  local padding = 16
  local buttonW = 120
  local rowH = 30
  local labelH = 20
  local messageH = 40
  local contentW = 360
  local formW = padding + contentW + padding
  local formH = padding + messageH + padding + labelH + padding + rowH + padding + rowH + padding

  local form = forms.newform(formW, formH, "Roguemon Leaderboard Setup")

  if forms.setproperty then
    forms.setproperty(form, "MinimizeBox", false)
    forms.setproperty(form, "MaximizeBox", false)
  end

  local message = "Welcome to the Roguemon Leaderboard!\nPlease visit roguemon.gg to create your account."

  forms.label(form, message, padding, padding, contentW, messageH)

  forms.button(form, "Visit roguemon.gg", function()
    openUrl("https://roguemon.gg")
  end, padding + buttonW , padding + messageH - 10, buttonW, rowH)

  local message2 = "Once you have your credential key, you may enter it in the box below!\nOtherwise, you may disable the leaderboard below."
  forms.label(form, message2, padding, padding + messageH + padding, contentW, labelH)

  local y = padding + messageH + messageH + padding

  -- Credential Key label
  forms.label(form, "Credential Key", padding, y, contentW, labelH)
  local credentialKeyTextbox = forms.textbox(form, "", contentW, rowH, nil, padding, y + labelH + 2)

  y = y + labelH + padding + rowH + padding

  -- Buttons
  forms.button(form, "Save Credentials", function()
    local credentialKey = forms.gettext(credentialKeyTextbox)
    saveCredentials(credentialKey)
    forms.destroy(form)
  end, padding, y, buttonW, rowH)

  forms.button(form, "Disable Leaderboard", function()
    Roguemon.OptionsManager.toggle("Enable Leaderboard")
    forms.destroy(form)
  end, padding + buttonW + padding, y, buttonW, rowH)

  return form
end

-- Fastest emulated frame rate the continuity check accepts, in frames per
-- second of real time: 60 fps at 64x speed. A savestate loaded from another
-- session jumps the frame count by hours of play in one poll, far past this.
local MAX_FRAMES_PER_SECOND = 60 * 64
-- os.time() has one-second resolution; the slack covers a poll that straddles
-- a second boundary.
local TIME_SLACK_SECONDS = 2

local lastFrame = nil
local lastTime = nil

-- True while emulator frames advance the way play can advance them. False on
-- the first sample after a backward jump (a savestate load or a rewind), or
-- after a forward jump faster than MAX_FRAMES_PER_SECOND allows (a savestate
-- from later in the run, or any savestate loaded after BizHawk or the tracker
-- restarted, whose frame count is ahead of the fresh session's). The first
-- sample only sets the baseline, so a tracker reload mid-session is not
-- reported. The baseline resyncs on every call, including the discontinuous
-- one, so one rewind reports once instead of on every poll until the frame
-- counter climbs back past its old high-water mark.
function self.checkFrameContinuity()
  local currentFrame = emu.framecount()
  local now = os.time()
  if lastFrame == nil then
    lastFrame, lastTime = currentFrame, now
    return true
  end
  local delta = currentFrame - lastFrame
  local allowed = (os.difftime(now, lastTime) + TIME_SLACK_SECONDS) * MAX_FRAMES_PER_SECOND
  lastFrame, lastTime = currentFrame, now
  return delta >= 0 and delta <= allowed
end

return self
