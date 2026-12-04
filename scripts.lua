--!nonstrict
-- Luau / LocalScript / StarterPlayer > StarterPlayerScripts
-- Adapter inspected against JujutsuBeatdown_PVE - Copy.rbxl, 2026-12-04.
-- The inspected copy contains no server scripts. Damage, regeneration and
-- movement acceptance require the original server.
-- Existing copy errors include ByteNet.dataTypes.nothing and CameraModule.Popper.
-- v4: player flight/blink, aura, ranged M1 and optional PlayerAbilityKit bridge.
-- Without that server bridge, aura uses the game's normal M1 at melee range;
-- ranged damage and direct NPC pulling remain server-controlled.
-- Farm uses the existing M1/ability controllers and their server cooldowns.
-- Health is read from the game. Recovery waits for server-side healing.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
assert(player, "SonicPVE must run as a LocalScript")
local playerGui = player:WaitForChild("PlayerGui", 15)
if not playerGui then
    warn("[SonicPVE] PlayerGui unavailable")
    return
end

local PRESETS = {
    { radius = 90, speed = 26, height = 24, interval = 0.12 },
    { radius = 140, speed = 32, height = 30, interval = 0.10 },
    { radius = 200, speed = 40, height = 38, interval = 0.08 },
    { radius = 260, speed = 48, height = 46, interval = 0.06 },
    { radius = 320, speed = 56, height = 54, interval = 0.05 },
}
local TELEPORT = {
    interval = 0.3,
    followDistance = 2.5,
    minimumDistance = 4.5,
    maximumDistance = 14,
    targetTurnCosine = math.cos(math.rad(25)),
    angles = { 0, math.rad(25), math.rad(-25) },
}
local RECOVERY = {
    enterFraction = 0.30,
    resumeFraction = 0.60,
    minimumHeight = 60,
    retryInterval = 0.5,
    displacement = 8,
}
local POWERS = {
    -- Modifier avoids colliding with the game's normal F/R/G/T combat inputs.
    -- Set nil to use unmodified keys instead.
    hotkeyModifier = Enum.KeyCode.LeftAlt,
    flySpeed = 120,
    blinkDistance = 40,
    blinkCooldown = 2,
    inputRate = 12,
    meleeAuraRadius = 9,
    manualPause = 1.2,
}
local function powerHotkey(key)
    local modifier = POWERS.hotkeyModifier
    return modifier and (modifier.Name:gsub("^Left", ""):gsub("^Right", "") .. "+" .. key) or key
end
local settings = {
    level = 2,
    enabled = true,
    gather = false,
    targetMode = "Đám đông",
    attack = true,
    skills = true,
    dodge = true,
    behind = true,
    retreat = true,
    aura = false,
    fly = false,
    ranged = false,
    flySpeed = 120,
}
local powers = { pauseUntil = 0 }
local alive = true
local connections = {}
local workers = {}
local modules = {}
local loadErrors = {}
local notices = {}
local candidates = {}
local character, humanoid, root
local attachment, positionAlign, orientationAlign, savedAutoRotate
local rallyPoint, currentTarget
local heldAttack = false
local activeSkill
local lastSkillAt = 0
local lastSkillAttemptAt = -math.huge
local skillRetryAt = {}
local gatherTarget, gatherUntil, nextGatherAt
local lured = setmetatable({}, { __mode = "k" })
local retreating = false
local teleportTarget, lastTeleportPosition, lastTargetPosition, lastTargetForward
local lastTeleportAt = -math.huge
local lastTeleportSucceededAt = -math.huge
local recovering = false
local recoveryAnchor, recoveryOrigin, recoveryForward
local lastRecoveryAttemptAt = -math.huge
local healthConnection, maxHealthConnection
local recoveryStep
local statusText = "Đang nạp adapter của map"

local function resetTeleport()
    teleportTarget, lastTeleportPosition, lastTargetPosition, lastTargetForward = nil, nil, nil, nil
    lastTeleportAt = -math.huge
    lastTeleportSucceededAt = -math.huge
end
local function resetRecovery()
    recovering = false
    recoveryAnchor, recoveryOrigin, recoveryForward = nil, nil, nil
    lastRecoveryAttemptAt = -math.huge
end
local function disconnectHealth()
    if healthConnection then healthConnection:Disconnect() end
    if maxHealthConnection then maxHealthConnection:Disconnect() end
    healthConnection, maxHealthConnection = nil, nil
end

local function connect(signal, callback)
    local connection = signal:Connect(callback)
    table.insert(connections, connection)
    return connection
end

local function notice(key, message)
    notices[key] = message
end

local function guarded(key, callback)
    local ok, result = pcall(callback)
    if not ok then
        notice(key, tostring(result):sub(1, 190))
    end
    return ok, result
end

local function create(className, parent, properties)
    local instance = Instance.new(className)
    for property, value in pairs(properties) do
        instance[property] = value
    end
    instance.Parent = parent
    return instance
end

local previous = playerGui:FindFirstChild("SonicPVEMenu")
if previous then
    local stop = previous:FindFirstChild("Stop")
    if stop and stop:IsA("BindableEvent") then
        stop:Fire()
    end
    previous:Destroy()
end

local gui = create("ScreenGui", playerGui, {
    Name = "SonicPVEMenu",
    ResetOnSpawn = false,
    DisplayOrder = 11000,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
})
local stopEvent = create("BindableEvent", gui, { Name = "Stop" })
local palette = {
    background = Color3.fromRGB(18, 23, 32),
    surface = Color3.fromRGB(30, 38, 51),
    text = Color3.fromRGB(234, 240, 248),
    muted = Color3.fromRGB(160, 176, 195),
    accent = Color3.fromRGB(87, 214, 173),
}
local panel = create("Frame", gui, {
    Name = "Panel",
    AnchorPoint = Vector2.new(0, 0.5),
    Position = UDim2.new(0, 14, 0.5, 0),
    Size = UDim2.fromOffset(356, 558),
    BackgroundColor3 = palette.background,
    BorderSizePixel = 0,
})
create("UICorner", panel, { CornerRadius = UDim.new(0, 12) })
create("UIStroke", panel, { Color = Color3.fromRGB(57, 72, 91) })
local header = create("TextLabel", panel, {
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(16, 10),
    Size = UDim2.new(1, -100, 0, 28),
    Text = "SONIC · PVE",
    Font = Enum.Font.GothamBold,
    TextSize = 18,
    TextColor3 = palette.text,
    TextXAlignment = Enum.TextXAlignment.Left,
})
local minimize = create("TextButton", panel, {
    Name = "Minimize",
    BackgroundTransparency = 1,
    Position = UDim2.new(1, -85, 0, 6),
    Size = UDim2.fromOffset(40, 38),
    Text = "−",
    TextSize = 25,
    TextColor3 = palette.text,
})
local close = create("TextButton", panel, {
    Name = "Close",
    BackgroundTransparency = 1,
    Position = UDim2.new(1, -44, 0, 6),
    Size = UDim2.fromOffset(38, 38),
    Text = "×",
    TextSize = 25,
    TextColor3 = palette.muted,
})
local body = create("ScrollingFrame", panel, {
    Name = "Controls",
    Position = UDim2.fromOffset(12, 48),
    Size = UDim2.new(1, -24, 1, -172),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ScrollBarThickness = 3,
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
    CanvasSize = UDim2.new(),
    ScrollingDirection = Enum.ScrollingDirection.Y,
})
create("UIListLayout", body, {
    SortOrder = Enum.SortOrder.LayoutOrder,
    Padding = UDim.new(0, 6),
})
create("UIPadding", body, {
    PaddingRight = UDim.new(0, 7),
    PaddingBottom = UDim.new(0, 8),
})
local status = create("TextLabel", panel, {
    Name = "Status",
    Position = UDim2.new(0, 16, 1, -115),
    Size = UDim2.new(1, -32, 0, 103),
    BackgroundTransparency = 1,
    Text = statusText,
    TextWrapped = true,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top,
    Font = Enum.Font.Gotham,
    TextSize = 12,
    TextColor3 = palette.muted,
})
local reopen = create("TextButton", gui, {
    Name = "Reopen",
    Position = UDim2.new(0, 14, 0.5, -20),
    Size = UDim2.fromOffset(84, 40),
    BackgroundColor3 = palette.surface,
    Text = "Farm",
    Font = Enum.Font.GothamBold,
    TextSize = 16,
    TextColor3 = palette.accent,
    Visible = false,
})
create("UICorner", reopen, { CornerRadius = UDim.new(0, 10) })
local rowOrder = 0
local refreshButtons = {}
local function refreshControls()
    for _, update in ipairs(refreshButtons) do update() end
end
local function rowButton(parent, name, text)
    return create("TextButton", parent, {
        Name = name,
        Size = UDim2.new(1, 0, 0, 38),
        BackgroundColor3 = palette.surface,
        BorderSizePixel = 0,
        Text = text,
        Font = Enum.Font.GothamMedium,
        TextSize = 13,
        TextColor3 = palette.text,
        TextXAlignment = Enum.TextXAlignment.Left,
        AutoButtonColor = true,
    })
end
local function decorateButton(button)
    create("UICorner", button, { CornerRadius = UDim.new(0, 7) })
    create("UIPadding", button, { PaddingLeft = UDim.new(0, 12) })
end
local function toggle(key, label)
    rowOrder += 1
    local button = rowButton(body, key, "")
    button.LayoutOrder = rowOrder
    decorateButton(button)
    local function refresh()
        button.Text = label .. "    " .. (settings[key] and "BẬT" or "TẮT")
        button.TextColor3 = settings[key] and palette.accent or palette.muted
    end
    table.insert(refreshButtons, refresh)
    connect(button.Activated, function()
        settings[key] = not settings[key]
        if key == "gather" and settings.gather then settings.behind = false end
        if key == "behind" and settings.behind then settings.gather = false end
        if key == "fly" and powers.setFlight then powers.setFlight(settings.fly) end
        if key == "enabled" or key == "gather" or key == "behind" then
            rallyPoint = root and root.Position or nil
            gatherTarget = nil
            nextGatherAt = nil
            table.clear(lured)
            resetTeleport()
        end
        refreshControls()
    end)
    refresh()
end
local function dropdown(key, label, values)
    rowOrder += 1
    local container = create("Frame", body, {
        Name = key,
        LayoutOrder = rowOrder,
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
    })
    create("UIListLayout", container, { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder })
    local button = rowButton(container, "Select", "")
    button.LayoutOrder = 0
    decorateButton(button)
    local options = create("Frame", container, {
        Name = "Options",
        LayoutOrder = 1,
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        Visible = false,
    })
    create("UIListLayout", options, { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder })
    local function refresh()
        button.Text = label .. "    " .. tostring(settings[key]) .. "   v"
    end
    for index, value in ipairs(values) do
        local option = rowButton(options, "Option" .. index, "    " .. tostring(value))
        option.LayoutOrder = index
        decorateButton(option)
        connect(option.Activated, function()
            settings[key] = value
            if key == "targetMode" then currentTarget = nil end
            options.Visible = false
            refresh()
        end)
    end
    connect(button.Activated, function() options.Visible = not options.Visible end)
    refresh()
end

toggle("enabled", "Farm mob / boss")
rowOrder += 1
create("TextLabel", body, {
    Name = "RecoveryRule",
    LayoutOrder = rowOrder,
    Size = UDim2.new(1, 0, 0, 34),
    BackgroundTransparency = 1,
    Text = "HP < 30% · lên cao | HP >= 60% · farm tiếp",
    TextWrapped = true,
    Font = Enum.Font.Gotham,
    TextSize = 12,
    TextColor3 = palette.muted,
})
dropdown("level", "Mức hoạt động · Lv", { 1, 2, 3, 4, 5 })
dropdown("targetMode", "Chọn mục tiêu", { "Đám đông", "Boss trước", "Máu thấp" })
toggle("behind", "Teleport sau lưng mob / boss")
toggle("gather", "Dẫn quái về điểm tập kết")
toggle("attack", "M1 / đánh thường")
toggle("skills", "Dùng skill theo cooldown")
toggle("dodge", "Né khi NPC ra chiêu")
toggle("retreat", "Bay lên khi hết skill")
toggle("aura", "Aura · tự đánh quái ở gần [" .. powerHotkey("R") .. "]")
toggle("ranged", "M1 tầm xa · cần server kỹ năng")
toggle("fly", "Bay tự do [" .. powerHotkey("F") .. "] · tạm ngưng farm")
dropdown("flySpeed", "Tốc độ bay · studs/s", { 60, 120, 180 })
local function actionButton(name, label, callback)
    rowOrder += 1
    local button = rowButton(body, name, label)
    button.LayoutOrder = rowOrder
    decorateButton(button)
    connect(button.Activated, callback)
end
actionButton("PullNPCs", "Hút quái [" .. powerHotkey("G") .. "] · cần server kỹ năng", function()
    if powers.pull then powers.pull() end
end)
actionButton("Blink", "Dịch chuyển theo hướng nhìn [" .. powerHotkey("T") .. "]", function()
    if powers.blink then powers.blink() end
end)
actionButton("RangedStrike", "Đánh M1 tầm xa · cần server kỹ năng", function()
    if powers.strike then powers.strike() end
end)
actionButton("ReloadAdapter", "Thử nạp lại adapter của game", function()
    if powers.reloadAdapters then powers.reloadAdapters() end
end)
rowOrder += 1
local rally = rowButton(body, "Rally", "Đặt điểm tập kết tại vị trí hiện tại")
rally.LayoutOrder = rowOrder
decorateButton(rally)
connect(rally.Activated, function()
    rallyPoint = root and root.Position or nil
    gatherTarget = nil
    nextGatherAt = nil
    resetTeleport()
    table.clear(lured)
    notice("rally", "Đã cập nhật điểm tập kết")
end)

local function resize()
    local camera = Workspace.CurrentCamera
    if not camera then return end
    local viewport = camera.ViewportSize
    panel.Size = UDim2.fromOffset(math.min(356, math.max(220, viewport.X - 28)),
        math.min(558, math.max(230, viewport.Y - 70)))
end
local cameraConnection
local function bindCamera()
    if cameraConnection then cameraConnection:Disconnect() end
    local camera = Workspace.CurrentCamera
    if camera then
        cameraConnection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(resize)
    end
    resize()
end
connect(Workspace:GetPropertyChangedSignal("CurrentCamera"), bindCamera)
bindCamera()
local function showPanel(show)
    panel.Visible = show
    reopen.Visible = not show
end
connect(minimize.Activated, function() showPanel(false) end)
connect(reopen.Activated, function() showPanel(true) end)
connect(UserInputService.InputBegan, function(input, processed)
    if not processed and not UserInputService:GetFocusedTextBox() and input.KeyCode == Enum.KeyCode.RightControl then
        showPanel(not panel.Visible)
    end
end)
do
    local dragging, dragOrigin, panelOrigin, startPosition
    header.Active = true
    connect(header.InputBegan, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging, dragOrigin, panelOrigin = input, input.Position, panel.AbsolutePosition
            startPosition = panel.Position
        end
    end)
    connect(UserInputService.InputEnded, function(input)
        if input == dragging or input.UserInputType == Enum.UserInputType.MouseButton1 then dragging = nil end
    end)
    connect(UserInputService.InputChanged, function(input)
        if not dragging or not Workspace.CurrentCamera then return end
        if input ~= dragging and input.UserInputType ~= Enum.UserInputType.MouseMovement then return end
        local delta = input.Position - dragOrigin
        local size, viewport = panel.AbsoluteSize, Workspace.CurrentCamera.ViewportSize
        local x = math.clamp(panelOrigin.X + delta.X, 4, math.max(4, viewport.X - size.X - 4))
        local y = math.clamp(panelOrigin.Y + delta.Y, 4, math.max(4, viewport.Y - size.Y - 4))
        panel.Position = UDim2.new(startPosition.X.Scale, startPosition.X.Offset + x - panelOrigin.X,
            startPosition.Y.Scale, startPosition.Y.Offset + y - panelOrigin.Y)
    end)
end

-- Each dependency has an independent timeout so a missing server cannot hang UI.
local function findPath(path)
    local current = ReplicatedStorage
    for segment in path:gmatch("[^.]+") do
        current = current and current:FindFirstChild(segment)
    end
    return current
end
local dependencies = {
    Inputs = "Shared.Network.Inputs",
    Ability = "Client.Features.Ability.AbilityController",
    Hotbar = "Client.Features.Hotbar.HotbarController",
    Cooldown = "Client.Features.Cooldown.CooldownController",
    State = "Client.Features.State.StateController",
    Run = "PlaceClient.Features.RunController",
}
local dependencyWorkers = {}
local function loadDependency(name, path)
    if dependencyWorkers[name] then pcall(task.cancel, dependencyWorkers[name]) end
    loadErrors[name] = nil
    local deadline = os.clock() + 15
    local worker = task.defer(function()
        local instance = findPath(path)
        while alive and not instance and os.clock() < deadline do
            task.wait(0.25)
            instance = findPath(path)
        end
        if not alive then return end
        if not instance or not instance:IsA("ModuleScript") then
            loadErrors[name] = "Thiếu module " .. path
            return
        end
        local ok, value = pcall(require, instance)
        if alive then
            if ok and type(value) == "table" then
                modules[name] = value
            else
                loadErrors[name] = tostring(value):sub(1, 160)
            end
        end
    end)
    dependencyWorkers[name] = worker
    table.insert(workers, worker)
    table.insert(workers, task.delay(15, function()
        if alive and dependencyWorkers[name] == worker and not modules[name] and not loadErrors[name] then
            pcall(task.cancel, worker)
            loadErrors[name] = "Hết thời gian nạp " .. name
        end
    end))
end
powers.reloadAdapters = function()
    for name, path in pairs(dependencies) do
        if not modules[name] then loadDependency(name, path) end
    end
end
powers.reloadAdapters()

local function releaseSkill()
    if activeSkill and modules.Ability then
        guarded("skill", function() modules.Ability:ReleaseAbility(activeSkill.name) end)
    end
    activeSkill = nil
end
local function setAttack(enabled)
    if heldAttack == enabled then return end
    if not modules.Inputs or not modules.Inputs.Attack or type(modules.Inputs.Attack.send) ~= "function" then
        if enabled then notice("attack", "M1 chờ adapter Inputs của game")
        else heldAttack = false end
        return
    end
    local ok = guarded("attack", function()
        modules.Inputs.Attack.send({ enable = enabled,
            air = enabled and humanoid and humanoid.FloorMaterial == Enum.Material.Air or nil })
    end)
    -- Track the actual send independently of cosmetic/local state changes.
    -- Otherwise AddClientState errors can leave a successful M1 press latched.
    if ok then heldAttack = enabled; notices.attack = nil end
    if modules.State then guarded("state", function()
        if enabled then
            modules.State:AddClientState("jds")
        else
            modules.State:RemoveClientState("jds")
        end
    end) end
end
local function stopMotion()
    if positionAlign then positionAlign:Destroy() end
    if orientationAlign then orientationAlign:Destroy() end
    if attachment then attachment:Destroy() end
    positionAlign, orientationAlign, attachment = nil, nil, nil
    if humanoid and humanoid.Parent and savedAutoRotate ~= nil then
        humanoid.AutoRotate = savedAutoRotate
    end
    savedAutoRotate = nil
    retreating = false
end
local function setCharacter(value)
    if powers.stopFlight then powers.stopFlight() end
    if powers.resetBridge then powers.resetBridge() end
    settings.fly = false
    refreshControls()
    setAttack(false)
    releaseSkill()
    stopMotion()
    disconnectHealth()
    resetRecovery()
    table.clear(skillRetryAt)
    lastSkillAttemptAt = -math.huge
    character = value
    humanoid, root = nil, nil
    rallyPoint, currentTarget, gatherTarget = nil, nil, nil
    nextGatherAt = nil
    resetTeleport()
    table.clear(lured)
end
connect(player.CharacterAdded, setCharacter)
connect(player.CharacterRemoving, function() setCharacter(nil) end)
setCharacter(player.Character)

local function characterReady()
    if character ~= player.Character then setCharacter(player.Character) end
    if not character then return false end
    local nextHumanoid = character:FindFirstChildOfClass("Humanoid")
    local nextRoot = character:FindFirstChild("HumanoidRootPart")
    if root ~= nextRoot or humanoid ~= nextHumanoid then
        stopMotion()
        disconnectHealth()
        resetRecovery()
    end
    humanoid, root = nextHumanoid, nextRoot
    if not humanoid or not root or not root:IsA("BasePart") or humanoid.Health <= 0 then
        return false
    end
    if not healthConnection then
        local watched = humanoid
        local function healthChanged()
            if not alive or not settings.enabled or settings.fly or humanoid ~= watched then return end
            guarded("recovery", function()
                if watched.Health <= 0 then
                    setAttack(false)
                    releaseSkill()
                    stopMotion()
                    resetRecovery()
                elseif recoveryStep then
                    recoveryStep(os.clock())
                end
            end)
        end
        healthConnection = watched.HealthChanged:Connect(healthChanged)
        maxHealthConnection = watched:GetPropertyChangedSignal("MaxHealth"):Connect(healthChanged)
    end
    rallyPoint = rallyPoint or root.Position
    return true
end
local function npcHealth(model)
    local health = model:GetAttribute("NPCHealth")
    local npcHumanoid = model:FindFirstChildOfClass("Humanoid")
    if type(health) ~= "number" then health = npcHumanoid and npcHumanoid.Health or 0 end
    return health
end
local function npcAlive(model)
    if not model:IsDescendantOf(Workspace) or Players:GetPlayerFromCharacter(model) then return false end
    if model:GetAttribute("NPCBurrowed") then return false end
    if model:GetAttribute("Friendly") == true or model:GetAttribute("IsFriendly") == true
        or model:GetAttribute("AbilityKitIgnore") == true then return false end
    local faction = model:GetAttribute("Faction")
    if faction ~= nil and character and character:GetAttribute("Faction") == faction then return false end
    return npcHealth(model) > 0
end
local function npcRoot(model)
    local part = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
    return part and part:IsA("BasePart") and part or nil
end
local function trackNPC(instance)
    if instance:IsA("Model") and not Players:GetPlayerFromCharacter(instance) then
        candidates[instance] = true
    end
end
local npcTags = { "RegisteredNPC", "AbilityNPC" }
local npcFolders = { Living = true, Enemies = true, NPCs = true }
local watchedFolders = setmetatable({}, { __mode = "k" })
local function hasNPCSource(model)
    for _, tag in ipairs(npcTags) do
        if CollectionService:HasTag(model, tag) then return true end
    end
    local ancestor = model.Parent
    while ancestor and ancestor ~= Workspace do
        if ancestor.Parent == Workspace and npcFolders[ancestor.Name] then return true end
        ancestor = ancestor.Parent
    end
    return false
end
for _, tag in ipairs(npcTags) do
    for _, instance in ipairs(CollectionService:GetTagged(tag)) do trackNPC(instance) end
    connect(CollectionService:GetInstanceAddedSignal(tag), trackNPC)
    connect(CollectionService:GetInstanceRemovedSignal(tag), function(instance)
        if not hasNPCSource(instance) then candidates[instance] = nil end
    end)
end
local function watchNPCFolder(folder)
    if not npcFolders[folder.Name] or watchedFolders[folder] then return end
    watchedFolders[folder] = true
    for _, instance in ipairs(folder:GetDescendants()) do trackNPC(instance) end
    connect(folder.DescendantAdded, trackNPC)
    connect(folder.DescendantRemoving, function(instance)
        if not instance:IsA("Model") or not candidates[instance] then return end
        -- Removal callbacks run before ancestry changes; recheck on the next turn.
        task.defer(function()
            if alive and not hasNPCSource(instance) then candidates[instance] = nil end
        end)
    end)
end
for _, folder in ipairs(Workspace:GetChildren()) do watchNPCFolder(folder) end
connect(Workspace.ChildAdded, watchNPCFolder)

local function selectTarget(preset, now)
    local best, bestDistance, count = nil, math.huge, 0
    local gatherBest, gatherDistance = nil, 0
    local runState = modules.Run and modules.Run.Store and modules.Run.Store:GetState()
    local snapshot = runState and runState.snapshot
    local eligible = {}
    local locked = false
    local origin = settings.behind and root.Position or rallyPoint
    local directPull = settings.gather and powers.available and powers.available()
    if directPull then gatherTarget, nextGatherAt = nil, nil end
    local bossAvailable = false
    for model in pairs(candidates) do
        if not model:IsDescendantOf(Workspace) then
            candidates[model] = nil
            continue
        end
        if not npcAlive(model) then continue end
        local part = npcRoot(model)
        if not part then continue end
        local distance = (part.Position - origin).Magnitude
        if distance > preset.radius then continue end
        local npcRunId = model:GetAttribute("NPCRunId")
        if snapshot and npcRunId and snapshot.runId ~= npcRunId then continue end
        count += 1
        if model:GetAttribute("NPCBossTitle") or model:GetAttribute("NPCBossPhase") then bossAvailable = true end
        local score = (part.Position - root.Position).Magnitude
        if model == currentTarget then locked = true end
        table.insert(eligible, { model = model, part = part, distance = score })
        if score < bestDistance then best, bestDistance = model, score end
        if distance > 22 and distance > gatherDistance and (lured[model] or 0) <= now then
            gatherBest, gatherDistance = model, distance
        end
    end
    if settings.targetMode == "Boss trước" and bossAvailable and currentTarget
        and not currentTarget:GetAttribute("NPCBossTitle") and not currentTarget:GetAttribute("NPCBossPhase") then locked = false end
    if locked then
        best = currentTarget
    elseif #eligible > 0 then
        table.sort(eligible, function(a, b) return a.distance < b.distance end)
        local bestScore = -math.huge
        -- A bounded set of nearby centers avoids an unbounded all-pairs scan.
        for index = 1, math.min(32, #eligible) do
            local entry = eligible[index]
            local score = -entry.distance * 0.1
            if settings.targetMode == "Máu thấp" then
                score -= npcHealth(entry.model)
            elseif settings.targetMode == "Boss trước" then
                if entry.model:GetAttribute("NPCBossTitle") or entry.model:GetAttribute("NPCBossPhase") then
                    score += 10000
                end
            else
                for _, neighbor in ipairs(eligible) do
                    if (neighbor.part.Position - entry.part.Position).Magnitude <= 22 then score += 100 end
                end
            end
            if score > bestScore then best, bestScore = entry.model, score end
        end
    end
    if settings.gather and not directPull and (not nextGatherAt or now >= nextGatherAt) and not gatherTarget and gatherBest then
        gatherTarget = gatherBest
        gatherUntil = now + 7
    end
    if gatherTarget then
        local part = npcRoot(gatherTarget)
        if now >= gatherUntil or not npcAlive(gatherTarget) or not part then
            lured[gatherTarget] = now + 15
            gatherTarget = nil
            nextGatherAt = now + 7
        elseif (root.Position - part.Position).Magnitude < 11 then
            lured[gatherTarget] = now + 15
            gatherTarget = nil
            nextGatherAt = now + 7
        end
    end
    return best, count
end

local function moveTo(position, face, preset)
    if not positionAlign then
        savedAutoRotate = humanoid.AutoRotate
        humanoid.AutoRotate = false
        attachment = create("Attachment", root, { Name = "SonicPVEAttachment" })
        positionAlign = create("AlignPosition", root, {
            Name = "SonicPVEPosition",
            Mode = Enum.PositionAlignmentMode.OneAttachment,
            Attachment0 = attachment,
            ApplyAtCenterOfMass = true,
            MaxForce = math.max(20000, root.AssemblyMass * Workspace.Gravity * 16),
            MaxVelocity = preset.speed,
            Responsiveness = 25,
            Position = position,
        })
        orientationAlign = create("AlignOrientation", root, {
            Name = "SonicPVEOrientation",
            Mode = Enum.OrientationAlignmentMode.OneAttachment,
            Attachment0 = attachment,
            MaxTorque = 50000,
            Responsiveness = 24,
        })
    end
    humanoid:Move(Vector3.zero)
    positionAlign.Position = position
    positionAlign.MaxVelocity = preset.speed
    local look = Vector3.new(face.X, position.Y, face.Z) - position
    if look.Magnitude > 0.05 then
        orientationAlign.CFrame = CFrame.lookAt(Vector3.zero, look)
    end
end

local groundParams = RaycastParams.new()
groundParams.FilterType = Enum.RaycastFilterType.Exclude
groundParams.RespectCanCollide = true
local spaceParams = OverlapParams.new()
spaceParams.FilterType = Enum.RaycastFilterType.Exclude
spaceParams.RespectCanCollide = true
spaceParams.MaxParts = 1

local function flatForward(part)
    local forward = Vector3.new(part.CFrame.LookVector.X, 0, part.CFrame.LookVector.Z)
    return forward.Magnitude > 0.01 and forward.Unit or Vector3.new(0, 0, -1)
end
local function rearDistance(model, part)
    local hurtbox = model:FindFirstChild("NPCHurtbox", true)
    local depth = hurtbox and hurtbox:IsA("BasePart") and hurtbox.Size.Z or part.Size.Z
    return math.clamp(depth * 0.5 + root.Size.Z * 0.5 + 2,
        TELEPORT.minimumDistance, TELEPORT.maximumDistance)
end
local function prepareQueries(model)
    local excluded = { character }
    if model then table.insert(excluded, model) end
    local living = Workspace:FindFirstChild("Living")
    if living then table.insert(excluded, living) end
    for other in pairs(candidates) do
        if other ~= model and other.Parent then table.insert(excluded, other) end
    end
    groundParams.FilterDescendantsInstances = excluded
    spaceParams.FilterDescendantsInstances = excluded
    groundParams.CollisionGroup = root.CollisionGroup
    spaceParams.CollisionGroup = root.CollisionGroup
end
local function characterClearance()
    local standingHeight = humanoid.HipHeight + root.Size.Y * 0.5
    if humanoid.RigType == Enum.HumanoidRigType.R6 then standingHeight += 2 end
    local clearance = Vector3.new(math.max(2.8, root.Size.X + 0.8),
        math.max(3.5, standingHeight * 2 - 0.4), math.max(2, root.Size.Z + 0.8))
    return standingHeight, clearance
end
local function groundedFrame(point, forward, rayHeight, rayDepth, maximumGroundY)
    local ground = Workspace:Raycast(point + Vector3.new(0, rayHeight, 0), Vector3.new(0, -rayDepth, 0), groundParams)
    if not ground or ground.Normal.Y < 0.55 or ground.Position.Y > maximumGroundY then return nil end
    local standingHeight, clearance = characterClearance()
    local position = Vector3.new(point.X, ground.Position.Y + standingHeight + 0.1, point.Z)
    local frame = CFrame.lookAt(position, position + forward)
    return #Workspace:GetPartBoundsInBox(frame, clearance, spaceParams) == 0 and frame or nil
end
local function behindDestination(model, part)
    local forward = flatForward(part)
    local distance = rearDistance(model, part)
    prepareQueries(model)
    local standingHeight = characterClearance()
    for _, angle in ipairs(TELEPORT.angles) do
        local rear = CFrame.Angles(0, angle, 0):VectorToWorldSpace(-forward)
        local point = part.Position + rear * distance
        local rayHeight = math.max(8, part.Size.Y * 0.5 + 2)
        local rayDepth = math.max(32, part.Size.Y + standingHeight + 16)
        local frame = groundedFrame(point, -rear, rayHeight, rayDepth, part.Position.Y + 1)
        if frame then return frame end
    end
    return nil
end
local function moveRoot(frame)
    humanoid:Move(Vector3.zero)
    local rootOffset = character:GetPivot():ToObjectSpace(root.CFrame)
    character:PivotTo(frame * rootOffset:Inverse())
    root.AssemblyLinearVelocity = Vector3.zero
    root.AssemblyAngularVelocity = Vector3.zero
end
local function teleportBehind(model, part, now)
    if now - lastTeleportAt < TELEPORT.interval then return false end
    local forward = flatForward(part)
    local changed = teleportTarget ~= model
    local moved = not lastTargetPosition or (part.Position - lastTargetPosition).Magnitude > TELEPORT.followDistance
    local displaced = not lastTeleportPosition or (root.Position - lastTeleportPosition).Magnitude > TELEPORT.followDistance
    local turned = not lastTargetForward or forward:Dot(lastTargetForward) < TELEPORT.targetTurnCosine
    local toward = Vector3.new(part.Position.X - root.Position.X, 0, part.Position.Z - root.Position.Z)
    local facing = toward.Magnitude > 0.01 and flatForward(root):Dot(toward.Unit) > 0.85
    if not (changed or moved or displaced or turned or not facing) then return true end
    lastTeleportAt = now
    local frame = behindDestination(model, part)
    if not frame then
        notice("teleport", "Chưa có vị trí sau lưng đủ sàn và khoảng trống")
        return false
    end
    stopMotion()
    moveRoot(frame)
    teleportTarget = model
    lastTeleportPosition = frame.Position
    lastTargetPosition = part.Position
    lastTargetForward = forward
    lastTeleportSucceededAt = now
    notices.teleport = nil
    return true
end

local function recoveryDestination(preset)
    prepareQueries()
    local _, clearance = characterClearance()
    local height = math.max(RECOVERY.minimumHeight, preset.height)
    local offsets = { Vector3.zero, Vector3.new(24, 0, 0), Vector3.new(-24, 0, 0),
        Vector3.new(0, 0, 24), Vector3.new(0, 0, -24) }
    for level = 0, 2 do
        for _, offset in ipairs(offsets) do
            local point = recoveryOrigin + offset + Vector3.new(0, height + level * 25, 0)
            local frame = CFrame.lookAt(point, point + recoveryForward)
            if #Workspace:GetPartBoundsInBox(frame, clearance, spaceParams) == 0 then return frame end
        end
    end
    return nil
end

recoveryStep = function(now)
    if not root or not root.Parent or not humanoid or humanoid.Health <= 0 or humanoid.MaxHealth <= 0 then return false end
    local fraction = humanoid.Health / humanoid.MaxHealth
    if not recovering and fraction >= RECOVERY.enterFraction then return false end
    local preset = PRESETS[settings.level]
    if not recovering then
        recovering = true
        recoveryOrigin = root.Position
        recoveryForward = flatForward(root)
        gatherTarget, nextGatherAt = nil, nil
        resetTeleport()
        setAttack(false)
        releaseSkill()
        stopMotion()
    end
    setAttack(false)
    if fraction >= RECOVERY.resumeFraction then
        prepareQueries()
        local landing
        if settings.behind and currentTarget and npcAlive(currentTarget) then
            local part = npcRoot(currentTarget)
            if part then landing = behindDestination(currentTarget, part) end
        end
        landing = landing or groundedFrame(recoveryOrigin, recoveryForward, 8, 512, recoveryOrigin.Y + 1)
        if landing then
            stopMotion()
            moveRoot(landing)
            resetRecovery()
            resetTeleport()
            lastTeleportAt, lastTeleportSucceededAt = now, now
            notices.recovery = nil
            statusText = "HP đã hồi · tiếp tục farm"
            return false
        end
        statusText = "HP đã hồi · chờ điểm đáp an toàn"
    else
        statusText = string.format("Nghỉ hồi HP %.0f%% / 60%% · chờ hồi máu từ game", fraction * 100)
    end
    local displaced = recoveryAnchor and (root.Position - recoveryAnchor).Magnitude > RECOVERY.displacement
    if (not recoveryAnchor or displaced) and now - lastRecoveryAttemptAt >= RECOVERY.retryInterval then
        lastRecoveryAttemptAt = now
        local frame = recoveryDestination(preset)
        if frame then
            stopMotion()
            moveRoot(frame)
            recoveryAnchor = frame.Position
            notices.recovery = nil
        else
            notice("recovery", "Chưa có điểm trên cao đủ khoảng trống · đang thử lại")
        end
    end
    if recoveryAnchor then
        moveTo(recoveryAnchor, recoveryAnchor + recoveryForward, preset)
    end
    return true
end

local function skillAvailability()
    if not modules.Hotbar or not modules.Ability or not modules.Cooldown then return {}, 0 end
    local ready, total = {}, 0
    for index, slot in ipairs(modules.Hotbar.CurrentHotbar or {}) do
        if index > 10 then break end
        if slot.Type ~= "Skill" or slot.Locked then continue end
        local data = modules.Ability:GetAbilityData(slot.Name)
        if not data then continue end
        total += 1
        local hotbar = slot.Settings or data.HotbarSettings or {}
        local cooldown = data.CooldownName or slot.Name
        local charges = 1
        if character:GetAttribute("Energy") and hotbar.CECDName and not player:GetAttribute("TojiCESwapLocked") then
            cooldown = hotbar.CECDName
            charges = hotbar.CECharges or 1
        end
        local blocked
        if charges > 1 then
            blocked = modules.Cooldown:CheckCharges(cooldown, charges)
        else
            blocked = modules.Cooldown:Check(cooldown)
        end
        if not blocked then table.insert(ready, { index = index, name = slot.Name, data = data }) end
    end
    return ready, total
end
local function isCasting()
    return activeSkill ~= nil or (modules.State and (modules.State:GetState("cst") or modules.State:GetState("hld")))
end
local PASSIVE_ACTIONS = { Idle = true, Run = true, Walk = true, Block = true,
    Stun = true, Spawn = true, Death = true, Dead = true }
local function npcThreat(model)
    local action = model:GetAttribute("NPCActionAnimation")
    return type(action) == "string" and action ~= "" and not PASSIVE_ACTIONS[action]
end
local function chooseCombatSkill(ready, danger, now)
    local best, bestScore = nil, -math.huge
    for _, entry in ipairs(ready) do
        local data = entry.data
        if (skillRetryAt[entry.name] or 0) > now then continue end
        if data.CounterDuration and not danger then continue end
        local pve = data.PvE or {}
        local radius = tonumber(pve.Radius) or 0
        local hits = 1
        if radius > 0 then
            hits = 0
            for model in pairs(candidates) do
                local part = npcRoot(model)
                if part and npcAlive(model) and (part.Position - root.Position).Magnitude <= radius then hits += 1 end
            end
            hits = math.max(1, hits)
        end
        local damage = tonumber(pve.Damage or data.Damage or data.RedRectangleDamage or data.FinisherDamage) or 1
        local windup = tonumber(data.ChargeTime or data.HoldTime) or 0.2
        local score = damage * hits / math.max(0.4, windup + 0.3)
        if score > bestScore then best, bestScore = entry, score end
    end
    return best
end

-- Optional server capabilities and native, player-owned movement. This block
-- never writes NPC HP or assumes that a client hitbox can grant extra damage.
do
    local bridge = { kit = nil, remote = nil, connection = nil, nextProbe = 0,
        aura = false, flying = false, nextAuraSync = 0, cooldowns = {} }
    local flight
    local focused = true
    local lastMove = -math.huge
    local lastFlyRequest = -math.huge
    local blinkReadyAt = 0
    local hold = { up = false, down = false }
    local touch = {}
    local mouse = player:GetMouse()

    local function finite(value)
        return type(value) == "number" and value == value and math.abs(value) < math.huge
    end
    local function aimDirection(value)
        if typeof(value) ~= "Vector3" or not finite(value.X) or not finite(value.Y)
            or not finite(value.Z) or not finite(value.Magnitude) or value.Magnitude < 0.001 then return nil end
        return value.Unit
    end
    local function send(action, payload)
        if not bridge.remote or not bridge.remote.Parent then return false end
        return guarded("powers", function() bridge.remote:FireServer(action, payload) end)
    end
    function powers.available()
        return bridge.remote ~= nil and bridge.remote.Parent ~= nil and bridge.kit
            and bridge.kit:GetAttribute("Ready") == true
    end
    function powers.range()
        local range = powers.available() and tonumber(bridge.kit:GetAttribute("M1Range")) or nil
        return finite(range) and math.clamp(range, 1, 200) or 9
    end
    local function cast(action, value, fallbackCooldown)
        if player:GetAttribute("AbilityKitDisabled") == true then
            notice("powers", "Kỹ năng này đang bị tắt bởi game")
            return false
        end
        if not powers.available() then
            notice("powers", "Hút quái và M1 xa đang chờ server kỹ năng")
            return false
        end
        local now = Workspace:GetServerTimeNow()
        if now < (bridge.cooldowns[action] or 0) then return false end
        local ok = send(action, value)
        if ok then
            bridge.cooldowns[action] = now + (tonumber(bridge.kit:GetAttribute(action .. "Cooldown")) or fallbackCooldown)
            notices.powers = nil
        end
        return ok
    end
    function powers.resetBridge()
        if bridge.aura then send("Aura", false) end
        if bridge.flying then send("Fly", false) end
        bridge.aura, bridge.flying = false, false
        bridge.nextAuraSync = 0
        table.clear(bridge.cooldowns)
    end
    local function probe(now)
        if now < bridge.nextProbe then return end
        bridge.nextProbe = now + 0.5
        local kit = ReplicatedStorage:FindFirstChild("PlayerAbilityKit")
        local remote = kit and kit:FindFirstChild("Action")
        if not remote or not remote:IsA("RemoteEvent") then remote = nil end
        if remote == bridge.remote then return end
        powers.resetBridge()
        if bridge.connection then bridge.connection:Disconnect() end
        bridge.kit, bridge.remote = kit, remote
        bridge.connection = nil
        if remote then
            bridge.connection = remote.OnClientEvent:Connect(function(packet)
                if not alive or type(packet) ~= "table" then return end
                if packet.kind == "State" then
                    bridge.aura, bridge.flying = packet.aura == true, packet.flying == true
                elseif packet.kind == "Cast" and type(packet.action) == "string" and finite(packet.readyAt) then
                    bridge.cooldowns[packet.action] = packet.readyAt
                    if packet.action == "Pull" then notice("powers", "Đã hút " .. tostring(packet.count or 0) .. " quái") end
                elseif packet.kind == "Error" and type(packet.message) == "string" then
                    notice("powers", packet.message:sub(1, 160))
                end
            end)
            send("Sync")
        end
    end
    function powers.stopFlight()
        if flight then
            for _, object in ipairs(flight.objects) do object:Destroy() end
            if flight.humanoid.Parent then flight.humanoid.AutoRotate = flight.autoRotate end
            flight = nil
        end
        if powers.available() then send("Fly", false) end
        hold.up, hold.down = false, false
        table.clear(touch)
    end
    function powers.setFlight(enabled)
        settings.fly = enabled
        if enabled and player:GetAttribute("AbilityKitDisabled") == true then
            settings.fly = false
            notice("powers", "Bay đang bị tắt bởi game")
        end
        setAttack(false)
        releaseSkill()
        stopMotion()
        resetRecovery()
        resetTeleport()
        if not settings.fly then powers.stopFlight()
        elseif powers.available() then send("Fly", true); lastFlyRequest = os.clock() end
        refreshControls()
    end
    local function createFlight()
        local point = create("Attachment", root, { Name = "SonicPVEFlightAttachment" })
        local velocity = create("LinearVelocity", root, { Name = "SonicPVEFlightVelocity",
            Attachment0 = point, RelativeTo = Enum.ActuatorRelativeTo.World,
            VelocityConstraintMode = Enum.VelocityConstraintMode.Vector,
            ForceLimitsEnabled = false, VectorVelocity = Vector3.zero })
        local orientation = create("AlignOrientation", root, { Name = "SonicPVEFlightOrientation",
            Attachment0 = point, Mode = Enum.OrientationAlignmentMode.OneAttachment,
            MaxTorque = 10000000, Responsiveness = 25, CFrame = root.CFrame.Rotation })
        flight = { root = root, humanoid = humanoid, autoRotate = humanoid.AutoRotate,
            velocity = velocity, orientation = orientation, objects = { velocity, orientation, point } }
        humanoid.AutoRotate = false
    end
    local up = create("TextButton", gui, { Name = "FlyUp", AnchorPoint = Vector2.new(1, 1),
        Position = UDim2.new(1, -22, 1, -205), Size = UDim2.fromOffset(56, 48),
        BackgroundColor3 = palette.surface, TextColor3 = palette.accent, Text = "▲", TextSize = 24, Visible = false })
    local down = create("TextButton", gui, { Name = "FlyDown", AnchorPoint = Vector2.new(1, 1),
        Position = UDim2.new(1, -22, 1, -150), Size = UDim2.fromOffset(56, 48),
        BackgroundColor3 = palette.surface, TextColor3 = palette.accent, Text = "▼", TextSize = 24, Visible = false })
    for key, button in pairs({ up = up, down = down }) do
        create("UICorner", button, { CornerRadius = UDim.new(0, 10) })
        connect(button.InputBegan, function(input)
            if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
                hold[key], touch[key] = true, input
            end
        end)
    end
    connect(UserInputService.InputEnded, function(input)
        for key, pressed in pairs(touch) do
            if input == pressed or input.UserInputType == Enum.UserInputType.MouseButton1 then
                hold[key], touch[key] = false, nil
            end
        end
    end)
    connect(UserInputService.WindowFocusReleased, function()
        focused = false
        hold.up, hold.down = false, false
        table.clear(touch)
        if settings.fly then send("Move", Vector3.zero) end
    end)
    connect(UserInputService.WindowFocused, function() focused = true end)

    function powers.pull()
        if not characterReady() or recovering or settings.fly then return false end
        return cast("Pull", nil, 5)
    end
    function powers.strike(direction)
        if not characterReady() or recovering then return false end
        local camera = Workspace.CurrentCamera
        direction = aimDirection(direction) or (UserInputService.MouseEnabled and aimDirection(mouse.UnitRay.Direction))
            or (camera and camera.CFrame.LookVector)
        if not direction then return false end
        return cast("M1", direction, 0.4)
    end
    function powers.blink()
        if not characterReady() or recovering then return false end
        local camera = Workspace.CurrentCamera
        if not camera then return false end
        local direction = camera.CFrame.LookVector
        if not settings.fly then direction = Vector3.new(direction.X, 0, direction.Z) end
        direction = aimDirection(direction) or flatForward(root)
        setAttack(false)
        releaseSkill()
        stopMotion()
        local now = os.clock()
        if powers.available() then
            if cast("Blink", direction, POWERS.blinkCooldown) then powers.pauseUntil = now + POWERS.manualPause end
            return
        end
        if now < blinkReadyAt then return end
        prepareQueries()
        local _, clearance = characterClearance()
        local distance = POWERS.blinkDistance
        local hit = Workspace:Blockcast(root.CFrame, clearance, direction * distance, groundParams)
        if hit then distance = math.max(0, hit.Distance - 1) end
        local destination = root.CFrame + direction * distance
        if distance < 2 or #Workspace:GetPartBoundsInBox(destination, clearance, spaceParams) > 0 then
            notice("powers", "Phía trước không đủ khoảng trống để dịch chuyển")
            return false
        end
        moveRoot(destination)
        resetTeleport()
        blinkReadyAt = now + POWERS.blinkCooldown
        powers.pauseUntil = now + POWERS.manualPause
        notices.powers = nil
        return true
    end
    function powers.localAura()
        local nearest, nearestDistance
        for model in pairs(candidates) do
            local part = npcRoot(model)
            if part and npcAlive(model) then
                local distance = (part.Position - root.Position).Magnitude
                if distance <= POWERS.meleeAuraRadius and (not nearestDistance or distance < nearestDistance) then
                    nearest, nearestDistance = part, distance
                end
            end
        end
        if nearest then
            local face = Vector3.new(nearest.Position.X, root.Position.Y, nearest.Position.Z)
            if (face - root.Position).Magnitude > 0.01 then root.CFrame = CFrame.lookAt(root.Position, face) end
        end
        setAttack(settings.attack and nearest ~= nil and not isCasting())
        statusText = nearest and "Aura · dùng M1 gốc ở cự ly gần" or "Aura · chờ quái trong tầm M1 gốc"
    end
    function powers.step(now)
        probe(now)
        up.Visible = settings.fly and UserInputService.TouchEnabled
        down.Visible = up.Visible
        if powers.available() and now >= bridge.nextAuraSync then
            bridge.nextAuraSync = now + 0.5
            local desired = settings.aura and not recovering and root ~= nil and humanoid ~= nil
                and humanoid.Health > 0 and player:GetAttribute("AbilityKitDisabled") ~= true
            if desired ~= bridge.aura then send("Aura", desired) end
            if not settings.fly and bridge.flying then send("Fly", false) end
        end
        if settings.gather and settings.enabled and powers.available() and not recovering then powers.pull() end
    end
    function powers.flightStep(now)
        if not settings.fly or not characterReady() then
            if flight then powers.stopFlight() end
            return
        end
        if player:GetAttribute("AbilityKitDisabled") == true then powers.setFlight(false); return end
        local camera = Workspace.CurrentCamera
        if not camera then return end
        local move = Vector3.zero
        if focused and not UserInputService:GetFocusedTextBox() then
            local function key(code) return UserInputService:IsKeyDown(code) and 1 or 0 end
            local forward = key(Enum.KeyCode.W) - key(Enum.KeyCode.S)
            local side = key(Enum.KeyCode.D) - key(Enum.KeyCode.A)
            move = humanoid.MoveDirection
            if forward ~= 0 or side ~= 0 then move = camera.CFrame.LookVector * forward + camera.CFrame.RightVector * side end
            move += Vector3.yAxis * (key(Enum.KeyCode.Space) - key(Enum.KeyCode.LeftControl)
                + (hold.up and 1 or 0) - (hold.down and 1 or 0))
            if move.Magnitude > 1 then move = move.Unit end
        end
        local velocity, orientation, speed
        if powers.available() then
            if flight then powers.stopFlight(); lastFlyRequest = -math.huge end
            if not bridge.flying and now - lastFlyRequest >= 0.5 then
                send("Fly", true)
                lastFlyRequest = now
            end
            velocity = root:FindFirstChild("AbilityFlightVelocity")
            orientation = root:FindFirstChild("AbilityFlightOrientation")
            speed = tonumber(bridge.kit:GetAttribute("FlySpeed")) or POWERS.flySpeed
            if now - lastMove >= 1 / POWERS.inputRate then send("Move", move); lastMove = now end
        else
            if flight and flight.root ~= root then powers.stopFlight() end
            if not flight then createFlight() end
            velocity, orientation = flight.velocity, flight.orientation
            speed = math.clamp(tonumber(settings.flySpeed) or POWERS.flySpeed, 30, 240)
        end
        if velocity then velocity.VectorVelocity = move * speed end
        local forward = Vector3.new(camera.CFrame.LookVector.X, 0, camera.CFrame.LookVector.Z)
        if orientation and forward.Magnitude > 0.01 then orientation.CFrame = CFrame.lookAt(Vector3.zero, forward) end
    end
    function powers.mode()
        return powers.available() and "Kỹ năng: đã kết nối server" or "Kỹ năng: M1 gốc · hút/M1 xa chờ server"
    end
    function powers.cleanup()
        powers.stopFlight()
        powers.resetBridge()
        if bridge.connection then bridge.connection:Disconnect(); bridge.connection = nil end
        ContextActionService:UnbindAction("SonicPVERangedM1")
        ContextActionService:UnbindAction("SonicPVEPowers")
    end
    ContextActionService:BindActionAtPriority("SonicPVERangedM1", function(_, inputState)
        if not alive or not settings.ranged or UserInputService:GetFocusedTextBox() then return Enum.ContextActionResult.Pass end
        if inputState == Enum.UserInputState.Begin then powers.strike() end
        return Enum.ContextActionResult.Sink
    end, false, Enum.ContextActionPriority.High.Value + 100, Enum.UserInputType.MouseButton1)
    local shortcutHeld = {}
    ContextActionService:BindActionAtPriority("SonicPVEPowers", function(_, inputState, input)
        if inputState == Enum.UserInputState.End or inputState == Enum.UserInputState.Cancel then
            if shortcutHeld[input.KeyCode] then
                shortcutHeld[input.KeyCode] = nil
                return Enum.ContextActionResult.Sink
            end
            return Enum.ContextActionResult.Pass
        end
        if not alive or UserInputService:GetFocusedTextBox() or (POWERS.hotkeyModifier
            and not UserInputService:IsKeyDown(POWERS.hotkeyModifier)) then return Enum.ContextActionResult.Pass end
        if inputState == Enum.UserInputState.Begin then
            shortcutHeld[input.KeyCode] = true
            if input.KeyCode == Enum.KeyCode.F then powers.setFlight(not settings.fly)
            elseif input.KeyCode == Enum.KeyCode.R then settings.aura = not settings.aura; refreshControls()
            elseif input.KeyCode == Enum.KeyCode.G then powers.pull()
            elseif input.KeyCode == Enum.KeyCode.T then powers.blink() end
        end
        return Enum.ContextActionResult.Sink
    end, false, Enum.ContextActionPriority.High.Value + 100,
        Enum.KeyCode.F, Enum.KeyCode.R, Enum.KeyCode.G, Enum.KeyCode.T)
end

local function combatStep(now)
    if activeSkill and now >= activeSkill.releaseAt then releaseSkill() end
    if not characterReady() then
        setAttack(false)
        releaseSkill()
        stopMotion()
        resetRecovery()
        statusText = "Đang chờ nhân vật"
        return
    end
    if settings.fly or now < powers.pauseUntil then
        setAttack(false)
        releaseSkill()
        stopMotion()
        resetRecovery()
        statusText = settings.fly and ("Bay tự do · WASD / Space / Ctrl · " .. powerHotkey("F") .. " để hạ cánh")
            or "Di chuyển tay · tạm ngưng farm"
        return
    end
    if not settings.enabled then
        releaseSkill()
        stopMotion()
        resetRecovery()
        if settings.aura and not powers.available() then powers.localAura()
        else
            setAttack(false)
            statusText = settings.aura and "Aura đang bật · farm tự động đã dừng" or "Đã dừng farm"
        end
        return
    end
    if recoveryStep(now) then return end
    local preset = PRESETS[settings.level]
    local rangedMode = settings.ranged and powers.available()
    local usingBehind = settings.behind and not rangedMode
    local count
    local previousTarget = currentTarget
    currentTarget, count = selectTarget(preset, now)
    if previousTarget ~= currentTarget then setAttack(false) end
    if not currentTarget then
        setAttack(false)
        releaseSkill()
        stopMotion()
        statusText = "Đang chờ NPC RegisteredNPC trong phạm vi " .. preset.radius
        return
    end
    local targetRoot = npcRoot(currentTarget)
    if not targetRoot then return end
    local targetPosition = targetRoot.Position
    local ready, totalSkills = skillAvailability()
    local casting = isCasting()
    local cooldownRetreat = settings.retreat and settings.skills and totalSkills > 0 and #ready == 0 and not casting
    if retreating then
        cooldownRetreat = settings.retreat and settings.skills and totalSkills > 0 and #ready == 0
    end
    local danger
    if settings.dodge then
        for model in pairs(candidates) do
            local part = npcRoot(model)
            if part and npcAlive(model) and (part.Position - root.Position).Magnitude < 28 and npcThreat(model) then
                danger = model
                break
            end
        end
    end
    local desired = targetPosition - targetRoot.CFrame.LookVector * 5
    if not usingBehind then
        local offset = Vector3.new(root.Position.X - targetPosition.X, 0, root.Position.Z - targetPosition.Z)
        local distance = rangedMode and math.max(5, powers.range() * 0.65) or 5
        desired = targetPosition + (offset.Magnitude > 0.1 and offset.Unit or Vector3.zAxis) * distance
    end
    local phase = "Farm · " .. currentTarget.Name
    local canAttack = true
    -- Rear teleport handles directional attacks without repeatedly flying away.
    retreating = cooldownRetreat or (danger ~= nil and not usingBehind)
    if retreating then
        local anchor = usingBehind and targetPosition or rallyPoint
        desired = Vector3.new(anchor.X, math.max(anchor.Y, targetPosition.Y) + preset.height, anchor.Z)
        phase = danger and "Né chiêu · " .. danger.Name or "Trên cao · chờ cooldown"
        canAttack = false
        setAttack(false)
    elseif gatherTarget and settings.gather then
        local part = npcRoot(gatherTarget)
        if part then desired = part.Position - part.CFrame.LookVector * 8 end
        phase = "Dẫn quái · " .. gatherTarget.Name
        canAttack = false
        setAttack(false)
    elseif settings.gather and nextGatherAt and now < nextGatherAt and (root.Position - rallyPoint).Magnitude > 12 then
        desired = rallyPoint
        phase = "Về điểm tập kết"
        canAttack = false
        setAttack(false)
    end
    if not casting then
        if usingBehind and not retreating then
            teleportBehind(currentTarget, targetRoot, now)
        else
            moveTo(desired, targetPosition, preset)
        end
    end
    local range = rangedMode and powers.range() or (usingBehind and math.max(9, rearDistance(currentTarget, targetRoot) + 2) or 9)
    local inRange = (root.Position - targetPosition).Magnitude <= range
    if usingBehind then
        local offset = Vector3.new(root.Position.X - targetPosition.X, 0, root.Position.Z - targetPosition.Z)
        inRange = inRange and offset.Magnitude > 0.1 and offset.Unit:Dot(flatForward(targetRoot)) < -0.35
        -- Let contact state catch up before choosing a ground/air attack variant.
        if now - lastTeleportSucceededAt < 0.1 then canAttack = false end
    end
    if canAttack then
        local slot = settings.skills and chooseCombatSkill(ready, danger, now) or nil
        if slot and not casting and inRange and (not rangedMode or (root.Position - targetPosition).Magnitude <= 9)
            and now - lastSkillAt > 0.7 and now - lastSkillAttemptAt > 0.25 then
            setAttack(false)
            -- Own movement constraints must release before skill-owned movers start.
            stopMotion()
            local camera = Workspace.CurrentCamera
            if camera and (targetPosition - camera.CFrame.Position).Magnitude > 0.1 then
                camera.CFrame = CFrame.lookAt(camera.CFrame.Position, targetPosition)
            end
            lastSkillAttemptAt = now
            local activated = modules.Ability:ActivateAbility(slot.name)
            if activated then
                local holdTime = tonumber(slot.data.ChargeTime or slot.data.HoldTime) or 0.4
                activeSkill = { name = slot.name, releaseAt = now + math.clamp(holdTime, 0.2, 3) }
                lastSkillAt = now
                skillRetryAt[slot.name] = nil
            else
                skillRetryAt[slot.name] = now + 1.2
            end
        else
            if rangedMode then
                setAttack(false)
                if settings.attack and inRange and not casting then powers.strike(targetPosition - root.Position) end
            else setAttack(settings.attack and inRange and not casting) end
        end
    else
        setAttack(false)
    end
    statusText = string.format("%s%s · %d NPC · Lv %d", rangedMode and "M1 xa · " or "", phase, count, settings.level)
end

local function cleanup()
    if not alive then return end
    alive = false
    if powers.cleanup then powers.cleanup() end
    setAttack(false)
    releaseSkill()
    stopMotion()
    resetRecovery()
    disconnectHealth()
    for _, connection in ipairs(connections) do connection:Disconnect() end
    if cameraConnection then cameraConnection:Disconnect() end
    for _, worker in ipairs(workers) do pcall(task.cancel, worker) end
    table.clear(candidates)
    gui:Destroy()
end
connect(close.Activated, cleanup)
connect(stopEvent.Event, cleanup)
connect(gui.Destroying, cleanup)
connect(script.Destroying, cleanup)
connect(RunService.RenderStepped, function()
    if not alive then return end
    local ok = guarded("flight", function() powers.flightStep(os.clock()) end)
    if not ok then
        settings.fly = false
        powers.stopFlight()
        refreshControls()
    end
end)

local accumulated = 0
local slowAccumulated = 0
local previousStatus = ""
connect(RunService.Heartbeat, function(delta)
    accumulated += delta
    slowAccumulated += delta
    local now = os.clock()
    guarded("powers", function() powers.step(now) end)
    if accumulated >= PRESETS[settings.level].interval then
        accumulated = 0
        local ok = guarded("combat", function() combatStep(now) end)
        if not ok then
            settings.enabled = false
            setAttack(false)
            releaseSkill()
            stopMotion()
            statusText = "PvE đã dừng do lỗi · xem Output [SonicPVE]"
            for _, refresh in ipairs(refreshButtons) do refresh() end
            warn("[SonicPVE] " .. tostring(notices.combat))
        end
    end
    if slowAccumulated < 0.5 then return end
    slowAccumulated = 0
    local failed = 0
    for _ in pairs(loadErrors) do failed += 1 end
    local message = statusText
    message ..= "\n" .. powers.mode()
    if humanoid and humanoid.MaxHealth > 0 then
        message ..= string.format("\nHP %.0f%% · %.0f / %.0f", humanoid.Health / humanoid.MaxHealth * 100,
            humanoid.Health, humanoid.MaxHealth)
    end
    if failed > 0 then message ..= "\n" .. failed .. " module lỗi hoặc thiếu phụ thuộc" end
    local noticeKeys = { "recovery", "flight", "powers", "teleport", "combat", "attack", "state", "skill", "rally" }
    for _, key in ipairs(noticeKeys) do
        if notices[key] then
            message ..= "\n" .. notices[key]
            break
        end
    end
    if message ~= previousStatus then
        status.Text = message
        previousStatus = message
    end
end)
