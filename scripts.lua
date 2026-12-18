--[[
	PortalGenuis (LocalScript) - Powered by WindUI
	Lightweight single-file WindUI hub for Executors, DeltaX Mobile, and StarterPlayerScripts.
]]

if not game:IsLoaded() then
	game.Loaded:Wait()
end

do
	for _, key in ipairs({ "__WindUIHubCleanup", "__ZeroSnowHubCleanup", "__ZeroSnowMenuCleanup" }) do
		local fn = rawget(_G, key)
		if type(fn) == "function" then
			pcall(fn)
		end
	end
end

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local LocalPlayer = Players.LocalPlayer
while not LocalPlayer do
	Players:GetPropertyChangedSignal("LocalPlayer"):Wait()
	LocalPlayer = Players.LocalPlayer
end

local function loadWindUI(): any
	local function resolveGlobal(name: string): any
		local ok, genv = pcall(function() return getgenv and getgenv() end)
		if ok and type(genv) == "table" and genv[name] ~= nil then
			return genv[name]
		end
		return rawget(_G, name)
	end

	-- Destroy any stale WindUI ScreenGuis before reload (deduplicating identical roots)
	local containers: { Instance } = {}
	local seenRoots: { [Instance]: boolean } = {}
	local function addRoot(root: Instance?)
		if typeof(root) == "Instance" and not seenRoots[root] then
			seenRoots[root] = true
			table.insert(containers, root)
		end
	end
	local gethuiFn = resolveGlobal("gethui")
	if type(gethuiFn) == "function" then
		local okH, h = pcall(gethuiFn)
		if okH then addRoot(h) end
	end
	addRoot(LocalPlayer:FindFirstChildOfClass("PlayerGui"))
	pcall(function()
		addRoot(game:GetService("CoreGui"))
	end)
	for _, root in ipairs(containers) do
		for _, gName in ipairs({ "WindUI", "WindUI/Notifications", "WindUI/Dropdowns", "WindUI/Tooltips", "ZeroSnowHubGui", "OkaTHUBGui" }) do
			pcall(function()
				local f = root:FindFirstChild(gName)
				if f then f:Destroy() end
			end)
		end
	end

	local ls = resolveGlobal("loadstring") or loadstring
	assert(type(ls) == "function", "Executor does not support loadstring")

	-- Tier 1: In-memory compiled closure (~5ms, zero network & zero recompile)
	local cachedChunk = rawget(_G, "__WindUIChunk")
	if type(cachedChunk) == "function" then
		local ok, lib = pcall(cachedChunk)
		if ok and type(lib) == "table" and type(lib.CreateWindow) == "function" then
			return lib
		end
		rawset(_G, "__WindUIChunk", nil)
	end

	local isfileFn = resolveGlobal("isfile")
	local readfileFn = resolveGlobal("readfile")
	local writefileFn = resolveGlobal("writefile")
	local makefolderFn = resolveGlobal("makefolder")
	local isfolderFn = resolveGlobal("isfolder")
	local delfileFn = resolveGlobal("delfile")
	local cacheFolder = "WindUI_PortalGenuis"
	local cachePath = cacheFolder .. "/_windui_cache.lua"

	local function tryCompileAndRun(src: string, saveDisk: boolean): any?
		local ch = ls(src, "WindUI")
		if type(ch) == "function" then
			local ok, lib = pcall(ch)
			if ok and type(lib) == "table" and type(lib.CreateWindow) == "function" then
				rawset(_G, "__WindUIChunk", ch)
				if saveDisk and type(writefileFn) == "function" then
					task.spawn(function()
						pcall(function()
							if type(isfolderFn) == "function" and type(makefolderFn) == "function" then
								if not isfolderFn(cacheFolder) then makefolderFn(cacheFolder) end
							elseif type(makefolderFn) == "function" then
								pcall(makefolderFn, cacheFolder)
							end
							writefileFn(cachePath, src)
						end)
					end)
				end
				return lib
			end
		end
		return nil
	end

	-- Tier 2: Executor disk cache (zero network on fresh sessions)
	if type(isfileFn) == "function" and type(readfileFn) == "function" then
		local okExists, exists = pcall(isfileFn, cachePath)
		if okExists and exists then
			local okRead, diskSrc = pcall(readfileFn, cachePath)
			if okRead and type(diskSrc) == "string" and #diskSrc > 50000 then
				local lib = tryCompileAndRun(diskSrc, false)
				if lib then return lib end
			end
			if type(delfileFn) == "function" then
				pcall(delfileFn, cachePath)
			end
		end
	end

	-- Tier 3: Cold network fetch (first run only; cached asynchronously after load)
	local reqFn = resolveGlobal("request") or resolveGlobal("http_request")
	local function fetch(url: string): string?
		local ok, res = pcall(function() return game:HttpGet(url, true) end)
		if ok and type(res) == "string" and #res > 200 then return res end
		if type(reqFn) == "function" then
			local okR, resp = pcall(reqFn, { Url = url, Method = "GET" })
			if okR and type(resp) == "table" and type(resp.Body) == "string" and #resp.Body > 200 then
				return resp.Body
			end
		end
		return nil
	end

	local urls = {
		"https://raw.githubusercontent.com/Footagesus/WindUI/main/dist/main.lua",
		"https://github.com/Footagesus/WindUI/releases/latest/download/main.lua",
		"https://github.com/Footagesus/WindUI/releases/download/1.6.66/main.lua",
	}
	for _, url in ipairs(urls) do
		local src = fetch(url)
		if src then
			local lib = tryCompileAndRun(src, true)
			if lib then return lib end
		end
	end
	error("Failed to load WindUI library")
end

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
	-- Normalize display-formatted C-XXXX codes (e.g. C-239187 -> C239187, C-137 -> C137)
	local cDigits = string.match(cleanId, "^[Cc]%-(%d+)$")
	if cDigits then
		cleanId = "C" .. cDigits
	elseif cleanId == "Ex-01" then
		cleanId = "Ex01"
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

function Material:IsAutoCollecting(): boolean
	return config.AutoCollect == true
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

function Automation:SetCraftQuantity(qty: number)
	craftConfig.Quantity = math.clamp(math.round(qty), 1, 50)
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

--====================================================
-- STABLE ITEM DUPE / STASH SYNC, MONEY ($) & IQ BOOSTER SUITE
--====================================================
--====================================================
-- CITADEL SHOP (AUTO-STAND TRAVEL, BUY & OWNED SELL) + STASH/ECONOMY
--====================================================
local cachedMoneyData: any = nil
local moneyDataChecked = false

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

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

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
	AutoNoOverheat = false,
	ShotMultiplier = 1,
	MultiDameEnabled = false,
	MultiDameAutoAim = false,
	MultiGunCycle = false,
	BossAura = false,
	BossAuraRange = 85,
	AutoBoss = false,
	BossInteractBusy = false,
	BossFarmStatus = "None",
	AutoShootCombat = false,
	ManualFastAttack = false,
	ManualWeakpointAim = false,
	PauseOnRegen = true,
	AutoEquipGun = true,
	AuraUseMech = false,
	PvPEnabled = false,
	PvPAimEnabled = false,
	PvPAutoShoot = false,
	PvPRange = 250,
	PvPTargetUserId = 0,
	PvPAutoTurnOn = true,
	PvPSkipPartner = true,
	PvPAlwaysHead = true,
	PvPHasActiveTarget = false,
	LastPvPTargetName = "None",
	LastPvPOpenFireAt = 0,
	LastPvPOnFireAt = 0,
	FastAttack = false,
	FastAttackSpeed = 0.025,
	ManualMouseHeld = false,
	LastAuraTargetName = "None",
	PausedReason = "",
	RegenPauseUntil = 0,
	MechManualPauseUntil = 0,
	UserUnequippedForMech = false,
	LastScriptEquipAt = 0,
	Dodging = false,
	HoldingPortalGun = false,
	LockedAimPos = nil :: Vector3?,
	LockedAimPart = nil :: BasePart?,
	LockedOriginPos = nil :: Vector3?,
	LockedTargetModel = nil :: Model?,
	LockedTargetRoot = nil :: BasePart?,
	CapturedRemoteArgs = {} :: { [string]: any },
	CapturedByTool = {} :: { [string]: any },
	KnownToolRemotes = {} :: { [string]: any },
	LastCapturedRemoteTickByTool = {} :: { [string]: number },
	LastCapturedRemoteName = "None",
	LastCaptureSource = "None",
	HookStatus = "Init",
	TotalMultiShotsSent = 0,
	LastShotAt = 0,
	ActiveStreamCount = 0,
	GunCycleIdx = 0,
	LastGunCycleAt = 0,
	LastBootstrapAt = 0,
	LastActivatedSignalTick = 0,
	AuraHoldingActivated = false,
	AuraHeldTool = nil :: Tool?,
	LastAuraToolTapAt = 0,
	VirtualInputHooked = false,
	MultiBeamHookInstalled = false,
	MouseIndexHookInstalled = false,
	CursorOverUi = false,
	ModalUiOpen = false,
	LastUiCheckAt = 0,
	SkillPauseUntil = 0,
	ManualUnequipUntil = 0,
	_inMultiFire = 0,
	_inIndexHook = false,
	_inScriptActivate = 0,
	_nextShotSeq = 0,
}
local State = mobConfig
local GunOps: { [string]: any } = {
	cachedMouse = nil,
	uiRefreshCb = nil,
	lastUiRefreshAt = 0,
	scannedToolAt = setmetatable({}, { __mode = "k" }),
	isPointInMenuFn = nil,
	guiService = nil,
	viBeganConn = nil,
}
local PvPOps: { [string]: any } = {
	pvpToken = 0,
	fastHoldToken = 0,
}

local _burstRunning = false
local isBurstingShot = false
local bossAuraToken = 0
local ArmAimRemote = ReplicatedStorage:FindFirstChild("ArmAim")
local CyberArmRemote = ReplicatedStorage:FindFirstChild("CyberArm")
local EvilTechRemote = ReplicatedStorage:FindFirstChild("EvilTech")
local TimeKnifeRemote = ReplicatedStorage:FindFirstChild("TimeKnife")
local lastServerArmAimAt = 0
local lastArmToggleAt = 0
local lastArmStrikeAt = 0
local lastArmSlamAt = 0
local lastEvilHackAt = 0
local lastEvilBlastAt = 0
local lastTimeKnifeAt = 0
local burstToolConns: { RBXScriptConnection } = {}
local burstCharConn: RBXScriptConnection? = nil
local interactionConns: { RBXScriptConnection } = {}
local interactionCharConns: { RBXScriptConnection } = {}
local interactionWatchersInstalled = false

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
	TwinCannon = 11,
	AntimatterGun = 10,
	PrimeBlaster = 9,
	SpaceBethRifle = 8,
	EvilBlaster = 7,
	PlasmaShotgun = 6,
	GromflomiteBlaster = 5,
	DoofusPistol = 4,
	LaserGun = 3,
	LaserCutter = 2,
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
local lastSwingClock = 0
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
local ownedSubMode: string? = nil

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

function Combat:SetUiRefreshCallback(cb: () -> ())
	GunOps.uiRefreshCb = cb
end

function Combat:SetMenuPointCheck(cb: (number, number) -> boolean)
	GunOps.isPointInMenuFn = cb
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
	Zeus = true,
	EvilRick = true,
	EvilMorty = true,
}

local function isRaidBossModel(model: Instance): boolean
	if not model or not model:IsA("Model") then
		return false
	end
	return (model:GetAttribute("BossName") ~= nil)
		or (model:GetAttribute("BossHealth") ~= nil)
		or (model.Name == "RickPrime" or model.Name == "TheCollective" or model.Name == "Zeus" or model.Name == "EvilRick" or model.Name == "EvilMorty")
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

	local duoState = ReplicatedStorage:FindFirstChild("DuoBossState")
	local duoHpAttr: any = nil
	local duoMaxAttr: any = nil
	if duoState then
		if model.Name == "EvilRick" then
			local dState = duoState:GetAttribute("State")
			local dPhase = duoState:GetAttribute("Phase")
			local rPhase = duoState:GetAttribute("RickPhase")
			local rFight = duoState:GetAttribute("RickFighting")
			if dState == "cooldown" or dPhase == "Morty" or rPhase == "SHIELDED" or rPhase == "CONTROLLED" or rFight == false then
				return false, "", nil, nil, 0, 0, false, rPhase or dPhase or dState
			end
			duoHpAttr = duoState:GetAttribute("RickHP")
			duoMaxAttr = duoState:GetAttribute("RickMax")
			if bossPhase == nil then
				bossPhase = rPhase
			end
		elseif model.Name == "EvilMorty" then
			local dState = duoState:GetAttribute("State")
			local mPhase = duoState:GetAttribute("MortyPhase")
			local mFight = duoState:GetAttribute("MortyFighting")
			if dState == "cooldown" or mPhase == "SHIELDED" or mPhase == "CONTROLLED" or mFight == false then
				return false, "", nil, nil, 0, 0, false, mPhase or dState
			end
			duoHpAttr = duoState:GetAttribute("MortyHP")
			duoMaxAttr = duoState:GetAttribute("MortyMax")
			if bossPhase == nil then
				bossPhase = mPhase
			end
		end
	end

	local isBoss = (model:GetAttribute("BossName") ~= nil)
		or (model:GetAttribute("BossHealth") ~= nil)
		or CollectionService:HasTag(model, "Boss")
		or (model.Name == "RickPrime" or model.Name == "TheCollective" or model.Name == "EvilRick" or model.Name == "EvilMorty")

	local gd = getGameData()
	local EnemiesData = gd and gd.Enemies
	local isTaggedEnemy = CollectionService:HasTag(model, "Enemy") or CollectionService:HasTag(model, "Boss")
	local parentName = model.Parent and model.Parent.Name or ""
	local inEnemyFolder = (parentName == "Enemies" or parentName == "Mobs" or parentName == "Bosses")
	local hasEnemyAttr = model:GetAttribute("Enemy") ~= nil
		or model:GetAttribute("EnemyType") ~= nil
		or model:GetAttribute("EnemyId") ~= nil
		or model:GetAttribute("HuntTarget") ~= nil
		or model:GetAttribute("EnemyHP") ~= nil
	local enemyKey = tostring(model:GetAttribute("BossName") or model:GetAttribute("EnemyType") or model:GetAttribute("EnemyId") or model.Name)
	local knownInData = (EnemiesData and (EnemiesData[enemyKey] ~= nil or EnemiesData[model.Name] ~= nil)) or false

	if not (isBoss or isTaggedEnemy or hasEnemyAttr or knownInData or inEnemyFolder) then
		return false, "", nil, nil, 0, 0, false, bossPhase
	end

	local hum = model:FindFirstChildOfClass("Humanoid")
	local bossHpAttr = model:GetAttribute("BossHealth")
	if bossHpAttr == nil and duoHpAttr ~= nil then
		bossHpAttr = duoHpAttr
	end
	local bossMaxAttr = model:GetAttribute("BossMax")
	if bossMaxAttr == nil and duoMaxAttr ~= nil then
		bossMaxAttr = duoMaxAttr
	end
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
		if not container or depth > 4 then
			return
		end
		for _, ch in ipairs(container:GetChildren()) do
			if ch:IsA("Model") then
				if ch.Name:sub(1, 10) ~= "SmithHouse" and ch.Name ~= "CloneCapsules" and ch ~= LocalPlayer.Character then
					consider(ch)
					if depth < 4 and ch:GetAttribute("BossName") == nil and not ch:FindFirstChildOfClass("Humanoid") then
						scanContainerModels(ch, depth + 1)
					end
				end
			elseif ch:IsA("Folder") then
				scanContainerModels(ch, depth + 1)
			end
		end
	end

	for _, tagged in ipairs(CollectionService:GetTagged("Enemy")) do
		consider(tagged)
	end
	for _, tagged in ipairs(CollectionService:GetTagged("Boss")) do
		consider(tagged)
	end

	local raidContainers = {
		workspace:FindFirstChild("Dim_PrimeLair"),
		workspace:FindFirstChild("Dim_Collective"),
		workspace:FindFirstChild("Dim_Olympus"),
		workspace:FindFirstChild("Dim_EvilMorty"),
		workspace:FindFirstChild("Dim_Worldender"),
		workspace:FindFirstChild("Dim_UnityPlanet"),
		workspace:FindFirstChild("Enemies"),
		workspace:FindFirstChild("Mobs"),
		workspace:FindFirstChild("Bosses"),
		workspace:FindFirstChild("Dimensions"),
		workspace:FindFirstChild("AdminArena"),
	}
	for _, rc in ipairs(raidContainers) do
		if rc then
			scanContainerModels(rc, 1)
		end
	end

	local now = os.clock()
	if #out == 0 or (now - lastFallbackMobScanClock >= 0.45) then
		lastFallbackMobScanClock = now
		for _, ch in ipairs(workspace:GetChildren()) do
			if ch:IsA("Model") then
				if isRaidBossModel(ch) or ch:GetAttribute("Enemy") ~= nil or ch:GetAttribute("EnemyHP") ~= nil or ch:GetAttribute("EnemyType") ~= nil or ch:GetAttribute("EnemyId") ~= nil then
					consider(ch)
				elseif #out == 0 then
					consider(ch)
				end
				if ch.Name:sub(1, 4) == "Dim_" or ch.Name:sub(1, 5) == "Proc_" then
					if ch.Name ~= "Dim_PrimeLair" and ch.Name ~= "Dim_Collective" and ch.Name ~= "Dim_Olympus" and ch.Name ~= "Dim_EvilMorty" and ch.Name ~= "Dim_Worldender" and ch.Name ~= "Dim_UnityPlanet" then
						scanContainerModels(ch, 1)
					end
				end
			elseif ch:IsA("Folder") then
				if ch.Name ~= "Enemies" and ch.Name ~= "Mobs" and ch.Name ~= "Bosses" and ch.Name ~= "Dimensions" then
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

local function isPortalGunTool(tool: Tool?): boolean
	if not tool then
		return false
	end
	return tool.Name == "PortalGun" or tool.Name == "GoldenPortalGun" or tool.Name == "PortalGunJr"
end

local function deactivateHeldWeapon(char: Model?)
	if State.AuraHeldTool and State.AuraHeldTool.Parent then
		pcall(function()
			(State.AuraHeldTool :: Tool):Deactivate()
		end)
	end
	if char then
		local heldNow = char:FindFirstChildOfClass("Tool")
		if heldNow and heldNow ~= State.AuraHeldTool and heldNow:IsA("Tool") then
			local n = heldNow.Name
			if n ~= "PortalGun" and n ~= "GoldenPortalGun" and n ~= "PortalGunJr" then
				pcall(function()
					heldNow:Deactivate()
				end)
			end
		end
	end
	State.AuraHoldingActivated = false
	State.AuraHeldTool = nil
	pcall(function()
		LocalPlayer:SetAttribute("AimCenter", nil)
	end)
	if char then
		pcall(function()
			char:SetAttribute("EvilBlastUntil", nil)
			char:SetAttribute("EvilBlastDir", nil)
		end)
	end
end

local MODAL_SCREEN_NAMES: { [string]: boolean } = {
	Carnet = true,
	GameMenu = true,
	HUD = true,
	ShopUI = true,
	StashUI = true,
	BountyOfficeUI = true,
	Keypad = true,
	ScannerUI = true,
	ScannerArrayUI = true,
	PortalMachineUI = true,
	VehicleSelect = true,
	Trade = true,
	TradePick = true,
	TradeAsk = true,
	MortyUI = true,
	MortyGacha = true,
	MemoryViewer = true,
	MemoryView = true,
	MyMemories = true,
	GarageCustomUI = true,
	CosmeticsUI = true,
	AchievementsUI = true,
	DuoUI = true,
	FactionUI = true,
	Phone = true,
	TrialUI = true,
	CodesUI = true,
	HowToPlay = true,
	SocialUI = true,
}

function GunOps.isCursorOverUi(mxOpt: number?, myOpt: number?): boolean
	if destroyed then
		return false
	end
	local mx, my = mxOpt, myOpt
	if type(mx) ~= "number" or type(my) ~= "number" then
		local okM, pos = pcall(function()
			return UserInputService:GetMouseLocation()
		end)
		if not okM or not pos then
			return false
		end
		mx, my = pos.X, pos.Y
	end
	if type(GunOps.isPointInMenuFn) == "function" then
		local okW, inWind = pcall(GunOps.isPointInMenuFn, mx, my)
		if okW and inWind then
			return true
		end
	end
	local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return false
	end
	if not GunOps.guiService then
		pcall(function()
			GunOps.guiService = game:GetService("GuiService")
		end)
	end
	local insetY = 0
	local insetX = 0
	if GunOps.guiService then
		pcall(function()
			local tl = GunOps.guiService:GetGuiInset()
			insetX = tl.X
			insetY = tl.Y
		end)
	end
	local okG, objs = pcall(function()
		return pg:GetGuiObjectsAtPosition(mx - insetX, my - insetY)
	end)
	if okG and type(objs) == "table" then
		for _, obj in ipairs(objs) do
			if typeof(obj) == "Instance" and obj:IsA("GuiObject") and obj.Visible then
				if obj:IsA("GuiButton") or obj:IsA("TextBox") then
					return true
				end
				if obj.Active and obj.BackgroundTransparency < 0.90 and not (obj.Size.X.Scale >= 0.9 and obj.Size.Y.Scale >= 0.9) then
					return true
				end
			end
		end
	end
	return false
end

function GunOps.isGameModalOpen(): boolean
	if UserInputService:GetFocusedTextBox() ~= nil or LocalPlayer:GetAttribute("InMenu") == true then
		return true
	end
	local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return false
	end
	for _, gui in ipairs(pg:GetChildren()) do
		if gui:IsA("ScreenGui") and gui.Enabled and MODAL_SCREEN_NAMES[gui.Name] then
			if gui.Name == "GameMenu" then
				local shade = gui:FindFirstChild("MenuShade")
				if shade and shade:IsA("GuiObject") and shade.Visible then
					return true
				end
			else
				for _, ch in ipairs(gui:GetChildren()) do
					if ch:IsA("GuiObject") and ch.Visible and ch.Name ~= "TopBar" and ch.AbsoluteSize.Y > 140 then
						return true
					end
				end
			end
		end
	end
	return false
end

function GunOps.refreshUiBlockFlags(forceNow: boolean?)
	local now = os.clock()
	if not forceNow and (now - (State.LastUiCheckAt or 0)) < 0.06 then
		return
	end
	State.LastUiCheckAt = now
	State.CursorOverUi = GunOps.isCursorOverUi()
	State.ModalUiOpen = GunOps.isGameModalOpen()
end

local function isCombatYielded(char: Model?, _root: BasePart?): (boolean, string)
	if State.BossInteractBusy then
		return true, "Boss Prompt (E)"
	end
	if State.PauseOnRegen then
		local isRegenAttr = (char and char:GetAttribute("Regenerating") == true)
			or (LocalPlayer:GetAttribute("Regenerating") == true)
			or (char and char:GetAttribute("Crawling") == true)
			or (LocalPlayer:GetAttribute("Crawling") == true)
		if isRegenAttr then
			return true, "Regenerating"
		end
		if os.clock() < (State.RegenPauseUntil or 0) then
			return true, "Regen Grace"
		end
	end

	local held = char and char:FindFirstChildOfClass("Tool") or nil
	if held and held:IsA("Tool") then
		local tName = held.Name
		if tName == "SurgeonKit" or tName == "ArmorGoo" or tName == "JerryApple" or tName == "Beer" then
			return true, "Healing (" .. tName .. ")"
		end
		local collecting = (matMod and type(matMod.IsAutoCollecting) == "function" and matMod:IsAutoCollecting()) or false
		if not collecting and (tName == "PortalGun" or tName == "GoldenPortalGun" or tName == "PortalGunJr") then
			return true, "PortalGun Active"
		end
	end

	if char and (char:GetAttribute("MechGrab") == true or char:GetAttribute("MechClinging") == true) then
		return true, "Mech Grab/Cling"
	end
	local now = os.clock()
	if now < (State.MechManualPauseUntil or 0) then
		return true, "Mech Action"
	end
	if now < (State.SkillPauseUntil or 0) then
		return true, "Skill/UI Action"
	end
	if char and State.UserUnequippedForMech and char:GetAttribute("MechDeployed") == true and (not held) then
		return true, "Mech Unarmed"
	end
	if UserInputService:GetFocusedTextBox() ~= nil then
		return true, "Typing"
	end
	GunOps.refreshUiBlockFlags(false)
	if State.ModalUiOpen then
		return true, "Menu/UI Open"
	end

	return false, ""
end

local function disconnectInteractionWatchers()
	interactionWatchersInstalled = false
	for _, c in ipairs(interactionConns) do
		pcall(function() c:Disconnect() end)
	end
	table.clear(interactionConns)
	for _, c in ipairs(interactionCharConns) do
		pcall(function() c:Disconnect() end)
	end
	table.clear(interactionCharConns)
	if GunOps.viBeganConn then
		pcall(function() GunOps.viBeganConn:Disconnect() end)
		GunOps.viBeganConn = nil
	end
end

local function bindInteractionChar(char: Model?)
	for _, c in ipairs(interactionCharConns) do
		pcall(function() c:Disconnect() end)
	end
	table.clear(interactionCharConns)
	State.UserUnequippedForMech = false
	State.ManualUnequipUntil = 0
	if not char then
		return
	end

	table.insert(interactionCharConns, char:GetAttributeChangedSignal("Regenerating"):Connect(function()
		if State.PauseOnRegen and char:GetAttribute("Regenerating") == true then
			deactivateHeldWeapon(char)
		end
	end))
	table.insert(interactionCharConns, char:GetAttributeChangedSignal("MechDeployed"):Connect(function()
		if char:GetAttribute("MechDeployed") ~= true then
			State.UserUnequippedForMech = false
		end
	end))
	table.insert(interactionCharConns, char:GetAttributeChangedSignal("MechGrab"):Connect(function()
		if char:GetAttribute("MechGrab") == true then
			deactivateHeldWeapon(char)
		end
	end))
	table.insert(interactionCharConns, char:GetAttributeChangedSignal("MechClinging"):Connect(function()
		if char:GetAttribute("MechClinging") == true then
			deactivateHeldWeapon(char)
		end
	end))
	table.insert(interactionCharConns, char.ChildAdded:Connect(function(ch: Instance)
		if destroyed or not ch:IsA("Tool") then
			return
		end
		if (os.clock() - (State.LastScriptEquipAt or 0)) > 0.30 then
			State.UserUnequippedForMech = false
			State.ManualUnequipUntil = 0
		end
	end))
	table.insert(interactionCharConns, char.ChildRemoved:Connect(function(ch: Instance)
		if destroyed or not ch:IsA("Tool") then
			return
		end
		if (os.clock() - (State.LastScriptEquipAt or 0)) > 0.35 then
			local collecting = (matMod and type(matMod.IsAutoCollecting) == "function" and matMod:IsAutoCollecting()) or false
			if not collecting and (State.BossAura or State.AutoBoss or mobConfig.AutoHunt or State.PvPEnabled or State.FastAttack) then
				State.ManualUnequipUntil = math.max(State.ManualUnequipUntil or 0, os.clock() + 3.0)
				if char:GetAttribute("MechDeployed") == true then
					State.UserUnequippedForMech = true
					State.MechManualPauseUntil = math.max(State.MechManualPauseUntil or 0, os.clock() + 0.8)
				end
				deactivateHeldWeapon(char)
			end
		end
	end))
end

function GunOps.handleActionKey(kc: Enum.KeyCode)
	local char = LocalPlayer.Character
	local now = os.clock()
	if kc == Enum.KeyCode.R then
		if State.PauseOnRegen then
			State.RegenPauseUntil = math.max(State.RegenPauseUntil or 0, now + 3.2)
			deactivateHeldWeapon(char)
		end
	elseif kc == Enum.KeyCode.T then
		State.MechManualPauseUntil = math.max(State.MechManualPauseUntil or 0, now + 1.1)
		deactivateHeldWeapon(char)
	elseif (kc == Enum.KeyCode.F or kc == Enum.KeyCode.G or kc == Enum.KeyCode.X) and char and char:GetAttribute("MechDeployed") == true then
		State.MechManualPauseUntil = math.max(State.MechManualPauseUntil or 0, now + 1.25)
		deactivateHeldWeapon(char)
	elseif kc == Enum.KeyCode.N or kc == Enum.KeyCode.Backquote or kc == Enum.KeyCode.J or kc == Enum.KeyCode.Tab then
		State.ManualMouseHeld = false
		State.SkillPauseUntil = math.max(State.SkillPauseUntil or 0, now + 0.45)
		deactivateHeldWeapon(char)
		task.defer(function()
			GunOps.refreshUiBlockFlags(true)
		end)
	elseif kc == Enum.KeyCode.Q or kc == Enum.KeyCode.E or kc == Enum.KeyCode.C or kc == Enum.KeyCode.Z or kc == Enum.KeyCode.V or kc == Enum.KeyCode.F or kc == Enum.KeyCode.G or kc == Enum.KeyCode.X then
		State.SkillPauseUntil = math.max(State.SkillPauseUntil or 0, now + 0.65)
		deactivateHeldWeapon(char)
	end
end

local function ensureInteractionWatchers()
	if interactionWatchersInstalled or destroyed then
		return
	end
	interactionWatchersInstalled = true
	table.insert(interactionConns, UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if destroyed then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			GunOps.refreshUiBlockFlags(true)
			local chNow = LocalPlayer.Character
			local heldNow = chNow and chNow:FindFirstChildOfClass("Tool") or nil
			local hasCombatTool = heldNow and heldNow:IsA("Tool") and not isPortalGunTool(heldNow) and GunOps.HEAL_ITEM_SET[heldNow.Name] ~= true
			if hasCombatTool and not gameProcessed and not State.CursorOverUi and not State.ModalUiOpen and not UserInputService:GetFocusedTextBox() then
				State.ManualMouseHeld = true
			else
				State.ManualMouseHeld = false
			end
			return
		end
		if gameProcessed or UserInputService:GetFocusedTextBox() then
			return
		end
		GunOps.handleActionKey(input.KeyCode)
	end))
	table.insert(interactionConns, UserInputService.InputEnded:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			State.ManualMouseHeld = false
		end
	end))
	table.insert(interactionConns, UserInputService.WindowFocusReleased:Connect(function()
		State.ManualMouseHeld = false
	end))
	pcall(function()
		local viMod = ReplicatedStorage:FindFirstChild("VirtualInput")
		if viMod and viMod:IsA("ModuleScript") then
			local okReq, viTbl = pcall(require, viMod)
			if okReq and type(viTbl) == "table" and type(viTbl.began) == "function" then
				GunOps.viBeganConn = viTbl.began(function(inp: any, gp: boolean)
					if destroyed or gp then return end
					if inp and inp.Virtual == true and inp.KeyCode then
						GunOps.handleActionKey(inp.KeyCode)
					end
				end)
			end
		end
	end)
	bindInteractionChar(LocalPlayer.Character)
	table.insert(interactionConns, LocalPlayer.CharacterAdded:Connect(bindInteractionChar))
end

local function tryUseBestHeal(hpPct: number)
	local now = os.clock()
	local char, hum = getCharParts()
	local isAlreadyRegen = (char and char:GetAttribute("Regenerating") == true) or (LocalPlayer:GetAttribute("Regenerating") == true)
	if not isAlreadyRegen and (now - lastRegenClock >= 2.6) then
		lastRegenClock = now
		local reqRegen = ReplicatedStorage:FindFirstChild("RequestRegen")
		if reqRegen and reqRegen:IsA("RemoteEvent") then
			if State.PauseOnRegen then
				State.RegenPauseUntil = math.max(State.RegenPauseUntil or 0, now + 2.4)
				deactivateHeldWeapon(char)
			end
			GunOps.callUnwrapped(reqRegen.FireServer, reqRegen)
		end
	end

	local bag = decodeAttrTable("Bag")
	local bp = LocalPlayer:FindFirstChildOfClass("Backpack")
	local useItem = ReplicatedStorage:FindFirstChild("UseItem")

	for _, itemId in ipairs(HEAL_ITEMS) do
		if now - (lastItemClock[itemId] or 0) >= 5.0 then
			local inBag = (tonumber(bag[itemId]) or 0) > 0
			local toolObj = (char and char:FindFirstChild(itemId)) or (bp and bp:FindFirstChild(itemId))
			if inBag or toolObj then
				lastItemClock[itemId] = now
				if State.PauseOnRegen then
					State.RegenPauseUntil = math.max(State.RegenPauseUntil or 0, now + 1.6)
					deactivateHeldWeapon(char)
				end
				if useItem and useItem:IsA("RemoteEvent") then
					GunOps.callUnwrapped(useItem.FireServer, useItem, itemId)
				end
				if toolObj and toolObj:IsA("Tool") and char and hum and hum.Health > 0 then
					pcall(function()
						if toolObj.Parent ~= char then
							State.LastScriptEquipAt = os.clock()
							hum:EquipTool(toolObj)
						end
						toolObj:Activate()
						task.delay(0.18, function()
							if toolObj and toolObj.Parent then
								pcall(function() toolObj:Deactivate() end)
							end
						end)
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

	if not hum.SeatPart and hum.FloorMaterial ~= Enum.Material.Air and not inLava and exposure < 65 then
		local okSafe = isSafePointInWorld(root.Position, false)
		if okSafe then
			lastSafeGroundCF = root.CFrame
			lastSafeGroundDim = curDim
		end
	end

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

	if guardConfig.AutoHeal and hpPct <= guardConfig.HealAtPct then
		tryUseBestHeal(hpPct)
	end
end

local function getMobAimPart(targetModel: Model?, fallbackRoot: BasePart?): BasePart?
	if not targetModel or not targetModel.Parent then
		return nil
	end
	local head = targetModel:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		return head
	end
	local weak = targetModel:FindFirstChild("Weakpoint") or targetModel:FindFirstChild("Core")
	if weak and weak:IsA("BasePart") then
		return weak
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

function GunOps.resolveStore(): { [any]: any }
	local okG, genv = pcall(function()
		return getgenv and getgenv()
	end)
	if okG and type(genv) == "table" then
		return genv
	end
	return _G
end

function GunOps.ensureHookBus(): { [string]: any }
	local store = GunOps.resolveStore()
	local bus = rawget(store, "__ZeroSnowGunHookBus")
	if type(bus) ~= "table" then
		bus = {
			ncHooked = false,
			idxHooked = false,
			fnFireHooked = false,
			fnInvokeHooked = false,
			remoteHandler = nil,
			aimHandler = nil,
			activeThreads = setmetatable({}, { __mode = "k" }),
		}
		rawset(store, "__ZeroSnowGunHookBus", bus)
	elseif type(bus.activeThreads) ~= "table" then
		bus.activeThreads = setmetatable({}, { __mode = "k" })
	end
	return bus
end

function GunOps.wrapClosure(fn: any): any
	local ncc = resolveExecGlobalFn("newcclosure")
	if type(ncc) == "function" then
		local ok, wrapped = pcall(ncc, fn)
		if ok and type(wrapped) == "function" then
			return wrapped
		end
	end
	return fn
end

function GunOps.callUnwrapped(fn: any, ...: any): (boolean, ...any)
	State._inMultiFire = (State._inMultiFire or 0) + 1
	local res = table.pack(pcall(fn, ...))
	State._inMultiFire = math.max(0, (State._inMultiFire or 1) - 1)
	if res[1] then
		return true, table.unpack(res, 2, res.n)
	end
	return false, res[2]
end

function GunOps.bumpUiRefresh(forceNow: boolean?)
	local cb = GunOps.uiRefreshCb
	if type(cb) ~= "function" then
		return
	end
	local now = os.clock()
	if forceNow or (now - (GunOps.lastUiRefreshAt or 0) >= 0.32) then
		GunOps.lastUiRefreshAt = now
		task.defer(cb)
	end
end

function GunOps.updateHoldingPortalGun()
	local char = LocalPlayer.Character
	local held = char and char:FindFirstChildOfClass("Tool") or nil
	State.HoldingPortalGun = isPortalGunTool(held)
end

local function clearLockedAimState()
	currentAimModel = nil
	currentAimPart = nil
	State.LockedAimPos = nil
	State.LockedAimPart = nil
	State.LockedOriginPos = nil
	State.LockedTargetModel = nil
	State.LockedTargetRoot = nil
	local char = LocalPlayer.Character
	if char then
		pcall(function()
			char:SetAttribute("EvilBlastUntil", nil)
			char:SetAttribute("EvilBlastDir", nil)
		end)
	end
end

local function uninstallAimHook(forceRestore: boolean?)
	clearLockedAimState()
	pcall(function()
		LocalPlayer:SetAttribute("AimCenter", nil)
	end)
	local anyAimNeeded = (not forceRestore) and (State.PvPEnabled or State.BossAura or State.AutoBoss or mobConfig.AutoAim or mobConfig.AutoHunt or State.MultiDameAutoAim)
	if not anyAimNeeded then
		local bus = GunOps.ensureHookBus()
		bus.aimHandler = nil
		if ourAimLockFn and rawget(_G, "PG_AimLock") == ourAimLockFn then
			rawset(_G, "PG_AimLock", savedPrevAimLock)
		elseif typeof(rawget(_G, "PG_AimLock")) == "Vector3" then
			_G.PG_AimLock = nil
			rawset(_G, "PG_AimLock", nil)
		end
		pcall(function()
			local getrenvFn = resolveExecGlobalFn("getrenv")
			if type(getrenvFn) == "function" then
				local renv = getrenvFn()
				if type(renv) == "table" and type(renv._G) == "table" and renv._G.PG_AimLock == ourAimLockFn then
					renv._G.PG_AimLock = savedPrevAimLock
				end
			end
		end)
		if forceRestore then
			pcall(function()
				local viMod = ReplicatedStorage:FindFirstChild("VirtualInput")
				if viMod and viMod:IsA("ModuleScript") then
					local okReq, viTbl = pcall(require, viMod)
					if okReq and type(viTbl) == "table" and viTbl._zsOrigAim then
						viTbl.aim = viTbl._zsOrigAim
					end
				end
			end)
			State.VirtualInputHooked = false
		end
		ourAimLockFn = nil
		savedPrevAimLock = nil
	end
end

local function installAimHook()
	GunOps.updateHoldingPortalGun()
	if not ourAimLockFn then
		local existing = rawget(_G, "PG_AimLock")
		if existing ~= nil and type(existing) == "function" then
			savedPrevAimLock = existing
		end
		ourAimLockFn = function(): Vector3?
			local yNow, _ = isCombatYielded(LocalPlayer.Character, nil)
			if not destroyed and not State.HoldingPortalGun and not yNow then
				if typeof(State.LockedAimPos) == "Vector3" then
					return State.LockedAimPos
				end
				if (State.PvPEnabled or mobConfig.AutoAim or mobConfig.AutoHunt or State.BossAura or State.AutoBoss or State.MultiDameAutoAim) and currentAimModel and currentAimModel.Parent then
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

	if not (State.HoldingPortalGun and matMod and type(matMod.IsAutoCollecting) == "function" and matMod:IsAutoCollecting()) then
		_G.PG_AimLock = ourAimLockFn
		rawset(_G, "PG_AimLock", ourAimLockFn)

		pcall(function()
			local getrenvFn = resolveExecGlobalFn("getrenv")
			if type(getrenvFn) == "function" then
				local renv = getrenvFn()
				if type(renv) == "table" and type(renv._G) == "table" then
					renv._G.PG_AimLock = ourAimLockFn
				end
			end
		end)
	end

	pcall(function()
		local viMod = ReplicatedStorage:FindFirstChild("VirtualInput")
		if viMod and viMod:IsA("ModuleScript") then
			local okReq, viTbl = pcall(require, viMod)
			if okReq and type(viTbl) == "table" and type(viTbl.aim) == "function" then
				if not viTbl._zsOrigAim then
					viTbl._zsOrigAim = viTbl.aim
				end
				local origAim = viTbl._zsOrigAim
				pcall(function()
					local viEnv = getfenv and getfenv(origAim)
					if type(viEnv) == "table" and type(viEnv._G) == "table" then
						viEnv._G.PG_AimLock = ourAimLockFn
					end
				end)
				if not State.VirtualInputHooked then
					State.VirtualInputHooked = true
					viTbl.aim = function(...)
						local yNow, _ = isCombatYielded(LocalPlayer.Character, nil)
						if not destroyed and not State.HoldingPortalGun and not yNow then
							if typeof(State.LockedAimPos) == "Vector3" then
								return State.LockedAimPos
							end
							if ourAimLockFn then
								local locked = ourAimLockFn()
								if typeof(locked) == "Vector3" then
									return locked
								end
							end
						end
						return origAim(...)
					end
				end
			end
		end
	end)

	if not GunOps.cachedMouse then
		pcall(function()
			GunOps.cachedMouse = LocalPlayer:GetMouse()
		end)
	end
	local bus = GunOps.ensureHookBus()
	bus.aimHandler = function(self: any, key: any, origIndex: any)
		if destroyed or State._inIndexHook then
			return origIndex(self, key)
		end
		local mouseObj = GunOps.cachedMouse
		if not mouseObj or not rawequal(self, mouseObj) or State.HoldingPortalGun then
			return origIndex(self, key)
		end
		if key ~= "Hit" and key ~= "Target" and key ~= "Origin" and key ~= "UnitRay" then
			return origIndex(self, key)
		end
		local aimPos = State.LockedAimPos
		local hasAutoAimLock = State.PvPEnabled or State.BossAura or State.AutoBoss or mobConfig.AutoAim or mobConfig.AutoHunt or State.MultiDameAutoAim
		local aimActive = typeof(aimPos) == "Vector3" and hasAutoAimLock
		if not aimActive or State.ModalUiOpen or State.BossInteractBusy then
			return origIndex(self, key)
		end
		local now = os.clock()
		if now < (State.RegenPauseUntil or 0) or now < (State.MechManualPauseUntil or 0) or now < (State.SkillPauseUntil or 0) then
			return origIndex(self, key)
		end
		State._inIndexHook = true
		local yNow = (LocalPlayer:GetAttribute("Regenerating") == true) or (LocalPlayer:GetAttribute("Crawling") == true)
		if not yNow then
			local ch = LocalPlayer.Character
			if ch and (ch:GetAttribute("Regenerating") == true or ch:GetAttribute("MechGrab") == true or ch:GetAttribute("MechClinging") == true) then
				yNow = true
			end
		end
		State._inIndexHook = false
		if yNow then
			return origIndex(self, key)
		end

		if key == "Hit" then
			return CFrame.new(aimPos :: Vector3)
		elseif key == "Target" then
			local ap = State.LockedAimPart
			if ap then
				State._inIndexHook = true
				local okP, par = pcall(function()
					return ap.Parent
				end)
				State._inIndexHook = false
				if okP and par ~= nil then
					return ap
				end
			end
		elseif key == "Origin" then
			local orig = State.LockedOriginPos
			if typeof(orig) == "Vector3" and ((aimPos :: Vector3) - (orig :: Vector3)).Magnitude > 0.05 then
				return CFrame.lookAt(orig :: Vector3, aimPos :: Vector3)
			end
		elseif key == "UnitRay" then
			local orig = State.LockedOriginPos
			if typeof(orig) == "Vector3" and ((aimPos :: Vector3) - (orig :: Vector3)).Magnitude > 0.05 then
				return Ray.new(orig :: Vector3, ((aimPos :: Vector3) - (orig :: Vector3)).Unit)
			end
		end
		return origIndex(self, key)
	end

	if not bus.idxHooked then
		local hookmm = resolveExecGlobalFn("hookmetamethod")
		if type(hookmm) == "function" then
			pcall(function()
				local origIndex: any
				origIndex = hookmm(game, "__index", GunOps.wrapClosure(function(self: any, key: any)
					local h = bus.aimHandler
					if type(h) == "function" and type(origIndex) == "function" then
						return h(self, key, origIndex)
					end
					if type(origIndex) == "function" then
						return origIndex(self, key)
					end
					return nil
				end))
				if type(origIndex) == "function" then
					bus.idxHooked = true
				end
			end)
		end
	end
	State.MouseIndexHookInstalled = bus.idxHooked == true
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

GunOps.NON_COMBAT_REMOTES = {
	ArmAim = true,
	PoseEvent = true,
	FirePortal = true,
	PortalShot = true,
	PortalCrossed = true,
	PortalStatus = true,
	ClosePortals = true,
	ReloadFluid = true,
	RequestRegen = true,
	UseItem = true,
	InventorySync = true,
	SaveWaypoints = true,
	ClientError = true,
	TypingState = true,
	Sprint = true,
	HoloDash = true,
	ReflexArm = true,
	FallRagdollNow = true,
	GoHome = true,
	ClientTeleport = true,
	ShopAction = true,
	CraftItem = true,
	OpenCrafting = true,
	OpenStash = true,
	OpenCarnet = true,
	OpenGarageCustom = true,
	OpenScanner = true,
	OpenMainMenu = true,
	OpenKeypad = true,
	OpenBountyOffice = true,
	OpenMortyShop = true,
	ShowMemory = true,
	MemoryUpload = true,
	FXBatch = true,
	BlastFX = true,
	VerseFX = true,
	RaidFX = true,
	VoxelFX = true,
	HurtFX = true,
	BloodEvent = true,
	ElevatorFX = true,
	CraftFX = true,
	TeleportEffects = true,
	CurveFX = true,
	TimeStopFX = true,
	FlyFXEvent = true,
	ForceFieldFX = true,
	BunkerDimFX = true,
	ValhallaFX = true,
	Notify = true,
	QIGain = true,
	MoneyGain = true,
	TipSeen = true,
	SaveSettings = true,
	SaveSlots = true,
	TutorialEvent = true,
	BuildCutscene = true,
	CapsuleCutscene = true,
	IntroCutsceneEvent = true,
	BossIntro = true,
	PlayVoice = true,
	NPCSay = true,
	NPCDialog = true,
	VehicleSelectOpen = true,
	CruiserCall = true,
	CruiserHyper = true,
	SetPrivacy = true,
	TradeEvent = true,
	PollEvent = true,
	Agility = true,
	TravelStuck = true,
	ProtectionToggle = true,
	ShieldHit = true,
	CarHit = true,
	JetFlame = true,
	FlyImplant = true,
	MagicChalkDraw = true,
	ConstructionEvent = true,
	PhoneEvent = true,
	Trial = true,
	PrisonEscort = true,
	FactionPush = true,
	FilmFocus = true,
	HoloMenu = true,
	RaceEvent = true,
	DuoEvent = true,
	PlaceUI = true,
	PlaceAction = true,
	OmegaFilmEvent = true,
	RickEye = true,
	RickBounce = true,
	MarketOpen = true,
	SubmitCode = true,
	JoinNotice = true,
	QuestComplete = true,
	AdminWarn = true,
	AdminBanner = true,
	PlayWithSkin = true,
	PvPOn = true,
	HouseDefense = true,
	RidePath = true,
	CraftFinish = true,
	ProgressAction = true,
	MoneyAction = true,
	StashAction = true,
	DevAction = true,
	BlackBox = true,
	DimensionGift = true,
	JerryApp = true,
	Recode = true,
	PlanetTravel = true,
	CruiserHome = true,
	WeaponMods = true,
	PortalMachine = true,
	RedeemCode = true,
	BountyOffice = true,
	GunStyle = true,
	MemoryVaultFn = true,
	EvilScan = true,
	EyeScan = true,
	MortyFn = true,
	PortalColorFn = true,
	PortalSoundFn = true,
	JobAction = true,
	DuoFn = true,
	ResetSave = true,
	EmoteAction = true,
	DropItem = true,
	GiveItem = true,
	ToggleGear = true,
	DimensionScan = true,
	AdminAction = true,
	GarageConfig = true,
	MyHouse = true,
	NPCTalk = true,
	DailyGift = true,
	TradeFn = true,
	ButterBot = true,
	ReportBug = true,
	RequestVoice = true,
}

GunOps.HEAL_ITEM_SET = {
	SurgeonKit = true,
	ArmorGoo = true,
	JerryApple = true,
	Beer = true,
}

function GunOps.isGunTool(tool: Tool?): boolean
	if not tool or not tool:IsA("Tool") or isPortalGunTool(tool) then
		return false
	end
	local tName = tool.Name
	if MELEE_TOOLS[tName] ~= nil or GunOps.HEAL_ITEM_SET[tName] == true then
		return false
	end
	if RANGED_TOOLS[tName] ~= nil then
		return true
	end
	local low = string.lower(tName)
	if string.find(low, "gun") or string.find(low, "blaster") or string.find(low, "rifle")
		or string.find(low, "cannon") or string.find(low, "pistol") or string.find(low, "shotgun")
		or string.find(low, "laser") or string.find(low, "freeze") or string.find(low, "cutter")
		or string.find(low, "launcher")
	then
		return true
	end
	for _, d in ipairs(tool:GetDescendants()) do
		if (d:IsA("RemoteEvent") or d:IsA("RemoteFunction")) and not GunOps.NON_COMBAT_REMOTES[d.Name] then
			return true
		end
	end
	return false
end

function GunOps.getAllOwnedGuns(): { Tool }
	local char = LocalPlayer.Character
	local bp = LocalPlayer:FindFirstChildOfClass("Backpack")
	local list: { Tool } = {}
	local seen: { [Tool]: boolean } = {}
	local function addFrom(container: Instance?)
		if not container then
			return
		end
		for _, ch in ipairs(container:GetChildren()) do
			if ch:IsA("Tool") and not seen[ch] and GunOps.isGunTool(ch) then
				seen[ch] = true
				table.insert(list, ch)
			end
		end
	end
	addFrom(char)
	addFrom(bp)
	table.sort(list, function(a: Tool, b: Tool)
		local ra = RANGED_TOOLS[a.Name] or 0
		local rb = RANGED_TOOLS[b.Name] or 0
		if ra ~= rb then
			return ra > rb
		end
		return a.Name < b.Name
	end)
	return list
end

function GunOps.getToolMuzzleOrShoulderPos(char: Model?, root: BasePart?, held: Tool?): Vector3
	local fallback = (root and (root.Position + Vector3.new(0, 1.4, 0))) or Vector3.zero
	if held and char and held.Parent == char then
		for _, name in ipairs({ "Muzzle", "Tip", "Barrel", "FirePoint", "ShootPoint", "Nozzle" }) do
			local node = held:FindFirstChild(name, true)
			if node then
				if node:IsA("BasePart") and (not root or (node.Position - root.Position).Magnitude <= 14) then
					return node.Position
				elseif node:IsA("Attachment") and (not root or (node.WorldPosition - root.Position).Magnitude <= 14) then
					return node.WorldPosition
				end
			end
		end
		local handle = held:FindFirstChild("Handle")
		if handle and handle:IsA("BasePart") and (not root or (handle.Position - root.Position).Magnitude <= 12) then
			return handle.Position
		end
	end
	return fallback
end

function GunOps.getTargetAimPointAndPart(target: any, char: Model?, root: BasePart?): (Vector3, BasePart?)
	if target and target.model and target.model.Parent then
		local head = target.model:FindFirstChild("Head")
		if head and head:IsA("BasePart") and (Players:GetPlayerFromCharacter(target.model) ~= nil or State.PvPAlwaysHead and target.isPlayer) then
			return head.Position, head
		end
		local weak = target.model:FindFirstChild("Weakpoint") or target.model:FindFirstChild("Core")
		local torso = target.model:FindFirstChild("UpperTorso") or target.model:FindFirstChild("Torso") or target.model:FindFirstChild("HumanoidRootPart")
		local primary: BasePart? = (head and head:IsA("BasePart")) and head
			or ((weak and weak:IsA("BasePart")) and weak)
			or ((torso and torso:IsA("BasePart")) and torso)
			or getMobAimPart(target.model, target.root)

		if primary then
			if char and root and primary == head and torso and torso:IsA("BasePart") then
				local eyePos = root.Position + Vector3.new(0, 1.4, 0)
				local rp = getLosRayParams(char)
				local dHead = head.Position - eyePos
				if dHead.Magnitude > 1.2 then
					local hRes = workspace:Raycast(eyePos, dHead, rp)
					if hRes and hRes.Instance and hRes.Instance:IsA("BasePart") and isPartShotBlocker(hRes.Instance :: BasePart, target.model) then
						local dTorso = torso.Position - eyePos
						local tRes = workspace:Raycast(eyePos, dTorso, rp)
						local torsoBlocked = tRes and tRes.Instance and tRes.Instance:IsA("BasePart") and isPartShotBlocker(tRes.Instance :: BasePart, target.model)
						if not torsoBlocked then
							return torso.Position, torso
						end
					end
				end
			end
			return primary.Position, primary
		end
	end
	if target and target.root and target.root.Parent then
		return target.root.Position, target.root
	end
	return (target and target.pos) or Vector3.zero, nil
end

local function applyAimToTarget(targetModel: Model, targetRoot: BasePart, aimCamera: boolean): Vector3?
	local char, _, root = getCharParts()
	local targetObj = { model = targetModel, root = targetRoot, pos = targetRoot.Position }
	local aimPos, aimPart = GunOps.getTargetAimPointAndPart(targetObj, char, root)
	if not aimPart then
		aimPart = getMobAimPart(targetModel, targetRoot)
	end
	if not aimPart then
		return nil
	end
	currentAimModel = targetModel
	currentAimPart = aimPart
	State.LockedAimPart = aimPart
	State.LockedTargetModel = targetModel
	State.LockedTargetRoot = targetRoot
	State.LockedOriginPos = GunOps.getToolMuzzleOrShoulderPos(char, root, char and char:FindFirstChildOfClass("Tool") or nil)
	installAimHook()

	syncServerAimToPosition(aimPos, aimCamera or mobConfig.AutoHunt)

	if aimCamera then
		local cam = workspace.CurrentCamera
		if cam and cam.CameraType ~= Enum.CameraType.Scriptable then
			local camPos = cam.CFrame.Position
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
				if not rs and GunOps.isGunTool(ch) then
					rs = 0.5
				end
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

local function clearWeaponHeat(char: Model?, held: Tool?)
	pcall(function()
		LocalPlayer:SetAttribute("LaserHeat", 0)
		LocalPlayer:SetAttribute("LaserLocked", nil)
		LocalPlayer:SetAttribute("Overheated", nil)
		LocalPlayer:SetAttribute("GunHeat", 0)
		LocalPlayer:SetAttribute("WeaponHeat", 0)
		if char then
			char:SetAttribute("LaserHeat", 0)
			char:SetAttribute("LaserLocked", nil)
			char:SetAttribute("Overheated", nil)
			char:SetAttribute("GunHeat", 0)
			char:SetAttribute("WeaponHeat", 0)
		end
	end)
	local tool = held or (char and char:FindFirstChildOfClass("Tool"))
	if tool and tool:IsA("Tool") then
		pcall(function()
			if not isPortalGunTool(tool) and GunOps.HEAL_ITEM_SET[tool.Name] ~= true and tool.Enabled == false then
				tool.Enabled = true
			end
			for _, attrName in ipairs({
				"Heat", "LaserHeat", "GunHeat", "Overheat", "Overheated",
				"Cooldown", "NextShotAt", "Locked", "LaserLocked",
				"Debounce", "SwingCooldown", "AttackCooldown", "FireCooldown",
				"LastShot", "LastSwing", "Attacking", "Swinging", "Busy",
			}) do
				if tool:GetAttribute(attrName) ~= nil then
					if attrName == "Overheated" or attrName == "Locked" or attrName == "LaserLocked"
						or attrName == "Attacking" or attrName == "Swinging" or attrName == "Busy"
					then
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
	local char = LocalPlayer.Character
	local hasWeapon = tool and tool:IsA("Tool") and not isPortalGunTool(tool) and GunOps.HEAL_ITEM_SET[tool.Name] ~= true
	if hasWeapon then
		clearWeaponHeat(char, tool)
		return
	end
	if LocalPlayer:GetAttribute("Overheated") == true
		or LocalPlayer:GetAttribute("LaserLocked") == true
		or (tonumber(LocalPlayer:GetAttribute("LaserHeat")) or 0) > 0
		or (tonumber(LocalPlayer:GetAttribute("GunHeat")) or 0) > 0
		or (tonumber(LocalPlayer:GetAttribute("WeaponHeat")) or 0) > 0
	then
		clearWeaponHeat(char, nil)
	end
end

local function equipBestWeapon(preferMode: string?): Tool?
	local char, hum = getCharParts()
	if not char or not hum or hum.Health <= 0 then
		return nil
	end
	local yielded, _ = isCombatYielded(char, nil)
	if yielded then
		return nil
	end
	local held = char:FindFirstChildOfClass("Tool")
	if held and not isPortalGunTool(held) and (GunOps.isGunTool(held) or (preferMode == "melee" and MELEE_TOOLS[held.Name] ~= nil)) then
		return held
	end
	if not State.AutoEquipGun then
		return nil
	end
	if State.UserUnequippedForMech and char:GetAttribute("MechDeployed") == true and (not held) then
		return nil
	end
	local preferMelee = (preferMode == "melee")
	local bestWeapon = pickBestWeaponTool(preferMelee)
	if not bestWeapon and preferMelee then
		bestWeapon = pickBestWeaponTool(false)
	end
	if bestWeapon then
		if held ~= bestWeapon then
			State.LastScriptEquipAt = os.clock()
			pcall(function()
				hum:EquipTool(bestWeapon)
			end)
			GunOps.updateHoldingPortalGun()
		end
		return bestWeapon
	end
	if held and not isPortalGunTool(held) and GunOps.HEAL_ITEM_SET[held.Name] ~= true then
		return held
	end
	return nil
end

local function getTargetAimPosition(target: any, _pulseIdx: number?): Vector3
	local char, _, root = getCharParts()
	local pos = GunOps.getTargetAimPointAndPart(target, char, root)
	return pos
end

local function getBestBossOrMobTarget(maxRange: number?, bossMaxRange: number?): any
	local stdLimit = maxRange or State.BossAuraRange or 85
	local bossLimit = bossMaxRange or math.max(stdLimit, 145)
	local list = scanMobs(nil, bossLimit, false, false)
	for _, entry in ipairs(list) do
		if entry.isBoss then
			if entry.dist <= bossLimit then
				entry.pos = entry.root.Position
				return entry
			end
		elseif entry.dist <= stdLimit then
			entry.pos = entry.root.Position
			return entry
		end
	end
	return nil
end

syncServerAimToPosition = function(aimPos: Vector3, _faceTarget: boolean?)
	local char, _, root = getCharParts()
	if not char or not root then
		return
	end
	local yielded, _ = isCombatYielded(char, root)
	if yielded then
		return
	end
	State.LockedAimPos = aimPos
	GunOps.updateHoldingPortalGun()
	installAimHook()

	local held = char:FindFirstChildOfClass("Tool")
	State.LockedOriginPos = GunOps.getToolMuzzleOrShoulderPos(char, root, held)
	clearWeaponHeat(char, held)

	local shoulderPos = root.Position + Vector3.new(0, 1.4, 0)
	local delta = aimPos - shoulderPos
	if delta.Magnitude > 0.05 then
		local unitDir = delta.Unit
		local now = os.clock()
		if now - lastServerArmAimAt >= 0.14 then
			lastServerArmAimAt = now
			if not ArmAimRemote or not ArmAimRemote.Parent then
				ArmAimRemote = ReplicatedStorage:FindFirstChild("ArmAim")
			end
			if ArmAimRemote and ArmAimRemote:IsA("RemoteEvent") then
				GunOps.callUnwrapped(ArmAimRemote.FireServer, ArmAimRemote, unitDir)
			end
		end
	end
end

local COMBAT_FIRE_REMOTES: { [string]: boolean } = {
	WeaponFire = true,
	LaserGunFire = true,
	FreezeGunEvent = true,
	LaserCut = true,
	TimeKnife = true,
	CruiserFire = true,
}

function GunOps.isSpatialPayloadTable(tbl: any): boolean
	if type(tbl) ~= "table" then
		return false
	end
	for k, v in pairs(tbl) do
		local tv = typeof(v)
		if tv == "Vector3" or tv == "CFrame" or tv == "Ray" then
			return true
		end
		local kl = string.lower(tostring(k))
		if kl == "origin" or kl == "start" or kl == "startpos" or kl == "muzzle" or kl == "muzzlepos"
			or kl == "dir" or kl == "direction" or kl == "unitdir" or kl == "aimdir"
			or kl == "hit" or kl == "hitpos" or kl == "hitposition" or kl == "pos" or kl == "position"
			or kl == "targetpos" or kl == "endpos" or kl == "aim" or kl == "aimpos"
			or kl == "hitpart" or kl == "part" or kl == "target" or kl == "model" or kl == "enemy" or kl == "cframe"
		then
			return true
		end
	end
	return false
end

function GunOps.isCombatRemoteCall(remote: Instance, rawArgs: { [number]: any }, argsN: number, currentChar: Model?, heldTool: Tool?): boolean
	if typeof(remote) ~= "Instance" then
		return false
	end
	if not (remote:IsA("RemoteEvent") or remote:IsA("RemoteFunction")) then
		return false
	end
	local remName = remote.Name
	if GunOps.NON_COMBAT_REMOTES[remName] then
		return false
	end
	if isPortalGunTool(heldTool) and not COMBAT_FIRE_REMOTES[remName] then
		return false
	end
	if COMBAT_FIRE_REMOTES[remName] == true then
		return true
	end
	if remName == "CyberArm" then
		local act = rawArgs[1]
		return act == "strike" or act == "slam"
	elseif remName == "EvilTech" then
		local act = rawArgs[1]
		return act == "hack" or act == "blast"
	end

	if heldTool and heldTool:IsA("Tool") and not isPortalGunTool(heldTool) and MELEE_TOOLS[heldTool.Name] == nil and GunOps.HEAL_ITEM_SET[heldTool.Name] ~= true then
		if remote:IsDescendantOf(heldTool) then
			return true
		end
		local low = string.lower(remName)
		if string.find(low, "fire") or string.find(low, "shot") or string.find(low, "shoot")
			or string.find(low, "gun") or string.find(low, "weapon") or string.find(low, "beam")
			or string.find(low, "laser") or string.find(low, "plasma") or string.find(low, "cannon")
			or string.find(low, "blaster") or string.find(low, "freeze") or string.find(low, "cut")
			or string.find(low, "hit") or string.find(low, "dmg") or string.find(low, "damage")
			or string.find(low, "bullet") or string.find(low, "ray") or string.find(low, "proj")
			or string.find(low, "attack") or string.find(low, "slash") or string.find(low, "swing")
		then
			return true
		end
		for i = 1, argsN do
			local v = rawArgs[i]
			local tv = typeof(v)
			if tv == "Vector3" or tv == "CFrame" or tv == "Ray" then
				return true
			elseif tv == "Instance" then
				if v ~= LocalPlayer and (not currentChar or (v ~= currentChar and not v:IsDescendantOf(currentChar))) and not v:IsDescendantOf(heldTool) then
					if v:IsA("BasePart") or v:IsA("Model") or v:IsA("Humanoid") then
						return true
					end
				end
			elseif tv == "table" and GunOps.isSpatialPayloadTable(v) then
				return true
			end
		end
	end
	return false
end

function GunOps.inspectEquippedGunTool(tool: Tool?)
	if not tool or not tool:IsA("Tool") or isPortalGunTool(tool) then
		return
	end
	local now = os.clock()
	if now - (GunOps.scannedToolAt[tool] or 0) < 1.5 then
		return
	end
	GunOps.scannedToolAt[tool] = now

	local foundRem: Instance? = nil
	for _, d in ipairs(tool:GetDescendants()) do
		if (d:IsA("RemoteEvent") or d:IsA("RemoteFunction")) and not GunOps.NON_COMBAT_REMOTES[d.Name] then
			foundRem = d
			break
		end
	end

	if not foundRem then
		local gcFn = resolveExecGlobalFn("getconnections")
		local guFn = resolveExecGlobalFn("getupvalues")
		if type(gcFn) == "function" and type(guFn) == "function" then
			pcall(function()
				for _, conn in ipairs(gcFn(tool.Activated)) do
					local fn = conn and conn.Function
					if type(fn) == "function" then
						local okUp, ups = pcall(guFn, fn)
						if okUp and type(ups) == "table" then
							for _, upv in pairs(ups) do
								if typeof(upv) == "Instance" and (upv:IsA("RemoteEvent") or upv:IsA("RemoteFunction")) and not GunOps.NON_COMBAT_REMOTES[upv.Name] then
									foundRem = upv
									break
								elseif type(upv) == "table" then
									for _, tv in pairs(upv) do
										if typeof(tv) == "Instance" and (tv:IsA("RemoteEvent") or tv:IsA("RemoteFunction")) and not GunOps.NON_COMBAT_REMOTES[tv.Name] then
											foundRem = tv
											break
										end
									end
								end
								if foundRem then break end
							end
						end
					end
					if foundRem then break end
				end
			end)
		end
	end

	if foundRem then
		State.KnownToolRemotes[tool.Name] = {
			remote = foundRem,
			name = foundRem.Name,
			callKind = foundRem:IsA("RemoteFunction") and "InvokeServer" or "FireServer",
		}
		GunOps.bumpUiRefresh(false)
	end
end

function GunOps.cloneTableRetargeted(
	tbl: { [any]: any },
	originPos: Vector3,
	unitDir: Vector3,
	aimPos: Vector3,
	aimPart: BasePart?,
	targetModel: Model?,
	targetRoot: BasePart?,
	playerChar: Model?,
	heldTool: Tool?
): { [any]: any }
	local cloned = table.clone(tbl)
	local targetHum = targetModel and targetModel:FindFirstChildOfClass("Humanoid") or nil
	for k, v in pairs(cloned) do
		local kl = string.lower(tostring(k))
		local tv = typeof(v)
		if tv == "Vector3" then
			if kl == "origin" or kl == "start" or kl == "startpos" or kl == "muzzle" or kl == "muzzlepos" or kl == "from" or kl == "src" then
				cloned[k] = originPos
			elseif kl == "dir" or kl == "direction" or kl == "unitdir" or kl == "aimdir" or kl == "look" or kl == "lookvector" then
				cloned[k] = unitDir
			elseif kl == "hit" or kl == "hitpos" or kl == "hitposition" or kl == "pos" or kl == "position"
				or kl == "targetpos" or kl == "endpos" or kl == "end" or kl == "aim" or kl == "aimpos"
				or kl == "point" or kl == "to" or kl == "dst" or kl == "impact"
			then
				cloned[k] = aimPos
			end
		elseif tv == "CFrame" then
			if kl == "origin" or kl == "start" or kl == "muzzle" or kl == "cframe" then
				cloned[k] = CFrame.lookAt(originPos, aimPos)
			elseif kl == "hit" or kl == "target" or kl == "aim" or kl == "end" then
				cloned[k] = CFrame.new(aimPos)
			end
		elseif tv == "Ray" then
			cloned[k] = Ray.new(originPos, unitDir * math.max(10, (aimPos - originPos).Magnitude))
		elseif tv == "Instance" then
			if v ~= LocalPlayer and (not playerChar or (v ~= playerChar and not v:IsDescendantOf(playerChar))) and (not heldTool or not v:IsDescendantOf(heldTool)) then
				if (kl == "hitpart" or kl == "part" or kl == "targetpart" or kl == "instance" or kl == "hitinstance") and (aimPart or targetRoot) then
					cloned[k] = aimPart or targetRoot
				elseif (kl == "target" or kl == "model" or kl == "enemy" or kl == "mob" or kl == "victim") then
					if v:IsA("Model") and targetModel then
						cloned[k] = targetModel
					elseif v:IsA("BasePart") and (aimPart or targetRoot) then
						cloned[k] = aimPart or targetRoot
					end
				elseif (kl == "humanoid" or kl == "hum") and targetHum then
					cloned[k] = targetHum
				end
			end
		end
	end
	return cloned
end

local function retargetWeaponRemoteArgs(
	remName: string,
	rawArgs: { [number]: any },
	argsN: number,
	aimPos: Vector3,
	aimPart: BasePart?,
	targetModel: Model?,
	targetRoot: BasePart?,
	playerRoot: BasePart?,
	heldTool: Tool?,
	captureRootPos: Vector3?
): ({ [number]: any }, number)
	local out: { [number]: any } = {}
	for i = 1, argsN do
		out[i] = rawArgs[i]
	end
	local playerChar = LocalPlayer.Character
	local originPos = GunOps.getToolMuzzleOrShoulderPos(playerChar, playerRoot, heldTool)
	local delta = aimPos - originPos
	local unitDir = (delta.Magnitude > 0.05) and delta.Unit or Vector3.new(0, 0, -1)

	if remName == "CyberArm" then
		local act = out[1]
		if act == "strike" or act == "slam" or act == "aim" or act == "grab" then
			out[2] = aimPos
			return out, math.max(argsN, 2)
		end
		return out, argsN
	elseif remName == "EvilTech" then
		local act = out[1]
		if act == "hack" and targetModel then
			out[2] = targetModel
			return out, math.max(argsN, 2)
		elseif act == "blast" or act == "blastAim" then
			out[2] = unitDir
			return out, math.max(argsN, 2)
		end
		return out, argsN
	end

	local vectorCount = 0
	for i = 1, argsN do
		if typeof(out[i]) == "Vector3" then
			vectorCount += 1
		end
	end

	local originComparePos = captureRootPos or (playerRoot and playerRoot.Position or nil)
	local seenVec = 0
	local replacedHitPos = false
	for i = 1, argsN do
		local v = out[i]
		local tv = typeof(v)
		if tv == "Vector3" then
			seenVec += 1
			local mag = v.Magnitude
			local distFromPlayer = originComparePos and (v - originComparePos).Magnitude or 999
			if vectorCount >= 2 and seenVec == 1 and distFromPlayer <= 14.0 then
				out[i] = originPos
			elseif mag >= 0.96 and mag <= 1.04 and not (seenVec == 1 and vectorCount >= 2 and distFromPlayer <= 14.0) then
				if not replacedHitPos or seenVec <= 2 then
					out[i] = unitDir
				end
			else
				out[i] = aimPos
				replacedHitPos = true
			end
		elseif tv == "CFrame" then
			local distFromPlayer = playerRoot and (v.Position - playerRoot.Position).Magnitude or 999
			if distFromPlayer <= 10.5 then
				out[i] = CFrame.lookAt(originPos, aimPos)
			else
				out[i] = CFrame.lookAt(aimPos, aimPos + unitDir)
			end
		elseif tv == "Ray" then
			out[i] = Ray.new(originPos, unitDir * math.max(10, delta.Magnitude))
		elseif tv == "table" then
			out[i] = GunOps.cloneTableRetargeted(v, originPos, unitDir, aimPos, aimPart, targetModel, targetRoot, playerChar, heldTool)
		elseif tv == "Instance" then
			if v ~= LocalPlayer and (not playerChar or (v ~= playerChar and not v:IsDescendantOf(playerChar))) and (not heldTool or not v:IsDescendantOf(heldTool)) then
				if v:IsA("BasePart") and (aimPart or targetRoot) then
					out[i] = aimPart or targetRoot
				elseif v:IsA("Model") and targetModel then
					out[i] = targetModel
				elseif v:IsA("Humanoid") and targetModel then
					out[i] = targetModel:FindFirstChildOfClass("Humanoid") or v
				end
			end
		end
	end

	return out, argsN
end

function GunOps.copyPackedArgs(rawArgs: { [number]: any }, argsN: number): { [number]: any }
	local out: { [number]: any } = {}
	for i = 1, argsN do
		local v = rawArgs[i]
		if type(v) == "table" then
			out[i] = table.clone(v)
		else
			out[i] = v
		end
	end
	return out
end

function GunOps.fireCapturedEntryOnce(
	entry: any,
	aimPos: Vector3?,
	aimPart: BasePart?,
	targetModel: Model?,
	targetRoot: BasePart?,
	playerRoot: BasePart?,
	heldTool: Tool?,
	shouldRetarget: boolean
): (boolean, ...any)
	local rem = entry and entry.remote
	if typeof(rem) ~= "Instance" or not rem.Parent then
		return false
	end
	local argsN = tonumber(entry.n) or 0
	local sendArgs = entry.args
	if shouldRetarget and aimPos and playerRoot then
		sendArgs, argsN = retargetWeaponRemoteArgs(entry.remoteName or rem.Name, entry.args, argsN, aimPos, aimPart, targetModel, targetRoot, playerRoot, heldTool, entry.captureRootPos)
	end
	local bus = GunOps.ensureHookBus()
	if entry.callKind == "InvokeServer" and rem:IsA("RemoteFunction") then
		local invokeFn = bus.rawInvokeServer or rem.InvokeServer
		return GunOps.callUnwrapped(invokeFn, rem, table.unpack(sendArgs, 1, argsN))
	elseif rem:IsA("RemoteEvent") then
		local fireFn = bus.rawFireServer or rem.FireServer
		return GunOps.callUnwrapped(fireFn, rem, table.unpack(sendArgs, 1, argsN))
	end
	return false
end

local function installMultiBeamRemoteHook()
	ensureInteractionWatchers()
	State.CapturedRemoteArgs = State.CapturedRemoteArgs or {}
	State.CapturedByTool = State.CapturedByTool or {}
	local bus = GunOps.ensureHookBus()

	if type(bus.rawFireServer) == "function" then
		bus.cFireServer = bus.rawFireServer
	elseif not bus.fnFireHooked and type(bus.cFireServer) ~= "function" then
		pcall(function()
			local ev = Instance.new("RemoteEvent")
			bus.cFireServer = ev.FireServer
			ev:Destroy()
		end)
	end
	if type(bus.rawInvokeServer) == "function" then
		bus.cInvokeServer = bus.rawInvokeServer
	elseif not bus.fnInvokeHooked and type(bus.cInvokeServer) ~= "function" then
		pcall(function()
			local rf = Instance.new("RemoteFunction")
			bus.cInvokeServer = rf.InvokeServer
			rf:Destroy()
		end)
	end
	if type(bus.rawFireServer) ~= "function" and type(bus.cFireServer) == "function" then
		bus.rawFireServer = bus.cFireServer
	end
	if type(bus.rawInvokeServer) ~= "function" and type(bus.cInvokeServer) == "function" then
		bus.rawInvokeServer = bus.cInvokeServer
	end

	bus.remoteHandler = function(self: any, callKind: string, sourceLabel: string, origFn: any, ...: any)
		local co = coroutine.running()
		if destroyed or (State._inMultiFire or 0) > 0 or (co and bus.activeThreads[co]) then
			return origFn(self, ...)
		end
		if not (State.FastAttack or State.BossAura or State.AutoBoss or State.MultiDameAutoAim or mobConfig.AutoAim or State.PvPEnabled or mobConfig.AutoHunt or mobConfig.NoOverheat or State.AutoNoOverheat) then
			return origFn(self, ...)
		end
		if typeof(self) ~= "Instance" then
			return origFn(self, ...)
		end
		local cls = self.ClassName
		local validType = (callKind == "FireServer" and cls == "RemoteEvent") or (callKind == "InvokeServer" and cls == "RemoteFunction")
		if not validType then
			return origFn(self, ...)
		end
		if cls == "RemoteEvent" and type(bus.cFireServer) == "function" then
			origFn = bus.cFireServer
		elseif cls == "RemoteFunction" and type(bus.cInvokeServer) == "function" then
			origFn = bus.cInvokeServer
		end

		local remName = self.Name
		if remName == "RequestRegen" then
			if callKind == "FireServer" and State.PauseOnRegen then
				State.RegenPauseUntil = math.max(State.RegenPauseUntil or 0, os.clock() + 3.2)
				task.defer(function()
					deactivateHeldWeapon(LocalPlayer.Character)
				end)
			end
			return origFn(self, ...)
		elseif remName == "OpenCarnet" or remName == "InventorySync" or remName == "OpenMainMenu" or remName == "OpenCrafting" or remName == "OpenStash" or remName == "OpenBountyOffice" then
			State.SkillPauseUntil = math.max(State.SkillPauseUntil or 0, os.clock() + 0.35)
			return origFn(self, ...)
		elseif remName == "UseItem" then
			if callKind == "FireServer" then
				local itemId = tostring(select(1, ...) or "")
				if GunOps.HEAL_ITEM_SET[itemId] and State.PauseOnRegen then
					State.RegenPauseUntil = math.max(State.RegenPauseUntil or 0, os.clock() + 2.4)
					task.defer(function()
						deactivateHeldWeapon(LocalPlayer.Character)
					end)
				end
			end
			return origFn(self, ...)
		elseif remName == "CyberArm" then
			if callKind == "FireServer" then
				local act = tostring(select(1, ...) or "")
				if act == "toggle" then
					State.MechManualPauseUntil = math.max(State.MechManualPauseUntil or 0, os.clock() + 1.0)
					task.defer(function()
						deactivateHeldWeapon(LocalPlayer.Character)
					end)
				elseif act == "grab" or act == "cling" or act == "slam" or act == "strike" then
					State.MechManualPauseUntil = math.max(State.MechManualPauseUntil or 0, os.clock() + 1.15)
				end
			end
			return origFn(self, ...)
		elseif remName == "EvilTech" then
			local act = select(1, ...)
			if act ~= "hack" and act ~= "blast" then
				return origFn(self, ...)
			end
		elseif GunOps.NON_COMBAT_REMOTES[remName] then
			return origFn(self, ...)
		end

		local packed = table.pack(...)
		local argsN = packed.n
		local char, _, root = getCharParts()
		local held = char and char:FindFirstChildOfClass("Tool") or nil

		if not GunOps.isCombatRemoteCall(self, packed, argsN, char, held) then
			return origFn(self, ...)
		end

		local toolName = (held and not isPortalGunTool(held)) and held.Name or ""
		local clonedArgs = GunOps.copyPackedArgs(packed, argsN)
		local entry = {
			remote = self,
			remoteName = remName,
			callKind = callKind,
			args = clonedArgs,
			n = argsN,
			toolName = toolName,
			captureRootPos = root and root.Position or nil,
			at = os.clock(),
			source = sourceLabel,
		}
		State.CapturedRemoteArgs[remName] = entry
		if toolName ~= "" then
			State.CapturedByTool[toolName] = entry
			State.LastCapturedRemoteTickByTool[toolName] = os.clock()
		end
		State.LastCapturedRemoteName = string.format("%s (%da • %s)", remName, argsN, callKind == "InvokeServer" and "RF" or "RE")
		State.LastCaptureSource = sourceLabel
		State.LastShotAt = os.clock()
		GunOps.bumpUiRefresh(false)

		local boostActive = State.FastAttack or State.BossAura or State.AutoBoss or mobConfig.AutoHunt
		local mult = 1
		local pvpLocked = State.PvPEnabled and State.PvPHasActiveTarget and typeof(State.LockedAimPos) == "Vector3"
		local shouldRetarget = pvpLocked or State.BossAura or State.AutoBoss or mobConfig.AutoAim or mobConfig.AutoHunt or State.MultiDameAutoAim
		if not shouldRetarget then
			return origFn(self, ...)
		end

		local liveTarget = (shouldRetarget and not pvpLocked) and getBestBossOrMobTarget(165, 185) or nil
		local aimPos: Vector3? = nil
		local aimPart: BasePart? = nil
		if pvpLocked then
			aimPos = State.LockedAimPos
			aimPart = State.LockedAimPart
		elseif liveTarget then
			aimPos, aimPart = GunOps.getTargetAimPointAndPart(liveTarget, char, root)
		elseif shouldRetarget and typeof(State.LockedAimPos) == "Vector3" then
			aimPos = State.LockedAimPos
			aimPart = State.LockedAimPart
		end
		local tModel = (liveTarget and liveTarget.model) or State.LockedTargetModel
		local tRoot = (liveTarget and liveTarget.root) or State.LockedTargetRoot

		local sendArgs = packed
		local sendN = argsN
		if shouldRetarget and aimPos and root then
			sendArgs, sendN = retargetWeaponRemoteArgs(remName, packed, argsN, aimPos, aimPart, tModel, tRoot, root, held)
		end

		clearWeaponHeat(char, held)

		if (not boostActive or mult <= 1) and shouldRetarget then
			if co then bus.activeThreads[co] = true end
			local resSingle = table.pack(pcall(origFn, self, table.unpack(sendArgs, 1, sendN)))
			if co then bus.activeThreads[co] = nil end
			if resSingle[1] then
				return table.unpack(resSingle, 2, resSingle.n)
			end
			error(resSingle[2], 0)
		end

		if callKind == "InvokeServer" then
			local asyncInvoke = bus.rawInvokeServer or self.InvokeServer
			local extraTotal = mult - 1
			if extraTotal > 0 and (State.ActiveStreamCount or 0) < 4 then
				State.ActiveStreamCount = (State.ActiveStreamCount or 0) + 1
				local baseTemplate = GunOps.copyPackedArgs(packed, argsN)
				task.spawn(function()
					for _ = 1, extraTotal do
						if destroyed or (not State.FastAttack and not State.PvPEnabled and not State.BossAura and not State.MultiDameEnabled and (tonumber(State.ShotMultiplier) or 1) <= 1) then
							break
						end
						local cNow, hNow, rNow = getCharParts()
						if not cNow or not hNow or not rNow or hNow.Health <= 0 then
							break
						end
						local toolNow = cNow:FindFirstChildOfClass("Tool")
						clearWeaponHeat(cNow, toolNow)
						local stepArgs = baseTemplate
						local stepN = argsN
						if shouldRetarget then
							local posNow, partNow, mdlNow, rtNow = aimPos, aimPart, tModel, tRoot
							if State.PvPEnabled and State.PvPHasActiveTarget and typeof(State.LockedAimPos) == "Vector3" then
								posNow = State.LockedAimPos
								partNow = State.LockedAimPart
								mdlNow = State.LockedTargetModel
								rtNow = State.LockedTargetRoot
							else
								local tNow = getBestBossOrMobTarget(165, 185)
								if tNow then
									posNow, partNow = GunOps.getTargetAimPointAndPart(tNow, cNow, rNow)
									syncServerAimToPosition(posNow, State.BossAura or State.PvPEnabled)
									mdlNow = tNow.model
									rtNow = tNow.root
								end
							end
							if posNow then
								stepArgs, stepN = retargetWeaponRemoteArgs(remName, baseTemplate, argsN, posNow, partNow, mdlNow, rtNow, rNow, toolNow)
							end
						end
						GunOps.callUnwrapped(asyncInvoke, self, table.unpack(stepArgs, 1, stepN))
						State.TotalMultiShotsSent = (State.TotalMultiShotsSent or 0) + 1
						task.wait(State.FastAttack and 0.015 or 0.02)
					end
					State.ActiveStreamCount = math.max(0, (State.ActiveStreamCount or 1) - 1)
				end)
			end
			State.TotalMultiShotsSent = (State.TotalMultiShotsSent or 0) + 1
			GunOps.bumpUiRefresh(false)
			if co then bus.activeThreads[co] = true end
			local resInvoke = table.pack(pcall(origFn, self, table.unpack(sendArgs, 1, sendN)))
			if co then bus.activeThreads[co] = nil end
			if resInvoke[1] then
				return table.unpack(resInvoke, 2, resInvoke.n)
			end
			error(resInvoke[2], 0)
		end

		local asyncFire = bus.rawFireServer or self.FireServer
		local instantCopies = math.min(mult - 1, 6)
		local streamCopies = math.max(0, (mult - 1) - instantCopies)

		for _ = 1, instantCopies do
			GunOps.callUnwrapped(asyncFire, self, table.unpack(sendArgs, 1, sendN))
		end
		State.TotalMultiShotsSent = (State.TotalMultiShotsSent or 0) + 1 + instantCopies

		if streamCopies > 0 and (State.ActiveStreamCount or 0) < 2 then
			State.ActiveStreamCount = (State.ActiveStreamCount or 0) + 1
			local baseTemplate = GunOps.copyPackedArgs(packed, argsN)
			task.spawn(function()
				for _ = 1, streamCopies do
					task.wait(0.03)
					if destroyed or (not State.MultiDameEnabled and (tonumber(State.ShotMultiplier) or 1) <= 1) then
						break
					end
					local cNow, hNow, rNow = getCharParts()
					if not cNow or not hNow or not rNow or hNow.Health <= 0 then
						break
					end
					local toolNow = cNow:FindFirstChildOfClass("Tool")
					clearWeaponHeat(cNow, toolNow)
					local stepArgs = baseTemplate
					local stepN = argsN
					if shouldRetarget then
						local posNow, partNow, mdlNow, rtNow = aimPos, aimPart, tModel, tRoot
						if State.PvPEnabled and State.PvPHasActiveTarget and typeof(State.LockedAimPos) == "Vector3" then
							posNow = State.LockedAimPos
							partNow = State.LockedAimPart
							mdlNow = State.LockedTargetModel
							rtNow = State.LockedTargetRoot
						else
							local tNow = getBestBossOrMobTarget(165, 185)
							if tNow then
								posNow, partNow = GunOps.getTargetAimPointAndPart(tNow, cNow, rNow)
								syncServerAimToPosition(posNow, State.BossAura or State.PvPEnabled)
								mdlNow = tNow.model
								rtNow = tNow.root
							end
						end
						if posNow then
							stepArgs, stepN = retargetWeaponRemoteArgs(
								remName,
								baseTemplate,
								argsN,
								posNow,
								partNow,
								mdlNow,
								rtNow,
								rNow,
								toolNow
							)
						end
					end
					GunOps.callUnwrapped(asyncFire, self, table.unpack(stepArgs, 1, stepN))
					State.TotalMultiShotsSent = (State.TotalMultiShotsSent or 0) + 1
				end
				State.ActiveStreamCount = math.max(0, (State.ActiveStreamCount or 1) - 1)
			end)
		end

		GunOps.bumpUiRefresh(false)
		if co then
			bus.activeThreads[co] = true
			task.defer(function()
				bus.activeThreads[co] = nil
			end)
		end
		local resFire = table.pack(origFn(self, table.unpack(sendArgs, 1, sendN)))
		if co then bus.activeThreads[co] = nil end
		return table.unpack(resFire, 1, resFire.n)
	end

	if not bus.ncHooked then
		local hookmm = resolveExecGlobalFn("hookmetamethod")
		local getncm = resolveExecGlobalFn("getnamecallmethod")
		local setncm = resolveExecGlobalFn("setnamecallmethod")
		if type(hookmm) == "function" and type(getncm) == "function" then
			pcall(function()
				local oldNamecall: any
				oldNamecall = hookmm(game, "__namecall", GunOps.wrapClosure(function(self: any, ...: any)
					if type(oldNamecall) ~= "function" then
						return nil
					end
					local method = getncm()
					if method ~= "FireServer" and method ~= "fireserver" and method ~= "InvokeServer" and method ~= "invokeserver" then
						return oldNamecall(self, ...)
					end
					local h = bus.remoteHandler
					if type(h) == "function" and typeof(self) == "Instance" then
						local cls = self.ClassName
						if cls == "RemoteEvent" then
							local directFire = bus.cFireServer
							if type(directFire) == "function" then
								return h(self, "FireServer", "Hook:__namecall", directFire, ...)
							end
							if type(setncm) == "function" then
								return h(self, "FireServer", "Hook:__namecall", function(o: any, ...: any)
									setncm(method)
									return oldNamecall(o, ...)
								end, ...)
							end
						elseif cls == "RemoteFunction" then
							local directInvoke = bus.cInvokeServer
							if type(directInvoke) == "function" then
								return h(self, "InvokeServer", "Hook:__namecall", directInvoke, ...)
							end
							if type(setncm) == "function" then
								return h(self, "InvokeServer", "Hook:__namecall", function(o: any, ...: any)
									setncm(method)
									return oldNamecall(o, ...)
								end, ...)
							end
						end
					end
					if type(setncm) == "function" then
						setncm(method)
					end
					return oldNamecall(self, ...)
				end))
				if type(oldNamecall) == "function" then
					bus.ncHooked = true
				end
			end)
		end
	end

	if not bus.ncHooked and not bus.fnFireHooked then
		local hookfn = resolveExecGlobalFn("hookfunction")
		if type(hookfn) == "function" then
			pcall(function()
				local tmpEv = Instance.new("RemoteEvent")
				local rawFire = tmpEv.FireServer
				tmpEv:Destroy()
				local oldFire: any
				oldFire = hookfn(rawFire, GunOps.wrapClosure(function(self: any, ...: any)
					if type(oldFire) ~= "function" then
						return nil
					end
					local h = bus.remoteHandler
					if type(h) == "function" then
						return h(self, "FireServer", "Hook:FireServer", oldFire, ...)
					end
					return oldFire(self, ...)
				end))
				if type(oldFire) == "function" then
					bus.rawFireServer = oldFire
					bus.fnFireHooked = true
				end
			end)
		end
	end

	if not bus.ncHooked and not bus.fnInvokeHooked then
		local hookfn = resolveExecGlobalFn("hookfunction")
		if type(hookfn) == "function" then
			pcall(function()
				local tmpRf = Instance.new("RemoteFunction")
				local rawInvoke = tmpRf.InvokeServer
				tmpRf:Destroy()
				local oldInvoke: any
				oldInvoke = hookfn(rawInvoke, GunOps.wrapClosure(function(self: any, ...: any)
					if type(oldInvoke) ~= "function" then
						return nil
					end
					local h = bus.remoteHandler
					if type(h) == "function" then
						return h(self, "InvokeServer", "Hook:InvokeServer", oldInvoke, ...)
					end
					return oldInvoke(self, ...)
				end))
				if type(oldInvoke) == "function" then
					bus.rawInvokeServer = oldInvoke
					bus.fnInvokeHooked = true
				end
			end)
		end
	end

	if bus.ncHooked and bus.fnFireHooked then
		State.HookStatus = "Dual (NC+Fn)"
	elseif bus.ncHooked then
		State.HookStatus = "Namecall"
	elseif bus.fnFireHooked then
		State.HookStatus = "FnHook"
	else
		State.HookStatus = "Fallback"
	end
	State.MultiBeamHookInstalled = bus.ncHooked or bus.fnFireHooked or bus.fnInvokeHooked
end

local function pulseTouchHitboxAura(char: Model, target: any)
	if not char or not target or not target.model or not target.root or not target.root.Parent then
		return
	end
	local fti = resolveExecGlobalFn("firetouchinterest")
	if type(fti) ~= "function" then
		return
	end
	local targetParts = { target.root }
	local tHead = target.model:FindFirstChild("Head")
	if tHead and tHead:IsA("BasePart") and tHead ~= target.root then
		table.insert(targetParts, tHead)
	end

	local function touchWithTool(tool: Tool?)
		if not tool or isPortalGunTool(tool) then
			return
		end
		for _, d in ipairs(tool:GetDescendants()) do
			if d:IsA("BasePart") then
				for _, tp in ipairs(targetParts) do
					pcall(fti, d, tp, 0)
					pcall(fti, d, tp, 1)
				end
			end
		end
	end

	local held = char:FindFirstChildOfClass("Tool")
	if held then
		touchWithTool(held)
	end
end

local function fireDirectWeaponRemote(
	char: Model,
	root: BasePart,
	tool: Tool?,
	aimPos: Vector3,
	targetModel: Model?,
	targetRoot: BasePart?,
	burstCount: number?,
	aimPartOverride: BasePart?
): boolean
	if not tool or isPortalGunTool(tool) then
		return false
	end
	local entry = State.CapturedByTool and State.CapturedByTool[tool.Name]
	if not entry or typeof(entry.remote) ~= "Instance" or not entry.remote.Parent then
		return false
	end

	local aimPart = aimPartOverride or getMobAimPart(targetModel, targetRoot)
	local shots = math.clamp(math.round(tonumber(burstCount) or 1), 1, 15)
	if entry.callKind == "InvokeServer" then
		shots = math.min(shots, 3)
		for _ = 1, shots do
			clearWeaponHeat(char, tool)
			task.spawn(function()
				if not destroyed then
					GunOps.fireCapturedEntryOnce(entry, aimPos, aimPart, targetModel, targetRoot, root, tool, true)
					State.TotalMultiShotsSent = (State.TotalMultiShotsSent or 0) + 1
				end
			end)
		end
		return true
	end

	for _ = 1, shots do
		clearWeaponHeat(char, tool)
		GunOps.fireCapturedEntryOnce(entry, aimPos, aimPart, targetModel, targetRoot, root, tool, true)
		State.TotalMultiShotsSent = (State.TotalMultiShotsSent or 0) + 1
	end
	GunOps.bumpUiRefresh(false)
	return true
end

function GunOps.shouldUseCenterAim(): boolean
	return State.PvPEnabled or State.BossAura or State.AutoBoss or mobConfig.AutoAim or mobConfig.AutoHunt or State.MultiDameAutoAim
end

function GunOps.getManualCrosshairAim(char: Model, root: BasePart): (Vector3, BasePart?, Model?)
	local cam = workspace.CurrentCamera
	local ray: Ray? = nil
	if cam then
		local isTouch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
		if not isTouch then
			if not GunOps.cachedMouse then
				pcall(function()
					GunOps.cachedMouse = LocalPlayer:GetMouse()
				end)
			end
			local m = GunOps.cachedMouse
			if m then
				local okM, mx, my = pcall(function()
					return m.X, m.Y
				end)
				if okM and type(mx) == "number" and type(my) == "number" then
					local inMenu = (type(GunOps.isPointInMenuFn) == "function") and GunOps.isPointInMenuFn(mx, my)
					if not inMenu then
						ray = cam:ScreenPointToRay(mx, my)
					end
				end
			end
		end
		if not ray then
			ray = cam:ViewportPointToRay(cam.ViewportSize.X * 0.5, cam.ViewportSize.Y * 0.5)
		end
	end
	if ray then
		local rp = getLosRayParams(char)
		local hit = workspace:Raycast(ray.Origin, ray.Direction * 450, rp)
		if hit and hit.Instance then
			local instPart = hit.Instance:IsA("BasePart") and hit.Instance or nil
			local mdl = hit.Instance:FindFirstAncestorOfClass("Model")
			if mdl and mdl == char then
				mdl = nil
			end
			return hit.Position, instPart, mdl
		end
		return ray.Origin + ray.Direction * 120, nil, nil
	end
	return root.Position + root.CFrame.LookVector * 80, nil, nil
end

function GunOps.triggerToolActivate(tool: Tool, allowWhenCursorOverUi: boolean?)
	if not tool or not tool.Parent then
		return
	end
	local charNow = LocalPlayer.Character
	local yieldedNow, _ = isCombatYielded(charNow, nil)
	if yieldedNow or State.ModalUiOpen or (not allowWhenCursorOverUi and State.CursorOverUi) then
		return
	end
	pcall(function()
		if tool.Enabled == false then
			tool.Enabled = true
		end
	end)
	local prevSigTick = State.LastActivatedSignalTick or 0
	State._inScriptActivate = os.clock()
	pcall(function()
		tool:Activate()
	end)
	task.delay(0.04, function()
		if tool and tool.Parent then
			pcall(function() tool:Deactivate() end)
		end
	end)
	task.defer(function()
		if destroyed or not tool.Parent or State.ModalUiOpen or (not allowWhenCursorOverUi and State.CursorOverUi) then
			return
		end
		if (State.LastActivatedSignalTick or 0) <= prevSigTick and not (State.CapturedByTool and State.CapturedByTool[tool.Name]) then
			local fsFn = resolveExecGlobalFn("firesignal")
			if type(fsFn) == "function" then
				pcall(fsFn, tool.Activated)
			else
				local gcFn = resolveExecGlobalFn("getconnections")
				if type(gcFn) == "function" then
					pcall(function()
						for _, conn in ipairs(gcFn(tool.Activated)) do
							if conn and type(conn.Fire) == "function" then
								pcall(function() conn:Fire() end)
							elseif conn and type(conn.Function) == "function" then
								task.spawn(conn.Function)
							end
						end
					end)
				end
			end
		end
	end)
end

local function fireAuxiliaryCombatChannels(char: Model, root: BasePart, target: any, aimPos: Vector3)
	if not char or not root or not target or not target.model or not target.model.Parent then
		return
	end
	local yielded, _ = isCombatYielded(char, root)
	if yielded then
		return
	end
	local now = os.clock()
	local srvNow = workspace:GetServerTimeNow()
	local dist = target.dist or (aimPos - root.Position).Magnitude

	if dist <= 35 then
		pulseTouchHitboxAura(char, target)
	end

	local mechLv = tonumber(char:GetAttribute("MechLevel")) or 0
	if State.AuraUseMech and mechLv > 0 and dist <= 28 and char:GetAttribute("MechDeployed") == true
		and char:GetAttribute("MechGrab") ~= true and char:GetAttribute("MechClinging") ~= true
	then
		if not CyberArmRemote or not CyberArmRemote.Parent then
			CyberArmRemote = ReplicatedStorage:FindFirstChild("CyberArm")
		end
		if CyberArmRemote and CyberArmRemote:IsA("RemoteEvent") then
			GunOps.callUnwrapped(CyberArmRemote.FireServer, CyberArmRemote, "aim", aimPos)
			if (tonumber(LocalPlayer:GetAttribute("ArmReady_strike")) or 0) <= srvNow and (now - lastArmStrikeAt >= 0.14) then
				lastArmStrikeAt = now
				GunOps.callUnwrapped(CyberArmRemote.FireServer, CyberArmRemote, "strike", aimPos)
			end
			if mechLv >= 3 and dist <= 18 and (tonumber(LocalPlayer:GetAttribute("ArmReady_slam")) or 0) <= srvNow and (now - lastArmSlamAt >= 0.24) then
				lastArmSlamAt = now
				GunOps.callUnwrapped(CyberArmRemote.FireServer, CyberArmRemote, "slam", aimPos)
			end
		end
	end

	local eyeLv = tonumber(LocalPlayer:GetAttribute("EyeLevel")) or 0
	if eyeLv >= 3 then
		if not EvilTechRemote or not EvilTechRemote.Parent then
			EvilTechRemote = ReplicatedStorage:FindFirstChild("EvilTech")
		end
		if EvilTechRemote and EvilTechRemote:IsA("RemoteEvent") then
			if LocalPlayer:GetAttribute("EyePatchOn") ~= true and (now - (State.LastPatchToggleAt or 0) >= 2.0) then
				State.LastPatchToggleAt = now
				GunOps.callUnwrapped(EvilTechRemote.FireServer, EvilTechRemote, "patch")
			end
			if LocalPlayer:GetAttribute("EyePatchOn") == true then
				if eyeLv >= 3 and dist <= 65 and (tonumber(LocalPlayer:GetAttribute("EvilReady_hack")) or 0) <= srvNow and (now - lastEvilHackAt >= 0.22) then
					lastEvilHackAt = now
					GunOps.callUnwrapped(EvilTechRemote.FireServer, EvilTechRemote, "hack", target.model)
				end
				if eyeLv >= 5 and dist <= 90 and (tonumber(LocalPlayer:GetAttribute("EvilReady_blast")) or 0) <= srvNow and (now - lastEvilBlastAt >= 0.30) then
					lastEvilBlastAt = now
					local bDelta = aimPos - (root.Position + Vector3.new(0, 1.5, 0))
					if bDelta.Magnitude > 0.05 then
						local bDir = bDelta.Unit
						GunOps.callUnwrapped(EvilTechRemote.FireServer, EvilTechRemote, "blastAim", bDir)
						task.delay(0.14, function()
							if not destroyed and EvilTechRemote and EvilTechRemote:IsA("RemoteEvent") then
								GunOps.callUnwrapped(EvilTechRemote.FireServer, EvilTechRemote, "blast", bDir)
							end
						end)
					end
				end
			end
		end
	end

	if LocalPlayer:GetAttribute("TimeStopActive") == true and (now - lastTimeKnifeAt >= 0.04) then
		lastTimeKnifeAt = now
		if not TimeKnifeRemote or not TimeKnifeRemote.Parent then
			TimeKnifeRemote = ReplicatedStorage:FindFirstChild("TimeKnife")
		end
		if TimeKnifeRemote and TimeKnifeRemote:IsA("RemoteEvent") then
			GunOps.callUnwrapped(TimeKnifeRemote.FireServer, TimeKnifeRemote, aimPos)
		end
	end
end

local burstToolLastAt: { [Tool]: number } = setmetatable({}, { __mode = "k" }) :: any

local function pulseWeaponOnce(char: Model, root: BasePart, held: Tool?, aimPos: Vector3, target: any, isAuraAutoTap: boolean?, aimPart: BasePart?, allowOverUi: boolean?)
	clearWeaponHeat(char, held)
	if not held or held.Parent ~= char or isPortalGunTool(held) or GunOps.HEAL_ITEM_SET[held.Name] == true then
		return
	end
	local yielded, _ = isCombatYielded(char, root)
	if yielded then
		return
	end
	GunOps.inspectEquippedGunTool(held)
	local tModel = target and target.model or State.LockedTargetModel
	local tRoot = target and target.root or State.LockedTargetRoot

	local auraBurst = 1
	local firedCaptured = fireDirectWeaponRemote(char, root, held, aimPos, tModel, tRoot, auraBurst, aimPart)

	local nowClk = os.clock()
	if firedCaptured then
		if State.AuraHoldingActivated then
			State.AuraHoldingActivated = false
			State.AuraHeldTool = nil
			pcall(function() held:Deactivate() end)
		end
		return
	end

	local autoBypassUi = allowOverUi == true or State.BossAura or State.AutoBoss or mobConfig.AutoHunt or (State.PvPEnabled and State.PvPHasActiveTarget)
	if isAuraAutoTap then
		local tapDelay = State.FastAttack and 0.09 or 0.16
		if nowClk - (State.LastBootstrapAt or 0) >= tapDelay then
			State.LastBootstrapAt = nowClk
			burstToolLastAt[held] = nowClk
			State.AuraHoldingActivated = true
			State.AuraHeldTool = held
			GunOps.triggerToolActivate(held, autoBypassUi)
		end
	else
		if nowClk - (State.LastBootstrapAt or 0) >= 0.14 then
			State.LastBootstrapAt = nowClk
			burstToolLastAt[held] = nowClk
			GunOps.triggerToolActivate(held, autoBypassUi)
		end
	end
end

local function fireWeaponBurst(heldOverride: Tool?, _charOverride: Model?, _extraCountOnly: number?, explicitTarget: any?)
	if _burstRunning or isBurstingShot or destroyed then
		return
	end
	local char, hum, root = getCharParts()
	if not char or not hum or not root or hum.Health <= 0 then
		return
	end
	local held = heldOverride or char:FindFirstChildOfClass("Tool")
	if held and isPortalGunTool(held) then
		held = nil
	end
	clearWeaponHeat(char, held)

	local target = explicitTarget
	if not target then
		target = (State.PvPEnabled and State.PvPHasActiveTarget and State.LockedTargetModel and State.LockedTargetRoot) and {
			model = State.LockedTargetModel,
			root = State.LockedTargetRoot,
			pos = State.LockedAimPos,
			isPlayer = true,
		} or getBestBossOrMobTarget(165, 185)
	end
	local initialAimPos, initialAimPart = (root.Position + root.CFrame.LookVector * 45), nil
	if target then
		initialAimPos, initialAimPart = GunOps.getTargetAimPointAndPart(target, char, root)
		State.LockedTargetModel = target.model
		State.LockedTargetRoot = target.root
		State.LockedAimPart = initialAimPart
		syncServerAimToPosition(initialAimPos, State.PvPEnabled or State.BossAura or State.AutoBoss or mobConfig.AutoHunt)
		fireAuxiliaryCombatChannels(char, root, target, initialAimPos)
	end

	if held and held.Parent == char then
		pulseWeaponOnce(char, root, held, initialAimPos, target, false, initialAimPart, true)
	end
end

local function disconnectBurstHooks()
	for _, c in ipairs(burstToolConns) do
		c:Disconnect()
	end
	table.clear(burstToolConns)
	if burstCharConn then
		burstCharConn:Disconnect()
		burstCharConn = nil
	end
end

local function refreshWeaponHook()
	disconnectBurstHooks()
	local needHook = (not destroyed) and (mobConfig.NoOverheat or State.AutoNoOverheat or State.MultiDameAutoAim or mobConfig.AutoAim or State.BossAura or State.AutoBoss or mobConfig.AutoHunt or State.PvPEnabled or State.FastAttack)
	if not needHook then
		return
	end
	if State.PvPEnabled or State.BossAura or State.AutoBoss or mobConfig.AutoAim or mobConfig.AutoHunt or State.MultiDameAutoAim then
		installAimHook()
	end
	installMultiBeamRemoteHook()

	local hookedTools: { [Tool]: boolean } = {}
	local function hookTool(inst: Instance)
		if not inst:IsA("Tool") or hookedTools[inst] or isPortalGunTool(inst) then
			return
		end
		hookedTools[inst] = true
		GunOps.inspectEquippedGunTool(inst)
		table.insert(burstToolConns, inst.Activated:Connect(function()
			local nowClk = os.clock()
			State.LastActivatedSignalTick = nowClk
			if destroyed then
				return
			end
			clearWeaponHeat(LocalPlayer.Character, inst)
			GunOps.inspectEquippedGunTool(inst)
		end))
	end

	local function bindChar(char: Model?)
		if not char then
			return
		end
		GunOps.updateHoldingPortalGun()
		for _, ch in ipairs(char:GetChildren()) do
			hookTool(ch)
		end
		table.insert(burstToolConns, char.ChildAdded:Connect(function(ch: Instance)
			GunOps.updateHoldingPortalGun()
			hookTool(ch)
		end))
		table.insert(burstToolConns, char.ChildRemoved:Connect(function()
			GunOps.updateHoldingPortalGun()
		end))
	end

	bindChar(LocalPlayer.Character)
	burstCharConn = LocalPlayer.CharacterAdded:Connect(bindChar)
end

local function startBossAuraLoop(myToken: number)
	ensureInteractionWatchers()
	installAimHook()
	installMultiBeamRemoteHook()
	task.spawn(function()
		local cycleTick = 0
		while State.BossAura and myToken == bossAuraToken and not destroyed do
			local char, hum, root = getCharParts()
			if not char or not hum or not root or hum.Health <= 0 then
				State.PausedReason = ""
				clearLockedAimState()
				State.LastAuraTargetName = "Scanning..."
				GunOps.bumpUiRefresh(false)
				task.wait(0.12)
				continue
			end

			local yielded, yieldReason = isCombatYielded(char, root)
			if yielded then
				State.PausedReason = yieldReason
				deactivateHeldWeapon(char)
				clearLockedAimState()
				State.LastAuraTargetName = "Paused: " .. yieldReason
				GunOps.bumpUiRefresh(false)
				task.wait(0.12)
				continue
			end
			if State.AutoBoss then
				State.LastAuraTargetName = "Yielded to Auto Boss"
				GunOps.bumpUiRefresh(false)
				task.wait(0.14)
				continue
			end
			if State.PvPEnabled and State.PvPHasActiveTarget then
				State.LastAuraTargetName = "Yielded to PvP Target"
				GunOps.bumpUiRefresh(false)
				task.wait(0.1)
				continue
			end
			State.PausedReason = ""

			local auraRange = tonumber(State.BossAuraRange) or 85
			local target = getBestBossOrMobTarget(auraRange, math.max(auraRange, 220))
			if not target or not target.model or not target.model.Parent then
				deactivateHeldWeapon(char)
				clearLockedAimState()
				State.LastAuraTargetName = "Scanning..."
				GunOps.bumpUiRefresh(false)
				task.wait(0.12)
				continue
			end

			local cam = workspace.CurrentCamera
			if cam and cam.CameraType == Enum.CameraType.Scriptable and target.model:GetAttribute("Fighting") == false then
				State.LastAuraTargetName = "Boss Intro (waiting)..."
				GunOps.bumpUiRefresh(false)
				task.wait(0.15)
				continue
			end

			cycleTick += 1
			State.LockedTargetModel = target.model
			State.LockedTargetRoot = target.root
			State.LastAuraTargetName = string.format(
				"%s (%dm • HP %d/%d)",
				tostring(target.name or target.displayName or "Target"),
				math.floor(target.dist or 0),
				math.floor(target.hp or 0),
				math.floor(target.maxHp or target.hp or 1)
			)

			local aimPos, aimPart = GunOps.getTargetAimPointAndPart(target, char, root)
			currentAimModel = target.model
			currentAimPart = aimPart
			State.LockedAimPart = aimPart
			syncServerAimToPosition(aimPos, true)

			local held = char:FindFirstChildOfClass("Tool")
			local isTeleportingNow = (matMod and type(matMod.IsAutoCollecting) == "function" and matMod:IsAutoCollecting()) or false
			local mechLockout = (char:GetAttribute("MechDeployed") == true and not held) or (os.clock() < (State.ManualUnequipUntil or 0))
			if not isTeleportingNow and State.AutoEquipGun and not mechLockout then
				local heldIsGun = held and GunOps.isGunTool(held) or false
				if not heldIsGun then
					local hasAnyGun = pickBestWeaponTool(false)
					if hasAnyGun or not held or (MELEE_TOOLS[held.Name] == nil) then
						held = equipBestWeapon("ranged") or equipBestWeapon("melee")
					end
				end
			end

			if held and held.Parent == char and not isPortalGunTool(held) and GunOps.HEAL_ITEM_SET[held.Name] ~= true then
				pulseWeaponOnce(char, root, held, aimPos, target, true, aimPart, true)
			end

			fireAuxiliaryCombatChannels(char, root, target, aimPos)
			GunOps.bumpUiRefresh(false)

			task.wait(State.FastAttack and math.clamp(tonumber(State.FastAttackSpeed) or 0.045, 0.045, 0.20) or 0.055)
		end

		if not State.BossAura then
			State.PausedReason = ""
			deactivateHeldWeapon(LocalPlayer.Character)
			if not GunOps.shouldUseCenterAim() then
				clearLockedAimState()
				pcall(function()
					LocalPlayer:SetAttribute("AimCenter", nil)
				end)
			end
			State.LastAuraTargetName = "None"
			GunOps.bumpUiRefresh(true)
		end
	end)
end

GunOps.BossFarm = {
	token = 0,
	heldPrompt = nil :: ProximityPrompt?,
	promptCooldowns = setmetatable({}, { __mode = "k" }) :: { [ProximityPrompt]: number },
	lastMechTemplate = nil :: { bossName: string, actionText: string, holdBucket: number, at: number }?,
}

function GunOps.syncCombatFlags()
	State.MultiDameEnabled = false
	State.ShotMultiplier = 1
	State.MultiGunCycle = false
	State.PvPEnabled = (State.PvPAimEnabled == true) or (State.PvPAutoShoot == true)
	local prevFast = State.FastAttack == true
	State.FastAttack = (State.AutoShootCombat == true) or (State.AutoBoss == true) or (State.PvPAutoShoot == true) or (State.ManualFastAttack == true)
	if State.AutoShootCombat or State.AutoBoss or State.PvPAutoShoot then
		State.FastAttackSpeed = 0.045
	end
	State.MultiDameAutoAim = (State.AutoShootCombat == true) or (State.AutoBoss == true) or (State.ManualWeakpointAim == true)
	State.AutoNoOverheat = (mobConfig.NoOverheat == true) or (State.BossAura == true) or (State.AutoBoss == true) or (State.PvPEnabled == true) or (State.FastAttack == true) or (mobConfig.AutoHunt == true)
	if State.FastAttack and not prevFast and type(PvPOps.startFastHoldLoop) == "function" then
		PvPOps.fastHoldToken += 1
		PvPOps.startFastHoldLoop(PvPOps.fastHoldToken)
	end
end

function GunOps.endBossPromptHold()
	local pr = GunOps.BossFarm.heldPrompt
	GunOps.BossFarm.heldPrompt = nil
	if pr then
		pcall(function()
			pr:InputHoldEnd()
		end)
	end
end

function GunOps.isBossAliveModel(m: Instance?): (boolean, BasePart?, number, number, string, boolean)
	if not m or not m:IsA("Model") or not m:IsDescendantOf(workspace) then
		return false, nil, 0, 0, "", true
	end
	local hum = m:FindFirstChildOfClass("Humanoid")
	local hpAttr = m:GetAttribute("BossHealth")
	local maxAttr = m:GetAttribute("BossMax") or m:GetAttribute("BossMaxHealth")
	local phase = tostring(m:GetAttribute("BossPhase") or "")
	local fighting = m:GetAttribute("Fighting") ~= false

	local duoState = ReplicatedStorage:FindFirstChild("DuoBossState")
	if duoState and (m.Name == "EvilRick" or m.Name == "EvilMorty") then
		local dState = duoState:GetAttribute("State")
		if dState == "cooldown" then
			return false, nil, 0, 0, "", false
		end
		if m.Name == "EvilRick" then
			if duoState:GetAttribute("Phase") == "Morty" or duoState:GetAttribute("RickPhase") == "CONTROLLED" then
				return false, nil, 0, 0, "CONTROLLED", false
			end
			hpAttr = duoState:GetAttribute("RickHP") or hpAttr
			maxAttr = duoState:GetAttribute("RickMax") or maxAttr
			if phase == "" then phase = tostring(duoState:GetAttribute("RickPhase") or "") end
			fighting = duoState:GetAttribute("RickFighting") ~= false
		else
			hpAttr = duoState:GetAttribute("MortyHP") or hpAttr
			maxAttr = duoState:GetAttribute("MortyMax") or maxAttr
			if phase == "" then phase = tostring(duoState:GetAttribute("MortyPhase") or "") end
			fighting = duoState:GetAttribute("MortyFighting") ~= false
		end
	end

	local hpVal = tonumber(hpAttr)
	local maxVal = tonumber(maxAttr) or (hum and hum.MaxHealth) or 1000
	if hpVal == nil then
		if hum then
			hpVal = hum.Health
		elseif isRaidBossModel(m) then
			hpVal = 1000
		end
	end
	if not hpVal or hpVal <= 0 or (hum and hum.MaxHealth > 0 and hum.Health <= 0 and hpAttr == nil) then
		return false, nil, 0, 0, phase, fighting
	end
	local rt = getMobAimPart(m, nil) or m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart or m:FindFirstChildWhichIsA("BasePart")
	local bodyRoot = m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart or rt
	if not bodyRoot or not bodyRoot:IsA("BasePart") then
		return false, nil, 0, 0, phase, fighting
	end
	return true, bodyRoot, hpVal, math.max(hpVal, maxVal), phase, fighting
end

function GunOps.resolveDimensionContainer(inst: Instance): Instance
	local cur: Instance? = inst
	local bestDim: Instance? = nil
	while cur and cur ~= workspace do
		local n = cur.Name
		if cur:IsA("Folder") or cur:IsA("Model") then
			if n:sub(1, 4) == "Dim_" or n == "AdminArena" then
				bestDim = cur
			end
		end
		cur = cur.Parent
	end
	return bestDim or inst.Parent or workspace
end

function GunOps.findActiveRaidBossForFarm(myRootPos: Vector3?): any?
	local refPos = myRootPos or Vector3.zero
	local candidates: { Model } = {}
	local seen: { [Model]: boolean } = {}
	local function push(inst: Instance?)
		if inst and inst:IsA("Model") and not seen[inst] then
			seen[inst] = true
			table.insert(candidates, inst)
		end
	end

	local dimOly = workspace:FindFirstChild("Dim_Olympus")
	if dimOly then
		local arena = dimOly:FindFirstChild("Arena")
		push((arena and arena:FindFirstChild("Zeus")) or dimOly:FindFirstChild("Zeus", true))
	end
	local dimCol = workspace:FindFirstChild("Dim_Collective")
	if dimCol then
		local arena = dimCol:FindFirstChild("Arena")
		push((arena and arena:FindFirstChild("TheCollective")) or dimCol:FindFirstChild("TheCollective", true))
	end
	local dimPrime = workspace:FindFirstChild("Dim_PrimeLair")
	if dimPrime then
		push(dimPrime:FindFirstChild("RickPrime", true))
	end
	local dimMorty = workspace:FindFirstChild("Dim_EvilMorty")
	if dimMorty then
		push(dimMorty:FindFirstChild("EvilMorty", true))
		push(dimMorty:FindFirstChild("EvilRick", true))
	end
	for _, tagged in ipairs(CollectionService:GetTagged("Boss")) do
		push(tagged)
	end
	for _, ch in ipairs(workspace:GetChildren()) do
		if ch:IsA("Model") then
			if isRaidBossModel(ch) then
				push(ch)
			elseif ch.Name:sub(1, 4) == "Dim_" or ch.Name == "AdminArena" then
				for _, d in ipairs(ch:GetDescendants()) do
					if d:IsA("Model") and isRaidBossModel(d) then
						push(d)
					end
				end
			end
		end
	end

	local best: any = nil
	local bestDist = math.huge
	for _, m in ipairs(candidates) do
		local ok, bRoot, hpVal, maxVal, phase, fighting = GunOps.isBossAliveModel(m)
		if ok and bRoot then
			local d = (bRoot.Position - refPos).Magnitude
			if d <= 900 and d < bestDist then
				bestDist = d
				best = {
					model = m,
					root = bRoot,
					pos = bRoot.Position,
					dist = d,
					hp = hpVal,
					maxHp = maxVal,
					name = tostring(m:GetAttribute("BossName") or m.Name),
					displayName = tostring(m:GetAttribute("BossName") or m.Name),
					bossPhase = phase,
					fighting = fighting,
					container = GunOps.resolveDimensionContainer(m),
					isBoss = true,
				}
			end
		end
	end
	return best
end

function GunOps.isBossShieldHoldPhase(bossInfo: any): boolean
	local up = string.upper(tostring(bossInfo and bossInfo.bossPhase or ""))
	if up == "STORM" or up == "SHIELDED" or string.find(up, "STORM", 1, true) or string.find(up, "SHIELD", 1, true) or string.find(up, "ABSORB", 1, true) then
		return true
	end
	local mdl = bossInfo and bossInfo.model
	if mdl and mdl.Parent then
		if mdl:GetAttribute("Shielded") == true or mdl:FindFirstChildOfClass("ForceField") ~= nil then
			return true
		end
	end
	return false
end

local BOSS_BLOCKED_PROMPT_NAMES: { [string]: boolean } = {
	HarvestPrompt = true, TalkPrompt = true, SitPrompt = true, DrivePrompt = true, RidePrompt = true,
	CraftPrompt = true, StashPrompt = true, ScanPrompt = true, ThinkPrompt = true, FuelPrompt = true,
	TrunkPrompt = true, TrunkClose = true, VehiclePrompt = true, FrontDoorPrompt = true,
	GarageCustomPrompt = true, Power = true, Channel = true, LeverPrompt = true, KeypadPrompt = true, LaunchPrompt = true,
	SpawnPrompt = true, SpawnBossPrompt = true, BossSpawnPrompt = true, ChallengePrompt = true, SummonPrompt = true,
}

function GunOps.getPromptWorldPosSimple(prompt: ProximityPrompt): Vector3?
	local prt = prompt.Parent
	if not prt then return nil end
	if prt:IsA("Attachment") then
		return prt.WorldPosition
	elseif prt:IsA("BasePart") then
		return prt.Position
	elseif prt:IsA("Model") then
		local okP, cf = pcall(function() return prt:GetPivot() end)
		return (okP and cf) and cf.Position or nil
	end
	local baseAnc = prompt:FindFirstAncestorWhichIsA("BasePart")
	return baseAnc and baseAnc.Position or nil
end

function GunOps.hasPromptCompletedAttr(inst: Instance?): boolean
	if not inst then return false end
	if inst:GetAttribute("Grounded") == true
		or inst:GetAttribute("Armed") == true
		or inst:GetAttribute("Completed") == true
		or inst:GetAttribute("Done") == true
		or inst:GetAttribute("Activated") == true
		or inst:GetAttribute("Used") == true
		or inst:GetAttribute("Disabled") == true
		or inst:GetAttribute("Active") == false
	then
		return true
	end
	return false
end

function GunOps.findBossMechanicPrompts(bossInfo: any, myRootPos: Vector3): { { prompt: ProximityPrompt, pos: Vector3, score: number } }
	local shieldOn = GunOps.isBossShieldHoldPhase(bossInfo)
	if not shieldOn then
		return {}
	end
	local bPos = bossInfo.root.Position
	local bossArena = (bossInfo.model and bossInfo.model.Parent and bossInfo.model.Parent ~= workspace) and bossInfo.model.Parent or nil
	local containers: { Instance } = {}
	if bossArena then
		table.insert(containers, bossArena)
	end
	if bossInfo.container and bossInfo.container ~= workspace and bossInfo.container ~= bossArena then
		table.insert(containers, bossInfo.container)
	end
	for _, fxName in ipairs({ "EventFX", "ShieldFX", "PlaceFX" }) do
		local fx = workspace:FindFirstChild(fxName)
		if fx then table.insert(containers, fx) end
	end
	if #containers == 0 then
		table.insert(containers, workspace)
	end

	local blacklistWords = {
		"spawn", "summon", "challenge", "start", "begin", "wake", "awaken", "fight", "boss",
		"respawn", "reset", "retry", "replay", "throne", "altar", "shrine", "pedestal", "statue",
		"station", "terminal", "console", "kiosk", "pad", "plate", "lever", "door", "gate",
		"entrance", "lobby", "queue", "ready", "portal", "return", "leave", "exit", "home",
		"back", "teleport", "warp", "travel", "earth", "citadel", "harvest", "mine", "gather",
		"talk", "chat", "speak", "sit", "drive", "ride", "seat", "craft", "bench", "shop",
		"buy", "sell", "market", "stash", "chest", "loot", "claim", "pickup", "pick up",
		"collect", "drop", "open", "close", "scan", "think", "fuel", "trunk", "vehicle",
		"cruiser", "car", "keypad", "launch", "wardrobe", "power", "channel", "breakfast",
		"code", "memory", "bounty", "trade", "gift",
	}

	local bossUp = string.upper(tostring(bossInfo.name or ""))
	local isZeus = string.find(bossUp, "ZEUS", 1, true) ~= nil
	local isCollective = string.find(bossUp, "COLLECTIVE", 1, true) ~= nil

	local now = os.clock()
	local seen: { [ProximityPrompt]: boolean } = {}
	local candidates = {}
	local templateCounts: { [string]: number } = {}
	local anyHasHold = false

	local function scanInst(rootInst: Instance)
		for _, d in ipairs(rootInst:GetDescendants()) do
			if d:IsA("ProximityPrompt") and not seen[d] then
				seen[d] = true
				if not d.Enabled or not d:IsDescendantOf(workspace) then
					continue
				end
				if BOSS_BLOCKED_PROMPT_NAMES[d.Name] or isHouseDescendant(d) then
					continue
				end
				if bossInfo.model and d:IsDescendantOf(bossInfo.model) then
					continue
				end
				if d:GetAttribute("PadOnly") == true or d.KeyboardKeyCode == Enum.KeyCode.Unknown then
					continue
				end
				if (GunOps.BossFarm.promptCooldowns[d] or 0) > now then
					continue
				end
				local pInst = d.Parent
				local ancModel = d:FindFirstAncestorOfClass("Model")
				local checkModel = (ancModel and ancModel ~= workspace and ancModel ~= bossInfo.container and ancModel ~= bossInfo.model) and ancModel or nil
				if GunOps.hasPromptCompletedAttr(d) or GunOps.hasPromptCompletedAttr(pInst) or GunOps.hasPromptCompletedAttr(checkModel) then
					continue
				end
				local pPos = GunOps.getPromptWorldPosSimple(d)
				if not pPos or (pPos - bPos).Magnitude > 260 then
					continue
				end

				local gpInst = pInst and pInst.Parent or nil
				local pName = pInst and pInst.Name or ""
				local gpName = (gpInst and gpInst ~= workspace and gpInst ~= bossInfo.container) and gpInst.Name or ""
				local actText = tostring(d.ActionText or "")
				local objText = tostring(d.ObjectText or "")
				local actLow = string.lower(actText)
				local objLow = string.lower(objText)

				if string.find(actLow, "%f[%a]grounded%f[%A]") or string.find(objLow, "%f[%a]grounded%f[%A]")
					or string.find(actLow, "%f[%a]armed%f[%A]") or string.find(objLow, "%f[%a]armed%f[%A]")
					or string.find(actLow, "%f[%a]completed%f[%A]") or string.find(objLow, "%f[%a]completed%f[%A]")
					or string.find(actLow, "%f[%a]done%f[%A]") or string.find(objLow, "%f[%a]done%f[%A]")
				then
					continue
				end

				local blob = string.lower(d.Name .. " " .. pName .. " " .. gpName .. " " .. actText .. " " .. objText)
				local blacklisted = false
				for _, bw in ipairs(blacklistWords) do
					if string.find(blob, bw, 1, true) then
						blacklisted = true
						break
					end
				end
				if blacklisted then
					continue
				end

				local isZeusKw = string.find(blob, "%f[%a]ground%f[%A]") ~= nil
					or string.find(blob, "%f[%a]rod%f[%A]") ~= nil
					or string.find(blob, "%f[%a]rods%f[%A]") ~= nil
					or string.find(blob, "lightning", 1, true) ~= nil
					or string.find(blob, "thunder", 1, true) ~= nil
					or string.find(blob, "conductor", 1, true) ~= nil
					or string.find(blob, "arrester", 1, true) ~= nil
					or string.find(blob, "coil", 1, true) ~= nil
					or string.find(blob, "conduit", 1, true) ~= nil
					or string.find(blob, "pylon", 1, true) ~= nil

				local isCollectiveKw = string.find(blob, "%f[%a]arm%f[%A]") ~= nil
					or string.find(blob, "charge", 1, true) ~= nil
					or string.find(blob, "charges", 1, true) ~= nil
					or string.find(blob, "bomb", 1, true) ~= nil
					or string.find(blob, "detonat", 1, true) ~= nil
					or string.find(blob, "explosive", 1, true) ~= nil
					or string.find(blob, "overload", 1, true) ~= nil
					or string.find(blob, "compress", 1, true) ~= nil
					or string.find(blob, "disrupt", 1, true) ~= nil
					or string.find(blob, "pylon", 1, true) ~= nil
					or string.find(blob, "conduit", 1, true) ~= nil
					or string.find(blob, "relay", 1, true) ~= nil
					or string.find(blob, "capacitor", 1, true) ~= nil
					or string.find(blob, "cell", 1, true) ~= nil

				local isGenericKw = string.find(blob, "shield", 1, true) ~= nil
					or string.find(blob, "disable", 1, true) ~= nil
					or string.find(blob, "overload", 1, true) ~= nil
					or string.find(blob, "disrupt", 1, true) ~= nil
					or string.find(blob, "discharge", 1, true) ~= nil
					or string.find(blob, "stabiliz", 1, true) ~= nil
					or string.find(blob, "anchor", 1, true) ~= nil
					or string.find(blob, "fuse", 1, true) ~= nil
					or string.find(blob, "relay", 1, true) ~= nil
					or string.find(blob, "coil", 1, true) ~= nil
					or string.find(blob, "conduit", 1, true) ~= nil
					or string.find(blob, "pylon", 1, true) ~= nil

				local isMechKw = isZeusKw or isCollectiveKw or isGenericKw
				local bossSpecificKw = (isZeus and isZeusKw) or (isCollective and isCollectiveKw)
				local holdDur = tonumber(d.HoldDuration) or 0
				local holdBucket = math.round(holdDur * 10)
				if holdDur > 0.05 then
					anyHasHold = true
				end
				local inArena = (bossArena ~= nil and d:IsDescendantOf(bossArena))
					or (bossInfo.container ~= nil and bossInfo.container ~= workspace and d:IsDescendantOf(bossInfo.container))
				local tmplKey = actLow .. "|" .. tostring(holdBucket)
				templateCounts[tmplKey] = (templateCounts[tmplKey] or 0) + 1

				table.insert(candidates, {
					prompt = d,
					pos = pPos,
					holdDur = holdDur,
					actionLow = actLow,
					holdBucket = holdBucket,
					tmplKey = tmplKey,
					inArena = inArena,
					isMechKw = isMechKw,
					bossSpecificKw = bossSpecificKw,
				})
			end
		end
	end

	for _, c in ipairs(containers) do
		scanInst(c)
	end
	if #candidates == 0 and bossInfo.container ~= workspace then
		for _, ch in ipairs(workspace:GetChildren()) do
			if ch:IsA("BasePart") or (ch:IsA("Model") and not isHouseDescendant(ch) and ch ~= LocalPlayer.Character and ch ~= bossInfo.model) then
				scanInst(ch)
			end
		end
	end

	local lastTmpl = GunOps.BossFarm.lastMechTemplate
	local hasFreshTmpl = lastTmpl ~= nil and (now - lastTmpl.at) <= 60 and lastTmpl.bossName == bossInfo.name
	local out: { { prompt: ProximityPrompt, pos: Vector3, score: number } } = {}

	for _, c in ipairs(candidates) do
		if anyHasHold and c.holdDur <= 0.05 and not c.bossSpecificKw then
			continue
		end
		local groupCount = templateCounts[c.tmplKey] or 1
		local matchesLastTmpl = hasFreshTmpl
			and c.actionLow == lastTmpl.actionText
			and c.holdBucket == lastTmpl.holdBucket
		if not c.isMechKw and not matchesLastTmpl then
			if not (c.holdDur > 0.05 and (c.inArena or groupCount >= 2)) then
				continue
			end
		end

		local score = (matchesLastTmpl and 3000 or 0)
			+ ((groupCount >= 2 and c.holdDur > 0.05) and 2000 or 0)
			+ (c.bossSpecificKw and 1400 or (c.isMechKw and 900 or 0))
			+ (c.inArena and 400 or 0)
			+ (c.holdDur > 0.05 and 250 or 0)
			- (c.pos - myRootPos).Magnitude
		table.insert(out, { prompt = c.prompt, pos = c.pos, score = score })
	end

	table.sort(out, function(a, b) return a.score > b.score end)
	return out
end

function GunOps.interactBossMechanicPrompt(pr: ProximityPrompt, targetPos: Vector3, bossInfo: any, myToken: number): boolean
	if not pr or not pr.Parent or not pr.Enabled then
		return false
	end
	local char, hum, root = getCharParts()
	if not char or not hum or not root or hum.Health <= 0 then
		return false
	end

	State.BossInteractBusy = true
	deactivateHeldWeapon(char)
	clearLockedAimState()
	GunOps.endBossPromptHold()

	local origActionText = tostring(pr.ActionText or "")
	local origObjectText = tostring(pr.ObjectText or "")
	local origParent = pr.Parent
	local origParentCompleted = GunOps.hasPromptCompletedAttr(origParent)
	local origModelCompleted = false
	local checkAncModel = pr:FindFirstAncestorOfClass("Model")
	if checkAncModel and checkAncModel ~= workspace and checkAncModel ~= bossInfo.container and checkAncModel ~= bossInfo.model then
		origModelCompleted = GunOps.hasPromptCompletedAttr(checkAncModel)
	else
		checkAncModel = nil
	end

	local origBossCounters: { [string]: number } = {}
	if bossInfo and bossInfo.model then
		pcall(function()
			for k, v in pairs(bossInfo.model:GetAttributes()) do
				if type(v) == "number" then
					local kl = string.lower(tostring(k))
					if string.find(kl, "rod", 1, true)
						or string.find(kl, "charge", 1, true)
						or string.find(kl, "ground", 1, true)
						or string.find(kl, "arm", 1, true)
						or string.find(kl, "node", 1, true)
						or string.find(kl, "count", 1, true)
						or string.find(kl, "done", 1, true)
						or string.find(kl, "progress", 1, true)
					then
						origBossCounters[k] = v
					end
				end
			end
		end)
	end

	local function getCalloutText(): string
		local txt = ""
		pcall(function()
			local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
			local rh = pg and pg:FindFirstChild("RaidHUD")
			local bc = rh and rh:FindFirstChild("BossCallout")
			if bc and bc:IsA("TextLabel") and bc.Parent then
				txt = tostring(bc.Text or "")
			end
		end)
		return txt
	end

	local attemptCallout = getCalloutText()
	local triggeredAt = 0

	local function isServerConfirmed(): boolean
		if not pr.Parent or not pr:IsDescendantOf(workspace) then
			return true
		end
		local okEn, isEn = pcall(function() return pr.Enabled end)
		if not okEn or not isEn then
			return true
		end
		if not bossInfo or not bossInfo.model or not bossInfo.model.Parent then
			return true
		end
		if not GunOps.isBossShieldHoldPhase({ model = bossInfo.model, bossPhase = bossInfo.model:GetAttribute("BossPhase") }) then
			return true
		end
		local okTxt, curAct, curObj = pcall(function()
			return tostring(pr.ActionText or ""), tostring(pr.ObjectText or "")
		end)
		if okTxt and (curAct ~= origActionText or curObj ~= origObjectText) then
			return true
		end
		if (not origParentCompleted and GunOps.hasPromptCompletedAttr(origParent))
			or (not origModelCompleted and checkAncModel and GunOps.hasPromptCompletedAttr(checkAncModel))
		then
			return true
		end
		for k, v0 in pairs(origBossCounters) do
			local curV = tonumber(bossInfo.model:GetAttribute(k))
			if curV and curV > v0 then
				return true
			end
		end
		if triggeredAt > 0 then
			local curTxt = getCalloutText()
			if curTxt ~= "" and curTxt ~= attemptCallout then
				local low = string.lower(curTxt)
				if string.find(low, "/4", 1, true)
					or string.find(low, "ground", 1, true)
					or string.find(low, "arm", 1, true)
					or string.find(low, "rod", 1, true)
					or string.find(low, "charge", 1, true)
					or string.find(low, "shield", 1, true)
					or string.find(low, "compressed", 1, true)
				then
					return true
				end
			end
		end
		return false
	end

	local function isAborted(): boolean
		return (not State.AutoBoss) or (myToken ~= GunOps.BossFarm.token) or destroyed
	end

	local origLOS, origExcl, origDist = true, Enum.ProximityPromptExclusivity.OnePerButton, 10
	pcall(function()
		origLOS = pr.RequiresLineOfSight
		origExcl = pr.Exclusivity
		origDist = pr.MaxActivationDistance
		local pps = game:GetService("ProximityPromptService")
		if pps and not pps.Enabled then pps.Enabled = true end
		pr.RequiresLineOfSight = false
		pr.Exclusivity = Enum.ProximityPromptExclusivity.AlwaysShow
		if pr.MaxActivationDistance < 18 then
			pr.MaxActivationDistance = 18
		end
	end)

	local excList: { Instance } = { char }
	if bossInfo and bossInfo.model then table.insert(excList, bossInfo.model) end
	local prPart = pr:FindFirstAncestorWhichIsA("BasePart")
	local stepOut = 2.4
	if prPart and prPart.CanCollide then
		stepOut = math.clamp(math.max(prPart.Size.X, prPart.Size.Z) * 0.5 + 1.4, 2.4, 4.2)
	end
	if checkAncModel then
		table.insert(excList, checkAncModel)
	elseif prPart then
		table.insert(excList, prPart)
	end
	local rpFloor = RaycastParams.new()
	rpFloor.FilterType = Enum.RaycastFilterType.Exclude
	rpFloor.FilterDescendantsInstances = excList

	local fromTarget = Vector3.new(root.Position.X - targetPos.X, 0, root.Position.Z - targetPos.Z)
	if fromTarget.Magnitude < 0.25 and bossInfo and bossInfo.root then
		fromTarget = Vector3.new(bossInfo.root.Position.X - targetPos.X, 0, bossInfo.root.Position.Z - targetPos.Z)
	end
	local sideDir = (fromTarget.Magnitude > 0.2 and fromTarget.Unit or Vector3.new(0, 0, 1))
	local standXZ = targetPos + sideDir * stepOut
	local flHit = workspace:Raycast(standXZ + Vector3.new(0, 8.0, 0), Vector3.new(0, -24, 0), rpFloor)
	if not flHit then
		flHit = workspace:Raycast(targetPos + Vector3.new(0, 8.0, 0), Vector3.new(0, -24, 0), rpFloor)
	end
	local standHeight = math.clamp((hum.HipHeight or 2) + (root.Size.Y * 0.5), 2.5, 4.0)
	local standPos = flHit and Vector3.new(standXZ.X, flHit.Position.Y + standHeight, standXZ.Z) or (standXZ + Vector3.new(0, 1.5, 0))

	local promptShown = false
	local holdBegan = false
	local triggered = false
	local holdStartedAt = 0
	local holdDeadline = 0
	local holdDur = tonumber(pr.HoldDuration) or 0

	local cTrig = pr.Triggered:Connect(function()
		triggered = true
		triggeredAt = os.clock()
	end)
	local cShow = pr.PromptShown:Connect(function()
		promptShown = true
	end)
	local cBegan = pr.PromptButtonHoldBegan:Connect(function()
		holdBegan = true
		holdStartedAt = os.clock()
		local liveDur = tonumber(pr.HoldDuration) or holdDur
		holdDeadline = math.max(holdDeadline, holdStartedAt + liveDur + 0.40)
	end)
	local cEnded = pr.PromptButtonHoldEnded:Connect(function()
		if not triggered and not isServerConfirmed() then
			holdBegan = false
		end
	end)

	local function pinAtPromptSpot()
		local cNow, hNow, rNow = getCharParts()
		if not cNow or not hNow or not rNow or hNow.Health <= 0 then return false end
		hNow.Sit = false
		hNow.PlatformStand = false
		rNow.Anchored = false
		rNow.AssemblyLinearVelocity = Vector3.zero
		rNow.AssemblyAngularVelocity = Vector3.zero
		if (rNow.Position - standPos).Magnitude > 1.8 or (rNow.Position - targetPos).Magnitude > 4.2 then
			local look = Vector3.new(targetPos.X, standPos.Y, targetPos.Z)
			local cf = ((look - standPos).Magnitude > 0.2 and CFrame.lookAt(standPos, look) or CFrame.new(standPos))
			cNow:PivotTo(cf)
			rNow.AssemblyLinearVelocity = Vector3.zero
		end
		pcall(function()
			local minDist = math.max(origDist or 10, 12)
			if pr.Parent and pr.MaxActivationDistance < minDist then
				pr.MaxActivationDistance = minDist
			end
			if pr.RequiresLineOfSight then
				pr.RequiresLineOfSight = false
			end
		end)
		pcall(function()
			local cam = workspace.CurrentCamera
			if cam and cam.CameraType ~= Enum.CameraType.Scriptable then
				if (cam.CFrame.Position - targetPos).Magnitude > 20 or not promptShown then
					local camPos = standPos + sideDir * 7.0 + Vector3.new(0, 4.0, 0)
					if (camPos - targetPos).Magnitude > 0.5 then
						cam.CFrame = CFrame.lookAt(camPos, targetPos)
					end
				end
				cam.Focus = CFrame.new(targetPos)
			end
		end)
		return true
	end

	pcall(function()
		LocalPlayer:RequestStreamAroundAsync(targetPos, 0.8)
	end)
	pinAtPromptSpot()

	local tJoin = os.clock()
	local settleMinEnd = tJoin + 0.15
	local settleMaxEnd = tJoin + 0.28
	while not isServerConfirmed() and not isAborted() do
		local nowClk = os.clock()
		if nowClk >= settleMaxEnd or (promptShown and nowClk >= settleMinEnd) then
			break
		end
		pinAtPromptSpot()
		task.wait(0.025)
	end

	local confirmed = isServerConfirmed()
	if not confirmed and not isAborted() then
		for attempt = 1, 3 do
			if isServerConfirmed() or isAborted() then
				confirmed = isServerConfirmed()
				break
			end
			if attempt > 1 then
				local settleEnd = os.clock() + 0.18
				while os.clock() < settleEnd and not isServerConfirmed() and not isAborted() do
					pinAtPromptSpot()
					task.wait(0.03)
				end
				if isServerConfirmed() or isAborted() then
					confirmed = isServerConfirmed()
					break
				end
			end

			attemptCallout = getCalloutText()
			triggered = false
			triggeredAt = 0
			holdBegan = false
			holdStartedAt = 0
			holdDur = tonumber(pr.HoldDuration) or 0

			if holdDur <= 0.05 then
				GunOps.BossFarm.heldPrompt = pr
				pinAtPromptSpot()
				pcall(function() pr:InputHoldBegin() end)
				task.wait(0.06)
				GunOps.endBossPromptHold()
				local fireFn = resolveExecGlobalFn("fireproximityprompt")
				if type(fireFn) == "function" and not isServerConfirmed() and not isAborted() then
					pcall(fireFn, pr)
				end
				local wEnd = os.clock() + 0.45
				while os.clock() < wEnd and not isServerConfirmed() and not isAborted() do
					pinAtPromptSpot()
					task.wait(0.025)
				end
			else
				pinAtPromptSpot()
				GunOps.BossFarm.heldPrompt = pr
				local lastBeginAt = 0
				holdDeadline = os.clock() + math.clamp(holdDur + 0.60, 0.55, 5.0)
				while os.clock() < holdDeadline and not triggered and not isServerConfirmed() and not isAborted() do
					pinAtPromptSpot()
					if not holdBegan and (os.clock() - lastBeginAt) >= 0.12 then
						lastBeginAt = os.clock()
						pcall(function() pr:InputHoldBegin() end)
					end
					task.wait(0.025)
				end
				GunOps.endBossPromptHold()
				local sDeadline = os.clock() + 0.55
				while os.clock() < sDeadline and not isServerConfirmed() and not isAborted() do
					pinAtPromptSpot()
					task.wait(0.025)
				end
			end

			confirmed = isServerConfirmed()
			if confirmed then
				break
			end
		end
	end

	GunOps.endBossPromptHold()
	pcall(function()
		if pr.Parent then
			pr.RequiresLineOfSight = origLOS
			pr.Exclusivity = origExcl
			pr.MaxActivationDistance = origDist
		end
	end)
	cTrig:Disconnect()
	cShow:Disconnect()
	cBegan:Disconnect()
	cEnded:Disconnect()
	State.BossInteractBusy = false

	if confirmed then
		GunOps.BossFarm.lastMechTemplate = {
			bossName = bossInfo.name,
			actionText = string.lower(origActionText),
			holdBucket = math.round((tonumber(pr.HoldDuration) or holdDur) * 10),
			at = os.clock(),
		}
		GunOps.BossFarm.promptCooldowns[pr] = os.clock() + 0.25
		return true
	end
	GunOps.BossFarm.promptCooldowns[pr] = os.clock() + 0.65
	return false
end

function GunOps.startAutoBossLoop(myToken: number)
	ensureInteractionWatchers()
	installAimHook()
	installMultiBeamRemoteHook()
	task.spawn(function()
		local lastBossRootPos: Vector3? = nil
		local wasInBoss = false
		local wasShieldPhase = false
		while State.AutoBoss and myToken == GunOps.BossFarm.token and not destroyed do
			local char, hum, root = getCharParts()
			if not char or not hum or not root or hum.Health <= 0 then
				State.BossInteractBusy = false
				GunOps.endBossPromptHold()
				clearLockedAimState()
				State.LastAuraTargetName = "Waiting Respawn..."
				GunOps.bumpUiRefresh(false)
				task.wait(0.15)
				continue
			end

			local yPre = false
			if State.PauseOnRegen then
				if (char:GetAttribute("Regenerating") == true) or (LocalPlayer:GetAttribute("Regenerating") == true)
					or (char:GetAttribute("Crawling") == true) or (os.clock() < (State.RegenPauseUntil or 0))
				then
					yPre = true
				end
			end
			local heldPre = char:FindFirstChildOfClass("Tool")
			if (heldPre and GunOps.HEAL_ITEM_SET[heldPre.Name] == true)
				or (char:GetAttribute("MechGrab") == true) or (char:GetAttribute("MechClinging") == true)
				or (os.clock() < (State.MechManualPauseUntil or 0)) or (os.clock() < (State.SkillPauseUntil or 0))
				or State.ModalUiOpen
			then
				yPre = true
			end
			if yPre then
				State.BossInteractBusy = false
				GunOps.endBossPromptHold()
				deactivateHeldWeapon(char)
				clearLockedAimState()
				State.LastAuraTargetName = "Boss Paused (Regen/Mech/UI)"
				GunOps.bumpUiRefresh(false)
				task.wait(0.14)
				continue
			end

			local boss = GunOps.findActiveRaidBossForFarm(root.Position)
			if not boss or not boss.model or not boss.model.Parent then
				if wasInBoss and lastBossRootPos then
					wasInBoss = false
					sweepNearbyDrops(true, lastBossRootPos)
					lastBossRootPos = nil
				end
				wasShieldPhase = false
				deactivateHeldWeapon(char)
				clearLockedAimState()
				State.LastAuraTargetName = "Waiting Boss in Arena..."
				GunOps.bumpUiRefresh(false)
				task.wait(0.25)
				continue
			end

			wasInBoss = true
			lastBossRootPos = boss.root.Position

			local cam = workspace.CurrentCamera
			if cam and cam.CameraType == Enum.CameraType.Scriptable and not boss.fighting then
				State.LastAuraTargetName = boss.name .. " Intro (waiting)..."
				GunOps.bumpUiRefresh(false)
				task.wait(0.15)
				continue
			end

			local shieldOn = GunOps.isBossShieldHoldPhase(boss)
			if wasShieldPhase and not shieldOn then
				table.clear(GunOps.BossFarm.promptCooldowns)
			end
			wasShieldPhase = shieldOn

			if shieldOn then
				local mechPrompts = GunOps.findBossMechanicPrompts(boss, root.Position)
				if #mechPrompts > 0 then
					State.LastAuraTargetName = string.format("%s [Hold E: %d left]", boss.name, #mechPrompts)
					GunOps.bumpUiRefresh(true)
					local firstP = mechPrompts[1]
					GunOps.interactBossMechanicPrompt(firstP.prompt, firstP.pos, boss, myToken)
					task.wait(0.05)
					continue
				else
					State.LastAuraTargetName = string.format("%s [%s Shield - Scanning Rods/Charges]", boss.name, tostring(boss.bossPhase))
					deactivateHeldWeapon(char)
					clearLockedAimState()
					GunOps.bumpUiRefresh(false)
					task.wait(0.12)
					continue
				end
			end

			local bPos = boss.root.Position
			local flatDiff = Vector3.new(root.Position.X - bPos.X, 0, root.Position.Z - bPos.Z)
			local prefDir = (flatDiff.Magnitude > 0.4 and flatDiff.Unit or Vector3.new(0, 0, 1))
			local curDist = (bPos - root.Position).Magnitude
			local losOk = (curDist <= 60) and hasClearShotToTarget(root.Position, boss.model, boss.root, char)
			if not losOk then
				local spot, _ = findBestAttackSpot(char, root, boss.model, boss.root, prefDir, 28, false)
				if spot then
					local movedDist = (spot - root.Position).Magnitude
					if movedDist > 5.0 then
						hum.Sit = false
						hum.PlatformStand = false
						root.Anchored = false
						root.AssemblyLinearVelocity = Vector3.zero
						root.AssemblyAngularVelocity = Vector3.zero
						local lookPt = Vector3.new(bPos.X, spot.Y, bPos.Z)
						char:PivotTo((lookPt - spot).Magnitude > 0.3 and CFrame.lookAt(spot, lookPt) or CFrame.new(spot))
						root.AssemblyLinearVelocity = Vector3.zero
						if movedDist > 20 then
							task.wait(0.26)
						elseif curDist > 40 then
							task.wait(0.12)
						end
						char, hum, root = getCharParts()
						if not char or not hum or not root or hum.Health <= 0 then continue end
					end
				end
			end

			State.LockedTargetModel = boss.model
			State.LockedTargetRoot = boss.root
			State.LastAuraTargetName = string.format("%s (%dm • HP %d/%d)", boss.name, math.floor((boss.root.Position - root.Position).Magnitude), math.floor(boss.hp), math.floor(boss.maxHp))
			local aimPos, aimPart = GunOps.getTargetAimPointAndPart(boss, char, root)
			currentAimModel = boss.model
			currentAimPart = aimPart
			State.LockedAimPart = aimPart
			syncServerAimToPosition(aimPos, true)

			local held = char:FindFirstChildOfClass("Tool")
			local mechLockout = (char:GetAttribute("MechDeployed") == true and not held) or (os.clock() < (State.ManualUnequipUntil or 0))
			if State.AutoEquipGun and not mechLockout then
				local heldIsGun = held and GunOps.isGunTool(held) or false
				if not heldIsGun then
					held = equipBestWeapon("ranged") or equipBestWeapon("melee")
				end
			end
			if held and held.Parent == char and not isPortalGunTool(held) and GunOps.HEAL_ITEM_SET[held.Name] ~= true then
				pulseWeaponOnce(char, root, held, aimPos, boss, true, aimPart, true)
			end
			fireAuxiliaryCombatChannels(char, root, boss, aimPos)
			GunOps.bumpUiRefresh(false)
			task.wait(0.045)
		end

		State.BossInteractBusy = false
		GunOps.endBossPromptHold()
		if not State.AutoBoss then
			deactivateHeldWeapon(LocalPlayer.Character)
			if not GunOps.shouldUseCenterAim() then
				clearLockedAimState()
			end
			GunOps.bumpUiRefresh(true)
		end
	end)
end

local function performAimAndShoot(targetModel: Model, targetRoot: BasePart, preferMeleeClose: boolean?)
	local char, hum, root = getCharParts()
	if not char or not hum or not root or hum.Health <= 0 then
		return
	end
	local yielded, _ = isCombatYielded(char, root)
	if yielded then
		deactivateHeldWeapon(char)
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

	local mechUnarmed = State.UserUnequippedForMech and char:GetAttribute("MechDeployed") == true and (not held)
	if State.AutoEquipGun and not mechUnarmed and bestWeapon and held ~= bestWeapon then
		State.LastScriptEquipAt = os.clock()
		pcall(function()
			hum:EquipTool(bestWeapon)
		end)
		held = bestWeapon
		GunOps.updateHoldingPortalGun()
	elseif held and isPortalGunTool(held) then
		return
	end

	if held and not isPortalGunTool(held) and GunOps.HEAL_ITEM_SET[held.Name] ~= true then
		resetGunHeatAndLocks(held)
		local fireCooldown = (mobConfig.AutoHunt or State.FastAttack or State.AutoBoss) and math.clamp(tonumber(State.FastAttackSpeed) or 0.045, 0.025, 0.12) or 0.12
		local inWeaponRange = (isRanged and (dist <= 95) or (dist <= 13.5))
		if inWeaponRange and now - lastSwingClock >= fireCooldown then
			lastSwingClock = now
			fireWeaponBurst(held, char, nil, { model = targetModel, root = targetRoot, pos = targetRoot.Position })
		end
	end

	local mechLevel = tonumber(char:GetAttribute("MechLevel")) or 0
	if State.AuraUseMech and mechLevel > 0 and dist <= 28 and char:GetAttribute("MechDeployed") == true
		and char:GetAttribute("MechGrab") ~= true and char:GetAttribute("MechClinging") ~= true
	then
		local cyberArm = ReplicatedStorage:FindFirstChild("CyberArm")
		if cyberArm and cyberArm:IsA("RemoteEvent") and now - lastArmStrikeClock >= 0.45 then
			lastArmStrikeClock = now
			GunOps.callUnwrapped(cyberArm.FireServer, cyberArm, "aim", aimPos)
			GunOps.callUnwrapped(cyberArm.FireServer, cyberArm, "strike", aimPos)
		end
	end

	if LocalPlayer:GetAttribute("EyePatchOn") == true then
		local evilTech = ReplicatedStorage:FindFirstChild("EvilTech")
		local eyeLevel = tonumber(LocalPlayer:GetAttribute("EyeLevel")) or 0
		local srvNow = workspace:GetServerTimeNow()
		if evilTech and evilTech:IsA("RemoteEvent") then
			if eyeLevel >= 3 and (tonumber(LocalPlayer:GetAttribute("EvilReady_hack")) or 0) <= srvNow and dist <= 85 then
				GunOps.callUnwrapped(evilTech.FireServer, evilTech, "hack", targetModel)
			end
			if eyeLevel >= 5 and (tonumber(LocalPlayer:GetAttribute("EvilReady_blast")) or 0) <= srvNow and dist <= 120 then
				local dir = (aimPos - root.Position).Unit
				GunOps.callUnwrapped(evilTech.FireServer, evilTech, "blast", dir)
			end
		end
	end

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
	if State.PvPEnabled and State.PvPHasActiveTarget then
		return
	end
	local wantAim = (mobConfig.AutoAim or State.MultiDameAutoAim) and not mobConfig.AutoHunt and not State.BossAura and not State.AutoBoss
	if not wantAim then
		return
	end
	aimAcc += dt
	if aimAcc < aimInterval then
		return
	end
	aimAcc = 0

	local char = LocalPlayer.Character
	local _, _, root = getCharParts()
	local yielded, _ = isCombatYielded(char, root)
	if yielded then
		clearLockedAimState()
		return
	end

	local rangeStuds = State.MultiDameAutoAim and math.max(mobConfig.AimRange, 165) or mobConfig.AimRange
	local nearby = scanMobs(mobConfig.HuntFilters, rangeStuds, false, false)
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
		if aimPos and char and char:GetAttribute("MechDeployed") == true and os.clock() - lastArmAimClock >= 0.12 then
			lastArmAimClock = os.clock()
			local cyberArm = ReplicatedStorage:FindFirstChild("CyberArm")
			if cyberArm and cyberArm:IsA("RemoteEvent") then
				GunOps.callUnwrapped(cyberArm.FireServer, cyberArm, "aim", aimPos)
			end
		end
	else
		currentAimModel = nil
		currentAimPart = nil
		clearLockedAimState()
		pcall(function()
			LocalPlayer:SetAttribute("AimCenter", nil)
		end)
	end
end

local function refreshRuntimeLoop()
	local needLoop = (not destroyed) and (
		guardConfig.AntiVoid
		or guardConfig.AutoHeal
		or guardConfig.AutoEscapeHome
		or mobConfig.AutoAim
		or State.PvPEnabled
		or State.BossAura
		or State.AutoBoss
		or State.FastAttack
		or State.MultiDameAutoAim
		or mobConfig.MobEsp
		or mobConfig.NoOverheat
		or State.AutoNoOverheat
	)
	if needLoop and not guardConn then
		guardConn = RunService.Heartbeat:Connect(function(dt: number)
			if destroyed then
				return
			end
			GunOps.updateHoldingPortalGun()
			GunOps.refreshUiBlockFlags(false)
			if mobConfig.NoOverheat or State.AutoNoOverheat then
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
	if not (mobConfig.AutoAim or mobConfig.AutoHunt or State.PvPEnabled or State.BossAura or State.AutoBoss or State.MultiDameAutoAim) then
		uninstallAimHook()
	end
end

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
				local huntYielded, huntYieldReason = isCombatYielded(char, root)
				if huntYielded then
					deactivateHeldWeapon(char)
					lastDamageClock = nowStep
					engageStart += 0.14
					lastMobMsg = "Paused: " .. huntYieldReason
					task.wait(0.14)
					continue
				end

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

					if (not newSpot) or (not newClear and (nowStep - (noLosSinceClock :: number)) >= 1.6) or retargetAttempts >= 3 then
						markMobSkipped(targetModel)
						lastMobMsg = ("Skipped trapped mob in building: %s"):format(chosen.displayName)
						break
					end
				end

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
		if not GunOps.shouldUseCenterAim() then
			uninstallAimHook()
		end
	end)
end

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

	antiAfkIdledConn = LocalPlayer.Idled:Connect(function()
		if guardConfig.AntiAfk and not destroyed then
			triggerAntiAfkPulse()
		end
	end)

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
		ensureInteractionWatchers()
		installAimHook()
		installMultiBeamRemoteHook()
		aimAcc = aimInterval
		stepAutoAim(aimInterval)
	elseif not State.BossAura and not mobConfig.AutoHunt and not State.PvPEnabled and not State.MultiDameAutoAim then
		clearLockedAimState()
		uninstallAimHook(false)
	end
	refreshWeaponHook()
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
	GunOps.syncCombatFlags()
	if mobConfig.NoOverheat or State.AutoNoOverheat then
		local chNow = LocalPlayer.Character
		clearWeaponHeat(chNow, chNow and chNow:FindFirstChildOfClass("Tool") or nil)
	end
	refreshWeaponHook()
	refreshRuntimeLoop()
end

function Combat:SetShotMultiplier(_mult: number)
	State.ShotMultiplier = 1
	refreshWeaponHook()
	refreshRuntimeLoop()
end

function Combat:SetDamageMultiplier(mult: number)
	self:SetShotMultiplier(mult)
end

function Combat:SetMultiDame(_enabled: boolean, _mult: number?)
	State.MultiDameEnabled = false
	State.ShotMultiplier = 1
	GunOps.syncCombatFlags()
	refreshWeaponHook()
	refreshRuntimeLoop()
	GunOps.bumpUiRefresh(true)
end

function Combat:SetMultiDameAutoAim(enabled: boolean)
	State.ManualWeakpointAim = enabled == true
	GunOps.syncCombatFlags()
	if State.MultiDameAutoAim then
		ensureInteractionWatchers()
		installAimHook()
		installMultiBeamRemoteHook()
		aimAcc = aimInterval
		stepAutoAim(aimInterval)
	elseif not GunOps.shouldUseCenterAim() then
		clearLockedAimState()
		uninstallAimHook(false)
	end
	refreshWeaponHook()
	refreshRuntimeLoop()
end

function Combat:SetMultiGunCycle(_enabled: boolean)
	State.MultiGunCycle = false
	State.GunCycleIdx = 0
end

function Combat:SetBossAuraRange(rangeStuds: number)
	State.BossAuraRange = math.clamp(math.round(tonumber(rangeStuds) or 85), 15, 250)
end

function PvPOps.pickTarget(maxRange: number): any?
	local char, hum, root = getCharParts()
	if not char or not hum or not root or hum.Health <= 0 then
		return nil
	end
	local srvNow = workspace:GetServerTimeNow()
	local partnerHost = LocalPlayer:GetAttribute("PartnerHostId")
	local partnerGuest = LocalPlayer:GetAttribute("PartnerGuestId")
	local curDim = LocalPlayer:GetAttribute("CurrentDimension")
	local limit = tonumber(maxRange) or State.PvPRange or 250
	local lockedId = tonumber(State.PvPTargetUserId) or 0

	local bestEntry: any = nil
	local bestScore = -math.huge

	for _, p in ipairs(Players:GetPlayers()) do
		if p == LocalPlayer then
			continue
		end
		if lockedId ~= 0 and p.UserId ~= lockedId then
			continue
		end
		if lockedId == 0 and State.PvPSkipPartner and (
			(partnerHost ~= nil and p.UserId == partnerHost)
			or (partnerGuest ~= nil and p.UserId == partnerGuest)
		) then
			continue
		end

		local pChar = p.Character
		local pHum = pChar and pChar:FindFirstChildOfClass("Humanoid")
		local pHead = pChar and pChar:FindFirstChild("Head")
		local pRoot = pChar and (pChar:FindFirstChild("HumanoidRootPart") or pChar.PrimaryPart)
		if not pChar or not pHum or pHum.Health <= 0 then
			continue
		end
		local aimPart = (pHead and pHead:IsA("BasePart")) and pHead or ((pRoot and pRoot:IsA("BasePart")) and pRoot or nil)
		local rootPart = (pRoot and pRoot:IsA("BasePart")) and pRoot or aimPart
		if not aimPart or not rootPart then
			continue
		end

		local dist = (aimPart.Position - root.Position).Magnitude
		local effLimit = (lockedId ~= 0) and math.max(limit, 500) or limit
		if dist > effLimit then
			continue
		end

		local pDim = p:GetAttribute("CurrentDimension")
		if lockedId == 0 and pDim ~= nil and curDim ~= nil and pDim ~= curDim and dist > 200 then
			continue
		end

		local hasFF = pChar:FindFirstChildOfClass("ForceField") ~= nil
		local pvpOffUntil = tonumber(p:GetAttribute("PvPOffUntil")) or 0
		local isProtected = hasFF or (pvpOffUntil > srvNow)
		local bounty = tonumber(p:GetAttribute("Bounty")) or 0

		local score = (isProtected and -50000 or 0) - dist + math.min(bounty * 0.05, 80)
		if score > bestScore then
			bestScore = score
			bestEntry = {
				player = p,
				model = pChar,
				root = rootPart,
				head = aimPart,
				hum = pHum,
				pos = aimPart.Position,
				dist = dist,
				hp = pHum.Health,
				maxHp = pHum.MaxHealth,
				name = p.Name,
				displayName = p.DisplayName,
				bounty = bounty,
				isProtected = isProtected,
				pvpOffLeft = math.max(0, pvpOffUntil - srvNow),
				isPlayer = true,
			}
		end
	end
	return bestEntry
end

function PvPOps.startFastHoldLoop(myToken: number)
	task.spawn(function()
		while State.FastAttack and myToken == PvPOps.fastHoldToken and not destroyed do
			if State.ManualMouseHeld and not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
				State.ManualMouseHeld = false
			end
			if State.ManualMouseHeld and not State.BossAura and not mobConfig.AutoHunt and not (State.PvPEnabled and State.PvPHasActiveTarget and State.PvPAutoShoot) then
				GunOps.refreshUiBlockFlags(false)
				local char, hum, root = getCharParts()
				if char and hum and root and hum.Health > 0 and not State.CursorOverUi and not State.ModalUiOpen then
					local yielded, _ = isCombatYielded(char, root)
					if not yielded then
						local held = char:FindFirstChildOfClass("Tool")
						if held and not isPortalGunTool(held) and GunOps.HEAL_ITEM_SET[held.Name] ~= true then
							clearWeaponHeat(char, held)
							local aimPos: Vector3
							local aimPart: BasePart? = nil
							local targetObj: any = nil
							if State.PvPEnabled and State.PvPHasActiveTarget and State.LockedTargetModel and typeof(State.LockedAimPos) == "Vector3" then
								aimPos = State.LockedAimPos
								aimPart = State.LockedAimPart
								targetObj = { model = State.LockedTargetModel, root = State.LockedTargetRoot, pos = aimPos, isPlayer = true }
							elseif mobConfig.AutoAim or State.MultiDameAutoAim then
								local mTgt = getBestBossOrMobTarget(165, 185)
								if mTgt then
									targetObj = mTgt
									aimPos, aimPart = GunOps.getTargetAimPointAndPart(mTgt, char, root)
								else
									aimPos, aimPart = GunOps.getManualCrosshairAim(char, root)
								end
							else
								aimPos, aimPart = GunOps.getManualCrosshairAim(char, root)
							end
							if targetObj and ((aimPos - root.Position).Magnitude <= 35) then
								pulseTouchHitboxAura(char, targetObj)
							end
							pulseWeaponOnce(char, root, held, aimPos, targetObj, true, aimPart)
						end
					end
				end
			end
			task.wait(State.ManualMouseHeld and math.clamp(tonumber(State.FastAttackSpeed) or 0.045, 0.045, 0.20) or 0.07)
		end
	end)
end

function PvPOps.startLoop(myToken: number)
	ensureInteractionWatchers()
	installAimHook()
	installMultiBeamRemoteHook()
	task.spawn(function()
		while State.PvPEnabled and myToken == PvPOps.pvpToken and not destroyed do
			local char, hum, root = getCharParts()
			if not char or not hum or not root or hum.Health <= 0 then
				State.PvPHasActiveTarget = false
				State.LastPvPTargetName = "Waiting Respawn..."
				GunOps.bumpUiRefresh(false)
				task.wait(0.12)
				continue
			end

			local yielded, yieldReason = isCombatYielded(char, root)
			if yielded then
				State.PvPHasActiveTarget = false
				deactivateHeldWeapon(char)
				clearLockedAimState()
				State.LastPvPTargetName = "Paused: " .. yieldReason
				GunOps.bumpUiRefresh(false)
				task.wait(0.12)
				continue
			end

			local srvNow = workspace:GetServerTimeNow()
			if State.PvPAutoTurnOn and (tonumber(LocalPlayer:GetAttribute("PvPOffUntil")) or 0) > srvNow then
				local nowC = os.clock()
				if nowC - (State.LastPvPOnFireAt or 0) >= 1.5 then
					State.LastPvPOnFireAt = nowC
					local pvpRem = ReplicatedStorage:FindFirstChild("PvPOn")
					if pvpRem and pvpRem:IsA("RemoteEvent") then
						GunOps.callUnwrapped(pvpRem.FireServer, pvpRem)
					end
				end
			end

			local target = PvPOps.pickTarget(State.PvPRange)
			if not target or not target.head or not target.head.Parent then
				State.PvPHasActiveTarget = false
				State.LastPvPTargetName = (tonumber(State.PvPTargetUserId) or 0) ~= 0 and "Locked Player Out of Range/Dead" or "Scanning Players..."
				if not State.BossAura and not mobConfig.AutoAim and not State.MultiDameAutoAim and not mobConfig.AutoHunt then
					deactivateHeldWeapon(char)
					clearLockedAimState()
				end
				GunOps.bumpUiRefresh(false)
				task.wait(0.1)
				continue
			end

			local headPart: BasePart = target.head
			local aimPos = headPart.Position
			State.PvPHasActiveTarget = true
			State.LockedTargetModel = target.model
			State.LockedTargetRoot = target.root
			State.LockedAimPart = headPart
			State.LockedAimPos = aimPos

			local protTag = target.isProtected and (target.pvpOffLeft > 0 and string.format(" [PvP OFF %ds]", math.ceil(target.pvpOffLeft)) or " [Shield]") or ""
			State.LastPvPTargetName = string.format(
				"%s (%dm • HP %d/%d)%s",
				tostring(target.displayName or target.name),
				math.floor(target.dist or 0),
				math.floor(target.hp or 0),
				math.floor(target.maxHp or 100),
				protTag
			)

			syncServerAimToPosition(aimPos, true)

			if mobConfig.LockCameraOnAim then
				local cam = workspace.CurrentCamera
				if cam and cam.CameraType ~= Enum.CameraType.Scriptable and (cam.CFrame.Position - aimPos).Magnitude > 0.5 then
					cam.CFrame = CFrame.lookAt(cam.CFrame.Position, aimPos)
					cam.Focus = CFrame.new(aimPos)
				end
			end

			local myPvpOff = (tonumber(LocalPlayer:GetAttribute("PvPOffUntil")) or 0) - srvNow
			local canAttackTarget = (not target.isProtected) and (myPvpOff <= 0)
			if State.PvPAutoShoot and canAttackTarget and not State.ModalUiOpen then
				local held = char:FindFirstChildOfClass("Tool")
				local isTeleportingNow = (matMod and type(matMod.IsAutoCollecting) == "function" and matMod:IsAutoCollecting()) or false
				local mechLockout = (char:GetAttribute("MechDeployed") == true and not held) or (os.clock() < (State.ManualUnequipUntil or 0))
				if not isTeleportingNow and State.AutoEquipGun and not mechLockout then
					local heldIsWeapon = held and (GunOps.isGunTool(held) or MELEE_TOOLS[held.Name] ~= nil) or false
					if not heldIsWeapon and not held then
						local preferM = (target.dist or 999) <= 10 and pickBestWeaponTool(false) == nil
						held = equipBestWeapon(preferM and "melee" or "ranged") or equipBestWeapon("melee")
					end
				end

				if held and held.Parent == char and not isPortalGunTool(held) and GunOps.HEAL_ITEM_SET[held.Name] ~= true then
					pulseWeaponOnce(char, root, held, aimPos, target, true, headPart, true)
				end

				if (target.dist or 999) <= 28 then
					pulseTouchHitboxAura(char, target)
				end
			end

			GunOps.bumpUiRefresh(false)
			task.wait(State.FastAttack and math.clamp(tonumber(State.FastAttackSpeed) or 0.045, 0.045, 0.20) or 0.055)
		end

		if not State.PvPEnabled then
			State.PvPHasActiveTarget = false
			State.LastPvPTargetName = "None"
			if not State.BossAura then
				deactivateHeldWeapon(LocalPlayer.Character)
			end
			if not GunOps.shouldUseCenterAim() then
				clearLockedAimState()
			end
			GunOps.bumpUiRefresh(true)
		end
	end)
end

local function refreshPvPRuntimeState()
	local wasActive = State.PvPEnabled == true
	GunOps.syncCombatFlags()
	State.PvPHasActiveTarget = false
	PvPOps.pvpToken += 1
	if State.PvPEnabled then
		ensureInteractionWatchers()
		State.LastPvPTargetName = "Scanning Players..."
		local chNow = LocalPlayer.Character
		local heldNow = chNow and chNow:FindFirstChildOfClass("Tool") or nil
		clearWeaponHeat(chNow, heldNow)
		GunOps.inspectEquippedGunTool(heldNow)
		installAimHook()
		installMultiBeamRemoteHook()
		PvPOps.startLoop(PvPOps.pvpToken)
	else
		State.LastPvPTargetName = "None"
		if wasActive and not State.BossAura and not State.AutoBoss then
			deactivateHeldWeapon(LocalPlayer.Character)
		end
		if not GunOps.shouldUseCenterAim() then
			clearLockedAimState()
			pcall(function()
				LocalPlayer:SetAttribute("AimCenter", nil)
			end)
		end
	end
	refreshWeaponHook()
	refreshRuntimeLoop()
	GunOps.bumpUiRefresh(true)
end

function Combat:SetPvPEnabled(enabled: boolean, rangeStuds: number?)
	if rangeStuds ~= nil then
		State.PvPRange = math.clamp(math.round(tonumber(rangeStuds) or 250), 30, 600)
	end
	State.PvPAimEnabled = enabled == true
	refreshPvPRuntimeState()
end

function Combat:SetPlayerAutoAim(enabled: boolean, rangeStuds: number?)
	self:SetPvPEnabled(enabled, rangeStuds)
end

function Combat:SetPvPAutoShoot(enabled: boolean, rangeStuds: number?)
	if rangeStuds ~= nil then
		State.PvPRange = math.clamp(math.round(tonumber(rangeStuds) or 250), 30, 600)
	end
	State.PvPAutoShoot = enabled == true
	refreshPvPRuntimeState()
end

function Combat:SetPlayerAutoShoot(enabled: boolean, rangeStuds: number?)
	self:SetPvPAutoShoot(enabled, rangeStuds)
end

function Combat:SetPvPRange(rangeStuds: number)
	State.PvPRange = math.clamp(math.round(tonumber(rangeStuds) or 250), 30, 600)
end

function Combat:SetPvPTargetUserId(userId: number)
	State.PvPTargetUserId = math.round(tonumber(userId) or 0)
	GunOps.bumpUiRefresh(true)
end

function Combat:SetPvPAutoTurnOn(enabled: boolean)
	State.PvPAutoTurnOn = enabled == true
end

function Combat:SetPvPSkipPartner(enabled: boolean)
	State.PvPSkipPartner = enabled == true
end

function Combat:SetFastAttack(enabled: boolean, speedSec: number?)
	if speedSec ~= nil then
		State.FastAttackSpeed = math.clamp(tonumber(speedSec) or 0.045, 0.045, 0.20)
	end
	State.ManualFastAttack = enabled == true
	GunOps.syncCombatFlags()
	PvPOps.fastHoldToken += 1
	if State.FastAttack then
		ensureInteractionWatchers()
		GunOps.refreshUiBlockFlags(true)
		local chNow = LocalPlayer.Character
		clearWeaponHeat(chNow, chNow and chNow:FindFirstChildOfClass("Tool") or nil)
		installMultiBeamRemoteHook()
		PvPOps.startFastHoldLoop(PvPOps.fastHoldToken)
	else
		State.ManualMouseHeld = false
	end
	refreshWeaponHook()
	refreshRuntimeLoop()
	GunOps.bumpUiRefresh(true)
end

function Combat:SetFastAttackSpeed(speedSec: number)
	State.FastAttackSpeed = math.clamp(tonumber(speedSec) or 0.045, 0.045, 0.20)
	GunOps.bumpUiRefresh(true)
end

function Combat:GetPvPStatusText(): string
	local srvNow = workspace:GetServerTimeNow()
	local myPvpOff = (tonumber(LocalPlayer:GetAttribute("PvPOffUntil")) or 0) - srvNow
	local myPvpState = myPvpOff > 0 and string.format("OFF (%ds)", math.ceil(myPvpOff)) or "ON"
	local fastStr = State.FastAttack and string.format("ON (%.3fs)", tonumber(State.FastAttackSpeed) or 0.025) or "OFF"
	local modeStr = (tonumber(State.PvPTargetUserId) or 0) ~= 0 and ("Lock ID:" .. tostring(State.PvPTargetUserId)) or "Auto Nearest"
	return string.format(
		"PvP Combat: %s (%s) | AutoShoot: %s\nFastAttack: %s | Range: %dm | My PvP: %s\nHead Target: %s",
		State.PvPEnabled and "ON" or "OFF",
		modeStr,
		State.PvPAutoShoot and "ON" or "OFF",
		fastStr,
		tonumber(State.PvPRange) or 250,
		myPvpState,
		tostring(State.LastPvPTargetName or "None")
	)
end

function Combat:SetPauseOnRegen(enabled: boolean)
	State.PauseOnRegen = enabled == true
	GunOps.bumpUiRefresh(true)
end

function Combat:SetAutoEquipGun(enabled: boolean)
	State.AutoEquipGun = enabled == true
	GunOps.bumpUiRefresh(true)
end

function Combat:SetAuraUseMech(enabled: boolean)
	State.AuraUseMech = enabled == true
	GunOps.bumpUiRefresh(true)
end

function Combat:TriggerRegenNow(): (boolean, string)
	local char, hum = getCharParts()
	if not char or not hum or hum.Health <= 0 then
		return false, "Character dead/missing"
	end
	if State.PauseOnRegen then
		State.RegenPauseUntil = math.max(State.RegenPauseUntil or 0, os.clock() + 3.2)
		deactivateHeldWeapon(char)
	end
	local reqRegen = ReplicatedStorage:FindFirstChild("RequestRegen")
	if reqRegen and reqRegen:IsA("RemoteEvent") then
		GunOps.callUnwrapped(reqRegen.FireServer, reqRegen)
		GunOps.bumpUiRefresh(true)
		return true, "Triggered Regen (R) — Auto Shoot paused briefly"
	end
	tryUseBestHeal((hum.Health / math.max(1, hum.MaxHealth)) * 100)
	GunOps.bumpUiRefresh(true)
	return true, "Triggered backup heal"
end

function Combat:ToggleMechNow(): (boolean, string)
	local char, hum = getCharParts()
	if not char or not hum or hum.Health <= 0 then
		return false, "Character dead/missing"
	end
	if (tonumber(char:GetAttribute("MechLevel")) or 0) <= 0 then
		return false, "Mech Level is 0 (buy/unlock Mech first)"
	end
	State.MechManualPauseUntil = math.max(State.MechManualPauseUntil or 0, os.clock() + 0.95)
	deactivateHeldWeapon(char)
	local held = char:FindFirstChildOfClass("Tool")
	if held and isPortalGunTool(held) then
		pcall(function()
			hum:UnequipTools()
		end)
		GunOps.updateHoldingPortalGun()
	end
	if not CyberArmRemote or not CyberArmRemote.Parent then
		CyberArmRemote = ReplicatedStorage:FindFirstChild("CyberArm")
	end
	if CyberArmRemote and CyberArmRemote:IsA("RemoteEvent") then
		GunOps.callUnwrapped(CyberArmRemote.FireServer, CyberArmRemote, "toggle", nil)
		GunOps.bumpUiRefresh(true)
		return true, "Toggled Mech CyberArm (T)"
	end
	return false, "CyberArm remote missing"
end

function Combat:SetBossAura(enabled: boolean, rangeStuds: number?)
	if rangeStuds ~= nil then
		State.BossAuraRange = math.clamp(math.round(tonumber(rangeStuds) or 85), 15, 250)
	end
	State.BossAura = enabled == true
	State.AutoShootCombat = State.BossAura
	State.UserUnequippedForMech = false
	State.PausedReason = ""
	bossAuraToken += 1
	GunOps.syncCombatFlags()
	if State.BossAura then
		ensureInteractionWatchers()
		State.LastAuraTargetName = "Scanning..."
		local chNow = LocalPlayer.Character
		local heldNow = chNow and chNow:FindFirstChildOfClass("Tool") or nil
		clearWeaponHeat(chNow, heldNow)
		GunOps.inspectEquippedGunTool(heldNow)
		installAimHook()
		installMultiBeamRemoteHook()
		startBossAuraLoop(bossAuraToken)
	else
		State.LastAuraTargetName = "None"
		if not State.AutoBoss and not State.PvPEnabled then
			deactivateHeldWeapon(LocalPlayer.Character)
		end
		if not GunOps.shouldUseCenterAim() then
			clearLockedAimState()
			pcall(function()
				LocalPlayer:SetAttribute("AimCenter", nil)
			end)
		end
	end
	refreshWeaponHook()
	refreshRuntimeLoop()
	GunOps.bumpUiRefresh(true)
end

function Combat:SetAutoShootCombat(enabled: boolean, rangeStuds: number?)
	self:SetBossAura(enabled, rangeStuds)
end

function Combat:SetAutoBoss(enabled: boolean)
	State.AutoBoss = enabled == true
	State.BossInteractBusy = false
	State.UserUnequippedForMech = false
	State.PausedReason = ""
	GunOps.BossFarm.token += 1
	table.clear(GunOps.BossFarm.promptCooldowns)
	GunOps.BossFarm.lastMechTemplate = nil
	GunOps.syncCombatFlags()
	if State.AutoBoss then
		ensureInteractionWatchers()
		State.LastAuraTargetName = "Scanning Boss..."
		local chNow = LocalPlayer.Character
		local heldNow = chNow and chNow:FindFirstChildOfClass("Tool") or nil
		clearWeaponHeat(chNow, heldNow)
		GunOps.inspectEquippedGunTool(heldNow)
		installAimHook()
		installMultiBeamRemoteHook()
		GunOps.startAutoBossLoop(GunOps.BossFarm.token)
	else
		GunOps.endBossPromptHold()
		State.LastAuraTargetName = "None"
		if not State.BossAura and not State.PvPEnabled then
			deactivateHeldWeapon(LocalPlayer.Character)
		end
		if not GunOps.shouldUseCenterAim() then
			clearLockedAimState()
			pcall(function()
				LocalPlayer:SetAttribute("AimCenter", nil)
			end)
		end
	end
	refreshWeaponHook()
	refreshRuntimeLoop()
	GunOps.bumpUiRefresh(true)
end

function Combat:SetGunKillAura(enabled: boolean, rangeStuds: number?)
	self:SetBossAura(enabled, rangeStuds)
end

function Combat:SetDamageBoost(enabled: boolean, _mult: number?)
	self:SetBossAura(enabled, State.BossAuraRange)
end

function Combat:GetBossAuraStatusText(): string
	local bossStr = State.AutoBoss and "ON" or "OFF"
	local auraStr = State.BossAura and "ON" or "OFF"
	local hookStr = tostring(State.HookStatus or "Standby")

	local charNow = LocalPlayer.Character
	local heldNow = charNow and charNow:FindFirstChildOfClass("Tool") or nil
	local gunName = "None"
	if heldNow and not isPortalGunTool(heldNow) and GunOps.HEAL_ITEM_SET[heldNow.Name] ~= true then
		gunName = heldNow.Name
	elseif heldNow then
		gunName = heldNow.Name .. " (Held)"
	else
		local bestG = pickBestWeaponTool(false)
		if bestG then
			gunName = bestG.Name .. " (Bag)"
		end
	end

	local capEntry = (heldNow and State.CapturedByTool and State.CapturedByTool[heldNow.Name]) or nil
	local knownEntry = (heldNow and State.KnownToolRemotes and State.KnownToolRemotes[heldNow.Name]) or nil
	local remStr = "Waiting 1st shot"
	if capEntry then
		remStr = string.format("%s (%da/%s)", tostring(capEntry.remoteName), tonumber(capEntry.n) or 0, capEntry.callKind == "InvokeServer" and "RF" or "RE")
	elseif State.LastCapturedRemoteName and State.LastCapturedRemoteName ~= "None" then
		remStr = tostring(State.LastCapturedRemoteName)
	elseif knownEntry then
		remStr = string.format("Known:%s (Wait 1st shot)", tostring(knownEntry.name))
	end

	local targetStr = tostring(State.LastAuraTargetName or "None")
	if (targetStr == "None" or targetStr == "") and State.LockedTargetModel and State.LockedTargetModel.Parent then
		targetStr = State.LockedTargetModel.Name
	end

	local mechDeployed = (charNow and charNow:GetAttribute("MechDeployed") == true) and "ON" or "OFF"
	local isRegen = ((charNow and charNow:GetAttribute("Regenerating") == true) or (LocalPlayer:GetAttribute("Regenerating") == true)) and "REGEN" or "Ready"
	local pauseNote = (State.PausedReason and State.PausedReason ~= "") and (" | Yield: " .. State.PausedReason) or ""

	return string.format(
		"AutoBoss: %s | AutoShoot: %s | Hook: %s\nGun: %s | Rem: %s | Shots: %d\nMech: %s | Regen: %s%s | Target: %s",
		bossStr,
		auraStr,
		hookStr,
		gunName,
		remStr,
		tonumber(State.TotalMultiShotsSent) or 0,
		mechDeployed,
		isRegen,
		pauseNote,
		targetStr
	)
end

function Combat:GetDamageBoostStatusText(): string
	return self:GetBossAuraStatusText()
end

function Combat:SetAutoHunt(enabled: boolean, maxDist: number?)
	if maxDist ~= nil then
		mobConfig.MaxHuntDist = math.clamp(math.round(maxDist), 100, 5000)
	end
	mobConfig.AutoHunt = enabled == true
	State.UserUnequippedForMech = false
	huntToken += 1
	GunOps.syncCombatFlags()
	if enabled then
		ensureInteractionWatchers()
		local chNow = LocalPlayer.Character
		clearWeaponHeat(chNow, chNow and chNow:FindFirstChildOfClass("Tool") or nil)
		installAimHook()
		installMultiBeamRemoteHook()
		startAutoHuntLoop(huntToken)
	else
		lastMobMsg = "Idle"
	end
	refreshWeaponHook()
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
		MultiDame = State.MultiDameEnabled,
		MultiDameAutoAim = State.MultiDameAutoAim,
		MultiGunCycle = State.MultiGunCycle,
		BossAura = State.BossAura,
		AutoShootCombat = State.AutoShootCombat,
		AutoBoss = State.AutoBoss,
		PauseOnRegen = State.PauseOnRegen,
		AutoEquipGun = State.AutoEquipGun,
		AuraUseMech = State.AuraUseMech,
		PvPEnabled = State.PvPEnabled,
		PvPAimEnabled = State.PvPAimEnabled,
		PvPAutoShoot = State.PvPAutoShoot,
		PvPAutoTurnOn = State.PvPAutoTurnOn,
		PvPSkipPartner = State.PvPSkipPartner,
		FastAttack = State.FastAttack,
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
	return ("HP: %s | Mobs: %d | Nearest: %s | Filter: %s\nGuardian: Void=%s Heal=%s Home=%s AFK=%s\nAim (%s): %s | Fire: %dx (%s) | Farm: %s"):format(
		hpStr,
		#mobs,
		nearestStr,
		getHuntFilterLabel(),
		guardConfig.AntiVoid and "ON" or "OFF",
		guardConfig.AutoHeal and "ON" or "OFF",
		guardConfig.AutoEscapeHome and "ON" or "OFF",
		guardConfig.AntiAfk and ("ON (%d)"):format(antiAfkCount) or "OFF",
		aimModeLabel,
		(mobConfig.AutoAim or mobConfig.AutoHunt or State.BossAura or State.MultiDameAutoAim) and "ACTIVE" or "OFF",
		mobConfig.ShotMultiplier,
		(mobConfig.NoOverheat or State.AutoNoOverheat) and "NoHeat" or "Std",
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
	State.MultiDameEnabled = false
	State.MultiDameAutoAim = false
	State.MultiGunCycle = false
	State.AutoBoss = false
	State.BossInteractBusy = false
	State.AutoShootCombat = false
	State.ManualFastAttack = false
	State.ManualWeakpointAim = false
	State.PvPAimEnabled = false
	State.PvPAutoShoot = false
	GunOps.BossFarm.token += 1
	GunOps.endBossPromptHold()
	self:SetBossAura(false)
	self:SetPvPEnabled(false)
	self:SetPvPAutoShoot(false)
	self:SetFastAttack(false)
	State.PvPTargetUserId = 0
	State.PvPAutoTurnOn = true
	State.PvPSkipPartner = true
	State.PvPRange = 250
	State.FastAttackSpeed = 0.045
	State.ManualMouseHeld = false
	State.ShotMultiplier = 1
	State.PauseOnRegen = true
	State.AutoEquipGun = true
	State.AuraUseMech = false
	State.UserUnequippedForMech = false
	State.PausedReason = ""
	State.RegenPauseUntil = 0
	State.MechManualPauseUntil = 0
	State.SkillPauseUntil = 0
	State.ManualUnequipUntil = 0
	State.CursorOverUi = false
	State.ModalUiOpen = false
	guardConfig.AntiVoid = false
	guardConfig.AutoHeal = false
	guardConfig.AutoEscapeHome = false
	mobConfig.AutoAim = false
	mobConfig.LockCameraOnAim = false
	mobConfig.NoOverheat = false
	State.AutoNoOverheat = false
	mobConfig.AutoHunt = false
	mobConfig.MobEsp = false
	missionConfig.AutoEnabled = false
	huntToken += 1
	missionToken += 1
	bossAuraToken += 1
	PvPOps.pvpToken += 1
	PvPOps.fastHoldToken += 1
	disconnectBurstHooks()
	table.clear(skippedMobs)
	table.clear(mobSkipCounts)
	releaseMissionSubModes()
	clearMobEsp()
	uninstallAimHook(false)
	refreshRuntimeLoop()
end

function Combat:Destroy()
	destroyed = true
	local bus = GunOps.ensureHookBus()
	bus.remoteHandler = nil
	bus.aimHandler = nil
	disconnectInteractionWatchers()
	self:SetAntiAfk(false)
	self:StopAll()
	uninstallAimHook(true)
end

return Combat

end)()
-- === MODULE: PlayerIntelModule ===
local PlayerIntel = (function()
--[[
	Lightweight Hidden Dimension Revealer & Cross-Dimension Force Teleport
]]

local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer

local PlayerIntel = {}
local destroyed = false
local matModRef: any = nil
local showHidden = false
local watchToken = 0
local espFolder: Folder? = nil
local espVisuals: { [Player]: { bb: BillboardGui, lbl: TextLabel, lastTxt: string } } = {}

local function normDimRaw(raw: any): string
	local s = tostring(raw or "")
	if s == "" or s == "nil" then
		return ""
	end
	local d = string.match(s, "^[Cc]%-(%d+)$")
	if d then
		return "C" .. d
	elseif s == "Ex-01" then
		return "Ex01"
	end
	return s
end

function PlayerIntel:FormatDim(raw: any): string
	local clean = normDimRaw(raw)
	if clean == "" then
		return "?"
	end
	local d = string.match(clean, "^C(%d+)$")
	return d and ("C-" .. d) or clean
end

local function findWorkspaceHouseDim(userId: number): string
	local direct = workspace:FindFirstChild("SmithHouse_" .. tostring(userId))
	if direct then
		local d = direct:GetAttribute("DimensionName") or direct:GetAttribute("WorldCode")
		if d and tostring(d) ~= "" then
			return normDimRaw(d)
		end
	end
	for _, ch in ipairs(workspace:GetChildren()) do
		local owner = ch:GetAttribute("OwnerId")
		if owner ~= nil and tonumber(owner) == userId then
			local d = ch:GetAttribute("DimensionName") or ch:GetAttribute("WorldCode") or ch:GetAttribute("HomeDim")
			if d and tostring(d) ~= "" then
				return normDimRaw(d)
			end
		end
	end
	return ""
end

local function clearEsp()
	for p, v in pairs(espVisuals) do
		if v.bb then pcall(function() v.bb:Destroy() end) end
		espVisuals[p] = nil
	end
	if espFolder then
		pcall(function() espFolder:Destroy() end)
		espFolder = nil
	end
end

local function stepHiddenPass()
	-- 1) Unhide SocialUI leaderboard text
	local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local social = pg and pg:FindFirstChild("SocialUI")
	local playersList = Players:GetPlayers()

	if social then
		local hiddenMap = {}
		for _, p in ipairs(playersList) do
			if p ~= LocalPlayer and p:GetAttribute("HideDimension") == true then
				local rawH = normDimRaw(p:GetAttribute("HomeDimension"))
				if rawH == "" then rawH = findWorkspaceHouseDim(p.UserId) end
				table.insert(hiddenMap, {
					n = string.lower(p.Name),
					d = string.lower(p.DisplayName),
					h = PlayerIntel:FormatDim(rawH),
					c = PlayerIntel:FormatDim(p:GetAttribute("CurrentDimension")),
				})
			end
		end
		if #hiddenMap > 0 then
			local byParent: { [Instance]: { TextLabel } } = {}
			for _, obj in ipairs(social:GetDescendants()) do
				if obj:IsA("TextLabel") and obj.Parent then
					local arr = byParent[obj.Parent]
					if not arr then
						arr = {}
						byParent[obj.Parent] = arr
					end
					table.insert(arr, obj)
				end
			end
			for _, lbls in pairs(byParent) do
				local hidLbl: TextLabel? = nil
				local blob = ""
				for _, l in ipairs(lbls) do
					if string.find(string.lower(l.Text), "dimension hidden", 1, true) then
						hidLbl = l
					end
					blob = blob .. "\n" .. string.lower(l.Text)
				end
				if hidLbl then
					for _, info in ipairs(hiddenMap) do
						if (info.d ~= "" and string.find(blob, info.d, 1, true)) or (info.n ~= "" and string.find(blob, info.n, 1, true)) then
							hidLbl.Text = string.gsub(hidLbl.Text, "[Dd]imension [Hh]idden", info.h .. " [Cur:" .. info.c .. "]")
							break
						end
					end
				end
			end
		end
	end

	-- 2) Lightweight 3D overhead dimension tag on players
	local cam = workspace.CurrentCamera
	if not cam then return end
	if not espFolder or espFolder.Parent ~= cam then
		espFolder = Instance.new("Folder")
		espFolder.Name = "WindUI_DimESP"
		espFolder.Parent = cam
	end
	local seen: { [Player]: boolean } = {}
	for _, p in ipairs(playersList) do
		if p ~= LocalPlayer and p.Character then
			local head = p.Character:FindFirstChild("Head") or p.Character:FindFirstChild("HumanoidRootPart")
			if head and head:IsA("BasePart") then
				seen[p] = true
				local vis = espVisuals[p]
				if not vis then
					local bb = Instance.new("BillboardGui")
					bb.AlwaysOnTop = true
					bb.LightInfluence = 0
					bb.Size = UDim2.fromOffset(210, 36)
					bb.StudsOffsetWorldSpace = Vector3.new(0, 4.0, 0)
					bb.MaxDistance = 4000
					bb.Adornee = head
					bb.Parent = espFolder

					local lbl = Instance.new("TextLabel")
					lbl.Size = UDim2.fromScale(1, 1)
					lbl.BackgroundTransparency = 1
					lbl.Font = Enum.Font.GothamBold
					lbl.TextSize = 12
					lbl.TextStrokeColor3 = Color3.new(0, 0, 0)
					lbl.TextStrokeTransparency = 0.2
					lbl.Parent = bb

					vis = { bb = bb, lbl = lbl, lastTxt = "" }
					espVisuals[p] = vis
				elseif vis.bb.Adornee ~= head then
					vis.bb.Adornee = head
				end

				local isHid = p:GetAttribute("HideDimension") == true
				local rawH = normDimRaw(p:GetAttribute("HomeDimension"))
				if rawH == "" then rawH = findWorkspaceHouseDim(p.UserId) end
				local hStr = PlayerIntel:FormatDim(rawH)
				local cStr = PlayerIntel:FormatDim(p:GetAttribute("CurrentDimension"))
				local nextTxt = string.format("%s%s\nH: %s | C: %s", isHid and "[HIDDEN] " or "", p.DisplayName, hStr, cStr)
				if nextTxt ~= vis.lastTxt then
					vis.lastTxt = nextTxt
					vis.lbl.Text = nextTxt
				end
				vis.lbl.TextColor3 = isHid and Color3.fromRGB(251, 191, 36) or Color3.fromRGB(125, 211, 252)
			end
		end
	end
	for p, vis in pairs(espVisuals) do
		if not seen[p] then
			if vis.bb then pcall(function() vis.bb:Destroy() end) end
			espVisuals[p] = nil
		end
	end
end

function PlayerIntel:SetDependencies(matRef: any)
	matModRef = matRef
end

function PlayerIntel:SetShowHiddenDim(enabled: boolean)
	showHidden = enabled == true
	watchToken += 1
	local myTok = watchToken
	if not showHidden then
		clearEsp()
		return
	end
	task.spawn(function()
		while showHidden and myTok == watchToken and not destroyed do
			pcall(stepHiddenPass)
			task.wait(1.0)
		end
	end)
end

function PlayerIntel:GetPlayerOptions(): ({ string }, { [string]: Player })
	local opts: { string } = {}
	local map: { [string]: Player } = {}
	local list = Players:GetPlayers()
	table.sort(list, function(a, b) return a.DisplayName < b.DisplayName end)
	local houseByUserId: { [number]: string }? = nil

	for _, p in ipairs(list) do
		if p ~= LocalPlayer then
			local isHid = p:GetAttribute("HideDimension") == true
			local lbl: string
			if showHidden or not isHid then
				local rawH = normDimRaw(p:GetAttribute("HomeDimension"))
				if rawH == "" then
					if not houseByUserId then
						houseByUserId = {}
						for _, ch in ipairs(workspace:GetChildren()) do
							local isSmith = string.match(ch.Name, "^SmithHouse_(%d+)$")
							local uid = if isSmith then tonumber(isSmith) else (if ch:GetAttribute("OwnerId") ~= nil then tonumber(ch:GetAttribute("OwnerId")) else nil)
							if uid and (isSmith or not (houseByUserId :: { [number]: string })[uid]) then
								local d = ch:GetAttribute("DimensionName") or ch:GetAttribute("WorldCode") or ch:GetAttribute("HomeDim")
								if d and tostring(d) ~= "" then
									(houseByUserId :: { [number]: string })[uid] = normDimRaw(d)
								end
							end
						end
					end
					rawH = (houseByUserId :: { [number]: string })[p.UserId] or ""
				end
				lbl = string.format("%s%s (@%s) | H:%s | C:%s", isHid and "[HIDDEN] " or "", p.DisplayName, p.Name, self:FormatDim(rawH), self:FormatDim(p:GetAttribute("CurrentDimension")))
			else
				lbl = string.format("%s (@%s) | Hidden", p.DisplayName, p.Name)
			end
			table.insert(opts, lbl)
			map[lbl] = p
		end
	end
	if #opts == 0 then
		table.insert(opts, "No Other Players")
	end
	return opts, map
end

function PlayerIntel:ForceTeleportToPlayer(targetPlayer: Player?): (boolean, string)
	if not targetPlayer or not targetPlayer.Parent then
		return false, "Select a valid player first"
	end
	local myChar = LocalPlayer.Character
	local myHum = myChar and myChar:FindFirstChildOfClass("Humanoid")
	local myRoot = myChar and (myChar:FindFirstChild("HumanoidRootPart") or myChar.PrimaryPart)
	if not myChar or not myHum or not myRoot or not myRoot:IsA("BasePart") or myHum.Health <= 0 then
		return false, "Local character missing or dead"
	end

	local myCur = normDimRaw(LocalPlayer:GetAttribute("CurrentDimension"))
	local targetCur = normDimRaw(targetPlayer:GetAttribute("CurrentDimension"))
	local targetHome = normDimRaw(targetPlayer:GetAttribute("HomeDimension"))
	if targetHome == "" then
		targetHome = findWorkspaceHouseDim(targetPlayer.UserId)
	end
	local travelDim = (targetCur ~= "" and targetCur) or targetHome

	-- Force travel to target's dimension first if in a different dimension
	if travelDim ~= "" and travelDim ~= myCur and matModRef and type(matModRef.TravelToWorldId) == "function" then
		pcall(function()
			matModRef:TravelToWorldId(travelDim)
		end)
		local deadline = os.clock() + 5.0
		while os.clock() < deadline and not destroyed do
			local cNow = normDimRaw(LocalPlayer:GetAttribute("CurrentDimension"))
			if cNow == travelDim then
				break
			end
			task.wait(0.2)
		end
		task.wait(0.35)
	end

	-- Refresh local character refs after dimension travel
	myChar = LocalPlayer.Character
	myHum = myChar and myChar:FindFirstChildOfClass("Humanoid")
	myRoot = myChar and (myChar:FindFirstChild("HumanoidRootPart") or myChar.PrimaryPart)
	if not myChar or not myHum or not myRoot or not myRoot:IsA("BasePart") then
		return false, "Character unavailable after travel"
	end

	local destPos: Vector3? = nil
	local waitEnd = os.clock() + 2.5
	while os.clock() < waitEnd and not destroyed do
		local tChar = targetPlayer.Character
		local tRoot = tChar and (tChar:FindFirstChild("HumanoidRootPart") or tChar.PrimaryPart)
		if tRoot and tRoot:IsA("BasePart") then
			destPos = tRoot.Position + Vector3.new(0, 3.5, 4)
			break
		end
		local house = workspace:FindFirstChild("SmithHouse_" .. tostring(targetPlayer.UserId))
		if house then
			local okPv, pv = pcall(function() return (house :: Model):GetPivot() end)
			if okPv and typeof(pv) == "CFrame" then
				destPos = pv.Position + Vector3.new(0, 4, 8)
				break
			end
		end
		task.wait(0.2)
	end

	if not destPos then
		return false, "Moved to " .. self:FormatDim(travelDim) .. " (target char not loaded yet)"
	end

	pcall(function()
		LocalPlayer:RequestStreamAroundAsync(destPos :: Vector3, 1.0)
	end)
	myHum.Sit = false
	myHum.PlatformStand = false
	myRoot.Anchored = false
	myRoot.AssemblyLinearVelocity = Vector3.zero
	myRoot.AssemblyAngularVelocity = Vector3.zero
	myChar:PivotTo(CFrame.new(destPos))
	myRoot.AssemblyLinearVelocity = Vector3.zero
	return true, "Teleported to " .. targetPlayer.DisplayName .. " (" .. self:FormatDim(travelDim) .. ")"
end

function PlayerIntel:Destroy()
	destroyed = true
	showHidden = false
	watchToken += 1
	clearEsp()
end

return PlayerIntel

end)()

-- === MAIN CONTROLLER (PURE WINDUI) ===

Automation:SetDependencies(Material)
Combat:SetDependencies(Material, Automation)
PlayerIntel:SetDependencies(Material)

Material:SetSelectedItems({ "ALL" })
Material:SetMoveMode("Teleport")
Material:SetLootDelay(0.04)
Material:SetMaxDistance(15000)
Material:SetAutoCrossPlanet(false)

Combat:SetAntiAfk(true)
Combat:SetAutoBoss(false)
Combat:SetNoOverheat(false)
Combat:SetPauseOnRegen(true)
Combat:SetAutoEquipGun(true)
Combat:SetAuraUseMech(false)
Combat:SetAutoShootCombat(false, 85)
Combat:SetPlayerAutoAim(false, 300)
Combat:SetPlayerAutoShoot(false, 300)
Combat:SetPvPTargetUserId(0)
Combat:SetPvPAutoTurnOn(true)
Combat:SetPvPSkipPartner(true)
PlayerIntel:SetShowHiddenDim(false)

local WindUI = loadWindUI()
local isMobile = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

local function resolvePortalLogo(): string
	local function resolveExec(name: string): any
		local ok, genv = pcall(function() return getgenv and getgenv() end)
		if ok and type(genv) == "table" and genv[name] ~= nil then
			return genv[name]
		end
		return rawget(_G, name)
	end

	local getAssetFn = resolveExec("getcustomasset") or resolveExec("getsynasset")
	local writefileFn = resolveExec("writefile")
	local isfileFn = resolveExec("isfile")
	local readfileFn = resolveExec("readfile")
	local makefolderFn = resolveExec("makefolder")
	local isfolderFn = resolveExec("isfolder")

	if type(getAssetFn) ~= "function" or type(writefileFn) ~= "function" then
		return "snowflake"
	end

	local PORTAL_LOGO_BYTES = 17821
	local PORTAL_LOGO_B64 = table.concat({
		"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"
	})

	local function decodeBase64Pure(b64: string): string
		local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
		local b64Map: { [number]: number } = {}
		for idx = 1, 64 do
			b64Map[string.byte(alphabet, idx)] = idx - 1
		end
		local out = table.create(math.floor(#b64 * 0.75) + 4)
		local outN = 0
		local len = #b64
		for i = 1, len, 4 do
			local c1, c2, c3, c4 = string.byte(b64, i, i + 3)
			local v1 = c1 and b64Map[c1]
			local v2 = c2 and b64Map[c2]
			if v1 and v2 then
				outN += 1
				out[outN] = string.char(bit32.bor(bit32.lshift(v1, 2), bit32.rshift(v2, 4)))
				if c3 and c3 ~= 61 then
					local v3 = b64Map[c3]
					if v3 then
						outN += 1
						out[outN] = string.char(bit32.band(bit32.bor(bit32.lshift(v2, 4), bit32.rshift(v3, 2)), 255))
						if c4 and c4 ~= 61 then
							local v4 = b64Map[c4]
							if v4 then
								outN += 1
								out[outN] = string.char(bit32.band(bit32.bor(bit32.lshift(v3, 6), v4), 255))
							end
						end
					end
				end
			end
		end
		return table.concat(out)
	end

	local decodedPng: string? = nil
	local function getDecodedPng(): string?
		if decodedPng then
			return decodedPng
		end
		local cryptTbl = resolveExec("crypt")
		local base64Tbl = resolveExec("base64")
		local synTbl = resolveExec("syn")
		local candidates = {
			type(cryptTbl) == "table" and (cryptTbl.base64decode or cryptTbl.base64_decode) or nil,
			resolveExec("base64_decode"),
			type(base64Tbl) == "table" and base64Tbl.decode or nil,
			type(synTbl) == "table" and type(synTbl.crypt) == "table" and type(synTbl.crypt.base64) == "table" and synTbl.crypt.base64.decode or nil,
		}
		for _, decFn in ipairs(candidates) do
			if type(decFn) == "function" then
				local ok, res = pcall(decFn, PORTAL_LOGO_B64)
				if ok and type(res) == "string" and #res == PORTAL_LOGO_BYTES and string.sub(res, 1, 4) == "\137PNG" then
					decodedPng = res
					return decodedPng
				end
			end
		end
		local pure = decodeBase64Pure(PORTAL_LOGO_B64)
		if #pure == PORTAL_LOGO_BYTES and string.sub(pure, 1, 4) == "\137PNG" then
			decodedPng = pure
			return decodedPng
		end
		return nil
	end

	local function ensureFileReady(path: string): boolean
		if type(isfileFn) == "function" and type(readfileFn) == "function" then
			local okE, exists = pcall(isfileFn, path)
			if okE and exists then
				local okR, cur = pcall(readfileFn, path)
				if okR and type(cur) == "string" and #cur == PORTAL_LOGO_BYTES and string.sub(cur, 1, 4) == "\137PNG" then
					return true
				end
			end
		end
		local raw = getDecodedPng()
		if not raw then
			return false
		end
		local slash = string.find(path, "/", 1, true)
		if slash and type(makefolderFn) == "function" then
			local dir = string.sub(path, 1, slash - 1)
			pcall(function()
				if type(isfolderFn) == "function" then
					if not isfolderFn(dir) then makefolderFn(dir) end
				else
					makefolderFn(dir)
				end
			end)
		end
		local okW = pcall(writefileFn, path, raw)
		return okW == true
	end

	for _, path in ipairs({ "WindUI_PortalGenuis/portal_color_logo.png", "PortalGenuis_ColorLogo.png" }) do
		if ensureFileReady(path) then
			local okA, uri = pcall(getAssetFn, path)
			if okA and type(uri) == "string" and uri ~= "" then
				return uri
			end
		end
	end
	return "snowflake"
end

local hubLogoIcon = resolvePortalLogo()

local Window = WindUI:CreateWindow({
	Title = "PortalGenuis",
	Icon = hubLogoIcon,
	IconSize = 26,
	IconThemed = false,
	Author = "WindUI",
	Folder = "WindUI_PortalGenuis",
	Size = isMobile and UDim2.fromOffset(520, 380) or UDim2.fromOffset(600, 460),
	MinSize = Vector2.new(430, 320),
	MaxSize = Vector2.new(900, 680),
	SideBarWidth = 165,
	Theme = "Dark",
	Transparent = true,
	Acrylic = false,
	Resizable = true,
	HideSearchBar = false,
	ScrollBarEnabled = true,
	ToggleKey = Enum.KeyCode.RightShift,
})

Window:EditOpenButton({
	Title = "PortalGenuis",
	Icon = hubLogoIcon,
	CornerRadius = UDim.new(0, 12),
	StrokeThickness = 2,
	OnlyMobile = false,
	Enabled = true,
	Draggable = true,
})

local _unloading = false
do
	local function applyLayer(gui: Instance?, order: number)
		if typeof(gui) == "Instance" and gui:IsA("ScreenGui") then
			pcall(function()
				gui.DisplayOrder = order
				gui.ResetOnSpawn = false
			end)
		end
	end
	applyLayer(WindUI.ScreenGui, -99999)
	applyLayer(Window.UIElements and Window.UIElements.Main and Window.UIElements.Main:FindFirstAncestorOfClass("ScreenGui"), -99999)
	applyLayer(Window.OpenButtonMain and Window.OpenButtonMain.Button and Window.OpenButtonMain.Button:FindFirstAncestorOfClass("ScreenGui"), -99999)
	applyLayer(WindUI.DropdownGui, -99998)
	applyLayer(WindUI.NotificationGui, -99997)
	applyLayer(WindUI.TooltipGui, -99996)
end

local function isWindowVisible(): boolean
	return Window ~= nil and not Window.Closed and not Window.Destroyed
end

local function pointInGui(obj: any, x: number, y: number): boolean
	if typeof(obj) ~= "Instance" or not obj:IsA("GuiObject") or not obj.Visible then
		return false
	end
	local p, s = obj.AbsolutePosition, obj.AbsoluteSize
	return x >= p.X and x <= (p.X + s.X) and y >= p.Y and y <= (p.Y + s.Y)
end

local function isPointInMenu(x: number, y: number): boolean
	if not Window or Window.Destroyed then return false end
	if isWindowVisible() and pointInGui(Window.UIElements and Window.UIElements.Main, x, y) then
		return true
	end
	if pointInGui(Window.OpenButtonMain and Window.OpenButtonMain.Button, x, y) then
		return true
	end
	if typeof(WindUI.DropdownGui) == "Instance" then
		for _, ch in ipairs(WindUI.DropdownGui:GetChildren()) do
			if pointInGui(ch, x, y) then return true end
		end
	end
	return false
end

local function notify(title: string, content: string, iconOrColor: any?, duration: number?)
	local icon = type(iconOrColor) == "string" and iconOrColor or "info"
	pcall(function()
		WindUI:Notify({
			Title = tostring(title),
			Content = tostring(content),
			Icon = icon,
			Duration = duration or 2.5,
		})
	end)
end

Automation:SetNotifyCallback(notify)
Material:SetNotifyCallback(notify)
Combat:SetNotifyCallback(notify)
Automation:SetMenuVisibilityHook(function(show: boolean?): boolean
	if show ~= nil and Window and not Window.Destroyed then
		if show then Window:Open() else Window:Close() end
	end
	return isWindowVisible()
end)
Automation:SetMenuLabHooks(function() end, isPointInMenu)
Combat:SetMenuPointCheck(isPointInMenu)

local searchController = (function()
	local TweenService = game:GetService("TweenService")
	local searchRegistry: { [number]: any } = {}
	local createdTabs: { any } = {}
	local tabElemLists: { [any]: { any } } = {}
	local tabElemParents: { [any]: { [any]: any } } = {}
	local seenElems: { [any]: boolean } = {}
	local tabOrderCounter = 0
	local conns: { RBXScriptConnection } = {}
	local modalRoot: Instance? = nil
	local keyConn: RBXScriptConnection? = nil
	local visConn: RBXScriptConnection? = nil
	local scrollTween: Tween? = nil
	local overlayBtn: TextButton? = nil
	local origSearchBtnRef: TextButton? = nil
	local hookedSearchBoxes: { [Instance]: boolean } = {}

	local function trackConn(c: RBXScriptConnection?): RBXScriptConnection?
		if c then
			table.insert(conns, c)
		end
		return c
	end

	local function normalizeText(raw: string?): (string, string, string, { string })
		local s = string.lower(tostring(raw or ""))
		local trimmed = string.match(s, "^%s*(.-)%s*$") or ""
		local collapsed = string.gsub(trimmed, "%s+", " ")
		local compact = string.gsub(collapsed, "[^%w]", "")
		local tokens: { string } = {}
		for tok in string.gmatch(collapsed, "[%w]+") do
			table.insert(tokens, tok)
		end
		return trimmed, collapsed, compact, tokens
	end

	local function allTokensMatch(haystack: string, haystackCompact: string, tokens: { string }): boolean
		if #tokens == 0 then
			return false
		end
		for _, tok in ipairs(tokens) do
			if not string.find(haystack, tok, 1, true) and not string.find(haystackCompact, tok, 1, true) then
				return false
			end
		end
		return true
	end

	local function recordControl(tab: any, tabOrder: number, tabTitle: string, ownerSection: any, elemType: string, opts: any, el: any): any
		if type(el) ~= "table" or seenElems[el] then
			return el
		end
		seenElems[el] = true

		local rawTitle = (type(opts) == "table" and opts.Title) or el.Title or elemType
		local rawDesc = (type(opts) == "table" and opts.Desc) or el.Desc or ""
		local title = tostring(rawTitle)
		local desc = tostring(rawDesc)
		local secTitle: string? = nil
		if type(ownerSection) == "table" and type(ownerSection.Title) == "string" and ownerSection.Title ~= "" then
			secTitle = ownerSection.Title
		end

		local _, titleL, titleCompact = normalizeText(title)
		local hayRaw = title
		if secTitle then
			hayRaw = hayRaw .. " " .. secTitle
		end
		hayRaw = hayRaw .. " " .. tabTitle
		if desc ~= "" then
			hayRaw = hayRaw .. " " .. desc
		end
		local _, haystackL, haystackCompact = normalizeText(hayRaw)
		local pathLabel = tabTitle
		if secTitle then
			pathLabel = tabTitle .. " • " .. secTitle
		end

		local entry = {
			order = #searchRegistry + 1,
			tab = tab,
			tabOrder = tabOrder,
			tabIndex = tonumber(tab.Index) or tabOrder,
			tabTitle = tabTitle,
			section = ownerSection,
			sectionTitle = secTitle,
			elem = el,
			elemType = elemType,
			elemIndex = 0,
			title = title,
			desc = desc,
			titleL = titleL,
			titleCompact = titleCompact,
			haystackL = haystackL,
			haystackCompact = haystackCompact,
			pathLabel = pathLabel,
		}
		table.insert(searchRegistry, entry)
		local list = tabElemLists[tab]
		if list then
			table.insert(list, entry)
		end
		local pMap = tabElemParents[tab]
		if pMap and ownerSection then
			pMap[el] = ownerSection
		end
		return el
	end

	local ELEMENT_METHODS = { "Toggle", "Button", "Slider", "Dropdown", "Keybind", "Input", "Paragraph", "Colorpicker" }

	local function wrapContainer(tab: any, tabOrder: number, tabTitle: string, targetObj: any, ownerSection: any)
		if type(targetObj) ~= "table" then
			return
		end
		for _, methodName in ipairs(ELEMENT_METHODS) do
			local origFn = targetObj[methodName]
			if type(origFn) == "function" then
				targetObj[methodName] = function(selfObj: any, opts: any)
					local el = origFn(selfObj, opts)
					return recordControl(tab, tabOrder, tabTitle, ownerSection, methodName, opts, el)
				end
			end
		end
		local origSecFn = targetObj.Section
		if type(origSecFn) == "function" then
			targetObj.Section = function(selfObj: any, secOpts: any)
				local sec = origSecFn(selfObj, secOpts)
				if type(sec) == "table" then
					wrapContainer(tab, tabOrder, tabTitle, sec, sec)
				end
				return sec
			end
		end
	end

	local origWindowTab = Window.Tab
	if type(origWindowTab) == "function" then
		Window.Tab = function(winSelf: any, tabOpts: any)
			local tab = origWindowTab(winSelf, tabOpts)
			if type(tab) == "table" then
				tabOrderCounter += 1
				local tOrder = tabOrderCounter
				local tTitle = tostring((type(tabOpts) == "table" and tabOpts.Title) or tab.Title or ("Tab " .. tostring(tOrder)))
				table.insert(createdTabs, tab)
				tabElemLists[tab] = {}
				tabElemParents[tab] = {}
				wrapContainer(tab, tOrder, tTitle, tab, nil)
			end
			return tab
		end
	end

	local function queryEntries(rawQuery: string?): { any }
		local _, collapsed, compact, tokens = normalizeText(rawQuery)
		if collapsed == "" then
			local all = {}
			for i, entry in ipairs(searchRegistry) do
				all[i] = entry
			end
			return all
		end

		local matches = {}
		for _, entry in ipairs(searchRegistry) do
			local score = 0
			if entry.titleL == collapsed or (#compact >= 2 and entry.titleCompact == compact) then
				score = 1000
			elseif string.sub(entry.titleL, 1, #collapsed) == collapsed then
				score = 850
			elseif string.find(entry.titleL, collapsed, 1, true) then
				score = 700
			elseif #compact >= 2 and string.find(entry.titleCompact, compact, 1, true) then
				score = 620
			elseif allTokensMatch(entry.titleL, entry.titleCompact, tokens) then
				score = 520
			elseif allTokensMatch(entry.haystackL, entry.haystackCompact, tokens) then
				score = 380
			elseif #compact >= 2 and string.find(entry.haystackCompact, compact, 1, true) then
				score = 300
			elseif #tokens == 0 and string.find(entry.haystackL, collapsed, 1, true) then
				score = 350
			end
			if score > 0 then
				table.insert(matches, { entry = entry, score = score })
			end
		end

		table.sort(matches, function(a: any, b: any)
			if a.score ~= b.score then
				return a.score > b.score
			end
			return a.entry.order < b.entry.order
		end)

		local out = table.create(#matches)
		for i, item in ipairs(matches) do
			out[i] = item.entry
		end
		return out
	end

	local function getAncestorScale(inst: Instance?): number
		local s = 1
		local cur = inst
		while cur do
			local us = cur:FindFirstChildOfClass("UIScale")
			if us and us:IsA("UIScale") and us.Scale > 0.01 then
				s *= us.Scale
			end
			cur = cur.Parent
		end
		if s <= 0.01 then
			return 1
		end
		return s
	end

	local function installScrollHandler(tab: any)
		tab.ScrollToTheElement = function(selfTab: any, elemIndex: number)
			local elems = selfTab.Elements
			local el = type(elems) == "table" and elems[elemIndex] or nil
			if type(el) ~= "table" then
				return selfTab
			end
			local elemFrame = el.ElementFrame
			if typeof(elemFrame) ~= "Instance" and type(el.UIElements) == "table" then
				elemFrame = el.UIElements.Main
			end
			if typeof(elemFrame) ~= "Instance" or not elemFrame:IsA("GuiObject") then
				return selfTab
			end

			local parentMap = tabElemParents[selfTab]
			local parentSec = parentMap and parentMap[el] or nil
			if type(parentSec) == "table" and not parentSec.Opened and type(parentSec.Open) == "function" then
				pcall(function()
					parentSec:Open(true)
				end)
				task.wait()
			end

			local uiEls = selfTab.UIElements
			local container = type(uiEls) == "table" and uiEls.ContainerFrame or nil
			if typeof(container) ~= "Instance" or not container:IsA("ScrollingFrame") then
				return selfTab
			end

			for _ = 1, 3 do
				if container.Visible and elemFrame.AbsoluteSize.Y > 0 then
					break
				end
				task.wait()
			end

			if scrollTween then
				pcall(function()
					scrollTween:Cancel()
				end)
				scrollTween = nil
			end

			local sc = getAncestorScale(container)
			local uiPad = container:FindFirstChildOfClass("UIPadding")
			local padTop = uiPad and uiPad.PaddingTop.Offset or 10
			local deltaY = elemFrame.AbsolutePosition.Y - container.AbsolutePosition.Y
			local rawY = container.CanvasPosition.Y + (deltaY / sc) - padTop
			local maxY = math.max(0, (container.AbsoluteCanvasSize.Y - container.AbsoluteWindowSize.Y) / sc)
			local targetY = math.clamp(rawY, 0, maxY)

			local tw = TweenService:Create(
				container,
				TweenInfo.new(0.28, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
				{ CanvasPosition = Vector2.new(0, targetY) }
			)
			scrollTween = tw
			tw:Play()

			task.delay(0.30, function()
				if scrollTween == tw then
					scrollTween = nil
				end
				container.ScrollingEnabled = true
				if type(el.Highlight) == "function" then
					pcall(function()
						el:Highlight()
					end)
				end
			end)
			return selfTab
		end
	end

	local function closeModal()
		if keyConn then
			keyConn:Disconnect()
			keyConn = nil
		end
		if visConn then
			visConn:Disconnect()
			visConn = nil
		end
		if modalRoot then
			local mr = modalRoot
			modalRoot = nil
			pcall(function()
				mr:Destroy()
			end)
		end
	end

	local function activateEntry(entry: any)
		if type(entry) ~= "table" then
			return
		end
		local tab = entry.tab
		local elemIdx = entry.elemIndex
		closeModal()
		task.spawn(function()
			if type(tab) == "table" then
				if type(tab.Select) == "function" then
					pcall(function()
						tab:Select()
					end)
				else
					pcall(function()
						Window:SelectTab(tonumber(tab.Index) or entry.tabIndex)
					end)
				end
				task.wait()
				if type(tab.ScrollToTheElement) == "function" and type(elemIdx) == "number" and elemIdx > 0 then
					tab:ScrollToTheElement(elemIdx)
				end
			end
		end)
	end

	local function openModal()
		if not Window or Window.Destroyed then
			return
		end
		local mainObj = Window.UIElements and Window.UIElements.Main
		if typeof(mainObj) ~= "Instance" or not mainObj:IsA("GuiObject") then
			return
		end
		if modalRoot then
			closeModal()
			return
		end

		local mainSize = mainObj.AbsoluteSize
		local modalW = math.clamp((mainSize.X > 0 and mainSize.X or 600) - 28, 280, 410)
		local listMaxH = math.clamp((mainSize.Y > 0 and mainSize.Y or 460) - 108, 130, 265)
		local ROW_H = 44
		local ROW_GAP = 4

		local backdrop = Instance.new("TextButton")
		backdrop.Name = "PortalSearchBackdrop"
		backdrop.Size = UDim2.fromScale(1, 1)
		backdrop.Position = UDim2.fromScale(0, 0)
		backdrop.BackgroundColor3 = Color3.new(0, 0, 0)
		backdrop.BackgroundTransparency = 0.45
		backdrop.BorderSizePixel = 0
		backdrop.Text = ""
		backdrop.AutoButtonColor = false
		backdrop.Active = true
		backdrop.ZIndex = 1200

		local backdropCorner = Instance.new("UICorner")
		backdropCorner.CornerRadius = UDim.new(0, 16)
		backdropCorner.Parent = backdrop

		local card = Instance.new("TextButton")
		card.Name = "PortalSearchCard"
		card.Size = UDim2.fromOffset(modalW, 60)
		card.AutomaticSize = Enum.AutomaticSize.Y
		card.Position = UDim2.fromScale(0.5, 0.5)
		card.AnchorPoint = Vector2.new(0.5, 0.5)
		card.BackgroundColor3 = Color3.fromRGB(24, 24, 27)
		card.BackgroundTransparency = 0.04
		card.BorderSizePixel = 0
		card.Text = ""
		card.AutoButtonColor = false
		card.Active = true
		card.ZIndex = 1201
		card.Parent = backdrop

		local cardCorner = Instance.new("UICorner")
		cardCorner.CornerRadius = UDim.new(0, 14)
		cardCorner.Parent = card

		local cardStroke = Instance.new("UIStroke")
		cardStroke.Color = Color3.fromRGB(63, 63, 70)
		cardStroke.Thickness = 1
		cardStroke.Transparency = 0.3
		cardStroke.Parent = card

		local cardLayout = Instance.new("UIListLayout")
		cardLayout.FillDirection = Enum.FillDirection.Vertical
		cardLayout.SortOrder = Enum.SortOrder.LayoutOrder
		cardLayout.Padding = UDim.new(0, 0)
		cardLayout.Parent = card

		local header = Instance.new("Frame")
		header.Name = "Header"
		header.LayoutOrder = 1
		header.Size = UDim2.new(1, 0, 0, 44)
		header.BackgroundTransparency = 1
		header.ZIndex = 1202
		header.Parent = card

		local hPad = Instance.new("UIPadding")
		hPad.PaddingLeft = UDim.new(0, 12)
		hPad.PaddingRight = UDim.new(0, 8)
		hPad.Parent = header

		local hLayout = Instance.new("UIListLayout")
		hLayout.FillDirection = Enum.FillDirection.Horizontal
		hLayout.VerticalAlignment = Enum.VerticalAlignment.Center
		hLayout.SortOrder = Enum.SortOrder.LayoutOrder
		hLayout.Padding = UDim.new(0, 8)
		hLayout.Parent = header

		local searchTag = Instance.new("TextLabel")
		searchTag.LayoutOrder = 1
		searchTag.Size = UDim2.fromOffset(18, 22)
		searchTag.BackgroundTransparency = 1
		searchTag.Text = ">"
		searchTag.TextColor3 = Color3.fromRGB(161, 161, 170)
		searchTag.TextSize = 15
		searchTag.Font = Enum.Font.GothamBold
		searchTag.ZIndex = 1202
		searchTag.Parent = header

		local queryBox = Instance.new("TextBox")
		queryBox.Name = "QueryInput"
		queryBox.LayoutOrder = 2
		queryBox.Size = UDim2.new(1, -88, 1, -8)
		queryBox.BackgroundTransparency = 1
		queryBox.Text = ""
		queryBox.PlaceholderText = "Search features..."
		queryBox.PlaceholderColor3 = Color3.fromRGB(113, 113, 122)
		queryBox.TextColor3 = Color3.fromRGB(244, 244, 245)
		queryBox.TextSize = 15
		queryBox.Font = Enum.Font.GothamMedium
		queryBox.TextXAlignment = Enum.TextXAlignment.Left
		queryBox.ClearTextOnFocus = false
		queryBox.ClipsDescendants = true
		queryBox.ZIndex = 1202
		queryBox.Parent = header

		local clearBtn = Instance.new("TextButton")
		clearBtn.Name = "ClearButton"
		clearBtn.LayoutOrder = 3
		clearBtn.Size = UDim2.fromOffset(26, 26)
		clearBtn.BackgroundColor3 = Color3.fromRGB(39, 39, 42)
		clearBtn.BackgroundTransparency = 0.2
		clearBtn.BorderSizePixel = 0
		clearBtn.Text = "C"
		clearBtn.TextColor3 = Color3.fromRGB(212, 212, 216)
		clearBtn.TextSize = 12
		clearBtn.Font = Enum.Font.GothamBold
		clearBtn.Visible = false
		clearBtn.ZIndex = 1202
		clearBtn.Parent = header

		local clearCorner = Instance.new("UICorner")
		clearCorner.CornerRadius = UDim.new(0, 6)
		clearCorner.Parent = clearBtn

		local closeBtn = Instance.new("TextButton")
		closeBtn.Name = "CloseButton"
		closeBtn.LayoutOrder = 4
		closeBtn.Size = UDim2.fromOffset(30, 30)
		closeBtn.BackgroundTransparency = 1
		closeBtn.BorderSizePixel = 0
		closeBtn.Text = "×"
		closeBtn.TextColor3 = Color3.fromRGB(212, 212, 216)
		closeBtn.TextSize = 20
		closeBtn.Font = Enum.Font.GothamMedium
		closeBtn.ZIndex = 1202
		closeBtn.Parent = header

		local sep = Instance.new("Frame")
		sep.LayoutOrder = 2
		sep.Size = UDim2.new(1, 0, 0, 1)
		sep.BackgroundColor3 = Color3.fromRGB(63, 63, 70)
		sep.BackgroundTransparency = 0.45
		sep.BorderSizePixel = 0
		sep.ZIndex = 1202
		sep.Parent = card

		local resultsScroll = Instance.new("ScrollingFrame")
		resultsScroll.Name = "Results"
		resultsScroll.LayoutOrder = 3
		resultsScroll.Size = UDim2.new(1, 0, 0, math.min(180, listMaxH))
		resultsScroll.BackgroundTransparency = 1
		resultsScroll.BorderSizePixel = 0
		resultsScroll.ScrollBarThickness = 3
		resultsScroll.ScrollBarImageColor3 = Color3.fromRGB(161, 161, 170)
		resultsScroll.ScrollingDirection = Enum.ScrollingDirection.Y
		resultsScroll.AutomaticCanvasSize = Enum.AutomaticSize.None
		resultsScroll.CanvasSize = UDim2.fromOffset(0, 0)
		resultsScroll.ZIndex = 1202
		resultsScroll.Parent = card

		local rPad = Instance.new("UIPadding")
		rPad.PaddingTop = UDim.new(0, 6)
		rPad.PaddingBottom = UDim.new(0, 8)
		rPad.PaddingLeft = UDim.new(0, 8)
		rPad.PaddingRight = UDim.new(0, 8)
		rPad.Parent = resultsScroll

		local rLayout = Instance.new("UIListLayout")
		rLayout.FillDirection = Enum.FillDirection.Vertical
		rLayout.SortOrder = Enum.SortOrder.LayoutOrder
		rLayout.Padding = UDim.new(0, ROW_GAP)
		rLayout.Parent = resultsScroll

		local currentTopEntry: any = nil

		local function renderResults(rawText: string)
			clearBtn.Visible = string.match(rawText, "%S") ~= nil
			for _, ch in ipairs(resultsScroll:GetChildren()) do
				if not ch:IsA("UILayout") and not ch:IsA("UIPadding") then
					ch:Destroy()
				end
			end

			local hits = queryEntries(rawText)
			currentTopEntry = hits[1]

			if #hits == 0 then
				local emptyLbl = Instance.new("TextLabel")
				emptyLbl.Name = "NoResults"
				emptyLbl.Size = UDim2.new(1, 0, 0, 56)
				emptyLbl.BackgroundTransparency = 1
				emptyLbl.Text = "No matching features found"
				emptyLbl.TextColor3 = Color3.fromRGB(161, 161, 170)
				emptyLbl.TextSize = 14
				emptyLbl.Font = Enum.Font.GothamMedium
				emptyLbl.ZIndex = 1203
				emptyLbl.Parent = resultsScroll
				resultsScroll.CanvasSize = UDim2.fromOffset(0, 70)
				resultsScroll.CanvasPosition = Vector2.zero
				resultsScroll.Size = UDim2.new(1, 0, 0, math.min(70, listMaxH))
				return
			end

			for idx, entry in ipairs(hits) do
				local row = Instance.new("TextButton")
				row.Name = "Result_" .. tostring(idx)
				row.LayoutOrder = idx
				row.Size = UDim2.new(1, 0, 0, ROW_H)
				row.BackgroundColor3 = Color3.fromRGB(35, 35, 42)
				row.BackgroundTransparency = 0.25
				row.BorderSizePixel = 0
				row.Text = ""
				row.AutoButtonColor = false
				row.ZIndex = 1203
				row.Parent = resultsScroll

				local rowCorner = Instance.new("UICorner")
				rowCorner.CornerRadius = UDim.new(0, 8)
				rowCorner.Parent = row

				local rowPad = Instance.new("UIPadding")
				rowPad.PaddingLeft = UDim.new(0, 10)
				rowPad.PaddingRight = UDim.new(0, 10)
				rowPad.Parent = row

				local titleLbl = Instance.new("TextLabel")
				titleLbl.Size = UDim2.new(1, -76, 0, 20)
				titleLbl.Position = UDim2.fromOffset(0, 4)
				titleLbl.BackgroundTransparency = 1
				titleLbl.Text = entry.title
				titleLbl.TextColor3 = Color3.fromRGB(244, 244, 245)
				titleLbl.TextSize = 14
				titleLbl.Font = Enum.Font.GothamBold
				titleLbl.TextXAlignment = Enum.TextXAlignment.Left
				titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
				titleLbl.ZIndex = 1204
				titleLbl.Parent = row

				local pathLbl = Instance.new("TextLabel")
				pathLbl.Size = UDim2.new(1, -76, 0, 16)
				pathLbl.Position = UDim2.fromOffset(0, 24)
				pathLbl.BackgroundTransparency = 1
				pathLbl.Text = entry.pathLabel
				pathLbl.TextColor3 = Color3.fromRGB(161, 161, 170)
				pathLbl.TextSize = 11
				pathLbl.Font = Enum.Font.Gotham
				pathLbl.TextXAlignment = Enum.TextXAlignment.Left
				pathLbl.TextTruncate = Enum.TextTruncate.AtEnd
				pathLbl.ZIndex = 1204
				pathLbl.Parent = row

				local badge = Instance.new("TextLabel")
				badge.Size = UDim2.fromOffset(66, 20)
				badge.Position = UDim2.new(1, 0, 0.5, 0)
				badge.AnchorPoint = Vector2.new(1, 0.5)
				badge.BackgroundColor3 = Color3.fromRGB(48, 48, 56)
				badge.BackgroundTransparency = 0.15
				badge.BorderSizePixel = 0
				badge.Text = entry.elemType
				badge.TextColor3 = Color3.fromRGB(212, 212, 216)
				badge.TextSize = 11
				badge.Font = Enum.Font.GothamMedium
				badge.ZIndex = 1204
				badge.Parent = row

				local badgeCorner = Instance.new("UICorner")
				badgeCorner.CornerRadius = UDim.new(0, 6)
				badgeCorner.Parent = badge

				row.MouseEnter:Connect(function()
					row.BackgroundTransparency = 0.05
				end)
				row.MouseLeave:Connect(function()
					row.BackgroundTransparency = 0.25
				end)
				row.MouseButton1Click:Connect(function()
					activateEntry(entry)
				end)
			end

			local contentH = (#hits * ROW_H) + (math.max(#hits - 1, 0) * ROW_GAP) + 14
			resultsScroll.CanvasSize = UDim2.fromOffset(0, contentH)
			resultsScroll.CanvasPosition = Vector2.zero
			resultsScroll.Size = UDim2.new(1, 0, 0, math.min(contentH, listMaxH))
		end

		backdrop.Parent = mainObj
		modalRoot = backdrop

		renderResults("")

		queryBox:GetPropertyChangedSignal("Text"):Connect(function()
			renderResults(queryBox.Text)
		end)
		queryBox.FocusLost:Connect(function(enterPressed: boolean)
			if enterPressed and currentTopEntry then
				activateEntry(currentTopEntry)
			end
		end)
		clearBtn.MouseButton1Click:Connect(function()
			queryBox.Text = ""
			pcall(function()
				queryBox:CaptureFocus()
			end)
		end)
		closeBtn.MouseButton1Click:Connect(closeModal)
		backdrop.MouseButton1Click:Connect(closeModal)

		keyConn = UserInputService.InputBegan:Connect(function(input: InputObject)
			if input.KeyCode == Enum.KeyCode.Escape then
				closeModal()
			end
		end)
		visConn = mainObj:GetPropertyChangedSignal("Visible"):Connect(function()
			if not mainObj.Visible then
				closeModal()
			end
		end)

		task.defer(function()
			if modalRoot == backdrop and queryBox.Parent then
				pcall(function()
					queryBox:CaptureFocus()
				end)
			end
		end)
	end

	local function attachSidebarButton()
		local sideBar = Window.UIElements and Window.UIElements.SideBarContainer
		if typeof(sideBar) ~= "Instance" then
			return
		end
		local origBtn: TextButton? = nil
		for _, ch in ipairs(sideBar:GetChildren()) do
			if ch:IsA("TextButton") and ch.Name ~= "PortalSearchOverlay" then
				for _, desc in ipairs(ch:GetDescendants()) do
					if desc:IsA("TextLabel") and desc.Text == "Search" then
						origBtn = ch
						break
					end
				end
			end
			if origBtn then
				break
			end
		end
		if not origBtn then
			return
		end

		origSearchBtnRef = origBtn
		pcall(function()
			origBtn.Interactable = false
		end)

		local prevOverlay = sideBar:FindFirstChild("PortalSearchOverlay")
		if prevOverlay then
			prevOverlay:Destroy()
		end

		local btn = Instance.new("TextButton")
		btn.Name = "PortalSearchOverlay"
		btn.Size = origBtn.Size
		btn.Position = origBtn.Position
		btn.AnchorPoint = origBtn.AnchorPoint
		btn.LayoutOrder = origBtn.LayoutOrder
		btn.ZIndex = math.max(origBtn.ZIndex + 25, 50)
		btn.BackgroundColor3 = Color3.new(1, 1, 1)
		btn.BackgroundTransparency = 1
		btn.BorderSizePixel = 0
		btn.Text = ""
		btn.AutoButtonColor = false
		btn.Active = true
		btn.Parent = sideBar

		local btnCorner = Instance.new("UICorner")
		btnCorner.CornerRadius = UDim.new(0, 10)
		btnCorner.Parent = btn

		trackConn(origBtn:GetPropertyChangedSignal("Size"):Connect(function()
			if btn.Parent then
				btn.Size = origBtn.Size
			end
		end))
		trackConn(origBtn:GetPropertyChangedSignal("Position"):Connect(function()
			if btn.Parent then
				btn.Position = origBtn.Position
			end
		end))
		trackConn(btn.MouseEnter:Connect(function()
			btn.BackgroundTransparency = 0.94
		end))
		trackConn(btn.MouseLeave:Connect(function()
			btn.BackgroundTransparency = 1
		end))
		trackConn(btn.MouseButton1Click:Connect(function()
			openModal()
		end))

		overlayBtn = btn
	end

	local function hookSearchBoxDropdown(tb: TextBox)
		if hookedSearchBoxes[tb] then
			return
		end
		local anc: Instance? = tb.Parent
		local searchBarFrame: Instance? = nil
		while anc do
			if anc.Name == "SearchBar" then
				searchBarFrame = anc
				break
			end
			anc = anc.Parent
		end
		if not searchBarFrame or not searchBarFrame.Parent then
			return
		end
		local menuFrame = searchBarFrame.Parent
		local innerFrame = menuFrame:FindFirstChild("Frame")
		local scroller = innerFrame and innerFrame:FindFirstChildOfClass("ScrollingFrame")
		if not scroller then
			return
		end
		hookedSearchBoxes[tb] = true

		trackConn(tb:GetPropertyChangedSignal("Text"):Connect(function()
			task.defer(function()
				if not tb.Parent or not scroller.Parent then
					return
				end
				local _, collapsed, compact, tokens = normalizeText(tb.Text)
				for _, item in ipairs(scroller:GetChildren()) do
					if item:IsA("GuiObject") and item.Name ~= "SearchBar" then
						if collapsed == "" then
							item.Visible = true
						else
							local parts = {}
							for _, d in ipairs(item:GetDescendants()) do
								if d:IsA("TextLabel") and d.Text ~= "" then
									table.insert(parts, d.Text)
								end
							end
							local _, hayL, hayC = normalizeText(table.concat(parts, " "))
							local matched = false
							if string.find(hayL, collapsed, 1, true) then
								matched = true
							elseif #compact >= 2 and string.find(hayC, compact, 1, true) then
								matched = true
							elseif allTokensMatch(hayL, hayC, tokens) then
								matched = true
							end
							item.Visible = matched
						end
					end
				end

				local ll = scroller:FindFirstChildOfClass("UIListLayout")
				local menuCanvas = menuFrame.Parent
				if ll and typeof(menuCanvas) == "Instance" and menuCanvas:IsA("GuiObject") then
					local sc = getAncestorScale(scroller)
					local contentUnscaled = ll.AbsoluteContentSize.Y / sc
					scroller.CanvasSize = UDim2.fromOffset(0, contentUnscaled)
					local guiParent = menuCanvas:FindFirstAncestorOfClass("ScreenGui")
					local maxH = 400
					if guiParent and guiParent.AbsoluteSize.Y > 0 then
						maxH = guiParent.AbsoluteSize.Y
					end
					local searchH = searchBarFrame:IsA("GuiObject") and (searchBarFrame.AbsoluteSize.Y / sc) or 39
					local curW = menuCanvas.Size.X
					menuCanvas.Size = UDim2.new(curW.Scale, curW.Offset, 0, math.min(maxH, contentUnscaled + searchH + 21))
				end
			end)
		end))
	end

	local function hookDropdownSearchBars()
		local dg = WindUI.DropdownGui
		if typeof(dg) ~= "Instance" then
			return
		end
		for _, desc in ipairs(dg:GetDescendants()) do
			if desc:IsA("TextBox") then
				hookSearchBoxDropdown(desc)
			end
		end
		trackConn(dg.DescendantAdded:Connect(function(desc: Instance)
			if desc:IsA("TextBox") then
				hookSearchBoxDropdown(desc)
			end
		end))
	end

	local function finalize()
		if type(Window.AllElements) == "table" then
			table.clear(Window.AllElements)
		else
			Window.AllElements = {}
		end

		for _, tab in ipairs(createdTabs) do
			local rebuilt = {}
			local entries = tabElemLists[tab]
			if entries then
				for _, entry in ipairs(entries) do
					local idx = #rebuilt + 1
					rebuilt[idx] = entry.elem
					entry.elemIndex = idx
					entry.tabIndex = tonumber(tab.Index) or entry.tabOrder
					table.insert(Window.AllElements, entry.elem)
				end
			end
			tab.Elements = rebuilt
			installScrollHandler(tab)
		end

		attachSidebarButton()
		hookDropdownSearchBars()
	end

	local function destroy()
		closeModal()
		if scrollTween then
			pcall(function()
				scrollTween:Cancel()
			end)
			scrollTween = nil
		end
		for _, c in ipairs(conns) do
			pcall(function()
				c:Disconnect()
			end)
		end
		table.clear(conns)
		if overlayBtn then
			pcall(function()
				overlayBtn:Destroy()
			end)
			overlayBtn = nil
		end
		if origSearchBtnRef then
			pcall(function()
				origSearchBtnRef.Interactable = true
			end)
			origSearchBtnRef = nil
		end
	end

	return {
		Finalize = finalize,
		Destroy = destroy,
		Query = queryEntries,
		Open = openModal,
		Close = closeModal,
		Activate = activateEntry,
		Registry = searchRegistry,
	}
end)()

local _isResetting = false
local _isSilentSync = false
local auraRange = 85

local uiControls: { [string]: any } = {}
local playerMap: { [string]: Player } = {}
local selectedTargetPlayer: Player? = nil
local worldMap: { [string]: string } = {}
local selectedWorldId = "Moon"

local function refreshPlayerList(silent: boolean?)
	local opts, map = PlayerIntel:GetPlayerOptions()
	playerMap = map
	local prev = selectedTargetPlayer
	selectedTargetPlayer = nil
	local keepLbl = opts[1]
	if prev and prev.Parent then
		for lbl, pl in pairs(map) do
			if pl == prev then
				keepLbl = lbl
				selectedTargetPlayer = pl
				break
			end
		end
	end
	if not selectedTargetPlayer and keepLbl and map[keepLbl] then
		selectedTargetPlayer = map[keepLbl]
	end
	if uiControls.TargetPlayerDropdown then
		if silent then _isSilentSync = true end
		pcall(function()
			uiControls.TargetPlayerDropdown:Refresh(opts)
			if keepLbl and type(uiControls.TargetPlayerDropdown.Select) == "function" then
				uiControls.TargetPlayerDropdown:Select(keepLbl)
			end
		end)
		if silent then _isSilentSync = false end
	end
end

--====================================================
-- TAB 1: FARM
--====================================================
do
	local Tab = Window:Tab({ Title = "Farm", Icon = "swords" })

	local secLoot = Tab:Section({ Title = "Auto Loot", Icon = "package", Opened = true, Box = true })
	local matOpts, matMap = Material:GetMaterialOptions()
	uiControls.DefaultMatLabel = matOpts[1] or "All Materials"

	uiControls.MaterialDropdown = secLoot:Dropdown({
		Title = "Select Materials",
		Values = matOpts,
		Value = { uiControls.DefaultMatLabel },
		Multi = true,
		AllowNone = false,
		SearchBarEnabled = true,
		Callback = function(selected: any)
			if _isResetting or _isSilentSync then return end
			local ids = {}
			if type(selected) == "table" then
				for _, l in ipairs(selected) do
					table.insert(ids, matMap[l] or tostring(l))
				end
			elseif type(selected) == "string" and selected ~= "" then
				table.insert(ids, matMap[selected] or selected)
			end
			if #ids == 0 then ids = { "ALL" } end
			Material:SetSelectedItems(ids)
		end,
	})

	uiControls.AutoLoot = secLoot:Toggle({
		Title = "Auto Loot",
		Value = false,
		Callback = function(on: boolean)
			if _isResetting or _isSilentSync then return end
			Material:SetMoveMode("Teleport")
			Material:SetAutoCrossPlanet(false)
			Material:SetAutoCollect(on == true)
		end,
	})

	local secCombat = Tab:Section({ Title = "Boss & Combat", Icon = "crosshair", Opened = true, Box = true })

	uiControls.AutoBoss = secCombat:Toggle({
		Title = "Auto Boss",
		Value = false,
		Callback = function(on: boolean)
			if _isResetting or _isSilentSync then return end
			Combat:SetAutoBoss(on == true)
		end,
	})

	uiControls.AutoShoot = secCombat:Toggle({
		Title = "Auto Shoot",
		Value = false,
		Callback = function(on: boolean)
			if _isResetting or _isSilentSync then return end
			Combat:SetAutoShootCombat(on == true, auraRange)
		end,
	})

	uiControls.AuraRange = secCombat:Slider({
		Title = "Auto Shoot Range",
		Step = 5,
		Value = { Min = 20, Max = 250, Default = auraRange },
		Callback = function(v: number)
			if _isResetting or _isSilentSync then return end
			auraRange = math.clamp(math.round(tonumber(v) or 85), 20, 250)
			Combat:SetBossAuraRange(auraRange)
		end,
	})

	uiControls.AutoHunt = secCombat:Toggle({
		Title = "Auto Mobs",
		Value = false,
		Callback = function(on: boolean)
			if _isResetting or _isSilentSync then return end
			Combat:SetAutoHunt(on == true)
		end,
	})

	uiControls.MobEsp = secCombat:Toggle({
		Title = "Mob & Boss ESP",
		Value = false,
		Callback = function(on: boolean)
			if _isResetting or _isSilentSync then return end
			Combat:SetMobEsp(on == true)
		end,
	})

	local secSurvival = Tab:Section({ Title = "Survival", Icon = "shield", Opened = true, Box = true })

	uiControls.AutoHeal = secSurvival:Toggle({
		Title = "Auto Heal (< 70% HP)",
		Value = false,
		Callback = function(on: boolean)
			if _isResetting or _isSilentSync then return end
			Combat:SetAutoHeal(on == true, 70)
		end,
	})

	uiControls.AutoEscapeHome = secSurvival:Toggle({
		Title = "Auto Force Home (< 30% HP)",
		Value = false,
		Callback = function(on: boolean)
			if _isResetting or _isSilentSync then return end
			Combat:SetAutoEscapeHome(on == true, 30)
		end,
	})

	uiControls.AntiVoid = secSurvival:Toggle({
		Title = "Anti-Void",
		Value = false,
		Callback = function(on: boolean)
			if _isResetting or _isSilentSync then return end
			Combat:SetAntiVoid(on == true)
		end,
	})

	local secMission = Tab:Section({ Title = "Mission", Icon = "flag", Opened = true, Box = true })

	uiControls.AutoMission = secMission:Toggle({
		Title = "Auto Mission",
		Value = false,
		Callback = function(on: boolean)
			if _isResetting or _isSilentSync then return end
			Combat:SetAutoMission(on == true)
		end,
	})

	uiControls.MissionUnsafe = secMission:Toggle({
		Title = "Allow Hazard Biomes Without Suit",
		Value = false,
		Callback = function(on: boolean)
			if _isResetting or _isSilentSync then return end
			Combat:SetMissionAllowUnsafeBiomes(on == true)
		end,
	})

	secMission:Button({
		Title = "Run 1 Mission Step",
		Icon = "play",
		Callback = function()
			local ok, msg = Combat:RunMissionStepOnce()
			notify("Mission", msg, ok and "circle-check" or "triangle-alert", 2.5)
		end,
	})
end

Material:SetBeforeTeleportCallback(function()
	if uiControls.AutoLoot then
		_isSilentSync = true
		uiControls.AutoLoot:Set(false, false)
		_isSilentSync = false
	end
end)

--====================================================
-- TAB 2: PLAYERS & DIMS
--====================================================
do
	local Tab = Window:Tab({ Title = "Players & Dims", Icon = "radar" })

	uiControls.ShowHiddenDim = Tab:Toggle({
		Title = "Show Hidden Dimension",
		Value = false,
		Callback = function(on: boolean)
			if _isResetting or _isSilentSync then return end
			PlayerIntel:SetShowHiddenDim(on == true)
			refreshPlayerList(true)
		end,
	})

	uiControls.AutoAimPlayer = Tab:Toggle({
		Title = "Auto Aim",
		Value = false,
		Callback = function(on: boolean)
			if _isResetting or _isSilentSync then return end
			Combat:SetPlayerAutoAim(on == true, 300)
		end,
	})

	uiControls.AutoShootPlayer = Tab:Toggle({
		Title = "Auto Shoot",
		Value = false,
		Callback = function(on: boolean)
			if _isResetting or _isSilentSync then return end
			Combat:SetPlayerAutoShoot(on == true, 300)
		end,
	})

	local secTarget = Tab:Section({ Title = "Target Hidden", Icon = "map-pin", Opened = true, Box = true })

	local pOpts, pMap = PlayerIntel:GetPlayerOptions()
	playerMap = pMap
	if pOpts[1] and pMap[pOpts[1]] then
		selectedTargetPlayer = pMap[pOpts[1]]
	end

	uiControls.TargetPlayerDropdown = secTarget:Dropdown({
		Title = "Target Player",
		Values = pOpts,
		Value = pOpts[1],
		Multi = false,
		AllowNone = true,
		SearchBarEnabled = true,
		Callback = function(sel: any)
			if _isResetting or _isSilentSync then return end
			local key = type(sel) == "table" and sel[1] or sel
			selectedTargetPlayer = key and playerMap[tostring(key)] or nil
		end,
	})

	secTarget:Button({
		Title = "Teleport",
		Icon = "zap",
		Callback = function()
			task.spawn(function()
				local ok, msg = PlayerIntel:ForceTeleportToPlayer(selectedTargetPlayer)
				notify("Teleport", msg, ok and "circle-check" or "triangle-alert", 2.5)
			end)
		end,
	})
end

--====================================================
-- TAB 3: RESEARCH & CRAFT
--====================================================
do
	local Tab = Window:Tab({ Title = "Research & Craft", Icon = "flask-conical" })

	local secRes = Tab:Section({ Title = "Research", Icon = "sparkles", Opened = true, Box = true })

	uiControls.AutoResearch = secRes:Toggle({
		Title = "Auto Research",
		Value = false,
		Callback = function(on: boolean)
			if _isResetting or _isSilentSync then return end
			Automation:SetAutoResearch(on == true)
		end,
	})

	uiControls.AutoBuyFinish = secRes:Toggle({
		Title = "Auto Buy Finish Research",
		Value = false,
		Callback = function(on: boolean)
			if _isResetting or _isSilentSync then return end
			Automation:SetAutoBuyFinishResearch(on == true)
		end,
	})

	secRes:Button({
		Title = "Buy Finish Research Now",
		Icon = "shopping-bag",
		Callback = function()
			local ok, msg = Automation:BuyFinishResearchNow()
			notify("Research", msg, ok and "circle-check" or "triangle-alert", 2.5)
		end,
	})

	local secBench = Tab:Section({ Title = "Workbench", Icon = "hammer", Opened = true, Box = true })

	secBench:Button({
		Title = "Teleport to Workbench",
		Icon = "map-pin",
		Callback = function()
			local ok, msg = Material:TeleportToWorkbench(true)
			notify("Workbench", msg, ok and "circle-check" or "triangle-alert", 2.5)
		end,
	})

	secBench:Button({
		Title = "Open Workbench Remotely",
		Icon = "wrench",
		Callback = function()
			local ok, msg = Material:OpenWorkbench(true)
			if ok and Window and not Window.Destroyed then Window:Close() end
			notify("Workbench", msg, ok and "circle-check" or "triangle-alert", 2.5)
		end,
	})
end

--====================================================
-- TAB 4: CITADEL SHOP
--====================================================
do
	local Tab = Window:Tab({ Title = "Citadel Shop", Icon = "shopping-cart" })
	local sec = Tab:Section({ Title = "Citadel Shops", Icon = "store", Opened = true, Box = true })

	sec:Button({
		Title = "Schmeckle Market",
		Icon = "shopping-bag",
		Callback = function()
			local ok, msg = Automation:OpenCitadelShop("market", true)
			if ok and Window and not Window.Destroyed then Window:Close() end
			notify("Market", msg, ok and "circle-check" or "triangle-alert", 2.5)
		end,
	})

	sec:Button({
		Title = "Pawn Shop",
		Icon = "coins",
		Callback = function()
			local ok, msg = Automation:OpenCitadelShop("pawn", true)
			if ok and Window and not Window.Destroyed then Window:Close() end
			notify("Pawn Shop", msg, ok and "circle-check" or "triangle-alert", 2.5)
		end,
	})

	sec:Button({
		Title = "Serum Lab",
		Icon = "flask-round",
		Callback = function()
			local ok, msg = Automation:OpenCitadelShop("serum", true)
			if ok and Window and not Window.Destroyed then Window:Close() end
			notify("Serum Lab", msg, ok and "circle-check" or "triangle-alert", 2.5)
		end,
	})
end

--====================================================
-- TAB 5: HOME & TRAVEL
--====================================================
do
	local Tab = Window:Tab({ Title = "Home", Icon = "house" })
	local sec = Tab:Section({ Title = "Home & Travel", Icon = "compass", Opened = true, Box = true })

	sec:Button({
		Title = "Home (Safe Earth Return)",
		Icon = "house",
		Callback = function()
			local ok, msg = Material:SafeReturnEarthHouse()
			notify("Home", ok and "Returning Home" or msg, ok and "circle-check" or "triangle-alert", 2.5)
		end,
	})

	local wOpts, wMap = Material:GetPlanetAndWorldOptions()
	worldMap = wMap
	selectedWorldId = (wOpts[1] and wMap[wOpts[1]]) or "Moon"

	sec:Dropdown({
		Title = "Select World / Planet",
		Values = wOpts,
		Value = wOpts[1],
		Multi = false,
		AllowNone = false,
		SearchBarEnabled = true,
		Callback = function(sel: any)
			if _isResetting or _isSilentSync then return end
			local k = type(sel) == "table" and sel[1] or sel
			if k and worldMap[tostring(k)] then
				selectedWorldId = worldMap[tostring(k)]
			elseif type(k) == "string" and k ~= "" then
				selectedWorldId = k
			end
		end,
	})

	sec:Button({
		Title = "Travel to Selected World",
		Icon = "rocket",
		Callback = function()
			task.spawn(function()
				local ok, msg = Material:TravelToWorldId(selectedWorldId)
				notify("Travel", msg, ok and "circle-check" or "triangle-alert", 2.5)
			end)
		end,
	})
end

--====================================================
-- RESET & SETTINGS (TAB 6)
--====================================================
local function resetAllToDefault()
	if _isResetting then return end
	_isResetting = true
	_isSilentSync = true

	auraRange = 85

	Material:SetLowEndMode(false)
	Automation:SetLowEndMode(false)
	Combat:SetLowEndMode(false)
	Material:SetAutoCollect(false)
	Material:SetSelectedItems({ "ALL" })
	Combat:StopAll()
	Combat:SetAntiAfk(true)
	Automation:SetAutoResearch(false)
	Automation:SetAutoBuyFinishResearch(false)
	PlayerIntel:SetShowHiddenDim(false)

	for key, val in pairs({
		AutoLoot = false,
		AutoBoss = false,
		AutoShoot = false,
		AutoHunt = false,
		MobEsp = false,
		AutoHeal = false,
		AutoEscapeHome = false,
		AntiVoid = false,
		AutoMission = false,
		MissionUnsafe = false,
		ShowHiddenDim = false,
		AutoAimPlayer = false,
		AutoShootPlayer = false,
		AutoResearch = false,
		AutoBuyFinish = false,
		AntiAFK = true,
		LowEndMode = false,
	}) do
		local ctrl = uiControls[key]
		if ctrl and type(ctrl.Set) == "function" then
			ctrl:Set(val, false)
		end
	end

	if uiControls.MaterialDropdown and type(uiControls.MaterialDropdown.Select) == "function" then
		pcall(function() uiControls.MaterialDropdown:Select({ uiControls.DefaultMatLabel or "All Materials" }) end)
	end
	if uiControls.AuraRange and type(uiControls.AuraRange.Set) == "function" then
		pcall(function() uiControls.AuraRange:Set(85) end)
	end

	_isSilentSync = false
	_isResetting = false
	notify("Reset", "All features reset to default", "rotate-ccw", 2.5)
end

local unloadAll: () -> ()

do
	local Tab = Window:Tab({ Title = "Settings", Icon = "settings" })
	local secGen = Tab:Section({ Title = "General", Icon = "sliders-horizontal", Opened = true, Box = true })

	uiControls.AntiAFK = secGen:Toggle({
		Title = "Anti-AFK",
		Value = true,
		Callback = function(on: boolean)
			if _isResetting or _isSilentSync then return end
			Combat:SetAntiAfk(on == true)
		end,
	})

	uiControls.LowEndMode = secGen:Toggle({
		Title = "Low-End / Mobile Mode",
		Value = false,
		Callback = function(on: boolean)
			if _isResetting or _isSilentSync then return end
			local v = (on == true)
			Material:SetLowEndMode(v)
			Automation:SetLowEndMode(v)
			Combat:SetLowEndMode(v)
		end,
	})

	local secUi = Tab:Section({ Title = "WindUI", Icon = "palette", Opened = true, Box = true })

	local themes = {}
	pcall(function()
		local m = WindUI:GetThemes()
		if type(m) == "table" then
			for k in pairs(m) do table.insert(themes, k) end
			table.sort(themes)
		end
	end)
	if #themes == 0 then themes = { "Dark" } end

	secUi:Dropdown({
		Title = "Theme",
		Values = themes,
		Value = "Dark",
		Multi = false,
		AllowNone = false,
		Callback = function(sel: any)
			local t = type(sel) == "table" and sel[1] or sel
			if type(t) == "string" and t ~= "" then
				pcall(function() WindUI:SetTheme(t) end)
			end
		end,
	})

	secUi:Toggle({
		Title = "Window Transparency",
		Value = true,
		Callback = function(on: boolean)
			if Window and type(Window.ToggleTransparency) == "function" then
				pcall(function() Window:ToggleTransparency(on == true) end)
			end
		end,
	})

	secUi:Keybind({
		Title = "Toggle Menu Keybind",
		Value = "RightShift",
		Callback = function(keyName: string)
			local kc = (Enum.KeyCode :: any)[tostring(keyName)]
			if typeof(kc) == "EnumItem" and Window then
				Window.ToggleKey = kc
			end
		end,
	})

	secGen:Button({
		Title = "Reset All Features",
		Icon = "rotate-ccw",
		Callback = function()
			Window:Dialog({
				Title = "Reset All?",
				Content = "Reset all toggles and combat settings to default?",
				Buttons = {
					{ Title = "Cancel", Variant = "Secondary" },
					{ Title = "Reset", Variant = "Primary", Callback = resetAllToDefault },
				},
			})
		end,
	})

	secGen:Button({
		Title = "Unload Script",
		Icon = "power",
		Callback = function()
			Window:Dialog({
				Title = "Unload?",
				Content = "Stop all automation and remove WindUI?",
				Buttons = {
					{ Title = "Cancel", Variant = "Secondary" },
					{ Title = "Unload", Variant = "Primary", Callback = function() task.defer(unloadAll) end },
				},
			})
		end,
	})
end

searchController.Finalize()

--====================================================
-- EVENT-DRIVEN CLEANUP & SYNC (ZERO POLLING THREADS)
--====================================================
Combat:SetStateSyncCallback(function()
	if _unloading or _isResetting or _isSilentSync then return end
	_isSilentSync = true
	local st = Combat:GetToggleStates()
	local mapSync = {
		AutoLoot = Material:IsAutoCollecting(),
		AutoBoss = st.AutoBoss == true,
		AutoShoot = st.AutoShootCombat == true or st.BossAura == true,
		AutoHunt = st.AutoHunt == true,
		MobEsp = st.MobEsp == true,
		AutoHeal = st.AutoHeal == true,
		AutoEscapeHome = st.AutoEscapeHome == true,
		AntiVoid = st.AntiVoid == true,
		AutoMission = st.AutoMission == true,
		AutoAimPlayer = st.PvPAimEnabled == true,
		AutoShootPlayer = st.PvPAutoShoot == true,
	}
	for k, v in pairs(mapSync) do
		if uiControls[k] and type(uiControls[k].Set) == "function" then
			uiControls[k]:Set(v, false)
		end
	end
	_isSilentSync = false
end)

local homeConn = UserInputService.InputBegan:Connect(function(input: InputObject, gp: boolean)
	if not gp and not UserInputService:GetFocusedTextBox() and input.KeyCode == Enum.KeyCode.Home then
		Material:ForceSendHomeNow()
	end
end)

local pAddConn = Players.PlayerAdded:Connect(function()
	task.delay(0.5, function()
		if not _unloading then refreshPlayerList(true) end
	end)
end)

local pRemConn = Players.PlayerRemoving:Connect(function(pl: Player)
	if selectedTargetPlayer == pl then selectedTargetPlayer = nil end
	task.defer(function()
		if not _unloading then refreshPlayerList(true) end
	end)
end)

unloadAll = function()
	if _unloading then return end
	_unloading = true
	if searchController and type(searchController.Destroy) == "function" then
		pcall(searchController.Destroy)
	end
	if homeConn then homeConn:Disconnect() end
	if pAddConn then pAddConn:Disconnect() end
	if pRemConn then pRemConn:Disconnect() end
	Combat:Destroy()
	Material:Destroy()
	Automation:Destroy()
	PlayerIntel:Destroy()
	if Window and not Window.Destroyed and type(Window.Destroy) == "function" then
		pcall(function() Window:Destroy() end)
	end
	for _, key in ipairs({ "__WindUIHubCleanup", "__ZeroSnowHubCleanup", "__ZeroSnowMenuCleanup", "ZeroSnowHub" }) do
		rawset(_G, key, nil)
	end
end

if type(Window.OnDestroy) == "function" then
	Window:OnDestroy(function()
		if not _unloading then
			task.defer(unloadAll)
		end
	end)
end

rawset(_G, "__WindUIHubCleanup", unloadAll)
rawset(_G, "__ZeroSnowHubCleanup", unloadAll)

notify("PortalGenuis", "WindUI Loaded", "sparkles", 2.5)
