--[[
	ZeroSnowHub client and Boss Laser PvE server
	Client controller for StarterPlayer.StarterPlayerScripts and DeltaX Mobile (single-file bundle).
	Organized into 5 clean tabs: Farm, Research & Craft, Citadel Shop, Home, Settings.
]]

-- Install this file as a Script in ServerScriptService to host the PvE weapon.
-- The same file can also be used as a LocalScript for the hub's equipment button.
if game:GetService("RunService"):IsServer() then
	local serverScripts = game:GetService("ServerScriptService")
	local installed = serverScripts:FindFirstChild("BossGunService")
	if installed and installed ~= script and installed:IsA("Script") and installed.Enabled then
		return -- The Studio place already runs the authoritative service.
	end
	if serverScripts:GetAttribute("PortalGeniusBossLaserRunning") then
		return
	end

	local starterPack = game:GetService("StarterPack")
	if not starterPack:FindFirstChild("Boss Laser") then
		-- The joint pivots at the grip. The barrel and muzzle share its forward axis.
		local gun = Instance.new("Tool")
		gun.Name = "Boss Laser"
		gun.CanBeDropped = false
		gun.ToolTip = "Equipping this gun automatically targets visible bosses."
		gun:AddTag("PvEBossGun")

		local function makePart(name, size, frame, color, material)
			local part = Instance.new("Part")
			part.Name, part.Size, part.CFrame = name, size, frame
			part.Color, part.Material = color, material
			part.Massless = true
			part.CanCollide, part.CanTouch, part.CanQuery = false, false, false
			part.Parent = gun
			return part
		end

		local grip = makePart("Handle", Vector3.new(0.35, 0.85, 0.45), CFrame.identity,
			Color3.fromRGB(40, 47, 58), Enum.Material.Metal)
		local barrel = makePart("Barrel", Vector3.new(0.55, 0.48, 1.9), CFrame.new(0, 0.52, -0.6),
			Color3.fromRGB(65, 121, 141), Enum.Material.Metal)
		local joint = Instance.new("Weld")
		joint.Name = "BarrelAim"
		joint.Part0, joint.Part1 = grip, barrel
		joint.C0 = grip.CFrame:ToObjectSpace(barrel.CFrame)
		joint.Parent = grip
		local muzzle = Instance.new("Attachment")
		muzzle.Name = "Muzzle"
		muzzle.Position = Vector3.new(0, 0, -barrel.Size.Z / 2)
		muzzle.Parent = barrel
		gun.Parent = starterPack

		-- A late Studio start can happen after existing players received StarterPack.
		for _, player in game:GetService("Players"):GetPlayers() do
			local bag = player:FindFirstChildOfClass("Backpack")
			if bag and player.Character and not bag:FindFirstChild(gun.Name) and not player.Character:FindFirstChild(gun.Name) then
				gun:Clone().Parent = bag
			end
		end
	end
	serverScripts:SetAttribute("PortalGeniusBossLaserRunning", true)
	script.Destroying:Connect(function()
		serverScripts:SetAttribute("PortalGeniusBossLaserRunning", nil)
	end)

	-- Server-owned PvE targeting. Guns use PvEBossGun, NPCs use PvEBoss, Boss or IsBoss.
	local Players = game:GetService("Players")
	local Debris = game:GetService("Debris")

	local RANGE = 120
	local INTERVAL = 0.4
	local DAMAGE = 10
	local humanoids = {}
	local activeGuns = {}
	local nextShot = {}

	local function track(instance)
		if not instance:IsA("Humanoid") or humanoids[instance] then
			return
		end
		humanoids[instance] = true
		local model = instance.Parent
		if model and model:HasTag("PvEPracticeBoss") then
			local fresh = model:Clone()
			local home = model.Parent
			instance.Died:Once(function()
				task.delay(3, function()
					if model.Parent == home and home:IsDescendantOf(workspace) then
						model:Destroy()
						fresh.Parent = home
					else
						fresh:Destroy()
					end
				end)
			end)
		end
	end

	workspace.DescendantAdded:Connect(track)
	workspace.DescendantRemoving:Connect(function(instance)
		humanoids[instance] = nil
	end)
	for _, instance in workspace:GetDescendants() do
		track(instance)
	end

	local function isBoss(model)
		return model:HasTag("PvEBoss") or model:HasTag("Boss")
			or model:GetAttribute("IsBoss") == true or model:GetAttribute("Boss") == true
	end

	local function firstHitIsHead(origin, head, params)
		local delta = head.Position - origin
		if delta.Magnitude < 0.01 then
			return false
		end
		local hit = workspace:Raycast(origin, delta, params)
		return hit and hit.Instance == head
	end

	local function visibleBoss(character, eye, pivot, muzzleDistance, params)
		local bestDistance = RANGE
		local bestHumanoid, bestHead
		for humanoid in humanoids do
			local model = humanoid.Parent
			if humanoid.Health <= 0 or not model or not model:IsA("Model") or not isBoss(model) then
				continue
			end
			if model == character or Players:GetPlayerFromCharacter(model) then
				continue
			end
			local head = model:FindFirstChild("Head")
			if not head or not head:IsA("BasePart") then
				continue
			end
			local distance = (head.Position - pivot).Magnitude
			if distance > bestDistance or distance <= muzzleDistance + 0.1 then
				continue
			end
			if firstHitIsHead(eye, head, params) and firstHitIsHead(pivot, head, params) then
				bestDistance, bestHumanoid, bestHead = distance, humanoid, head
			end
		end
		return bestHumanoid, bestHead
	end

	local function resetBarrel(tool)
		local handle = tool:FindFirstChild("Handle")
		local joint = handle and handle:FindFirstChild("BarrelAim")
		if joint and joint:IsA("Weld") then
			joint.C0 = CFrame.new(joint.C0.Position)
		end
	end

	local function tracer(startPos, endPos)
		local distance = (endPos - startPos).Magnitude
		if distance < 0.05 then
			return
		end
		local beam = Instance.new("Part")
		beam.Name = "BossLaserTrace"
		beam.Anchored = true
		beam.CanCollide, beam.CanTouch, beam.CanQuery = false, false, false
		beam.CastShadow = false
		beam.Material = Enum.Material.Neon
		beam.Color = Color3.fromRGB(104, 223, 255)
		beam.Size = Vector3.new(0.07, 0.07, distance)
		beam.CFrame = CFrame.lookAt((startPos + endPos) / 2, endPos)
		beam.Parent = workspace
		Debris:AddItem(beam, 0.08)
	end

	local function update(player, now)
		local character = player.Character
		local owner = character and character:FindFirstChildOfClass("Humanoid")
		local gun = owner and owner.Health > 0 and character:FindFirstChildOfClass("Tool") or nil
		if gun and not gun:HasTag("PvEBossGun") then
			gun = nil
		end
		if activeGuns[player] ~= gun then
			if activeGuns[player] then
				resetBarrel(activeGuns[player])
			end
			activeGuns[player] = gun
		end
		if not gun then
			return
		end

		local eye = character:FindFirstChild("Head")
		local handle = gun:FindFirstChild("Handle")
		local barrel = gun:FindFirstChild("Barrel")
		local joint = handle and handle:FindFirstChild("BarrelAim")
		local muzzle = barrel and barrel:FindFirstChild("Muzzle")
		if not eye or not handle or not joint or not muzzle or (handle.Position - eye.Position).Magnitude > 8 then
			return
		end

		local pivot = handle.CFrame:PointToWorldSpace(joint.C0.Position)
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = {character}
		if workspace:Raycast(eye.Position, pivot - eye.Position, params) then
			resetBarrel(gun)
			return
		end
		local target, head = visibleBoss(character, eye.Position, pivot, muzzle.Position.Magnitude, params)
		if not head then
			resetBarrel(gun)
			return
		end

		local aim = CFrame.lookAt(pivot, head.Position)
		joint.C0 = CFrame.new(joint.C0.Position) * handle.CFrame.Rotation:ToObjectSpace(aim.Rotation)
		if now < (nextShot[player] or 0) then
			return
		end
		local origin = aim:PointToWorldSpace(muzzle.Position)
		local hit = workspace:Raycast(origin, head.Position - origin, params)
		if hit and hit.Instance == head then
			nextShot[player] = now + INTERVAL
			target:TakeDamage(DAMAGE)
			tracer(origin, hit.Position)
		end
	end

	Players.PlayerRemoving:Connect(function(player)
		activeGuns[player] = nil
		nextShot[player] = nil
	end)

	while true do
		local now = os.clock()
		for _, player in Players:GetPlayers() do
			update(player, now)
		end
		task.wait(0.1)
	end
	return
end

if not game:IsLoaded() then
	game.Loaded:Wait()
end

do
	local prevZeroSnow = rawget(_G, "__ZeroSnowHubCleanup")
	local prevLegacy = rawget(_G, "__ZeroSnowMenuCleanup")
	if type(prevZeroSnow) == "function" then
		pcall(prevZeroSnow)
	end
	if type(prevLegacy) == "function" and prevLegacy ~= prevZeroSnow then
		pcall(prevLegacy)
	end
end

local UserInputService = game:GetService("UserInputService")

-- === MODULE: ZeroSnowUILib ===
local ZeroSnowUI = (function()
--[[
	ZeroSnowHub UI Framework
	Native Luau UI Framework with Frosted Glacial Obsidian (ZeroSnow) aesthetic.
	Designed for StarterPlayerScripts and DeltaX Mobile (zero HttpGet / loadstring dependencies).
]]

local Players = game:GetService("Players")
local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
while not LocalPlayer do
	Players:GetPropertyChangedSignal("LocalPlayer"):Wait()
	LocalPlayer = Players.LocalPlayer
end
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local function getExecGlobal(name)
	local okEnv, genv = pcall(function()
		return getgenv and getgenv()
	end)
	if okEnv and type(genv) == "table" and genv[name] ~= nil then
		return genv[name]
	end
	return rawget(_G, name)
end

local function tryCloneRef(inst: Instance): Instance
	local cr = getExecGlobal("cloneref") or getExecGlobal("clonereference")
	if type(cr) ~= "function" then
		local okDirect, direct = pcall(function()
			return typeof(cloneref) == "function" and cloneref or nil
		end)
		if okDirect and type(direct) == "function" then
			cr = direct
		end
	end
	if type(cr) == "function" then
		local okC, res = pcall(cr, inst)
		if okC and typeof(res) == "Instance" then
			return res
		end
	end
	return inst
end

local function resolveGuiParent()
	for _, fnName in ipairs({ "gethui", "get_hidden_gui", "gethiddengui" }) do
		local gethuiFn = getExecGlobal(fnName)
		if type(gethuiFn) ~= "function" and fnName == "gethui" then
			local okDirect, direct = pcall(function()
				return typeof(gethui) == "function" and gethui or nil
			end)
			if okDirect and type(direct) == "function" then
				gethuiFn = direct
			end
		end
		if type(gethuiFn) == "function" then
			local okHui, hui = pcall(gethuiFn)
			if okHui and typeof(hui) == "Instance" then
				return hui
			end
		end
	end

	local okCore, coreGui = pcall(function()
		return tryCloneRef(game:GetService("CoreGui"))
	end)
	if okCore and coreGui then
		local okAccess = pcall(function()
			return coreGui:FindFirstChild("ZeroSnowHubGui")
		end)
		if okAccess then
			return coreGui
		end
	end

	return PlayerGui
end

local function protectGuiIfSupported(gui)
	local synTbl = getExecGlobal("syn")
	if type(synTbl) == "table" and type(synTbl.protect_gui) == "function" then
		pcall(synTbl.protect_gui, gui)
		return
	end
	local protectFn = getExecGlobal("protect_gui") or getExecGlobal("protectgui")
	if type(protectFn) == "function" then
		pcall(protectFn, gui)
	end
end

-- ZeroSnow Frosted Glacial Obsidian Palette
local THEME = {
	WindowBg = Color3.fromRGB(9, 16, 29),
	WindowBgDeep = Color3.fromRGB(6, 11, 21),
	SidebarBg = Color3.fromRGB(11, 19, 34),
	TopbarBg = Color3.fromRGB(15, 26, 46),
	TopbarSheen = Color3.fromRGB(22, 40, 71),
	CardBg = Color3.fromRGB(15, 26, 46),
	CardHover = Color3.fromRGB(22, 38, 66),
	CardActive = Color3.fromRGB(19, 38, 69),
	ControlBg = Color3.fromRGB(21, 35, 58),
	InputBg = Color3.fromRGB(9, 16, 29),
	Stroke = Color3.fromRGB(56, 189, 248),
	StrokeMuted = Color3.fromRGB(37, 59, 92),
	Accent = Color3.fromRGB(56, 189, 248),
	AccentLight = Color3.fromRGB(125, 211, 252),
	AccentFrost = Color3.fromRGB(186, 230, 253),
	AccentDark = Color3.fromRGB(14, 116, 144),
	AccentDeep = Color3.fromRGB(12, 74, 110),
	Text = Color3.fromRGB(248, 250, 252),
	SubText = Color3.fromRGB(148, 163, 184),
	MutedText = Color3.fromRGB(100, 116, 139),
	ToggleOff = Color3.fromRGB(30, 46, 74),
	Knob = Color3.fromRGB(248, 250, 252),
	Success = Color3.fromRGB(52, 211, 153),
	Warning = Color3.fromRGB(251, 191, 36),
	Danger = Color3.fromRGB(248, 113, 113),
}

local TWEEN_FAST = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local TWEEN_MED = TweenInfo.new(0.22, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)

local ZeroSnowUILib = {}
local lowEndMode = false
local isTouchOnly = UserInputService.TouchEnabled and not UserInputService.MouseEnabled

function ZeroSnowUILib:SetLowEndMode(enabled: boolean)
	lowEndMode = enabled == true
end

local function makeCorner(parent: Instance, radius: number): UICorner
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
	return corner
end

local function makeStroke(parent: Instance, color: Color3?, thickness: number?, transparency: number?): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = color or THEME.StrokeMuted
	stroke.Thickness = thickness or 1
	stroke.Transparency = transparency or 0
	stroke.Parent = parent
	return stroke
end

local function makePadding(parent: Instance, top: number, bottom: number, left: number, right: number): UIPadding
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, top)
	pad.PaddingBottom = UDim.new(0, bottom)
	pad.PaddingLeft = UDim.new(0, left)
	pad.PaddingRight = UDim.new(0, right)
	pad.Parent = parent
	return pad
end

local function makeGradient(parent: Instance, colorSeq: ColorSequence, rotation: number?, transSeq: NumberSequence?): UIGradient
	local grad = Instance.new("UIGradient")
	grad.Color = colorSeq
	grad.Rotation = rotation or 0
	if transSeq then
		grad.Transparency = transSeq
	end
	grad.Parent = parent
	return grad
end

local function tween(inst: Instance, info: TweenInfo, props: { [string]: any }): Tween?
	if lowEndMode then
		for k, v in pairs(props) do
			pcall(function()
				(inst :: any)[k] = v
			end)
		end
		return nil
	end
	local t = TweenService:Create(inst, info, props)
	t:Play()
	return t
end

local function roundToStep(value: number, minVal: number, maxVal: number, inc: number): number
	local snapped = math.round((value - minVal) / inc) * inc + minVal
	local clamped = math.clamp(snapped, minVal, maxVal)
	return math.round(clamped * 10000) / 10000
end

local function formatNumber(value: number, inc: number, suffix: string?): string
	local numStr: string
	if inc >= 1 then
		numStr = tostring(math.round(value))
	elseif inc >= 0.1 then
		numStr = string.format("%.1f", value)
	else
		numStr = string.format("%.2f", value)
		numStr = string.gsub(numStr, "(%.%d-)0+$", "%1")
		numStr = string.gsub(numStr, "%.$", "")
	end
	if suffix and suffix ~= "" then
		if suffix == "x" or suffix == "%" then
			return numStr .. suffix
		end
		return numStr .. " " .. suffix
	end
	return numStr
end

local function resolveExecFnAny(name: string): any
	local g = getExecGlobal(name)
	if type(g) == "function" then
		return g
	end
	local okDirect, direct = pcall(function()
		local fenv = getfenv and getfenv(0)
		return ((type(fenv) == "table" and type(fenv[name]) == "function") and (fenv[name]) or (nil))
	end)
	if okDirect and type(direct) == "function" then
		return direct
	end
	return nil
end

local ZEROSNOW_ICON_PNG_B64 = [[
iVBORw0KGgoAAAANSUhEUgAAAIAAAACACAYAAADDPmHLAAABC2lDQ1BJQ0MgUHJvZmlsZQAAeJyVkLFOwlAUhr+LJILBOMjAwNCBgUWCDsaBCYaGzRRJKE5t
KV2gbW5rfAHZGFjZiItvIK/ghomJg5OPQEh0NtdqysLAmb785885/zkgXgCydRj7sTT0ptYz+9rhJwKhOmA5UcjuEvD9nnjfzti/8gM3coA1UJE9sw+iCBS9
hKuK7YQbiu/jMAZxrVjeGC0QA6DqbbG9xU4olX8KNMajO7XrLzcF1+92gBxQJsJAp6nuTyzBI1x9wcEs1ew5LCdQ+ki1ygJOHuB5lWrpT0JLWr9SFsgMh7B5
gmMTTl/h6Pb/ETuyqXlldAICPEa4aLTxcaihcUGdcy5/AKbWPz8bOFjoAABj9UlEQVR42u29d3hUddr///qcM0loSWYoNjKZklCCdHVXnwWSAApiAewNKYKu
ZdW1rZ2m7q7uusojKtKxrLoqiEqHJAS7QKgJJVOSYIGQTEJNMud8fn+cOWdmUiiuPs/z/V17rotL02bOnPv9ufv9vgWgcMpXtgIFejM/6AmczX+u/8nrB2D7
acio2UucHgCs6+LEDt7RUqi/0UWrvv+Rxf/epcjjRUJq39Qf9C0GVp/u358CAKQEIQCELek5xdH1kf889v+7l169+3kZrnu8sez+LQ0glMR7lQ7dXmz8fa0y
8J8n/n/gUju6mwLh4K4HpF4/49/WAMLWarni6HJxS4Lv0rObSD7LTYYj8X/1IZQL2//aeztl+H/8PQ9W1VL+04/s2b5LtgQEvXrPahk+funPBUBPRHJR4xc1
hT964h1i7PhbGPbbXtbPSjT5P/LhA43exq+I//VT6NFb/uzuX/j2uqvCet7B77az7N13eeO/Z0oAkeRESVbj5SUP9W3eYWwZAE2Ebwq+S89u4oVZc5oIfooU
lOn6/2lVma5EP+r/9Xs92efIVuKBJzZu5+E7JloaoYnsWgBBIwBEnAaRHG5O+Fm/6Sve+ngZPTq1oUSTdFdFnPBjH/D/i1dzoDA/0+kA5kRA+yWfUXajl3Id
1Hhy5BCKvylqCQS2xo5hDACuFfAv2djmm8LveuEA8efFH7PIoTJFSEsNParBek1HhgRH3pp1Wh/gCFFV1RYt7nvm1yf63VO5WicmtfizY/V1xuuleXHmDkVx
KHEq2/ftRsrLDuIPHT2xD6A3nDhUCx+23q91YpL1vj/3OnfYUGS3zCYgKNCNrz+9dCTr1hY0AUHUJzBk3UQDNPb2Y4V/10dLyGtvo0zXeVoRDLcJS/hpNfB5
7u9kVUnx/zOnXSQ5Se3rFsNuvpKLrhmP3tGGUhkmsG4vvsIVlGxZw57NQcuwy7ry/1Ne/4glc4Vy/nkWCIIy6hudEASNooMIAAy1oHbqFW5J+AvtUagNUhVc
At4M6+gBSflVA/5PCl8kOY0TGHGKdNWNmtZNjBhyDhNGDsZ1fk8AijeHeHf+Qj7NDyBDgSbenKI1H+6KFBc4uotzPRquDmmQaqgOtep7Sspr2VOZAtUlUjsi
Wnwt/ZCGrCu37vVUARcLArcwhB9rbsbYlBZBoB3YZpkCAdk2KNBjkzyxNv+OJWvihG8CAKDgoKRs8H9Zwo/9ELGeqH5I+9WE3NyDihW8rrpR20raejPEzVcN
5rbRgy0fZv7iSl7Lr0Ar8qPX+Iy/0SuQoYCUNboQ0n/CsEYKjxCpihR2t/B4PfQekMmAfl5y+rno0akNADsPHKXcV8qebSUUbt5HQWkZh8p1C2ipbk2cIYy3
8e1XpawNnvS5mZ+5lcMuLv7kQ7wXnGdFR6cCgmiyKFuxTEDj09++exZj1q4X6x1qE+G7BAQPNPDmkEGW8FMeeU54xt1BxcF9NBw6yvGggq06TLhaQx6KxskJ
4X3ImjDh6opTF3J1VMj64TqUhqhgGp8uU+B6gkco7ZJo63Hz0LU5PHR1FgAr9hxh7gfFLCtUkWVBpNiLokfvRWmXRFtHA9i70FkJgz3BuO+Uzk3vSy0jXK2y
r0pyNKShH6pDhPcjHE4uPs/DkGwvd12S1eTvFn9XzYZNn/P2unKOhjTa2FUG90tn6CAXxzp1xR+SfHmwjL3CAECmNGSQmFzDsY792PPRJxx9cpw0QTDuk48Y
dn4//IqgQI+CwIwWXuv/W/Zs3yWbaoGoD3Cx2qnX8rg4f8XnIjAoC79Q8Eg9TvgVu/ew4Jpb44SfO+0u2HSclVvCyMAx9Brjoeo1OkqqoTFsB4PUl5UiwvtP
LPEYtdmS+m2S+Wok+Db90xhz1WD+dvG5AMxYc4BFiwMUbynHlqqjptjo6lJRvOkIVxvSPG5kBOwVqc2/h18Yn8N8Ho29ercAX5WOqNbYX7mF+n2tcboyGNc/
KS4XYDrQACu/3sYbS8tYvdGPzZHGHSO78+cbuhtgDUsWIOIEqlfrrPTrtC76lJq7xlkH4a6l74uLL7m4CQgAfrupiNcHDI7TAtqBbZcCqwWg2Ozpr8mE1Ekm
AC68brQ4c9F8CqTxYf1CYaxCi8JXpt7F0yo8cfMSwh1cKKlphMvKSAwbJzdcXYFWvjfu5DZ3aUeEcYqbUX2xdjwWGM2d+PGjcq2HOPvbWhauK6dYCDI9Xtx9
VKRDtTz+5sI1U9D1B089sdWtvSRdUXAL4zmB4ZiZV46UzSaETDAsO6BRuHYPb+TvRXWoLJowiOFd2lpAmFctKZeC9FCY5TO2I27tdcogSFcUlHv+xOI5sywt
IBpqZodDZXcKQEno2OU7XbTqa57+UZ8sEcEhg6zT3+LJnzRdKDP+gEfqjA3pPDj6ZVS7C+nJMO5o7+dI32qpHRGobWWcoM2vTyT0xgDQVTfe/rmirEElvG2N
EcbY3UJpl4RwOLnsqlyeGu2hR6c21kMrq5YIu4KrvWgiaFNgAXnq+QG/UE4KjK4KuNqLJnH6iTKGJjgCElZ+t5mvt6rk5GTxXNdoiv01HRZVSnb+I5LPGZ2F
bd2nljloDII3wy1rAUUeL2qo3HO+DSC2pNvKYReu/r8jvxnhv5xzrTRBYgq//qBkUCeFcK1h57VQkMSDNsLVFREhxQtfT/CIK0a5WbY6z1DzoVJOlmIxhS/s
btGtdybdlE6sqi43KpQOJz36uphy22CGd2nLirBkWhjKdAmpoKQKQBpfNxK8/6mXKdz0BQM/e6+JAxX7e9m2eEkGO4lmU9LReFsnWAUFMSCwtIEimgVB7Gvd
cUE/hp0PwSqNFWHJcJvxfncq4GkPNztUGsrqEIuLkeOvJLnmn+LQCzdKgFevvE4q/3xHDBl9KWNsiqUJki7oj9rRbZl4U+a2SDNHNKnR+UzomAA6JxR+xst3
sytyElwCpK8UGSpH2J00+L5Eq4ikJGOE39abIW68dhzDBmUQtncRq9asRwN5KhpAbSuRdidde2Wg2zqQt/ciRKqN8Vd7mDi4BwEJN0QEL0OGeyNDOtQ0etip
AndqA/6XX2Xp85ONH152vRi48C3okIBerTcxD8EDRqJHibyW+dPcSHTkFAJveyVq2zspTeojpoD9QuBvAQRWXUM3zIW7g0pAYmVdAYbbBG+PdnHz4qABgiUl
aPcNJ5koCF658SZJBAQogjcjuO7qtYviSmRqx9bUVB4D6Gkj0smT2rE1VZUxacaILdv9zSZmj5pgCT/12ttFzn//wfhwtTqXeI0PW15l3KAMlaPHxNJ6gkcY
3w/II9UJeFxn4/a24aL+XlbmlwC7DLtup1lTYJ3+BLew2V38JvNMKqWKd8hQpo1sTbmUTNlYx2elP5BYfgx8vrgoQz9UF/NaSeidLmLbpjfRdy2w7nHTmpVy
68BrEJdMEXqNTmK4nHqbEyVVobczkeMdXCSm29AdNivWBygOSKiJZgGz7Am4ZRivXWGAQ40DRfcIGNxSntDkeHQZDwIRBZIFgi5tKRzvZuD8gAGCbcfhvuGk
hKaL2tlPNQGBGbZrSjsAauvPAIIAZzdbQ3XFOCsbP/6YWOEPmvEXxiGZWgUiRVg3ePxIPXptGFvrcqkRSYikdRPn5g6goSxAyRbEJUMHUV9TScDXhoMNgl59
vGwNlYvufQyfoWRLKagBSag0Po5P6yZ6nnchZ3sH0s2VRFb71pSmh5mTf5i1m8pQA6WI6grqq8vRD8cIvMEvRQSESrskbI6LaPh6mtR8BQDc89iTwuVy8fDv
J8mwrwCxeKpU3APFsVoJoTVowEYAzUi7Kt50bKk6Pfq60Pv24lIXSJcN6VApq46c9Boby0MwM1gPwKWpIg4Qpr2PBUG+ENbXbgEuYAGCbGGofVOLmP/trgp6
dGrDm+O7ceOLO2HdXrr26cnOqyZi21QhwhtnSYDZf38B79UjcEWAtbwZWdtOJ6uW88dpTGkvyBOCXSGdbvYoUtrUFCP0Chmrsv86fRw5/VzMXrqXS668mPz1
xWS4zmJ4l7b4IgHB7Q9MoFXbRAYO6cLqpTuY9fTThuAPaZbd73nehQwaPIDxoztYp+BWpYGFop4favayrcxnhJbVJVKJyQ1oEf9DaZdEgvciGjbOl+GI8G//
w93ihekPUaJJHqg8IF588nEpf8pHB6m6Bwqp26JZQWFoE+mHeiVNFBWq0M7D1g5hEtPd9BqUxYAhmdj6GXWHsQKCByT+GgigEABerxZ0rdbJSdXJ6RD/2HOk
tEAQkEZ6HeBNHTyRtHtsqd3UBiM6qTx3Wzf+NHUbMqjRo08rdjiiybhz7WecVK4nBEBsGKMkq3jtCnlCEJTG6Tc9awB/Q7smId2bS0rI6ediUk4nFPdZ5K8v
ZtzktXRbMIIHH/yMy2/K4Y5xvQj4jkLoOKuX5MWr/sgp3uHLFINH2Ziwto45/XTKQpIbFhxF8X1OfZkPcWB9JG8gmvgNOLqLxsL//X1/EP/4+3Qj+1alM/Ch
OwEsEKAFpNp3otBANE4NC71CkoyhQqugPlguNhYWsvFlD4n90rhkgBvl6t7keBPI6QDzC+rYufkQXbMdCJdKAQr5Ph0XOp5ULDC4YqIAU2Wv13Sm6RLCtAiC
uzMT2TCwFavydpP4xx4kuN2YRunw4SP/HgAA6pQz4tKSJii6KlFV5mqh4SFdBHnqpTyGjxrI71KOMXfqMNZsOUJZSDJ9ymX0GNQVX5VO4cZy8or2kJSsxCV2
AFzdBosrbh7K7o2lbN0pKPN0pzykES4rQ/i+RMQkjUyBW8JyOElwu6lfN9sS/j2PPSlemP5Q3H2uKapnaAwItMoA+rY10tZrqNAaocoCRMRMqckBadxrkPoC
XXxa6IH/9rBssJPLbh3M+MF28qoPMXPiJmTnBPplJxIe3I0yl40yIN+nk+4Q5HYQuCLPc/YByRBVMqaD4cVP03XcWjNRQwQE/7z9XFJn74aDkvB5XWGO8Tv7
pYjKrIWmGQsAhmNQfOJQLDUa/sSe/uaKJ7rq5pMl+dLWyyaSUuCPS0vo1cfLl6+ONsBhdzHg3k84tn0vI67MYnvhbvRAoYwVflb2ENGtj5eZC9agH6pDtbvY
HUxnXwikP4g8XIeMCF/Y3UIHlOoSiaO7aOtx02B3nlT4AB67oDTQ0EQTyLZStho8SSSEyjniD0B1iSStu9AqdkkrMXVIA0wwqFJXFSDIrqUusWvpel4ZOJC7
xvTkrx/25fX7v2PjtNXw8mpaZ7vJuqoLenYPKlIliyolTiHJ7aDg7iR4o1Syplrn9lSN7E4JLJAwDtkEBIFImPj8SC+PhST08SKSnFa9ICj/TQ1wrEO0FuAR
An8LbU5nO2ST06umdRNt7CoD+nk5s6OTQX2crNhzhHS7oCwkeWZ8N/aUe2nVNpHVG/2ItG7CDB+79z1bAHy8aLWVo9dC4A/+wPeaE73GhwgF5NRnHxLfffsd
y777wcg6biwACmTNRuLi3paEH3uZIKg/clS88udnZNhXgKwNymORih2A7bzuqGndBNXSCHNTYuoRkeyk2laiRR59fYFfvFToISPby8Wjc2mX3oWiT9Zy7DM/
mz7LQ+2VTu+xQ3GO7kVFqpHoye4guD1D4Y1SndeCgqwajfF2CR1Uqwkn1pFcEZbccYaN+SGN3XaFdp52VJVAmzYn70VTTrXv7mQ/T0zJbPI7lwwdxOMTryHB
0Zl/3Nab9VvKuf7+5XweCHPNuNc5egjuGNeLszt24A8P3EzP8y60TvOeyhSKC9ZKGQpIpcEvqS6RMlTOVxtLKd2y1/q9j745wN5qFaXjBUYRJ5LpOl3h21IU
bCkKwSqNIZMf5J7HnhRmarxxuVbazkBP8Ajzn5nrMIF/ybW3i6zsIUaiKlWRIjkoS/PW8vp9T7Jtiw813YNIDkqRHJTalgI2PzSPZaP+gfi4GFd7wXpNx1dl
hNiqXaE4WM8jWxqYXBqOCwdjcwclmjRAAuipHU+5C7GJBjgYVmQTb6oFwZv/H5QQ7qAhlTQB5TEp2jO5JLcjq/IqmbHmALPnrWZYTncG9k8m0+PmuQ92kZja
kdapSQzsl8zadTbj7xr8UqsQUZtu2fmA3OHLFDaHQE0RiHASWwsM9d5qoIcjm43K3ZWjholX//w4BV9u5ODhY0y47rKTCt/ZqH3+tikP4nK5hKw/Qm7uQO74
4+NsWmN8NtXuIhxqpgxtd4ve2dlMGpfDrk19eSJYL/RAoZHoSnUb5q1oAdgjqfJQKQIkyQraFr/YdFsZ2+Z24dIZdyC8CQSrJJd4FVaRhBbSWRGC4CaNp91G
BIAmyRNGUikAuNqrCB1kcheg8OcB4ESXX7asFrTkOpQUG6YLqrRLIkH5iVkLtvHVxlLqQxUMy+nO8FEDKdx0iLvvu5i5HxYwb8F6MlytSNzsRkTSyXqCR6hp
SUjbGSjJSYQrdkGoFLXnCKF3ugityh8tDUfqAA22zoaNBjp36oTdkcrIEYNP+pnc1FGOkW9vnAG8Z+K11v+f0f5Mq1IpHU6htEuycg6GFvBLaXdy4XkZVhGn
Vx8vWwKFlmYAwJ5hJbzUzl66dDlHlORvkMKeISFIwwa/WDqkhH5PTcI1oQ9luqEJVvlAC+kUS7jRL7lTb+AvZyYQCEurK9qjSyZ1Eixw2Joc2pYcddsv1abt
bd8zLvzSD9dF7XeDX2pHBHuqhEh0uRmb62buB8XsLArSsKOE0nPaAuvRD9ehOg1TYnOk0eD7kvC2XVLRAoieI4Q69CFkUQFayGiaUJ2ZCPUspPYj+uZ16PuM
pg6Xy2Xdy6z9Ye44o+WPqbRvjbNKj+sHNFXszL31eFKNBE6i2zi1sjYI1eVWqlvYDW9IT/AIJbyf2fNW06ptIvnbDlFUWIoS+bmwO61chXbEDZTS9ew0QWp3
YAOyRrdMBnoFmx94Ssii8bhmGE5zN7tgZyh6368FBf6aBqZm2ECPgsAlQNqdpyw75XTs/Anr8anCEp52RDB81MUkOxVkYK0VprXBx0VeI6z0dnEhq8tRUmzW
SUrqnWO8VtEcGa6uQNqM35UdcoQ69CGrxyAxPQOl32BsjjTCgQ1o5XvjmzTP6RCntR79qeGEMwve9oqVdu2uCnYeOMpD39XhD0ncGPeW2fGsOB/AFLwMBaQZ
GuqH65ChcpZ/uoMdG79G0SsQdqfxXErflFSXSOG9WAi7W2DPoHjvPln88RtSCo/Ive4ypi/8qxVFiVRFFi2az7LLXzGyg+0FWfb4Y7wiGGbcJi0uhZwb0dKN
W8xaigaUkyWATvnqmEAbu2ppgIDfxxFfqYyt3R/xlconnvgbC/MCzPzHoqjGcGaS4L2IpLK5NKx5UmqVAcKFs6wTZrvytqid7ZuN2m8gtoNBGjbOl+bfJ6Zn
WJ5657POjotcABZUhlkRli3W47urgu6qYMWeI0zdqljhYQAju5eRFk10JaZnGNrH7hbmP8tZBXbnvSnNcrWSnIReNMf4TL4C9KI5UtidRiQRMQmGE92JHo5D
cTkXkarIhg2rePUyAwRur2rUHsx/QHGogSmb45MEOQ79l9EAp3u53WlW8adkS6lR609Wm3T7LH15ttUVZGqN+rwpMvR1YVwXrl60QNquvA3Zz2toiPR0hLs1
2uZC6rbmGw9r1wKpF82RJhhEkpM2qfb4OF8IXJ0SWpxeMkOrmXvrWS8TcKYKElMaGU2nyxJOw8b5Ui+aI/VdC6TSLgmlXRLyp3y0fT6E3YniHijUtG5CdWZa
wjfvTasMGNogEiabgl71r0XymjHPRW8ukmgyQVDwh8W4BWS5EpHVOrI6KmQTBGaFMS1irn41AOjVzSPM099lOUVKg1/Gdu3EVgdNxy3BexEJbrf1kNSObpZ8
XiheeH22MEHQevN8hENB79OGOncrxLo1HF+/QCoNfmmCzTxd5t8EglEP3dVeRe8Y7wOUaDIOCMsOaKz1Gyeqs2Kc/AEOFU+qapnC4ooy6/XDvoL4wdiI8ynr
yqH0TZmYnoG44AajGSbyew8885xYX/i+aN89y7jfjbOkcDix9RoqTHPSXEOt2lZa5iA4dwc5GWpMr6Ru/dvpr2O+L0x3VZDxawNAcSgWCMrmbUH6jIenpTeg
tEuKSwiZLVvC7hay0yBhqvs2dpVwdQV1S560hP9V3odi2G97cc/Eaxk98Q4BULNmnmz1USS3OW8+DRvnS0ULIGuDiIP5sn33LD5ctUo8+8IL4tprrxBqRzeP
PT3NEvJwmzAaKVqovy87oOGv0bClRB+F6fgBLKzWme8L8/oThknqP3SYuOexJ8XMd94Wakc3MrhSytpgXO6hYeN8yd7PLVAOv+5W8eyjd3F+/yxWf/yR6NLT
OPl60Rwpq8vjtIawu4VRHs8wtEBManvJ9NegsoEefVuhNupzEA6FFSHBirAkI/XUh1V/dhSgOAzH6dOFa4yHltEHr6c3wvElHI4maszTrkacwCO+UllfG+RY
o9Hy/GX/FD2zosh95/W/0mf7DrH7qw3y0KI3pLp2Ddo+Hx98Mlfk5a3nlT8/I9WObsz2tAf+OAmYxIzqGvHWh6uMApOnjZUvb1xMMW2/mzrKUxLj8gGKQyEg
YUO1RrBGwePfyYhrBovx49+xQryH/7UME7haZYAHnnlODModyKjfDTRSzz6jFbtLz25i8TvRKe0eGWfz7odLOL/3JYYWqZwlrYHOFBeKo7uQ9oFChPdDWyn1
w3Uo7oFCDxRKWV0mCqZ+Ss5/j2ZXARYItJgehXnVkttOR44nU/Oxo1VKI9T5SxuQoXJ8676wHMEEd0TdO7oLpV0SVJdIvWiODBfOkjVr5snG6lPt6Oaex54U
5/dv2j79z4WzUTu6LbV7xX0TxYjBv2HsTaPjvNxnn/97NMx2pHLPxGsZ3qVtk7q76eg1zqS19PnzAzquVElOTg+mTr/XEv6s/WHeeum1uM9w48hhDPttLx54
5jkR+/13/vlOE42juM/i7gfGCrNBU9aVW2YsvHGWpPRNqVXsskyckpxkaFHpl1s+XiiV0np0t9rsfZdLwT5d/HImQLe1s2YFhB60agBuAUpRMXptmMPlRylc
sweXgEyPtCpx4Y2zLIHLunLUjm66XjhA3P6Hu8XMd94Whd98KSqKC6w0bWMHrUfG2cyY8awAaN89i/eeuw+AnlkZDBuZK8wTuLlwp1z59bYm9r27ajSs/Jyx
9Q3VGul2yMlMIDsmB78iLMnP30no60Jpnv4rRw2ztNezj95F1wsHCIAZM56N02qxyaYXpj9ERXGBWPJ5oXj2hRfE8OtuFe27Z1nPWv6Uj75rgZSBtVJWl0c7
q2p0UZK/mixXYpPTb16ry/V/3wQ0zooBHA0dInbU0r/JSMiI8H62/WMlwb5uPLkXs33RWuP7Z+Ygf8pH7ejm/XfeEP/Vrxt2Ryonm3uPvSZcdxmfLLlV9Ojd
Pe77v79vEis/zrNO0LTJz+D67F2jX+FAAx4huOMM20lPuxHmyZgTJHFW67jsCoO8CaBLfNU6BVLilxJXpwTK5j0b1yjz+H23x73mxJuuYV26VzROQZtFHPOe
7I5Uhv22l6E5Ii+3vbiU/M838eiTzxq+UWevVYY2GmX8MpjvE5k5Orua+TwypOPbUvjrOIHqofhJ20CgwkrJhretkQvum4P7vFaozkxkdbkV5miVAdZpbXmv
oe3P8jfmz5zOw3fcHN+2dn5Pel8xzNICm9aslLdddgO7v9mEq1MCC1C58Nsws/af3CEKhvRGalTiaq8SrNJYsKmORf4G/FJStm03U0c8wKY1K63TP2xkbpNT
PubG0cyfOb1ZgJ8MkBVdvARcPaJm0tFdxLa5SeERu0srmpz+LHsCWXaBCx1R6o8bmYudVThtAKSnto6e+Ep/XCn4cPlRK9WrtpXUfLqcvL99QlauC/1wneH8
RezchrnzWReSXL/2OMsOnN6soN2RGqc5zL+/dcJtcXZ405qV8vUBg+Xbdz5ObqgB4VJ5JAAXfhs+6XuGa3XCtbr1/9PW1fFwfh0yktza8PRkloy8QdasmRc3
YjVp4i1WSbal+z2Va9kBjevXHme+L8yGufPjKF9kKCBjJ6T0w3WIkBYXAVgAqdrKjk175C+iARrX/OWhmDm80npkyEjlakcE2hGBSFXkthlzZTi4z+rIFSlG
bmB7/hrprNURyfDM5gYe+q6OnQeO/iyNUB5Jd7ZK1uKcQfOBbZz7qpwx6DfyyFuzGOZR2J2qMO0Eee36Wsk+HfZFFMH6oM72kEYPTxKBxSsonJArN859VZp+
THzbmXFAglU/bwC2RJM89F0dU/ONUDoDyfb8yNBLiiuuydXMEOqRopkp+Cx7AqQK0h2C8NYf0SI1kV/cBOwLBixVUl8r0WvDzY5T716zXCoNfilD5chOgywz
ULF2Pm6XilOFL6okU7cqzNxbf9oPzKpKhn6yVJ0JNLWjG5s3G60ywJ5HHpWFo0bSrWgNwqU2mwr212hUxOQIgiEdnCq9RIDg/aPZ+sQYWVVSjM2bHddjYF7H
Dx742RxJM/fW8/hHtRT6Je724Omp4ls8z3C4k5zWs4utJIpURSopNkszCYditap7dY01H/mtX293TG9R9Z8yAL5Xo6NJYX/UVn4f2tukDcxUU6ZGUBr8UklO
QpxpFHk+m7tceoQAp0q6HUSycdpu+ObUzUJARvP7HDpufb9t/+HWR/3gzWfEA888J9SObkJfF8qim66T3z81mfyD4RNqgfpaiZ4q8K1bwuZxN1ip6Xsee1J8
8OYzzT7K48cbrIzjqRbPTHW/aLNOQvskPC7IcCp4hOCzuctlbI3AKjTFZFOF3UlGxHHNsifgwugrDJfrxgxmJJNo9gSeNgBcItrwGUuPsqdKxBeKaqLFn7ia
dxwBQp1VOQv7CthbsIqczAS8dgVpVxHJxu8t8jfw+O76UzpFrvZGWNahXdQ/OZxvZOq0ygALqg7y7KN38VXeh2L4dbcKgP1zZ0j/y682TV+nRuPpCl1CxwTK
l3yJrCun/9BhovCbL8UL0x9iQVBaJzN2eKVVq4RTZgMz1f0zmw3QeFzGIZB2FWdmInu27LKyh1axyDS/kXKxPOQSmfYs9FTBuVJAqkBGZg42fLDKMg+xhb0T
aQHldEiTzGqfS4CMsXmxM/pNwxIj1WnazrULPrHKx55U8NoV65/LruCr0k8IgtiH3KpDpyZlT4C68iOsCEt6ZmWw+J0ZmGnbDUvfbfLCIzqp5LptlKcY90Bl
A+LQHl54fbb4fMV7nN8/i1n7w/j8wSbMHgAJrdqdsvALDmokpghy3IoleFOVByVxzp/S8QJkpOtIbSuxnRtNlLUb5CLQIQHdYSPdYYylhTfXseWzXdjOiY+0
CiLjey2lwm0nUrW7qgQJsWpSnI2vSsfVoRFuQqVgz8B9wXjh25TX5J0S0zNoCA8TVM6SxSv/KVfPuVx0ve0yPAfDuLy2Jg8wIMF3QIuft2sGBE5vhjVEEltA
Sawut/rkuquCCdddRod2rcUNV14ld5b+QI8Mo1z8xF9eZefWEoxUbRi/NLKdz973e6uNbOeBo8wPJREIBJqPks7u0GIOo3GtwSkELq/xRF2RA2T6M8EPt7L1
k5XS7H+QngyE0fgiiIy913x/RNDOQ+fzM9CrjSyljBzIRfOWGf0HjkxkDFZ36wa4PKebCFrla5pNCndwGSNQHUC0V+Ock0vHTRK3jP4vnpqK8G3Kk+bMvurM
NIZFty+zgJFVFWQMRpfriTz9DaUNdFZgiCchrm5vZQo7teH6W68U77w4Q+pECRIVvx+PLslTBGb6aOSIwfQfOkx8tXsnPTLO5pU5/+LFJx+XAKNBLH5nBq/p
EKQhrofwrWobwq4gIqdRSVYtR3D4dbc2yQHEnvi1/gb8IUliisBl5hdizBgYY2BuAW9WFFsOrQyslVoewuYegAbooXJqPt8BdjeJ6Wl4clrhq9It1b/+g61W
b6TNkUZjt7rgoCSn/SmagA42XQSl0X/W+EpIT0IJNDRpGBF2t7iov5duriQyM5xxQ6F60RwZ3jhLxtrUZx+9Ky4vHyvUgDRCqnCtTmfFCM0WlTa06CTOfX4a
C95/Tzg87SzBBAMB3MJQe7HmZPbMl5hw6RDmvf8ZD/9+kvWDFe8vktff/RJ3KjAupnRcokn2OmxkdxCIsmIrTat2dPPC67PjijyNT/2czfX4Q7JJssmssZgd
SMNtxud/9oHr+XbbRjH40puFrCtH37VAahufkabTp6QY9zViZFZcJ5NSWs8nL0db50Vq0zO9KyRbZFNtAoCyVm0su9F4NlDhTLZHEhB6SgakRv4/6GPy07N4
6qU8Vn64juaoZa+8Y4plU5t7YAEJBQc1K54227RdEd+gXEpm7Q836x9cf9UwdhSuEGYJedOalTL43XZrrj62tjDv/c+4+6abJYD9twNFn2smCoCls6bI6x9/
OQ6MeUKQ20Gh7ttNmBHB8OtuFd9s+0LENozGXrP2h9lQbdh6818sCMqlJFhl9B/oVcfi/rZnVgaffTIzriU93pS6cY3sSkAaqXqXgNcnL0OrjdZfZE3zkU7e
Qf3UTEDbw8flbr35tvCwIwm1RuKr0vG6oupbpCpShgIsXzAbW1tphYCy0yBh1gPWF61l5t67GOJJwFelsy9whEC1Rh6tcaowuJftpJ6/aftjSRNis2/vvP5X
Pr5ymLjrkSfk6y/PZlijExorfLWjm9VzXqKwWwazDx0RJfkb5Ccvz5HXg3jvufsMoEVart+e/wFqRzczZjwrWmoxN4GZ3UGlIJJNbNx6Hq7VyQuE8QdhdyhM
hoD01BqyUnUGehJJtwvyamy8tS6izr3ZJKRnGLxKdidDxl1scDdIgwvw7Rd2cGy7QXIV24fRUpWwubDwZ/UDVGyuxzukFdjdSH+ZEKlKE9Yu7YhA6QSKe6DQ
fsqXoa8L5br5q4XtvmEsLAoDiThVcGLEwM0JPNbpC0hY62+gsEqnLARr2gsm9kts4nyNHDGY7ItWiBdmvc3OA0cturZXVxXz0PhHLeGb/QdvaXDJ0tfQsi8X
u78yQHBTaqZ450+XgSYpqNJI86bzxrYvhPlajQU/Z3M9hX7J0NRjnONtS4Y7ASK1hNhU8/qgTqDK+Lqr3Xj0+7BRVhbm1aDkzuwEAotXW9om4bzxQouEdUq/
wXS9KpVARPjr5+ygaOkKbG0OoB+OhtxhKk5LlicFQIMjOVqzThUkBY6DLAX6kNC5FQ1+4jpk41rDQ+VG86Q3m7CvgJVzn5CDx18sBvVRrR69U+HNMR8wgBpJ
sX9RJflibR05biWOR8fUBs8+elfUxKz7hodG32alcj/8+M24/oOAhG6Ll7J/1EhRUxSQS6Y9Kh90SPH32y+HDip3/On3zd7f7G9rmRNItE7zypoEKKsH6snw
2Bjcy2YVlWwpCmN7q1Ya2y9lTH9F9P4/mfuG0UzabZyotzlRtC9R7S4mjethsYCu/2ArSxftRUTqAqoz03D+ykpPm5fxtDVAffX37K3+nkH04VxvZ4o2RLNT
MhSIdMo60SNes36oDuHoLqBAapUBnhuVLd1p6aLM7cbjdpHhdfG900VaShv8ndLRO9rIlUb4tuyAZuXIPS6QhyI34TSYvsoCOvmBMDeEjjOuf1ITswAGDdt1
N90uzfGu9995Q5hM5yvCEl+EfcvVXmHgko9Z/rvRaPt8vPbHxyRggKCZUz85v45VPoWudhjWxxaplUB55NmX+sOU+sOMz0nk7sxEVoSlpRFkZTnpFcfx1/gp
95VR4SvjaEU1e/Z8bw2yJvXOgXA5mnoWQ8ZdTEZ/Q8Wvn7PDEL40Ur429wDuuW8IZyphnvpHmHBgw2nR2p4UAAnVhxoVhMKED9ZFWrS98JYHGQpIm3uAkPZy
4fF66NY7kxVLylHaJaGHyhHtkqw8elVJMVUlxXJTo/dJHTpBTJjxF27tEC98d3sjWxZ48UmrSJKc4RQXjf096aMvRaSqBGqE0RrdT40DwaodPq4eOUaaGbxX
PnhJjBj8G8Bg3MoVhie9plTH1d5oBRvx6Qdi2eXXSBMEZ3fIECbJpAmaKZs1ZBVkuWw43Sr1+avY8q9Z/LStTAL0zBkqMiY9Q7kGT+bVk1h9nEkXpLCivcp6
XwPrps1kywdzWsx2iTNzCHdwIfyl9Ojr4vbRKfgxbH7R0hUIjKkjHGk0hOD89lApk+jidpHgUjnq2Ct2f7VBmmP8u34JEwBGD5oS3ke4NoyvSie9bzc2t/MA
QaT2I6ozk2RnZ7r2ymDZ0mIUDljlSzrkCDXDaXH1tD200rJ1XS8cIP755jP06JRoRQULtzYwpI9CoGwPn9zyuHUyAEKVAbn860LsCweK3Kl/wZ1zLgGfxrxq
CQ4jtNpeXMr462+xunJfmf8XMeHSIZYQc83GDA26uyHg03B7VTwZCVy++O/ikyHXSP2QxtO3XifbJL8v7roky6KeAxB9EhB+HwX3vkbNmnlxwtzywRxZvv1z
Bj09Szizs5izRaPeUc/dmYkM75pIydsvcFuoXGxas9KKRqRzRKTpRsPmSEPzlyI9GUye2pdglcaiKZ+wbYtR5dNqJe6+XRk7oQd5SypZv6WcHzWVIblucked
z/z7guz+akMjn0oQ+HergTrfW1Rwir8e93mtULzpyEMuoR+qg8zf4e7bld9knomS6o1O9kSmZ2SoHCU5CeW86zkc7mG97tuzX7actWUHNDZUa+TktqIkfzVL
b7k5TvhdenYT7btnYRZ6Fg//ndxz7+ukO4TlN+w8cJSLRj5g8Rm+8PpsMeG6y6x2sdiuHJeI0MF5VYJVBoGT7JZpEDFHEkuP3HqjnPfl9mi2MlXgXzCLTZdd
YPUHtO+eRdcLBwgzNV1VUsySmwZJdfEqcgep7NOxmlO6q4LZM1+y0uOHwz3Q+l9HvTgboZ5FfVkpNmcr3p3cm8J1IR4Zv4RtWwwaHBkqR9ErWJm3h7wlBqtX
j95urut/DvU1PzD3hY0sW50nf5VysK06GmOWFRmKpXd2fC7e6z6Hbq4khMfVTF0gIPVDdWhr/oZJZLTg/fdEz6wMlh3QjIZJh4IzM5H8J19m+V03WydY7ejm
3aUfia1FX7OjcIX4ZtsX4tttG8WC998TgzscpnNpERMcAr3qGENGXW8VVe6a+ZK4Z+K1lEQmaQMyPpvoiWHjyu4gWOXTKdN1lPPP48q33hamU3Xv6FvkF9/s
YFp7QXpVERNTYOY7b4slnxeKb7Z9IfZt/1Js2fApH3wyV8T2DCx+4ma54enJuOwKekcbs/YbzSk9Ms7m/XfeECLJ6J2sW/dP63D16uNl2kOX8Na8Fbw8dR5a
KGiwr8XwJNeXlfJ56X7KqvbjtKu0Tk3kR01FP/wTsYTTv1pb+F7/96TLPrhG9qJoaUS1p6ZxjrctPTolYktPp8HvQWm3Hx1jdMoYHwcZNFRfn2smij4jL2HW
/rDVb6dUhnnr1psx1aNpIt6e/TJm2tXuSMUO0CmDnlkZXH/VMOu+zh51vWVaHnjmOTFm4lhL+B69af7ALeJJmi7xKqyulNBeJz3nXPrM/7vYMv5BqR/SuOea
J+VH+W+L9y88Dy48r9nnMmLwb/hm2xdi0pjx1mfYOPdVWbp9mxg//0P0jETWVums/6mBnEEXMGrMCLF4ziypF82R5E4RvXIGcaE3iaeeWsax7XsjYV4dvbOz
qQ9VUFwQAAJy+KiLxW0TurMvcISFeQHCB4+Re15b3KOHY5N7hcWBeJJhntMDgM9H2OECdhEO1Bmkiv1bkXz5uRwpPGYlPAASUhUaUjwoQkfagshQwBgEDRRK
GTnVWz6YI8/PX0NyhlN4k9uwwZWB//O8uN0DsYROJ7v6X3YnsTX8Zx+964TCt2oLmowjabq4o2B1Jfg7QPZVl3CO9mexfOJjUv6Uz7WX3SS//vyfzeYEYmsU
n694j4ef+pt4bfZbUj+kEfq6UM4Y9Bv6jhwhwjX1FJbv4pXScmmGbFplgAbfl+C9htnzVhuqHqwYf8yo7kB3HiowGm5Lg8cpKKji89L9jB3sjMzNrOWcwkP4
t5T8OhqgIRBAOFzGzH51BWJrPWS3wnvVxewMVSPcrRko6gEbg89ry8qaNMJlOiog7Qa1q+IeKERaN2POvjaIVhkgVBloEhWYar/1HU/x6E8N+LdrOCOdL+U1
0uojkHaVwXbBrPF/oHjlP6VIcnLFfRPFbVPuZdkBzYi7I/l9syPItOWxpkCpDOOs1VF0KEXQBQVqQXcIulx3OfKQECv++KjU9vn47e9ulH/b8KHwS0kgqFkh
oEg2/ttQVUf3Pq2RI/9A6uIPqaostuYCN859VTb+jKJzNgnnjRci1ca2/PXNPvs/PbUg7us9mwvxVf6AUM8i0O8cALYWFLAlFDCYzn4NAMjqcitHLNSzCFTB
OAXG9VNJn9aW2FPx3pBWMKQVK/a0odDvZd0S1fJiZdfrUFIV0bbyKw7nz7LCtMYLILTKADMG/Ua2mzZFuPtdznJfHcKhGIORB412KNWuIgV8r0WbQwr8+/iv
UokWrMe22U+4n4cefVqxW48SObsFjIukb8eV6hQX+Kz9BoYzkwRuJ8WhBGyawBaIt6trhUI5gh2BeitCMrt0hSORtQUBtKeus3wYq3UtMgVklrCVvhOF6JeN
BvRQjpN2uTGGXlFezg7fPvRDdUau/3BFNMEWma+U1eXotjo+W7SOHys/txJxsSRRsdcZQhL6OQAQSU4cnnbUAq39G8CucuwQlGzaQ/CqXihVGrpIgpjUa4km
CfiOsjt4lOKtgl3VUSpZ5etpUq8NUhNT7GgpeaFVBqi5a5yUf3pWnHvfXc2nplMl4z57kVVXHhPFK/8pa5culynVYVE/42+EU7uibDnOTo5zbnZSHL9/QEL+
wTDFIQFuJ2HKsQENbhfCnYQtXSWxg0Cf/CqHXn7N2PDR1y3GfvQBBVKwW4cefVvFVEUVnEISnPcZW58YI2Pn9K1Sb105WqTPU6sDbc2TUi1yI1JcbHd0F7u8
F5HrTWDMqO7k9BtGWUiyMC/Ayrw91JeVInEKNTnJosAV4f3sziuUZk/G6e43OiUAKMkqzp6/Ezv8RpxqXD8itkL+piwKXCq7qiWyQOftURojOqncMv8Iu9ce
Q6upgFpjJYuaIpChgAz/ZHjo/YcOE2e0P5PMjHTSz+5Iujudb7aWWHX6WDRv/esTMtUXFJ7RQzlS4aP1QY0fK3/C5iviSMfujH35OZ77+FUeH4koyd8gawtX
y5R7HxINC/5OmFbIQB07inTS+0cp4v2KIBDUULaE0d0qMrUzDamQMKgNiR0MwMYKv0s/l/jn4vcoc9iY/4dXSNy6ikB6FtLjxp3qRHiSWL94DTX/eqNZ4d/z
2JMiN3cQPl+QYDDIvgMHCAYChrNYGUDtGJT1tjPEiq3lrFgCvbOzmfzHS/jn7eeybHR3Apt382bBYXYWBVGSf4zjQY6l52tyiEI6OJSfDwCtMsDvBucQWGfw
5ZncPVL7EWXzDqSrN12RFPdphRI6Dp3aEqyqQ6upQNSss3bxgJNWg8aJ+ryA1CoD5ORkx+XszWLOjSOHiaemv8yK9xfJWIaumn+9IYv+9Ubc74+eeId4cvpk
enSKdBYtfZVxNz8stn6y0gDBuAcFC/4O6W2QtZKATwNvtA2rLBQdtRbuJNr0s1lbQUqnvN5I+O/To1MbegC7nruVF2apFli3NrOzyBR8/6HDxNNTn4wu24xk
IwEefONTNq1ZidrRTWLuFBGurkCL3FPRJ2sZXVjK/U9czthru6EM7s7kwZC3xM3sDz8nTAVaeZ0h+BZb8vRfLg9wy0MTrOSO1WywqdyiZVftCsHUJKt0TK3f
6msTdidKstGwkJzhFAAvPvm4XLbumyYt1WYv37tLPxJdLxwgZF15E7U2/LpbxbfbNop3Xv9rnO/RXRUsePsFel8xTADUFq6WCeMeJLGDIMmjsCdFMUDQiAJH
OJQTCr/gk7fj3scsOG384XsxeuIdIo5GLnK/XXp2EzPfeVt8vuI9S/glmmTZAY3XdHho9Q6z5kByhlOYzRxmaVdJsaHoFcyY/jqzFhizjwsQuK/qxPTpI7A5
0qL8C/aMFhtzfxEn8OuNX3DzxMtJ6tWNum270A/VGdFA+XGUQAO6OwEtpONPldbAR5JToa4agwE0shiiYU05seMg1910u/xo7Ucivbunyfj2yBGDGTliMPPe
/0x8smQlvjIf3nQvkybewoiYUxR7rYiwZk156wWm3EJUE1zxgGhY8HcSOwj2oLDbp3N7hkIZoLtV2uS0xiON7af+Ka9x6OXX44T/VXIKwWYIp3p0asM7r/+V
724fJ158YwE7tu+gXbu23HjNNTRuGjEbQwHK99bz+pibpQns0NeFkq8LUTu6jWqePcOqsirtknj9pVWGwzq2Fwt0gduTyJ9fvpzXHtDYVRAWQq+QBoFlyWmt
sj4hAERMN0vpdgOBQ6aPYMWYQGSTlxOp/ciOvD0Me+BciiMtULuCdchAGFu/gejb9yKITge7MwcINTlGRR0+wIL/nsU7r/81DgCv6Vix+4TrLjsp19+yAxqL
/A0sx0aWgJx0yYK3X2DczcSZg/oICOqB/FIN3AnYUpSo8CfPZNtLTYU/ZbOGUh1mIWFu9ircnRlfgj6/fxbvvP7XEzaLmMJ3tVdZ99JMvGclCZE5IO53S/dW
GGVrTUXiNrKnuIVCBa+/tIoevd24+6dQcFASaG/jzhdH8vCtP9CwAyFtZyAcCCiQ/xYAuiqws9H3Dh9QZN43G4X3gvPo9cdhbJm2FBnRAmzdheLvQg93Ev5Q
GCWlLXpVDXV9WpGQPYTw/IUATPvT3cIgcuDk08GaZIEQ+GOA0NLDnbKxjmWBCLGSQ7LblQQ1Eo/Q+Ordv3HhDc2DYA8K3dpLuiFPKnyAHUIiq3Ue26Txtk/n
yX4JBmHjSdrBzdFyc8wcYPhz90Fk3L1R15K4+6abpX5IQ3SIptCF3S0UvYKZL6/mjkVXI+ySYBXktbdxz4zbmTH+vw2z0fECRNKyU44EWvQB1EbLImVtkIqt
Bl6cQ7rQ5/7hVr1faj+yOt+Hq70giMJehw1xldEv36byK+tmLhk+mFMd/wpII0Vr0p+tCMsm/YCP767nNx8eZeWW6KycrVcrsvylBCY/Zr3WV+/+jWEjc+N8
gvqD0vL0WxK+3ZFKsEoj8PfZyHXLyXIlItyGfd4e0rgh7zjXrz1+whnHxixkJ7suzM21Ih9T8CbTCsCudeVUrKm2wtlglcTnTeQPfzA0pJpia0rM9Us5gb51
X0BlA3q1jnP0ufQeOzTa8lSwE+lrIN0hKKuWXJrbmiz/Omo/eVWerIXatN2v6Ybqz4vs1TGzdncq0e5ZU93/16rjvFZQbyVgbH1bk+VKxDbjNTZddoHM9nSO
O3GL35nRBATmUqzGwv/n4vet6d47zrAx5moXW58YIwP3Pkz/cBE9+rayBjOXH9S4MM+Y+DkRoBv/O1EaedSYEUbNJJLRE3Yn+uE6Y+pH3UtJ4R7cwuj2BVhd
KZHXdqfvlcOptzlbdAab6wk8LQAc8QcoXL/b4NDxaaRP6GOBQAsFWbNkj5UQKV+8g23THreE31ILdazjFluhM6t0ja/Hd9dzQ95xtoc0tFSB7lY5N6cN3YrW
sOPyq2Tt84/L9t2zmDr9Xkv4s/YbPAGL35nBFeNus0DgG/soeU83PfkBkrjhm+jc4QvXjqDrhQNEzZp58turJsqjn86O0wYAczc3cOG34RZp6Gg0dNOcRiOG
H8nscJaBtdKKpCIbWUo3Vcb5aF0Vo/d/wLiuKKkKZtHNiJ0j/QvV2r+nAcyUZumH69GrjWFE6WsgfUIfev1xGEpyEg3r1iGqNVyBOjbf/4TRgNnZy4mEb27C
ulMxTnqulHGsnebDM+lZ1tUoFjmScCfRv+0O/Pf9iaKbrrP6Bh67/wFh/t3OA0dZWBRmXchoK39v5v3WCatdulw2Z/MX+RvwB4mbXP7ztKetucA9jzwqg+NH
0bPab4HATAPnCdFs+3rsDMRwm7B8muY0QokmeXrmX8g4NxICB9bG0dLW1RyFygar53+3bkwABTok0LVvF5QUW7Mjc+aO4n+LJu7Qtl0E532G4lAIYtDFOYd0
ocf032NzpJE3fw26viMKnH0++l92J6t2+FocoW7M69NY8K/p0cxdbNzew61S8vBUav71hlQ7uhFJTkSSE9t/nW+93jS/gu6w4UmFp196g5l763nn9b9amiBW
+D+mpLA+Qnnnbm9MLpv3Vt6zv2VbzWaULWOvlVl2EUfQ4NGN8fUFlS2zkzQn9GUHNB7fXc+FuzUmrK0j57IH8e2NH8ERdifY3XEMqIZ/Jq1ZzoxBSehK2q9j
AqgukUq7JLYvWouSv8Oy93q1jrufjaEzrjRy87XncnnRRyLlyksN1tD8DXLUb0bKJ158D73qWJMH0JyDtPPAUauUS8z+PiWmKcUpJIcPKLIx2tfVVpEnBI/v
ricgbOT0t1Hn38ahl1+TXeqMosp7M+9n2Mhc4c00hP99OIG1fmMULU0ReHqqlGswYW2dwTsUk1HTD0WJKVzokJoQv/fPvI+QbFEbEDe6pfHM5gZeKWrAN38V
W2+9UJptZuLMHJS+44SupBndVKleklLboHe0WYI3zYBB15dAYrr733MCnTGqoquMtx0mY8Wnf4sueDJBAJDzQLQ5w/PyX+n1dJQ27R9PPSPLfaUn9IhLNMnj
u+uZ5leazNsrNRLdYTPUbWpCs3ZNSVbpYk/Bo0tKEbj72fB9u5F3H5wMQNoZUdLnxe/MYPuWT/ki3I6pWxX8IYktReHzectYu3gJujuBHUKiVIZx2ZVmRt81
ZNXWJiTOsZR6/siewEd/aogjqIj9/HecYeOLS1rxL5ePwzMekSbAlL7jhK3XUGG2gdkcaZDiIaN/x+juJppq1KxeSUjhEbFtdz8rCujazE+VBr9UGvyyYUcJ
ZX//zOjFq5HW3jyAtH6JlnBsXq/1/SvG3Wa1ZNMCY8a4TRrraoxR7VgefL8iKEXgSo0QI4hoeNoEwLrN+lv/5Jl8OmScDH1dKEeNGdGkkcNsQM3U4se0tt8z
SfL0nzhXCtaKEytKEQGHW4abzDj4a6L/P8WnxzGXx5o5gGG/7cXdD4wVVuk4vJ+GfceNZFBtGC1CAZud7Yk7HCYInJFciEnZ+4v7ACbzh3ZEYGtdLre8vZKK
xdtIdxtrTcoCUTUpHSpOISmaMtuaIJ71zPjmo4A9R7h+7XHerFbi6OdptL41A8lg87SlCoslo8l9JnZmzXufsuGqQXLrX5+w2sOay9T5a4yHVte+jTW/l3v/
ZaQOnSC2fDBHFo2+QAZfeo1wrW7R0MRl0g63sjRmrjuaVyttNF1nDsLk1yiM22TY+1jzZ4LghekPWc6ftn2ZNIpoRl1AKGeR0C+NrjkdCVZJRIqwwCfsksAW
DV+Vjpbe0LQo5FD/vShA7ehusgFcSbGx5eX57MsvJsuVyE5/HRWb6xHVRnNncN5nlgf7/NSbRWPmrJ0HjnL92uNMLlKtgQoAV6qMc3JiQeFqr9LTrjarjs3r
jXFXsWzMLbKqpJg+10wU6wvfF42rjpyAKsZlV5i66HmufGSqANj61yfkoyOulc1pm3Nk1CnN7qC2SBTRWDPMDClx7GWxJuH5fzwdLSpFeimTeueQkKowcXQK
gNXcYmqgdEUhwVeK7+OjZLbvFbcrOet0GEKOtGslYtVKUiQDJVJcFnGxmtZN/GXhbKMrJRSQRVNmo/p99PAksT2ksSIYJrA5zLYZcyVA1vmDmkzTPvRdHePz
FQJVxriXHrPmJANpMXybD84jBB5hdPLkuBXSHYLOSlP7r1UG2P3VBtm+exYz33lbfPXu35qdSG7pSkwxHD5Xe5Wp0+/llTX/FF0vHCCaMIQ3ItW8NDXq13iE
wX7SuPnUbF03hVIs4caieq7fHb/QYsTg32BS2yhapJfS+zu8nrZM7JdIfuRwuNrHL+/Uao+yu2jPafn1SnPTwVHbFo/ath635QgW5H0TpUkPBWTRAzORgTA9
PAZgdj71OoRKkcIjZv3jnjg7/9t/HecNXzhu1i9OXdqVuBMz3CaYVxBmT5lxWgZ5Eyw278a5CpHk5J7HnhQ7CldYk7zLDmgthmQZssHqNUxMEQZNTUhnfoHh
7E64qCfvFXzClBdfESZvceNdSW4RVf9r/Q08nF9HTgdbHAi6qwKvrjU9makJrAgJfrsxahYAnn35L9Y0ldIuCeFuza39FGu9bKx/JuxG7uRYoB6tyM+xqu3/
XhTQ3MMFyOw3yCpOLH/p0TiVKEMBuX3Ko8hAmO4hYW38eGDazZzfP4sSTXLDN8d5bFMDair0tKuW8Btv5TYng80i0MNP/Y09H63giyppAWIcksDmNcYDSlYt
Uqf1he+LF6Y/ZKVyV4Ql63U9bto4znTYW5GYIvDYoxrFa1dY5Qsz9qM6lh3Q6K4K/nTvLXzz+XKLdMpU0cGtP5AjpVUmLqzSEZt9zL/vZcZ1tEV9lpjIwLTb
pBprYEwVPTOkcOFujRVhSY9ObZgx41ljxqC6RA5P9THEkxB3+s3LrAvsCf6EDCmwo1GNL1WcZjm4sqEJNlIS99P5/Ay2mMsd7RnooVKU5GgbkgwF5I6XZgoZ
s1KtvrqcV1cV42vvxe1Sucul4lNURLVGEMVIVUZuUKkOk24Ht1CtU/PEi+/xyp+fkUq3cWKHGEbBQY3uEQ5gk3BKqwzQf+gw8fmK9+LSy8EqDb80/ImWqomN
Z/hNDeML6azcEubmJWFu65fAxH6J9Mg4m8XvzGD0TfeKFe8vkiLJyeq/vSFvnzBClGgGb0JA2Gi9eT5L18yTpAoxdfq91usPcKisC0iwx4AAEG7JpREh6pH9
BGuCu3HXHkWkuGjrzRBP5WayANEiFV14cx26rww6hCnzJSCkX7azSWHmary61uyMoK2l/T9CyDgSZctG9hvI0R3FcZwAcQ2JoWjqEmDmiwslLy4EewZdPGHR
Oq073n65SI+TAd5ulKcqSIdiAMJhY2Bk3013VRg8Po/cIUWSExlYK20bVwp/78usqd+S/A0WZ++9t08glqVjXaRQkoHkjq4JJxR8czH+uMg07sotYd7whZld
rfNlX+NkTpp4i0VUHfYVsHbxcl64dgR5HVTU/B3UFq6WIsnJ0ucny3S1wWJD97ZXcFWHCYZ03F7DYfSXNqBu3Y2+sZAKXxml27eh1FTKmspjxrKNtO5i3cz7
KejQhvVhPa6pNda/KF29DWrqURzfs2trws9vCOlgiyebPzsmdmyoqsNzfg7FhWuQoQCmFohTqbVh1L7jhAyVo9eGjQJGqBRCpez+qlzCBrZ8MCeaq7ZnkJU9
RFz8j98TRGBLUSzhP3LftLgsX/28+dJ/1WWCM+H1l2cbe4Vw0vXCAcKcDlp2QMPfwYZHGqHQc2cmnvABeNsrlB/UmiWmGNc/ibKQ0QdAagITArCgvWTE4N/Q
pZ9L7NlspGNWvfwqt111KcpBDd9Lj1qbRkWSk1f+/IxMdDjFsw9cH+ElBE9HlbynZ1L48VuypvJYE+dS7egmOcMppHMYC6bfSpmrDW+2IHxzvvG1DQFQ9wEC
v88ki3bHHerT7giKfUNjuTTW7Prx9Qss9moh/VLW6EJxebl01MWs3uhHx4lqB9WeI2xOo3W6fnOhsW8vAhpZV44IQfHHpbJbH6/IeegyspG899FKHrlvWpRs
oucIoW1fZhR7FrzKivETWflxnnX6x159r5VQCXZQCa81ahF/u/jcZpsz4gBbdYzsDq2jW1CrtDhKmqcHJzF98U5KNgsY1Y0FCP4CTBo3loe/moTa0c3urzbI
L77ZIXZvCxD6ulCKJCdqZ6+xRCrJyYuP3CHPTlHEPROvJaeDjbUfLcPMT8QNiKS4aNt/uHDmdMQ7eBTjIxR60/Rorr8xCNwCKtZUU7+5ApEclDLUcqLqF5kN
rAsdo/N5vyPg+1JoFbukSFWk2taLnuChS7+B3Hb/cL5/aZM14RIObEALOVEHXYJ4MJekGil0nx81UEp9WanVL7hk2qPyb/28wmc7xPgxD1kPJ/nW28Wx3AmI
qXVC7logP5s3X5asX20Nbaod3Qy/5WZW7DnC6rw88j7+jD17vpflXy8SjRtMGsfoyw5oLFxcR6a7jjFD7JGt6CoLNtXhlpJxHW24BczO8XD+/TfJ4MeayLvy
dmZePYzBIy9DfdJt1QVefvhRfPtVi+ZVeIcKldVWhfLh30+SbVLaiLRzs5g57k8WVY1wDRPC4UT0y+bc3C6M7WuL00ILEHGm2CTvNIHgEjBr0To47Ifk+I1j
8al98csAoOzgj9gcqrEV6/u5QugVcsiIseL2J0Yyf85mCtfuwe1qw+QFv2fuB8V8+uoCFMqpf2sW6noPYtAlKF4P0uuhdfVA6soGi4YFkxHSLx8a/5iMvfnW
Y/4sjo8fjqhpIPH+Z6ibEkAPlbJnc9BYnqC6QQsw5pqHKf5uvdVgueD990RsFOBXBJ5Ga29n7TfCygaHwsyCeiDEmCHGurlbPQlMC0j8NWGmZtjo0akNz0+9
WTz8+0ky9HUhD09zknX+IBG7CtYkZBBJxgIorXwvJHiEOFNYo1r3jH/UWjtv82aTOHiSCDtcDOmfzrDstmR3UK2qp0eXLEBQcAKSR7eA0k117FpXjkgOyuaG
bGIXfJ0WV3DjKyVxP2URbuBwtYbLnUZi7xykkiby9uisXrqDTE87vBnn4E5RWbm+lD07ggi9QspQQNpal0utzE946Vy0Dxeg+/xG6/igriT+4dkmyG095s8i
fPUQZKAOWa2j92lFwpTnrXVy7XLuEK2vmCi0ygA7P3/bevgiyUmvPr2jKeQqDaUyTLBKi1v7YuYUwBhkfaNI5/GPai362AX948PGC/v3tF4fYOfnbxsbPdK6
CdkhR1jv7x4iZKjc4kRQ3AOF7bw7RKxglGSV1lf/Xlw8YShfP9OTj65NtYQPRk9EvogIX7YsPJeANS99CureuOEQfomlUc5GhYOaymNNNEF6bjZquodwTfMv
E66piEsdmx0t4W1rpAkEsdkHgzNpPfk9C3atrpwuGgbnWssR1RqJsuU4uJ0k33q7EElOjna8EFkTRpyZQ8LQZ0TKFXdZf6/XN+3Ry+6gWqagNNBAeY3EY4/N
PSRR6A9zy/wj7DxwlO6q4L2uUYbS/aEoVY7Sd5xQuo0Take3sbzBHgFGI4ZvYXcLJTnJ2I849BlrduCKaW+LRdOH87RH5821objGE7cw1P5C/cTCdwuDLGrX
unLruf6c67R2BrU6GCTRcQ711QZTyI+6gjroEnooxxk2KIOFeQEo/Z5Arcbgfm4q9v+O0ry1Qm1XJvVDGlJ4BAQMGtkIEOSOEqGu98CgS2h15XQhUm3o5+UY
wAASHecQdiSh+/wkVp9Dff/xtPYMMdjH/WES+t4ipCeDhvC+6L0ntmki/FgWUn9IWtm/rFTdWrTu9bTF5z/C9Qt1XhgprS1hTUvOSeg40ZRbhKJXGITY7iFx
TGlqWjchHE70Q3XUHypFSU4ia+zd4rZR2SQ4OjN76rfk7f2eCRO6MMTTo1nh+4XSLAjSFYPUesn0VaAGMMeCoqNhgV9+MESrDBCu9nFWxzMIHgojkm3UV39P
eoez2HnwR0Zf9Rrd+ngY849R5P19Gfe/PNsikdQj84RC+iUh0MgAjI5XNUIkVf/WLNR0D4npGeg+P4rXExlJP4ZKGbYI8BI5BzBWuduyI5wF/lKOt6CFYoWv
V+txqt9M/IQdSaipNtRUAwRHg4d4skACR5oFgX7IWBJNbdgayVJSbM0K3+iwdtHDpXKOI5E3Fu1kT6AY4XHx5oPZjD7fYUUnj2rEnfyWhJ+twKwHl8JBG4rD
htLOSM6ZCbnmFlv8MvwAZQGSMnMttjCAMn5E8Xpo3TOTXVv2Mn3yUrZv8Rk2sEYXJp1ZS9clQwdRGjzOns2F6IFCeTxQiNyQJpQUG0m9c9DdGegODzqgODxQ
XWdpIAAcLhK95yDLyghvPvH9+2s0i7q1vlbiFII97dtAsCEmK2ejDcm428M0P5SHapl0QYq1GsZMdplNmr3H3CYCgQpqC1daal/azkBGhG/OUG7bUkdRrURJ
9dLvim68McFjjZo1J3zTy29M2e8WBlvYrnXl0CHMsD9czOq5UU4BNa2b6NLxbIpXRnOGikP5ZdrCzW1VjWnjdJ+fLlcNp1t6D4oW7kEr80dPPFFG8ayxd4vG
PW7Zub+hy7nxdXbTcTy+foFsWPSUDM+ZjrIxH6W6jLAjCcXrsTSECcSE9JiVtTE+gF51jOB30eKIme9PTBFWzaOr3RatSKYKlOwkykt3cVZNHWtSW7MiLOmQ
0PSsSCVN5PbtgtudhlTShOIeKITdGd0wbncZ8/2R9faJ6W7uuX8gG/50btyc4aMarNd0siOEVS0Jf5CqEPxwKxtfXg0dwoz+x6W08rrRKnZJcz3vFVcNapZs
s6WlEbaTLY1qkFEHRdu+TCbqNwmRbLMevCmEXUWHGDzud0anauE+SI4miUz7tHvNchmL1IT0DLq62rAv5MLmHoBemWTUGRqbn4pd0kw/q2ndRIL3IjR3Bl0y
PJRKMO4kPc4HWPn1Npa8t5o331kk9UMaHxV9JTI8bSgNGH1/sbuCGydNZEhnyx9vkWaWctGEwYxN1uOAay7MmjH9dWMhRroHKTyQ4mHEQA1/haSkLHIyHYNQ
+npYMM7N6PMdce9nNrwOUhXLVAV8mkFRb48Xvu/bjXwyPQ/VI7hs2j0MzG3F1Jtes0gjemdnkzt4IEtmzJa/GkmULPLRpf/FTerOUv+RQv85PDdlADOnwK7C
lUKkBqWsMUCgH9LgkC9O9U8al8PwLm0Z3qUtma5LmDdfZevhuia0s6YvYYIhHAFDsd0tVGcmol82tpiOlxvHTmLP5qCMjYf/+4FH+PuSVwhGBO+MaTiJPf3C
LvHf95gVlu58P18Wf/wGn3T2tgAYpyX4YYOd5PSVLFocoHhLObImA5HuYuzVLl69rX2z8xAogmzFGFX3Vems9OtQ08Cl3taURTKAg1SFwMbjfDIpj9Y9M7l4
6mXkZCZQvrfeGNfvNEgkpWcwd+olTF1c9+tMB1u9chu/okfupcaHb6QJ6qu/Z9YWD88tGMaN445Sn99Z0L4MWY2IMwfAiiWrWVN0jC9n/I41fhtP/aMAvfLb
aGNj9hDRNWcwSyPOZPxDj1iK2jBy2xopyvcKzR6tGez+aoMUSU5rWRWhUtYtf1t+8eEIkX31CAoOapZdTEwR6FI1VL9bID4upnZpdHGTwNjiHfYVxPXam4KX
KR5UVxoLb7PROjWR654+ir5Torf10ntUZ6aObRPnSDaXlcw7GBU8QI8+reJOfmDjcT6+7RXa3JxJ1wkjEZFSsD9/D8LhpHW/DBY8cAlloeN8VuhD0QJovxYA
tO3LpLf6VuFLT6eurMwCgYxEBntK/Szc2oX3Pr6aR8d+wa4lQHtAV6xEj7EAKSDrt4bFsqJz+Xr3Eeq35sfFsyVbEHuq4g1XUu8cho32snKxj/qyUlS70X/T
HNWqmtZNKB0vMJzX/KkGc9gfZ8vvcnOFq33rJmlhYVdIq5Esf+Jxi5Qioe8twuDoc0MoIAmVGr0HqcaMo+pK484h8NdrOrH4u2pG3yHABr2v8PDoKFucurem
n4SRlcyLJHoCezVrqtpsLzdr/YNUhfVrj7Pj5U+xPX413a52oQd03JHIZplfR/TLZvJt3RjRSeW3Lx9FHlQQv5YGMMmNduevo8u4SWwvw9IEcad7zR6cqV15
d9F/8cSUBJbN/QKpIoTdSGqLUKmEDIReITcUFovy/fuaJDNkKCDDoQBqW2ntzxvSO40xuecS2FLHztowaorNYsg2PPghlhMmI3UIYTeycwTWSvlTPlOnvMF7
M++PLwylGq1V/smvWidduIcIk6BR2J3Y3AOijSDphuDHZhvEWLO/reXBeWEuHaFx+8joiTdPu18RBIWxNsajG1m+/FjBx1w93NG+wvVrj7Mjbw9MHkViusqO
Io1hHsXSGjaHyh2jMrk7M5E/fXCAHcEybMJPw6/FFm7EmaUUf/yGvOK2SWJPjBZofM3+cDfQlWenXEBmHw//PeVzZFVAoO7FBIKs0cXq1esNex/RDlaO33zP
BI+4f7JR6y8p3ENBgUG4/7cpl7A3WMeMqTELE0zhxzSkyAhlvWzwE/aV88mCuXLlrUPi2tOFXYFNx9n20uvSzOiZjp6V1ZQZqKlpXJprY/LopDhq210iia+m
GTUDM9XsVwRBBGYtx/TC84UweAnAmicwgZBlF2R3EPiqdFbkHTNG4EYb/YzhMg3VrliRi+Kv545RmTzXNZEVe47w2ocgaxS0muC/7wN4dElBC4rE1AJ7P1zA
4PtvY8X8ljFkgmDoqI6k9x3B6/d/x95NIFWEmu4xSCMDa5vp7o02mACsK9jLjblufM622FJsuF1tCFRrrM0LQCiA1CukwavTPC+2BkJxdBciySdlXTkP3v4Y
w7Z8GtNpLMi/9XGrjq+4B4rGdv7yUW7G5ybGnW4zxp7YPtFYeaMDQhAkvpfGJbAGOXxVuhVpAOxGoNoFQx1Gb0J+qUZxsB7hUNDdCZZfQGoCQx3R4dLs81uR
GylwTV541CLj0mplE8m5f87ewJb+yDydxQtnSmetzrm5XU6IsNkf7ma9r4EMdwIvLLmI2+6/EmyD0fwqCX1vEWYKtckV0Qh6bZidRUEKvw3iTlH5Xb8U3Ckq
6wr2sicQtJYpNbdkMY6j+HCdYSKSnJTu2CCf+MurVr9+8KNVVheP0neckKmDDc/em8Plt+by7X+fxXu3O3B7oyfcbM40B0JjR8JcMbF3rPCbq9EPdcDtGQqd
S4t4bWOY4mDMzq+ahibNK6YD6dENE3bVv2rY+g3YRKnFxPaLFIPMD6AcCTfZEIY9A1lXTt6LbzCoj0r3/icGwawle1nva8CvCC5/wMM7/8qlW7+u1O9UEP3H
oPQdJ6wTbzd2AVor4FJs3HPfEG67Jou9/sO8ubiEvf7DPHV/f+4a07PJpkwA27lZcTMMUZaNaMHmH9NfkztLfzAimydnGiapfbZQet9Kz/5p3HP/QL55MYv3
bneguM+y7Pmproc1BV+gt7QDSZCToZJZHWb1H17n7Y9/OuHrmbbf5DYebjNmH9d8VI9iq4gryJnPrk0b8cv6AGYRR03rJrRQqSz++A3ZdVS2cPfNolh6rQKO
zaESrtasyCBcrTFryV7uGJVJMCMRV38H7y69lJUffM8Tn/6I0vtWVLtLNBS9JRvvyZWhgFy3JF98VquT4XEy4NouvDlnJdMnx8/Mx7Jo/uutp1n0Ub5Y/Mpy
g2mrwS/NNXa2XkOFrhk0dU889WcSHV7CvgLUjm6u+PvtjO3XBre3zSkvhDZPfrAZlf9Gqc4lXsX6OiCNU5wrjEmnvAUrjEHbdkko/z2x6YtHooIsu5G1dAmj
VNw9IvxXF9bQENyHokR5GFW769dzAmVtEDp4EA6n1ab16d/fZsSbz9DDk4QUXdjr9xGu1hg+tAvlpbvYvjUKgtlLDjFpVDLBjEQWIMi5+hy+u+YcoyRakI3S
3iPw5RtdQjHXlo8XGmXkmlyRne1hZ1GQ8LY1srnRNQjIJybPE3uqRNQ8OLoLEaG30ztdRGJumji+9Cm58uM8CXmIJCf3PfKYGHN1L+uUN2cCYwkmTaGb03Cx
KddFlZJdIUk3uzHIYu7vdQmDk7hg/ko++Wi9NWirTLwN1a6gBeviJo3NKydDJUdK3JG6weO763mlqAFtcwUgoqrfm4O++32r7+DoUWmB77RXx5p2LCtmHZlW
GUAlX+p2p1A7XoDurhPa9mUyOG+AcE0YTnkqdOvrZU/REdZs9PH26EzK+2k8mldBuFqjvvp7Xl14FsNHJpN9fivyEbgEjBli5+Z+x3h7s5eZBenIIpeoLzMc
PPMEA/h9fp544m/GoqTIerrGp9/IIUT8ByUNNUWg2F1ITwY9eyuk9+1GrrsP8+UGYa5qTe3rFgPvvc5gFZfxCyVMLZAnBPl7G5AOFcXRsmo1hW84dcJ6jrqv
nkUfrmTH0t1GGrldEkpkJWx9dqbB5hkjfNWuoIV0hnkUQ/iRe7rhm+Msr5EoW47SEBKI2gAJLjeibzbh/EXWHgaAjJ69orJsQZEJYJjaqddykeIi7CugS89u
YsTGrw3kRbzMfz0+mXdenCFjGxh7XTVZbNvis3r6Rn38rvCld7ecGCUyqfrlBMNrXlTawNotOj7/ERpqdHpkJzNoSKs4wJlebeGmQ6zZrLE6r4Bj2/dCKGD5
A806MhGQStsZJKZnIFJtdO1wJm5XG2TfDNyu+C1lJjv4tMEDZbX/MC9+u1TkdHNblTmzx99fo7E+qBsLoCR069sKdz9bi06zqTlcIjrRvPubTXy5ZB87i4LG
aveYAyVtZ6BOuQvVlYQW0psQcw11wLT20eHRcZs0iiV0D4bZ8cxWdO17bDkuktLTOfbxArSvp1syuvC60eK6t+ZHNZWE4pzL2f3VBmnzZiNrg2gHtl3a7KcJ
SIN4yHWG0Zv28J+nAggTBFplgLrgKq4Yew+fLEToAeQnTyxixJvPgD2B4lADultFCWj85sOjfHN1G27NSMCZKYBWBA80EAhq5G8Kk9PfZt3kgohGyO2fzKQL
BCW3jWRVXiWF3wbxbfuSXcH6uNhcdWbSxq7iaX8WHlci0uOks0MFRyZd0tX45cwHGmLWtBmzANljnhTrNpdRZuvM4x/VklRdQXk1bAvp0RS3lkbW4GTuGKRC
R1uzTqApdFPwwYMaC/N3si6vgCNb6xHh/dbvtnU0gL0Lh7btotWYDOjVClkrmxX++50Uq3/xkS1GRJDlSmTblGLonECPq4YSrKprIvzRE+8Qt77yF/yR5zr7
gKRbe3lqGqB99yxcmz4XJQGDZPh5d7RFeu6Uv/PKn5+xXmnks38R3tETmPf0XGo+XU7KmIvxTr2HnVuOx1DMG0by3dxWeNsr8YwfJ/Gocxqp450HjhLYtp3V
/lb8VFmOP1hPfaiCfXo8juvF2STKH2KIrQ16e5NGDaDe5kRNS4xUG+tJDMdMM9mcKKkKXft2YegVSUao2EwEYAre1Ch7tuxiw1ofO4uCxrq8iOBNWx+rrdp6
3NRPu6PZz/1spsKdETzc8M1xlgU0hEMhy5WI3NLA0eAh2riS2VV0iHD+omaFbyad3iiNDNq4wZ87ktDXhSfXACUBDIcEeGQLPN8H3B1UbpvyIIlt2wiTIPnj
Jx6VI9LTRM5bd+L/expbX1mJTP2UrAkj4uNZ4Ia847yb24rcCAiCpxBOWXNwEbJId/vWjBj8G4z9Wr1pPGpe7itl1ZYg+UUV7N4YMHbsRB64bquLsJkZTRoK
FVB1FmqKjdj2z3qbk9a93AwelUJOpiF4814b19aVyjAFW3dRutFHcHMFh8ujfQixpz7ZqXDEVyrN6WrhcHJk5HASUwSyVsYxsr7dEYYrRobxxqJ6g8Q6Ivyc
DBU/OitC1ciCCtj7eZzwb3rgXnHtc1OtZ/faumgfZwlJ6NrhljVALBNYyrKvxHER36TxfJ8Ei3fvib+8arFkiyQnoz5+V+g55xLYHMb30Woyc3MpcSdaIIpt
7nwmN5EhnoQWQeA6yXx9acBQheeEjvBD1Y+UVwl2bysl4Pc1MRHN+Qmm7VWSk+I0g/Rk0NuZyIVDMq0ljU1eo9JoJd+3aS9r/WWEA3WEqyviuPuFw8ntD+aS
t7iQkoKSKAAjYBQOJ636ZaDdNzzutS/uKHjX1hzzqYLqSuISr5GuXr54D0I5i1alH1DzwWPWE7zykali/LR744RvggeglQxSO+LCKO+QFrA0wA+NuflZvBrG
3xmXiXokAH/paOzXGfjQnexLSRDv3fuwlHXlLL3lZjliyVyh9O9HOHUYeo1u0MdHvFpBA7JaR0sVPJlXT2GVzpTzkoyFDSJ+dXxsCGbaVLeIzjWUVx9n1Zrd
rCz4ytqmEZv9OtkS5Vi2c5sjjR59u9D5/AxycltZIDOb2HSfsQJ+36a9+H0+dge1OIErkcUNsae9jV1lcN/uFG7yASVxWuAoThLcbsLjh5HUQVAf2dL+dkcY
bjNG5x/bFNueFqGgC9axrEiH9btJSk9H930ZJ/yRz/5FZD/8e4g4nm/s1S3wWCDIXxdHZR+5fhCAgkgOm6vOtMqAwQby5peiSVgSrONul4ozMxGPLnn3jTm8
d+/D1pTLiCVzRbm3PzsDzSQiImCSMUMKL+QkWf3w5taulhwsEwix/kD+5iAbNvtYUdQQJ5g4FRc5lQAJbjdd7BKP14vwgju9C3qqQKmR1NdK9vl2EQxJZLCe
3Qd/QtaE0WrDaKFgfEdwI6E3eU+HM0KmHf26jV2lXpyNNmEYbXJaU39QMqmTMebuq9J5ZnMD20NavOBq9mHbuJsGW2ej4DY4E9vGlRx9clxT4Ucc3VcL6uMI
LKkxDp9+7++kKVtddRsspPKQzQCAkvCd2qF731gzkHrt7aJ+6l/QgnXolT+iHG4AXx14k7jzSg+uTgnNguDKt94Wes65rPLpRmx7EiCMcKuM65+EW2CZhROl
W81UaCwYSjRJ8eYQ67eU8+WeIIFABUdDWtxJNQVgcvIbNQNDwE20hPZjky7gEwm8JRDEahqRaqM++1zaXeMhW8A4DGa1aQFJcaghzmlOCASRm3cTrjaYweTg
oYjsNogteRy98Wrr6Vw/4wXx299PsoT/2lI/+OqMTKzDhkztjHAn0fofj1tbTKyDfrCkCL3hfAEowpb0nOLo+khjVtCUR54Tx3PHY9sc7eytdxrdsXcPTiOn
g/EwV89dyKt332/5BJfO+bNQh46wmMOa1L1rGppECSPcKrd6ElAcBjtYS05i41i7cdImlnjK5y+jvEoQDJbiq9YRtWF2VQu02nATIf9SV5sIf1Es2FSHyvF+
g7jr6rYMqtLw1xhs4ztihm9MwePzIWsi5NepNsLndcV2RRcoXHdC4c9cV4FyuCFu8ZXs56XV5vUceuHGOOEbPAS7n5fhusdFpCB0MSJ5ufkL+iHNSiemPPKc
ONZ3LGKzz0BWP48ltLuyEy0QrF28nFduvCkuWfRzLu9ZScLWpjU+vXlv0KucWjWmdcqZcV8fPnzEuC/9MD/V1snmpp1+jSu1Y2vOdPUVXfp0pz5QyprvotBO
Sdwfdw8m0VUs23dqx9Y0HiFvSfh6uwQSy48RrtaMzumDayxzYW4rsw64PHQpsFpYFcEYPyBWCwAkP/xPcbzfIKS2H6XjWRYApLbf0gR+ReD7cFkcCP5z/fLX
iDffEkOvv7xZ4QMohxuQqZ1J8K1uVvgxALCZYaACIGxJz0kt8ZGWQNDmmQVCXnUl4aKmpyZWExTu3UvtgR+wJbT7tz7oPn4dHB3Qf53X7aSIX+V1O8e0d7Sx
JzMwM9MI9Q6GDZsPccLH7YxzFJsTvlDrn5fhusfjAGBqgcbqOxYEqa8uEPU5TUFgagIzY3ayGvnPvQL/P9Et7p+Bldj8iOXw/QzhRwY5bLGJIAsAQkm8V8qk
F08EgnOef0FUDhiPDNTFMXdbIWNNw880lgm/ysNW7cr/qHC1k6xpO+2rpqH5Z1PTAIGYpNdJhG/6dULUPSD1+hnNAsAwBa2WSy3h4sZOXGPH8Pio2+MesBbS
f77w/4dB8X/yOp1nl5pglYtNgHTcMJ/vH3m4WeFHVX/Dahk+fmnjVHDTI9KMKWgMgtRrbxdy/ATCvbvFcdb/2pdIEf+/kPcv8bxEisC2dRdi/ry4baXNCb+x
6j8xAKAnIrnoRKokNtyzuR2nLZXWquEkHmumQHGyvzP/xnyNxlfsa8b+/sle71S/bu49Yr93os92svs5nd8PB6plrHk+ifD7AttPFQBxIDiZNvjP9b97nVDw
JxD+yQAQ5xPEgkBX3afNRfOf69e9zEZaRQtYwm/O5p82ABpHB42B8LM880Yt27G9fc39vKXdBafye/+vXc09i5N9VpOzOc4cNPL2/y0ARLWBkSxqbpdAs6hs
JrX5n+sXBEszNDCxSZ5TkunP2RwGXCxsSblS1y9Btur7H1H8bzoAx4uEoqyS4bo8YPVp//nPBEBThxHO/o80/kevH1py7E7n+v8AXik0kKYTlUAAAAAASUVO
RK5CYII=
]]

local function decodeBase64Bytes(input: string): string
	local cleaned = string.gsub(input, "[^A-Za-z0-9+/=]", "")
	-- Prefer native executor base64 decoder if available (instant on mobile/PC executors)
	local nativeB64 = resolveExecFnAny("base64_decode") or resolveExecFnAny("base64decode")
	if type(nativeB64) ~= "function" then
		local cryptTbl = getExecGlobal("crypt") or getExecGlobal("syn")
		if type(cryptTbl) == "table" then
			if type(cryptTbl.base64decode) == "function" then
				nativeB64 = cryptTbl.base64decode
			elseif type(cryptTbl.base64_decode) == "function" then
				nativeB64 = cryptTbl.base64_decode
			elseif type(cryptTbl.base64) == "table" and type(cryptTbl.base64.decode) == "function" then
				nativeB64 = cryptTbl.base64.decode
			end
		end
	end
	if type(nativeB64) == "function" then
		local okDec, decoded = pcall(nativeB64, cleaned)
		if okDec and type(decoded) == "string" and #decoded > 8 and string.sub(decoded, 1, 4) == "\137PNG" then
			return decoded
		end
	end

	local lookup: { [number]: number } = {}
	local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
	for i = 1, 64 do
		lookup[string.byte(alphabet, i)] = i - 1
	end
	local out: { string } = {}
	local outN = 0
	local len = #cleaned
	for i = 1, len, 4 do
		local c1 = string.byte(cleaned, i)
		local c2 = string.byte(cleaned, i + 1)
		local c3 = string.byte(cleaned, i + 2)
		local c4 = string.byte(cleaned, i + 3)
		local v1 = lookup[c1] or 0
		local v2 = lookup[c2] or 0
		local v3 = c3 and lookup[c3] or 0
		local v4 = c4 and lookup[c4] or 0
		local n = bit32.bor(bit32.lshift(v1, 18), bit32.lshift(v2, 12), bit32.lshift(v3, 6), v4)
		local b1 = bit32.band(bit32.rshift(n, 16), 0xFF)
		local b2 = bit32.band(bit32.rshift(n, 8), 0xFF)
		local b3 = bit32.band(n, 0xFF)
		if not c3 or c3 == 61 then
			outN += 1
			out[outN] = string.char(b1)
		elseif not c4 or c4 == 61 then
			outN += 1
			out[outN] = string.char(b1, b2)
		else
			outN += 1
			out[outN] = string.char(b1, b2, b3)
		end
	end
	return table.concat(out)
end

local cachedCartoonPngBytes: string? = nil

-- Custom 128x128 RGBA ZeroSnowHub Rounded-Square Crystal Badge PNG
local function buildCartoonSquarePngBytes(): string
	if cachedCartoonPngBytes then
		return cachedCartoonPngBytes
	end
	cachedCartoonPngBytes = decodeBase64Bytes(ZEROSNOW_ICON_PNG_B64)
	return cachedCartoonPngBytes
end

local cachedZeroSnowAsset: string? = nil
local zeroSnowAssetChecked = false

local function ensurePortalLogoAsset(forceRewrite: boolean?): string?
	if zeroSnowAssetChecked and not forceRewrite then
		return cachedZeroSnowAsset
	end
	zeroSnowAssetChecked = true
	local mf = resolveExecFnAny("makefolder")
	local isf = resolveExecFnAny("isfolder")
	local isfl = resolveExecFnAny("isfile")
	local rf = resolveExecFnAny("readfile")
	local wf = resolveExecFnAny("writefile")
	local df = resolveExecFnAny("delfile")
	local gca = resolveExecFnAny("getcustomasset") or resolveExecFnAny("getsynasset")

	-- Use versioned filename to bust Roblox getcustomasset/ContentProvider texture cache
	local oldIconPath = "ZeroSnowHub/assets/cartoon_icon.png"
	local iconPath = "ZeroSnowHub/assets/zerosnow_icon_v2.png"
	if type(mf) == "function" then
		pcall(function()
			if type(isf) ~= "function" or not isf("ZeroSnowHub") then
				mf("ZeroSnowHub")
			end
			if type(isf) ~= "function" or not isf("ZeroSnowHub/assets") then
				mf("ZeroSnowHub/assets")
			end
		end)
	end

	-- Remove legacy cached icon file if present
	if type(df) == "function" and type(isfl) == "function" then
		pcall(function()
			if isfl(oldIconPath) then
				df(oldIconPath)
			end
		end)
	end

	if type(wf) == "function" then
		pcall(function()
			local pngBytes = buildCartoonSquarePngBytes()
			local needsWrite = forceRewrite or type(isfl) ~= "function" or not isfl(iconPath)
			if not needsWrite and type(rf) == "function" then
				local okRead, existing = pcall(rf, iconPath)
				if not okRead or existing ~= pngBytes then
					needsWrite = true
				end
			end
			if needsWrite then
				wf(iconPath, pngBytes)
			end
		end)
	end

	if type(wf) == "function" and type(gca) == "function" then
		local okAsset, assetUri = pcall(function()
			return gca(iconPath)
		end)
		if okAsset and type(assetUri) == "string" and assetUri ~= "" then
			cachedZeroSnowAsset = assetUri
			return assetUri
		end
	end
	return cachedZeroSnowAsset
end

local function resolveZeroSnowIconAsset(): string?
	return ensurePortalLogoAsset(false)
end

function ZeroSnowUILib:EnsureIconAsset(forceRewrite: boolean?): string?
	return ensurePortalLogoAsset(forceRewrite)
end

-- Crisp Cartoon Rounded-Square vector emblem (renders cleanly in Studio & as fallback with bold cel-shaded outlines)
local function buildZeroSnowVectorIcon(parent: Instance, sizePx: number?, _isCircle: boolean?): Frame
	local px = sizePx or 46
	local outerRadius = ((px >= 40) and (12) or (8))
	local innerRadius = ((px >= 40) and (10) or (6))

	local outerRing = Instance.new("Frame")
	outerRing.Name = "ZeroSnowVectorEmblem"
	outerRing.Active = false
	outerRing.AnchorPoint = Vector2.new(0.5, 0.5)
	outerRing.Position = UDim2.fromScale(0.5, 0.5)
	outerRing.Size = UDim2.fromOffset(px, px)
	outerRing.BackgroundColor3 = Color3.fromRGB(20, 44, 78)
	outerRing.BorderSizePixel = 0
	outerRing.Parent = parent

	local outerCorner = Instance.new("UICorner")
	outerCorner.CornerRadius = UDim.new(0, outerRadius)
	outerCorner.Parent = outerRing

	makeGradient(
		outerRing,
		ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(56, 228, 255)),
			ColorSequenceKeypoint.new(0.52, Color3.fromRGB(46, 218, 142)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(24, 138, 214)),
		}),
		135
	)
	makeStroke(outerRing, Color3.fromRGB(10, 18, 32), ((px >= 40) and (2.4) or (1.6)), 0)

	-- Inner rounded-square cel-shaded portal disc
	local innerDisc = Instance.new("Frame")
	innerDisc.Name = "InnerDisc"
	innerDisc.Active = false
	innerDisc.AnchorPoint = Vector2.new(0.5, 0.5)
	innerDisc.Position = UDim2.fromScale(0.5, 0.5)
	innerDisc.Size = UDim2.fromScale(0.82, 0.82)
	innerDisc.BackgroundColor3 = Color3.fromRGB(16, 32, 58)
	innerDisc.BorderSizePixel = 0
	innerDisc.Parent = outerRing

	local innerCorner = Instance.new("UICorner")
	innerCorner.CornerRadius = UDim.new(0, innerRadius)
	innerCorner.Parent = innerDisc

	makeGradient(
		innerDisc,
		ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(28, 72, 124)),
			ColorSequenceKeypoint.new(0.55, Color3.fromRGB(18, 42, 76)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(12, 24, 46)),
		}),
		135
	)
	makeStroke(innerDisc, Color3.fromRGB(10, 18, 32), ((px >= 40) and (2.0) or (1.4)), 0)

	-- Toxic-green / cyan cartoon portal swirl square accent inside disc
	local portalSwirl = Instance.new("Frame")
	portalSwirl.Name = "CartoonSwirl"
	portalSwirl.Active = false
	portalSwirl.AnchorPoint = Vector2.new(0.5, 0.5)
	portalSwirl.Position = UDim2.fromScale(0.5, 0.5)
	portalSwirl.Size = UDim2.fromScale(0.62, 0.62)
	portalSwirl.Rotation = 15
	portalSwirl.BackgroundColor3 = Color3.fromRGB(46, 218, 142)
	portalSwirl.BackgroundTransparency = 0.22
	portalSwirl.BorderSizePixel = 0
	portalSwirl.Parent = innerDisc
	makeCorner(portalSwirl, ((px >= 40) and (8) or (5)))
	makeGradient(
		portalSwirl,
		ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(74, 242, 160)),
			ColorSequenceKeypoint.new(0.5, Color3.fromRGB(56, 228, 255)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(34, 197, 94)),
		}),
		45
	)
	makeStroke(portalSwirl, Color3.fromRGB(10, 18, 32), ((px >= 40) and (1.6) or (1.1)), 0.1)

	-- 6-pointed ZeroSnow cartoon frost crystal blades with bold dark-ink strokes
	local barLen = math.max(12, math.floor(px * 0.64))
	local barThick = math.max(3, math.round(px * 0.085))
	for _, rot in ipairs({ 0, 60, 120 }) do
		local ray = Instance.new("Frame")
		ray.Active = false
		ray.AnchorPoint = Vector2.new(0.5, 0.5)
		ray.Position = UDim2.fromScale(0.5, 0.5)
		ray.Size = UDim2.fromOffset(barThick, barLen)
		ray.Rotation = rot
		ray.BackgroundColor3 = Color3.fromRGB(245, 252, 255)
		ray.BorderSizePixel = 0
		ray.Parent = outerRing
		makeCorner(ray, 4)
		makeStroke(ray, Color3.fromRGB(10, 18, 32), ((px >= 40) and (1.5) or (1.0)), 0)
		makeGradient(
			ray,
			ColorSequence.new({
				ColorSequenceKeypoint.new(0, Color3.fromRGB(125, 232, 255)),
				ColorSequenceKeypoint.new(0.5, Color3.fromRGB(255, 255, 255)),
				ColorSequenceKeypoint.new(1, Color3.fromRGB(125, 232, 255)),
			}),
			90
		)
	end

	-- Cross-crystal cartoon accent barbs (rotated 30, 90, 150 deg)
	local subLen = math.max(8, math.floor(px * 0.38))
	local subThick = math.max(2, math.round(px * 0.055))
	for _, rot in ipairs({ 30, 90, 150 }) do
		local sub = Instance.new("Frame")
		sub.Active = false
		sub.AnchorPoint = Vector2.new(0.5, 0.5)
		sub.Position = UDim2.fromScale(0.5, 0.5)
		sub.Size = UDim2.fromOffset(subThick, subLen)
		sub.Rotation = rot
		sub.BackgroundColor3 = Color3.fromRGB(186, 242, 255)
		sub.BorderSizePixel = 0
		sub.Parent = outerRing
		makeCorner(sub, 3)
		makeStroke(sub, Color3.fromRGB(10, 18, 32), 1, 0.15)
	end

	-- Central cartoon diamond portal gem
	local gemSize = math.max(7, math.round(px * 0.24))
	local gem = Instance.new("Frame")
	gem.Active = false
	gem.AnchorPoint = Vector2.new(0.5, 0.5)
	gem.Position = UDim2.fromScale(0.5, 0.5)
	gem.Size = UDim2.fromOffset(gemSize, gemSize)
	gem.Rotation = 45
	gem.BackgroundColor3 = Color3.fromRGB(74, 245, 162)
	gem.BorderSizePixel = 0
	gem.Parent = outerRing
	makeCorner(gem, 3)
	makeStroke(gem, Color3.fromRGB(10, 18, 32), ((px >= 40) and (1.8) or (1.2)), 0)

	local coreDot = Instance.new("Frame")
	coreDot.Active = false
	coreDot.AnchorPoint = Vector2.new(0.5, 0.5)
	coreDot.Position = UDim2.fromScale(0.5, 0.5)
	coreDot.Size = UDim2.fromScale(0.46, 0.46)
	coreDot.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	coreDot.BorderSizePixel = 0
	coreDot.Parent = gem
	makeCorner(coreDot, 2)

	-- 2 cute cartoon comic specular highlight dots (#FFFFFF) in top-left corner
	local shineBigSz = math.max(3, math.round(px * 0.11))
	local shineBig = Instance.new("Frame")
	shineBig.Name = "ComicShine1"
	shineBig.Active = false
	shineBig.Position = UDim2.fromOffset(math.max(4, math.round(px * 0.15)), math.max(4, math.round(px * 0.15)))
	shineBig.Size = UDim2.fromOffset(shineBigSz, math.max(2, math.round(shineBigSz * 0.75)))
	shineBig.Rotation = -20
	shineBig.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	shineBig.BackgroundTransparency = 0.08
	shineBig.BorderSizePixel = 0
	shineBig.Parent = outerRing
	makeCorner(shineBig, 99)

	local shineSmallSz = math.max(2, math.round(px * 0.065))
	local shineSmall = Instance.new("Frame")
	shineSmall.Name = "ComicShine2"
	shineSmall.Active = false
	shineSmall.Position = UDim2.fromOffset(math.max(8, math.round(px * 0.28)), math.max(3, math.round(px * 0.13)))
	shineSmall.Size = UDim2.fromOffset(shineSmallSz, shineSmallSz)
	shineSmall.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	shineSmall.BackgroundTransparency = 0.12
	shineSmall.BorderSizePixel = 0
	shineSmall.Parent = outerRing
	makeCorner(shineSmall, 99)

	return outerRing
end

local buildZeroSnowVectorEmblem = buildZeroSnowVectorIcon

function ZeroSnowUILib:CreateWindow(config)
	local cfg = config or {}
	local windowTitle = cfg.Name or "ZeroSnowHub"
	local windowSubtitle = cfg.Subtitle or "PortalGenuis"
	local toggleKey = cfg.ToggleKey or Enum.KeyCode.RightShift
	local displayOrder = cfg.DisplayOrder or 500

	local connections: { RBXScriptConnection } = {}
	local function track(conn: RBXScriptConnection): RBXScriptConnection
		table.insert(connections, conn)
		return conn
	end

	local guiParent = resolveGuiParent()

	-- Remove older instance if re-executed (auto-destroy ZeroSnowHubGui + legacy GUIs)
	for _, holder in ipairs({ guiParent, PlayerGui }) do
		for _, oldName in ipairs({ "ZeroSnowHubGui", "OkaTHUBGui", "ZeroSnowMenuGui" }) do
			local okFind, oldGui = pcall(function()
				return holder and holder:FindFirstChild(oldName)
			end)
			if okFind and oldGui then
				oldGui:Destroy()
			end
		end
	end

	local isMinimized = false
	local isVisible = true
	local destroyed = false

	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "ZeroSnowHubGui"
	screenGui.IgnoreGuiInset = true
	pcall(function()
		(screenGui :: any).ScreenInsets = Enum.ScreenInsets.None
	end)
	screenGui.ResetOnSpawn = false
	screenGui.DisplayOrder = displayOrder
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	protectGuiIfSupported(screenGui)
	screenGui.Parent = guiParent

	local isolationHidden = false
	local syntheticClickBlockedUntil = 0

	-- Keep ScreenGui Enabled even when other scripts (ResearchLab / AssemblyBench) batch-hide PlayerGui
	track(screenGui:GetPropertyChangedSignal("Enabled"):Connect(function()
		if not destroyed and not screenGui.Enabled then
			task.defer(function()
				if not destroyed and screenGui.Parent and not screenGui.Enabled then
					screenGui.Enabled = true
				end
			end)
		end
	end))

	-- Notification stack (bottom-right)
	local notifyContainer = Instance.new("Frame")
	notifyContainer.Name = "Notifications"
	notifyContainer.Active = false
	notifyContainer.AnchorPoint = Vector2.new(1, 1)
	notifyContainer.Position = UDim2.new(1, -18, 1, -18)
	notifyContainer.Size = UDim2.fromOffset(312, 340)
	notifyContainer.BackgroundTransparency = 1
	notifyContainer.Parent = screenGui

	local notifyLayout = Instance.new("UIListLayout")
	notifyLayout.SortOrder = Enum.SortOrder.LayoutOrder
	notifyLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	notifyLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	notifyLayout.Padding = UDim.new(0, 8)
	notifyLayout.Parent = notifyContainer

	-- Main Window (Top-left anchored in offset px so minimize/scale/dropdowns never jump topbar)
	local WINDOW_W = 644
	local WINDOW_H = 460
	local SIDEBAR_W = 160
	local TOPBAR_H = 52

	local isPinned = false
	local currentWindowH = WINDOW_H

	local mainFrame = Instance.new("Frame")
	mainFrame.Name = "MainWindow"
	mainFrame.Active = true
	mainFrame.AnchorPoint = Vector2.new(0, 0)
	mainFrame.Position = UDim2.fromOffset(100, 80)
	mainFrame.Size = UDim2.fromOffset(WINDOW_W, WINDOW_H)
	mainFrame.BackgroundColor3 = THEME.WindowBg
	mainFrame.BorderSizePixel = 0
	mainFrame.ClipsDescendants = true
	mainFrame.Parent = screenGui
	makeCorner(mainFrame, 12)
	makeGradient(
		mainFrame,
		ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(12, 21, 38)),
			ColorSequenceKeypoint.new(0.45, THEME.WindowBg),
			ColorSequenceKeypoint.new(1, THEME.WindowBgDeep),
		}),
		145
	)
	local mainStroke = makeStroke(mainFrame, THEME.Stroke, 1.2, 0.42)
	makeGradient(
		mainStroke,
		ColorSequence.new({
			ColorSequenceKeypoint.new(0, THEME.AccentFrost),
			ColorSequenceKeypoint.new(0.35, THEME.Accent),
			ColorSequenceKeypoint.new(0.8, THEME.StrokeMuted),
			ColorSequenceKeypoint.new(1, THEME.AccentLight),
		}),
		45
	)

	local uiScale = Instance.new("UIScale")
	uiScale.Scale = 1
	uiScale.Parent = mainFrame

	local function getViewportSize(): Vector2
		if screenGui.Parent and screenGui.AbsoluteSize.X > 50 and screenGui.AbsoluteSize.Y > 50 then
			return screenGui.AbsoluteSize
		end
		local cam = workspace.CurrentCamera
		if cam then
			return cam.ViewportSize
		end
		return Vector2.new(1280, 720)
	end

	local clampingPos = false
	local function clampPosition(x: number, y: number, hOverride: number?): (number, number)
		local vp = getViewportSize()
		local margin = 6
		local refH = hOverride or currentWindowH
		local fitScale = math.min(uiScale.Scale, (vp.X - margin * 2) / WINDOW_W, (vp.Y - margin * 2) / math.max(1, refH))
		local safeScale = math.clamp(math.round(fitScale * 100) / 100, 0.35, 1)
		if safeScale < uiScale.Scale - 0.005 then
			uiScale.Scale = safeScale
		end
		local sc = math.max(0.1, uiScale.Scale)
		local visW = WINDOW_W * sc
		local visH = refH * sc
		local maxX = math.max(margin, math.floor(vp.X - visW - margin))
		local maxY = math.max(margin, math.floor(vp.Y - visH - margin))
		return math.clamp(math.round(x), margin, maxX), math.clamp(math.round(y), margin, maxY)
	end

	local function applyClampedMainPosition(x: number, y: number, hOverride: number?)
		local nx, ny = clampPosition(x, y, hOverride)
		clampingPos = true
		mainFrame.Position = UDim2.fromOffset(nx, ny)
		clampingPos = false
	end

	local function centerWindow()
		local vp = getViewportSize()
		local sc = math.max(0.1, uiScale.Scale)
		local cx = (vp.X - WINDOW_W * sc) * 0.5
		local cy = (vp.Y - WINDOW_H * sc) * 0.5
		applyClampedMainPosition(cx, cy, WINDOW_H)
	end

	local lastVp = Vector2.zero
	local hasCenteredOnce = false
	local function updateResponsiveScale(forceCenter: boolean?)
		local vp = getViewportSize()
		if vp.X <= 50 or vp.Y <= 50 then
			return
		end
		local shouldCenter = (forceCenter == true) or (not hasCenteredOnce)
		if not shouldCenter and (math.abs(vp.X - lastVp.X) <= 2 and math.abs(vp.Y - lastVp.Y) <= 2) then
			return
		end
		lastVp = vp
		hasCenteredOnce = true
		local scaleX = (vp.X - 16) / WINDOW_W
		local scaleY = (vp.Y - 16) / WINDOW_H
		local nextScale = math.clamp(math.min(1, scaleX, scaleY), 0.35, 1)
		uiScale.Scale = math.round(nextScale * 100) / 100
		if shouldCenter then
			centerWindow()
		else
			local curPos = mainFrame.Position
			applyClampedMainPosition(curPos.X.Offset, curPos.Y.Offset)
		end
	end
	updateResponsiveScale(true)
	track(mainFrame:GetPropertyChangedSignal("Position"):Connect(function()
		if clampingPos or destroyed then
			return
		end
		local cur = mainFrame.Position
		local nx, ny = clampPosition(cur.X.Offset, cur.Y.Offset)
		if math.abs(cur.X.Scale) > 0.0001 or math.abs(cur.Y.Scale) > 0.0001 or cur.X.Offset ~= nx or cur.Y.Offset ~= ny then
			clampingPos = true
			mainFrame.Position = UDim2.fromOffset(nx, ny)
			clampingPos = false
		end
	end))
	track(screenGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		updateResponsiveScale(false)
	end))
	local function bindCameraScale()
		local cam = workspace.CurrentCamera
		if cam then
			track(cam:GetPropertyChangedSignal("ViewportSize"):Connect(function()
				updateResponsiveScale(false)
			end))
		end
	end
	bindCameraScale()
	track(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		updateResponsiveScale(false)
		bindCameraScale()
	end))

	local resolvedIconAsset = resolveZeroSnowIconAsset()

	-- Topbar (Frosted glacial obsidian header with sheen & crest badge)
	local topbar = Instance.new("Frame")
	topbar.Name = "Topbar"
	topbar.Active = true
	topbar.Size = UDim2.new(1, 0, 0, TOPBAR_H)
	topbar.BackgroundColor3 = THEME.TopbarBg
	topbar.BorderSizePixel = 0
	topbar.Parent = mainFrame
	makeCorner(topbar, 12)
	makeGradient(
		topbar,
		ColorSequence.new({
			ColorSequenceKeypoint.new(0, THEME.TopbarSheen),
			ColorSequenceKeypoint.new(0.45, THEME.TopbarBg),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(11, 20, 36)),
		}),
		18
	)

	-- Cover bottom rounded corners of topbar so it sits flush with body
	local topbarMask = Instance.new("Frame")
	topbarMask.Active = false
	topbarMask.Size = UDim2.new(1, 0, 0, 12)
	topbarMask.Position = UDim2.new(0, 0, 1, -12)
	topbarMask.BackgroundColor3 = THEME.TopbarBg
	topbarMask.BackgroundTransparency = 0.05
	topbarMask.BorderSizePixel = 0
	topbarMask.Parent = topbar

	-- Top frost rim highlight (subtle static ice sheen)
	local topFrostRim = Instance.new("Frame")
	topFrostRim.Active = false
	topFrostRim.Size = UDim2.new(1, -24, 0, 1)
	topFrostRim.Position = UDim2.fromOffset(12, 0)
	topFrostRim.BackgroundColor3 = THEME.AccentFrost
	topFrostRim.BackgroundTransparency = 0.25
	topFrostRim.BorderSizePixel = 0
	topFrostRim.Parent = topbar
	makeGradient(
		topFrostRim,
		ColorSequence.new({
			ColorSequenceKeypoint.new(0, THEME.Accent),
			ColorSequenceKeypoint.new(0.5, THEME.AccentFrost),
			ColorSequenceKeypoint.new(1, THEME.Accent),
		}),
		0,
		NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.2, 0.2),
			NumberSequenceKeypoint.new(0.5, 0),
			NumberSequenceKeypoint.new(0.8, 0.2),
			NumberSequenceKeypoint.new(1, 1),
		})
	)

	-- Bottom glacial divider line
	local topDivider = Instance.new("Frame")
	topDivider.Active = false
	topDivider.Size = UDim2.new(1, 0, 0, 1)
	topDivider.Position = UDim2.new(0, 0, 1, -1)
	topDivider.BackgroundColor3 = THEME.Accent
	topDivider.BackgroundTransparency = 0.45
	topDivider.BorderSizePixel = 0
	topDivider.Parent = topbar
	makeGradient(
		topDivider,
		ColorSequence.new({
			ColorSequenceKeypoint.new(0, THEME.AccentLight),
			ColorSequenceKeypoint.new(0.35, THEME.Accent),
			ColorSequenceKeypoint.new(1, THEME.StrokeMuted),
		}),
		0
	)

	-- Brand Crest Badge in Topbar
	local brandBadge = Instance.new("Frame")
	brandBadge.Name = "BrandBadge"
	brandBadge.Active = false
	brandBadge.Size = UDim2.fromOffset(32, 32)
	brandBadge.Position = UDim2.new(0, 12, 0.5, -16)
	brandBadge.BackgroundTransparency = 1
	brandBadge.BorderSizePixel = 0
	brandBadge.Parent = topbar

	if resolvedIconAsset then
		local miniLogo = Instance.new("ImageLabel")
		miniLogo.Name = "BrandIcon"
		miniLogo.Active = false
		miniLogo.BackgroundTransparency = 1
		miniLogo.Size = UDim2.fromScale(1, 1)
		miniLogo.Image = resolvedIconAsset
		miniLogo.ScaleType = Enum.ScaleType.Fit
		miniLogo.Parent = brandBadge
		makeCorner(miniLogo, 8)
	else
		buildZeroSnowVectorIcon(brandBadge, 30, false)
	end

	local titleLabel = Instance.new("TextLabel")
	titleLabel.Active = false
	titleLabel.BackgroundTransparency = 1
	titleLabel.Position = UDim2.fromOffset(52, 8)
	titleLabel.Size = UDim2.new(1, -148, 0, 19)
	titleLabel.Font = Enum.Font.GothamBold
	titleLabel.Text = windowTitle
	titleLabel.TextColor3 = THEME.Text
	titleLabel.TextSize = 15
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.TextTruncate = Enum.TextTruncate.AtEnd
	titleLabel.Parent = topbar

	local subDot = Instance.new("Frame")
	subDot.Active = false
	subDot.Size = UDim2.fromOffset(5, 5)
	subDot.Position = UDim2.fromOffset(53, 33)
	subDot.BackgroundColor3 = THEME.Accent
	subDot.BorderSizePixel = 0
	subDot.Parent = topbar
	makeCorner(subDot, 99)

	local subLabel = Instance.new("TextLabel")
	subLabel.Active = false
	subLabel.BackgroundTransparency = 1
	subLabel.Position = UDim2.fromOffset(63, 28)
	subLabel.Size = UDim2.new(1, -160, 0, 15)
	subLabel.Font = Enum.Font.GothamMedium
	subLabel.Text = windowSubtitle
	subLabel.TextColor3 = THEME.AccentLight
	subLabel.TextSize = 11
	subLabel.TextXAlignment = Enum.TextXAlignment.Left
	subLabel.TextTruncate = Enum.TextTruncate.AtEnd
	subLabel.Parent = topbar

	local function makeHeaderBtn(text: string, width: number, offsetX: number, hoverAccent: Color3?): TextButton
		local btn = Instance.new("TextButton")
		btn.Active = true
		btn.Size = UDim2.fromOffset(width, 28)
		btn.AnchorPoint = Vector2.new(1, 0.5)
		btn.Position = UDim2.new(1, offsetX, 0.5, 0)
		btn.BackgroundColor3 = THEME.ControlBg
		btn.BackgroundTransparency = 0.12
		btn.Text = text
		btn.Font = Enum.Font.GothamBold
		btn.TextSize = ((width > 32) and (11) or (14))
		btn.TextColor3 = THEME.SubText
		btn.AutoButtonColor = false
		btn.Parent = topbar
		makeCorner(btn, 7)
		local btnStroke = makeStroke(btn, THEME.StrokeMuted, 1, 0.35)

		local hColor = hoverAccent or THEME.AccentLight
		if not isTouchOnly then
			track(btn.MouseEnter:Connect(function()
				tween(btn, TWEEN_FAST, { BackgroundColor3 = THEME.CardHover, TextColor3 = hColor })
				tween(btnStroke, TWEEN_FAST, { Color = hColor, Transparency = 0.25 })
			end))
			track(btn.MouseLeave:Connect(function()
				tween(btn, TWEEN_FAST, { BackgroundColor3 = THEME.ControlBg, TextColor3 = THEME.SubText })
				tween(btnStroke, TWEEN_FAST, { Color = THEME.StrokeMuted, Transparency = 0.35 })
			end))
		end
		return btn
	end

	local closeBtn = makeHeaderBtn("×", 28, -12, THEME.Danger)
	closeBtn.Name = "CloseBtn"
	local minimizeBtn = makeHeaderBtn("−", 28, -46, THEME.AccentLight)
	minimizeBtn.Name = "MinimizeBtn"

	-- Floating Cartoon Rounded-Square ZeroSnow toggle button (cel-shaded square badge, clamped to screen bounds)
	local togglePill = Instance.new("TextButton")
	togglePill.Name = "TogglePill"
	togglePill.Active = true
	togglePill.Position = UDim2.fromOffset(14, 100)
	togglePill.Size = UDim2.new(0, 54, 0, 54)
	togglePill.BackgroundColor3 = Color3.fromRGB(16, 30, 52)
	togglePill.BackgroundTransparency = 0
	togglePill.BorderSizePixel = 0
	togglePill.Text = ""
	togglePill.AutoButtonColor = false
	togglePill.Visible = false
	togglePill.Parent = screenGui

	local toggleCorner = Instance.new("UICorner")
	toggleCorner.CornerRadius = UDim.new(0, 14)
	toggleCorner.Parent = togglePill

	local toggleStroke = Instance.new("UIStroke")
	toggleStroke.Name = "ToggleStroke"
	toggleStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	toggleStroke.Thickness = 3.2
	toggleStroke.Color = Color3.fromRGB(56, 228, 255)
	toggleStroke.Transparency = 0
	toggleStroke.Parent = togglePill

	local zeroSnowLogo = Instance.new("ImageLabel")
	zeroSnowLogo.Name = "ZeroSnowLogo"
	zeroSnowLogo.Active = false
	zeroSnowLogo.BackgroundTransparency = 1
	zeroSnowLogo.AnchorPoint = Vector2.new(0.5, 0.5)
	zeroSnowLogo.Position = UDim2.fromScale(0.5, 0.5)
	zeroSnowLogo.Size = ((resolvedIconAsset) and (UDim2.fromScale(1, 1)) or (UDim2.new(1, -4, 1, -4)))
	zeroSnowLogo.ScaleType = Enum.ScaleType.Fit
	zeroSnowLogo.Parent = togglePill
	local logoCorner = Instance.new("UICorner")
	logoCorner.CornerRadius = UDim.new(0, 12)
	logoCorner.Parent = zeroSnowLogo

	local vectorToggleFallback = buildZeroSnowVectorIcon(togglePill, 46, false)
	if resolvedIconAsset then
		zeroSnowLogo.Image = resolvedIconAsset
		zeroSnowLogo.Visible = true
		vectorToggleFallback.Visible = false
		togglePill.BackgroundTransparency = 1
		toggleStroke.Transparency = 1
	else
		zeroSnowLogo.Image = ""
		zeroSnowLogo.Visible = false
		vectorToggleFallback.Visible = true
	end

	local cartoonRim = Instance.new("Frame")
	cartoonRim.Name = "CartoonRim"
	cartoonRim.Active = false
	cartoonRim.Size = UDim2.new(1, -6, 1, -6)
	cartoonRim.Position = UDim2.new(0, 3, 0, 3)
	cartoonRim.BackgroundTransparency = 1
	cartoonRim.BorderSizePixel = 0
	cartoonRim.ZIndex = 4
	cartoonRim.Visible = (resolvedIconAsset == nil)
	cartoonRim.Parent = togglePill
	local cartoonRimCorner = Instance.new("UICorner")
	cartoonRimCorner.CornerRadius = UDim.new(0, 11)
	cartoonRimCorner.Parent = cartoonRim
	local cartoonRimStroke = Instance.new("UIStroke")
	cartoonRimStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	cartoonRimStroke.Thickness = 2
	cartoonRimStroke.Color = Color3.fromRGB(8, 15, 28)
	cartoonRimStroke.Transparency = 0
	cartoonRimStroke.Parent = cartoonRim

	local cartoonGloss = Instance.new("Frame")
	cartoonGloss.Name = "CartoonGloss"
	cartoonGloss.Active = false
	cartoonGloss.Size = UDim2.new(1, -14, 0, 8)
	cartoonGloss.Position = UDim2.new(0, 7, 0, 5)
	cartoonGloss.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	cartoonGloss.BackgroundTransparency = 0.78
	cartoonGloss.BorderSizePixel = 0
	cartoonGloss.ZIndex = 5
	cartoonGloss.Visible = (resolvedIconAsset == nil)
	cartoonGloss.Parent = togglePill
	local cartoonGlossCorner = Instance.new("UICorner")
	cartoonGlossCorner.CornerRadius = UDim.new(0, 6)
	cartoonGlossCorner.Parent = cartoonGloss

	if not isTouchOnly then
		track(togglePill.MouseEnter:Connect(function()
			if resolvedIconAsset then
				tween(toggleStroke, TWEEN_FAST, { Color = Color3.fromRGB(56, 228, 255), Thickness = 2.4, Transparency = 0.25 })
			else
				tween(togglePill, TWEEN_FAST, { BackgroundColor3 = Color3.fromRGB(24, 46, 78) })
				tween(toggleStroke, TWEEN_FAST, { Color = Color3.fromRGB(74, 245, 162), Thickness = 3.5 })
			end
		end))
		track(togglePill.MouseLeave:Connect(function()
			if resolvedIconAsset then
				tween(toggleStroke, TWEEN_FAST, { Transparency = 1 })
			else
				tween(togglePill, TWEEN_FAST, { BackgroundColor3 = Color3.fromRGB(16, 30, 52) })
				tween(toggleStroke, TWEEN_FAST, { Color = Color3.fromRGB(56, 228, 255), Thickness = 3.2 })
			end
		end))
	end

	-- Body container
	local bodyFrame = Instance.new("Frame")
	bodyFrame.Name = "Body"
	bodyFrame.Active = false
	bodyFrame.Position = UDim2.fromOffset(0, TOPBAR_H)
	bodyFrame.Size = UDim2.new(1, 0, 1, -TOPBAR_H)
	bodyFrame.BackgroundTransparency = 1
	bodyFrame.Parent = mainFrame

	-- Left Sidebar (Frosted polar navy)
	local sidebar = Instance.new("Frame")
	sidebar.Name = "Sidebar"
	sidebar.Active = false
	sidebar.Size = UDim2.new(0, SIDEBAR_W, 1, 0)
	sidebar.BackgroundColor3 = THEME.SidebarBg
	sidebar.BorderSizePixel = 0
	sidebar.Parent = bodyFrame
	makeGradient(
		sidebar,
		ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(13, 23, 41)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(8, 14, 26)),
		}),
		90
	)

	local sidebarDivider = Instance.new("Frame")
	sidebarDivider.Active = false
	sidebarDivider.Size = UDim2.new(0, 1, 1, 0)
	sidebarDivider.Position = UDim2.new(1, -1, 0, 0)
	sidebarDivider.BackgroundColor3 = THEME.StrokeMuted
	sidebarDivider.BackgroundTransparency = 0.2
	sidebarDivider.BorderSizePixel = 0
	sidebarDivider.Parent = sidebar
	makeGradient(
		sidebarDivider,
		ColorSequence.new({
			ColorSequenceKeypoint.new(0, THEME.Accent),
			ColorSequenceKeypoint.new(0.45, THEME.StrokeMuted),
			ColorSequenceKeypoint.new(1, THEME.WindowBg),
		}),
		90
	)

	local navHeader = Instance.new("TextLabel")
	navHeader.Active = false
	navHeader.BackgroundTransparency = 1
	navHeader.Position = UDim2.fromOffset(14, 10)
	navHeader.Size = UDim2.new(1, -24, 0, 14)
	navHeader.Font = Enum.Font.GothamBold
	navHeader.Text = "NAVIGATION"
	navHeader.TextColor3 = THEME.MutedText
	navHeader.TextSize = 10
	navHeader.TextXAlignment = Enum.TextXAlignment.Left
	navHeader.Parent = sidebar

	local tabList = Instance.new("ScrollingFrame")
	tabList.Name = "TabList"
	tabList.Active = true
	tabList.Position = UDim2.fromOffset(0, 26)
	tabList.Size = UDim2.new(1, -1, 1, -56)
	tabList.BackgroundTransparency = 1
	tabList.BorderSizePixel = 0
	tabList.ScrollBarThickness = 2
	tabList.ScrollBarImageColor3 = THEME.AccentLight
	tabList.ScrollBarImageTransparency = 0.55
	tabList.ScrollingDirection = Enum.ScrollingDirection.Y
	tabList.CanvasSize = UDim2.new()
	tabList.AutomaticCanvasSize = Enum.AutomaticSize.Y
	tabList.Parent = sidebar
	makePadding(tabList, 4, 8, 8, 8)

	local tabLayout = Instance.new("UIListLayout")
	tabLayout.SortOrder = Enum.SortOrder.LayoutOrder
	tabLayout.Padding = UDim.new(0, 6)
	tabLayout.Parent = tabList

	-- Subtle bottom sidebar footer badge
	local sideFooter = Instance.new("Frame")
	sideFooter.Active = false
	sideFooter.AnchorPoint = Vector2.new(0, 1)
	sideFooter.Position = UDim2.new(0, 8, 1, -8)
	sideFooter.Size = UDim2.new(1, -17, 0, 22)
	sideFooter.BackgroundColor3 = THEME.WindowBg
	sideFooter.BackgroundTransparency = 0.35
	sideFooter.BorderSizePixel = 0
	sideFooter.Parent = sidebar
	makeCorner(sideFooter, 6)
	makeStroke(sideFooter, THEME.StrokeMuted, 1, 0.55)

	local sideFooterText = Instance.new("TextLabel")
	sideFooterText.Active = false
	sideFooterText.BackgroundTransparency = 1
	sideFooterText.Size = UDim2.fromScale(1, 1)
	sideFooterText.Font = Enum.Font.GothamSemibold
	sideFooterText.Text = "ZEROSNOW • ICE"
	sideFooterText.TextColor3 = THEME.MutedText
	sideFooterText.TextSize = 10
	sideFooterText.Parent = sideFooter

	-- Content Pages Holder
	local pagesHolder = Instance.new("Frame")
	pagesHolder.Name = "Pages"
	pagesHolder.Active = false
	pagesHolder.Position = UDim2.fromOffset(SIDEBAR_W, 0)
	pagesHolder.Size = UDim2.new(1, -SIDEBAR_W, 1, 0)
	pagesHolder.BackgroundTransparency = 1
	pagesHolder.Parent = bodyFrame

	-- Dragging logic for MainWindow (6px deadzone, UIScale compensation, header button exclusion, viewport clamp)
	do
		local dragInput: InputObject? = nil
		local dragStart: Vector3 = Vector3.zero
		local startOffsetX = 0
		local startOffsetY = 0
		local dragMoved = false

		local function isInHeaderBtn(pos: Vector3): boolean
			for _, btn in ipairs({ closeBtn, minimizeBtn }) do
				local ap = btn.AbsolutePosition
				local as = btn.AbsoluteSize
				if pos.X >= ap.X - 2 and pos.X <= ap.X + as.X + 2 and pos.Y >= ap.Y - 2 and pos.Y <= ap.Y + as.Y + 2 then
					return true
				end
			end
			return false
		end

		track(topbar.InputBegan:Connect(function(input: InputObject)
			if isPinned or os.clock() < syntheticClickBlockedUntil then
				return
			end
			if not dragInput and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
				if isInHeaderBtn(input.Position) then
					return
				end
				dragInput = input
				dragMoved = false
				dragStart = input.Position
				startOffsetX = mainFrame.Position.X.Offset
				startOffsetY = mainFrame.Position.Y.Offset
			end
		end))

		track(UserInputService.InputChanged:Connect(function(input: InputObject)
			if not dragInput then
				return
			end
			if isPinned then
				dragInput = nil
				return
			end
			if dragInput.UserInputType == Enum.UserInputType.MouseButton1 and not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
				dragInput = nil
				return
			end
			local isMatch = (dragInput.UserInputType == Enum.UserInputType.Touch and input == dragInput)
				or (dragInput.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseMovement)
			if not isMatch then
				return
			end
			local delta = input.Position - dragStart
			if not dragMoved then
				if delta.Magnitude < 6 then
					return
				end
				dragMoved = true
			end
			applyClampedMainPosition(startOffsetX + delta.X, startOffsetY + delta.Y)
		end))

		track(UserInputService.InputEnded:Connect(function(input: InputObject)
			if not dragInput then
				return
			end
			if input == dragInput or (dragInput.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseButton1) then
				dragInput = nil
				local curPos = mainFrame.Position
				applyClampedMainPosition(curPos.X.Offset, curPos.Y.Offset)
			end
		end))

		track(UserInputService.WindowFocusReleased:Connect(function()
			dragInput = nil
		end))
	end

	local activeTabName = ""
	local onTabChangedCb: ((string) -> ())? = nil
	local activeDropdownClose: (() -> ())? = nil
	local scrollMovedAt: { [ScrollingFrame]: number } = {}
	local trackedScrollers: { [ScrollingFrame]: boolean } = {}

	local function watchScroller(sf: ScrollingFrame?)
		if not sf or trackedScrollers[sf] then
			return
		end
		trackedScrollers[sf] = true
		local lastPos = sf.CanvasPosition
		track(sf:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
			local curPos = sf.CanvasPosition
			if math.abs(curPos.Y - lastPos.Y) >= 2 or math.abs(curPos.X - lastPos.X) >= 2 then
				scrollMovedAt[sf] = os.clock()
			end
			lastPos = curPos
		end))
	end

	-- Tap vs Scroll Guard: blocks accidental clicks/selections while swiping or scrolling through menus
	local function bindScrollSafeTap(btn: GuiButton, scrollers: { ScrollingFrame }?, onTap: () -> ())
		if scrollers then
			for _, sf in ipairs(scrollers) do
				watchScroller(sf)
			end
		end

		local pressInput: InputObject? = nil
		local pressStart = Vector3.zero
		local pressMoved = false
		local blockedUntil = 0
		local lastFiredAt = 0
		local snapY: { [ScrollingFrame]: number } = {}

		local function snapshotCanvas()
			if not scrollers then
				return
			end
			for _, sf in ipairs(scrollers) do
				snapY[sf] = sf.CanvasPosition.Y
			end
		end

		local function didAnyScrollerMove(): boolean
			if not scrollers then
				return false
			end
			local now = os.clock()
			for _, sf in ipairs(scrollers) do
				if now - (scrollMovedAt[sf] or 0) < 0.18 then
					return true
				end
				local prevY = snapY[sf]
				if prevY ~= nil and math.abs(sf.CanvasPosition.Y - prevY) > 4 then
					return true
				end
			end
			return false
		end

		track(btn.InputBegan:Connect(function(input: InputObject)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				pressInput = input
				pressStart = input.Position
				pressMoved = false
				snapshotCanvas()
			end
		end))

		track(UserInputService.InputChanged:Connect(function(input: InputObject)
			if not pressInput then
				return
			end
			if pressInput.UserInputType == Enum.UserInputType.MouseButton1 and not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
				pressInput = nil
				return
			end
			local isMatch = (pressInput.UserInputType == Enum.UserInputType.Touch and input == pressInput)
				or (pressInput.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseMovement)
			if not isMatch then
				return
			end
			if (input.Position - pressStart).Magnitude > 8 or didAnyScrollerMove() then
				pressMoved = true
				blockedUntil = os.clock() + 0.24
			end
		end))

		track(UserInputService.InputEnded:Connect(function(input: InputObject)
			if not pressInput then
				return
			end
			if input == pressInput or (pressInput.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseButton1) then
				if (input.Position - pressStart).Magnitude > 8 or didAnyScrollerMove() then
					pressMoved = true
					blockedUntil = os.clock() + 0.24
				end
				pressInput = nil
			end
		end))

		track(btn.Activated:Connect(function()
			local now = os.clock()
			if now < syntheticClickBlockedUntil or pressMoved or now < blockedUntil or didAnyScrollerMove() then
				pressMoved = false
				return
			end
			if now - lastFiredAt < 0.06 then
				return
			end
			lastFiredAt = now
			onTap()
		end))
	end

	watchScroller(tabList)
	local Window = {}

	-- Drag + click logic for TogglePill
	do
		local pillInput: InputObject? = nil
		local pillDragMoved = false
		local pillDragStart: Vector3 = Vector3.zero
		local pillStartX = 14
		local pillStartY = 100

		local function clampPill(x: number, y: number): (number, number)
			local vp = getViewportSize()
			return math.clamp(math.round(x), 6, math.max(6, vp.X - 64)), math.clamp(math.round(y), 6, math.max(6, vp.Y - 64))
		end

		track(screenGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
			if destroyed then
				return
			end
			local nx, ny = clampPill(togglePill.Position.X.Offset, togglePill.Position.Y.Offset)
			togglePill.Position = UDim2.fromOffset(nx, ny)
		end))

		track(togglePill.InputBegan:Connect(function(input: InputObject)
			if os.clock() < syntheticClickBlockedUntil then
				return
			end
			if input.UserInputType == Enum.UserInputType.MouseButton2 then
				Window:SetVisible(true)
				Window:Center()
				return
			end
			if not pillInput and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
				pillInput = input
				pillDragMoved = false
				pillDragStart = input.Position
				pillStartX = togglePill.Position.X.Offset
				pillStartY = togglePill.Position.Y.Offset
			end
		end))

		track(UserInputService.InputChanged:Connect(function(input: InputObject)
			if not pillInput then
				return
			end
			if pillInput.UserInputType == Enum.UserInputType.MouseButton1 and not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
				pillInput = nil
				return
			end
			local isMatch = (pillInput.UserInputType == Enum.UserInputType.Touch and input == pillInput)
				or (pillInput.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseMovement)
			if not isMatch then
				return
			end
			local delta = input.Position - pillDragStart
			if delta.Magnitude > 6 then
				pillDragMoved = true
			end
			if pillDragMoved then
				local nx, ny = clampPill(pillStartX + delta.X, pillStartY + delta.Y)
				togglePill.Position = UDim2.fromOffset(nx, ny)
			end
		end))

		track(UserInputService.InputEnded:Connect(function(input: InputObject)
			if not pillInput then
				return
			end
			if input == pillInput or (pillInput.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseButton1) then
				pillInput = nil
			end
		end))

		track(UserInputService.WindowFocusReleased:Connect(function()
			pillInput = nil
		end))

		track(togglePill.Activated:Connect(function()
			if pillDragMoved or os.clock() < syntheticClickBlockedUntil then
				return
			end
			Window:SetVisible(true)
		end))
	end

	-- Window methods

	function Window:IsVisible(): boolean
		return (not destroyed) and isVisible
	end

	function Window:IsMinimized(): boolean
		return isMinimized
	end

	function Window:IsPinned(): boolean
		return false
	end

	function Window:SetPinned(_pinned: boolean)
		isPinned = false
	end

	function Window:OnPinChanged(_cb: (boolean) -> ())
	end

	function Window:Center()
		if not destroyed then
			centerWindow()
		end
	end

	function Window:GetActiveTabName(): string
		return activeTabName
	end

	function Window:OnTabChanged(cb: (string) -> ())
		onTabChangedCb = cb
	end

	function Window:SetVisible(visible: boolean)
		if destroyed then
			return
		end
		isVisible = visible
		mainFrame.Visible = visible
		togglePill.Visible = not visible
		if visible then
			local curPos = mainFrame.Position
			local x, y = clampPosition(curPos.X.Offset, curPos.Y.Offset)
			mainFrame.Position = UDim2.fromOffset(x, y)
			if onTabChangedCb and activeTabName ~= "" then
				task.defer(onTabChangedCb, activeTabName)
			end
		elseif activeDropdownClose then
			activeDropdownClose()
		end
	end

	function Window:IsIsolationHidden(): boolean
		return isolationHidden
	end

	-- Keeps the Menu visible even during ResearchLab minigames while guarding against synthetic clicks
	function Window:SetIsolationHidden(hidden: boolean)
		if destroyed then
			return
		end
		isolationHidden = (hidden == true)
		if not screenGui.Enabled then
			screenGui.Enabled = true
		end
		mainFrame.Visible = isVisible
		togglePill.Visible = not isVisible
	end

	function Window:SetSyntheticClickBlock(durationOrFalse: any)
		if durationOrFalse == false or durationOrFalse == nil then
			syntheticClickBlockedUntil = 0
		else
			local dur = ((type(durationOrFalse) == "number") and (durationOrFalse) or (0.08))
			syntheticClickBlockedUntil = math.max(syntheticClickBlockedUntil, os.clock() + dur)
		end
	end

	function Window:IsPointInMenu(x: number, y: number): boolean
		if destroyed or not screenGui.Enabled then
			return false
		end
		local target: GuiObject? = (isVisible and mainFrame.Visible and mainFrame) or (togglePill.Visible and togglePill) or nil
		if not target then
			return false
		end
		local ap = target.AbsolutePosition
		local as = target.AbsoluteSize
		return x >= ap.X and x <= ap.X + as.X and y >= ap.Y and y <= ap.Y + as.Y
	end

	function Window:SetMinimized(minimized: boolean)
		if destroyed then
			return
		end
		isMinimized = minimized
		minimizeBtn.Text = ((minimized) and ("+") or ("−"))
		currentWindowH = ((minimized) and (TOPBAR_H) or (WINDOW_H))
		bodyFrame.Visible = not minimized
		if minimized and activeDropdownClose then
			activeDropdownClose()
		end
		local curPos = mainFrame.Position
		applyClampedMainPosition(curPos.X.Offset, curPos.Y.Offset, currentWindowH)
		tween(mainFrame, TWEEN_FAST, { Size = UDim2.fromOffset(WINDOW_W, currentWindowH) })
		if not minimized and onTabChangedCb and activeTabName ~= "" then
			task.defer(onTabChangedCb, activeTabName)
		end
	end

	function Window:Notify(notifyCfg)
		if destroyed then
			return
		end
		local title = notifyCfg.Title or "ZeroSnowHub"
		local content = notifyCfg.Content or ""
		local duration = notifyCfg.Duration or 3.2
		local accent = notifyCfg.Color or THEME.Accent

		local existingToasts = 0
		for _, ch in ipairs(notifyContainer:GetChildren()) do
			if ch:IsA("Frame") then
				existingToasts += 1
			end
		end
		if existingToasts >= 3 then
			for _, ch in ipairs(notifyContainer:GetChildren()) do
				if ch:IsA("Frame") then
					ch:Destroy()
					break
				end
			end
		end

		local card = Instance.new("Frame")
		card.Active = false
		card.Size = UDim2.new(1, 0, 0, 64)
		card.BackgroundColor3 = THEME.TopbarBg
		card.BackgroundTransparency = 1
		card.BorderSizePixel = 0
		card.Parent = notifyContainer
		makeCorner(card, 10)
		makeGradient(
			card,
			ColorSequence.new({
				ColorSequenceKeypoint.new(0, THEME.TopbarSheen),
				ColorSequenceKeypoint.new(1, THEME.WindowBg),
			}),
			120
		)
		local stroke = makeStroke(card, accent, 1.2, 1)

		local strip = Instance.new("Frame")
		strip.Active = false
		strip.Size = UDim2.new(0, 3, 1, -16)
		strip.Position = UDim2.fromOffset(9, 8)
		strip.BackgroundColor3 = accent
		strip.BackgroundTransparency = 1
		strip.BorderSizePixel = 0
		strip.Parent = card
		makeCorner(strip, 99)

		local nTitle = Instance.new("TextLabel")
		nTitle.Active = false
		nTitle.BackgroundTransparency = 1
		nTitle.Position = UDim2.fromOffset(20, 9)
		nTitle.Size = UDim2.new(1, -28, 0, 17)
		nTitle.Font = Enum.Font.GothamBold
		nTitle.Text = title
		nTitle.TextColor3 = THEME.Text
		nTitle.TextTransparency = 1
		nTitle.TextSize = 13
		nTitle.TextXAlignment = Enum.TextXAlignment.Left
		nTitle.TextTruncate = Enum.TextTruncate.AtEnd
		nTitle.Parent = card

		local nBody = Instance.new("TextLabel")
		nBody.Active = false
		nBody.BackgroundTransparency = 1
		nBody.Position = UDim2.fromOffset(20, 28)
		nBody.Size = UDim2.new(1, -28, 0, 28)
		nBody.Font = Enum.Font.Gotham
		nBody.Text = content
		nBody.TextColor3 = THEME.SubText
		nBody.TextTransparency = 1
		nBody.TextSize = 12
		nBody.TextWrapped = true
		nBody.TextXAlignment = Enum.TextXAlignment.Left
		nBody.TextYAlignment = Enum.TextYAlignment.Top
		nBody.Parent = card

		tween(card, TWEEN_MED, { BackgroundTransparency = 0.04 })
		tween(stroke, TWEEN_MED, { Transparency = 0.28 })
		tween(strip, TWEEN_MED, { BackgroundTransparency = 0 })
		tween(nTitle, TWEEN_MED, { TextTransparency = 0 })
		tween(nBody, TWEEN_MED, { TextTransparency = 0 })

		task.delay(duration, function()
			if not card.Parent then
				return
			end
			tween(card, TWEEN_FAST, { BackgroundTransparency = 1 })
			tween(stroke, TWEEN_FAST, { Transparency = 1 })
			tween(strip, TWEEN_FAST, { BackgroundTransparency = 1 })
			tween(nTitle, TWEEN_FAST, { TextTransparency = 1 })
			local fadeOut = tween(nBody, TWEEN_FAST, { TextTransparency = 1 })
			if fadeOut then
				fadeOut.Completed:Wait()
			end
			if card.Parent then
				card:Destroy()
			end
		end)
	end

	function Window:Destroy()
		if destroyed then
			return
		end
		destroyed = true
		for _, conn in ipairs(connections) do
			conn:Disconnect()
		end
		table.clear(connections)
		if screenGui.Parent then
			screenGui:Destroy()
		end
	end

	track(minimizeBtn.Activated:Connect(function()
		if os.clock() < syntheticClickBlockedUntil then
			return
		end
		Window:SetMinimized(not isMinimized)
	end))

	track(closeBtn.Activated:Connect(function()
		if os.clock() < syntheticClickBlockedUntil then
			return
		end
		Window:SetVisible(false)
		Window:Notify({
			Title = windowTitle,
			Content = ("Menu hidden. Press %s or tap the ZeroSnow icon to reopen."):format(toggleKey.Name),
			Duration = 3,
		})
	end))

	track(UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessedEvent: boolean)
		if gameProcessedEvent then
			return
		end
		if input.KeyCode == toggleKey then
			Window:SetVisible(not isVisible)
		end
	end))

	local tabs: { { name: string, button: TextButton, stroke: UIStroke, grad: UIGradient, indicator: Frame, page: ScrollingFrame } } = {}
	local tabOrder = 0

	local function selectTab(targetPage: ScrollingFrame)
		if activeDropdownClose then
			activeDropdownClose()
		end
		for _, item in ipairs(tabs) do
			local wasVisible = item.page.Visible
			local active = (item.page == targetPage)
			if active then
				activeTabName = item.name
			end
			if wasVisible ~= active then
				item.page.Visible = active
				item.grad.Enabled = active
				item.button.Font = ((active) and (Enum.Font.GothamBold) or (Enum.Font.GothamSemibold))
				tween(item.button, TWEEN_FAST, {
					BackgroundColor3 = ((active) and (THEME.CardActive) or (THEME.SidebarBg)),
					BackgroundTransparency = ((active) and (0) or (1)),
					TextColor3 = ((active) and (THEME.Text) or (THEME.SubText)),
				})
				tween(item.stroke, TWEEN_FAST, {
					Transparency = ((active) and (0.5) or (1)),
				})
				tween(item.indicator, TWEEN_FAST, {
					BackgroundTransparency = ((active) and (0) or (1)),
				})
			end
		end
		if onTabChangedCb and activeTabName ~= "" then
			task.spawn(onTabChangedCb, activeTabName)
		end
	end

	function Window:CreateTab(tabName: string)
		tabOrder += 1

		local tabBtn = Instance.new("TextButton")
		tabBtn.Name = "Tab_" .. tabName
		tabBtn.Active = true
		tabBtn.Size = UDim2.new(1, 0, 0, 36)
		tabBtn.LayoutOrder = tabOrder
		tabBtn.BackgroundColor3 = THEME.SidebarBg
		tabBtn.BackgroundTransparency = 1
		tabBtn.BorderSizePixel = 0
		tabBtn.Text = "   " .. tabName
		tabBtn.Font = Enum.Font.GothamSemibold
		tabBtn.TextSize = 12
		tabBtn.TextColor3 = THEME.SubText
		tabBtn.TextXAlignment = Enum.TextXAlignment.Left
		tabBtn.TextTruncate = Enum.TextTruncate.AtEnd
		tabBtn.AutoButtonColor = false
		tabBtn.Parent = tabList
		makeCorner(tabBtn, 8)
		local tabStroke = makeStroke(tabBtn, THEME.Accent, 1, 1)
		local tabGrad = makeGradient(
			tabBtn,
			ColorSequence.new({
				ColorSequenceKeypoint.new(0, Color3.fromRGB(24, 52, 88)),
				ColorSequenceKeypoint.new(1, Color3.fromRGB(14, 26, 46)),
			}),
			0
		)
		tabGrad.Enabled = false

		local indicator = Instance.new("Frame")
		indicator.Active = false
		indicator.Size = UDim2.fromOffset(3, 18)
		indicator.Position = UDim2.new(0, 4, 0.5, -9)
		indicator.BackgroundColor3 = THEME.Accent
		indicator.BackgroundTransparency = 1
		indicator.BorderSizePixel = 0
		indicator.Parent = tabBtn
		makeCorner(indicator, 99)
		makeGradient(
			indicator,
			ColorSequence.new({
				ColorSequenceKeypoint.new(0, THEME.AccentFrost),
				ColorSequenceKeypoint.new(1, THEME.Accent),
			}),
			90
		)

		if not isTouchOnly then
			track(tabBtn.MouseEnter:Connect(function()
				if activeTabName ~= tabName then
					tween(tabBtn, TWEEN_FAST, { BackgroundColor3 = THEME.CardBg, BackgroundTransparency = 0.25, TextColor3 = THEME.Text })
				end
			end))
			track(tabBtn.MouseLeave:Connect(function()
				if activeTabName ~= tabName then
					tween(tabBtn, TWEEN_FAST, { BackgroundColor3 = THEME.SidebarBg, BackgroundTransparency = 1, TextColor3 = THEME.SubText })
				end
			end))
		end

		local page = Instance.new("ScrollingFrame")
		page.Name = "Page_" .. tabName
		page.Active = true
		page.Size = UDim2.fromScale(1, 1)
		page.BackgroundTransparency = 1
		page.BorderSizePixel = 0
		page.ScrollBarThickness = 3
		page.ScrollBarImageColor3 = THEME.AccentLight
		page.ScrollBarImageTransparency = 0.45
		page.CanvasSize = UDim2.new()
		page.AutomaticCanvasSize = Enum.AutomaticSize.None
		page.ScrollingDirection = Enum.ScrollingDirection.Y
		page.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
		page.ScrollingEnabled = true
		page.Visible = false
		page.Parent = pagesHolder
		makePadding(page, 14, 18, 14, 16)
		watchScroller(page)

		local pageLayout = Instance.new("UIListLayout")
		pageLayout.SortOrder = Enum.SortOrder.LayoutOrder
		pageLayout.Padding = UDim.new(0, 8)
		pageLayout.Parent = page

		local function syncPageCanvas()
			page.CanvasSize = UDim2.fromOffset(0, math.ceil(pageLayout.AbsoluteContentSize.Y) + 32)
		end
		track(pageLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(syncPageCanvas))
		task.defer(syncPageCanvas)

		local scrollLockCount = 0
		local function setScrollLock(locked: boolean)
			scrollLockCount = math.max(0, scrollLockCount + (((locked) and (1) or (-1))))
			page.ScrollingEnabled = (scrollLockCount == 0)
		end

		table.insert(tabs, {
			name = tabName,
			button = tabBtn,
			stroke = tabStroke,
			grad = tabGrad,
			indicator = indicator,
			page = page,
		})

		bindScrollSafeTap(tabBtn, { tabList }, function()
			selectTab(page)
		end)

		if #tabs == 1 then
			selectTab(page)
		end

		local elemOrder = 0
		local function nextOrder(): number
			elemOrder += 1
			return elemOrder
		end

		local Tab = {}

		function Tab:CreateSection(sectionTitle: string)
			local secRow = Instance.new("Frame")
			secRow.Active = false
			secRow.Size = UDim2.new(1, 0, 0, 26)
			secRow.LayoutOrder = nextOrder()
			secRow.BackgroundTransparency = 1
			secRow.Parent = page

			local pip = Instance.new("Frame")
			pip.Active = false
			pip.Size = UDim2.fromOffset(3, 12)
			pip.Position = UDim2.fromOffset(0, 7)
			pip.BackgroundColor3 = THEME.Accent
			pip.BorderSizePixel = 0
			pip.Parent = secRow
			makeCorner(pip, 99)
			makeGradient(
				pip,
				ColorSequence.new({
					ColorSequenceKeypoint.new(0, THEME.AccentFrost),
					ColorSequenceKeypoint.new(1, THEME.Accent),
				}),
				90
			)

			local label = Instance.new("TextLabel")
			label.Active = false
			label.Size = UDim2.new(1, -10, 0, 18)
			label.Position = UDim2.fromOffset(9, 4)
			label.BackgroundTransparency = 1
			label.Font = Enum.Font.GothamBold
			label.Text = string.upper(sectionTitle)
			label.TextColor3 = THEME.AccentLight
			label.TextSize = 11
			label.TextXAlignment = Enum.TextXAlignment.Left
			label.Parent = secRow

			local line = Instance.new("Frame")
			line.Active = false
			line.Size = UDim2.new(1, 0, 0, 1)
			line.Position = UDim2.new(0, 0, 1, -1)
			line.BackgroundColor3 = THEME.Accent
			line.BackgroundTransparency = 0.55
			line.BorderSizePixel = 0
			line.Parent = secRow
			makeGradient(
				line,
				ColorSequence.new({
					ColorSequenceKeypoint.new(0, THEME.AccentLight),
					ColorSequenceKeypoint.new(0.45, THEME.StrokeMuted),
					ColorSequenceKeypoint.new(1, THEME.WindowBg),
				}),
				0,
				NumberSequence.new({
					NumberSequenceKeypoint.new(0, 0.1),
					NumberSequenceKeypoint.new(0.65, 0.5),
					NumberSequenceKeypoint.new(1, 1),
				})
			)
			return secRow
		end

		function Tab:CreateParagraph(paraCfg: { Title: string?, Content: string?, FixedHeight: number?, AccentColor: Color3? })
			local fixedH = paraCfg.FixedHeight
			local isFixed = fixedH ~= nil and fixedH > 0
			local accentCol = paraCfg.AccentColor or THEME.Accent

			local card = Instance.new("Frame")
			if isFixed then
				card.Size = UDim2.new(1, 0, 0, fixedH :: number)
				card.ClipsDescendants = true
			else
				card.Size = UDim2.new(1, 0, 0, 64)
			end
			card.AutomaticSize = Enum.AutomaticSize.None
			card.Active = false
			card.LayoutOrder = nextOrder()
			card.BackgroundColor3 = THEME.CardBg
			card.BorderSizePixel = 0
			card.Parent = page
			makeCorner(card, 10)
			makeGradient(
				card,
				ColorSequence.new({
					ColorSequenceKeypoint.new(0, Color3.fromRGB(18, 31, 54)),
					ColorSequenceKeypoint.new(1, THEME.CardBg),
				}),
				135
			)
			makeStroke(card, THEME.StrokeMuted, 1, 0.25)

			local strip = Instance.new("Frame")
			strip.Active = false
			strip.Size = UDim2.new(0, 3, 1, -16)
			strip.Position = UDim2.fromOffset(9, 8)
			strip.BackgroundColor3 = accentCol
			strip.BorderSizePixel = 0
			strip.Parent = card
			makeCorner(strip, 99)

			local inner = Instance.new("Frame")
			inner.Active = false
			inner.Position = UDim2.fromOffset(20, 9)
			inner.Size = UDim2.new(1, -30, 1, -18)
			inner.AutomaticSize = Enum.AutomaticSize.None
			inner.BackgroundTransparency = 1
			inner.Parent = card

			local pTitle = Instance.new("TextLabel")
			pTitle.Active = false
			pTitle.Position = UDim2.fromOffset(0, 0)
			pTitle.Size = UDim2.new(1, 0, 0, 16)
			pTitle.BackgroundTransparency = 1
			pTitle.Font = Enum.Font.GothamBold
			pTitle.Text = paraCfg.Title or ""
			pTitle.TextColor3 = THEME.Text
			pTitle.TextSize = 13
			pTitle.TextXAlignment = Enum.TextXAlignment.Left
			pTitle.TextTruncate = Enum.TextTruncate.AtEnd
			pTitle.Parent = inner

			local pBody = Instance.new("TextLabel")
			pBody.Active = false
			pBody.Position = UDim2.fromOffset(0, 19)
			pBody.AutomaticSize = Enum.AutomaticSize.None
			if isFixed then
				pBody.Size = UDim2.new(1, 0, 1, -19)
				pBody.TextTruncate = Enum.TextTruncate.AtEnd
			else
				pBody.Size = UDim2.new(1, 0, 0, 30)
			end
			pBody.BackgroundTransparency = 1
			pBody.Font = Enum.Font.Gotham
			pBody.Text = paraCfg.Content or ""
			pBody.TextColor3 = THEME.SubText
			pBody.TextSize = 12
			pBody.TextWrapped = true
			pBody.TextXAlignment = Enum.TextXAlignment.Left
			pBody.TextYAlignment = Enum.TextYAlignment.Top
			pBody.Parent = inner

			local function updateParaHeight()
				if isFixed or destroyed then
					return
				end
				local sc = math.max(0.1, uiScale.Scale)
				local unscaledW = (inner.AbsoluteSize.X > 60) and (math.floor(inner.AbsoluteSize.X / sc) - 4) or (WINDOW_W - SIDEBAR_W - 70)
				local wrapW = math.max(180, unscaledW)
				local sz = TextService:GetTextSize(pBody.Text, 12, Enum.Font.Gotham, Vector2.new(wrapW, 20000))
				local bodyH = math.max(16, math.ceil(sz.Y) + 4)
				pBody.Size = UDim2.new(1, 0, 0, bodyH)
				card.Size = UDim2.new(1, 0, 0, 9 + 19 + bodyH + 11)
				syncPageCanvas()
			end

			if not isFixed then
				updateParaHeight()
				task.defer(updateParaHeight)
				track(page:GetPropertyChangedSignal("AbsoluteSize"):Connect(updateParaHeight))
			end

			local lastTitle = paraCfg.Title or ""
			local lastContent = paraCfg.Content or ""
			local handle = {}
			function handle:Set(newCfg: { Title: string?, Content: string? })
				if newCfg.Title ~= nil and newCfg.Title ~= lastTitle then
					lastTitle = newCfg.Title
					pTitle.Text = newCfg.Title
				end
				if newCfg.Content ~= nil and newCfg.Content ~= lastContent then
					lastContent = newCfg.Content
					pBody.Text = newCfg.Content
					if not isFixed then
						updateParaHeight()
					end
				end
			end
			return handle
		end

		function Tab:CreateButton(btnCfg: { Name: string, Description: string?, AccentColor: Color3?, BadgeText: string?, Callback: (() -> ())? })
			local hasDesc = btnCfg.Description ~= nil and btnCfg.Description ~= ""
			local height = ((hasDesc) and (52) or (40))
			local accentCol = btnCfg.AccentColor or THEME.Accent

			local btn = Instance.new("TextButton")
			btn.Size = UDim2.new(1, 0, 0, height)
			btn.LayoutOrder = nextOrder()
			btn.BackgroundColor3 = THEME.CardBg
			btn.BorderSizePixel = 0
			btn.Text = ""
			btn.AutoButtonColor = false
			btn.Parent = page
			makeCorner(btn, 10)
			local btnStroke = makeStroke(btn, ((btnCfg.AccentColor) and (accentCol) or (THEME.StrokeMuted)), 1, ((btnCfg.AccentColor) and (0.5) or (0.28)))

			local lbl = Instance.new("TextLabel")
			lbl.Active = false
			lbl.BackgroundTransparency = 1
			lbl.Position = UDim2.fromOffset(14, ((hasDesc) and (6) or (0)))
			lbl.Size = UDim2.new(1, -84, 0, ((hasDesc) and (20) or (height)))
			lbl.Font = Enum.Font.GothamSemibold
			lbl.Text = btnCfg.Name
			lbl.TextColor3 = THEME.Text
			lbl.TextSize = 13
			lbl.TextXAlignment = Enum.TextXAlignment.Left
			lbl.TextTruncate = Enum.TextTruncate.AtEnd
			lbl.Parent = btn

			if hasDesc then
				local desc = Instance.new("TextLabel")
				desc.Active = false
				desc.BackgroundTransparency = 1
				desc.Position = UDim2.fromOffset(14, 26)
				desc.Size = UDim2.new(1, -84, 0, 18)
				desc.Font = Enum.Font.Gotham
				desc.Text = btnCfg.Description :: string
				desc.TextColor3 = THEME.SubText
				desc.TextSize = 11
				desc.TextXAlignment = Enum.TextXAlignment.Left
				desc.TextTruncate = Enum.TextTruncate.AtEnd
				desc.Parent = btn
			end

			local badge = Instance.new("TextLabel")
			badge.Active = false
			badge.AnchorPoint = Vector2.new(1, 0.5)
			badge.Position = UDim2.new(1, -12, 0.5, 0)
			badge.Size = UDim2.fromOffset(58, 24)
			badge.BackgroundColor3 = THEME.ControlBg
			badge.Font = Enum.Font.GothamBold
			badge.Text = btnCfg.BadgeText or "Run"
			badge.TextColor3 = accentCol
			badge.TextSize = 11
			badge.Parent = btn
			makeCorner(badge, 7)
			makeStroke(badge, accentCol, 1, 0.58)

			if not isTouchOnly then
				track(btn.MouseEnter:Connect(function()
					tween(btn, TWEEN_FAST, { BackgroundColor3 = THEME.CardHover })
					tween(btnStroke, TWEEN_FAST, { Color = accentCol, Transparency = 0.25 })
				end))
				track(btn.MouseLeave:Connect(function()
					tween(btn, TWEEN_FAST, { BackgroundColor3 = THEME.CardBg })
					tween(btnStroke, TWEEN_FAST, {
						Color = ((btnCfg.AccentColor) and (accentCol) or (THEME.StrokeMuted)),
						Transparency = ((btnCfg.AccentColor) and (0.5) or (0.28)),
					})
				end))
			end
			bindScrollSafeTap(btn, { page }, function()
				tween(badge, TWEEN_FAST, { BackgroundColor3 = accentCol, TextColor3 = THEME.WindowBg })
				task.delay(0.16, function()
					if badge.Parent then
						tween(badge, TWEEN_FAST, { BackgroundColor3 = THEME.ControlBg, TextColor3 = accentCol })
					end
				end)
				if btnCfg.Callback then
					task.spawn(btnCfg.Callback)
				end
			end)

			return btn
		end

		function Tab:CreateButtonRow(rowCfg: {
			Buttons: { { Text: string, Color: Color3?, Callback: (() -> ())? } },
			Height: number?,
		})
			local items = rowCfg.Buttons or {}
			local n = #items
			if n <= 0 then
				return nil
			end
			local rowH = rowCfg.Height or 36
			local gap = 6

			local rowFrame = Instance.new("Frame")
			rowFrame.Name = "ButtonRow"
			rowFrame.Active = false
			rowFrame.Size = UDim2.new(1, 0, 0, rowH)
			rowFrame.LayoutOrder = nextOrder()
			rowFrame.BackgroundTransparency = 1
			rowFrame.Parent = page

			local btnScale = 1 / n
			local gapTotal = gap * (n - 1)
			local btnDeduction = gapTotal / n

			for idx, bInfo in ipairs(items) do
				local accent = bInfo.Color or THEME.Accent
				local hasTint = bInfo.Color ~= nil
				local baseBg = ((hasTint) and (THEME.TopbarBg) or (THEME.CardBg))

				local b = Instance.new("TextButton")
				b.Size = UDim2.new(btnScale, -btnDeduction, 1, 0)
				b.Position = UDim2.new((idx - 1) * btnScale, (idx - 1) * (gap - btnDeduction), 0, 0)
				b.BackgroundColor3 = baseBg
				b.BorderSizePixel = 0
				b.Font = Enum.Font.GothamBold
				b.Text = tostring(bInfo.Text or "Action")
				b.TextColor3 = ((hasTint) and (accent) or (THEME.Text))
				b.TextSize = 12
				b.TextTruncate = Enum.TextTruncate.AtEnd
				b.AutoButtonColor = false
				b.Parent = rowFrame
				makeCorner(b, 8)
				makePadding(b, 0, 0, 6, 6)
				makeStroke(b, ((hasTint) and (accent) or (THEME.StrokeMuted)), 1, ((hasTint) and (0.45) or (0.3)))

				if not isTouchOnly then
					track(b.MouseEnter:Connect(function()
						tween(b, TWEEN_FAST, { BackgroundColor3 = THEME.CardHover })
					end))
					track(b.MouseLeave:Connect(function()
						tween(b, TWEEN_FAST, { BackgroundColor3 = baseBg })
					end))
				end
				bindScrollSafeTap(b, { page }, function()
					tween(b, TWEEN_FAST, { BackgroundColor3 = accent, TextColor3 = THEME.WindowBg })
					task.delay(0.14, function()
						if b.Parent then
							tween(b, TWEEN_FAST, { BackgroundColor3 = baseBg, TextColor3 = ((hasTint) and (accent) or (THEME.Text ))})
						end
					end)
					if bInfo.Callback then
						task.spawn(bInfo.Callback)
					end
				end)
			end

			return rowFrame
		end

		function Tab:CreateToggle(tglCfg: {
			Name: string,
			Description: string?,
			CurrentValue: boolean?,
			Callback: ((boolean) -> ())?,
		})
			local value = tglCfg.CurrentValue == true
			local hasDesc = tglCfg.Description ~= nil and tglCfg.Description ~= ""
			local height = ((hasDesc) and (54) or (40))

			local card = Instance.new("TextButton")
			card.Size = UDim2.new(1, 0, 0, height)
			card.LayoutOrder = nextOrder()
			card.BackgroundColor3 = THEME.CardBg
			card.BorderSizePixel = 0
			card.Text = ""
			card.AutoButtonColor = false
			card.Parent = page
			makeCorner(card, 10)
			local cardStroke = makeStroke(card, ((value) and (THEME.Accent) or (THEME.StrokeMuted)), 1, ((value) and (0.48) or (0.28)))

			local lbl = Instance.new("TextLabel")
			lbl.Active = false
			lbl.BackgroundTransparency = 1
			lbl.Position = UDim2.fromOffset(14, ((hasDesc) and (7) or (0)))
			lbl.Size = UDim2.new(1, -76, 0, ((hasDesc) and (20) or (height)))
			lbl.Font = Enum.Font.GothamSemibold
			lbl.Text = tglCfg.Name
			lbl.TextColor3 = THEME.Text
			lbl.TextSize = 13
			lbl.TextXAlignment = Enum.TextXAlignment.Left
			lbl.TextTruncate = Enum.TextTruncate.AtEnd
			lbl.Parent = card

			if hasDesc then
				local desc = Instance.new("TextLabel")
				desc.Active = false
				desc.BackgroundTransparency = 1
				desc.Position = UDim2.fromOffset(14, 27)
				desc.Size = UDim2.new(1, -76, 0, 18)
				desc.Font = Enum.Font.Gotham
				desc.Text = tglCfg.Description :: string
				desc.TextColor3 = THEME.SubText
				desc.TextSize = 11
				desc.TextXAlignment = Enum.TextXAlignment.Left
				desc.TextTruncate = Enum.TextTruncate.AtEnd
				desc.Parent = card
			end

			local switchTrack = Instance.new("Frame")
			switchTrack.Active = false
			switchTrack.AnchorPoint = Vector2.new(1, 0.5)
			switchTrack.Position = UDim2.new(1, -12, 0.5, 0)
			switchTrack.Size = UDim2.fromOffset(44, 24)
			switchTrack.BackgroundColor3 = ((value) and (THEME.Accent) or (THEME.ToggleOff))
			switchTrack.BorderSizePixel = 0
			switchTrack.Parent = card
			makeCorner(switchTrack, 12)
			local trackStroke = makeStroke(switchTrack, ((value) and (THEME.AccentFrost) or (THEME.StrokeMuted)), 1, ((value) and (0.35) or (0.3)))

			local trackGrad = makeGradient(
				switchTrack,
				ColorSequence.new({
					ColorSequenceKeypoint.new(0, THEME.AccentDark),
					ColorSequenceKeypoint.new(1, THEME.Accent),
				}),
				0
			)
			trackGrad.Enabled = value

			local knob = Instance.new("Frame")
			knob.Active = false
			knob.AnchorPoint = Vector2.new(0, 0.5)
			knob.Position = ((value) and (UDim2.new(1, -21, 0.5, 0)) or (UDim2.new(0, 3, 0.5, 0)))
			knob.Size = UDim2.fromOffset(18, 18)
			knob.BackgroundColor3 = THEME.Knob
			knob.BorderSizePixel = 0
			knob.Parent = switchTrack
			makeCorner(knob, 9)

			local function render()
				trackGrad.Enabled = value
				tween(switchTrack, TWEEN_FAST, {
					BackgroundColor3 = ((value) and (THEME.Accent) or (THEME.ToggleOff)),
				})
				tween(trackStroke, TWEEN_FAST, {
					Color = ((value) and (THEME.AccentFrost) or (THEME.StrokeMuted)),
					Transparency = ((value) and (0.35) or (0.3)),
				})
				tween(cardStroke, TWEEN_FAST, {
					Color = ((value) and (THEME.Accent) or (THEME.StrokeMuted)),
					Transparency = ((value) and (0.48) or (0.28)),
				})
				tween(knob, TWEEN_FAST, {
					Position = ((value) and (UDim2.new(1, -21, 0.5, 0)) or (UDim2.new(0, 3, 0.5, 0))),
				})
			end

			local handle = {}
			function handle:Set(newVal: boolean, skipCallback: boolean?)
				local nextBool = newVal == true
				if value == nextBool then
					return
				end
				value = nextBool
				render()
				if not skipCallback and tglCfg.Callback then
					task.spawn(tglCfg.Callback, value)
				end
			end

			function handle:Get(): boolean
				return value
			end

			if not isTouchOnly then
				track(card.MouseEnter:Connect(function()
					tween(card, TWEEN_FAST, { BackgroundColor3 = THEME.CardHover })
				end))
				track(card.MouseLeave:Connect(function()
					tween(card, TWEEN_FAST, { BackgroundColor3 = THEME.CardBg })
				end))
			end
			bindScrollSafeTap(card, { page }, function()
				handle:Set(not value, false)
			end)

			return handle
		end

		function Tab:CreateSlider(sldCfg: {
			Name: string,
			Range: { number },
			Increment: number?,
			Suffix: string?,
			CurrentValue: number?,
			Callback: ((number) -> ())?,
		})
			local minVal = sldCfg.Range[1] or 0
			local maxVal = sldCfg.Range[2] or 100
			if maxVal <= minVal then
				maxVal = minVal + 1
			end
			local inc = sldCfg.Increment or 1
			if inc <= 0 then
				inc = 1
			end
			local currentVal = roundToStep(sldCfg.CurrentValue or minVal, minVal, maxVal, inc)

			local card = Instance.new("Frame")
			card.Active = false
			card.Size = UDim2.new(1, 0, 0, 60)
			card.LayoutOrder = nextOrder()
			card.BackgroundColor3 = THEME.CardBg
			card.BorderSizePixel = 0
			card.Parent = page
			makeCorner(card, 10)
			makeStroke(card, THEME.StrokeMuted, 1, 0.28)

			local lbl = Instance.new("TextLabel")
			lbl.Active = false
			lbl.BackgroundTransparency = 1
			lbl.Position = UDim2.fromOffset(14, 9)
			lbl.Size = UDim2.new(1, -110, 0, 18)
			lbl.Font = Enum.Font.GothamSemibold
			lbl.Text = sldCfg.Name
			lbl.TextColor3 = THEME.Text
			lbl.TextSize = 13
			lbl.TextXAlignment = Enum.TextXAlignment.Left
			lbl.TextTruncate = Enum.TextTruncate.AtEnd
			lbl.Parent = card

			local valBadge = Instance.new("Frame")
			valBadge.Active = false
			valBadge.AnchorPoint = Vector2.new(1, 0)
			valBadge.Position = UDim2.new(1, -12, 0, 7)
			valBadge.Size = UDim2.fromOffset(68, 22)
			valBadge.BackgroundColor3 = THEME.ControlBg
			valBadge.BorderSizePixel = 0
			valBadge.Parent = card
			makeCorner(valBadge, 6)
			makeStroke(valBadge, THEME.Accent, 1, 0.55)

			local valLabel = Instance.new("TextLabel")
			valLabel.Active = false
			valLabel.BackgroundTransparency = 1
			valLabel.Size = UDim2.fromScale(1, 1)
			valLabel.Font = Enum.Font.GothamBold
			valLabel.Text = formatNumber(currentVal, inc, sldCfg.Suffix)
			valLabel.TextColor3 = THEME.AccentLight
			valLabel.TextSize = 12
			valLabel.Parent = valBadge

			local hitArea = Instance.new("TextButton")
			hitArea.Active = true
			hitArea.Position = UDim2.new(0, 14, 0, 30)
			hitArea.Size = UDim2.new(1, -28, 0, 24)
			hitArea.BackgroundTransparency = 1
			hitArea.Text = ""
			hitArea.AutoButtonColor = false
			hitArea.Parent = card

			local barTrack = Instance.new("Frame")
			barTrack.Active = false
			barTrack.AnchorPoint = Vector2.new(0, 0.5)
			barTrack.Position = UDim2.fromScale(0, 0.5)
			barTrack.Size = UDim2.new(1, 0, 0, 6)
			barTrack.BackgroundColor3 = THEME.ControlBg
			barTrack.BorderSizePixel = 0
			barTrack.Parent = hitArea
			makeCorner(barTrack, 3)

			local ratio0 = math.clamp((currentVal - minVal) / (maxVal - minVal), 0, 1)
			local barFill = Instance.new("Frame")
			barFill.Active = false
			barFill.Size = UDim2.fromScale(ratio0, 1)
			barFill.BackgroundColor3 = THEME.Accent
			barFill.BorderSizePixel = 0
			barFill.Parent = barTrack
			makeCorner(barFill, 3)
			makeGradient(
				barFill,
				ColorSequence.new({
					ColorSequenceKeypoint.new(0, THEME.AccentDark),
					ColorSequenceKeypoint.new(0.65, THEME.Accent),
					ColorSequenceKeypoint.new(1, THEME.AccentFrost),
				}),
				0
			)

			local dot = Instance.new("Frame")
			dot.Active = false
			dot.AnchorPoint = Vector2.new(0.5, 0.5)
			dot.Position = UDim2.fromScale(ratio0, 0.5)
			dot.Size = UDim2.fromOffset(16, 16)
			dot.BackgroundColor3 = THEME.Knob
			dot.BorderSizePixel = 0
			dot.Parent = barTrack
			makeCorner(dot, 8)
			makeStroke(dot, THEME.Accent, 2, 0.1)

			local function renderVal()
				local r = math.clamp((currentVal - minVal) / (maxVal - minVal), 0, 1)
				barFill.Size = UDim2.fromScale(r, 1)
				dot.Position = UDim2.fromScale(r, 0.5)
				valLabel.Text = formatNumber(currentVal, inc, sldCfg.Suffix)
			end

			local handle = {}
			function handle:Set(newVal: number, skipCallback: boolean?)
				local nextVal = roundToStep(newVal, minVal, maxVal, inc)
				if nextVal == currentVal then
					return
				end
				currentVal = nextVal
				renderVal()
				if not skipCallback and sldCfg.Callback then
					task.spawn(sldCfg.Callback, currentVal)
				end
			end

			function handle:Get(): number
				return currentVal
			end

			local slideInput: InputObject? = nil
			local function applyFromInputX(posX: number)
				local width = barTrack.AbsoluteSize.X
				if width <= 0 then
					return
				end
				local alpha = math.clamp((posX - barTrack.AbsolutePosition.X) / width, 0, 1)
				local rawVal = minVal + (maxVal - minVal) * alpha
				handle:Set(rawVal, false)
			end

			track(hitArea.InputBegan:Connect(function(input: InputObject)
				if os.clock() < syntheticClickBlockedUntil then
					return
				end
				if not slideInput and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
					slideInput = input
					setScrollLock(true)
					applyFromInputX(input.Position.X)
				end
			end))

			track(UserInputService.InputChanged:Connect(function(input: InputObject)
				if not slideInput then
					return
				end
				if slideInput.UserInputType == Enum.UserInputType.MouseButton1 and not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
					slideInput = nil
					setScrollLock(false)
					return
				end
				local isMatch = (slideInput.UserInputType == Enum.UserInputType.Touch and input == slideInput)
					or (slideInput.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseMovement)
				if isMatch then
					applyFromInputX(input.Position.X)
				end
			end))

			track(UserInputService.InputEnded:Connect(function(input: InputObject)
				if not slideInput then
					return
				end
				if input == slideInput or (slideInput.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseButton1) then
					slideInput = nil
					setScrollLock(false)
				end
			end))

			track(UserInputService.WindowFocusReleased:Connect(function()
				if slideInput then
					slideInput = nil
					setScrollLock(false)
				end
			end))

			return handle
		end

		function Tab:CreateDropdown(drpCfg: {
			Name: string,
			Options: { string },
			CurrentOption: string?,
			CurrentOptions: { string }?,
			MultiSelect: boolean?,
			AllowEmpty: boolean?,
			SearchPlaceholder: string?,
			Callback: ((any, any?) -> ())?,
		})
			local options = drpCfg.Options
			local isMulti = drpCfg.MultiSelect == true
			local allowEmpty = isMulti and drpCfg.AllowEmpty == true
			local selected = ((allowEmpty) and ("") or ((drpCfg.CurrentOption or options[1] or "")))
			local selectedMap: { [string]: boolean } = {}
			local selectedOrder: { string } = {}

			local function isAllStyleOption(optName: string): boolean
				local upper = string.upper(optName)
				return upper == "ALL"
					or string.find(upper, "[ALL]", 1, true) ~= nil
					or string.find(upper, "[ALL_READY]", 1, true) ~= nil
					or optName == "All Hostile Mobs"
			end

			local function removeFromSelectedOrder(optName: string)
				for idx = #selectedOrder, 1, -1 do
					if selectedOrder[idx] == optName then
						table.remove(selectedOrder, idx)
					end
				end
			end

			local function ensureNonEmptySelection()
				local cleanOrder: { string } = {}
				local seenInOrder: { [string]: boolean } = {}
				for _, optName in ipairs(selectedOrder) do
					if selectedMap[optName] and not seenInOrder[optName] then
						seenInOrder[optName] = true
						table.insert(cleanOrder, optName)
					end
				end
				for _, optName in ipairs(options) do
					if selectedMap[optName] and not seenInOrder[optName] then
						seenInOrder[optName] = true
						table.insert(cleanOrder, optName)
					end
				end
				table.clear(selectedOrder)
				for _, optName in ipairs(cleanOrder) do
					table.insert(selectedOrder, optName)
				end
				if not allowEmpty and #selectedOrder == 0 and options[1] then
					selectedMap[options[1]] = true
					table.insert(selectedOrder, options[1])
				end
				selected = selectedOrder[1] or ""
			end

			if isMulti then
				if type(drpCfg.CurrentOptions) == "table" and #drpCfg.CurrentOptions > 0 then
					for _, optName in ipairs(drpCfg.CurrentOptions) do
						if not selectedMap[optName] then
							selectedMap[optName] = true
							table.insert(selectedOrder, optName)
						end
					end
				elseif not allowEmpty and selected ~= "" then
					selectedMap[selected] = true
					table.insert(selectedOrder, selected)
				elseif not allowEmpty and options[1] then
					selectedMap[options[1]] = true
					table.insert(selectedOrder, options[1])
				end
				ensureNonEmptySelection()
			end

			local open = false

			local wrapper = Instance.new("Frame")
			wrapper.Active = false
			wrapper.ClipsDescendants = true
			wrapper.Size = UDim2.new(1, 0, 0, 0)
			wrapper.AutomaticSize = Enum.AutomaticSize.Y
			wrapper.LayoutOrder = nextOrder()
			wrapper.BackgroundColor3 = THEME.CardBg
			wrapper.BorderSizePixel = 0
			wrapper.Parent = page
			makeCorner(wrapper, 10)
			local wrapStroke = makeStroke(wrapper, THEME.StrokeMuted, 1, 0.28)

			local wrapLayout = Instance.new("UIListLayout")
			wrapLayout.SortOrder = Enum.SortOrder.LayoutOrder
			wrapLayout.Padding = UDim.new(0, 0)
			wrapLayout.Parent = wrapper

			local headerBtn = Instance.new("TextButton")
			headerBtn.LayoutOrder = 1
			headerBtn.Size = UDim2.new(1, 0, 0, 42)
			headerBtn.BackgroundTransparency = 1
			headerBtn.Text = ""
			headerBtn.AutoButtonColor = false
			headerBtn.Parent = wrapper

			local titleLbl = Instance.new("TextLabel")
			titleLbl.Active = false
			titleLbl.BackgroundTransparency = 1
			titleLbl.Position = UDim2.fromOffset(14, 0)
			titleLbl.Size = UDim2.new(0.46, -14, 1, 0)
			titleLbl.Font = Enum.Font.GothamSemibold
			titleLbl.Text = drpCfg.Name
			titleLbl.TextColor3 = THEME.Text
			titleLbl.TextSize = 13
			titleLbl.TextXAlignment = Enum.TextXAlignment.Left
			titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
			titleLbl.Parent = headerBtn

			-- Frosted selection badge pill
			local selBadge = Instance.new("Frame")
			selBadge.Active = false
			selBadge.AnchorPoint = Vector2.new(1, 0.5)
			selBadge.Position = UDim2.new(1, -30, 0.5, 0)
			selBadge.Size = UDim2.new(0.52, -26, 0, 24)
			selBadge.BackgroundColor3 = THEME.ControlBg
			selBadge.BorderSizePixel = 0
			selBadge.Parent = headerBtn
			makeCorner(selBadge, 6)
			local selBadgeStroke = makeStroke(selBadge, THEME.Accent, 1, 0.62)

			local selectedLbl = Instance.new("TextLabel")
			selectedLbl.Active = false
			selectedLbl.BackgroundTransparency = 1
			selectedLbl.Position = UDim2.fromOffset(8, 0)
			selectedLbl.Size = UDim2.new(1, -16, 1, 0)
			selectedLbl.Font = Enum.Font.GothamBold
			selectedLbl.Text = selected
			selectedLbl.TextColor3 = THEME.AccentLight
			selectedLbl.TextSize = 11
			selectedLbl.TextXAlignment = Enum.TextXAlignment.Right
			selectedLbl.TextTruncate = Enum.TextTruncate.AtEnd
			selectedLbl.Parent = selBadge

			local arrowLbl = Instance.new("TextLabel")
			arrowLbl.Active = false
			arrowLbl.BackgroundTransparency = 1
			arrowLbl.AnchorPoint = Vector2.new(1, 0.5)
			arrowLbl.Position = UDim2.new(1, -10, 0.5, 0)
			arrowLbl.Size = UDim2.fromOffset(16, 16)
			arrowLbl.Font = Enum.Font.GothamBold
			arrowLbl.Text = "▼"
			arrowLbl.TextColor3 = THEME.SubText
			arrowLbl.TextSize = 10
			arrowLbl.Parent = headerBtn

			if not isTouchOnly then
				track(headerBtn.MouseEnter:Connect(function()
					if not open then
						tween(wrapper, TWEEN_FAST, { BackgroundColor3 = THEME.CardHover })
					end
				end))
				track(headerBtn.MouseLeave:Connect(function()
					if not open then
						tween(wrapper, TWEEN_FAST, { BackgroundColor3 = THEME.CardBg })
					end
				end))
			end

			local optionsFrame = Instance.new("Frame")
			optionsFrame.Active = false
			optionsFrame.LayoutOrder = 2
			optionsFrame.Size = UDim2.new(1, 0, 0, 0)
			optionsFrame.AutomaticSize = Enum.AutomaticSize.Y
			optionsFrame.BackgroundTransparency = 1
			optionsFrame.Visible = false
			optionsFrame.Parent = wrapper
			makePadding(optionsFrame, 2, 10, 10, 10)

			local optContainerLayout = Instance.new("UIListLayout")
			optContainerLayout.SortOrder = Enum.SortOrder.LayoutOrder
			optContainerLayout.Padding = UDim.new(0, 6)
			optContainerLayout.Parent = optionsFrame

			local dropDivider = Instance.new("Frame")
			dropDivider.Active = false
			dropDivider.LayoutOrder = 0
			dropDivider.Size = UDim2.new(1, 0, 0, 1)
			dropDivider.BackgroundColor3 = THEME.StrokeMuted
			dropDivider.BackgroundTransparency = 0.35
			dropDivider.BorderSizePixel = 0
			dropDivider.Parent = optionsFrame

			local searchBox: TextBox? = nil
			if #options > 5 then
				local sb = Instance.new("TextBox")
				sb.LayoutOrder = 1
				sb.Size = UDim2.new(1, 0, 0, 30)
				sb.BackgroundColor3 = THEME.InputBg
				sb.BorderSizePixel = 0
				sb.ClearTextOnFocus = false
				sb.Font = Enum.Font.Gotham
				sb.PlaceholderText = drpCfg.SearchPlaceholder or (((isMulti) and ("Search options (tap to toggle)...") or ("Search options...")))
				sb.PlaceholderColor3 = THEME.MutedText
				sb.Text = ""
				sb.TextColor3 = THEME.Text
				sb.TextSize = 12
				sb.TextXAlignment = Enum.TextXAlignment.Left
				sb.Parent = optionsFrame
				makeCorner(sb, 7)
				makeStroke(sb, THEME.StrokeMuted, 1, 0.25)
				makePadding(sb, 0, 0, 10, 10)
				searchBox = sb
			end

			local optScroll = Instance.new("ScrollingFrame")
			optScroll.Active = true
			optScroll.LayoutOrder = 2
			optScroll.Size = UDim2.new(1, 0, 0, math.min(math.max(#options, 1) * 33, 168))
			optScroll.BackgroundTransparency = 1
			optScroll.BorderSizePixel = 0
			optScroll.ScrollBarThickness = 3
			optScroll.ScrollBarImageColor3 = THEME.AccentLight
			optScroll.ScrollBarImageTransparency = 0.4
			optScroll.ScrollingDirection = Enum.ScrollingDirection.Y
			optScroll.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
			optScroll.CanvasSize = UDim2.new()
			optScroll.AutomaticCanvasSize = Enum.AutomaticSize.None
			optScroll.Parent = optionsFrame
			watchScroller(optScroll)

			local optLayout = Instance.new("UIListLayout")
			optLayout.SortOrder = Enum.SortOrder.LayoutOrder
			optLayout.Padding = UDim.new(0, 4)
			optLayout.Parent = optScroll

			local function syncOptCanvas()
				optScroll.CanvasSize = UDim2.fromOffset(0, math.ceil(optLayout.AbsoluteContentSize.Y) + 6)
			end
			track(optLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(syncOptCanvas))

			-- Keep outer page scroll smooth: pause outer scroll ONLY while pointer hovers inside open optScroll
			local optHoverLocked = false
			local function releaseOptHoverLock()
				if optHoverLocked then
					optHoverLocked = false
					setScrollLock(false)
				end
			end
			if not isTouchOnly then
				track(optScroll.MouseEnter:Connect(function()
					if open and not optHoverLocked and optScroll.CanvasSize.Y.Offset > optScroll.AbsoluteWindowSize.Y then
						optHoverLocked = true
						setScrollLock(true)
					end
				end))
				track(optScroll.MouseLeave:Connect(releaseOptHoverLock))
			end

			local optButtons: { [string]: TextButton } = {}
			local optStrokes: { [string]: UIStroke } = {}
			local lastStyledOption = ""

			local function formatMultiSummary(): string
				if #selectedOrder == 0 then
					return "None"
				elseif #selectedOrder == 1 then
					if isAllStyleOption(selectedOrder[1]) then
						return "ALL"
					end
					local cleanOne = (selectedOrder[1]:gsub("%s*%[.-%]$", ""))
					return "1 • " .. cleanOne
				end
				local shortNames: { string } = {}
				for i = 1, math.min(2, #selectedOrder) do
					local clean = (selectedOrder[i]:gsub("%s*%[.-%]$", ""))
					table.insert(shortNames, clean)
				end
				return ("%d • %s"):format(#selectedOrder, table.concat(shortNames, ", "))
			end

			local function refreshOptionVisuals()
				if isMulti then
					selectedLbl.Text = formatMultiSummary()
					local isEmpty = (#selectedOrder == 0 and allowEmpty)
					selectedLbl.TextColor3 = ((isEmpty) and (THEME.SubText) or (THEME.AccentLight))
					selBadgeStroke.Transparency = ((isEmpty) and (0.85) or (0.55))
					local orderIndex: { [string]: number } = {}
					for idx, optName in ipairs(selectedOrder) do
						orderIndex[optName] = idx
					end
					local multiCount = #selectedOrder
					for optName, optBtn in pairs(optButtons) do
						local on = selectedMap[optName] == true
						optBtn.BackgroundColor3 = ((on) and (THEME.AccentDeep) or (THEME.ControlBg))
						optBtn.TextColor3 = ((on) and (THEME.Text) or (THEME.SubText))
						if optStrokes[optName] then
							optStrokes[optName].Color = ((on) and (THEME.Accent) or (THEME.StrokeMuted))
							optStrokes[optName].Transparency = ((on) and (0.35) or (0.65))
						end
						if on then
							local pos = orderIndex[optName]
							local prefix = ((multiCount > 1 and pos) and (("[%d] "):format(pos)) or ("[+] "))
							optBtn.Text = prefix .. optName
						else
							optBtn.Text = "[ ] " .. optName
						end
					end
				else
					selectedLbl.Text = selected
					if lastStyledOption ~= "" and optButtons[lastStyledOption] then
						optButtons[lastStyledOption].BackgroundColor3 = THEME.ControlBg
						optButtons[lastStyledOption].TextColor3 = THEME.SubText
						if optStrokes[lastStyledOption] then
							optStrokes[lastStyledOption].Color = THEME.StrokeMuted
							optStrokes[lastStyledOption].Transparency = 0.65
						end
					end
					if optButtons[selected] then
						optButtons[selected].BackgroundColor3 = THEME.AccentDeep
						optButtons[selected].TextColor3 = THEME.Text
						if optStrokes[selected] then
							optStrokes[selected].Color = THEME.Accent
							optStrokes[selected].Transparency = 0.35
						end
						lastStyledOption = selected
					else
						lastStyledOption = ""
					end
				end
			end

			local function copySelectedOrder(): { string }
				local out: { string } = {}
				for _, v in ipairs(selectedOrder) do
					table.insert(out, v)
				end
				return out
			end

			local function resolveOptionKey(rawName: string): string?
				if optButtons[rawName] then
					return rawName
				end
				if string.upper(rawName) == "ALL" then
					for _, optName in ipairs(options) do
						if isAllStyleOption(optName) then
							return optName
						end
					end
				end
				local suffix = "[" .. rawName .. "]"
				for _, optName in ipairs(options) do
					if string.find(optName, suffix, 1, true) ~= nil then
						return optName
					end
				end
				return nil
			end

			local handle = {}
			function handle:Set(optionOrList: any, skipCallback: boolean?)
				if isMulti then
					table.clear(selectedMap)
					table.clear(selectedOrder)
					if type(optionOrList) == "table" then
						for _, optName in ipairs(optionOrList) do
							if type(optName) == "string" then
								local key = resolveOptionKey(optName)
								if key and not selectedMap[key] then
									selectedMap[key] = true
									table.insert(selectedOrder, key)
								end
							end
						end
					elseif type(optionOrList) == "string" and optionOrList ~= "" then
						local key = resolveOptionKey(optionOrList)
						if key then
							selectedMap[key] = true
							table.insert(selectedOrder, key)
						end
					end
					ensureNonEmptySelection()
					refreshOptionVisuals()
					if not skipCallback and drpCfg.Callback then
						task.spawn(drpCfg.Callback, copySelectedOrder(), selected)
					end
				else
					local rawOpt = tostring(optionOrList or "")
					local option = resolveOptionKey(rawOpt) or rawOpt
					if selected == option then
						return
					end
					selected = option
					refreshOptionVisuals()
					if not skipCallback and drpCfg.Callback then
						task.spawn(drpCfg.Callback, selected)
					end
				end
			end

			function handle:Get(): any
				if isMulti then
					return copySelectedOrder()
				end
				return selected
			end

			function handle:GetList(): { string }
				if isMulti then
					return copySelectedOrder()
				end
				return (selected ~= "") and { selected } or {}
			end

			local function setDropdownOpen(shouldOpen: boolean)
				if open == shouldOpen then
					return
				end
				if shouldOpen and activeDropdownClose then
					activeDropdownClose()
				end
				local prevCanvasY = page.CanvasPosition.Y
				open = shouldOpen
				optionsFrame.Visible = open
				arrowLbl.Text = ((open) and ("▲") or ("▼"))
				tween(wrapper, TWEEN_FAST, { BackgroundColor3 = ((open) and (THEME.CardActive) or (THEME.CardBg ))})
				tween(wrapStroke, TWEEN_FAST, {
					Color = ((open) and (THEME.Accent) or (THEME.StrokeMuted)),
					Transparency = ((open) and (0.38) or (0.28)),
				})
				if open then
					syncOptCanvas()
					activeDropdownClose = function()
						if open then
							setDropdownOpen(false)
						end
					end
				else
					releaseOptHoverLock()
					if activeDropdownClose then
						activeDropdownClose = nil
					end
				end
				task.defer(function()
					if open then
						syncOptCanvas()
					end
					syncPageCanvas()
					if page.Parent then
						local maxCanvasY = math.max(0, page.AbsoluteCanvasSize.Y - page.AbsoluteSize.Y)
						page.CanvasPosition = Vector2.new(0, math.clamp(prevCanvasY, 0, maxCanvasY))
					end
				end)
			end

			local function buildOptionButton(i: number, optName: string)
				local optBtn = Instance.new("TextButton")
				optBtn.LayoutOrder = i
				optBtn.Size = UDim2.new(1, -6, 0, 29)
				optBtn.BackgroundColor3 = THEME.ControlBg
				optBtn.BorderSizePixel = 0
				optBtn.Font = Enum.Font.GothamMedium
				optBtn.Text = optName
				optBtn.TextSize = 12
				optBtn.TextColor3 = THEME.SubText
				optBtn.TextXAlignment = ((isMulti) and (Enum.TextXAlignment.Left) or (Enum.TextXAlignment.Center))
				optBtn.TextTruncate = Enum.TextTruncate.AtEnd
				optBtn.AutoButtonColor = false
				optBtn.Parent = optScroll
				makeCorner(optBtn, 7)
				optStrokes[optName] = makeStroke(optBtn, THEME.StrokeMuted, 1, 0.65)
				if isMulti then
					makePadding(optBtn, 0, 0, 10, 8)
				end

				optButtons[optName] = optBtn

				bindScrollSafeTap(optBtn, { optScroll, page }, function()
					if isMulti then
						local clickedAll = isAllStyleOption(optName)
						if clickedAll then
							table.clear(selectedMap)
							table.clear(selectedOrder)
							selectedMap[optName] = true
							table.insert(selectedOrder, optName)
						else
							for k in pairs(selectedMap) do
								if isAllStyleOption(k) then
									selectedMap[k] = nil
									removeFromSelectedOrder(k)
								end
							end
							if selectedMap[optName] then
								selectedMap[optName] = nil
								removeFromSelectedOrder(optName)
							else
								selectedMap[optName] = true
								table.insert(selectedOrder, optName)
							end
						end
						ensureNonEmptySelection()
						refreshOptionVisuals()
						if drpCfg.Callback then
							task.spawn(drpCfg.Callback, copySelectedOrder(), selected)
						end
					else
						handle:Set(optName, false)
						setDropdownOpen(false)
					end
				end)
			end

			local function populateOptions(optList: { string })
				for _, btnInst in pairs(optButtons) do
					btnInst:Destroy()
				end
				table.clear(optButtons)
				table.clear(optStrokes)
				options = optList
				for i, optName in ipairs(options) do
					buildOptionButton(i, optName)
				end
				if searchBox and searchBox.Text ~= "" then
					local q = string.lower(searchBox.Text)
					for optName, optBtn in pairs(optButtons) do
						optBtn.Visible = (string.find(string.lower(optName), q, 1, true) ~= nil)
					end
				end
				optScroll.Size = UDim2.new(1, 0, 0, math.min(math.max(#options, 1) * 33, 168))
				task.defer(syncOptCanvas)
			end

			function handle:Refresh(newOptions: { string }, preserveSelection: boolean?)
				local kept: { string } = {}
				if preserveSelection then
					if isMulti then
						local validSet: { [string]: boolean } = {}
						for _, n in ipairs(newOptions) do
							validSet[n] = true
						end
						for _, cur in ipairs(selectedOrder) do
							if validSet[cur] then
								table.insert(kept, cur)
							end
						end
					elseif selected ~= "" and table.find(newOptions, selected) then
						kept[1] = selected
					end
				end
				populateOptions(newOptions)
				if isMulti then
					table.clear(selectedMap)
					table.clear(selectedOrder)
					for _, k in ipairs(kept) do
						selectedMap[k] = true
						table.insert(selectedOrder, k)
					end
					ensureNonEmptySelection()
				else
					selected = kept[1] or (((allowEmpty) and ("") or ((options[1] or ""))))
				end
				refreshOptionVisuals()
				if drpCfg.Callback then
					if isMulti then
						task.spawn(drpCfg.Callback, copySelectedOrder(), selected)
					else
						task.spawn(drpCfg.Callback, selected)
					end
				end
			end

			populateOptions(options)

			if isMulti then
				local actionBar = Instance.new("Frame")
				actionBar.Active = false
				actionBar.LayoutOrder = 3
				actionBar.Size = UDim2.new(1, 0, 0, 28)
				actionBar.BackgroundTransparency = 1
				actionBar.Parent = optionsFrame

				local clearBtn = Instance.new("TextButton")
				clearBtn.Size = UDim2.new(0.48, -3, 1, 0)
				clearBtn.Position = UDim2.fromOffset(0, 0)
				clearBtn.BackgroundColor3 = THEME.InputBg
				clearBtn.BorderSizePixel = 0
				clearBtn.Font = Enum.Font.GothamBold
				clearBtn.Text = ((allowEmpty) and ("Clear All") or ("Reset ALL"))
				clearBtn.TextColor3 = THEME.SubText
				clearBtn.TextSize = 11
				clearBtn.AutoButtonColor = false
				clearBtn.Parent = actionBar
				makeCorner(clearBtn, 7)
				makeStroke(clearBtn, THEME.StrokeMuted, 1, 0.35)

				local doneBtn = Instance.new("TextButton")
				doneBtn.Size = UDim2.new(0.52, -3, 1, 0)
				doneBtn.Position = UDim2.new(0.48, 3, 0, 0)
				doneBtn.BackgroundColor3 = THEME.AccentDark
				doneBtn.BorderSizePixel = 0
				doneBtn.Font = Enum.Font.GothamBold
				doneBtn.Text = "Done"
				doneBtn.TextColor3 = THEME.Text
				doneBtn.TextSize = 11
				doneBtn.AutoButtonColor = false
				doneBtn.Parent = actionBar
				makeCorner(doneBtn, 7)
				makeGradient(
					doneBtn,
					ColorSequence.new({
						ColorSequenceKeypoint.new(0, THEME.AccentDark),
						ColorSequenceKeypoint.new(1, THEME.Accent),
					}),
					0
				)

				bindScrollSafeTap(clearBtn, { page }, function()
					table.clear(selectedMap)
					table.clear(selectedOrder)
					if not allowEmpty and options[1] then
						selectedMap[options[1]] = true
						table.insert(selectedOrder, options[1])
					end
					ensureNonEmptySelection()
					refreshOptionVisuals()
					if drpCfg.Callback then
						task.spawn(drpCfg.Callback, copySelectedOrder(), selected)
					end
				end)

				bindScrollSafeTap(doneBtn, { page }, function()
					setDropdownOpen(false)
				end)
			end

			if searchBox then
				track(searchBox:GetPropertyChangedSignal("Text"):Connect(function()
					local q = string.lower(searchBox.Text)
					for optName, optBtn in pairs(optButtons) do
						optBtn.Visible = (q == "" or string.find(string.lower(optName), q, 1, true) ~= nil)
					end
					optScroll.CanvasPosition = Vector2.zero
					task.defer(syncOptCanvas)
				end))
			end

			refreshOptionVisuals()

			bindScrollSafeTap(headerBtn, { page }, function()
				setDropdownOpen(not open)
			end)

			return handle
		end

		return Tab
	end

	return Window
end

return ZeroSnowUILib
end)()

-- === MODULE: MaterialModule ===
local Material = (function()
--[[
	MaterialModule
	Auto scan, ESP/guide beam visualization, and Instant Teleport + Anti-Hang Auto Loot for Materials in PortalG.
	Uses CollectionService("ResourceNode"), GameData.Items, Biome attributes, and ProximityPrompt.
	Includes Fly / Walk fallbacks, GroundGuard/PromptUI anti-lock guards, and self-healing recovery.
	Compatible with Roblox Studio, DeltaX Mobile, and weak PC executors.
]]

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local LocalPlayer = Players.LocalPlayer
while not LocalPlayer do
	Players:GetPropertyChangedSignal("LocalPlayer"):Wait()
	LocalPlayer = Players.LocalPlayer
end

local Material = {}

local maxHighlights = 10
local visualInterval = 0.32
local lowEndMode = false

local COLOR_WHITE = Color3.new(1, 1, 1)
local COLOR_BLACK = Color3.new(0, 0, 0)

local sharedDownParams = RaycastParams.new()
sharedDownParams.FilterType = Enum.RaycastFilterType.Include
sharedDownParams.RespectCanCollide = true

local sharedHouseParams = RaycastParams.new()
sharedHouseParams.FilterType = Enum.RaycastFilterType.Include
sharedHouseParams.RespectCanCollide = true

local sharedFloorParams = RaycastParams.new()
sharedFloorParams.FilterType = Enum.RaycastFilterType.Exclude
sharedFloorParams.RespectCanCollide = true

function Material:SetLowEndMode(enabled: boolean)
	lowEndMode = enabled == true
	if lowEndMode then
		maxHighlights = 4
		visualInterval = 0.60
	else
		maxHighlights = 10
		visualInterval = 0.32
	end
end

local WILD_BIOMES = {
	MagmaShard = "volcano",
	FrostGem = "snow",
	DeepQuartz = "caves",
}

local BIOME_LABELS = {
	volcano = "Volcanic Lands",
	snow = "Snow Mountains",
	caves = "Red Canyons / Caves",
}

local config = {
	ScanEsp = false,
	ShowBeam = false,
	AutoCollect = false,
	AutoCrossPlanet = false,
	TravelMethod = "SmartAuto", -- "SmartAuto" | "BypassOnly" | "PortalGunOnly"
	SelectedItem = "ALL",
	SelectedItems = { ALL = true } :: { [string]: boolean },
	SelectedItemList = { "ALL" } :: { string },
	MaxDistance = 15000,
	MoveMode = "Teleport", -- "Teleport" | "FlyNoclip" | "FlySolid" | "Walk"
	FlySpeed = 90,
	LootDelay = 0.04,
	SelectedWorld = "Moon",
	SelectedWorlds = { "Moon" } :: { string },
	WorldCycleIdx = 1,
	ItemCycleIdx = 1,
}

local function isItemSelected(itemId: string): boolean
	return config.SelectedItems["ALL"] == true or config.SelectedItems[itemId] == true
end

local DIM_TO_PORTAL_CODE: { [string]: string } = {
	C137 = "C137",
	Ex01 = "EX01",
	Citadel = "CITADEL",
	Wasteland = "WASTELAND",
	["35C"] = "35C",
	J197 = "J197",
	Prime = "PRIME",
	PurgePlanet = "PURGEPLANET",
	Valhalla = "VALHALLA",
	PrimeLair = "PRIMELAIR",
	EvilMorty = "EVILMORTY",
	FedHQ = "FEDHQ",
	UnityPlanet = "UNITY",
	Worldender = "WORLDENDER",
	Microverse = "MICROVERSE",
	Miniverse = "MINIVERSE",
	Teenyverse = "TEENYVERSE",
}

local EARTH_ITEMS: { [string]: boolean } = {
	Scrap = true,
	Electronics = true,
	BottledWater = true,
	Beer = true,
	MagmaShard = true,
	FrostGem = true,
	DeepQuartz = true,
}

local cachedGameData = nil
local gameDataChecked = false
local gameDataLastCheck = 0
local destroyed = false
local collectedCount = 0

local visualFolder = nil
local nodeVisuals = {}
local biomeVisual = nil
local beamObj = nil
local beamA0 = nil
local beamA1 = nil
local beamTargetPart = nil

local renderConn = nil
local noclipConn = nil
local charAddedConn: RBXScriptConnection? = nil
local flyActive = false
local savedCollide = {}
local autoLoopToken = 0
local autoWatchdogToken = 0
local autoLoopRunning = false
local lastLoopHeartbeat = 0
local lastLootSuccessClock = 0
local lastProgressClock = 0
local stallRecoveryCount = 0
local lastPruneClock = 0
local lastNearbyMatchCount = 0
local skippedNodes: { [Instance]: number } = {}
local nodeFailCounts: { [Instance]: number } = {}
local nodeFailAt: { [Instance]: number } = {}
local activeHeldPrompt: ProximityPrompt? = nil
local consecutiveLootFails = 0
local holdNeedsRealHold = false
local holdFailStreak = 0
local lootAnchoredSelf = false
local bagCacheRaw = ""
local bagCacheTbl: { [string]: number } = {}
local sharedLootParams = RaycastParams.new()
sharedLootParams.FilterType = Enum.RaycastFilterType.Exclude
sharedLootParams.RespectCanCollide = true
sharedLootParams.IgnoreWater = true

local lastCollectMsg = "Disabled"
local lastSummaryText = "Scanner is off"
local notifyCallback = nil
local beforeTeleportCallback = nil
local teleportInProgress = false
local teleportInProgressSince = 0
local lastHomeMsg = "Ready"
local savedReturnCFrame: CFrame? = nil
local savedReturnDim: any = nil
local cachedGarageSpot: Vector3? = nil
local cachedGarageLook: Vector3? = nil
local cachedHomeOrigin: Vector3? = nil
local missionSafeFilter = false
local teleportForceToken = 0
local worldInfoChecked = false
local cachedWorldInfo: any = nil
local nodeInfoCache: { [Instance]: { anchorPart: BasePart?, prompt: ProximityPrompt?, isAttach: boolean?, attachObj: Attachment?, cachedAt: number? } } = {}
local charPartsCache: { BasePart } = {}
local charCachedRef: Model? = nil
local cachedOffAvail = 0
local cachedOffClock = 0
local elapsedAcc = 0
local lastTravelAttemptClock = 0
local exploreStepIdx = 0

local function acquireTeleportLock()
	teleportInProgress = true
	teleportInProgressSince = os.clock()
end

local function releaseTeleportLock()
	teleportInProgress = false
	teleportInProgressSince = 0
end

local function isTeleportLockActive(): boolean
	if not teleportInProgress then
		return false
	end
	if teleportInProgressSince > 0 and (os.clock() - teleportInProgressSince) > 16.0 then
		teleportInProgress = false
		teleportInProgressSince = 0
		return false
	end
	return true
end

local function isNowHomeDim(): boolean
	local homeDim = tostring(LocalPlayer:GetAttribute("HomeDimension") or "C137")
	local d = tostring(LocalPlayer:GetAttribute("CurrentDimension") or "")
	local orb = LocalPlayer:GetAttribute("InOrbit") == true
	return not orb and (d == "" or d == homeDim or d == "C137")
end

local function safeRequestStreamAround(pos: Vector3, serverTimeout: number?, hardCapSec: number?, shouldContinue: (() -> boolean)?): boolean
	if destroyed then
		return false
	end
	local done = false
	task.spawn(function()
		pcall(function()
			LocalPlayer:RequestStreamAroundAsync(pos, serverTimeout or 1.5)
		end)
		done = true
	end)
	local cap = math.clamp(hardCapSec or 0.65, 0.08, 3.0)
	local deadline = os.clock() + cap
	while not done and os.clock() < deadline and not destroyed do
		if shouldContinue and not shouldContinue() then
			return false
		end
		lastLoopHeartbeat = os.clock()
		task.wait(0.03)
	end
	return done
end

local function getWorldInfo(): any
	if not worldInfoChecked then
		worldInfoChecked = true
		local mod = ReplicatedStorage:FindFirstChild("WorldInfo")
		if mod and mod:IsA("ModuleScript") then
			local ok, wi = pcall(require, mod)
			if ok and type(wi) == "table" then
				cachedWorldInfo = wi
			end
		end
	end
	return cachedWorldInfo
end

local function safeInvokeServer(rf: Instance?, timeoutSec: number, ...): (boolean, any, any)
	if not rf or not rf:IsA("RemoteFunction") then
		return false, nil, "RemoteFunction missing"
	end
	local args = table.pack(...)
	local done = false
	local okCall = false
	local r1: any = nil
	local r2: any = nil
	task.spawn(function()
		okCall, r1, r2 = pcall(function()
			return (rf :: RemoteFunction):InvokeServer(table.unpack(args, 1, args.n))
		end)
		done = true
	end)
	local deadline = os.clock() + (timeoutSec or 1.8)
	while not done and os.clock() < deadline and not destroyed do
		task.wait(0.03)
	end
	if not done then
		return false, nil, "Remote timeout"
	end
	return okCall, r1, r2
end

local function isPositionSafeForDimension(pos: Vector3, allowSpace: boolean?): (boolean, string?)
	local wi = getWorldInfo()
	local curDim = LocalPlayer:GetAttribute("CurrentDimension")
	if wi and curDim and not allowSpace then
		local okAlt, alt = pcall(wi.altitude, curDim, pos)
		if okAlt and type(alt) == "number" then
			if alt > 1150 then
				return false, "Unsafe altitude (Space zone)"
			end
			if alt < -1050 then
				return false, "Unsafe altitude (Void depth)"
			end
		end
	elseif pos.Y < -20500 then
		return false, "Unsafe Void depth"
	end

	local dimBounds = ReplicatedStorage:FindFirstChild("DimensionBounds")
	if dimBounds and curDim ~= nil then
		local key = tostring(curDim):gsub("[^%w_]", "_"):sub(1, 88)
		local c = dimBounds:GetAttribute(key .. "_C")
		local h = dimBounds:GetAttribute(key .. "_H")
		if typeof(c) == "Vector3" and typeof(h) == "Vector3" then
			if math.abs(pos.X - c.X) > h.X + 450 or math.abs(pos.Z - c.Z) > h.Z + 450 then
				return false, "Outside dimension bounds"
			end
		end
	elseif curDim ~= nil then
		local proc = workspace:FindFirstChild("Proc_" .. tostring(curDim))
		if proc then
			local zc = proc:GetAttribute("ZoneCenter")
			local zh = proc:GetAttribute("ZoneHalf")
			if typeof(zc) == "Vector3" and typeof(zh) == "Vector3" then
				if math.abs(pos.X - zc.X) > zh.X + 450 or math.abs(pos.Z - zc.Z) > zh.Z + 450 then
					return false, "Outside world zone"
				end
			end
		end
	end

	return true, nil
end

function Material:GetDimensionAltitude(pos: Vector3): number?
	local wi = getWorldInfo()
	local curDim = LocalPlayer:GetAttribute("CurrentDimension")
	if wi and curDim then
		local okAlt, alt = pcall(wi.altitude, curDim, pos)
		if okAlt and type(alt) == "number" then
			return alt
		end
	end
	return nil
end

local function resolveFirePromptFn()
	local okEnv, genv = pcall(function()
		return getgenv and getgenv()
	end)
	if okEnv and type(genv) == "table" and type(genv.fireproximityprompt) == "function" then
		return genv.fireproximityprompt
	end
	local rawFn = rawget(_G, "fireproximityprompt")
	if type(rawFn) == "function" then
		return rawFn
	end
	local okDirect, direct = pcall(function()
		return typeof(fireproximityprompt) == "function" and fireproximityprompt or nil
	end)
	if okDirect and type(direct) == "function" then
		return direct
	end
	return nil
end

local function sendNotice(title: string, msg: string, color: Color3?)
	if notifyCallback then
		notifyCallback(title, msg, color)
	end
end

function Material:SetNotifyCallback(cb: (string, string, Color3?) -> ())
	notifyCallback = cb
end

function Material:SetBeforeTeleportCallback(cb: () -> ())
	beforeTeleportCallback = cb
end

local function getGameData(): any
	if cachedGameData ~= nil then
		return cachedGameData
	end
	local now = os.clock()
	if not gameDataChecked then
		gameDataChecked = true
		gameDataLastCheck = now
		local mod = ReplicatedStorage:FindFirstChild("GameData") or ReplicatedStorage:WaitForChild("GameData", 1.5)
		if mod and mod:IsA("ModuleScript") then
			local ok, data = pcall(require, mod)
			if ok and type(data) == "table" then
				cachedGameData = data
			end
		end
	elseif (now - gameDataLastCheck) >= 5.0 then
		gameDataLastCheck = now
		local mod = ReplicatedStorage:FindFirstChild("GameData")
		if mod and mod:IsA("ModuleScript") then
			local ok, data = pcall(require, mod)
			if ok and type(data) == "table" then
				cachedGameData = data
			end
		end
	end
	return cachedGameData
end

local FALLBACK_ITEM_NAMES: { [string]: string } = {
	Scrap = "Scrap Metal",
	Electronics = "Electronic Parts",
	BottledWater = "Premium Bottled Water",
	Beer = "Beer",
	MagmaShard = "Magma Shard",
	FrostGem = "Frost Gem",
	DeepQuartz = "Deep Quartz",
	UnstableOrganicFluid = "Unstable Organic Fluid",
	PlutonicQuarks = "Plutonic Quarks",
	PureCesium = "Pure Cesium",
	GreenCrystals = "Green Crystals",
	Antimatter = "Antimatter",
	FroopyGoo = "Froopy Goo",
	ValhallaWood = "Valhalla Wood",
	ValhallaStone = "Valhalla Stone",
	KalaxianCrystal = "Kalaxian Crystal",
	GearParts = "Gear Parts",
	MoonRock = "Moon Rock",
	RedOre = "Red Ore",
	CryoIce = "Cryo Ice",
	SquanchSpores = "Squanch Spores",
	ToxicSludge = "Toxic Sludge",
	PlasmaGas = "Plasma Gas",
	Plumbus = "Plumbus",
	GazorpTech = "Gazorp Tech",
	PurgeCrystal = "Purge Crystal",
	SnakeVenom = "Snake Venom",
	PhoenixFeather = "Phoenix Feather",
	PlutoIce = "Pluto Ice",
	AlphaGlyph = "Alpha Glyph",
	GromflomChitin = "Gromflom Chitin",
	CromulonGem = "Cromulon Gem",
}

local itemMetaCache: { [string]: { name: string, color: Color3 } } = {}

local function getItemMeta(itemId: string): (string, Color3)
	local cached = itemMetaCache[itemId]
	if cached then
		return cached.name, cached.color
	end
	local gd = getGameData()
	local meta = gd and gd.Items and gd.Items[itemId]
	if type(meta) == "table" then
		local n = tostring(meta.name or FALLBACK_ITEM_NAMES[itemId] or itemId)
		local c = meta.color or Color3.fromRGB(56, 189, 248)
		itemMetaCache[itemId] = { name = n, color = c }
		return n, c
	end
	return FALLBACK_ITEM_NAMES[itemId] or itemId, Color3.fromRGB(56, 189, 248)
end

local function getRootPart(): BasePart?
	local char = LocalPlayer.Character
	if not char then
		return nil
	end
	local hrp = char:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		return hrp
	end
	return nil
end

local function pruneNodeCaches(forceAll: boolean?)
	local now = os.clock()
	lastPruneClock = now
	if forceAll then
		table.clear(nodeInfoCache)
		table.clear(skippedNodes)
		table.clear(nodeFailCounts)
		table.clear(nodeFailAt)
		return
	end
	for k, entry in pairs(nodeInfoCache) do
		local stale = (not k.Parent)
			or (not k:IsDescendantOf(workspace))
			or ((now - (entry.cachedAt or 0)) > 12.0)
			or (entry.prompt ~= nil and (not entry.prompt.Parent or not entry.prompt:IsDescendantOf(k)))
			or (entry.anchorPart ~= nil and not entry.anchorPart:IsDescendantOf(workspace))
		if stale then
			nodeInfoCache[k] = nil
		end
	end
	for k, exp in pairs(skippedNodes) do
		if (not k.Parent) or (not k:IsDescendantOf(workspace)) or exp <= now then
			skippedNodes[k] = nil
		end
	end
	for k in pairs(nodeFailCounts) do
		local failTs = nodeFailAt[k] or 0
		if (not k.Parent) or (not k:IsDescendantOf(workspace)) or (now - failTs) > 75.0 then
			nodeFailCounts[k] = nil
			nodeFailAt[k] = nil
		end
	end
end

local function resolveNodePartAndPrompt(node: Instance, bypassCache: boolean?): (BasePart?, ProximityPrompt?, Vector3?)
	local now = os.clock()
	if not bypassCache then
		local cached = nodeInfoCache[node]
		if cached then
			local p = cached.prompt
			local a = cached.anchorPart
			local age = now - (cached.cachedAt or 0)
			local promptStillFresh = (p ~= nil and p.Parent ~= nil and p:IsDescendantOf(node) and age < 10.0)
				or (p == nil and age < 0.35)
			if promptStillFresh and (a == nil or (a.Parent ~= nil and a:IsDescendantOf(workspace))) then
				if cached.isAttach and cached.attachObj and cached.attachObj.Parent then
					return a, p, cached.attachObj.WorldPosition
				elseif a then
					return a, p, a.Position
				end
			end
			nodeInfoCache[node] = nil
		end
	else
		nodeInfoCache[node] = nil
	end

	local validPrompt: ProximityPrompt? = nil
	local hp = node:FindFirstChild("HarvestPrompt", true)
	if hp and hp:IsA("ProximityPrompt") then
		validPrompt = hp
	end
	if not validPrompt or not validPrompt.Enabled then
		for _, desc in ipairs(node:GetDescendants()) do
			if desc:IsA("ProximityPrompt") then
				if desc.Enabled then
					validPrompt = desc
					break
				elseif not validPrompt then
					validPrompt = desc
				end
			end
		end
	end

	if node:IsA("BasePart") then
		nodeInfoCache[node] = { anchorPart = node, prompt = validPrompt, cachedAt = now }
		return node, validPrompt, node.Position
	end

	local anchor = node:FindFirstChild("HarvestAnchor", true)
	if anchor then
		if anchor:IsA("Attachment") and anchor.Parent and anchor.Parent:IsA("BasePart") then
			nodeInfoCache[node] = { anchorPart = anchor.Parent, prompt = validPrompt, isAttach = true, attachObj = anchor, cachedAt = now }
			return anchor.Parent, validPrompt, anchor.WorldPosition
		elseif anchor:IsA("BasePart") then
			nodeInfoCache[node] = { anchorPart = anchor, prompt = validPrompt, cachedAt = now }
			return anchor, validPrompt, anchor.Position
		end
	end

	if validPrompt and validPrompt.Parent then
		if validPrompt.Parent:IsA("Attachment") and validPrompt.Parent.Parent and validPrompt.Parent.Parent:IsA("BasePart") then
			local att = validPrompt.Parent
			nodeInfoCache[node] = { anchorPart = att.Parent, prompt = validPrompt, isAttach = true, attachObj = att, cachedAt = now }
			return att.Parent, validPrompt, att.WorldPosition
		elseif validPrompt.Parent:IsA("BasePart") then
			nodeInfoCache[node] = { anchorPart = validPrompt.Parent, prompt = validPrompt, cachedAt = now }
			return validPrompt.Parent, validPrompt, validPrompt.Parent.Position
		end
	end

	if node:IsA("Model") then
		local part = node.PrimaryPart or node:FindFirstChildWhichIsA("BasePart", true)
		if part then
			nodeInfoCache[node] = { anchorPart = part, prompt = validPrompt, cachedAt = now }
			return part, validPrompt, part.Position
		end
	end

	return nil, validPrompt, nil
end

local function findNearestBiomeTarget(biomeKey: string, originPos: Vector3): (Vector3?, number?)
	local curDim = tostring(LocalPlayer:GetAttribute("CurrentDimension") or "C137")
	local proc = workspace:FindFirstChild("Proc_" .. curDim)
	if not proc then
		return nil, nil
	end

	local bestPos: Vector3? = nil
	local bestDist: number? = nil

	for i = 1, 4 do
		local attr = proc:GetAttribute(("Biome_%s_%d"):format(biomeKey, i))
		if typeof(attr) ~= "Vector3" and i == 1 then
			attr = proc:GetAttribute("Biome_" .. biomeKey)
		end
		if typeof(attr) == "Vector3" then
			local delta = attr - originPos
			local dx = (delta.X + 6000) % 12000 - 6000
			local dz = (delta.Z + 6000) % 12000 - 6000
			local dist = math.sqrt(dx * dx + dz * dz)
			if not bestDist or dist < bestDist then
				bestDist = dist
				bestPos = Vector3.new(originPos.X + dx, originPos.Y + 4, originPos.Z + dz)
			end
		end
	end

	return bestPos, bestDist
end

local function getSelectedItemsLabel(): string
	if config.SelectedItems["ALL"] or #config.SelectedItemList == 0 then
		return "All Materials"
	end
	local names: { string } = {}
	for i, id in ipairs(config.SelectedItemList) do
		if i > 3 then
			table.insert(names, ("+%d"):format(#config.SelectedItemList - 3))
			break
		end
		local dName = getItemMeta(id)
		table.insert(names, dName)
	end
	return table.concat(names, ", ")
end

local function getBestBiomeForSelected(originPos: Vector3): (string?, string?, Vector3?, number?)
	local bestId: string? = nil
	local bestKey: string? = nil
	local bestPos: Vector3? = nil
	local bestDist: number? = nil
	for _, id in ipairs(config.SelectedItemList) do
		local bk = WILD_BIOMES[id]
		if bk then
			local pos, dist = findNearestBiomeTarget(bk, originPos)
			if pos and dist and (not bestDist or dist < bestDist) then
				bestId = id
				bestKey = bk
				bestPos = pos
				bestDist = dist
			end
		end
	end
	return bestId, bestKey, bestPos, bestDist
end

local function isNodeDepletedAttr(node: Instance): boolean
	return node:GetAttribute("Depleted") == true
		or node:GetAttribute("Harvested") == true
		or node:GetAttribute("Collected") == true
		or node:GetAttribute("Respawning") == true
end

local function scanMatchingNodes(includeSkipped)
	local now = os.clock()
	if (now - lastPruneClock) >= 8.0 then
		pruneNodeCaches(false)
	end

	local root = getRootPart()
	local origin = if root then root.Position else nil
	if not origin then
		local cam = workspace.CurrentCamera
		origin = if cam then cam.CFrame.Position else Vector3.zero
	end

	local allowSpace = (LocalPlayer:GetAttribute("InOrbit") == true)
	local results = {}
	local countsByName: { [string]: number } = {}
	local skippedMatchCount = 0

	for _, node in ipairs(CollectionService:GetTagged("ResourceNode")) do
		if not node:IsDescendantOf(workspace) then
			continue
		end
		if isNodeDepletedAttr(node) then
			continue
		end

		local itemId = tostring(node:GetAttribute("Item") or "")
		if itemId == "" then
			continue
		end
		-- Early exit for non-matching node when specific item filters are active
		local wantThis = isItemSelected(itemId)
		if not wantThis and not includeSkipped then
			continue
		end

		local isSkipped = (skippedNodes[node] ~= nil and skippedNodes[node] > now)
		if not includeSkipped and isSkipped then
			skippedMatchCount += 1
			continue
		end

		local anchorPart, prompt, pos = resolveNodePartAndPrompt(node)
		if not pos then
			continue
		end
		if prompt and (not prompt.Parent or not prompt.Enabled) then
			continue
		end

		local dist = (pos - (origin :: Vector3)).Magnitude
		if dist > config.MaxDistance then
			continue
		end

		-- When scanning for Auto Loot, ignore nodes outside current dimension bounds/altitude
		-- and ignore close promptless nodes (already streamed, depleted or non-harvestable)
		if not includeSkipped then
			if not isPositionSafeForDimension(pos, allowSpace) then
				continue
			end
			if prompt == nil and dist <= 95 then
				continue
			end
		elseif missionSafeFilter and wantThis then
			if not isPositionSafeForDimension(pos, false) then
				continue
			end
		end

		local itemName, itemColor = getItemMeta(itemId)
		if includeSkipped then
			countsByName[itemName] = (countsByName[itemName] or 0) + 1
		end

		if wantThis then
			table.insert(results, {
				node = node,
				itemId = itemId,
				name = itemName,
				color = itemColor,
				anchorPart = anchorPart,
				prompt = prompt,
				hasPrompt = (prompt ~= nil),
				pos = pos,
				dist = dist,
			})
		end
	end

	table.sort(results, function(a, b)
		if a.hasPrompt ~= b.hasPrompt then
			return a.hasPrompt == true
		end
		return a.dist < b.dist
	end)

	return results, countsByName, skippedMatchCount
end

local function getVisualFolder(): Folder?
	local cam = workspace.CurrentCamera
	if not cam then
		return nil
	end
	if visualFolder and visualFolder.Parent == cam then
		return visualFolder
	end
	if visualFolder then
		visualFolder:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "ZeroSnowMaterialESP"
	folder.Parent = cam
	visualFolder = folder
	return folder
end

local function clearBeam()
	if beamObj then
		beamObj:Destroy()
		beamObj = nil
	end
	if beamA0 then
		beamA0:Destroy()
		beamA0 = nil
	end
	if beamA1 then
		beamA1:Destroy()
		beamA1 = nil
	end
	if beamTargetPart then
		beamTargetPart:Destroy()
		beamTargetPart = nil
	end
end

local function clearBiomeVisual()
	if biomeVisual then
		biomeVisual.bb:Destroy()
		biomeVisual.part:Destroy()
		biomeVisual = nil
	end
end

local function clearAllVisuals()
	for _, vis in pairs(nodeVisuals) do
		vis.bb:Destroy()
		if vis.hl then
			vis.hl:Destroy()
		end
	end
	table.clear(nodeVisuals)
	clearBiomeVisual()
	clearBeam()
	if visualFolder then
		visualFolder:Destroy()
		visualFolder = nil
	end
end

local function updateBeam(targetPos: Vector3?, color: Color3?)
	if not config.ShowBeam or not targetPos then
		clearBeam()
		return
	end
	local root = getRootPart()
	local folder = getVisualFolder()
	if not root or not folder then
		clearBeam()
		return
	end

	if not beamA0 or beamA0.Parent ~= root then
		if beamA0 then
			beamA0:Destroy()
		end
		local a0 = Instance.new("Attachment")
		a0.Name = "ZS_MatBeamStart"
		a0.Parent = root
		beamA0 = a0
	end

	if not beamTargetPart or beamTargetPart.Parent ~= folder then
		local p = Instance.new("Part")
		p.Name = "ZS_MatBeamTarget"
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.Transparency = 1
		p.Size = Vector3.new(0.2, 0.2, 0.2)
		p.Parent = folder
		beamTargetPart = p

		local a1 = Instance.new("Attachment")
		a1.Parent = p
		beamA1 = a1
	end

	if beamTargetPart then
		beamTargetPart.CFrame = CFrame.new(targetPos)
	end

	if not beamObj or not beamObj.Parent then
		local b = Instance.new("Beam")
		b.Name = "ZS_MatGuideBeam"
		b.FaceCamera = true
		b.Width0 = 0.22
		b.Width1 = 0.36
		b.LightEmission = 1
		b.LightInfluence = 0
		b.Transparency = NumberSequence.new(0.15)
		b.Parent = folder
		beamObj = b
	end

	if beamObj and beamA0 and beamA1 then
		beamObj.Attachment0 = beamA0
		beamObj.Attachment1 = beamA1
		beamObj.Color = ColorSequence.new(color or Color3.fromRGB(56, 189, 248))
	end
end

local function updateVisuals()
	if not (config.ScanEsp or config.ShowBeam) then
		clearAllVisuals()
		return
	end

	local folder = getVisualFolder()
	if not folder then
		return
	end

	local matches, countsByName = scanMatchingNodes(true)
	local root = getRootPart()
	local originPos = if root then root.Position else Vector3.zero

	-- Update scan summary
	local topParts: { string } = {}
	for k, c in pairs(countsByName) do
		table.insert(topParts, ("%s x%d"):format(k, c))
	end
	table.sort(topParts)
	local shownList = {}
	for i = 1, math.min(4, #topParts) do
		table.insert(shownList, topParts[i])
	end

	local nearestInfo = matches[1]
	if nearestInfo then
		lastSummaryText = ("Available: %d | Nearest: %s (%.0fm)\nNearby: %s"):format(
			#matches,
			nearestInfo.name,
			nearestInfo.dist,
			if #shownList > 0 then table.concat(shownList, ", ") else "None"
		)
	else
		lastSummaryText = ("No %s found within %.0fm"):format(
			getSelectedItemsLabel(),
			config.MaxDistance
		)
	end

	-- Remove visuals for nodes no longer present in the scan list
	local activeSet: { [Instance]: boolean } = {}
	for _, info in ipairs(matches) do
		activeSet[info.node] = true
	end
	for node, vis in pairs(nodeVisuals) do
		if not activeSet[node] or not node.Parent then
			vis.bb:Destroy()
			if vis.hl then
				vis.hl:Destroy()
			end
			nodeVisuals[node] = nil
		end
	end

	if config.ScanEsp then
		for idx, info in ipairs(matches) do
			local vis = nodeVisuals[info.node]
			local adornee: Instance = info.anchorPart or info.node
			if not vis then
				local bb = Instance.new("BillboardGui")
				bb.Name = "MatMarker_" .. info.itemId
				bb.AlwaysOnTop = true
				bb.LightInfluence = 0
				bb.Size = UDim2.fromOffset(170, 34)
				bb.StudsOffsetWorldSpace = Vector3.new(0, 3.2, 0)
				bb.MaxDistance = config.MaxDistance
				bb.Adornee = adornee
				bb.Parent = folder

				local lbl = Instance.new("TextLabel")
				lbl.Size = UDim2.fromScale(1, 1)
				lbl.BackgroundTransparency = 1
				lbl.Font = Enum.Font.GothamBold
				lbl.TextSize = 13
				lbl.TextStrokeColor3 = Color3.new(0, 0, 0)
				lbl.TextStrokeTransparency = 0.25
				lbl.TextColor3 = info.color
				lbl.Parent = bb

				vis = { bb = bb, lbl = lbl, hl = nil, lastText = "", lastColor = info.color, lastMaxDist = config.MaxDistance }
				nodeVisuals[info.node] = vis
			end

			if vis.bb.Adornee ~= adornee then
				vis.bb.Adornee = adornee
			end
			if vis.lastMaxDist ~= config.MaxDistance then
				vis.lastMaxDist = config.MaxDistance
				vis.bb.MaxDistance = config.MaxDistance
			end
			if vis.lastColor ~= info.color then
				vis.lastColor = info.color
				vis.lbl.TextColor3 = info.color
			end
			local nextTxt = ("%s [%.0fm]"):format(info.name, info.dist)
			if vis.lastText ~= nextTxt then
				vis.lastText = nextTxt
				vis.lbl.Text = nextTxt
			end

			if idx <= maxHighlights and info.node:IsA("Model") then
				if not vis.hl or not vis.hl.Parent then
					local hl = Instance.new("Highlight")
					hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
					hl.FillColor = info.color
					hl.OutlineColor = COLOR_WHITE
					hl.FillTransparency = 0.6
					hl.OutlineTransparency = 0.15
					hl.Adornee = info.node
					hl.Parent = folder
					vis.hl = hl
				elseif vis.hl.FillColor ~= info.color then
					vis.hl.FillColor = info.color
				end
			elseif vis.hl then
				vis.hl:Destroy()
				vis.hl = nil
			end
		end
	else
		for node, vis in pairs(nodeVisuals) do
			vis.bb:Destroy()
			if vis.hl then
				vis.hl:Destroy()
			end
			nodeVisuals[node] = nil
		end
	end

	-- If any Wild Lands ore (Magma/Frost/Quartz) is selected before any node streams in, guide toward the nearest selected Biome!
	local biomeTargetPos: Vector3? = nil
	local biomeColor: Color3? = nil
	local biomeItemId, biomeKey, bPos, bDist = getBestBiomeForSelected(originPos)
	if not nearestInfo and biomeKey and biomeItemId then
		if bPos and bDist then
			biomeTargetPos = bPos
			local itemName, col = getItemMeta(biomeItemId)
			biomeColor = col
			lastSummaryText = ("No streamed %s nodes nearby.\nHeading to %s: %.0fm"):format(
				itemName,
				BIOME_LABELS[biomeKey] or biomeKey,
				bDist
			)

			if config.ScanEsp then
				if not biomeVisual or not biomeVisual.part.Parent then
					local p = Instance.new("Part")
					p.Name = "BiomeBeaconAnchor"
					p.Anchored = true
					p.CanCollide = false
					p.CanQuery = false
					p.CanTouch = false
					p.Transparency = 1
					p.Size = Vector3.new(1, 1, 1)
					p.Parent = folder

					local bb = Instance.new("BillboardGui")
					bb.AlwaysOnTop = true
					bb.Size = UDim2.fromOffset(220, 40)
					bb.Adornee = p
					bb.Parent = folder

					local lbl = Instance.new("TextLabel")
					lbl.Size = UDim2.fromScale(1, 1)
					lbl.BackgroundTransparency = 1
					lbl.Font = Enum.Font.GothamBold
					lbl.TextSize = 14
					lbl.TextStrokeTransparency = 0.25
					lbl.Parent = bb

					biomeVisual = { bb = bb, part = p, lbl = lbl }
				end
				if biomeVisual then
					biomeVisual.part.CFrame = CFrame.new(bPos)
					biomeVisual.lbl.TextColor3 = col
					biomeVisual.lbl.Text = ("[%s • %.0fm]"):format(BIOME_LABELS[biomeKey] or biomeKey, bDist)
				end
			else
				clearBiomeVisual()
			end
		else
			clearBiomeVisual()
			local gd = getGameData()
			for _, id in ipairs(config.SelectedItemList) do
				local meta = gd and gd.Items and gd.Items[id]
				if meta and (meta.dim or meta.planet) then
					lastSummaryText = ("%s is in %s (travel there to scan nodes)."):format(
						tostring(meta.name or id),
						tostring(meta.dim or meta.planet)
					)
					break
				end
			end
		end
	else
		clearBiomeVisual()
		if not nearestInfo and not config.SelectedItems["ALL"] then
			local gd = getGameData()
			for _, id in ipairs(config.SelectedItemList) do
				local meta = gd and gd.Items and gd.Items[id]
				if meta and (meta.dim or meta.planet) then
					lastSummaryText = ("%s is in %s (enable Cross-Planet Auto Farm)."):format(
						tostring(meta.name or id),
						tostring(meta.dim or meta.planet)
					)
					break
				end
			end
		end
	end

	if nearestInfo then
		updateBeam(nearestInfo.pos, nearestInfo.color)
	elseif biomeTargetPos then
		updateBeam(biomeTargetPos, biomeColor)
	else
		updateBeam(nil, nil)
	end
end

local function refreshLoopState()
	local needsVisualLoop = (config.ScanEsp or config.ShowBeam) and not destroyed
	if needsVisualLoop and not renderConn then
		elapsedAcc = visualInterval
		renderConn = RunService.Heartbeat:Connect(function(dt: number)
			elapsedAcc += dt
			if elapsedAcc < visualInterval then
				return
			end
			elapsedAcc = 0
			updateVisuals()
		end)
	elseif not needsVisualLoop and renderConn then
		renderConn:Disconnect()
		renderConn = nil
		clearAllVisuals()
	end
end

local function setNoclipEnabled(enabled)
	if not enabled then
		if noclipConn then
			noclipConn:Disconnect()
			noclipConn = nil
		end
		for part, origCollide in pairs(savedCollide) do
			if part and part.Parent then
				part.CanCollide = origCollide
			end
		end
		table.clear(savedCollide)
		return
	end

	local function rebuildCharParts(char: Model)
		table.clear(charPartsCache)
		charCachedRef = char
		for _, desc in ipairs(char:GetDescendants()) do
			if desc:IsA("BasePart") then
				table.insert(charPartsCache, desc)
			end
		end
	end

	if not noclipConn then
		noclipConn = RunService.Stepped:Connect(function()
			if not flyActive or config.MoveMode ~= "FlyNoclip" or destroyed then
				return
			end
			local char = LocalPlayer.Character
			if not char then
				charCachedRef = nil
				table.clear(charPartsCache)
				return
			end
			if charCachedRef ~= char then
				rebuildCharParts(char)
			end
			for i = #charPartsCache, 1, -1 do
				local p = charPartsCache[i]
				if not p.Parent then
					table.remove(charPartsCache, i)
				else
					if savedCollide[p] == nil then
						savedCollide[p] = p.CanCollide
					end
					if p.CanCollide then
						p.CanCollide = false
					end
				end
			end
		end)
	end
end

local function startFlightSession(): boolean
	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = getRootPart()
	if not char or not hum or not root or hum.Health <= 0 then
		return false
	end
	flyActive = true
	if hum.Sit then
		hum.Sit = false
	end
	hum.PlatformStand = true
	pcall(function()
		hum:ChangeState(Enum.HumanoidStateType.Physics)
	end)
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	setNoclipEnabled(config.MoveMode == "FlyNoclip")
	return true
end

local function endActivePromptHold()
	local pr = activeHeldPrompt
	activeHeldPrompt = nil
	if pr and pr.Parent then
		pcall(function()
			pr:InputHoldEnd()
		end)
	end
end

local function ensurePromptsServiceReady()
	pcall(function()
		if not ProximityPromptService.Enabled then
			local char = LocalPlayer.Character
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			if not (hum and hum.SeatPart) then
				ProximityPromptService.Enabled = true
			end
		end
	end)
end

local function releaseLootPhysics()
	endActivePromptHold()
	lootAnchoredSelf = false
	pcall(function()
		local char = LocalPlayer.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		local root = getRootPart()
		if char then
			if char:GetAttribute("FallRagdoll") then char:SetAttribute("FallRagdoll", nil) end
			if char:GetAttribute("LocalLimp") then char:SetAttribute("LocalLimp", nil) end
		end
		if root and root.Parent then
			if root.Anchored then
				root.Anchored = false
			end
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end
		if hum and hum.Parent then
			if hum:GetAttribute("Frozen") then
				hum:SetAttribute("Frozen", nil)
			end
			if hum.Sit then
				hum.Sit = false
			end
			if hum.PlatformStand then
				hum.PlatformStand = false
			end
			if hum.Health > 0 then
				local st = hum:GetState()
				if st == Enum.HumanoidStateType.Physics or st == Enum.HumanoidStateType.Ragdoll or st == Enum.HumanoidStateType.FallingDown or st == Enum.HumanoidStateType.Seated then
					hum:ChangeState(Enum.HumanoidStateType.Running)
				end
			end
		end
	end)
end

local function recoverFromLootHang(reason: string?)
	releaseLootPhysics()
	holdNeedsRealHold = false
	holdFailStreak = 0
	table.clear(nodeInfoCache)
	local didTogglePrompts = false
	pcall(function()
		local char = LocalPlayer.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not (hum and hum.SeatPart) then
			ProximityPromptService.Enabled = false
			didTogglePrompts = true
		end
	end)
	if didTogglePrompts then
		task.wait(0.05)
		pcall(function()
			ProximityPromptService.Enabled = true
		end)
	else
		ensurePromptsServiceReady()
	end
	lastCollectMsg = reason or "Resetting prompt & physics state..."
	lastLoopHeartbeat = os.clock()
	task.wait(0.15)
end

charAddedConn = LocalPlayer.CharacterAdded:Connect(function()
	if destroyed then
		return
	end
	charCachedRef = nil
	table.clear(charPartsCache)
	table.clear(savedCollide)
	lootAnchoredSelf = false
	endActivePromptHold()
	ensurePromptsServiceReady()
end)

local function getBagCountForItem(itemId: string): number
	if itemId == "" then
		return 0
	end
	local raw = LocalPlayer:GetAttribute("Bag")
	if type(raw) ~= "string" or raw == "" then
		return 0
	end
	if raw ~= bagCacheRaw then
		bagCacheRaw = raw
		local ok, dec = pcall(function()
			return HttpService:JSONDecode(raw)
		end)
		bagCacheTbl = if ok and type(dec) == "table" then dec else {}
	end
	return tonumber(bagCacheTbl[itemId]) or 0
end

local function stopFlightSession()
	local wasFlying = flyActive
	flyActive = false
	setNoclipEnabled(false)
	endActivePromptHold()
	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = getRootPart()
	if root then
		if lootAnchoredSelf then
			root.Anchored = false
		end
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end
	lootAnchoredSelf = false
	if wasFlying and hum and hum.Parent then
		hum.PlatformStand = false
		if hum.Health > 0 then
			pcall(function()
				hum:ChangeState(Enum.HumanoidStateType.Running)
			end)
		end
	end
end

local function flyTowardsTarget(targetPos, reachDist, token, targetNode, targetPrompt, isBiomeTravel): (boolean, string)
	if not startFlightSession() then
		return false, "dead"
	end

	local root0 = getRootPart()
	if not root0 then
		return false, "dead"
	end

	local maxAct = if targetPrompt then (targetPrompt.MaxActivationDistance or 10) else 10
	local hoverY = if isBiomeTravel then 18 else math.min(2.6, math.max(1.2, maxAct * 0.38))
	local finalDest = targetPos + Vector3.new(0, hoverY, 0)
	local startPos = root0.Position
	local initialFlat = ((finalDest - startPos) * Vector3.new(1, 0, 1)).Magnitude
	local useCruise = initialFlat > 45
	local extraLift = if config.MoveMode == "FlySolid" then 26 else 14
	local cruiseY = math.max(startPos.Y, finalDest.Y + extraLift)

	local lastCheck = os.clock()
	local startClock = os.clock()

	while config.AutoCollect and token == autoLoopToken and not destroyed and config.MoveMode ~= "Walk" do
		local dt = math.min(RunService.Heartbeat:Wait(), 0.08)
		lastLoopHeartbeat = os.clock()

		local char = LocalPlayer.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		local root = getRootPart()
		if not char or not hum or not root or hum.Health <= 0 then
			stopFlightSession()
			return false, "dead"
		end

		if targetNode then
			if not targetNode.Parent then
				return false, "gone"
			end
			if targetPrompt and (not targetPrompt.Parent or not targetPrompt.Enabled) then
				return false, "disabled"
			end
		end

		local curPos = root.Position
		local distToNode = (targetPos - curPos).Magnitude
		local distToHover = (finalDest - curPos).Magnitude

		if isBiomeTravel then
			if distToHover <= reachDist or Vector3.new(finalDest.X - curPos.X, 0, finalDest.Z - curPos.Z).Magnitude <= reachDist then
				return true, "reached"
			end
		elseif distToHover <= math.min(3.5, reachDist) and distToNode <= reachDist then
			return true, "reached"
		end

		if os.clock() - startClock > 35 then
			return false, "timeout"
		end

		if os.clock() - lastCheck >= 0.35 then
			lastCheck = os.clock()
			hum.PlatformStand = true
			setNoclipEnabled(config.MoveMode == "FlyNoclip")

			if isBiomeTravel then
				local found = scanMatchingNodes(false)
				if #found > 0 then
					return true, "node_streamed"
				end
			elseif distToHover > 50 then
				local found = scanMatchingNodes(false)
				local best = found[1]
				if best and best.node ~= targetNode and (best.dist + 20) < distToHover then
					return false, "retarget"
				end
			end
		end

		local horizRem = Vector3.new(finalDest.X - curPos.X, 0, finalDest.Z - curPos.Z).Magnitude
		local goal = if useCruise and horizRem > 34
			then Vector3.new(finalDest.X, cruiseY, finalDest.Z)
			else finalDest

		local diff = goal - curPos
		local distToGoal = diff.Magnitude
		local nextPos = if distToGoal <= 0.05
			then goal
			else (curPos + diff.Unit * math.min(distToGoal, config.FlySpeed * dt))

		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero

		local lookVec = Vector3.new(finalDest.X - nextPos.X, 0, finalDest.Z - nextPos.Z)
		if lookVec.Magnitude > 0.25 then
			root.CFrame = CFrame.lookAt(nextPos, nextPos + lookVec)
		else
			local flatLook = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
			if flatLook.Magnitude > 0.1 then
				root.CFrame = CFrame.lookAt(nextPos, nextPos + flatLook)
			else
				root.CFrame = CFrame.new(nextPos)
			end
		end
	end

	return false, "stopped"
end

local function moveTowardsTarget(targetPos: Vector3, stopDist: number, token: number, targetNode: Instance?): boolean
	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = getRootPart()
	if not hum or not root or hum.Health <= 0 then
		return false
	end

	if (root.Position - targetPos).Magnitude <= stopDist then
		return true
	end

	-- Try PathfindingService first when far away (>30 studs) with 1.5s hard timeout cap; fall back to direct MoveTo
	local waypoints: { PathWaypoint }? = nil
	if (root.Position - targetPos).Magnitude > 30 then
		local path = PathfindingService:CreatePath({
			AgentRadius = 2.5,
			AgentHeight = 5,
			AgentCanJump = true,
			WaypointSpacing = 8,
		})
		local pathDone = false
		local okPath = false
		local startPos = root.Position
		task.spawn(function()
			okPath = pcall(function()
				path:ComputeAsync(startPos, targetPos)
			end)
			pathDone = true
		end)
		local pathDeadline = os.clock() + 1.5
		while not pathDone and os.clock() < pathDeadline and config.AutoCollect and token == autoLoopToken and not destroyed do
			lastLoopHeartbeat = os.clock()
			task.wait(0.04)
		end
		if pathDone and okPath and path.Status == Enum.PathStatus.Success then
			waypoints = path:GetWaypoints()
		end
	end

	local function walkToPoint(pt: Vector3, reachDist: number, maxWait: number): boolean
		local deadline = os.clock() + maxWait
		local lastPos = root.Position
		local stuckSince = os.clock()

		hum:MoveTo(pt)
		while config.AutoCollect and token == autoLoopToken and not destroyed do
			lastLoopHeartbeat = os.clock()
			if not root.Parent or not hum.Parent or hum.Health <= 0 then
				return false
			end
			if targetNode and (not targetNode.Parent) then
				return false
			end
			local curDist = (root.Position - pt).Magnitude
			if curDist <= reachDist then
				return true
			end
			if os.clock() > deadline then
				return false
			end
			if (root.Position - lastPos).Magnitude > 1.2 then
				lastPos = root.Position
				stuckSince = os.clock()
			elseif os.clock() - stuckSince > 1.1 then
				hum.Jump = true
				hum:MoveTo(pt)
				if os.clock() - stuckSince > 3.2 then
					return false
				end
			end
			task.wait(0.1)
		end
		return false
	end

	if waypoints and #waypoints > 1 then
		for i = 2, #waypoints do
			if not config.AutoCollect or token ~= autoLoopToken or destroyed then
				return false
			end
			local wp = waypoints[i]
			if wp.Action == Enum.PathWaypointAction.Jump then
				hum.Jump = true
			end
			local isLast = (i == #waypoints)
			local okStep = walkToPoint(wp.Position, if isLast then stopDist else 4.5, 4)
			if not okStep then
				return false
			end
			if (root.Position - targetPos).Magnitude <= stopDist then
				return true
			end
		end
		return (root.Position - targetPos).Magnitude <= (stopDist + 2)
	else
		return walkToPoint(targetPos, stopDist, 6)
	end
end

local function getCharacterScale(): number
	local char = LocalPlayer.Character
	if not char then
		return 1
	end
	local okScale, s = pcall(function()
		return char:GetScale()
	end)
	if okScale and type(s) == "number" and s > 0 then
		return math.clamp(s, 0.6, 2.2)
	end
	return 1
end

local function computeSafeLootStandPos(targetPos: Vector3, targetNode: Instance?, maxPromptAct: number?): Vector3
	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local scale = getCharacterScale()
	local filterList = {}
	if char then table.insert(filterList, char) end
	if targetNode then table.insert(filterList, targetNode) end
	sharedLootParams.FilterDescendantsInstances = filterList

	local maxAllowedDist = math.clamp((maxPromptAct or 10) - 1.5, 4.5, 6.4)
	local offsets = {
		Vector3.new(0, 0, -2.4),
		Vector3.new(0, 0, 2.4),
		Vector3.new(2.4, 0, 0),
		Vector3.new(-2.4, 0, 0),
		Vector3.zero,
		Vector3.new(0, 0, -3.4),
		Vector3.new(3.4, 0, 0),
	}
	for _, off in ipairs(offsets) do
		local probe = targetPos + off
		local downHit = workspace:Raycast(probe + Vector3.new(0, 12, 0), Vector3.new(0, -24, 0), sharedLootParams)
		if downHit and downHit.Instance and downHit.Normal.Y >= 0.55 then
			local cand = downHit.Position + Vector3.new(0, 3.05 * scale, 0)
			if (cand - targetPos).Magnitude <= maxAllowedDist then
				local upHit = workspace:Raycast(downHit.Position + Vector3.new(0, 0.6, 0), Vector3.new(0, 5.2 * scale, 0), sharedLootParams)
				if not upHit then
					return cand
				end
			end
		end
	end
	if hum and hum.Health > 0 then
		return targetPos + Vector3.new(0, 2.2 * scale, 0)
	end
	return targetPos + Vector3.new(0, 2.2, 0)
end

local function teleportToLootNode(targetPos: Vector3, token: number, targetNode: Instance?, targetPrompt: ProximityPrompt?): (boolean, string)
	if destroyed or not config.AutoCollect or token ~= autoLoopToken or config.MoveMode ~= "Teleport" then
		return false, "stopped"
	end
	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = getRootPart()
	if not char or not hum or not root or hum.Health <= 0 then
		return false, "dead"
	end
	if targetNode and (not targetNode.Parent or not targetNode:IsDescendantOf(workspace)) then
		return false, "gone"
	end
	if targetPrompt and (not targetPrompt.Parent or not targetPrompt.Enabled) then
		return false, "disabled"
	end
	local allowSpace = (LocalPlayer:GetAttribute("InOrbit") == true)
	local safeOk = isPositionSafeForDimension(targetPos, allowSpace)
	if not safeOk then
		return false, "unsafe"
	end

	-- Fast path: if already well inside prompt range, no teleport wait needed
	local maxAct = if targetPrompt then (targetPrompt.MaxActivationDistance or 10) else 10
	local curDist = (targetPos - root.Position).Magnitude
	if curDist <= math.max(5.0, math.min(maxAct - 1.5, 7.5)) then
		endActivePromptHold()
		pcall(function()
			hum.Sit = false
			hum.PlatformStand = false
			if char:GetAttribute("FallRagdoll") then char:SetAttribute("FallRagdoll", nil) end
			if char:GetAttribute("LocalLimp") then char:SetAttribute("LocalLimp", nil) end
			root.Anchored = false
			lootAnchoredSelf = false
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end)
		return true, "reached"
	end

	-- Non-blocking pre-stream burst for far jumps (>110 studs) with 0.35s timeout cap
	if curDist > 110 then
		safeRequestStreamAround(targetPos, 1.5, 0.35, function()
			if destroyed or not config.AutoCollect or token ~= autoLoopToken then
				return false
			end
			if targetNode and not targetNode.Parent then
				return false
			end
			return true
		end)
		if destroyed or not config.AutoCollect or token ~= autoLoopToken then
			return false, "stopped"
		end
	end

	char = LocalPlayer.Character
	hum = char and char:FindFirstChildOfClass("Humanoid")
	root = getRootPart()
	if not char or not hum or not root or hum.Health <= 0 then
		return false, "dead"
	end
	if targetNode and (not targetNode.Parent or not targetNode:IsDescendantOf(workspace)) then
		return false, "gone"
	end
	if targetPrompt and (not targetPrompt.Parent or not targetPrompt.Enabled) then
		return false, "disabled"
	end

	local standPos = computeSafeLootStandPos(targetPos, targetNode, maxAct)
	local cam = workspace.CurrentCamera
	local relCam: CFrame? = nil
	if cam and (cam.CFrame.Position - root.Position).Magnitude <= 35 then
		relCam = root.CFrame:ToObjectSpace(cam.CFrame)
	end

	local flatTarget = Vector3.new(targetPos.X, standPos.Y, targetPos.Z)
	local destCF = if (flatTarget - standPos).Magnitude > 0.8
		then CFrame.lookAt(standPos, flatTarget)
		else (CFrame.new(standPos) * (root.CFrame - root.CFrame.Position))

	endActivePromptHold()
	pcall(function()
		hum.Sit = false
		hum.PlatformStand = false
		if hum:GetAttribute("Frozen") then hum:SetAttribute("Frozen", nil) end
		if char:GetAttribute("FallRagdoll") then char:SetAttribute("FallRagdoll", nil) end
		if char:GetAttribute("LocalLimp") then char:SetAttribute("LocalLimp", nil) end
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		-- Keep root.Anchored = false during teleport so Roblox replicates Client->Server CFrame immediately
		char:PivotTo(destCF)
		root.Anchored = false
		lootAnchoredSelf = false
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end)
	pcall(function()
		if cam then
			if relCam then
				local nextCamCF = root.CFrame * relCam
				local toTarget = targetPos - nextCamCF.Position
				if toTarget.Magnitude > 0.5 and nextCamCF.LookVector:Dot(toTarget.Unit) < 0.35 then
					nextCamCF = CFrame.lookAt(nextCamCF.Position, targetPos)
				end
				cam.CFrame = nextCamCF
			else
				cam.CameraType = Enum.CameraType.Custom
				cam.CameraSubject = hum
				local flatDir = Vector3.new(targetPos.X - standPos.X, 0, targetPos.Z - standPos.Z)
				local dirUnit = if flatDir.Magnitude > 0.5 then flatDir.Unit else destCF.LookVector
				local camPos = standPos - dirUnit * 11 + Vector3.new(0, 4.5, 0)
				if (targetPos - camPos).Magnitude > 0.25 then
					cam.CFrame = CFrame.lookAt(camPos, targetPos)
				end
			end
			cam.Focus = CFrame.new(targetPos)
		end
	end)

	-- Adaptive Client->Server replication + PromptShown settle (keeps velocity damped while unanchored)
	if curDist > 14 then
		local settleTime = if curDist > 60 then 0.26 elseif curDist > 28 then 0.20 else 0.14
		local settleDeadline = os.clock() + settleTime
		while os.clock() < settleDeadline do
			lastLoopHeartbeat = os.clock()
			if not config.AutoCollect or token ~= autoLoopToken or destroyed then
				releaseLootPhysics()
				return false, "stopped"
			end
			local cNow = LocalPlayer.Character
			local hNow = cNow and cNow:FindFirstChildOfClass("Humanoid")
			local rNow = getRootPart()
			if not cNow or not hNow or not rNow or hNow.Health <= 0 then
				releaseLootPhysics()
				return false, "dead"
			end
			if targetNode and (not targetNode.Parent or not targetNode:IsDescendantOf(workspace)) then
				releaseLootPhysics()
				return false, "gone"
			end
			if targetPrompt and (not targetPrompt.Parent or not targetPrompt.Enabled) then
				releaseLootPhysics()
				return false, "disabled"
			end
			pcall(function()
				if rNow.Anchored then
					rNow.Anchored = false
				end
				rNow.AssemblyLinearVelocity = Vector3.zero
				rNow.AssemblyAngularVelocity = Vector3.zero
				if (rNow.Position - standPos).Magnitude > 4.0 and cNow.Parent then
					cNow:PivotTo(destCF)
					rNow.AssemblyLinearVelocity = Vector3.zero
				end
			end)
			task.wait(0.03)
		end
	end

	if not config.AutoCollect or token ~= autoLoopToken or destroyed then
		releaseLootPhysics()
		return false, "stopped"
	end
	if targetNode and (not targetNode.Parent or not targetNode:IsDescendantOf(workspace)) then
		releaseLootPhysics()
		return false, "gone"
	end
	if targetPrompt and (not targetPrompt.Parent or not targetPrompt.Enabled) then
		releaseLootPhysics()
		return false, "disabled"
	end

	return true, "reached"
end

local function fireOrHoldPrompt(prompt: ProximityPrompt, shouldContinue: () -> boolean, acceptDisabledAsSuccess: boolean?, itemIdForBagCheck: string?): boolean
	if not prompt or not prompt.Parent or not prompt.Enabled then
		return false
	end

	-- Clear any stuck prompt from previous interaction before starting
	endActivePromptHold()

	local triggered = false
	local hiddenOrGone = false
	local bagBefore = if itemIdForBagCheck and itemIdForBagCheck ~= "" then getBagCountForItem(itemIdForBagCheck) else 0

	local connTrig: RBXScriptConnection? = nil
	local connHidden: RBXScriptConnection? = nil
	local origLOS = true
	local origExcl = Enum.ProximityPromptExclusivity.OnePerButton
	local origMaxDist = 10
	local bumpedDist = false

	pcall(function()
		connTrig = prompt.Triggered:Connect(function()
			triggered = true
		end)
		connHidden = prompt.PromptHidden:Connect(function()
			if not prompt.Parent or not prompt.Enabled then
				hiddenOrGone = true
			end
		end)
		origLOS = prompt.RequiresLineOfSight
		origExcl = prompt.Exclusivity
		origMaxDist = prompt.MaxActivationDistance
	end)

	local function getPromptWorldPosNow(): Vector3?
		local prt = prompt.Parent
		if not prt then
			return nil
		end
		if prt:IsA("Attachment") then
			return prt.WorldPosition
		elseif prt:IsA("BasePart") then
			return prt.Position
		elseif prt:IsA("Model") then
			local okP, cf = pcall(function() return prt:GetPivot() end)
			return if okP and cf then cf.Position else nil
		end
		local baseAnc = prompt:FindFirstAncestorWhichIsA("BasePart")
		if baseAnc then
			return baseAnc.Position
		end
		local mdlAnc = prompt:FindFirstAncestorWhichIsA("Model")
		if mdlAnc then
			local okM, cf = pcall(function() return mdlAnc:GetPivot() end)
			return if okM and cf then cf.Position else nil
		end
		return nil
	end

	local function isPickedUp(): boolean
		if triggered or hiddenOrGone or not prompt.Parent or not prompt.Enabled then
			return true
		end
		if itemIdForBagCheck and itemIdForBagCheck ~= "" then
			if getBagCountForItem(itemIdForBagCheck) > bagBefore then
				return true
			end
		end
		return false
	end

	pcall(function()
		if not prompt.Parent or not prompt.Enabled then
			return
		end

		local pWorldPos = getPromptWorldPosNow()
		local rootPart = getRootPart()
		local rootPos: Vector3? = if rootPart then rootPart.Position else nil
		local neededDist = if rootPos and pWorldPos then math.max(12, (pWorldPos - rootPos).Magnitude + 4.5) else 14

		local function ensurePromptReachable()
			if prompt.Parent and prompt.MaxActivationDistance < neededDist then
				pcall(function()
					prompt.MaxActivationDistance = neededDist
				end)
				bumpedDist = true
			end
		end

		ensurePromptsServiceReady()
		pcall(function()
			prompt.RequiresLineOfSight = false
			prompt.Exclusivity = Enum.ProximityPromptExclusivity.AlwaysShow
		end)

		local camAdjusted = false
		pcall(function()
			local cam = workspace.CurrentCamera
			local ch = LocalPlayer.Character
			local hm = ch and ch:FindFirstChildOfClass("Humanoid")
			local rt = ch and ch:FindFirstChild("HumanoidRootPart") :: BasePart?
			local pPos = getPromptWorldPosNow()
			if cam and rt and pPos then
				local toPrompt = pPos - cam.CFrame.Position
				local camFar = toPrompt.Magnitude > 40
				local camFacingAway = toPrompt.Magnitude > 0.5 and cam.CFrame.LookVector:Dot(toPrompt.Unit) < 0.25
				if camFar or camFacingAway then
					if cam.CameraType ~= Enum.CameraType.Custom then
						cam.CameraType = Enum.CameraType.Custom
					end
					if hm and cam.CameraSubject ~= hm then
						cam.CameraSubject = hm
					end
					if camFar then
						local flatDir = Vector3.new(pPos.X - rt.Position.X, 0, pPos.Z - rt.Position.Z)
						local dirUnit = if flatDir.Magnitude > 0.5 then flatDir.Unit else rt.CFrame.LookVector
						local camPos = rt.Position - dirUnit * 11 + Vector3.new(0, 4.5, 0)
						if (pPos - camPos).Magnitude > 0.25 then
							cam.CFrame = CFrame.lookAt(camPos, pPos)
							camAdjusted = true
						end
					elseif (pPos - cam.CFrame.Position).Magnitude > 0.25 then
						cam.CFrame = CFrame.lookAt(cam.CFrame.Position, pPos)
						camAdjusted = true
					end
					cam.Focus = CFrame.new(pPos)
				end
			end
		end)
		if camAdjusted then
			task.wait(0.03)
		end
		ensurePromptReachable()

		local firePromptFn = resolveFirePromptFn()
		local holdDur = prompt.HoldDuration or 0
		local hardDeadline = os.clock() + math.clamp(holdDur + 1.6, 1.2, 4.5)

		if (bumpedDist or origMaxDist <= 0.2 or origExcl ~= Enum.ProximityPromptExclusivity.AlwaysShow) and not firePromptFn then
			task.wait(0.03)
			ensurePromptReachable()
		end

		-- Phase 1: Try instant executor trigger if supported (don't latch holdNeedsRealHold on a single lag spike)
		local triedFirePrompt = false
		if firePromptFn and (holdDur <= 0.05 or not holdNeedsRealHold) then
			if shouldContinue() and prompt.Parent and prompt.Enabled and os.clock() < hardDeadline then
				triedFirePrompt = true
				ensurePromptReachable()
				pcall(firePromptFn, prompt)
				local fastWaitEnd = os.clock() + (if holdDur <= 0.05 then 0.16 else 0.18)
				while os.clock() < fastWaitEnd and os.clock() < hardDeadline do
					lastLoopHeartbeat = os.clock()
					if isPickedUp() or not shouldContinue() then
						break
					end
					ensurePromptReachable()
					task.wait(0.025)
				end
				if isPickedUp() then
					holdFailStreak = 0
				elseif holdDur > 0.05 then
					holdFailStreak += 1
					if holdFailStreak >= 2 then
						holdNeedsRealHold = true
					end
				end
			end
		end

		-- Phase 2: Native InputHoldBegin -> HoldDuration -> InputHoldEnd (guarded by hardDeadline)
		if not isPickedUp() and shouldContinue() and os.clock() < hardDeadline then
			ensurePromptReachable()
			activeHeldPrompt = prompt
			pcall(function()
				prompt:InputHoldBegin()
			end)
			local targetHold = math.max(0.06, holdDur + 0.08)
			local endWait = math.min(hardDeadline - 0.12, os.clock() + targetHold)
			while os.clock() < endWait do
				lastLoopHeartbeat = os.clock()
				if isPickedUp() or not shouldContinue() then
					break
				end
				ensurePromptReachable()
				task.wait(0.03)
			end
			endActivePromptHold()

			local settleEnd = math.min(hardDeadline, os.clock() + 0.14)
			while os.clock() < settleEnd do
				lastLoopHeartbeat = os.clock()
				if isPickedUp() or not shouldContinue() then
					break
				end
				task.wait(0.03)
			end

			-- Fast 1-tick retry for instant prompts if first InputHoldBegin happened on frame transition
			if not isPickedUp() and holdDur <= 0.05 and shouldContinue() and prompt.Parent and prompt.Enabled and os.clock() + 0.16 < hardDeadline then
				task.wait(0.03)
				ensurePromptReachable()
				activeHeldPrompt = prompt
				pcall(function() prompt:InputHoldBegin() end)
				local rEnd = math.min(hardDeadline, os.clock() + 0.08)
				while os.clock() < rEnd do
					lastLoopHeartbeat = os.clock()
					if isPickedUp() or not shouldContinue() then break end
					task.wait(0.02)
				end
				endActivePromptHold()
			end
		end

		-- Phase 3 fallback: if native hold did not pick up and firePromptFn was skipped earlier, try it once
		if not isPickedUp() and not triedFirePrompt and firePromptFn and shouldContinue() and prompt.Parent and prompt.Enabled and os.clock() < hardDeadline then
			ensurePromptReachable()
			pcall(firePromptFn, prompt)
			local fbEnd = math.min(hardDeadline, os.clock() + 0.16)
			while os.clock() < fbEnd do
				lastLoopHeartbeat = os.clock()
				if isPickedUp() or not shouldContinue() then
					break
				end
				task.wait(0.025)
			end
			if isPickedUp() then
				holdNeedsRealHold = false
				holdFailStreak = 0
			end
		end
	end)

	endActivePromptHold()
	pcall(function()
		if prompt and prompt.Parent then
			prompt.RequiresLineOfSight = origLOS
			prompt.Exclusivity = origExcl
			if bumpedDist and origMaxDist > 0.5 then
				prompt.MaxActivationDistance = origMaxDist
			end
		end
	end)
	if connTrig then
		connTrig:Disconnect()
	end
	if connHidden then
		connHidden:Disconnect()
	end

	if triggered then
		return true
	end
	if itemIdForBagCheck and itemIdForBagCheck ~= "" and getBagCountForItem(itemIdForBagCheck) > bagBefore then
		return true
	end
	if acceptDisabledAsSuccess then
		return (not prompt.Parent) or (not prompt.Enabled)
	end
	return false
end

local function confirmResourceLooted(targetInfo, beforeBag: number): boolean
	local itemId = tostring(targetInfo.itemId or "")
	local node = targetInfo.node
	local prompt = targetInfo.prompt
	local function hasLootEvidence(): boolean
		if not node or not node.Parent or not node:IsDescendantOf(workspace) then
			return true
		end
		if isNodeDepletedAttr(node) then
			return true
		end
		if not prompt or not prompt.Parent or not prompt.Enabled then
			return true
		end
		if itemId ~= "" and getBagCountForItem(itemId) > beforeBag then
			return true
		end
		return false
	end
	if hasLootEvidence() then
		return true
	end
	-- Wait briefly (up to 0.26s) for Server replication of Destroy/Enabled=false/Bag after Triggered
	local deadline = os.clock() + 0.26
	while os.clock() < deadline do
		lastLoopHeartbeat = os.clock()
		if destroyed or not config.AutoCollect then
			return false
		end
		if hasLootEvidence() then
			return true
		end
		task.wait(0.025)
	end
	return false
end

local function triggerPromptSafe(targetInfo, token: number): boolean
	local function stillActive(): boolean
		return (not destroyed) and config.AutoCollect and (token == autoLoopToken)
	end

	-- Re-resolve prompt cleanly if node just streamed in on arrival
	local prompt = targetInfo.prompt
	if (not prompt or not prompt.Parent) and targetInfo.node and targetInfo.node.Parent then
		local resolveDeadline = os.clock() + 0.25
		while os.clock() < resolveDeadline and stillActive() do
			local aPart, freshPrompt, freshPos = resolveNodePartAndPrompt(targetInfo.node, true)
			if freshPrompt and freshPrompt.Parent and freshPrompt.Enabled then
				prompt = freshPrompt
				targetInfo.prompt = freshPrompt
				if aPart then targetInfo.anchorPart = aPart end
				if freshPos then targetInfo.pos = freshPos end
				break
			end
			task.wait(0.05)
		end
	end

	if not prompt or not prompt.Parent or not prompt.Enabled then
		return false
	end

	local beforeBag = if targetInfo.itemId and targetInfo.itemId ~= "" then getBagCountForItem(targetInfo.itemId) else 0

	-- In Fly modes maintain hover stability during HoldDuration
	local hoverConn: RBXScriptConnection? = nil
	if config.MoveMode ~= "Walk" and config.MoveMode ~= "Teleport" then
		local maxAct = prompt.MaxActivationDistance or 10
		local hoverY = math.min(2.6, math.max(1.2, maxAct * 0.38))
		local hoverPos = targetInfo.pos + Vector3.new(0, hoverY, 0)
		hoverConn = RunService.Heartbeat:Connect(function()
			if not stillActive() or config.MoveMode == "Walk" or config.MoveMode == "Teleport" then
				return
			end
			local root = getRootPart()
			if root then
				root.AssemblyLinearVelocity = Vector3.zero
				root.AssemblyAngularVelocity = Vector3.zero
				local lookVec = Vector3.new(targetInfo.pos.X - root.Position.X, 0, targetInfo.pos.Z - root.Position.Z)
				if lookVec.Magnitude > 0.2 then
					root.CFrame = CFrame.lookAt(hoverPos, hoverPos + lookVec)
				else
					root.CFrame = CFrame.new(hoverPos)
				end
			end
		end)
	end

	local confirmed = false
	pcall(function()
		local maxAttempts = if config.MoveMode == "Teleport" then 2 else 1
		local nodeObj = targetInfo.node
		local itemKey = tostring(targetInfo.itemId or "")
		for attempt = 1, maxAttempts do
			if (not nodeObj or not nodeObj.Parent or not nodeObj:IsDescendantOf(workspace))
				or isNodeDepletedAttr(nodeObj)
				or not prompt.Parent
				or not prompt.Enabled
				or (itemKey ~= "" and getBagCountForItem(itemKey) > beforeBag)
			then
				confirmed = true
				break
			end
			if not stillActive() then
				break
			end
			if attempt > 1 then
				-- On retry, step closer if character drifted or stood near the edge of server prompt radius
				local cNow = LocalPlayer.Character
				local rNow = getRootPart()
				if cNow and rNow and targetInfo.pos then
					local distNow = (rNow.Position - targetInfo.pos).Magnitude
					if distNow > 4.2 or rNow.Anchored then
						local closePos = targetInfo.pos + Vector3.new(0, 2.2 * getCharacterScale(), 0)
						pcall(function()
							rNow.Anchored = false
							cNow:PivotTo(CFrame.new(closePos))
							rNow.AssemblyLinearVelocity = Vector3.zero
							rNow.AssemblyAngularVelocity = Vector3.zero
						end)
					end
				end
				-- Wait briefly in-place so delayed ServerHRP replication finishes before retry
				local waitEnd = os.clock() + 0.18
				while os.clock() < waitEnd and stillActive() and prompt.Parent and prompt.Enabled do
					lastLoopHeartbeat = os.clock()
					local rWait = getRootPart()
					if rWait then
						rWait.AssemblyLinearVelocity = Vector3.zero
						rWait.AssemblyAngularVelocity = Vector3.zero
					end
					task.wait(0.03)
				end
				if (not nodeObj or not nodeObj.Parent or not nodeObj:IsDescendantOf(workspace))
					or not prompt.Parent
					or not prompt.Enabled
					or (itemKey ~= "" and getBagCountForItem(itemKey) > beforeBag)
				then
					confirmed = true
					break
				end
				if not stillActive() then
					break
				end
			end

			fireOrHoldPrompt(prompt, stillActive, true, targetInfo.itemId)
			if confirmResourceLooted(targetInfo, beforeBag) then
				confirmed = true
				break
			end
		end
	end)

	if hoverConn then
		hoverConn:Disconnect()
		hoverConn = nil
	end
	if config.MoveMode == "Teleport" then
		releaseLootPhysics()
	end
	return confirmed
end

function Material:ScanNow(): string
	local matches, countsByName = scanMatchingNodes(true)
	local first = matches[1]
	if first then
		lastSummaryText = ("Found %d • Nearest: %s (%.0fm)"):format(#matches, first.name, first.dist)
		return lastSummaryText
	end
	local root = getRootPart()
	if root then
		local _, biomeKey, _, bDist = getBestBiomeForSelected(root.Position)
		if biomeKey and bDist then
			lastSummaryText = ("Direction to %s: %.0fm"):format(BIOME_LABELS[biomeKey] or biomeKey, bDist)
			return lastSummaryText
		end
	end
	local countTypes = 0
	for _ in pairs(countsByName) do
		countTypes += 1
	end
	if countTypes > 0 then
		lastSummaryText = ("No %s nearby (%d other types around)."):format(getSelectedItemsLabel(), countTypes)
	else
		lastSummaryText = "No materials found within scan radius."
	end
	return lastSummaryText
end

function Material:SetScanEsp(enabled: boolean)
	config.ScanEsp = enabled
	refreshLoopState()
end

function Material:SetShowBeam(enabled: boolean)
	config.ShowBeam = enabled
	refreshLoopState()
end

local function pivotCharacterSafely(destPos: Vector3, lookAtPos: Vector3?): boolean
	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = getRootPart()
	if not char or not hum or not root or hum.Health <= 0 then
		return false
	end

	local cam = workspace.CurrentCamera
	local relCam: CFrame? = nil
	if cam and (cam.CFrame.Position - root.Position).Magnitude <= 35 then
		relCam = root.CFrame:ToObjectSpace(cam.CFrame)
	end

	local flatLook = false
	local destCF: CFrame
	if lookAtPos then
		local flatTarget = Vector3.new(lookAtPos.X, destPos.Y, lookAtPos.Z)
		if (flatTarget - destPos).Magnitude > 1.2 then
			destCF = CFrame.lookAt(destPos, flatTarget)
			flatLook = true
		end
	end
	if not flatLook then
		destCF = CFrame.new(destPos) * (root.CFrame - root.CFrame.Position)
	end

	hum.Sit = false
	hum.PlatformStand = false
	root.Anchored = false
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero

	char:PivotTo(destCF)

	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	if cam then
		if relCam then
			cam.CFrame = root.CFrame * relCam
			cam.Focus = CFrame.new(destPos)
		else
			cam.CameraType = Enum.CameraType.Custom
			cam.CameraSubject = hum
			local camTarget = if lookAtPos then lookAtPos else (destPos + destCF.LookVector * 12)
			local camPos = destPos - destCF.LookVector * 12 + Vector3.new(0, 5, 0)
			if (camTarget - camPos).Magnitude > 0.25 then
				cam.CFrame = CFrame.lookAt(camPos, camTarget)
			end
			cam.Focus = CFrame.new(camTarget)
		end
	end
	pcall(function()
		hum:ChangeState(Enum.HumanoidStateType.Running)
	end)
	return true
end

local function getItemWorldTarget(itemId: string): { kind: string, dimId: string?, planetId: string?, portalCode: string?, needGolden: boolean, displayName: string }?
	if itemId == "" or itemId == "ALL" then
		return nil
	end
	local gd = getGameData()
	if not gd then
		return nil
	end
	local meta = gd.Items and gd.Items[itemId]
	if type(meta) ~= "table" then
		return nil
	end

	if meta.planet and tostring(meta.planet) ~= "" then
		local pId = tostring(meta.planet)
		local pMeta = gd.PlanetById and gd.PlanetById[pId]
		if type(pMeta) == "table" and pMeta.dim and tostring(pMeta.dim) ~= "" then
			local dId = tostring(pMeta.dim)
			return {
				kind = "planet",
				planetId = pId,
				dimId = dId,
				portalCode = DIM_TO_PORTAL_CODE[dId] or string.upper(dId),
				needGolden = false,
				displayName = tostring(pMeta.name or pId),
			}
		end
		return {
			kind = "planet",
			planetId = pId,
			dimId = "PLANET_" .. pId,
			portalCode = string.upper(pId),
			needGolden = true,
			displayName = tostring((type(pMeta) == "table" and pMeta.name) or pId),
		}
	end

	if meta.dim and tostring(meta.dim) ~= "" then
		local dId = tostring(meta.dim)
		local dMeta = gd.DimensionById and gd.DimensionById[dId]
		local needGold = (gd.GoldenPlaceIds and gd.GoldenPlaceIds[dId] == true) or (type(dMeta) == "table" and dMeta.outside == true) or false
		return {
			kind = "dim",
			dimId = dId,
			portalCode = DIM_TO_PORTAL_CODE[dId] or string.upper(dId),
			needGolden = needGold,
			displayName = tostring((type(dMeta) == "table" and dMeta.name) or dId),
		}
	end

	if EARTH_ITEMS[itemId] then
		local homeDim = tostring(LocalPlayer:GetAttribute("HomeDimension") or "C137")
		return {
			kind = "home",
			dimId = homeDim,
			portalCode = "C137",
			needGolden = false,
			displayName = "Earth (" .. homeDim .. ")",
		}
	end

	return nil
end

local function getWorldTargetFromId(rawId: string): { kind: string, dimId: string?, planetId: string?, portalCode: string?, needGolden: boolean, displayName: string }?
	local cleanId = tostring(rawId or "")
	if cleanId == "" then
		return nil
	end
	local homeDim = tostring(LocalPlayer:GetAttribute("HomeDimension") or "C137")
	if cleanId == "C137" or cleanId == "Earth" or cleanId == "HOME" or cleanId == homeDim then
		return {
			kind = "home",
			dimId = homeDim,
			portalCode = "C137",
			needGolden = false,
			displayName = "Earth (" .. homeDim .. ")",
		}
	end

	local gd = getGameData()
	local planetId = if cleanId:sub(1, 7) == "PLANET_" then cleanId:sub(8) else nil
	if not planetId and gd and type(gd.PlanetById) == "table" and gd.PlanetById[cleanId] then
		planetId = cleanId
	end
	if planetId then
		local pMeta = gd and gd.PlanetById and gd.PlanetById[planetId]
		if type(pMeta) == "table" and pMeta.dim and tostring(pMeta.dim) ~= "" then
			local dId = tostring(pMeta.dim)
			return {
				kind = "planet",
				planetId = planetId,
				dimId = dId,
				portalCode = DIM_TO_PORTAL_CODE[dId] or string.upper(dId),
				needGolden = false,
				displayName = tostring(pMeta.name or planetId),
			}
		end
		return {
			kind = "planet",
			planetId = planetId,
			dimId = "PLANET_" .. planetId,
			portalCode = string.upper(planetId),
			needGolden = true,
			displayName = tostring((type(pMeta) == "table" and pMeta.name) or planetId),
		}
	end

	-- Check if any planet maps to this dimension ID (e.g., PurgePlanet -> Ex01, Worldender -> Ex03)
	if gd and type(gd.Planets) == "table" then
		for _, p in ipairs(gd.Planets) do
			if type(p) == "table" and tostring(p.dim or "") == cleanId and p.id then
				local pId = tostring(p.id)
				return {
					kind = "planet",
					planetId = pId,
					dimId = cleanId,
					portalCode = DIM_TO_PORTAL_CODE[cleanId] or string.upper(cleanId),
					needGolden = false,
					displayName = tostring(p.name or cleanId),
				}
			end
		end
	end

	local dMeta = gd and gd.DimensionById and gd.DimensionById[cleanId]
	local needGold = (gd and gd.GoldenPlaceIds and gd.GoldenPlaceIds[cleanId] == true)
		or (type(dMeta) == "table" and dMeta.outside == true)
		or false
	return {
		kind = "dim",
		dimId = cleanId,
		portalCode = DIM_TO_PORTAL_CODE[cleanId] or string.upper(cleanId),
		needGolden = needGold,
		displayName = tostring((type(dMeta) == "table" and dMeta.name) or cleanId),
	}
end

local function isPlayerInWorldTarget(req: any): boolean
	if not req then
		return true
	end
	local curDim = tostring(LocalPlayer:GetAttribute("CurrentDimension") or "")
	local homeDim = tostring(LocalPlayer:GetAttribute("HomeDimension") or "C137")
	local inOrbit = LocalPlayer:GetAttribute("InOrbit") == true
	if inOrbit then
		return false
	end
	if req.kind == "home" then
		return curDim == "" or curDim == homeDim or curDim == "C137"
	elseif req.kind == "planet" then
		if curDim == ("PLANET_" .. tostring(req.planetId)) or curDim == tostring(req.planetId) or (req.dimId and curDim == req.dimId) then
			return true
		end
		if curDim == "" and req.planetId and workspace:FindFirstChild("Proc_PLANET_" .. tostring(req.planetId)) then
			return true
		end
		return false
	elseif req.kind == "dim" then
		return req.dimId ~= nil and curDim == req.dimId
	end
	return true
end

local function findOwnedPortalGun(requireGolden: boolean): (Tool?, string)
	local char = LocalPlayer.Character
	local bp = LocalPlayer:FindFirstChildOfClass("Backpack")
	local best: Tool? = nil
	local bestTier = -1

	local function scanContainer(c: Instance?)
		if not c then
			return
		end
		for _, ch in ipairs(c:GetChildren()) do
			if ch:IsA("Tool") then
				local tier = if ch.Name == "GoldenPortalGun" then 3 elseif ch.Name == "PortalGun" then 2 elseif ch.Name == "PortalGunJr" then 1 else -1
				if tier > bestTier then
					if not requireGolden or tier == 3 then
						bestTier = tier
						best = ch
					end
				end
			end
		end
	end

	scanContainer(char)
	scanContainer(bp)
	if best then
		return best, "ok"
	end
	if requireGolden then
		return nil, "Requires GoldenPortalGun"
	end
	return nil, "No PortalGun found in bag"
end

local function getGameSharedG(): { [any]: any }
	local okR, renv = pcall(function()
		return getrenv and getrenv()
	end)
	if okR and type(renv) == "table" and type(renv._G) == "table" then
		return renv._G
	end
	return _G
end

local function configurePortalGunTarget(code: string)
	local gameG = getGameSharedG()
	local setCodeFn = rawget(gameG, "PG_GunSetCode") or rawget(_G, "PG_GunSetCode")
	if type(setCodeFn) == "function" then
		pcall(setCodeFn, code)
	end
	pcall(function()
		LocalPlayer:SetAttribute("PortalPreset", nil)
		LocalPlayer:SetAttribute("PortalPreset", code)
	end)
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	if not pg then
		return
	end
	for _, uiName in ipairs({ "PortalGunUI", "PortalGunUILegacy" }) do
		local ui = pg:FindFirstChild(uiName)
		if ui then
			local modeVal = ui:FindFirstChild("PortalMode")
			if modeVal and modeVal:IsA("StringValue") then
				modeVal.Value = "dim"
			end
			local rangeVal = ui:FindFirstChild("PortalRange")
			if rangeVal and rangeVal:IsA("NumberValue") then
				rangeVal.Value = 30
			end
			local td = ui:FindFirstChild("TargetDimension")
			if td and td:IsA("StringValue") then
				td.Value = code
			end
			local scr = ui:FindFirstChild("Screen", true)
			if scr and scr:IsA("TextBox") then
				scr.Text = code
			end
			if td and td:IsA("StringValue") then
				td.Value = code
			end
		end
	end
end

local function crossPortalInstance(portalModel: Model, side: string, targetDimId: string?): (boolean, string)
	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = getRootPart()
	if not char or not hum or not root or hum.Health <= 0 then
		return false, "Character not ready"
	end
	local activePortal: Model? = portalModel
	local activeSide = side
	local cfAttr = if activePortal then activePortal:GetAttribute(activeSide .. "CF") else nil
	if typeof(cfAttr) ~= "CFrame" then
		return false, "Portal surface CFrame missing"
	end
	local initialPortalPos = cfAttr.Position
	local portalsFolder = workspace:FindFirstChild("Portals")

	teleportForceToken += 1
	stopFlightSession()
	teleportForceToken += 1
	releaseLootPhysics()
	hum.Sit = false
	hum.PlatformStand = false
	root.Anchored = false
	root.AssemblyAngularVelocity = Vector3.zero
	local origWalkSpeed = hum.WalkSpeed
	if hum.WalkSpeed < 20 then
		pcall(function()
			hum.WalkSpeed = 20
		end)
	end

	local function resolveGroundStandY(probePos: Vector3, fallbackY: number): number
		local filter = if portalsFolder then { char, portalsFolder } else { char }
		sharedFloorParams.FilterDescendantsInstances = filter
		local hit = workspace:Raycast(probePos + Vector3.new(0, 5, 0), Vector3.new(0, -22, 0), sharedFloorParams)
		if hit and hit.Instance then
			return hit.Position.Y + 3.0 * getCharacterScale()
		end
		return fallbackY
	end

	-- Compute front staging point (rel.Z = -5.5, aligned vertically inside the portal disc)
	local look0 = cfAttr.LookVector
	local isFloorPortal0 = math.abs(look0.Y) > 0.7
	local flatOut0 = Vector3.new(look0.X, 0, look0.Z)
	local outDir0 = if flatOut0.Magnitude > 0.05 then flatOut0.Unit else Vector3.new(0, 0, 1)
	local rawGroundY0 = resolveGroundStandY(cfAttr.Position + outDir0 * 4.5, cfAttr.Position.Y - 1.0)
	local standY0 = math.clamp(rawGroundY0, cfAttr.Position.Y - 1.8, cfAttr.Position.Y + 1.2)
	local stagingPos0 = Vector3.new(cfAttr.Position.X, standY0, cfAttr.Position.Z) + outDir0 * 5.5
	local initRel = cfAttr:PointToObjectSpace(root.Position)

	-- If character is far (>18m), behind the portal plane (initRel.Z > 0.2), or vertically out of disc alignment,
	-- position at the front approach spot (5.5m in front of the portal) before walking through on foot
	if (root.Position - cfAttr.Position).Magnitude > 18 or math.abs(initRel.Y) > 2.4 or initRel.Z > 0.2 then
		char:PivotTo(CFrame.lookAt(stagingPos0, Vector3.new(cfAttr.Position.X, standY0, cfAttr.Position.Z)))
		root.AssemblyLinearVelocity = Vector3.zero
		task.wait(0.08)
	end

	-- Walk-Through Loop: walk on foot from front of portal (rel.Z < 0) straight through the portal center (rel.Z > 0.05)
	local waitDeadline = os.clock() + 10.5
	local walkPhase = "enter" -- "stage_front" | "enter"
	local phaseSwitchClock = os.clock()
	local sentFallbackCross = false
	local pc = ReplicatedStorage:FindFirstChild("PortalCrossed")
	local homeDim = tostring(LocalPlayer:GetAttribute("HomeDimension") or "C137")

	local function hasReachedTargetDimension(): boolean
		local curDim = tostring(LocalPlayer:GetAttribute("CurrentDimension") or "")
		if not targetDimId or targetDimId == "" then
			return false
		end
		if curDim == targetDimId then
			return true
		end
		if (targetDimId == "C137" or targetDimId == "Earth" or targetDimId == homeDim) and (curDim == homeDim or curDim == "" or curDim == "C137") then
			return true
		end
		return false
	end

	while os.clock() < waitDeadline and not destroyed do
		if hasReachedTargetDimension() then
			pcall(function()
				hum:Move(Vector3.zero, false)
				hum.WalkSpeed = origWalkSpeed
			end)
			return true, ("Walked through portal to %s"):format(tostring(targetDimId))
		end

		char = LocalPlayer.Character
		hum = char and char:FindFirstChildOfClass("Humanoid")
		root = getRootPart()
		if not char or not hum or not root or hum.Health <= 0 then
			break
		end

		-- If a "pending" portal finished loading and was replaced by a linked portal at the same position, switch to it seamlessly
		if portalsFolder and (not activePortal or not activePortal.Parent or activePortal:GetAttribute("Kind") == "pending") then
			for _, child in ipairs(portalsFolder:GetChildren()) do
				if child:IsA("Model") and not child:GetAttribute("Closing") then
					local acf = child:GetAttribute("ACF")
					local bcf = child:GetAttribute("BCF")
					if typeof(acf) == "CFrame" and (acf.Position - initialPortalPos).Magnitude <= 5 then
						if child:GetAttribute("Linked") == true or activePortal == nil or not activePortal.Parent then
							activePortal = child
							activeSide = "A"
							break
						end
					elseif typeof(bcf) == "CFrame" and (bcf.Position - initialPortalPos).Magnitude <= 5 then
						activePortal = child
						activeSide = "B"
						break
					end
				end
			end
		end

		local curCF = if activePortal and activePortal.Parent then activePortal:GetAttribute(activeSide .. "CF") else nil
		if typeof(curCF) == "CFrame" then
			cfAttr = curCF
		end

		-- If PortalTravel's holdIn() anchored root while waiting for the other side to load, wait cleanly without fighting it
		if root.Anchored then
			lastCollectMsg = ("Portal loading %s..."):format(tostring(targetDimId or "destination"))
			task.wait(0.08)
			continue
		end

		hum.Sit = false
		hum.PlatformStand = false

		local look = cfAttr.LookVector
		isFloorPortal0 = math.abs(look.Y) > 0.7
		local flatOut = Vector3.new(look.X, 0, look.Z)
		local outDir = if flatOut.Magnitude > 0.05 then flatOut.Unit else outDir0
		local inDir = -outDir
		local portalWalkY = math.clamp(
			resolveGroundStandY(cfAttr.Position + outDir * 3.5, cfAttr.Position.Y - 1.0),
			cfAttr.Position.Y - 1.8,
			cfAttr.Position.Y + 1.2
		)
		local rel = cfAttr:PointToObjectSpace(root.Position)

		-- In PortalTravel.lua:
		--   rel.Z < 0 is in front of the portal (+LookVector side)
		--   rel.Z > 0.05 is through the portal plane (-LookVector side)
		--   math.sqrt(rel.X^2 + rel.Y^2) < size/2 - 0.3 (~3.95 studs) is required to trigger traverse()
		if walkPhase == "enter" and rel.Z > 2.2 then
			walkPhase = "stage_front"
			phaseSwitchClock = os.clock()
		elseif walkPhase == "stage_front" and (rel.Z <= -4.6 or os.clock() - phaseSwitchClock > 1.3) then
			walkPhase = "enter"
			phaseSwitchClock = os.clock()
		end

		local goalPos: Vector3
		if isFloorPortal0 then
			goalPos = Vector3.new(cfAttr.Position.X, portalWalkY, cfAttr.Position.Z)
		elseif walkPhase == "stage_front" then
			goalPos = Vector3.new(cfAttr.Position.X, portalWalkY, cfAttr.Position.Z) + outDir * 5.5
		else
			-- Walk straight through the center of the portal onto the -LookVector side (rel.Z = +2.8)
			goalPos = Vector3.new(cfAttr.Position.X, portalWalkY, cfAttr.Position.Z) + inDir * 2.8
		end

		local flatDelta = Vector3.new(goalPos.X - root.Position.X, 0, goalPos.Z - root.Position.Z)
		local walkDir = if flatDelta.Magnitude > 0.12 then flatDelta.Unit else inDir
		local faceDir = if walkPhase == "stage_front" then walkDir else inDir

		-- Keep vertical height within the portal disc if ground drops away
		local nextY = if not isFloorPortal0 and math.abs(root.Position.Y - portalWalkY) > 2.0 then portalWalkY else root.Position.Y
		local nextPos = Vector3.new(root.Position.X, nextY, root.Position.Z)

		lastCollectMsg = ("Walking through portal to %s..."):format(tostring(targetDimId or "world"))
		char:PivotTo(CFrame.lookAt(nextPos, nextPos + faceDir))
		pcall(function()
			hum:MoveTo(goalPos)
			hum:Move(walkDir, false)
		end)

		local curVel = root.AssemblyLinearVelocity
		local walkSpeed = math.max(hum.WalkSpeed, 20)
		if isFloorPortal0 and flatDelta.Magnitude < 2.2 then
			root.AssemblyLinearVelocity = Vector3.new(walkDir.X * 10, math.min(curVel.Y, -14), walkDir.Z * 10)
		else
			local vy = if math.abs(root.Position.Y - portalWalkY) > 1.5 then (portalWalkY - root.Position.Y) * 6 else math.max(curVel.Y, -2)
			root.AssemblyLinearVelocity = Vector3.new(walkDir.X * walkSpeed, vy, walkDir.Z * walkSpeed)
		end

		-- Fallback server cross notification if client physics crossed the plane on laggy executor
		if not sentFallbackCross and os.clock() > waitDeadline - 3.0 and pc and pc:IsA("RemoteEvent") and activePortal and activePortal.Parent then
			if math.abs(rel.Z) < 2.6 and math.sqrt(rel.X * rel.X + rel.Y * rel.Y) < 4.5 then
				sentFallbackCross = true
				pcall(function()
					pc:FireServer(activePortal, activeSide)
				end)
			end
		end

		task.wait(0.05)
	end

	pcall(function()
		if hum and hum.Parent then
			hum:Move(Vector3.zero, false)
			hum.WalkSpeed = origWalkSpeed
		end
	end)
	if hasReachedTargetDimension() then
		return true, ("Walked through portal to %s"):format(tostring(targetDimId))
	end
	return false, "Portal walk-through timed out"
end

local function findOpenPortalTo(targetDimId: string): (Model?, string?)
	local portals = workspace:FindFirstChild("Portals")
	if not portals or not targetDimId or targetDimId == "" then
		return nil, nil
	end
	for _, p in ipairs(portals:GetChildren()) do
		if p:IsA("Model") and not p:GetAttribute("Closing") then
			local dimB = tostring(p:GetAttribute("DimB") or "")
			local dimA = tostring(p:GetAttribute("DimA") or "")
			if p:GetAttribute("Linked") ~= false then
				if dimB == targetDimId and typeof(p:GetAttribute("ACF")) == "CFrame" then
					return p, "A"
				elseif dimA == targetDimId and typeof(p:GetAttribute("BCF")) == "CFrame" then
					return p, "B"
				end
			elseif p:GetAttribute("Kind") == "pending" and tostring(p:GetAttribute("Owner") or "") == LocalPlayer.Name and typeof(p:GetAttribute("ACF")) == "CFrame" then
				return p, "A"
			end
		end
	end
	return nil, nil
end

local function findChalkDoorForFroopy(): BasePart?
	local chalk = workspace:FindFirstChild("ChalkDoors")
	if chalk then
		for _, d in ipairs(chalk:GetDescendants()) do
			if d:IsA("BasePart") then
				return d
			end
		end
	end
	return nil
end

local function resolvePortalWalkDirection(root: BasePart, char: Model): (Vector3, Vector3)
	local baseLook = root.CFrame.LookVector
	local baseFlat = Vector3.new(baseLook.X, 0, baseLook.Z)
	baseFlat = if baseFlat.Magnitude > 0.05 then baseFlat.Unit else Vector3.new(0, 0, -1)

	local portalsFolder = workspace:FindFirstChild("Portals")
	sharedFloorParams.FilterDescendantsInstances = if portalsFolder then { char, portalsFolder } else { char }

	local angles = { 0, math.rad(45), math.rad(-45), math.rad(90), math.rad(-90), math.pi }
	for _, ang in ipairs(angles) do
		local cs, sn = math.cos(ang), math.sin(ang)
		local dir = Vector3.new(baseFlat.X * cs - baseFlat.Z * sn, 0, baseFlat.X * sn + baseFlat.Z * cs).Unit
		local origin = root.Position + Vector3.new(0, 1.5, 0)
		local wallHit = workspace:Raycast(origin, dir * 22, sharedFloorParams)
		if wallHit and wallHit.Instance and math.abs(wallHit.Normal.Y) < 0.45 and wallHit.Distance >= 6.5 then
			-- Found a clean vertical wall 6.5..22m ahead with walkable space in front of it
			return dir, wallHit.Position
		end
		-- Check if ground 10m ahead is solid for an open-air vertical portal
		local groundProbe = root.Position + dir * 10 + Vector3.new(0, 6, 0)
		local groundHit = workspace:Raycast(groundProbe, Vector3.new(0, -20, 0), sharedFloorParams)
		if (not wallHit or wallHit.Distance >= 12) and groundHit and groundHit.Instance and groundHit.Normal.Y >= 0.5 then
			return dir, origin + dir * 18
		end
	end

	return baseFlat, (root.Position + Vector3.new(0, 1.5, 0) + baseFlat * 16)
end

local function tryPortalGunToTarget(req: any): (boolean, string)
	if req.dimId == "FROOPYLAND" then
		local chalkPart = findChalkDoorForFroopy()
		local char = LocalPlayer.Character
		if chalkPart and char then
			releaseLootPhysics()
			char:PivotTo(CFrame.new(chalkPart.Position + Vector3.new(0, 2, 0)))
			task.wait(0.8)
			if isPlayerInWorldTarget(req) then
				return true, "Entered Froopyland via Magic Chalk door"
			end
		end
		return false, "Froopyland requires Magic Chalk door on Earth"
	end

	-- 1) Reuse any active portal in workspace pointing to req.dimId (walking through it!)
	if req.dimId then
		local exPortal, exSide = findOpenPortalTo(req.dimId)
		if exPortal and exSide then
			local okC, msgC = crossPortalInstance(exPortal, exSide, req.dimId)
			if okC then
				return true, msgC
			end
		end
	end

	-- 2) Equip owned PortalGun / GoldenPortalGun & shoot an upright vertical portal ahead
	local pgTool, pgErr = findOwnedPortalGun(req.needGolden == true)
	if not pgTool then
		return false, pgErr
	end
	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = getRootPart()
	if not char or not hum or not root or hum.Health <= 0 then
		return false, "Character not ready"
	end

	local fluid = tonumber(pgTool:GetAttribute("Fluid"))
	if fluid ~= nil and fluid <= 0 then
		local rf = ReplicatedStorage:FindFirstChild("ReloadFluid")
		if rf and rf:IsA("RemoteEvent") then
			pcall(function() rf:FireServer() end)
			task.wait(0.25)
		end
		fluid = tonumber(pgTool:GetAttribute("Fluid"))
		if fluid ~= nil and fluid <= 0 then
			return false, "Portal Gun out of fluid"
		end
	end

	local portalCode = tostring(req.portalCode or "")
	if portalCode == "" then
		return false, "Missing portal code"
	end
	configurePortalGunTarget(portalCode)

	if pgTool.Parent ~= char then
		pcall(function() hum:EquipTool(pgTool) end)
		task.wait(0.18)
	end
	configurePortalGunTarget(portalCode)

	local portalsFolder = workspace:FindFirstChild("Portals")
	local existingPortals: { [Instance]: boolean } = {}
	if portalsFolder then
		for _, child in ipairs(portalsFolder:GetChildren()) do
			existingPortals[child] = true
		end
	end

	-- Aim horizontally along walkable ground (or at a wall 6.5..22m ahead) so PortalPlacement spawns an upright vertical portal
	releaseLootPhysics()
	local flatFwd, aimSpot = resolvePortalWalkDirection(root, char)

	local cam = workspace.CurrentCamera
	if cam then
		cam.CameraType = Enum.CameraType.Custom
		cam.CameraSubject = hum
		local lookFrom = root.Position + Vector3.new(0, 2.5, 0) - flatFwd * 4
		if (aimSpot - lookFrom).Magnitude > 0.5 then
			cam.CFrame = CFrame.lookAt(lookFrom, aimSpot)
			cam.Focus = CFrame.new(aimSpot)
		end
	end
	char:PivotTo(CFrame.lookAt(root.Position, Vector3.new(aimSpot.X, root.Position.Y, aimSpot.Z)))

	local gameG = getGameSharedG()
	local prevAimLockExec = rawget(_G, "PG_AimLock")
	local prevAimLockGame = rawget(gameG, "PG_AimLock")
	local tempAimFn = function()
		return aimSpot
	end
	rawset(_G, "PG_AimLock", tempAimFn)
	if gameG ~= _G then
		rawset(gameG, "PG_AimLock", tempAimFn)
	end
	pcall(function()
		LocalPlayer:SetAttribute("AimCenter", true)
	end)
	task.wait(0.08)

	local function restoreAimLock()
		if rawget(_G, "PG_AimLock") == tempAimFn then
			rawset(_G, "PG_AimLock", prevAimLockExec)
		end
		if gameG ~= _G and rawget(gameG, "PG_AimLock") == tempAimFn then
			rawset(gameG, "PG_AimLock", prevAimLockGame)
		end
	end

	pcall(function()
		pgTool:Activate()
	end)
	local clickFn = rawget(_G, "mouse1click")
	if type(clickFn) ~= "function" then
		local okEnv, genv = pcall(function() return getgenv and getgenv() end)
		if okEnv and type(genv) == "table" and type(genv.mouse1click) == "function" then
			clickFn = genv.mouse1click
		end
	end
	if type(clickFn) == "function" then
		pcall(clickFn)
	end
	task.delay(0.12, function()
		pcall(function()
			if pgTool and pgTool.Parent == char then
				pgTool:Deactivate()
			end
		end)
	end)

	local spawnedPortal: Model? = nil
	local retriedActivate = false
	local findDeadline = os.clock() + 3.8
	while os.clock() < findDeadline and not destroyed do
		if portalsFolder then
			for _, child in ipairs(portalsFolder:GetChildren()) do
				if child:IsA("Model") and not existingPortals[child] and not child:GetAttribute("Closing") then
					local owner = tostring(child:GetAttribute("Owner") or "")
					local acf = child:GetAttribute("ACF")
					local nearShot = typeof(acf) == "CFrame" and (acf.Position - root.Position).Magnitude <= 45
					if (owner == "" or owner == LocalPlayer.Name) and (nearShot or typeof(acf) == "CFrame") then
						spawnedPortal = child
						break
					end
				end
			end
		end
		if spawnedPortal then
			break
		end
		if isPlayerInWorldTarget(req) then
			restoreAimLock()
			return true, ("Entered %s via Portal Gun"):format(req.displayName)
		end
		if not retriedActivate and (os.clock() - (findDeadline - 3.8)) > 0.40 then
			retriedActivate = true
			pcall(function()
				pgTool:Activate()
			end)
			pcall(function()
				local vim = game:GetService("VirtualInputManager")
				local vp = if cam then cam.ViewportSize else Vector2.new(800, 600)
				vim:SendMouseButtonEvent(vp.X * 0.5, vp.Y * 0.5, 0, true, game, 1)
				task.wait(0.03)
				vim:SendMouseButtonEvent(vp.X * 0.5, vp.Y * 0.5, 0, false, game, 1)
			end)
		end
		task.wait(0.06)
	end
	restoreAimLock()

	if not spawnedPortal then
		return false, ("Portal did not open for %s (%s)"):format(req.displayName, portalCode)
	end

	return crossPortalInstance(spawnedPortal, "A", req.dimId)
end

local function resolveWorldOriginPosition(req: any): (Vector3?, string)
	local keys: { string } = {}
	if req.dimId and tostring(req.dimId) ~= "" then
		table.insert(keys, tostring(req.dimId))
	end
	if req.planetId and tostring(req.planetId) ~= "" then
		local pKey = "PLANET_" .. tostring(req.planetId)
		if not table.find(keys, pKey) then
			table.insert(keys, pKey)
		end
		if not table.find(keys, tostring(req.planetId)) then
			table.insert(keys, tostring(req.planetId))
		end
	end

	local wi = getWorldInfo()
	local wo = ReplicatedStorage:FindFirstChild("WorldOrigins")
	local db = ReplicatedStorage:FindFirstChild("DimensionBounds")

	for _, k in ipairs(keys) do
		local proc = workspace:FindFirstChild("Proc_" .. k)
		if proc then
			local zc = proc:GetAttribute("ZoneCenter")
			if typeof(zc) == "Vector3" then
				return zc, k
			end
		end
		if wi and type(wi.origin) == "function" then
			local okO, pos = pcall(wi.origin, k)
			if okO and typeof(pos) == "Vector3" then
				return pos, k
			end
		end
		local cleanKey = k:gsub("[^%w_]", "_"):sub(1, 88)
		if wo then
			local attr = wo:GetAttribute(cleanKey)
			if typeof(attr) == "Vector3" then
				return attr, k
			end
		end
		if db then
			local cAttr = db:GetAttribute(cleanKey .. "_C")
			if typeof(cAttr) == "Vector3" then
				return cAttr, k
			end
		end
		local dimFolder = workspace:FindFirstChild("Dim_" .. k)
		if dimFolder then
			if dimFolder:IsA("Model") then
				local okP, cf = pcall(function()
					return dimFolder:GetPivot()
				end)
				if okP and cf then
					return cf.Position, k
				end
			end
			local part = dimFolder:FindFirstChildWhichIsA("BasePart", true)
			if part then
				return part.Position + Vector3.new(0, part.Size.Y * 0.5 + 4, 0), k
			end
		end
	end

	return nil, tostring(req.dimId or (req.planetId and ("PLANET_" .. tostring(req.planetId))) or "C137")
end

local function directCoordinateWarpToWorld(req: any): (boolean, string)
	local originPos, targetDimKey = resolveWorldOriginPosition(req)
	if not originPos then
		return false, ("No world coordinates found for %s"):format(tostring(req.displayName))
	end

	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = getRootPart()
	if not char or not hum or not root or hum.Health <= 0 then
		return false, "Character not ready"
	end

	stopFlightSession()
	releaseLootPhysics()
	hum.Sit = false
	hum.PlatformStand = false
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero

	pcall(function()
		LocalPlayer:SetAttribute("InOrbit", nil)
		if targetDimKey ~= "" then
			LocalPlayer:SetAttribute("CurrentDimension", targetDimKey)
		end
	end)

	for _, prefix in ipairs({ "Dim_", "Proc_" }) do
		local container = workspace:FindFirstChild(prefix .. targetDimKey)
		if container then
			for _, d in ipairs(container:GetDescendants()) do
				if d:IsA("BasePart") and d.LocalTransparencyModifier > 0.5 then
					d.LocalTransparencyModifier = 0
				end
			end
		end
	end

	local stagePos = originPos + Vector3.new(0, 8, 0)
	local groundHit: RaycastResult? = nil
	pcall(function()
		root.Anchored = true
		char:PivotTo(CFrame.new(stagePos))
		safeRequestStreamAround(originPos, 3.0, 1.0)

		local spaceLocal = workspace:FindFirstChild("SpaceLocal")
		sharedFloorParams.FilterDescendantsInstances = if spaceLocal then { char, spaceLocal } else { char }

		local deadline = os.clock() + 1.2
		while os.clock() < deadline and not destroyed do
			local hit = workspace:Raycast(originPos + Vector3.new(0, 260, 0), Vector3.new(0, -620, 0), sharedFloorParams)
			if hit and hit.Instance then
				groundHit = hit
				break
			end
			task.wait(0.06)
		end

		local scale = getCharacterScale()
		local finalSpot = if groundHit then (groundHit.Position + Vector3.new(0, 3.8 * scale, 0)) else (originPos + Vector3.new(0, 4.5 * scale, 0))
		pivotCharacterSafely(finalSpot, finalSpot + Vector3.new(0, 0, -10))
	end)
	root = getRootPart()
	if root and root.Parent then
		root.Anchored = false
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end

	return true, ("Teleported to %s (%s)"):format(tostring(req.displayName), targetDimKey)
end

local function bypassViaPlanetTravel(planetId: string, labelName: string): (boolean, string)
	local pt = ReplicatedStorage:FindFirstChild("PlanetTravel")
	if not pt or not pt:IsA("RemoteFunction") then
		return false, "RemoteFunction PlanetTravel not found"
	end

	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = getRootPart()
	if not char or not hum or not root or hum.Health <= 0 then
		return false, "Character not ready"
	end

	releaseLootPhysics()
	hum.Sit = false
	hum.PlatformStand = false
	root.Anchored = false
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero

	local okEnter, destPos, auxInfo = safeInvokeServer(pt, 1.8, "enter", planetId)

	-- If server requires Orbit state first, leave current gravity well briefly then enter target planet
	if (not okEnter or typeof(destPos) ~= "Vector3") and LocalPlayer:GetAttribute("InOrbit") ~= true then
		safeInvokeServer(pt, 1.2, "leave")
		task.wait(0.15)
		okEnter, destPos, auxInfo = safeInvokeServer(pt, 1.8, "enter", planetId)
	end

	if not okEnter or typeof(destPos) ~= "Vector3" then
		return false, ("Planet bypass denied for %s: %s"):format(labelName, tostring(auxInfo or destPos or "unavailable"))
	end

	local dropPos = destPos - Vector3.new(0, 66, 0)
	pcall(function()
		root.Anchored = true
		char:PivotTo(CFrame.new(dropPos))
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero

		safeRequestStreamAround(dropPos, 4.0, 1.2)

		local spaceLocal = workspace:FindFirstChild("SpaceLocal")
		sharedFloorParams.FilterDescendantsInstances = if spaceLocal then { char, spaceLocal } else { char }

		local groundHit: RaycastResult? = nil
		local deadline = os.clock() + 5.0
		while os.clock() < deadline and not destroyed do
			local hit = workspace:Raycast(dropPos + Vector3.new(0, 500, 0), Vector3.new(0, -2200, 0), sharedFloorParams)
			if hit and hit.Instance then
				if hit.Instance == workspace.Terrain or (hit.Instance:IsA("BasePart") and hit.Instance.Anchored and hit.Instance.Size.X * hit.Instance.Size.Z >= 64) then
					groundHit = hit
					break
				end
			end
			task.wait(0.08)
		end

		local finalSpot = if groundHit then (groundHit.Position + Vector3.new(0, 4.5 * getCharacterScale(), 0)) else dropPos
		pcall(function()
			LocalPlayer:SetAttribute("InOrbit", nil)
		end)
		pivotCharacterSafely(finalSpot, finalSpot + Vector3.new(0, 0, -10))
	end)
	root = getRootPart()
	if root and root.Parent then
		root.Anchored = false
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end

	return true, ("Bypassed to planet %s"):format(labelName)
end

local function travelToWorldForMaterial(req: any): (boolean, string)
	if isPlayerInWorldTarget(req) then
		return true, "Already in " .. req.displayName
	end

	if req.kind == "home" then
		local okH, msgH = Material:ForceSendHomeNow()
		return okH, msgH
	end

	local mode = config.TravelMethod
	if req.kind == "planet" and req.planetId then
		if mode == "PortalGunOnly" then
			local okP, msgP = tryPortalGunToTarget(req)
			if okP then
				return true, msgP
			end
			return bypassViaPlanetTravel(req.planetId, req.displayName)
		elseif mode == "BypassOnly" then
			local okB, msgB = bypassViaPlanetTravel(req.planetId, req.displayName)
			if okB then
				return true, msgB
			end
			return false, msgB
		else
			-- SmartAuto: Instant PlanetTravel bypass first (no Golden gun / Cruiser flight needed), fallback Portal Gun -> Coordinate Warp
			local okB, msgB = bypassViaPlanetTravel(req.planetId, req.displayName)
			if okB then
				return true, msgB
			end
			local okP, msgP = tryPortalGunToTarget(req)
			if okP then
				return true, msgP
			end
			local okW, msgW = directCoordinateWarpToWorld(req)
			if okW then
				return true, msgW
			end
			return false, msgP
		end
	end

	if req.kind == "dim" then
		local okP, msgP = tryPortalGunToTarget(req)
		if okP then
			return true, msgP
		end
		if mode ~= "PortalGunOnly" then
			local okW, msgW = directCoordinateWarpToWorld(req)
			if okW then
				return true, msgW
			end
		end
		return false, msgP
	end

	return false, "Unsupported world target"
end

local function getProcExploreWaypoint(originPos: Vector3): (Vector3?, string?, Vector3?)
	local curDim = tostring(LocalPlayer:GetAttribute("CurrentDimension") or "")
	if curDim == "" then
		return nil, nil, nil
	end
	local proc = workspace:FindFirstChild("Proc_" .. curDim)
	if not proc then
		return nil, nil, nil
	end
	local zc = proc:GetAttribute("ZoneCenter")
	local zh = proc:GetAttribute("ZoneHalf")
	if typeof(zc) ~= "Vector3" or typeof(zh) ~= "Vector3" then
		return nil, nil, nil
	end
	exploreStepIdx = (exploreStepIdx % 12) + 1
	local ring = math.floor((exploreStepIdx - 1) / 4) -- 0 = inner, 1 = mid, 2 = outer
	local frac = if ring == 0 then 0.25 elseif ring == 1 then 0.46 else 0.65
	local ang = ((exploreStepIdx - 1) % 4) * (math.pi * 0.5) + ring * (math.pi * 0.25)
	local radius = math.clamp(math.min(zh.X, zh.Z) * frac, 120, 1400)
	local targetPos = Vector3.new(zc.X + math.cos(ang) * radius, originPos.Y, zc.Z + math.sin(ang) * radius)
	return targetPos, curDim, zc
end

local function hasSelectedItemOnCurrentWorld(): boolean
	if config.SelectedItems["ALL"] == true or #config.SelectedItemList == 0 then
		return true
	end
	for _, id in ipairs(config.SelectedItemList) do
		local req = getItemWorldTarget(id)
		if not req or isPlayerInWorldTarget(req) then
			return true
		end
	end
	return false
end

local function pickWorldReqForSelectedItems(forceRotate: boolean): (any?, string?)
	if config.SelectedItems["ALL"] or #config.SelectedItemList == 0 then
		return nil, nil
	end
	local offWorldReqs: { { req: any, itemId: string } } = {}
	local inWorldReq: any = nil
	local inWorldId: string? = nil

	for _, id in ipairs(config.SelectedItemList) do
		local req = getItemWorldTarget(id)
		if req then
			if isPlayerInWorldTarget(req) then
				if not inWorldReq then
					inWorldReq = req
					inWorldId = id
				end
			else
				table.insert(offWorldReqs, { req = req, itemId = id })
			end
		end
	end

	if not forceRotate and inWorldReq then
		return inWorldReq, inWorldId
	end
	if #offWorldReqs > 0 then
		config.ItemCycleIdx = ((config.ItemCycleIdx - 1) % #offWorldReqs) + 1
		local chosen = offWorldReqs[config.ItemCycleIdx]
		config.ItemCycleIdx = (config.ItemCycleIdx % #offWorldReqs) + 1
		return chosen.req, chosen.itemId
	end
	return inWorldReq, inWorldId
end

local function startAutoLootWorker(myToken: number)
	autoLoopRunning = true
	local nowStart = os.clock()
	lastLoopHeartbeat = nowStart
	lastProgressClock = nowStart
	if lastLootSuccessClock == 0 then
		lastLootSuccessClock = nowStart
	end

	local loopDim = LocalPlayer:GetAttribute("CurrentDimension")
	local loopCharRef: Model? = LocalPlayer.Character
	local emptyExploreCycles = 0
	local skippedStarveCycles = 0

	task.spawn(function()
		while config.AutoCollect and myToken == autoLoopToken and not destroyed do
			lastLoopHeartbeat = os.clock()
			local stepWait = 0.05

			local stepOk, stepErr = pcall(function()
				-- Yield cleanly if Force Home / Quick Interact teleport is currently in progress (auto-clears stale >16s lock)
				if isTeleportLockActive() then
					releaseLootPhysics()
					lastCollectMsg = "Paused for Teleport..."
					lastProgressClock = os.clock()
					stepWait = 0.15
					return
				end

				-- Ensure ProximityPromptService was not left disabled by an external UI/script
				ensurePromptsServiceReady()

				-- Reset skip/cache cleanly if player dimension changed
				local curDimNow = LocalPlayer:GetAttribute("CurrentDimension")
				if curDimNow ~= loopDim then
					loopDim = curDimNow
					pruneNodeCaches(true)
					consecutiveLootFails = 0
					stallRecoveryCount = 0
					emptyExploreCycles = 0
					skippedStarveCycles = 0
					exploreStepIdx = 0
					lastProgressClock = os.clock()
					releaseLootPhysics()
				end

				-- Handle Character death / respawn / missing HRP cleanly
				local charNow = LocalPlayer.Character
				local humNow = charNow and charNow:FindFirstChildOfClass("Humanoid")
				local rootNow = getRootPart()
				if charNow ~= loopCharRef then
					loopCharRef = charNow
					charCachedRef = nil
					table.clear(charPartsCache)
					table.clear(skippedNodes)
					table.clear(nodeFailCounts)
					table.clear(nodeFailAt)
					consecutiveLootFails = 0
					skippedStarveCycles = 0
					lastProgressClock = os.clock()
					releaseLootPhysics()
				end
				if not charNow or not humNow or not rootNow or humNow.Health <= 0 then
					releaseLootPhysics()
					lastCollectMsg = "Waiting for character..."
					lastProgressClock = os.clock()
					stepWait = 0.35
					return
				end

				-- Unstick character if anchored/ragdolled/frozen outside active portal transition
				if rootNow.Anchored and not teleportInProgress then
					releaseLootPhysics()
				end

				-- Periodic cache/blacklist pruning on long sessions
				if (os.clock() - lastPruneClock) >= 8.0 then
					pruneNodeCaches(false)
				end

				local activeWorldReq, activeWorldItem = nil, nil
				if config.AutoCrossPlanet then
					activeWorldReq, activeWorldItem = pickWorldReqForSelectedItems(emptyExploreCycles >= 2)
				end
				local needWorldTravel = activeWorldReq ~= nil and not isPlayerInWorldTarget(activeWorldReq)
				local matches, _, skippedMatchCount = scanMatchingNodes(false)
				if needWorldTravel and #matches > 0 then
					local safeMatches = {}
					for _, m in ipairs(matches) do
						if isPositionSafeForDimension(m.pos, false) then
							table.insert(safeMatches, m)
						end
					end
					matches = safeMatches
				end

				-- Anti-blacklist starvation: if every matching node nearby is blacklisted, clear skips and recover
				if #matches == 0 and skippedMatchCount > 0 then
					skippedStarveCycles += 1
					if skippedStarveCycles >= 3 or (os.clock() - lastProgressClock) >= 10.0 then
						skippedStarveCycles = 0
						pruneNodeCaches(true)
						consecutiveLootFails = 0
						recoverFromLootHang("Watchdog: cleared skipped nodes, retrying...")
						matches, _, skippedMatchCount = scanMatchingNodes(false)
					end
				else
					skippedStarveCycles = 0
				end

				lastNearbyMatchCount = #matches

				-- In-loop zero-progress stall watchdog
				local stallElapsed = os.clock() - lastProgressClock
				if #matches > 0 and stallElapsed >= 15.0 then
					stallRecoveryCount += 1
					pruneNodeCaches(true)
					consecutiveLootFails = 0
					recoverFromLootHang("Watchdog: resetting stalled loot state...")
					if stallRecoveryCount >= 2 then
						local rUnstick = getRootPart()
						if rUnstick then
							pivotCharacterSafely(rUnstick.Position + Vector3.new(0, 2.5, 0), nil)
						end
					end
					lastProgressClock = os.clock()
					stepWait = 0.20
					return
				elseif #matches == 0 and stallElapsed >= 30.0 then
					pruneNodeCaches(true)
					holdNeedsRealHold = false
					holdFailStreak = 0
					exploreStepIdx = 0
					lastProgressClock = os.clock()
				end

				local target = matches[1]
				if not target then
					releaseLootPhysics()
					local root = getRootPart()

					-- Auto Cross-Planet / Cross-Dimension travel when selected item(s) belong to another world
					if config.AutoCrossPlanet and not config.SelectedItems["ALL"] then
						local worldReq, worldItemId = activeWorldReq, activeWorldItem
						if not worldReq then
							worldReq, worldItemId = pickWorldReqForSelectedItems(emptyExploreCycles >= 2)
						end
						if worldReq and not isPlayerInWorldTarget(worldReq) then
							local nowClock = os.clock()
							if lastTravelAttemptClock == 0 or (nowClock - lastTravelAttemptClock) >= 4.0 then
								lastTravelAttemptClock = nowClock
								lastCollectMsg = ("Traveling to %s..."):format(worldReq.displayName)
								local okTr, msgTr = travelToWorldForMaterial(worldReq)
								lastCollectMsg = msgTr
								if okTr then
									pruneNodeCaches(true)
									exploreStepIdx = 0
									emptyExploreCycles = 0
									lastProgressClock = os.clock()
									stepWait = 0.65
									return
								end
							else
								lastCollectMsg = ("Waiting to travel to %s..."):format(worldReq.displayName)
							end
						elseif worldReq and isPlayerInWorldTarget(worldReq) and root then
							emptyExploreCycles += 1
							local expPos, expDim, zoneCenter = getProcExploreWaypoint(root.Position)
							if expPos and expDim then
								local useTp = (config.MoveMode == "Teleport")
								lastCollectMsg = ("Exploring %s for %s..."):format(expDim, if worldItemId then getItemMeta(worldItemId) else getSelectedItemsLabel())
								if useTp then
									safeRequestStreamAround(expPos, 2.0, 0.9, function()
										return config.AutoCollect and myToken == autoLoopToken and not destroyed
									end)
									local spaceLocal = workspace:FindFirstChild("SpaceLocal")
									sharedFloorParams.FilterDescendantsInstances = if spaceLocal then { charNow, spaceLocal } else { charNow }
									local baseY = if zoneCenter then math.max(expPos.Y, zoneCenter.Y) else expPos.Y
									local candidates = if zoneCenter then { expPos, zoneCenter:Lerp(expPos, 0.45), zoneCenter } else { expPos }
									local groundedSpot: Vector3? = nil
									for _, candXZ in ipairs(candidates) do
										local hit = workspace:Raycast(Vector3.new(candXZ.X, baseY + 120, candXZ.Z), Vector3.new(0, -320, 0), sharedFloorParams)
										if hit and hit.Instance and hit.Normal.Y >= 0.5 then
											local spot = hit.Position + Vector3.new(0, 3.5 * getCharacterScale(), 0)
											if isPositionSafeForDimension(spot, false) then
												groundedSpot = spot
												break
											end
										end
									end
									if groundedSpot then
										pivotCharacterSafely(groundedSpot, groundedSpot + Vector3.new(0, 0, -10))
									end
								else
									flyTowardsTarget(expPos, 18, myToken, nil, nil, true)
								end
								stepWait = 0.50
								return
							end
						end
					end

					if root then
						local _, biomeKey, bPos, bDist = getBestBiomeForSelected(root.Position)
						if biomeKey and bPos and bDist then
							local useTp = (config.MoveMode == "Teleport")
							local useFly = (config.MoveMode == "FlyNoclip" or config.MoveMode == "FlySolid")
							lastCollectMsg = ("%s %s (%.0fm)..."):format(
								if useTp then "Teleporting to" elseif useFly then "Flying to" else "Walking to",
								BIOME_LABELS[biomeKey] or biomeKey,
								bDist
							)
							local stepDir = (bPos - root.Position) * Vector3.new(1, 0, 1)
							local hopDist = math.min(if useTp then 190 elseif useFly then 140 else 60, stepDir.Magnitude)
							if hopDist > 5 then
								local hopPos = root.Position + stepDir.Unit * hopDist
								if useTp then
									if isPositionSafeForDimension(hopPos, false) then
										safeRequestStreamAround(hopPos, 1.5, 0.75, function()
											return config.AutoCollect and myToken == autoLoopToken and not destroyed
										end)
										local safeHop = computeSafeLootStandPos(hopPos, nil, 10)
										pivotCharacterSafely(safeHop, bPos)
									end
								elseif useFly then
									flyTowardsTarget(hopPos, 16, myToken, nil, nil, true)
								else
									moveTowardsTarget(hopPos, 8, myToken, nil)
								end
							end
							stepWait = 0.25
							return
						end

						-- Sweep chunks on the current procedural planet/dimension for ALL or current-world selected materials
						if hasSelectedItemOnCurrentWorld() then
							local expPos, expDim, zoneCenter = getProcExploreWaypoint(root.Position)
							if expPos and expDim then
								lastCollectMsg = ("Sweeping %s for %s..."):format(expDim, getSelectedItemsLabel())
								safeRequestStreamAround(expPos, 2.0, 0.9, function()
									return config.AutoCollect and myToken == autoLoopToken and not destroyed
								end)
								local spaceLocal = workspace:FindFirstChild("SpaceLocal")
								sharedFloorParams.FilterDescendantsInstances = if spaceLocal then { charNow, spaceLocal } else { charNow }
								local baseY = if zoneCenter then math.max(expPos.Y, zoneCenter.Y) else expPos.Y
								local candidates = if zoneCenter then { expPos, zoneCenter:Lerp(expPos, 0.45), zoneCenter } else { expPos }
								local groundedSpot: Vector3? = nil
								for _, candXZ in ipairs(candidates) do
									local hit = workspace:Raycast(Vector3.new(candXZ.X, baseY + 120, candXZ.Z), Vector3.new(0, -320, 0), sharedFloorParams)
									if hit and hit.Instance and hit.Normal.Y >= 0.5 then
										local spot = hit.Position + Vector3.new(0, 3.5 * getCharacterScale(), 0)
										if isPositionSafeForDimension(spot, false) then
											groundedSpot = spot
											break
										end
									end
								end
								if groundedSpot then
									pivotCharacterSafely(groundedSpot, groundedSpot + Vector3.new(0, 0, -10))
								end
								stepWait = 0.50
								return
							end
						end
					end

					stopFlightSession()
					lastCollectMsg = ("Waiting for %s..."):format(getSelectedItemsLabel())
					stepWait = 0.55
					return
				end

				emptyExploreCycles = 0
				local moveMode = config.MoveMode
				local useTp = (moveMode == "Teleport")
				local useFly = (moveMode == "FlyNoclip" or moveMode == "FlySolid")
				local maxAct = if target.prompt then (target.prompt.MaxActivationDistance or 10) else 8
				local reachDist = if target.prompt then math.max(5.5, maxAct - 1.5) else 6.5

				local reached = false
				local moveReason = ""
				if useTp then
					lastCollectMsg = ("Teleporting to %s (%.0fm)"):format(target.name, target.dist)
					reached, moveReason = teleportToLootNode(target.pos, myToken, target.node, target.prompt)
				elseif useFly then
					lastCollectMsg = ("Flying to %s (%.0fm)"):format(target.name, target.dist)
					reached, moveReason = flyTowardsTarget(target.pos, reachDist, myToken, target.node, target.prompt, false)
				else
					lastCollectMsg = ("Walking to %s (%.0fm)"):format(target.name, target.dist)
					reached = moveTowardsTarget(target.pos, reachDist, myToken, target.node)
				end

				if not config.AutoCollect or myToken ~= autoLoopToken or destroyed then
					releaseLootPhysics()
					stepWait = 0
					return
				end

				if moveReason == "dead" or moveReason == "stopped" then
					releaseLootPhysics()
					lastProgressClock = os.clock()
					stepWait = 0.25
					return
				end

				if moveReason == "retarget" or moveReason == "gone" or moveReason == "disabled" then
					releaseLootPhysics()
					nodeInfoCache[target.node] = nil
					stepWait = 0.03
					return
				end

				if moveReason == "unsafe" then
					releaseLootPhysics()
					skippedNodes[target.node] = os.clock() + 30
					stepWait = 0.04
					return
				end

				if reached then
					-- Re-resolve prompt on arrival if node was streamed in without a cached prompt
					if (not target.prompt or not target.prompt.Parent) and target.node and target.node.Parent then
						local aPart, freshP, freshPos = resolveNodePartAndPrompt(target.node, true)
						if freshP then
							target.prompt = freshP
						end
						if aPart then target.anchorPart = aPart end
						if freshPos then target.pos = freshPos end
					end

					if target.prompt and target.prompt.Parent and target.prompt.Enabled then
						lastCollectMsg = ("Looting %s..."):format(target.name)
						local okPick = triggerPromptSafe(target, myToken)
						if okPick then
							collectedCount += 1
							consecutiveLootFails = 0
							stallRecoveryCount = 0
							lastLootSuccessClock = os.clock()
							lastProgressClock = os.clock()
							nodeFailCounts[target.node] = nil
							nodeFailAt[target.node] = nil
							skippedNodes[target.node] = nil
							nodeInfoCache[target.node] = nil
							lastCollectMsg = ("Collected %s (Total: %d)"):format(target.name, collectedCount)
						else
							local nowFail = os.clock()
							local fCount = (nodeFailCounts[target.node] or 0) + 1
							nodeFailCounts[target.node] = fCount
							nodeFailAt[target.node] = nowFail
							nodeInfoCache[target.node] = nil
							local skipSecs = if fCount == 1 then 8 elseif fCount == 2 then 16 else 30
							skippedNodes[target.node] = nowFail + skipSecs
							lastCollectMsg = ("Skipped stuck node: %s"):format(target.name)
							consecutiveLootFails += 1
							if consecutiveLootFails >= 3 then
								consecutiveLootFails = 0
								recoverFromLootHang("Auto-recovered from prompt hang...")
							end
						end
					else
						-- Arrived at node but prompt is gone/disabled (already harvested or depleted)
						releaseLootPhysics()
						nodeInfoCache[target.node] = nil
						skippedNodes[target.node] = os.clock() + 12
						stepWait = 0.04
						return
					end
				else
					releaseLootPhysics()
					local nowFail = os.clock()
					local fCount = (nodeFailCounts[target.node] or 0) + 1
					nodeFailCounts[target.node] = fCount
					nodeFailAt[target.node] = nowFail
					nodeInfoCache[target.node] = nil
					local skipSecs = if fCount == 1 then 8 elseif fCount == 2 then 16 else 30
					skippedNodes[target.node] = nowFail + skipSecs
					lastCollectMsg = ("Skipped unreachable node: %s"):format(target.name)
					consecutiveLootFails += 1
					if consecutiveLootFails >= 3 then
						consecutiveLootFails = 0
						recoverFromLootHang("Auto-recovered from stuck node...")
					end
				end

				stepWait = if useTp then (if lowEndMode then math.max(config.LootDelay, 0.08) else config.LootDelay) else 0.08
			end)

			if not stepOk then
				releaseLootPhysics()
				pruneNodeCaches(true)
				consecutiveLootFails += 1
				lastCollectMsg = "Recovered from loop error; retrying..."
				stepWait = 0.25
			end

			if stepWait > 0 and config.AutoCollect and myToken == autoLoopToken and not destroyed then
				task.wait(stepWait)
			end
		end

		if myToken == autoLoopToken then
			autoLoopRunning = false
		end
		stopFlightSession()
		releaseLootPhysics()
	end)
end

local function startAutoLootWatchdog(watchSessionId: number)
	task.spawn(function()
		while config.AutoCollect and watchSessionId == autoWatchdogToken and not destroyed do
			task.wait(2.5)
			if not config.AutoCollect or watchSessionId ~= autoWatchdogToken or destroyed then
				break
			end
			local heartbeatAge = os.clock() - lastLoopHeartbeat
			if (not autoLoopRunning) or heartbeatAge > 12.0 then
				-- External watchdog detected a frozen yield or dead worker: reset state and relaunch cleanly
				if teleportInProgress and teleportInProgressSince > 0 and (os.clock() - teleportInProgressSince) > 16.0 then
					releaseTeleportLock()
				end
				stopFlightSession()
				releaseLootPhysics()
				ensurePromptsServiceReady()
				pruneNodeCaches(true)
				consecutiveLootFails = 0
				holdNeedsRealHold = false
				holdFailStreak = 0
				stallRecoveryCount += 1
				autoLoopToken += 1
				lastCollectMsg = "Watchdog restarted stalled Auto Loot..."
				startAutoLootWorker(autoLoopToken)
			end
		end
	end)
end

function Material:SetAutoCollect(enabled: boolean)
	if enabled and config.AutoCollect and autoLoopRunning and (os.clock() - lastLoopHeartbeat) < 5.0 then
		return
	end
	config.AutoCollect = enabled == true
	autoLoopToken += 1
	autoWatchdogToken += 1
	local myToken = autoLoopToken
	local myWatch = autoWatchdogToken
	if not config.AutoCollect then
		autoLoopRunning = false
		stopFlightSession()
		releaseLootPhysics()
		lastCollectMsg = "Disabled"
		return
	end

	pruneNodeCaches(true)
	consecutiveLootFails = 0
	stallRecoveryCount = 0
	holdNeedsRealHold = false
	holdFailStreak = 0
	lastLootSuccessClock = os.clock()
	lastProgressClock = os.clock()
	lastCollectMsg = "Scanning..."

	startAutoLootWorker(myToken)
	startAutoLootWatchdog(myWatch)
end

function Material:SetMoveMode(mode: string)
	if mode == "Teleport" or mode == "FlyNoclip" or mode == "FlySolid" or mode == "Walk" then
		config.MoveMode = mode
		if mode == "Walk" or mode == "Teleport" then
			stopFlightSession()
		elseif flyActive then
			setNoclipEnabled(mode == "FlyNoclip")
		end
	end
end

function Material:SetLootDelay(seconds: number)
	config.LootDelay = math.clamp(seconds, 0.03, 0.50)
end

function Material:SetFlySpeed(speed: number)
	config.FlySpeed = math.clamp(speed, 25, 250)
end

local function normalizeMaterialId(raw: any): string
	local s = tostring(raw or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if s == "" then
		return ""
	end
	local bracketId = string.match(s, "%[([^%[%]]+)%]%s*$")
	if bracketId and bracketId ~= "" then
		return bracketId
	end
	return s
end

function Material:SetSelectedItems(itemIds: { string }?)
	local cleanSet: { [string]: boolean } = {}
	local cleanList: { string } = {}
	local hasAll = false
	if type(itemIds) == "table" then
		for _, raw in ipairs(itemIds) do
			local id = normalizeMaterialId(raw)
			if id ~= "" and not cleanSet[id] then
				if id == "ALL" then
					hasAll = true
				end
				cleanSet[id] = true
				table.insert(cleanList, id)
			end
		end
	end

	local nextSet: { [string]: boolean }
	local nextList: { string }
	local nextPrimary: string
	if #cleanList == 0 or (hasAll and #cleanList == 1) then
		nextSet = { ALL = true }
		nextList = { "ALL" }
		nextPrimary = "ALL"
	else
		if hasAll then
			cleanSet["ALL"] = nil
			local filtered: { string } = {}
			for _, id in ipairs(cleanList) do
				if id ~= "ALL" then
					table.insert(filtered, id)
				end
			end
			cleanList = filtered
		end
		nextSet = cleanSet
		nextList = cleanList
		nextPrimary = cleanList[1] or "ALL"
	end

	local changed = (#nextList ~= #config.SelectedItemList)
	if not changed then
		for i = 1, #nextList do
			if nextList[i] ~= config.SelectedItemList[i] then
				changed = true
				break
			end
		end
	end

	config.SelectedItems = nextSet
	config.SelectedItemList = nextList
	config.SelectedItem = nextPrimary

	if changed then
		config.ItemCycleIdx = 1
		exploreStepIdx = 0
		cachedOffClock = 0
		table.clear(skippedNodes)
		table.clear(nodeFailCounts)
		table.clear(nodeFailAt)
		lastProgressClock = os.clock()
		if config.ScanEsp or config.ShowBeam then
			updateVisuals()
		end
	end
end

function Material:SetSelectedItem(itemId: string?)
	if type(itemId) == "string" and itemId ~= "" then
		self:SetSelectedItems({ itemId })
	else
		self:SetSelectedItems({ "ALL" })
	end
end

function Material:GetSelectedItems(): { string }
	return table.clone(config.SelectedItemList)
end

function Material:GetSelectedItemsLabel(): string
	return getSelectedItemsLabel()
end

function Material:SetMaxDistance(dist: number)
	config.MaxDistance = math.max(100, dist)
	if config.ScanEsp or config.ShowBeam then
		updateVisuals()
	end
end

function Material:SetAutoCrossPlanet(enabled: boolean)
	config.AutoCrossPlanet = enabled == true
	lastTravelAttemptClock = 0
	exploreStepIdx = 0
end

function Material:SetTravelMethod(method: string)
	if method == "SmartAuto" or method == "BypassOnly" or method == "PortalGunOnly" then
		config.TravelMethod = method
	end
end

function Material:TravelToSelectedItemWorld(): (boolean, string)
	if config.SelectedItems["ALL"] or #config.SelectedItemList == 0 then
		return false, "Select 1 or more specific materials first"
	end
	local req, pickedId = pickWorldReqForSelectedItems(true)
	if not req then
		return false, "Selected materials are on Earth or have no world target"
	end
	if isPlayerInWorldTarget(req) then
		return true, ("Already at %s (%s)"):format(req.displayName, tostring(pickedId or ""))
	end
	local okTr, msgTr = travelToWorldForMaterial(req)
	lastCollectMsg = msgTr
	return okTr, msgTr
end

function Material:TravelToWorldId(worldOrPlanetId: string): (boolean, string)
	local req = getWorldTargetFromId(worldOrPlanetId)
	if not req then
		return false, "Unknown world target: " .. tostring(worldOrPlanetId)
	end
	if isPlayerInWorldTarget(req) then
		return true, ("Already at %s"):format(req.displayName)
	end
	local okTr, msgTr = travelToWorldForMaterial(req)
	lastCollectMsg = msgTr
	return okTr, msgTr
end

function Material:SetSelectedWorlds(worldIds: { string })
	local clean: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, raw in ipairs(worldIds) do
		local id = tostring(raw or "")
		if id ~= "" and not seen[id] then
			seen[id] = true
			table.insert(clean, id)
		end
	end
	if #clean == 0 then
		clean = { "Moon" }
	end
	config.SelectedWorlds = clean
	config.SelectedWorld = clean[1]
	config.WorldCycleIdx = 1
end

function Material:SetSelectedWorld(worldOrPlanetId: string)
	if type(worldOrPlanetId) == "string" and worldOrPlanetId ~= "" then
		self:SetSelectedWorlds({ worldOrPlanetId })
	end
end

function Material:GetSelectedWorlds(): { string }
	return table.clone(config.SelectedWorlds)
end

function Material:GetPlanetAndWorldOptions(): ({ string }, { [string]: string })
	local options: { string } = {}
	local labelToId: { [string]: string } = {}
	local seenId: { [string]: boolean } = {}

	local function pushWorld(label: string, id: string)
		if id == "" or seenId[id] then
			return
		end
		seenId[id] = true
		table.insert(options, label)
		labelToId[label] = id
	end

	local gd = getGameData()
	if gd and type(gd.Planets) == "table" then
		for _, p in ipairs(gd.Planets) do
			if type(p) == "table" and p.id then
				local pId = tostring(p.id)
				local pName = tostring(p.name or pId)
				local itemTag = if p.item then (" - " .. tostring(p.item)) else ""
				pushWorld(("Planet: %s%s [%s]"):format(pName, itemTag, pId), pId)
			end
		end
	end

	local fallbackPlanets = {
		{ id = "Moon", name = "The Moon", item = "MoonRock" },
		{ id = "RedPlanet", name = "Red Planet", item = "RedOre" },
		{ id = "IcePlanet", name = "Ice Planet", item = "CryoIce" },
		{ id = "SquanchPlanet", name = "Planet Squanch", item = "SquanchSpores" },
		{ id = "ToxicPlanet", name = "Toxic Planet", item = "ToxicSludge" },
		{ id = "GasGiant", name = "Gas Giant", item = "PlasmaGas" },
		{ id = "Gearworld", name = "Gearworld", item = "GearParts" },
		{ id = "Plumbubo", name = "Plumbubo Prime 51b", item = "Plumbus" },
		{ id = "Kalaxia", name = "Kalaxia", item = "KalaxianCrystal" },
		{ id = "Gazorpazorp", name = "Gazorpazorp", item = "GazorpTech" },
		{ id = "PurgePlanet", name = "Purge Planet", item = "PurgeCrystal" },
		{ id = "SnakePlanet", name = "Snake Planet", item = "SnakeVenom" },
		{ id = "BirdWorld", name = "Bird World", item = "PhoenixFeather" },
		{ id = "Pluto", name = "Pluto", item = "PlutoIce" },
		{ id = "Alphabetrium", name = "Alphabetrium", item = "AlphaGlyph" },
		{ id = "GromflomPrime", name = "Gromflom Prime", item = "GromflomChitin" },
		{ id = "PlanetMusic", name = "Planet Music", item = "CromulonGem" },
	}
	for _, fp in ipairs(fallbackPlanets) do
		pushWorld(("Planet: %s - %s [%s]"):format(fp.name, fp.item, fp.id), fp.id)
	end

	pushWorld("Earth / Home Garage [HOME]", "HOME")

	if gd and type(gd.Dimensions) == "table" then
		for _, d in ipairs(gd.Dimensions) do
			if type(d) == "table" and d.id then
				local dId = tostring(d.id)
				local dName = tostring(d.name or dId)
				local resTag = if d.resource then (" - " .. tostring(d.resource)) else ""
				pushWorld(("Dim: %s%s [%s]"):format(dName, resTag, dId), dId)
			end
		end
	end
	pushWorld("Dim: Froopyland - FroopyGoo [FROOPYLAND]", "FROOPYLAND")

	if #options > 0 and (config.SelectedWorld == "" or not seenId[config.SelectedWorld]) then
		local defW = labelToId[options[1]] or "Moon"
		config.SelectedWorld = defW
		config.SelectedWorlds = { defW }
	end
	return options, labelToId
end

function Material:FastTravelToSelectedWorld(mode: string?): (boolean, string)
	if destroyed then
		return false, "Menu unloaded"
	end
	local list = if #config.SelectedWorlds > 0 then config.SelectedWorlds else { tostring(config.SelectedWorld or "Moon") }
	local chosenIdx = ((config.WorldCycleIdx - 1) % #list) + 1
	if #list > 1 then
		-- Prefer a checked world we aren't already in, then advance cycle index for the next press
		for step = 0, #list - 1 do
			local candIdx = ((config.WorldCycleIdx - 1 + step) % #list) + 1
			local candId = list[candIdx]
			local candReq = if candId == "HOME" or candId == "C137" or candId == "Earth" then nil else getWorldTargetFromId(candId)
			local alreadyThere = if candReq then isPlayerInWorldTarget(candReq) else isNowHomeDim()
			if not alreadyThere then
				chosenIdx = candIdx
				break
			end
		end
		config.WorldCycleIdx = (chosenIdx % #list) + 1
	end
	local targetId = tostring(list[chosenIdx] or "Moon")
	config.SelectedWorld = targetId
	if targetId == "HOME" or targetId == "C137" or targetId == "Earth" then
		return self:ForceSendHomeNow()
	end
	local req = getWorldTargetFromId(targetId)
	if not req then
		return false, "Unknown planet/world: " .. targetId
	end

	local travelMode = tostring(mode or "Instant")
	if travelMode == "Portal" then
		local okP, msgP = tryPortalGunToTarget(req)
		if okP then
			lastHomeMsg = msgP
			sendNotice("Portal Travel", msgP, Color3.fromRGB(52, 211, 153))
			return true, msgP
		end
		sendNotice("Portal Travel", msgP, Color3.fromRGB(251, 191, 36))
		return false, msgP
	elseif travelMode == "Fly" then
		if not isPlayerInWorldTarget(req) then
			local okEnter, msgEnter = travelToWorldForMaterial(req)
			if not okEnter then
				sendNotice("Planet Fly", msgEnter, Color3.fromRGB(248, 113, 113))
				return false, msgEnter
			end
			task.wait(0.35)
		end
		local root = getRootPart()
		if not root then
			return false, "Character not ready"
		end
		local expPos, expDim, zoneCenter = getProcExploreWaypoint(root.Position)
		local flyGoal = expPos or zoneCenter or (root.Position + root.CFrame.LookVector * 220 + Vector3.new(0, 28, 0))
		autoLoopToken += 1
		local flyToken = autoLoopToken
		lastHomeMsg = ("Flying across %s..."):format(req.displayName)
		sendNotice("Planet Fly", lastHomeMsg, Color3.fromRGB(56, 189, 248))
		flyTowardsTarget(flyGoal, 16, flyToken, nil, nil, true)
		stopFlightSession()
		local doneMsg = ("Flew to sector in %s"):format(tostring(expDim or req.displayName))
		lastHomeMsg = doneMsg
		sendNotice("Planet Fly", doneMsg, Color3.fromRGB(52, 211, 153))
		return true, doneMsg
	else
		-- Instant Teleport / Bypass mode
		if req.kind == "planet" and req.planetId then
			local okB, msgB = bypassViaPlanetTravel(req.planetId, req.displayName)
			if okB then
				lastHomeMsg = msgB
				sendNotice("Planet Teleport", msgB, Color3.fromRGB(52, 211, 153))
				return true, msgB
			end
		end
		-- Fallback 1: Direct 3D Coordinate Warp via WorldOrigins / DimensionBounds / WorldInfo (0s wait, no PortalGun required)
		local okW, msgW = directCoordinateWarpToWorld(req)
		if okW then
			lastHomeMsg = msgW
			sendNotice("World Teleport", msgW, Color3.fromRGB(52, 211, 153))
			return true, msgW
		end
		-- Fallback 2: Portal Gun walk-through
		local okTr, msgTr = travelToWorldForMaterial(req)
		lastHomeMsg = msgTr
		sendNotice("World Teleport", msgTr, if okTr then Color3.fromRGB(52, 211, 153) else Color3.fromRGB(251, 191, 36))
		return okTr, msgTr
	end
end

function Material:GetMaterialOptions(): ({ string }, { [string]: string })
	local allLabel = "All Materials (Current Planet) [ALL]"
	local options: { string } = { allLabel }
	local labelToId: { [string]: string } = {
		[allLabel] = "ALL",
	}
	local addedIds: { [string]: boolean } = {}

	local function pushItem(id: string, display: string?)
		if id == "" or id == "ALL" or id == "PortalFluid" or addedIds[id] then
			return
		end
		addedIds[id] = true
		local itemName = display or getItemMeta(id)
		local label = ("%s [%s]"):format(itemName, id)
		table.insert(options, label)
		labelToId[label] = id
	end

	-- Earth town/shops, Earth wild biomes, and priority dimension/planet gatherables
	local priority = {
		"Scrap",
		"Electronics",
		"BottledWater",
		"Beer",
		"MagmaShard",
		"FrostGem",
		"DeepQuartz",
		"UnstableOrganicFluid",
		"PlutonicQuarks",
		"PureCesium",
		"GreenCrystals",
		"Antimatter",
		"FroopyGoo",
		"ValhallaWood",
		"ValhallaStone",
		"KalaxianCrystal",
		"GearParts",
		"MoonRock",
		"RedOre",
		"CryoIce",
		"SquanchSpores",
		"ToxicSludge",
		"PlasmaGas",
		"Plumbus",
		"GazorpTech",
		"PurgeCrystal",
		"SnakeVenom",
		"PhoenixFeather",
		"PlutoIce",
		"AlphaGlyph",
		"GromflomChitin",
		"CromulonGem",
	}
	for _, id in ipairs(priority) do
		pushItem(id)
	end

	-- Dynamically include all additional gatherable items from GameData.Items, Planets, and Dimensions
	local gd = getGameData()
	if gd then
		local extra: { { id: string, name: string } } = {}
		local extraSeen: { [string]: boolean } = {}
		local function queueExtra(id: string, nameOverride: string?)
			if id == "" or id == "ALL" or id == "PortalFluid" or addedIds[id] or extraSeen[id] then
				return
			end
			extraSeen[id] = true
			local nm = nameOverride or getItemMeta(id)
			table.insert(extra, { id = id, name = tostring(nm) })
		end

		if type(gd.Items) == "table" then
			for id, meta in pairs(gd.Items) do
				if type(meta) == "table" and not meta.gadget and not meta.gear and not meta.tool then
					queueExtra(tostring(id), tostring(meta.name or id))
				end
			end
		end
		if type(gd.Planets) == "table" then
			for _, pl in ipairs(gd.Planets) do
				if type(pl) == "table" and type(pl.item) == "string" and pl.item ~= "" then
					queueExtra(pl.item)
				end
			end
		end
		if type(gd.Dimensions) == "table" then
			for _, dm in ipairs(gd.Dimensions) do
				if type(dm) == "table" and type(dm.resource) == "string" and dm.resource ~= "" then
					queueExtra(dm.resource)
				end
			end
		end

		table.sort(extra, function(a, b)
			return a.name < b.name
		end)
		for _, entry in ipairs(extra) do
			pushItem(entry.id, entry.name)
		end
	end

	return options, labelToId
end

function Material:GetPlanetMaterialsTableText(): string
	local gd = getGameData()
	local lines: { string } = {}
	local listedPlanets: { [string]: boolean } = {}
	local listedDims: { [string]: boolean } = {}

	local function itemName(id: string): string
		local nm = getItemMeta(id)
		return if nm ~= "" then nm else id
	end

	table.insert(lines, "[1] EARTH (C137 & WILD BIOMES)")
	table.insert(lines, "• Earth C137 (Town/Shops): Scrap Metal, Electronic Parts, Premium Bottled Water")
	table.insert(lines, "• Volcanic Lands (Heat Suit): Magma Shard")
	table.insert(lines, "• Snow Mountains (Thermal Suit): Frost Gem")
	table.insert(lines, "• Caves / Red Canyons (Miner Suit): Deep Quartz")
	listedDims["C137"] = true

	table.insert(lines, "")
	table.insert(lines, "[2] DIMENSIONS (PORTAL GUN)")
	if gd and type(gd.Dimensions) == "table" then
		for _, dim in ipairs(gd.Dimensions) do
			if type(dim) == "table" and dim.id then
				local dId = tostring(dim.id)
				local mats: { string } = {}
				if type(dim.resource) == "string" and dim.resource ~= "" then
					table.insert(mats, itemName(dim.resource))
				end
				if gd.Items then
					for itemId, meta in pairs(gd.Items) do
						if type(meta) == "table" and tostring(meta.dim or "") == dId then
							local n = itemName(tostring(itemId))
							if not table.find(mats, n) then
								table.insert(mats, n)
							end
						end
					end
				end
				if #mats > 0 then
					listedDims[dId] = true
					if dId ~= "C137" then
						table.insert(lines, ("• %s [%s]: %s"):format(tostring(dim.name or dId), dId, table.concat(mats, ", ")))
					end
				end
			end
		end
	end
	if not listedDims["FROOPYLAND"] then
		table.insert(lines, "• Froopyland (Magic Chalk) [FROOPYLAND]: " .. itemName("FroopyGoo"))
		listedDims["FROOPYLAND"] = true
	end
	if not listedDims["Valhalla"] then
		table.insert(lines, "• Valhalla (Golden Gun: VALHALLA) [Valhalla]: " .. itemName("ValhallaWood") .. ", " .. itemName("ValhallaStone"))
		listedDims["Valhalla"] = true
	end

	table.insert(lines, "")
	table.insert(lines, "[3] PLANETS")
	if gd and type(gd.Planets) == "table" then
		for _, pl in ipairs(gd.Planets) do
			if type(pl) == "table" and pl.id then
				local pId = tostring(pl.id)
				listedPlanets[pId] = true
				local mats: { string } = {}
				if type(pl.item) == "string" and pl.item ~= "" then
					table.insert(mats, itemName(pl.item))
				end
				if gd.Items then
					for itemId, meta in pairs(gd.Items) do
						if type(meta) == "table" and tostring(meta.planet or "") == pId then
							local n = itemName(tostring(itemId))
							if not table.find(mats, n) then
								table.insert(mats, n)
							end
						end
					end
				end
				local matStr = if #mats > 0 then table.concat(mats, ", ") else "None"
				table.insert(lines, ("• %s [%s]: %s"):format(tostring(pl.name or pId), pId, matStr))
			end
		end
	end

	-- Include any extra planets/dims defined directly on GameData.Items
	local extraRows: { string } = {}
	if gd and type(gd.Items) == "table" then
		for itemId, meta in pairs(gd.Items) do
			if type(meta) == "table" then
				local pId = tostring(meta.planet or "")
				local dId = tostring(meta.dim or "")
				if pId ~= "" and not listedPlanets[pId] then
					listedPlanets[pId] = true
					table.insert(extraRows, ("• %s [%s]: %s"):format(pId, pId, itemName(tostring(itemId))))
				elseif dId ~= "" and not listedDims[dId] then
					listedDims[dId] = true
					table.insert(extraRows, ("• %s [%s]: %s"):format(dId, dId, itemName(tostring(itemId))))
				end
			end
		end
	end
	if #extraRows > 0 then
		table.sort(extraRows)
		table.insert(lines, "")
		table.insert(lines, "[4] EXTRA PLANETS & AREAS")
		for _, r in ipairs(extraRows) do
			table.insert(lines, r)
		end
	end

	return table.concat(lines, "\n")
end

local function findLocalPlayerBase(): Model?
	local candidates: { Model } = {}
	local seen: { [Instance]: boolean } = {}
	for _, inst in ipairs(CollectionService:GetTagged("PlayerBase")) do
		if inst:IsA("Model") and inst:IsDescendantOf(workspace) and not seen[inst] then
			seen[inst] = true
			table.insert(candidates, inst)
		end
	end
	for _, child in ipairs(workspace:GetChildren()) do
		if child:IsA("Model") and not seen[child] and (child.Name:sub(1, 10) == "SmithHouse" or CollectionService:HasTag(child, "PlayerBase")) then
			seen[child] = true
			table.insert(candidates, child)
		end
	end

	local uid = LocalPlayer.UserId
	for _, m in ipairs(candidates) do
		if m:GetAttribute("OwnerId") == uid then
			return m
		end
	end

	local partnerId = LocalPlayer:GetAttribute("PartnerHostId")
	if partnerId ~= nil then
		for _, m in ipairs(candidates) do
			if m:GetAttribute("OwnerId") == partnerId then
				return m
			end
		end
	end

	local uidToken = "," .. tostring(uid) .. ","
	for _, m in ipairs(candidates) do
		local members = m:GetAttribute("MemberIds")
		if type(members) == "string" and string.find("," .. members .. ",", uidToken, 1, true) then
			return m
		end
	end

	local homePos = LocalPlayer:GetAttribute("HomePos")
	if typeof(homePos) == "Vector3" then
		for _, m in ipairs(candidates) do
			local offset = m:GetAttribute("Offset")
			if typeof(offset) == "Vector3" and (Vector3.new(139, 0, 82) + offset - homePos).Magnitude < 100 then
				return m
			end
			local okPivot, cf = pcall(function()
				return m:GetPivot()
			end)
			if okPivot and cf then
				local flatDist = Vector3.new(cf.Position.X - homePos.X, 0, cf.Position.Z - homePos.Z).Magnitude
				if flatDist < 160 then
					return m
				end
			end
		end
	elseif #candidates == 1 then
		return candidates[1]
	end

	return nil
end

local function isSafeGarageFloorPoint(house: Model, garage: Instance, floorY: number, cx: number, cz: number): (boolean, Vector3?)
	sharedDownParams.FilterDescendantsInstances = { garage }
	local downParams = sharedDownParams

	local downHit = workspace:Raycast(Vector3.new(cx, floorY + 6.5, cz), Vector3.new(0, -10, 0), downParams)
	if not downHit or not downHit.Instance then
		return false, nil
	end
	if downHit.Instance.Name ~= "Floor" then
		return false, nil
	end
	if math.abs(downHit.Position.Y - floorY) > 1.2 then
		return false, nil
	end

	sharedHouseParams.FilterDescendantsInstances = { house }
	local houseParams = sharedHouseParams

	local upHit = workspace:Raycast(downHit.Position + Vector3.new(0, 0.5, 0), Vector3.new(0, 6.2, 0), houseParams)
	if upHit then
		return false, nil
	end

	local feelDirs = {
		Vector3.new(1.35, 0, 0),
		Vector3.new(-1.35, 0, 0),
		Vector3.new(0, 0, 1.35),
		Vector3.new(0, 0, -1.35),
	}
	for _, hOff in ipairs({ 1.8, 3.4 }) do
		local origin = downHit.Position + Vector3.new(0, hOff, 0)
		for _, dir in ipairs(feelDirs) do
			local sideHit = workspace:Raycast(origin, dir, houseParams)
			if sideHit and sideHit.Instance and sideHit.Instance.Name ~= "Floor" then
				return false, nil
			end
		end
	end

	return true, downHit.Position
end

local function findGarageSpot(house: Model?): (Vector3?, Vector3?, string)
	local scale = getCharacterScale()
	if not house then
		return nil, nil, "Unknown"
	end

	local garage = house:FindFirstChild("Garage") or house:FindFirstChild("Garage", true)
	if not garage then
		local hp = LocalPlayer:GetAttribute("HomePos")
		if typeof(hp) == "Vector3" then
			return hp + Vector3.new(0, 4 * scale, 0), nil, "Home Position"
		end
		local okPivot, cf = pcall(function()
			return house:GetPivot()
		end)
		if okPivot and cf then
			return cf.Position + Vector3.new(0, 5 * scale, 0), nil, "Home Base"
		end
		return nil, nil, "Unknown"
	end

	local floorParts: { BasePart } = {}
	for _, ch in ipairs(garage:GetChildren()) do
		if ch:IsA("BasePart") and ch.Name == "Floor" and ch.CanCollide then
			table.insert(floorParts, ch)
		end
	end
	if #floorParts == 0 then
		for _, d in ipairs(garage:GetDescendants()) do
			if d:IsA("BasePart") and d.Name == "Floor" and d.CanCollide then
				table.insert(floorParts, d)
			end
		end
	end

	local workbench = garage:FindFirstChild("GarageWorkbench", true) or garage:FindFirstChild("GarageTerminal", true)
	local lookPos: Vector3? = nil
	if workbench then
		local okW, wcf = pcall(function()
			return if workbench:IsA("BasePart") then workbench.CFrame else (workbench :: Model):GetPivot()
		end)
		if okW and wcf then
			lookPos = wcf.Position
		end
	end

	if #floorParts > 0 then
		local minX, maxX = math.huge, -math.huge
		local minZ, maxZ = math.huge, -math.huge
		local sumY = 0
		local largestFloor: BasePart = floorParts[1]
		local largestArea = 0

		for _, fp in ipairs(floorParts) do
			local p = fp.Position
			local sx, sz = fp.Size.X, fp.Size.Z
			minX = math.min(minX, p.X - sx * 0.5)
			maxX = math.max(maxX, p.X + sx * 0.5)
			minZ = math.min(minZ, p.Z - sz * 0.5)
			maxZ = math.max(maxZ, p.Z + sz * 0.5)
			sumY += p.Y
			local area = sx * sz
			if area > largestArea then
				largestArea = area
				largestFloor = fp
			end
		end

		local floorY = sumY / #floorParts
		local centerX = (minX + maxX) * 0.5
		local centerZ = (minZ + maxZ) * 0.5
		local anchorX = if lookPos then (centerX * 0.65 + lookPos.X * 0.35) else centerX
		local anchorZ = if lookPos then (centerZ * 0.65 + lookPos.Z * 0.35) else centerZ

		local pts: { { x: number, z: number, score: number } } = {}
		local function pushPt(px: number, pz: number)
			local dx = px - anchorX
			local dz = pz - anchorZ
			table.insert(pts, { x = px, z = pz, score = dx * dx + dz * dz })
		end

		for _, fp in ipairs(floorParts) do
			if fp.Size.X >= 2.5 and fp.Size.Z >= 2.5 then
				pushPt(fp.Position.X, fp.Position.Z)
			end
		end
		for gx = math.floor(minX) + 2, math.ceil(maxX) - 2, 3 do
			for gz = math.floor(minZ) + 2, math.ceil(maxZ) - 2, 3 do
				pushPt(gx, gz)
			end
		end
		table.sort(pts, function(a, b)
			return a.score < b.score
		end)

		for _, pt in ipairs(pts) do
			local safe, hitPos = isSafeGarageFloorPoint(house, garage, floorY, pt.x, pt.z)
			if safe and hitPos then
				local standPos = hitPos + Vector3.new(0, 3.2 * scale, 0)
				return standPos, lookPos, "Garage Interior"
			end
		end

		local fallbackPos = largestFloor.Position + Vector3.new(0, largestFloor.Size.Y * 0.5 + 3.4 * scale, 0)
		return fallbackPos, lookPos, "Garage Floor"
	end

	local okG, gcf = pcall(function()
		return if garage:IsA("BasePart") then garage.CFrame else (garage :: Model):GetPivot()
	end)
	if okG and gcf then
		return gcf.Position + Vector3.new(0, 3.4 * scale, 0), lookPos, "Garage"
	end
	return nil, nil, "Unknown"
end

function Material:IsPositionSafeForMove(pos: Vector3, allowSpace: boolean?): (boolean, string?)
	return isPositionSafeForDimension(pos, allowSpace)
end

function Material:SetMissionSafeFilter(enabled: boolean)
	missionSafeFilter = (enabled == true)
end

local function isPlayerInCombat(): (boolean, number)
	local untilTs = tonumber(LocalPlayer:GetAttribute("CombatUntil")) or 0
	if untilTs <= 0 then
		return false, 0
	end
	local rem = untilTs - workspace:GetServerTimeNow()
	if rem > 0 then
		return true, rem
	end
	return false, 0
end

local function dispatchServerReturnHome(inOrbit: boolean, curDimStr: string): boolean
	-- 1) PlanetTravel("home") is PortalG's primary server return from distant planets & orbit
	local pt = ReplicatedStorage:FindFirstChild("PlanetTravel")
	if pt and pt:IsA("RemoteFunction") and (inOrbit or curDimStr:sub(1, 7) == "PLANET_" or not isNowHomeDim()) then
		safeInvokeServer(pt, 1.2, "home")
		if isNowHomeDim() then
			return true
		end
		safeInvokeServer(pt, 1.0, "leave")
	end

	-- 2) CruiserHome if player was in Space Cruiser / Orbit
	if inOrbit or LocalPlayer:GetAttribute("InOrbit") == true then
		local ch = ReplicatedStorage:FindFirstChild("CruiserHome")
		if ch and ch:IsA("RemoteFunction") then
			safeInvokeServer(ch, 1.0)
			if isNowHomeDim() then
				return true
			end
		end
	end

	-- 3) Standard GoHome RemoteEvent
	local gh = ReplicatedStorage:FindFirstChild("GoHome")
	if gh and gh:IsA("RemoteEvent") then
		pcall(function()
			gh:FireServer("start")
		end)
	end

	-- 4) DevTestAction fallback in test places
	if not isNowHomeDim() then
		local devAct = ReplicatedStorage:FindFirstChild("DevTestAction")
		if devAct and devAct:IsA("RemoteFunction") then
			safeInvokeServer(devAct, 1.0, "sendhome", {})
		end
	end

	return isNowHomeDim()
end

function Material:GetHomeStatusText(): string
	local curDim = tostring(LocalPlayer:GetAttribute("CurrentDimension") or "C137")
	local homeDimAttr = LocalPlayer:GetAttribute("HomeDimension")
	local homeDim = if homeDimAttr ~= nil then tostring(homeDimAttr) else curDim

	local distText = "Not found"
	local root = getRootPart()
	local house = findLocalPlayerBase()
	local targetPos: Vector3? = nil
	if house then
		local garage = house:FindFirstChild("Garage") or house:FindFirstChild("Garage", true)
		if garage then
			local okG, gcf = pcall(function()
				return if garage:IsA("BasePart") then garage.CFrame else (garage :: Model):GetPivot()
			end)
			if okG and gcf then
				targetPos = gcf.Position
			end
		end
	end
	if targetPos and (homeDimAttr == nil or curDim == homeDim) then
		cachedGarageSpot = findGarageSpot(house) or targetPos
	end
	if not targetPos then
		local hp = LocalPlayer:GetAttribute("HomePos")
		if typeof(hp) == "Vector3" then
			targetPos = hp
			cachedHomeOrigin = hp
		end
	end

	if homeDimAttr ~= nil and curDim ~= homeDim then
		distText = "Other Dimension"
	elseif root and targetPos then
		local dist = math.floor((targetPos - root.Position).Magnitude)
		if dist <= 22 then
			distText = ("Inside / At Garage (%d m)"):format(dist)
		else
			distText = ("%d m away"):format(dist)
		end
	end

	return ("Home Dim: %s | Current: %s | Garage: %s\nStatus: %s"):format(homeDim, curDim, distText, lastHomeMsg)
end

function Material:TeleportToHome(useServerOnly: boolean?): (boolean, string)
	if destroyed then
		return false, "Menu unloaded"
	end
	if isTeleportLockActive() then
		return false, "Teleport already in progress"
	end
	acquireTeleportLock()

	local finalOk = false
	local finalMsg = "Teleport failed"

	local runOk, runErr = pcall(function()
		if config.AutoCollect then
			config.AutoCollect = false
			autoLoopToken += 1
			autoWatchdogToken += 1
			autoLoopRunning = false
			lastCollectMsg = "Disabled (Teleported Home)"
			if beforeTeleportCallback then
				pcall(beforeTeleportCallback)
			end
			refreshLoopState()
		end
		stopFlightSession()

		local char = LocalPlayer.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		local root = getRootPart()
		if not char or not hum or not root or hum.Health <= 0 then
			finalOk = false
			finalMsg = "Character not ready"
			lastHomeMsg = finalMsg
			sendNotice("Teleport to Home", finalMsg, Color3.fromRGB(248, 113, 113))
			return
		end

		if hum.Sit or hum.SeatPart then
			hum.Sit = false
			task.wait(0.08)
		end

		local curDim = LocalPlayer:GetAttribute("CurrentDimension")
		local homeDim = LocalPlayer:GetAttribute("HomeDimension")
		local homePos = LocalPlayer:GetAttribute("HomePos")
		local inOrbit = LocalPlayer:GetAttribute("InOrbit") == true
		local inOtherDim = (homeDim ~= nil and curDim ~= nil and curDim ~= homeDim) or inOrbit

		if useServerOnly == true or inOtherDim then
			dispatchServerReturnHome(inOrbit, tostring(curDim or ""))
			if useServerOnly == true then
				local inCombat, combatRem = isPlayerInCombat()
				if inCombat then
					lastHomeMsg = ("Combat active (%.1fs) - use FORCE HOME for instant safe evade"):format(combatRem)
				else
					lastHomeMsg = "Server GoHome + PlanetTravel(home) triggered"
				end
				finalOk = true
				finalMsg = lastHomeMsg
				sendNotice("Server Go Home", lastHomeMsg, Color3.fromRGB(56, 189, 248))
				return
			end

			lastHomeMsg = "Returning to Home dimension..."
			sendNotice("Teleport to Home", lastHomeMsg, Color3.fromRGB(56, 189, 248))

			local waitStart = os.clock()
			while not destroyed and os.clock() - waitStart < 8.5 do
				task.wait(0.25)
				local nowDim = LocalPlayer:GetAttribute("CurrentDimension")
				local nowOrbit = LocalPlayer:GetAttribute("InOrbit") == true
				if (homeDim == nil or nowDim == homeDim) and not nowOrbit and findLocalPlayerBase() then
					break
				end
				if not isPlayerInCombat() then
					dispatchServerReturnHome(nowOrbit, tostring(nowDim or ""))
				end
			end
		end

		local stillOtherDim = (homeDim ~= nil and LocalPlayer:GetAttribute("CurrentDimension") ~= nil and LocalPlayer:GetAttribute("CurrentDimension") ~= homeDim)
			or (LocalPlayer:GetAttribute("InOrbit") == true)
		local house = findLocalPlayerBase()
		if stillOtherDim and not house then
			finalOk = false
			finalMsg = "GoHome sent; waiting for Home dimension to load"
			lastHomeMsg = finalMsg
			sendNotice("Teleport to Home", finalMsg, Color3.fromRGB(250, 204, 21))
			return
		end

		if not house and typeof(homePos) == "Vector3" then
			lastHomeMsg = "Streaming Home / Garage..."
			safeRequestStreamAround(homePos, 4.0, 1.4)
			pivotCharacterSafely(homePos + Vector3.new(0, 6, 0), nil)
			root = getRootPart()
			if root then
				root.Anchored = true
				local streamStart = os.clock()
				while not destroyed and os.clock() - streamStart < 1.8 do
					house = findLocalPlayerBase()
					if house and (house:FindFirstChild("Garage") or house:FindFirstChild("Garage", true)) then
						break
					end
					task.wait(0.15)
				end
				if root.Parent then
					root.Anchored = false
				end
			end
		end

		local destPos, lookPos, spotLabel = findGarageSpot(house)
		if not destPos and typeof(homePos) == "Vector3" then
			local scale = getCharacterScale()
			destPos = homePos + Vector3.new(0, 4 * scale, 0)
			spotLabel = "Home Position"
		end

		if not destPos then
			finalOk = false
			finalMsg = "Home / Garage not found in workspace"
			lastHomeMsg = finalMsg
			sendNotice("Teleport to Home", finalMsg, Color3.fromRGB(248, 113, 113))
			return
		end

		safeRequestStreamAround(destPos, 2.5, 1.0)
		local moved = pivotCharacterSafely(destPos, lookPos)
		if not moved then
			finalOk = false
			finalMsg = "Failed to move character"
			lastHomeMsg = finalMsg
			sendNotice("Teleport to Home", finalMsg, Color3.fromRGB(248, 113, 113))
			return
		end

		task.wait(0.03)
		local rAfter = getRootPart()
		local cAfter = LocalPlayer.Character
		local hAfter = cAfter and cAfter:FindFirstChildOfClass("Humanoid")
		if rAfter then
			rAfter.Anchored = false
			rAfter.AssemblyLinearVelocity = Vector3.zero
			rAfter.AssemblyAngularVelocity = Vector3.zero
		end
		if hAfter then
			hAfter.PlatformStand = false
		end

		lastHomeMsg = "Teleported to " .. spotLabel
		finalOk = true
		finalMsg = lastHomeMsg
		sendNotice("Teleport to Home", "Arrived at " .. spotLabel .. ".", Color3.fromRGB(52, 211, 153))
	end)

	releaseTeleportLock()
	if not runOk then
		local rRecover = getRootPart()
		if rRecover then
			rRecover.Anchored = false
		end
		lastHomeMsg = "Error: " .. tostring(runErr)
		return false, lastHomeMsg
	end
	return finalOk, finalMsg
end

local QUICK_STATIONS = {
	workbench = {
		label = "Rick's Workbench",
		modelNames = { "GarageWorkbench", "Workbench" },
		promptNames = { "CraftPrompt" },
		tagFallback = "CraftingStation",
		maxDist = 8.0,
		opensFullUi = true,
	},
	fluid = {
		label = "Fluid Station",
		modelNames = { "FluidStation" },
		promptNames = { "ProximityPrompt" },
		maxDist = 7.2,
		opensFullUi = false,
	},
	scanner = {
		label = "Dimension Scanner",
		modelNames = { "DimensionScanner" },
		promptNames = { "ScanPrompt" },
		maxDist = 8.0,
		opensFullUi = true,
	},
	fridge = {
		label = "Rick's Fridge",
		modelNames = { "BeerFridge" },
		promptNames = { "FridgePrompt" },
		maxDist = 7.2,
		opensFullUi = false,
	},
	terminal = {
		label = "Garage Terminal",
		modelNames = { "GarageTerminal" },
		promptNames = { "GarageCustomPrompt" },
		maxDist = 7.2,
		opensFullUi = true,
	},
}

local function getPromptWorldPos(prompt: ProximityPrompt): Vector3?
	local p = prompt.Parent
	if not p then
		return nil
	end
	if p:IsA("Attachment") then
		return p.WorldPosition
	elseif p:IsA("BasePart") then
		return p.Position
	end
	local model = p:FindFirstAncestorWhichIsA("Model")
	if model then
		local ok, cf = pcall(function()
			return model:GetPivot()
		end)
		if ok and cf then
			return cf.Position
		end
	end
	return nil
end

local function findPromptInContainer(container: Instance, promptNames: { string }): ProximityPrompt?
	for _, pName in ipairs(promptNames) do
		local found = container:FindFirstChild(pName, true)
		if found and found:IsA("ProximityPrompt") and found.Enabled then
			return found
		end
	end
	for _, d in ipairs(container:GetDescendants()) do
		if d:IsA("ProximityPrompt") and d.Enabled then
			return d
		end
	end
	return nil
end

local function findStationPromptInHouse(house: Model?, spec: any, nearRootPos: Vector3?): (ProximityPrompt?, Vector3?)
	if house then
		for _, mName in ipairs(spec.modelNames) do
			local model = house:FindFirstChild(mName, true)
			if model then
				local prompt = findPromptInContainer(model, spec.promptNames)
				if prompt then
					return prompt, getPromptWorldPos(prompt)
				end
			end
		end
	end
	if spec.tagFallback and nearRootPos then
		local bestPrompt: ProximityPrompt? = nil
		local bestPos: Vector3? = nil
		local bestDist = math.huge
		for _, inst in ipairs(CollectionService:GetTagged(spec.tagFallback)) do
			if inst:IsDescendantOf(workspace) then
				local prompt = findPromptInContainer(inst, spec.promptNames)
				local pPos = if prompt then getPromptWorldPos(prompt) else nil
				if prompt and pPos then
					local d = (pPos - nearRootPos).Magnitude
					if d < bestDist then
						bestDist = d
						bestPrompt = prompt
						bestPos = pPos
					end
				end
			end
		end
		if bestPrompt then
			return bestPrompt, bestPos
		end
	end
	return nil, nil
end

local function findCleanSpotNearTarget(
	house: Model,
	targetPos: Vector3,
	maxPromptDist: number,
	targetPrompt: ProximityPrompt?
): Vector3?
	local scale = getCharacterScale()
	local garage = house:FindFirstChild("Garage") or house:FindFirstChild("Garage", true)
	local container: Instance = garage or house

	local rivalPositions: { Vector3 } = {}
	if garage then
		local targetKey = if targetPrompt then targetPrompt.KeyboardKeyCode else Enum.KeyCode.E
		for _, d in ipairs(garage:GetDescendants()) do
			if d:IsA("ProximityPrompt") and d ~= targetPrompt and d.Enabled and d.KeyboardKeyCode == targetKey then
				local pPos = getPromptWorldPos(d)
				if pPos and (pPos - targetPos).Magnitude <= 18 then
					table.insert(rivalPositions, pPos)
				end
			end
		end
	end

	local floorParts: { BasePart } = {}
	for _, ch in ipairs(container:GetDescendants()) do
		if ch:IsA("BasePart") and ch.Name == "Floor" and ch.CanCollide and (ch.Position - targetPos).Magnitude < 45 then
			table.insert(floorParts, ch)
		end
	end

	local floorY = targetPos.Y - 4.0
	if #floorParts > 0 then
		local sumY = 0
		for _, fp in ipairs(floorParts) do
			sumY += fp.Position.Y
		end
		floorY = sumY / #floorParts
	end

	sharedHouseParams.FilterDescendantsInstances = { house }
	local houseParams = sharedHouseParams

	sharedDownParams.FilterDescendantsInstances = { container }
	local downParams = sharedDownParams

	local feelDirs: { Vector3 } = {}
	for k = 0, 7 do
		local a = (k / 8) * math.pi * 2
		table.insert(feelDirs, Vector3.new(math.cos(a) * 1.3 * scale, 0, math.sin(a) * 1.3 * scale))
	end

	local bestTier = 99
	local bestDist = math.huge
	local bestSpot: Vector3? = nil

	local function testSurfaceHit(hit: RaycastResult?)
		if not hit or not hit.Instance or hit.Normal.Y < 0.85 then
			return
		end
		if hit.Position.Y < floorY - 1.5 or hit.Position.Y > targetPos.Y + 2.0 then
			return
		end
		local isElevated = (hit.Position.Y > targetPos.Y + 0.6)
		local surfName = hit.Instance.Name
		local isFloor = (surfName == "Floor" or surfName == "Cover") and not isElevated

		-- Bidirectional headroom check catches thin undersides even when ray origin is inside a mesh
		local upHit = workspace:Raycast(hit.Position + Vector3.new(0, 0.45, 0), Vector3.new(0, 5.4 * scale, 0), houseParams)
		if upHit then
			return
		end
		local downHeadHit = workspace:Raycast(hit.Position + Vector3.new(0, 5.6 * scale, 0), Vector3.new(0, -5.2 * scale, 0), houseParams)
		if downHeadHit then
			return
		end

		for _, hOff in ipairs({ 1.8 * scale, 3.2 * scale }) do
			local origin = hit.Position + Vector3.new(0, hOff, 0)
			for _, dir in ipairs(feelDirs) do
				local sideHit = workspace:Raycast(origin, dir, houseParams)
				if sideHit and sideHit.Instance and sideHit.Instance ~= hit.Instance and sideHit.Instance.Name ~= "Floor" and sideHit.Instance.Name ~= "Cover" then
					return
				end
			end
		end

		local candPos = hit.Position + Vector3.new(0, 3.1 * scale, 0)
		local dTarget = (candPos - targetPos).Magnitude
		if dTarget > maxPromptDist or dTarget < 1.6 then
			return
		end

		local winsPrompt = true
		for _, rPos in ipairs(rivalPositions) do
			if (candPos - rPos).Magnitude <= dTarget + 0.15 then
				winsPrompt = false
				break
			end
		end

		local tier = if isElevated
			then (if winsPrompt then 4 else 5)
			elseif winsPrompt and isFloor then 0
			elseif winsPrompt then 1
			elseif isFloor then 2
			else 3

		if tier < bestTier or (tier == bestTier and dTarget < bestDist) then
			bestTier = tier
			bestDist = dTarget
			bestSpot = candPos
		end
	end

	local radii = { 2.4, 3.1, 3.9, 4.8, 5.8, 7.0, 8.0 }
	for _, r in ipairs(radii) do
		if r <= maxPromptDist + 1.5 then
			for step = 0, 15 do
				local ang = (step / 16) * math.pi * 2
				local px = targetPos.X + math.cos(ang) * r
				local pz = targetPos.Z + math.sin(ang) * r
				local lowHit = workspace:Raycast(Vector3.new(px, floorY + 4.8, pz), Vector3.new(0, -8.5, 0), downParams)
				testSurfaceHit(lowHit)
				local highHit = workspace:Raycast(Vector3.new(px, targetPos.Y + 2.2, pz), Vector3.new(0, -10, 0), downParams)
				if highHit and (not lowHit or highHit.Instance ~= lowHit.Instance) then
					testSurfaceHit(highHit)
				end
			end
		end
	end

	if bestSpot then
		return bestSpot
	end

	-- Fallback toward Garage center so we never land inside outer walls or hovering above Floor
	local genPos = findGarageSpot(house)
	if genPos then
		if (genPos - targetPos).Magnitude <= maxPromptDist then
			return genPos
		end
		local dir = Vector3.new(genPos.X - targetPos.X, 0, genPos.Z - targetPos.Z)
		if dir.Magnitude > 0.2 then
			return Vector3.new(targetPos.X, floorY + 3.2 * scale, targetPos.Z) + dir.Unit * 3.0
		end
	end
	return Vector3.new(targetPos.X - 2.6, floorY + 3.2 * scale, targetPos.Z)
end

local function prepareForTeleport(disableAutoCollectMsg: string?): (boolean, string)
	teleportForceToken += 1
	if config.AutoCollect then
		config.AutoCollect = false
		autoLoopToken += 1
		autoWatchdogToken += 1
		autoLoopRunning = false
		lastCollectMsg = disableAutoCollectMsg or "Disabled (Teleported)"
		if beforeTeleportCallback then
			pcall(beforeTeleportCallback)
		end
		refreshLoopState()
	end
	stopFlightSession()

	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = getRootPart()
	if not char or not hum or not root or hum.Health <= 0 then
		return false, "Character not ready"
	end
	if hum.Sit or hum.SeatPart then
		hum.Sit = false
		task.wait(0.08)
	end
	return true, "ok"
end

function Material:TeleportToWorkbench(forcePhysical: boolean?): (boolean, string)
	if destroyed then
		return false, "Menu unloaded"
	end
	if not forcePhysical and (LocalPlayer:GetAttribute("PocketWorkbench") == true or LocalPlayer:GetAttribute("RickEyeOn") == true) then
		return true, "Pocket Workbench active"
	end
	local root0 = getRootPart()
	local curDim0 = LocalPlayer:GetAttribute("CurrentDimension")
	local homeDim0 = LocalPlayer:GetAttribute("HomeDimension")
	local inOrbit0 = LocalPlayer:GetAttribute("InOrbit") == true
	local inOtherDim0 = (homeDim0 ~= nil and curDim0 ~= nil and curDim0 ~= homeDim0) or inOrbit0
	if root0 and not inOtherDim0 then
		for _, station in ipairs(CollectionService:GetTagged("CraftingStation")) do
			if station:IsA("Model") and station:IsDescendantOf(workspace) then
				local okP, cf = pcall(function()
					return station:GetPivot()
				end)
				if okP and cf and (cf.Position - root0.Position).Magnitude < 12 then
					return true, "Already at Workbench"
				end
			end
		end
	end

	local spec = QUICK_STATIONS.workbench
	if not spec then
		return false, "Workbench config missing"
	end
	if isTeleportLockActive() then
		local waitEnd = os.clock() + 2.5
		while isTeleportLockActive() and os.clock() < waitEnd and not destroyed do
			task.wait(0.08)
		end
	end

	-- If in another dimension/planet or in combat, first ForceSendHomeNow so we are safely in the Garage
	if inOtherDim0 then
		self:ForceSendHomeNow()
		task.wait(0.2)
	end

	acquireTeleportLock()
	local finalOk = false
	local finalMsg = "Could not position at Workbench"

	pcall(function()
		local readyOk, readyErr = prepareForTeleport("Paused (Auto Workbench)")
		if not readyOk then
			finalMsg = readyErr
			return
		end
		local homePos = LocalPlayer:GetAttribute("HomePos")
		local house = findLocalPlayerBase()
		if not house and typeof(homePos) == "Vector3" then
			safeRequestStreamAround(homePos, 4.0, 1.2)
			pivotCharacterSafely(homePos + Vector3.new(0, 5, 0), nil)
			local tStart = os.clock()
			while not destroyed and os.clock() - tStart < 1.5 do
				house = findLocalPlayerBase()
				if house and (house:FindFirstChild("Garage") or house:FindFirstChild("Garage", true)) then
					break
				end
				task.wait(0.12)
			end
		end

		local rNow = getRootPart()
		local prompt, stationPos = findStationPromptInHouse(house, spec, rNow and rNow.Position or nil)
		if not stationPos and house then
			for _, mName in ipairs(spec.modelNames) do
				local mdl = house:FindFirstChild(mName, true)
				if mdl and mdl:IsA("Model") then
					local okCf, cf = pcall(function()
						return mdl:GetPivot()
					end)
					if okCf and cf then
						stationPos = cf.Position
						break
					end
				end
			end
		end
		if not stationPos and rNow then
			local nearDist = math.huge
			for _, st in ipairs(CollectionService:GetTagged("CraftingStation")) do
				if st:IsA("Model") and st:IsDescendantOf(workspace) then
					local okCf, cf = pcall(function() return st:GetPivot() end)
					if okCf and cf then
						local d = (cf.Position - rNow.Position).Magnitude
						if d < nearDist then
							nearDist = d
							stationPos = cf.Position
							prompt = findPromptInContainer(st, spec.promptNames) or prompt
						end
					end
				end
			end
		end
		if not stationPos then
			finalMsg = "Garage Workbench not found (build Workbench first)"
			return
		end

		local maxUseDist = 6.2
		local destPos = if house then findCleanSpotNearTarget(house, stationPos, maxUseDist, prompt) else (stationPos + Vector3.new(-3.0, 0.8, 0))
		if destPos then
			safeRequestStreamAround(destPos, 2.5, 0.9)
			pivotCharacterSafely(destPos, stationPos)
			task.wait(0.03)
		end

		local rAfter = getRootPart()
		if rAfter then
			rAfter.Anchored = false
			rAfter.AssemblyLinearVelocity = Vector3.zero
			rAfter.AssemblyAngularVelocity = Vector3.zero
		end
		finalOk = true
		finalMsg = "Teleported to Garage Workbench"
		lastHomeMsg = finalMsg
	end)

	releaseTeleportLock()
	return finalOk, finalMsg
end

local function isWorkbenchUiVisible(): boolean
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	local hud = pg and pg:FindFirstChild("HUD")
	if not hud then
		return false
	end
	for _, d in ipairs(hud:GetDescendants()) do
		if d:IsA("TextLabel") and d.Text == "RICK'S WORKBENCH" then
			local allVis = true
			local cur: Instance? = d
			while cur and cur ~= hud do
				if cur:IsA("GuiObject") and not cur.Visible then
					allVis = false
					break
				end
				cur = cur.Parent
			end
			if allVis then
				return true
			end
		end
	end
	return false
end

function Material:IsWorkbenchOpen(): boolean
	return isWorkbenchUiVisible()
end

local function resolveExecGlobal(name: string): any
	local okGenv, genv = pcall(function()
		return getgenv and getgenv()
	end)
	if okGenv and type(genv) == "table" and type(genv[name]) == "function" then
		return genv[name]
	end
	local raw = rawget(_G, name)
	if type(raw) == "function" then
		return raw
	end
	local okFenv, fenv = pcall(function()
		return getfenv and getfenv(0)
	end)
	if okFenv and type(fenv) == "table" and type(fenv[name]) == "function" then
		return fenv[name]
	end
	return nil
end

local function trySignalOpenCraftingRemote(): boolean
	local oc = ReplicatedStorage:FindFirstChild("OpenCrafting")
	if not oc or not oc:IsA("RemoteEvent") then
		return false
	end
	if isWorkbenchUiVisible() then
		return true
	end
	local fs = resolveExecGlobal("firesignal")
	if not fs then
		pcall(function()
			if typeof(firesignal) == "function" then
				fs = firesignal
			end
		end)
	end
	if type(fs) == "function" and pcall(fs, oc.OnClientEvent) then
		local d = os.clock() + 0.14
		while not isWorkbenchUiVisible() and os.clock() < d and not destroyed do
			task.wait(0.03)
		end
		if isWorkbenchUiVisible() then
			return true
		end
	end
	local gc = resolveExecGlobal("getconnections")
	if not gc then
		pcall(function()
			if typeof(getconnections) == "function" then
				gc = getconnections
			end
		end)
	end
	if type(gc) == "function" then
		local okC, conns = pcall(gc, oc.OnClientEvent)
		if okC and type(conns) == "table" and #conns > 0 then
			local firedAny = false
			for _, c in ipairs(conns) do
				if c and (c :: any).Connected ~= false and (c :: any).Enabled ~= false and type((c :: any).Fire) == "function" then
					if pcall(function() (c :: any):Fire() end) then
						firedAny = true
					end
				end
			end
			if firedAny then
				local d = os.clock() + 0.14
				while not isWorkbenchUiVisible() and os.clock() < d and not destroyed do
					task.wait(0.03)
				end
				if isWorkbenchUiVisible() then
					return true
				end
			end
			local spawnedAny = false
			for _, c in ipairs(conns) do
				if c and (c :: any).Connected ~= false and (c :: any).Enabled ~= false and type((c :: any).Function) == "function" then
					if pcall(function() task.spawn((c :: any).Function) end) then
						spawnedAny = true
					end
				end
			end
			if spawnedAny then
				local d = os.clock() + 0.18
				while not isWorkbenchUiVisible() and os.clock() < d and not destroyed do
					task.wait(0.03)
				end
				if isWorkbenchUiVisible() then
					return true
				end
			end
		end
	end
	return isWorkbenchUiVisible()
end

local function findClosestWorkbenchPrompt(maxRange: number): (ProximityPrompt?, Vector3?, number)
	local root = getRootPart()
	local spec = QUICK_STATIONS.workbench
	if not root or not spec then
		return nil, nil, math.huge
	end
	local house = findLocalPlayerBase()
	local nearPrompt: ProximityPrompt? = nil
	local nearPos: Vector3? = nil
	local nearDist = math.huge

	local pHouse, posHouse = findStationPromptInHouse(house, spec, root.Position)
	if pHouse and posHouse then
		local d = (posHouse - root.Position).Magnitude
		if d < nearDist then
			nearDist = d
			nearPrompt = pHouse
			nearPos = posHouse
		end
	end

	for _, station in ipairs(CollectionService:GetTagged("CraftingStation")) do
		if station:IsA("Model") and station:IsDescendantOf(workspace) then
			local cp = findPromptInContainer(station, spec.promptNames)
			local pPos = if cp then getPromptWorldPos(cp) else nil
			if not pPos then
				local okP, cf = pcall(function() return station:GetPivot() end)
				if okP and cf then
					pPos = cf.Position
				end
			end
			if pPos then
				local d = (pPos - root.Position).Magnitude
				if d < nearDist then
					nearDist = d
					nearPrompt = cp
					nearPos = pPos
				end
			end
		end
	end

	if nearDist > maxRange then
		return nil, nil, nearDist
	end
	return nearPrompt, nearPos, nearDist
end

function Material:OpenWorkbenchNearOnly(): (boolean, string)
	if destroyed then
		return false, "Menu unloaded"
	end
	if isWorkbenchUiVisible() then
		return true, "Workbench already open"
	end

	local isPocket = LocalPlayer:GetAttribute("PocketWorkbench") == true or LocalPlayer:GetAttribute("RickEyeOn") == true
	local nearPrompt, _, nearDist = findClosestWorkbenchPrompt(24)

	if not isPocket and nearDist > 24 then
		if nearDist < 1e7 then
			return false, ("Too far from Workbench (%.0fm > 24m) - use Teleport to Workbench first"):format(nearDist)
		end
		return false, "Not near Workbench - use Teleport to Workbench first"
	end

	local opened = false
	if nearPrompt and nearDist <= 24 and (nearPrompt.Enabled ~= false) then
		opened = fireOrHoldPrompt(nearPrompt, function()
			return not destroyed
		end, false)
		if opened then
			local waitEnd = os.clock() + 0.16
			while not isWorkbenchUiVisible() and os.clock() < waitEnd and not destroyed do
				task.wait(0.03)
			end
		end
	end

	if not isWorkbenchUiVisible() then
		if trySignalOpenCraftingRemote() then
			opened = true
		end
	end

	if isWorkbenchUiVisible() then
		opened = true
	end
	if opened then
		lastHomeMsg = "Workbench opened"
		return true, lastHomeMsg
	end
	return false, "Could not open Workbench"
end

function Material:OpenWorkbench(silentMode: boolean?): (boolean, string)
	if destroyed then
		return false, "Menu unloaded"
	end
	if isWorkbenchUiVisible() then
		local msgAlready = "Workbench already open"
		lastHomeMsg = msgAlready
		return true, msgAlready
	end

	local isPocket = LocalPlayer:GetAttribute("PocketWorkbench") == true or LocalPlayer:GetAttribute("RickEyeOn") == true
	if not isPocket and LocalPlayer:GetAttribute("RickEye") == true then
		local re = ReplicatedStorage:FindFirstChild("RickEye")
		if re and re:IsA("RemoteEvent") then
			pcall(function() re:FireServer(true) end)
			local eyeDeadline = os.clock() + 0.18
			while os.clock() < eyeDeadline and not destroyed do
				if LocalPlayer:GetAttribute("RickEyeOn") == true or LocalPlayer:GetAttribute("PocketWorkbench") == true then
					isPocket = true
					break
				end
				task.wait(0.03)
			end
		end
	end

	-- 1) Remote open in place when PocketWorkbench / RickEye is active
	if isPocket and trySignalOpenCraftingRemote() then
		local waitRemote = os.clock() + 0.20
		while not isWorkbenchUiVisible() and os.clock() < waitRemote and not destroyed do
			task.wait(0.03)
		end
		if isWorkbenchUiVisible() then
			local msgRemote = "Workbench opened remotely"
			lastHomeMsg = msgRemote
			if not silentMode then
				sendNotice("Workbench", msgRemote, Color3.fromRGB(52, 211, 153))
			end
			return true, msgRemote
		end
	end

	-- 2) If already standing within HUDClient's 20m Workbench range, open in place
	local nearPrompt, _, nearDist = findClosestWorkbenchPrompt(20)
	local opened = false
	if nearPrompt and nearDist <= 20 and nearPrompt.Enabled ~= false then
		opened = fireOrHoldPrompt(nearPrompt, function()
			return not destroyed
		end, false)
		if opened then
			local waitNear = os.clock() + 0.16
			while not isWorkbenchUiVisible() and os.clock() < waitNear and not destroyed do
				task.wait(0.03)
			end
		end
		if not isWorkbenchUiVisible() then
			if trySignalOpenCraftingRemote() then
				opened = true
			end
		end
		if isWorkbenchUiVisible() or opened then
			local msgNear = "Workbench opened"
			lastHomeMsg = msgNear
			if not silentMode then
				sendNotice("Workbench", msgNear, Color3.fromRGB(52, 211, 153))
			end
			return true, msgNear
		end
	end

	-- 3) Otherwise teleport to Workbench & open so HUDClient 20m proximity check keeps it open
	local okTp, msgTp = self:TeleportToWorkbench(true)
	if not okTp then
		return false, msgTp
	end

	local root = getRootPart()
	local prompt, bestPos, bestDist = findClosestWorkbenchPrompt(45)
	if root and prompt and bestPos and bestDist > 6.0 then
		local delta = root.Position - bestPos
		local flatUnit = if Vector3.new(delta.X, 0, delta.Z).Magnitude > 0.25
			then Vector3.new(delta.X, 0, delta.Z).Unit
			else Vector3.new(-1, 0, 0)
		local stepPos = bestPos + flatUnit * 3.5 + Vector3.new(0, 2.5, 0)
		pivotCharacterSafely(stepPos, bestPos)
		RunService.Heartbeat:Wait()
		task.wait(0.06)
	end

	if prompt then
		opened = fireOrHoldPrompt(prompt, function()
			return not destroyed
		end, false)
		if opened then
			local waitUiEnd = os.clock() + 0.16
			while not isWorkbenchUiVisible() and os.clock() < waitUiEnd and not destroyed do
				task.wait(0.03)
			end
		end
	end

	if not isWorkbenchUiVisible() and (isPocket or (prompt ~= nil and bestDist <= 20)) then
		if trySignalOpenCraftingRemote() then
			opened = true
		end
	end

	if isWorkbenchUiVisible() then
		opened = true
	end

	local msg = if opened then "Workbench opened" else "Teleported near Workbench (tap prompt to open)"
	lastHomeMsg = msg
	if not silentMode then
		sendNotice("Workbench", msg, if opened then Color3.fromRGB(52, 211, 153) else Color3.fromRGB(251, 191, 36))
	end
	return opened, msg
end

function Material:QuickInteract(stationKey: string): (boolean, string, boolean)
	if destroyed then
		return false, "Menu unloaded", false
	end
	local spec = QUICK_STATIONS[stationKey]
	if not spec then
		return false, "Unknown station: " .. tostring(stationKey), false
	end
	if isTeleportLockActive() then
		return false, "Teleport already in progress", false
	end
	acquireTeleportLock()

	local finalOk = false
	local finalMsg = "Quick interact failed"

	local runOk, runErr = pcall(function()
		local readyOk, readyErr = prepareForTeleport("Paused (Quick Interact)")
		if not readyOk then
			finalOk = false
			finalMsg = readyErr
			lastHomeMsg = finalMsg
			sendNotice("Quick Interact", finalMsg, Color3.fromRGB(248, 113, 113))
			return
		end

		local root = getRootPart()
		if not root then
			finalOk = false
			finalMsg = "HumanoidRootPart not found"
			return
		end

		local curDim = LocalPlayer:GetAttribute("CurrentDimension")
		local homeDim = LocalPlayer:GetAttribute("HomeDimension")
		local homePos = LocalPlayer:GetAttribute("HomePos")
		local inOrbit = LocalPlayer:GetAttribute("InOrbit") == true
		local inOtherDim = (homeDim ~= nil and curDim ~= nil and curDim ~= homeDim) or inOrbit

		local localHouse = findLocalPlayerBase()
		local nearPrompt, nearPos = findStationPromptInHouse(localHouse, spec, root.Position)
		if nearPrompt and nearPos and not inOtherDim then
			local nearMax = if nearPrompt.MaxActivationDistance > 1 then nearPrompt.MaxActivationDistance else spec.maxDist
			local maxAct = math.min(spec.maxDist, nearMax - 0.5)
			if (nearPos - root.Position).Magnitude <= maxAct then
				local okTrig = fireOrHoldPrompt(nearPrompt, function()
					return not destroyed
				end, false)
				finalOk = okTrig
				if okTrig then
					finalMsg = "Opened " .. spec.label
					lastHomeMsg = finalMsg
					sendNotice("Quick Interact", finalMsg, Color3.fromRGB(52, 211, 153))
				else
					finalMsg = "Could not trigger " .. spec.label .. " prompt"
					lastHomeMsg = finalMsg
					sendNotice("Quick Interact", finalMsg, Color3.fromRGB(248, 113, 113))
				end
				return
			end
		end

		-- Save return spot when teleporting from afar (> 28 studs from HomePos/House)
		local originHousePos: Vector3? = if typeof(homePos) == "Vector3"
			then homePos
			elseif localHouse then localHouse:GetPivot().Position
			else nil
		if inOtherDim or not originHousePos or (root.Position - originHousePos).Magnitude > 28 then
			savedReturnCFrame = root.CFrame
			savedReturnDim = curDim
		end

		if inOtherDim then
			local goHome = ReplicatedStorage:FindFirstChild("GoHome")
			if goHome and goHome:IsA("RemoteEvent") then
				pcall(function()
					goHome:FireServer("start")
				end)
				lastHomeMsg = "Returning home for " .. spec.label .. "..."
				sendNotice("Quick Interact", lastHomeMsg, Color3.fromRGB(56, 189, 248))

				local waitStart = os.clock()
				while not destroyed and os.clock() - waitStart < 8.5 do
					task.wait(0.2)
					local nowDim = LocalPlayer:GetAttribute("CurrentDimension")
					local nowOrbit = LocalPlayer:GetAttribute("InOrbit") == true
					if (homeDim == nil or nowDim == homeDim) and not nowOrbit and findLocalPlayerBase() then
						break
					end
				end
			end
		end

		local house = findLocalPlayerBase()
		if not house and typeof(homePos) == "Vector3" then
			lastHomeMsg = "Streaming Garage..."
			safeRequestStreamAround(homePos, 4.0, 1.4)
			pivotCharacterSafely(homePos + Vector3.new(0, 6, 0), nil)
			root = getRootPart()
			if root then
				root.Anchored = true
				local tStart = os.clock()
				while not destroyed and os.clock() - tStart < 1.8 do
					house = findLocalPlayerBase()
					if house and (house:FindFirstChild("Garage") or house:FindFirstChild("Garage", true)) then
						break
					end
					task.wait(0.15)
				end
				if root.Parent then
					root.Anchored = false
				end
			end
		end

		local rNow = getRootPart()
		local prompt, stationPos = findStationPromptInHouse(house, spec, rNow and rNow.Position or nil)
		if not prompt or not stationPos then
			finalOk = false
			finalMsg = spec.label .. " prompt not found (must be built in Garage)"
			lastHomeMsg = finalMsg
			sendNotice("Quick Interact", finalMsg, Color3.fromRGB(248, 113, 113))
			return
		end

		local rawPromptMax = if prompt.MaxActivationDistance > 1 then prompt.MaxActivationDistance else spec.maxDist
		local maxUseDist = math.max(4.5, math.min(spec.maxDist, rawPromptMax - 0.8))
		local destPos = if house then findCleanSpotNearTarget(house, stationPos, maxUseDist, prompt) else (stationPos + Vector3.new(-3.2, 0.8, 0))
		if destPos then
			safeRequestStreamAround(destPos, 2.5, 0.9)
			pivotCharacterSafely(destPos, stationPos)
			task.wait(0.03)
		end

		local rAfter = getRootPart()
		if rAfter then
			rAfter.Anchored = false
			rAfter.AssemblyLinearVelocity = Vector3.zero
			rAfter.AssemblyAngularVelocity = Vector3.zero
		end

		local okTrig = fireOrHoldPrompt(prompt, function()
			return not destroyed
		end, false)
		finalOk = okTrig
		if okTrig then
			finalMsg = "Opened " .. spec.label
			lastHomeMsg = finalMsg
			sendNotice("Quick Interact", finalMsg, Color3.fromRGB(52, 211, 153))
		else
			finalMsg = "Could not trigger " .. spec.label .. " prompt"
			lastHomeMsg = finalMsg
			sendNotice("Quick Interact", finalMsg, Color3.fromRGB(248, 113, 113))
		end
	end)

	releaseTeleportLock()
	if not runOk then
		local rRecover = getRootPart()
		if rRecover then
			rRecover.Anchored = false
		end
		lastHomeMsg = "Error: " .. tostring(runErr)
		return false, lastHomeMsg, false
	end
	return finalOk, finalMsg, (finalOk and spec.opensFullUi == true)
end

function Material:ReturnToSavedSpot(): (boolean, string)
	if destroyed then
		return false, "Menu unloaded"
	end
	if not savedReturnCFrame then
		return false, "No previous spot saved yet"
	end
	if isTeleportLockActive() then
		return false, "Teleport already in progress"
	end
	local curDim = LocalPlayer:GetAttribute("CurrentDimension")
	if savedReturnDim ~= nil and curDim ~= nil and curDim ~= savedReturnDim then
		return false, ("Switch back to dimension %s first"):format(tostring(savedReturnDim))
	end

	acquireTeleportLock()
	local targetCF = savedReturnCFrame
	local finalOk = false
	local finalMsg = "Return failed"

	pcall(function()
		local readyOk, readyErr = prepareForTeleport("Paused (Returned)")
		if not readyOk then
			finalMsg = readyErr
			return
		end
		safeRequestStreamAround(targetCF.Position, 2.5, 0.9)
		local moved = pivotCharacterSafely(targetCF.Position, targetCF.Position + targetCF.LookVector * 10)
		if moved then
			task.wait(0.03)
			savedReturnCFrame = nil
			savedReturnDim = nil
			finalOk = true
			finalMsg = "Returned to previous location"
			lastHomeMsg = finalMsg
			sendNotice("Return", finalMsg, Color3.fromRGB(52, 211, 153))
		end
	end)

	releaseTeleportLock()
	return finalOk, finalMsg
end

function Material:ForceSendHomeNow(): (boolean, string)
	if destroyed then
		return false, "Menu unloaded"
	end

	-- Preempt any active AutoCollect or stalled teleport immediately
	local myForceToken = teleportForceToken + 1
	teleportForceToken = myForceToken
	acquireTeleportLock()

	local finalOk = false
	local finalMsg = "Force Home failed"

	local runOk, runErr = pcall(function()
		local readyOk, readyErr = prepareForTeleport("Paused (Forced Home)")
		myForceToken = teleportForceToken
		if not readyOk then
			finalMsg = readyErr
			lastHomeMsg = finalMsg
			sendNotice("Force Home", finalMsg, Color3.fromRGB(248, 113, 113))
			return
		end

		local char = LocalPlayer.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		local root = getRootPart()
		if not char or not hum or not root or hum.Health <= 0 then
			finalMsg = "Character not ready"
			return
		end

		-- Force-clear physics traps / ragdolls / zero-G / seats before warping
		local wasSeated = hum.SeatPart ~= nil
		hum.Sit = false
		hum.PlatformStand = false
		pcall(function()
			hum:SetAttribute("Frozen", nil)
			char:SetAttribute("FallRagdoll", nil)
			char:SetAttribute("LocalLimp", nil)
			LocalPlayer:SetAttribute("Crafting", false)
			if workspace.Gravity < 100 then
				workspace.Gravity = 196.2
			end
		end)
		if wasSeated then
			task.wait(0.08)
		end
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero

		local curDim = LocalPlayer:GetAttribute("CurrentDimension")
		local homeDim = LocalPlayer:GetAttribute("HomeDimension")
		local homePos = LocalPlayer:GetAttribute("HomePos")
		local inOrbit = LocalPlayer:GetAttribute("InOrbit") == true
		local inOtherDim = (homeDim ~= nil and curDim ~= nil and curDim ~= homeDim) or inOrbit

		local localHouse = findLocalPlayerBase()
		if localHouse then
			local gSpot, gLook = findGarageSpot(localHouse)
			if gSpot then
				cachedGarageSpot = gSpot
				cachedGarageLook = gLook
			end
		end
		if typeof(homePos) == "Vector3" then
			cachedHomeOrigin = homePos
		end

		-- Save return spot when escaping from afar
		local originHousePos: Vector3? = if typeof(homePos) == "Vector3"
			then homePos
			elseif localHouse then localHouse:GetPivot().Position
			else cachedGarageSpot
		if inOtherDim or not originHousePos or (root.Position - originHousePos).Magnitude > 28 then
			savedReturnCFrame = root.CFrame
			savedReturnDim = curDim
		end

		local destPos: Vector3? = if localHouse then findGarageSpot(localHouse) else nil
		local lookPos: Vector3? = cachedGarageLook
		if not destPos then
			destPos = cachedGarageSpot
		end
		if not destPos and typeof(homePos) == "Vector3" then
			destPos = homePos + Vector3.new(0, 3.5 * getCharacterScale(), 0)
		end
		if not destPos and cachedHomeOrigin then
			destPos = cachedHomeOrigin + Vector3.new(0, 3.5 * getCharacterScale(), 0)
		end
		if not destPos and homeDim ~= nil then
			local wi = getWorldInfo()
			if wi and type(wi.origin) == "function" then
				local okO, wOrig = pcall(wi.origin, homeDim)
				if okO and typeof(wOrig) == "Vector3" then
					destPos = wOrig + Vector3.new(0, 5, 0)
				end
			end
			if not destPos and wi and typeof(wi.C137_ORIGIN) == "Vector3" then
				destPos = wi.C137_ORIGIN + Vector3.new(0, 5, 0)
			end
		end
		if not destPos then
			destPos = Vector3.new(139, 5, 82)
		end

		if not destPos then
			-- Last resort: fire official server GoHome / CruiserHome cleanly
			if inOrbit then
				local ch = ReplicatedStorage:FindFirstChild("CruiserHome")
				if ch and ch:IsA("RemoteFunction") then
					task.spawn(function() pcall(function() ch:InvokeServer() end) end)
				end
			end
			local gh = ReplicatedStorage:FindFirstChild("GoHome")
			if gh and gh:IsA("RemoteEvent") then
				pcall(function() gh:FireServer("start") end)
			end
			finalOk = false
			finalMsg = "Home coords unavailable; triggered Server GoHome"
			lastHomeMsg = finalMsg
			return
		end

		-- Force-unveil dimension locally + dispatch server sync in parallel (0s client wait, Combat & Distant Planet safe)
		local inCombatNow, combatRemain = isPlayerInCombat()
		local farFromHouse = not originHousePos or (root.Position - originHousePos).Magnitude > 28
		if inOtherDim or inCombatNow or farFromHouse then
			pcall(function()
				LocalPlayer:SetAttribute("InOrbit", nil)
				if homeDim ~= nil then
					LocalPlayer:SetAttribute("CurrentDimension", homeDim)
				end
			end)
			task.spawn(function()
				dispatchServerReturnHome(inOrbit, tostring(curDim or ""))
			end)
		end

		-- Unveil hidden house visibility if veiled by DimensionVisibility
		local hCheck = findLocalPlayerBase()
		if hCheck then
			if hCheck.Parent ~= workspace then
				hCheck.Parent = workspace
			end
			local gPart = hCheck:FindFirstChild("Garage")
			if gPart then
				for _, d in ipairs(gPart:GetDescendants()) do
					if d:IsA("BasePart") and d.LocalTransparencyModifier > 0.5 then
						d.LocalTransparencyModifier = 0
					end
				end
			end
		end

		-- Instant anchor + pre-stream + floor snap (Void-proof)
		root.Anchored = true
		safeRequestStreamAround(destPos :: Vector3, 3.0, 1.0)
		pivotCharacterSafely((destPos :: Vector3) + Vector3.new(0, 1.5, 0), lookPos)

		sharedFloorParams.FilterDescendantsInstances = { char }
		local floorParams = sharedFloorParams

		local groundHit: RaycastResult? = nil
		local streamEnd = os.clock() + 1.0
		while not destroyed and myForceToken == teleportForceToken and os.clock() < streamEnd do
			local houseNow = findLocalPlayerBase()
			if houseNow then
				local cleanSpot, cleanLook = findGarageSpot(houseNow)
				if cleanSpot then
					destPos = cleanSpot
					lookPos = cleanLook
					cachedGarageSpot = cleanSpot
					cachedGarageLook = cleanLook
				end
			end
			groundHit = workspace:Raycast((destPos :: Vector3) + Vector3.new(0, 6, 0), Vector3.new(0, -18, 0), floorParams)
			if groundHit and groundHit.Instance then
				break
			end
			task.wait(0.04)
		end

		local scale = getCharacterScale()
		local finalSpot = if groundHit then (groundHit.Position + Vector3.new(0, 3.1 * scale, 0)) else (destPos :: Vector3)
		pivotCharacterSafely(finalSpot, lookPos)
		root = getRootPart()
		if root and root.Parent then
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
			root.Anchored = false
		end

		-- Post-warp stability & Combat/Planet Server Sync Guardian:
		-- Keeps player safely grounded inside the Garage out of enemy reach while waiting out any active CombatUntil timer,
		-- then automatically completes PlanetTravel("home") / GoHome server sync so distant planet return never fails!
		task.spawn(function()
			local syncDeadline = os.clock() + (if inOtherDim or inCombatNow then math.max(2.5, combatRemain + 3.5) else 0.65)
			local lastRemoteTry = 0
			local serverSyncedHome = not inOtherDim
			while not destroyed and myForceToken == teleportForceToken and os.clock() < syncDeadline do
				local r = getRootPart()
				if not r then
					break
				end
				-- If server or gravity tried to pull the player away from the Garage while waiting out Combat, snap back to Garage floor
				local distFromGarage = (r.Position - finalSpot).Magnitude
				if distFromGarage > 35 or r.AssemblyLinearVelocity.Y < -20 then
					r.AssemblyLinearVelocity = Vector3.zero
					r.AssemblyAngularVelocity = Vector3.zero
					pivotCharacterSafely(finalSpot, lookPos)
				end

				if not serverSyncedHome then
					local nowClock = os.clock()
					local stillCombat, remC = isPlayerInCombat()
					if stillCombat then
						lastHomeMsg = ("Safe in Garage (Clearing Combat: %.1fs)..."):format(remC)
					end
					if nowClock - lastRemoteTry >= 0.45 then
						lastRemoteTry = nowClock
						if dispatchServerReturnHome(inOrbit, tostring(curDim or "")) and not stillCombat then
							serverSyncedHome = true
							task.wait(0.06)
							pivotCharacterSafely(finalSpot, lookPos)
							lastHomeMsg = "Safely returned to Garage (Server Synced)"
							break
						end
					end
				end
				task.wait(0.06)
			end
		end)

		finalOk = true
		finalMsg = if inCombatNow
			then ("Escaped Combat to Garage (%.1fs timer clearing safely)"):format(combatRemain)
			elseif inOtherDim then "Returned to Earth Garage (Server Synced)"
			else "Returned to Garage"
		lastHomeMsg = finalMsg
		sendNotice("Home", finalMsg, Color3.fromRGB(52, 211, 153))
	end)

	releaseTeleportLock()
	if not runOk then
		local rRec = getRootPart()
		if rRec then
			rRec.Anchored = false
		end
		lastHomeMsg = "Home error: " .. tostring(runErr)
		return false, lastHomeMsg
	end
	return finalOk, finalMsg
end

function Material:SafeReturnEarthHouse(): (boolean, string)
	return self:ForceSendHomeNow()
end

function Material:TravelToCitadelStand(standKind: string?): (boolean, string, ProximityPrompt?)
	if destroyed then
		return false, "Menu unloaded", nil
	end
	if isTeleportLockActive() then
		local waitEnd = os.clock() + 2.5
		while isTeleportLockActive() and os.clock() < waitEnd and not destroyed do
			task.wait(0.08)
		end
	end

	acquireTeleportLock()
	local finalOk = false
	local finalMsg = "Citadel travel failed"
	local foundPrompt: ProximityPrompt? = nil

	local runOk, runErr = pcall(function()
		local readyOk, readyErr = prepareForTeleport("Paused (Citadel Shop)")
		if not readyOk then
			finalMsg = readyErr
			return
		end

		local root0 = getRootPart()
		local curDim = tostring(LocalPlayer:GetAttribute("CurrentDimension") or "")
		local citReq = getWorldTargetFromId("Citadel")

		if root0 and curDim ~= "Citadel" then
			savedReturnCFrame = root0.CFrame
			savedReturnDim = LocalPlayer:GetAttribute("CurrentDimension")
		end

		if curDim ~= "Citadel" and citReq then
			local okP = tryPortalGunToTarget(citReq)
			if not okP then
				local okW, msgW = directCoordinateWarpToWorld(citReq)
				if not okW then
					finalMsg = msgW
					return
				end
			else
				task.wait(0.25)
			end
		end

		local kind = string.lower(tostring(standKind or "market"))
		local kwMap: { [string]: { string } } = {
			pawn = { "pawn", "sell", "scrap", "material", "trade" },
			serum = { "serum", "race", "dna", "gene" },
			morty = { "morty", "daycare", "gacha" },
			market = { "schmeckle", "market", "crate", "vendor", "merchant", "shop" },
		}
		local excludeMap: { [string]: { string } } = {
			market = { "serum", "race", "dna", "gene", "pawn", "sell", "scrap", "morty", "daycare", "gacha" },
			pawn = { "serum", "race", "dna", "gene", "schmeckle", "morty", "daycare", "gacha" },
			serum = { "schmeckle", "pawn", "sell", "scrap", "morty", "daycare", "gacha" },
			morty = { "serum", "race", "dna", "gene", "schmeckle", "pawn" },
		}
		local keywords = kwMap[kind] or kwMap.market
		local excludes = excludeMap[kind] or {}

		local function scanCitadelStand(): (ProximityPrompt?, Vector3?)
			local cit = workspace:FindFirstChild("Dim_Citadel")
			if not cit then
				return nil, nil
			end
			local bestScore = -1
			local bestP: ProximityPrompt? = nil
			local bestPos: Vector3? = nil
			local rNow = getRootPart()
			for _, desc in ipairs(cit:GetDescendants()) do
				if desc:IsA("ProximityPrompt") and desc.Enabled then
					local pPos = getPromptWorldPos(desc)
					if pPos then
						local haystack = string.lower(
							(desc.Name or "")
								.. " "
								.. (desc.ActionText or "")
								.. " "
								.. (desc.ObjectText or "")
								.. " "
								.. (if desc.Parent then desc.Parent.Name else "")
								.. " "
								.. (if desc.Parent and desc.Parent.Parent then desc.Parent.Parent.Name else "")
						)
						local excluded = false
						for _, exKw in ipairs(excludes) do
							if string.find(haystack, exKw, 1, true) then
								excluded = true
								break
							end
						end
						if not excluded then
							local score = 0
							for idx, kw in ipairs(keywords) do
								if string.find(haystack, kw, 1, true) then
									score = 100 - idx
									break
								end
							end
							if score >= 50 and (score > bestScore or (score == bestScore and rNow and bestPos and (pPos - rNow.Position).Magnitude < (bestPos - rNow.Position).Magnitude)) then
								bestScore = score
								bestP = desc
								bestPos = pPos
							end
						end
					end
				end
			end
			return bestP, bestPos
		end

		local pStand, posStand = scanCitadelStand()
		if not pStand then
			local cit = workspace:FindFirstChild("Dim_Citadel")
			local centerPos: Vector3? = nil
			if cit then
				local tc = cit:GetAttribute("TrafficCenter")
				if typeof(tc) == "Vector3" then
					centerPos = tc
				else
					local sc = cit:FindFirstChild("Domes") and cit.Domes:FindFirstChild("Shell_Central")
					if sc and sc:IsA("Model") then
						local okCf, cf = pcall(function() return sc:GetPivot() end)
						if okCf and cf then
							centerPos = Vector3.new(cf.Position.X, cf.Position.Y - 260, cf.Position.Z)
						end
					end
				end
			end
			if centerPos then
				safeRequestStreamAround(centerPos, 3.0, 1.2)
				local hit = workspace:Raycast(centerPos + Vector3.new(0, 120, 0), Vector3.new(0, -300, 0), sharedFloorParams)
				local landPos = if hit then (hit.Position + Vector3.new(0, 4.0 * getCharacterScale(), 0)) else (centerPos + Vector3.new(0, 4.5, 0))
				pivotCharacterSafely(landPos, landPos + Vector3.new(0, 0, -10))
				task.wait(0.25)
				pStand, posStand = scanCitadelStand()
			end
		end

		if pStand and posStand then
			foundPrompt = pStand
			local rNow = getRootPart()
			if rNow and (posStand - rNow.Position).Magnitude > 6.5 then
				local stepDir = Vector3.new(rNow.Position.X - posStand.X, 0, rNow.Position.Z - posStand.Z)
				local unitDir = if stepDir.Magnitude > 0.3 then stepDir.Unit else Vector3.new(-1, 0, 0)
				local standSpot = posStand + unitDir * 3.8 + Vector3.new(0, 2.2, 0)
				pivotCharacterSafely(standSpot, posStand)
				task.wait(0.12)
			end
		end

		local rFinal = getRootPart()
		if rFinal and rFinal.Parent then
			rFinal.Anchored = false
			rFinal.AssemblyLinearVelocity = Vector3.zero
			rFinal.AssemblyAngularVelocity = Vector3.zero
		end
		-- Allow 2 physics/replication beats so Server sees updated unanchored HumanoidRootPart position before shop invoke
		task.wait(0.22)

		finalOk = true
		finalMsg = if foundPrompt
			then ("At Citadel %s stand (%s)"):format(kind, tostring(foundPrompt.ObjectText ~= "" and foundPrompt.ObjectText or foundPrompt.Name))
			else ("Arrived in Citadel Central (%s)"):format(kind)
		lastHomeMsg = finalMsg
	end)

	releaseTeleportLock()
	if not runOk then
		finalMsg = "Citadel travel error: " .. tostring(runErr)
		return false, finalMsg, nil
	end
	return finalOk, finalMsg, foundPrompt
end

function Material:OpenCitadelStand(standKind: string?): (boolean, string)
	if destroyed then
		return false, "Menu unloaded"
	end
	local ok, msg, prompt = self:TravelToCitadelStand(standKind)
	if not ok then
		return false, msg
	end
	if prompt and prompt.Enabled then
		local triggered = fireOrHoldPrompt(prompt, function()
			return not destroyed
		end, false)
		if triggered then
			return true, msg .. " (Opened)"
		end
	end
	return true, msg
end

function Material:IsAutoCollecting(): boolean
	return config.AutoCollect == true
end

function Material:GetStatusText(): string
	local filterLabel = getSelectedItemsLabel()
	if not (config.ScanEsp or config.ShowBeam or config.AutoCollect) then
		local now = os.clock()
		if now - cachedOffClock >= 2.5 then
			cachedOffClock = now
			local matches = scanMatchingNodes(true)
			cachedOffAvail = #matches
		end
		return ("Filter: %s | Nearby: %d | Collected: %d\nStatus: OFF"):format(filterLabel, cachedOffAvail, collectedCount)
	end
	if config.ScanEsp or config.ShowBeam then
		return ("%s\nAuto Loot (%s): %s (Collected: %d)"):format(lastSummaryText, filterLabel, lastCollectMsg, collectedCount)
	end
	return ("Filter: %s | Nearby: %d | Collected: %d\nAuto Loot: %s"):format(filterLabel, lastNearbyMatchCount, collectedCount, lastCollectMsg)
end

function Material:Destroy()
	destroyed = true
	config.ScanEsp = false
	config.ShowBeam = false
	config.AutoCollect = false
	config.AutoCrossPlanet = false
	autoLoopToken += 1
	autoWatchdogToken += 1
	autoLoopRunning = false
	releaseTeleportLock()
	if charAddedConn then
		charAddedConn:Disconnect()
		charAddedConn = nil
	end
	stopFlightSession()
	releaseLootPhysics()
	refreshLoopState()
	clearAllVisuals()
	table.clear(nodeInfoCache)
	table.clear(skippedNodes)
	table.clear(nodeFailCounts)
	table.clear(nodeFailAt)
	table.clear(charPartsCache)
	charCachedRef = nil
end

return Material

end)()

-- === MODULE: AutomationModule ===
local Automation = (function()
--[[
	AutomationModule
	Fast Auto Research & Auto Craft module for PortalG.
	Uses GameData, ResearchLab live minigame auto-solver, and the game's RemoteFunctions directly:
	  - Research: Solves all 3 ResearchLab minigames live (scan, circuit, gyro, mix) cleanly without auto-cancel
	  - Craft: Standard CraftItem, paced Fast Assemble (assemble -> CraftFinish "done"), & live AssemblyBench solver
]]

local CollectionService = game:GetService("CollectionService")
local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
while not LocalPlayer do
	Players:GetPropertyChangedSignal("LocalPlayer"):Wait()
	LocalPlayer = Players.LocalPlayer
end

local Automation = {}

local cachedGameData: any = nil
local gameDataChecked = false

local inventory: { [string]: number } = {}
local stash: { [string]: number } = {}
local hasInventoryData = false
local lastStashRefresh = 0
local lastInvSyncRequest = 0
local inventoryConn: RBXScriptConnection? = nil
local destroyed = false

local researchBusy = false
local notebookLabBusy = false
local craftBusy = false
local failedResearchCooldown: { [string]: number } = {}
local learnedMinDelay = 0

local researchConfig = {
	AutoEnabled = false,
	AutoBuyFinish = false,
	Interval = 1.0,
	ConfirmDelay = 10.5,
}

local lastResearchMsg = "Idle"
local autoBuyFinishToken = 0
local buyFinishBusy = false

local craftConfig = {
	AutoEnabled = false,
	AutoTeleportBench = true,
	SelectedId = "",
	SelectedIds = {} :: { string },
	cycleIdx = 1,
	Quantity = 1,
	FastAssemble = false,
	AssembleDelay = 2.0,
	AutoClampMax = true,
	Interval = 0.5,
}
local lastCraftMsg = "Idle"
local learnedMinAssembleDelay = 0

local economyConfig = {
	AutoMoney = false,
	AutoIQ = false,
	SelectedMarketItem = "",
	SelectedMarketItems = {} :: { string },
	SelectedSellItems = {} :: { string },
	SellQty = 0, -- 0 = sell all owned in Bag
	AutoReturnAfterShop = false,
	SelectedDupeItem = "",
	DupeBurstCount = 6,
}
local economyMoneyToken = 0
local economyIqToken = 0
local economyBusy = false
local redeemedCodesOnce = false
local lastEconomyMsg = "Ready"
local lastShopMsg = "Ready"

local buildConfig = {
	AutoEnabled = false,
	SelectedId = "ALL_READY",
	SelectedIds = { "ALL_READY" } :: { string },
	cycleIdx = 1,
	StepDelay = 0.35,
	BunkerPin = "1234",
	AutoPrerequisites = false,
	Interval = 0.5,
}
local buildBusy = false
local buildLoopToken = 0
local lastBuildMsg = "Idle"
local learnedMinBuildDelay = 0
local buildPromptNeedsRealHold = false
local failedBuildCooldown: { [string]: number } = {}
local constructionConn: RBXScriptConnection? = nil
local lastConsStartPayload: any = nil
local lastConsStartAt = 0
local lastConsCloseAt = 0
local materialDep: any = nil

local sharedBuildParams = RaycastParams.new()
sharedBuildParams.FilterType = Enum.RaycastFilterType.Exclude
sharedBuildParams.RespectCanCollide = true
sharedBuildParams.IgnoreWater = true

local researchLoopToken = 0
local craftLoopToken = 0
local notifyCallback: ((string, string, Color3?) -> ())? = nil
local menuVisCallback: ((boolean?) -> boolean)? = nil
local menuSynthBlockCallback: ((any) -> ())? = nil
local menuPointCheckCallback: ((number, number) -> boolean)? = nil

local isResearchIsolated = false
local savedMouseIconForLab: boolean? = nil
local labCursorBound = false
local LAB_CURSOR_BIND_NAME = "RF_HideLabCursor"

local function updateLabCursorVisibility()
	if not isResearchIsolated or destroyed then
		return
	end
	pcall(function()
		local cursorOverMenu = false
		if menuPointCheckCallback then
			local mLoc = UserInputService:GetMouseLocation()
			cursorOverMenu = menuPointCheckCallback(mLoc.X, mLoc.Y) == true
		end
		UserInputService.MouseIconEnabled = cursorOverMenu
	end)
end

local function setResearchIsolation(active: boolean)
	if active then
		if isResearchIsolated then
			return false
		end
		isResearchIsolated = true
		pcall(function()
			savedMouseIconForLab = UserInputService.MouseIconEnabled
		end)
		updateLabCursorVisibility()
		if not labCursorBound then
			labCursorBound = true
			pcall(function()
				RunService:BindToRenderStep(LAB_CURSOR_BIND_NAME, Enum.RenderPriority.Last.Value + 1005, function()
					updateLabCursorVisibility()
				end)
			end)
		end
		-- Keep Menu visible (never hide ScreenGui/MainWindow) so user never loses Menu during the 3 minigames
		if menuVisCallback then
			pcall(menuVisCallback, true)
		end
		return true
	else
		if not isResearchIsolated and not labCursorBound then
			return false
		end
		isResearchIsolated = false
		if labCursorBound then
			labCursorBound = false
			pcall(function()
				RunService:UnbindFromRenderStep(LAB_CURSOR_BIND_NAME)
			end)
		end
		pcall(function()
			UserInputService.MouseIconEnabled = if savedMouseIconForLab ~= nil then savedMouseIconForLab else true
		end)
		savedMouseIconForLab = nil
		if menuSynthBlockCallback then
			pcall(menuSynthBlockCallback, false)
		end
		return false
	end
end

local researchLabMod: any = nil
local origResearchRun: any = nil
local assemblyBenchMod: any = nil
local origAssemblyRun: any = nil

local solverConn: RBXScriptConnection? = nil
local solverAcc = 0
local solverInterval = 0.085
local lowEndMode = false

local signalConnCache: { [any]: { [string]: { clock: number, conns: { any } } } } = {}
local cachedLabHudRef: Instance? = nil
local cachedLabHudClock = 0
local cachedLabLabels: { TextLabel } = {}
local cachedLabFolderRef: Instance? = nil
local cachedLabFolderClock = 0
local cachedLabFolderLabels: { TextLabel } = {}
local cachedAsmHudRef: Instance? = nil
local cachedAsmHudClock = 0
local cachedAsmLabels: { TextLabel } = {}

local mixHoldActive = false
local mixHoldFakeInput: any = nil
local mixHoldViaVim = false
local finishedMixLabels: { [Instance]: boolean } = {}
local lastClickClock = 0
local lastGyroClickClock = 0
local lastMixHoldStartClock = 0
local clickedScanAt: { [Instance]: number } = {}
local clickedCircuitIdxAt: { [number]: number } = {}
local assemblyHoldStage: string? = nil
local assemblyHoldFakeInput: any = nil
local lastAssemblyPieceClock = 0

local function getExecFunc(name: string): any
	local okEnv, genv = pcall(function()
		return getgenv and getgenv()
	end)
	if okEnv and type(genv) == "table" and type(genv[name]) == "function" then
		return genv[name]
	end
	local raw = rawget(_G, name)
	if type(raw) == "function" then
		return raw
	end
	local okFenv, fenv = pcall(function()
		return getfenv and getfenv(0)
	end)
	if okFenv and type(fenv) == "table" and type(fenv[name]) == "function" then
		return fenv[name]
	end
	return nil
end

local function hasFireSignal(): any
	local fn = getExecFunc("firesignal")
	if fn then
		return fn
	end
	local ok, direct = pcall(function()
		return typeof(firesignal) == "function" and firesignal or nil
	end)
	if ok and type(direct) == "function" then
		return direct
	end
	return nil
end

local function hasGetConnections(): any
	local fn = getExecFunc("getconnections")
	if fn then
		return fn
	end
	local ok, direct = pcall(function()
		return typeof(getconnections) == "function" and getconnections or nil
	end)
	if ok and type(direct) == "function" then
		return direct
	end
	return nil
end

local function canUseVirtualInput(): boolean
	local ok = pcall(function()
		local vim = game:GetService("VirtualInputManager")
		vim:SendMouseMoveEvent(0, 0, game)
	end)
	return ok
end

local function detectInputCapability(): boolean
	return hasGetConnections() ~= nil or canUseVirtualInput()
end

function Automation:SetLowEndMode(enabled: boolean)
	lowEndMode = enabled == true
	solverInterval = if lowEndMode then 0.12 else 0.085
end

local function findScriptInputConns(signal: RBXScriptSignal, scriptNeedle: string): { any }
	local gc = hasGetConnections()
	if not gc then
		return {}
	end
	local now = os.clock()
	local sigBucket = signalConnCache[signal]
	if sigBucket then
		local entry = sigBucket[scriptNeedle]
		if entry and (now - entry.clock) < 1.2 then
			local valid = true
			for _, c in ipairs(entry.conns) do
				if c and c.Connected == false then
					valid = false
					break
				end
			end
			if valid then
				return entry.conns
			end
		end
	else
		sigBucket = {}
		signalConnCache[signal] = sigBucket
	end

	local ok, conns = pcall(gc, signal)
	if not ok or type(conns) ~= "table" then
		return {}
	end
	local debugInfoFn = if type(debug) == "table" and type(debug.info) == "function" then debug.info else nil
	local debugGetInfoFn = if type(debug) == "table" and type(debug.getinfo) == "function" then debug.getinfo else getExecFunc("getinfo")
	local matched = {}
	for _, conn in ipairs(conns) do
		local fn = conn and conn.Function
		if type(fn) == "function" then
			local fnSrc: string? = nil
			if debugInfoFn then
				local okInfo, srcRes = pcall(debugInfoFn, fn, "s")
				if okInfo and type(srcRes) == "string" then
					fnSrc = srcRes
				end
			elseif type(debugGetInfoFn) == "function" then
				local okInfo, infoTbl = pcall(debugGetInfoFn, fn)
				if okInfo and type(infoTbl) == "table" and type(infoTbl.source) == "string" then
					fnSrc = infoTbl.source
				end
			end
			if fnSrc and string.find(fnSrc, scriptNeedle, 1, true) then
				table.insert(matched, conn)
			end
		end
	end
	if #matched > 0 then
		sigBucket[scriptNeedle] = { clock = now, conns = matched }
	end
	return matched
end

local function invokeSignalConns(conns: { any }, fakeInput: any, isBegan: boolean): boolean
	local fired = false
	for _, conn in ipairs(conns) do
		local fn = conn and conn.Function
		if type(fn) == "function" then
			local ok = if isBegan then pcall(fn, fakeInput, false) else pcall(fn, fakeInput)
			if ok then
				fired = true
			end
		end
	end
	return fired
end

local function makeSafeHoldScreenPoint(): (number, number)
	local cam = workspace.CurrentCamera
	local vp = if cam then cam.ViewportSize else Vector2.new(800, 600)
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	if pg then
		local candidates = {
			{ vp.X * 0.86, vp.Y * 0.45 },
			{ vp.X * 0.5, vp.Y * 0.5 },
			{ vp.X * 0.18, vp.Y * 0.80 },
			{ vp.X * 0.85, vp.Y * 0.22 },
		}
		for _, pt in ipairs(candidates) do
			local cx, cy = math.round(pt[1]), math.round(pt[2])
			local okObjs, objs = pcall(function()
				return pg:GetGuiObjectsAtPosition(cx, cy)
			end)
			local blocked = false
			if okObjs and type(objs) == "table" then
				for _, g in ipairs(objs) do
					if g:IsA("GuiButton") and g.Visible then
						blocked = true
						break
					end
				end
			end
			if not blocked then
				return cx, cy
			end
		end
	end
	return math.round(vp.X * 0.86), math.round(vp.Y * 0.45)
end

local function releaseMixHold()
	if not mixHoldActive then
		return
	end
	mixHoldActive = false
	local sx, sy = makeSafeHoldScreenPoint()

	if mixHoldFakeInput then
		local endedConns = findScriptInputConns(UserInputService.InputEnded, "ResearchLab")
		invokeSignalConns(endedConns, mixHoldFakeInput, false)
		mixHoldFakeInput = nil
	end

	if mixHoldViaVim then
		mixHoldViaVim = false
		if menuSynthBlockCallback then
			pcall(menuSynthBlockCallback, 0.12)
		end
		local okGui, inset = pcall(function()
			return GuiService:GetGuiInset()
		end)
		local insetY = if okGui and inset then inset.Y else 0
		pcall(function()
			local vim = game:GetService("VirtualInputManager")
			vim:SendMouseButtonEvent(sx, sy + insetY, 0, false, game, 0)
		end)
	end
end

local function sendLabClick(screenX: number, screenY: number, vpX: number?, vpY: number?)
	local beganConns = findScriptInputConns(UserInputService.InputBegan, "ResearchLab")
	local endedConns = findScriptInputConns(UserInputService.InputEnded, "ResearchLab")
	if #beganConns > 0 then
		local fakeInput = {
			UserInputType = Enum.UserInputType.MouseButton1,
			UserInputState = Enum.UserInputState.Begin,
			Position = Vector3.new(screenX, screenY, 0),
			KeyCode = Enum.KeyCode.Unknown,
		}
		if invokeSignalConns(beganConns, fakeInput, true) then
			if #endedConns > 0 then
				invokeSignalConns(endedConns, fakeInput, false)
			end
			return true
		end
	end

	if menuSynthBlockCallback then
		pcall(menuSynthBlockCallback, 0.12)
	end
	local okGui, inset = pcall(function()
		return GuiService:GetGuiInset()
	end)
	local insetY = if okGui and inset then inset.Y else 0
	local tx = vpX or screenX
	local ty = vpY or (screenY + insetY)

	local okVim = pcall(function()
		local vim = game:GetService("VirtualInputManager")
		vim:SendMouseButtonEvent(tx, ty, 0, true, game, 0)
		vim:SendMouseButtonEvent(tx, ty, 0, false, game, 0)
	end)
	return okVim
end

local function sendLabHold(holdDown: boolean, screenX: number, screenY: number)
	if not holdDown then
		releaseMixHold()
		return
	end
	if mixHoldActive then
		return
	end

	local beganConns = findScriptInputConns(UserInputService.InputBegan, "ResearchLab")
	if #beganConns > 0 then
		local fakeInput = {
			UserInputType = Enum.UserInputType.MouseButton1,
			UserInputState = Enum.UserInputState.Begin,
			Position = Vector3.new(screenX, screenY, 0),
			KeyCode = Enum.KeyCode.Unknown,
		}
		if invokeSignalConns(beganConns, fakeInput, true) then
			mixHoldActive = true
			mixHoldFakeInput = fakeInput
			return
		end
	end

	if menuSynthBlockCallback then
		pcall(menuSynthBlockCallback, 0.12)
	end
	local okGui, inset = pcall(function()
		return GuiService:GetGuiInset()
	end)
	local insetY = if okGui and inset then inset.Y else 0
	local okVim = pcall(function()
		local vim = game:GetService("VirtualInputManager")
		vim:SendMouseButtonEvent(screenX, screenY + insetY, 0, true, game, 0)
	end)
	if okVim then
		mixHoldActive = true
		mixHoldViaVim = true
	end
end

local function getCachedLabels(container: Instance, cacheRef: Instance?, cacheClock: number, cacheList: { TextLabel }): ({ TextLabel }, Instance, number)
	local now = os.clock()
	if cacheRef == container and (now - cacheClock) < 0.65 and #cacheList > 0 then
		return cacheList, container, cacheClock
	end
	table.clear(cacheList)
	for _, desc in ipairs(container:GetDescendants()) do
		if desc:IsA("TextLabel") then
			table.insert(cacheList, desc)
		end
	end
	return cacheList, container, now
end

local function detectLabStageAndProgress(labFolder: Instance, hud: Instance): (string?, number?, number?)
	local stage: string? = nil
	local doneCount: number? = nil
	local totalCount: number? = nil

	local hudLabels: { TextLabel }
	hudLabels, cachedLabHudRef, cachedLabHudClock = getCachedLabels(hud, cachedLabHudRef, cachedLabHudClock, cachedLabLabels)

	for _, desc in ipairs(hudLabels) do
		if desc.Parent then
			local txt = desc.Text
			if txt and txt ~= "" then
				local lower = string.lower(txt)
				if string.find(lower, "breakthrough", 1, true) then
					return "breakthrough", doneCount, totalCount
				elseif string.find(lower, "burning spots", 1, true) then
					stage = "scan"
				elseif string.find(lower, "gold node", 1, true) then
					stage = "circuit"
				elseif string.find(lower, "marker lights up", 1, true) then
					stage = "gyro"
				elseif string.find(lower, "green band", 1, true) then
					stage = "mix"
				end
				local d, t = txt:match("^(%d+)%s*/%s*(%d+)$")
				if d and t then
					doneCount = tonumber(d)
					totalCount = tonumber(t)
				end
			end
		end
	end

	if not stage then
		local folderLabels: { TextLabel }
		folderLabels, cachedLabFolderRef, cachedLabFolderClock = getCachedLabels(labFolder, cachedLabFolderRef, cachedLabFolderClock, cachedLabFolderLabels)
		for _, desc in ipairs(folderLabels) do
			if desc.Parent then
				local upper = string.upper(desc.Text or "")
				if string.find(upper, "BREAKTHROUGH", 1, true) then
					return "breakthrough", doneCount, totalCount
				elseif string.find(upper, "SCAN", 1, true) then
					stage = "scan"
				elseif string.find(upper, "CIRCUIT", 1, true) then
					stage = "circuit"
				elseif string.find(upper, "CALIBRATION", 1, true) then
					stage = "gyro"
				elseif string.find(upper, "COMPOUND", 1, true) then
					stage = "mix"
				end
			end
		end
	end

	return stage, doneCount, totalCount
end

local function stepMinigameSolver()
	if destroyed or not researchConfig.AutoEnabled then
		setResearchIsolation(false)
		return
	end

	local labFolder = workspace:FindFirstChild("ResearchLabLocal")
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	local hud = pg and pg:FindFirstChild("ResearchLabHUD")
	local cam = workspace.CurrentCamera
	if not labFolder or not hud or not cam then
		setResearchIsolation(false)
		releaseMixHold()
		table.clear(finishedMixLabels)
		table.clear(clickedScanAt)
		table.clear(clickedCircuitIdxAt)
		return
	end

	local stage, doneCount = detectLabStageAndProgress(labFolder, hud)
	if stage == "breakthrough" then
		setResearchIsolation(false)
		releaseMixHold()
		return
	end

	-- Keep Menu visible while guarding synthetic clicks & hiding cursor only outside Menu bounds
	setResearchIsolation(true)
	updateLabCursorVisibility()
	if not stage then
		releaseMixHold()
		return
	end

	if stage ~= "mix" and mixHoldActive then
		releaseMixHold()
	end

	local now = os.clock()
	lastResearchMsg = ("Solving minigame: %s"):format(string.upper(stage))

	if stage == "scan" then
		if now - lastClickClock < 0.08 then
			return
		end
		for _, desc in ipairs(labFolder:GetChildren()) do
			if desc:IsA("Part")
				and desc.Shape == Enum.PartType.Ball
				and desc.Transparency < 0.95
				and (desc.Size - Vector3.new(0.42, 0.42, 0.42)).Magnitude < 0.05
				and desc:FindFirstChildOfClass("PointLight") ~= nil
			then
				if now - (clickedScanAt[desc] or 0) > 0.22 then
					local sp = cam:WorldToScreenPoint(desc.Position)
					local vp = cam:WorldToViewportPoint(desc.Position)
					if sp.Z > 0 then
						clickedScanAt[desc] = now
						lastClickClock = now
						sendLabClick(sp.X, sp.Y, vp.X, vp.Y)
						return
					end
				end
			end
		end
	elseif stage == "circuit" then
		if now - lastClickClock < 0.09 then
			return
		end
		local nextIdx = (doneCount or 0) + 1
		if now - (clickedCircuitIdxAt[nextIdx] or 0) < 0.16 then
			return
		end

		local targetBall: BasePart? = nil
		for _, desc in ipairs(labFolder:GetChildren()) do
			if desc:IsA("Part")
				and desc.Shape == Enum.PartType.Ball
				and (desc.Size - Vector3.new(0.45, 0.45, 0.45)).Magnitude < 0.05
			then
				local bb = desc:FindFirstChildOfClass("BillboardGui")
				local lbl = bb and bb:FindFirstChildOfClass("TextLabel")
				if lbl and lbl.Text == tostring(nextIdx) then
					targetBall = desc
					break
				end
			end
		end

		if targetBall then
			local sp = cam:WorldToScreenPoint(targetBall.Position)
			local vp = cam:WorldToViewportPoint(targetBall.Position)
			if sp.Z > 0 then
				clickedCircuitIdxAt[nextIdx] = now
				lastClickClock = now
				sendLabClick(sp.X, sp.Y, vp.X, vp.Y)
			end
		end
	elseif stage == "gyro" then
		if now - lastGyroClickClock < 0.20 then
			return
		end
		for _, desc in ipairs(labFolder:GetChildren()) do
			if desc:IsA("WedgePart") then
				local bb = desc:FindFirstChildOfClass("BillboardGui")
				if bb and bb.Enabled then
					lastGyroClickClock = now
					lastClickClock = now
					local gx, gy = makeSafeHoldScreenPoint()
					sendLabClick(gx, gy)
					return
				end
			end
		end
	elseif stage == "mix" then
		local activeLabel: TextLabel? = nil
		local fallbackHold: TextLabel? = nil
		for _, desc in ipairs(labFolder:GetChildren()) do
			if desc:IsA("Part")
				and desc.Shape == Enum.PartType.Cylinder
				and (desc.Size - Vector3.new(2.2, 0.95, 0.95)).Magnitude < 0.12
			then
				local bb = desc:FindFirstChildOfClass("BillboardGui")
				local lbl = bb and bb:FindFirstChildOfClass("TextLabel")
				if lbl and not finishedMixLabels[lbl] then
					if lbl.Text == "LET GO!" or lbl.Text == "POURING..." then
						activeLabel = lbl
						break
					elseif lbl.Text == "HOLD" and not fallbackHold then
						fallbackHold = lbl
					end
				end
			end
		end

		local targetLbl = activeLabel or fallbackHold
		if targetLbl then
			local txt = targetLbl.Text
			if txt == "LET GO!" then
				releaseMixHold()
				finishedMixLabels[targetLbl] = true
			elseif txt == "POURING..." then
				if not mixHoldActive then
					local sx, sy = makeSafeHoldScreenPoint()
					sendLabHold(true, sx, sy)
				end
			elseif txt == "HOLD" then
				if mixHoldActive and (now - lastMixHoldStartClock >= 0.35) then
					releaseMixHold()
				end
				if not mixHoldActive and (now - lastMixHoldStartClock >= 0.14) then
					lastMixHoldStartClock = now
					local sx, sy = makeSafeHoldScreenPoint()
					sendLabHold(true, sx, sy)
				end
			end
		end
	end
end

local function releaseAssemblyHold()
	if assemblyHoldFakeInput then
		local endedConns = findScriptInputConns(UserInputService.InputEnded, "AssemblyBench")
		invokeSignalConns(endedConns, assemblyHoldFakeInput, false)
		assemblyHoldFakeInput = nil
	end
	assemblyHoldStage = nil
end

local function detectAssemblyStage(hud: Instance): string?
	local labels: { TextLabel }
	labels, cachedAsmHudRef, cachedAsmHudClock = getCachedLabels(hud, cachedAsmHudRef, cachedAsmHudClock, cachedAsmLabels)
	for _, desc in ipairs(labels) do
		if desc.Parent then
			local txt = desc.Text
			if txt and txt ~= "" then
				local lower = string.lower(txt)
				if string.find(lower, "assembled!", 1, true) then
					return "done"
				elseif string.find(lower, "power it on", 1, true) then
					return "power"
				elseif string.find(lower, "screw", 1, true) then
					return "screws"
				elseif string.find(lower, "glowing place", 1, true)
					or string.find(lower, "shining piece", 1, true)
					or string.find(lower, "each piece", 1, true)
				then
					return "pieces"
				end
			end
		end
	end
	return nil
end

local function stepAssemblySolver()
	if destroyed or not (craftConfig.AutoEnabled or craftConfig.FastAssemble) then
		releaseAssemblyHold()
		return
	end

	local benchFolder = workspace:FindFirstChild("AssemblyBenchLocal")
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	local hud = pg and pg:FindFirstChild("AssemblyHUD")
	if not benchFolder or not hud then
		releaseAssemblyHold()
		return
	end

	local stage = detectAssemblyStage(hud)
	if not stage or stage == "done" then
		releaseAssemblyHold()
		return
	end

	local beganConns = findScriptInputConns(UserInputService.InputBegan, "AssemblyBench")
	if #beganConns == 0 then
		return
	end

	lastCraftMsg = ("Solving Workbench: %s"):format(string.upper(stage))

	if stage ~= assemblyHoldStage and assemblyHoldStage ~= nil then
		releaseAssemblyHold()
	end

	local now = os.clock()
	if stage == "pieces" then
		if now - lastAssemblyPieceClock < 0.06 then
			return
		end
		lastAssemblyPieceClock = now
		local fakeInput = {
			UserInputType = Enum.UserInputType.Gamepad1,
			UserInputState = Enum.UserInputState.Begin,
			KeyCode = Enum.KeyCode.ButtonA,
			Position = Vector3.zero,
		}
		invokeSignalConns(beganConns, fakeInput, true)
		local endedConns = findScriptInputConns(UserInputService.InputEnded, "AssemblyBench")
		if #endedConns > 0 then
			invokeSignalConns(endedConns, fakeInput, false)
		end
	elseif stage == "screws" or stage == "power" then
		if assemblyHoldStage ~= stage then
			local fakeInput = {
				UserInputType = Enum.UserInputType.Gamepad1,
				UserInputState = Enum.UserInputState.Begin,
				KeyCode = Enum.KeyCode.ButtonA,
				Position = Vector3.zero,
			}
			if invokeSignalConns(beganConns, fakeInput, true) then
				assemblyHoldStage = stage
				assemblyHoldFakeInput = fakeInput
			end
		end
	end
end

local function stepAllSolvers()
	if destroyed then
		return
	end
	if researchConfig.AutoEnabled then
		stepMinigameSolver()
	end
	if craftConfig.AutoEnabled or craftConfig.FastAssemble then
		stepAssemblySolver()
	end
end

local function refreshSolverState()
	local needSolver = (not destroyed) and (researchConfig.AutoEnabled or craftConfig.AutoEnabled or craftConfig.FastAssemble)
	if not needSolver then
		setResearchIsolation(false)
		if solverConn then
			solverConn:Disconnect()
			solverConn = nil
		end
		releaseMixHold()
		releaseAssemblyHold()
		table.clear(finishedMixLabels)
		table.clear(clickedScanAt)
		table.clear(clickedCircuitIdxAt)
		table.clear(signalConnCache)
		cachedLabHudRef = nil
		cachedLabFolderRef = nil
		cachedAsmHudRef = nil
		table.clear(cachedLabLabels)
		table.clear(cachedLabFolderLabels)
		table.clear(cachedAsmLabels)
		return
	end
	if not solverConn then
		table.clear(finishedMixLabels)
		table.clear(clickedScanAt)
		table.clear(clickedCircuitIdxAt)
		solverAcc = solverInterval
		solverConn = RunService.Heartbeat:Connect(function(dt: number)
			solverAcc += dt
			if solverAcc < solverInterval then
				return
			end
			solverAcc = 0
			stepAllSolvers()
		end)
	end
end

local function stopMinigameSolver()
	refreshSolverState()
end

local function startMinigameSolver()
	refreshSolverState()
end

local function sendNotice(title: string, msg: string, color: Color3?)
	if notifyCallback then
		notifyCallback(title, msg, color)
	end
end

local function isTimingRejectMsg(msgText: string): boolean
	local lower = string.lower(msgText)
	return string.find(lower, "not finished", 1, true) ~= nil
		or string.find(lower, "unfinished", 1, true) ~= nil
		or string.find(lower, "too fast", 1, true) ~= nil
		or string.find(lower, "too early", 1, true) ~= nil
		or string.find(lower, "wait", 1, true) ~= nil
		or string.find(lower, "in progress", 1, true) ~= nil
end

local function waitExperimentWindow(targetSec: number, labelName: string, startClock: number, requireAutoEnabled: boolean): boolean
	if targetSec <= 0 then
		return true
	end
	local jitter = if targetSec >= 5 then (math.random(15, 45) / 100) else 0
	local effectiveTarget = targetSec + jitter

	while not destroyed do
		if requireAutoEnabled and not researchConfig.AutoEnabled then
			return false
		end
		local elapsed = os.clock() - startClock
		local remain = effectiveTarget - elapsed
		if remain <= 0 then
			return true
		end
		local progress = math.clamp(elapsed / effectiveTarget, 0, 1)
		local stepLabel = if progress < 0.32
			then "Stage 1/3 (Scanning)"
			elseif progress < 0.64 then "Stage 2/3 (Circuit)"
			elseif progress < 0.92 then "Stage 3/3 (Calibration)"
			else "Finishing Experiment"
		lastResearchMsg = ("%s - %s (%.1fs left)"):format(stepLabel, labelName, remain)
		task.wait(math.min(0.25, remain))
	end
	return false
end

local function hookResearchLab()
	if origResearchRun then
		return
	end
	local mod = ReplicatedStorage:FindFirstChild("ResearchLab")
	if mod and mod:IsA("ModuleScript") then
		local ok, tbl = pcall(require, mod)
		if ok and type(tbl) == "table" and type(tbl.run) == "function" then
			researchLabMod = tbl
			origResearchRun = tbl.run
			tbl.run = function(args: any)
				-- Only intercept with fast stage-paced runner when platform has no input injector (e.g. plain Studio LocalScript).
				-- On DeltaX Mobile, let the real ResearchLab minigames run and solve them live via stepMinigameSolver()!
				if not destroyed and researchConfig.AutoEnabled and not detectInputCapability() then
					notebookLabBusy = true
					local r = if type(args) == "table" then args.research else nil
					local rName = tostring(if type(r) == "table" then (r.name or r.id) else "Research")
					local waitSec = math.max(researchConfig.ConfirmDelay, learnedMinDelay, 9.5)
					local okWait = waitExperimentWindow(waitSec, rName, os.clock(), false)
					notebookLabBusy = false
					if not okWait then
						return "done"
					end
					lastResearchMsg = ("Completed 3 stages: %s"):format(rName)
					sendNotice("Auto Research", lastResearchMsg, Color3.fromRGB(52, 211, 153))
					return "done"
				end
				return origResearchRun(args)
			end
		end
	end
end

local function waitAssemblyWindow(targetSec: number, itemLabel: string, tokenToCancelOnAbort: any?): boolean
	if targetSec <= 0 then
		return true
	end
	local startClock = os.clock()
	while not destroyed do
		local elapsed = os.clock() - startClock
		local remain = targetSec - elapsed
		if remain <= 0 then
			return true
		end
		lastCraftMsg = ("Assembling %s (%.1fs)..."):format(itemLabel, remain)
		task.wait(math.min(0.2, remain))
		if tokenToCancelOnAbort ~= nil and not (craftConfig.FastAssemble or craftConfig.AutoEnabled) then
			return false
		end
	end
	return false
end

local function hookAssemblyBench()
	if origAssemblyRun then
		return
	end
	local mod = ReplicatedStorage:FindFirstChild("AssemblyBench")
	if mod and mod:IsA("ModuleScript") then
		local ok, tbl = pcall(require, mod)
		if ok and type(tbl) == "table" and type(tbl.run) == "function" then
			assemblyBenchMod = tbl
			origAssemblyRun = tbl.run
			tbl.run = function(args: any)
				-- Bypass slow 3D Assembly minigame cleanly on ALL executors (including DeltaX) when Fast Manual Craft / Auto Craft is ON
				if not destroyed and (craftConfig.FastAssemble or craftConfig.AutoEnabled) then
					local resId = if type(args) == "table" then tostring(args.result or "Item") else "Item"
					local gd = getGameData()
					local itemMeta = gd and gd.Items and gd.Items[resId]
					local displayName = if itemMeta and itemMeta.name then tostring(itemMeta.name) else resId
					local waitSec = math.max(learnedMinAssembleDelay, 2.2)
					sendNotice("Fast Craft", ("Assembling %s (%.1fs)..."):format(displayName, waitSec), Color3.fromRGB(56, 189, 248))
					local startClk = os.clock()
					while not destroyed and (os.clock() - startClk) < waitSec do
						task.wait(0.05)
					end
					if destroyed then
						return "cancel"
					end
					lastCraftMsg = ("Assembled: %s"):format(displayName)
					sendNotice("Fast Craft", ("Assembled: %s"):format(displayName), Color3.fromRGB(52, 211, 153))
					return "done"
				end
				return origAssemblyRun(args)
			end
		end
	end
end

local function getGameData(): any
	if not gameDataChecked then
		gameDataChecked = true
		local mod = ReplicatedStorage:FindFirstChild("GameData") or ReplicatedStorage:WaitForChild("GameData", 3)
		if mod and mod:IsA("ModuleScript") then
			local ok, data = pcall(require, mod)
			if ok and type(data) == "table" then
				cachedGameData = data
			end
		end
	end
	return cachedGameData
end

local attrRawCache: { [string]: string } = {}
local attrDecodedCache: { [string]: { [string]: any } } = {}
local cachedResDoneRaw = ""
local cachedResDoneCount = 0

local function decodeAttrTable(attrName: string): { [string]: any }
	local raw = LocalPlayer:GetAttribute(attrName)
	if type(raw) ~= "string" or raw == "" then
		attrRawCache[attrName] = ""
		attrDecodedCache[attrName] = {}
		return {}
	end
	if attrRawCache[attrName] == raw and attrDecodedCache[attrName] then
		return attrDecodedCache[attrName]
	end
	local ok, decoded = pcall(function()
		return HttpService:JSONDecode(raw)
	end)
	if ok and type(decoded) == "table" then
		attrRawCache[attrName] = raw
		attrDecodedCache[attrName] = decoded
		return decoded
	end
	return {}
end

local function requestInventorySync(force: boolean?)
	local now = os.clock()
	if not force and (now - lastInvSyncRequest < 2.0) then
		return
	end
	lastInvSyncRequest = now
	local invSync = ReplicatedStorage:FindFirstChild("InventorySync")
	if invSync and invSync:IsA("RemoteEvent") then
		pcall(function()
			invSync:FireServer()
		end)
	end
end

local function initInventorySync()
	if destroyed then
		return
	end
	if not inventoryConn then
		local invSync = ReplicatedStorage:FindFirstChild("InventorySync")
		if invSync and invSync:IsA("RemoteEvent") then
			inventoryConn = invSync.OnClientEvent:Connect(function(payload: any)
				if type(payload) == "table" then
					inventory = payload
					hasInventoryData = true
				end
			end)
			requestInventorySync()
		end
	elseif not hasInventoryData then
		requestInventorySync()
	end
end

local function fetchStashNow()
	local stashAction = ReplicatedStorage:FindFirstChild("StashAction")
	if stashAction and stashAction:IsA("RemoteFunction") then
		local done = false
		task.spawn(function()
			local ok, success, res = pcall(function()
				return stashAction:InvokeServer("list")
			end)
			if not destroyed and ok and success and type(res) == "table" and type(res.stash) == "table" then
				stash = res.stash
			end
			done = true
		end)
		local deadline = os.clock() + 1.2
		while not done and os.clock() < deadline and not destroyed do
			task.wait(0.03)
		end
	end
end

local function safeInvokeServer(rf: Instance?, timeoutSec: number, ...): (boolean, any, any)
	if not rf or not rf:IsA("RemoteFunction") then
		return false, false, "RemoteFunction missing"
	end
	local args = table.pack(...)
	local done = false
	local okCall = false
	local r1: any = nil
	local r2: any = nil
	task.spawn(function()
		okCall, r1, r2 = pcall(function()
			return (rf :: RemoteFunction):InvokeServer(table.unpack(args, 1, args.n))
		end)
		done = true
	end)
	local deadline = os.clock() + (timeoutSec or 2.0)
	while not done and os.clock() < deadline and not destroyed do
		task.wait(0.03)
	end
	if not done then
		return false, false, "Remote timeout"
	end
	return okCall, r1, r2
end

local function refreshStash(force: boolean?, syncWait: boolean?)
	if not force and (os.clock() - lastStashRefresh < 8.0) then
		return
	end
	lastStashRefresh = os.clock()
	if syncWait then
		fetchStashNow()
	else
		task.spawn(fetchStashNow)
	end
end

local function ensureInventoryAndStashSynced(maxWaitSec: number)
	initInventorySync()
	if not hasInventoryData and maxWaitSec > 0 then
		local deadline = os.clock() + maxWaitSec
		while not hasInventoryData and os.clock() < deadline and not destroyed do
			task.wait(0.05)
		end
	end
	refreshStash(false, true)
end

local function getBagOwned(itemId: string): number
	local invCnt = tonumber(inventory[itemId]) or 0
	local bagTbl = decodeAttrTable("Bag")
	local attrCnt = tonumber(bagTbl[itemId]) or 0
	if not hasInventoryData or attrCnt > invCnt then
		invCnt = attrCnt
	end
	local bagFolder = LocalPlayer:FindFirstChild("Bag")
	local valObj = bagFolder and bagFolder:FindFirstChild(itemId)
	if valObj and (valObj:IsA("IntValue") or valObj:IsA("NumberValue")) and valObj.Value > invCnt then
		invCnt = valObj.Value
	end
	return invCnt
end

local function totalOwned(itemId: string): number
	return getBagOwned(itemId) + (tonumber(stash[itemId]) or 0)
end

function Automation:SetNotifyCallback(cb: (string, string, Color3?) -> ())
	notifyCallback = cb
end

function Automation:SetMenuVisibilityHook(cb: ((boolean?) -> boolean)?)
	menuVisCallback = cb
end

function Automation:SetMenuLabHooks(synthBlockCb: ((any) -> ())?, pointCheckCb: ((number, number) -> boolean)?)
	menuSynthBlockCallback = synthBlockCb
	menuPointCheckCallback = pointCheckCb
end

function Automation:IsResearchIsolated(): boolean
	return isResearchIsolated
end

function Automation:SetDependencies(matModule: any)
	materialDep = matModule
end

--====================================================
-- RESEARCH LOGIC
--====================================================
local function isResearchEligible(
	entry: any,
	known: { [string]: any },
	built: { [string]: any },
	researching: { [string]: any },
	researchingMore: { [string]: any },
	geniusLevel: number,
	geniusCap: number,
	qi: number,
	parallelLab: boolean,
	nowClock: number
): (boolean, string)
	if type(entry) ~= "table" or not entry.id then
		return false, "Invalid data"
	end
	if known[entry.id] then
		return false, "Already researched"
	end
	if researching.id == entry.id or researchingMore[entry.id] ~= nil then
		return false, "Already researching"
	end
	if not parallelLab and researching.id ~= nil then
		return false, "Another research is active"
	end
	if not built.Workbench then
		return false, "Workbench not built"
	end

	local coolUntil = failedResearchCooldown[entry.id]
	if coolUntil and nowClock < coolUntil then
		return false, "Temporarily skipping failed entry"
	end

	local reqLevel = entry.level or 1
	if reqLevel > geniusCap then
		return false, "Defeat Boss to raise Level cap"
	end
	if reqLevel > geniusLevel then
		return false, ("Requires Genius Level %d (Current %d)"):format(reqLevel, geniusLevel)
	end

	for _, reqId in ipairs(entry.requires or {}) do
		if not known[reqId] then
			return false, ("Missing prerequisite: %s"):format(tostring(reqId))
		end
	end

	local reqQi = entry.qi or 0
	if qi < reqQi then
		return false, ("Not enough IQ (%d/%d)"):format(qi, reqQi)
	end

	if hasInventoryData and type(entry.items) == "table" then
		for _, cost in ipairs(entry.items) do
			local have = totalOwned(cost.item)
			if have < cost.count then
				return false, ("Missing %s (%d/%d)"):format(tostring(cost.item), have, cost.count)
			end
		end
	end

	return true, "Ready"
end

local function pickEligibleCandidates(preferredId: string?): ({ any }, string)
	local gd = getGameData()
	if not gd or type(gd.Research) ~= "table" then
		return {}, "GameData.Research not found"
	end

	refreshStash(false)

	local known = decodeAttrTable("Research")
	local built = decodeAttrTable("Built")
	local researching = decodeAttrTable("Researching")
	local researchingMore = decodeAttrTable("ResearchingMore")
	local parallelLab = LocalPlayer:GetAttribute("ParallelLab") == true
	local qi = tonumber(LocalPlayer:GetAttribute("QI")) or 0
	local totalQi = tonumber(LocalPlayer:GetAttribute("TotalQI")) or 0
	local geniusCap = tonumber(LocalPlayer:GetAttribute("GeniusCap")) or 45
	local geniusLevel = if gd.GeniusLevel then gd.GeniusLevel(totalQi) else 1

	if not built.Workbench then
		return {}, "Workbench not built"
	end
	if not parallelLab and researching.id ~= nil then
		return {}, "Another research is active"
	end

	local nowClock = os.clock()
	local candidates: { any } = {}
	local allDone = true
	local bestFailLevel = math.huge
	local bestFailReason = "No eligible research found (IQ/Level/Items)"

	for _, entry in ipairs(gd.Research) do
		if type(entry) == "table" and entry.id and not known[entry.id] then
			allDone = false
		end
		local ok, reason = isResearchEligible(
			entry,
			known,
			built,
			researching,
			researchingMore,
			geniusLevel,
			geniusCap,
			qi,
			parallelLab,
			nowClock
		)
		if ok then
			table.insert(candidates, entry)
		elseif reason ~= "Already researched" then
			local lv = if type(entry) == "table" then (entry.level or 1) else 999
			if reason == "Temporarily skipping failed entry" then
				lv += 500
			end
			if lv < bestFailLevel then
				bestFailLevel = lv
				bestFailReason = reason
			end
		end
	end

	if #candidates == 0 then
		if allDone then
			return {}, "All research completed!"
		end
		return {}, bestFailReason
	end

	table.sort(candidates, function(a: any, b: any)
		if preferredId and preferredId ~= "" then
			local aMatch = (a.id == preferredId)
			local bMatch = (b.id == preferredId)
			if aMatch ~= bMatch then
				return aMatch
			end
		end
		local la = a.level or 1
		local lb = b.level or 1
		if la ~= lb then
			return la < lb
		end
		return (a.qi or 0) < (b.qi or 0)
	end)

	return candidates, "Ready"
end

function Automation:RunResearchOnce(targetResearchId: string?): (boolean, string)
	if researchBusy or notebookLabBusy then
		return false, "Research request in progress..."
	end

	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	if (pg and pg:FindFirstChild("ResearchLabHUD")) or workspace:FindFirstChild("ResearchLabLocal") then
		return false, "Solving active minigame..."
	end

	local gd = getGameData()
	if not gd or type(gd.Research) ~= "table" then
		return false, "GameData.Research not found"
	end

	local progressAction = ReplicatedStorage:FindFirstChild("ProgressAction")
	if not progressAction or not progressAction:IsA("RemoteFunction") then
		return false, "RemoteFunction ProgressAction not found"
	end

	initInventorySync()
	if not hasInventoryData then
		local deadline = os.clock() + 0.4
		while not hasInventoryData and os.clock() < deadline and not destroyed do
			task.wait(0.05)
		end
	end
	refreshStash(true)

	local candidates, emptyReason = pickEligibleCandidates(targetResearchId)
	if #candidates == 0 then
		lastResearchMsg = emptyReason
		return false, emptyReason
	end

	local hasInputSim = detectInputCapability()
	if hasInputSim then
		local char = LocalPlayer.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not hrp or not hum or hum.Health <= 0 then
			lastResearchMsg = "Waiting for character spawn..."
			return false, "Waiting for character spawn..."
		end
	end

	researchBusy = true
	local lastErr = emptyReason

	for _, chosenEntry in ipairs(candidates) do
		if destroyed or not researchConfig.AutoEnabled then
			researchBusy = false
			return false, "Auto Research stopped"
		end

		local entryLabel = tostring(chosenEntry.name or chosenEntry.id)
		local okStart, started, tokenOrErr = pcall(function()
			return progressAction:InvokeServer("labstart", chosenEntry.id)
		end)

		if not okStart or not started then
			failedResearchCooldown[chosenEntry.id] = os.clock() + 15
			lastErr = ("%s: %s"):format(entryLabel, tostring(tokenOrErr or "labstart failed"))
			continue
		end

		local labStartedAt = os.clock()
		local labSucceeded = true

		-- On DeltaX Mobile / executor, run the real 3-stage ResearchLab minigames and auto-solve them live
		if hasInputSim then
			local mod = ReplicatedStorage:FindFirstChild("ResearchLab")
			if mod and mod:IsA("ModuleScript") then
				local okMod, tbl = pcall(require, mod)
				if okMod and type(tbl) == "table" and type(tbl.run) == "function" then
					lastResearchMsg = ("Running 3 minigames: %s"):format(entryLabel)
					local okRun, labRes = pcall(function()
						return tbl.run({ research = chosenEntry })
					end)
					labSucceeded = (okRun and labRes == "done")
				end
			end
		end

		if not labSucceeded then
			failedResearchCooldown[chosenEntry.id] = os.clock() + 8
			lastErr = ("%s: Minigame stopped before completion"):format(entryLabel)
			continue
		end

		-- Top up only if completed faster than target pacing (without ever auto-canceling!)
		local targetDelay = if learnedMinDelay > 0
			then math.max(researchConfig.ConfirmDelay, learnedMinDelay)
			else researchConfig.ConfirmDelay
		local remainingDelay = targetDelay - (os.clock() - labStartedAt)
		if remainingDelay > 0 then
			waitExperimentWindow(remainingDelay, entryLabel, os.clock(), false)
		end

		if destroyed then
			researchBusy = false
			return false, "Auto Research stopped"
		end

		local MAX_EXPERIMENT_WAIT = 26
		local attemptSucceeded = false
		local attemptFatalErr = ""

		while not destroyed do
			local okFinish, doneOk, msg = pcall(function()
				return progressAction:InvokeServer("research", chosenEntry.id, tokenOrErr)
			end)

			if okFinish and doneOk then
				local totalElapsed = os.clock() - labStartedAt
				if totalElapsed > learnedMinDelay then
					learnedMinDelay = math.clamp(math.ceil(totalElapsed * 2) / 2, 0, 20)
				end
				attemptSucceeded = true
				break
			end

			local errText = if not okFinish
				then "ProgressAction(research) error: " .. tostring(doneOk)
				else tostring(msg or "Server rejected research")

			local elapsedSoFar = os.clock() - labStartedAt
			if okFinish and isTimingRejectMsg(errText) and elapsedSoFar < MAX_EXPERIMENT_WAIT then
				lastResearchMsg = ("Completing %s (%.1fs)..."):format(entryLabel, elapsedSoFar)
				task.wait(1.0)
			else
				attemptFatalErr = ("%s: %s"):format(entryLabel, errText)
				break
			end
		end

		if attemptSucceeded then
			researchBusy = false
			local okMsg = ("Started: %s"):format(entryLabel)
			lastResearchMsg = okMsg
			if researchConfig.AutoBuyFinish then
				task.spawn(function()
					task.wait(0.2)
					if not destroyed and researchConfig.AutoBuyFinish then
						self:BuyFinishResearchNow()
					end
				end)
			end
			return true, okMsg
		end

		failedResearchCooldown[chosenEntry.id] = os.clock() + 15
		lastErr = if attemptFatalErr ~= "" then attemptFatalErr else ("%s: Experiment timed out"):format(entryLabel)
	end

	researchBusy = false
	lastResearchMsg = lastErr
	return false, lastErr
end

function Automation:SetAutoResearch(enabled: boolean)
	researchConfig.AutoEnabled = enabled
	researchLoopToken += 1
	local myToken = researchLoopToken
	if not enabled then
		setResearchIsolation(false)
		stopMinigameSolver()
		return
	end

	table.clear(failedResearchCooldown)
	initInventorySync()
	hookResearchLab()
	startMinigameSolver()

	task.spawn(function()
		local lastNotifiedErr = ""
		while researchConfig.AutoEnabled and myToken == researchLoopToken and not destroyed do
			local ok, msg = self:RunResearchOnce()
			if ok then
				lastNotifiedErr = ""
				sendNotice("Auto Research", msg, Color3.fromRGB(52, 211, 153))
			elseif msg ~= "Another research is active"
				and msg ~= "Research request in progress..."
				and msg ~= "Solving active minigame..."
				and msg ~= "Waiting for character spawn..."
				and msg ~= "Auto Research stopped"
				and msg ~= lastNotifiedErr
			then
				lastNotifiedErr = msg
				sendNotice("Auto Research", msg, Color3.fromRGB(251, 191, 36))
			end
			task.wait(researchConfig.Interval)
		end
	end)
end

function Automation:SetResearchConfirmDelay(sec: number)
	researchConfig.ConfirmDelay = math.clamp(sec, 0, 20)
end

local function getServerNow(): number
	local ok, nowVal = pcall(function()
		return workspace:GetServerTimeNow()
	end)
	if ok and type(nowVal) == "number" then
		return nowVal
	end
	return os.time()
end

local function getResearchingState(): { [string]: any }?
	local researching = decodeAttrTable("Researching")
	if type(researching) == "table" and researching.id then
		return researching
	end
	local researchingMore = decodeAttrTable("ResearchingMore")
	if type(researchingMore) == "table" then
		for k, v in pairs(researchingMore) do
			if type(v) == "table" then
				return {
					id = v.id or k,
					ends = v.ends,
				}
			end
		end
	end
	return nil
end

local function calculateFinishResearchCost(): (number, number, number, string?)
	local GameData = getGameData()
	local researchState = getResearchingState()
	local entry = GameData and GameData.ResearchById and researchState and researchState.id and GameData.ResearchById[researchState.id] or nil
	local level = (entry and tonumber(entry.level)) or 1
	local timeLeft = researchState and math.max(0, (tonumber(researchState.ends) or 0) - getServerNow()) or 0

	local cost: number? = nil
	local moneyDataInst = ReplicatedStorage:FindFirstChild("MoneyData")
	if moneyDataInst and moneyDataInst:IsA("ModuleScript") then
		local okMd, MoneyData = pcall(require, moneyDataInst)
		if okMd and type(MoneyData) == "table" and type(MoneyData.finishPrice) == "function" then
			local okPrice, dynPrice = pcall(MoneyData.finishPrice, level, timeLeft)
			if okPrice and type(dynPrice) == "number" and dynPrice > 0 then
				cost = dynPrice
			end
		end
	end

	if not cost then
		local base = 40000 + (tonumber(level) or 1) * 1000
		local minsLeft = math.max(0, tonumber(timeLeft) or 0) / 60
		cost = math.ceil((base + math.ceil(minsLeft) * 120) / 500) * 500
	end

	local rName = (entry and entry.name) or (researchState and researchState.id) or nil
	return cost, level, math.ceil(timeLeft), if rName ~= nil then tostring(rName) else nil
end

function Automation:GetFinishResearchCost(): (number, number, number, string?)
	return calculateFinishResearchCost()
end

function Automation:BuyFinishResearchNow(): (boolean, string)
	if destroyed then
		return false, "Menu unloaded"
	end
	if buyFinishBusy then
		return false, "Finish Research purchase already in progress..."
	end

	local researchState = getResearchingState()
	if not researchState or not researchState.id then
		lastResearchMsg = "No active research timer to finish"
		return false, lastResearchMsg
	end

	local cost, level, _remainSec, rName = self:GetFinishResearchCost()
	local money = tonumber(LocalPlayer:GetAttribute("Schmeckles")) or 0
	local hasDev = ReplicatedStorage:FindFirstChild("DevTestAction") ~= nil
	if money < cost and not hasDev then
		local needMsg = string.format("Need $%d for Lv.%d Research Finish (have $%d)", cost, level, money)
		lastResearchMsg = needMsg
		return false, needMsg
	end

	buyFinishBusy = true
	local finalOk = false
	local finalMsg = "Finish Research purchase failed"

	pcall(function()
		local moneyAction = ReplicatedStorage:FindFirstChild("MoneyAction")
		if moneyAction and moneyAction:IsA("RemoteFunction") then
			local okInv, buyOk, buyRes = safeInvokeServer(moneyAction, 2.0, "buy", "FinishResearch")
			if not (okInv and buyOk) then
				local errLow = string.lower(tostring(buyRes or buyOk or ""))
				local needVisit = tostring(LocalPlayer:GetAttribute("CurrentDimension") or "") ~= "Citadel"
					or string.find(errLow, "stand", 1, true) ~= nil
					or string.find(errLow, "citadel", 1, true) ~= nil
					or string.find(errLow, "close", 1, true) ~= nil
					or string.find(errLow, "far", 1, true) ~= nil
				if needVisit and materialDep and type(materialDep.TravelToCitadelStand) == "function" then
					local leftHome = tostring(LocalPlayer:GetAttribute("CurrentDimension") or "") ~= "Citadel"
					local okVisit = materialDep:TravelToCitadelStand("market")
					if okVisit then
						okInv, buyOk, buyRes = safeInvokeServer(moneyAction, 2.0, "buy", "FinishResearch")
						if leftHome and economyConfig.AutoReturnAfterShop and type(materialDep.ForceSendHomeNow) == "function" then
							task.wait(0.12)
							materialDep:ForceSendHomeNow()
						end
					end
				end
			end
			if okInv and buyOk then
				finalOk = true
				finalMsg = string.format("Finished %s (Lv.%d, $%d)!", tostring(rName or "Research"), level, cost)
				lastResearchMsg = finalMsg
				lastEconomyMsg = finalMsg
				sendNotice("Remote Finish Research", finalMsg, Color3.fromRGB(52, 211, 153))
				return
			end
			local errReason = if not okInv
				then tostring(buyRes or buyOk)
				else tostring(buyRes or string.format("Need $%d for Lv.%d Research Finish (have $%d)", cost, level, money))
			finalMsg = "Market FinishResearch: " .. errReason
		end

		-- Fallback in test place if DevTestAction is available
		local devAct = ReplicatedStorage:FindFirstChild("DevTestAction")
		if devAct and devAct:IsA("RemoteFunction") then
			local okDev, resDev = safeInvokeServer(devAct, 1.5, "finishresearch", {})
			if okDev and resDev then
				finalOk = true
				finalMsg = string.format("Finished %s (Lv.%d, $%d)!", tostring(rName or "Research"), level, cost)
				lastResearchMsg = finalMsg
				sendNotice("Remote Finish Research", finalMsg, Color3.fromRGB(52, 211, 153))
				return
			end
		end
	end)

	buyFinishBusy = false
	lastResearchMsg = finalMsg
	return finalOk, finalMsg
end

function Automation:SetAutoBuyFinishResearch(enabled: boolean)
	researchConfig.AutoBuyFinish = enabled == true
	autoBuyFinishToken += 1
	local myToken = autoBuyFinishToken
	if not researchConfig.AutoBuyFinish then
		return
	end

	task.spawn(function()
		local lastFailedId = ""
		while researchConfig.AutoBuyFinish and myToken == autoBuyFinishToken and not destroyed do
			local researchState = getResearchingState()
			local rId = tostring((researchState and researchState.id) or "")
			local ends = tonumber(researchState and researchState.ends) or 0
			local remain = ends - getServerNow()
			local money = tonumber(LocalPlayer:GetAttribute("Schmeckles")) or 0
			local hasDev = ReplicatedStorage:FindFirstChild("DevTestAction") ~= nil
			if rId ~= "" and remain > 1.5 then
				local finishCost, rLevel = self:GetFinishResearchCost()
				if money >= finishCost or hasDev then
					local ok, msg = self:BuyFinishResearchNow()
					if ok then
						lastFailedId = ""
						lastResearchMsg = string.format("Auto-bought Finish Research (Lv.%d • $%d)", rLevel, finishCost)
						task.wait(0.8)
					else
						if lastFailedId ~= rId then
							lastFailedId = rId
							sendNotice(string.format("Auto Finish Research (Lv.%d • $%d)", rLevel, finishCost), msg, Color3.fromRGB(251, 191, 36))
						end
						task.wait(2.5)
					end
				else
					lastResearchMsg = string.format("Waiting for $%d to finish Lv.%d research (have $%d)", finishCost, rLevel, money)
					task.wait(1.0)
				end
			else
				task.wait(1.0)
			end
		end
	end)
end

function Automation:GetResearchStatusText(): string
	local gd = getGameData()
	if not gd or type(gd.Research) ~= "table" then
		return "GameData.Research not loaded"
	end

	local known = decodeAttrTable("Research")
	local activeState = getResearchingState()
	local qi = tonumber(LocalPlayer:GetAttribute("QI")) or 0
	local totalQi = tonumber(LocalPlayer:GetAttribute("TotalQI")) or 0
	local lv = if gd.GeniusLevel then gd.GeniusLevel(totalQi) else 1

	local totalCount = #gd.Research
	local resRaw = tostring(LocalPlayer:GetAttribute("Research") or "")
	if resRaw ~= cachedResDoneRaw then
		cachedResDoneRaw = resRaw
		local cnt = 0
		for _, r in ipairs(gd.Research) do
			if known[r.id] then
				cnt += 1
			end
		end
		cachedResDoneCount = cnt
	end
	local doneCount = cachedResDoneCount

	local activeLine = "Active: None"
	if activeState and activeState.id then
		local finishCost, rLevel, remain, rName = self:GetFinishResearchCost()
		if remain > 0 then
			activeLine = string.format("Active: %s (Lv.%d • %ds left • Finish: $%d)", tostring(rName), rLevel, remain, finishCost)
		else
			activeLine = string.format("Active: %s (Lv.%d • 0s left)", tostring(rName), rLevel)
		end
	end

	return ("Completed: %d/%d | Lv.%d | IQ: %d\n%s\nStatus: %s"):format(
		doneCount,
		totalCount,
		lv,
		qi,
		activeLine,
		lastResearchMsg
	)
end

--====================================================
-- CRAFT ITEM LOGIC
--====================================================
local function findRecipeById(recipeId: string): any?
	local gd = getGameData()
	if not gd or type(gd.Recipes) ~= "table" then
		return nil
	end
	for _, rec in ipairs(gd.Recipes) do
		if rec.id == recipeId or rec.result == recipeId then
			return rec
		end
	end
	return nil
end

local function knowsRecipe(gd: any, recipe: any): boolean
	local reqResearch = gd.RecipeResearch and gd.RecipeResearch[recipe.id]
	if not reqResearch then
		return true
	end
	local known = decodeAttrTable("Research")
	return known[reqResearch] == true
end

local function getAffordCount(recipe: any): number
	if type(recipe.ingredients) ~= "table" or #recipe.ingredients == 0 then
		return 50
	end
	local maxMake = 50
	for _, ing in ipairs(recipe.ingredients) do
		local need = ing.count or 1
		if need > 0 then
			local have = totalOwned(ing.item)
			maxMake = math.min(maxMake, math.floor(have / need))
		end
	end
	return math.max(0, maxMake)
end

local function getRemainingCraftCapacity(gd: any, recipe: any): number
	local itemMeta = gd.Items and gd.Items[recipe.result]
	if not itemMeta or not (itemMeta.gadget or itemMeta.gear) then
		return 50
	end
	local stack = tonumber(itemMeta.stack) or 1
	local cap = if stack <= 1 then 9 else stack
	local owned = getBagOwned(recipe.result)
	local perCraft = math.max(1, tonumber(recipe.amount) or 1)
	return math.max(0, math.floor((cap - owned) / perCraft))
end

local function getMissingIngredientsSummary(gd: any, recipe: any): string
	if type(recipe.ingredients) ~= "table" then
		return "Not enough materials"
	end
	local parts: { string } = {}
	for _, ing in ipairs(recipe.ingredients) do
		local need = ing.count or 1
		local have = totalOwned(ing.item)
		if have < need then
			local meta = gd.Items and gd.Items[ing.item]
			local name = if meta and meta.name then tostring(meta.name) else tostring(ing.item)
			table.insert(parts, ("%s (%d/%d)"):format(name, have, need))
			if #parts >= 2 then
				break
			end
		end
	end
	if #parts > 0 then
		return "Missing: " .. table.concat(parts, ", ")
	end
	return "Not enough materials to craft"
end

local function getWorkbenchProximity(): (boolean, string)
	if LocalPlayer:GetAttribute("PocketWorkbench") == true or LocalPlayer:GetAttribute("RickEyeOn") == true then
		return true, "Pocket Active"
	end
	local char = LocalPlayer.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if not hrp or not hrp:IsA("BasePart") then
		return false, "No Character"
	end
	for _, station in ipairs(CollectionService:GetTagged("CraftingStation")) do
		if station:IsA("Model") and station:IsDescendantOf(workspace) then
			local okP, cf = pcall(function()
				return station:GetPivot()
			end)
			if okP and cf and (cf.Position - hrp.Position).Magnitude < 22 then
				return true, "In Range"
			end
		end
	end
	return false, "Too Far (Go Home -> Garage)"
end

local lastAutoBenchOpenClock = 0

local function isWorkbenchUiOpen(): boolean
	if materialDep and type(materialDep.IsWorkbenchOpen) == "function" then
		return materialDep:IsWorkbenchOpen()
	end
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	local hud = pg and pg:FindFirstChild("HUD")
	if not hud then
		return false
	end
	for _, d in ipairs(hud:GetDescendants()) do
		if d:IsA("TextLabel") and d.Text == "RICK'S WORKBENCH" then
			local allVis = true
			local cur: Instance? = d
			while cur and cur ~= hud do
				if cur:IsA("GuiObject") and not cur.Visible then
					allVis = false
					break
				end
				cur = cur.Parent
			end
			if allVis then
				return true
			end
		end
	end
	return false
end

local function trySignalOpenCraftingUi(): boolean
	local oc = ReplicatedStorage:FindFirstChild("OpenCrafting")
	if not oc or not oc:IsA("RemoteEvent") then
		return false
	end
	if isWorkbenchUiVisible() then
		return true
	end
	local fs = hasFireSignal()
	if type(fs) == "function" and pcall(fs, oc.OnClientEvent) then
		local d = os.clock() + 0.14
		while not isWorkbenchUiVisible() and os.clock() < d and not destroyed do
			task.wait(0.03)
		end
		if isWorkbenchUiVisible() then
			return true
		end
	end
	local gc = hasGetConnections()
	if type(gc) == "function" then
		local okC, conns = pcall(gc, oc.OnClientEvent)
		if okC and type(conns) == "table" and #conns > 0 then
			local firedAny = false
			for _, c in ipairs(conns) do
				if c and (c :: any).Connected ~= false and (c :: any).Enabled ~= false and type((c :: any).Fire) == "function" then
					if pcall(function() (c :: any):Fire() end) then
						firedAny = true
					end
				end
			end
			if firedAny then
				local d = os.clock() + 0.14
				while not isWorkbenchUiVisible() and os.clock() < d and not destroyed do
					task.wait(0.03)
				end
				if isWorkbenchUiVisible() then
					return true
				end
			end
			local spawnedAny = false
			for _, c in ipairs(conns) do
				if c and (c :: any).Connected ~= false and (c :: any).Enabled ~= false and type((c :: any).Function) == "function" then
					if pcall(function() task.spawn((c :: any).Function) end) then
						spawnedAny = true
					end
				end
			end
			if spawnedAny then
				local d = os.clock() + 0.18
				while not isWorkbenchUiVisible() and os.clock() < d and not destroyed do
					task.wait(0.03)
				end
				if isWorkbenchUiVisible() then
					return true
				end
			end
		end
	end
	return isWorkbenchUiVisible()
end

local function ensureWorkbenchAccess(allowTeleport: boolean, autoOpenBench: boolean?): (boolean, string)
	local near, reason = getWorkbenchProximity()

	-- Tier 1: If player owns Rick's Eye Implant research, activate RickEyeOn remotely for Pocket Workbench anywhere
	if not near and LocalPlayer:GetAttribute("RickEye") == true and LocalPlayer:GetAttribute("RickEyeOn") ~= true then
		local re = ReplicatedStorage:FindFirstChild("RickEye")
		if re and re:IsA("RemoteEvent") then
			pcall(function()
				re:FireServer(true)
			end)
			task.wait(0.14)
			near, reason = getWorkbenchProximity()
		end
	end

	-- Tier 2: Auto-Teleport to Home Garage Workbench (& auto-open Workbench if requested)
	if (not near or autoOpenBench) and allowTeleport and materialDep then
		local nowClk = os.clock()
		local needOpen = (autoOpenBench == true) and (not isWorkbenchUiOpen()) and (nowClk - lastAutoBenchOpenClock >= 2.0)
		if not near or needOpen then
			if needOpen and type(materialDep.OpenWorkbench) == "function" then
				lastAutoBenchOpenClock = nowClk
				lastCraftMsg = "Opening Workbench..."
				local okOpen, msgOpen = materialDep:OpenWorkbench(true)
				if okOpen then
					task.wait(0.12)
					if not isWorkbenchUiOpen() then
						trySignalOpenCraftingUi()
					end
					local nearNow, rNow = getWorkbenchProximity()
					return true, if nearNow then rNow else tostring(msgOpen)
				elseif not near then
					return false, tostring(msgOpen or "Workbench open failed")
				end
			elseif not near and type(materialDep.TeleportToWorkbench) == "function" then
				lastCraftMsg = "Auto-teleporting to Garage Workbench..."
				local okTp, msgTp = materialDep:TeleportToWorkbench()
				if okTp then
					task.wait(0.16)
					local nearAfterTp, reasonAfterTp = getWorkbenchProximity()
					if autoOpenBench and not isWorkbenchUiOpen() then
						lastAutoBenchOpenClock = nowClk
						trySignalOpenCraftingUi()
					end
					return true, if nearAfterTp then reasonAfterTp else msgTp
				end
				return false, tostring(msgTp or "Workbench teleport failed")
			elseif not near and type(materialDep.TeleportToHome) == "function" then
				materialDep:TeleportToHome(false)
				task.wait(0.2)
			end
		end
	end

	if near and autoOpenBench and not isWorkbenchUiOpen() and (os.clock() - lastAutoBenchOpenClock >= 2.0) then
		lastAutoBenchOpenClock = os.clock()
		if materialDep and type(materialDep.OpenWorkbench) == "function" then
			materialDep:OpenWorkbench(true)
		else
			trySignalOpenCraftingUi()
		end
	end

	return getWorkbenchProximity()
end

function Automation:SetAutoTeleportWorkbench(enabled: boolean)
	craftConfig.AutoTeleportBench = enabled == true
end

function Automation:CraftOnce(targetRecipeId: string?, forceFast: boolean?): (boolean, string)
	if craftBusy or LocalPlayer:GetAttribute("Crafting") == true then
		return false, "Craft already in progress..."
	end

	local gd = getGameData()
	if not gd or type(gd.Recipes) ~= "table" then
		lastCraftMsg = "GameData.Recipes not found"
		return false, lastCraftMsg
	end

	local craftItem = ReplicatedStorage:FindFirstChild("CraftItem")
	if not craftItem or not craftItem:IsA("RemoteFunction") then
		lastCraftMsg = "RemoteFunction CraftItem not found"
		return false, lastCraftMsg
	end

	ensureInventoryAndStashSynced(0.65)

	local recId = if targetRecipeId and targetRecipeId ~= "" then targetRecipeId else nil
	local orderTag = ""
	local pendingNextIdx: number? = nil
	local listLen = 0
	if not recId then
		local list = craftConfig.SelectedIds
		if #list == 0 and craftConfig.SelectedId ~= "" then
			list = { craftConfig.SelectedId }
		end
		if #list == 0 then
			lastCraftMsg = "No recipe selected (pick 1+ recipes above)"
			return false, lastCraftMsg
		end
		listLen = #list
		-- Pick next craftable recipe in exact user selection order (#1 -> #2 -> #3 ...)
		local pickedIdx = 1
		if listLen > 1 then
			local startIdx = ((craftConfig.cycleIdx - 1) % listLen) + 1
			local foundReady = false
			for offset = 0, listLen - 1 do
				local idx = ((startIdx - 1 + offset) % listLen) + 1
				local candRec = findRecipeById(list[idx])
				if candRec and knowsRecipe(gd, candRec) and getAffordCount(candRec) > 0 and getRemainingCraftCapacity(gd, candRec) > 0 then
					pickedIdx = idx
					foundReady = true
					break
				end
			end
			if not foundReady then
				pickedIdx = startIdx
			end
			pendingNextIdx = (pickedIdx % listLen) + 1
			orderTag = ("[%d/%d] "):format(pickedIdx, listLen)
		end
		recId = list[pickedIdx] or craftConfig.SelectedId
		if recId and recId ~= "" then
			craftConfig.SelectedId = recId
		end
	end
	local function advanceOrderIfMulti()
		if pendingNextIdx and listLen > 1 then
			craftConfig.cycleIdx = pendingNextIdx
		end
	end

	local recipe = findRecipeById(recId)
	if not recipe then
		lastCraftMsg = "No valid recipe selected"
		return false, lastCraftMsg
	end

	if not knowsRecipe(gd, recipe) then
		local reqId = gd.RecipeResearch[recipe.id]
		local rName = if gd.ResearchById and gd.ResearchById[reqId] then gd.ResearchById[reqId].name else tostring(reqId)
		lastCraftMsg = ("%sResearch locked: %s"):format(orderTag, tostring(rName))
		advanceOrderIfMulti()
		return false, lastCraftMsg
	end

	local afford = getAffordCount(recipe)
	if afford <= 0 then
		lastCraftMsg = orderTag .. getMissingIngredientsSummary(gd, recipe)
		advanceOrderIfMulti()
		return false, lastCraftMsg
	end

	local room = getRemainingCraftCapacity(gd, recipe)
	if room <= 0 then
		local owned = getBagOwned(recipe.result)
		lastCraftMsg = ("%sMax owned reached (%d)"):format(orderTag, owned)
		advanceOrderIfMulti()
		return false, lastCraftMsg
	end

	local requestedQty = math.clamp(math.round(craftConfig.Quantity), 1, 50)
	local finalQty = requestedQty
	if craftConfig.AutoClampMax then
		finalQty = math.clamp(math.min(requestedQty, afford, room), 1, 50)
	elseif requestedQty > afford then
		lastCraftMsg = ("%sEnough materials for max x%d"):format(orderTag, afford)
		return false, lastCraftMsg
	end

	-- Automatically teleport to Garage Workbench & open Workbench if needed
	local benchOk, benchMsg = ensureWorkbenchAccess(craftConfig.AutoTeleportBench ~= false, true)
	if not benchOk then
		lastCraftMsg = orderTag .. "Workbench required: " .. tostring(benchMsg)
		return false, lastCraftMsg
	end

	craftBusy = true
	LocalPlayer:SetAttribute("Crafting", true)

	local itemMeta = gd.Items and gd.Items[recipe.result]
	local itemName = if itemMeta and itemMeta.name then itemMeta.name else tostring(recipe.result or recipe.id)

	local finalOk = false
	local finalMsg = "Craft failed"
	local useFastAssemble = (craftConfig.FastAssemble == true) or (forceFast == true)

	local runOk, runErr = pcall(function()
		local craftFinish = ReplicatedStorage:FindFirstChild("CraftFinish")
		local triedAssemble = false
		if useFastAssemble and craftFinish and craftFinish:IsA("RemoteFunction") then
			triedAssemble = true
			lastCraftMsg = ("Fast assembling: x%d %s..."):format(finalQty, itemName)
			local okInv, okStart, tokenOrErr = safeInvokeServer(craftItem, 2.5, recipe.id, finalQty, "assemble")
			if okInv and okStart and tokenOrErr ~= nil then
				local assembleStartedAt = os.clock()
				local targetDelay = math.max(if forceFast then math.min(craftConfig.AssembleDelay, 1.5) else craftConfig.AssembleDelay, learnedMinAssembleDelay)
				if targetDelay > 0 then
					local okWait = waitAssemblyWindow(targetDelay, itemName, if forceFast then nil else tokenOrErr)
					if (not okWait and not forceFast) or destroyed then
						safeInvokeServer(craftFinish, 1.2, tokenOrErr, "cancel")
						finalOk = false
						finalMsg = "Assembly paused (materials refunded)"
						return
					end
				end

				local maxAssembleWait = math.max((tonumber(recipe.time) or 4) * 2.0, 20)
				while not destroyed do
					local okFin, finOk, finErr = safeInvokeServer(craftFinish, 2.0, tokenOrErr, "done")
					if okFin and finOk then
						local totalElapsed = os.clock() - assembleStartedAt
						if totalElapsed > learnedMinAssembleDelay and learnedMinAssembleDelay > 0 then
							learnedMinAssembleDelay = math.clamp(math.ceil(totalElapsed * 2) / 2, 0, 15)
						end
						finalOk = true
						finalMsg = ("%sFast Crafted x%d %s"):format(orderTag, finalQty, itemName)
						requestInventorySync(true)
						refreshStash(true, false)
						return
					end

					local errStr = if not okFin then ("CraftFinish error: " .. tostring(finErr or finOk)) else tostring(finErr or "CraftFinish failed")
					local elapsedNow = os.clock() - assembleStartedAt
					if okFin and isTimingRejectMsg(errStr) and elapsedNow < maxAssembleWait then
						learnedMinAssembleDelay = math.clamp(math.ceil((elapsedNow + 0.4) * 2) / 2, 0.5, 15)
						lastCraftMsg = ("Completing fast craft %s (%.1fs)..."):format(itemName, elapsedNow)
						task.wait(0.35)
					else
						safeInvokeServer(craftFinish, 1.0, tokenOrErr, "cancel")
						break
					end
				end
			end
		end

		-- Direct Server Auto Craft (or seamless fallback if assemble mode was unavailable)
		local stdTimeout = math.max((tonumber(recipe.time) or 3) * 2.5, 6.0)
		lastCraftMsg = ("Crafting x%d %s%s..."):format(finalQty, itemName, if triedAssemble then " (Direct Fallback)" else "")
		local okInv, craftOk, craftErr = safeInvokeServer(craftItem, stdTimeout, recipe.id, finalQty)
		if not okInv then
			finalOk = false
			finalMsg = "CraftItem error: " .. tostring(craftErr or craftOk)
			return
		end
		if not craftOk then
			local errLower = string.lower(tostring(craftErr or ""))
			-- If server rejected due to workbench distance, teleport once more directly to workbench and retry immediately
			if (string.find(errLower, "workbench", 1, true) or string.find(errLower, "closer", 1, true) or string.find(errLower, "far", 1, true))
				and materialDep and type(materialDep.TeleportToWorkbench) == "function"
			then
				materialDep:TeleportToWorkbench()
				task.wait(0.22)
				okInv, craftOk, craftErr = safeInvokeServer(craftItem, stdTimeout, recipe.id, finalQty)
			end
		end
		if not okInv or not craftOk then
			finalOk = false
			finalMsg = tostring(craftErr or "CraftItem rejected")
			return
		end
		finalOk = true
		finalMsg = ("%sCrafted x%d %s"):format(orderTag, finalQty, itemName)
		requestInventorySync(true)
		refreshStash(true, false)
	end)

	LocalPlayer:SetAttribute("Crafting", false)
	craftBusy = false

	if finalOk then
		advanceOrderIfMulti()
	end

	if not runOk then
		lastCraftMsg = "Craft error: " .. tostring(runErr)
		return false, lastCraftMsg
	end
	lastCraftMsg = finalMsg
	return finalOk, finalMsg
end

function Automation:SetAutoCraft(enabled: boolean)
	craftConfig.AutoEnabled = enabled
	craftLoopToken += 1
	local myToken = craftLoopToken
	refreshSolverState()
	if not enabled then
		if not craftBusy and LocalPlayer:GetAttribute("Crafting") == true then
			LocalPlayer:SetAttribute("Crafting", false)
		end
		lastCraftMsg = "Idle"
		return
	end

	craftConfig.cycleIdx = 1
	initInventorySync()
	refreshStash(false, false)
	hookAssemblyBench()

	task.spawn(function()
		-- Immediately teleport to & open Workbench when Auto Craft starts
		ensureWorkbenchAccess(craftConfig.AutoTeleportBench ~= false, true)
		local lastNotifiedErr = ""
		while craftConfig.AutoEnabled and myToken == craftLoopToken and not destroyed do
			local ok, msg = self:CraftOnce(nil)
			if ok then
				lastNotifiedErr = ""
				sendNotice("Auto Craft", msg, Color3.fromRGB(52, 211, 153))
				task.wait(craftConfig.Interval)
			else
				if msg ~= "Craft already in progress..." and msg ~= lastNotifiedErr then
					lastNotifiedErr = msg
					sendNotice("Auto Craft", msg, Color3.fromRGB(251, 191, 36))
				end
				task.wait(math.max(craftConfig.Interval, 1.4))
			end
		end
	end)
end

function Automation:SetSelectedRecipes(recipeIds: { string })
	local clean: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, raw in ipairs(recipeIds) do
		local id = tostring(raw or "")
		if id ~= "" and not seen[id] then
			seen[id] = true
			table.insert(clean, id)
		end
	end
	craftConfig.SelectedIds = clean
	craftConfig.SelectedId = clean[1] or ""
	craftConfig.cycleIdx = 1
	lastCraftMsg = "Ready"
end

function Automation:SetSelectedRecipe(recipeId: string)
	if type(recipeId) == "string" and recipeId ~= "" then
		self:SetSelectedRecipes({ recipeId })
	else
		self:SetSelectedRecipes({})
	end
end

function Automation:GetSelectedRecipes(): { string }
	if #craftConfig.SelectedIds > 0 then
		return table.clone(craftConfig.SelectedIds)
	elseif craftConfig.SelectedId ~= "" then
		return { craftConfig.SelectedId }
	end
	return {}
end

function Automation:SetCraftQuantity(qty: number)
	craftConfig.Quantity = math.clamp(math.round(qty), 1, 50)
end

function Automation:SetFastAssemble(enabled: boolean)
	craftConfig.FastAssemble = enabled
	refreshSolverState()
	if enabled then
		hookAssemblyBench()
	end
end

function Automation:SetAssembleDelay(sec: number)
	craftConfig.AssembleDelay = math.clamp(sec, 0, 15)
end

function Automation:SetAutoClampMax(enabled: boolean)
	craftConfig.AutoClampMax = enabled
end

function Automation:SetCraftInterval(sec: number)
	craftConfig.Interval = math.clamp(sec, 0.25, 5)
end

function Automation:GetRecipeOptions(): ({ string }, { [string]: string })
	initInventorySync()
	refreshStash(false, false)
	local gd = getGameData()
	local options: { string } = {}
	local labelToId: { [string]: string } = {}
	if not gd or type(gd.Recipes) ~= "table" then
		options[1] = "No Recipes data"
		return options, labelToId
	end
	for _, rec in ipairs(gd.Recipes) do
		local itemMeta = gd.Items and gd.Items[rec.result]
		local display = if itemMeta and itemMeta.name then itemMeta.name else tostring(rec.result or rec.id)
		local label = ("%s [%s]"):format(display, tostring(rec.id))
		table.insert(options, label)
		labelToId[label] = rec.id
	end
	-- Keep recipe selection empty initially so user explicitly chooses item(s) & order
	return options, labelToId
end

function Automation:GetCraftIngredientsText(): string
	initInventorySync()
	refreshStash(false, false)
	local gd = getGameData()
	if not gd or type(gd.Recipes) ~= "table" then
		return "GameData.Recipes not loaded"
	end

	local list = if #craftConfig.SelectedIds > 0 then craftConfig.SelectedIds elseif craftConfig.SelectedId ~= "" then { craftConfig.SelectedId } else {}
	if #list == 0 then
		return "No recipe selected.\nOpen the dropdown above & pick 1 or more items.\n(Items craft in the exact order selected: #1 -> #2 -> #3)"
	end

	local nextIdx = ((craftConfig.cycleIdx - 1) % #list) + 1
	local blocks: { string } = {}
	local shownLimit = math.min(#list, 4)
	for idx = 1, shownLimit do
		local recId = list[idx]
		local recipe = findRecipeById(recId)
		if not recipe then
			table.insert(blocks, ("[%d] %s (Recipe not found)"):format(idx, recId))
			continue
		end
		local itemMeta = gd.Items and gd.Items[recipe.result]
		local display = if itemMeta and itemMeta.name then tostring(itemMeta.name) else tostring(recipe.result or recipe.id)
		local unlocked = knowsRecipe(gd, recipe)
		local afford = getAffordCount(recipe)
		local bagCnt = getBagOwned(recipe.result)
		local stashCnt = tonumber(stash[recipe.result]) or 0

		local reqTag = if not unlocked
			then "LOCKED"
			elseif afford > 0 then ("Can Craft x%d"):format(afford)
			else "Missing Mats"
		local nextTag = if #list > 1 and idx == nextIdx then " -> [NEXT]" else ""
		table.insert(blocks, ("[%d/%d]%s %s (Bag: %d | Stash: %d | %s)"):format(idx, #list, nextTag, display, bagCnt, stashCnt, reqTag))

		if not unlocked then
			local reqId = gd.RecipeResearch and gd.RecipeResearch[recipe.id]
			local rName = if gd.ResearchById and gd.ResearchById[reqId] then tostring(gd.ResearchById[reqId].name or reqId) else tostring(reqId)
			table.insert(blocks, "  Need Research: " .. rName)
		end

		if type(recipe.ingredients) == "table" and #recipe.ingredients > 0 then
			for _, ing in ipairs(recipe.ingredients) do
				local matId = tostring(ing.item or "")
				local needEach = tonumber(ing.count) or 1
				local matMeta = gd.Items and gd.Items[matId]
				local matName = if matMeta and matMeta.name then tostring(matMeta.name) else matId
				local haveBag = getBagOwned(matId)
				local haveStash = tonumber(stash[matId]) or 0
				local haveTotal = haveBag + haveStash
				local status = if haveTotal >= needEach
					then "OK"
					else ("NEED %d more"):format(needEach - haveTotal)
				table.insert(blocks, ("  - %s: %d/%d (Bag %d + Stash %d) [%s]"):format(matName, haveTotal, needEach, haveBag, haveStash, status))
			end
		else
			table.insert(blocks, "  - No ingredients required")
		end
	end
	if #list > shownLimit then
		table.insert(blocks, ("... +%d more selected recipes"):format(#list - shownLimit))
	end
	return table.concat(blocks, "\n")
end

function Automation:GetCraftReadinessForItem(itemId: string): (boolean, string?, string?, string?)
	initInventorySync()
	refreshStash(false, false)
	local gd = getGameData()
	local recipe = findRecipeById(itemId)
	if not gd or not recipe then
		return false, nil, "Recipe not found for " .. tostring(itemId), nil
	end
	local reqResearch = gd.RecipeResearch and gd.RecipeResearch[recipe.id]
	if reqResearch and not knowsRecipe(gd, recipe) then
		return false, nil, "Research locked: " .. tostring(reqResearch), recipe.id
	end
	if type(recipe.ingredients) == "table" then
		for _, ing in ipairs(recipe.ingredients) do
			local need = ing.count or 1
			if totalOwned(ing.item) < need then
				return false, ing.item, ("Need %d more %s"):format(need - totalOwned(ing.item), tostring(ing.item)), recipe.id
			end
		end
	end
	local nearBench = getWorkbenchProximity()
	if not nearBench and not (craftConfig.AutoTeleportBench and materialDep) then
		return false, nil, "Need Workbench", recipe.id
	end
	return true, nil, "Ready", recipe.id
end

function Automation:GetCraftStatusText(): string
	initInventorySync()
	refreshStash(false, false)
	local gd = getGameData()
	if not gd or type(gd.Recipes) ~= "table" then
		return "GameData.Recipes not loaded"
	end
	local list = if #craftConfig.SelectedIds > 0 then craftConfig.SelectedIds elseif craftConfig.SelectedId ~= "" then { craftConfig.SelectedId } else {}
	local nearBench, benchStatus = getWorkbenchProximity()
	if not nearBench and craftConfig.AutoTeleportBench then
		benchStatus = "Auto-Open + TP Ready"
	end
	if #list == 0 then
		return ("Selected: None (Open dropdown above to pick recipes)\nBench: %s | Mode: Auto-Open Workbench\nStatus: %s"):format(benchStatus, lastCraftMsg)
	end
	local activeIdx = ((craftConfig.cycleIdx - 1) % #list) + 1
	local recipe = findRecipeById(list[activeIdx] or craftConfig.SelectedId or list[1])
	if not recipe then
		return "No recipe selected"
	end

	local itemMeta = gd.Items and gd.Items[recipe.result]
	local display = if itemMeta and itemMeta.name then itemMeta.name else tostring(recipe.result or recipe.id)
	local unlocked = knowsRecipe(gd, recipe)
	local afford = getAffordCount(recipe)
	local owned = getBagOwned(recipe.result)
	local stashed = tonumber(stash[recipe.result]) or 0

	local craftableText = if afford > 0
		then ("Up to %dx"):format(afford)
		else getMissingIngredientsSummary(gd, recipe)
	local selTag = if #list > 1 then (" [Queue %d/%d]"):format(activeIdx, #list) else ""

	return ("Next: %s%s (Bag: %d | Stash: %d)\nUnlocked: %s | Bench: %s\nCraftable: %s\nStatus: %s"):format(
		display,
		selTag,
		owned,
		stashed,
		if unlocked then "Yes" else "No",
		benchStatus,
		craftableText,
		lastCraftMsg
	)
end

--====================================================
-- STABLE ITEM DUPE / STASH SYNC, MONEY ($) & IQ BOOSTER SUITE
--====================================================
--====================================================
-- CITADEL SHOP (AUTO-STAND TRAVEL, BUY & OWNED SELL) + STASH/ECONOMY
--====================================================
local cachedMoneyData: any = nil
local moneyDataChecked = false

local function getMoneyData(): any?
	if moneyDataChecked then
		return cachedMoneyData
	end
	moneyDataChecked = true
	local okMod, mod = pcall(function()
		local inst = ReplicatedStorage:FindFirstChild("MoneyData")
		if inst and inst:IsA("ModuleScript") then
			return require(inst)
		end
		return nil
	end)
	if okMod and type(mod) == "table" then
		cachedMoneyData = mod
	end
	return cachedMoneyData
end

local FALLBACK_MARKET_SHOP_ITEMS = {
	{ id = "FinishResearch", label = "Finish Research Now (Level Scaled) [FinishResearch]", price = 41000 },
	{ id = "Boost2xIQ", label = "2x IQ - 30 min ($15,000) [Boost2xIQ]", price = 15000 },
	{ id = "Boost2xHarvest", label = "2x Harvest - 30 min ($9,000) [Boost2xHarvest]", price = 9000 },
	{ id = "MegaSeeds", label = "Mega Seeds ($7,500) [MegaSeeds]", price = 7500 },
	{ id = "SpaceCrate", label = "Space Crate ($6,500) [SpaceCrate]", price = 6500 },
	{ id = "ReadyClones", label = "3 Ready Clones ($5,000) [ReadyClones]", price = 5000 },
	{ id = "GarageCrate", label = "Garage Crate ($1,800) [GarageCrate]", price = 1800 },
	{ id = "FluidRefill", label = "Portal Fluid Refill ($900) [FluidRefill]", price = 900 },
	{ id = "Tickets100", label = "100 Arcade Tickets ($800) [Tickets100]", price = 800 },
	{ id = "Medkit", label = "Plumbus Medkit ($400) [Medkit]", price = 400 },
	{ id = "Serum", label = "Species Serum ($30,000) [Serum]", price = 30000 },
}

local function getMarketShopCatalog(): { { id: string, label: string, price: number, standKind: string } }
	local md = getMoneyData()
	local dynFinishCost, dynFinishLv = calculateFinishResearchCost()
	local out: { { id: string, label: string, price: number, standKind: string } } = {}
	if md and type(md.SHOP) == "table" and #md.SHOP > 0 then
		for _, entry in ipairs(md.SHOP) do
			if type(entry) == "table" and entry.key then
				local k = tostring(entry.key)
				local p = if k == "FinishResearch" then dynFinishCost else (tonumber(entry.price) or 0)
				local priceFmt = if type(md.fmt) == "function" then md.fmt(p) else tostring(p)
				local lbl = if k == "FinishResearch"
					then ("%s (Lv.%d • $%s) [%s]"):format(tostring(entry.name or "Finish Research Now"), dynFinishLv, priceFmt, k)
					else ("%s ($%s) [%s]"):format(tostring(entry.name or k), priceFmt, k)
				local stand = if entry.serum then "serum" else "market"
				table.insert(out, { id = k, label = lbl, price = p, standKind = stand })
			end
		end
	end
	if #out == 0 then
		for _, entry in ipairs(FALLBACK_MARKET_SHOP_ITEMS) do
			local stand = if entry.id == "Serum" then "serum" else "market"
			local p = if entry.id == "FinishResearch" then dynFinishCost else entry.price
			local lbl = if entry.id == "FinishResearch"
				then ("Finish Research Now (Lv.%d • $%d) [FinishResearch]"):format(dynFinishLv, dynFinishCost)
				else entry.label
			table.insert(out, { id = entry.id, label = lbl, price = p, standKind = stand })
		end
	end
	return out
end

local function isStandDistanceError(errText: string): boolean
	local low = string.lower(tostring(errText or ""))
	return string.find(low, "stand", 1, true) ~= nil
		or string.find(low, "citadel", 1, true) ~= nil
		or string.find(low, "close", 1, true) ~= nil
		or string.find(low, "far", 1, true) ~= nil
		or string.find(low, "distance", 1, true) ~= nil
		or string.find(low, "visit", 1, true) ~= nil
		or string.find(low, "market", 1, true) ~= nil
		or string.find(low, "pawn", 1, true) ~= nil
		or string.find(low, "serum", 1, true) ~= nil
		or string.find(low, "near", 1, true) ~= nil
		or string.find(low, "rejected", 1, true) ~= nil
end

local function getItemSellUnitPrice(itemId: string, gd: any, md: any, serverSellMap: { [string]: number }?): number
	if serverSellMap and serverSellMap[itemId] then
		return serverSellMap[itemId]
	end
	local meta = gd and gd.Items and gd.Items[itemId]
	if md and type(md.sellValue) == "function" then
		local okV, val = pcall(md.sellValue, itemId, meta)
		if okV and type(val) == "number" then
			return math.max(0, math.floor(val))
		end
	end
	if meta and (meta.gear or meta.tool or meta.gadget) then
		return 0
	end
	if md and type(md.NO_SELL) == "table" and md.NO_SELL[itemId] then
		return 0
	end
	if md and type(md.SELL_OVERRIDE) == "table" and md.SELL_OVERRIDE[itemId] then
		return tonumber(md.SELL_OVERRIDE[itemId]) or 0
	end
	if meta and meta.planet then
		return 15
	end
	return if meta then 4 else 0
end

local function fetchServerSellMap(): { [string]: number }
	local out: { [string]: number } = {}
	if tostring(LocalPlayer:GetAttribute("CurrentDimension") or "") ~= "Citadel" then
		return out
	end
	local ma = ReplicatedStorage:FindFirstChild("MoneyAction")
	if ma and ma:IsA("RemoteFunction") then
		local okList, listRes = safeInvokeServer(ma, 0.55, "sellList")
		if okList and type(listRes) == "table" then
			for _, entry in ipairs(listRes) do
				if type(entry) == "table" and entry.id and tonumber(entry.value) then
					out[tostring(entry.id)] = tonumber(entry.value) :: number
				end
			end
		end
	end
	return out
end

function Automation:GetMarketOptions(): ({ string }, { [string]: string })
	local opts: { string } = {}
	local map: { [string]: string } = {}
	for _, entry in ipairs(getMarketShopCatalog()) do
		table.insert(opts, entry.label)
		map[entry.label] = entry.id
	end
	return opts, map
end

function Automation:SetSelectedMarketItems(shopKeys: { string })
	local clean: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, raw in ipairs(shopKeys) do
		local id = tostring(raw or "")
		if id ~= "" and not seen[id] then
			seen[id] = true
			table.insert(clean, id)
		end
	end
	economyConfig.SelectedMarketItems = clean
	economyConfig.SelectedMarketItem = clean[1] or ""
end

function Automation:SetSelectedMarketItem(shopKey: string)
	if type(shopKey) == "string" and shopKey ~= "" then
		self:SetSelectedMarketItems({ shopKey })
	end
end

function Automation:GetSelectedMarketItems(): { string }
	return table.clone(economyConfig.SelectedMarketItems)
end

function Automation:GetOwnedSellableOptions(fastLocalOnly: boolean?): ({ string }, { [string]: string })
	initInventorySync()
	if not fastLocalOnly then
		ensureInventoryAndStashSynced(0.35)
	end
	local gd = getGameData()
	local md = getMoneyData()
	local serverSellMap = if fastLocalOnly then {} else fetchServerSellMap()

	local merged: { [string]: number } = {}
	for id, cnt in pairs(decodeAttrTable("Bag")) do
		local n = tonumber(cnt) or 0
		if n > 0 then
			merged[tostring(id)] = n
		end
	end
	for id, cnt in pairs(inventory) do
		local n = tonumber(cnt) or 0
		if n > (merged[tostring(id)] or 0) then
			merged[tostring(id)] = n
		end
	end

	local rows: { { id: string, label: string, totalVal: number } } = {}
	for itemId, qty in pairs(merged) do
		local unitPrice = getItemSellUnitPrice(itemId, gd, md, serverSellMap)
		if qty > 0 and unitPrice > 0 then
			local meta = gd and gd.Items and gd.Items[itemId]
			local displayName = if meta and meta.name then tostring(meta.name) else itemId
			local totalVal = qty * unitPrice
			local lbl = ("%s [%s] x%d ($%d ea = $%d)"):format(displayName, itemId, qty, unitPrice, totalVal)
			table.insert(rows, { id = itemId, label = lbl, totalVal = totalVal })
		end
	end

	table.sort(rows, function(a, b)
		if a.totalVal ~= b.totalVal then
			return a.totalVal > b.totalVal
		end
		return a.label < b.label
	end)

	local opts: { string } = {}
	local map: { [string]: string } = {}
	for _, r in ipairs(rows) do
		table.insert(opts, r.label)
		map[r.label] = r.id
	end
	return opts, map
end

function Automation:SetSelectedSellItems(itemIds: { string })
	local clean: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, raw in ipairs(itemIds) do
		local id = tostring(raw or "")
		if id ~= "" and not seen[id] then
			seen[id] = true
			table.insert(clean, id)
		end
	end
	economyConfig.SelectedSellItems = clean
end

function Automation:GetSelectedSellItems(): { string }
	return table.clone(economyConfig.SelectedSellItems)
end

function Automation:SetSellQuantity(qty: number)
	economyConfig.SellQty = math.clamp(math.floor(tonumber(qty) or 0), 0, 999)
end

function Automation:SetShopAutoReturnHome(enabled: boolean)
	economyConfig.AutoReturnAfterShop = enabled == true
end

function Automation:GetShopPreviewText(): string
	local money = tonumber(LocalPlayer:GetAttribute("Schmeckles")) or 0
	local curDim = tostring(LocalPlayer:GetAttribute("CurrentDimension") or "?")
	local inCitadel = curDim == "Citadel"
	local md = getMoneyData()
	local gd = getGameData()
	local catalog = getMarketShopCatalog()
	local priceById: { [string]: number } = {}
	for _, e in ipairs(catalog) do
		priceById[e.id] = e.price
	end

	local buyCount = #economyConfig.SelectedMarketItems
	local buyCost = 0
	for _, k in ipairs(economyConfig.SelectedMarketItems) do
		buyCost += priceById[k] or 0
	end

	local sellLines: { string } = {}
	local sellTotal = 0
	for _, itemId in ipairs(economyConfig.SelectedSellItems) do
		local owned = getBagOwned(itemId)
		local qtyToSell = if economyConfig.SellQty > 0 then math.min(owned, economyConfig.SellQty) else owned
		local unitP = getItemSellUnitPrice(itemId, gd, md, nil)
		local sub = qtyToSell * unitP
		sellTotal += sub
		if #sellLines < 3 then
			table.insert(sellLines, ("%s: %d/%d ($%d)"):format(itemId, qtyToSell, owned, sub))
		end
	end
	local sellSummary = if #economyConfig.SelectedSellItems == 0
		then "Sell Picked: None (select items below)"
		elseif #economyConfig.SelectedSellItems > 3 then ("Sell Picked (%d): +%s ... = +$%d"):format(#economyConfig.SelectedSellItems, table.concat(sellLines, ", "), sellTotal)
		else ("Sell Picked (%d): %s = +$%d"):format(#economyConfig.SelectedSellItems, table.concat(sellLines, ", "), sellTotal)

	local locLabel = if inCitadel then "At Citadel (Stand Direct)" else ("In " .. curDim .. " (Auto-Visits Citadel Stand)")
	return ("Balance: $%d | Location: %s\nBuy Queue: %d packs ($%d) | Mode: %s\n%s\nStatus: %s"):format(
		money,
		locLabel,
		buyCount,
		buyCost,
		if economyConfig.AutoReturnAfterShop then "Auto Return Home" else "Stay After Visit",
		sellSummary,
		lastShopMsg
	)
end

local function tryEnsureAtCitadelStand(standKind: string): (boolean, boolean, string)
	local startedOutsideCitadel = tostring(LocalPlayer:GetAttribute("CurrentDimension") or "") ~= "Citadel"
	if not materialDep or type(materialDep.TravelToCitadelStand) ~= "function" then
		return startedOutsideCitadel, false, "Material travel module unavailable"
	end
	local ok, msg = materialDep:TravelToCitadelStand(standKind)
	return startedOutsideCitadel, ok, msg
end

local function maybeReturnHomeAfterShop(leftNonCitadel: boolean)
	if leftNonCitadel and economyConfig.AutoReturnAfterShop and materialDep and type(materialDep.ForceSendHomeNow) == "function" then
		task.wait(0.12)
		materialDep:ForceSendHomeNow()
	end
end

function Automation:BuyRemoteMarketItem(shopKey: string?): (boolean, string)
	if destroyed then
		return false, "Menu unloaded"
	end
	local key = if type(shopKey) == "string" and shopKey ~= "" then shopKey else economyConfig.SelectedMarketItem
	if key == "" then
		lastShopMsg = "No Shop package selected"
		return false, lastShopMsg
	end
	if key == "FinishResearch" then
		local okFin, msgFin = self:BuyFinishResearchNow()
		if okFin or not isStandDistanceError(msgFin) then
			lastShopMsg = msgFin
			return okFin, msgFin
		end
	end
	local moneyAction = ReplicatedStorage:FindFirstChild("MoneyAction")
	if not moneyAction or not moneyAction:IsA("RemoteFunction") then
		return false, "RemoteFunction MoneyAction not found"
	end

	local okInv, buyOk, buyRes = safeInvokeServer(moneyAction, 2.0, "buy", key)
	local errStr = if not okInv then tostring(buyRes or buyOk) else tostring(buyRes or "Purchase rejected")
	if not (okInv and buyOk) and (tostring(LocalPlayer:GetAttribute("CurrentDimension") or "") ~= "Citadel" or isStandDistanceError(errStr)) then
		local leftHome, okVisit = tryEnsureAtCitadelStand(if key == "Serum" then "serum" else "market")
		if okVisit then
			okInv, buyOk, buyRes = safeInvokeServer(moneyAction, 2.0, "buy", key)
			if not (okInv and buyOk) and isStandDistanceError(tostring(buyRes or buyOk)) then
				task.wait(0.25)
				okInv, buyOk, buyRes = safeInvokeServer(moneyAction, 2.0, "buy", key)
			end
			maybeReturnHomeAfterShop(leftHome)
		end
	end

	if okInv and buyOk then
		requestInventorySync(true)
		refreshStash(true, false)
		local msg = ("Purchased %s!"):format(key)
		lastEconomyMsg = msg
		lastShopMsg = msg
		sendNotice("Citadel Shop", msg, Color3.fromRGB(52, 211, 153))
		return true, msg
	end
	errStr = if not okInv then tostring(buyRes or buyOk) else tostring(buyRes or "Purchase rejected")
	lastEconomyMsg = ("Buy %s failed: %s"):format(key, errStr)
	lastShopMsg = lastEconomyMsg
	return false, lastShopMsg
end

function Automation:BuySelectedMarketPackages(): (boolean, string)
	if destroyed then
		return false, "Menu unloaded"
	end
	local list = if #economyConfig.SelectedMarketItems > 0 then economyConfig.SelectedMarketItems else (if economyConfig.SelectedMarketItem ~= "" then { economyConfig.SelectedMarketItem } else {})
	if #list == 0 then
		lastShopMsg = "No package selected above"
		return false, lastShopMsg
	end
	local moneyAction = ReplicatedStorage:FindFirstChild("MoneyAction")
	local bought = 0
	local lastRes = ""
	local leftHomeForBatch = false

	for idx, key in ipairs(list) do
		local ok = false
		local msg = ""
		if key == "FinishResearch" then
			ok, msg = self:BuyFinishResearchNow()
		elseif moneyAction and moneyAction:IsA("RemoteFunction") then
			local okInv, buyOk, buyRes = safeInvokeServer(moneyAction, 2.0, "buy", key)
			if okInv and buyOk then
				ok = true
				msg = "Purchased " .. key
			else
				msg = if not okInv then tostring(buyRes or buyOk) else tostring(buyRes or "Purchase rejected")
			end
		else
			msg = "MoneyAction missing"
		end

		-- If rejected due to needing Citadel stand, visit stand once for the whole batch and retry
		if not ok and moneyAction and moneyAction:IsA("RemoteFunction") and (tostring(LocalPlayer:GetAttribute("CurrentDimension") or "") ~= "Citadel" or isStandDistanceError(msg)) then
			local leftHome, okVisit = tryEnsureAtCitadelStand(if key == "Serum" then "serum" else "market")
			if leftHome then
				leftHomeForBatch = true
			end
			if okVisit then
				local okInv2, buyOk2, buyRes2 = safeInvokeServer(moneyAction, 2.0, "buy", key)
				if okInv2 and buyOk2 then
					ok = true
					msg = "Purchased " .. key
				else
					msg = if not okInv2 then tostring(buyRes2 or buyOk2) else tostring(buyRes2 or "Purchase rejected")
				end
			end
		end

		lastRes = msg
		if ok then
			bought += 1
		end
		if idx < #list then
			task.wait(0.08)
		end
	end

	requestInventorySync(true)
	refreshStash(true, false)
	maybeReturnHomeAfterShop(leftHomeForBatch)

	if #list == 1 then
		lastShopMsg = lastRes
		lastEconomyMsg = lastRes
		return bought == 1, lastRes
	end
	local summary = ("Citadel Shop Buy: %d/%d succeeded (%s)"):format(bought, #list, lastRes)
	lastEconomyMsg = summary
	lastShopMsg = summary
	return bought > 0, summary
end

function Automation:SellSelectedOwnedItems(itemIds: { string }?, customQty: number?): (boolean, string)
	if destroyed then
		return false, "Menu unloaded"
	end
	local ma = ReplicatedStorage:FindFirstChild("MoneyAction")
	if not ma or not ma:IsA("RemoteFunction") then
		return false, "RemoteFunction MoneyAction not found"
	end
	initInventorySync()
	ensureInventoryAndStashSynced(0.45)

	local targets = if type(itemIds) == "table" and #itemIds > 0 then itemIds else economyConfig.SelectedSellItems
	if #targets == 0 then
		lastShopMsg = "Select 1+ owned Bag items below to sell"
		return false, lastShopMsg
	end

	local qtyLimit = if customQty ~= nil then math.max(0, math.floor(customQty)) else economyConfig.SellQty
	local toSell: { { id: string, qty: number } } = {}
	for _, id in ipairs(targets) do
		local owned = getBagOwned(id)
		if owned > 0 then
			local sellCount = if qtyLimit > 0 then math.min(owned, qtyLimit) else owned
			if sellCount > 0 then
				table.insert(toSell, { id = id, qty = sellCount })
			end
		end
	end

	if #toSell == 0 then
		lastShopMsg = "Selected item(s) have 0 qty left in Bag (click Refresh Bag)"
		return false, lastShopMsg
	end

	local beforeMoney = tonumber(LocalPlayer:GetAttribute("Schmeckles")) or 0
	local soldUnits = 0
	local soldTypes = 0
	local visitedStand = false
	local leftHomeForBatch = false

	for _, item in ipairs(toSell) do
		local okS, sOk, sErr = safeInvokeServer(ma, 1.0, "sell", item.id, item.qty)
		if not (okS and sOk) and not visitedStand and (tostring(LocalPlayer:GetAttribute("CurrentDimension") or "") ~= "Citadel" or isStandDistanceError(tostring(sErr or sOk))) then
			visitedStand = true
			local leftHome, okVisit = tryEnsureAtCitadelStand("pawn")
			if leftHome then
				leftHomeForBatch = true
			end
			if okVisit then
				okS, sOk, sErr = safeInvokeServer(ma, 1.0, "sell", item.id, item.qty)
			end
		end
		if okS and sOk then
			soldUnits += item.qty
			soldTypes += 1
		end
	end

	requestInventorySync(true)
	refreshStash(true, false)
	maybeReturnHomeAfterShop(leftHomeForBatch)
	task.wait(0.1)

	local afterMoney = tonumber(LocalPlayer:GetAttribute("Schmeckles")) or 0
	local gained = afterMoney - beforeMoney
	local msg = if soldUnits > 0
		then ("Sold %d selected (%d types) (+$%d)"):format(soldUnits, soldTypes, math.max(0, gained))
		else "Sell rejected (try clicking TP Citadel Pawn Stand)"
	lastEconomyMsg = msg
	lastShopMsg = msg
	sendNotice("Citadel Shop Sell", msg, if soldUnits > 0 then Color3.fromRGB(52, 211, 153) else Color3.fromRGB(251, 191, 36))
	return soldUnits > 0, msg
end

function Automation:SellAllBagMaterialsRemote(keepQty: number?): (boolean, string)
	if destroyed then
		return false, "Menu unloaded"
	end
	local ma = ReplicatedStorage:FindFirstChild("MoneyAction")
	if not ma or not ma:IsA("RemoteFunction") then
		return false, "RemoteFunction MoneyAction not found"
	end
	initInventorySync()
	ensureInventoryAndStashSynced(0.5)
	local beforeMoney = tonumber(LocalPlayer:GetAttribute("Schmeckles")) or 0
	local keep = math.max(0, math.floor(tonumber(keepQty) or 0))
	local gd = getGameData()
	local md = getMoneyData()

	local toSell: { { id: string, qty: number } } = {}
	local visitedStand = false
	local leftHomeForBatch = false

	local okList, listRes = safeInvokeServer(ma, 1.5, "sellList")
	if okList and type(listRes) == "table" and #listRes > 0 then
		for _, entry in ipairs(listRes) do
			if type(entry) == "table" and entry.id then
				local cnt = tonumber(entry.qty or entry.count or entry.amount) or getBagOwned(tostring(entry.id))
				if cnt > keep then
					table.insert(toSell, { id = tostring(entry.id), qty = cnt - keep })
				end
			end
		end
	end

	-- Fallback to Bag attribute & local inventory table when server sellList returns empty/nil
	if #toSell == 0 then
		local bag = decodeAttrTable("Bag")
		local seen: { [string]: boolean } = {}
		local function addBagMap(tbl: { [string]: any })
			for rawId, rawCnt in pairs(tbl) do
				local id = tostring(rawId)
				if not seen[id] then
					seen[id] = true
					local cnt = tonumber(rawCnt) or 0
					local unitP = getItemSellUnitPrice(id, gd, md, nil)
					if unitP > 0 and cnt > keep then
						table.insert(toSell, { id = id, qty = cnt - keep })
					end
				end
			end
		end
		addBagMap(bag)
		addBagMap(inventory)
	end

	if #toSell == 0 then
		local emptyMsg = "No sellable materials in Bag"
		lastEconomyMsg = emptyMsg
		lastShopMsg = emptyMsg
		return false, emptyMsg
	end

	local soldUnits = 0
	local soldTypes = 0
	for _, item in ipairs(toSell) do
		local okS, sOk, sErr = safeInvokeServer(ma, 0.9, "sell", item.id, item.qty)
		if not (okS and sOk) and not visitedStand and (tostring(LocalPlayer:GetAttribute("CurrentDimension") or "") ~= "Citadel" or isStandDistanceError(tostring(sErr or sOk))) then
			visitedStand = true
			local leftHome, okVisit = tryEnsureAtCitadelStand("pawn")
			if leftHome then
				leftHomeForBatch = true
			end
			if okVisit then
				okS, sOk, sErr = safeInvokeServer(ma, 0.9, "sell", item.id, item.qty)
			end
		end
		if okS and sOk then
			soldUnits += item.qty
			soldTypes += 1
		end
	end

	requestInventorySync(true)
	refreshStash(true, false)
	maybeReturnHomeAfterShop(leftHomeForBatch)
	task.wait(0.1)
	local afterMoney = tonumber(LocalPlayer:GetAttribute("Schmeckles")) or 0
	local gained = afterMoney - beforeMoney
	local msg = if soldUnits > 0
		then ("Pawn Sold %d items (%d types) (+$%d)"):format(soldUnits, soldTypes, math.max(0, gained))
		else "Sell rejected (try TP Citadel Pawn stand)"
	lastEconomyMsg = msg
	lastShopMsg = msg
	sendNotice("Citadel Pawn Shop", msg, if soldUnits > 0 then Color3.fromRGB(52, 211, 153) else Color3.fromRGB(251, 191, 36))
	return soldUnits > 0, msg
end

local MARKET_HEADER_TEXT = {
	market = "SCHMECKLE MARKET",
	pawn = "PAWN SHOP",
	serum = "SERUM LAB",
}

local function isMarketWindowVisible(expectedMode: string?): boolean
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	local rm = pg and pg:FindFirstChild("RaceMoney")
	local mw = rm and rm:FindFirstChild("MarketWindow")
	if not mw or not mw:IsA("GuiObject") or not mw.Visible then
		return false
	end
	local expectedHeader = if expectedMode then MARKET_HEADER_TEXT[expectedMode] else nil
	if expectedHeader then
		for _, ch in ipairs(mw:GetChildren()) do
			if ch:IsA("TextLabel") and string.upper(ch.Text) == expectedHeader then
				return true
			end
		end
		return false
	end
	return true
end

local function triggerClientEventSignal(ev: RemoteEvent?, verifyFn: (() -> boolean)?, ...: any): boolean
	if not ev then
		return false
	end
	local args = table.pack(...)

	local fs = hasFireSignal()
	if type(fs) == "function" then
		local okF = pcall(function()
			fs(ev.OnClientEvent, table.unpack(args, 1, args.n))
		end)
		if okF then
			if not verifyFn then
				return true
			end
			local d = os.clock() + 0.45
			while not verifyFn() and os.clock() < d and not destroyed do
				task.wait(0.03)
			end
			if verifyFn() then
				return true
			end
		end
	end

	local gc = hasGetConnections()
	if type(gc) == "function" then
		local okC, conns = pcall(gc, ev.OnClientEvent)
		if okC and type(conns) == "table" and #conns > 0 then
			local firedAny = false
			for _, conn in ipairs(conns) do
				if (type(conn) == "table" or typeof(conn) == "userdata") and (conn :: any).Connected ~= false and (conn :: any).Enabled ~= false and type((conn :: any).Fire) == "function" then
					if pcall(function() (conn :: any):Fire(table.unpack(args, 1, args.n)) end) then
						firedAny = true
					end
				end
			end
			if firedAny then
				if not verifyFn then
					return true
				end
				local d = os.clock() + 0.45
				while not verifyFn() and os.clock() < d and not destroyed do
					task.wait(0.03)
				end
				if verifyFn() then
					return true
				end
			end

			local spawnedAny = false
			for _, conn in ipairs(conns) do
				if (type(conn) == "table" or typeof(conn) == "userdata") and (conn :: any).Connected ~= false and (conn :: any).Enabled ~= false and type((conn :: any).Function) == "function" then
					if pcall(function() task.spawn((conn :: any).Function, table.unpack(args, 1, args.n)) end) then
						spawnedAny = true
					end
				end
			end
			if spawnedAny then
				if not verifyFn then
					return true
				end
				local d = os.clock() + 0.55
				while not verifyFn() and os.clock() < d and not destroyed do
					task.wait(0.03)
				end
				if verifyFn() then
					return true
				end
			end
		end
	end

	return if verifyFn then verifyFn() else false
end

function Automation:OpenCitadelShop(mode: string, travelFirst: boolean?): (boolean, string)
	if destroyed then
		return false, "Menu unloaded"
	end
	local m = string.lower(tostring(mode or "market"))
	if m == "wallet" then
		local fn = rawget(_G, "PG_OpenWallet")
		if type(fn) == "function" and pcall(fn, true) then
			lastShopMsg = "Opened Citadel Wallet"
			lastEconomyMsg = lastShopMsg
			return true, lastShopMsg
		end
		return false, "_G.PG_OpenWallet unavailable"
	elseif m == "shop" or m == "gear" then
		local fn = rawget(_G, "PG_OpenShop")
		if type(fn) == "function" and pcall(fn, true) then
			lastShopMsg = "Opened Gear & Skin Shop"
			lastEconomyMsg = lastShopMsg
			return true, lastShopMsg
		end
		return false, "_G.PG_OpenShop unavailable"
	end

	local titleMap = { market = "Schmeckle Market", pawn = "Pawn Shop", serum = "Serum Lab" }
	local label = titleMap[m] or m
	local inCitadel = tostring(LocalPlayer:GetAttribute("CurrentDimension") or "") == "Citadel"

	-- 1) When outside Citadel and travelFirst ~= false: use Portal Gun teleport to Citadel + walk to matching stand first
	--    (Buying/selling on server requires standing at a Citadel stand!)
	local travelMsg: string? = nil
	local foundPrompt: ProximityPrompt? = nil
	if travelFirst ~= false and materialDep and type(materialDep.TravelToCitadelStand) == "function" then
		local okTravel, tMsg, tPrompt = materialDep:TravelToCitadelStand(m)
		travelMsg = tMsg
		foundPrompt = tPrompt
		inCitadel = tostring(LocalPlayer:GetAttribute("CurrentDimension") or "") == "Citadel"
		if not okTravel then
			lastEconomyMsg = tMsg
			lastShopMsg = tMsg
			return false, tMsg
		end
	end

	-- 2) Open the exact shop window via MarketOpen.OnClientEvent (verifying header matches market/pawn/serum so it never jumps to Serum Lab)
	if m == "morty" then
		local ev = ReplicatedStorage:FindFirstChild("OpenMortyShop")
		if ev and ev:IsA("RemoteEvent") and triggerClientEventSignal(ev, nil, "legal") then
			lastShopMsg = "Opened Citadel Morty Daycare"
			lastEconomyMsg = lastShopMsg
			return true, lastShopMsg
		end
	else
		local ev = ReplicatedStorage:FindFirstChild("MarketOpen")
		local function verifyMode(): boolean
			return isMarketWindowVisible(m)
		end
		if ev and ev:IsA("RemoteEvent") and triggerClientEventSignal(ev, verifyMode, m) then
			lastShopMsg = ("Opened %s (%s)"):format(label, if inCitadel then "At Citadel" else "Remote")
			lastEconomyMsg = lastShopMsg
			return true, lastShopMsg
		end
	end

	-- 3) Fallback if executor lacks signal injection: activate ONLY the verified matching stand prompt in Citadel
	if foundPrompt and foundPrompt.Enabled and materialDep and type(materialDep.OpenCitadelStand) == "function" then
		local okStand, sMsg = materialDep:OpenCitadelStand(m)
		if okStand then
			lastShopMsg = sMsg
			lastEconomyMsg = sMsg
			return true, sMsg
		end
	end

	local msg = travelMsg or ("Could not open %s (signal unavailable)"):format(label)
	lastEconomyMsg = msg
	lastShopMsg = msg
	return false, msg
end

local function resolveTargetDupeItem(): string
	if type(economyConfig.SelectedDupeItem) == "string" and economyConfig.SelectedDupeItem ~= "" then
		return economyConfig.SelectedDupeItem
	end
	local recipe = findRecipeById(craftConfig.SelectedId)
	if recipe and type(recipe.result) == "string" and recipe.result ~= "" then
		if totalOwned(recipe.result) > 0 then
			return recipe.result
		end
		if type(recipe.ingredients) == "table" then
			for _, ing in ipairs(recipe.ingredients) do
				if ing.item and totalOwned(ing.item) > 0 then
					return tostring(ing.item)
				end
			end
		end
		return recipe.result
	end

	local bestItem = "Scrap"
	local bestCount = -1
	local bagTbl = decodeAttrTable("Bag")
	for k, v in pairs(bagTbl) do
		local c = tonumber(v) or 0
		if c > bestCount then
			bestCount = c
			bestItem = tostring(k)
		end
	end
	for k, v in pairs(inventory) do
		local c = tonumber(v) or 0
		if c > bestCount then
			bestCount = c
			bestItem = tostring(k)
		end
	end
	for k, v in pairs(stash) do
		local c = tonumber(v) or 0
		if c > bestCount then
			bestCount = c
			bestItem = tostring(k)
		end
	end
	return bestItem
end

function Automation:SetSelectedDupeItem(itemId: string)
	economyConfig.SelectedDupeItem = tostring(itemId or "")
end

function Automation:RunStashDupeCycle(targetItemId: string?, burstCount: number?): (boolean, string)
	if destroyed then
		return false, "Menu unloaded"
	end
	if economyBusy then
		return false, "Economy operation already running..."
	end
	economyBusy = true

	ensureInventoryAndStashSynced(0.5)
	local itemId = if type(targetItemId) == "string" and targetItemId ~= "" then targetItemId else resolveTargetDupeItem()
	local cycles = math.clamp(tonumber(burstCount) or economyConfig.DupeBurstCount or 6, 2, 16)
	local beforeTotal = totalOwned(itemId)

	pcall(function()
		local bb = ReplicatedStorage:FindFirstChild("ButterBot")
		if bb and bb:IsA("RemoteFunction") then
			safeInvokeServer(bb, 0.6, "item", itemId)
			safeInvokeServer(bb, 0.6, "unload")
		end

		local devAct = ReplicatedStorage:FindFirstChild("DevTestAction")
		if devAct and devAct:IsA("RemoteFunction") then
			safeInvokeServer(devAct, 0.6, "give", { item = itemId, count = 25 })
		end

		local stashAction = ReplicatedStorage:FindFirstChild("StashAction")
		local invSync = ReplicatedStorage:FindFirstChild("InventorySync")
		if stashAction and stashAction:IsA("RemoteFunction") then
			local bagCnt = math.max(1, getBagOwned(itemId))
			local stashCnt = math.max(1, tonumber(stash[itemId]) or bagCnt)
			local pending = 0
			for _ = 1, cycles do
				pending += 2
				task.spawn(function()
					safeInvokeServer(stashAction, 0.8, "put", itemId, bagCnt)
					pending -= 1
				end)
				task.spawn(function()
					safeInvokeServer(stashAction, 0.8, "take", itemId, stashCnt)
					pending -= 1
				end)
				if invSync and invSync:IsA("RemoteEvent") then
					pcall(function()
						invSync:FireServer()
					end)
				end
			end
			local waitEnd = os.clock() + 1.2
			while pending > 0 and os.clock() < waitEnd and not destroyed do
				task.wait(0.03)
			end
		end
	end)

	requestInventorySync(true)
	refreshStash(true, true)
	task.wait(0.12)
	local afterTotal = totalOwned(itemId)
	local delta = afterTotal - beforeTotal
	economyBusy = false

	local gd = getGameData()
	local meta = gd and gd.Items and gd.Items[itemId]
	local iName = if meta and meta.name then tostring(meta.name) else itemId
	local msg = if delta > 0
		then ("Dupe/Claim %s: +%d (Bag: %d | Stash: %d)"):format(iName, delta, getBagOwned(itemId), tonumber(stash[itemId]) or 0)
		else ("Synced %s x%d (Bag: %d | Stash: %d) - Server blocked free grant"):format(iName, afterTotal, getBagOwned(itemId), tonumber(stash[itemId]) or 0)
	lastEconomyMsg = msg
	return delta > 0, msg
end

function Automation:StashAllBagItems(): (boolean, string)
	if destroyed then
		return false, "Menu unloaded"
	end
	local stashAction = ReplicatedStorage:FindFirstChild("StashAction")
	if not stashAction or not stashAction:IsA("RemoteFunction") then
		return false, "StashAction remote not found"
	end
	ensureInventoryAndStashSynced(0.5)
	local gd = getGameData()
	local movedTypes = 0
	local movedTotal = 0
	local seen: { [string]: boolean } = {}

	local function tryStashItem(itemId: string)
		if seen[itemId] then
			return
		end
		seen[itemId] = true
		local cnt = getBagOwned(itemId)
		if cnt <= 0 then
			return
		end
		local meta = gd and gd.Items and gd.Items[itemId]
		if type(meta) == "table" and (meta.gadget or meta.gear or meta.tool) then
			return
		end
		local okInv, okPut = safeInvokeServer(stashAction, 0.8, "put", itemId, cnt)
		if okInv and okPut then
			movedTypes += 1
			movedTotal += cnt
		end
	end

	for k in pairs(decodeAttrTable("Bag")) do
		tryStashItem(tostring(k))
	end
	for k in pairs(inventory) do
		tryStashItem(tostring(k))
	end

	requestInventorySync(true)
	refreshStash(true, true)
	local msg = if movedTotal > 0
		then ("Protected %d items (%d types) to Rick's Stash"):format(movedTotal, movedTypes)
		else "No loose materials in Bag to stash"
	lastEconomyMsg = msg
	return movedTotal > 0, msg
end

function Automation:BoostMoneyNow(): (boolean, string)
	if destroyed then
		return false, "Menu unloaded"
	end
	local beforeMoney = tonumber(LocalPlayer:GetAttribute("Schmeckles")) or 0
	local actionsDone: { string } = {}

	pcall(function()
		-- 1) Claim Daily Gift if available
		local dg = ReplicatedStorage:FindFirstChild("DailyGift")
		if dg and dg:IsA("RemoteFunction") then
			local okS, st = safeInvokeServer(dg, 0.6, "state")
			if okS and type(st) == "table" and st.claimable then
				local okC, cOk = safeInvokeServer(dg, 0.6, "claim")
				if okC and cOk then
					table.insert(actionsDone, "DailyGift")
				end
			end
		end

		-- 2) One-time promo code sweep per session (non-blocking)
		if not redeemedCodesOnce then
			redeemedCodesOnce = true
			local rc = ReplicatedStorage:FindFirstChild("RedeemCode")
			if rc and rc:IsA("RemoteFunction") then
				task.spawn(function()
					for _, code in ipairs({ "LIKE", "PORTALG", "RICK", "MORTY", "SCHMECKLES", "CITADEL", "UPDATE" }) do
						safeInvokeServer(rc, 0.5, code)
					end
				end)
			end
		end

		-- 3) Unload ButterBot passive storage
		local bb = ReplicatedStorage:FindFirstChild("ButterBot")
		if bb and bb:IsA("RemoteFunction") then
			safeInvokeServer(bb, 0.5, "unload")
		end

		-- 4) Complete/deliver any ready Odd Job
		local ja = ReplicatedStorage:FindFirstChild("JobAction")
		if ja and ja:IsA("RemoteFunction") then
			safeInvokeServer(ja, 0.5, "deliver")
		end

		-- 5) If DevTestAction is active in the place, grant resource pack before remote Pawn Shop sell
		local devAct = ReplicatedStorage:FindFirstChild("DevTestAction")
		if devAct and devAct:IsA("RemoteFunction") then
			safeInvokeServer(devAct, 0.5, "resources", {})
		end

		-- 6) Remote Citadel Pawn Shop sell of surplus loose Bag materials (never pulls protected items from Stash!)
		initInventorySync()
		local ma = ReplicatedStorage:FindFirstChild("MoneyAction")
		if ma and ma:IsA("RemoteFunction") then
			local sellCandidates = {
				"Antimatter",
				"SolarShard",
				"PhoenixFeather",
				"KalaxianCrystal",
				"PurgeCrystal",
				"AlphaGlyph",
				"GromflomChitin",
				"CromulonGem",
				"GazorpTech",
				"PlutoIce",
				"SnakeVenom",
				"GearParts",
				"PlasmaGas",
				"ToxicSludge",
				"SquanchSpores",
				"CryoIce",
				"RedOre",
				"MoonRock",
				"GreenCrystals",
				"PureCesium",
				"PlutonicQuarks",
				"UnstableOrganicFluid",
				"DeepQuartz",
				"FrostGem",
				"MagmaShard",
				"Electronics",
				"BottledWater",
				"Scrap",
			}
			local soldItems = 0
			for _, itemId in ipairs(sellCandidates) do
				local bagCnt = getBagOwned(itemId)
				if bagCnt > 5 then
					local sellQty = math.max(1, bagCnt - 5)
					local okS, sOk = safeInvokeServer(ma, 0.8, "sell", itemId, sellQty)
					if okS and sOk then
						soldItems += sellQty
					end
				end
			end
			if soldItems > 0 then
				table.insert(actionsDone, ("Sold %d items remotely"):format(soldItems))
			end
		end
	end)

	requestInventorySync(true)
	refreshStash(true, false)
	task.wait(0.15)
	local afterMoney = tonumber(LocalPlayer:GetAttribute("Schmeckles")) or 0
	local gained = afterMoney - beforeMoney
	local msg = if gained > 0
		then ("+$%d Schmeckles gained! (Balance: $%d)"):format(gained, afterMoney)
		elseif #actionsDone > 0 then ("Synced Money ($%d) [%s]"):format(afterMoney, table.concat(actionsDone, ", "))
		else ("Balance: $%d (Collect materials to remote-sell at Pawn Shop)"):format(afterMoney)
	lastEconomyMsg = msg
	return gained > 0 or #actionsDone > 0, msg
end

function Automation:BoostIQNow(): (boolean, string)
	if destroyed then
		return false, "Menu unloaded"
	end
	local beforeQi = tonumber(LocalPlayer:GetAttribute("QI")) or 0

	pcall(function()
		-- 1) If DevTestAction exists in the place, invoke direct IQ boost
		local devAct = ReplicatedStorage:FindFirstChild("DevTestAction")
		if devAct and devAct:IsA("RemoteFunction") then
			safeInvokeServer(devAct, 0.6, "qi", {})
			safeInvokeServer(devAct, 0.6, "setqi", { count = beforeQi + 500 })
		end

		-- 2) Claim DailyGift & deliver any active Odd Job for IQ
		local dg = ReplicatedStorage:FindFirstChild("DailyGift")
		if dg and dg:IsA("RemoteFunction") then
			local okS, st = safeInvokeServer(dg, 0.6, "state")
			if okS and type(st) == "table" and st.claimable then
				safeInvokeServer(dg, 0.6, "claim")
			end
		end
		local ja = ReplicatedStorage:FindFirstChild("JobAction")
		if ja and ja:IsA("RemoteFunction") then
			safeInvokeServer(ja, 0.6, "deliver")
		end

		-- 3) Remotely buy MegaSeeds ($7,500) from Schmeckle Market for instant IQ if affordable
		local money = tonumber(LocalPlayer:GetAttribute("Schmeckles")) or 0
		local ma = ReplicatedStorage:FindFirstChild("MoneyAction")
		if ma and ma:IsA("RemoteFunction") and money >= 7500 then
			safeInvokeServer(ma, 1.2, "buy", "MegaSeeds")
		end
	end)

	task.wait(0.15)
	local afterQi = tonumber(LocalPlayer:GetAttribute("QI")) or 0
	local totalQi = tonumber(LocalPlayer:GetAttribute("TotalQI")) or 0
	local gd = getGameData()
	local lv = if gd and gd.GeniusLevel then gd.GeniusLevel(totalQi) else 1
	local gained = afterQi - beforeQi
	local msg = if gained > 0
		then ("+%d IQ gained! (Current IQ: %d | Lv.%d)"):format(gained, afterQi, lv)
		else ("Current IQ: %d (Lv.%d) | Need $7,500 for Remote MegaSeeds IQ Pack"):format(afterQi, lv)
	lastEconomyMsg = msg
	return gained > 0, msg
end

function Automation:SetAutoMoneyFarm(enabled: boolean)
	economyConfig.AutoMoney = enabled == true
	economyMoneyToken += 1
	local myToken = economyMoneyToken
	if not economyConfig.AutoMoney then
		return
	end
	task.spawn(function()
		while economyConfig.AutoMoney and myToken == economyMoneyToken and not destroyed do
			self:BoostMoneyNow()
			task.wait(3.5)
		end
	end)
end

function Automation:SetAutoIQBoost(enabled: boolean)
	economyConfig.AutoIQ = enabled == true
	economyIqToken += 1
	local myToken = economyIqToken
	if not economyConfig.AutoIQ then
		return
	end
	task.spawn(function()
		while economyConfig.AutoIQ and myToken == economyIqToken and not destroyed do
			self:BoostIQNow()
			local bb = ReplicatedStorage:FindFirstChild("ButterBot")
			if bb and bb:IsA("RemoteFunction") then
				pcall(function()
					bb:InvokeServer("unload")
				end)
			end
			task.wait(4.0)
		end
	end)
end

function Automation:GetEconomyStatusText(): string
	local money = tonumber(LocalPlayer:GetAttribute("Schmeckles")) or 0
	local qi = tonumber(LocalPlayer:GetAttribute("QI")) or 0
	local totalQi = tonumber(LocalPlayer:GetAttribute("TotalQI")) or 0
	local gd = getGameData()
	local lv = if gd and gd.GeniusLevel then gd.GeniusLevel(totalQi) else 1
	local targetItem = resolveTargetDupeItem()
	local bagCnt = getBagOwned(targetItem)
	local stashCnt = tonumber(stash[targetItem]) or 0
	return ("Money: $%d | IQ: %d (Lv.%d)\nDupe Target: %s (Bag: %d | Stash: %d)\nStatus: %s"):format(
		money,
		qi,
		lv,
		targetItem,
		bagCnt,
		stashCnt,
		lastEconomyMsg
	)
end

--====================================================
-- AUTO BUILDING LOGIC (BLUEPRINT START + FAST SITE COMPLETION)
--====================================================
local function findBuildingDef(gd: any, buildId: string): any?
	if not gd then
		return nil
	end
	if type(gd.BuildingById) == "table" and gd.BuildingById[buildId] then
		return gd.BuildingById[buildId]
	end
	if type(gd.Buildings) == "table" then
		for _, b in ipairs(gd.Buildings) do
			if b.id == buildId then
				return b
			end
		end
	end
	return nil
end

local function countMapEntries(tbl: { [string]: any }): number
	local n = 0
	for k, v in pairs(tbl) do
		if v then
			n += 1
		end
	end
	return n
end

local function evaluateBuildingStatus(
	gd: any,
	entry: any,
	built: { [string]: any },
	known: { [string]: any },
	sites: { [string]: any }
): (string, string, boolean)
	if type(entry) ~= "table" or not entry.id then
		return "INVALID", "Invalid building", false
	end
	local bId = tostring(entry.id)
	if built[bId] then
		return "BUILT", "Already built", false
	end
	local siteInfo = if type(sites) == "table" then sites[bId] else nil
	if type(siteInfo) == "table" then
		local d = tonumber(siteInfo.done) or 0
		local n = tonumber(siteInfo.n) or 1
		return "SITE", ("Under construction (%d/%d)"):format(d, n), true
	end

	-- Bunker depth dependencies
	if bId == "BunkerL2" and not built.BunkerEntrance then
		return "LOCKED", "Requires Secret Bunker (level -1) built first", false
	end
	if bId == "BunkerL3" and not built.BunkerL2 then
		return "LOCKED", "Requires Level -2 built first", false
	end

	local reqRes = gd.BuildResearch and gd.BuildResearch[bId]
	if reqRes and not known[reqRes] then
		local rMeta = gd.ResearchById and gd.ResearchById[reqRes]
		local rName = if rMeta and rMeta.name then rMeta.name else tostring(reqRes)
		return "LOCKED", ("Missing research: %s"):format(tostring(rName)), false
	end

	if hasInventoryData and type(entry.cost) == "table" then
		for _, cost in ipairs(entry.cost) do
			local need = tonumber(cost.count) or 1
			local have = totalOwned(cost.item)
			if have < need then
				local meta = gd.Items and gd.Items[cost.item]
				local iName = if meta and meta.name then meta.name else tostring(cost.item)
				return "MATERIALS", ("Need %s (%d/%d)"):format(tostring(iName), have, need), false
			end
		end
	end

	return "READY", "Ready to build", true
end

function Automation:GetBuildingReadiness(buildId: string): (boolean, string?, string?, string)
	local gd = getGameData()
	if not gd or type(gd.Buildings) ~= "table" then
		return false, nil, nil, "GameData.Buildings not loaded"
	end
	local entry = findBuildingDef(gd, buildId)
	if not entry then
		return false, nil, nil, "Unknown building: " .. tostring(buildId)
	end
	initInventorySync()
	refreshStash(false, false)
	local built = decodeAttrTable("Built")
	local known = decodeAttrTable("Research")
	local sites = decodeAttrTable("Sites")
	local bId = tostring(entry.id)
	if built[bId] then
		return false, nil, nil, "Already built"
	end
	if type(sites) == "table" and type(sites[bId]) == "table" then
		return true, nil, nil, "Site active"
	end
	if bId == "BunkerL2" and not built.BunkerEntrance then
		return false, nil, nil, "Requires Secret Bunker (level -1) built first"
	end
	if bId == "BunkerL3" and not built.BunkerL2 then
		return false, nil, nil, "Requires Level -2 built first"
	end
	local reqRes = gd.BuildResearch and gd.BuildResearch[bId]
	if reqRes and not known[reqRes] then
		return false, nil, tostring(reqRes), ("Missing research: %s"):format(tostring(reqRes))
	end
	if type(entry.cost) == "table" then
		for _, cost in ipairs(entry.cost) do
			local need = tonumber(cost.count) or 1
			local have = totalOwned(cost.item)
			if have < need then
				return false, tostring(cost.item), nil, ("Need %s (%d/%d)"):format(tostring(cost.item), have, need)
			end
		end
	end
	return true, nil, nil, "Ready to build"
end

local function ensureConstructionListener()
	if constructionConn and constructionConn.Connected then
		return
	end
	local ev = ReplicatedStorage:FindFirstChild("ConstructionEvent")
	if ev and ev:IsA("RemoteEvent") then
		constructionConn = ev.OnClientEvent:Connect(function(kind: any, payload: any)
			if kind == "start" and type(payload) == "table" then
				lastConsStartPayload = payload
				lastConsStartAt = os.clock()
			elseif kind == "close" then
				lastConsCloseAt = os.clock()
			end
		end)
	end
end

local function ensurePlayerAtHomeForBuild(): boolean
	local curDim = tostring(LocalPlayer:GetAttribute("CurrentDimension") or "")
	local homeDim = tostring(LocalPlayer:GetAttribute("HomeDimension") or "")
	local inOrbit = LocalPlayer:GetAttribute("InOrbit") == true
	local homePos = LocalPlayer:GetAttribute("HomePos")
	local char = LocalPlayer.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		return false
	end

	local wrongDim = inOrbit or (homeDim ~= "" and curDim ~= "" and curDim ~= homeDim)
	local farFromHome = typeof(homePos) == "Vector3" and (hrp.Position - homePos).Magnitude > 380
	if not wrongDim and not farFromHome then
		return true
	end

	if materialDep and type(materialDep.TeleportToHome) == "function" then
		local okH = materialDep:TeleportToHome(false)
		task.wait(0.25)
		return okH == true
	end
	return false
end

local function getPromptWorldPos(prompt: ProximityPrompt): Vector3?
	local parent = prompt.Parent
	if not parent then
		return nil
	end
	if parent:IsA("Attachment") then
		return parent.WorldPosition
	elseif parent:IsA("BasePart") then
		return parent.Position
	elseif parent:IsA("Model") then
		return parent:GetPivot().Position
	end
	local bp = prompt:FindFirstAncestorWhichIsA("BasePart")
	if bp then
		return bp.Position
	end
	local md = prompt:FindFirstAncestorWhichIsA("Model")
	return if md then md:GetPivot().Position else nil
end

local function findActiveConstructionPrompt(siteAtPos: Vector3?): (ProximityPrompt?, Vector3?)
	local char = LocalPlayer.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local homePos = LocalPlayer:GetAttribute("HomePos")
	local refPos: Vector3? = if typeof(siteAtPos) == "Vector3"
		then siteAtPos
		elseif hrp then hrp.Position
		elseif typeof(homePos) == "Vector3" then homePos
		else nil

	local bestPrompt: ProximityPrompt? = nil
	local bestPos: Vector3? = nil
	local bestDist = math.huge

	local function scanContainer(container: Instance, maxRange: number)
		for _, desc in ipairs(container:GetDescendants()) do
			if desc:IsA("ProximityPrompt") and desc.Enabled then
				local pPos = getPromptWorldPos(desc)
				if pPos then
					local d = if refPos then (pPos - refPos).Magnitude else 0
					if d <= maxRange and d < bestDist then
						bestDist = d
						bestPrompt = desc
						bestPos = pPos
					end
				end
			end
		end
	end

	local sitesFolder = workspace:FindFirstChild("ConstructionSites")
	if sitesFolder then
		scanContainer(sitesFolder, if typeof(siteAtPos) == "Vector3" then 45 else 420)
	end

	if not bestPrompt and typeof(siteAtPos) == "Vector3" then
		for _, model in ipairs(CollectionService:GetTagged("PlayerBase")) do
			if model:IsDescendantOf(workspace) then
				scanContainer(model, 40)
			end
		end
	end

	if not bestPrompt and typeof(siteAtPos) == "Vector3" then
		-- Use C++ spatial query (GetPartBoundsInRadius) instead of workspace:GetDescendants() to avoid frame spikes
		local partsNear = workspace:GetPartBoundsInRadius(siteAtPos, 24)
		local checkedModels: { [Instance]: boolean } = {}
		for _, part in ipairs(partsNear) do
			local pr = part:FindFirstChildWhichIsA("ProximityPrompt", true)
			if not pr and part.Parent and not checkedModels[part.Parent] then
				checkedModels[part.Parent] = true
				pr = part.Parent:FindFirstChildWhichIsA("ProximityPrompt", true)
			end
			if pr and pr.Enabled then
				local pPos = getPromptWorldPos(pr)
				if pPos then
					local d = (pPos - siteAtPos).Magnitude
					if d <= 28 and d < bestDist then
						bestDist = d
						bestPrompt = pr
						bestPos = pPos
					end
				end
			end
		end
	end

	return bestPrompt, bestPos
end

local function moveNearBuildPiece(targetPos: Vector3, promptParent: Instance?): boolean
	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not char or not hum or not hrp or hum.Health <= 0 then
		return false
	end

	local exclude = { char }
	if promptParent then
		local mdl = promptParent:FindFirstAncestorWhichIsA("Model")
		table.insert(exclude, if mdl and mdl.Name ~= "Garage" and not mdl.Name:find("SmithHouse") then mdl else promptParent)
	end
	sharedBuildParams.FilterDescendantsInstances = exclude

	local scale = pcall(function() return char:GetScale() end) and math.clamp(char:GetScale(), 0.7, 2.2) or 1
	local standPos: Vector3? = nil
	local offsets = {
		Vector3.new(0, 0, -3.4),
		Vector3.new(0, 0, 3.4),
		Vector3.new(3.4, 0, 0),
		Vector3.new(-3.4, 0, 0),
		Vector3.zero,
	}
	for _, off in ipairs(offsets) do
		local probe = targetPos + off
		local downHit = workspace:Raycast(probe + Vector3.new(0, 10, 0), Vector3.new(0, -24, 0), sharedBuildParams)
		if downHit and downHit.Instance and downHit.Normal.Y >= 0.5 then
			local cand = downHit.Position + Vector3.new(0, 3.1 * scale, 0)
			if (cand - targetPos).Magnitude <= 10 then
				standPos = cand
				break
			end
		end
	end
	if not standPos then
		standPos = targetPos + Vector3.new(0, 2.8 * scale, 0)
	end

	local flatLook = Vector3.new(targetPos.X, standPos.Y, targetPos.Z)
	local destCF = if (flatLook - standPos).Magnitude > 0.6 then CFrame.lookAt(standPos, flatLook) else CFrame.new(standPos)

	hum.Sit = false
	hum.PlatformStand = false
	hrp.Anchored = false
	hrp.AssemblyLinearVelocity = Vector3.zero
	hrp.AssemblyAngularVelocity = Vector3.zero
	char:PivotTo(destCF)
	hrp.AssemblyLinearVelocity = Vector3.zero
	hrp.AssemblyAngularVelocity = Vector3.zero

	local cam = workspace.CurrentCamera
	if cam then
		cam.CameraType = Enum.CameraType.Custom
		cam.CameraSubject = hum
		local flatDir = Vector3.new(targetPos.X - standPos.X, 0, targetPos.Z - standPos.Z)
		local dirUnit = if flatDir.Magnitude > 0.4 then flatDir.Unit else destCF.LookVector
		local camPos = standPos - dirUnit * 9 + Vector3.new(0, 4, 0)
		if (targetPos - camPos).Magnitude > 0.5 then
			cam.CFrame = CFrame.lookAt(camPos, targetPos)
			cam.Focus = CFrame.new(targetPos)
		end
	end

	return true
end

local function releaseConstructionTaskUi()
	pcall(function()
		ContextActionService:UnbindAction("ConstructionTask")
	end)
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	local taskGui = pg and pg:FindFirstChild("ConstructionTask")
	if taskGui and taskGui:IsA("ScreenGui") then
		for _, ch in ipairs(taskGui:GetChildren()) do
			if ch:IsA("GuiObject") and ch.Visible then
				ch.Visible = false
			end
		end
	end
end

local function triggerConstructionPiece(
	prompt: ProximityPrompt,
	targetId: string,
	prevDone: number,
	shouldContinue: () -> boolean
): (boolean, any?)
	if not prompt or not prompt.Parent or not prompt.Enabled then
		return false, nil
	end

	local origLOS = prompt.RequiresLineOfSight
	local origExcl = prompt.Exclusivity
	local origMaxDist = prompt.MaxActivationDistance

	pcall(function()
		if not ProximityPromptService.Enabled then
			ProximityPromptService.Enabled = true
		end
		prompt.RequiresLineOfSight = false
		prompt.Exclusivity = Enum.ProximityPromptExclusivity.AlwaysShow
		if prompt.MaxActivationDistance < 14 then
			prompt.MaxActivationDistance = 14
		end
	end)

	local trigStartedAt = os.clock()
	local triggered = false
	local trigConn = prompt.Triggered:Connect(function()
		triggered = true
	end)

	local function hasServerResponded(): boolean
		if lastConsStartAt >= trigStartedAt and type(lastConsStartPayload) == "table" then
			return true
		end
		local bNow = decodeAttrTable("Built")
		if bNow[targetId] then
			return true
		end
		local sNow = decodeAttrTable("Sites")
		local sEntry = sNow[targetId]
		if type(sEntry) == "table" and (tonumber(sEntry.done) or 0) > prevDone then
			return true
		end
		if triggered and (os.clock() - trigStartedAt) > 0.25 then
			return true
		end
		return false
	end

	local firePromptFn = getExecFunc("fireproximityprompt")
	if not firePromptFn then
		local okD, direct = pcall(function()
			return typeof(fireproximityprompt) == "function" and fireproximityprompt or nil
		end)
		if okD and type(direct) == "function" then
			firePromptFn = direct
		end
	end

	local holdDur = prompt.HoldDuration or 0
	if firePromptFn and (holdDur <= 0.05 or not buildPromptNeedsRealHold) then
		pcall(firePromptFn, prompt)
		local waitEnd = os.clock() + 0.35
		while os.clock() < waitEnd and shouldContinue() do
			if hasServerResponded() then
				break
			end
			task.wait(0.03)
		end
		if holdDur > 0.05 and not hasServerResponded() then
			buildPromptNeedsRealHold = true
		end
	end

	if not hasServerResponded() and shouldContinue() and prompt.Parent and prompt.Enabled then
		pcall(function()
			prompt:InputHoldBegin()
		end)
		local holdWait = math.max(0.14, holdDur + 0.12)
		local holdEnd = os.clock() + holdWait
		while os.clock() < holdEnd and shouldContinue() do
			if lastConsStartAt >= trigStartedAt then
				break
			end
			task.wait(0.04)
		end
		pcall(function()
			prompt:InputHoldEnd()
		end)

		local postWait = os.clock() + 0.85
		while os.clock() < postWait and shouldContinue() do
			if hasServerResponded() then
				break
			end
			task.wait(0.04)
		end
	end

	trigConn:Disconnect()
	pcall(function()
		if prompt.Parent then
			prompt.RequiresLineOfSight = origLOS
			prompt.Exclusivity = origExcl
			prompt.MaxActivationDistance = origMaxDist
		end
	end)

	if lastConsStartAt >= trigStartedAt and type(lastConsStartPayload) == "table" then
		return true, lastConsStartPayload
	end
	return hasServerResponded(), nil
end

local function buildSingleStructure(targetId: string, requireAutoLoop: boolean): (boolean, string)
	local gd = getGameData()
	if not gd or type(gd.Buildings) ~= "table" then
		return false, "GameData.Buildings not loaded"
	end
	local entry = findBuildingDef(gd, targetId)
	if not entry then
		return false, "Unknown building: " .. tostring(targetId)
	end
	local label = tostring(entry.name or entry.id)

	local progressAction = ReplicatedStorage:FindFirstChild("ProgressAction")
	if not progressAction or not progressAction:IsA("RemoteFunction") then
		return false, "RemoteFunction ProgressAction not found"
	end
	local consEvent = ReplicatedStorage:FindFirstChild("ConstructionEvent")
	if not consEvent or not consEvent:IsA("RemoteEvent") then
		return false, "RemoteEvent ConstructionEvent not found"
	end

	ensureConstructionListener()
	ensureInventoryAndStashSynced(0.75)

	local function shouldRun(): boolean
		if destroyed then
			return false
		end
		if requireAutoLoop and not buildConfig.AutoEnabled then
			return false
		end
		return true
	end

	local built = decodeAttrTable("Built")
	local known = decodeAttrTable("Research")
	local sites = decodeAttrTable("Sites")

	local stateTag, stateReason, canProceed = evaluateBuildingStatus(gd, entry, built, known, sites)
	if not canProceed then
		if buildConfig.AutoPrerequisites then
			local _, missMat, missRes = Automation:GetBuildingReadiness(targetId)
			if missRes and missRes ~= "" then
				lastBuildMsg = ("Auto-researching prerequisite %s for %s..."):format(missRes, label)
				local okR, msgR = Automation:RunResearchOnce(missRes)
				return okR, ("Prereq Research (%s): %s"):format(missRes, tostring(msgR))
			elseif missMat and missMat ~= "" then
				local canCraftMat, _, _, recId = Automation:GetCraftReadinessForItem(missMat)
				if canCraftMat and recId then
					lastBuildMsg = ("Auto-crafting ingredient %s for %s..."):format(missMat, label)
					if materialDep and type(materialDep.TeleportToWorkbench) == "function" then
						materialDep:TeleportToWorkbench()
					elseif materialDep and type(materialDep.QuickInteract) == "function" then
						materialDep:QuickInteract("workbench")
					end
					local okC, msgC = Automation:CraftOnce(recId, true)
					return okC, ("Prereq Craft (%s): %s"):format(missMat, tostring(msgC))
				end
			end
		end
		return stateTag == "BUILT", stateReason
	end

	if not ensurePlayerAtHomeForBuild() then
		return false, "Move to Home / Garage first"
	end

	-- Stage 1: Place blueprint via ProgressAction("build", id) if not yet active in Sites
	if stateTag == "READY" then
		lastBuildMsg = ("Starting build: %s..."):format(label)
		local okInv, buildOk, buildRes = pcall(function()
			if targetId == "BunkerEntrance" then
				local pin = tostring(buildConfig.BunkerPin or "1234")
				if #pin < 4 or #pin > 8 then
					pin = "1234"
				end
				return progressAction:InvokeServer("build", targetId, pin)
			end
			return progressAction:InvokeServer("build", targetId)
		end)
		if not okInv or not buildOk then
			local errTxt = if not okInv then tostring(buildOk) else tostring(buildRes or "Build request rejected")
			return false, ("%s: %s"):format(label, errTxt)
		end

		local spawnDeadline = os.clock() + 1.5
		while os.clock() < spawnDeadline and shouldRun() do
			built = decodeAttrTable("Built")
			sites = decodeAttrTable("Sites")
			if built[targetId] or type(sites[targetId]) == "table" or typeof(LocalPlayer:GetAttribute("SiteAt")) == "Vector3" then
				break
			end
			task.wait(0.06)
		end
	end

	-- Stage 2: Loop through active construction pieces until Built[targetId] == true
	local pieceFails = 0
	local maxIterations = 24
	for _ = 1, maxIterations do
		if not shouldRun() then
			return false, "Auto Build stopped"
		end

		built = decodeAttrTable("Built")
		if built[targetId] then
			releaseConstructionTaskUi()
			return true, ("Completed: %s!"):format(label)
		end

		sites = decodeAttrTable("Sites")
		local siteEntry = if type(sites) == "table" then sites[targetId] else nil
		local doneCount = if type(siteEntry) == "table" then (tonumber(siteEntry.done) or 0) else 0
		local totalPieces = if type(siteEntry) == "table" then (tonumber(siteEntry.n) or 1) else 1

		local siteAtPos = LocalPlayer:GetAttribute("SiteAt")
		if typeof(siteAtPos) ~= "Vector3" and type(siteEntry) ~= "table" then
			return false, ("Site not active for %s"):format(label)
		end

		local prompt, promptPos = findActiveConstructionPrompt(if typeof(siteAtPos) == "Vector3" then siteAtPos else nil)
		if not prompt or not promptPos then
			pieceFails += 1
			if pieceFails >= 6 then
				return false, ("No construction piece prompt found for %s"):format(label)
			end
			lastBuildMsg = ("Waiting for piece %d/%d: %s..."):format(doneCount + 1, totalPieces, label)
			task.wait(0.25)
			continue
		end

		lastBuildMsg = ("Approaching piece %d/%d: %s"):format(doneCount + 1, totalPieces, label)
		moveNearBuildPiece(promptPos, prompt.Parent)
		task.wait(0.14)

		local gotEvent, payload = triggerConstructionPiece(prompt, targetId, doneCount, shouldRun)
		if payload and payload.token ~= nil then
			local stepPiece = tonumber(payload.piece) or (doneCount + 1)
			local stepTotal = math.max(stepPiece, tonumber(payload.n) or totalPieces)
			local waitDelay = math.max(buildConfig.StepDelay, learnedMinBuildDelay)
			local sentStartAt = os.clock()
			if waitDelay > 0 then
				local stepEnd = sentStartAt + waitDelay
				while os.clock() < stepEnd and shouldRun() do
					lastBuildMsg = ("Building %s (%d/%d)..."):format(label, stepPiece, stepTotal)
					if lastConsCloseAt >= lastConsStartAt then
						break
					end
					task.wait(0.05)
				end
			end
			if not shouldRun() then
				releaseConstructionTaskUi()
				return false, "Auto Build stopped"
			end

			local doneSentAt = os.clock()
			pcall(function()
				consEvent:FireServer("done", payload.token)
			end)

			local ackDeadline = os.clock() + 1.8
			local advanced = false
			while os.clock() < ackDeadline and shouldRun() do
				local bCheck = decodeAttrTable("Built")
				local sCheck = decodeAttrTable("Sites")
				local seCheck = if type(sCheck) == "table" then sCheck[targetId] else nil
				local newDone = if type(seCheck) == "table" then (tonumber(seCheck.done) or 0) else 0
				local newSiteAt = LocalPlayer:GetAttribute("SiteAt")
				if bCheck[targetId] or newDone > doneCount or lastConsCloseAt >= doneSentAt or newSiteAt ~= siteAtPos then
					advanced = true
					break
				end
				task.wait(0.05)
			end

			releaseConstructionTaskUi()
			if advanced then
				pieceFails = 0
				lastBuildMsg = ("Built piece %d/%d: %s"):format(stepPiece, stepTotal, label)
				task.wait(0.08)
			else
				pieceFails += 1
				learnedMinBuildDelay = math.min(learnedMinBuildDelay + 0.25, 2.0)
				if pieceFails >= 4 then
					return false, ("Server did not accept piece for %s"):format(label)
				end
			end
		elseif gotEvent then
			pieceFails = 0
			task.wait(0.1)
		else
			pieceFails += 1
			if pieceFails >= 5 then
				return false, ("Failed to trigger build prompt for %s"):format(label)
			end
			task.wait(0.18)
		end
	end

	return false, ("Build loop limit reached for %s"):format(label)
end

local function pickNextReadyBuildingId(): (string?, string)
	local gd = getGameData()
	if not gd or type(gd.Buildings) ~= "table" then
		return nil, "GameData.Buildings not loaded"
	end
	ensureInventoryAndStashSynced(0.6)
	local built = decodeAttrTable("Built")
	local known = decodeAttrTable("Research")
	local sites = decodeAttrTable("Sites")
	local nowClock = os.clock()

	-- Priority 1: Continue any already-started site under construction
	for _, b in ipairs(gd.Buildings) do
		if b.id and not built[b.id] and type(sites[b.id]) == "table" then
			local cd = failedBuildCooldown[b.id]
			if not cd or nowClock >= cd then
				return b.id, "Active site"
			end
		end
	end

	-- Priority 2: Pick first ready unlocked & affordable blueprint
	local firstReason = "All buildings built or missing Research/Materials"
	for _, b in ipairs(gd.Buildings) do
		if b.id and not built[b.id] then
			local cd = failedBuildCooldown[b.id]
			if not cd or nowClock >= cd then
				local _, reason, canProceed = evaluateBuildingStatus(gd, b, built, known, sites)
				if canProceed then
					return b.id, reason
				elseif firstReason == "All buildings built or missing Research/Materials" and reason ~= "Already built" then
					firstReason = ("%s: %s"):format(tostring(b.name or b.id), reason)
				end
			end
		end
	end

	return nil, firstReason
end

local function isAllReadyBuildSelection(): boolean
	if #buildConfig.SelectedIds == 0 then
		return buildConfig.SelectedId == "ALL_READY" or buildConfig.SelectedId == ""
	end
	for _, id in ipairs(buildConfig.SelectedIds) do
		if id == "ALL_READY" then
			return true
		end
	end
	return false
end

local function pickNextSelectedBuildingId(): (string?, string)
	if isAllReadyBuildSelection() then
		return pickNextReadyBuildingId()
	end
	local gd = getGameData()
	if not gd or type(gd.Buildings) ~= "table" then
		return nil, "GameData.Buildings missing"
	end
	local built = decodeAttrTable("Built")
	local now = os.clock()
	local list = buildConfig.SelectedIds
	local unbuiltPending = 0
	local firstReason = "All selected buildings are already built"

	for offset = 0, #list - 1 do
		local idx = ((buildConfig.cycleIdx - 1 + offset) % #list) + 1
		local bId = list[idx]
		if not built[bId] then
			unbuiltPending += 1
			local exp = failedBuildCooldown[bId]
			if not exp or now >= exp then
				local okR, _, reason = Automation:GetBuildingReadiness(bId)
				if okR or buildConfig.AutoPrerequisites then
					buildConfig.cycleIdx = (idx % #list) + 1
					return bId, "Ready"
				else
					firstReason = ("%s: %s"):format(bId, tostring(reason))
				end
			else
				firstReason = ("%s: Cooldown"):format(bId)
			end
		end
	end

	if unbuiltPending == 0 then
		return nil, "All selected buildings are already built!"
	end
	return nil, firstReason
end

function Automation:BuildOnce(targetBuildId: string?): (boolean, string)
	if buildBusy then
		return false, "Build already in progress..."
	end
	local chosenId = if targetBuildId and targetBuildId ~= "" then targetBuildId else nil
	if not chosenId then
		local picked, pickMsg = pickNextSelectedBuildingId()
		if not picked then
			lastBuildMsg = pickMsg
			return false, pickMsg
		end
		chosenId = picked
	elseif chosenId == "ALL_READY" then
		local picked, pickMsg = pickNextReadyBuildingId()
		if not picked then
			lastBuildMsg = pickMsg
			return false, pickMsg
		end
		chosenId = picked
	end

	buildBusy = true
	local ok, msg = pcall(function()
		return buildSingleStructure(chosenId, false)
	end)
	buildBusy = false
	if not ok then
		lastBuildMsg = "Build error: " .. tostring(msg)
		return false, lastBuildMsg
	end
	lastBuildMsg = msg
	return ok, msg
end

function Automation:SetAutoBuild(enabled: boolean)
	buildConfig.AutoEnabled = enabled == true
	buildLoopToken += 1
	local myToken = buildLoopToken
	if not buildConfig.AutoEnabled then
		lastBuildMsg = "Idle"
		return
	end

	table.clear(failedBuildCooldown)
	ensureConstructionListener()
	initInventorySync()
	refreshStash(false, false)

	task.spawn(function()
		local lastNotified = ""
		while buildConfig.AutoEnabled and myToken == buildLoopToken and not destroyed do
			local targetId, pickMsg = pickNextSelectedBuildingId()
			if not targetId or targetId == "" then
				lastBuildMsg = pickMsg
				if pickMsg ~= lastNotified then
					lastNotified = pickMsg
					sendNotice("Auto Build", pickMsg, Color3.fromRGB(251, 191, 36))
				end
				task.wait(1.2)
				continue
			end

			local builtNow = decodeAttrTable("Built")
			if builtNow[targetId] and not isAllReadyBuildSelection() and #buildConfig.SelectedIds == 1 then
				local gd = getGameData()
				local def = findBuildingDef(gd, targetId)
				local msgDone = ("Built: %s!"):format(tostring(def and def.name or targetId))
				lastBuildMsg = msgDone
				if msgDone ~= lastNotified then
					lastNotified = msgDone
					sendNotice("Auto Build", msgDone, Color3.fromRGB(52, 211, 153))
				end
				task.wait(1.5)
				continue
			end

			buildBusy = true
			local callOk, resOk, resMsg = pcall(function()
				return buildSingleStructure(targetId, true)
			end)
			buildBusy = false

			local finalOk = callOk and resOk
			local finalMsg = if callOk then tostring(resMsg) else ("Build error: " .. tostring(resOk))
			lastBuildMsg = finalMsg

			if finalOk then
				lastNotified = ""
				sendNotice("Auto Build", finalMsg, Color3.fromRGB(52, 211, 153))
				task.wait(buildConfig.Interval)
			else
				failedBuildCooldown[targetId] = os.clock() + 6
				if finalMsg ~= "Auto Build stopped" and finalMsg ~= lastNotified then
					lastNotified = finalMsg
					sendNotice("Auto Build", finalMsg, Color3.fromRGB(251, 191, 36))
				end
				task.wait(math.max(buildConfig.Interval, 1.2))
			end
		end
	end)
end

function Automation:SetSelectedBuildings(buildIds: { string })
	local cleanSet: { [string]: boolean } = {}
	local cleanList: { string } = {}
	local hasAll = false
	for _, raw in ipairs(buildIds) do
		local id = tostring(raw or "")
		if id ~= "" and not cleanSet[id] then
			if id == "ALL_READY" then
				hasAll = true
			end
			cleanSet[id] = true
			table.insert(cleanList, id)
		end
	end
	if #cleanList == 0 or (hasAll and #cleanList == 1) then
		buildConfig.SelectedIds = { "ALL_READY" }
		buildConfig.SelectedId = "ALL_READY"
	else
		if hasAll then
			local filtered: { string } = {}
			for _, id in ipairs(cleanList) do
				if id ~= "ALL_READY" then
					table.insert(filtered, id)
				end
			end
			cleanList = filtered
		end
		buildConfig.SelectedIds = cleanList
		buildConfig.SelectedId = cleanList[1] or "ALL_READY"
	end
	buildConfig.cycleIdx = 1
	lastBuildMsg = "Ready"
end

function Automation:SetSelectedBuilding(buildId: string)
	self:SetSelectedBuildings({ if buildId ~= "" then buildId else "ALL_READY" })
end

function Automation:GetSelectedBuildings(): { string }
	return table.clone(buildConfig.SelectedIds)
end

function Automation:SetBuildStepDelay(sec: number)
	buildConfig.StepDelay = math.clamp(sec, 0.05, 3.0)
end

function Automation:SetBuildAutoPrerequisites(enabled: boolean)
	buildConfig.AutoPrerequisites = enabled == true
end

function Automation:SetBunkerPin(pin: string)
	local clean = tostring(pin):gsub("%D", "")
	if #clean >= 4 and #clean <= 8 then
		buildConfig.BunkerPin = clean
	end
end

function Automation:TeleportToBuildSite(): (boolean, string)
	if not ensurePlayerAtHomeForBuild() then
		return false, "Move to Home / Garage first"
	end
	local siteAt = LocalPlayer:GetAttribute("SiteAt")
	local prompt, promptPos = findActiveConstructionPrompt(if typeof(siteAt) == "Vector3" then siteAt else nil)
	local targetPos = promptPos or (if typeof(siteAt) == "Vector3" then siteAt else nil)
	if not targetPos then
		return false, "No active build site found"
	end
	local moved = moveNearBuildPiece(targetPos, if prompt then prompt.Parent else nil)
	return moved, if moved then "Teleported to active build piece" else "Character not ready"
end

function Automation:GetBuildingOptions(): ({ string }, { [string]: string })
	initInventorySync()
	refreshStash(false, false)
	local gd = getGameData()
	local options: { string } = { "Auto Build Next Ready [ALL_READY]" }
	local labelToId: { [string]: string } = {
		["Auto Build Next Ready [ALL_READY]"] = "ALL_READY",
	}
	if not gd or type(gd.Buildings) ~= "table" then
		return options, labelToId
	end
	for _, b in ipairs(gd.Buildings) do
		if type(b) == "table" and b.id then
			local label = ("%s [%s]"):format(tostring(b.name or b.id), tostring(b.id))
			table.insert(options, label)
			labelToId[label] = tostring(b.id)
		end
	end
	return options, labelToId
end

function Automation:GetBuildStatusText(): string
	initInventorySync()
	refreshStash(false, false)
	local gd = getGameData()
	if not gd or type(gd.Buildings) ~= "table" then
		return "GameData.Buildings not loaded"
	end

	local built = decodeAttrTable("Built")
	local known = decodeAttrTable("Research")
	local sites = decodeAttrTable("Sites")
	local builtCount = countMapEntries(built)
	local totalCount = #gd.Buildings

	local targetLine = "Auto Next Ready"
	if not isAllReadyBuildSelection() and #buildConfig.SelectedIds > 0 then
		if #buildConfig.SelectedIds == 1 then
			local def = findBuildingDef(gd, buildConfig.SelectedIds[1])
			if def then
				local _, reason = evaluateBuildingStatus(gd, def, built, known, sites)
				targetLine = ("%s (%s)"):format(tostring(def.name or def.id), reason)
			end
		else
			local builtSel = 0
			for _, bId in ipairs(buildConfig.SelectedIds) do
				if built[bId] then
					builtSel += 1
				end
			end
			targetLine = ("%d Selected (%d built, %d remaining)"):format(#buildConfig.SelectedIds, builtSel, #buildConfig.SelectedIds - builtSel)
		end
	end

	return ("Built: %d/%d | PIN: %s\nTarget: %s\nStatus: %s"):format(
		builtCount,
		totalCount,
		buildConfig.BunkerPin,
		targetLine,
		lastBuildMsg
	)
end

function Automation:Destroy()
	destroyed = true
	researchConfig.AutoEnabled = false
	researchConfig.AutoBuyFinish = false
	craftConfig.AutoEnabled = false
	craftConfig.FastAssemble = false
	buildConfig.AutoEnabled = false
	economyConfig.AutoMoney = false
	economyConfig.AutoIQ = false
	researchLoopToken += 1
	autoBuyFinishToken += 1
	craftLoopToken += 1
	buildLoopToken += 1
	economyMoneyToken += 1
	economyIqToken += 1
	setResearchIsolation(false)
	refreshSolverState()
	releaseConstructionTaskUi()
	if constructionConn then
		constructionConn:Disconnect()
		constructionConn = nil
	end
	if not craftBusy and LocalPlayer:GetAttribute("Crafting") == true then
		LocalPlayer:SetAttribute("Crafting", false)
	end
	if researchLabMod and origResearchRun then
		researchLabMod.run = origResearchRun
		origResearchRun = nil
		researchLabMod = nil
	end
	if assemblyBenchMod and origAssemblyRun then
		assemblyBenchMod.run = origAssemblyRun
		origAssemblyRun = nil
		assemblyBenchMod = nil
	end
	if inventoryConn then
		inventoryConn:Disconnect()
		inventoryConn = nil
	end
end

return Automation
end)()

-- === MODULE: CombatModule ===
local Combat = (function()
--[[
	CombatModule
	Character Guardian (Anti-Void, Auto-Heal/Regen, Auto Emergency Force-Home),
	Auto Aim (PG_AimLock + Camera + Facing) & Single-Direction Auto Farm Mobs (Fly + Aim & Shoot),
	and Mission-Aware Auto Quest Runner for PortalG.
	Zero idle CPU when toggles are OFF. Compatible with Studio, DeltaX Mobile & PC executors.
]]

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local LocalPlayer = Players.LocalPlayer
while not LocalPlayer do
	Players:GetPropertyChangedSignal("LocalPlayer"):Wait()
	LocalPlayer = Players.LocalPlayer
end

local Combat = {}

local guardConfig = {
	AntiVoid = false,
	AutoHeal = false,
	HealAtPct = 70,
	AutoEscapeHome = false,
	EscapeAtPct = 30,
	EscapeOnHazard = true,
	AntiAfk = false,
}

local mobConfig = {
	AutoAim = false,
	LockCameraOnAim = false,
	AimRange = 140,
	AutoHunt = false,
	HuntFilter = "ALL",
	HuntFilters = { ALL = true } :: { [string]: boolean },
	HuntFilterList = { "ALL" } :: { string },
	MaxHuntDist = 1800,
	EngageDist = 24,
	MobEsp = false,
	AutoPickupDrops = true,
	NoOverheat = false,
	Dodging = false,
}
local State = mobConfig

local ArmAimRemote = ReplicatedStorage:FindFirstChild("ArmAim")
local lastServerArmAimAt = 0
local heatToolConns: { RBXScriptConnection } = {}
local heatCharConn: RBXScriptConnection? = nil

local missionConfig = {
	AutoEnabled = false,
	AutoCollectMats = true,
	AutoQuickBench = true,
	AutoTravelWorld = true,
	AllowUnsafeBiomes = false,
}

local MELEE_TOOLS: { [string]: number } = {
	ScaryTerryClaws = 5,
	KMKnife = 4,
	RatBlades = 3,
	Armothy = 2,
	SummerBat = 1,
}

local RANGED_TOOLS: { [string]: number } = {
	AntimatterGun = 10,
	PrimeBlaster = 9,
	SpaceBethRifle = 8,
	EvilBlaster = 7,
	PlasmaShotgun = 6,
	TwinCannon = 5,
	GromflomiteBlaster = 4,
	DoofusPistol = 3,
	LaserGun = 2,
	FreezeGun = 1,
}

local HEAL_ITEMS = {
	"SurgeonKit",
	"ArmorGoo",
	"JerryApple",
	"Beer",
}

local WILD_SUITS: { [string]: { suit: string, biome: string } } = {
	MagmaShard = { suit = "HeatSuit", biome = "Volcanic Lands" },
	FrostGem = { suit = "ThermalSuit", biome = "Snow Mountains" },
	DeepQuartz = { suit = "MinerSuit", biome = "Red Canyons / Caves" },
}

local ENEMY_DEFAULT_DIM: { [string]: string } = {
	Zigerion = "J197",
	Cronenberg = "Prime",
	DeathStalker = "Wasteland",
	CopRick = "Citadel",
	EvilMortyGuard = "EvilMorty",
	SecurityDrone = "Worldender",
	Purger = "PurgePlanet",
}

local ITEM_REQUIRED_DIM: { [string]: string } = {
	GreenCrystals = "Citadel",
	PureCesium = "J197",
	PlutonicQuarks = "35C",
	Antimatter = "EvilMorty",
	PurgeCrystal = "PurgePlanet",
	Isotope322 = "Wasteland",
	CromulonGem = "Wasteland",
}

local destroyed = false
local matMod: any = nil
local autoMod: any = nil
local notifyCallback: ((string, string, Color3?) -> ())? = nil
local stateSyncCallback: (() -> ())? = nil

local cachedGameData: any = nil
local gameDataChecked = false
local attrRawCache: { [string]: string } = {}
local attrDecCache: { [string]: { [any]: any } } = {}

local guardConn: RBXScriptConnection? = nil
local guardAcc = 0
local lastSafeGroundCF: CFrame? = nil
local lastSafeGroundDim: any = nil
local lastRegenClock = 0
local lastItemClock: { [string]: number } = {}
local lastEscapeClock = 0

local aimAcc = 0
local lastArmStrikeClock = 0
local lastArmAimClock = 0
local lastAimClickClock = 0
local lastDropSweepClock = 0

local currentAimModel: Model? = nil
local currentAimPart: BasePart? = nil
local savedPrevAimLock: any = nil
local ourAimLockFn: (() -> Vector3?)? = nil

local mobEspFolder: Folder? = nil
local mobEspVisuals: { [Model]: { bb: BillboardGui, lbl: TextLabel, hl: Highlight, lastTxt: string } } = {}
local mobEspAcc = 0

local lowEndMode = false
local guardInterval = 0.18
local aimInterval = 0.075
local mobEspInterval = 0.35
local maxMobEspHighlights = 10
local dropSweepInterval = 0.85
local lastFallbackMobScanClock = 0
local cachedStatusMobs: { any } = {}
local cachedStatusMobsClock = 0

local antiAfkToken = 0
local antiAfkIdledConn: RBXScriptConnection? = nil
local antiAfkPrevConns: { any } = {}
local antiAfkCount = 0

local MOB_HL_FILL = Color3.fromRGB(248, 113, 113)
local MOB_HL_OUTLINE = Color3.fromRGB(254, 202, 202)
local COLOR_BLACK = Color3.new(0, 0, 0)

local sharedSafeRayParams = RaycastParams.new()
sharedSafeRayParams.FilterType = Enum.RaycastFilterType.Exclude
sharedSafeRayParams.RespectCanCollide = true
local cachedRayChar: Model? = nil

local sharedLosRayParams = RaycastParams.new()
sharedLosRayParams.FilterType = Enum.RaycastFilterType.Exclude
sharedLosRayParams.IgnoreWater = true
sharedLosRayParams.RespectCanCollide = true
local cachedLosChar: Model? = nil
local cachedLosCam: Camera? = nil

local sharedLosBackParams = RaycastParams.new()
sharedLosBackParams.FilterType = Enum.RaycastFilterType.Exclude
sharedLosBackParams.IgnoreWater = true
sharedLosBackParams.RespectCanCollide = true
local cachedBackChar: Model? = nil
local cachedBackTarget: Model? = nil
local cachedBackCam: Camera? = nil

local sharedWallParams = OverlapParams.new()
sharedWallParams.FilterType = Enum.RaycastFilterType.Exclude
sharedWallParams.RespectCanCollide = true
local cachedWallChar: Model? = nil
local cachedWallTarget: Model? = nil

local skippedMobs: { [Model]: number } = {}
local mobSkipCounts: { [Model]: number } = {}
local lastHuntDim: any = nil

local function getSafeRayParams(char: Model?): RaycastParams
	if char ~= cachedRayChar then
		cachedRayChar = char
		sharedSafeRayParams.FilterDescendantsInstances = (char and { char } or {})
	end
	return sharedSafeRayParams
end

function Combat:SetLowEndMode(enabled: boolean)
	lowEndMode = enabled == true
	if lowEndMode then
		guardInterval = 0.24
		aimInterval = 0.10
		mobEspInterval = 0.60
		maxMobEspHighlights = 4
		dropSweepInterval = 1.40
	else
		guardInterval = 0.18
		aimInterval = 0.075
		mobEspInterval = 0.35
		maxMobEspHighlights = 10
		dropSweepInterval = 0.85
	end
end

local huntToken = 0
local killedCount = 0
local lastMobMsg = "Idle"

local missionToken = 0
local lastMissionMsg = "Disabled"
local ownedSubMode: string? = nil -- "harvest" | "hunt" | "craft" | "research"

local function sendNotice(title: string, msg: string, color: Color3?)
	if notifyCallback then
		notifyCallback(title, msg, color)
	end
end

function Combat:SetDependencies(materialRef: any, automationRef: any)
	matMod = materialRef
	autoMod = automationRef
end

function Combat:SetNotifyCallback(cb: (string, string, Color3?) -> ())
	notifyCallback = cb
end

function Combat:SetStateSyncCallback(cb: () -> ())
	stateSyncCallback = cb
end

local function getGameData(): any
	if not gameDataChecked then
		gameDataChecked = true
		local mod = ReplicatedStorage:FindFirstChild("GameData") or ReplicatedStorage:WaitForChild("GameData", 3)
		if mod and mod:IsA("ModuleScript") then
			local ok, gd = pcall(require, mod)
			if ok and type(gd) == "table" then
				cachedGameData = gd
			end
		end
	end
	return cachedGameData
end

local function decodeAttrTable(attrName: string): { [any]: any }
	local raw = LocalPlayer:GetAttribute(attrName)
	if type(raw) ~= "string" or raw == "" then
		return {}
	end
	if attrRawCache[attrName] == raw and attrDecCache[attrName] ~= nil then
		return attrDecCache[attrName]
	end
	local ok, res = pcall(function()
		return HttpService:JSONDecode(raw)
	end)
	local decoded = (ok and type(res) == "table") and res or {}
	attrRawCache[attrName] = raw
	attrDecCache[attrName] = decoded
	return decoded
end

local function getCharParts(): (Model?, Humanoid?, BasePart?)
	local char = LocalPlayer.Character
	if not char then
		return nil, nil, nil
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local root = char:FindFirstChild("HumanoidRootPart") or char.PrimaryPart
	if not hum or not root or not root:IsA("BasePart") then
		return char, hum, nil
	end
	return char, hum, root
end

local function isHouseDescendant(inst: Instance): boolean
	local cur: Instance? = inst
	while cur and cur ~= workspace do
		if cur.Name:sub(1, 10) == "SmithHouse" or cur.Name == "CloneCapsules" or CollectionService:HasTag(cur, "PlayerBase") then
			return true
		end
		cur = cur.Parent
	end
	return false
end

local function isSafePointInWorld(pos: Vector3, allowAirFallback: boolean?): (boolean, Vector3?)
	if matMod and type(matMod.IsPositionSafeForMove) == "function" then
		local ok, reason = matMod:IsPositionSafeForMove(pos, false)
		if not ok then
			return false, nil
		end
	elseif pos.Y < -20500 then
		return false, nil
	end

	local char = LocalPlayer.Character
	local rp = getSafeRayParams(char)

	local hit = workspace:Raycast(pos + Vector3.new(0, 26, 0), Vector3.new(0, -130, 0), rp)
	if hit and hit.Instance then
		return true, hit.Position
	end
	if allowAirFallback then
		return true, pos
	end
	return false, nil
end

local RAID_BOSS_NAMES: { [string]: boolean } = {
	RickPrime = true,
	TheCollective = true,
	EvilRick = true,
	EvilMorty = true,
}

local function isRaidBossModel(model: Instance): boolean
	if not model or not model:IsA("Model") then
		return false
	end
	return (model:GetAttribute("BossName") ~= nil)
		or (model:GetAttribute("BossHealth") ~= nil)
		or (model.Name == "RickPrime" or model.Name == "TheCollective" or model.Name == "EvilRick" or model.Name == "EvilMorty")
end

local function isHostileMob(model: Instance): (boolean, string, Humanoid?, BasePart?, number, number, boolean, any)
	if not model or not model:IsA("Model") or not model:IsDescendantOf(workspace) then
		return false, "", nil, nil, 0, 0, false, nil
	end
	if model == LocalPlayer.Character or Players:GetPlayerFromCharacter(model) then
		return false, "", nil, nil, 0, 0, false, nil
	end
	if model.Name == "FloatingClone" or isHouseDescendant(model) then
		return false, "", nil, nil, 0, 0, false, nil
	end

	local bossPhase = model:GetAttribute("BossPhase")
	if bossPhase == "SHIELDED" or bossPhase == "CONTROLLED" then
		return false, "", nil, nil, 0, 0, false, bossPhase
	end

	local isBoss = (model:GetAttribute("BossName") ~= nil)
		or (model:GetAttribute("BossHealth") ~= nil)
		or (model.Name == "RickPrime" or model.Name == "TheCollective" or model.Name == "EvilRick" or model.Name == "EvilMorty")

	local gd = getGameData()
	local EnemiesData = gd and gd.Enemies
	local isTaggedEnemy = CollectionService:HasTag(model, "Enemy")
	local hasEnemyAttr = model:GetAttribute("Enemy") ~= nil
		or model:GetAttribute("EnemyType") ~= nil
		or model:GetAttribute("EnemyId") ~= nil
		or model:GetAttribute("HuntTarget") ~= nil
		or model:GetAttribute("EnemyHP") ~= nil
	local enemyKey = tostring(model:GetAttribute("BossName") or model:GetAttribute("EnemyType") or model:GetAttribute("EnemyId") or model.Name)
	local knownInData = (EnemiesData and (EnemiesData[enemyKey] ~= nil or EnemiesData[model.Name] ~= nil)) or false

	if not (isBoss or isTaggedEnemy or hasEnemyAttr or knownInData) then
		return false, "", nil, nil, 0, 0, false, bossPhase
	end

	local hum = model:FindFirstChildOfClass("Humanoid")
	local bossHpAttr = model:GetAttribute("BossHealth")
	local bossMaxAttr = model:GetAttribute("BossMax")
	local enemyHpAttr = model:GetAttribute("EnemyHP")
	local hpVal = 0
	local maxHpVal = 100

	if bossHpAttr ~= nil then
		local bHp = tonumber(bossHpAttr) or 0
		local bMax = tonumber(bossMaxAttr) or (hum and hum.MaxHealth) or math.max(bHp, 1000)
		if bossMaxAttr ~= nil and bHp <= 0 then
			return false, "", nil, nil, 0, 0, false, bossPhase
		end
		if bHp > 0 then
			hpVal = bHp
			maxHpVal = math.max(bHp, bMax)
		elseif enemyHpAttr ~= nil and (tonumber(enemyHpAttr) or 0) > 0 then
			hpVal = tonumber(enemyHpAttr) or 0
			maxHpVal = tonumber(model:GetAttribute("EnemyMaxHP")) or math.max(hpVal, 100)
		elseif hum and hum.Health > 0 then
			hpVal = hum.Health
			maxHpVal = math.max(hum.Health, hum.MaxHealth)
		else
			return false, "", nil, nil, 0, 0, false, bossPhase
		end
	elseif enemyHpAttr ~= nil then
		local eHp = tonumber(enemyHpAttr) or 0
		if eHp <= 0 then
			return false, "", nil, nil, 0, 0, false, bossPhase
		end
		hpVal = eHp
		maxHpVal = tonumber(model:GetAttribute("EnemyMaxHP")) or (hum and hum.MaxHealth) or math.max(eHp, 100)
	elseif hum then
		if hum.Health <= 0 then
			return false, "", nil, nil, 0, 0, false, bossPhase
		end
		hpVal = hum.Health
		maxHpVal = math.max(1, hum.MaxHealth)
	elseif isBoss then
		hpVal = 1000
		maxHpVal = 1000
	else
		return false, "", nil, nil, 0, 0, false, bossPhase
	end

	local root = model:FindFirstChild("HumanoidRootPart")
		or model.PrimaryPart
		or model:FindFirstChild("Torso")
		or model:FindFirstChild("UpperTorso")
		or model:FindFirstChild("Head")
		or model:FindFirstChild("Core")
		or model:FindFirstChildWhichIsA("BasePart")
	if not root or not root:IsA("BasePart") then
		return false, "", nil, nil, 0, 0, false, bossPhase
	end

	local humOrProxy: any = hum or { Health = hpVal, MaxHealth = maxHpVal }
	return true, enemyKey, humOrProxy, root, hpVal, maxHpVal, isBoss, bossPhase
end

local function isEnemyFilterMatch(filterSpec: (string | { [string]: boolean })?, eId: string, modelName: string): boolean
	if filterSpec == nil then
		return true
	end
	if type(filterSpec) == "table" then
		if filterSpec["ALL"] then
			return true
		end
		return filterSpec[eId] == true or filterSpec[modelName] == true
	end
	local s = tostring(filterSpec)
	if s == "" or s == "ALL" then
		return true
	end
	return eId == s or modelName == s
end

local function getHuntFilterLabel(): string
	if mobConfig.HuntFilters["ALL"] or #mobConfig.HuntFilterList == 0 then
		return "mobs"
	end
	if #mobConfig.HuntFilterList <= 2 then
		return table.concat(mobConfig.HuntFilterList, ", ")
	end
	return ("%s, %s +%d"):format(mobConfig.HuntFilterList[1], mobConfig.HuntFilterList[2], #mobConfig.HuntFilterList - 2)
end

local function scanMobs(filterEnemyId: (string | { [string]: boolean })?, maxDist: number?, requireSafeBounds: boolean?, ignoreSkipped: boolean?): ({ { model: Model, id: string, name: string, displayName: string, hum: Humanoid, root: BasePart, pos: Vector3, dist: number, hp: number, maxHp: number, isRanged: boolean, isBoss: boolean, bossPhase: any } }, number)
	local _, _, myRoot = getCharParts()
	local originPos = (myRoot and myRoot.Position) or (workspace.CurrentCamera and workspace.CurrentCamera.CFrame.Position or Vector3.zero)
	local limit = maxDist or mobConfig.MaxHuntDist
	local gd = getGameData()
	local nowSkip = (ignoreSkipped and os.clock() or 0)

	local seen: { [Model]: boolean } = {}
	local out = {}
	local skippedCount = 0

	local function consider(m: Instance?)
		if not m or not m:IsA("Model") or seen[m] then
			return
		end
		seen[m] = true
		local okMob, eId, hum, mRoot, hpVal, maxHpVal, isBoss, bossPhase = isHostileMob(m)
		if not okMob or not hum or not mRoot then
			return
		end
		if not isBoss and not isEnemyFilterMatch(filterEnemyId, eId, m.Name) then
			return
		end
		local dist = (mRoot.Position - originPos).Magnitude
		if dist > limit then
			return
		end
		if requireSafeBounds then
			local safeOk = isSafePointInWorld(mRoot.Position, false)
			if not safeOk then
				return
			end
		end
		if ignoreSkipped and skippedMobs[m] then
			if skippedMobs[m] > nowSkip then
				skippedCount += 1
				return
			end
			skippedMobs[m] = nil
		end

		local meta = gd and gd.Enemies and (gd.Enemies[eId] or gd.Enemies[m.Name])
		local bossNameAttr = m:GetAttribute("BossName")
		local dName = eId
		if bossNameAttr ~= nil and tostring(bossNameAttr) ~= "" then
			dName = tostring(bossNameAttr)
		elseif meta and meta.name then
			dName = tostring(meta.name)
		end
		local isRanged = (meta and meta.attack == "ranged") or isBoss or false
		table.insert(out, {
			model = m,
			id = eId,
			name = dName,
			displayName = dName,
			hum = hum,
			root = mRoot,
			pos = mRoot.Position,
			dist = dist,
			hp = hpVal,
			maxHp = maxHpVal,
			isRanged = isRanged,
			isBoss = isBoss,
			bossPhase = bossPhase,
		})
	end

	local function scanContainerModels(container: Instance?, depth: number)
		if not container or depth > 3 then
			return
		end
		for _, ch in ipairs(container:GetChildren()) do
			if ch:IsA("Model") then
				consider(ch)
				if depth < 2 and (ch.Name == "Arena" or ch:GetAttribute("BossName") == nil) then
					scanContainerModels(ch, depth + 1)
				end
			elseif ch:IsA("Folder") then
				scanContainerModels(ch, depth + 1)
			end
		end
	end

	for _, tagged in ipairs(CollectionService:GetTagged("Enemy")) do
		consider(tagged)
	end

	-- Always scan known Raid Boss containers (Dim_PrimeLair, Dim_Collective, Dim_EvilMorty)
	local raidContainers = {
		workspace:FindFirstChild("Dim_PrimeLair"),
		workspace:FindFirstChild("Dim_Collective"),
		workspace:FindFirstChild("Dim_EvilMorty"),
	}
	for _, rc in ipairs(raidContainers) do
		if rc then
			scanContainerModels(rc, 1)
		end
	end

	-- Also scan workspace children & dimension folders for untagged bosses or mobs holding BossName/BossHealth/Enemy attributes
	local now = os.clock()
	if #out == 0 or (now - lastFallbackMobScanClock >= 0.45) then
		lastFallbackMobScanClock = now
		for _, ch in ipairs(workspace:GetChildren()) do
			if ch:IsA("Model") then
				if isRaidBossModel(ch) or ch:GetAttribute("Enemy") ~= nil or ch:GetAttribute("EnemyHP") ~= nil then
					consider(ch)
				elseif #out == 0 then
					consider(ch)
				end
			elseif ch:IsA("Folder") or ch.Name:sub(1, 4) == "Dim_" or ch.Name:sub(1, 5) == "Proc_" then
				if ch.Name ~= "Dim_PrimeLair" and ch.Name ~= "Dim_Collective" and ch.Name ~= "Dim_EvilMorty" then
					scanContainerModels(ch, 1)
				end
			end
		end
	end

	table.sort(out, function(a, b)
		if a.isBoss ~= b.isBoss then
			return a.isBoss == true
		end
		return a.dist < b.dist
	end)
	return out, skippedCount
end

--====================================================
-- MOB ESP VISUALS (ZERO ALLOC WHEN OFF)
--====================================================
local function clearMobEsp()
	for m, vis in pairs(mobEspVisuals) do
		vis.bb:Destroy()
		vis.hl:Destroy()
		mobEspVisuals[m] = nil
	end
	if mobEspFolder then
		mobEspFolder:Destroy()
		mobEspFolder = nil
	end
end

local function updateMobEsp()
	if not mobConfig.MobEsp or destroyed then
		clearMobEsp()
		return
	end
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	if not mobEspFolder or mobEspFolder.Parent ~= cam then
		mobEspFolder = Instance.new("Folder")
		mobEspFolder.Name = "ZeroSnowUIMobESP"
		mobEspFolder.Parent = cam
	end

	local list = scanMobs(mobConfig.HuntFilters, mobConfig.MaxHuntDist, false)
	local active: { [Model]: boolean } = {}
	for i = 1, math.min(maxMobEspHighlights, #list) do
		local entry = list[i]
		active[entry.model] = true
		local vis = mobEspVisuals[entry.model]
		if not vis then
			local hl = Instance.new("Highlight")
			hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
			hl.FillColor = MOB_HL_FILL
			hl.OutlineColor = MOB_HL_OUTLINE
			hl.FillTransparency = 0.65
			hl.Adornee = entry.model
			hl.Parent = mobEspFolder

			local bb = Instance.new("BillboardGui")
			bb.AlwaysOnTop = true
			bb.LightInfluence = 0
			bb.Size = UDim2.fromOffset(180, 32)
			bb.StudsOffsetWorldSpace = Vector3.new(0, 3.6, 0)
			bb.MaxDistance = mobConfig.MaxHuntDist
			bb.Adornee = entry.root
			bb.Parent = mobEspFolder

			local lbl = Instance.new("TextLabel")
			lbl.Size = UDim2.fromScale(1, 1)
			lbl.BackgroundTransparency = 1
			lbl.Font = Enum.Font.GothamBold
			lbl.TextSize = 13
			lbl.TextColor3 = MOB_HL_OUTLINE
			lbl.TextStrokeColor3 = COLOR_BLACK
			lbl.TextStrokeTransparency = 0.25
			lbl.Parent = bb

			vis = { bb = bb, lbl = lbl, hl = hl, lastTxt = "" }
			mobEspVisuals[entry.model] = vis
		end
		local nextTxt = ("%s [%.0f/%.0f] (%.0fm)"):format(entry.displayName, entry.hum.Health, entry.hum.MaxHealth, entry.dist)
		if nextTxt ~= vis.lastTxt then
			vis.lastTxt = nextTxt
			vis.lbl.Text = nextTxt
		end
	end
	for m, vis in pairs(mobEspVisuals) do
		if not active[m] or not m.Parent then
			vis.bb:Destroy()
			vis.hl:Destroy()
			mobEspVisuals[m] = nil
		end
	end
end

--====================================================
-- CHARACTER GUARDIAN (PROTECTIONS + ANTI-VOID + ESCAPE)
--====================================================
local function tryUseBestHeal(hpPct: number)
	local now = os.clock()
	if now - lastRegenClock >= 2.6 then
		lastRegenClock = now
		local reqRegen = ReplicatedStorage:FindFirstChild("RequestRegen")
		if reqRegen and reqRegen:IsA("RemoteEvent") then
			pcall(function()
				reqRegen:FireServer()
			end)
		end
	end

	local bag = decodeAttrTable("Bag")
	local char, hum = getCharParts()
	local bp = LocalPlayer:FindFirstChildOfClass("Backpack")
	local useItem = ReplicatedStorage:FindFirstChild("UseItem")

	for _, itemId in ipairs(HEAL_ITEMS) do
		if now - (lastItemClock[itemId] or 0) >= 5.0 then
			local inBag = (tonumber(bag[itemId]) or 0) > 0
			local toolObj = (char and char:FindFirstChild(itemId)) or (bp and bp:FindFirstChild(itemId))
			if inBag or toolObj then
				lastItemClock[itemId] = now
				if useItem and useItem:IsA("RemoteEvent") then
					pcall(function()
						useItem:FireServer(itemId)
					end)
				end
				if toolObj and toolObj:IsA("Tool") and char and hum and hum.Health > 0 then
					pcall(function()
						if toolObj.Parent ~= char then
							hum:EquipTool(toolObj)
						end
						toolObj:Activate()
					end)
				end
				break
			end
		end
	end
end

local function stepGuardian(dt: number)
	guardAcc += dt
	if guardAcc < guardInterval then
		return
	end
	guardAcc = 0

	local char, hum, root = getCharParts()
	if not char or not hum or not root or hum.Health <= 0 then
		return
	end

	local curDim = LocalPlayer:GetAttribute("CurrentDimension")
	local inOrbit = LocalPlayer:GetAttribute("InOrbit") == true
	local inLava = LocalPlayer:GetAttribute("InLava") == true
	local exposure = tonumber(LocalPlayer:GetAttribute("Exposure")) or 0
	local starHeat = tonumber(LocalPlayer:GetAttribute("StarHeat")) or 0
	local hpPct = (hum.Health / math.max(1, hum.MaxHealth)) * 100

	-- Track safe ground checkpoint whenever upright on solid floor
	if not hum.SeatPart and hum.FloorMaterial ~= Enum.Material.Air and not inLava and exposure < 65 then
		local okSafe = isSafePointInWorld(root.Position, false)
		if okSafe then
			lastSafeGroundCF = root.CFrame
			lastSafeGroundDim = curDim
		end
	end

	-- 1) Emergency Force-Home before dying or melting in hazard/void
	if guardConfig.AutoEscapeHome then
		local hazardCrit = guardConfig.EscapeOnHazard and (inLava or exposure >= 85 or starHeat >= 0.85)
		if (hpPct <= guardConfig.EscapeAtPct) or hazardCrit then
			if guardConfig.AutoHeal and hpPct <= guardConfig.HealAtPct then
				tryUseBestHeal(hpPct)
			end
			if os.clock() - lastEscapeClock >= 4.5 then
				lastEscapeClock = os.clock()
				if mobConfig.AutoHunt then
					Combat:SetAutoHunt(false)
				end
				if missionConfig.AutoEnabled then
					Combat:SetAutoMission(false)
				end
				if stateSyncCallback then
					task.defer(stateSyncCallback)
				end
				task.spawn(function()
					if matMod and type(matMod.ForceSendHomeNow) == "function" then
						matMod:ForceSendHomeNow()
					else
						local goHome = ReplicatedStorage:FindFirstChild("GoHome")
						if goHome and goHome:IsA("RemoteEvent") then
							pcall(function() goHome:FireServer("start") end)
						end
						local ch = ReplicatedStorage:FindFirstChild("CruiserHome")
						if ch and ch:IsA("RemoteFunction") then
							pcall(function() ch:InvokeServer() end)
						end
					end
				end)
				return
			end
		end
	end

	-- 2) Anti-Void, Fall-Damage Softener, Lava Lift, Ragdoll Recovery
	if guardConfig.AntiVoid then
		pcall(function()
			if char:GetAttribute("FallRagdoll") then
				char:SetAttribute("FallRagdoll", nil)
			end
			if char:GetAttribute("LocalLimp") then
				char:SetAttribute("LocalLimp", nil)
			end
		end)
		if hum.PlatformStand and not hum.SeatPart then
			hum.PlatformStand = false
		end

		if inLava then
			root.AssemblyLinearVelocity = Vector3.new(root.AssemblyLinearVelocity.X, 45, root.AssemblyLinearVelocity.Z)
			root.CFrame = root.CFrame + Vector3.new(0, 6, 0)
		end

		local vel = root.AssemblyLinearVelocity
		if vel.Y < -60 then
			local rp = getSafeRayParams(char)
			local nearGround = workspace:Raycast(root.Position, Vector3.new(0, -16, 0), rp)
			if nearGround then
				root.AssemblyLinearVelocity = Vector3.new(vel.X, -22, vel.Z)
			end
		end

		local needVoidRescue = false
		if not inOrbit and not hum.SeatPart and LocalPlayer:GetAttribute("JetsFlying") ~= true then
			local safeCheck = (root.Position.Y > -20500)
			if matMod and type(matMod.IsPositionSafeForMove) == "function" then
				safeCheck = select(1, matMod:IsPositionSafeForMove(root.Position, false))
			end
			local dimAlt = nil
			if matMod and type(matMod.GetDimensionAltitude) == "function" then
				dimAlt = matMod:GetDimensionAltitude(root.Position)
			end
			if not safeCheck then
				needVoidRescue = true
			else
				local rp = getSafeRayParams(char)
				if dimAlt and dimAlt < -220 then
					local floorHit = workspace:Raycast(root.Position + Vector3.new(0, 8, 0), Vector3.new(0, -320, 0), rp)
					if not floorHit then
						needVoidRescue = true
					end
				elseif vel.Y < -45 then
					local below = workspace:Raycast(root.Position, Vector3.new(0, -550, 0), rp)
					if not below then
						needVoidRescue = true
					end
				end
			end
		end

		if needVoidRescue then
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
			if lastSafeGroundCF and (lastSafeGroundDim == nil or curDim == lastSafeGroundDim) then
				char:PivotTo(lastSafeGroundCF + Vector3.new(0, 2.5, 0))
				sendNotice("Guardian", "Rescued from Void fall!", Color3.fromRGB(52, 211, 153))
			elseif matMod and type(matMod.ForceSendHomeNow) == "function" then
				task.spawn(function()
					matMod:ForceSendHomeNow()
				end)
			end
		end
	end

	-- 3) Auto-Heal + Regen + Body-Armor Goo
	if guardConfig.AutoHeal and hpPct <= guardConfig.HealAtPct then
		tryUseBestHeal(hpPct)
	end
end

--====================================================
-- AUTO AIM (PG_AimLock + CAMERA + FACING) & AIM SHOOT
--====================================================
local function getMobAimPart(targetModel: Model?, fallbackRoot: BasePart?): BasePart?
	if not targetModel or not targetModel.Parent then
		return nil
	end
	local head = targetModel:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		return head
	end
	local torso = targetModel:FindFirstChild("UpperTorso") or targetModel:FindFirstChild("Torso")
	if torso and torso:IsA("BasePart") then
		return torso
	end
	return fallbackRoot or targetModel.PrimaryPart
end

local syncServerAimToPosition: (Vector3, boolean?) -> ()

local function resolveExecGlobalFn(fnName: string): any
	local okG, genv = pcall(function()
		return getgenv and getgenv()
	end)
	if okG and type(genv) == "table" and type(genv[fnName]) == "function" then
		return genv[fnName]
	end
	local okF, fenv = pcall(function()
		return getfenv and getfenv(0)
	end)
	if okF and type(fenv) == "table" and type(fenv[fnName]) == "function" then
		return fenv[fnName]
	end
	local raw = rawget(_G, fnName)
	if type(raw) == "function" then
		return raw
	end
	return nil
end

local function clearLockedAimState()
	State.LockedAimPos = nil
	local char = LocalPlayer.Character
	if char then
		pcall(function()
			char:SetAttribute("EvilBlastUntil", nil)
			char:SetAttribute("EvilBlastDir", nil)
		end)
	end
end

local function uninstallAimHook()
	currentAimModel = nil
	currentAimPart = nil
	clearLockedAimState()
	pcall(function()
		LocalPlayer:SetAttribute("AimCenter", nil)
	end)
	if ourAimLockFn and rawget(_G, "PG_AimLock") == ourAimLockFn then
		rawset(_G, "PG_AimLock", savedPrevAimLock)
	elseif typeof(rawget(_G, "PG_AimLock")) == "Vector3" then
		_G.PG_AimLock = nil
		rawset(_G, "PG_AimLock", nil)
	end
	ourAimLockFn = nil
	savedPrevAimLock = nil
end

local function installAimHook()
	if not ourAimLockFn then
		local existing = rawget(_G, "PG_AimLock")
		if existing ~= nil and type(existing) == "function" then
			savedPrevAimLock = existing
		end
		ourAimLockFn = function(): Vector3?
			if not destroyed then
				if typeof(State.LockedAimPos) == "Vector3" then
					return State.LockedAimPos
				end
				if (mobConfig.AutoAim or mobConfig.AutoHunt) and currentAimModel and currentAimModel.Parent then
					local p = currentAimPart
					if not p or not p.Parent then
						p = getMobAimPart(currentAimModel, nil)
						currentAimPart = p
					end
					if p then
						return p.Position
					end
				end
			end
			if type(savedPrevAimLock) == "function" then
				local ok, res = pcall(savedPrevAimLock)
				if ok and typeof(res) == "Vector3" then
					return res
				end
			end
			return nil
		end
	end

	_G.PG_AimLock = ourAimLockFn
	rawset(_G, "PG_AimLock", ourAimLockFn)

	-- Sync into game environment _G on DeltaX Mobile / executors
	pcall(function()
		local getrenvFn = resolveExecGlobalFn("getrenv")
		if type(getrenvFn) == "function" then
			local renv = getrenvFn()
			if type(renv) == "table" and type(renv._G) == "table" then
				renv._G.PG_AimLock = ourAimLockFn
			end
		end
	end)

	-- Directly hook ReplicatedStorage.VirtualInput.aim AND inject PG_AimLock into VirtualInput's real function environment _G
	pcall(function()
		local viMod = ReplicatedStorage:FindFirstChild("VirtualInput")
		if viMod and viMod:IsA("ModuleScript") then
			local okReq, viTbl = pcall(require, viMod)
			if okReq and type(viTbl) == "table" and type(viTbl.aim) == "function" then
				if not viTbl._zsOrigAim then
					viTbl._zsOrigAim = viTbl.aim
				end
				local origAim = viTbl._zsOrigAim
				-- Inject PG_AimLock directly into origAim's own _G table so even cached local references to origAim see PG_AimLock!
				pcall(function()
					local viEnv = getfenv and getfenv(origAim)
					if type(viEnv) == "table" and type(viEnv._G) == "table" then
						viEnv._G.PG_AimLock = ourAimLockFn
					end
				end)
				if not State.VirtualInputHooked then
					State.VirtualInputHooked = true
					viTbl.aim = function(...)
						if not destroyed and typeof(State.LockedAimPos) == "Vector3" then
							return State.LockedAimPos
						end
						if ourAimLockFn then
							local locked = ourAimLockFn()
							if typeof(locked) == "Vector3" then
								return locked
							end
						end
						return origAim(...)
					end
				end
			end
		end
	end)
end

local function getLosRayParams(char: Model?): RaycastParams
	local cam = workspace.CurrentCamera
	if char ~= cachedLosChar or cam ~= cachedLosCam then
		cachedLosChar = char
		cachedLosCam = cam
		local list = {}
		if char then table.insert(list, char) end
		if cam then table.insert(list, cam) end
		sharedLosRayParams.FilterDescendantsInstances = list
	end
	return sharedLosRayParams
end

local function getLosBackParams(char: Model?, targetModel: Model?): RaycastParams
	local cam = workspace.CurrentCamera
	if char ~= cachedBackChar or targetModel ~= cachedBackTarget or cam ~= cachedBackCam then
		cachedBackChar = char
		cachedBackTarget = targetModel
		cachedBackCam = cam
		local list = {}
		if char then table.insert(list, char) end
		if targetModel then table.insert(list, targetModel) end
		if cam then table.insert(list, cam) end
		sharedLosBackParams.FilterDescendantsInstances = list
	end
	return sharedLosBackParams
end

local function getWallOverlapParams(char: Model?, targetModel: Model?): OverlapParams
	if char ~= cachedWallChar or targetModel ~= cachedWallTarget then
		cachedWallChar = char
		cachedWallTarget = targetModel
		local list = {}
		if char then table.insert(list, char) end
		if targetModel then table.insert(list, targetModel) end
		sharedWallParams.FilterDescendantsInstances = list
	end
	return sharedWallParams
end

local function isPartShotBlocker(part: BasePart, targetModel: Model): boolean
	if part:IsDescendantOf(targetModel) then
		return false
	end
	if not part.CanCollide then
		return false
	end
	if part.Transparency >= 0.95 then
		return false
	end
	return true
end

-- Two-way raycast (shooter -> target AND target -> shooter) prevents both front walls and single-sided mesh walls
local function hasClearShotToTarget(fromStandPos: Vector3, targetModel: Model, targetRoot: BasePart, char: Model): boolean
	if not targetModel.Parent or not targetRoot.Parent then
		return false
	end
	local rpFwd = getLosRayParams(char)
	local rpBack = getLosBackParams(char, targetModel)
	local eyeOrigin = fromStandPos + Vector3.new(0, 1.5, 0)

	local aimPart = getMobAimPart(targetModel, targetRoot)
	local points = {}
	if aimPart then
		table.insert(points, aimPart.Position)
	end
	if targetRoot and (not aimPart or aimPart ~= targetRoot) then
		table.insert(points, targetRoot.Position + Vector3.new(0, 0.5, 0))
	end

	for _, pt in ipairs(points) do
		local delta = pt - eyeOrigin
		local dLen = delta.Magnitude
		if dLen <= 0.6 then
			return true
		end
		local hitFwd = workspace:Raycast(eyeOrigin, delta, rpFwd)
		local fwdClear = (hitFwd == nil) or (not isPartShotBlocker(hitFwd.Instance :: BasePart, targetModel))
		if fwdClear then
			local hitBack = workspace:Raycast(pt, -delta, rpBack)
			local backClear = (hitBack == nil) or (not hitBack.Instance:IsA("BasePart")) or (not (hitBack.Instance :: BasePart).CanCollide)
			if backClear then
				return true
			end
		end
	end
	return false
end

local function isSpotFreeOfSolidWall(standPos: Vector3, char: Model, targetModel: Model?): boolean
	local ov = getWallOverlapParams(char, targetModel)
	-- Center probe at chest/shoulder height (+1.55 above HRP) so flat or thick floors never false-trigger
	local probeCenter = standPos + Vector3.new(0, 1.55, 0)
	local hits = workspace:GetPartBoundsInRadius(probeCenter, 1.0, ov)
	for _, p in ipairs(hits) do
		if p:IsA("BasePart") and p.CanCollide then
			if p ~= workspace.Terrain then
				local topY = p.Position.Y + p.Size.Y * 0.5
				if topY > standPos.Y - 0.6 then
					return false
				end
			else
				local tHit = workspace:Raycast(standPos + Vector3.new(0, 3.0, 0), Vector3.new(0, -2.5, 0), getLosBackParams(char, targetModel))
				if tHit and tHit.Position.Y > standPos.Y + 0.2 then
					return false
				end
			end
		end
	end
	local rpBack = getLosBackParams(char, targetModel)
	local headCheck = workspace:Raycast(standPos + Vector3.new(0, 0.4, 0), Vector3.new(0, 3.2, 0), rpBack)
	if headCheck and headCheck.Instance and headCheck.Instance:IsA("BasePart") and (headCheck.Instance :: BasePart).CanCollide then
		return false
	end
	return true
end

-- Raycast strictly from just above mob height downward so characters stay inside the room instead of snapping onto roofs
local function resolveRoomFloorY(candXZ: Vector3, refMobY: number, char: Model, targetModel: Model): (boolean, number)
	local probeStart = Vector3.new(candXZ.X, refMobY + 3.0, candXZ.Z)
	if matMod and type(matMod.IsPositionSafeForMove) == "function" then
		local okSafe = matMod:IsPositionSafeForMove(Vector3.new(candXZ.X, refMobY, candXZ.Z), false)
		if not okSafe then
			return false, refMobY
		end
	elseif refMobY < -20500 then
		return false, refMobY
	end

	local rpBack = getLosBackParams(char, targetModel)
	local floorHit = workspace:Raycast(probeStart, Vector3.new(0, -18, 0), rpBack)
	if floorHit and floorHit.Instance then
		local candY = math.max(floorHit.Position.Y + 3.1, refMobY - 0.5)
		if math.abs(candY - refMobY) <= 10 then
			return true, candY
		end
	end

	-- Fallback downward check when mob stands on a steep edge, keeping elevation bounded near mob
	local deeperHit = workspace:Raycast(probeStart, Vector3.new(0, -65, 0), rpBack)
	if deeperHit and deeperHit.Instance then
		return true, refMobY + 0.5
	end
	return isSafePointInWorld(Vector3.new(candXZ.X, refMobY + 0.5, candXZ.Z), true), refMobY + 0.5
end

local APPROACH_ANGLES_RAD = {
	0,
	math.rad(35),
	math.rad(-35),
	math.rad(70),
	math.rad(-70),
	math.rad(110),
	math.rad(-110),
	math.rad(145),
	math.rad(-145),
	math.pi,
}

local function findBestAttackSpot(
	char: Model,
	root: BasePart,
	targetModel: Model,
	targetRoot: BasePart,
	preferredDir: Vector3,
	wantDist: number,
	isMelee: boolean
): (Vector3?, boolean, Vector3)
	local mobPos = targetRoot.Position
	local flatDiff = Vector3.new(root.Position.X - mobPos.X, 0, root.Position.Z - mobPos.Z)
	local horizDist = flatDiff.Magnitude

	-- Fast path: if already within engagement range, clear of walls, and has 2-way LOS, keep stationary aim
	local maxStand = (isMelee and 8.5 or (wantDist + 2.5))
	if horizDist <= maxStand and math.abs(root.Position.Y - mobPos.Y) <= 12 then
		if isSpotFreeOfSolidWall(root.Position, char, targetModel) and hasClearShotToTarget(root.Position, targetModel, targetRoot, char) then
			local keepDir = (horizDist > 0.4 and flatDiff.Unit or preferredDir)
			return root.Position, true, keepDir
		end
	end

	local baseDir = Vector3.new(preferredDir.X, 0, preferredDir.Z)
	baseDir = (baseDir.Magnitude > 0.2 and baseDir.Unit or Vector3.new(0, 0, 1))

	local radii: { number }
	if isMelee then
		radii = { 5.2, 3.8, 2.8 }
	else
		local r2 = math.min(wantDist * 0.65, 13.5)
		radii = { wantDist }
		for _, rCand in ipairs({ r2, 9.0, 5.8, 3.8 }) do
			if rCand < wantDist - 1.5 and rCand >= 3.2 then
				table.insert(radii, rCand)
			end
		end
	end

	-- Pass 1: Search same-approach-direction first at decreasing radii (keeps straight approach whenever possible)
	for _, r in ipairs(radii) do
		local candXZ = mobPos + baseDir * r
		local safeFloor, spotY = resolveRoomFloorY(candXZ, mobPos.Y, char, targetModel)
		if safeFloor then
			local candPos = Vector3.new(candXZ.X, spotY, candXZ.Z)
			if isSpotFreeOfSolidWall(candPos, char, targetModel) and hasClearShotToTarget(candPos, targetModel, targetRoot, char) then
				return candPos, true, baseDir
			end
		end
	end

	-- Pass 2: Building/wall blocked front path -> scan perimeter angles (prioritizing inside room gaps -> elevated outside angles)
	for _, r in ipairs(radii) do
		for i = 2, #APPROACH_ANGLES_RAD do
			local ang = APPROACH_ANGLES_RAD[i]
			local cs = math.cos(ang)
			local sn = math.sin(ang)
			local dir = Vector3.new(baseDir.X * cs - baseDir.Z * sn, 0, baseDir.X * sn + baseDir.Z * cs).Unit
			local candXZ = mobPos + dir * r
			local safeFloor, spotY = resolveRoomFloorY(candXZ, mobPos.Y, char, targetModel)
			if safeFloor then
				local candPos = Vector3.new(candXZ.X, spotY, candXZ.Z)
				if isSpotFreeOfSolidWall(candPos, char, targetModel) and hasClearShotToTarget(candPos, targetModel, targetRoot, char) then
					return candPos, true, dir
				end
			end
		end
	end

	-- Pass 3: Check slightly elevated angles (windows / low fences) on closer radii
	for _, r in ipairs({ math.min(wantDist, 14), 8.0 }) do
		for i = 1, 5 do
			local ang = APPROACH_ANGLES_RAD[i]
			local cs = math.cos(ang)
			local sn = math.sin(ang)
			local dir = Vector3.new(baseDir.X * cs - baseDir.Z * sn, 0, baseDir.X * sn + baseDir.Z * cs).Unit
			local candPos = Vector3.new(mobPos.X + dir.X * r, mobPos.Y + 5.5, mobPos.Z + dir.Z * r)
			if isSafePointInWorld(candPos, true) and isSpotFreeOfSolidWall(candPos, char, targetModel) and hasClearShotToTarget(candPos, targetModel, targetRoot, char) then
				return candPos, true, dir
			end
		end
	end

	-- No clear LOS exists anywhere (mob trapped inside solid mesh/sealed box) -> try closest non-solid melee pocket if any
	for _, r in ipairs({ 4.2, 6.2 }) do
		for _, ang in ipairs(APPROACH_ANGLES_RAD) do
			local cs = math.cos(ang)
			local sn = math.sin(ang)
			local dir = Vector3.new(baseDir.X * cs - baseDir.Z * sn, 0, baseDir.X * sn + baseDir.Z * cs).Unit
			local candXZ = mobPos + dir * r
			local safeFloor, spotY = resolveRoomFloorY(candXZ, mobPos.Y, char, targetModel)
			if safeFloor then
				local candPos = Vector3.new(candXZ.X, spotY, candXZ.Z)
				if isSpotFreeOfSolidWall(candPos, char, targetModel) then
					return candPos, false, dir
				end
			end
		end
	end

	return nil, false, baseDir
end

local function applyAimToTarget(targetModel: Model, targetRoot: BasePart, aimCamera: boolean): Vector3?
	local aimPart = getMobAimPart(targetModel, targetRoot)
	if not aimPart then
		return nil
	end
	currentAimModel = targetModel
	currentAimPart = aimPart
	installAimHook()

	local aimPos = aimPart.Position
	local char, _, root = getCharParts()
	syncServerAimToPosition(aimPos, aimCamera or mobConfig.AutoHunt)

	if aimCamera then
		local cam = workspace.CurrentCamera
		if cam then
			local camPos = cam.CFrame.Position
			-- If interior wall blocks camera-to-mob view, tuck camera safely inside the room in front of wall
			if char and root then
				local camDelta = aimPos - camPos
				local camBlocked = false
				if (camPos - root.Position).Magnitude > 22 then
					camBlocked = true
				elseif camDelta.Magnitude > 1.5 then
					local rp = getLosRayParams(char)
					local hit = workspace:Raycast(camPos, camDelta, rp)
					if hit and hit.Instance and hit.Instance:IsA("BasePart") and isPartShotBlocker(hit.Instance :: BasePart, targetModel) then
						camBlocked = true
					end
				end
				if camBlocked then
					local toAimFlat = Vector3.new(aimPos.X - root.Position.X, 0, aimPos.Z - root.Position.Z)
					local backDir = (toAimFlat.Magnitude > 0.3 and toAimFlat.Unit or root.CFrame.LookVector)
					local desiredCam = root.Position - backDir * 4.5 + Vector3.new(0, 2.2, 0)
					local rpBack = getLosBackParams(char, targetModel)
					local wallBehind = workspace:Raycast(root.Position + Vector3.new(0, 1.8, 0), desiredCam - (root.Position + Vector3.new(0, 1.8, 0)), rpBack)
					if wallBehind and wallBehind.Distance > 0.8 then
						camPos = (root.Position + Vector3.new(0, 1.8, 0)) + (desiredCam - (root.Position + Vector3.new(0, 1.8, 0))).Unit * math.max(0.5, wallBehind.Distance - 0.5)
					elseif not wallBehind then
						camPos = desiredCam
					else
						camPos = root.Position + Vector3.new(0, 2.0, 0)
					end
				end
			end
			if (camPos - aimPos).Magnitude > 0.5 then
				cam.CFrame = CFrame.lookAt(camPos, aimPos)
			end
			cam.Focus = CFrame.new(aimPos)
		end
	end

	return aimPos
end

local function pickBestWeaponTool(preferMelee: boolean?): (Tool?, boolean)
	local char, _, _ = getCharParts()
	local bp = LocalPlayer:FindFirstChildOfClass("Backpack")
	local bestMelee: Tool? = nil
	local bestMeleeScore = -1
	local bestRanged: Tool? = nil
	local bestRangedScore = -1

	local function inspectContainer(c: Instance?)
		if not c then
			return
		end
		for _, ch in ipairs(c:GetChildren()) do
			if ch:IsA("Tool") then
				local ms = MELEE_TOOLS[ch.Name]
				if ms and ms > bestMeleeScore then
					bestMeleeScore = ms
					bestMelee = ch
				end
				local rs = RANGED_TOOLS[ch.Name]
				if rs and rs > bestRangedScore then
					bestRangedScore = rs
					bestRanged = ch
				end
			end
		end
	end

	inspectContainer(char)
	inspectContainer(bp)

	if preferMelee and bestMelee then
		return bestMelee, false
	end
	if bestRanged then
		return bestRanged, true
	end
	return bestMelee, false
end

local function isPortalGunTool(tool: Tool?): boolean
	if not tool then
		return false
	end
	return tool.Name == "PortalGun" or tool.Name == "GoldenPortalGun" or tool.Name == "PortalGunJr"
end

local function clearWeaponHeat(char: Model?, held: Tool?)
	pcall(function()
		LocalPlayer:SetAttribute("LaserHeat", 0)
		LocalPlayer:SetAttribute("LaserLocked", nil)
		LocalPlayer:SetAttribute("Overheated", nil)
		LocalPlayer:SetAttribute("GunHeat", 0)
		if char then
			char:SetAttribute("LaserHeat", 0)
			char:SetAttribute("LaserLocked", nil)
			char:SetAttribute("Overheated", nil)
			char:SetAttribute("GunHeat", 0)
		end
	end)
	local tool = held or (char and char:FindFirstChildOfClass("Tool"))
	if tool and tool:IsA("Tool") then
		pcall(function()
			for _, attrName in ipairs({ "Heat", "LaserHeat", "Overheat", "Overheated", "Cooldown", "Locked", "LaserLocked" }) do
				if tool:GetAttribute(attrName) ~= nil then
					if attrName == "Overheated" or attrName == "Locked" or attrName == "LaserLocked" then
						tool:SetAttribute(attrName, nil)
					else
						tool:SetAttribute(attrName, 0)
					end
				end
			end
		end)
	end
end

local function resetGunHeatAndLocks(tool: Tool?)
	clearWeaponHeat(LocalPlayer.Character, tool)
end

syncServerAimToPosition = function(aimPos: Vector3, faceTarget: boolean?)
	State.LockedAimPos = aimPos
	installAimHook()

	local char, hum, root = getCharParts()
	if not char or not root then
		return
	end
	local held = char:FindFirstChildOfClass("Tool")
	clearWeaponHeat(char, held)

	local shoulderPos = root.Position + Vector3.new(0, 1.4, 0)
	local delta = aimPos - shoulderPos
	if delta.Magnitude > 0.05 then
		local unitDir = delta.Unit
		-- Override MovementClient right-arm & gun-muzzle direction so physical Muzzle points at target
		pcall(function()
			char:SetAttribute("EvilBlastUntil", workspace:GetServerTimeNow() + 0.45)
			char:SetAttribute("EvilBlastDir", unitDir)
		end)
		local now = os.clock()
		if now - lastServerArmAimAt >= 0.04 then
			lastServerArmAimAt = now
			if not ArmAimRemote or not ArmAimRemote.Parent then
				ArmAimRemote = ReplicatedStorage:FindFirstChild("ArmAim")
			end
			if ArmAimRemote and ArmAimRemote:IsA("RemoteEvent") then
				pcall(function()
					ArmAimRemote:FireServer(unitDir)
				end)
			end
		end
	end

	if faceTarget and (not hum or not hum.SeatPart) and not State.Dodging and char:GetAttribute("Dodging") ~= true then
		local lookAtPos = Vector3.new(aimPos.X, root.Position.Y, aimPos.Z)
		if (lookAtPos - root.Position).Magnitude > 0.25 then
			root.CFrame = CFrame.lookAt(root.Position, lookAtPos)
		end
	end
end

local function disconnectHeatHooks()
	for _, connection in ipairs(heatToolConns) do
		connection:Disconnect()
	end
	table.clear(heatToolConns)
	if heatCharConn then
		heatCharConn:Disconnect()
		heatCharConn = nil
	end
end

local function refreshHeatHooks()
	disconnectHeatHooks()
	if destroyed or not mobConfig.NoOverheat then
		return
	end

	local hookedTools: { [Tool]: boolean } = {}
	local function hookTool(inst: Instance)
		if not inst:IsA("Tool") or hookedTools[inst] or isPortalGunTool(inst) then
			return
		end
		hookedTools[inst] = true
		table.insert(heatToolConns, inst.Activated:Connect(function()
			if not destroyed then
				clearWeaponHeat(LocalPlayer.Character, inst)
			end
		end))
	end

	local function bindChar(char: Model?)
		if not char then
			return
		end
		for _, child in ipairs(char:GetChildren()) do
			hookTool(child)
		end
		table.insert(heatToolConns, char.ChildAdded:Connect(hookTool))
	end

	bindChar(LocalPlayer.Character)
	heatCharConn = LocalPlayer.CharacterAdded:Connect(bindChar)
end

local function performAimAndShoot(targetModel: Model, targetRoot: BasePart, preferMeleeClose: boolean?)
	local char, hum, root = getCharParts()
	if not char or not hum or not root or hum.Health <= 0 then
		return
	end

	local aimPos = applyAimToTarget(targetModel, targetRoot, mobConfig.LockCameraOnAim == true)
	if not aimPos then
		return
	end
	local dist = (targetRoot.Position - root.Position).Magnitude

	local now = os.clock()
	local held = char:FindFirstChildOfClass("Tool")
	local bestWeapon, isRanged = pickBestWeaponTool(preferMeleeClose and dist <= 10.5)

	-- Equip best weapon cleanly (prioritize Ranged Guns; keep PortalGun unequipped)
	if bestWeapon and held ~= bestWeapon then
		pcall(function()
			hum:EquipTool(bestWeapon)
		end)
		held = bestWeapon
	elseif isPortalGunTool(held) then
		pcall(function()
			hum:UnequipTools()
		end)
		held = nil
	end

	-- 1) Maintain the equipped weapon
	if held and not isPortalGunTool(held) then
		if mobConfig.NoOverheat then
			resetGunHeatAndLocks(held)
		end
		if isRanged then
			local curAmmo = tonumber(held:GetAttribute("Ammo") or held:GetAttribute("Clip"))
			if curAmmo ~= nil and curAmmo <= 0 then
				local relEv = ReplicatedStorage:FindFirstChild("ReloadEvent") or ReplicatedStorage:FindFirstChild("WeaponReload")
				if relEv and relEv:IsA("RemoteEvent") then
					pcall(function()
						relEv:FireServer(held)
					end)
				end
			end
		end
	end

	-- 2) Mech Arms Attack (CyberArm aim + strike when in strike range)
	local mechLevel = tonumber(char:GetAttribute("MechLevel")) or 0
	if mechLevel > 0 and dist <= 28 then
		local cyberArm = ReplicatedStorage:FindFirstChild("CyberArm")
		if cyberArm and cyberArm:IsA("RemoteEvent") then
			if char:GetAttribute("MechDeployed") ~= true and now - lastArmStrikeClock >= 0.6 then
				lastArmStrikeClock = now
				pcall(function()
					cyberArm:FireServer("toggle", nil)
				end)
			elseif now - lastArmStrikeClock >= 0.45 then
				lastArmStrikeClock = now
				pcall(function()
					cyberArm:FireServer("aim", aimPos)
					cyberArm:FireServer("strike", aimPos)
				end)
			end
		end
	end

	-- 3) Evil Eye Powers when equipped & off cooldown
	if LocalPlayer:GetAttribute("EyePatchOn") == true then
		local evilTech = ReplicatedStorage:FindFirstChild("EvilTech")
		local eyeLevel = tonumber(LocalPlayer:GetAttribute("EyeLevel")) or 0
		local srvNow = workspace:GetServerTimeNow()
		if evilTech and evilTech:IsA("RemoteEvent") then
			if eyeLevel >= 3 and (tonumber(LocalPlayer:GetAttribute("EvilReady_hack")) or 0) <= srvNow and dist <= 85 then
				pcall(function()
					evilTech:FireServer("hack", targetModel)
				end)
			end
			if eyeLevel >= 5 and (tonumber(LocalPlayer:GetAttribute("EvilReady_blast")) or 0) <= srvNow and dist <= 120 then
				local dir = (aimPos - root.Position).Unit
				pcall(function()
					evilTech:FireServer("blast", dir)
				end)
			end
		end
	end

	-- 4) Fallback unarmed click when completely empty-handed in close range
	if not held and mechLevel <= 0 and dist <= 8.5 and now - lastAimClickClock >= 0.35 then
		lastAimClickClock = now
		local clickFn = rawget(_G, "mouse1click")
		if type(clickFn) == "function" then
			pcall(clickFn)
		end
	end
end

local function sweepNearbyDrops(forceNow: boolean?, dropOrigin: Vector3?)
	if not mobConfig.AutoPickupDrops or not matMod then
		return
	end
	if not forceNow and os.clock() - lastDropSweepClock < dropSweepInterval then
		return
	end
	lastDropSweepClock = os.clock()

	local char, _, root = getCharParts()
	if not char or not root then
		return
	end
	local firePromptFn = rawget(_G, "fireproximityprompt")
	for _, node in ipairs(CollectionService:GetTagged("ResourceNode")) do
		if node:IsDescendantOf(workspace) then
			local pr = node:FindFirstChildWhichIsA("ProximityPrompt", true)
			if pr and pr.Enabled then
				local pPos = nil
				if pr.Parent and pr.Parent:IsA("BasePart") then
					pPos = pr.Parent.Position
				elseif pr.Parent and pr.Parent:IsA("Attachment") then
					pPos = pr.Parent.WorldPosition
				end
				if pPos then
					local dMe = (pPos - root.Position).Magnitude
					local nearDeadMob = dropOrigin ~= nil and (pPos - dropOrigin).Magnitude <= 18
					local maxCheck = (forceNow and 48 or 26)
					if (dMe <= maxCheck) or nearDeadMob then
						if dMe > math.max(8, pr.MaxActivationDistance - 2) and isSafePointInWorld(pPos, false) then
							char:PivotTo(CFrame.new(pPos + Vector3.new(0, 2.8, 0)))
							task.wait(0.04)
						end
						if type(firePromptFn) == "function" then
							pcall(firePromptFn, pr)
						else
							pcall(function()
								pr:InputHoldBegin()
								task.delay(math.max(0.08, pr.HoldDuration + 0.08), function()
									pcall(function() pr:InputHoldEnd() end)
								end)
							end)
						end
					end
				end
			end
		end
	end
end

local function stepAutoAim(dt: number)
	if not mobConfig.AutoAim or mobConfig.AutoHunt then
		return
	end
	aimAcc += dt
	if aimAcc < aimInterval then
		return
	end
	aimAcc = 0

	local nearby = scanMobs(mobConfig.HuntFilters, mobConfig.AimRange, false, false)
	local char = LocalPlayer.Character
	local _, _, root = getCharParts()
	local chosen = nearby[1]
	if chosen and char and root and #nearby > 1 then
		for i = 1, math.min(5, #nearby) do
			local cand = nearby[i]
			if hasClearShotToTarget(root.Position, cand.model, cand.root, char) then
				chosen = cand
				break
			end
		end
	end
	if chosen then
		local aimPos = applyAimToTarget(chosen.model, chosen.root, mobConfig.LockCameraOnAim == true)
		local char = LocalPlayer.Character
		if aimPos and char and char:GetAttribute("MechDeployed") == true and os.clock() - lastArmAimClock >= 0.12 then
			lastArmAimClock = os.clock()
			local cyberArm = ReplicatedStorage:FindFirstChild("CyberArm")
			if cyberArm and cyberArm:IsA("RemoteEvent") then
				pcall(function()
					cyberArm:FireServer("aim", aimPos)
				end)
			end
		end
	else
		currentAimModel = nil
		currentAimPart = nil
		pcall(function()
			LocalPlayer:SetAttribute("AimCenter", nil)
		end)
	end
end

local function refreshRuntimeLoop()
	local needLoop = (not destroyed) and (guardConfig.AntiVoid or guardConfig.AutoHeal or guardConfig.AutoEscapeHome or mobConfig.AutoAim or mobConfig.MobEsp or mobConfig.NoOverheat)
	if needLoop and not guardConn then
		guardConn = RunService.Heartbeat:Connect(function(dt: number)
			if destroyed then
				return
			end
			if mobConfig.NoOverheat then
				local chNow = LocalPlayer.Character
				resetGunHeatAndLocks(chNow and chNow:FindFirstChildOfClass("Tool") or nil)
			end
			stepGuardian(dt)
			stepAutoAim(dt)
			if mobConfig.MobEsp then
				mobEspAcc += dt
				if mobEspAcc >= mobEspInterval then
					mobEspAcc = 0
					updateMobEsp()
				end
			end
		end)
	elseif not needLoop and guardConn then
		guardConn:Disconnect()
		guardConn = nil
		if not mobConfig.MobEsp then
			clearMobEsp()
		end
	end
	if not (mobConfig.AutoAim or mobConfig.AutoHunt) then
		uninstallAimHook()
	end
end

--====================================================
-- AUTO FARM MOBS (1-DIRECTION FLY + AIM & SHOOT)
--====================================================
local function markMobSkipped(targetModel: Model)
	local count = (mobSkipCounts[targetModel] or 0) + 1
	mobSkipCounts[targetModel] = count
	local skipSecs = (count == 1 and 18) or (count == 2 and 40) or 90
	skippedMobs[targetModel] = os.clock() + skipSecs
end

local function startAutoHuntLoop(myToken: number)
	lastHuntDim = LocalPlayer:GetAttribute("CurrentDimension")
	table.clear(skippedMobs)
	table.clear(mobSkipCounts)

	task.spawn(function()
		while mobConfig.AutoHunt and myToken == huntToken and not destroyed do
			local curDimNow = LocalPlayer:GetAttribute("CurrentDimension")
			if curDimNow ~= lastHuntDim then
				lastHuntDim = curDimNow
				table.clear(skippedMobs)
				table.clear(mobSkipCounts)
			end

			local char, hum, root = getCharParts()
			if not char or not hum or not root or hum.Health <= 0 then
				currentAimModel = nil
				lastMobMsg = "Waiting for character..."
				task.wait(0.4)
				continue
			end

			local targets, skippedNearby = scanMobs(mobConfig.HuntFilters, mobConfig.MaxHuntDist, true, true)
			if #targets == 0 then
				currentAimModel = nil
				currentAimPart = nil
				if skippedNearby > 0 then
					lastMobMsg = ("All %d nearby mobs blocked in buildings (waiting)..."):format(skippedNearby)
				else
					lastMobMsg = ("No %s nearby"):format(getHuntFilterLabel())
				end
				task.wait(0.55)
				continue
			end

			local chosen = targets[1]
			-- Prefer first nearby target (within +30m of nearest) that already has an open attack spot with LOS
			local _, isRangedBest = pickBestWeaponTool(false)
			local hasEvilBlast = LocalPlayer:GetAttribute("EyePatchOn") == true and (tonumber(LocalPlayer:GetAttribute("EyeLevel")) or 0) >= 5
			local wantDistInit = ((isRangedBest or hasEvilBlast) and math.clamp(mobConfig.EngageDist, 6, 45) or 5.2)
			local chosenSpot: Vector3? = nil
			local chosenClear = false
			local singleApproachDir = Vector3.new(0, 0, 1)

			for i = 1, math.min(5, #targets) do
				local cand = targets[i]
				if cand.dist > targets[1].dist + 45 then
					break
				end
				local deltaC = Vector3.new(root.Position.X - cand.root.Position.X, 0, root.Position.Z - cand.root.Position.Z)
				local prefC = (deltaC.Magnitude > 0.4 and deltaC.Unit or Vector3.new(0, 0, 1))
				local spotC, clearC, dirC = findBestAttackSpot(char, root, cand.model, cand.root, prefC, wantDistInit, not (isRangedBest or hasEvilBlast))
				if clearC and spotC then
					chosen = cand
					chosenSpot = spotC
					chosenClear = true
					singleApproachDir = dirC
					break
				elseif i == 1 then
					chosenSpot = spotC
					chosenClear = clearC
					singleApproachDir = dirC
				end
			end

			local targetModel = chosen.model
			local targetHum = chosen.hum
			local targetRoot = chosen.root
			lastMobMsg = ("Locking %s (%.0fm)"):format(chosen.displayName, chosen.dist)

			local engageStart = os.clock()
			local lastHuntStepClock = engageStart
			local lastSeenHp = targetHum.Health
			local lastDamageClock = engageStart
			local firingStartedClock: number? = nil
			local noLosSinceClock: number? = nil
			local retargetAttempts = 0
			local lastRepositionClock = 0
			local forceMeleeClose = false
			local activeSpot: Vector3? = chosenSpot
			local activeSpotClear = chosenClear
			local lastMobPosSnapshot = targetRoot.Position

			while mobConfig.AutoHunt and myToken == huntToken and not destroyed
				and targetModel.Parent and targetHum.Health > 0 and targetRoot.Parent
				and os.clock() - engageStart < 35
			do
				local nowStep = os.clock()
				local stepDt = math.clamp(nowStep - lastHuntStepClock, 0.03, 0.25)
				lastHuntStepClock = nowStep
				char, hum, root = getCharParts()
				if not char or not hum or not root or hum.Health <= 0 then
					break
				end

				-- Track actual HP damage dealt to detect wall-blocked or invincible trapped mobs fast
				local hpNow = targetHum.Health
				if hpNow < lastSeenHp - 0.05 then
					lastSeenHp = hpNow
					lastDamageClock = nowStep
					retargetAttempts = 0
					forceMeleeClose = false
				end

				local mobPos = targetRoot.Position
				local safeOk = isSafePointInWorld(mobPos, false)
				if not safeOk then
					lastMobMsg = "Skipped unsafe Void/Space mob"
					markMobSkipped(targetModel)
					break
				end

				local _, isRangedNow = pickBestWeaponTool(false)
				local hasBlastNow = LocalPlayer:GetAttribute("EyePatchOn") == true and (tonumber(LocalPlayer:GetAttribute("EyeLevel")) or 0) >= 5
				local wantDist = (((isRangedNow or hasBlastNow) and not forceMeleeClose) and math.clamp(mobConfig.EngageDist, 6, 45) or 5.0)

				-- Re-evaluate vantage spot if missing, mob moved >4 studs, LOS lost while standing, or 0 damage for >0.95s
				local distToSpot = (activeSpot and (activeSpot - root.Position).Magnitude or 999)
				local currentLosOk = activeSpotClear
				if distToSpot <= 4.5 then
					currentLosOk = hasClearShotToTarget(root.Position, targetModel, targetRoot, char)
				end
				local stalledOnShot = (firingStartedClock ~= nil) and ((nowStep - math.max(firingStartedClock :: number, lastDamageClock)) >= 0.95)
				local mobMoved = (mobPos - lastMobPosSnapshot).Magnitude >= 4.0

				if (not activeSpot) or mobMoved or (distToSpot <= 4.5 and not currentLosOk) or (stalledOnShot and nowStep - lastRepositionClock >= 0.85) then
					lastMobPosSnapshot = mobPos
					lastRepositionClock = nowStep
					if stalledOnShot then
						retargetAttempts += 1
						-- Tighten distance gradually on retry so character steps past outer walls/pillars into the room
						wantDist = (retargetAttempts == 1 and math.min(wantDist, 9.5) or 4.8)
						if retargetAttempts >= 2 then
							forceMeleeClose = true
						end
					end

					local newSpot, newClear, newDir = findBestAttackSpot(char, root, targetModel, targetRoot, singleApproachDir, wantDist, forceMeleeClose or not (isRangedNow or hasBlastNow))
					activeSpot = newSpot
					activeSpotClear = newClear
					singleApproachDir = newDir

					if newClear then
						noLosSinceClock = nil
					elseif not noLosSinceClock then
						noLosSinceClock = nowStep
					end

					-- Bail out quickly if mob has 0 clear LOS anywhere and melee/stalled checks fail
					if (not newSpot) or (not newClear and (nowStep - (noLosSinceClock :: number)) >= 1.6) or retargetAttempts >= 3 then
						markMobSkipped(targetModel)
						lastMobMsg = ("Skipped trapped mob in building: %s"):format(chosen.displayName)
						break
					end
				end

				-- Global zero-damage watchdog once in shooting phase (>3.2s with 0 HP loss)
				if firingStartedClock and (nowStep - math.max(firingStartedClock :: number, lastDamageClock)) >= 3.2 then
					markMobSkipped(targetModel)
					lastMobMsg = ("Skipped blocked mob (0 dmg): %s"):format(chosen.displayName)
					break
				end

				if not activeSpot then
					markMobSkipped(targetModel)
					lastMobMsg = ("Skipped unreachable mob: %s"):format(chosen.displayName)
					break
				end

				local toSpot = activeSpot - root.Position
				local spotDist = toSpot.Magnitude
				local didLongTeleport = false
				if spotDist > 3.2 then
					-- Check if straight travel path is blocked by building wall/roof OR is far -> Teleport cleanly to vantage spot
					local rpFwd = getLosRayParams(char)
					local pathDelta = (activeSpot + Vector3.new(0, 1.0, 0)) - (root.Position + Vector3.new(0, 1.0, 0))
					local pathHit = (pathDelta.Magnitude > 1.0 and workspace:Raycast(root.Position + Vector3.new(0, 1.0, 0), pathDelta, rpFwd) or nil)
					local pathBlocked = pathHit ~= nil and pathHit.Instance ~= nil and pathHit.Instance:IsA("BasePart") and isPartShotBlocker(pathHit.Instance :: BasePart, targetModel)

					if pathBlocked or spotDist > 34 then
						if spotDist > 110 then
							local sDone = false
							task.spawn(function()
								pcall(function()
									LocalPlayer:RequestStreamAroundAsync(activeSpot :: Vector3, 1.0)
								end)
								sDone = true
							end)
							local sEnd = os.clock() + 0.30
							while not sDone and os.clock() < sEnd and mobConfig.AutoHunt and myToken == huntToken and not destroyed do
								task.wait(0.03)
							end
						end
						if not mobConfig.AutoHunt or myToken ~= huntToken or destroyed then
							break
						end
						hum.Sit = false
						hum.PlatformStand = false
						root.Anchored = false
						root.AssemblyLinearVelocity = Vector3.zero
						root.AssemblyAngularVelocity = Vector3.zero
						local lookPt = Vector3.new(mobPos.X, activeSpot.Y, mobPos.Z)
						local destCF = ((lookPt - activeSpot).Magnitude > 0.3 and CFrame.lookAt(activeSpot, lookPt) or CFrame.new(activeSpot))
						char:PivotTo(destCF)
						root.AssemblyLinearVelocity = Vector3.zero
						root.AssemblyAngularVelocity = Vector3.zero
						if spotDist > 20 then
							didLongTeleport = true
						end
					else
						local stepDist = math.min(spotDist, 115 * stepDt)
						local nextPos = root.Position + toSpot.Unit * stepDist
						if isSafePointInWorld(nextPos, true) then
							hum.Sit = false
							hum.PlatformStand = false
							root.AssemblyLinearVelocity = Vector3.zero
							root.AssemblyAngularVelocity = Vector3.zero
							local lookPt = Vector3.new(mobPos.X, nextPos.Y, mobPos.Z)
							root.CFrame = ((lookPt - nextPos).Magnitude > 0.3 and CFrame.lookAt(nextPos, lookPt) or CFrame.new(nextPos))
						else
							markMobSkipped(targetModel)
							break
						end
					end
				else
					root.AssemblyLinearVelocity = Vector3.zero
					root.AssemblyAngularVelocity = Vector3.zero
					if math.abs(root.Position.Y - activeSpot.Y) > 1.5 and isSpotFreeOfSolidWall(Vector3.new(root.Position.X, activeSpot.Y, root.Position.Z), char, targetModel) then
						local adjPos = Vector3.new(root.Position.X, activeSpot.Y, root.Position.Z)
						local lookPt = Vector3.new(mobPos.X, adjPos.Y, mobPos.Z)
						root.CFrame = ((lookPt - adjPos).Magnitude > 0.3 and CFrame.lookAt(adjPos, lookPt) or CFrame.new(adjPos))
					end
				end

				-- Brief replication settle after a long teleport so Server sees the new clear-LOS spot before firing
				if didLongTeleport then
					task.wait(0.14)
					if not mobConfig.AutoHunt or myToken ~= huntToken or destroyed or not targetModel.Parent or targetHum.Health <= 0 then
						break
					end
					char, hum, root = getCharParts()
					if not char or not hum or not root or hum.Health <= 0 then
						break
					end
					root.AssemblyLinearVelocity = Vector3.zero
					root.AssemblyAngularVelocity = Vector3.zero
				end

				-- Only start/advance damage timer once actually in weapon position with clear shot or close pocket
				if (activeSpot - root.Position).Magnitude <= 5.5 then
					if not firingStartedClock then
						firingStartedClock = os.clock()
						lastDamageClock = os.clock()
					end
				end

				performAimAndShoot(targetModel, targetRoot, forceMeleeClose)
				local liveDist = (targetRoot.Position - root.Position).Magnitude
				lastMobMsg = ("%s %s (HP %.0f | %.0fm)"):format((activeSpotClear and "Shooting" or "Closing"), chosen.displayName, math.max(0, targetHum.Health), liveDist)
				task.wait((lowEndMode and 0.09 or 0.06))
			end

			currentAimModel = nil
			currentAimPart = nil
			if targetHum.Health <= 0 or not targetModel.Parent then
				skippedMobs[targetModel] = nil
				mobSkipCounts[targetModel] = nil
				killedCount += 1
				lastMobMsg = ("Defeated %s (#%d)"):format(chosen.displayName, killedCount)
				task.wait(0.08)
				sweepNearbyDrops(true, (targetRoot and targetRoot.Parent) and targetRoot.Position or nil)
				task.wait(0.12)
			end
		end
		if not mobConfig.AutoHunt then
			lastMobMsg = "Idle"
		end
		if not (mobConfig.AutoAim or mobConfig.AutoHunt) then
			uninstallAimHook()
		end
	end)
end

--====================================================
-- MISSION TRACKER & AUTO MISSION RUNNER (VOID-SAFE)
--====================================================
function Combat:GetActiveMissionInfo(): {
	source: string,
	title: string,
	goalType: string,
	goalText: string,
	have: number,
	need: number,
	item: string?,
	enemy: string?,
	dim: string?,
	id: string?,
	requiredDim: string?,
	requiredSuit: string?,
	suitOk: boolean,
	whereText: string,
	storyBlockedLv: number?,
}
	local gd = getGameData()
	local emptyInfo = {
		source = "None",
		title = "No Active Mission",
		goalType = "none",
		goalText = "Open GameData / Quest first",
		have = 0,
		need = 1,
		item = nil,
		enemy = nil,
		dim = nil,
		id = nil,
		requiredDim = nil,
		requiredSuit = nil,
		suitOk = true,
		whereText = "",
		storyBlockedLv = nil,
	}
	if not gd then
		return emptyInfo
	end

	local quest = decodeAttrTable("Quest")
	local bonus = decodeAttrTable("Bonus")
	local bag = decodeAttrTable("Bag")
	local totalQi = tonumber(LocalPlayer:GetAttribute("TotalQI")) or 0
	local geniusLv = (gd.GeniusLevel and gd.GeniusLevel(totalQi)) or (tonumber(LocalPlayer:GetAttribute("Genius")) or 1)

	local storyQ = (type(gd.Quests) == "table" and gd.Quests[quest.i or 1] or nil)
	local storyBlockedLv: number? = nil
	if storyQ and type(storyQ.goal) == "table" then
		if storyQ.goal.type == "research" and gd.ResearchById and gd.ResearchById[storyQ.goal.id] then
			local reqLv = gd.ResearchById[storyQ.goal.id].level or 1
			if geniusLv < reqLv then
				storyBlockedLv = reqLv
			end
		elseif storyQ.goal.type == "level" and storyQ.goal.n and geniusLv < storyQ.goal.n then
			storyBlockedLv = storyQ.goal.n
		end
	end

	local activeDef = nil
	local source = "Story"
	local have = 0
	if storyQ and not storyBlockedLv then
		activeDef = storyQ
		source = ("Story #%d"):format(tonumber(quest.i) or 1)
		have = tonumber(quest.n) or 0
	else
		local bonusDef = bonus.id and gd.DailyById and gd.DailyById[bonus.id]
		if bonusDef then
			activeDef = bonusDef
			source = "Bonus"
			have = tonumber(bonus.n) or 0
		elseif storyQ then
			activeDef = storyQ
			source = ("Story #%d (Need Lv %d)"):format(tonumber(quest.i) or 1, storyBlockedLv or geniusLv)
			have = tonumber(quest.n) or 0
		end
	end

	if not activeDef or type(activeDef.goal) ~= "table" then
		return emptyInfo
	end

	local g = activeDef.goal
	local need = tonumber(g.n) or 1
	local item = (g.item and tostring(g.item) or nil)
	local enemy = (g.enemy and tostring(g.enemy) or nil)
	local dim = (g.dim and tostring(g.dim) or nil)
	local gId = (g.id and tostring(g.id) or nil)

	local reqDim = dim
	if not reqDim and enemy then
		reqDim = ENEMY_DEFAULT_DIM[enemy]
	elseif not reqDim and item then
		reqDim = ITEM_REQUIRED_DIM[item]
	end

	local suitMeta = (item and WILD_SUITS[item] or nil)
	local reqSuit = (suitMeta and suitMeta.suit or nil)
	local suitOk = true
	if reqSuit then
		suitOk = (tonumber(bag[reqSuit]) or 0) > 0
	end

	local whereText = ""
	if (g.type == "harvest" or g.type == "craft") and item and type(gd.WhereToFind) == "function" then
		local okW, wRes = pcall(gd.WhereToFind, item)
		if okW and type(wRes) == "string" then
			whereText = wRes
		end
	end

	local gText = tostring(g.type)
	if g.type == "harvest" then
		gText = "Collect " .. tostring(item or "items")
	elseif g.type == "craft" then
		gText = "Craft " .. tostring(item or "item")
	elseif g.type == "kill" then
		gText = "Defeat " .. tostring(enemy or "enemies")
	elseif g.type == "research" then
		gText = "Research " .. tostring(gId or "")
	elseif g.type == "visit" then
		gText = "Visit " .. tostring(dim or "")
	elseif g.type == "build" then
		gText = "Build " .. tostring(gId or "")
	elseif g.type == "level" then
		gText = "Reach Genius Lv " .. tostring(need)
	end

	return {
		source = source,
		title = tostring(activeDef.name or "Mission"),
		goalType = tostring(g.type),
		goalText = gText,
		have = math.min(have, need),
		need = need,
		item = item,
		enemy = enemy,
		dim = dim,
		id = gId,
		requiredDim = reqDim,
		requiredSuit = reqSuit,
		suitOk = suitOk,
		whereText = whereText,
		storyBlockedLv = storyBlockedLv,
	}
end

local function releaseMissionSubModes()
	if ownedSubMode == "harvest" and matMod then
		matMod:SetMissionSafeFilter(false)
		matMod:SetAutoCollect(false)
	elseif ownedSubMode == "hunt" then
		mobConfig.AutoHunt = false
		huntToken += 1
	end
	ownedSubMode = nil
end

local function stepAutoMissionOnce(): (boolean, string)
	local info = Combat:GetActiveMissionInfo()
	if info.goalType == "none" then
		releaseMissionSubModes()
		return false, "No active mission found"
	end

	local curDim = tostring(LocalPlayer:GetAttribute("CurrentDimension") or "")
	local homeDim = tostring(LocalPlayer:GetAttribute("HomeDimension") or curDim)
	local inOrbit = LocalPlayer:GetAttribute("InOrbit") == true

	if inOrbit and info.goalType ~= "planet" and info.goalType ~= "harvestplanet" and info.goalType ~= "orbit" then
		releaseMissionSubModes()
		if missionConfig.AutoTravelWorld and matMod then
			local destWorld = (info.requiredDim and info.requiredDim ~= "") and info.requiredDim or homeDim
			if type(matMod.TravelToWorldId) == "function" then
				local okT, msgT = matMod:TravelToWorldId(destWorld)
				if okT then
					return true, "Returned from Orbit: " .. tostring(msgT)
				end
			end
			if type(matMod.ForceSendHomeNow) == "function" then
				local okH, msgH = matMod:ForceSendHomeNow()
				return okH, tostring(msgH)
			end
		end
		return false, "In Space Orbit - Force Home or land safely first"
	end

	-- Safety gate & Auto World Travel: travel via PlanetTravel bypass or PortalGun when mission requires another world
	if info.requiredDim and info.requiredDim ~= "" then
		local targetDim = info.requiredDim
		local isHomeMatch = (targetDim == "C137" or targetDim == "Earth") and (curDim == homeDim or curDim == "")
		if not isHomeMatch and curDim ~= targetDim then
			releaseMissionSubModes()
			local pg = LocalPlayer:FindFirstChild("PlayerGui")
			local pgui = pg and pg:FindFirstChild("PortalGunUI")
			local tdVal = pgui and pgui:FindFirstChild("TargetDimension")
			if tdVal and tdVal:IsA("StringValue") then
				tdVal.Value = targetDim
			end
			if missionConfig.AutoTravelWorld and matMod and type(matMod.TravelToWorldId) == "function" then
				local okTravel, msgTravel = matMod:TravelToWorldId(targetDim)
				if okTravel then
					return true, ("Traveled to [%s]: %s"):format(targetDim, tostring(msgTravel))
				end
				return false, ("Need travel to [%s]: %s"):format(targetDim, tostring(msgTravel))
			end
			return false, ("Need Portal to [%s] first (Void-safe pause)"):format(targetDim)
		end
	end

	-- Safety gate: suit requirement for Volcano / Snow / Caves
	if info.requiredSuit and not info.suitOk and not missionConfig.AllowUnsafeBiomes then
		releaseMissionSubModes()
		if autoMod then
			local canCraftSuit, missingMat, reason, recId = autoMod:GetCraftReadinessForItem(info.requiredSuit)
			if canCraftSuit and recId then
				if missionConfig.AutoQuickBench and matMod then
					matMod:QuickInteract("workbench")
				end
				local okC, msgC = autoMod:CraftOnce(recId)
				return okC, "Crafting safety suit: " .. tostring(msgC)
			elseif missingMat and missionConfig.AutoCollectMats and matMod then
				matMod:SetMissionSafeFilter(true)
				matMod:SetSelectedItem(missingMat)
				matMod:SetAutoCollect(true)
				ownedSubMode = "harvest"
				if stateSyncCallback then task.defer(stateSyncCallback) end
				return true, ("Farming %s for %s"):format(missingMat, info.requiredSuit)
			end
			return false, ("Need %s before entering hazard (%s)"):format(info.requiredSuit, tostring(reason))
		end
		return false, ("Need %s before entering hazard"):format(info.requiredSuit)
	end

	-- Handle each Goal Type accurately
	if info.goalType == "harvest" and info.item then
		if mobConfig.AutoHunt then
			mobConfig.AutoHunt = false
			huntToken += 1
		end
		if matMod then
			matMod:SetMissionSafeFilter(true)
			if missionConfig.AutoTravelWorld and type(matMod.SetAutoCrossPlanet) == "function" then
				matMod:SetAutoCrossPlanet(true)
			end
			matMod:SetSelectedItem(info.item)
			matMod:SetAutoCollect(true)
			ownedSubMode = "harvest"
			if stateSyncCallback then task.defer(stateSyncCallback) end
			return true, ("Harvesting %s (%d/%d)"):format(info.item, info.have, info.need)
		end
	elseif info.goalType == "harvestplanet" and matMod then
		if mobConfig.AutoHunt then
			mobConfig.AutoHunt = false
			huntToken += 1
		end
		matMod:SetMissionSafeFilter(true)
		if type(matMod.SetAutoCrossPlanet) == "function" then
			matMod:SetAutoCrossPlanet(true)
		end
		matMod:SetSelectedItem(info.item or "ALL")
		matMod:SetAutoCollect(true)
		ownedSubMode = "harvest"
		if stateSyncCallback then task.defer(stateSyncCallback) end
		return true, ("Off-world harvesting %s (%d/%d)"):format(tostring(info.item or "materials"), info.have, info.need)
	elseif (info.goalType == "visit" or info.goalType == "planet" or info.goalType == "travel") and matMod then
		releaseMissionSubModes()
		local destWorld = tostring(info.dim or info.id or info.requiredDim or "")
		if destWorld ~= "" and type(matMod.TravelToWorldId) == "function" then
			local okV, msgV = matMod:TravelToWorldId(destWorld)
			return okV, ("Mission Travel (%s): %s"):format(destWorld, tostring(msgV))
		end
		return false, "Mission destination unknown"
	elseif info.goalType == "build" and info.id and autoMod then
		releaseMissionSubModes()
		if type(autoMod.GetBuildingReadiness) == "function" then
			local canBuild, missMat, missRes, buildReason = autoMod:GetBuildingReadiness(info.id)
			if canBuild then
				local okB, msgB = autoMod:BuildOnce(info.id)
				return okB, ("Building %s: %s"):format(tostring(info.id), tostring(msgB))
			elseif missRes and missRes ~= "" then
				local okR, msgR = autoMod:RunResearchOnce(missRes)
				return okR, ("Researching prerequisite %s for %s: %s"):format(missRes, tostring(info.id), tostring(msgR))
			elseif missMat and missMat ~= "" then
				local canCraftMat, _, _, recId = autoMod:GetCraftReadinessForItem(missMat)
				if canCraftMat and recId then
					if missionConfig.AutoQuickBench and matMod then
						matMod:QuickInteract("workbench")
					end
					local okC, msgC = autoMod:CraftOnce(recId)
					return okC, ("Crafting %s for %s: %s"):format(missMat, tostring(info.id), tostring(msgC))
				elseif missionConfig.AutoCollectMats and matMod then
					matMod:SetMissionSafeFilter(true)
					if missionConfig.AutoTravelWorld and type(matMod.SetAutoCrossPlanet) == "function" then
						matMod:SetAutoCrossPlanet(true)
					end
					matMod:SetSelectedItem(missMat)
					matMod:SetAutoCollect(true)
					ownedSubMode = "harvest"
					if stateSyncCallback then task.defer(stateSyncCallback) end
					return true, ("Farming %s for building %s"):format(missMat, tostring(info.id))
				end
			end
			return false, ("Cannot build %s yet: %s"):format(tostring(info.id), tostring(buildReason))
		else
			return autoMod:BuildOnce(info.id)
		end
	elseif info.goalType == "kill" and info.enemy then
		if matMod then
			matMod:SetAutoCollect(false)
		end
		mobConfig.HuntFilter = info.enemy
		mobConfig.HuntFilters = { [info.enemy] = true }
		mobConfig.HuntFilterList = { info.enemy }
		if not mobConfig.AutoAim then
			mobConfig.AutoAim = true
		end
		if not mobConfig.AutoHunt then
			mobConfig.AutoHunt = true
			huntToken += 1
			startAutoHuntLoop(huntToken)
		end
		refreshRuntimeLoop()
		ownedSubMode = "hunt"
		if stateSyncCallback then task.defer(stateSyncCallback) end
		return true, ("Hunting %s (%d/%d)"):format(info.enemy, info.have, info.need)
	elseif info.goalType == "craft" and info.item and autoMod then
		releaseMissionSubModes()
		local canCraft, missingMat, reason, recId = autoMod:GetCraftReadinessForItem(info.item)
		if canCraft and recId then
			autoMod:SetCraftQuantity(math.max(1, info.need - info.have))
			local okC, msgC = autoMod:CraftOnce(recId)
			return okC, msgC
		elseif reason == "Need Workbench" and missionConfig.AutoQuickBench and recId and matMod then
			local okW = matMod:QuickInteract("workbench")
			if okW then
				autoMod:SetCraftQuantity(math.max(1, info.need - info.have))
				return autoMod:CraftOnce(recId)
			end
		elseif missingMat and missionConfig.AutoCollectMats and matMod then
			matMod:SetMissionSafeFilter(true)
			matMod:SetSelectedItem(missingMat)
			matMod:SetAutoCollect(true)
			ownedSubMode = "harvest"
			if stateSyncCallback then task.defer(stateSyncCallback) end
			return true, ("Collecting missing %s for craft"):format(missingMat)
		end
		return false, tostring(reason or "Cannot craft mission item yet")
	elseif info.goalType == "research" and info.id and autoMod then
		releaseMissionSubModes()
		local okR, msgR = autoMod:RunResearchOnce(info.id)
		return okR, msgR
	elseif info.goalType == "job" and matMod then
		-- Find nearest NPC with TalkPrompt/JobPrompt in current dimension
		local _, _, root = getCharParts()
		if root then
			local bestPrompt: ProximityPrompt? = nil
			local bestPos: Vector3? = nil
			local bestDist = 450
			for _, npc in ipairs(CollectionService:GetTagged("NPC")) do
				if npc:IsDescendantOf(workspace) then
					local pr = npc:FindFirstChildWhichIsA("ProximityPrompt", true)
					if pr and pr.Enabled then
						local p = npc:FindFirstChild("HumanoidRootPart") or npc:FindFirstChildWhichIsA("BasePart")
						if p and p:IsA("BasePart") then
							local safeOk = isSafePointInWorld(p.Position, false)
							local d = (p.Position - root.Position).Magnitude
							if safeOk and d < bestDist then
								bestDist = d
								bestPrompt = pr
								bestPos = p.Position
							end
						end
					end
				end
			end
			if bestPrompt and bestPos then
				local char = LocalPlayer.Character
				if char then
					char:PivotTo(CFrame.new(bestPos + Vector3.new(0, 2, -4)))
					task.wait(0.1)
					local fireFn = rawget(_G, "fireproximityprompt")
					if type(fireFn) == "function" then
						pcall(fireFn, bestPrompt)
					else
						pcall(function() bestPrompt:InputHoldBegin() task.wait(0.25) bestPrompt:InputHoldEnd() end)
					end
					return true, "Talked to Odd Job NPC"
				end
			end
		end
		return false, "No Odd Job NPC nearby"
	elseif info.goalType == "level" then
		if mobConfig.HuntFilter ~= "ALL" or not mobConfig.HuntFilters["ALL"] then
			mobConfig.HuntFilter = "ALL"
			mobConfig.HuntFilters = { ALL = true }
			mobConfig.HuntFilterList = { "ALL" }
		end
		if not mobConfig.AutoHunt then
			mobConfig.AutoHunt = true
			huntToken += 1
			startAutoHuntLoop(huntToken)
			refreshRuntimeLoop()
			ownedSubMode = "hunt"
		end
		return true, ("Farming IQ for Genius Lv %d"):format(info.need)
	end

	releaseMissionSubModes()
	return false, ("Manual step needed: %s"):format(info.goalText)
end

--====================================================
-- PUBLIC API
--====================================================
function Combat:SetAntiVoid(enabled: boolean)
	guardConfig.AntiVoid = enabled
	if enabled then
		local _, hum, root = getCharParts()
		if hum and root and hum.Health > 0 and not hum.SeatPart and hum.FloorMaterial ~= Enum.Material.Air then
			if isSafePointInWorld(root.Position, false) then
				lastSafeGroundCF = root.CFrame
				lastSafeGroundDim = LocalPlayer:GetAttribute("CurrentDimension")
			end
		end
	end
	refreshRuntimeLoop()
end

function Combat:SetAutoHeal(enabled: boolean, thresholdPct: number?)
	if thresholdPct ~= nil then
		self:SetHealAtPct(thresholdPct)
	end
	guardConfig.AutoHeal = enabled
	refreshRuntimeLoop()
end

function Combat:SetHealAtPct(pct: number)
	guardConfig.HealAtPct = math.clamp(math.round(pct), 15, 95)
end

function Combat:SetAutoEscapeHome(enabled: boolean, thresholdPct: number?)
	if thresholdPct ~= nil then
		self:SetEscapeAtPct(thresholdPct)
	end
	guardConfig.AutoEscapeHome = enabled
	refreshRuntimeLoop()
end

function Combat:SetAutoEscapeDimension(enabled: boolean, thresholdPct: number?)
	self:SetAutoEscapeHome(enabled, thresholdPct)
end

function Combat:SetEscapeAtPct(pct: number)
	guardConfig.EscapeAtPct = math.clamp(math.round(pct), 10, 80)
end

local function triggerAntiAfkPulse()
	if destroyed or not guardConfig.AntiAfk then
		return
	end
	antiAfkCount += 1
	pcall(function()
		local vu = game:GetService("VirtualUser")
		local cam = workspace.CurrentCamera
		local cf = (cam and cam.CFrame or CFrame.new())
		vu:CaptureController()
		vu:ClickButton2(Vector2.new(0, 0), cf)
		vu:Button2Down(Vector2.new(0, 0), cf)
		task.delay(0.05, function()
			pcall(function()
				vu:Button2Up(Vector2.new(0, 0), cf)
			end)
		end)
	end)
	pcall(function()
		local vim = game:GetService("VirtualInputManager")
		vim:SendMouseMoveEvent(1, 1, game)
	end)
	pcall(function()
		local cam = workspace.CurrentCamera
		if cam then
			local orig = cam.CFrame
			cam.CFrame = orig * CFrame.Angles(0, 0.0001, 0)
			task.delay(0.03, function()
				if cam and cam.Parent then
					cam.CFrame = orig
				end
			end)
		end
	end)
end

function Combat:SetAntiAfk(enabled: boolean)
	guardConfig.AntiAfk = enabled == true
	antiAfkToken += 1
	local myToken = antiAfkToken

	if antiAfkIdledConn then
		antiAfkIdledConn:Disconnect()
		antiAfkIdledConn = nil
	end

	if not guardConfig.AntiAfk then
		for _, c in ipairs(antiAfkPrevConns) do
			pcall(function()
				if type(c.Enable) == "function" then
					c:Enable()
				end
			end)
		end
		table.clear(antiAfkPrevConns)
		return
	end

	-- 1) Disable built-in Roblox Idled disconnect connections on executors with getconnections
	pcall(function()
		local gc = rawget(_G, "getconnections")
		if not gc and getgenv then
			gc = getgenv().getconnections
		end
		if type(gc) == "function" then
			for _, conn in ipairs(gc(LocalPlayer.Idled)) do
				if conn and type(conn.Disable) == "function" then
					table.insert(antiAfkPrevConns, conn)
					pcall(function()
						conn:Disable()
					end)
				end
			end
		end
	end)

	-- 2) Connect Idled listener to immediately reset idle timer via VirtualUser & VirtualInputManager
	antiAfkIdledConn = LocalPlayer.Idled:Connect(function()
		if guardConfig.AntiAfk and not destroyed then
			triggerAntiAfkPulse()
		end
	end)

	-- 3) Lightweight periodic pulse every 150s (zero frame-time cost, preserves AFK chair seating)
	triggerAntiAfkPulse()
	task.spawn(function()
		while guardConfig.AntiAfk and myToken == antiAfkToken and not destroyed do
			task.wait(150)
			if guardConfig.AntiAfk and myToken == antiAfkToken and not destroyed then
				triggerAntiAfkPulse()
			end
		end
	end)
end

function Combat:IsAntiAfkEnabled(): boolean
	return guardConfig.AntiAfk == true
end

function Combat:SetAntiAFK(enabled: boolean)
	self:SetAntiAfk(enabled)
end

function Combat:EnableAllGameProtections(): (boolean, string)
	local pt = ReplicatedStorage:FindFirstChild("ProtectionToggle")
	if not pt or not pt:IsA("RemoteFunction") then
		return false, "ProtectionToggle remote not found"
	end
	local okCall, okRes, msgRes = pcall(function()
		return pt:InvokeServer("all", nil, true)
	end)
	if not okCall then
		return false, "Error: " .. tostring(okRes)
	end
	if okRes == false then
		return false, tostring(msgRes or "No unlocked protections yet")
	end
	return true, "Enabled all unlocked protections"
end

function Combat:SetAutoAim(enabled: boolean, rangeStuds: number?)
	if rangeStuds ~= nil then
		self:SetAimRange(rangeStuds)
	end
	mobConfig.AutoAim = enabled == true
	if enabled then
		installAimHook()
		aimAcc = aimInterval
		stepAutoAim(aimInterval)
	end
	refreshRuntimeLoop()
end

function Combat:SetAimRange(studs: number)
	mobConfig.AimRange = math.clamp(math.round(studs), 25, 300)
end

function Combat:SetEngageDistance(studs: number)
	mobConfig.EngageDist = math.clamp(math.round(studs), 6, 45)
end

function Combat:SetMobEsp(enabled: boolean)
	mobConfig.MobEsp = enabled
	if enabled then
		updateMobEsp()
	else
		clearMobEsp()
	end
	refreshRuntimeLoop()
end

function Combat:SetAutoPickupDrops(enabled: boolean)
	mobConfig.AutoPickupDrops = enabled
end

function Combat:SetHuntFilters(enemyIds: { string })
	local cleanSet: { [string]: boolean } = {}
	local cleanList: { string } = {}
	local hasAll = false
	for _, raw in ipairs(enemyIds) do
		local id = tostring(raw or "")
		if id ~= "" and not cleanSet[id] then
			if id == "ALL" then
				hasAll = true
			end
			cleanSet[id] = true
			table.insert(cleanList, id)
		end
	end
	if #cleanList == 0 or (hasAll and #cleanList == 1) then
		mobConfig.HuntFilters = { ALL = true }
		mobConfig.HuntFilterList = { "ALL" }
		mobConfig.HuntFilter = "ALL"
	else
		if hasAll then
			cleanSet["ALL"] = nil
			local filtered: { string } = {}
			for _, id in ipairs(cleanList) do
				if id ~= "ALL" then
					table.insert(filtered, id)
				end
			end
			cleanList = filtered
		end
		mobConfig.HuntFilters = cleanSet
		mobConfig.HuntFilterList = cleanList
		mobConfig.HuntFilter = cleanList[1] or "ALL"
	end
	if mobConfig.MobEsp then
		updateMobEsp()
	end
end

function Combat:SetHuntFilter(enemyId: string)
	self:SetHuntFilters({ (enemyId and enemyId ~= "") and enemyId or "ALL" })
end

function Combat:GetHuntFilters(): { string }
	return table.clone(mobConfig.HuntFilterList)
end

function Combat:SetLockCameraOnAim(enabled: boolean)
	mobConfig.LockCameraOnAim = enabled == true
end

function Combat:SetNoOverheat(enabled: boolean)
	mobConfig.NoOverheat = enabled == true
	if mobConfig.NoOverheat then
		local chNow = LocalPlayer.Character
		clearWeaponHeat(chNow, chNow and chNow:FindFirstChildOfClass("Tool") or nil)
	end
	refreshHeatHooks()
	refreshRuntimeLoop()
end

function Combat:SetAutoHunt(enabled: boolean, maxDist: number?)
	if maxDist ~= nil then
		mobConfig.MaxHuntDist = math.clamp(math.round(maxDist), 100, 5000)
	end
	mobConfig.AutoHunt = enabled == true
	huntToken += 1
	if enabled then
		installAimHook()
		startAutoHuntLoop(huntToken)
	else
		lastMobMsg = "Idle"
	end
	refreshRuntimeLoop()
end

function Combat:GetEnemyFilterOptions(): ({ string }, { [string]: string })
	local gd = getGameData()
	local options = { "All Hostile Mobs" }
	local labelToId: { [string]: string } = { ["All Hostile Mobs"] = "ALL" }
	if gd and type(gd.Enemies) == "table" then
		local temp = {}
		for id, meta in pairs(gd.Enemies) do
			local dName = (type(meta) == "table" and meta.name) and tostring(meta.name) or tostring(id)
			local label = ("%s [%s]"):format(dName, tostring(id))
			table.insert(temp, { label = label, id = tostring(id) })
		end
		table.sort(temp, function(a, b) return a.label < b.label end)
		for _, item in ipairs(temp) do
			table.insert(options, item.label)
			labelToId[item.label] = item.id
		end
	end
	return options, labelToId
end

function Combat:SetAutoMission(enabled: boolean)
	missionConfig.AutoEnabled = enabled
	missionToken += 1
	local myToken = missionToken
	if not enabled then
		releaseMissionSubModes()
		lastMissionMsg = "Disabled"
		return
	end
	task.spawn(function()
		while missionConfig.AutoEnabled and myToken == missionToken and not destroyed do
			local ok, msg = stepAutoMissionOnce()
			lastMissionMsg = msg
			task.wait((ok and 1.5 or 2.2))
		end
	end)
end

function Combat:RunMissionStepOnce(): (boolean, string)
	local ok, msg = stepAutoMissionOnce()
	lastMissionMsg = msg
	return ok, msg
end

function Combat:SetMissionAutoCollectMats(enabled: boolean)
	missionConfig.AutoCollectMats = enabled
end

function Combat:SetMissionAutoQuickBench(enabled: boolean)
	missionConfig.AutoQuickBench = enabled
end

function Combat:SetMissionAllowUnsafeBiomes(enabled: boolean)
	missionConfig.AllowUnsafeBiomes = enabled
end

function Combat:SetMissionAutoTravelWorld(enabled: boolean)
	missionConfig.AutoTravelWorld = enabled == true
end

function Combat:GetToggleStates(): { [string]: boolean }
	return {
		AntiVoid = guardConfig.AntiVoid,
		AutoHeal = guardConfig.AutoHeal,
		AutoEscapeHome = guardConfig.AutoEscapeHome,
		AntiAfk = guardConfig.AntiAfk,
		AutoAim = mobConfig.AutoAim,
		LockCameraOnAim = mobConfig.LockCameraOnAim,
		NoOverheat = mobConfig.NoOverheat,
		AutoHunt = mobConfig.AutoHunt,
		MobEsp = mobConfig.MobEsp,
		AutoMission = missionConfig.AutoEnabled,
	}
end

function Combat:GetCombatStatusText(): string
	local char, hum = getCharParts()
	local hpStr = hum and ("%d/%d (%.0f%%)"):format(math.floor(hum.Health), math.floor(hum.MaxHealth), (hum.Health / math.max(1, hum.MaxHealth)) * 100) or "N/A"
	local now = os.clock()
	if now - cachedStatusMobsClock >= 0.65 then
		cachedStatusMobsClock = now
		cachedStatusMobs = (scanMobs(mobConfig.HuntFilters, mobConfig.MaxHuntDist, false))
	end
	local mobs = cachedStatusMobs
	local nearestStr = mobs[1] and ("%s (%.0fm)"):format(mobs[1].displayName, mobs[1].dist) or "None"
	local aimModeLabel = mobConfig.LockCameraOnAim and "CameraLock" or "Silent"
	return ("HP: %s | Mobs: %d | Nearest: %s | Filter: %s\nGuardian: Void=%s Heal=%s Home=%s AFK=%s\nAim (%s): %s | Heat: %s | Farm: %s"):format(
		hpStr,
		#mobs,
		nearestStr,
		getHuntFilterLabel(),
		guardConfig.AntiVoid and "ON" or "OFF",
		guardConfig.AutoHeal and "ON" or "OFF",
		guardConfig.AutoEscapeHome and "ON" or "OFF",
		guardConfig.AntiAfk and ("ON (%d)"):format(antiAfkCount) or "OFF",
		aimModeLabel,
		(mobConfig.AutoAim or mobConfig.AutoHunt) and "ACTIVE" or "OFF",
		mobConfig.NoOverheat and "NoHeat" or "Std",
		lastMobMsg
	)
end

function Combat:GetMissionStatusText(): string
	local info = self:GetActiveMissionInfo()
	local curDim = tostring(LocalPlayer:GetAttribute("CurrentDimension") or "?")
	local safetyNote = "Safe"
	if info.requiredDim and info.requiredDim ~= "" and info.requiredDim ~= curDim then
		local homeDim = tostring(LocalPlayer:GetAttribute("HomeDimension") or curDim)
		if not ((info.requiredDim == "C137" or info.requiredDim == "Earth") and curDim == homeDim) then
			safetyNote = "Need Portal: " .. info.requiredDim
		end
	elseif info.requiredSuit and not info.suitOk then
		safetyNote = "Need Suit: " .. info.requiredSuit
	end
	return ("%s: %s (%d/%d)\nGoal: %s | Safety: %s\nStatus: %s"):format(
		info.source,
		info.title,
		info.have,
		info.need,
		info.goalText,
		safetyNote,
		lastMissionMsg
	)
end

function Combat:StopAll()
	guardConfig.AntiVoid = false
	guardConfig.AutoHeal = false
	guardConfig.AutoEscapeHome = false
	mobConfig.AutoAim = false
	mobConfig.LockCameraOnAim = false
	mobConfig.NoOverheat = false
	mobConfig.AutoHunt = false
	mobConfig.MobEsp = false
	missionConfig.AutoEnabled = false
	huntToken += 1
	missionToken += 1
	disconnectHeatHooks()
	table.clear(skippedMobs)
	table.clear(mobSkipCounts)
	releaseMissionSubModes()
	clearMobEsp()
	uninstallAimHook()
	refreshRuntimeLoop()
end

function Combat:Destroy()
	destroyed = true
	self:SetAntiAfk(false)
	self:StopAll()
end

return Combat

end)()

-- === MAIN CONTROLLER ===

local HttpService = game:GetService("HttpService")

Automation:SetDependencies(Material)
Combat:SetDependencies(Material, Automation)

Material:SetSelectedItems({ "ALL" })
Material:SetMoveMode("Teleport")
Material:SetLootDelay(0.04)
Material:SetMaxDistance(15000)
Material:SetAutoCrossPlanet(false)

-- Anti-AFK is always enabled automatically on script startup
Combat:SetAntiAfk(true)
Combat:SetNoOverheat(false)

local COLOR_OK = Color3.fromRGB(52, 211, 153)
local COLOR_WARN = Color3.fromRGB(251, 191, 36)
local COLOR_ERR = Color3.fromRGB(248, 113, 113)
local COLOR_INFO = Color3.fromRGB(56, 189, 248)
local COLOR_FROST = Color3.fromRGB(125, 211, 252)
local COLOR_PURPLE = Color3.fromRGB(192, 132, 252)

local Window = ZeroSnowUI:CreateWindow({
	Name = "ZeroSnowHub",
	Subtitle = "PortalGenuis",
	ToggleKey = Enum.KeyCode.RightShift,
	DisplayOrder = 500,
})

local function notify(title: string, content: string, color: Color3?, duration: number?)
	Window:Notify({
		Title = title,
		Content = content,
		Duration = duration or 2.5,
		Color = color,
	})
end

Automation:SetNotifyCallback(notify)
Material:SetNotifyCallback(notify)
Combat:SetNotifyCallback(notify)

Automation:SetMenuVisibilityHook(function(_show: boolean?): boolean
	return Window:IsVisible()
end)

Automation:SetMenuLabHooks(function(durationOrFalse: any)
	Window:SetSyntheticClickBlock(durationOrFalse)
end, function(x: number, y: number): boolean
	return Window:IsPointInMenu(x, y)
end)

--====================================================
-- WORKSPACE STATE MANAGER (ZeroSnowHub Folder & Auto-Reset on Delete)
--====================================================
local function resolveExecFsFn(name: string): any
	local okGenv, genv = pcall(function()
		return getgenv and getgenv()
	end)
	if okGenv and type(genv) == "table" and type(genv[name]) == "function" then
		return genv[name]
	end
	local raw = rawget(_G, name)
	if type(raw) == "function" then
		return raw
	end
	local okFenv, fenv = pcall(function()
		return getfenv and getfenv(0)
	end)
	if okFenv and type(fenv) == "table" and type(fenv[name]) == "function" then
		return fenv[name]
	end
	return nil
end

local execMakeFolder = resolveExecFsFn("makefolder")
local execIsFolder = resolveExecFsFn("isfolder")
local execIsFile = resolveExecFsFn("isfile")
local execWriteFile = resolveExecFsFn("writefile")
local execDelFile = resolveExecFsFn("delfile")
local execDelFolder = resolveExecFsFn("delfolder")

local hasExecFs = (type(execMakeFolder) == "function" and type(execIsFolder) == "function" and type(execWriteFile) == "function")

local function makefolder(path: string)
	if type(execMakeFolder) == "function" then
		pcall(execMakeFolder, path)
	end
end

local function isfolder(path: string): boolean
	if type(execIsFolder) == "function" then
		local ok, res = pcall(execIsFolder, path)
		return ok and res == true
	end
	return false
end

local function isfile(path: string): boolean
	if type(execIsFile) == "function" then
		local ok, res = pcall(execIsFile, path)
		return ok and res == true
	end
	return false
end

local function writefile(path: string, content: string)
	if type(execWriteFile) == "function" then
		pcall(execWriteFile, path, content)
	end
end

local function delfile(path: string)
	if type(execDelFile) == "function" then
		pcall(execDelFile, path)
	end
end

local _isResetting = false
local workspaceFolderInitialized = false
local inGameWorkspaceInitialized = false

local featureStates = {
	AutoLoot = false,
	SelectedMaterial = "ALL",
	AutoHeal = false,
	AutoForceHome = false,
	AutoMission = false,
	AutoResearch = false,
	AutoBuyFinishResearch = false,
	AntiAFK = true,
}

local TOGGLE_FEATURE_ORDER = {
	"AutoLoot",
	"AutoHeal",
	"AutoForceHome",
	"AutoMission",
	"AutoResearch",
	"AutoBuyFinishResearch",
	"AntiAFK",
}

local uiControls: { [string]: any } = {}

local materialStatus: any
local missionStatus: any
local researchStatus: any

local drpSelectMaterials: any
local tglMatAutoCollect: any
local tglAutoHeal: any
local tglAutoEscapeHome: any
local tglAutoMission: any
local tglMissionUnsafe: any
local tglAutoResearch: any
local tglAutoBuyFinish: any
local tglAntiAfk: any

local function syncInGameWorkspaceMirror(activeCount: number)
	pcall(function()
		local mirror = workspace:FindFirstChild("ZeroSnowHub_Workspace")
		if not mirror then
			mirror = Instance.new("Folder")
			mirror.Name = "ZeroSnowHub_Workspace"
			mirror.Parent = workspace
		end
		mirror:SetAttribute("Hub", "ZeroSnowHub")
		mirror:SetAttribute("ActiveCount", activeCount)
		mirror:SetAttribute("SelectedMaterial", tostring(featureStates.SelectedMaterial or "ALL"))
		mirror:SetAttribute("DamageMultiplier", nil)
		mirror:SetAttribute("BossAndMobAura", nil)
		mirror:SetAttribute("ResetHint", "Delete ZeroSnowHub_Workspace or executor ZeroSnowHub folder to reset all features to default.")

		local enabledSub = mirror:FindFirstChild("EnabledFeatures")
		if not enabledSub then
			enabledSub = Instance.new("Folder")
			enabledSub.Name = "EnabledFeatures"
			enabledSub.Parent = mirror
		end
		local oldAuraMarker = enabledSub:FindFirstChild("BossAndMobAura.ON")
		if oldAuraMarker then
			oldAuraMarker:Destroy()
		end

		for _, featName in ipairs(TOGGLE_FEATURE_ORDER) do
			local isOn = featureStates[featName] == true
			mirror:SetAttribute(featName, isOn)
			local tagName = featName .. ".ON"
			local existing = enabledSub:FindFirstChild(tagName)
			if isOn then
				if not existing then
					local sv = Instance.new("StringValue")
					sv.Name = tagName
					sv.Value = "ENABLED"
					sv.Parent = enabledSub
				end
			elseif existing then
				existing:Destroy()
			end
		end
		inGameWorkspaceInitialized = true
	end)
end

local function syncWorkspaceFolderState()
	local activeCount = 0
	for _, featName in ipairs(TOGGLE_FEATURE_ORDER) do
		if featureStates[featName] == true then
			activeCount += 1
		end
	end

	syncInGameWorkspaceMirror(activeCount)

	if not hasExecFs then
		return
	end

	if not isfolder("ZeroSnowHub") then
		makefolder("ZeroSnowHub")
	end
	if not isfolder("ZeroSnowHub/assets") then
		makefolder("ZeroSnowHub/assets")
	end
	if not isfolder("ZeroSnowHub/EnabledFeatures") then
		makefolder("ZeroSnowHub/EnabledFeatures")
	end
	local oldAuraFlag = "ZeroSnowHub/EnabledFeatures/BossAndMobAura.ON.txt"
	if isfile(oldAuraFlag) then
		delfile(oldAuraFlag)
	end

	for _, featName in ipairs(TOGGLE_FEATURE_ORDER) do
		local flagFile = "ZeroSnowHub/EnabledFeatures/" .. featName .. ".ON.txt"
		if featureStates[featName] == true then
			writefile(
				flagFile,
				string.format(
					"Feature: %s\nStatus: ON\nSelectedMaterial: %s\nNote: Delete the ZeroSnowHub folder to reset all features to default.\n",
					featName,
					tostring(featureStates.SelectedMaterial or "ALL")
				)
			)
		else
			if isfile(flagFile) then
				delfile(flagFile)
			end
		end
	end

	local payload = {
		Hub = "ZeroSnowHub",
		FolderResetHint = "Delete the ZeroSnowHub folder at any time to reset all features to default.",
		ActiveCount = activeCount,
		Features = {
			AutoLoot = featureStates.AutoLoot == true,
			SelectedMaterial = tostring(featureStates.SelectedMaterial or "ALL"),
			AutoHeal = featureStates.AutoHeal == true,
			AutoForceHome = featureStates.AutoForceHome == true,
			AutoMission = featureStates.AutoMission == true,
			AutoResearch = featureStates.AutoResearch == true,
			AutoBuyFinishResearch = featureStates.AutoBuyFinishResearch == true,
			AntiAFK = featureStates.AntiAFK == true,
		},
	}

	local okJson, encoded = pcall(function()
		return HttpService:JSONEncode(payload)
	end)
	if okJson and type(encoded) == "string" then
		writefile("ZeroSnowHub/ActiveFeatures.json", encoded)
	end

	local readmeLines = {
		"============================================================",
		"               ZEROSNOWHUB - WORKSPACE STATUS               ",
		"============================================================",
		"Delete the ZeroSnowHub folder in your executor workspace to",
		"immediately reset all ZeroSnowHub features to their initial",
		"default state.",
		"------------------------------------------------------------",
		string.format("Active Features Count : %d", activeCount),
		string.format("Selected Material     : %s", tostring(featureStates.SelectedMaterial or "ALL")),
		"------------------------------------------------------------",
		string.format("[%-3s] AutoLoot", featureStates.AutoLoot and "ON" or "OFF"),
		string.format("[%-3s] AutoHeal", featureStates.AutoHeal and "ON" or "OFF"),
		string.format("[%-3s] AutoForceHome", featureStates.AutoForceHome and "ON" or "OFF"),
		string.format("[%-3s] AutoMission", featureStates.AutoMission and "ON" or "OFF"),
		string.format("[%-3s] AutoResearch", featureStates.AutoResearch and "ON" or "OFF"),
		string.format("[%-3s] AutoBuyFinishResearch", featureStates.AutoBuyFinishResearch and "ON" or "OFF"),
		string.format("[%-3s] AntiAFK", featureStates.AntiAFK and "ON" or "OFF"),
		"============================================================",
	}
	writefile("ZeroSnowHub/README_STATUS.txt", table.concat(readmeLines, "\n") .. "\n")
end

local function initWorkspaceFolder()
	if hasExecFs then
		makefolder("ZeroSnowHub")
		makefolder("ZeroSnowHub/assets")
		makefolder("ZeroSnowHub/EnabledFeatures")
		ZeroSnowUI:EnsureIconAsset(true)
		workspaceFolderInitialized = true
	end
	syncWorkspaceFolderState()
end

initWorkspaceFolder()

--====================================================
-- TAB 1: FARM
--====================================================
do
	local Tab = Window:CreateTab("Farm")

	Tab:CreateParagraph({
		Title = "Planet & Dimension Materials",
		Content = Material:GetPlanetMaterialsTableText(),
		AccentColor = COLOR_INFO,
	})

	Tab:CreateSection("Auto Loot")

	materialStatus = Tab:CreateParagraph({
		Title = "Status",
		Content = Material:GetStatusText(),
		FixedHeight = 54,
		AccentColor = COLOR_FROST,
	})

	local matOptions, matLabelToId = Material:GetMaterialOptions()
	drpSelectMaterials = Tab:CreateDropdown({
		Name = "Select Materials",
		Options = matOptions,
		CurrentOptions = matOptions[1] and { matOptions[1] } or nil,
		MultiSelect = true,
		AllowEmpty = false,
		SearchPlaceholder = "Search materials...",
		Callback = function(selectedLabels: { string })
			if _isResetting then
				return
			end
			local ids: { string } = {}
			if type(selectedLabels) == "table" then
				for _, lbl in ipairs(selectedLabels) do
					table.insert(ids, matLabelToId[lbl] or lbl)
				end
			end
			if #ids == 0 then
				ids = { "ALL" }
			end
			Material:SetSelectedItems(ids)
			featureStates.SelectedMaterial = table.concat(ids, ",")
			syncWorkspaceFolderState()
			materialStatus:Set({ Content = Material:GetStatusText() })
		end,
	})
	uiControls.MaterialDropdown = drpSelectMaterials

	tglMatAutoCollect = Tab:CreateToggle({
		Name = "Auto Loot",
		CurrentValue = false,
		Callback = function(enabled: boolean)
			if _isResetting then
				return
			end
			featureStates.AutoLoot = (enabled == true)
			Material:SetMoveMode("Teleport")
			Material:SetAutoCrossPlanet(false)
			Material:SetAutoCollect(enabled)
			syncWorkspaceFolderState()
			materialStatus:Set({ Content = Material:GetStatusText() })
			notify("Auto Loot", enabled and "Enabled" or "Disabled", enabled and COLOR_OK or COLOR_ERR, 2)
		end,
	})
	uiControls.AutoLootToggle = tglMatAutoCollect

	Tab:CreateSection("Boss Auto Aim & Shoot")

	Tab:CreateButton({
		Name = "Equip / holster Boss Laser",
		AccentColor = COLOR_FROST,
		Callback = function()
			local player = game:GetService("Players").LocalPlayer
			local character = player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			if not humanoid or humanoid.Health <= 0 then
				return
			end
			local held = character:FindFirstChildOfClass("Tool")
			if held and held:HasTag("PvEBossGun") then
				humanoid:UnequipTools()
				return
			end
			local backpack = player:FindFirstChildOfClass("Backpack")
			if backpack then
				for _, item in backpack:GetChildren() do
					if item:IsA("Tool") and item:HasTag("PvEBossGun") then
						humanoid:EquipTool(item)
						return
					end
				end
			end
			notify("Boss Laser", "This server has not issued a Boss Laser to your inventory.", COLOR_WARN, 3)
		end,
	})

	Tab:CreateSection("Survival")

	tglAutoHeal = Tab:CreateToggle({
		Name = "Auto Heal (< 70% HP)",
		CurrentValue = false,
		Callback = function(enabled: boolean)
			if _isResetting then
				return
			end
			featureStates.AutoHeal = (enabled == true)
			Combat:SetAutoHeal(enabled, 70)
			syncWorkspaceFolderState()
			notify("Auto Heal", enabled and "Enabled" or "Disabled", enabled and COLOR_OK or COLOR_ERR, 2)
		end,
	})
	uiControls.AutoHealToggle = tglAutoHeal

	tglAutoEscapeHome = Tab:CreateToggle({
		Name = "Auto Force Home (< 30% HP)",
		CurrentValue = false,
		Callback = function(enabled: boolean)
			if _isResetting then
				return
			end
			featureStates.AutoForceHome = (enabled == true)
			Combat:SetAutoEscapeHome(enabled, 30)
			syncWorkspaceFolderState()
			notify("Auto Force Home", enabled and "Enabled" or "Disabled", enabled and COLOR_OK or COLOR_ERR, 2)
		end,
	})
	uiControls.AutoForceHomeToggle = tglAutoEscapeHome

	Tab:CreateSection("Mission")

	missionStatus = Tab:CreateParagraph({
		Title = "Mission Status",
		Content = Combat:GetMissionStatusText(),
		FixedHeight = 64,
		AccentColor = COLOR_WARN,
	})

	tglAutoMission = Tab:CreateToggle({
		Name = "Auto Mission",
		CurrentValue = false,
		Callback = function(enabled: boolean)
			if _isResetting then
				return
			end
			featureStates.AutoMission = (enabled == true)
			Combat:SetAutoMission(enabled)
			syncWorkspaceFolderState()
			missionStatus:Set({ Content = Combat:GetMissionStatusText() })
			notify("Auto Mission", enabled and "Enabled" or "Disabled", enabled and COLOR_OK or COLOR_ERR, 2)
		end,
	})
	uiControls.AutoMissionToggle = tglAutoMission

	tglMissionUnsafe = Tab:CreateToggle({
		Name = "Allow Hazard Biomes Without Suit",
		CurrentValue = false,
		Callback = function(enabled: boolean)
			if _isResetting then
				return
			end
			Combat:SetMissionAllowUnsafeBiomes(enabled)
		end,
	})

	Tab:CreateButton({
		Name = "Run 1 Mission Step",
		Callback = function()
			local ok, msg = Combat:RunMissionStepOnce()
			missionStatus:Set({ Content = Combat:GetMissionStatusText() })
			notify("Mission", msg, ok and COLOR_OK or COLOR_WARN, 2.5)
		end,
	})
end

Material:SetBeforeTeleportCallback(function()
	featureStates.AutoLoot = false
	tglMatAutoCollect:Set(false, true)
	syncWorkspaceFolderState()
end)

--====================================================
-- TAB 2: RESEARCH & CRAFT
--====================================================
do
	local Tab = Window:CreateTab("Research & Craft")

	Tab:CreateSection("Research")

	researchStatus = Tab:CreateParagraph({
		Title = "Research Status",
		Content = Automation:GetResearchStatusText(),
		FixedHeight = 58,
		AccentColor = COLOR_PURPLE,
	})

	tglAutoResearch = Tab:CreateToggle({
		Name = "Auto Research",
		CurrentValue = false,
		Callback = function(enabled: boolean)
			if _isResetting then
				return
			end
			featureStates.AutoResearch = (enabled == true)
			Automation:SetAutoResearch(enabled)
			syncWorkspaceFolderState()
			notify("Auto Research", enabled and "Enabled" or "Disabled", enabled and COLOR_OK or COLOR_ERR, 2)
		end,
	})
	uiControls.AutoResearchToggle = tglAutoResearch

	tglAutoBuyFinish = Tab:CreateToggle({
		Name = "Auto Buy Finish Research (Level Scaled)",
		CurrentValue = false,
		Callback = function(enabled: boolean)
			if _isResetting then
				return
			end
			featureStates.AutoBuyFinishResearch = (enabled == true)
			Automation:SetAutoBuyFinishResearch(enabled)
			syncWorkspaceFolderState()
			notify("Auto Finish Research", enabled and "Enabled (Level Scaled)" or "Disabled", enabled and COLOR_OK or COLOR_ERR, 2)
		end,
	})
	uiControls.AutoBuyFinishToggle = tglAutoBuyFinish

	Tab:CreateButton({
		Name = "Buy Finish Research Now (Level Scaled)",
		AccentColor = COLOR_PURPLE,
		BadgeText = "Buy",
		Callback = function()
			local ok, msg = Automation:BuyFinishResearchNow()
			researchStatus:Set({ Content = Automation:GetResearchStatusText() })
			notify("Finish Research", msg, ok and COLOR_OK or COLOR_WARN, 3)
		end,
	})

	Tab:CreateSection("Workbench")

	Tab:CreateButton({
		Name = "Teleport to Workbench",
		AccentColor = COLOR_INFO,
		BadgeText = "TP",
		Callback = function()
			local ok, msg = Material:TeleportToWorkbench(true)
			notify("Workbench", msg, ok and COLOR_OK or COLOR_WARN, 2.5)
		end,
	})

	Tab:CreateButton({
		Name = "Open Workbench Remotely",
		AccentColor = COLOR_OK,
		BadgeText = "Open",
		Callback = function()
			local ok, msg = Material:OpenWorkbench(true)
			if ok then
				Window:SetVisible(false)
				notify("Workbench", msg, COLOR_OK, 2.5)
			else
				notify("Workbench", msg, COLOR_WARN, 3)
			end
		end,
	})
end

--====================================================
-- TAB 3: CITADEL SHOP
--====================================================
do
	local Tab = Window:CreateTab("Citadel Shop")

	Tab:CreateSection("Citadel Shops")

	Tab:CreateButton({
		Name = "Schmeckle Market",
		AccentColor = COLOR_OK,
		BadgeText = "Market",
		Callback = function()
			local ok, msg = Automation:OpenCitadelShop("market", true)
			if ok then
				Window:SetVisible(false)
				notify("Schmeckle Market", msg, COLOR_OK, 2.5)
			else
				notify("Schmeckle Market", msg, COLOR_WARN, 3)
			end
		end,
	})

	Tab:CreateButton({
		Name = "Pawn Shop",
		AccentColor = COLOR_WARN,
		BadgeText = "Pawn",
		Callback = function()
			local ok, msg = Automation:OpenCitadelShop("pawn", true)
			if ok then
				Window:SetVisible(false)
				notify("Pawn Shop", msg, COLOR_OK, 2.5)
			else
				notify("Pawn Shop", msg, COLOR_WARN, 3)
			end
		end,
	})

	Tab:CreateButton({
		Name = "Serum Lab",
		AccentColor = COLOR_PURPLE,
		BadgeText = "Serum",
		Callback = function()
			local ok, msg = Automation:OpenCitadelShop("serum", true)
			if ok then
				Window:SetVisible(false)
				notify("Serum Lab", msg, COLOR_OK, 2.5)
			else
				notify("Serum Lab", msg, COLOR_WARN, 3)
			end
		end,
	})
end

--====================================================
-- TAB 4: HOME
--====================================================
do
	local Tab = Window:CreateTab("Home")

	Tab:CreateSection("Home")

	Tab:CreateButton({
		Name = "Home",
		AccentColor = COLOR_OK,
		BadgeText = "Home",
		Callback = function()
			local ok, msg = Material:SafeReturnEarthHouse()
			if not ok then
				notify("Home", msg, COLOR_WARN, 3)
			end
		end,
	})
end

--====================================================
-- RESET ALL FEATURES TO DEFAULT (On Folder Delete or Manual Reset)
--====================================================
local function refreshActiveTabStatus(tabName: string)
	if tabName == "Farm" then
		if materialStatus then
			materialStatus:Set({ Content = Material:GetStatusText() })
		end
		if missionStatus then
			missionStatus:Set({ Content = Combat:GetMissionStatusText() })
		end
	elseif tabName == "Research & Craft" then
		if researchStatus then
			researchStatus:Set({ Content = Automation:GetResearchStatusText() })
		end
	end
end

local function resetAllFeaturesToDefault(reason: string?)
	if _isResetting then
		return
	end
	_isResetting = true

	featureStates.AutoLoot = false
	featureStates.SelectedMaterial = "ALL"
	featureStates.AutoHeal = false
	featureStates.AutoForceHome = false
	featureStates.AutoMission = false
	featureStates.AutoResearch = false
	featureStates.AutoBuyFinishResearch = false
	featureStates.AntiAFK = true

	-- Turn OFF all active automation/combat states and restore initial defaults
	Material:SetAutoCollect(false)
	Material:SetSelectedItem("ALL")
	Material:SetSelectedItems({ "ALL" })
	Combat:SetNoOverheat(false)
	Combat:SetAutoHeal(false, 40)
	Combat:SetAutoEscapeHome(false, 25)
	Combat:SetAutoMission(false)
	Combat:SetMissionAllowUnsafeBiomes(false)
	Automation:SetAutoResearch(false)
	Automation:SetAutoBuyFinishResearch(false)
	Combat:SetAntiAfk(true)

	-- Visually reset all UI controls with silent = true
	if uiControls.AutoLootToggle then
		uiControls.AutoLootToggle:Set(false, true)
	end
	if uiControls.MaterialDropdown then
		uiControls.MaterialDropdown:Set("ALL", true)
	end
	if uiControls.AutoHealToggle then
		uiControls.AutoHealToggle:Set(false, true)
	end
	if uiControls.AutoForceHomeToggle then
		uiControls.AutoForceHomeToggle:Set(false, true)
	end
	if uiControls.AutoMissionToggle then
		uiControls.AutoMissionToggle:Set(false, true)
	end
	if tglMissionUnsafe then
		tglMissionUnsafe:Set(false, true)
	end
	if uiControls.AutoResearchToggle then
		uiControls.AutoResearchToggle:Set(false, true)
	end
	if uiControls.AutoBuyFinishToggle then
		uiControls.AutoBuyFinishToggle:Set(false, true)
	end
	if uiControls.AntiAfkToggle then
		uiControls.AntiAfkToggle:Set(true, true)
	end

	-- Recreate clean default ZeroSnowHub workspace folder & icon asset
	initWorkspaceFolder()
	refreshActiveTabStatus(Window:GetActiveTabName())

	_isResetting = false
	notify("ZeroSnowHub", reason or "Workspace folder deleted -> Reset all features to default!", COLOR_INFO, 3.5)
end

--====================================================
-- TAB 5: SETTINGS
--====================================================
do
	local Tab = Window:CreateTab("Settings")

	Tab:CreateSection("Settings")

	tglAntiAfk = Tab:CreateToggle({
		Name = "Anti-AFK",
		CurrentValue = true,
		Callback = function(enabled: boolean)
			if _isResetting then
				return
			end
			featureStates.AntiAFK = (enabled == true)
			Combat:SetAntiAfk(enabled)
			syncWorkspaceFolderState()
			notify("Anti-AFK", enabled and "Enabled" or "Disabled", enabled and COLOR_OK or COLOR_ERR, 2)
		end,
	})
	uiControls.AntiAfkToggle = tglAntiAfk

	Tab:CreateSection("Workspace Data (ZeroSnowHub)")

	Tab:CreateParagraph({
		Title = "Executor Workspace Folder",
		Content = "Folder: ZeroSnowHub (contains assets/zerosnow_icon_v2.png, ActiveFeatures.json, README_STATUS.txt, EnabledFeatures/*.ON.txt).\nDelete the ZeroSnowHub folder at any time to automatically reset all features to default.",
		AccentColor = COLOR_INFO,
	})

	Tab:CreateButton({
		Name = "Reset All Features to Default",
		AccentColor = COLOR_WARN,
		BadgeText = "Reset",
		Callback = function()
			if type(execDelFolder) == "function" and isfolder("ZeroSnowHub") then
				pcall(execDelFolder, "ZeroSnowHub")
			end
			resetAllFeaturesToDefault("Reset all features to initial default state!")
		end,
	})
end

--====================================================
-- STATUS REFRESH & LIFECYCLE (monitorThread 1.5s)
--====================================================
local monitorActive = true

Combat:SetStateSyncCallback(function()
	if not monitorActive or _isResetting then
		return
	end
	local lootOn = Material:IsAutoCollecting()
	featureStates.AutoLoot = lootOn
	tglMatAutoCollect:Set(lootOn, true)

	local st = Combat:GetToggleStates()
	featureStates.AutoHeal = st.AutoHeal == true
	featureStates.AutoForceHome = st.AutoEscapeHome == true
	featureStates.AutoMission = st.AutoMission == true
	tglAutoHeal:Set(st.AutoHeal, true)
	tglAutoEscapeHome:Set(st.AutoEscapeHome, true)
	tglAutoMission:Set(st.AutoMission, true)
	syncWorkspaceFolderState()
	refreshActiveTabStatus(Window:GetActiveTabName())
end)

Window:OnTabChanged(function(tabName: string)
	if not monitorActive then
		return
	end
	refreshActiveTabStatus(tabName)
end)

local homeKeyConn: RBXScriptConnection? = UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed or UserInputService:GetFocusedTextBox() then
		return
	end
	if input.KeyCode == Enum.KeyCode.Home then
		Material:ForceSendHomeNow()
	end
end)

local function unloadAll()
	monitorActive = false
	if homeKeyConn then
		homeKeyConn:Disconnect()
		homeKeyConn = nil
	end
	pcall(function()
		local mirror = workspace:FindFirstChild("ZeroSnowHub_Workspace")
		if mirror then
			mirror:Destroy()
		end
	end)
	Combat:Destroy()
	Material:Destroy()
	Automation:Destroy()
	Window:Destroy()
	if rawget(_G, "__ZeroSnowHubCleanup") == unloadAll then
		rawset(_G, "__ZeroSnowHubCleanup", nil)
	end
	if rawget(_G, "__ZeroSnowMenuCleanup") == unloadAll then
		rawset(_G, "__ZeroSnowMenuCleanup", nil)
	end
	if rawget(_G, "ZeroSnowHub") ~= nil then
		rawset(_G, "ZeroSnowHub", nil)
	end
end

rawset(_G, "__ZeroSnowHubCleanup", unloadAll)
rawset(_G, "__ZeroSnowMenuCleanup", unloadAll)
rawset(_G, "ZeroSnowHub", {
	Window = Window,
	Material = Material,
	Automation = Automation,
	Combat = Combat,
	ResetToDefault = resetAllFeaturesToDefault,
	Unload = unloadAll,
})

local monitorThread = task.spawn(function()
	while monitorActive do
		task.wait(1.5)
		if not monitorActive then
			break
		end
		if not _isResetting then
			if hasExecFs and workspaceFolderInitialized then
				if not isfolder("ZeroSnowHub") or not isfile("ZeroSnowHub/ActiveFeatures.json") then
					resetAllFeaturesToDefault("ZeroSnowHub folder deleted -> Reset to initial state!")
				end
			end
			if inGameWorkspaceInitialized and not workspace:FindFirstChild("ZeroSnowHub_Workspace") then
				resetAllFeaturesToDefault("ZeroSnowHub workspace folder removed -> Reset to initial state!")
			end
		end
		if monitorActive and Window:IsVisible() and not Window:IsMinimized() then
			if not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
				refreshActiveTabStatus(Window:GetActiveTabName())
			end
		end
	end
end)

notify("ZeroSnowHub", "PortalGenuis • Anti-AFK ON", COLOR_INFO, 2.5)
