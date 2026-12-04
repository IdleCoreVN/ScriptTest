--!nonstrict
-- Luau / LocalScript / StarterPlayer > StarterPlayerScripts
-- Adapter inspected against JujutsuBeatdown_PVE - Copy.rbxl, 2026-12-04.
-- The inspected copy contains no server scripts. Damage, regeneration and
-- movement acceptance require the original server.
-- Existing copy errors include ByteNet.dataTypes.nothing and CameraModule.Popper.
-- v3: mob/boss farming with emergency recovery below 30%, resume at 60%.
-- Farm uses the existing M1/ability controllers and their server cooldowns.
-- Health is read from the game. Recovery waits for server-side healing.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local UserInputService = game:GetService("UserInputService")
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
}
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
    Text = "SONIC · FARM",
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
        if key == "enabled" or key == "gather" or key == "behind" then
            rallyPoint = root and root.Position or nil
            gatherTarget = nil
            nextGatherAt = nil
            table.clear(lured)
            resetTeleport()
        end
        for _, update in ipairs(refreshButtons) do update() end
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
    if not processed and input.KeyCode == Enum.KeyCode.RightControl then
        showPanel(not panel.Visible)
    end
end)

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
for name, path in pairs(dependencies) do
    local worker = task.defer(function()
        local instance = findPath(path)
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
    table.insert(workers, worker)
    table.insert(workers, task.delay(15, function()
        if alive and not modules[name] and not loadErrors[name] then
            pcall(task.cancel, worker)
            loadErrors[name] = "Hết thời gian nạp " .. name
        end
    end))
end

local function releaseSkill()
    if activeSkill and modules.Ability then
        guarded("skill", function() modules.Ability:ReleaseAbility(activeSkill.name) end)
    end
    activeSkill = nil
end
local function setAttack(enabled)
    if heldAttack == enabled then return end
    if not modules.Inputs or not modules.State then return end
    local ok = guarded("attack", function()
        modules.Inputs.Attack.send({ enable = enabled,
            air = enabled and humanoid and humanoid.FloorMaterial == Enum.Material.Air or nil })
        if enabled then
            modules.State:AddClientState("jds")
        else
            modules.State:RemoveClientState("jds")
        end
    end)
    if ok then heldAttack = enabled end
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
            if not alive or not settings.enabled or humanoid ~= watched then return end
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
for _, instance in ipairs(CollectionService:GetTagged("RegisteredNPC")) do trackNPC(instance) end
connect(CollectionService:GetInstanceAddedSignal("RegisteredNPC"), trackNPC)
connect(CollectionService:GetInstanceRemovedSignal("RegisteredNPC"), function(instance)
    candidates[instance] = nil
end)

local function selectTarget(preset, now)
    local best, bestDistance, count = nil, math.huge, 0
    local gatherBest, gatherDistance = nil, 0
    local runState = modules.Run and modules.Run.Store and modules.Run.Store:GetState()
    local snapshot = runState and runState.snapshot
    local eligible = {}
    local locked = false
    local origin = settings.behind and root.Position or rallyPoint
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
        local score = (part.Position - root.Position).Magnitude
        if model == currentTarget then locked = true end
        table.insert(eligible, { model = model, part = part, distance = score })
        if score < bestDistance then best, bestDistance = model, score end
        if distance > 22 and distance > gatherDistance and (lured[model] or 0) <= now then
            gatherBest, gatherDistance = model, distance
        end
    end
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
    if settings.gather and (not nextGatherAt or now >= nextGatherAt) and not gatherTarget and gatherBest then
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
local function combatStep(now)
    if activeSkill and now >= activeSkill.releaseAt then releaseSkill() end
    if not settings.enabled or not characterReady() then
        setAttack(false)
        releaseSkill()
        stopMotion()
        resetRecovery()
        statusText = settings.enabled and "Đang chờ nhân vật" or "Đã dừng farm"
        return
    end
    if recoveryStep(now) then return end
    local preset = PRESETS[settings.level]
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
    if not settings.behind then
        local offset = root.Position - targetPosition
        desired = targetPosition + (offset.Magnitude > 0.1 and offset.Unit or Vector3.zAxis) * 5
    end
    local phase = "Farm · " .. currentTarget.Name
    local canAttack = true
    -- Rear teleport handles directional attacks without repeatedly flying away.
    retreating = cooldownRetreat or (danger ~= nil and not settings.behind)
    if retreating then
        local anchor = settings.behind and targetPosition or rallyPoint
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
        if settings.behind and not retreating then
            teleportBehind(currentTarget, targetRoot, now)
        else
            moveTo(desired, targetPosition, preset)
        end
    end
    local range = settings.behind and math.max(9, rearDistance(currentTarget, targetRoot) + 2) or 9
    local inRange = (root.Position - targetPosition).Magnitude <= range
    if settings.behind then
        local offset = Vector3.new(root.Position.X - targetPosition.X, 0, root.Position.Z - targetPosition.Z)
        inRange = inRange and offset.Magnitude > 0.1 and offset.Unit:Dot(flatForward(targetRoot)) < -0.35
        -- Let contact state catch up before choosing a ground/air attack variant.
        if now - lastTeleportSucceededAt < 0.1 then canAttack = false end
    end
    if canAttack then
        local slot = settings.skills and chooseCombatSkill(ready, danger, now) or nil
        if slot and not casting and inRange and now - lastSkillAt > 0.7 and now - lastSkillAttemptAt > 0.25 then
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
            setAttack(settings.attack and inRange and not casting)
        end
    else
        setAttack(false)
    end
    statusText = string.format("%s · %d NPC · Lv %d", phase, count, settings.level)
end

local function cleanup()
    if not alive then return end
    alive = false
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

local accumulated = 0
local slowAccumulated = 0
local previousStatus = ""
connect(RunService.Heartbeat, function(delta)
    accumulated += delta
    slowAccumulated += delta
    local now = os.clock()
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
    if humanoid and humanoid.MaxHealth > 0 then
        message ..= string.format("\nHP %.0f%% · %.0f / %.0f", humanoid.Health / humanoid.MaxHealth * 100,
            humanoid.Health, humanoid.MaxHealth)
    end
    if failed > 0 then message ..= "\n" .. failed .. " module lỗi hoặc thiếu phụ thuộc" end
    local noticeKeys = { "recovery", "teleport", "combat", "attack", "skill", "rally" }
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
