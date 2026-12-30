local InventoryOverlayTests = {}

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

-- "Display translucent prizes" sits under "Display prizes on screen", right
-- after "Display small prizes", and is off until the player turns it on.
local function testOptionFollowsSmallPrizes()
    local defs = Roguemon.OptionsManager.getOptionDefs()
    local small
    for i, def in ipairs(defs) do
        if def.key == "Display small prizes" then
            small = i
        end
    end
    assert(small ~= nil, "no Display small prizes option")
    local def = defs[small + 1]
    assert(def and def.key == "Display translucent prizes",
        "expected Display translucent prizes after Display small prizes, got " .. tostring(def and def.key))
    assert(def.parent == "Display prizes on screen", "parent: " .. tostring(def.parent))
    assert(def.default == false, "default: " .. tostring(def.default))
end

-- Draws the overlay once with two prizes in the pocket, the cursor at the given
-- overlay position (nil: far off the icons), and returns the contexts their
-- icons were drawn with, in order.
local function drawOverlay(translucent, mouseX, mouseY)
    local drawn = {}
    withRestores(function(stubField)
        local function prize(id, icon)
            return {
                id = id,
                icon = icon,
                shouldDisplayInOverlay = function() return true end,
                renderOverlayIcon = function(_, ctx) drawn[#drawn + 1] = ctx end,
            }
        end
        local items = { prize(1, "pokeball.png"), prize(2, "leftovers.png") }
        stubField(Roguemon, "ItemManager", { getRoguemonPocketItemInstances = function() return items end })
        stubField(Roguemon.Core.Utils, "getSaveBlock1Addr", function() return 0x02025A00 end)
        stubField(Main, "IsOnBizhawk", function() return true end)
        stubField(Program, "isValidMapLocation", function() return true end)
        stubField(Program, "isInStartMenu", function() return false end)
        stubField(Program, "isScreenOverlayOpen", function() return false end)
        stubField(Program, "currentScreen", { Buttons = {} })
        stubField(Battle, "inActiveBattle", function() return true end)
        stubField(Memory, "readbyte", function() return 0 end)
        stubField(memory, "readbyterange", function(_, size)
            local bytes = {}
            for i = 0, size - 1 do bytes[i] = 0 end
            return bytes
        end)
        -- input.getmouse's Y is the game screen's; the tracker adds UP_GAP, as Input does for clicks.
        stubField(input, "getmouse", function()
            return { X = mouseX or 1000, Y = (mouseY or 1000) - Constants.SCREEN.UP_GAP }
        end)
        stubField(Options, "Display prizes on screen", true)
        stubField(Options, "Display small prizes", false)
        stubField(Options, "Display translucent prizes", translucent)
        local overlay = dofile(Roguemon.extensionDir .. "InventoryOverlay.lua")
        overlay.draw()
    end)
    return drawn
end

local TRANSLUCENT_DIR = function() return Roguemon.Paths.IMAGES_DIRECTORY .. "translucent" .. FileManager.slash end

local function assertOpaque(ctx, what)
    assert(ctx ~= nil, what .. " was not drawn")
    assert(ctx.imagesDir == Roguemon.Paths.IMAGES_DIRECTORY, what .. " imagesDir: " .. tostring(ctx.imagesDir))
    assert(ctx.quantityColor == 0xFF000000, string.format("%s quantityColor: 0x%08X", what, ctx.quantityColor or 0))
end

local function assertTranslucent(ctx, what)
    assert(ctx ~= nil, what .. " was not drawn")
    assert(ctx.imagesDir == TRANSLUCENT_DIR(), what .. " imagesDir: " .. tostring(ctx.imagesDir))
    assert(ctx.quantityColor == 0x80000000, string.format("%s quantityColor: 0x%08X", what, ctx.quantityColor or 0))
end

-- With the option on, the overlay draws each prize from the 50% copies in
-- roguemon_images/translucent/ (BizHawk's drawImage has no opacity of its own)
-- and its count in half-alpha black.
local function testTranslucentDrawsHalfAlphaCopies()
    local drawn = drawOverlay(true)
    assertTranslucent(drawn[1], "the first prize")
    assertTranslucent(drawn[2], "the second prize")
end

local function testOpaqueDrawsTheIcons()
    local drawn = drawOverlay(false)
    assertOpaque(drawn[1], "the first prize")
    assertOpaque(drawn[2], "the second prize")
end

-- The icon under the cursor shows at full opacity, so it can be read; the
-- others stay translucent. The first icon sits at the overlay's origin.
local function testHoveredIconIsOpaque()
    local drawn = drawOverlay(true, 5, 5)
    assertOpaque(drawn[1], "the hovered prize")
    assertTranslucent(drawn[2], "the other prize")
end

function InventoryOverlayTests.run()
    local tests = Roguemon.Tests

    local results = {
        tests.runTest("translucent option follows small prizes", testOptionFollowsSmallPrizes),
        tests.runTest("translucent prizes draw the half-alpha copies", testTranslucentDrawsHalfAlphaCopies),
        tests.runTest("opaque prizes draw the icons", testOpaqueDrawsTheIcons),
        tests.runTest("the hovered translucent prize is opaque", testHoveredIconIsOpaque),
    }

    local allPassed = true
    for _, ok in ipairs(results) do
        if not ok then
            allPassed = false
            break
        end
    end

    if not allPassed then
        Utils.printDebug("[WARN] InventoryOverlay tests completed with failures (see above)")
    else
        Utils.printDebug("[TEST] InventoryOverlay tests passed")
    end
end

return InventoryOverlayTests
