-- Wake Up An Animal: opt-in play, progression, training, and free gift helpers.
assert(game.PlaceId == 122281262593872, "Run this in Wake Up An Animal")
assert(type(firesignal) == "function", "This host cannot activate the game's GUI inputs")
local fireSignal = firesignal
local player = game:GetService("Players").LocalPlayer
local runService = game:GetService("RunService")
local input = game:GetService("UserInputService")
local guiService = game:GetService("GuiService")
local pathfinding = game:GetService("PathfindingService")
local shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared", 10)
local layout = require(assert(shared and shared:FindFirstChild("Layout"), "Game layout did not load"))
local economy = require(shared.Config.Economy)
local rules = require(shared.Rules)
local maxBreath = rules.MAX_BREATH
local controllers = player.PlayerScripts.Client.Controllers
local gameUi = require(controllers.Ui)
local playerGui = player:WaitForChild("PlayerGui", 10)
local playFx = assert(playerGui and playerGui:WaitForChild("PlayFx", 10), "Throw UI did not load")
local trainer = assert(playerGui:WaitForChild("TrainerBonus", 10), "Trainer UI did not load")
local gauge = playFx.Gauge
local tap = playFx:FindFirstChildOfClass("TextButton") -- the direct, full-screen tap catcher
local echo = playFx.Echo
local echoButton = echo:FindFirstChildOfClass("TextButton")
local echoVerdict = playFx.EchoVerdict
local spin = trainer.Spin
local trainerStop = trainer.Stop
local activeFrames = {playFx.Breath, gauge, playFx.Flight, echo, echoVerdict, playFx.Count, playFx.NameBox, tap}

-- The game leaves these widgets unnamed. Identify them within their own frames.
local pointer, ring, echoGain
for _, frame in ipairs(gauge:GetChildren()) do
    if frame:IsA("Frame") then
        for _, child in ipairs(frame:GetChildren()) do
            if child:IsA("Frame") and child.ZIndex == 4 and child:FindFirstChildOfClass("UIScale") then
                pointer = child
            end
        end
    end
end
for _, frame in ipairs(echo:GetChildren()) do
    local stroke = frame:FindFirstChildOfClass("UIStroke")
    if frame:IsA("Frame") and stroke and stroke.Thickness == 10 then ring = frame end
end
for _, label in ipairs(echoVerdict:GetChildren()) do
    if label:IsA("TextLabel") and label.Position.Y.Offset == 112 then echoGain = label end
end
assert(tap and pointer and ring and echoButton and echoGain, "The throw or Echo UI has changed")

local function visible(item, ancestor)
    while item do
        if item:IsA("LayerCollector") and not item.Enabled then return false end
        if item:IsA("GuiObject") and not item.Visible then return false end
        if item == ancestor then return true end
        item = item.Parent
    end
    return false
end

local function throwVisible()
    for _, item in ipairs(activeFrames) do
        if visible(item, playFx) then return true end
    end
    return false
end

local function menuBusy()
    return guiService.MenuIsOpen or input:GetFocusedTextBox() ~= nil
end

local function liveEvent()
    return workspace:GetAttribute("LiveEventId") or player:GetAttribute("LiveEvent")
end

local function bagCount()
    return tonumber(player:GetAttribute("BagCount"))
end

local function press(button)
    fireSignal(button.Activated, nil, 1)
end

local function horizontalDistance(a, b)
    return Vector2.new(a.X - b.X, a.Z - b.Z).Magnitude
end

local UI = assert(loadstring(game:HttpGet(
    "https://raw.githubusercontent.com/Project-Ptolemy/ProjectUAI/main/dist/uai-ui.lua"
)))()
local window = UI:CreateWindow({
    Id = "wake-up-animal-assist",
    Title = "Wake Up Animal Assist",
    Subtitle = "Play, progression, and rewards",
    GameName = "Wake Up An Animal",
    Search = false,
})
local tab = window:Tab({Id = "assist", Title = "Automation"})
local section = tab:Section({Title = "Controls"})
local playToggle, echoToggle, spinToggle, breathToggle
local catchLimit, breathTarget, goalStatus, giftStatus, claimReadyGifts
local shown = "Idle. All helpers are off."
local status = section:Label({Text = "Status", Description = shown})
local function show(message)
    if message ~= shown then
        shown = message
        status:SetDescription(message)
        if goalStatus then goalStatus:SetDescription(message) end
    end
end

local route, round
local catchesThisRun = 0
local trainingExitUntil, trainingExitSent = 0, false
local giftJob, awaitingGift
local progressionJob, progressionStep, stopProgression, progressionWrite
local walkHumanoid, walkTarget
local navRevision, startUntil, nextPlan = 0, 0, 0
local function releaseWalk()
    navRevision += 1
    route = nil
    local humanoid, point = walkHumanoid, walkTarget
    walkHumanoid, walkTarget = nil, nil
    local root = humanoid and humanoid.RootPart
    if root and humanoid.Parent == player.Character and humanoid.Health > 0
        and not humanoid.WalkToPart and humanoid.WalkToPoint == point then
        humanoid:MoveTo(root.Position)
    end
end

local noteSent, echoSent, ringSeen, spinSent = false, false, false, false
local echoCheckUntil = 0
local animalsAdded, echoTaps, echoBoosts, spinTaps = 0, 0, 0, 0
local lastBoost
local totals
local function refreshTotals()
    totals:SetValue("Animals added", animalsAdded)
    totals:SetValue("Echo taps / bonuses", string.format("%d / %d", echoTaps, echoBoosts))
    totals:SetValue("Spin taps", spinTaps)
    totals:SetValue("Last Echo bonus", lastBoost or "-")
end

local function spinOnce()
    if spinSent or not spin.Interactable or not visible(spin, trainer) then return end
    spinSent = true
    press(spin)
    if window.Alive then
        spinTaps += 1
        refreshTotals()
        show("Pressed the trainer's Spin prompt.")
    end
end

local function resetPlay()
    if route and route.owner == "play" then releaseWalk() end
    round = nil
    catchesThisRun = 0
    startUntil, nextPlan = 0, 0
end

local function pausePlay(message)
    playToggle:Set(false, true)
    resetPlay()
    show(message)
end

local function findPanel(screen, name)
    if not screen or not screen:IsA("ScreenGui") then return end
    for _, panel in ipairs(screen:GetChildren()) do
        local header = panel:FindFirstChild("Header")
        local title = header and header:FindFirstChild("Title")
        if panel:IsA("Frame") and title and title:IsA("TextLabel") and title.Text == name then
            local close = header:FindFirstChild("Close")
            if close and close:IsA("GuiButton") then return panel, close end
        end
    end
end

local function otherPanelVisible(screen, panel)
    for _, sibling in ipairs(screen:GetChildren()) do
        if sibling ~= panel and sibling:IsA("Frame") and sibling.Visible and sibling:FindFirstChild("Header") then
            return true
        end
    end
    return false
end

local function finishGifts(message)
    local job = giftJob
    if not job then return end
    giftJob = nil
    if job.owned and gameUi.panelOpen() and visible(job.close, job.screen) and job.close.Interactable
        and not otherPanelVisible(job.screen, job.panel) then
        local ok = pcall(press, job.close)
        if not ok and message then message ..= " Close the Gifts menu manually." end
    end
    if message and window.Alive then
        giftStatus:SetDescription(string.format("%d claimed. %s", job.claimed, message))
    end
end

local function stopAll(message)
    playToggle:Set(false, true)
    echoToggle:Set(false, true)
    spinToggle:Set(false, true)
    breathToggle:Set(false, true)
    resetPlay()
    stopProgression(false, message)
    echoCheckUntil, trainingExitUntil = 0, 0
    finishGifts("Collection stopped.")
    show(message or "Stopped. All helpers are off.")
end

section:Button({
    Id = "stop_all", Text = "Stop All", ActionText = "Stop", Style = "Danger",
    Callback = function() stopAll() end,
})
playToggle = section:Toggle({
    Id = "auto_play", Text = "Auto Play", Default = false, Persist = false,
    Description = "Walks to the start strip, times a strong note, and repeats after a catch.",
    Callback = function(on)
        resetPlay()
        show(on and "Auto Play ready." or "Auto Play off.")
    end,
})
echoToggle = section:Toggle({
    Id = "auto_echo", Text = "Auto Echo", Default = false, Persist = false,
    Description = "Times the random Echo prompt during manual or automatic throws.",
    Callback = function(on)
        echoCheckUntil = 0
        show(on and "Waiting for an Echo prompt." or "Auto Echo off.")
    end,
})
spinToggle = section:Toggle({
    Id = "auto_spin", Text = "Auto Spin", Default = false, Persist = false,
    Description = "Start fan training yourself; the helper presses Spin when it appears.",
    Callback = function(on)
        show(on and "Waiting for a trainer Spin prompt." or "Auto Spin off.")
    end,
})
totals = tab:Section({Title = "This session"}):KeyValue({Id = "totals", Items = {
    {Key = "Animals added", Value = 0},
    {Key = "Echo taps / bonuses", Value = "0 / 0"},
    {Key = "Spin taps", Value = 0},
    {Key = "Last Echo bonus", Value = "-"},
    {Key = "Gifts claimed", Value = 0},
    {Key = "Last training stop", Value = "-"},
}})

local goalsTab = window:Tab({Id = "goals_gifts", Title = "Goals & Gifts"})
local limits = goalsTab:Section({Title = "Limits"})
goalStatus = limits:Label({Text = "Status", Description = shown})
catchLimit = limits:NumberInput({
    Id = "catch_limit", Text = "Catch limit", Min = 0, Max = 1000, Step = 1, Default = 0,
    Description = "Animals added per Auto Play run. 0 means no limit. A multi-animal throw can go over.",
})
breathTarget = limits:NumberInput({
    Id = "breath_target", Text = "Breath target", Min = 1, Max = maxBreath, Step = 1, Default = 100,
    Description = "The Breath level at which to end fan training.",
})
breathToggle = limits:Toggle({
    Id = "stop_at_breath", Text = "Stop at Breath target", Default = false, Persist = false,
    Description = "Start fan training yourself. This turns off after one exit and works without Auto Spin.",
    Callback = function(on)
        if not on then trainingExitUntil = 0 end
        show(on and "Breath target armed for fan training." or "Breath target off.")
    end,
})
local rewards = goalsTab:Section({Title = "Free rewards"})
rewards:Button({
    Id = "claim_ready_gifts", Text = "Claim Ready Gifts", ActionText = "Claim", Style = "Primary",
    Description = "Collects available daily, playtime, and quest rewards. Does not buy anything.",
    Callback = function() claimReadyGifts() end,
})
giftStatus = rewards:Label({Text = "Gift status", Description = "Idle. Press Claim to collect ready gifts."})
rewards:Button({
    Id = "stop_from_goals", Text = "Stop All", ActionText = "Stop", Style = "Danger",
    Callback = function() stopAll() end,
})

local goal = layout.startSpot() + Vector3.new(0, 2, 0)
local green = Color3.fromRGB(170, 255, 150)
local ringStroke = ring:FindFirstChildOfClass("UIStroke")

local function walkingCharacter()
    local character = player.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    local root = humanoid and humanoid.RootPart
    if root and humanoid.Health > 0 and not humanoid.Sit and humanoid.WalkSpeed > 0 then
        return humanoid, root
    end
end

local function walkToward(now, target, owner, tolerance)
    local humanoid, root = walkingCharacter()
    if not root then
        if route and route.owner == owner then releaseWalk() end
        return nil, "Your character cannot walk right now."
    end
    if route and (route.humanoid ~= humanoid or route.owner ~= owner or route.target ~= target) then
        releaseWalk()
    end
    if horizontalDistance(root.Position, target) <= tolerance and math.abs(root.Position.Y - target.Y) < 6 then
        if route then releaseWalk() end
        return true
    end
    if not route then
        local revision = navRevision
        local plan = {humanoid = humanoid, owner = owner, target = target, index = 2, untilTime = now + 6}
        route = plan
        local path = pathfinding:CreatePath({AgentRadius = 2, AgentHeight = 5})
        local ok, points = pcall(function()
            path:ComputeAsync(root.Position, target)
            if path.Status == Enum.PathStatus.Success then return path:GetWaypoints() end
        end)
        path:Destroy()
        if not window.Alive or navRevision ~= revision or route ~= plan then return false end
        if not ok or not points or #points < 2 then return nil, "No clear route. Move closer and try again." end
        plan.points = points
        return false
    end
    if not route.points then
        if now >= route.untilTime then return nil, "Pathfinding timed out." end
        return false
    end
    local point = route.points[route.index]
    if point and route.index < #route.points and horizontalDistance(root.Position, point.Position) <= 1.5 then
        route.index += 1
        point = route.points[route.index]
    end
    if not point then return nil, "The route ended before reaching the destination." end
    if route.issued ~= route.index then
        route.issued = route.index
        route.untilTime = now + 3
        walkHumanoid, walkTarget = humanoid, point.Position
        if point.Action == Enum.PathWaypointAction.Jump then humanoid.Jump = true end
        humanoid:MoveTo(point.Position)
    elseif now >= route.untilTime then
        return nil, "The route was blocked. Move closer and try again."
    end
    return false
end

local function walkToStrip(now)
    local _, root = walkingCharacter()
    if not root then
        if route and route.owner == "play" then releaseWalk() end
        startUntil = 0
        show("Waiting for your character to be able to walk.")
        return
    end
    if layout.nearStartLine(root.Position, 0) then
        if route and route.owner == "play" then releaseWalk() end
        if startUntil == 0 then startUntil = now + 5 end
        show("On the start strip; waiting for the game.")
        if now >= startUntil then
            pausePlay("Auto Play paused: the strip did not start a throw. Step out and back in.")
        end
        return
    end
    startUntil = 0
    if now < nextPlan then return end
    nextPlan = now + 0.07
    show("Walking to the start strip.")
    local arrived, why = walkToward(now, goal, "play", 1.5)
    if arrived == nil and window.Alive and playToggle:Get() then pausePlay("Auto Play paused: " .. why) end
end

local function reachedCatchLimit()
    local limit = catchLimit:Get()
    if limit > 0 and catchesThisRun >= limit then
        pausePlay(string.format("Auto Play stopped: %d animals added (limit %d).", catchesThisRun, limit))
        return true
    end
    return false
end

local function playStep(now, isAiming, blocked)
    local camera = workspace.CurrentCamera
    if throwVisible() then
        if not round then
            releaseWalk()
            startUntil = 0
            round = {started = now, bag = bagCount()}
            show("Throw in progress.")
        end
        round.idleSince = nil
        if now - round.started > 95 then
            pausePlay("Auto Play paused: the throw did not finish. You can finish it manually.")
        elseif isAiming and visible(tap, playFx) and not noteSent and not blocked
            and 1 - pointer.Position.Y.Scale >= economy.note.perfectFrom + 0.012 then
            noteSent = true
            press(tap)
            if window.Alive and playToggle:Get() then show("Note played; waiting for the result.") end
        end
        return
    end
    if blocked or not camera or camera.CameraType == Enum.CameraType.Scriptable then
        if route or walkHumanoid then releaseWalk() end
        if round then round.idleSince = nil end
        startUntil = 0
        show("Auto Play waiting for the game, menu, or trainer to finish.")
        return
    end
    if round then
        round.idleSince = round.idleSince or now
        local settled = now - round.idleSince
        local currentBag = bagCount()
        local increase = currentBag and round.bag and currentBag - round.bag or 0
        if settled >= 0.8 and increase > 0 then
            animalsAdded += increase
            catchesThisRun += increase
            refreshTotals()
            if reachedCatchLimit() then return end
            round = nil
            nextPlan = now + 1
            local limit = catchLimit:Get()
            show(limit > 0 and string.format("%d / %d caught this run.", catchesThisRun, limit)
                or "Catch confirmed; preparing the next throw.")
        elseif settled >= 3 then
            pausePlay("Auto Play paused: no new animal appeared in the bag. Check the game's result.")
        end
        return
    end
    if not reachedCatchLimit() then walkToStrip(now) end
end

local function giftsReady()
    return tonumber(player:GetAttribute("GiftsReady")) or 0
end

local function giftsAvailable()
    local camera = workspace.CurrentCamera
    return player:GetAttribute("Loaded") == true and player:GetAttribute("Training") ~= true
        and camera and camera.CameraType ~= Enum.CameraType.Scriptable
        and not liveEvent() and not menuBusy() and not throwVisible()
end

local function findGiftsPanel(screen)
    local panel, close = findPanel(screen, "Gifts")
    local list = panel and panel:FindFirstChildWhichIsA("ScrollingFrame", true)
    if list then return panel, list, close end
end

local function nextReadyGift(job)
    for _, row in ipairs(job.list:GetChildren()) do
        local check = row:FindFirstChild("Check")
        if check and check:IsA("GuiObject") and not check.Visible and not job.sent[check] then
            local button
            if row:IsA("TextButton") then
                local claim = row:FindFirstChild("Claim")
                if claim and claim:IsA("GuiObject") and claim.Visible then button = row end
            elseif row:IsA("Frame") then
                local claim = row:FindFirstChildWhichIsA("TextButton")
                if claim and claim.Text == "CLAIM" then button = claim end
            end
            if button and button.Interactable and visible(button, job.screen) then return button, check end
        end
    end
end

claimReadyGifts = function()
    if not window.Alive or giftJob then return end
    if progressionJob or progressionWrite or round then
        giftStatus:SetDescription("Wait for the current throw or progression action to finish.")
        return
    end
    if giftsReady() <= 0 then
        giftStatus:SetDescription("No gifts are ready.")
        return
    end
    if awaitingGift and awaitingGift.Parent and not awaitingGift.Visible then
        giftStatus:SetDescription("Previous claim not confirmed. Check the game's Gifts menu before trying again.")
        return
    end
    awaitingGift = nil
    if not giftsAvailable() then
        giftStatus:SetDescription("Finish the throw, event, or training and close other menus first.")
        return
    end
    local screen = playerGui:FindFirstChild("Panels")
    local panel, list, close = findGiftsPanel(screen)
    if not panel then
        giftStatus:SetDescription("Could not find the game's Gifts menu.")
        return
    end
    local open = gameUi.panelOpen() and visible(panel, screen)
    if otherPanelVisible(screen, panel) or (gameUi.panelOpen() and not open) then
        giftStatus:SetDescription("Close the other game menu first.")
        return
    end
    local button
    if not open then
        local hud = playerGui:FindFirstChild("Hud")
        button = hud and hud:FindFirstChild("Gifts", true)
        if not button or not button:IsA("GuiButton") or not button.Interactable or not visible(button, hud) then
            giftStatus:SetDescription("The game's Gifts button is unavailable.")
            return
        end
    end
    releaseWalk()
    local now = os.clock()
    giftJob = {
        screen = screen, panel = panel, list = list, close = close, owned = not open, seen = open,
        nextScan = now + (open and 0.15 or 0.55), deadline = now + 4, claimed = 0, sent = {},
    }
    giftStatus:SetDescription("Checking the game's ready rewards.")
    if button and not pcall(press, button) then finishGifts("Could not open the Gifts menu.") end
end

local MAX_GIFTS_PER_BATCH = 16 -- The live menu has 12 gift cards and 4 quest rows.
local giftsClaimed = 0
local function giftStep(now)
    local job = giftJob
    if now < job.nextScan then return end
    job.nextScan = now + 0.2
    if awaitingGift and awaitingGift.Visible then
        awaitingGift = nil
        job.claimed += 1
        giftsClaimed += 1
        job.deadline = now + 4
        giftStatus:SetDescription(string.format("%d claimed; checking for more.", job.claimed))
        totals:SetValue("Gifts claimed", giftsClaimed)
        return -- Let the native ready count and any quest bonus settle before the next press.
    end
    if not giftsAvailable() or otherPanelVisible(job.screen, job.panel) then
        finishGifts("Stopped because the game is busy.")
        return
    end
    if not gameUi.panelOpen() or not visible(job.panel, job.screen) then
        if job.seen or now >= job.deadline then finishGifts("Gifts menu is no longer open.") end
        return
    end
    job.seen = true
    if awaitingGift then
        if now >= job.deadline then finishGifts("Last claim not confirmed; no retry was sent.") end
        return
    end
    if job.claimed >= MAX_GIFTS_PER_BATCH or giftsReady() <= 0 then
        finishGifts(giftsReady() <= 0 and "No ready gifts left." or "Batch limit reached.")
        return
    end
    local button, check = nextReadyGift(job)
    if button then
        job.sent[check] = true
        awaitingGift = check
        job.deadline = now + 4
        if not pcall(press, button) then finishGifts("Could not confirm the last claim; no retry was sent.") end
    elseif now >= job.deadline then
        finishGifts("No claim buttons matched. Check the game's Gifts menu.")
    end
end

local function trainingLimitStep(now, training, blocked)
    if trainingExitUntil > 0 then
        if not training or now >= trainingExitUntil then
            trainingExitUntil = 0
            breathToggle:Set(false, true)
            if training then
                show("Training exit did not confirm. Use the game's Stop button.")
            else
                local result = tostring(player:GetAttribute("Breath") or "?") .. " Breath"
                totals:SetValue("Last training stop", result)
                show("Training stopped at " .. result .. ".")
            end
        end
        return true
    end
    local breath = tonumber(player:GetAttribute("Breath"))
    if not training or not breath or breath < breathTarget:Get() then return false end
    if route or walkHumanoid then releaseWalk() end
    if trainingExitSent then
        breathToggle:Set(false, true)
        show("An exit was already sent. Use the game's Stop button if needed.")
    elseif not blocked and trainerStop.Interactable and visible(trainerStop, trainer) then
        trainingExitSent = true
        trainingExitUntil = now + 5
        show("Breath target reached; stopping fan training.")
        press(trainerStop)
    end
    return true -- Do not spend another Spin prompt once the target is reached.
end

-- Progression helpers are scoped together below so they share one action at a time.
do
    local instruments = require(shared.Config.Instruments)
    local upgrades = require(controllers.UpgradesController)
    local animals = require(controllers.AnimalsController)
    local musicShop = require(controllers.ShopController)
    local sellShop = require(controllers.SellController)
    local trainerController = require(controllers.TrainerController)
    local progression = window:Tab({Id = "progression", Title = "Progression"})
    local actions = progression:Section({Title = "Automatic progression"})
    local state = actions:Label({Text = "Status", Description = "Idle. Progression is off."})
    local lastStatus = "Idle. Progression is off."
    local function report(message)
        if window.Alive and message ~= lastStatus then
            lastStatus = message
            state:SetDescription(message)
        end
    end

    local yOffset = Vector3.new(0, 2, 0)
    local controls = {}
    local nextProgression, lastPlacement = 0, nil
    local function number(name)
        return tonumber(player:GetAttribute(name))
    end
    local function owns(id)
        for value in string.gmatch(player:GetAttribute("Owned") or "", "[^,]+") do
            if value == id then return true end
        end
        return false
    end
    local function ownBase()
        local index = number("BaseIndex")
        local bases = workspace:FindFirstChild("Bases")
        if index and bases and layout.BASES[index] then return index, bases:FindFirstChild("Base" .. index) end
    end
    local function current(job)
        return window.Alive and progressionJob == job and (not job.control or job.control:Get())
    end
    local function nativeModal()
        local screen = playerGui:FindFirstChild("Confirm")
        local modal = screen and screen:FindFirstChildWhichIsA("TextButton")
        if modal and visible(modal, screen) then return modal end
    end
    local function purchaseButtons(item)
        local modal = nativeModal()
        if not modal then return end
        local title, detail, price, buy, cancel
        for _, node in ipairs(modal:GetDescendants()) do
            if node:IsA("TextLabel") then
                if node.Text == "BUY INSTRUMENT?" then title = true end
                if node.Text:find(item.name .. "\nLuck x", 1, true) == 1 then detail = true end
                if node.Text == "$" .. rules.formatNumber(item.cost) then price = true end
            elseif node:IsA("TextButton") and node.Interactable and visible(node, modal) then
                if node.Text == "BUY" then buy = node end
                if node.Text == "CANCEL" then cancel = node end
            end
        end
        if title and detail and price then return buy, cancel end
    end
    local function stopOwnedTraining(job)
        if job.kind == "train" and job.approach and not job.exitDispatched and player:GetAttribute("Training") == true then
            local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
            local root = humanoid and humanoid.RootPart
            if job.entered or (root and horizontalDistance(root.Position, job.target) <= 7) then
                -- Use the game's early exit if its Stop button has not appeared yet.
                if visible(trainerStop, trainer) and trainerStop.Interactable then
                    pcall(press, trainerStop)
                else
                    pcall(trainerController.yield)
                end
            end
        end
    end
    local function finish(job, message, disarm, leaveTraining)
        if progressionJob ~= job then return end
        progressionJob = nil
        nextProgression = os.clock() + 0.9
        if route and route.owner == job then releaseWalk() end
        if disarm and job.control and window.Alive then job.control:Set(false, true) end
        if job.dialog then pcall(function() job.dialog:Close() end) end
        if job.prompt then
            local _, cancel = purchaseButtons(job.item)
            if cancel then pcall(press, cancel) end
        end
        if job.ownedPanel and job.panel and visible(job.close, job.screen) and job.close.Interactable
            and gameUi.panelOpen() and not otherPanelVisible(job.screen, job.panel) then
            pcall(press, job.close)
        end
        if leaveTraining then stopOwnedTraining(job) end
        if message then report(message) end
    end
    stopProgression = function(closing, message)
        if not closing then
            for _, control in pairs(controls) do control:Set(false, true) end
        end
        if progressionJob then finish(progressionJob, nil, false, true) end
        if not closing then report(message or "Stopped. All progression helpers are off.") end
    end

    local function addToggle(kind, text, detail)
        controls[kind] = actions:Toggle({
            Id = "auto_" .. kind, Text = text, Description = detail, Default = false, Persist = false,
            Callback = function(on)
                if on then
                    nextProgression = 0
                    if kind == "place" then lastPlacement = nil end
                    report(text .. " on.")
                elseif progressionJob and progressionJob.kind == kind then
                    finish(progressionJob, text .. " off.", false, true)
                else
                    report(text .. " off.")
                end
            end,
        })
    end
    addToggle("base", "Auto Upgrade Base", "Adds yard slots while you can afford the next upgrade.")
    addToggle("fan", "Auto Upgrade Fan", "Buys the next fan upgrade at your wind fan stand.")
    addToggle("instrument", "Auto Buy Best Instrument", "Buys and equips the highest-luck instrument you can afford, or equips your best owned one.")
    addToggle("place", "Auto Place Best", "Uses the game's Equip Best in your yard to improve income. Can move weaker animals back to the bag; never sells them.")
    addToggle("train", "Auto Train", "Walks to your fan, uses Spin, and stops at the enabled Breath target or maximum Breath. Takes priority over new throws.")
    local reserve = actions:NumberInput({
        Id = "cash_reserve", Text = "Cash reserve", Min = 0, Max = 1e45, Default = 0, Step = 1,
        Description = "Minimum in-game cash to keep after any automatic purchase. Does not affect equipping an owned instrument.",
    })
    local function canPay(cost)
        local money = number("Money")
        return money and type(cost) == "number" and cost >= 0 and cost < math.huge and money - cost >= reserve:Get()
    end
    local function bestInstrument()
        for index = #instruments, 1, -1 do
            local item = instruments[index]
            if owns(item.id) or canPay(item.cost) then return item end
        end
    end
    local function placementKey()
        return table.concat({tostring(bagCount()), tostring(number("PenCount")), tostring(number("Slots")),
            tostring(player:GetAttribute("Carrying")), tostring(number("Income"))}, ":")
    end
    local function trainingGoal()
        return breathToggle:Get() and breathTarget:Get() or maxBreath
    end
    local function worldReady()
        local camera = workspace.CurrentCamera
        return player:GetAttribute("Loaded") == true and not liveEvent() and not menuBusy()
            and not throwVisible() and camera and camera.CameraType ~= Enum.CameraType.Scriptable
    end
    local function atZone(zone, point)
        if not zone or not zone.Parent then return false end
        local p = zone.CFrame:PointToObjectSpace(point)
        local width = zone.Size.X
        local dx = p.X + width / 2
        return dx >= -0.5 and dx * dx + p.Z * p.Z <= width * width and math.abs(p.Y) < 8
    end
    local function zoneFor(kind)
        local map = workspace:FindFirstChild("Map")
        local model = kind == "instrument" and workspace:FindFirstChild("MusicShop")
            or kind == "sell" and map and map:FindFirstChild("SellShop")
        local zone = model and model:FindFirstChild("Zone")
        if zone and zone:IsA("BasePart") then return zone end
    end
    local function station(job, kind)
        job.zone = zoneFor(kind)
        job.screen = playerGui:FindFirstChild("Panels")
        job.panel, job.close = findPanel(job.screen, kind == "instrument" and "Music Shop" or "Sell Animals")
        if not job.zone or not job.panel then return false end
        job.ownedPanel = not visible(job.panel, job.screen)
        job.target = job.zone.Position + yOffset
        job.openPanel = kind == "instrument" and musicShop.open or sellShop.open
        return true
    end
    local function walk(job, now)
        local arrived, why = walkToward(now, job.target, job, 1.65)
        if arrived == nil and current(job) then finish(job, "Paused: " .. why, true) end
        return arrived == true and current(job)
    end
    local function panelReady(job, now, root)
        if not atZone(job.zone, root.Position) then
            if not job.stage then walk(job, now) end
            return false
        end
        if route and route.owner == job then releaseWalk() end
        if root.AssemblyLinearVelocity.Magnitude >= 5 then return false end
        if gameUi.panelOpen() and visible(job.panel, job.screen) then
            -- The native Sell Animals panel reads the inventory as it opens.
            if job.kind == "sell" and not job.inventoryAt then job.inventoryAt = now + 1 end
            return true
        end
        if not job.openAt then
            job.openAt = now
        elseif now - job.openAt > 2 then
            finish(job, "The native shop did not open.", true)
        elseif now - job.openAt > 0.3 and not job.openedManually and not gameUi.panelOpen() then
            job.openedManually = true
            job.openPanel()
        end
        return false
    end
    local function readyInside(job)
        local _, root = walkingCharacter()
        return current(job) and root and worldReady() and not player:GetAttribute("Training")
            and atZone(job.zone, root.Position) and gameUi.panelOpen() and visible(job.panel, job.screen)
            and not otherPanelVisible(job.screen, job.panel)
    end
    local function instrumentButton(job, expected)
        for _, node in ipairs(job.panel:GetDescendants()) do
            if node:IsA("TextLabel") and node.Text == job.item.name then
                for _, button in ipairs(node.Parent:GetChildren()) do
                    if button:IsA("TextButton") and button.Text:match("^%s*(.-)%s*$") == expected
                        and button.Interactable and visible(button, job.screen) then return button end
                end
            end
        end
    end

    local pendingInstrument
    local function nativeCall(job, writing, fn, ...)
        job.requestAt = os.clock()
        if writing then progressionWrite = job end
        local ok, first, second = pcall(fn, ...)
        if progressionWrite == job then progressionWrite = nil end
        if not current(job) then return end
        job.requestAt = nil
        if not ok then
            finish(job, writing and "Game action could not be confirmed; no retry sent." or "Inventory could not be read.", true)
            return
        end
        return true, first, second
    end
    local inventoryAt = 0
    local function animalCall(job, action, allowed, callback, uid)
        local writing = action ~= "list"
        -- Space native inventory reads and actions. Only a read can be retried.
        for _ = 1, writing and 1 or 2 do
            job.requestAt = os.clock()
            local delay = math.max(inventoryAt, job.inventoryAt or 0) - job.requestAt
            if delay > 0 then task.wait(delay) end
            if not current(job) then return end
            if not allowed() then
                finish(job, "Inventory or location changed; no further action sent.", true)
                return
            end
            inventoryAt = os.clock() + 0.9
            local completed, accepted, data = nativeCall(job, writing, animals.act, action, uid)
            inventoryAt = math.max(inventoryAt, os.clock() + 0.9)
            if not completed then return end
            if accepted == true and type(data) == "table" and type(data.animals) == "table" then
                callback(data)
                return
            end
            if accepted ~= nil then break end
        end
        finish(job, not writing and "The game did not return an inventory list."
            or (action == "sell" and "Last sale not confirmed; no retry sent." or "Equip Best not confirmed; no retry sent."), true)
    end
    local function saleSnapshot(data)
        local sale = {prices = {}, count = 0, total = 0, protected = {}, pen = data.inPen, slots = data.capacity}
        if data.total ~= #data.animals or type(sale.pen) ~= "number" or type(sale.slots) ~= "number" then return end
        sale.bag = data.total - sale.pen
        local seen = {}
        for _, record in ipairs(data.animals) do
            if type(record) ~= "table" or type(record.uid) ~= "string" or seen[record.uid]
                or type(record.placed) ~= "boolean" or type(record.carried) ~= "boolean"
                or type(record.locked) ~= "boolean" or type(record.shop) ~= "boolean" then return end
            local id = record.uid
            seen[id] = true
            if not (record.placed or record.carried or record.locked or record.shop) then
                if type(record.sell) ~= "number" or not (record.sell >= 0 and record.sell < math.huge) then return end
                sale.prices[id] = record.sell
                sale.count += 1
                sale.total += record.sell
            else
                sale.protected[id] = (record.placed and 1 or 0) + (record.carried and 2 or 0)
                    + (record.locked and 4 or 0) + (record.shop and 8 or 0)
                if record.carried then
                    if sale.carried then return end
                    sale.carried = id
                end
            end
        end
        return sale
    end
    local sellActions = progression:Section({Title = "Backpack sale"})
    sellActions:Button({
        Id = "sell_all", Text = "Sell All", ActionText = "Preview", Style = "Danger",
        Description = "Walks to the sell stall and previews the eligible backpack sale. It won't sell without confirmation.",
        Callback = function()
            if progressionJob or giftJob or progressionWrite or round or not worldReady() or nativeModal() or player:GetAttribute("Training") then
                report("Finish the current game action before opening a sale.")
                return
            end
            local job = {kind = "sell", untilTime = os.clock() + 20}
            if not station(job, "sell") then report("The game's Sell Animals stall is unavailable."); return end
            if gameUi.panelOpen() and not visible(job.panel, job.screen) then report("Close the other game menu first."); return end
            if route and route.owner == "play" then releaseWalk() end
            progressionJob = job
            report("Walking to the Sell Animals stall.")
        end,
    })
    sellActions:Button({
        Id = "stop_from_progression", Text = "Stop All", ActionText = "Stop", Style = "Danger",
        Callback = function() stopAll() end,
    })

    local function saleStillCurrent(sale)
        local carrying = player:GetAttribute("Carrying")
        if type(carrying) ~= "string" or carrying == "" then carrying = nil end
        return sale and sale.bag == bagCount() and sale.pen == number("PenCount") and sale.slots == number("Slots")
            and sale.carried == carrying
    end
    local function matchesSale(before, after, removed)
        if not after or before.count - (removed and 1 or 0) ~= after.count or before.pen ~= after.pen
            or before.slots ~= after.slots then return false end
        for id, price in pairs(before.prices) do
            if id == removed then
                if after.prices[id] ~= nil or after.protected[id] ~= nil then return false end
            elseif after.prices[id] ~= price then return false end
        end
        for id, flags in pairs(before.protected) do if after.protected[id] ~= flags then return false end end
        for id in pairs(after.protected) do if before.protected[id] == nil then return false end end
        return true
    end
    local function sellStep(job, now, root)
        if not panelReady(job, now, root) then return end
        if job.stage == "confirm" then return end
        local function canReadSale() return readyInside(job) and not nativeModal() end
        if job.stage == "recheck" then
            animalCall(job, "list", canReadSale, function(data)
                local sale = saleSnapshot(data)
                if not readyInside(job) or nativeModal() or not matchesSale(job.preview, sale) or not saleStillCurrent(sale) then
                    finish(job, "Inventory or stall access changed. Nothing sold; open a fresh preview.")
                    return
                end
                job.sale, job.stage, job.sold, job.proceeds = sale, "selling", 0, 0
                job.untilTime = os.clock() + 12 + sale.count * 3
            end)
        elseif job.stage == "selling" then
            if now < (job.nextSale or 0) then return end
            if not saleStillCurrent(job.sale) or nativeModal() then
                finish(job, string.format("Stopped after %d confirmed sales; the inventory or game menu changed.", job.sold))
                return
            end
            local uid, price = next(job.sale.prices)
            if not uid then
                finish(job, string.format("Sold %d backpack animals for $%s. Protected animals were kept.", job.sold, rules.formatNumber(job.proceeds)))
                return
            end
            local previous = job.sale
            animalCall(job, "list", canReadSale, function(data)
                local fresh = saleSnapshot(data)
                if not readyInside(job) or nativeModal() or not matchesSale(previous, fresh) or not saleStillCurrent(fresh) then
                    finish(job, string.format("Stopped after %d confirmed sales; inventory or stall access changed.", job.sold))
                    return
                end
                animalCall(job, "sell", function() return canReadSale() and saleStillCurrent(fresh) end, function(updated)
                    local after = saleSnapshot(updated)
                    if not matchesSale(fresh, after, uid) then
                        finish(job, string.format("Stopped after %d confirmed sales; the last sale or inventory change needs checking.", job.sold))
                        return
                    end
                    job.sale, job.sold, job.proceeds = after, job.sold + 1, job.proceeds + price
                    job.nextSale = os.clock() + 0.55
                    report(string.format("Sold %d of %d confirmed backpack animals.", job.sold, job.preview.count))
                end, uid)
            end)
        else
            animalCall(job, "list", canReadSale, function(data)
                local sale = saleSnapshot(data)
                if not readyInside(job) or not saleStillCurrent(sale) then
                    finish(job, "The backpack or stall changed before preview. Nothing sold.")
                elseif sale.count == 0 then
                    finish(job, "No eligible backpack animals to sell.")
                else
                    job.preview, job.stage, job.untilTime = sale, "confirm", os.clock() + 60
                    report("Review the backpack sale. Nothing has been sold.")
                    job.dialog = window:Dialog({
                        Title = "Sell all eligible backpack animals?",
                        Content = string.format("Sell %d animals for $%s? Placed, carried, locked, and shop animals are excluded. This cannot be undone.", sale.count, rules.formatNumber(sale.total)),
                        Dismissible = false,
                        Buttons = {
                            {Text = "Cancel", Callback = function() finish(job, "Sale cancelled. Nothing sold.") end},
                            {Text = "Sell " .. sale.count, Style = "Danger", Callback = function()
                                if not current(job) or job.stage ~= "confirm" then return end
                                if not readyInside(job) or nativeModal() then
                                    finish(job, "The stall is no longer available. Nothing sold.")
                                    return
                                end
                                job.stage, job.untilTime = "recheck", os.clock() + 9
                            end},
                        },
                    })
                end
            end)
        end
    end

    local function slotCost(level)
        if type(level) ~= "number" or level >= economy.upgrades.BaseSlots.maxLevel then return end
        local ok, result = pcall(rules.upgradeCost, "BaseSlots", level)
        if ok then return result end
    end
    local function upgradeStep(job, now, root)
        local level = number(job.attribute) or (job.kind == "base" and 0 or 1)
        if job.stage == "result" then
            if level and level > job.level then
                local value = job.kind == "base" and (tostring(number("Slots") or "?") .. " yard slots") or ("fan level " .. level)
                finish(job, "Upgrade confirmed: " .. value .. ".")
            elseif now >= job.resultBy then
                finish(job, "Upgrade did not confirm; no retry sent.", true)
            end
            return
        end
        local _, base = ownBase()
        if not job.anchor.Parent or base ~= job.base or not job.controlObject.Parent then
            finish(job, "The owned upgrade stand is unavailable.", true)
            return
        end
        if (root.Position - job.anchor.Position).Magnitude > job.controlObject.MaxActivationDistance - 0.3 then
            walk(job, now)
            return
        end
        if route and route.owner == job then releaseWalk() end
        local fan = job.kind == "fan" and upgrades.nextTrainer()
        local cost = job.kind == "base" and slotCost(level) or (fan and fan.cost)
        if level ~= job.level or not canPay(cost) then finish(job, "Upgrade price or eligibility changed."); return end
        if job.kind == "fan" and not job.controlObject.Enabled then finish(job, "The fan prompt is not available.", true); return end
        job.stage, job.resultBy = "result", now + 8
        report("Buying " .. job.name .. " for $" .. rules.formatNumber(cost) .. ".")
        nativeCall(job, true, job.kind == "base" and upgrades.buySlots or upgrades.upgradeTrainer)
    end

    local function instrumentConfirmed(purchase)
        return player:GetAttribute("Equipped") == purchase.item.id and (not purchase.buy or owns(purchase.item.id))
    end
    local function dispatchInstrument(job, button, buy, now)
        pendingInstrument = {item = job.item, buy = buy}
        job.purchase = pendingInstrument
        job.prompt, job.stage, job.resultBy = false, "result", now + 8
        report((buy and "Buying " or "Equipping ") .. job.item.name .. ".")
        press(button)
    end
    local function instrumentStep(job, now, root)
        if job.stage == "result" then
            if instrumentConfirmed(job.purchase) then
                pendingInstrument = nil
                finish(job, "Equipped " .. job.item.name .. " (x" .. rules.formatNumber(job.item.luck) .. " luck).")
            elseif job.purchase.buy and owns(job.item.id) then
                pendingInstrument, job.stage, job.purchase = nil, nil, nil
                job.untilTime = now + 10
                report("Purchase confirmed: " .. job.item.name .. ". Equipping it now.")
            elseif now >= job.resultBy then
                finish(job, "Instrument change not confirmed. Check the Music Shop; no retry was sent.", true)
            end
            return
        end
        if not panelReady(job, now, root) then return end
        if bestInstrument() ~= job.item or player:GetAttribute("Equipped") == job.item.id then
            finish(job, "Instrument eligibility changed; checking again.")
            return
        end
        if job.stage == "confirm" then
            local buy = purchaseButtons(job.item)
            if buy and canPay(job.item.cost) and not owns(job.item.id) then
                dispatchInstrument(job, buy, true, now)
            elseif now >= job.confirmBy then
                finish(job, "The expected native buy confirmation did not appear; no purchase sent.", true)
            end
        elseif owns(job.item.id) then
            local button = instrumentButton(job, "EQUIP")
            if button then dispatchInstrument(job, button, false, now) end
        elseif canPay(job.item.cost) then
            local button = instrumentButton(job, rules.formatNumber(job.item.cost))
            if button then
                job.prompt, job.stage, job.confirmBy = true, "confirm", now + 3
                press(button)
            end
        end
    end

    local function inYard(job, position)
        local index, base = ownBase()
        if index ~= job.index or base ~= job.base then return false end
        local center, half = layout.penBounds(index)
        local delta = position - center
        return math.abs(delta.X) <= half.X and delta.Z >= -half.Y + layout.PEN_FREE_FRONT
            and delta.Z <= half.Y and math.abs(delta.Y) < 10
    end
    local function placementState(data)
        local all, yard, ids = {}, {}, {}
        if type(data.capacity) ~= "number" or data.capacity < 1 or data.total ~= #data.animals then return end
        for _, animal in ipairs(data.animals) do
            if type(animal) ~= "table" or type(animal.uid) ~= "string" or ids[animal.uid]
                or type(animal.placed) ~= "boolean" or type(animal.income) ~= "number"
                or not (animal.income >= 0 and animal.income < math.huge) then return end
            ids[animal.uid] = true
            all[#all + 1] = animal.income
            if animal.placed then yard[#yard + 1] = animal.income end
        end
        if #yard ~= data.inPen or #yard > data.capacity then return end
        table.sort(all, function(a, b) return a > b end)
        table.sort(yard, function(a, b) return a > b end)
        local bestCount = math.min(#all, data.capacity)
        local improve = #yard < bestCount
        for i = 1, #yard do if all[i] > yard[i] then improve = true; break end end
        return {yard = yard, ids = ids, improve = improve, total = #all}
    end
    local function placeStep(job, now, root)
        if not inYard(job, root.Position) then walk(job, now); return end
        if route and route.owner == job then releaseWalk() end
        local signature = placementKey()
        local function canPlace()
            local _, currentRoot = walkingCharacter()
            return currentRoot and worldReady() and not gameUi.panelOpen() and not nativeModal()
                and not player:GetAttribute("Training") and inYard(job, currentRoot.Position) and placementKey() == signature
        end
        animalCall(job, "list", canPlace, function(data)
            local before = placementState(data)
            if not canPlace() or data.inPen ~= number("PenCount") or data.capacity ~= number("Slots") then
                finish(job, "Inventory or position changed before placement. No action sent.", true)
                return
            end
            if not before then finish(job, "Couldn't verify the yard lineup. No action sent.", true); return end
            if not before.improve then
                lastPlacement = signature
                finish(job, "The best available animals are already in the yard.")
                return
            end
            report("Using the game's Equip Best action.")
            animalCall(job, "placeBest", canPlace, function(updated)
                local after = placementState(updated)
                local preserved = after and before.total == after.total
                if preserved then
                    for id in pairs(before.ids) do if not after.ids[id] then preserved = false; break end end
                end
                if not preserved then finish(job, "Inventory changed during Equip Best; check My Animals.", true); return end
                local improved = #after.yard > #before.yard
                if not improved and #after.yard == #before.yard then
                    for i, income in ipairs(after.yard) do
                        if income ~= before.yard[i] then improved = income > before.yard[i]; break end
                    end
                end
                lastPlacement = placementKey()
                if improved then
                    finish(job, string.format("Equip Best confirmed: %d animals placed; all animals kept.", #after.yard))
                else
                    finish(job, "Equip Best did not improve the yard; no retry sent.", true)
                end
            end)
        end)
    end

    local function trainStep(job, now, training)
        if job.entered and not training then
            if job.exitDispatched and (number("Breath") or 0) >= job.exitGoal then
                if breathToggle:Get() and (number("Breath") or 0) >= breathTarget:Get() then breathToggle:Set(false, true) end
                local result = tostring(number("Breath") or "?") .. " Breath"
                totals:SetValue("Last training stop", result)
                show("Training stopped at " .. result .. ".")
                finish(job, "Auto Train completed at " .. result .. ".", true)
            else
                finish(job, "Training ended. Auto Train is off.", true)
            end
            return
        end
        if training then
            if not job.approach then finish(job, "Training was started manually. Auto Train is off.", true); return end
            if not job.entered then
                if route and route.owner == job then releaseWalk() end
                job.entered = true
                report("Fan training started. Using Spin when available.")
            end
            if job.exitDispatched then
                if now >= job.exitBy then finish(job, "The training exit did not confirm. Use the game's Stop button.", true) end
                return
            end
            if (number("Breath") or 0) >= trainingGoal() then
                if not menuBusy() and not gameUi.panelOpen() and not liveEvent() and not nativeModal()
                    and trainerStop.Interactable and visible(trainerStop, trainer) then
                    job.exitDispatched, job.exitGoal, job.exitBy = true, trainingGoal(), now + 6
                    report("Breath target reached. Stopping training.")
                    press(trainerStop)
                end
            elseif not menuBusy() and not gameUi.panelOpen() and not liveEvent() and not nativeModal() then
                spinOnce()
            end
            return
        end
        if not worldReady() or gameUi.panelOpen() or nativeModal() then
            finish(job, "Auto Train stopped because the game is busy.", true, true)
            return
        end
        if (number("Breath") or 0) >= trainingGoal() then
            finish(job, "Auto Train is off: you are already at the Breath target.", true)
            return
        end
        local _, base = ownBase()
        if base ~= job.base or not job.pad:IsDescendantOf(base) then
            finish(job, "Your fan pad is no longer available.", true)
            return
        end
        job.approach = true
        if walk(job, now) then
            job.arriveBy = job.arriveBy or now + 4
            report("At your fan pad, waiting for training to start.")
            if now >= job.arriveBy then finish(job, "Training did not start. Check your fan pad.", true) end
        end
    end

    local function nextJob(now, root)
        local index, base = ownBase()
        if not base then return end
        local panelOpen = gameUi.panelOpen()
        local function make(kind)
            return {kind = kind, control = controls[kind], base = base, index = index, untilTime = now + 22}
        end
        if not panelOpen and not pendingInstrument then
            if controls.base:Get() then
                local level = number("Up_BaseSlots") or 0
                if canPay(slotCost(level)) then
                    local anchor = base:FindFirstChild("SlotsButton")
                    local button = anchor and anchor:FindFirstChild("Buy")
                    if anchor and anchor:IsA("BasePart") and button and button:IsA("ClickDetector") then
                        local job = make("base")
                        job.attribute, job.level, job.anchor, job.controlObject = "Up_BaseSlots", level, anchor, button
                        job.target, job.name = layout.baseSpawn(index).Position, "base slots"
                        return job, "Auto Upgrade Base: heading to your slot upgrade."
                    end
                end
            end
            if controls.fan:Get() then
                local level = number("TrainerLevel") or 1
                local fan = upgrades.nextTrainer()
                if fan and canPay(fan.cost) then
                    local stand = workspace:FindFirstChild("TrainerUpgrade")
                    local anchor = stand and stand:FindFirstChild("Anchor")
                    local button = anchor and anchor:FindFirstChildWhichIsA("ProximityPrompt")
                    if anchor and anchor:IsA("BasePart") and button and button.Enabled
                        and horizontalDistance(anchor.Position, layout.trainerUpgrade(index)) < 2 then
                        local job = make("fan")
                        job.attribute, job.level, job.anchor, job.controlObject = "TrainerLevel", level, anchor, button
                        job.target, job.name = anchor.Position + Vector3.new(0, 1, 2), fan.name
                        return job, "Auto Upgrade Fan: heading to your fan stand."
                    end
                end
            end
        end
        if controls.instrument:Get() and not pendingInstrument then
            local item = bestInstrument()
            if item and player:GetAttribute("Equipped") ~= item.id then
                local job = make("instrument")
                job.item = item
                if station(job, "instrument") and (not panelOpen or atZone(job.zone, root.Position)
                    and visible(job.panel, job.screen) and not otherPanelVisible(job.screen, job.panel)) then
                    return job, "Auto Buy Best Instrument: " .. item.name .. "."
                end
            end
        end
        if panelOpen then return end
        if controls.place:Get() and (bagCount() or 0) > 0 and lastPlacement ~= placementKey() then
            local job = make("place")
            job.target = layout.penBounds(index) + yOffset
            return job, "Auto Place Best: checking your yard lineup."
        end
        if controls.train:Get() then
            local breath = number("Breath")
            if breath and breath >= trainingGoal() then
                controls.train:Set(false, true)
                report("Auto Train is off: you are already at the Breath target.")
            elseif breath then
                local model = base:FindFirstChild("Trainer")
                local pad = model and model:FindFirstChild("Pad")
                if pad and pad:IsA("BasePart") then
                    local job = make("train")
                    job.pad, job.target = pad, pad.Position + yOffset
                    return job, "Auto Train: walking to your fan."
                end
            end
        end
    end

    local stepAfter = 0
    local function processJob(job, now, training)
        if not current(job) then finish(job, nil, false, true); return false end
        if job.requestAt then
            if now - job.requestAt >= 8 then finish(job, "Game response timed out; no retry sent.", true, true) end
            return true
        end
        if not (job.kind == "train" and job.entered) and now >= job.untilTime then
            finish(job, job.kind == "sell" and "Sale timed out. Open a new preview to continue." or "Automatic action timed out. No retry sent.", true, true)
            return true
        end
        if job.kind == "train" then trainStep(job, now, training); return true end
        if job.stage == "result" then
            if job.kind == "instrument" then instrumentStep(job, now) else upgradeStep(job, now) end
            return true
        end
        local _, root = walkingCharacter()
        if not root or not worldReady() or training
            or gameUi.panelOpen() and (not job.panel or not visible(job.panel, job.screen) or otherPanelVisible(job.screen, job.panel))
            or nativeModal() and not job.prompt then
            finish(job, "Progression action stopped because the game is busy.", true)
            return false
        end
        if job.panel and job.stage and not readyInside(job) then
            finish(job, job.kind == "sell" and "Sale stopped because you left or closed the stall." or "Music Shop closed; no further action sent.", true)
            return true
        end
        if job.kind == "sell" then sellStep(job, now, root)
        elseif job.kind == "instrument" then instrumentStep(job, now, root)
        elseif job.kind == "place" then placeStep(job, now, root)
        else upgradeStep(job, now, root) end
        return true
    end
    progressionStep = function(now, training)
        if now < stepAfter then return progressionJob ~= nil or progressionWrite ~= nil end
        stepAfter = now + 0.09
        if progressionJob then return processJob(progressionJob, now, training) end
        if progressionWrite then return true end
        if now < nextProgression or round or training then return false end
        local armed = false
        for _, control in pairs(controls) do if control:Get() then armed = true; break end end
        if not armed or not worldReady() or nativeModal() then return false end
        if pendingInstrument and (instrumentConfirmed(pendingInstrument) or pendingInstrument.buy and owns(pendingInstrument.item.id)) then
            pendingInstrument = nil
        end
        if pendingInstrument then
            for _, kind in ipairs({"base", "fan", "instrument"}) do
                if controls[kind]:Get() then controls[kind]:Set(false, true) end
            end
            report("Previous instrument change is unconfirmed. Check the Music Shop before reloading Assist.")
        end
        local _, root = walkingCharacter()
        if not root then return false end
        local job, message = nextJob(now, root)
        if not job then
            nextProgression = now + 0.45
            return false
        end
        if route and route.owner == "play" then releaseWalk() end
        progressionJob = job
        report(message)
        return true
    end
end

local echoOpened
local function step(now)
    local isAiming = visible(gauge, playFx)
    local isEcho = visible(echo, playFx)
    local isSpin = visible(spin, trainer)
    if not isAiming then noteSent = false end
    if not isEcho then
        echoSent, ringSeen, echoOpened = false, false, nil
    elseif not echoOpened then
        echoOpened = now
    end
    if not isSpin then spinSent = false end

    if giftJob then giftStep(now); return end
    local training = player:GetAttribute("Training") == true
    if not training then trainingExitSent = false end
    local autoPlay, autoEcho, autoSpin = playToggle:Get(), echoToggle:Get(), spinToggle:Get()
    local menu = menuBusy() or gameUi.panelOpen()
    local event = liveEvent()
    local autoTraining = progressionJob and progressionJob.kind == "train"
    if not autoTraining and breathToggle:Get() and trainingLimitStep(now, training, menu or event) then return end
    local special = player:GetAttribute("ShowcaseArmed") ~= nil and player:GetAttribute("CreatorShowcase") == true
    if autoEcho then
        if echoCheckUntil > 0 then
            if now > echoCheckUntil then
                echoCheckUntil = 0
            elseif visible(echoGain, playFx) and echoGain.Text:sub(1, 1) == "+" then
                echoCheckUntil = 0
                echoBoosts += 1
                lastBoost = echoGain.Text
                refreshTotals()
                show("Echo bonus confirmed: " .. lastBoost)
            end
        end
        if isEcho and not echoSent and not menu and not event and not training and not special and visible(tap, playFx) then
            local size, buttonSize = ring.Size.X.Offset, echoButton.Size.X.Offset
            ringSeen = ringSeen or size > buttonSize + 45
            if (ringSeen or now - echoOpened >= 0.08) and ringStroke.Color == green
                and size <= buttonSize + 5 and size >= buttonSize - 18 then
                echoSent = true
                fireSignal(echoButton.MouseButton1Down, 0, 0)
                if not window.Alive or not echoToggle:Get() then return end
                echoCheckUntil = now + 7
                echoTaps += 1
                refreshTotals()
                show("Echo tapped; waiting for the bonus.")
            end
        end
    end
    if not autoTraining and autoSpin and isSpin and not menu and not event and training then spinOnce() end
    -- Let an active throw settle before a progression action can change inventory.
    if progressionStep(now, training) then return end
    if autoPlay and playToggle:Get() then
        local lucky = player:GetAttribute("LuckyArmed") == true and (player:GetAttribute("LuckyThrows") or 0) > 0
        if special or lucky then
            pausePlay("Auto Play paused: a special throw is armed. Trigger it yourself or disarm it.")
        else
            playStep(now, isAiming, menu or event or training)
        end
    end
end

-- This handle is only for controlling or closing this script's own window.
local env = type(getgenv) == "function" and getgenv() or _G
local key = "WakeUpAnimalAssist"
window:OnDestroy(function()
    stopProgression(true)
    releaseWalk()
    finishGifts()
    if env[key] == window then env[key] = nil end
end)
window:Give(runService.Heartbeat:Connect(function()
    if not window.Alive then return end
    local ok, problem = pcall(step, os.clock())
    if not ok and window.Alive then
        stopAll("Stopped: " .. (tostring(problem):match("^[^\n]+") or "unknown error"))
    end
end))
env[key] = window
return {window = "Wake Up Animal Assist", ready = true, helpersEnabled = false}
