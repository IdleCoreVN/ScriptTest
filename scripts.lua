-- SONIC PVE: single file, native M1, touch/PC inputs and visible-button Replay.
local source=[========[
--!nonstrict
-- SONIC_PVE_PAYLOAD_V1
-- Luau / LocalScript / StarterPlayer > StarterPlayerScripts
-- Client adapter for the original Jujutsu Beatdown PvE controllers.
-- Uses the game's existing Inputs, AbilityController, RunController and Augments.
-- Native M1/skill/card/replay do not require installing a custom server kit.
-- Optional PlayerAbilityKit routes are used only when that kit actually exists.
-- Real damage/range and movement acceptance must be verified in the live game.
-- Recovery reads real HP and waits for the game's healing.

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

local FARM = { speed = 120, height = 40, interval = 0.05 }
local TELEPORT = {
    interval = 0.05,
    followDistance = 2.5,
    minimumDistance = 4.5,
    maximumDistance = 14,
    targetTurnCosine = math.cos(math.rad(25)),
    angles = { 0, math.rad(25), math.rad(-25) },
}
local RECOVERY = {
    enterFraction = 0.35,
    resumeFraction = 0.65,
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
local gameContext={pve=game.PlaceId==124311609019171}
local settings={
    enabled=game.PlaceId==124311609019171,
    combatMode="M1 + skill gốc",targetMode="Boss trước",targetType="Tất cả",followMode="Tự động né đòn",
    farmRange=350,gather=false,skills=true,autoAwaken=true,continuousM1=true,dodge=true,
    hoverFarm=false,hoverHeight=8,expandHitbox=false,hitboxScale=1,
    skipBossCutscene=true,freeCamera=true,protectHP=true,behind=true,fly=false,flySpeed=120,
    autoCards=true,preferGems=true,autoReplay=true,antiAFK=true,
}

local telemetry = { presses = 0, releases = 0, skills = 0, observedHPDecrease = 0,
    observedDeaths = 0, tracked = nil, lastHP = nil }
local nativeUI = {}
local pursuit,smart,persist,clientInput,cameraGuard,awakening,antiAFK={},{},{},{},{},{},{}
local overhead, cutscenes = {}, {}
local powers = { pauseUntil = 0 }
local automation = { paused = false }
local npcHealth
local alive = true
local connections = {}
local workers = {}
local modules = {}
local loadErrors = {}
local notices = {}
local candidates = {}
local character, humanoid, root
local attachment, positionAlign, orientationAlign, savedAutoRotate
local currentTarget
local heldAttack = false
local activeSkill
local lastSkillAt = 0
local lastSkillAttemptAt = -math.huge
local skillRetryAt = {}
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

-- The marker owns only lifecycle/touch controls; the main UI is Rayfield Gen2.
for _, probeName in ipairs({ "SonicPVELiveCheck", "SonicPVEInputTest" }) do
    local probe = playerGui:FindFirstChild(probeName)
    if probe and probe:IsA("ScreenGui") then probe:Destroy() end
end
local previous = playerGui:FindFirstChild("SonicPVEMenu")
if previous then
    local stop = previous:FindFirstChild("Stop")
    if stop and stop:IsA("BindableEvent") then stop:Fire() end
    previous:Destroy()
end
local gui = create("ScreenGui", playerGui, { Name = "SonicPVEMenu", ResetOnSpawn = false,
    DisplayOrder = 11000, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
local stopEvent = create("BindableEvent", gui, { Name = "Stop" })
local palette = { surface = Color3.fromRGB(30, 38, 51), accent = Color3.fromRGB(87, 214, 173) }
local ui = { ready = false, controls = {}, lastText = {}, window = nil }
local refreshButtons = {}
local function refreshControls()
    for key, control in pairs(ui.controls) do
        if settings[key] ~= nil and type(control.Set) == "function" then
            pcall(function() control:Set(settings[key], true) end)
        end
    end
end
table.insert(refreshButtons, refreshControls)

local function loadRayfield()
    local owner = typeof(script) == "Instance" and script or nil
    local module = (owner and owner:FindFirstChild("RayfieldGen2")) or ReplicatedStorage:FindFirstChild("RayfieldGen2")
        or (owner and owner.Parent and owner.Parent:FindFirstChild("RayfieldGen2"))
    if module and module:IsA("ModuleScript") then return require(module) end
    assert(type(loadstring) == "function", "Trong Studio: thêm ModuleScript RayfieldGen2 vào ReplicatedStorage")
    local source = game:HttpGet("https://sirius.menu/gen2")
    assert(type(source) == "string" and #source > 100, "Rayfield Gen2 không trả về mã thư viện")
    local compiled, message = loadstring(source, "RayfieldGen2")
    assert(compiled, message)
    return compiled()
end

function ui.setText(key, text)
    if ui.lastText[key] == text then return end
    ui.lastText[key] = text
    local control = ui[key]
    if control and type(control.Set) == "function" then control:Set(text) end
end
function ui.update()
    if not ui.ready or not ui.window or ui.window.unloaded then return end
    ui.setText("farmStatus",statusText)
    ui.setText("targetStatus",currentTarget and (currentTarget.Name.." · HP "..tostring(math.floor(math.max(0,npcHealth(currentTarget))))) or "Đang tìm mobs / boss")
    ui.setText("characterStatus",nativeUI.characterName or "Đang đọc hotbar")
    ui.setText("skillStatus",smart.status and smart.status() or "Đang chuẩn bị")
    ui.setText("awakeningStatus",awakening.status or "Đang chờ đầy nộ")
    if humanoid and humanoid.MaxHealth>0 and ui.hp then
        ui.hp:Set(humanoid.Health/humanoid.MaxHealth*100)
        ui.hp:SetText(string.format("%.0f / %.0f",humanoid.Health,humanoid.MaxHealth))
    end
    ui.setText("roundStatus",automation.status or "Đang chờ vòng chơi")
    ui.setText("cardStatus",automation.cardStatus or "Chưa có lượt chọn card")
    local status="RightCtrl / nút SONIC: menu · Sau đổi server: "..(persist.available and "tự tiếp tục" or "tùy executor")
    for _,key in ipairs({"attack","afk","awakening","camera","combat","follow","skill","cutscene","automation","ui"}) do
        if notices[key] then status..="\n"..tostring(notices[key]);break end
    end
    ui.setText("diagnostic",status)
end

local function initializeUI()
    local Rayfield=loadRayfield()
    assert(type(Rayfield)=="table" and type(Rayfield.CreateWindow)=="function","Rayfield Gen2 API không hợp lệ")
    if not alive then return end
    local window=Rayfield:CreateWindow({name="SONIC PVE",subtitle="v7.3 · Farm mobs & boss",sidebarLayout=true,
        theme="cobalt",showName="SONIC",locale="vi-vn"})
    ui.window=window;ui.rawUnload=window.Unload
    window.Unload=function(self)
        if persist.disable then persist.disable() end
        if not self.unloaded then ui.rawUnload(self) end
        stopEvent:Fire()
    end
    local function toggle(tab,key,name,description,changed)
        ui.controls[key]=tab:CreateToggle({name=name,description=description,value=settings[key],forgetState=true,
            flag="sonic_"..key,callback=function(value)
                if not alive then return end
                settings[key]=value==true
                if changed then changed(settings[key]) end
                refreshControls()
            end})
    end
    local function select(tab,key,name,options)
        ui.controls[key]=tab:CreateDropdown({name=name,options=options,value={settings[key]},multiSelect=false,
            forgetState=true,callback=function(values)
                local value=type(values)=="table" and values[1] or values
                if not alive or not table.find(options,value) then return end
                settings[key]=value
                if pursuit.reset then pursuit.reset() end
                if key=="targetType" then currentTarget=nil end
            end})
    end
    local farm=window:CreateTab({name="Farm",icon=93364949241311})
    toggle(farm,"enabled","Tự farm mobs & boss","M1 bình thường kết hợp skill và né đòn.",function(enabled)
        if enabled then clientInput.reset()
        elseif powers.stopFarm then powers.stopFarm();stopMotion();cameraGuard.release() end
    end)
    select(farm,"targetType","Mục tiêu",{"Tất cả","Chỉ mobs","Chỉ boss"})
    select(farm,"followMode","Kiểu di chuyển",{"Bám sau lưng","Thẳng trên đầu","Tự động né đòn"})
    toggle(farm,"skills","Tự dùng skill thông minh","Đọc hotbar hiện tại; ưu tiên AoE, sát thương và cooldown.",function()
        if smart.reset then smart.reset() end
    end)
    toggle(farm,"autoAwaken","Tự Awakening khi đầy nộ","Chỉ kích hoạt khi đầy 100%; theo điều kiện gốc của nhân vật.",function()
        if awakening.reset then awakening.reset() end
    end)
    ui.awakeningStatus=farm:CreateText({name="Awakening",text="Đang chờ đầy nộ"})
    toggle(farm,"dodge","Né đòn chủ động","Tự lên trên đầu khi có đòn đe dọa; rút cao khi gặp chiêu diện rộng.")
    toggle(farm,"freeCamera","Tự thoát khóa camera","Giữ camera tự do khi farm, kể cả điều khiển cảm ứng Android.")
    toggle(farm,"protectHP","Tự nghỉ hồi HP","Rút khi dưới 35%, quay lại khi đạt 65% HP.")
    ui.farmStatus=farm:CreateText({name="Hoạt động",text="Đang kết nối..."})
    ui.targetStatus=farm:CreateText({name="Mục tiêu",text="Đang tìm quái"})
    ui.characterStatus=farm:CreateText({name="Bộ skill",text="Đang đọc hotbar"})
    ui.skillStatus=farm:CreateText({name="Skill",text="Đang chờ"})
    ui.hp=farm:CreateProgress({name="HP",range={0,100},value=100})
    local extra=window:CreateTab({name="Tự động & tiện ích",icon="repeat"})
    toggle(extra,"antiAFK","Anti AFK","Gửi tín hiệu khi không hoạt động; không click chuột hoặc xoay camera.",function(enabled)
        if not enabled then antiAFK.release() end
    end)
    toggle(extra,"autoCards","Tự chọn card","Chọn card từ lượt hiện tại; không mua reroll.")
    toggle(extra,"preferGems","Ưu tiên card tăng thưởng gem","Không có card gem thì ưu tiên tăng tốc dọn quái.")
    toggle(extra,"autoReplay","Replay khi thắng hoặc thua","Chỉ bấm nút Replay trên bảng kết quả gốc; tôn trọng lựa chọn về sảnh.")
    toggle(extra,"skipBossCutscene","Bỏ qua camera cutscene boss","Chặn camera mở màn/chuyển phase khi nhận diện được.")
    toggle(extra,"fly","Bay thủ công · Alt+F","Tạm dừng farm khi tự điều khiển bay.",function(value)
        if powers.setFlight then powers.setFlight(value) end
    end)
    ui.roundStatus=extra:CreateText({name="Vòng chơi",text="Đang chờ"})
    ui.cardStatus=extra:CreateText({name="Card",text="Đang chờ"})
    ui.diagnostic=extra:CreateText({name="Trạng thái",text="Đang kết nối..."})
    extra:CreateButton({name="Bỏ qua cutscene hiện tại",callback=function()
        if cutscenes.skipNow then cutscenes.skipNow() end
    end})
    extra:CreateButton({name="Lưu báo cáo",callback=function() if telemetry.export then telemetry.export() end end})
    extra:CreateButton({name="Dừng toàn bộ và đóng",callback=function()
        if persist.disable then persist.disable() end
        stopEvent:Fire()
    end})
    ui.ready=true
end

function ui.start()
    local worker = task.defer(function()
        local ok, message = pcall(initializeUI)
        if not ok and alive then
            notice("ui", tostring(message):sub(1, 240))
            warn("[SonicPVE] Rayfield Gen2: " .. tostring(message))
            local label = create("TextLabel", gui, { Size = UDim2.fromOffset(520, 110),
                Position = UDim2.new(0.5, -260, 0.5, -55), BackgroundColor3 = Color3.fromRGB(20, 27, 40),
                TextColor3 = Color3.fromRGB(235, 240, 250), TextSize = 16, TextWrapped = true,
                Text = "Không nạp được Rayfield Gen2.\nTrong Studio, thêm ModuleScript RayfieldGen2 vào ReplicatedStorage.\nXem Output để biết nguyên nhân." })
            create("UICorner", label, { CornerRadius = UDim.new(0, 12) })
        end
    end)
    table.insert(workers, worker)
end
function ui.destroy()
    ui.ready = false
    if ui.window and not ui.window.unloaded and ui.rawUnload then pcall(ui.rawUnload, ui.window) end
end
connect(UserInputService.InputBegan, function(input, processed)
    if not processed and not UserInputService:GetFocusedTextBox() and input.KeyCode == Enum.KeyCode.RightControl
        and ui.window and not ui.window.unloaded then ui.window:ToggleHide() end
end)

-- Each dependency has an independent timeout so a missing server cannot hang UI.

local dependencies = {
    Agent = "Client.Features.Agent.AgentController",
    Character = "Client.Features.Character.CharacterController",
    Inputs = "Shared.Network.Inputs",
    Ability = "Client.Features.Ability.AbilityController",
    Weapon = "Client.Features.Weapon.WeaponController",
    Hotbar = "Client.Features.Hotbar.HotbarController",
    Cooldown = "Client.Features.Cooldown.CooldownController",
    State = "Client.Features.State.StateController",
    Run = "PlaceClient.Features.RunController",
    PVERun = "Shared.Network.PVERun",
    Augments = "PlaceClient.Features.Augments",
    AugmentData = "Shared.Data.PVE.Augments",
}
-- Reuse already loaded controller tables; never reinitialize the game's modules.
local adapterSources = {}
local cacheScan = { running = false, nextAt = 0 }
local controllerNames = {
    AgentController = "Agent", CharacterController = "Character",
    AbilityController = "Ability", WeaponController = "Weapon", HotbarController = "Hotbar",
    CooldownController = "Cooldown", StateController = "State", RunController = "Run",
}
local requiredMethods = {
    Agent = { "CanAwaken", "RequestAwakening" },
    Character = { "SetupCharacterReferences", "CharacterAdded" },
    Ability = { "GetAbilityData", "ActivateAbility", "ReleaseAbility" },
    Weapon = { "CanPlayerAttack", "UpdateWeapon" },
    Hotbar = { "ActivateSlot", "SetKeybinds" },
    Cooldown = { "Check", "CheckCharges" },
    State = { "GetState", "AddClientState", "RemoveClientState" },
    Run = { "Init", "Start" },
}
local function matchLoadedAdapter(value)
    if type(value) ~= "table" then return nil end
    local name = controllerNames[rawget(value, "Name")]
    if name then
        for _, method in ipairs(requiredMethods[name]) do
            if type(rawget(value, method)) ~= "function" then return nil end
        end
        -- Ignore controller templates left behind by failed executor requires.
        if name=="Agent" and (type(rawget(value,"CurrentAgent"))~="string" or type(rawget(value,"AgentData"))~="table"
            or not rawget(value,"AgentData")[rawget(value,"CurrentAgent")]) then return nil end
        if name=="Character" and (not player.Character or rawget(value,"Character")~=player.Character) then return nil end
        if name == "Run" and type(rawget(value, "Store")) ~= "table" then return nil end
        if name == "State" and type(rawget(value, "States")) ~= "table" then return nil end
        if name == "Hotbar" and (type(rawget(value, "CurrentHotbar")) ~= "table"
            or #rawget(value, "CurrentHotbar") == 0) then return nil end
        if name == "Weapon" and type(rawget(value, "WeaponData")) ~= "table" then return nil end
        if name == "Ability" and (type(rawget(value, "AbilityData")) ~= "table"
            or next(rawget(value, "AbilityData")) == nil) then return nil end
        return name
    end
    local attack, jump, block = rawget(value, "Attack"), rawget(value, "Jump"), rawget(value, "Block")
    if type(attack) == "table" and type(rawget(attack, "send")) == "function"
        and type(jump) == "table" and type(rawget(jump, "send")) == "function"
        and type(block) == "table" and type(rawget(block, "send")) == "function"
        and rawget(value, "RailAttack") then return "Inputs" end
    local pick, decision, summary = rawget(value, "AugmentPick"), rawget(value, "RunDecision"), rawget(value, "RunSummary")
    if type(pick) == "table" and type(rawget(pick, "send")) == "function"
        and type(decision) == "table" and type(rawget(decision, "send")) == "function"
        and type(summary) == "table" and type(rawget(summary, "listen")) == "function" then return "PVERun" end
    if type(rawget(value, "Definitions")) == "table" and type(rawget(value, "Order")) == "table"
        and type(rawget(value, "Resolve")) == "function" and type(rawget(value, "ListForTier")) == "function" then return "AugmentData" end
    return nil
end
local function refreshLoadedAdapters()
    local now = os.clock()
    if type(getgc) ~= "function" or cacheScan.disabled or cacheScan.running or now < cacheScan.nextAt then return end
    local needed = not modules.Character or not clientInput.hasNativeAction
    for _, name in ipairs({ "Agent", "Inputs", "Ability", "Hotbar", "Cooldown", "State", "Run", "PVERun", "AugmentData" }) do
        if not modules[name] then needed = true; break end
    end
    if not needed then return end
    cacheScan.running, cacheScan.nextAt = true, now + 10
    local worker = task.defer(function()
        local ok, values = pcall(getgc, true)
        if ok and type(values) == "table" then
            local tableCount = 0
            for index, value in ipairs(values) do
                if not alive then break end
                if type(value) == "table" then tableCount += 1 end
                if clientInput.observeLoaded then clientInput.observeLoaded(value) end
                local matched, name = pcall(matchLoadedAdapter, value)
                if matched and name and not modules[name] then
                    modules[name], loadErrors[name], adapterSources[name] = value, nil, "loaded-cache"
                end
                if index % 1000 == 0 then task.wait() end
            end
            cacheScan.disabled = tableCount == 0
        end
        cacheScan.running = false
    end)
    table.insert(workers, worker)
end


-- Do not require game controllers from the executor. A separate VM can
-- initialize another copy of their UI/network modules during auto-run.
-- Cached native tables are optional; the native HUD/input routes remain.
local function retryDependencies()
    refreshLoadedAdapters()
    for name in pairs(dependencies) do
        if not modules[name] then loadErrors[name]="Chờ controller game đã nạp · không require lại" end
    end
end
powers.reloadAdapters=retryDependencies
powers.reloadAdapters()

local function releaseSkill()
    if activeSkill and not activeSkill.uiKey and modules.Ability then
        guarded("skill", function() modules.Ability:ReleaseAbility(activeSkill.name) end)
    end
    activeSkill = nil
end
-- Prefer the game's already-bound action on touch devices. Pointer backends
-- are capability-tested; a successful send is not a damage acknowledgement.
do
    local actions={}
    local virtualInput,nextVirtualProbe
    local pointerChoice=1
    local progressAt,burstAt,firstPressAt=0,0,nil
    local lastTarget,lastHP,lastAttackState,lastFeedbackAt
    local activeInputTime=0
    local retryAfter={}
    function clientInput.observeLoaded(value)
        if type(value)~="table" then return end
        local action=rawget(value,"Action")
        if (action=="LightAttack" or action=="MouseLock" or action=="CharacterLock")
            and rawget(value,"Keybind")==action and type(rawget(value,"Handler"))=="function" then
            actions[action]=value
            if action=="LightAttack" then clientInput.hasNativeAction=true end
        end
    end
    local function dispatch(binding,name,down)
        if not binding then return false end
        local input={UserInputType=Enum.UserInputType.MouseButton1,KeyCode=Enum.KeyCode.ButtonR2,
            UserInputState=down and Enum.UserInputState.Begin or Enum.UserInputState.End,
            Position=Vector3.zero,Delta=Vector3.zero}
        local ok=pcall(binding.Handler,name,input.UserInputState,input)
        if not ok and down then
            -- A callback can fail after issuing its begin request.
            input.UserInputState=Enum.UserInputState.End
            pcall(binding.Handler,name,input.UserInputState,input)
        end
        -- Native input callbacks may intentionally return nothing. Their
        -- return value is never an acknowledgement of damage or an attack.
        return ok
    end
    function clientInput.action(name,down) return dispatch(actions[name],name,down) end
    local function modernInput()
        if virtualInput then return virtualInput end
        local now=os.clock()
        if nextVirtualProbe and now<nextVirtualProbe then return nil end
        nextVirtualProbe=now+10
        local ok,value=pcall(function() return UserInputService:CreateVirtualInput() end)
        if ok then virtualInput=value end
        return virtualInput
    end
    local function pointerRoute(index,x,y)
        if index==1 then
            local value=modernInput()
            if not value then return nil end
            return function(down)
                value:SendMousePosition(Vector2.new(x,y))
                value:SendMouseButton(Vector2.new(x,y),Enum.UserInputType.MouseButton1,down,0)
            end,"VirtualInput"
        elseif index==2 then
            local ok,value=pcall(game.GetService,game,"VirtualInputManager")
            if not ok or not value then return nil end
            return function(down)
                -- Move first: some Android runtimes ignore the first button
                -- event until their virtual pointer has a viewport position.
                pcall(value.SendMouseMoveEvent,value,x,y,game)
                value:SendMouseButtonEvent(x,y,0,down,game,0)
            end,"VirtualInputManager"
        elseif index==3 then
            local ok,value=pcall(game.GetService,game,"VirtualUser")
            if not ok or not value then return nil end
            return function(down)
                value:CaptureController()
                local camera=Workspace.CurrentCamera
                assert(camera,"Camera unavailable")
                if down then value:Button1Down(Vector2.new(x,y),camera.CFrame)
                else value:Button1Up(Vector2.new(x,y),camera.CFrame) end
            end,"VirtualUser"
        elseif index==4 and type(mouse1press)=="function" and type(mouse1release)=="function"
            and type(mousemoveabs)=="function" then
            return function(down)
                mousemoveabs(x,y)
                if down then mouse1press() else mouse1release() end
            end,"ExecutorMouse"
        end
    end
    function clientInput.pointer(x,y,combat)
        if not x or not y then return false,nil,"No free input point" end
        for offset=0,3 do
            local index=((combat and pointerChoice or 1)+offset-1)%4+1
            local send,name=pointerRoute(index,x,y)
            if send then
                local ok,err=pcall(send,true)
                if ok then
                    if combat then pointerChoice=index end
                    return true,function() send(false) end,name
                end
                telemetry.lastInputError=tostring(err):sub(1,160)
            end
        end
        return false,nil,"No usable pointer backend"
    end
    function clientInput.key(key)
        local modern=modernInput()
        if modern then
            local ok=pcall(function() modern:SendKey(true,key,false) end)
            if ok then return true,function() modern:SendKey(false,key,false) end end
        end
        local ok,vim=pcall(game.GetService,game,"VirtualInputManager")
        if ok and vim then
            local sent=pcall(function() vim:SendKeyEvent(true,key,false,game) end)
            if sent then return true,function() vim:SendKeyEvent(false,key,false,game) end end
        end
        return false
    end
    function clientInput.reset()
        firstPressAt=nil;burstAt=0;progressAt=os.clock()
        lastFeedbackAt=nil;activeInputTime=0
        lastTarget,lastHP,lastAttackState=nil,nil,nil
        table.clear(retryAfter)
        telemetry.m1Started=false
    end
    function clientInput.m1Warmup(now)
        -- Give M1 an initial window before the skill queue can take over.
        return not firstPressAt or now-firstPressAt<0.45
    end
    function clientInput.feedback(now,enabled)
        local elapsed=lastFeedbackAt and math.clamp(now-lastFeedbackAt,0,0.12) or 0
        lastFeedbackAt=now
        local hp=currentTarget and npcHealth(currentTarget)
        local attacking=modules.State and type(modules.State.GetState)=="function"
            and modules.State:GetState("atk") or nil
        if currentTarget~=lastTarget then
            lastTarget,lastHP=currentTarget,hp;progressAt=now;burstAt=now;activeInputTime=0
        elseif hp and lastHP and hp<lastHP then
            progressAt=now;activeInputTime=0;telemetry.inputFeedback="Observed NPC HP decrease"
        end
        if attacking and attacking~=lastAttackState then progressAt=now;activeInputTime=0;telemetry.inputFeedback="Local attack state" end
        lastHP,lastAttackState=hp,attacking
        if not enabled then burstAt=now;progressAt=now;activeInputTime=0;return end
        activeInputTime+=elapsed
        if activeInputTime>2.4 then
            -- A void return from a virtual input API alone proves no action.
            -- Change only after the current press has been released.
            local route=telemetry.inputProvider
            if route then retryAfter[route]=now+6 end
            pointerChoice=pointerChoice%4+1
            progressAt=now
            activeInputTime=0
            telemetry.inputRetries=(telemetry.inputRetries or 0)+1
        end
    end
    function clientInput.attack(now)
        if UserInputService:GetFocusedTextBox() then return false,nil,"Typing" end
        local controller=modules.Character
        local ready=not controller or controller.Character==character and controller.Humanoid==humanoid
        local binding=actions.LightAttack
        if ready and now>=(retryAfter.NativeAction or 0) and dispatch(binding,"LightAttack",true) then
            return true,function() assert(dispatch(binding,"LightAttack",false),"Native attack release failed") end,"NativeAction"
        end
        if ready and now>=(retryAfter.NativeContext or 0) then
            local attempted=false
            local ok=pcall(function()
                if next(ContextActionService:GetBoundActionInfo("LightAttack"))==nil then return nil end
                attempted=true
                ContextActionService:CallFunction("LightAttack",Enum.UserInputState.Begin,nil)
            end)
            if ok and attempted then
                return true,function() ContextActionService:CallFunction("LightAttack",Enum.UserInputState.End,nil) end,"NativeContext"
            end
            if attempted then pcall(function() ContextActionService:CallFunction("LightAttack",Enum.UserInputState.End,nil) end) end
        end
        local packet=modules.Inputs and modules.Inputs.Attack
        if packet and type(packet.send)=="function" and now>=(retryAfter.Inputs or 0) then
            local ok=pcall(packet.send,{enable=true,air=humanoid and humanoid.FloorMaterial==Enum.Material.Air or nil})
            if ok then
                return true,function() packet.send({enable=false}) end,"Inputs"
            end
        end
        local camera=Workspace.CurrentCamera
        if not camera then return false,nil,"Camera unavailable" end
        local x,y
        if nativeUI.inputPoint then x,y=nativeUI.inputPoint(camera) end
        if not x and ui.window and not ui.window.hidden and not ui.window.animating then
            if type(ui.window.Hide)=="function" then ui.window:Hide() end
            return false,nil,"Waiting for menu to clear input area"
        end
        return clientInput.pointer(x,y,true)
    end
    function clientInput.didPress(now)
        firstPressAt=firstPressAt or now
        telemetry.m1Started=true
    end
    clientInput.reset()
end

local inputRoute={release=nil,name=nil}
local function setAttack(enabled)
    if heldAttack==enabled then return end
    local ok,release,name
    if enabled then
        ok,release,name=clientInput.attack(os.clock())
        if ok then inputRoute.release,inputRoute.name=release,name end
    else
        ok=inputRoute.release==nil or pcall(inputRoute.release)
        if ok then inputRoute.release=nil end
    end
    if not ok then
        notice("attack",enabled and ("Đang thử input M1: "..tostring(name or "chờ input gốc")) or "Đang nhả input M1")
        return
    end
    heldAttack=enabled
    notices.attack=nil
    telemetry.inputProvider=inputRoute.name
    if enabled then
        telemetry.presses+=1;clientInput.didPress(os.clock())
    else telemetry.releases+=1 end
    if inputRoute.name=="Inputs" and modules.State then guarded("state",function()
        if enabled then modules.State:AddClientState("jds") else modules.State:RemoveClientState("jds") end
    end) end
end

-- React to the engine's idle signal with an unused auxiliary key. No mouse
-- clicks, character movement, camera writes or game UI callbacks are used.
do
    local pending,lastPulse,lastIdle,preferVirtualUser=nil,-math.huge,nil,false
    local function virtualUserKey()
        local ok,value=pcall(game.GetService,game,"VirtualUser")
        if not ok or not value then return false end
        local sent=pcall(function()
            value:CaptureController()
            value:SetKeyDown("0x7E") -- VK_F15; absent from the game's keybinds.
        end)
        if not sent then return false end
        return true,function() value:SetKeyUp("0x7E") end,"VirtualUser F15"
    end
    function antiAFK.release()
        if not pending then return true end
        local ok=pcall(pending.release)
        if ok then pending=nil;return true end
        notice("afk","Anti AFK đang thử nhả phím phụ")
        return false
    end
    function antiAFK.pulse(idleSeconds)
        if not alive or not settings.antiAFK then return false end
        if pending then antiAFK.release();return false end
        local now=os.clock()
        if now-lastPulse<20 then return false end
        if type(idleSeconds)=="number" and lastIdle and idleSeconds>lastIdle+10 and now-lastPulse<60 then
            preferVirtualUser=not preferVirtualUser
        end
        lastPulse,lastIdle=now,tonumber(idleSeconds)
        local ok,release,route
        if preferVirtualUser then ok,release,route=virtualUserKey() end
        if not ok then
            local ran,sent,up=pcall(clientInput.key,Enum.KeyCode.F15)
            if ran and sent and type(up)=="function" then ok,release,route=true,up,"VirtualInput F15" end
        end
        if not ok then ok,release,route=virtualUserKey() end
        if not ok then
            notice("afk","Executor chưa gửi được input Anti AFK")
            telemetry.antiAFKStatus="Input chưa khả dụng";return false
        end
        pending={release=release}
        local owned=pending
        local tries=0
        local function finish()
            if pending~=owned then return end
            tries+=1
            if not antiAFK.release() and alive and tries<10 then
                table.insert(workers,task.delay(0.12,finish))
            end
        end
        table.insert(workers,task.delay(0.08,finish))
        telemetry.antiAFKRequests=(telemetry.antiAFKRequests or 0)+1
        telemetry.antiAFKRoute=route
        telemetry.antiAFKStatus="Đã gửi tín hiệu khi Idled"
        notices.afk=nil
        return true
    end
    connect(player.Idled,function(seconds)
        guarded("afk",function() antiAFK.pulse(seconds) end)
    end)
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
    if smart.reset then smart.reset() end
    if pursuit.reset then pursuit.reset() end
    if nativeUI.resetCombat then nativeUI.resetCombat() end
    if cameraGuard.release then cameraGuard.release() end
    if clientInput.reset then clientInput.reset() end
    if awakening.reset then awakening.reset() end
    character = value
    humanoid, root = nil, nil
    currentTarget = nil
    resetTeleport()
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
        local previousHP = watched.Health
        local function healthChanged()
            if watched.Health < previousHP and pursuit.damaged then pursuit.damaged(os.clock()) end
            previousHP = watched.Health
            if not alive or not settings.enabled or not settings.protectHP or settings.fly or humanoid ~= watched then return end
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
    return true
end
npcHealth = function(model)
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
        if cutscenes.watch then cutscenes.watch(instance) end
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

local function selectTarget(preset, _now)
    local eligible, count = {}, 0
    local run
    if modules.Run and modules.Run.Store and type(modules.Run.Store.GetState) == "function" then
        local ok, value = pcall(function() return modules.Run.Store:GetState() end)
        if ok and type(value) == "table" then run = value end
    end
    local snapshot = run and run.snapshot
    for model in pairs(candidates) do
        if not model:IsDescendantOf(Workspace) or not hasNPCSource(model) then
            candidates[model] = nil
            continue
        end
        local part = npcRoot(model)
        if not part or not npcAlive(model) then continue end
        local distance = (part.Position - root.Position).Magnitude
        if distance > settings.farmRange then continue end
        local runId = model:GetAttribute("NPCRunId")
        if snapshot and runId and snapshot.runId ~= runId then continue end
        local boss=model:GetAttribute("NPCBossTitle")~=nil or model:GetAttribute("NPCBossPhase")~=nil
        if settings.targetType=="Chỉ mobs" and boss or settings.targetType=="Chỉ boss" and not boss then continue end
        count += 1
        table.insert(eligible, { model = model, part = part, distance = distance,
            boss = model:GetAttribute("NPCBossTitle") ~= nil or model:GetAttribute("NPCBossPhase") ~= nil })
    end
    table.sort(eligible, function(a, b)
        if settings.targetMode == "Boss trước" and a.boss ~= b.boss then return a.boss end
        return a.distance < b.distance
    end)
    local best, bestScore
    for index = 1, math.min(32, #eligible) do
        local entry = eligible[index]
        local score = -entry.distance
        if settings.targetMode == "Boss trước" and entry.boss then score += 100000 end
        if settings.targetMode == "Máu thấp" then score -= npcHealth(entry.model) * 5 end
        if settings.targetMode == "Đám đông" then
            for _, neighbor in ipairs(eligible) do
                if (neighbor.part.Position - entry.part.Position).Magnitude <= 22 then score += 100 end
            end
        end
        -- Small hysteresis avoids switching every frame while allowing a newly
        -- spawned boss or a much better cluster to take priority immediately.
        if entry.model == currentTarget then score += 8 end
        if not best or score > bestScore then best, bestScore = entry.model, score end
    end
    return best, count
end

local function moveTo(position, face, preset, pitch)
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
    local look = (pitch and face or Vector3.new(face.X, position.Y, face.Z)) - position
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

recoveryStep=function(now)
    if not root or not root.Parent or not humanoid or humanoid.Health<=0 or humanoid.MaxHealth<=0 then return false end
    local fraction=humanoid.Health/humanoid.MaxHealth
    if not recovering and fraction>=RECOVERY.enterFraction then return false end
    if not recovering then
        recovering=true;recoveryOrigin=root.Position;recoveryForward=flatForward(root)
        resetTeleport();setAttack(false);releaseSkill();stopMotion()
    end
    setAttack(false)
    if fraction>=RECOVERY.resumeFraction then
        if not currentTarget or not npcAlive(currentTarget) then currentTarget=selectTarget(FARM,now) end
        local part=currentTarget and npcRoot(currentTarget)
        local landing=part and pursuit.destination and pursuit.destination(currentTarget,part,nil,false)
        if not landing then
            prepareQueries()
            landing=groundedFrame(recoveryOrigin,recoveryForward,12,512,recoveryOrigin.Y+5)
        end
        if landing then
            stopMotion();moveRoot(landing);resetRecovery();resetTeleport()
            if pursuit.reset then pursuit.reset() end
            notices.recovery=nil;statusText="HP đã hồi · tiếp tục farm";return false
        end
        statusText="HP đã hồi · chờ mục tiêu / điểm đáp an toàn"
    else
        statusText=string.format("Hồi HP %.0f%% / 65%%",fraction*100)
    end
    if (not recoveryAnchor or (root.Position-recoveryAnchor).Magnitude>RECOVERY.displacement)
        and now-lastRecoveryAttemptAt>=RECOVERY.retryInterval then
        lastRecoveryAttemptAt=now
        local frame=recoveryDestination(FARM)
        if frame then stopMotion();moveRoot(frame);recoveryAnchor=frame.Position;notices.recovery=nil
        else notice("recovery","Đang tìm chỗ nghỉ trên cao") end
    end
    if recoveryAnchor then moveTo(recoveryAnchor,recoveryAnchor+recoveryForward,FARM) end
    return true
end

local function skillAvailability(ignoreCastLock)
    if not modules.Hotbar or not modules.Ability or not modules.Cooldown
        or type(modules.Ability.GetAbilityData) ~= "function" then
        if nativeUI.getSkills then return nativeUI.getSkills(os.clock(),ignoreCastLock) end
        return {}, 0
    end
    local ready, total = {}, 0
    for index, slot in ipairs(modules.Hotbar.CurrentHotbar or {}) do
        if index > 10 then break end
        if type(slot) ~= "table" or slot.Type ~= "Skill" or slot.Locked or type(slot.Name) ~= "string" then continue end
        local ok, data, blocked = pcall(function()
            local value = modules.Ability:GetAbilityData(slot.Name)
            if type(value) ~= "table" then return nil end
            local hotbar = slot.Settings or value.HotbarSettings or {}
            local cooldown, charges = value.CooldownName or slot.Name, 1
            if character:GetAttribute("Energy") and hotbar.CECDName and not player:GetAttribute("TojiCESwapLocked") then
                cooldown, charges = hotbar.CECDName, hotbar.CECharges or 1
            end
            if charges > 1 then return value, modules.Cooldown:CheckCharges(cooldown, charges) end
            return value, modules.Cooldown:Check(cooldown)
        end)
        if not ok then
            notice("skill", "Skill " .. slot.Name .. ": " .. tostring(data):sub(1, 120))
        elseif data then
            total += 1
            if not blocked then table.insert(ready, { index = index, name = slot.Name, data = data }) end
        end
    end
    return ready, total
end
local function isCasting()
    if activeSkill then return true end
    if modules.State and type(modules.State.GetState) == "function" then
        local ok, blocked = pcall(function() return modules.State:GetState("cst") or modules.State:GetState("hld") end)
        if ok and blocked then return true end
    end
    return nativeUI.isCasting and nativeUI.isCasting() or false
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
    function powers.combatAvailable()
        return powers.available() and not bridge.damageBlocked
    end
    function powers.retryCombat()
        bridge.damageBlocked, bridge.farmRequest = nil, nil
    end
    function powers.range()
        local range = powers.combatAvailable() and tonumber(bridge.kit:GetAttribute("M1Range")) or nil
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
        if powers.batchAvailable and powers.batchAvailable() then send("Farm", { enabled = false, mode = "Auto" }) end
        bridge.farmRequest = nil
        bridge.farming = false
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
                    if type(packet.farming) == "boolean" then bridge.farming = packet.farming end
                elseif packet.kind == "CombatUnavailable" then
                    bridge.damageBlocked, bridge.farming, bridge.farmRequest = true, false, nil
                    send("Farm", { enabled = false, mode = "Auto" })
                    notice("powers", packet.message or "Đang chuyển sang M1 gốc của game")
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
        setAttack(false)
        hold.up, hold.down = false, false
        table.clear(touch)
        if settings.fly then send("Move", Vector3.zero) end
    end)
    connect(UserInputService.WindowFocused, function() focused = true; setAttack(false) end)

    function powers.pull()
        if not characterReady() or recovering or settings.fly then return false end
        return cast("Pull", nil, 5)
    end
    function powers.strike(direction)
        if not characterReady() or recovering then return false end
        if not powers.combatAvailable() then notice("powers", "M1 xa chưa được game hỗ trợ; dùng M1 gốc"); return false end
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
    function powers.batchAvailable()
        return powers.combatAvailable() and bridge.kit:GetAttribute("SupportsBatchFarm") == true
    end
    function powers.syncFarm(active)
        local mode = settings.combatMode == "Kill aura" and "Aura" or (settings.combatMode == "M1 tầm xa" and "M1" or "Auto")
        local desired = active and settings.combatMode ~= "M1 + skill gốc" and not automation.paused
            and player:GetAttribute("AbilityKitDisabled") ~= true
        if not powers.batchAvailable() then return false end
        local key = tostring(desired) .. mode .. tostring(settings.farmRange)
        local now = os.clock()
        if key ~= bridge.farmRequest or (desired ~= bridge.farming and now - (bridge.lastFarmSend or 0) >= 1) then
            if send("Farm", { enabled = desired, mode = mode, radius = settings.farmRange }) then
                bridge.farmRequest, bridge.lastFarmSend = key, now
            end
        end
        return desired and bridge.farming == true
    end
    function powers.stopFarm()
        powers.syncFarm(false)
        if bridge.aura then send("Aura", false) end
        setAttack(false)
    end
    function powers.step(now)
        probe(now)
        up.Visible = settings.fly and UserInputService.TouchEnabled
        down.Visible = up.Visible
        if powers.available() and now >= bridge.nextAuraSync then
            bridge.nextAuraSync = now + 0.5
            local desired = settings.enabled and settings.combatMode ~= "M1 + skill gốc"
                and powers.combatAvailable() and not powers.batchAvailable() and not automation.paused and not settings.fly
                and not recovering and root ~= nil and humanoid ~= nil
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
        local requestedSpeed = tonumber(settings.flySpeed)
        requestedSpeed = finite(requestedSpeed) and math.clamp(requestedSpeed, 40, 240) or POWERS.flySpeed
        local velocity, orientation, speed
        if powers.available() then
            if flight then powers.stopFlight(); lastFlyRequest = -math.huge end
            if not bridge.flying and now - lastFlyRequest >= 0.5 then
                send("Fly", true)
                lastFlyRequest = now
            end
            velocity = root:FindFirstChild("AbilityFlightVelocity")
            orientation = root:FindFirstChild("AbilityFlightOrientation")
            local maximum = tonumber(bridge.kit:GetAttribute("FlySpeed"))
            maximum = finite(maximum) and math.clamp(maximum, 1, 300) or POWERS.flySpeed
            speed = math.min(requestedSpeed, maximum)
            -- Move accepts analog magnitude; scale it so the server and local
            -- prediction both use the selected speed within the server limit.
            if now - lastMove >= 1 / POWERS.inputRate then
                send("Move", move * (speed / maximum))
                lastMove = now
            end
        else
            if flight and flight.root ~= root then powers.stopFlight() end
            if not flight then createFlight() end
            velocity, orientation = flight.velocity, flight.orientation
            speed = requestedSpeed
        end
        if velocity then velocity.VectorVelocity = move * speed end
        local forward = Vector3.new(camera.CFrame.LookVector.X, 0, camera.CFrame.LookVector.Z)
        if orientation and forward.Magnitude > 0.01 then orientation.CFrame = CFrame.lookAt(Vector3.zero, forward) end
    end
    function powers.mode()
        if bridge.damageBlocked then return "M1 gốc · cần adapter cho HP riêng của game" end
        if powers.batchAvailable() then
            return bridge.kit:GetAttribute("SupportsInstantKill") == true and "One-hit / farm theo cụm đã khả dụng"
                or "Farm theo cụm đã khả dụng"
        end
        return powers.available() and "M1 xa + aura đã khả dụng" or "Đang dùng M1 và skill gốc của game"
    end
    function powers.cleanup()
        powers.stopFlight()
        powers.resetBridge()
        if bridge.connection then bridge.connection:Disconnect(); bridge.connection = nil end
        ContextActionService:UnbindAction("SonicPVERangedM1")
        ContextActionService:UnbindAction("SonicPVEPowers")
    end
    ContextActionService:BindActionAtPriority("SonicPVERangedM1", function(_, inputState)
        if not alive or settings.combatMode ~= "M1 tầm xa" or not powers.combatAvailable() or UserInputService:GetFocusedTextBox() then return Enum.ContextActionResult.Pass end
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
            elseif input.KeyCode == Enum.KeyCode.R then settings.combatMode = "Kill aura"; settings.enabled = not settings.enabled; refreshControls()
            elseif input.KeyCode == Enum.KeyCode.G then powers.pull()
            elseif input.KeyCode == Enum.KeyCode.T then powers.blink() end
        end
        return Enum.ContextActionResult.Sink
    end, false, Enum.ContextActionPriority.High.Value + 100,
        Enum.KeyCode.F, Enum.KeyCode.R, Enum.KeyCode.G, Enum.KeyCode.T)
end

-- Card/replay schemas were read from Shared.Network.PVERun and the game's
-- Augments/RunController. No paid reroll or purchase request is issued here.
do
    local cache = { snapshot = nil, offer = nil, summary = nil, decision = nil, held = nil }
    local packetModule, subscriptions = nil, {}
    local offerKey, pickRequest, replayRequest, currentRun
    local nextPickAt = 0
    local function finite(value)
        return type(value) == "number" and value == value and math.abs(value) < math.huge
    end
    local function disconnectPackets()
        for _, entry in ipairs(subscriptions) do
            if type(entry.packet.getListeners) == "function" then
                local listeners = entry.packet.getListeners()
                local index = table.find(listeners, entry.callback)
                if index then table.remove(listeners, index) end
            elseif type(entry.connection) == "function" then pcall(entry.connection)
            elseif entry.connection and type(entry.connection.Disconnect) == "function" then entry.connection:Disconnect() end
        end
        table.clear(subscriptions)
    end
    local function subscribe(packet, callback)
        if not packet or type(packet.listen) ~= "function" then return end
        local wrapped = function(value) if alive and type(value) == "table" then callback(value) end end
        local connection = packet.listen(wrapped)
        table.insert(subscriptions, { packet = packet, callback = wrapped, connection = connection })
    end
    local function attach()
        if not modules.PVERun or packetModule == modules.PVERun then return end
        disconnectPackets()
        packetModule = modules.PVERun
        subscribe(packetModule.Snapshot, function(value)
            if cache.snapshot and cache.snapshot.runId ~= value.runId then
                cache.offer, cache.decision = nil, nil
                if cache.summary and cache.summary.runId ~= value.runId then cache.summary = nil end
            end
            cache.snapshot = value
        end)
        subscribe(packetModule.RunSummary, function(value) cache.summary = value end)
        subscribe(packetModule.DecisionState, function(value) cache.decision = value end)
        subscribe(packetModule.AugmentOffer, function(value) cache.offer = value end)
        subscribe(packetModule.AugmentRerolled, function(value)
            if cache.offer and cache.offer.offerId == value.offerId then
                cache.offer = table.clone(cache.offer)
                cache.offer.cards, cache.offer.tier = value.cards, value.tier
            end
        end)
        subscribe(packetModule.AugmentState, function(value)
            if value.userId == player.UserId then cache.held = value.held end
        end)
        subscribe(packetModule.AugmentHealed, function(value)
            if cache.offer and cache.offer.offerId == value.offerId then cache.offer = nil end
        end)
        subscribe(packetModule.AugmentRejected, function(value)
            if pickRequest and pickRequest.offerId == value.offerId then
                if value.code == "NoOffer" or value.code == "StaleOffer" or value.code == "Expired" then
                    cache.offer = nil
                    pickRequest.closed = true
                else
                    nextPickAt = os.clock() + (value.code == "RateLimited" and 1.5 or 0.5)
                    pickRequest.sent = false
                end
                automation.cardStatus = "Lượt chọn chưa được nhận: " .. tostring(value.code)
            end
        end)
    end
    local function readStore()
        local run = modules.Run
        if run and run.Store and type(run.Store.GetState) == "function" then
            local ok, state = pcall(function() return run.Store:GetState() end)
            if ok and type(state) == "table" then return state end
        end
        return nil
    end
    local gemKeys = { GemBonus = true, GemsBonus = true, GemRewardBonus = true,
        ExtraGems = true, RewardGems = true, GemRewards = true, GemsReward = true,
        GemMultiplier = "multiplier", GemsMultiplier = "multiplier",
        GemRewardMultiplier = "multiplier", GemDropMultiplier = "multiplier" }
    function automation.isGemReward(definition)
        if type(definition) ~= "table" then return false end
        for _, data in ipairs({ definition, definition.Stats or {}, definition.Params or {}, definition.Rewards or {} }) do
            for key, kind in pairs(gemKeys) do
                local value = tonumber(data[key])
                if finite(value) and value > (kind == "multiplier" and 1 or 0) then return true end
            end
        end
        if type(definition.Rewards) == "table" and type(definition.Rewards.Gems) == "number"
            and definition.Rewards.Gems > 0 then return true end
        local text = string.lower(table.concat({ tostring(definition.Id or ""), tostring(definition.Name or ""),
            tostring(definition.Description or "") }, " "))
        if not text:find("gem", 1, true) then return false end
        for _, negative in ipairs({ "cost", "spend", "consume", "lose", "pay", "purchase" }) do
            if text:find(negative, 1, true) then return false end
        end
        for _, positive in ipairs({ "bonus", "extra", "reward", "more", "increase", "boost", "gain", "earn", "+" }) do
            if text:find(positive, 1, true) then return true end
        end
        return false
    end
    local effectScore = { Culling = 45, ChainExorcism = 65, ExorcistsRhythm = 55,
        CursedEcho = 65, CursedFinisher = 45, Momentum = 35, Adrenaline = 35, LimitBreak = 60 }
    function automation.scoreCard(definition)
        local stats = type(definition.Stats) == "table" and definition.Stats or {}
        local function number(key) local value = tonumber(stats[key]); return finite(value) and value or 0 end
        local score = number("Damage") * 1000 + number("M1Speed") * 1200 + number("AbilityHaste") * 4
            + math.max(0, number("DamageFactor") - 1) * 1000 + math.max(0, -number("Cooldown")) * 500
        score += effectScore[definition.Id] or 0
        score += ({ Silver = 0, Gold = 4, Prismatic = 8 })[definition.Tier] or 0
        if recovering then score += math.max(0, number("Recover")) * 100 end
        return score
    end
    function automation.chooseCard(offer)
        if type(offer) ~= "table" or type(offer.cards) ~= "table" then return nil end
        local best
        for index, card in ipairs(offer.cards) do
            if type(card) ~= "table" or type(card.id) ~= "string" then continue end
            local definition
            if modules.AugmentData and type(modules.AugmentData.Resolve) == "function" then
                local ok, value = pcall(modules.AugmentData.Resolve, card.id)
                if ok and type(value) == "table" then definition = value end
            end
            definition = definition or { Id = card.id, Name = card.id }
            local gem = automation.isGemReward(definition)
            local score = automation.scoreCard(definition) + (settings.preferGems and gem and 1000000 or 0)
            if not best or score > best.score then
                best = { index = index, id = card.id, name = definition.Name or card.id, score = score, gem = gem }
            end
        end
        return best
    end
    local function getOfferKey(offer, runId)
        local ids = {}
        for _, card in ipairs(offer.cards or {}) do table.insert(ids, tostring(card.id) .. ":" .. tostring(card.stacks)) end
        return table.concat({ tostring(runId), tostring(offer.offerId), tostring(offer.pickNumber),
            tostring(offer.endsAt), table.concat(ids, ",") }, "|")
    end
    local function selectCard(now, offer, state, runId)
        if not settings.autoCards or type(offer) ~= "table" or not finite(offer.endsAt)
            or Workspace:GetServerTimeNow() >= offer.endsAt or not finite(offer.offerId) then return end
        local key = getOfferKey(offer, runId)
        if key ~= offerKey then offerKey, pickRequest, nextPickAt = key, nil, now + 0.25 end
        if now < nextPickAt or (pickRequest and (pickRequest.closed or pickRequest.attempts >= 4)) then return end
        if state and (state.augmentPending or state.augmentRerolling or state.augmentOfferHidden
            or (state.augmentReroll and state.augmentReroll.purchasing)) then return end
        if pickRequest and pickRequest.sent then return end
        local choice = automation.chooseCard(offer)
        if not choice then return end
        pickRequest = pickRequest or { offerId = offer.offerId, attempts = 0 }
        nextPickAt = now + 0.5
        local ok, sent = pcall(function()
            if state and type(state.sendAugmentPick) == "function" then
                state.sendAugmentPick(choice.index)
                local nextState = readStore()
                return nextState and nextState.augmentPending == choice.index
            elseif not state and modules.PVERun and modules.PVERun.AugmentPick then
                modules.PVERun.AugmentPick.send({ offerId = offer.offerId, index = choice.index })
                return true
            end
            return false
        end)
        if ok and sent then
            pickRequest.attempts += 1
            pickRequest.sent = true
            pickRequest.id = choice.id
            automation.cardStatus = "Đã gửi chọn " .. choice.name .. (choice.gem and " · tăng gem" or " · ưu tiên DPS, không có card tăng gem")
        elseif not ok then notice("automation", tostring(sent):sub(1, 160)) end
    end
    function automation.isWin(summary)
        if type(summary) ~= "table" then return false end
        if summary.cleared ~= nil then return summary.cleared == true end
        return ({ Completed = true, Victory = true, Win = true, Won = true, Cleared = true, Success = true })[summary.outcome] == true
    end
    function automation.isFinished(summary)
        if type(summary) ~= "table" then return false end
        return type(summary.cleared) == "boolean" or ({ Completed = true, Failed = true,
            Victory = true, Win = true, Won = true, Cleared = true, Success = true,
            Defeat = true, Loss = true, Lost = true })[summary.outcome] == true
    end

    function automation.step(now)
        attach()
        local state = readStore()
        local snapshot = state and state.snapshot or cache.snapshot
        if type(snapshot) ~= "table" then snapshot = cache.snapshot end
        if snapshot and snapshot.runId ~= currentRun then
            currentRun = snapshot.runId
            offerKey, pickRequest, replayRequest = nil, nil, nil
            if cache.summary and cache.summary.runId ~= currentRun then cache.summary = nil end
            automation.replayStatus = nil
            resetTeleport()
            currentTarget = nil
        end
        local offer = state and state.augmentOffer or cache.offer
        if state and state.augmentOffer == false then offer = nil end
        local summary = state and state.summary or cache.summary
        if type(summary) ~= "table" then summary = cache.summary end
        local decision = state and state.decision or cache.decision
        if type(decision) ~= "table" then decision = cache.decision end
        automation.paused = false
        if type(offer) == "table" and finite(offer.endsAt) and Workspace:GetServerTimeNow() < offer.endsAt then
            automation.paused = "Đang chọn card"
            selectCard(now, offer, state, currentRun)
            if pickRequest and pickRequest.sent then automation.paused = false end
        end
        if snapshot and ({ Completed = true, Failed = true, Returning = true, Closed = true })[snapshot.lifecycle] then
            automation.paused = "Vòng chơi đã kết thúc"
        end
        local wave = snapshot and string.format("Wave %s / %s", tostring(snapshot.waveIndex or "?"), tostring(snapshot.waveTotal or "?"))
            or "Đang chờ dữ liệu vòng chơi"
        automation.status = wave .. (automation.replayStatus and "\n" .. automation.replayStatus or "")
    end
    function automation.cleanup() disconnectPackets(); packetModule = nil end
end

-- Read-only values extracted from the supplied place, not executable module imports.
local uiCardData={["absolutezero"]={["Id"]="AbsoluteZero",["Name"]="Absolute Zero",["Tier"]="Prismatic",["Stats"]={}},["acceleratingsorcery"]={["Id"]="AcceleratingSorcery",["Name"]="Accelerating Sorcery",["Tier"]="Prismatic",["Stats"]={}},["adaptivecleave"]={["Id"]="AdaptiveCleave",["Name"]="Adaptive Cleave",["Tier"]="Prismatic",["Stats"]={}},["adrenaline"]={["Id"]="Adrenaline",["Name"]="Adrenaline",["Tier"]="Gold",["Stats"]={["Damage"]=0.2}},["afterglow"]={["Id"]="Afterglow",["Name"]="Afterglow",["Tier"]="Silver",["Stats"]={}},["afterimage"]={["Id"]="Afterimage",["Name"]="Afterimage",["Tier"]="Prismatic",["Stats"]={["Damage"]=6.0}},["audienceparticipation"]={["Id"]="AudienceParticipation",["Name"]="Audience Participation",["Tier"]="Gold",["Stats"]={}},["avalanche"]={["Id"]="Avalanche",["Name"]="Avalanche",["Tier"]="Prismatic",["Stats"]={}},["awakeningrush"]={["Id"]="AwakeningRush",["Name"]="Awakening Rush",["Tier"]="Silver",["Stats"]={}},["birdstrike"]={["Id"]="BirdStrike",["Name"]="Bird Strike",["Tier"]="Gold",["Stats"]={}},["blacksparkrhythm"]={["Id"]="BlackSparkRhythm",["Name"]="Black Spark Rhythm",["Tier"]="Prismatic",["Stats"]={["Damage"]=-0.15}},["bloodmanipulation"]={["Id"]="BloodManipulation",["Name"]="Blood Manipulation",["Tier"]="Prismatic",["Stats"]={}},["blueknightswill"]={["Id"]="BlueKnightsWill",["Name"]="Blue Knight's Will",["Tier"]="Prismatic",["Stats"]={["Damage"]=3.0}},["boogiewoogie"]={["Id"]="BoogieWoogie",["Name"]="Boogie Woogie",["Tier"]="Prismatic",["Stats"]={}},["breathingroom"]={["Id"]="BreathingRoom",["Name"]="Breathing Room",["Tier"]="Silver",["Stats"]={}},["brood"]={["Id"]="Brood",["Name"]="Brood",["Tier"]="Prismatic",["Stats"]={["Damage"]=3.0}},["chaindraw"]={["Id"]="ChainDraw",["Name"]="Chain Draw",["Tier"]="Prismatic",["Stats"]={}},["chainexorcism"]={["Id"]="ChainExorcism",["Name"]="Chain Exorcism",["Tier"]="Prismatic",["Stats"]={}},["chipaway"]={["Id"]="ChipAway",["Name"]="Chip Away",["Tier"]="Silver",["Stats"]={}},["cleanexorcism"]={["Id"]="CleanExorcism",["Name"]="Clean Exorcism",["Tier"]="Silver",["Stats"]={}},["closequarters"]={["Id"]="CloseQuarters",["Name"]="Close Quarters",["Tier"]="Silver",["Stats"]={}},["collisioncourse"]={["Id"]="CollisionCourse",["Name"]="Collision Course",["Tier"]="Gold",["Stats"]={["Damage"]=6.0}},["comettail"]={["Id"]="CometTail",["Name"]="Comet Tail",["Tier"]="Prismatic",["Stats"]={["Damage"]=6.0}},["contractkiller"]={["Id"]="ContractKiller",["Name"]="Contract Killer",["Tier"]="Prismatic",["Stats"]={}},["copy"]={["Id"]="Copy",["Name"]="Copy",["Tier"]="Gold",["Stats"]={["Damage"]=10.0}},["cornered"]={["Id"]="Cornered",["Name"]="Cornered",["Tier"]="Gold",["Stats"]={["Damage"]=10.0}},["culling"]={["Id"]="Culling",["Name"]="Culling",["Tier"]="Gold",["Stats"]={}},["cursemanipulation"]={["Id"]="CurseManipulation",["Name"]="Curse Manipulation",["Tier"]="Gold",["Stats"]={}},["curseswarm"]={["Id"]="CurseSwarm",["Name"]="Curse Swarm",["Tier"]="Prismatic",["Stats"]={["Damage"]=0.75}},["cursedclothesline"]={["Id"]="CursedClothesline",["Name"]="Cursed Clothesline",["Tier"]="Gold",["Stats"]={["Damage"]=1.0}},["cursedcorpse"]={["Id"]="CursedCorpse",["Name"]="Cursed Corpse",["Tier"]="Prismatic",["Stats"]={}},["cursedecho"]={["Id"]="CursedEcho",["Name"]="Cursed Echo",["Tier"]="Prismatic",["Stats"]={}},["cursedfinisher"]={["Id"]="CursedFinisher",["Name"]="Cursed Finisher",["Tier"]="Gold",["Stats"]={["Damage"]=6.0}},["cursedfireworks"]={["Id"]="CursedFireworks",["Name"]="Cursed Fireworks",["Tier"]="Silver",["Stats"]={["Damage"]=2.0}},["cursedfootprints"]={["Id"]="CursedFootprints",["Name"]="Cursed Footprints",["Tier"]="Gold",["Stats"]={["Damage"]=8.0}},["cursedkindling"]={["Id"]="CursedKindling",["Name"]="Cursed Kindling",["Tier"]="Prismatic",["Stats"]={}},["cursedspeechblastaway"]={["Id"]="CursedSpeechBlastAway",["Name"]="Cursed Speech: Blast Away",["Tier"]="Prismatic",["Stats"]={}},["cursedsplash"]={["Id"]="CursedSplash",["Name"]="Cursed Splash",["Tier"]="Silver",["Stats"]={}},["cursedtoolcache"]={["Id"]="CursedToolCache",["Name"]="Cursed Tool Cache",["Tier"]="Silver",["Stats"]={}},["cursedwake"]={["Id"]="CursedWake",["Name"]="Cursed Wake",["Tier"]="Prismatic",["Stats"]={["Damage"]=6.0}},["cursedwombdeathpainting"]={["Id"]="CursedWomb",["Name"]="Cursed Womb: Death Painting",["Tier"]="Prismatic",["Stats"]={}},["daggerfan"]={["Id"]="DaggerFan",["Name"]="Dagger Fan",["Tier"]="Gold",["Stats"]={}},["deathpenalty"]={["Id"]="DeathPenalty",["Name"]="Death Penalty",["Tier"]="Prismatic",["Stats"]={}},["decoypuppet"]={["Id"]="DecoyPuppet",["Name"]="Decoy Puppet",["Tier"]="Prismatic",["Stats"]={}},["divergentfist"]={["Id"]="DivergentFist",["Name"]="Divergent Fist",["Tier"]="Gold",["Stats"]={}},["divinegeneral"]={["Id"]="DivineGeneral",["Name"]="Divine General",["Tier"]="Prismatic",["Stats"]={}},["domainamplifier"]={["Id"]="DomainAmplifier",["Name"]="Domain Amplifier",["Tier"]="Prismatic",["Stats"]={}},["dontmove"]={["Id"]="DontMove",["Name"]="Don't Move",["Tier"]="Gold",["Stats"]={}},["drills"]={["Id"]="Drills",["Name"]="Drills",["Tier"]="Silver",["Stats"]={["AbilityHaste"]=15.0}},["emberfeast"]={["Id"]="EmberFeast",["Name"]="Ember Feast",["Tier"]="Silver",["Stats"]={}},["encore"]={["Id"]="Encore",["Name"]="Encore",["Tier"]="Gold",["Stats"]={}},["escort"]={["Id"]="Escort",["Name"]="Escort",["Tier"]="Silver",["Stats"]={}},["exorcistsrhythm"]={["Id"]="ExorcistsRhythm",["Name"]="Exorcist's Rhythm",["Tier"]="Gold",["Stats"]={}},["extendedsentence"]={["Id"]="ExtendedSentence",["Name"]="Extended Sentence",["Tier"]="Prismatic",["Stats"]={}},["fasterstrikes"]={["Id"]="FasterStrikes",["Name"]="Faster Strikes",["Tier"]="Silver",["Stats"]={["M1Speed"]=0.08}},["finishingblow"]={["Id"]="FinishingBlow",["Name"]="Finishing Blow",["Tier"]="Silver",["Stats"]={}},["flashstep"]={["Id"]="FlashStep",["Name"]="Flash Step",["Tier"]="Silver",["Stats"]={}},["formation"]={["Id"]="Formation",["Name"]="Formation",["Tier"]="Silver",["Stats"]={["Damage"]=0.06}},["fortifiedbody"]={["Id"]="FortifiedBody",["Name"]="Fortified Body",["Tier"]="Silver",["Stats"]={}},["grade4pride"]={["Id"]="Grade4Pride",["Name"]="Grade 4 Pride",["Tier"]="Silver",["Stats"]={}},["gradepromotion"]={["Id"]="GradePromotion",["Name"]="Grade Promotion",["Tier"]="Silver",["Stats"]={["Damage"]=0.25}},["grandentrance"]={["Id"]="GrandEntrance",["Name"]="Grand Entrance",["Tier"]="Gold",["Stats"]={["Damage"]=12.0}},["gravitywell"]={["Id"]="GravityWell",["Name"]="Gravity Well",["Tier"]="Prismatic",["Stats"]={}},["hairpin"]={["Id"]="Hairpin",["Name"]="Hairpin",["Tier"]="Gold",["Stats"]={["Damage"]=6.0}},["hardwork"]={["Id"]="HardWork",["Name"]="Hard Work",["Tier"]="Prismatic",["Stats"]={}},["heavyweight"]={["Id"]="Heavyweight",["Name"]="Heavyweight",["Tier"]="Silver",["Stats"]={}},["hive"]={["Id"]="Hive",["Name"]="Hive",["Tier"]="Prismatic",["Stats"]={["Damage"]=2.0}},["hollowtechnique"]={["Id"]="HollowTechnique",["Name"]="Hollow Technique",["Tier"]="Prismatic",["Stats"]={["Damage"]=14.0}},["hungryworm"]={["Id"]="HungryWorm",["Name"]="Hungry Worm",["Tier"]="Prismatic",["Stats"]={["Damage"]=0.2}},["hypeman"]={["Id"]="HypeMan",["Name"]="Hype Man",["Tier"]="Gold",["Stats"]={["Damage"]=0.15}},["idledeathgamble"]={["Id"]="IdleDeathGamble",["Name"]="Idle Death Gamble",["Tier"]="Prismatic",["Stats"]={}},["idletransfiguration"]={["Id"]="IdleTransfiguration",["Name"]="Idle Transfiguration",["Tier"]="Gold",["Stats"]={}},["inthezone"]={["Id"]="InTheZone",["Name"]="In The Zone",["Tier"]="Prismatic",["Stats"]={}},["infinitedistance"]={["Id"]="InfiniteDistance",["Name"]="Infinite Distance",["Tier"]="Prismatic",["Stats"]={}},["juggernaut"]={["Id"]="Juggernaut",["Name"]="Juggernaut",["Tier"]="Gold",["Stats"]={["Damage"]=3.0}},["kenjakusexperiment"]={["Id"]="KenjakusExperiment",["Name"]="Kenjaku's Experiment",["Tier"]="Prismatic",["Stats"]={["Damage"]=0.2,["AbilityHaste"]=25.0}},["kineticharvest"]={["Id"]="KineticHarvest",["Name"]="Kinetic Harvest",["Tier"]="Gold",["Stats"]={}},["laststandveil"]={["Id"]="LastStandVeil",["Name"]="Last Stand Veil",["Tier"]="Prismatic",["Stats"]={}},["lifeline"]={["Id"]="Lifeline",["Name"]="Lifeline",["Tier"]="Gold",["Stats"]={}},["liftoff"]={["Id"]="Liftoff",["Name"]="Liftoff",["Tier"]="Gold",["Stats"]={["Damage"]=5.0}},["limitbreak"]={["Id"]="LimitBreak",["Name"]="Limit Break",["Tier"]="Prismatic",["Stats"]={["Damage"]=0.2,["AbilityHaste"]=17.0}},["lingeringcuts"]={["Id"]="LingeringCuts",["Name"]="Lingering Cuts",["Tier"]="Gold",["Stats"]={}},["littlebrother"]={["Id"]="LittleBrother",["Name"]="Little Brother",["Tier"]="Gold",["Stats"]={}},["livingvolcano"]={["Id"]="LivingVolcano",["Name"]="Living Volcano",["Tier"]="Gold",["Stats"]={}},["longshot"]={["Id"]="LongShot",["Name"]="Long Shot",["Tier"]="Silver",["Stats"]={}},["luckydrops"]={["Id"]="LuckyDrops",["Name"]="Lucky Drops",["Tier"]="Gold",["Stats"]={}},["mahoragaswheel"]={["Id"]="MahoragasWheel",["Name"]="Mahoraga's Wheel",["Tier"]="Prismatic",["Stats"]={}},["maximumoutputred"]={["Id"]="MaximumOutputRed",["Name"]="Maximum Output: Red",["Tier"]="Gold",["Stats"]={}},["mimicry"]={["Id"]="Mimicry",["Name"]="Mimicry",["Tier"]="Gold",["Stats"]={}},["momentum"]={["Id"]="Momentum",["Name"]="Momentum",["Tier"]="Gold",["Stats"]={}},["mybestfriend"]={["Id"]="MyBestFriend",["Name"]="My Best Friend",["Tier"]="Gold",["Stats"]={}},["mythicalbeastamber"]={["Id"]="MythicalBeastAmber",["Name"]="Mythical Beast Amber",["Tier"]="Prismatic",["Stats"]={}},["negativeenergy"]={["Id"]="NegativeEnergy",["Name"]="Negative Energy",["Tier"]="Prismatic",["Stats"]={}},["nodefense"]={["Id"]="NoDefence",["Name"]="No Defense",["Tier"]="Prismatic",["Stats"]={["Damage"]=0.2,["AbilityHaste"]=33.0}},["numbingstrike"]={["Id"]="NumbingStrike",["Name"]="Numbing Strike",["Tier"]="Silver",["Stats"]={}},["objectionsustained"]={["Id"]="ObjectionSustained",["Name"]="Objection Sustained",["Tier"]="Gold",["Stats"]={}},["kelp"]={["Id"]="OnigiriKelp",["Name"]="Kelp",["Tier"]="Silver",["Stats"]={}},["salmon"]={["Id"]="OnigiriSalmon",["Name"]="Salmon",["Tier"]="Silver",["Stats"]={}},["tunamayo"]={["Id"]="OnigiriTunaMayo",["Name"]="Tuna Mayo",["Tier"]="Silver",["Stats"]={}},["openingstrike"]={["Id"]="OpeningStrike",["Name"]="Opening Strike",["Tier"]="Silver",["Stats"]={}},["outflowburst"]={["Id"]="OutflowBurst",["Name"]="Outflow Burst",["Tier"]="Silver",["Stats"]={["Damage"]=6.0}},["overdrive"]={["Id"]="Overdrive",["Name"]="Overdrive",["Tier"]="Prismatic",["Stats"]={}},["overflow"]={["Id"]="Overflow",["Name"]="Overflow",["Tier"]="Gold",["Stats"]={}},["overtime"]={["Id"]="Overtime",["Name"]="Overtime",["Tier"]="Gold",["Stats"]={}},["packinstinct"]={["Id"]="PackInstinct",["Name"]="Pack Instinct",["Tier"]="Gold",["Stats"]={}},["pinball"]={["Id"]="Pinball",["Name"]="Pinball",["Tier"]="Gold",["Stats"]={["Damage"]=5.0}},["possession"]={["Id"]="Possession",["Name"]="Possession",["Tier"]="Prismatic",["Stats"]={["Damage"]=0.3}},["prisonrealm"]={["Id"]="PrisonRealm",["Name"]="Prison Realm",["Tier"]="Prismatic",["Stats"]={["Damage"]=0.25}},["quickhands"]={["Id"]="QuickHands",["Name"]="Quick Hands",["Tier"]="Silver",["Stats"]={["AbilityHaste"]=8.0}},["ratiotechnique"]={["Id"]="RatioTechnique",["Name"]="Ratio Technique",["Tier"]="Prismatic",["Stats"]={}},["recklessoutput"]={["Id"]="RecklessOutput",["Name"]="Reckless Output",["Tier"]="Silver",["Stats"]={["Damage"]=0.18}},["redretaliation"]={["Id"]="RedRetaliation",["Name"]="Red Retaliation",["Tier"]="Gold",["Stats"]={}},["redricochet"]={["Id"]="RedRicochet",["Name"]="Red Ricochet",["Tier"]="Prismatic",["Stats"]={["Damage"]=6.0}},["relentless"]={["Id"]="Relentless",["Name"]="Relentless",["Tier"]="Gold",["Stats"]={}},["resolve"]={["Id"]="Resolve",["Name"]="Resolve",["Tier"]="Silver",["Stats"]={}},["resonance"]={["Id"]="Resonance",["Name"]="Resonance",["Tier"]="Gold",["Stats"]={["Damage"]=8.0}},["revealingoneshand"]={["Id"]="RevealingOnesHand",["Name"]="Revealing One's Hand",["Tier"]="Prismatic",["Stats"]={}},["reverseoutput"]={["Id"]="ReverseOutput",["Name"]="Reverse Output",["Tier"]="Prismatic",["Stats"]={}},["reversereflex"]={["Id"]="ReverseReflex",["Name"]="Reverse Reflex",["Tier"]="Gold",["Stats"]={}},["reverserhythm"]={["Id"]="ReverseRhythm",["Name"]="Reverse Rhythm",["Tier"]="Gold",["Stats"]={}},["ruleaddition"]={["Id"]="RuleAddition",["Name"]="Rule Addition",["Tier"]="Silver",["Stats"]={}},["runninggag"]={["Id"]="RunningGag",["Name"]="Running Gag",["Tier"]="Prismatic",["Stats"]={}},["rupture"]={["Id"]="Rupture",["Name"]="Rupture",["Tier"]="Gold",["Stats"]={}},["sacrificerite"]={["Id"]="SacrificeRite",["Name"]="Sacrifice Rite",["Tier"]="Prismatic",["Stats"]={}},["scatter"]={["Id"]="Scatter",["Name"]="Scatter",["Tier"]="Silver",["Stats"]={}},["scavenger"]={["Id"]="Scavenger",["Name"]="Scavenger",["Tier"]="Silver",["Stats"]={}},["sealedobject"]={["Id"]="SealedObject",["Name"]="Sealed Object",["Tier"]="Silver",["Stats"]={}},["secondchance"]={["Id"]="SecondChance",["Name"]="Second Chance",["Tier"]="Prismatic",["Stats"]={}},["secondwind"]={["Id"]="SecondWind",["Name"]="Second Wind",["Tier"]="Silver",["Stats"]={["Recover"]=1.0}},["sharpenedtechnique"]={["Id"]="SharpenedTechnique",["Name"]="Sharpened Technique",["Tier"]="Silver",["Stats"]={["Damage"]=0.08}},["shatterpoint"]={["Id"]="Shatterpoint",["Name"]="Shatterpoint",["Tier"]="Prismatic",["Stats"]={}},["shorttemper"]={["Id"]="ShortTemper",["Name"]="Short Temper",["Tier"]="Prismatic",["Stats"]={}},["shrinequake"]={["Id"]="ShrineQuake",["Name"]="Shrine Quake",["Tier"]="Prismatic",["Stats"]={["Damage"]=6.0}},["simpledomain"]={["Id"]="SimpleDomain",["Name"]="Simple Domain",["Tier"]="Silver",["Stats"]={}},["soulcleave"]={["Id"]="SoulCleave",["Name"]="Soul Cleave",["Tier"]="Prismatic",["Stats"]={["Damage"]=6.0}},["spreadingweb"]={["Id"]="SpreadingWeb",["Name"]="Spreading Web",["Tier"]="Prismatic",["Stats"]={}},["strawdoll"]={["Id"]="StrawDoll",["Name"]="Straw Doll",["Tier"]="Gold",["Stats"]={}},["strike"]={["Id"]="Strike",["Name"]="Strike!",["Tier"]="Gold",["Stats"]={["Damage"]=6.0}},["supernova"]={["Id"]="Supernova",["Name"]="Supernova",["Tier"]="Prismatic",["Stats"]={["Damage"]=4.0}},["swallowedfinger"]={["Id"]="SwallowedFinger",["Name"]="Swallowed Finger",["Tier"]="Prismatic",["Stats"]={}},["swiftstep"]={["Id"]="SwiftStep",["Name"]="Swift Step",["Tier"]="Silver",["Stats"]={}},["tailwind"]={["Id"]="Tailwind",["Name"]="Tailwind",["Tier"]="Silver",["Stats"]={}},["techniquerelay"]={["Id"]="TechniqueRelay",["Name"]="Technique Relay",["Tier"]="Gold",["Stats"]={}},["thehonoredone"]={["Id"]="TheHonoredOne",["Name"]="The Honored One",["Tier"]="Prismatic",["Stats"]={["Damage"]=0.5}},["thundertoll"]={["Id"]="ThunderToll",["Name"]="Thunder Toll",["Tier"]="Prismatic",["Stats"]={}},["tooslow"]={["Id"]="TooSlow",["Name"]="Too Slow",["Tier"]="Silver",["Stats"]={}},["toughcrowd"]={["Id"]="ToughCrowd",["Name"]="Tough Crowd",["Tier"]="Prismatic",["Stats"]={["Damage"]=-0.25}},["twentyfingers"]={["Id"]="TwentyFingers",["Name"]="Twenty Fingers",["Tier"]="Prismatic",["Stats"]={}},["twinslice"]={["Id"]="TwinSlice",["Name"]="Twin Slice",["Tier"]="Gold",["Stats"]={}},["ultimatemechamaru"]={["Id"]="UltimateMechamaru",["Name"]="Ultimate Mechamaru",["Tier"]="Gold",["Stats"]={}},["unbrokencircle"]={["Id"]="UnbrokenCircle",["Name"]="Unbroken Circle",["Tier"]="Prismatic",["Stats"]={}},["underdog"]={["Id"]="Underdog",["Name"]="Underdog",["Tier"]="Gold",["Stats"]={}},["useless"]={["Id"]="Useless",["Name"]="Useless...",["Tier"]="Prismatic",["Stats"]={["Damage"]=0.4,["AbilityHaste"]=33.0}},["vampirictechnique"]={["Id"]="VampiricTechnique",["Name"]="Vampiric Technique",["Tier"]="Gold",["Stats"]={}},["vectorlines"]={["Id"]="VectorLines",["Name"]="Vector Lines",["Tier"]="Prismatic",["Stats"]={}},["vowofexposure"]={["Id"]="VowOfExposure",["Name"]="Vow of Exposure",["Tier"]="Gold",["Stats"]={["Damage"]=0.35}},["vowofhaste"]={["Id"]="VowOfHaste",["Name"]="Vow of Haste",["Tier"]="Gold",["Stats"]={["AbilityHaste"]=33.0}},["vowofsacrifice"]={["Id"]="VowOfSacrifice",["Name"]="Vow of Sacrifice",["Tier"]="Prismatic",["Stats"]={["Damage"]=0.3}},["vowofsolitude"]={["Id"]="VowOfSolitude",["Name"]="Vow of Solitude",["Tier"]="Prismatic",["Stats"]={}},["wildfire"]={["Id"]="Wildfire",["Name"]="Wildfire",["Tier"]="Prismatic",["Stats"]={}}}
-- Skill aliases from every available character folder; no executable imports.
local uiSkillData={["testability"]={["Range"]=39.0,["Cooldown"]=0.0,["Agent"]="BaseCombat",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["voidvfxtest"]={["Range"]=39.0,["Cooldown"]=0.0,["Agent"]="BaseCombat",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["aircombo"]={["Damage"]=5.0,["Range"]=90.0,["Cooldown"]=20.0,["Agent"]="BaseCombat",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["aircounter"]={["Damage"]=5.0,["Range"]=90.0,["Cooldown"]=20.0,["Agent"]="BaseCombat",["IsCounter"]=true,["IsHeal"]=false,["IsDomain"]=false},["cyberpsychosis"]={["Radius"]=30.0,["Range"]=70.0,["Cooldown"]=25.0,["CastLength"]=2.2167,["Agent"]="Capri",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["cyberwaremalfunction"]={["Damage"]=20.0,["Cooldown"]=12.0,["CastLength"]=1.1667,["Agent"]="Capri",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["flatline"]={["Damage"]=40.0,["Range"]=90.0,["Cooldown"]=28.0,["CastLength"]=0.6167,["Agent"]="Capri",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["gridlock"]={["Cooldown"]=60.0,["Agent"]="Capri",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["beyondlight"]={["Cooldown"]=25.0,["CastLength"]=3.0333,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["daburacombo"]={["Cooldown"]=22.0,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["lightspeedcombo"]={["Cooldown"]=22.0,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["otherworldbetweendarknessandlight"]={["Cooldown"]=65.0,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["daburadomain"]={["Cooldown"]=65.0,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["daburatechniquereversal"]={["Damage"]=12.0,["Radius"]=20.0,["Cooldown"]=24.0,["CastLength"]=4.0667,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["techniquereversal"]={["Damage"]=12.0,["Radius"]=20.0,["Cooldown"]=24.0,["CastLength"]=4.0667,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["killingintent"]={["MaxChargeTime"]=1.5,["MinChargeTime"]=0.4,["Cooldown"]=14.0,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["lightspeedkick"]={["Cooldown"]=25.0,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["lightspeed"]={["Cooldown"]=20.0,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["limitbreaker"]={["Cooldown"]=20.0,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["superblackhole"]={["Range"]=12.0,["HoldTime"]=0.03,["Cooldown"]=32.0,["CastLength"]=7.5,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["esobloodrain"]={["Damage"]=8.0,["Radius"]=5.0,["Range"]=80.0,["Cooldown"]=0.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["bloodrain"]={["Damage"]=8.0,["Radius"]=5.0,["Range"]=80.0,["Cooldown"]=0.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["esodecay"]={["Range"]=45.0,["HoldTime"]=1.38,["Cooldown"]=16.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["decay"]={["Range"]=45.0,["HoldTime"]=1.38,["Cooldown"]=16.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["esohuntingblood"]={["Damage"]=5.0,["Range"]=55.0,["Cooldown"]=11.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["huntingblood"]={["Damage"]=5.0,["Range"]=55.0,["Cooldown"]=11.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["esoneedlevolley"]={["Damage"]=1.0,["Cooldown"]=7.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["needlevolley"]={["Damage"]=1.0,["Cooldown"]=7.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["esorotshot"]={["Damage"]=10.0,["ChargeTime"]=0.483,["Cooldown"]=7.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["rotshot"]={["Damage"]=10.0,["ChargeTime"]=0.483,["Cooldown"]=7.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["tendrilbarrage"]={["Damage"]=16.0,["Radius"]=12.0,["Range"]=85.0,["HoldTime"]=0.5,["Cooldown"]=20.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["esotendrilbarrage"]={["Damage"]=16.0,["Radius"]=12.0,["Range"]=85.0,["HoldTime"]=0.5,["Cooldown"]=20.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["esowaspsting"]={["FinisherDamage"]=7.0,["Range"]=18.0,["Cooldown"]=0.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["waspsting"]={["FinisherDamage"]=7.0,["Range"]=18.0,["Cooldown"]=0.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["esowingglide"]={["Cooldown"]=6.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["wingglide"]={["Cooldown"]=6.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["esowingsweep"]={["Damage"]=14.0,["Radius"]=16.0,["Cooldown"]=8.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["wingsweep"]={["Damage"]=14.0,["Radius"]=16.0,["Cooldown"]=8.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["fingerbeam"]={["Damage"]=17.0,["Cooldown"]=14.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["swallowedfingerbeam"]={["Damage"]=17.0,["Cooldown"]=14.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["speedblitz"]={["Damage"]=14.0,["Cooldown"]=12.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["swallowedfingerblitz"]={["Damage"]=14.0,["Cooldown"]=12.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["blitzrush"]={["Cooldown"]=25.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["swallowedfingerblitzrush"]={["Cooldown"]=25.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["cursedenergylunge"]={["Damage"]=14.0,["Cooldown"]=14.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["swallowedfingercelunge"]={["Damage"]=14.0,["Cooldown"]=14.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["swallowedfingerspiritball"]={["Damage"]=16.0,["Cooldown"]=20.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["spiritball"]={["Damage"]=16.0,["Cooldown"]=20.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["stompygrab"]={["Damage"]=8.0,["Cooldown"]=24.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["swallowedfingerstompygrab"]={["Damage"]=8.0,["Cooldown"]=24.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["hollowpurple"]={["Cooldown"]=45.0,["CastLength"]=3.3,["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["hollowtechniquepurple"]={["Cooldown"]=45.0,["CastLength"]=3.8833,["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["unlimitedhollowtechnique"]={["Cooldown"]=45.0,["CastLength"]=3.3,["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["limitlessrush"]={["Damage"]=4.0,["Radius"]=22.0,["Range"]=10.0,["HoldTime"]=0.04,["Endlag"]=0.55,["Cooldown"]=0.0,["PvE"]={["Radius"]=22.0,["Damage"]=4.0},["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["infinitybeatdown"]={["Damage"]=4.0,["Radius"]=22.0,["Range"]=10.0,["HoldTime"]=0.04,["Endlag"]=0.55,["Cooldown"]=0.0,["PvE"]={["Radius"]=22.0,["Damage"]=4.0},["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["lapsepull"]={["Damage"]=6.0,["Radius"]=22.0,["Range"]=70.0,["HoldTime"]=0.2,["Endlag"]=0.65,["Cooldown"]=0.0,["PvE"]={["Radius"]=22.0,["Damage"]=6.0},["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["lapseblue"]={["Damage"]=6.0,["Radius"]=22.0,["Range"]=70.0,["HoldTime"]=0.2,["Endlag"]=0.65,["Cooldown"]=0.0,["PvE"]={["Radius"]=22.0,["Damage"]=6.0},["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["redcrash"]={["Cooldown"]=19.0,["CastLength"]=1.75,["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["redcounterprog"]={["Cooldown"]=19.0,["CastLength"]=1.75,["Agent"]="Gojo",["IsCounter"]=true,["IsHeal"]=false,["IsDomain"]=false},["redreversal"]={["RedRectangleDamage"]=12.0,["ChargeTime"]=0.75,["Endlag"]=0.5,["NormalEndlag"]=0.6,["Cooldown"]=19.0,["CastLength"]=1.1667,["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["reversalred"]={["RedRectangleDamage"]=12.0,["ChargeTime"]=0.75,["Endlag"]=0.5,["NormalEndlag"]=0.6,["Cooldown"]=19.0,["CastLength"]=1.1667,["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["200hollowpurple"]={["Radius"]=22.0,["Cooldown"]=60.0,["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["hollowpurple200"]={["Radius"]=22.0,["Cooldown"]=60.0,["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["hollowpurplenew"]={["Cooldown"]=45.0,["CastLength"]=3.8833,["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["imaginarypurple"]={["Cooldown"]=25.0,["CastLength"]=2.3167,["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["limitless"]={["Damage"]=12.0,["DamagePerHit"]=4.0,["Radius"]=32.0,["Range"]=40.0,["Endlag"]=0.45,["Cooldown"]=50.0,["PvE"]={["Radius"]=32.0,["Damage"]=12.0},["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["maximumblue"]={["MaxChargeTime"]=1.0,["MinChargeTime"]=0.15,["Cooldown"]=0.5,["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["maximumred"]={["MaxChargeTime"]=1.0,["MinChargeTime"]=0.15,["Cooldown"]=0.5,["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["unlimitedvoidnew"]={["Damage"]=10.0,["Cooldown"]=70.0,["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["unlimitedvoid"]={["Damage"]=10.0,["Cooldown"]=70.0,["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["deadlysentencing"]={["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["defensivestance"]={["Damage"]=10.0,["Radius"]=22.0,["Cooldown"]=24.0,["PvE"]={["Radius"]=22.0,["Damage"]=10.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["objection"]={["Damage"]=10.0,["Radius"]=22.0,["Cooldown"]=24.0,["PvE"]={["Radius"]=22.0,["Damage"]=10.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["gavelboom"]={["Radius"]=18.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=18.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["incarceration"]={["Radius"]=18.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=18.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["extend"]={["Damage"]=6.0,["Radius"]=18.0,["Cooldown"]=15.0,["PvE"]={["Radius"]=18.0,["Damage"]=6.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["gavelextend"]={["Damage"]=6.0,["Radius"]=18.0,["Cooldown"]=15.0,["PvE"]={["Radius"]=18.0,["Damage"]=6.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["gavelspin"]={["HoldTime"]=0.05,["Cooldown"]=0.0,["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["gavelthrows"]={["Range"]=16.0,["Cooldown"]=0.0,["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["gaveluppercut"]={["Damage"]=5.0,["Cooldown"]=23.0,["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["repent"]={["Damage"]=5.0,["Cooldown"]=23.0,["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["takethis"]={["Damage"]=5.0,["Cooldown"]=23.0,["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["orderinthecourt"]={["Radius"]=18.0,["Range"]=16.0,["Cooldown"]=28.0,["PvE"]={["Radius"]=18.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["order"]={["Radius"]=18.0,["Range"]=16.0,["Cooldown"]=28.0,["PvE"]={["Radius"]=18.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["summaryjudgment"]={["Damage"]=12.0,["Radius"]=18.0,["Range"]=14.0,["Cooldown"]=30.0,["PvE"]={["Radius"]=18.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["ruling"]={["Damage"]=12.0,["Radius"]=18.0,["Range"]=14.0,["Cooldown"]=30.0,["PvE"]={["Radius"]=18.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["guilty"]={["Range"]=22.0,["Cooldown"]=22.0,["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["swiftsentence"]={["Range"]=22.0,["Cooldown"]=22.0,["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["emberinsects"]={["Damage"]=8.0,["Endlag"]=0.8,["Cooldown"]=21.0,["CastLength"]=0.9167,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["eruptingrush"]={["Damage"]=6.0,["Radius"]=16.0,["Cooldown"]=25.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["volcanoactivation"]={["Damage"]=10.0,["MaxChargeTime"]=1.0,["MinChargeTime"]=0.3,["Cooldown"]=0.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["incinerationbeam"]={["Damage"]=10.0,["MaxChargeTime"]=1.0,["MinChargeTime"]=0.3,["Cooldown"]=0.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["heatwave"]={["Damage"]=10.0,["MaxChargeTime"]=1.0,["MinChargeTime"]=0.3,["Cooldown"]=0.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["scorchingstep"]={["Radius"]=20.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=20.0},["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["rupture"]={["Damage"]=10.0,["Cooldown"]=0.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["volcaniceruption"]={["Damage"]=10.0,["Cooldown"]=0.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["flamingflower"]={["Cooldown"]=0.0,["CastLength"]=1.7833,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["jogobeams"]={["Cooldown"]=0.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["flamingbarrage"]={["Cooldown"]=0.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["volcanoblitz"]={["Damage"]=8.0,["Radius"]=26.0,["Endlag"]=0.45,["Cooldown"]=0.0,["PvE"]={["Radius"]=26.0,["Damage"]=8.0},["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["jogocombo"]={["Cooldown"]=30.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["jogodomain"]={["Range"]=100.0,["Cooldown"]=10.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["coffinoftheironmountain"]={["Range"]=100.0,["Cooldown"]=10.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["infernalgrasp"]={["Damage"]=8.0,["Radius"]=26.0,["Endlag"]=0.45,["Cooldown"]=0.0,["PvE"]={["Radius"]=26.0,["Damage"]=8.0},["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["jogohands"]={["Damage"]=8.0,["Radius"]=26.0,["Endlag"]=0.45,["Cooldown"]=0.0,["PvE"]={["Radius"]=26.0,["Damage"]=8.0},["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["maxmeteor"]={["Cooldown"]=28.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["maximummeteor"]={["Cooldown"]=46.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["meteorrain"]={["Cooldown"]=46.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["kechizubloodbeam"]={["Damage"]=3.0,["Range"]=55.0,["Cooldown"]=12.0,["CastLength"]=3.0667,["Agent"]="Kechizu",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["bloodbeam"]={["Damage"]=3.0,["Range"]=55.0,["Cooldown"]=12.0,["CastLength"]=3.0667,["Agent"]="Kechizu",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["bloodrush"]={["Damage"]=5.0,["Cooldown"]=15.0,["CastLength"]=5.1833,["Agent"]="Kechizu",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["kechizubloodrush"]={["Damage"]=5.0,["Cooldown"]=15.0,["CastLength"]=5.1833,["Agent"]="Kechizu",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["kechizubloodspit"]={["Damage"]=8.0,["Radius"]=18.0,["Range"]=20.0,["Cooldown"]=7.0,["CastLength"]=1.0,["Agent"]="Kechizu",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["bloodspit"]={["Damage"]=8.0,["Radius"]=18.0,["Range"]=20.0,["Cooldown"]=7.0,["CastLength"]=1.0,["Agent"]="Kechizu",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["divinecombo"]={["Cooldown"]=40.0,["Agent"]="Mahoraga",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["impale"]={["Cooldown"]=0.0,["Agent"]="Mahoraga",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["worldcuttingslash"]={["Endlag"]=1.0,["Cooldown"]=0.0,["CastLength"]=0.7,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["skullbreaker"]={["Endlag"]=1.0,["Cooldown"]=0.0,["Agent"]="Mahoraga",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["worldbisectingslash"]={["Cooldown"]=50.0,["Agent"]="Mahoraga",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["maleniagrab"]={["Cooldown"]=20.0,["Agent"]="Malenia",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["piercethyenemy"]={["Cooldown"]=20.0,["Agent"]="Malenia",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["maleniakick"]={["Cooldown"]=20.0,["Agent"]="Malenia",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["kickofrot"]={["Cooldown"]=20.0,["Agent"]="Malenia",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["slashforthmyblade"]={["Cooldown"]=20.0,["Agent"]="Malenia",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["maleniaupslashdownslash"]={["Cooldown"]=20.0,["Agent"]="Malenia",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["waterfowldance"]={["Damage"]=4.0,["Range"]=20.0,["Cooldown"]=20.0,["Agent"]="Malenia",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["barrage"]={["Damage"]=8.0,["Cooldown"]=12.0,["Agent"]="MegaKnight",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["megabarrage"]={["Damage"]=8.0,["Cooldown"]=12.0,["Agent"]="MegaKnight",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["leap"]={["Damage"]=25.0,["Endlag"]=0.5,["Cooldown"]=7.0,["Agent"]="MegaKnight",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["megaleap"]={["Damage"]=25.0,["Endlag"]=0.5,["Cooldown"]=7.0,["Agent"]="MegaKnight",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["spin"]={["Cooldown"]=10.0,["Agent"]="MegaKnight",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["megaspin"]={["Cooldown"]=10.0,["Agent"]="MegaKnight",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["piercingox"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["bullattack"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["rounddeer"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=true,["IsDomain"]=false},["piercingwater"]={["Range"]=50.0,["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["elephant"]={["Range"]=50.0,["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["mahoragatransform"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["takeover"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["mahoragatransformtest"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["maxnue"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["thundercalamity"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["agito"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["totality"]={["Range"]=50.0,["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["divinedogs"]={["Range"]=50.0,["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["doggydash"]={["Range"]=50.0,["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["rabbitescape"]={["HoldTime"]=0.2,["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["shadowdig"]={["HoldTime"]=0.2,["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["shikigamislam"]={["Damage"]=4.0,["Radius"]=18.0,["Range"]=70.0,["Cooldown"]=26.0,["PvE"]={["Radius"]=18.0,["Damage"]=4.0},["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["snakeattack"]={["Damage"]=4.0,["Radius"]=18.0,["Range"]=70.0,["Cooldown"]=26.0,["PvE"]={["Radius"]=18.0,["Damage"]=4.0},["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["gamma"]={["Damage"]=4.0,["Radius"]=18.0,["Range"]=70.0,["Cooldown"]=26.0,["PvE"]={["Radius"]=18.0,["Damage"]=4.0},["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["batto"]={["Radius"]=18.0,["MaxChargeTime"]=1.2,["MinChargeTime"]=0.15,["Cooldown"]=22.0,["PvE"]={["Radius"]=18.0},["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["finalvow"]={["Range"]=50.0,["Cooldown"]=100.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["lionssong"]={["Damage"]=12.0,["Cooldown"]=18.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["quickdraw"]={["Damage"]=12.0,["Cooldown"]=18.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["quickdrawprog"]={["Cooldown"]=18.0,["CastLength"]=1.4333,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["flashdraw"]={["Cooldown"]=18.0,["CastLength"]=1.4333,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["risingstar"]={["Damage"]=5.0,["Cooldown"]=18.0,["CastLength"]=1.9,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["supercuts"]={["Range"]=50.0,["Cooldown"]=20.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["superquickdraw"]={["Damage"]=15.0,["Cooldown"]=18.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["superlionssong"]={["Damage"]=15.0,["Cooldown"]=18.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["superslash"]={["Cooldown"]=0.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["simpleslash"]={["Cooldown"]=22.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["swiftcuts"]={["Cooldown"]=22.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["upperslash"]={["Cooldown"]=0.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["facebreaker"]={["Damage"]=3.0,["Radius"]=16.0,["Endlag"]=0.5,["Cooldown"]=0.0,["PvE"]={["Radius"]=16.0},["Agent"]="Nobara",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["detonate"]={["Damage"]=2.5,["Radius"]=64.0,["Cooldown"]=12.0,["Agent"]="Nobara",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["nailvolley"]={["Damage"]=2.5,["Radius"]=64.0,["Cooldown"]=12.0,["Agent"]="Nobara",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["risinghammer"]={["Damage"]=5.0,["Radius"]=18.0,["Endlag"]=0.5,["Cooldown"]=0.0,["PvE"]={["Radius"]=18.0,["Damage"]=5.0},["Agent"]="Nobara",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["dissect"]={["DamagePerCut"]=1.0,["Range"]=30.0,["Endlag"]=1.0,["Cooldown"]=20.0,["CastLength"]=4.3458,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["dismantle"]={["DamagePerCut"]=1.0,["Range"]=30.0,["Endlag"]=1.0,["Cooldown"]=20.0,["CastLength"]=4.3458,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["dismantlenet"]={["Endlag"]=1.0,["Cooldown"]=0.0,["CastLength"]=0.7,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["divinity"]={["Cooldown"]=0.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["divineweapon"]={["Cooldown"]=0.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["fuga"]={["Cooldown"]=0.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["malevolentshrine"]={["Cooldown"]=75.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["incompleteshrine"]={["Cooldown"]=75.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["newshrine"]={["Cooldown"]=75.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["slicendice"]={["Endlag"]=0.5,["Cooldown"]=18.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["oldslice"]={["Endlag"]=0.5,["Cooldown"]=18.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["mercilessslice"]={["Endlag"]=0.5,["Cooldown"]=18.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["realjujutsuprog"]={["Cooldown"]=0.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["kingspressure"]={["Cooldown"]=0.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["slice"]={["Endlag"]=0.5,["Cooldown"]=18.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["webcleaveprog"]={["Damage"]=9.0,["Cooldown"]=22.0,["CastLength"]=1.4833,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["focusedweb"]={["Damage"]=9.0,["Cooldown"]=22.0,["CastLength"]=1.4833,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["carincat"]={["Cooldown"]=22.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["defibrillator"]={["Damage"]=9.0,["ChargeTime"]=1.2167,["Cooldown"]=18.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["clear"]={["Damage"]=9.0,["ChargeTime"]=1.2167,["Cooldown"]=18.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["mywifi"]={["Damage"]=7.0,["Radius"]=24.0,["Cooldown"]=25.0,["PvE"]={["Radius"]=24.0,["Damage"]=7.0},["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["redisbanned"]={["Range"]=35.0,["Cooldown"]=18.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["takabaawaken"]={["Range"]=50.0,["Cooldown"]=5.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["takabarush"]={["Damage"]=8.0,["Cooldown"]=0.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["runninggag"]={["Damage"]=8.0,["Cooldown"]=0.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["underarrest"]={["Range"]=35.0,["Cooldown"]=24.0,["PvE"]={},["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["watchout"]={["Radius"]=3.5,["Range"]=40.0,["Cooldown"]=0.0,["CastLength"]=0.6333,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["clogged"]={["Radius"]=3.5,["Range"]=40.0,["Cooldown"]=0.0,["CastLength"]=0.6333,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["pow"]={["Damage"]=0.0,["Cooldown"]=15.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["boxingglove"]={["Damage"]=0.0,["Cooldown"]=15.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["slaphand"]={["Damage"]=0.0,["Cooldown"]=18.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["bam"]={["Damage"]=0.0,["Cooldown"]=18.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["oops"]={["Damage"]=0.0,["Cooldown"]=12.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["slipperyfloor"]={["Damage"]=0.0,["Cooldown"]=12.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["woosh"]={["Cooldown"]=12.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["superjump"]={["Cooldown"]=12.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["underarrestawaken"]={["Range"]=17.5,["Cooldown"]=24.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["arrest"]={["Range"]=17.5,["Cooldown"]=24.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["americanfuga"]={["Cooldown"]=15.0,["CastLength"]=1.6833,["Agent"]="Thukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["benevolentshrine"]={["Cooldown"]=70.0,["CastLength"]=0.75,["Agent"]="Thukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["aisummon"]={["Range"]=110.0,["Cooldown"]=0.0,["CastLength"]=0.9667,["Agent"]="Thukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["polyai"]={["Range"]=110.0,["Cooldown"]=0.0,["CastLength"]=0.9667,["Agent"]="Thukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["worldcuttingslam"]={["Cooldown"]=6.5,["Agent"]="Thukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["playfulcloud"]={["Damage"]=8.0,["Radius"]=18.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=18.0,["Damage"]=8.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["dropkick"]={["Damage"]=8.0,["Radius"]=18.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=18.0,["Damage"]=8.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["gun"]={["Radius"]=18.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=18.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["spearrush"]={["Damage"]=3.0,["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["isohnccombo"]={["Damage"]=3.0,["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["severingfang"]={["Radius"]=20.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=20.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["fists"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["soulsplitkatana"]={["Damage"]=5.0,["Radius"]=24.0,["Cooldown"]=22.0,["PvE"]={["Radius"]=24.0,["Damage"]=5.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["immensestrength"]={["Radius"]=20.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=20.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["superhumanstrength"]={["Radius"]=20.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=20.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["brokencloudtp"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["playfulrage"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["brokenplayfulcloud"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["isohpull"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["heavenlypull"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["invertedspear"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["heavenlyspin"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["isohspin"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["judgementslashes"]={["Damage"]=3.0,["Radius"]=24.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=24.0,["Damage"]=3.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["heavenlysplit"]={["Damage"]=3.0,["Radius"]=24.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=24.0,["Damage"]=3.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["savageclaws"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["chainsofheaven"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["tojirock"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["shatter"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["tojiultfist4"]={["Damage"]=5.0,["Radius"]=24.0,["Cooldown"]=22.0,["PvE"]={["Radius"]=24.0,["Damage"]=5.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["physicalprowess"]={["Damage"]=5.0,["Radius"]=24.0,["Cooldown"]=22.0,["PvE"]={["Radius"]=24.0,["Damage"]=5.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["eviscerate"]={["Endlag"]=0.7,["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["skysplitter"]={["Endlag"]=0.7,["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["playfulcombo"]={["DamagePerHit"]=2.0,["MaxChargeTime"]=1.14,["MinChargeTime"]=0.5,["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["coilingdragon"]={["DamagePerHit"]=2.0,["MaxChargeTime"]=1.14,["MinChargeTime"]=0.5,["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["pointblank"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["cursedgun"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["ribbreaker"]={["Radius"]=18.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=18.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["frostcalm"]={["Damage"]=8.0,["Cooldown"]=22.0,["CastLength"]=0.85,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["iceactivation"]={["Cooldown"]=0.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["maximumtechniquefrostcalm"]={["Damage"]=25.0,["Cooldown"]=26.0,["CastLength"]=2.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["frostcalmmax"]={["Damage"]=25.0,["Cooldown"]=26.0,["CastLength"]=2.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["frostcombo"]={["Radius"]=20.0,["HoldTime"]=0.2,["Cooldown"]=21.0,["PvE"]={["Radius"]=20.0},["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["icedaggers"]={["Damage"]=6.5,["Radius"]=22.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=22.0,["Damage"]=4.0},["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["icefall"]={["Cooldown"]=26.0,["CastLength"]=2.6833,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["iceformation"]={["Radius"]=20.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=20.0},["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["icesheet"]={["Cooldown"]=0.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["iceberg"]={["Damage"]=65.0,["Cooldown"]=50.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["glaciercrash"]={["Damage"]=65.0,["Cooldown"]=50.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["cryoblizzard"]={["Cooldown"]=26.0,["CastLength"]=2.6833,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["uraumeiceskate"]={["Cooldown"]=0.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["cryoskate"]={["Cooldown"]=0.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["frostwhirl"]={["Cooldown"]=18.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["uraumespinkick"]={["Cooldown"]=18.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["bloodmanipulation"]={["Damage"]=7.0,["Radius"]=20.0,["Range"]=20.0,["Cooldown"]=22.0,["PvE"]={["Radius"]=20.0,["Damage"]=7.0},["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["piercingblood"]={["Cooldown"]=22.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["cursedsweep"]={["Cooldown"]=19.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["kokusen"]={["Cooldown"]=19.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["flyingkick"]={["Damage"]=3.0,["Radius"]=18.0,["Cooldown"]=16.0,["PvE"]={["Radius"]=18.0,["Damage"]=3.0},["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["kicks"]={["Damage"]=3.0,["Radius"]=18.0,["Cooldown"]=16.0,["PvE"]={["Radius"]=18.0,["Damage"]=3.0},["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["multipiercingblood"]={["Cooldown"]=22.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["partytablekick"]={["Damage"]=1.0,["HoldTime"]=0.35,["Cooldown"]=18.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["cyclonekick"]={["Damage"]=1.0,["HoldTime"]=0.35,["Cooldown"]=18.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["beatdown"]={["Radius"]=18.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=18.0},["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["shinjukubeatdown"]={["Radius"]=18.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=18.0},["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["soulshrine"]={["Cooldown"]=0.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["mybrother"]={["Cooldown"]=0.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["truepotential"]={["Damage"]=6.0,["Radius"]=22.0,["Endlag"]=0.45,["Cooldown"]=0.0,["PvE"]={["Radius"]=22.0,["Damage"]=6.0},["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["8blackflash"]={["Damage"]=6.0,["Radius"]=22.0,["Endlag"]=0.45,["Cooldown"]=0.0,["PvE"]={["Radius"]=22.0,["Damage"]=6.0},["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["domain"]={["Cooldown"]=7.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["yujidomain"]={["Cooldown"]=7.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["yujipillar"]={["Cooldown"]=17.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["pillarslice"]={["Cooldown"]=17.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["loveburst"]={["Endlag"]=0.4,["Cooldown"]=0.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["circlecuts"]={["Endlag"]=0.4,["Cooldown"]=0.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["fullblitzcounter"]={["Endlag"]=0.4,["Cooldown"]=0.0,["Agent"]="Yuta",["IsCounter"]=true,["IsHeal"]=false,["IsDomain"]=false},["copy"]={["Range"]=18.0,["Endlag"]=0.4,["Cooldown"]=0.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["throw"]={["Range"]=18.0,["Endlag"]=0.4,["Cooldown"]=0.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["purelove"]={["Range"]=25.0,["Endlag"]=0.6,["Cooldown"]=30.0,["CastLength"]=2.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["dontmove"]={["Range"]=25.0,["Endlag"]=0.6,["Cooldown"]=30.0,["CastLength"]=2.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["jacobsladder"]={["Range"]=100.0,["Endlag"]=0.35,["Cooldown"]=0.0,["CastLength"]=2.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["lovecombo"]={["Range"]=100.0,["Endlag"]=0.35,["Cooldown"]=0.0,["CastLength"]=2.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["multislash"]={["Endlag"]=0.6,["Cooldown"]=25.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["thinicebreaker"]={["Endlag"]=0.6,["Cooldown"]=25.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["zombieemerge"]={["Cooldown"]=4.0,["Agent"]="Zombie",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["emerge"]={["Cooldown"]=4.0,["Agent"]="Zombie",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["zombiesummon"]={["Agent"]="Zombie",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["summon"]={["Agent"]="Zombie",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["zombieswipe"]={["Agent"]="Zombie",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["swipe"]={["Agent"]="Zombie",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["tackle"]={["Agent"]="Zombie",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["zombietackle"]={["Agent"]="Zombie",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}}
local uiSkillByAgent={["BaseCombat"]={["testability"]={["Range"]=39.0,["Cooldown"]=0.0,["Agent"]="BaseCombat",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["voidvfxtest"]={["Range"]=39.0,["Cooldown"]=0.0,["Agent"]="BaseCombat",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["aircombo"]={["Damage"]=5.0,["Range"]=90.0,["Cooldown"]=20.0,["Agent"]="BaseCombat",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["aircounter"]={["Damage"]=5.0,["Range"]=90.0,["Cooldown"]=20.0,["Agent"]="BaseCombat",["IsCounter"]=true,["IsHeal"]=false,["IsDomain"]=false}},["Capri"]={["cyberpsychosis"]={["Radius"]=30.0,["Range"]=70.0,["Cooldown"]=25.0,["CastLength"]=2.2167,["Agent"]="Capri",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["cyberwaremalfunction"]={["Damage"]=20.0,["Cooldown"]=12.0,["CastLength"]=1.1667,["Agent"]="Capri",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["flatline"]={["Damage"]=40.0,["Range"]=90.0,["Cooldown"]=28.0,["CastLength"]=0.6167,["Agent"]="Capri",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["gridlock"]={["Cooldown"]=60.0,["Agent"]="Capri",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Dabura"]={["beyondlight"]={["Cooldown"]=25.0,["CastLength"]=3.0333,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["daburacombo"]={["Cooldown"]=22.0,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["lightspeedcombo"]={["Cooldown"]=22.0,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["otherworldbetweendarknessandlight"]={["Cooldown"]=65.0,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["daburadomain"]={["Cooldown"]=65.0,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["daburatechniquereversal"]={["Damage"]=12.0,["Radius"]=20.0,["Cooldown"]=24.0,["CastLength"]=4.0667,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["techniquereversal"]={["Damage"]=12.0,["Radius"]=20.0,["Cooldown"]=24.0,["CastLength"]=4.0667,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["killingintent"]={["MaxChargeTime"]=1.5,["MinChargeTime"]=0.4,["Cooldown"]=14.0,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["lightspeedkick"]={["Cooldown"]=25.0,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["lightspeed"]={["Cooldown"]=20.0,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["limitbreaker"]={["Cooldown"]=20.0,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["superblackhole"]={["Range"]=12.0,["HoldTime"]=0.03,["Cooldown"]=32.0,["CastLength"]=7.5,["Agent"]="Dabura",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Eso"]={["esobloodrain"]={["Damage"]=8.0,["Radius"]=5.0,["Range"]=80.0,["Cooldown"]=0.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["bloodrain"]={["Damage"]=8.0,["Radius"]=5.0,["Range"]=80.0,["Cooldown"]=0.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["esodecay"]={["Range"]=45.0,["HoldTime"]=1.38,["Cooldown"]=16.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["decay"]={["Range"]=45.0,["HoldTime"]=1.38,["Cooldown"]=16.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["esohuntingblood"]={["Damage"]=5.0,["Range"]=55.0,["Cooldown"]=11.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["huntingblood"]={["Damage"]=5.0,["Range"]=55.0,["Cooldown"]=11.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["esoneedlevolley"]={["Damage"]=1.0,["Cooldown"]=7.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["needlevolley"]={["Damage"]=1.0,["Cooldown"]=7.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["esorotshot"]={["Damage"]=10.0,["ChargeTime"]=0.483,["Cooldown"]=7.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["rotshot"]={["Damage"]=10.0,["ChargeTime"]=0.483,["Cooldown"]=7.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["tendrilbarrage"]={["Damage"]=16.0,["Radius"]=12.0,["Range"]=85.0,["HoldTime"]=0.5,["Cooldown"]=20.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["esotendrilbarrage"]={["Damage"]=16.0,["Radius"]=12.0,["Range"]=85.0,["HoldTime"]=0.5,["Cooldown"]=20.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["esowaspsting"]={["FinisherDamage"]=7.0,["Range"]=18.0,["Cooldown"]=0.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["waspsting"]={["FinisherDamage"]=7.0,["Range"]=18.0,["Cooldown"]=0.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["esowingglide"]={["Cooldown"]=6.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["wingglide"]={["Cooldown"]=6.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["esowingsweep"]={["Damage"]=14.0,["Radius"]=16.0,["Cooldown"]=8.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["wingsweep"]={["Damage"]=14.0,["Radius"]=16.0,["Cooldown"]=8.0,["Agent"]="Eso",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["FingerBearer"]={["fingerbeam"]={["Damage"]=17.0,["Cooldown"]=14.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["swallowedfingerbeam"]={["Damage"]=17.0,["Cooldown"]=14.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["speedblitz"]={["Damage"]=14.0,["Cooldown"]=12.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["swallowedfingerblitz"]={["Damage"]=14.0,["Cooldown"]=12.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["blitzrush"]={["Cooldown"]=25.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["swallowedfingerblitzrush"]={["Cooldown"]=25.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["cursedenergylunge"]={["Damage"]=14.0,["Cooldown"]=14.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["swallowedfingercelunge"]={["Damage"]=14.0,["Cooldown"]=14.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["swallowedfingerspiritball"]={["Damage"]=16.0,["Cooldown"]=20.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["spiritball"]={["Damage"]=16.0,["Cooldown"]=20.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["stompygrab"]={["Damage"]=8.0,["Cooldown"]=24.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["swallowedfingerstompygrab"]={["Damage"]=8.0,["Cooldown"]=24.0,["Agent"]="FingerBearer",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Gojo"]={["hollowpurple"]={["Cooldown"]=45.0,["CastLength"]=3.3,["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["hollowtechniquepurple"]={["Cooldown"]=45.0,["CastLength"]=3.3,["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["unlimitedhollowtechnique"]={["Cooldown"]=45.0,["CastLength"]=3.3,["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["limitlessrush"]={["Damage"]=4.0,["Radius"]=22.0,["Range"]=10.0,["HoldTime"]=0.04,["Endlag"]=0.55,["Cooldown"]=0.0,["PvE"]={["Radius"]=22.0,["Damage"]=4.0},["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["infinitybeatdown"]={["Damage"]=4.0,["Radius"]=22.0,["Range"]=10.0,["HoldTime"]=0.04,["Endlag"]=0.55,["Cooldown"]=0.0,["PvE"]={["Radius"]=22.0,["Damage"]=4.0},["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["lapsepull"]={["Damage"]=6.0,["Radius"]=22.0,["Range"]=70.0,["HoldTime"]=0.2,["Endlag"]=0.65,["Cooldown"]=0.0,["PvE"]={["Radius"]=22.0,["Damage"]=6.0},["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["lapseblue"]={["Damage"]=6.0,["Radius"]=22.0,["Range"]=70.0,["HoldTime"]=0.2,["Endlag"]=0.65,["Cooldown"]=0.0,["PvE"]={["Radius"]=22.0,["Damage"]=6.0},["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["redcrash"]={["Cooldown"]=19.0,["CastLength"]=1.75,["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["redcounterprog"]={["Cooldown"]=19.0,["CastLength"]=1.75,["Agent"]="Gojo",["IsCounter"]=true,["IsHeal"]=false,["IsDomain"]=false},["redreversal"]={["RedRectangleDamage"]=12.0,["ChargeTime"]=0.75,["Endlag"]=0.5,["NormalEndlag"]=0.6,["Cooldown"]=19.0,["CastLength"]=1.1667,["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["reversalred"]={["RedRectangleDamage"]=12.0,["ChargeTime"]=0.75,["Endlag"]=0.5,["NormalEndlag"]=0.6,["Cooldown"]=19.0,["CastLength"]=1.1667,["Agent"]="Gojo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["GojoNew"]={["200hollowpurple"]={["Radius"]=22.0,["Cooldown"]=60.0,["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["hollowpurple200"]={["Radius"]=22.0,["Cooldown"]=60.0,["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["hollowtechniquepurple"]={["Cooldown"]=45.0,["CastLength"]=3.8833,["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["hollowpurplenew"]={["Cooldown"]=45.0,["CastLength"]=3.8833,["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["imaginarypurple"]={["Cooldown"]=25.0,["CastLength"]=2.3167,["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["limitless"]={["Damage"]=12.0,["DamagePerHit"]=4.0,["Radius"]=32.0,["Range"]=40.0,["Endlag"]=0.45,["Cooldown"]=50.0,["PvE"]={["Radius"]=32.0,["Damage"]=12.0},["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["maximumblue"]={["MaxChargeTime"]=1.0,["MinChargeTime"]=0.15,["Cooldown"]=0.5,["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["maximumred"]={["MaxChargeTime"]=1.0,["MinChargeTime"]=0.15,["Cooldown"]=0.5,["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["unlimitedvoidnew"]={["Damage"]=10.0,["Cooldown"]=70.0,["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["unlimitedvoid"]={["Damage"]=10.0,["Cooldown"]=70.0,["Agent"]="GojoNew",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Higuruma"]={["deadlysentencing"]={["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["defensivestance"]={["Damage"]=10.0,["Radius"]=22.0,["Cooldown"]=24.0,["PvE"]={["Radius"]=22.0,["Damage"]=10.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["objection"]={["Damage"]=10.0,["Radius"]=22.0,["Cooldown"]=24.0,["PvE"]={["Radius"]=22.0,["Damage"]=10.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["gavelboom"]={["Radius"]=18.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=18.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["incarceration"]={["Radius"]=18.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=18.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["extend"]={["Damage"]=6.0,["Radius"]=18.0,["Cooldown"]=15.0,["PvE"]={["Radius"]=18.0,["Damage"]=6.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["gavelextend"]={["Damage"]=6.0,["Radius"]=18.0,["Cooldown"]=15.0,["PvE"]={["Radius"]=18.0,["Damage"]=6.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["gavelspin"]={["HoldTime"]=0.05,["Cooldown"]=0.0,["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["gavelthrows"]={["Range"]=16.0,["Cooldown"]=0.0,["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["gaveluppercut"]={["Damage"]=5.0,["Cooldown"]=23.0,["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["repent"]={["Damage"]=5.0,["Cooldown"]=23.0,["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["takethis"]={["Damage"]=5.0,["Cooldown"]=23.0,["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["orderinthecourt"]={["Radius"]=18.0,["Range"]=16.0,["Cooldown"]=28.0,["PvE"]={["Radius"]=18.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["order"]={["Radius"]=18.0,["Range"]=16.0,["Cooldown"]=28.0,["PvE"]={["Radius"]=18.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["summaryjudgment"]={["Damage"]=12.0,["Radius"]=18.0,["Range"]=14.0,["Cooldown"]=30.0,["PvE"]={["Radius"]=18.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["ruling"]={["Damage"]=12.0,["Radius"]=18.0,["Range"]=14.0,["Cooldown"]=30.0,["PvE"]={["Radius"]=18.0},["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["guilty"]={["Range"]=22.0,["Cooldown"]=22.0,["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["swiftsentence"]={["Range"]=22.0,["Cooldown"]=22.0,["Agent"]="Higuruma",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Jogo"]={["emberinsects"]={["Damage"]=8.0,["Endlag"]=0.8,["Cooldown"]=21.0,["CastLength"]=0.9167,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["eruptingrush"]={["Damage"]=6.0,["Radius"]=16.0,["Cooldown"]=25.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["volcanoactivation"]={["Damage"]=10.0,["MaxChargeTime"]=1.0,["MinChargeTime"]=0.3,["Cooldown"]=0.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["incinerationbeam"]={["Damage"]=10.0,["MaxChargeTime"]=1.0,["MinChargeTime"]=0.3,["Cooldown"]=0.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["heatwave"]={["Damage"]=10.0,["MaxChargeTime"]=1.0,["MinChargeTime"]=0.3,["Cooldown"]=0.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["scorchingstep"]={["Radius"]=20.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=20.0},["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["rupture"]={["Damage"]=10.0,["Cooldown"]=0.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["volcaniceruption"]={["Damage"]=10.0,["Cooldown"]=0.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["flamingflower"]={["Cooldown"]=0.0,["CastLength"]=1.7833,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["jogobeams"]={["Cooldown"]=0.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["flamingbarrage"]={["Cooldown"]=0.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["volcanoblitz"]={["Damage"]=8.0,["Radius"]=26.0,["Endlag"]=0.45,["Cooldown"]=0.0,["PvE"]={["Radius"]=26.0,["Damage"]=8.0},["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["jogocombo"]={["Cooldown"]=30.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["jogodomain"]={["Range"]=100.0,["Cooldown"]=10.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["coffinoftheironmountain"]={["Range"]=100.0,["Cooldown"]=10.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["infernalgrasp"]={["Damage"]=8.0,["Radius"]=26.0,["Endlag"]=0.45,["Cooldown"]=0.0,["PvE"]={["Radius"]=26.0,["Damage"]=8.0},["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["jogohands"]={["Damage"]=8.0,["Radius"]=26.0,["Endlag"]=0.45,["Cooldown"]=0.0,["PvE"]={["Radius"]=26.0,["Damage"]=8.0},["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["maxmeteor"]={["Cooldown"]=28.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["maximummeteor"]={["Cooldown"]=46.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["meteorrain"]={["Cooldown"]=46.0,["Agent"]="Jogo",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Kechizu"]={["kechizubloodbeam"]={["Damage"]=3.0,["Range"]=55.0,["Cooldown"]=12.0,["CastLength"]=3.0667,["Agent"]="Kechizu",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["bloodbeam"]={["Damage"]=3.0,["Range"]=55.0,["Cooldown"]=12.0,["CastLength"]=3.0667,["Agent"]="Kechizu",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["bloodrush"]={["Damage"]=5.0,["Cooldown"]=15.0,["CastLength"]=5.1833,["Agent"]="Kechizu",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["kechizubloodrush"]={["Damage"]=5.0,["Cooldown"]=15.0,["CastLength"]=5.1833,["Agent"]="Kechizu",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["kechizubloodspit"]={["Damage"]=8.0,["Radius"]=18.0,["Range"]=20.0,["Cooldown"]=7.0,["CastLength"]=1.0,["Agent"]="Kechizu",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["bloodspit"]={["Damage"]=8.0,["Radius"]=18.0,["Range"]=20.0,["Cooldown"]=7.0,["CastLength"]=1.0,["Agent"]="Kechizu",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Mahoraga"]={["divinecombo"]={["Cooldown"]=40.0,["Agent"]="Mahoraga",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["impale"]={["Cooldown"]=0.0,["Agent"]="Mahoraga",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["worldcuttingslash"]={["Cooldown"]=50.0,["Agent"]="Mahoraga",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["skullbreaker"]={["Endlag"]=1.0,["Cooldown"]=0.0,["Agent"]="Mahoraga",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["worldbisectingslash"]={["Cooldown"]=50.0,["Agent"]="Mahoraga",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Malenia"]={["maleniagrab"]={["Cooldown"]=20.0,["Agent"]="Malenia",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["piercethyenemy"]={["Cooldown"]=20.0,["Agent"]="Malenia",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["maleniakick"]={["Cooldown"]=20.0,["Agent"]="Malenia",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["kickofrot"]={["Cooldown"]=20.0,["Agent"]="Malenia",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["slashforthmyblade"]={["Cooldown"]=20.0,["Agent"]="Malenia",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["maleniaupslashdownslash"]={["Cooldown"]=20.0,["Agent"]="Malenia",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["waterfowldance"]={["Damage"]=4.0,["Range"]=20.0,["Cooldown"]=20.0,["Agent"]="Malenia",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["MegaKnight"]={["barrage"]={["Damage"]=8.0,["Cooldown"]=12.0,["Agent"]="MegaKnight",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["megabarrage"]={["Damage"]=8.0,["Cooldown"]=12.0,["Agent"]="MegaKnight",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["leap"]={["Damage"]=25.0,["Endlag"]=0.5,["Cooldown"]=7.0,["Agent"]="MegaKnight",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["megaleap"]={["Damage"]=25.0,["Endlag"]=0.5,["Cooldown"]=7.0,["Agent"]="MegaKnight",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["spin"]={["Cooldown"]=10.0,["Agent"]="MegaKnight",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["megaspin"]={["Cooldown"]=10.0,["Agent"]="MegaKnight",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Megumi"]={["piercingox"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["bullattack"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["rounddeer"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=true,["IsDomain"]=false},["piercingwater"]={["Range"]=50.0,["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["elephant"]={["Range"]=50.0,["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["worldcuttingslash"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["mahoragatransform"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["takeover"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["mahoragatransformtest"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["maxnue"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["thundercalamity"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["agito"]={["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["totality"]={["Range"]=50.0,["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["divinedogs"]={["Range"]=50.0,["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["doggydash"]={["Range"]=50.0,["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["rabbitescape"]={["HoldTime"]=0.2,["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["shadowdig"]={["HoldTime"]=0.2,["Cooldown"]=0.0,["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["shikigamislam"]={["Damage"]=4.0,["Radius"]=18.0,["Range"]=70.0,["Cooldown"]=26.0,["PvE"]={["Radius"]=18.0,["Damage"]=4.0},["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["snakeattack"]={["Damage"]=4.0,["Radius"]=18.0,["Range"]=70.0,["Cooldown"]=26.0,["PvE"]={["Radius"]=18.0,["Damage"]=4.0},["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["gamma"]={["Damage"]=4.0,["Radius"]=18.0,["Range"]=70.0,["Cooldown"]=26.0,["PvE"]={["Radius"]=18.0,["Damage"]=4.0},["Agent"]="Megumi",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Miwa"]={["batto"]={["Radius"]=18.0,["MaxChargeTime"]=1.2,["MinChargeTime"]=0.15,["Cooldown"]=22.0,["PvE"]={["Radius"]=18.0},["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["finalvow"]={["Range"]=50.0,["Cooldown"]=100.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["lionssong"]={["Damage"]=12.0,["Cooldown"]=18.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["quickdraw"]={["Damage"]=12.0,["Cooldown"]=18.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["quickdrawprog"]={["Cooldown"]=18.0,["CastLength"]=1.4333,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["flashdraw"]={["Cooldown"]=18.0,["CastLength"]=1.4333,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["risingstar"]={["Damage"]=5.0,["Cooldown"]=18.0,["CastLength"]=1.9,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["supercuts"]={["Range"]=50.0,["Cooldown"]=20.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["superquickdraw"]={["Damage"]=15.0,["Cooldown"]=18.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["superlionssong"]={["Damage"]=15.0,["Cooldown"]=18.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["superslash"]={["Cooldown"]=0.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["simpleslash"]={["Cooldown"]=22.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["swiftcuts"]={["Cooldown"]=22.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["upperslash"]={["Cooldown"]=0.0,["Agent"]="Miwa",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Nobara"]={["facebreaker"]={["Damage"]=3.0,["Radius"]=16.0,["Endlag"]=0.5,["Cooldown"]=0.0,["PvE"]={["Radius"]=16.0},["Agent"]="Nobara",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["detonate"]={["Damage"]=2.5,["Radius"]=64.0,["Cooldown"]=12.0,["Agent"]="Nobara",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["nailvolley"]={["Damage"]=2.5,["Radius"]=64.0,["Cooldown"]=12.0,["Agent"]="Nobara",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["risinghammer"]={["Damage"]=5.0,["Radius"]=18.0,["Endlag"]=0.5,["Cooldown"]=0.0,["PvE"]={["Radius"]=18.0,["Damage"]=5.0},["Agent"]="Nobara",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Sukuna"]={["dissect"]={["DamagePerCut"]=1.0,["Range"]=30.0,["Endlag"]=1.0,["Cooldown"]=20.0,["CastLength"]=4.3458,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["dismantle"]={["DamagePerCut"]=1.0,["Range"]=30.0,["Endlag"]=1.0,["Cooldown"]=20.0,["CastLength"]=4.3458,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["worldcuttingslash"]={["Endlag"]=1.0,["Cooldown"]=0.0,["CastLength"]=0.7,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["dismantlenet"]={["Endlag"]=1.0,["Cooldown"]=0.0,["CastLength"]=0.7,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["divinity"]={["Cooldown"]=0.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["divineweapon"]={["Cooldown"]=0.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["fuga"]={["Cooldown"]=0.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["malevolentshrine"]={["Cooldown"]=75.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["incompleteshrine"]={["Cooldown"]=75.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["newshrine"]={["Cooldown"]=75.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["slicendice"]={["Endlag"]=0.5,["Cooldown"]=18.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["oldslice"]={["Endlag"]=0.5,["Cooldown"]=18.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["mercilessslice"]={["Endlag"]=0.5,["Cooldown"]=18.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["realjujutsuprog"]={["Cooldown"]=0.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["kingspressure"]={["Cooldown"]=0.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["slice"]={["Endlag"]=0.5,["Cooldown"]=18.0,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["webcleaveprog"]={["Damage"]=9.0,["Cooldown"]=22.0,["CastLength"]=1.4833,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["focusedweb"]={["Damage"]=9.0,["Cooldown"]=22.0,["CastLength"]=1.4833,["Agent"]="Sukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Takaba"]={["carincat"]={["Cooldown"]=22.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["defibrillator"]={["Damage"]=9.0,["ChargeTime"]=1.2167,["Cooldown"]=18.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["clear"]={["Damage"]=9.0,["ChargeTime"]=1.2167,["Cooldown"]=18.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["mywifi"]={["Damage"]=7.0,["Radius"]=24.0,["Cooldown"]=25.0,["PvE"]={["Radius"]=24.0,["Damage"]=7.0},["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["redisbanned"]={["Range"]=35.0,["Cooldown"]=18.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["takabaawaken"]={["Range"]=50.0,["Cooldown"]=5.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["takabarush"]={["Damage"]=8.0,["Cooldown"]=0.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["runninggag"]={["Damage"]=8.0,["Cooldown"]=0.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["underarrest"]={["Range"]=35.0,["Cooldown"]=24.0,["PvE"]={},["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["watchout"]={["Radius"]=3.5,["Range"]=40.0,["Cooldown"]=0.0,["CastLength"]=0.6333,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["clogged"]={["Radius"]=3.5,["Range"]=40.0,["Cooldown"]=0.0,["CastLength"]=0.6333,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["pow"]={["Damage"]=0.0,["Cooldown"]=15.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["boxingglove"]={["Damage"]=0.0,["Cooldown"]=15.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["slaphand"]={["Damage"]=0.0,["Cooldown"]=18.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["bam"]={["Damage"]=0.0,["Cooldown"]=18.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["oops"]={["Damage"]=0.0,["Cooldown"]=12.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["slipperyfloor"]={["Damage"]=0.0,["Cooldown"]=12.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["woosh"]={["Cooldown"]=12.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["superjump"]={["Cooldown"]=12.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["underarrestawaken"]={["Range"]=17.5,["Cooldown"]=24.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["arrest"]={["Range"]=17.5,["Cooldown"]=24.0,["Agent"]="Takaba",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Thukuna"]={["americanfuga"]={["Cooldown"]=15.0,["CastLength"]=1.6833,["Agent"]="Thukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["benevolentshrine"]={["Cooldown"]=70.0,["CastLength"]=0.75,["Agent"]="Thukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["aisummon"]={["Range"]=110.0,["Cooldown"]=0.0,["CastLength"]=0.9667,["Agent"]="Thukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["polyai"]={["Range"]=110.0,["Cooldown"]=0.0,["CastLength"]=0.9667,["Agent"]="Thukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["worldcuttingslam"]={["Cooldown"]=6.5,["Agent"]="Thukuna",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Toji"]={["playfulcloud"]={["Damage"]=8.0,["Radius"]=18.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=18.0,["Damage"]=8.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["dropkick"]={["Damage"]=8.0,["Radius"]=18.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=18.0,["Damage"]=8.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["gun"]={["Radius"]=18.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=18.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["spearrush"]={["Damage"]=3.0,["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["isohnccombo"]={["Damage"]=3.0,["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["severingfang"]={["Radius"]=20.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=20.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["fists"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["soulsplitkatana"]={["Damage"]=5.0,["Radius"]=24.0,["Cooldown"]=22.0,["PvE"]={["Radius"]=24.0,["Damage"]=5.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["immensestrength"]={["Radius"]=20.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=20.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["superhumanstrength"]={["Radius"]=20.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=20.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["brokencloudtp"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["playfulrage"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["brokenplayfulcloud"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["isohpull"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["heavenlypull"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["invertedspear"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["heavenlyspin"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["isohspin"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["judgementslashes"]={["Damage"]=3.0,["Radius"]=24.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=24.0,["Damage"]=3.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["heavenlysplit"]={["Damage"]=3.0,["Radius"]=24.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=24.0,["Damage"]=3.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["savageclaws"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["chainsofheaven"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["tojirock"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["shatter"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["tojiultfist4"]={["Damage"]=5.0,["Radius"]=24.0,["Cooldown"]=22.0,["PvE"]={["Radius"]=24.0,["Damage"]=5.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["physicalprowess"]={["Damage"]=5.0,["Radius"]=24.0,["Cooldown"]=22.0,["PvE"]={["Radius"]=24.0,["Damage"]=5.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["eviscerate"]={["Endlag"]=0.7,["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["skysplitter"]={["Endlag"]=0.7,["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["playfulcombo"]={["DamagePerHit"]=2.0,["MaxChargeTime"]=1.14,["MinChargeTime"]=0.5,["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["coilingdragon"]={["DamagePerHit"]=2.0,["MaxChargeTime"]=1.14,["MinChargeTime"]=0.5,["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["pointblank"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["cursedgun"]={["Cooldown"]=0.0,["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["ribbreaker"]={["Radius"]=18.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=18.0},["Agent"]="Toji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Uraume"]={["frostcalm"]={["Damage"]=8.0,["Cooldown"]=22.0,["CastLength"]=0.85,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["iceactivation"]={["Cooldown"]=0.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["maximumtechniquefrostcalm"]={["Damage"]=25.0,["Cooldown"]=26.0,["CastLength"]=2.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["frostcalmmax"]={["Damage"]=25.0,["Cooldown"]=26.0,["CastLength"]=2.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["frostcombo"]={["Radius"]=20.0,["HoldTime"]=0.2,["Cooldown"]=21.0,["PvE"]={["Radius"]=20.0},["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["icedaggers"]={["Damage"]=6.5,["Radius"]=22.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=22.0,["Damage"]=4.0},["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["icefall"]={["Cooldown"]=26.0,["CastLength"]=2.6833,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["iceformation"]={["Radius"]=20.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=20.0},["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["icesheet"]={["Cooldown"]=0.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["iceberg"]={["Damage"]=65.0,["Cooldown"]=50.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["glaciercrash"]={["Damage"]=65.0,["Cooldown"]=50.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["cryoblizzard"]={["Cooldown"]=26.0,["CastLength"]=2.6833,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["uraumeiceskate"]={["Cooldown"]=0.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["cryoskate"]={["Cooldown"]=0.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["frostwhirl"]={["Cooldown"]=18.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["uraumespinkick"]={["Cooldown"]=18.0,["Agent"]="Uraume",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Yuji"]={["bloodmanipulation"]={["Damage"]=7.0,["Radius"]=20.0,["Range"]=20.0,["Cooldown"]=22.0,["PvE"]={["Radius"]=20.0,["Damage"]=7.0},["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["piercingblood"]={["Cooldown"]=22.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["cursedsweep"]={["Cooldown"]=19.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["kokusen"]={["Cooldown"]=19.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["flyingkick"]={["Damage"]=3.0,["Radius"]=18.0,["Cooldown"]=16.0,["PvE"]={["Radius"]=18.0,["Damage"]=3.0},["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["kicks"]={["Damage"]=3.0,["Radius"]=18.0,["Cooldown"]=16.0,["PvE"]={["Radius"]=18.0,["Damage"]=3.0},["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["multipiercingblood"]={["Cooldown"]=22.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["partytablekick"]={["Damage"]=1.0,["HoldTime"]=0.35,["Cooldown"]=18.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["cyclonekick"]={["Damage"]=1.0,["HoldTime"]=0.35,["Cooldown"]=18.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["beatdown"]={["Radius"]=18.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=18.0},["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["shinjukubeatdown"]={["Radius"]=18.0,["Cooldown"]=0.0,["PvE"]={["Radius"]=18.0},["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["soulshrine"]={["Cooldown"]=0.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["mybrother"]={["Cooldown"]=0.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["truepotential"]={["Damage"]=6.0,["Radius"]=22.0,["Endlag"]=0.45,["Cooldown"]=0.0,["PvE"]={["Radius"]=22.0,["Damage"]=6.0},["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["8blackflash"]={["Damage"]=6.0,["Radius"]=22.0,["Endlag"]=0.45,["Cooldown"]=0.0,["PvE"]={["Radius"]=22.0,["Damage"]=6.0},["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["domain"]={["Cooldown"]=7.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["yujidomain"]={["Cooldown"]=7.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=true},["yujipillar"]={["Cooldown"]=17.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["pillarslice"]={["Cooldown"]=17.0,["Agent"]="Yuji",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Yuta"]={["loveburst"]={["Endlag"]=0.4,["Cooldown"]=0.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["circlecuts"]={["Endlag"]=0.4,["Cooldown"]=0.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["fullblitzcounter"]={["Endlag"]=0.4,["Cooldown"]=0.0,["Agent"]="Yuta",["IsCounter"]=true,["IsHeal"]=false,["IsDomain"]=false},["copy"]={["Range"]=18.0,["Endlag"]=0.4,["Cooldown"]=0.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["throw"]={["Range"]=18.0,["Endlag"]=0.4,["Cooldown"]=0.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["purelove"]={["Range"]=25.0,["Endlag"]=0.6,["Cooldown"]=30.0,["CastLength"]=2.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["dontmove"]={["Range"]=25.0,["Endlag"]=0.6,["Cooldown"]=30.0,["CastLength"]=2.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["jacobsladder"]={["Range"]=100.0,["Endlag"]=0.35,["Cooldown"]=0.0,["CastLength"]=2.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["lovecombo"]={["Range"]=100.0,["Endlag"]=0.35,["Cooldown"]=0.0,["CastLength"]=2.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["multislash"]={["Endlag"]=0.6,["Cooldown"]=25.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["thinicebreaker"]={["Endlag"]=0.6,["Cooldown"]=25.0,["Agent"]="Yuta",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}},["Zombie"]={["zombieemerge"]={["Cooldown"]=4.0,["Agent"]="Zombie",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["emerge"]={["Cooldown"]=4.0,["Agent"]="Zombie",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["zombiesummon"]={["Agent"]="Zombie",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["summon"]={["Agent"]="Zombie",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["zombieswipe"]={["Agent"]="Zombie",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["swipe"]={["Agent"]="Zombie",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["tackle"]={["Agent"]="Zombie",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false},["zombietackle"]={["Agent"]="Zombie",["IsCounter"]=false,["IsHeal"]=false,["IsDomain"]=false}}}

-- UI fallback for executors that cannot require the game's ModuleScripts.
-- Paths, cooldown fields, card keys and summary titles come from the supplied place.
do
    local keyCodes = { Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three, Enum.KeyCode.Four,
        Enum.KeyCode.Five, Enum.KeyCode.Six, Enum.KeyCode.Seven, Enum.KeyCode.Eight, Enum.KeyCode.Nine, Enum.KeyCode.Zero }
    local heldKeys, clicked = {}, nil
    local skillRetry = {}
    local skillWatch = {}
    local offerRoot, offerAt, offerNext, offerAttempts
    local summaryRoot, summaryAt, replayNext, replayAttempts
    local function text(value) return tostring(value or ""):gsub("<.->", "") end
    local function normalized(value) return text(value):lower():gsub("[^%w]", "") end
    local function visible(object)
        if not object or not object.Parent then return false end
        local current = object
        while current and current ~= playerGui do
            if current:IsA("GuiObject") and not current.Visible then return false end
            if current:IsA("ScreenGui") and not current.Enabled then return false end
            if current:IsA("CanvasGroup") and current.GroupTransparency >= 0.98 then return false end
            current = current.Parent
        end
        return true
    end
    local function interface()
        local run = playerGui:FindFirstChild("PVERun")
        return run and run:FindFirstChild("Interface")
    end
    function nativeUI.key(index,hold)
        local key=keyCodes[index]
        if not key or UserInputService:GetFocusedTextBox() or heldKeys[key] then return false end
        local ok,release=clientInput.key(key)
        if not ok then return false end
        heldKeys[key]=release
        local attempts=0
        local function finish()
            if heldKeys[key]==release then
                local released=pcall(release)
                if released then heldKeys[key]=nil end
                attempts+=1
                if not released and alive and attempts<12 then table.insert(workers,task.delay(0.12,finish)) end
            end
        end
        table.insert(workers,task.delay(hold or 0.12,finish))
        return true
    end

    function nativeUI.inputPoint(camera)
        local view = camera.ViewportSize
        local main = ui.window and ui.window.main
        local points = { {0.85,0.55}, {0.93,0.42}, {0.93,0.65}, {0.07,0.42}, {0.5,0.22}, {0.5,0.45}, {0.3,0.35}, {0.7,0.35}, {0.15,0.25}, {0.85,0.25}, {0.5,0.68} }
        for _, point in ipairs(points) do
            local x,y = math.floor(view.X*point[1]),math.floor(view.Y*point[2])
            local blocked = false
            if main and main.Visible and not ui.window.hidden then
                local p,s = main.AbsolutePosition,main.AbsoluteSize
                blocked = x >= p.X-12 and x <= p.X+s.X+12 and y >= p.Y-56 and y <= p.Y+s.Y+56
            end
            if not blocked then
                local ok, objects = pcall(playerGui.GetGuiObjectsAtPosition, playerGui, x, y)
                if ok then
                    for _, object in ipairs(objects) do
                        if object:IsA("GuiButton") or object:IsA("TextBox") then blocked = true; break end
                    end
                end
            end
            if not blocked then
                telemetry.inputPoint = {x=x,y=y}
                return x,y
            end
        end
        return nil,nil
    end
    local function interactable(button)
        if not visible(button) or not button:IsA("GuiButton") or button.Active==false then return false end
        local ok,value=pcall(function() return button.Interactable end)
        return not ok or value~=false
    end
    local function click(button,alternate,hold)
        if not interactable(button) or UserInputService:GetFocusedTextBox() or clicked then return false end
        if ui.window and not ui.window.hidden then
            if not ui.window.animating and type(ui.window.Hide)=="function" then ui.window:Hide() end
            return false
        end
        if ui.window and ui.window.animating then return false end
        local p,s=button.AbsolutePosition,button.AbsoluteSize
        local x,y=p.X+s.X*0.5,p.Y+s.Y*0.5
        if alternate then
            local ok,inset=pcall(function() return game:GetService("GuiService"):GetGuiInset() end)
            if ok then x+=inset.X;y+=inset.Y end
        end
        local camera=Workspace.CurrentCamera
        if not camera or s.X<=0 or s.Y<=0 or x<0 or y<0 or x>camera.ViewportSize.X or y>camera.ViewportSize.Y then return false end
        setAttack(false)
        local ok,release=clientInput.pointer(x,y,false)
        if not ok then return false end
        clicked={release=release}
        local pending=clicked
        local attempts=0
        local function finish()
            if clicked~=pending then return end
            if pcall(release) then clicked=nil;return end
            attempts+=1
            if alive and attempts<12 then table.insert(workers,task.delay(0.12,finish)) end
        end
        table.insert(workers,task.delay(hold or 0.08,finish))
        return true
    end
    local function activateReplayButton(button,attempt)
        if not interactable(button) or UserInputService:GetFocusedTextBox() then return false end
        -- A second route activates the SAME visible button's own Activated
        -- signal. Never call sendDecision, RunDecision or teleport here.
        if attempt%2==1 and type(firesignal)=="function" then
            local ok=pcall(firesignal,button.Activated,nil,1)
            if ok then telemetry.replayInput="Button.Activated";return true end
        end
        local sent=click(button,attempt%2==1)
        if sent then telemetry.replayInput="Pointer click" end
        return sent
    end

    local function cardDefinition(card)
        local labels,title,seenTitles = {},{},{}
        for _, object in ipairs(card:GetDescendants()) do
            if object:IsA("TextLabel") and object.Text~="" then
                local value = text(object.Text)
                table.insert(labels,value)
                local ancestor = object
                while ancestor and ancestor~=card do
                    if ancestor.Name=="Title" then if not seenTitles[value] then table.insert(title,value);seenTitles[value]=true end;break end
                    ancestor=ancestor.Parent
                end
            end
        end
        local name=table.concat(title," ")
        local definition=uiCardData[normalized(name)]
        if not definition then
            local all=normalized(table.concat(labels," "))
            for token,known in pairs(uiCardData) do
                if #token>4 and all:find(token,1,true) then definition=known; break end
            end
        end
        definition=definition and table.clone(definition) or {Id=name,Name=name,Stats={}}
        definition.Description=table.concat(labels," ")
        return definition
    end
    local skillFailures={}
    local castSession,lastLayout
    local function cooldown(slot)
        local label=slot and slot:FindFirstChild("cooldownNumber")
        return label and tonumber(text(label.Text):match("(%d+%.?%d*)")) or 0
    end
    function nativeUI.resetCombat()
        skillRetry={};skillWatch={};skillFailures={};castSession=nil;lastLayout=nil
    end
    function nativeUI.getSkills(now,ignoreCastLock)
        local hotbar=playerGui:FindFirstChild("Hotbar")
        local panel=hotbar and hotbar:FindFirstChild("Interface")
        local buttons=panel and panel:FindFirstChild("buttons")
        local ready,total,slots,signature,votes={},0,{},{},{}
        if not buttons or nativeUI.overlayBusy then return ready,total end
        for _,slot in ipairs(buttons:GetChildren()) do
            local index=tonumber(slot.Name)
            local label=slot:FindFirstChild("slotName")
            if not index or not keyCodes[index] or not label or label.Text=="" or not visible(slot) then continue end
            local name=text(label.Text)
            table.insert(slots,{index=index,name=name,button=slot})
            table.insert(signature,tostring(index).."="..normalized(name))
            for agent,data in pairs(uiSkillByAgent) do
                if data[normalized(name)] then votes[agent]=(votes[agent] or 0)+1 end
            end
        end
        table.sort(signature)
        local layout=table.concat(signature,";")
        if lastLayout~=layout then
            skillRetry={};skillWatch={};skillFailures={};lastLayout=layout
            nativeUI.hotbarSignature=layout
        end
        local bestAgent,bestVotes
        for agent,count in pairs(votes) do
            if not bestVotes or count>bestVotes or count==bestVotes and agent<bestAgent then bestAgent,bestVotes=agent,count end
        end
        nativeUI.characterName=bestAgent or "Hotbar hiện tại"
        for _,entry in ipairs(slots) do
            total+=1
            local locked=entry.button:FindFirstChild("CastCrippleOverlay")
            if not ignoreCastLock and locked and locked.Visible or cooldown(entry.button)>0 or now<(skillRetry[entry.index] or 0) then continue end
            local token=normalized(entry.name)
            local agentData=bestAgent and uiSkillByAgent[bestAgent]
            local data=table.clone(agentData and agentData[token] or uiSkillData[token] or {})
            data.UIKey=entry.index
            if token:find("counter",1,true) then data.IsCounter=true end
            entry.data=data
            table.insert(ready,entry)
        end
        table.sort(ready,function(a,b) return a.index<b.index end)
        return ready,total
    end
    function nativeUI.isCasting()
        local hotbar=playerGui:FindFirstChild("Hotbar")
        local panel=hotbar and hotbar:FindFirstChild("Interface")
        local buttons=panel and panel:FindFirstChild("buttons")
        local count,blocked=0,0
        if buttons then for _,slot in ipairs(buttons:GetChildren()) do
            local label=slot:FindFirstChild("slotName")
            if tonumber(slot.Name) and label and label.Text~="" then
                count+=1
                local overlay=slot:FindFirstChild("CastCrippleOverlay")
                if overlay and overlay.Visible then blocked+=1 end
            end
        end end
        return count>0 and count==blocked
    end
    function nativeUI.skillBusy(now)
        if not castSession then return false end
        if castSession.character~=player.Character or now>=castSession.deadline then castSession=nil;return false end
        if now<castSession.softUntil then return true end
        if nativeUI.isCasting() then return true end
        castSession=nil;return false
    end
    function nativeUI.activateSkill(slot,now)
        local hold=math.clamp(tonumber(slot.hold or slot.data.ChargeTime or slot.data.HoldTime) or 0.18,0.12,1.4)
        local sent
        if (skillFailures[slot.index] or 0)>0 and slot.button then sent=click(slot.button,false,hold)
        else sent=nativeUI.key(slot.index,hold) or slot.button and click(slot.button,false,hold) end
        if not sent then return false end
        skillRetry[slot.index]=now+3
        skillWatch[slot.index]={name=slot.name,sentAt=now}
        local duration=math.clamp(hold+(tonumber(slot.data.Endlag or slot.data.NormalEndlag) or 0.5)+0.2,0.45,2.5)
        local long=math.clamp(tonumber(slot.data.CastLength) or duration,0.5,11)
        castSession={character=player.Character,softUntil=now+duration,deadline=now+math.max(duration+1,long+1)}
        telemetry.skillKeyRequests=(telemetry.skillKeyRequests or 0)+1
        return true
    end
    function nativeUI.observeSkills(now)
        local hotbar=playerGui:FindFirstChild("Hotbar")
        local panel=hotbar and hotbar:FindFirstChild("Interface")
        local buttons=panel and panel:FindFirstChild("buttons")
        for index,pending in pairs(skillWatch) do
            local slot=buttons and buttons:FindFirstChild(tostring(index))
            if cooldown(slot)>0.95 then
                telemetry.skillUICooldownAcknowledgements=(telemetry.skillUICooldownAcknowledgements or 0)+1
                telemetry.lastSkillAcknowledged=pending.name
                skillFailures[index]=0;skillWatch[index]=nil
            elseif now-pending.sentAt>1.6 then
                skillFailures[index]=(skillFailures[index] or 0)+1;skillWatch[index]=nil
            end
        end
    end

    function nativeUI.roundStep(now)
        local root=interface()
        nativeUI.overlayBusy=false
        if not root then return end
        local header=root:FindFirstChild("Header")
        nativeUI.observation=nativeUI.observation or {}
        if header and header:IsA("TextLabel") then
            local value=text(header.Text)
            automation.status=value
            nativeUI.observation.header=value
            if telemetry.awaitingReplayTransition and value:match("WAVE%s+1/")
                and value~=telemetry.replayHeaderBefore then
                telemetry.uiReplayTransitions=(telemetry.uiReplayTransitions or 0)+1
                telemetry.awaitingReplayTransition=false
            end
        end
        local held=root:FindFirstChild("HeldStrip")
        local ids={}
        if held then for _,item in ipairs(held:GetChildren()) do
            if item:IsA("GuiObject") then table.insert(ids,item.Name) end
        end end
        nativeUI.observation.heldCards=ids
        local picker=root:FindFirstChild("AugmentPicker")
        local row=picker and picker:FindFirstChild("Row")
        local cards={}
        if row then for _,card in ipairs(row:GetChildren()) do
            local index=tonumber(card.Name:match("^Card(%d+)$"))
            if index and card:IsA("GuiButton") then table.insert(cards,{card=card,index=index}) end
        end end
        if #cards>0 then
            nativeUI.overlayBusy=true
            automation.paused="Đang chọn card · UI gốc"
            if row~=offerRoot then offerRoot,offerAt,offerNext,offerAttempts=row,now,now+2.2,0 end
            if settings.autoCards and now>=offerNext and offerAttempts<6 then
                local best
                for _,entry in ipairs(cards) do
                    if not visible(entry.card) or not entry.card.Selectable then continue end
                    local definition=cardDefinition(entry.card)
                    local gem=automation.isGemReward(definition)
                    local score=automation.scoreCard(definition)+(settings.preferGems and gem and 1000000 or 0)
                    if not best or score>best.score then best={index=entry.index,card=entry.card,id=definition.Id,name=definition.Name,score=score,gem=gem} end
                end
                if best then
                    setAttack(false)
                    if nativeUI.key(best.index,0.12) or click(best.card,offerAttempts%2==1) then
                        offerNext,offerAttempts=now+1.2,offerAttempts+1
                        automation.cardStatus="Đã gửi chọn "..best.name..(best.gem and " · tăng gem" or " · ưu tiên DPS")
                        telemetry.uiCardRequests=(telemetry.uiCardRequests or 0)+1
                        telemetry.lastCardRequested={id=best.id,name=best.name,index=best.index,gem=best.gem}
                    end
                end
            end
        else offerRoot=nil end
        local summary=root:FindFirstChild("Summary")
        if not summary or not visible(summary) then summaryRoot=nil;nativeUI.observation.vote=nil;return end
        nativeUI.overlayBusy=true
        automation.paused="Vòng chơi đã kết thúc"
        local complete,failed,seconds=false,false,nil
        for _,object in ipairs(summary:GetDescendants()) do
            if object:IsA("TextLabel") and visible(object) then
                local value=text(object.Text)
                if value:upper()=="RUN COMPLETE" and object.TextTransparency<0.95 then complete=true end
                if value:upper()=="RUN FAILED" and object.TextTransparency<0.95 then failed=true end
                if object.Name=="Seconds" then seconds=tonumber(value:match("(%d+%.?%d*)")) end
            end
        end
        if summary~=summaryRoot then summaryRoot,summaryAt,replayNext,replayAttempts=summary,now,now+0.8,0;nativeUI.observation.vote=nil end
        local returnNode=summary:FindFirstChild("Return",true)
        local replayNode=summary:FindFirstChild("Replay",true)
        local userName=tostring(player.UserId)
        if returnNode and returnNode:FindFirstChild(userName,true) then
            nativeUI.observation.vote="Return"
            automation.status="Bạn đã chọn về sảnh"; return
        end
        if replayNode and replayNode:FindFirstChild(userName,true) then
            nativeUI.observation.vote="Replay"
            automation.status="Game đã nhận Replay · UI gốc"; return
        end
        if not settings.autoReplay or not (complete or failed) or seconds~=nil and seconds<=0
            or not replayNode or now<replayNext or replayAttempts>=5 then return end
        local button=replayNode:IsA("GuiButton") and replayNode or replayNode:FindFirstChildWhichIsA("GuiButton",true)
        if button and activateReplayButton(button,replayAttempts) then
            replayAttempts+=1;replayNext=now+2
            telemetry.uiReplayRequests=(telemetry.uiReplayRequests or 0)+1
            telemetry.awaitingReplayTransition=true
            telemetry.uiReplayOutcome=failed and "Failed" or "Completed"
            telemetry.replayHeaderBefore=nativeUI.observation.header
            automation.status="Đã bấm Replay sau "..(failed and "thua" or "thắng").." · chờ game"
        end
    end
    function nativeUI.awakeningState()
        local container=playerGui:FindFirstChild("HUDContainer",true)
        local bar=container and container:FindFirstChild("AwakeningBar")
        local button=container and container:FindFirstChild("ActivateButton")
        if not bar or not button or not visible(bar) or not interactable(button) then return {ready=false,source="HUD"} end
        local display=bar:FindFirstChild("AwakeningTextDisplay")
        local label=display and display:FindFirstChild("Text")
        local ready=label and label:IsA("TextLabel") and visible(label) and label.TextTransparency<0.95
            and text(label.Text):lower():gsub("%s+"," "):match("^press to awaken!$")~=nil
        -- Desktop HUD has active effects. Touch HUD omits these effects,
        -- but also removes the full-meter prompt once Awakening starts.
        local glow=bar:FindFirstChild("AwakenThunder") or bar:FindFirstChild("EnergyGlow")
        return {ready=ready==true,active=glow and visible(glow) or false,progress=ready and 100 or nil,button=button,source="HUD"}
    end
    function nativeUI.activateAwakening(state,attempt)
        local current=nativeUI.awakeningState()
        if not current.ready or current.active or current.button~=state.button then return false end
        if attempt%2==0 and type(firesignal)=="function" then
            local ok=pcall(firesignal,current.button.Activated,nil,1)
            if ok then return true end
        end
        return click(current.button,attempt%2==1,0.08)
    end

    function nativeUI.cleanup()
        for _,release in pairs(heldKeys) do pcall(release) end
        table.clear(heldKeys)
        if clicked then pcall(clicked.release);clicked=nil end
    end
end


-- Client positioning and NPC hurtbox size. Server damage remains authoritative.
do
    local originals = setmetatable({}, {__mode="k"})
    local nextUpdate=0
    local function hurtbox(model)
        local part=model:FindFirstChild("NPCHurtbox",true)
        return part and part:IsA("BasePart") and part or nil
    end
    function overhead.originalSize(part)
        local entry=originals[part]
        return entry and entry.original or part.Size
    end
    function overhead.restoreHitboxes()
        for part,entry in pairs(originals) do
            if part.Parent and part.Size==entry.applied then part.Size=entry.original end
            originals[part]=nil
        end
        telemetry.expandedHitboxes=0
    end
    function overhead.hitboxStep(now)
        if now<nextUpdate then return end
        nextUpdate=now+0.25
        if not settings.expandHitbox or not settings.enabled then overhead.restoreHitboxes();return end
        local active={}
        local multiplier=math.clamp(tonumber(settings.hitboxScale) or 1.5,1,2.5)
        for model in pairs(candidates) do
            local part=hurtbox(model)
            if not part or part.CanCollide or not npcAlive(model) then continue end
            local entry=originals[part]
            if not entry then entry={original=part.Size}; originals[part]=entry
            elseif part.Size~=entry.applied then entry.original=part.Size end
            local size=entry.original
            entry.applied=Vector3.new(math.max(size.X,math.min(24,size.X*multiplier)),
                math.max(size.Y,math.min(24,size.Y*multiplier)),math.max(size.Z,math.min(24,size.Z*multiplier)))
            if part.Size~=entry.applied then part.Size=entry.applied end
            active[part]=true
        end
        local count=0
        for part,entry in pairs(originals) do
            if not active[part] then
                if part.Parent and part.Size==entry.applied then part.Size=entry.original end
                originals[part]=nil
            else count+=1 end
        end
        telemetry.expandedHitboxes=count
    end
    function overhead.distance(model,point)
        local box=hurtbox(model)
        if not box then local part=npcRoot(model);return part and (part.Position-point).Magnitude or math.huge end
        local half=overhead.originalSize(box)*0.5
        local localPoint=box.CFrame:PointToObjectSpace(point)
        local closest=box.CFrame:PointToWorldSpace(Vector3.new(math.clamp(localPoint.X,-half.X,half.X),
            math.clamp(localPoint.Y,-half.Y,half.Y),math.clamp(localPoint.Z,-half.Z,half.Z)))
        return (closest-point).Magnitude
    end
    function overhead.canBlock(model)
        local action=tostring(model:GetAttribute("NPCActionAnimation") or ""):lower()
        local kind=tostring(model:GetAttribute("NPCArchetype") or model.Name):lower()
        return action:find("block",1,true)~=nil or action:find("guard",1,true)~=nil
            or kind:find("fighter",1,true)~=nil or model:GetAttribute("Blocking")==true
    end
end

-- Exact boss animation IDs from the supplied AnimationData.
-- Guards the native CameraCutscene entry; never stops the boss's animation.
do
    local scenes={
        ["131129673890114"]="Dabura intro",["111223663167727"]="Dabura phase 2",
        ["114301092021158"]="Finger Bearer intro",["87128278602342"]="Finger Bearer phase 2",
        ["139427332331210"]="Eso Wing King",
    }
    local cameras={
        ["101338578685242"]="Dabura intro",["140448965521308"]="Dabura phase 2",
        ["74941950042781"]="Finger Bearer intro",["108368450825770"]="Finger Bearer phase 2",
    }
    local watched,active={},setmetatable({}, {__mode="k"})
    local stopped=setmetatable({}, {__mode="k"})
    local guardedCharacter,originalAttribute
    local function animationId(track)
        return track.Animation and tostring(track.Animation.AnimationId):match("%d+") or nil
    end
    local function releaseGuard()
        if guardedCharacter and guardedCharacter.Parent and guardedCharacter:GetAttribute("CameraCutscene")==true then
            guardedCharacter:SetAttribute("CameraCutscene",originalAttribute)
        end
        guardedCharacter,originalAttribute=nil,nil
    end
    local function guard()
        local char=player.Character
        if guardedCharacter and guardedCharacter~=char then releaseGuard() end
        if char and char.Parent and not char:GetAttribute("CameraCutscene") then
            guardedCharacter,originalAttribute=char,char:GetAttribute("CameraCutscene")
            char:SetAttribute("CameraCutscene",true)
        end
    end
    local function onTrack(model,track)
        if not gameContext.pve or not settings.skipBossCutscene or Players:GetPlayerFromCharacter(model) then return end
        local name=scenes[animationId(track)]
        if not name or active[track] then return end
        active[track]={model=model,name=name,expires=os.clock()+45}
        telemetry.bossSceneDetections=(telemetry.bossSceneDetections or 0)+1
        telemetry.lastBossScene=name
        guard()
    end
    function cutscenes.watch(model)
        if watched[model] or Players:GetPlayerFromCharacter(model) then return end
        local entry={connections={},animators={}}
        watched[model]=entry
        local function addAnimator(object)
            if not object:IsA("Animator") or entry.animators[object] then return end
            entry.animators[object]=true
            table.insert(entry.connections,object.AnimationPlayed:Connect(function(track) onTrack(model,track) end))
            for _,track in ipairs(object:GetPlayingAnimationTracks()) do onTrack(model,track) end
        end
        table.insert(entry.connections,model.DescendantAdded:Connect(addAnimator))
        for _,object in ipairs(model:GetDescendants()) do addAnimator(object) end
    end
    function cutscenes.skipNow()
        local camera=Workspace.CurrentCamera
        if not camera or camera.CameraType~=Enum.CameraType.Scriptable then return false end
        -- These camera tracks have native Stopped -> Trove cleanup callbacks.
        -- Eso's custom camera is guarded before entry; its track is not stopped.
        local subject=camera.CameraSubject
        local rig=subject and subject:FindFirstAncestorOfClass("Model")
        if not rig or rig.Parent~=Workspace or Players:GetPlayerFromCharacter(rig) or hasNPCSource(rig) then return false end
        local controller=rig:FindFirstChildOfClass("AnimationController") or rig:FindFirstChildOfClass("Humanoid")
        local animator=controller and controller:FindFirstChildOfClass("Animator")
        if not animator then return false end
        for _,track in ipairs(animator:GetPlayingAnimationTracks()) do
            local name=cameras[animationId(track)]
            if name and track.IsPlaying and track.Length>0 and not stopped[track] then
                local ok=pcall(track.Stop,track,0)
                if ok then
                    stopped[track]=true
                    telemetry.cutsceneStopRequests=(telemetry.cutsceneStopRequests or 0)+1
                    telemetry.lastBossScene=name
                    cutscenes.awaitingCamera=true
                    return true
                end
            end
        end
        return false
    end
    function cutscenes.isBossScene(model)
        for track,entry in pairs(active) do
            if entry.model==model and track.IsPlaying and os.clock()<entry.expires then return true end
        end
        return false
    end
    function cutscenes.step(now)
        for model,entry in pairs(watched) do
            if not model:IsDescendantOf(Workspace) or not candidates[model] then
                for _,connection in ipairs(entry.connections) do connection:Disconnect() end
                watched[model]=nil
            end
        end
        if not settings.skipBossCutscene then releaseGuard();table.clear(active);return end
        local any=false
        for track,entry in pairs(active) do
            if entry.model.Parent and track.IsPlaying and now<entry.expires then any=true
            else active[track]=nil end
        end
        if any then guard() else releaseGuard() end
        cutscenes.skipNow()
        local camera=Workspace.CurrentCamera
        if cutscenes.awaitingCamera and camera and camera.CameraType==Enum.CameraType.Custom then
            telemetry.cutsceneCameraRestorations=(telemetry.cutsceneCameraRestorations or 0)+1
            cutscenes.awaitingCamera=false
        end
    end
    function cutscenes.cleanup()
        releaseGuard()
        table.clear(active)
        for model,entry in pairs(watched) do
            for _,connection in ipairs(entry.connections) do connection:Disconnect() end
            watched[model]=nil
        end
    end
    for model in pairs(candidates) do cutscenes.watch(model) end
end

-- Release the original game's touch mouse-lock through its own camera
-- handler when available. The fallback is limited to identified lock state;
-- Scriptable skill/boss cameras are left to their own cleanup callbacks.
do
    local controlled,saved,handlerSeen
    local lastProbe=0
    local function handler()
        local controller=modules.Character
        if controller and controller.Character==character then
            local value=controller.CameraHandler
            if type(value)=="table" and value.Character==character then return value end
        end
    end
    local function lockBillboard()
        for _,object in ipairs(playerGui:GetChildren()) do
            if object:IsA("BillboardGui") and object.Name=="LockOnBillboard" and object.Enabled then return object end
        end
    end
    function cameraGuard.release()
        if controlled and saved then
            -- Restore only properties still holding our assigned value.
            pcall(function()
                if UserInputService.MouseBehavior==Enum.MouseBehavior.Default then UserInputService.MouseBehavior=saved.mouse end
                local userSettings=UserSettings():GetService("UserGameSettings")
                if userSettings.RotationType==Enum.RotationType.MovementRelative then userSettings.RotationType=saved.rotation end
            end)
        end
        controlled,saved,handlerSeen=nil,nil,nil
        telemetry.cameraUnlocked=false
    end
    function cameraGuard.step(now)
        if not alive or not settings.enabled or not settings.freeCamera or not character or not humanoid or humanoid.Health<=0 then
            cameraGuard.release();return
        end
        local camera=Workspace.CurrentCamera
        if not camera or camera.CameraType==Enum.CameraType.Scriptable then return end
        if not controlled then
            local ok,rotation=pcall(function() return UserSettings():GetService("UserGameSettings").RotationType end)
            saved={mouse=UserInputService.MouseBehavior,rotation=ok and rotation or Enum.RotationType.MovementRelative}
            controlled=true
        end
        local value=handler()
        local locked=value and value.ActiveLockTarget
        if value and (locked or value~=handlerSeen or camera.CameraType==Enum.CameraType.Track) then
            if locked and type(value.TargetLockOn)=="function" then pcall(value.TargetLockOn,value) end
            if type(value.SetMouseLock)=="function" then pcall(value.SetMouseLock,value,false) end
            handlerSeen=value
        end
        if now-lastProbe>=0.2 then
            lastProbe=now
            local billboard=lockBillboard()
            if billboard then
                -- This is the exact binding in the supplied CameraHandler.
                pcall(RunService.UnbindFromRenderStep,RunService,"CharacterLock")
                billboard.Enabled=false;billboard.Adornee=nil
                telemetry.cameraLockReleases=(telemetry.cameraLockReleases or 0)+1
            end
        end
        if camera.CameraType==Enum.CameraType.Track or camera.CameraType==Enum.CameraType.Attach then
            camera.CameraType=Enum.CameraType.Custom
            camera.CameraSubject=humanoid
        end
        local subject=camera.CameraSubject
        if not subject or subject:IsA("Humanoid") and (not subject.Parent or subject.Health<=0) then
            camera.CameraSubject=humanoid
        end
        if UserInputService.MouseBehavior~=Enum.MouseBehavior.Default then
            UserInputService.MouseBehavior=Enum.MouseBehavior.Default
        end
        pcall(function()
            local userSettings=UserSettings():GetService("UserGameSettings")
            if userSettings.RotationType~=Enum.RotationType.MovementRelative then userSettings.RotationType=Enum.RotationType.MovementRelative end
        end)
        telemetry.cameraUnlocked=camera.CameraType==Enum.CameraType.Custom
        telemetry.cameraMode=tostring(camera.CameraType)
    end
end

-- Keep the body upright. Camera aiming is independent of body orientation.
do
    local lastModel,lastAngle,lastMode
    local lastMove=-math.huge
    local evadeUntil,radialUntil=0,0
    function pursuit.damaged(now) evadeUntil=math.max(evadeUntil,now+1.2) end
    local rearAngles={0,math.rad(25),math.rad(-25),math.rad(50),math.rad(-50),math.rad(70),math.rad(-70)}
    function pursuit.reset()
        lastModel,lastAngle,lastMode=nil,nil,nil;lastMove=-math.huge;evadeUntil,radialUntil=0,0
    end
    function pursuit.isBoss(model)
        return model:GetAttribute("NPCBossTitle")~=nil or model:GetAttribute("NPCBossPhase")~=nil
    end
    function pursuit.upright(position,forward)
        forward=Vector3.new(forward.X,0,forward.Z)
        if forward.Magnitude<0.05 then forward=Vector3.new(0,0,-1) end
        return CFrame.lookAt(position,position+forward.Unit,Vector3.yAxis)
    end
    function pursuit.isThreat(model,position)
        if not npcAlive(model) or model:GetAttribute("NPCStunned")==true then return false,false end
        local part=npcRoot(model)
        local action=tostring(model:GetAttribute("NPCActionAnimation") or ""):lower()
        if not part or action=="" or ({idle=true,run=true,walk=true,block=true,stun=true,dead=true,death=true,spawn=true})[action]
            or action:find("intro",1,true) or action:find("phase",1,true) or action:find("awaken",1,true) then return false,false end
        local distance=(part.Position-position).Magnitude
        local radial=action:find("domain",1,true) or action:find("explos",1,true) or action:find("shockwave",1,true)
            or action:find("meteor",1,true) or action:find("aura",1,true) or action:find("roar",1,true)
        if radial then
            local horizontal=Vector3.new(position.X-part.Position.X,0,position.Z-part.Position.Z).Magnitude
            return horizontal<=32,horizontal<=32
        end
        if distance>32 then return false,false end
        local toward=Vector3.new(position.X-part.Position.X,0,position.Z-part.Position.Z)
        return toward.Magnitude<0.1 or flatForward(part):Dot(toward.Unit)>0.15,false
    end
    function pursuit.threat(now)
        local nearest,nearestDistance,radial
        for model in pairs(candidates) do
            local threatens,isRadial=pursuit.isThreat(model,root.Position)
            if threatens then
                local d=(npcRoot(model).Position-root.Position).Magnitude
                if not nearestDistance or d<nearestDistance then nearest,nearestDistance,radial=model,d,isRadial end
            end
        end
        return nearest,radial==true
    end
    function pursuit.hoverFrame(model,part,evade)
        prepareQueries(model)
        local box=model:FindFirstChild("NPCHurtbox",true)
        local top=part.Position.Y+3
        if box and box:IsA("BasePart") then top=math.max(top,box.Position.Y+overhead.originalSize(box).Y*0.5) end
        local head=model:FindFirstChild("Head",true)
        if head and head:IsA("BasePart") then top=math.max(top,head.Position.Y+head.Size.Y*0.5) end
        local standing,clearance=characterClearance()
        local y=math.max(part.Position.Y+8,top+standing+0.9)
        if evade then y=math.max(y,part.Position.Y+38) end
        local position=Vector3.new(part.Position.X,y,part.Position.Z)
        local frame=pursuit.upright(position,flatForward(part))
        if #Workspace:GetPartBoundsInBox(frame,clearance,spaceParams)>0 then return nil end
        return frame
    end
    function pursuit.rearFrame(model,part)
        prepareQueries(model)
        local forward=flatForward(part)
        local box=model:FindFirstChild("NPCHurtbox",true)
        local depth=box and box:IsA("BasePart") and overhead.originalSize(box).Z or part.Size.Z
        local distance=math.clamp(depth*0.5+root.Size.Z*0.5+0.9,3.8,13)
        local best,bestScore,bestAngle
        for _,angle in ipairs(rearAngles) do
            local rear=CFrame.Angles(0,angle,0):VectorToWorldSpace(-forward)
            local point=part.Position+rear*distance
            local frame=groundedFrame(point,-rear,10,64,part.Position.Y+4)
            if not frame then
                local _,clearance=characterClearance()
                local air=pursuit.upright(point+Vector3.new(0,1.5,0),-rear)
                if #Workspace:GetPartBoundsInBox(air,clearance,spaceParams)==0
                    and not Workspace:Raycast(air.Position,part.Position-air.Position,groundParams) then frame=air end
            end
            if frame then
                local score=-math.abs(angle)*3
                if lastModel==model and lastAngle==angle then score+=4 end
                if settings.dodge then
                    for other in pairs(candidates) do
                        if pursuit.isThreat(other,frame.Position) then score-=25 end
                    end
                end
                if not bestScore or score>bestScore then best,bestScore,bestAngle=frame,score,angle end
            end
        end
        if best then lastAngle=bestAngle end
        return best
    end
    function pursuit.destination(model,part,danger,radial)
        local mode=settings.followMode
        if settings.dodge and radial then return pursuit.hoverFrame(model,part,true),"Né diện rộng" end
        if mode=="Thẳng trên đầu" then return pursuit.hoverFrame(model,part,false),"Trên đầu" end
        if settings.dodge and (danger or os.clock()<evadeUntil) then
            local frame=pursuit.hoverFrame(model,part,false)
            if frame then return frame,"Né trên đầu" end
        end
        if mode=="Tự động né đòn" then
            local frame=pursuit.hoverFrame(model,part,false)
            if frame then
                local action=tostring(model:GetAttribute("NPCActionAnimation") or ""):lower()
                if model:GetAttribute("Blocking")==true or action:find("block",1,true) or action:find("guard",1,true) then
                    local offset=frame.Position-flatForward(part)*3.8
                    local _,clearance=characterClearance()
                    local shifted=pursuit.upright(offset,flatForward(part))
                    if #Workspace:GetPartBoundsInBox(shifted,clearance,spaceParams)==0 then return shifted,"Trên đầu lệch sau" end
                end
                return frame,"Trên đầu"
            end
        end

        local rear=pursuit.rearFrame(model,part)
        if rear then return rear,"Sau lưng" end
        return pursuit.hoverFrame(model,part,false),"Trên đầu"
    end
    function pursuit.castOwnsMotion()
        if root.Anchored or character:GetAttribute("CameraCutscene")==true then return true end
        local camera=Workspace.CurrentCamera
        if camera and camera.CameraType==Enum.CameraType.Scriptable then return true end
        for _,object in ipairs(root:GetChildren()) do
            if object~=positionAlign and object~=orientationAlign and
                (object:IsA("BodyMover") or object:IsA("LinearVelocity") or object:IsA("AlignPosition")
                or object:IsA("VectorForce")) then return true end
        end
        return false
    end
    function pursuit.move(model,part,now,danger,radial)
        if settings.dodge and danger then evadeUntil=math.max(evadeUntil,now+0.65) end
        if settings.dodge and radial then radialUntil=math.max(radialUntil,now+1) end
        local frame,mode=pursuit.destination(model,part,danger,radial or now<radialUntil)
        if not frame then notice("follow","Đang tìm khoảng trống quanh mục tiêu");setAttack(false);return false end
        notices.follow=nil
        local errorDistance=(root.Position-frame.Position).Magnitude
        if now-lastMove>=0.035 then
            if savedAutoRotate==nil then savedAutoRotate=humanoid.AutoRotate end
            humanoid.AutoRotate=false
            moveRoot(frame)
            moveTo(frame.Position,frame.Position+frame.LookVector,FARM)
            lastTeleportSucceededAt=now
            lastMove=now
            telemetry.followMoves=(telemetry.followMoves or 0)+1
        end
        lastModel,lastMode=model,mode
        telemetry.followMode=mode;telemetry.followError=errorDistance
        telemetry.followDestination={x=frame.Position.X,y=frame.Position.Y,z=frame.Position.Z}
        telemetry.bodyUpright=math.abs(frame.UpVector.Y-1)<0.001
        return mode~="Né diện rộng" and overhead.distance(model,root.Position)<=9
    end
end

do
    local pending,nextDecision=nil,0
    local rotation=0
    function smart.reset()
        pending=nil;nextDecision=0
        setAttack(false)
    end
    function smart.choose(ready,danger,now)
        local best,bestScore
        local hp=humanoid and humanoid.MaxHealth>0 and humanoid.Health/humanoid.MaxHealth or 1
        local boss=currentTarget and pursuit.isBoss(currentTarget)
        for _,slot in ipairs(ready) do
            if (skillRetryAt[slot.name] or 0)>now then continue end
            local data=slot.data or {}
            local isCounter=data.IsCounter or (tonumber(data.CounterDuration) or 0)>0
            local isHeal=data.IsHeal
            if isCounter and not danger then continue end
            if isHeal and hp>0.55 then continue end
            local pve=data.PvE or {}
            local radius=tonumber(pve.Radius or data.Radius) or 0
            local range=tonumber(pve.Range or data.Range)
            if range and range>0 and currentTarget and overhead.distance(currentTarget,root.Position)>range then continue end
            local hits=1
            if radius>0 then
                hits=0
                for model in pairs(candidates) do
                    if npcAlive(model) and overhead.distance(model,root.Position)<=radius then hits+=1 end
                end
                hits=math.max(1,hits)
            end
            if data.IsDomain and not boss and hits<3 then continue end
            local damage=tonumber(pve.Damage or data.Damage or data.RedRectangleDamage or data.DamagePerHit or data.DamagePerCut or data.FinisherDamage) or 4
            local hold=tonumber(data.ChargeTime or data.HoldTime or data.MaxChargeTime) or 0.18
            if not boss then hold=math.min(hold,0.45) end
            if isCounter then hold=0.15 end
            hold=math.clamp(hold,0.12,1.4)
            local score=damage*math.min(hits,6)/math.max(0.4,hold+(tonumber(data.Endlag or data.NormalEndlag) or 0.45))
            if isCounter then score+=60 end
            if isHeal then score+=100*(1-hp) end
            if data.IsDomain and boss then score+=12 end
            score+=((slot.index-rotation-1)%10)*0.01
            if not bestScore or score>bestScore then best,bestScore=slot,score;slot.hold=hold end
        end
        return best
    end
    function smart.step(now,inRange,danger)
        if not settings.skills or not inRange or not currentTarget or cutscenes.isBossScene and cutscenes.isBossScene(currentTarget) then
            pending=nil;return false
        end
        if clientInput.m1Warmup(now) then return false end
        if activeSkill or nativeUI.skillBusy and nativeUI.skillBusy(now) then setAttack(false);return true end
        if pending then
            setAttack(false)
            if now-pending.at>0.9 then
                pending=nil;nextDecision=now+0.65;return false
            end
            if now-pending.at<0.09 or isCasting() then return true end
            local ready=skillAvailability()
            local slot
            for _,candidate in ipairs(ready) do
                if candidate.index==pending.slot.index and candidate.name==pending.slot.name then slot=candidate;break end
            end
            if not slot then pending=nil;nextDecision=now+0.4;return false end
            slot.hold=pending.slot.hold
            pending=nil
            stopMotion()
            local targetRoot=npcRoot(currentTarget)
            local camera=Workspace.CurrentCamera
            if not settings.freeCamera and targetRoot and camera and (targetRoot.Position-camera.CFrame.Position).Magnitude>0.1 then
                camera.CFrame=CFrame.lookAt(camera.CFrame.Position,targetRoot.Position)
            end
            local ok,accepted=guarded("skill",function()
                if slot.data.UIKey then return nativeUI.activateSkill(slot,now) end
                return modules.Ability:ActivateAbility(slot.name)
            end)
            nextDecision=now+0.45
            if ok and accepted then
                rotation=slot.index
                local duration=math.clamp((slot.hold or 0.18)+(tonumber(slot.data.Endlag or slot.data.NormalEndlag) or 0.5)+0.25,0.55,3)
                activeSkill={name=slot.name,uiKey=slot.data.UIKey~=nil,releaseAt=now+duration}
                telemetry.lastSkillRequested=slot.name
                if not slot.data.UIKey then telemetry.skills+=1 end
                skillRetryAt[slot.name]=now+2
                notices.skill=nil
                return true
            end
            skillRetryAt[slot.name]=now+1.5
            return false
        end
        if now<nextDecision then return false end
        local ready=skillAvailability(true)
        local slot=smart.choose(ready,danger,now)
        if not slot then nextDecision=now+0.25;return false end
        setAttack(false)
        pending={slot=slot,at=now}
        return true
    end
    function smart.recover(now)
        pending=nil
        if not settings.skills or activeSkill or isCasting() or now<nextDecision then return end
        for _,slot in ipairs(skillAvailability()) do
            if slot.data and slot.data.IsHeal then
                slot.hold=0.18
                local ok,accepted=guarded("skill",function()
                    if slot.data.UIKey then return nativeUI.activateSkill(slot,now) end
                    return modules.Ability:ActivateAbility(slot.name)
                end)
                nextDecision=now+1
                if ok and accepted then
                    activeSkill={name=slot.name,uiKey=slot.data.UIKey~=nil,releaseAt=now+0.8}
                    telemetry.lastSkillRequested=slot.name
                end
                return
            end
        end
        nextDecision=now+0.5
    end
    function smart.status()
        if not settings.skills then return "Chỉ dùng M1" end
        if activeSkill then return "Đang dùng "..activeSkill.name end
        if pending then return "Chuẩn bị "..pending.slot.name end
        return telemetry.lastSkillAcknowledged and ("Đã nhận: "..telemetry.lastSkillAcknowledged) or "Tự chọn theo hotbar và cooldown"
    end
end

do
    local stateFile="SonicPVE.autoload.enabled"
    local sourceFile="SonicPVE.autoload.lua"
    function persist.disable()
        if type(writefile)=="function" then pcall(writefile,stateFile,"off") end
    end
    function persist.arm()
        local queue=queue_on_teleport or queueonteleport
        if type(queue)~="function" and type(syn)=="table" then queue=syn.queue_on_teleport end
        if type(queue)~="function" and type(fluxus)=="table" then queue=fluxus.queue_on_teleport end
        persist.available=false
        if type(queue)~="function" or type(readfile)~="function" or type(writefile)~="function" then return end
        local ok,source=pcall(readfile,sourceFile)
        if not ok or type(source)~="string" or not source:find("-- SONIC_PVE_PAYLOAD_V1",1,true) then return end
        if not pcall(writefile,stateFile,"on") then return end
        local environment=type(getgenv)=="function" and getgenv() or _G
        if environment.__SonicPVEQueuedJob==game.JobId then persist.available=true;return end
        local registered=pcall(queue,[=[
            task.spawn(function()
                if not game:IsLoaded() then game.Loaded:Wait() end
                local env=type(getgenv)=="function" and getgenv() or _G
                if env.__SonicPVEAutoloadJob==game.JobId then return end
                local ok,enabled=pcall(readfile,"SonicPVE.autoload.enabled")
                if not ok or enabled~="on" then return end
                local loaded,source=pcall(readfile,"SonicPVE.autoload.lua")
                if not loaded or type(source)~="string" or not source:find("-- SONIC_PVE_PAYLOAD_V1",1,true) then return end
                local chunk=loadstring(source,"SonicPVE")
                if not chunk then return end
                env.__SonicPVEAutoloadJob=game.JobId
                local ran=pcall(chunk)
                if not ran then env.__SonicPVEAutoloadJob=nil end
            end)
        ]=])
        if registered then environment.__SonicPVEQueuedJob=game.JobId;persist.available=true end
    end
end

local controllerAutomationStep = automation.step
automation.step = function(now)
    controllerAutomationStep(now)
    nativeUI.observeSkills(now)
    local store = modules.Run and modules.Run.Store
    if not store or type(store.GetState) ~= "function" then nativeUI.roundStep(now) end
end

-- Repeat normal input; the server still owns stun and attack cooldown.
local nextM1Press, nextM1Release=0,0
local function continuousAttack(enabled,now)
    guarded("input-feedback",function() clientInput.feedback(now,enabled) end)
    if not enabled or not settings.continuousM1 then
        setAttack(enabled);nextM1Press,nextM1Release=0,0;return
    end
    if heldAttack then
        if now>=nextM1Release then setAttack(false);nextM1Press=now+0.04 end
    elseif now>=nextM1Press then
        setAttack(true);nextM1Release=now+0.18
    end
end
local function combatStep(now)
    if not gameContext.pve then
        setAttack(false);releaseSkill();stopMotion()
        statusText="Ngoài map PvE · giữ điều khiển và menu game gốc";return
    end
    if telemetry.step then telemetry.step() end
    if activeSkill and now>=activeSkill.releaseAt then releaseSkill() end
    if not characterReady() then
        setAttack(false);releaseSkill();stopMotion();resetRecovery();smart.reset();pursuit.reset()
        statusText="Đang chờ nhân vật";return
    end
    if awakening.blocking(now) then
        setAttack(false)
        if awakening.yieldMotion() then stopMotion() end
        statusText=awakening.status;return
    end
    if UserInputService:GetFocusedTextBox() then
        setAttack(false);stopMotion();smart.reset();statusText="Tạm dừng khi nhập văn bản";return
    end
    if settings.fly or now<powers.pauseUntil then
        setAttack(false);releaseSkill();stopMotion();smart.reset();resetRecovery()
        statusText=settings.fly and "Bay thủ công · Alt+F để trở lại farm" or "Tạm nhường điều khiển";return
    end
    if not settings.enabled or automation.paused then
        setAttack(false);releaseSkill();stopMotion();resetRecovery();smart.reset()
        statusText=automation.paused or "Farm đang tắt";return
    end
    powers.syncFarm(false)
    if not settings.protectHP and recovering then resetRecovery();stopMotion() end
    if settings.protectHP and recoveryStep(now) then smart.recover(now);return end
    local oldTarget=currentTarget
    local count
    currentTarget,count=selectTarget(FARM,now)
    if oldTarget~=currentTarget then setAttack(false);smart.reset();pursuit.reset() end
    if not currentTarget then
        setAttack(false);stopMotion();statusText="Đang chờ mobs / boss";return
    end
    local targetRoot=npcRoot(currentTarget)
    if not targetRoot then return end
    local danger,radial=pursuit.threat(now)
    local busy=activeSkill~=nil or nativeUI.skillBusy and nativeUI.skillBusy(now)
    local inRange=overhead.distance(currentTarget,root.Position)<=9
    if not busy or not pursuit.castOwnsMotion() then
        inRange=pursuit.move(currentTarget,targetRoot,now,danger,radial)
        danger=pursuit.threat(now)
    else
        stopMotion()
    end
    if cutscenes.isBossScene and cutscenes.isBossScene(currentTarget) then
        setAttack(false);smart.reset();statusText="Chờ boss kết thúc mở màn / chuyển phase";return
    end
    if busy then setAttack(false)
    elseif smart.step(now,inRange,danger) then setAttack(false)
    else continuousAttack(inRange,now) end
    statusText=string.format("%s · %s · %d mục tiêu",telemetry.followMode or "Đang bám",currentTarget.Name,count or 0)
end

-- Use the original controller or the original HUD button only after a
-- positive full-meter signal. The same button means Simple Domain below 100%.
do
    local identity,readySince,preparing
    local nextPoll,nextAttempt,attempts=0,0,0
    local holdUntil,requestAt=0,nil
    local sending,awaitingCast=false,false
    local generation=0
    local observedActive=false
    function awakening.reset()
        generation+=1
        identity,readySince,preparing=nil,nil,nil
        nextPoll,nextAttempt,attempts=0,0,0
        holdUntil,requestAt=0,nil
        sending,awaitingCast,observedActive=false,false,false
        awakening.status="Đang chờ đầy nộ"
    end
    function awakening.read()
        local agent=modules.Agent
        if agent and type(agent.CurrentAgent)=="string" and type(agent.AgentData)=="table"
            and agent.AgentData[agent.CurrentAgent] and type(agent.AwakeningProgress)=="number"
            and agent.AwakeningProgress==agent.AwakeningProgress and math.abs(agent.AwakeningProgress)<math.huge then
            local progress=agent.AwakeningProgress
            local ready=progress>=100 and agent.AwakeningActive~=true
            if ready and type(agent.CanAwaken)=="function" then
                local ok,allowed=pcall(agent.CanAwaken,agent);ready=ok and allowed==true
            end
            return {progress=progress,active=agent.AwakeningActive==true,ready=ready,
                source="AgentController",agent=agent.CurrentAgent,controller=agent}
        end
        return nativeUI.awakeningState and nativeUI.awakeningState() or {ready=false,source="Chưa đọc được HUD"}
    end
    function awakening.blocking(now)
        if not settings.autoAwaken then return false end
        if preparing or sending or now<holdUntil then return true end
        if awaitingCast and requestAt and now-requestAt<12 then
            local camera=Workspace.CurrentCamera
            if isCasting() or character and character:GetAttribute("CameraCutscene")==true
                or camera and camera.CameraType==Enum.CameraType.Scriptable then return true end
        end
        awaitingCast=false
        return false
    end
    function awakening.yieldMotion()
        return (sending or awaitingCast) and pursuit.castOwnsMotion and pursuit.castOwnsMotion() or false
    end
    function awakening.step(now)
        if sending or now<nextPoll then return end
        nextPoll=now+0.1
        if not settings.autoAwaken then
            if preparing or awaitingCast then awakening.reset() end
            awakening.status="Tự Awakening đang tắt";return
        end
        local char=player.Character
        local h=char and char:FindFirstChildOfClass("Humanoid")
        if not char or not h then preparing=nil;readySince=nil;awakening.status="Chờ nhân vật";return end
        if automation.paused or nativeUI.overlayBusy or settings.fly or now<powers.pauseUntil
            or UserInputService:GetFocusedTextBox() then preparing=nil;readySince=nil;return end
        local state=awakening.read()
        local key=tostring(char).."|"..tostring(state.agent or state.button or "HUD").."|"..tostring(h.Health<=0)
        if key~=identity then awakening.reset();identity=key;nextPoll=now+0.1 end
        telemetry.awakeningProgress=state.progress
        telemetry.awakeningActive=state.active==true
        if state.active then
            if not observedActive and requestAt then telemetry.awakeningConfirmed=(telemetry.awakeningConfirmed or 0)+1 end
            observedActive=true;preparing=nil;readySince=nil;attempts=0
            awakening.status="Awakening đang hoạt động";return
        end
        observedActive=false
        if not state.ready then
            readySince=nil;preparing=nil;attempts=0
            if state.progress and state.progress<100 then nextAttempt=0 end
            awakening.status=state.progress and string.format("Nộ %.0f%% / 100%%",state.progress) or "Chờ HUD báo đầy nộ"
            return
        end
        if h.Health<=0 and not state.controller then preparing=nil;awakening.status="Chờ điều kiện hồi sinh gốc";return end
        readySince=readySince or now
        if now-readySince<0.3 or now<nextAttempt then return end
        if attempts>=3 then preparing=nil;awakening.status="Chưa xác nhận · chờ lượt nộ mới";return end
        if activeSkill or nativeUI.skillBusy and nativeUI.skillBusy(now) then return end
        if not preparing then
            setAttack(false)
            if smart.reset then smart.reset() end
            preparing=now;awakening.status="Đầy nộ · chuẩn bị Awakening";return
        end
        setAttack(false)
        if now-preparing<0.12 then return end
        if h.Health>0 and isCasting() then
            if now-preparing>2 then preparing=nil;nextAttempt=now+0.6 end
            return
        end
        -- Re-read after yielding M1; never use a cached full signal for input.
        state=awakening.read()
        if not state.ready or state.active then preparing=nil;readySince=nil;return end
        local token=generation
        sending=true;preparing=nil
        local ok,sent=pcall(function()
            if state.controller then
                local agent=state.controller
                if type(agent.AwakenOverride)=="function" and agent.AwakenOverride() then return true end
                return agent:RequestAwakening()==true
            end
            return nativeUI.activateAwakening and nativeUI.activateAwakening(state,attempts)==true
        end)
        if token~=generation then return end
        sending=false
        if ok and sent then
            attempts+=1;nextAttempt=now+3;holdUntil=now+0.8;requestAt=now;awaitingCast=true
            telemetry.awakeningRequests=(telemetry.awakeningRequests or 0)+1
            telemetry.awakeningInput=state.source
            awakening.status="Đã gửi Awakening · chờ game";notices.awakening=nil
        else
            attempts+=1;nextAttempt=now+3
            awakening.status="Chờ điều kiện Awakening gốc"
            if not ok then notice("awakening",tostring(sent):sub(1,160)) end
        end
    end
    awakening.reset()
end

-- Read-only observations. Other players can also damage the tracked NPC;
-- observed HP loss is not attributed to our own requests.
function telemetry.step()
    if not settings.enabled or not currentTarget then
        telemetry.tracked, telemetry.lastHP = nil, nil
        return
    end
    local hp = npcHealth(currentTarget)
    if type(hp) ~= "number" or hp ~= hp then return end
    if telemetry.tracked == currentTarget and telemetry.lastHP and hp < telemetry.lastHP then
        telemetry.observedHPDecrease += telemetry.lastHP - math.max(0, hp)
        if hp <= 0 and telemetry.lastHP > 0 then telemetry.observedDeaths += 1 end
    end
    telemetry.tracked, telemetry.lastHP = currentTarget, math.max(0, hp)
end
function telemetry.report()
    local adapters = {}
    for name in pairs(dependencies) do
        adapters[name] = { loaded = modules[name] ~= nil, error = loadErrors[name], source = adapterSources[name] }
    end
    local errors = {}
    for key, message in pairs(notices) do errors[key] = tostring(message) end
    local target
    if currentTarget then
        local part = npcRoot(currentTarget)
        target = { name = currentTarget.Name, agent = currentTarget:GetAttribute("NPCAgent"),
            hp = npcHealth(currentTarget), maxHP = currentTarget:GetAttribute("NPCMaxHealth"),
            distance = root and part and (part.Position - root.Position).Magnitude or nil }
    end
    return { version = "SonicPVE-AntiAFK-v7.3", placeId = game.PlaceId, inputProvider = telemetry.inputProvider,
        skillKeyRequests = telemetry.skillKeyRequests or 0, uiCardRequests = telemetry.uiCardRequests or 0,
        uiReplayRequests = telemetry.uiReplayRequests or 0, inputPoint = telemetry.inputPoint,
        uiReplayTransitions = telemetry.uiReplayTransitions or 0, uiReplayOutcome = telemetry.uiReplayOutcome,
        skillUICooldownAcknowledgements = telemetry.skillUICooldownAcknowledgements or 0,
        lastSkillAcknowledged = telemetry.lastSkillAcknowledged, lastCardRequested = telemetry.lastCardRequested,
        uiObservation = nativeUI.observation,
        sampleAt = Workspace:GetServerTimeNow(), characterHP = humanoid and humanoid.Health,
        followMode=settings.followMode,followActual=telemetry.followMode,followMoves=telemetry.followMoves or 0,
        followError=telemetry.followError,followDestination=telemetry.followDestination,bodyUpright=telemetry.bodyUpright,
        skillCharacter=nativeUI.characterName,hotbarSignature=nativeUI.hotbarSignature,
        lastSkillRequested=telemetry.lastSkillRequested,persistAvailable=persist.available==true,
        bodyUp=root and {x=root.CFrame.UpVector.X,y=root.CFrame.UpVector.Y,z=root.CFrame.UpVector.Z},
        targetType=settings.targetType,smartSkills=settings.skills,
        touchEnabled=UserInputService.TouchEnabled,freeCamera=settings.freeCamera,cameraUnlocked=telemetry.cameraUnlocked,
        cameraMode=telemetry.cameraMode,inputRetries=telemetry.inputRetries or 0,inputFeedback=telemetry.inputFeedback,
        m1Started=telemetry.m1Started,replayInput=telemetry.replayInput,lastInputError=telemetry.lastInputError,
        antiAFK=settings.antiAFK,antiAFKRequests=telemetry.antiAFKRequests or 0,
        antiAFKRoute=telemetry.antiAFKRoute,antiAFKStatus=telemetry.antiAFKStatus,inPVE=gameContext.pve,
        autoAwaken=settings.autoAwaken,awakeningStatus=awakening.status,awakeningProgress=telemetry.awakeningProgress,
        awakeningActive=telemetry.awakeningActive,awakeningRequests=telemetry.awakeningRequests or 0,
        awakeningConfirmed=telemetry.awakeningConfirmed or 0,awakeningInput=telemetry.awakeningInput,
        playerPosition = root and {x=root.Position.X,y=root.Position.Y,z=root.Position.Z},
        hoverError = telemetry.hoverError, hoverRepositions = telemetry.hoverRepositions or 0,
        hoverEnabled = settings.hoverFarm, hoverHeight = settings.hoverHeight,
        hoverTargets = telemetry.hoverTargets, hoverRear = telemetry.hoverRear, hoverDestination = telemetry.hoverDestination,
        expandedHitboxes = telemetry.expandedHitboxes or 0, hitboxScale = settings.hitboxScale,
        hitboxAcceptance = "Client size changed; additional server damage is not verified",
        continuousM1 = settings.continuousM1, skipBossCutscene = settings.skipBossCutscene,
        bossSceneDetections = telemetry.bossSceneDetections or 0, cutsceneStopRequests = telemetry.cutsceneStopRequests or 0,
        cutsceneCameraRestorations = telemetry.cutsceneCameraRestorations or 0, lastBossScene = telemetry.lastBossScene,
        characterReady = characterReady(), enabled = settings.enabled, mode = settings.combatMode,
        attackPressRequests = telemetry.presses, attackReleaseRequests = telemetry.releases,
        skillActivations = telemetry.skills, observedNPCHPDecrease = telemetry.observedHPDecrease,
        observedNPCDeaths = telemetry.observedDeaths,
        attribution = "HP changes are observed only; they can include damage from other players.",
        status = statusText, card = automation.cardStatus, round = automation.status,
        adapters = adapters, notices = errors, target = target }
end
function telemetry.export()
    local ok, json = pcall(function()
        return game:GetService("HttpService"):JSONEncode(telemetry.report())
    end)
    if not ok then notice("powers", "Không tạo được báo cáo: " .. tostring(json)); return nil end
    local saved = type(writefile) == "function" and pcall(writefile, "SonicPVE-report.json", json)
    local copied = type(setclipboard) == "function" and pcall(setclipboard, json)
    print("[SonicPVE report] " .. json)
    notice("powers", saved and "Đã lưu SonicPVE-report.json" or
        (copied and "Đã sao chép báo cáo" or "Đã in báo cáo trong console"))
    return json
end

local function cleanup()
    if not alive then return end
    alive = false
    pcall(RunService.UnbindFromRenderStep,RunService,"SonicPVEFreeCamera")
    if antiAFK.release then antiAFK.release() end
    if cameraGuard.release then cameraGuard.release() end
    if cutscenes.cleanup then cutscenes.cleanup() end
    if overhead.restoreHitboxes then overhead.restoreHitboxes() end
    if powers.cleanup then powers.cleanup() end
    if nativeUI.cleanup then nativeUI.cleanup() end
    automation.cleanup()
    ui.destroy()
    setAttack(false)
    releaseSkill()
    stopMotion()
    resetRecovery()
    disconnectHealth()
    for _, connection in ipairs(connections) do connection:Disconnect() end
    for _, worker in ipairs(workers) do pcall(task.cancel, worker) end
    table.clear(candidates)
    gui:Destroy()
end
connect(stopEvent.Event, cleanup)
connect(gui.Destroying, cleanup)
if typeof(script) == "Instance" then connect(script.Destroying, cleanup) end
connect(RunService.RenderStepped, function()
    if not alive or not ui.ready then return end
    local ok = guarded("flight", function() powers.flightStep(os.clock()) end)
    if not ok then
        settings.fly = false
        powers.stopFlight()
        refreshControls()
    end
end)

RunService:BindToRenderStep("SonicPVEFreeCamera",Enum.RenderPriority.Camera.Value+3,function()
    if alive and ui.ready and gameContext.pve then guarded("camera",function() cameraGuard.step(os.clock()) end) end
end)
local accumulated = 0
local slowAccumulated = 0
local nextAdapterRetry = os.clock() + 5
connect(RunService.Heartbeat, function(delta)
    accumulated += delta
    slowAccumulated += delta
    if ui.window and ui.window.unloaded then cleanup(); return end
    if not ui.ready then return end
    local now = os.clock()
    if now >= nextAdapterRetry then
        nextAdapterRetry = now + 5
        guarded("adapters", retryDependencies)
    end
    if gameContext.pve then
        guarded("cutscene", function() cutscenes.step(now) end)
        guarded("hitbox", function() overhead.hitboxStep(now) end)
        guarded("automation", function() automation.step(now) end)
        guarded("awakening",function() awakening.step(now) end)
    end
    guarded("powers", function() powers.step(now) end)
    if accumulated >= FARM.interval then
        accumulated = 0
        local ok = guarded("combat", function() combatStep(now) end)
        if not ok then
            settings.enabled = false
            powers.stopFarm()
            setAttack(false)
            releaseSkill()
            stopMotion()
            statusText = "PvE đã dừng do lỗi · xem Output [SonicPVE]"
            for _, refresh in ipairs(refreshButtons) do refresh() end
            warn("[SonicPVE] " .. tostring(notices.combat))
        end
    end
    if slowAccumulated < 0.25 then return end
    slowAccumulated = 0
    guarded("telemetry", telemetry.step)
    guarded("ui", ui.update)
    if type(writefile) == "function" and now >= (telemetry.nextSave or 0) then
        telemetry.nextSave = now + 2
        pcall(function()
            writefile("SonicPVE-report.json", game:GetService("HttpService"):JSONEncode(telemetry.report()))
        end)
    end
end)
guarded("persist",persist.arm)
ui.start()
]========]
if type(writefile)=="function" then pcall(writefile,"SonicPVE.autoload.lua",source) end
assert(type(loadstring)=="function","SonicPVE requires the client environment used for this game")
local run,message=loadstring(source,"SonicPVE")
assert(run,message)
run()
