--!nonstrict
-- Luau / LocalScript / StarterPlayer > StarterPlayerScripts
-- Adapter inspected against JujutsuBeatdown_PVE - Copy.rbxl, 2026-12-04.
-- The inspected copy contains no server scripts. Damage, NPC AI, rewards and
-- movement acceptance require the original server. Freeze has no client endpoint.
-- Existing copy errors include ByteNet.dataTypes.nothing and CameraModule.Popper.
-- v2: ground-checked rear teleports, stable targeting and AoE skill selection.
-- Kill Aura uses the existing M1/ability controllers and their server cooldowns.
-- AntiAFK uses CreateVirtualInput when available. Idle disconnect prevention
-- remains unverified. This file does not persist across a teleport by itself.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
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
local settings = {
    level = 2,
    enabled = true,
    gather = false,
    aura = true,
    targetMode = "Đám đông",
    attack = true,
    skills = true,
    dodge = true,
    behind = true,
    retreat = true,
    cards = true,
    cardMode = "Gem trước",
    claim = true,
    antiAFK = true,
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
local lastCardAttempt = 0
local lastClaimAttempt = -math.huge
local claimAttempts = 0
local claimSignature = ""
local lastPveSeen = 0
local gatherTarget, gatherUntil, nextGatherAt
local lured = setmetatable({}, { __mode = "k" })
local retreating = false
local teleportTarget, lastTeleportPosition, lastTargetPosition, lastTargetForward
local lastTeleportAt = -math.huge
local lastTeleportSucceededAt = -math.huge
local afkInput
local lastInputAt = os.clock()
local nextAFKAt = os.clock() + 90
local afkStatus = "đang kiểm tra API"
local statusText = "Đang nạp adapter của map"

local function resetTeleport()
    teleportTarget, lastTeleportPosition, lastTargetPosition, lastTargetForward = nil, nil, nil, nil
    lastTeleportAt = -math.huge
    lastTeleportSucceededAt = -math.huge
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
    Text = "SONIC · PvE",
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
    Text = "PvE",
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

toggle("enabled", "Tự động PvE")
toggle("aura", "Kill Aura · M1 + skill")
dropdown("level", "Mức hoạt động · Lv", { 1, 2, 3, 4, 5 })
dropdown("targetMode", "Chọn mục tiêu", { "Đám đông", "Boss trước", "Máu thấp" })
toggle("behind", "Teleport sau lưng mob / boss")
toggle("gather", "Dẫn quái về điểm tập kết")
toggle("attack", "M1 / đánh thường")
toggle("skills", "Dùng skill theo cooldown")
toggle("dodge", "Né khi NPC ra chiêu")
toggle("retreat", "Bay lên khi hết skill")
toggle("cards", "Tự chọn thẻ")
dropdown("cardMode", "Ưu tiên thẻ", { "Gem trước", "Sinh tồn", "Sát thương" })
toggle("claim", "Nhận gem Index ở lobby")
toggle("antiAFK", "AntiAFK · tùy hỗ trợ API")
rowOrder += 1
local freeze = rowButton(body, "Freeze", "Freeze toàn bộ · cần server NPC")
freeze.LayoutOrder = rowOrder
freeze.TextColor3 = palette.muted
decorateButton(freeze)
connect(freeze.Activated, function()
    notice("freeze", "Map không có endpoint đóng băng NPC. Cần bổ sung code server gốc.")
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
    lastInputAt = os.clock()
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
    PlayerData = "Client.Features.Data.PlayerDataController",
    Run = "PlaceClient.Features.RunController",
    Augments = "PlaceClient.Features.Augments",
    AugmentData = "Shared.Data.PVE.Augments",
    Index = "Shared.Data.PVE.AugmentIndex",
    BridgeNet = "Packages.BridgeNet",
    Environment = "Shared.Utility.EnvironmentUtility",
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
    if root ~= nextRoot or humanoid ~= nextHumanoid then stopMotion() end
    humanoid, root = nextHumanoid, nextRoot
    if not humanoid or not root or not root:IsA("BasePart") or humanoid.Health <= 0 then
        return false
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
    elseif settings.aura and #eligible > 0 then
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
local function behindDestination(model, part)
    local forward = flatForward(part)
    local distance = rearDistance(model, part)
    local excluded = { character, model }
    local living = Workspace:FindFirstChild("Living")
    if living then table.insert(excluded, living) end
    for other in pairs(candidates) do
        if other ~= model and other.Parent then table.insert(excluded, other) end
    end
    groundParams.FilterDescendantsInstances = excluded
    spaceParams.FilterDescendantsInstances = excluded
    groundParams.CollisionGroup = root.CollisionGroup
    spaceParams.CollisionGroup = root.CollisionGroup
    local standingHeight = humanoid.HipHeight + root.Size.Y * 0.5
    if humanoid.RigType == Enum.HumanoidRigType.R6 then standingHeight += 2 end
    local clearance = Vector3.new(math.max(2.8, root.Size.X + 0.8),
        math.max(3.5, standingHeight * 2 - 0.4), math.max(2, root.Size.Z + 0.8))
    for _, angle in ipairs(TELEPORT.angles) do
        local rear = CFrame.Angles(0, angle, 0):VectorToWorldSpace(-forward)
        local point = part.Position + rear * distance
        local rayHeight = math.max(8, part.Size.Y * 0.5 + 2)
        local rayDepth = math.max(32, part.Size.Y + standingHeight + 16)
        local ground = Workspace:Raycast(point + Vector3.new(0, rayHeight, 0), Vector3.new(0, -rayDepth, 0), groundParams)
        if not ground or ground.Normal.Y < 0.55 or ground.Position.Y > part.Position.Y + 1 then continue end
        local position = Vector3.new(point.X, ground.Position.Y + standingHeight + 0.1, point.Z)
        local frame = CFrame.lookAt(position, Vector3.new(part.Position.X, position.Y, part.Position.Z))
        if #Workspace:GetPartBoundsInBox(frame, clearance, spaceParams) == 0 then return frame end
    end
    return nil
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
    humanoid:Move(Vector3.zero)
    local rootOffset = character:GetPivot():ToObjectSpace(root.CFrame)
    character:PivotTo(frame * rootOffset:Inverse())
    root.AssemblyLinearVelocity = Vector3.zero
    root.AssemblyAngularVelocity = Vector3.zero
    teleportTarget = model
    lastTeleportPosition = frame.Position
    lastTargetPosition = part.Position
    lastTargetForward = forward
    lastTeleportSucceededAt = now
    notices.teleport = nil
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
        statusText = settings.enabled and "Đang chờ nhân vật" or "Đã dừng PvE"
        return
    end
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
    lastPveSeen = now
    local targetPosition = targetRoot.Position
    local ready, totalSkills = skillAvailability()
    local casting = isCasting()
    local cooldownRetreat = settings.aura and settings.retreat and settings.skills and totalSkills > 0 and #ready == 0 and not casting
    if retreating then
        cooldownRetreat = settings.aura and settings.retreat and settings.skills and totalSkills > 0 and #ready == 0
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
    local phase = (settings.aura and "Kill Aura · " or "Theo mục tiêu · ") .. currentTarget.Name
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
    if canAttack and settings.aura then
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

-- Gems are awarded once for each previously unpicked Index entry.
-- Combat scores are a configurable heuristic, not a universal optimal build.
local EFFECT_SCORES = {
    VampiricTechnique = 70, SecondChance = 66, Culling = 60,
    CursedEcho = 57, ChainExorcism = 54, CursedFinisher = 65, DontMove = 45,
    ExorcistsRhythm = 49, LimitBreak = 48, SecondWind = 42,
}
local function indexData()
    local data = modules.PlayerData and modules.PlayerData.Data
    return data and data.PvE and data.PvE.AugmentIndex
end
local function chooseCard(offer, index, hpFraction, mode, augmentData, indexModule)
    local bestIndex, bestScore = nil, -math.huge
    for slotIndex, card in ipairs(offer.cards or {}) do
        local definition = augmentData.Resolve(card.id)
        if not definition then continue end
        local score = EFFECT_SCORES[card.id] or 20
        local stats = definition.Stats or {}
        score += (stats.Damage or 0) * 150 + (stats.M1Speed or 0) * 120
        score += (stats.AbilityHaste or 0) * 1.8 + (stats.MaxHealth or 0) * 70
        if definition.Vow then score -= 30 end
        if mode == "Sinh tồn" then
            score += (stats.MaxHealth or 0) * 180
            if card.id == "VampiricTechnique" or card.id == "SecondChance" then score += 60 end
        elseif mode == "Sát thương" then
            score += (stats.Damage or 0) * 200 + (stats.M1Speed or 0) * 180
        elseif mode == "Gem trước" then
            -- Unknown profile must never be treated as an empty collection.
            if type(index) == "table" then
                local state = indexModule.State(index, card.id)
                if state == "Unseen" or state == "Seen" then
                    score += 10000 + (indexModule.GemsFor(card.id) or 0) * 1000
                end
            end
        end
        if hpFraction < 0.3 then
            score += (stats.MaxHealth or 0) * 150
        end
        if score > bestScore then bestIndex, bestScore = slotIndex, score end
    end
    if mode == "Sinh tồn" and hpFraction < 0.22 then
        return #(offer.cards or {}) + 1
    end
    return bestIndex
end
local function cardStep(now)
    local run = modules.Run
    if not settings.cards or not run or not run.Store or not modules.Augments
        or not modules.AugmentData or not modules.Index then return end
    local state = run.Store:GetState()
    local offer = state.augmentOffer
    if not offer or state.augmentOfferHidden or state.augmentPending or state.augmentRerolling then return end
    if type(offer.endsAt) ~= "number" or Workspace:GetServerTimeNow() >= offer.endsAt then return end
    if now - lastCardAttempt < 0.65 then return end
    local profile = indexData()
    if settings.cardMode == "Gem trước" and type(profile) ~= "table" then
        notice("cards", "Đang chờ đồng bộ Index để chọn thẻ có gem")
        return
    end
    local healthFraction = humanoid and humanoid.MaxHealth > 0 and humanoid.Health / humanoid.MaxHealth or 1
    local chosen = chooseCard(offer, profile, healthFraction, settings.cardMode, modules.AugmentData, modules.Index)
    if chosen then
        lastCardAttempt = now
        modules.Augments.Pick(chosen)
        notices.cards = nil
    end
end
local claimBridge
local function claimStep(now)
    if not settings.claim or not modules.Index or not modules.BridgeNet or not modules.Environment then return end
    -- Hub is verified using the map's place-id resolver. Offline copies return false.
    if not modules.Environment.IsPlaceName("PVELobby") then return end
    if now - lastPveSeen < 8 then return end
    local profile = indexData()
    if type(profile) ~= "table" then return end
    local claimable, gems = modules.Index.Claimable(profile)
    if #claimable == 0 then
        if claimSignature ~= "" then
            notice("claim", "Index đã đồng bộ · không còn gem chờ nhận")
        end
        claimAttempts, claimSignature = 0, ""
        return
    end
    local signature = table.concat(claimable, "|")
    if signature ~= claimSignature then
        claimSignature, claimAttempts = signature, 0
    end
    if claimAttempts >= 3 or now - lastClaimAttempt < 12 then return end
    claimBridge = claimBridge or modules.BridgeNet.ClientBridge("AugmentIndex")
    claimBridge:Fire({ ClaimAll = true })
    lastClaimAttempt = now
    claimAttempts += 1
    notice("claim", "Đã gửi nhận " .. gems .. " gem · chờ server xác nhận")
end

local function setupAFK()
    local ok, value = pcall(function() return UserInputService:CreateVirtualInput() end)
    if ok and value then
        afkInput = value
        afkStatus = "API sẵn sàng · chưa xác minh ngắt AFK"
    else
        afkStatus = "API input không khả dụng trong phiên này"
    end
end
setupAFK()
local function afkStep(now, force)
    if not settings.antiAFK or not afkInput then return end
    if now < nextAFKAt and not force then return end
    nextAFKAt = now + 90
    if not force and now - lastInputAt < 90 then return end
    if GuiService.MenuIsOpen or UserInputService:GetFocusedTextBox() then return end
    local pressed = pcall(function() afkInput:SendKey(true, Enum.KeyCode.F15, false) end)
    local released = pcall(function() afkInput:SendKey(false, Enum.KeyCode.F15, false) end)
    afkStatus = pressed and released and "Đã gửi input · chưa xác minh ngắt AFK" or "Input bị từ chối · cần thao tác trực tiếp"
end
connect(player.Idled, function()
    guarded("afk", function() afkStep(os.clock(), true) end)
end)

local function cleanup()
    if not alive then return end
    alive = false
    setAttack(false)
    releaseSkill()
    stopMotion()
    for _, connection in ipairs(connections) do connection:Disconnect() end
    if cameraConnection then cameraConnection:Disconnect() end
    for _, worker in ipairs(workers) do pcall(task.cancel, worker) end
    if afkInput then
        pcall(function() afkInput:SendKey(false, Enum.KeyCode.F15, false) end)
    end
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
    guarded("cards", function() cardStep(now) end)
    guarded("claim", function() claimStep(now) end)
    guarded("afk", function() afkStep(now, false) end)
    local failed = 0
    for _ in pairs(loadErrors) do failed += 1 end
    local message = statusText .. "\nAntiAFK · " .. (settings.antiAFK and afkStatus or "tắt")
    if failed > 0 then message ..= "\n" .. failed .. " module lỗi hoặc thiếu phụ thuộc" end
    local noticeKeys = { "teleport", "freeze", "combat", "attack", "skill", "cards", "claim", "rally", "afk" }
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
