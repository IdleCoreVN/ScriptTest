--[[
	ZeroSnowPVE — Jujutsu Beatdown In-Run PVE Automation (LocalScript)
	Standalone script for PVE runs (independent from the Lobby script).
	UI Framework: WindUI (matching PortalGenius architecture & workspace persistence).
]]

if not game:IsLoaded() then
	game.Loaded:Wait()
end

do
	for _, key in ipairs({ "__ZeroSnowPVECleanup", "__WindUIHubCleanup", "__ZeroSnowHubCleanup" }) do
		local prevFn = rawget(_G, key)
		if type(prevFn) == "function" then
			pcall(prevFn)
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

local CUSTOM_ICON_ID = "rbxassetid://106993568500220"
local WINDUI_FOLDER = "WindUI_ZeroSnowPVE"

local function loadWindUI(): any
	local function resolveGlobal(name: string): any
		local ok, genv = pcall(function() return getgenv and getgenv() end)
		if ok and type(genv) == "table" and genv[name] ~= nil then
			return genv[name]
		end
		local okF, fenv = pcall(function() return getfenv and getfenv(0) end)
		if okF and type(fenv) == "table" and fenv[name] ~= nil then
			return fenv[name]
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
		for _, gName in ipairs({ "WindUI", "WindUI/Notifications", "WindUI/Dropdowns", "WindUI/Tooltips", "ZeroSnowPVEGui", "ZeroSnowHubGui" }) do
			pcall(function()
				local f = root:FindFirstChild(gName)
				if f then f:Destroy() end
			end)
		end
	end

	local injected = resolveGlobal("__ZeroSnowWindUILib")
	if type(injected) == "table" and type(injected.CreateWindow) == "function" then
		return injected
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
	local cachePath = WINDUI_FOLDER .. "/_windui_cache.lua"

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
								if not isfolderFn(WINDUI_FOLDER) then makefolderFn(WINDUI_FOLDER) end
							elseif type(makefolderFn) == "function" then
								pcall(makefolderFn, WINDUI_FOLDER)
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
	local synTbl = resolveGlobal("syn")
	local httpTbl = resolveGlobal("http")
	local reqFn = resolveGlobal("request")
		or resolveGlobal("http_request")
		or (type(synTbl) == "table" and synTbl.request)
		or (type(httpTbl) == "table" and httpTbl.request)
	local function fetch(url: string): string?
		local ok, res = pcall(function() return game:HttpGet(url, true) end)
		if ok and type(res) == "string" and #res > 50000 then return res end
		if type(reqFn) == "function" then
			local okR, resp = pcall(reqFn, { Url = url, Method = "GET" })
			if okR and type(resp) == "table" and type(resp.Body) == "string" and #resp.Body > 50000 then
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

-- === MODULE: GameBridge ===
local GameBridge = (function()
	local Players = game:GetService("Players")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local Workspace = game:GetService("Workspace")

	local LocalPlayer = Players.LocalPlayer
	local moduleCache: { [Instance]: any } = {}
	local badModules: { [Instance]: boolean } = {}
	local loadingModules: { [Instance]: boolean } = {}
	local bridgeCache: { [string]: any } = {}
	local waitedPaths: { [string]: boolean } = {}
	local playerDataCache: { [string]: any }? = nil
	local playerDataCallbacks: { (any?) -> () } = {}
	local pdBridgeConn: any = nil
	local pdSyncStarted = false
	local uiBuildMode = false
	local destroyed = false

	local Bridge = {}

	local function resolveChildBounded(parent: Instance?, name: string, cacheKey: string, timeoutSec: number, allowWait: boolean?): Instance?
		if not parent then
			return nil
		end
		local child = parent:FindFirstChild(name)
		if child then
			return child
		end
		if allowWait == true and not uiBuildMode and not waitedPaths[cacheKey] then
			waitedPaths[cacheKey] = true
			local okW, waited = pcall(function()
				return parent:WaitForChild(name, timeoutSec)
			end)
			if okW and waited then
				return waited
			end
		end
		return parent:FindFirstChild(name)
	end

	local function isClientOrHeavyModule(inst: Instance?): boolean
		if not inst then
			return false
		end
		for _, folderName in ipairs({ "Client", "PlaceClient", "Libraries" }) do
			local folder = ReplicatedStorage:FindFirstChild(folderName)
			if folder and inst:IsDescendantOf(folder) then
				return true
			end
		end
		return false
	end

	local function findFeatureModule(relPath: string, isPlaceClient: boolean?): Instance?
		local baseName = isPlaceClient and "PlaceClient" or "Client"
		local base = ReplicatedStorage:FindFirstChild(baseName)
		local cur: Instance? = base and base:FindFirstChild("Features")
		if not cur then
			return nil
		end
		for _, part in ipairs(string.split(relPath, "/")) do
			cur = cur and cur:FindFirstChild(part)
			if not cur then
				return nil
			end
		end
		return cur
	end

	local function lookupDataPath(root: any, path: string): any
		if type(root) ~= "table" then
			return nil
		end
		local cur: any = root
		for _, seg in ipairs(string.split(path, "/")) do
			if type(cur) ~= "table" then
				return nil
			end
			cur = cur[seg]
			if cur == nil then
				return nil
			end
		end
		return cur
	end

	function Bridge:SetUiBuildMode(active: boolean)
		uiBuildMode = (active == true)
	end

	function Bridge:IsUiBuildMode(): boolean
		return uiBuildMode
	end

	function Bridge:GetCachedModule(inst: Instance?): any
		if not inst or not inst:IsA("ModuleScript") then
			return nil
		end
		return moduleCache[inst]
	end

	function Bridge:GetCachedController(relPath: string, isPlaceClient: boolean?): any
		return self:GetCachedModule(findFeatureModule(relPath, isPlaceClient))
	end

	function Bridge:SafeRequireTimed(inst: Instance?, timeoutSec: number?): any
		if destroyed or not inst or not inst:IsA("ModuleScript") then
			return nil
		end
		if moduleCache[inst] ~= nil then
			return moduleCache[inst]
		end
		if badModules[inst] or loadingModules[inst] or uiBuildMode then
			return nil
		end

		loadingModules[inst] = true
		local done = false
		local okReq = false
		local reqRes: any = nil

		task.spawn(function()
			local ok, res = pcall(require, inst)
			okReq = ok
			reqRes = res
			done = true
		end)

		local budget = (type(timeoutSec) == "number" and timeoutSec > 0) and timeoutSec or 0.4
		local deadline = os.clock() + budget
		while not done and os.clock() < deadline and not destroyed do
			task.wait(0.02)
		end

		loadingModules[inst] = nil
		if not done then
			return nil
		end
		if okReq and reqRes ~= nil then
			moduleCache[inst] = reqRes
			return reqRes
		end
		badModules[inst] = true
		return nil
	end

	function Bridge:SafeRequire(inst: Instance?, allowYieldTimeout: number?): any
		if not inst or not inst:IsA("ModuleScript") then
			return nil
		end
		if moduleCache[inst] ~= nil then
			return moduleCache[inst]
		end
		if badModules[inst] or loadingModules[inst] or uiBuildMode then
			return nil
		end
		if isClientOrHeavyModule(inst) and (type(allowYieldTimeout) ~= "number" or allowYieldTimeout <= 0) then
			return nil
		end
		local timeout = (type(allowYieldTimeout) == "number" and allowYieldTimeout > 0) and allowYieldTimeout or 0.35
		return self:SafeRequireTimed(inst, timeout)
	end

	function Bridge:GetSharedData(relPath: string, allowWait: boolean?, timeoutSec: number?): any
		local root = resolveChildBounded(ReplicatedStorage, "Shared", "RS/Shared", 0.5, allowWait)
		local cur: Instance? = resolveChildBounded(root, "Data", "RS/Shared/Data", 0.4, allowWait)
		if not cur then
			return nil
		end
		local walkKey = "RS/Shared/Data"
		for _, part in ipairs(string.split(relPath, "/")) do
			walkKey = walkKey .. "/" .. part
			cur = resolveChildBounded(cur, part, walkKey, 0.3, allowWait)
			if not cur then
				return nil
			end
		end
		return self:SafeRequire(cur, timeoutSec)
	end

	function Bridge:GetNetwork(name: string, allowWait: boolean?, timeoutSec: number?): any
		local shared = resolveChildBounded(ReplicatedStorage, "Shared", "RS/Shared", 0.5, allowWait)
		local net = resolveChildBounded(shared, "Network", "RS/Shared/Network", 0.4, allowWait)
		local target = resolveChildBounded(net, name, "RS/Shared/Network/" .. name, 0.3, allowWait)
		return self:SafeRequire(target, timeoutSec)
	end

	function Bridge:GetController(relPath: string, isPlaceClient: boolean?): any
		return self:GetCachedController(relPath, isPlaceClient)
	end

	function Bridge:TryRequireControllerTimed(relPath: string, isPlaceClient: boolean?, timeoutSec: number?): any
		local inst = findFeatureModule(relPath, isPlaceClient)
		if not inst then
			return nil
		end
		return self:SafeRequireTimed(inst, (type(timeoutSec) == "number" and timeoutSec > 0) and timeoutSec or 0.35)
	end

	function Bridge:GetClientBridge(name: string, allowWait: boolean?, timeoutSec: number?): any
		if bridgeCache[name] ~= nil then
			return bridgeCache[name]
		end
		if uiBuildMode then
			return nil
		end
		local pkgs = resolveChildBounded(ReplicatedStorage, "Packages", "RS/Packages", 0.5, allowWait)
		local bnInst = resolveChildBounded(pkgs, "BridgeNet", "RS/Packages/BridgeNet", 0.4, allowWait)
		local bnMod = self:SafeRequire(bnInst, timeoutSec)
		if type(bnMod) == "table" and type(bnMod.ClientBridge) == "function" then
			local ok, b = pcall(bnMod.ClientBridge, name)
			if ok and b ~= nil then
				bridgeCache[name] = b
				return b
			end
		end
		return nil
	end

	function Bridge:FireClientBridge(name: string, payload: any): boolean
		local cb = self:GetClientBridge(name)
		if cb and type(cb.Fire) == "function" then
			local ok = pcall(function()
				cb:Fire(payload)
			end)
			return ok
		end
		return false
	end

	function Bridge:OnPlayerDataUpdated(cb: (any?) -> ())
		if type(cb) == "function" then
			table.insert(playerDataCallbacks, cb)
		end
	end

	function Bridge:InitPlayerDataSync()
		if pdSyncStarted or uiBuildMode or destroyed then
			return
		end
		local pdBridge = self:GetClientBridge("PlayerData")
		if not pdBridge then
			return
		end
		pdSyncStarted = true
		pcall(function()
			if type(pdBridge.Connect) == "function" then
				pdBridgeConn = pdBridge:Connect(function(pkt)
					if destroyed or type(pkt) ~= "table" then
						return
					end
					if pkt.Type == "Update" and type(pkt.Data) == "table" then
						playerDataCache = pkt.Data
						for _, fn in ipairs(playerDataCallbacks) do
							task.spawn(fn, pkt.PathVal)
						end
					end
				end)
			end
			if type(pdBridge.Fire) == "function" then
				pdBridge:Fire({ Type = "RequestUpdate" })
			end
		end)
		task.delay(1.5, function()
			if not destroyed and playerDataCache == nil then
				self:FireClientBridge("PlayerData", { Type = "RequestUpdate" })
			end
		end)
	end

	function Bridge:StartAsyncSync()
		task.spawn(function()
			self:InitPlayerDataSync()
		end)
	end

	function Bridge:GetPlayerDataController(): any
		return self:GetCachedController("Data/PlayerDataController", false)
	end

	function Bridge:IsPlayerDataControllerLoaded(): boolean
		local pdc = self:GetPlayerDataController()
		if type(pdc) == "table" and type(pdc.IsLoaded) == "function" then
			local ok, res = pcall(pdc.IsLoaded, pdc)
			return ok and res == true
		end
		return false
	end

	function Bridge:HasPlayerData(): boolean
		if type(playerDataCache) == "table" and next(playerDataCache) ~= nil then
			return true
		end
		local pdc = self:GetPlayerDataController()
		return type(pdc) == "table" and type(pdc.Data) == "table" and next(pdc.Data) ~= nil
	end

	function Bridge:GetDataKey(path: string): any
		local cachedVal = lookupDataPath(playerDataCache, path)
		if cachedVal ~= nil then
			return cachedVal
		end
		local pdc = self:GetPlayerDataController()
		if type(pdc) == "table" and type(pdc.Data) == "table" then
			return lookupDataPath(pdc.Data, path)
		end
		return nil
	end

	function Bridge:GetCharacterParts(): (Model?, BasePart?, Humanoid?)
		local char = LocalPlayer and LocalPlayer.Character
		if not char then
			return nil, nil, nil
		end
		local hrp = char:FindFirstChild("HumanoidRootPart")
		local hum = char:FindFirstChildOfClass("Humanoid")
		if hrp and hrp:IsA("BasePart") and hum then
			return char, hrp, hum
		end
		return char, nil, hum
	end

	function Bridge:TeleportTo(target: CFrame | Vector3, yOffset: number?): (boolean, string)
		local _, hrp, hum = self:GetCharacterParts()
		if not hrp or not hum or hum.Health <= 0 then
			return false, "Character not ready"
		end
		local dy = yOffset or ((hum.HipHeight <= 0 and 2 or hum.HipHeight) + hrp.Size.Y * 0.5 + 0.5)
		local destCf: CFrame
		if typeof(target) == "CFrame" then
			destCf = target + Vector3.new(0, dy, 0)
		else
			destCf = CFrame.new(target + Vector3.new(0, dy, 0))
		end
		pcall(function()
			hrp.Anchored = false
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero
			hrp.CFrame = destCf
		end)
		return true, "Teleported"
	end

	function Bridge:TriggerPrompt(prompt: ProximityPrompt?): (boolean, string)
		if not prompt or not prompt:IsA("ProximityPrompt") then
			return false, "Prompt not found"
		end
		local execFire = nil
		pcall(function()
			local g = getgenv and getgenv()
			if type(g) == "table" and type(g.fireproximityprompt) == "function" then
				execFire = g.fireproximityprompt
			elseif type(rawget(_G, "fireproximityprompt")) == "function" then
				execFire = rawget(_G, "fireproximityprompt")
			else
				local fenv = getfenv and getfenv(0)
				if type(fenv) == "table" and type(fenv.fireproximityprompt) == "function" then
					execFire = fenv.fireproximityprompt
				end
			end
		end)
		if type(execFire) == "function" then
			local ok = pcall(execFire, prompt)
			if ok then
				return true, "Triggered prompt"
			end
		end
		local okTrigger = pcall(function()
			prompt:InputHoldBegin()
			task.delay((prompt.HoldDuration or 0) + 0.05, function()
				pcall(function()
					prompt:InputHoldEnd()
				end)
			end)
		end)
		if okTrigger then
			return true, "Prompt input sent"
		end
		return false, "Unable to trigger prompt"
	end

	function Bridge:GetScriptables(): Folder?
		local s = Workspace:FindFirstChild("Scriptables")
		return (s and s:IsA("Folder")) and s or nil
	end

	function Bridge:FindScriptablePrompt(promptNames: { string }): ProximityPrompt?
		local s = self:GetScriptables()
		for _, pName in ipairs(promptNames) do
			if s then
				local found = s:FindFirstChild(pName, true)
				if found and found:IsA("ProximityPrompt") then
					return found
				end
			end
			local wsFound = Workspace:FindFirstChild(pName, true)
			if wsFound and wsFound:IsA("ProximityPrompt") then
				return wsFound
			end
		end
		return nil
	end

	function Bridge:EnablePlayerGuiFallback(guiNames: { string }): (boolean, string?)
		local pg = LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui")
		if not pg then
			return false, nil
		end
		for _, name in ipairs(guiNames) do
			local gui = pg:FindFirstChild(name)
			if gui and gui:IsA("ScreenGui") then
				pcall(function()
					gui.Enabled = true
				end)
				return true, gui.Name
			end
		end
		local lowerTargets: { [string]: boolean } = {}
		for _, name in ipairs(guiNames) do
			lowerTargets[string.lower(name)] = true
		end
		for _, ch in ipairs(pg:GetChildren()) do
			if ch:IsA("ScreenGui") and lowerTargets[string.lower(ch.Name)] then
				pcall(function()
					ch.Enabled = true
				end)
				return true, ch.Name
			end
		end
		return false, nil
	end

	function Bridge:Destroy()
		destroyed = true
		if pdBridgeConn and type(pdBridgeConn.Disconnect) == "function" then
			pcall(function()
				pdBridgeConn:Disconnect()
			end)
			pdBridgeConn = nil
		end
		table.clear(playerDataCallbacks)
	end

	return Bridge
end)()

-- === MODULE: PVERunModule ===
local PVERun = (function()
	local Players = game:GetService("Players")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local Workspace = game:GetService("Workspace")
	local LocalPlayer = Players.LocalPlayer

	local RunMod = {}
	local notifyCb: ((string, string, Color3?, number?) -> ())? = nil

	local config = {
		AutoIntroSkip = false,
		AutoPickAugment = false,
		AutoReplay = false,
		AutoRevive = false,
	}

	local currentRunSnap: any = nil
	local currentRunDecision: any = nil
	local currentRunSummary: any = nil
	local currentOffer: any = nil
	local currentRunId: any = nil
	local sessionPickedAugments: { [string]: boolean } = {}
	local lastIntroVoteAt = 0
	local lastSelfReviveAt = 0
	local lastReplayKey = ""
	local lastAugmentPickKey = ""
	local lastPickSummary = "None"
	local lastWaveBannerPhase = ""
	local lastWaveBannerWave = 0
	local runEndedAt = 0
	local replayWaitSeq = 0
	local replayWaitState = "Idle"
	local running = true
	local runListenersBound = false

	-- Strict Damage-Only rankings across all 182 PVE cards:
	-- >500 = Pure % Damage / Boss Multiplier | 180..480 = Direct Extra-Hit / Proc / Summon DPS
	-- 60..170 = Haste / Attack Speed (fallback only) | <0 = Zero-Damage / Defense / Heal / Anti-Damage
	local AUGMENT_DMG_RANK = {
		-- Tier 1: Pure % Damage / Damage-Taken Amplification / Scaling Multipliers
		WorldCuttingSlash = 1150,
		Useless = 1100,
		BloodManipulation = 980,
		VowOfExposure = 940,
		VowOfSacrifice = 920,
		InTheZone = 900,
		VowOfSolitude = 890,
		ContractKiller = 880,
		TwentyFingers = 860,
		LimitBreak = 840,
		NoDefence = 830,
		MahoragasWheel = 820,
		HardWork = 800,
		TooSlow = 780,
		GradePromotion = 760,
		OpeningStrike = 740,
		RecklessOutput = 720,
		Overtime = 700,
		CleanExorcism = 690,
		RatioTechnique = 680,
		HungryWorm = 670,
		TwiceCursed = 660,
		Shame = 650,
		Momentum = 640,
		ChipAway = 630,
		Underdog = 620,
		FinishingBlow = 610,
		TheHonoredOne = 600,
		AdaptiveCleave = 590,
		SacrificeRite = 585,
		CloseQuarters = 580,
		Adrenaline = 570,
		FireSky = 560,
		LightPrison = 555,
		SharpenedTechnique = 540,
		Grade4Pride = 530,
		RedKnightsFury = 520,

		-- Tier 2: Direct Extra-Hit / DoT / Summon DPS (always beats Haste & Utility)
		MiniSukuna = 480,
		BouncingPurple = 470,
		HollowTechnique = 465,
		CursedEcho = 460,
		WingKing = 455,
		MiniEso = 450,
		MiniBlackHole = 445,
		MiniDive = 440,
		DivineGeneral = 435,
		PillarsOfLight = 430,
		SoulCleave = 425,
		BlueKnightsWill = 420,
		UnbrokenCircle = 418,
		LingeringCuts = 415,
		TwinSlice = 410,
		ShrineQuake = 405,
		Supernova = 400,
		Afterimage = 395,
		Avalanche = 390,
		CursedKindling = 385,
		ShortTemper = 380,
		BirdStrike = 375,
		DismantleGrid = 370,
		CurseSwarm = 368,
		LittleBrother = 365,
		Resonance = 360,
		CursedFinisher = 355,
		CursedFireworks = 350,
		Hairpin = 345,
		CursedEdge = 342,
		ThunderToll = 340,
		CometTail = 335,
		Strike = 330,
		CursedWake = 325,
		VectorLines = 320,
		RunningGag = 318,
		LivingVolcano = 315,
		Hatchlings = 310,
		Brood = 305,
		Overflow = 300,
		CursedCorpse = 298,
		SpreadingWeb = 295,
		ChainExorcism = 290,
		RevealingOnesHand = 285,
		Relentless = 282,
		DeathPenalty = 280,
		Wildfire = 210,
		Rupture = 205,
		UltimateMechamaru = 275,
		MythicalBeastAmber = 270,
		RikasAppetite = 265,
		KenjakusExperiment = 250,
		MaximumOutputRed = 240,
		CollisionCourse = 235,
		RedRicochet = 230,
		DaggerFan = 225,
		Cornered = 220,
		BlueMine = 215,
		Formation = 212,
		CursedFootprints = 210,
		CursedSplash = 205,
		Pinball = 200,
		Liftoff = 195,
		GrandEntrance = 185,
		Hive = 180,
		PackInstinct = 175,
		Culling = 170,

		-- Tier 3: Attack Speed / Ability Haste / CD Reduction (fallback ONLY when no Damage card is offered)
		FasterStrikes = 165,
		AcceleratingSorcery = 155,
		VowOfHaste = 145,
		TechniqueRelay = 140,
		DivergentFist = 135,
		Drills = 125,
		OnigiriSalmon = 115,
		OnigiriTunaMayo = 115,
		OnigiriKelp = 115,
		QuickHands = 110,
		ChainDraw = 105,
		ExorcistsRhythm = 95,
		Encore = 85,
		RedRetaliation = 80,

		-- Tier 4: Zero-Damage Utility / Defense / Heal / Speed / Team-Gimmick / Anti-Damage (never picked over Damage/Haste)
		ReverseOutput = -3000,
		ToughCrowd = -2200,
		SwallowedFinger = -1800,
		Possession = -1600,
		BlackSparkRhythm = -1400,
		PrisonRealm = -1200,
		NegativeEnergy = -900,
		LongShot = -650,
		InfiniteDistance = -600,
		Overdrive = -380,
		Heavyweight = -360,
		StrawDoll = -360,
		BoogieWoogie = -350,
		CursedSpeechBlastAway = -350,
		Escort = -350,
		Lifeline = -350,
		CursedClothesline = -350,
		OutflowBurst = -350,
		ReverseRhythm = -350,
		FortifiedBody = -340,
		AlienPhysique = -340,
		ExtendedSentence = -340,
		NumbingStrike = -340,
		HypeMan = -340,
		CurseManipulation = -330,
		AbsoluteZero = -330,
		MyBestFriend = -330,
		Mimicry = -330,
		LuckyDrops = -320,
		Scavenger = -320,
		Shatterpoint = -320,
		SealedObject = -320,
		VampiricTechnique = -310,
		ReverseReflex = -310,
		Afterglow = -310,
		EmberFeast = -310,
		BreathingRoom = -310,
		SecondWind = -310,
		GravityWell = -310,
		IdleTransfiguration = -310,
		ObjectionSustained = -310,
		SimpleDomain = -300,
		Cocoon = -300,
		Scatter = -300,
		Resolve = -300,
		SecondChance = -290,
		LastStandVeil = -290,
		SwiftStep = -290,
		FlashStep = -290,
		AudienceParticipation = -290,
		Tailwind = -285,
		InfinityGuard = -280,
		DecoyPuppet = -280,
		KineticHarvest = -270,
		CursedToolCache = -270,
		IdleDeathGamble = -260,
		DontMove = -260,
		CursedWomb = -260,
		Copy = -250,
		RuleAddition = -250,
		Juggernaut = -255,
		AwakeningRush = -240,
		BrothersRage = -230,
		DomainAmplifier = -190,
	}

	local AUGMENT_S_TIER = AUGMENT_DMG_RANK
	local AUGMENT_A_TIER = {}
	local AUGMENT_PENALTY = {}

	local function getCurrentAgentId(): string?
		local ac = GameBridge:GetCachedController("Agent/AgentController", false)
		if type(ac) == "table" and type(ac.CurrentAgent) == "string" and ac.CurrentAgent ~= "" then
			return ac.CurrentAgent
		end
		local pdAgent = GameBridge:GetDataKey("Agent")
		if type(pdAgent) == "string" and pdAgent ~= "" then
			return pdAgent
		end
		if LocalPlayer then
			local attr = LocalPlayer:GetAttribute("Agent") or (LocalPlayer.Character and LocalPlayer.Character:GetAttribute("Agent"))
			if type(attr) == "string" and attr ~= "" then
				return attr
			end
		end
		return nil
	end

	local function getLocalHpRatio(): number
		local _, _, hum = GameBridge:GetCharacterParts()
		if hum and hum.MaxHealth > 0 then
			return math.clamp(hum.Health / hum.MaxHealth, 0, 1)
		end
		return 1
	end

	local function hasAlreadyPickedForGems(cardId: string, idxData: any, augIdxMod: any): boolean
		if sessionPickedAugments[cardId] then
			return true
		end
		if type(augIdxMod) == "table" and type(augIdxMod.State) == "function" then
			local okS, st = pcall(augIdxMod.State, idxData, cardId)
			if okS and (st == "Claimed" or st == "Claimable") then
				return true
			end
		end
		if type(idxData) == "table" then
			if type(idxData.Claimed) == "table" and idxData.Claimed[cardId] then
				return true
			end
			if type(idxData.Picked) == "table" and idxData.Picked[cardId] then
				return true
			end
		end
		return false
	end

	local function getRunUiStore(): any
		local clientFolder = ReplicatedStorage:FindFirstChild("Client")
		local reactFolder = clientFolder and clientFolder:FindFirstChild("React")
		local intsFolder = reactFolder and reactFolder:FindFirstChild("Interfaces")
		local pveUi = intsFolder and intsFolder:FindFirstChild("PVERunInterface")
		local storeInst = pveUi and pveUi:FindFirstChild("Store")
		if storeInst and storeInst:IsA("ModuleScript") then
			return GameBridge:GetCachedModule(storeInst) or GameBridge:SafeRequireTimed(storeInst, 0.5)
		end
		return nil
	end

	local function readRunUiState(): any
		local stMod = getRunUiStore()
		if type(stMod) == "table" and type(stMod.GetState) == "function" then
			local ok, st = pcall(stMod.GetState, stMod)
			if ok and type(st) == "table" then
				return st
			end
		end
		return nil
	end

	local function scoreAugmentOffer(offer: any): (number, string, boolean, number)
		local cards = offer.cards
		local augMod = GameBridge:GetSharedData("PVE/Augments")
		local augIdxMod = GameBridge:GetSharedData("PVE/AugmentIndex")
		local storeState = readRunUiState()
		local idxData = GameBridge:GetDataKey("PvE/AugmentIndex")
		if type(idxData) ~= "table" and type(storeState) == "table" and type(storeState.augmentIndex) == "table" then
			idxData = storeState.augmentIndex
		end
		local curAgent = getCurrentAgentId()
		local hpRatio = getLocalHpRatio()

		local freshLookup: { [number]: boolean } = {}
		if type(offer.fresh) == "table" then
			for _, fIdx in ipairs(offer.fresh) do
				if type(fIdx) == "number" then
					freshLookup[fIdx] = true
				end
			end
		end

		local bestIndex = 1
		local bestCardId = tostring((cards[1] and cards[1].id) or "Card 1")
		local bestScore = -math.huge
		local bestCombatScore = -math.huge
		local bestNeedsGems = false
		local bestGems = 0

		for idx, entry in ipairs(cards) do
			if type(entry) == "table" and type(entry.id) == "string" then
				local cardId = entry.id
				local def: any = nil
				if type(augMod) == "table" and type(augMod.Resolve) == "function" then
					local okR, resolved = pcall(augMod.Resolve, cardId)
					if okR and type(resolved) == "table" then
						def = resolved
					end
				end

				local isSolo = (#Players:GetPlayers() <= 1)
				local tier = (def and def.Tier) or offer.tier or "Silver"
				local gemPayout = 1
				if type(augIdxMod) == "table" and type(augIdxMod.Payout) == "table" and type(augIdxMod.Payout[tier]) == "number" then
					gemPayout = augIdxMod.Payout[tier]
				elseif tier == "Prismatic" then
					gemPayout = 5
				elseif tier == "Gold" then
					gemPayout = 2
				end

				local alreadyCollected = hasAlreadyPickedForGems(cardId, idxData, augIdxMod)
				local needsGems = not alreadyCollected

				-- Strict Damage-Only scoring: NEVER inflate non-damage Prismatics/Utilities above Damage cards
				local tierBase = (tier == "Prismatic" and 4) or (tier == "Gold" and 2) or 1
				local knownRank = AUGMENT_DMG_RANK[cardId]
				local combatScore = tierBase

				if cardId == "VowOfSolitude" then
					knownRank = isSolo and 1050 or -500
				elseif cardId == "BrothersRage" then
					knownRank = isSolo and -450 or 260
				elseif cardId == "Formation" then
					knownRank = isSolo and -450 or 380
				elseif cardId == "UnbrokenCircle" then
					knownRank = 360
				elseif cardId == "CurseSwarm" then
					knownRank = 260
				elseif cardId == "CursedCorpse" then
					knownRank = 240
				elseif cardId == "SacrificeRite" then
					knownRank = 340
				elseif cardId == "RunningGag" then
					knownRank = 230
				elseif cardId == "Juggernaut" then
					knownRank = 185
				end

				local agentMatchBonus = 0
				local wrongAgentPenalty = 0
				local hasDmgPenalty = false
				local inferredDmg = 0

				if def then
					if type(def.Stats) == "table" then
						for statK, statV in pairs(def.Stats) do
							if type(statV) == "number" then
								if statK == "Damage" then
									if statV >= 0 then
										inferredDmg += 1400 * statV
									else
										hasDmgPenalty = true
										inferredDmg += 2400 * statV
									end
								elseif statK == "DamageFactor" and statV < 1 then
									hasDmgPenalty = true
									inferredDmg -= 3000 * (1 - statV)
								elseif statK == "M1Speed" then
									inferredDmg += 300 * statV
								elseif statK == "AbilityHaste" then
									inferredDmg += 3.0 * statV
								elseif statK == "Cooldown" then
									inferredDmg -= 220 * statV
								end
							end
						end
					end
					if type(def.Params) == "table" and knownRank == nil then
						local pr = def.Params
						if type(pr.Bonus) == "number" then
							inferredDmg += 700 * pr.Bonus
						end
						if type(pr.Damage) == "number" and type(pr.Bonus) ~= "number" and pr.Damage > 0 then
							if pr.Damage <= 0.65 then
								inferredDmg += 700 * pr.Damage
							else
								inferredDmg += math.min(pr.Damage * 8.0, 260)
							end
						end
						if type(pr.MaxBonus) == "number" and pr.MaxBonus > 0 and pr.MaxBonus <= 1 then
							inferredDmg += 450 * pr.MaxBonus
						end
						if type(pr.MaxDamage) == "number" and pr.MaxDamage > 0 and pr.MaxDamage <= 1 then
							inferredDmg += 450 * pr.MaxDamage
						end
						if type(pr.DamageTaken) == "number" and pr.DamageTaken > 0 then
							inferredDmg += 650 * pr.DamageTaken
						end
						if type(pr.DamageFactor) == "number" and pr.DamageFactor < 1 then
							hasDmgPenalty = true
							inferredDmg -= 3000 * (1 - pr.DamageFactor)
						end
					end
					if type(def.Agent) == "string" and def.Agent ~= "" then
						if curAgent and def.Agent == curAgent then
							local isDmgOrHaste = (not hasDmgPenalty) and (((knownRank or inferredDmg) > 50))
							agentMatchBonus = isDmgOrHaste and 35 or 0
						else
							wrongAgentPenalty = -2000
						end
					end
				end

				if knownRank ~= nil then
					combatScore += knownRank + agentMatchBonus + wrongAgentPenalty
				else
					-- Unknown / future card: check Stats & Description dynamically for pure damage vs non-damage
					local descLow = string.lower(tostring((def and def.Description) or ""))
					local mentionsDmg = (string.find(descLow, "damage", 1, true) ~= nil)
						or (string.find(descLow, "black flash", 1, true) ~= nil)
						or (string.find(descLow, "cleave", 1, true) ~= nil)
						or (string.find(descLow, "burn", 1, true) ~= nil)
					local isSelfHealOrDefOnly = (not mentionsDmg or string.find(descLow, "damage taken", 1, true) ~= nil)
						and (
							string.find(descLow, "heal", 1, true) ~= nil
							or string.find(descLow, "max health", 1, true) ~= nil
							or string.find(descLow, "less damage", 1, true) ~= nil
							or string.find(descLow, "speed", 1, true) ~= nil
						)
					if inferredDmg ~= 0 then
						combatScore += inferredDmg
					elseif mentionsDmg and not isSelfHealOrDefOnly then
						combatScore += 220
					else
						combatScore -= 260
					end
					combatScore += agentMatchBonus + wrongAgentPenalty
				end

				if (entry.stacks or 1) > 1 and combatScore > 0 then
					combatScore += 18
				end

				-- Pure Damage wins; gems & fresh only break near-equal ties (never flip Damage vs Non-Damage!)
				local totalScore = combatScore
				if needsGems then
					totalScore += gemPayout * 0.25 + (freshLookup[idx] and 0.4 or 0.1)
				end

				if totalScore > bestScore then
					bestScore = totalScore
					bestIndex = idx
					bestCardId = cardId
					bestNeedsGems = needsGems
					bestGems = needsGems and gemPayout or 0
				end
				if combatScore > bestCombatScore then
					bestCombatScore = combatScore
				end
			end
		end

		-- Strictly prioritize Damage & DPS; ONLY heal when low HP and literally ZERO positive Damage/DPS/Haste cards exist
		if hpRatio <= 0.16 and bestCombatScore <= 0 then
			return 0, "Reverse Cursed Technique (Heal)", false, 0
		end

		return bestIndex, bestCardId, bestNeedsGems, bestGems
	end

	local function dispatchAugmentOfferPick(offer: any, forceNow: boolean?)
		if type(offer) ~= "table" or type(offer.cards) ~= "table" or #offer.cards < 1 then
			return
		end
		currentOffer = offer
		if not config.AutoPickAugment and not forceNow then
			return
		end
		local rev = tostring(offer.revision or 0)
		local offerId = offer.offerId
		local key = tostring(offerId) .. ":" .. tostring(offer.pickNumber or 1) .. ":" .. rev
		if not forceNow and key == lastAugmentPickKey then
			return
		end
		lastAugmentPickKey = key

		local function trySendPick(isRetry: boolean): (boolean, boolean)
			if not running or (not forceNow and not config.AutoPickAugment) then
				return false, false
			end
			if currentOffer == nil or currentOffer.offerId ~= offerId or tostring(currentOffer.revision or 0) ~= rev then
				return false, false
			end

			local chosenIndex, chosenLabel, needsGems, gemAmt = scoreAugmentOffer(offer)
			local st = readRunUiState()
			if not forceNow and type(st) == "table" and st.augmentOffer ~= nil and st.augmentOffer ~= false then
				if st.augmentPending and st.augmentPending ~= false and not isRetry then
					return false, true
				end
			end

			local sent = false
			-- Try Store handler only if ready & unhidden; otherwise bypass reveal animation and send AugmentPick directly with 0ms delay
			if not forceNow and type(st) == "table" and type(st.sendAugmentPick) == "function" and type(st.augmentOffer) == "table" and st.augmentOffer.offerId == offerId and st.augmentOfferHidden ~= true then
				local uiIdx = (chosenIndex == 0) and (#offer.cards + 1) or chosenIndex
				pcall(st.sendAugmentPick, uiIdx)
				local stAfter = readRunUiState()
				if type(stAfter) == "table" and stAfter.augmentPending and stAfter.augmentPending ~= false then
					sent = true
				end
			end

			if not sent then
				local net = GameBridge:GetNetwork("PVERun", true, 0.4)
				if not (net and net.AugmentPick and type(net.AugmentPick.send) == "function") then
					return false, false
				end
				sent = pcall(function()
					net.AugmentPick.send({
						offerId = offerId,
						index = chosenIndex,
					})
				end)
			end

			if sent then
				if chosenIndex > 0 then
					sessionPickedAugments[chosenLabel] = true
				end
				local suffix = needsGems and string.format(" (+%d Gem)", gemAmt) or " (Max DMG)"
				lastPickSummary = chosenLabel .. suffix
				if not isRetry and notifyCb then
					notifyCb("Auto Augment", "Picked " .. lastPickSummary, Color3.fromRGB(52, 211, 153), 2.5)
				end
				return true, false
			end
			return false, false
		end

		if forceNow then
			trySendPick(false)
			return
		end

		task.spawn(function()
			local sent, pendingAlready = trySendPick(false)
			if sent or pendingAlready then
				task.delay(0.10, function()
					if not running or not config.AutoPickAugment then
						return
					end
					if currentOffer and currentOffer.offerId == offerId and tostring(currentOffer.revision or 0) == rev then
						trySendPick(true)
					end
				end)
			else
				if lastAugmentPickKey == key then
					lastAugmentPickKey = ""
				end
			end
		end)
	end

	local function myDecisionChoice(dec: any): string?
		if type(dec) ~= "table" or type(dec.choices) ~= "table" or not LocalPlayer then
			return nil
		end
		for _, c in ipairs(dec.choices) do
			if type(c) == "table" and c.userId == LocalPlayer.UserId then
				return tostring(c.choice or "")
			end
		end
		return nil
	end

	local function isRunEnded(): boolean
		if currentRunSummary ~= nil or currentRunDecision ~= nil then
			return true
		end
		if type(currentRunSnap) == "table" then
			local lc = currentRunSnap.lifecycle
			return lc == "Completed" or lc == "Failed"
		end
		return false
	end

	local function getSummaryMenuStatus(): (boolean, boolean, string)
		local pGui = LocalPlayer and LocalPlayer:FindFirstChildOfClass("PlayerGui")
		local pveGui = pGui and pGui:FindFirstChild("PVERun")
		if pveGui and pveGui:IsA("ScreenGui") and pveGui.Enabled then
			local summaryFrame = pveGui:FindFirstChild("Summary", true)
			if summaryFrame then
				local decisionContainer = summaryFrame:FindFirstChild("Decision", true) or summaryFrame
				local barInst = decisionContainer:FindFirstChild("Bar", true)
				local replayInst = decisionContainer:FindFirstChild("Replay", true) or summaryFrame:FindFirstChild("Replay", true)
				if replayInst then
					local uiVisible = true
					local cur: Instance? = replayInst
					while cur and cur ~= pveGui do
						if cur:IsA("GuiObject") and not cur.Visible then
							uiVisible = false
							break
						end
						cur = cur.Parent
					end
					if uiVisible then
						local barAlpha = 0
						if barInst and barInst:IsA("CanvasGroup") then
							barAlpha = barInst.GroupTransparency
						end
						local sized = (not replayInst:IsA("GuiObject")) or (replayInst.AbsoluteSize.X > 10 and replayInst.AbsoluteSize.Y > 10)
						if sized and barAlpha <= 0.65 then
							return true, true, "SummaryUI"
						end
						return true, false, "FadingIn"
					end
				end
				return true, false, "SummaryMounted"
			end
		end
		local uiSt = readRunUiState()
		if type(uiSt) == "table" and uiSt.summary ~= nil and uiSt.summary ~= false then
			return true, false, "StoreSummaryOpen"
		end
		return false, false, "WaitingSummary"
	end

	local function tryAutoReplay(_triggerTag: string?)
		if not running or not config.AutoReplay then
			return
		end
		if myDecisionChoice(currentRunDecision) == "Replay" then
			replayWaitState = "Voted"
			return
		end
		if not isRunEnded() then
			return
		end
		if runEndedAt == 0 then
			runEndedAt = os.clock()
		end
		local runKey = tostring(currentRunId or "run")
		if lastReplayKey == runKey and replayWaitState ~= "Idle" then
			return
		end
		lastReplayKey = runKey
		replayWaitState = "WaitingSummary"
		replayWaitSeq += 1
		local mySeq = replayWaitSeq

		task.spawn(function()
			local summaryMountedAt = 0
			while running and config.AutoReplay and mySeq == replayWaitSeq do
				if not isRunEnded() then
					replayWaitState = "Idle"
					return
				end
				if myDecisionChoice(currentRunDecision) == "Replay" then
					replayWaitState = "Voted"
					return
				end

				local mounted, btnReady, reason = getSummaryMenuStatus()
				if mounted and summaryMountedAt == 0 then
					summaryMountedAt = os.clock()
				end

				local serverNow = 0
				pcall(function()
					serverNow = Workspace:GetServerTimeNow()
				end)
				local decEndsAt = type(currentRunDecision) == "table" and tonumber(currentRunDecision.endsAt) or nil
				local deadlineNear = (decEndsAt ~= nil and serverNow > 0 and (decEndsAt - serverNow) <= 2.5)
				local elapsedTotal = os.clock() - runEndedAt
				local fadeFallback = (summaryMountedAt > 0 and (os.clock() - summaryMountedAt) >= 2.2)
				local hardTimeoutFallback = (elapsedTotal >= 12.0)
				local hasDecisionPacket = (currentRunDecision ~= nil)

				if (btnReady and (hasDecisionPacket or elapsedTotal >= 1.2))
					or (fadeFallback and hasDecisionPacket)
					or deadlineNear
					or hardTimeoutFallback
				then
					if btnReady then
						task.wait(0.35)
					end
					if not running or not config.AutoReplay or mySeq ~= replayWaitSeq then
						return
					end
					if not isRunEnded() then
						replayWaitState = "Idle"
						return
					end
					if myDecisionChoice(currentRunDecision) == "Replay" then
						replayWaitState = "Voted"
						return
					end
					local ok, msg = RunMod:VoteReplay(false)
					if ok then
						replayWaitState = "Voted"
						if notifyCb then
							local outcomeStr = (currentRunSummary and tostring(currentRunSummary.outcome or "Ended"))
								or (currentRunDecision and tostring(currentRunDecision.outcome or "Ended"))
								or (currentRunSnap and tostring(currentRunSnap.lifecycle or "Ended"))
								or "Run Ended"
							notifyCb(
								"Auto Replay (" .. outcomeStr .. ")",
								msg .. (btnReady and " [Summary Menu]" or (" [" .. reason .. "]")),
								Color3.fromRGB(52, 211, 153),
								2.5
							)
						end
						return
					end
				end

				task.wait(0.2)
			end
		end)
	end

	local function syncFromUiStore()
		if not running or GameBridge:IsUiBuildMode() then
			return
		end
		local st = readRunUiState()
		if type(st) ~= "table" then
			return
		end
		if type(st.snapshot) == "table" then
			if st.snapshot.runId ~= nil and st.snapshot.runId ~= currentRunId then
				currentRunId = st.snapshot.runId
				currentOffer = nil
				currentRunSummary = nil
				currentRunDecision = nil
				lastReplayKey = ""
				lastAugmentPickKey = ""
				lastWaveBannerPhase = ""
				lastWaveBannerWave = 0
				runEndedAt = 0
				replayWaitState = "Idle"
				replayWaitSeq += 1
				table.clear(sessionPickedAugments)
			end
			if currentRunSnap == nil then
				currentRunSnap = st.snapshot
			end
		end
		if type(st.augmentHeld) == "table" and LocalPlayer then
			local myHeld = st.augmentHeld[LocalPlayer.UserId]
			if type(myHeld) == "table" then
				for _, item in ipairs(myHeld) do
					if type(item) == "table" and type(item.id) == "string" then
						sessionPickedAugments[item.id] = true
					end
				end
			end
		end
		if type(st.summary) == "table" and currentRunSummary == nil then
			currentRunSummary = st.summary
		end
		if type(st.decision) == "table" and currentRunDecision == nil then
			currentRunDecision = st.decision
			if config.AutoReplay then
				tryAutoReplay("store_dec")
			end
		end
		if config.AutoIntroSkip and LocalPlayer then
			local pgui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
			local introGui = pgui and pgui:FindFirstChild("IntroSkip")
			if introGui and introGui:IsA("ScreenGui") and introGui.Enabled and (os.clock() - lastIntroVoteAt >= 2.0) then
				RunMod:VoteIntroSkip(true)
			end
		end
		if type(st.augmentOffer) == "table" and type(st.augmentOffer.cards) == "table" and #st.augmentOffer.cards > 0 then
			dispatchAugmentOfferPick(st.augmentOffer, false)
		elseif st.augmentOffer == false and currentOffer ~= nil then
			currentOffer = nil
		end
	end

	local function bindListeners()
		if runListenersBound or GameBridge:IsUiBuildMode() then
			return
		end
		local pveRun = GameBridge:GetNetwork("PVERun", true, 1.0)
		if type(pveRun) ~= "table" then
			return
		end
		runListenersBound = true
		syncFromUiStore()
		pcall(function()
			if pveRun.Snapshot and type(pveRun.Snapshot.listen) == "function" then
				pveRun.Snapshot.listen(function(snap)
					if running and type(snap) == "table" then
						local prevSnap = currentRunSnap
						local prevLc = type(prevSnap) == "table" and tostring(prevSnap.lifecycle or "") or ""
						local lc = tostring(snap.lifecycle or "")
						local wasEnded = (prevLc == "Completed" or prevLc == "Failed")
							or (currentRunSummary ~= nil or currentRunDecision ~= nil)
						local restartedInPlace = wasEnded and (lc == "WaitingForRoster" or lc == "Intermission" or lc == "WaveActive" or lc == "BossActive")
						if (snap.runId ~= nil and snap.runId ~= currentRunId) or restartedInPlace then
							currentRunId = snap.runId or currentRunId
							currentOffer = nil
							currentRunSummary = nil
							currentRunDecision = nil
							lastReplayKey = ""
							lastAugmentPickKey = ""
							lastWaveBannerPhase = ""
							lastWaveBannerWave = 0
							runEndedAt = 0
							replayWaitState = "Idle"
							replayWaitSeq += 1
							table.clear(sessionPickedAugments)
						end
						if lc == "Completed" or lc == "Failed" or lc == "Returning" or lc == "Closed" or lc == "WaitingForRoster" then
							lastWaveBannerPhase = ""
							lastWaveBannerWave = 0
						elseif lc == "Intermission" and prevLc ~= "Intermission" then
							lastWaveBannerPhase = ""
							lastWaveBannerWave = 0
						elseif lc == "WaveActive" and lastWaveBannerWave > 0 and (tonumber(snap.waveIndex) or 0) > lastWaveBannerWave then
							lastWaveBannerPhase = ""
							lastWaveBannerWave = 0
						end
						currentRunSnap = snap
						if lc == "Completed" or lc == "Failed" then
							if runEndedAt == 0 then
								runEndedAt = os.clock()
							end
							if config.AutoReplay then
								tryAutoReplay("snap_" .. lc)
							end
						end
					end
				end)
			end
			if pveRun.WaveBanner and type(pveRun.WaveBanner.listen) == "function" then
				pveRun.WaveBanner.listen(function(pkt)
					if running and type(pkt) == "table" then
						lastWaveBannerPhase = tostring(pkt.phase or "")
						lastWaveBannerWave = tonumber(pkt.waveIndex) or 0
					end
				end)
			end
			if pveRun.DecisionState and type(pveRun.DecisionState.listen) == "function" then
				pveRun.DecisionState.listen(function(dec)
					if running and type(dec) == "table" then
						currentRunDecision = dec
						if runEndedAt == 0 then
							runEndedAt = os.clock()
						end
						if config.AutoReplay then
							tryAutoReplay("dec_" .. tostring(dec.revision or 0))
						end
					end
				end)
			end
			if pveRun.RunSummary and type(pveRun.RunSummary.listen) == "function" then
				pveRun.RunSummary.listen(function(sum)
					if running and type(sum) == "table" then
						currentRunSummary = sum
						if runEndedAt == 0 then
							runEndedAt = os.clock()
						end
						if config.AutoReplay then
							tryAutoReplay("summary_" .. tostring(sum.outcome or "end"))
						end
					end
				end)
			end
			if pveRun.Outcome and type(pveRun.Outcome.listen) == "function" then
				pveRun.Outcome.listen(function(pkt)
					if running and type(pkt) == "table" then
						if runEndedAt == 0 then
							runEndedAt = os.clock()
						end
						if config.AutoReplay then
							tryAutoReplay("outcome_" .. tostring(pkt.result or "end"))
						end
					end
				end)
			end
			if pveRun.IntroSkipState and type(pveRun.IntroSkipState.listen) == "function" then
				pveRun.IntroSkipState.listen(function(st)
					if not running or type(st) ~= "table" then
						return
					end
					if config.AutoIntroSkip and st.open == true and (os.clock() - lastIntroVoteAt >= 3.0) then
						RunMod:VoteIntroSkip(true)
					end
				end)
			end
			if pveRun.AugmentOffer and type(pveRun.AugmentOffer.listen) == "function" then
				pveRun.AugmentOffer.listen(function(offer)
					if running and type(offer) == "table" then
						dispatchAugmentOfferPick(offer, false)
					end
				end)
			end
			if pveRun.AugmentRerolled and type(pveRun.AugmentRerolled.listen) == "function" then
				pveRun.AugmentRerolled.listen(function(rerolled)
					if running and type(rerolled) == "table" then
						local baseOffer = type(currentOffer) == "table" and table.clone(currentOffer) or {}
						if rerolled.offerId == nil or baseOffer.offerId == nil or rerolled.offerId == baseOffer.offerId then
							baseOffer.offerId = rerolled.offerId or baseOffer.offerId
							baseOffer.tier = rerolled.tier or baseOffer.tier
							baseOffer.cards = rerolled.cards or baseOffer.cards
							baseOffer.fresh = rerolled.fresh
							baseOffer.revision = (baseOffer.revision or 0) + 1
							dispatchAugmentOfferPick(baseOffer, false)
						end
					end
				end)
			end
			if pveRun.AugmentState and type(pveRun.AugmentState.listen) == "function" then
				pveRun.AugmentState.listen(function(pkt)
					if running and type(pkt) == "table" and LocalPlayer and pkt.userId == LocalPlayer.UserId then
						if type(pkt.held) == "table" then
							for _, item in ipairs(pkt.held) do
								if type(item) == "table" and type(item.id) == "string" then
									sessionPickedAugments[item.id] = true
								end
							end
						end
						currentOffer = nil
					end
				end)
			end
			if pveRun.AugmentHealed and type(pveRun.AugmentHealed.listen) == "function" then
				pveRun.AugmentHealed.listen(function(pkt)
					if running and type(pkt) == "table" and currentOffer and pkt.offerId == currentOffer.offerId then
						currentOffer = nil
					end
				end)
			end
			if pveRun.AugmentRejected and type(pveRun.AugmentRejected.listen) == "function" then
				pveRun.AugmentRejected.listen(function(pkt)
					if running and type(pkt) == "table" and currentOffer and pkt.offerId == currentOffer.offerId then
						if pkt.code == "NoOffer" or pkt.code == "StaleOffer" or pkt.code == "Expired" then
							currentOffer = nil
						else
							-- Transient reject (e.g. RateLimited / Purchasing): clear lock and re-pick immediately
							local retryOffer = currentOffer
							lastAugmentPickKey = ""
							task.delay(0.08, function()
								if running and config.AutoPickAugment and currentOffer == retryOffer then
									dispatchAugmentOfferPick(retryOffer, false)
								end
							end)
						end
					end
				end)
			end
			if pveRun.EnterSpectate and type(pveRun.EnterSpectate.listen) == "function" then
				pveRun.EnterSpectate.listen(function(spec)
					if not running or type(spec) ~= "table" then
						return
					end
					if config.AutoRevive and spec.freeRevive == true and (os.clock() - lastSelfReviveAt >= 2.0) then
						task.delay(0.2, function()
							if running and config.AutoRevive then
								RunMod:RequestSelfRevive(true)
							end
						end)
					end
				end)
			end
		end)
	end

	function RunMod:SetNotifyCallback(cb)
		notifyCb = cb
	end

	function RunMod:BindListeners()
		bindListeners()
	end

	function RunMod:SetAutoIntroSkip(b: boolean)
		config.AutoIntroSkip = b == true
		if config.AutoIntroSkip and LocalPlayer then
			local pgui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
			local introGui = pgui and pgui:FindFirstChild("IntroSkip")
			if introGui and introGui:IsA("ScreenGui") and introGui.Enabled and (os.clock() - lastIntroVoteAt >= 2.0) then
				RunMod:VoteIntroSkip(true)
			end
		end
	end

	function RunMod:SetAutoPickAugment(b: boolean)
		config.AutoPickAugment = b == true
		if config.AutoPickAugment then
			syncFromUiStore()
			if currentOffer then
				dispatchAugmentOfferPick(currentOffer, false)
			end
		end
	end

	function RunMod:SetAutoReplay(b: boolean)
		config.AutoReplay = b == true
		if config.AutoReplay then
			if isRunEnded() then
				tryAutoReplay("toggle_on")
			end
		else
			replayWaitSeq += 1
			if replayWaitState == "WaitingSummary" then
				replayWaitState = "Idle"
			end
		end
	end

	function RunMod:SetAutoRevive(b: boolean)
		config.AutoRevive = b == true
	end

	function RunMod:GetCurrentPlace(): string
		local modes = GameBridge:GetSharedData("Modes")
		if type(modes) == "table" and type(modes.CurrentPlace) == "function" then
			local ok, place = pcall(modes.CurrentPlace)
			if ok and type(place) == "string" and place ~= "" then
				return place
			end
		end
		return "Unknown"
	end

	function RunMod:VoteIntroSkip(silent: boolean?): (boolean, string)
		local pveRun = GameBridge:GetNetwork("PVERun")
		if type(pveRun) ~= "table" or not pveRun.IntroSkipVote or type(pveRun.IntroSkipVote.send) ~= "function" then
			return false, "PVERun IntroSkipVote unavailable"
		end
		lastIntroVoteAt = os.clock()
		local ok, err = pcall(pveRun.IntroSkipVote.send)
		if ok and not silent and notifyCb then
			notifyCb("PVE Run", "Sent Intro Skip vote", Color3.fromRGB(52, 211, 153), 2)
		end
		return ok, ok and "Voted to skip intro" or tostring(err)
	end

	function RunMod:RequestSelfRevive(silent: boolean?): (boolean, string)
		local pveRun = GameBridge:GetNetwork("PVERun")
		if type(pveRun) ~= "table" or not pveRun.RequestSelfRevive or type(pveRun.RequestSelfRevive.send) ~= "function" then
			return false, "PVERun RequestSelfRevive unavailable"
		end
		lastSelfReviveAt = os.clock()
		local ok, err = pcall(pveRun.RequestSelfRevive.send)
		if ok and not silent and notifyCb then
			notifyCb("PVE Run", "Requested Self Revive", Color3.fromRGB(52, 211, 153), 2)
		end
		return ok, ok and "Sent Self Revive request" or tostring(err)
	end

	function RunMod:VoteReplay(silent: boolean?): (boolean, string)
		local pveRun = GameBridge:GetNetwork("PVERun")
		if type(pveRun) ~= "table" or not pveRun.RunDecision or type(pveRun.RunDecision.send) ~= "function" then
			return false, "PVERun RunDecision unavailable"
		end
		local ok, err = pcall(function()
			pveRun.RunDecision.send({ choice = "Replay" })
		end)
		if ok and not silent and notifyCb then
			notifyCb("PVE Replay", "Voted Replay for current run", Color3.fromRGB(52, 211, 153), 2)
		end
		return ok, ok and "Voted Replay" or tostring(err)
	end

	function RunMod:ForcePickBestAugment(): (boolean, string)
		local offer = currentOffer
		if not offer then
			local st = readRunUiState()
			if type(st) == "table" and type(st.augmentOffer) == "table" then
				offer = st.augmentOffer
			end
		end
		if type(offer) ~= "table" or type(offer.cards) ~= "table" or #offer.cards == 0 then
			return false, "No active Augment Offer right now"
		end
		dispatchAugmentOfferPick(offer, true)
		local _, lbl = scoreAugmentOffer(offer)
		return true, "Picking " .. lbl
	end

	function RunMod:ReturnToPVELobby(): (boolean, string)
		local pveRun = GameBridge:GetNetwork("PVERun")
		if type(pveRun) ~= "table" then
			return false, "PVERun network unavailable"
		end
		if currentRunDecision and pveRun.RunDecision and type(pveRun.RunDecision.send) == "function" then
			pcall(function()
				pveRun.RunDecision.send({ choice = "Return" })
			end)
		end
		if pveRun.RequestReturnHub and type(pveRun.RequestReturnHub.send) == "function" then
			local ok, err = pcall(pveRun.RequestReturnHub.send)
			return ok, ok and "Requested return to PVE Lobby" or tostring(err)
		end
		return false, "RequestReturnHub packet unavailable"
	end

	function RunMod:GetRunSnapshot(): any
		return currentRunSnap
	end

	function RunMod:GetRunDecision(): any
		return currentRunDecision
	end

	function RunMod:IsBossWave(): boolean
		if type(currentRunSnap) == "table" then
			local lc = tostring(currentRunSnap.lifecycle or "")
			if lc == "BossActive" then
				return true
			end
			if lc == "Intermission" or lc == "Completed" or lc == "Failed" or lc == "Returning" or lc == "Closed" or lc == "WaitingForRoster" then
				return false
			end
			local waveIdx = tonumber(currentRunSnap.waveIndex) or 0
			local waveTot = tonumber(currentRunSnap.waveTotal) or 0
			if waveTot > 0 and waveIdx >= waveTot and lc == "WaveActive" then
				return true
			end
			if lastWaveBannerPhase == "Boss" and (lastWaveBannerWave == 0 or waveIdx <= lastWaveBannerWave) then
				return true
			end
			return false
		end
		return lastWaveBannerPhase == "Boss"
	end

	function RunMod:IsSummaryMenuReady(): boolean
		local _, btnReady = getSummaryMenuStatus()
		return btnReady
	end

	function RunMod:GetStatusText(): string
		local placeStr = self:GetCurrentPlace()
		local runStr = "Waiting for Run"
		if type(currentRunSnap) == "table" then
			runStr = string.format(
				"%s | Wave %d/%d (%s)%s",
				tostring(currentRunSnap.lifecycle or "?"),
				tonumber(currentRunSnap.waveIndex) or 0,
				tonumber(currentRunSnap.waveTotal) or 0,
				tostring(currentRunSnap.difficultyId or "?"),
				self:IsBossWave() and " [BOSS]" or ""
			)
		end
		local _, sumReady, sumReason = getSummaryMenuStatus()
		local decStr = currentRunDecision and tostring(currentRunDecision.outcome or "Open") or "None"
		local sumUiStr = isRunEnded() and (sumReady and "Menu Ready" or sumReason) or "In Run"
		local offerStr = (type(currentOffer) == "table" and type(currentOffer.cards) == "table") and (tostring(#currentOffer.cards) .. " cards open") or "None"
		return string.format(
			"Place: %s | Run: %s\nDecision: %s (%s) | Offer: %s | Last Pick: %s\nAuto Replay: %s (%s) | Auto Card (Strict DMG Only): %s | Skip: %s | Revive: %s",
			placeStr,
			runStr,
			decStr,
			sumUiStr,
			offerStr,
			lastPickSummary,
			config.AutoReplay and "ON" or "OFF",
			replayWaitState,
			config.AutoPickAugment and "ON" or "OFF",
			config.AutoIntroSkip and "ON" or "OFF",
			config.AutoRevive and "ON" or "OFF"
		)
	end

	task.spawn(function()
		while running do
			task.wait(0.45)
			if not running then
				break
			end
			if not GameBridge:IsUiBuildMode() then
				bindListeners()
				syncFromUiStore()
			end
		end
	end)

	function RunMod:Destroy()
		running = false
	end

	return RunMod
end)()

-- === MODULE: PVECombatModule ===
local PVECombat = (function()
	local CollectionService = game:GetService("CollectionService")
	local Lighting = game:GetService("Lighting")
	local Players = game:GetService("Players")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local RunService = game:GetService("RunService")
	local Workspace = game:GetService("Workspace")

	local LocalPlayer = Players.LocalPlayer
	local CombatMod = {}
	local CAM_LOCK_BIND = "ZeroSnowPVE_AntiCamLock"
	local notifyCb: ((string, string, Color3?, number?) -> ())? = nil

	local FARM_DISTANCE = 4.6
	local FARM_HEIGHT = 0
	local LOW_HP_RETREAT_PCT = 26
	local LOW_HP_RESUME_PCT = 58
	local LOW_HP_HOVER_HEIGHT = 38
	local AIR_EVADE_HEIGHT = 34
	local EVADE_SIDE_OFFSET = 28
	local GOJO_LOW_HP_RETREAT_PCT = 35
	local GOJO_LOW_HP_RESUME_PCT = 68
	local GOJO_LOW_HP_HEIGHT = 58
	local GOJO_EVADE_HEIGHT = 54
	local GOJO_PURPLE_EVADE_HEIGHT = 60
	local GOJO_RED_EVADE_HEIGHT = 86
	local CHRISTMAS_LOW_HP_RETREAT_PCT = 36
	local CHRISTMAS_LOW_HP_RESUME_PCT = 68
	local CHRISTMAS_LOW_HP_HEIGHT = 50
	local CHRISTMAS_EVADE_HEIGHT = 44
	local CHRISTMAS_CHAIN_BREAK_DIST = 68
	local STUN_EVADE_SEC = 0.16
	local HEAVY_STUN_EVADE_SEC = 0.38
	local SKILL_CAST_THROTTLE = 0.015
	local SKILL_TO_M1_GAP = 0
	local SLOT_FAIL_BACKOFF_SEC = 0.18
	local DOMAIN_SAFE_DIST = 158

	local DOMAIN_SKILL_PATTERNS = {
		"unlimitedvoid",
		"malevolentshrine",
		"newshrine",
		"benevolentshrine",
		"sukuna_bossshrine",
		"sukunabossshrine",
		"daburadomain",
		"jogodomain",
		"deadlysentencing",
		"authenticmutuallove",
		"chimerashadowgarden",
		"chimeragarden",
		"yujidomain",
		"seniordomain",
		"hakaridomain",
		"idledeathgamble",
		"coffin",
		"selfembodiment",
		"horizon",
	}

	local DEFAULT_NPC_CONST = {
		Tag = "RegisteredNPC",
		HealthAttribute = "NPCHealth",
		MaxHealthAttribute = "NPCMaxHealth",
		BossTitleAttribute = "NPCBossTitle",
		BurrowedAttribute = "NPCBurrowed",
		StunnedAttribute = "NPCStunned",
	}

	local FALLBACK_STATES = {
		MicroStun = "mStun",
		Stun = "st",
		HardStun = "hSt",
		TrueStun = "tSt",
		AirStun = "aStun",
		Ragdoll = "rag",
		Frozen = "frz",
		Attack = "atk",
		M1Cripple = "m1c",
		Cast = "cst",
		Hold = "hld",
		HyperArmor = "hper",
		NoRagdoll = "nrag",
		Counter = "ctr",
		Reflecting = "rfl",
		TrueIFrame = "tFr",
		Godmode = "god.",
		Dead = "dead",
	}

	local cfg = {
		AutoFarm = false,
		AutoAwaken = false,
		CCLockMode = false,
		PhaseBlinkMode = false,
	}

	local rt = {
		destroyed = false,
		listenersBound = false,
		hbConn = nil :: RBXScriptConnection?,
		stepConn = nil :: RBXScriptConnection?,
		charConn = nil :: RBXScriptConnection?,
		camLockBound = false,
		camAimBound = false,
		chModRef = nil :: any,
		origSetMouseLock = nil :: any,
		origTargetLockOn = nil :: any,
		lastLoopAt = 0,
		lastSkillAt = 0,
		lastSkillTryAt = 0,
		nextNormalSkillAt = 0,
		lastM1SendAt = 0,
		lastAwakenTryAt = 0,
		lastDropTryAt = 0,
		m1Active = false,
		m1ComboStartAt = 0,
		blockingActive = false,
		lastBlockSendAt = 0,
		autoBlockUntil = 0,
		blockHoldStartAt = 0,
		blockCooldownUntil = 0,
		autoBlockLookPos = nil :: Vector3?,
		autoBlockReason = "",
		inLowHpRetreat = false,
		inAirWeave = false,
		airWeaveUntil = 0,
		airWeaveCooldownUntil = 0,
		prevPlayerHp = 0,
		stunEvadeUntil = 0,
		lastStunAt = 0,
		phaseBlinkNextSwitchAt = 0,
		phaseBlinkOut = false,
		manualEvadeUntil = 0,
		lastHoverActive = false,
		skillSlotCursor = 1,
		slotFailUntil = {} :: { [any]: number },
		serverFailedAt = {} :: { [string]: number },
		recentRecastEligible = {} :: { [string]: number },
		groundSnapAt = 0,
		gearBackoffUntil = 0,
		hasReadyGear = false,
		flankSign = 1,
		lastFlankSwitchAt = 0,
		skillCommitUntil = 0,
		skillCommitMinAt = 0,
		skillCommitTarget = nil :: Model?,
		skillCommitStartHp = 0,
		skillCommitSkill = "",
		skillCommitIgnoreEarlyHp = false,
		skillCommitIsRanged = false,
		skillCommitAimMode = "None",
		skillCommitRange = 24,
		skillCommitKeepGrounded = false,
		skillCommitAnimNames = {} :: { [string]: boolean },
		animIdToNameMap = nil :: { [string]: string }?,
		targetDownModel = nil :: Model?,
		targetWasRagdolled = false,
		targetRagdollAt = 0,
		targetGetUpIFrameUntil = 0,
		targetHoldReason = "",
		targetHoldSkills = false,
		targetHoldAllAttacks = false,
		targetRagdollOrDown = false,
		targetGetUpIFrame = false,
		blackFlashMeter = 0,
		energyEmpowered = false,
		empoweredUntil = 0,
		lastEnergyToggleAt = 0,
		pendingCeSyncUntil = 0,
		pendingCeExpected = nil :: boolean?,
		hudEnergyToggled = nil :: boolean?,
		pendingVariantSlot = 0,
		pendingVariantSkill = "",
		pendingVariantEnergy = nil :: boolean?,
		pendingVariantUntil = 0,
		ownIncompleteShrineStartAt = 0,
		ownIncompleteShrineUntil = 0,
		ownIncompleteShrineOrigin = nil :: Vector3?,
		chantingActive = false,
		chantStartedAt = 0,
		lastChantReleaseAt = 0,
		chargeTargetHoldSec = 0.30,
		chargeAbilityName = "",
		nailVolleyCastAt = 0,
		lastMaxBlueCastAt = 0,
		lastRetrialTryAt = 0,
		lastAwakenOverrideAt = 0,
		tempCamLockActive = false,
		hudStoreRef = nil :: any,
		hotbarStoreRef = nil :: any,
		activeTargetModel = nil :: Model?,
		activeTargetObj = nil :: any,
		activeTargetHp = 0,
		activeGroundY = 0,
		autoFarmChangedCb = nil :: ((boolean) -> ())?,
		skillTreeDataRef = nil :: any,
		augmentQueryRef = nil :: any,
		chargeStartedAt = 0,
		chargeObj = nil :: any,
		awakeningPct = 0,
		awakeningActive = false,
		activeStates = {} :: { [string]: number },
		lastStunLabel = "",
		lastGroundY = nil :: number?,
		stableFloorY = nil :: number?,
		arenaCenter = nil :: Vector3?,
		lastAnchorPos = nil :: Vector3?,
		bossClimbBreakUntil = 0,
		lastCollideSweepAt = 0,
		lastDomainTryAt = 0,
		lastSimpleDomAt = 0,
		lastFxScanAt = 0,
		domainClashActive = false,
		domainClashEndAt = 0,
		activeMapKind = "Standard",
		domainStatusLabel = "Clear",
		cachedGojoHazard = nil :: any,
		gojoHoldOffUntil = 0,
		purpleBurstDoneUntil = 0,
		wasUsingPurpleCover = false,
		gojoMineZones = {} :: { Vector3 },
		cachedChristmasHazard = nil :: any,
		lastChristmasScanAt = 0,
		christmasRoomBox = nil :: any,
		christmasCeilingY = nil :: number?,
		christmasFrostZones = {} :: { Vector3 },
		christmasTelegraphs = {} :: { { pos: Vector3, radius: number } },
		lastChristmasVeilTpAt = 0,
		orbitAngle = 0,
		lastOrbitAt = 0,
		_domUtilRef = nil :: any,
		bossAliveNow = false,
		targetName = "None",
		targetHpText = "-",
		modeLabel = "Idle",
		allSkillsOnCD = false,
		readySkillsCount = 0,
		totalSkillsCount = 0,
		lastAction = "Ready",
		stateEnum = nil :: { [string]: string }?,
		npcConst = nil :: { [string]: any }?,
		stunLookup = nil :: { [string]: boolean }?,
	}

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.IgnoreWater = true

	local function resolveStateCodes(): { [string]: boolean }
		if rt.stunLookup then
			return rt.stunLookup
		end
		if not rt.stateEnum and not GameBridge:IsUiBuildMode() then
			local rsShared = ReplicatedStorage:FindFirstChild("Shared")
			local enumsFolder = rsShared and rsShared:FindFirstChild("Enums")
			local stateFolder = enumsFolder and enumsFolder:FindFirstChild("State")
			local seInst = stateFolder and stateFolder:FindFirstChild("StateEnum")
			if seInst then
				local se = GameBridge:SafeRequire(seInst, 0.25)
				if type(se) == "table" then
					rt.stateEnum = se
				end
			end
		end
		local src = rt.stateEnum or FALLBACK_STATES
		local map: { [string]: boolean } = {}
		for _, key in ipairs({ "MicroStun", "Stun", "HardStun", "TrueStun", "AirStun", "Ragdoll", "Frozen" }) do
			local code = src[key] or FALLBACK_STATES[key]
			if type(code) == "string" and code ~= "" then
				map[code] = true
			end
		end
		rt.stunLookup = map
		return map
	end

	local function getStateCode(key: string): string
		if rt.stateEnum and type(rt.stateEnum[key]) == "string" then
			return rt.stateEnum[key]
		end
		return FALLBACK_STATES[key] or key
	end

	local function resolveNpcConstants(): { [string]: any }
		if rt.npcConst then
			return rt.npcConst
		end
		if not GameBridge:IsUiBuildMode() then
			local ok, mod = pcall(function()
				return GameBridge:GetSharedData("NPC/Constants")
			end)
			if ok and type(mod) == "table" then
				rt.npcConst = mod
				return mod
			end
		end
		return DEFAULT_NPC_CONST
	end

	local function getCombatController(relPath: string): any
		local cached = GameBridge:GetCachedController(relPath, false)
		if cached ~= nil then
			return cached
		end
		if GameBridge:IsUiBuildMode() then
			return nil
		end
		return GameBridge:TryRequireControllerTimed(relPath, false, 0.25)
	end

	local function anyFeatureEnabled(): boolean
		return cfg.AutoFarm or cfg.AutoAwaken
	end

	local function isInLiveRunOrCombat(): boolean
		local rsShared = ReplicatedStorage:FindFirstChild("Shared")
		local utilFolder = rsShared and rsShared:FindFirstChild("Utility")
		local euInst = utilFolder and utilFolder:FindFirstChild("EnvironmentUtility")
		if euInst then
			local okEu, eu = pcall(GameBridge.SafeRequire, GameBridge, euInst, 0.2)
			if okEu and type(eu) == "table" and type(eu.IsPlaceName) == "function" then
				local okPve, inPve = pcall(eu.IsPlaceName, "PVEWorld")
				if okPve and inPve == true then
					return true
				end
				for _, nonPve in ipairs({ "Main", "PVELobby", "MatchmakingLobby", "RankedArena" }) do
					local okNon, isNon = pcall(eu.IsPlaceName, nonPve)
					if okNon and isNon == true then
						return false
					end
				end
			end
		end

		local snap = PVERun:GetRunSnapshot()
		local modes = GameBridge:GetSharedData("Modes")
		if type(modes) == "table" and type(modes.CurrentPlace) == "function" then
			local ok, place = pcall(modes.CurrentPlace)
			if ok and type(place) == "string" and place ~= "" then
				if place == "PVEWorld" then
					return true
				end
				if place == "PVELobby" or place == "MatchmakingLobby" or place == "RankedArena" then
					return false
				end
				if place == "Main" and game.PlaceId ~= 0 then
					return false
				end
			end
		end

		-- Studio / custom place fallback: only active when an actual PVE RunState snapshot exists
		return type(snap) == "table"
	end

	local function setM1State(enable: boolean, inAir: boolean?)
		if enable == false and not rt.m1Active then
			return
		end
		local now = os.clock()
		if enable and rt.m1Active and (now - rt.lastM1SendAt) < 0.45 then
			return
		end
		local inputsNet = GameBridge:GetNetwork("Inputs")
		if type(inputsNet) ~= "table" or type(inputsNet.Attack) ~= "table" or type(inputsNet.Attack.send) ~= "function" then
			return
		end
		pcall(function()
			if enable then
				inputsNet.Attack.send({
					enable = true,
					air = inAir == true and true or nil,
				})
				if not rt.m1Active then
					rt.m1ComboStartAt = now
				end
				rt.m1Active = true
				rt.lastM1SendAt = now
			else
				inputsNet.Attack.send({ enable = false })
				rt.m1Active = false
			end
		end)
	end

	local function setBlockState(enable: boolean)
		if enable == false and not rt.blockingActive then
			return
		end
		local now = os.clock()
		if enable and rt.blockingActive and (now - rt.lastBlockSendAt) < 0.25 then
			return
		end
		if enable and rt.m1Active then
			setM1State(false)
		end
		local inputsNet = GameBridge:GetNetwork("Inputs")
		if type(inputsNet) == "table" and type(inputsNet.Block) == "table" and type(inputsNet.Block.send) == "function" then
			pcall(inputsNet.Block.send, enable == true)
		end
		local bc = getCombatController("Posture/BlockController")
		if type(bc) == "table" then
			pcall(function()
				bc.Blocking = (enable == true)
				if not enable then
					bc.isBufferingBlock = false
				end
			end)
		end
		if enable and not rt.blockingActive then
			rt.blockHoldStartAt = now
		elseif not enable then
			rt.blockHoldStartAt = 0
		end
		rt.blockingActive = (enable == true)
		rt.lastBlockSendAt = now
	end

	local function destroyHoverStabilizer()
		local _, hrp, hum = GameBridge:GetCharacterParts()
		if hrp then
			local old = hrp:FindFirstChild("ZeroSnowCombatHoverBV")
			if old then
				old:Destroy()
			end
		end
		if hum and hum.PlatformStand and (not hrp or not hrp:FindFirstChild("ZeroSnowFlyBV")) then
			hum.PlatformStand = false
		end
		rt.lastHoverActive = false
	end

	local function ensureHoverStabilizer(hrp: BasePart)
		local bv = hrp:FindFirstChild("ZeroSnowCombatHoverBV") :: BodyVelocity?
		if not bv or not bv:IsA("BodyVelocity") then
			bv = Instance.new("BodyVelocity")
			bv.Name = "ZeroSnowCombatHoverBV"
			bv.MaxForce = Vector3.new(8e4, 1e6, 8e4)
			bv.P = 12500
			bv.Velocity = Vector3.zero
			bv.Parent = hrp
		else
			bv.Velocity = Vector3.zero
		end
		rt.lastHoverActive = true
	end

	local isProtectedCastFn: (() -> boolean)? = nil

	local function hasActiveState(stateKey: string): boolean
		local code = getStateCode(stateKey)
		if rt.activeStates[code] ~= nil or rt.activeStates[stateKey] ~= nil then
			return true
		end
		local sc = getCombatController("State/StateController")
		if sc and type(sc.GetState) == "function" then
			local ok, val = pcall(sc.GetState, sc, code)
			if ok and val ~= nil then
				return true
			end
		end
		return false
	end

	local function isHardCutsceneOrAnchorLocked(): boolean
		if LocalPlayer and LocalPlayer:GetAttribute("CameraCutscene") == true then
			return true
		end
		local char, hrp = GameBridge:GetCharacterParts()
		if char and char:GetAttribute("CameraCutscene") == true then
			return true
		end
		if hrp and hrp.Anchored then
			return true
		end
		return false
	end

	local function isSoftCombatStateProtected(): boolean
		for _, k in ipairs({ "HyperArmor", "NoRagdoll", "Counter", "Reflecting", "Cast", "Hold", "TrueIFrame", "Godmode" }) do
			if hasActiveState(k) then
				return true
			end
		end
		return false
	end

	local clampChristmasPos: ((Vector3, number) -> Vector3)? = nil

	local function teleportZeroVel(hrp: BasePart, cf: CFrame, hoverHold: boolean, allowBypass: boolean?, skipRoomClamp: boolean?)
		if isHardCutsceneOrAnchorLocked() then
			return
		end
		if not allowBypass and (isSoftCombatStateProtected() or (isProtectedCastFn ~= nil and isProtectedCastFn())) then
			return
		end
		local pos = cf.Position
		if not skipRoomClamp and rt.activeMapKind == "Christmas" and clampChristmasPos then
			pos = clampChristmasPos(pos, rt.activeGroundY or rt.lastGroundY or pos.Y)
		end
		local safeY = math.clamp(pos.Y, -280, 1400)
		local finalCf = CFrame.new(pos.X, safeY, pos.Z) * cf.Rotation
		pcall(function()
			hrp.Anchored = false
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero
			hrp.CFrame = finalCf
		end)
		if hoverHold then
			ensureHoverStabilizer(hrp)
		elseif rt.lastHoverActive then
			destroyHoverStabilizer()
		end
	end

	local function sampleArenaGroundY(refPos: Vector3, myChar: Model, targetModel: Model?): number
		local excludes: { Instance } = { myChar }
		for _, folderName in ipairs({ "Living", "PVEDeathOrbs", "PVENPCDrops", "Effects", "VFX", "WeeklyGojoSlabs", "HitboxParts", "Debris", "RockCache", "Items", "Projectiles" }) do
			local f = Workspace:FindFirstChild(folderName)
			if f then
				table.insert(excludes, f)
			end
		end
		if targetModel then
			table.insert(excludes, targetModel)
		end
		rayParams.FilterDescendantsInstances = excludes

		local hit: RaycastResult? = nil
		if rt.activeMapKind == "Christmas" then
			local xOriginY = rt.christmasCeilingY and math.min(refPos.Y + 8, rt.christmasCeilingY - 1.5) or (refPos.Y + 8)
			xOriginY = math.clamp(xOriginY, -350, 800)
			hit = Workspace:Raycast(Vector3.new(refPos.X, xOriginY, refPos.Z), Vector3.new(0, -180, 0), rayParams)
		end
		if not hit then
			local originY = math.min(refPos.Y + 45, 800)
			hit = Workspace:Raycast(Vector3.new(refPos.X, originY, refPos.Z), Vector3.new(0, -180, 0), rayParams)
		end
		if hit and hit.Position.Y > -420 and hit.Normal.Y >= 0.65 then
			local pickedY = hit.Position.Y
			if rt.stableFloorY and (pickedY - rt.stableFloorY) > 18 then
				local lowerHit = Workspace:Raycast(Vector3.new(refPos.X, rt.stableFloorY + 6, refPos.Z), Vector3.new(0, -90, 0), rayParams)
				if lowerHit and lowerHit.Position.Y > -420 and lowerHit.Normal.Y >= 0.65 then
					pickedY = lowerHit.Position.Y
				end
			end
			rt.lastGroundY = pickedY
			if not rt.stableFloorY or math.abs(pickedY - rt.stableFloorY) <= 14 then
				rt.stableFloorY = pickedY
			end
			if not rt.arenaCenter then
				rt.arenaCenter = Vector3.new(refPos.X, pickedY, refPos.Z)
			end
			return pickedY
		end
		if rt.stableFloorY and math.abs(refPos.Y - rt.stableFloorY) < 120 then
			return rt.stableFloorY
		end
		if targetModel then
			local tr = targetModel:FindFirstChild("HumanoidRootPart")
			if tr and tr:IsA("BasePart") and tr.Position.Y > -420 then
				local thum = targetModel:FindFirstChildOfClass("Humanoid")
				local hip = (thum and thum.HipHeight > 0) and thum.HipHeight or 2.2
				local estY = tr.Position.Y - (tr.Size.Y * 0.5 + hip)
				rt.lastGroundY = estY
				return estY
			end
		end
		if rt.lastGroundY and math.abs(refPos.Y - rt.lastGroundY) < 120 then
			return rt.lastGroundY
		end
		return math.max(refPos.Y - 3, -250)
	end

	local function getChristmasRoomBoxes(): { any }
		local boxes = {}
		local mapInst = Workspace:FindFirstChild("Map")
		local rb = mapInst and mapInst:FindFirstChild("RoomBounds")
		if not rb then
			return boxes
		end
		for _, child in ipairs(rb:GetChildren()) do
			if child:IsA("BasePart") then
				local p = child.Position
				local half = child.Size * 0.5
				table.insert(boxes, {
					name = child.Name,
					part = child,
					minX = p.X - half.X,
					maxX = p.X + half.X,
					minZ = p.Z - half.Z,
					maxZ = p.Z + half.Z,
					minY = p.Y - half.Y,
					maxY = p.Y + half.Y,
					center = p,
				})
			end
		end
		table.sort(boxes, function(a, b)
			return a.name < b.name
		end)
		return boxes
	end

	local function findChristmasRoomForPos(pos: Vector3): any?
		local boxes = getChristmasRoomBoxes()
		if #boxes == 0 then
			return nil
		end
		for _, box in ipairs(boxes) do
			if pos.X >= (box.minX - 8) and pos.X <= (box.maxX + 8)
				and pos.Z >= (box.minZ - 8) and pos.Z <= (box.maxZ + 8)
			then
				return box
			end
		end
		local best = boxes[1]
		local bestDist = math.huge
		for _, box in ipairs(boxes) do
			local cx = math.clamp(pos.X, box.minX, box.maxX)
			local cz = math.clamp(pos.Z, box.minZ, box.maxZ)
			local d = Vector3.new(pos.X - cx, 0, pos.Z - cz).Magnitude
			if d < bestDist then
				bestDist = d
				best = box
			end
		end
		return best
	end

	local function sampleChristmasCeilingY(pos: Vector3, groundY: number, myChar: Model?): number?
		if rt.activeMapKind ~= "Christmas" then
			return nil
		end
		local mapInst = Workspace:FindFirstChild("Map")
		local unb = mapInst and mapInst:FindFirstChild("Unbreakables")
		local shell = unb and unb:FindFirstChild("Shell")
		local shellCeil = shell and shell:FindFirstChild("Ceiling")
		if shellCeil and shellCeil:IsA("BasePart") then
			local sp = shellCeil.Position
			local sh = shellCeil.Size * 0.5
			if pos.X >= (sp.X - sh.X - 4) and pos.X <= (sp.X + sh.X + 4)
				and pos.Z >= (sp.Z - sh.Z - 4) and pos.Z <= (sp.Z + sh.Z + 4)
				and (sp.Y - sh.Y) > (groundY + 8)
			then
				return sp.Y - sh.Y
			end
		end
		local excludes: { Instance } = {}
		if myChar then
			table.insert(excludes, myChar)
		end
		for _, folderName in ipairs({ "Living", "PVEDeathOrbs", "PVENPCDrops", "Effects", "VFX", "HitboxParts", "Debris", "RockCache", "Items", "Projectiles", "DistanceFade_SurfaceParts" }) do
			local f = Workspace:FindFirstChild(folderName)
			if f then
				table.insert(excludes, f)
			end
		end
		if mapInst then
			for _, subName in ipairs({ "RoomBounds", "Veils", "PVESpawnAnchors", "StringLights" }) do
				local sf = mapInst:FindFirstChild(subName)
				if sf then
					table.insert(excludes, sf)
				end
			end
			if unb then
				local fw = unb:FindFirstChild("FadeWalls")
				if fw then
					table.insert(excludes, fw)
				end
			end
		end
		local ceilParams = RaycastParams.new()
		ceilParams.FilterType = Enum.RaycastFilterType.Exclude
		ceilParams.IgnoreWater = true
		ceilParams.RespectCanCollide = true
		ceilParams.FilterDescendantsInstances = excludes
		local hit = Workspace:Raycast(Vector3.new(pos.X, groundY + 4, pos.Z), Vector3.new(0, 96, 0), ceilParams)
		if hit and hit.Normal.Y <= -0.5 and hit.Position.Y > (groundY + 8) then
			return hit.Position.Y
		end
		return nil
	end

	local function resolveChristmasRoomState(refPos: Vector3, groundY: number, myChar: Model?)
		if rt.activeMapKind ~= "Christmas" then
			rt.christmasRoomBox = nil
			rt.christmasCeilingY = nil
			return
		end
		local box = findChristmasRoomForPos(refPos)
		rt.christmasRoomBox = box
		if box then
			rt.arenaCenter = Vector3.new(box.center.X, groundY, box.center.Z)
		end
		rt.christmasCeilingY = sampleChristmasCeilingY(refPos, groundY, myChar)
	end

	clampChristmasPos = function(pos: Vector3, groundY: number): Vector3
		if rt.activeMapKind ~= "Christmas" then
			return pos
		end
		local x, z = pos.X, pos.Z
		local box = rt.christmasRoomBox
		if box then
			local minX = math.min(box.minX + 10, box.center.X)
			local maxX = math.max(box.maxX - 10, box.center.X)
			local minZ = math.min(box.minZ + 10, box.center.Z)
			local maxZ = math.max(box.maxZ - 10, box.center.Z)
			x = math.clamp(x, minX, maxX)
			z = math.clamp(z, minZ, maxZ)
		end
		local minY = groundY + 2.5
		local maxY = math.min(groundY + 72, box and (box.maxY - 10) or (groundY + 72))
		if type(rt.christmasCeilingY) == "number" then
			maxY = math.min(maxY, rt.christmasCeilingY - 5.5)
		end
		if maxY < minY then
			maxY = minY
		end
		local y = math.clamp(pos.Y, minY, maxY)
		return Vector3.new(x, y, z)
	end

	local function getInstanceWorldPos(inst: Instance?): Vector3?
		if not inst then
			return nil
		end
		if inst:IsA("BasePart") then
			return inst.Position
		elseif inst:IsA("Attachment") then
			return inst.WorldPosition
		end
		local holder = inst:FindFirstChild("Holder")
		if holder and holder:IsA("BasePart") then
			return holder.Position
		end
		if inst:IsA("Model") then
			local okP, pv = pcall(function()
				return inst.PrimaryPart and inst.PrimaryPart.Position or inst:GetPivot().Position
			end)
			if okP and typeof(pv) == "Vector3" then
				return pv
			end
		end
		local anyPart = inst:FindFirstChildWhichIsA("BasePart", true)
		return anyPart and anyPart.Position or nil
	end

	local function enforceEnemyNoCollide(targetModel: Model?, now: number?)
		if now and (now - rt.lastCollideSweepAt) < 0.25 then
			return
		end
		if now then
			rt.lastCollideSweepAt = now
		end
		local function stripModel(m: Instance?)
			if not m or not m:IsA("Model") or m == (LocalPlayer and LocalPlayer.Character) or Players:GetPlayerFromCharacter(m) then
				return
			end
			for _, desc in ipairs(m:GetDescendants()) do
				if desc:IsA("BasePart") and desc.CanCollide then
					desc.CanCollide = false
				end
			end
		end
		if targetModel then
			stripModel(targetModel)
		end
		local living = Workspace:FindFirstChild("Living")
		if living then
			for _, ch in ipairs(living:GetChildren()) do
				stripModel(ch)
			end
		end
	end

	local function computeSafeEvadePos(avoidPos: Vector3, groundY: number, minHeightAboveFloor: number, sideOffset: number, myPos: Vector3, maxCenterDist: number?): Vector3
		local dirXZ = Vector3.zero
		if rt.arenaCenter then
			local toCenter = Vector3.new(rt.arenaCenter.X - avoidPos.X, 0, rt.arenaCenter.Z - avoidPos.Z)
			if toCenter.Magnitude > 8 then
				dirXZ = toCenter.Unit
			end
		end
		if dirXZ.Magnitude < 0.5 then
			local fromTarget = Vector3.new(myPos.X - avoidPos.X, 0, myPos.Z - avoidPos.Z)
			if fromTarget.Magnitude > 4 then
				dirXZ = fromTarget.Unit
			else
				dirXZ = Vector3.new(0.8, 0, 0.6).Unit
			end
		end
		local candidate = Vector3.new(avoidPos.X + dirXZ.X * sideOffset, 0, avoidPos.Z + dirXZ.Z * sideOffset)
		local capRadius = maxCenterDist or 106
		if rt.arenaCenter then
			local fromCenter = Vector3.new(candidate.X - rt.arenaCenter.X, 0, candidate.Z - rt.arenaCenter.Z)
			if fromCenter.Magnitude > capRadius then
				local clamped = fromCenter.Unit * capRadius
				candidate = Vector3.new(rt.arenaCenter.X + clamped.X, 0, rt.arenaCenter.Z + clamped.Z)
				if (candidate - Vector3.new(avoidPos.X, 0, avoidPos.Z)).Magnitude < 16 then
					local tangent = Vector3.new(-fromCenter.Z, 0, fromCenter.X).Unit
					candidate = Vector3.new(avoidPos.X + tangent.X * sideOffset, 0, avoidPos.Z + tangent.Z * sideOffset)
				end
			end
		end
		local cappedAvoidY = math.min(avoidPos.Y, groundY + 34)
		local safeY = math.clamp(math.max(groundY + minHeightAboveFloor, cappedAvoidY + 14), groundY + 4, groundY + 96)
		local res = Vector3.new(candidate.X, safeY, candidate.Z)
		if rt.activeMapKind == "Christmas" and clampChristmasPos then
			res = clampChristmasPos(res, groundY)
		end
		return res
	end

	local function computePerpFlankPos(originPos: Vector3, aimDir: Vector3, groundY: number, minH: number, sideOffset: number, myPos: Vector3): Vector3
		local aimXZ = Vector3.new(aimDir.X, 0, aimDir.Z)
		if aimXZ.Magnitude < 0.05 then
			aimXZ = Vector3.new(myPos.X - originPos.X, 0, myPos.Z - originPos.Z)
		end
		aimXZ = aimXZ.Magnitude > 0.05 and aimXZ.Unit or Vector3.new(0, 0, -1)
		local p1 = Vector3.new(-aimXZ.Z, 0, aimXZ.X)
		local p2 = -p1
		local cand1 = Vector3.new(originPos.X + p1.X * sideOffset, 0, originPos.Z + p1.Z * sideOffset)
		local cand2 = Vector3.new(originPos.X + p2.X * sideOffset, 0, originPos.Z + p2.Z * sideOffset)
		local picked = cand1
		if rt.arenaCenter then
			local d1 = Vector3.new(cand1.X - rt.arenaCenter.X, 0, cand1.Z - rt.arenaCenter.Z).Magnitude
			local d2 = Vector3.new(cand2.X - rt.arenaCenter.X, 0, cand2.Z - rt.arenaCenter.Z).Magnitude
			picked = (d2 < d1) and cand2 or cand1
			local fromC = Vector3.new(picked.X - rt.arenaCenter.X, 0, picked.Z - rt.arenaCenter.Z)
			if fromC.Magnitude > 122 then
				local clamped = fromC.Unit * 122
				picked = Vector3.new(rt.arenaCenter.X + clamped.X, 0, rt.arenaCenter.Z + clamped.Z)
			end
		else
			local m1 = Vector3.new(cand1.X - myPos.X, 0, cand1.Z - myPos.Z).Magnitude
			local m2 = Vector3.new(cand2.X - myPos.X, 0, cand2.Z - myPos.Z).Magnitude
			picked = (m2 < m1) and cand2 or cand1
		end
		local cappedOriginY = math.min(originPos.Y, groundY + 34)
		local safeY = math.clamp(math.max(groundY + minH, cappedOriginY + 16), groundY + 4, groundY + 96)
		local res = Vector3.new(picked.X, safeY, picked.Z)
		if rt.activeMapKind == "Christmas" and clampChristmasPos then
			res = clampChristmasPos(res, groundY)
		end
		return res
	end

	-- Smart Specials namespace must exist before any sp.* definition (boot order)
	local sp = {}

	function sp.compute3DPerpEvade(originPos: Vector3, rayDir: Vector3, groundY: number, sideOffset: number, myPos: Vector3, minSkyY: number?): Vector3
		local dir = (rayDir.Magnitude > 0.01) and rayDir.Unit or Vector3.new(0, 0, -1)
		local xz = Vector3.new(dir.X, 0, dir.Z)
		if xz.Magnitude < 0.08 then
			xz = Vector3.new(myPos.X - originPos.X, 0, myPos.Z - originPos.Z)
			if xz.Magnitude < 0.08 then
				xz = Vector3.new(1, 0, 0)
			else
				xz = xz.Unit
			end
		else
			xz = xz.Unit
		end
		local toMeXZ = Vector3.new(myPos.X - originPos.X, 0, myPos.Z - originPos.Z)
		local along = math.clamp(toMeXZ:Dot(xz), -12, 72)
		local baseXZ = Vector3.new(originPos.X + xz.X * along, 0, originPos.Z + xz.Z * along)
		local p1 = Vector3.new(-xz.Z, 0, xz.X)
		local p2 = -p1
		local cand1 = baseXZ + p1 * sideOffset
		local cand2 = baseXZ + p2 * sideOffset
		local picked = cand1
		if rt.arenaCenter then
			local d1 = Vector3.new(cand1.X - rt.arenaCenter.X, 0, cand1.Z - rt.arenaCenter.Z).Magnitude
			local d2 = Vector3.new(cand2.X - rt.arenaCenter.X, 0, cand2.Z - rt.arenaCenter.Z).Magnitude
			picked = (d2 < d1) and cand2 or cand1
			local fromC = Vector3.new(picked.X - rt.arenaCenter.X, 0, picked.Z - rt.arenaCenter.Z)
			if fromC.Magnitude > 118 then
				local clamped = fromC.Unit * 118
				picked = Vector3.new(rt.arenaCenter.X + clamped.X, 0, rt.arenaCenter.Z + clamped.Z)
			end
		else
			local m1 = (cand1 - Vector3.new(myPos.X, 0, myPos.Z)).Magnitude
			local m2 = (cand2 - Vector3.new(myPos.X, 0, myPos.Z)).Magnitude
			picked = (m2 < m1) and cand2 or cand1
		end
		if type(minSkyY) == "number" and minSkyY > 0 then
			local highY = math.clamp(math.max(groundY + minSkyY, myPos.Y), groundY + 4, groundY + 96)
			local res = Vector3.new(picked.X, highY, picked.Z)
			if rt.activeMapKind == "Christmas" and clampChristmasPos then
				res = clampChristmasPos(res, groundY)
			end
			return res
		end
		-- Opposite vertical escape: if beam/orb aims up or is elevated/air-evading, drop UNDER + sideways; if low/flat, hop +22y sideways
		local aimUpOrHigh = (dir.Y > 0.16) or (originPos.Y > groundY + 14) or (myPos.Y > groundY + 18)
		local safeY = aimUpOrHigh and (groundY + 3.5) or (groundY + 22)
		local res = Vector3.new(picked.X, math.clamp(safeY, groundY + 2.5, groundY + 48), picked.Z)
		if rt.activeMapKind == "Christmas" and clampChristmasPos then
			res = clampChristmasPos(res, groundY)
		end
		return res
	end

	local function detectActiveMapKind(target: any): string
		local mapAttr = Workspace:GetAttribute("MapName")
		if mapAttr == "ShinjukuMap" or Workspace:FindFirstChild("WeeklyGojoSlabs") ~= nil then
			return "Gojo"
		end
		if target and target.model then
			local m = target.model
			if m:GetAttribute("WeeklyGojoInfinity") ~= nil
				or m:GetAttribute("WeeklyGojoEntering") ~= nil
				or m:GetAttribute("WeeklyGojoRCT") ~= nil
				or m:GetAttribute("WeeklyGojoForceBar") ~= nil
				or string.find(string.lower(m.Name), "gojo", 1, true) ~= nil
			then
				return "Gojo"
			end
		end
		local living = Workspace:FindFirstChild("Living")
		if living then
			for _, ch in ipairs(living:GetChildren()) do
				if ch:IsA("Model") and not Players:GetPlayerFromCharacter(ch) then
					if ch:GetAttribute("WeeklyGojoInfinity") ~= nil or string.find(string.lower(ch.Name), "gojo", 1, true) ~= nil then
						return "Gojo"
					end
				end
			end
		end
		local fx = Workspace:FindFirstChild("Effects")
		if fx then
			for _, ch in ipairs(fx:GetChildren()) do
				if string.sub(ch.Name, 1, 10) == "WeeklyGojo" then
					return "Gojo"
				end
			end
		end
		local mapInst = Workspace:FindFirstChild("Map")
		local mapPveAttr = mapInst and mapInst:GetAttribute("PVE_MapName")
		if mapAttr == "AlienSorcererMap" or mapPveAttr == "AlienSorcererMap" then
			return "Dabura"
		end
		if target and target.model then
			local m = target.model
			local lowM = string.lower(m.Name)
			if m:GetAttribute("WeeklyDaburaStep") ~= nil
				or m:GetAttribute("WeeklyDaburaSign") ~= nil
				or m:GetAttribute("WeeklyDaburaPrisoner") ~= nil
				or m:GetAttribute("WeeklyDaburaForceBar") ~= nil
				or string.find(lowM, "dabura", 1, true) ~= nil
				or string.find(lowM, "lightprison", 1, true) ~= nil
			then
				return "Dabura"
			end
		end
		if living then
			for _, ch in ipairs(living:GetChildren()) do
				if ch:IsA("Model") and not Players:GetPlayerFromCharacter(ch) then
					local lowCh = string.lower(ch.Name)
					if ch:GetAttribute("WeeklyDaburaStep") ~= nil or string.find(lowCh, "dabura", 1, true) ~= nil then
						return "Dabura"
					end
				end
			end
		end
		if fx then
			for _, ch in ipairs(fx:GetChildren()) do
				if string.sub(ch.Name, 1, 12) == "WeeklyDabura" then
					return "Dabura"
				end
			end
		end
		if mapAttr == "ChristmasMap" or mapPveAttr == "ChristmasMap"
			or (mapInst and mapInst:FindFirstChild("RoomBounds") ~= nil and mapInst:FindFirstChild("Veils") ~= nil)
		then
			return "Christmas"
		end
		local snap = PVERun:GetRunSnapshot()
		if type(snap) == "table" and (snap.eventId == "ChristmasCurtain" or snap.eventId == "WeeklyKrampus" or snap.mapName == "ChristmasMap") then
			return "Christmas"
		end
		local function isChristmasModel(m: Model): boolean
			if m:GetAttribute("WeeklyKrampusForceBar") ~= nil
				or m:GetAttribute("WeeklyKrampusForceSpecial") ~= nil
				or m:GetAttribute("KrampusChainStorm") ~= nil
				or m:GetAttribute("KrampusSecondPhaseCompleted") ~= nil
			then
				return true
			end
			local lowM = string.lower(m.Name)
			local archM = string.lower(tostring(m:GetAttribute("NPCArchetype") or ""))
			for _, kw in ipairs({ "krampus", "rudolph", "snowman", "christmaself", "christmasnutcracker", "cursedreindeer", "giftmimic" }) do
				if string.find(lowM, kw, 1, true) ~= nil or string.find(archM, kw, 1, true) ~= nil then
					return true
				end
			end
			return false
		end
		if target and target.model and isChristmasModel(target.model) then
			return "Christmas"
		end
		if living then
			for _, ch in ipairs(living:GetChildren()) do
				if ch:IsA("Model") and not Players:GetPlayerFromCharacter(ch) and isChristmasModel(ch) then
					return "Christmas"
				end
			end
		end
		if fx then
			for _, ch in ipairs(fx:GetChildren()) do
				local pre7 = string.sub(ch.Name, 1, 7)
				if pre7 == "Krampus" or pre7 == "Rudolph" or pre7 == "Snowman" then
					return "Christmas"
				end
			end
		end
		return "Standard"
	end

	local function isValidEnemy(model: Instance, nc: { [string]: any }): (boolean, BasePart?, Humanoid?, number, number, boolean, boolean)
		if not isInLiveRunOrCombat() then
			return false, nil, nil, 0, 0, false, false
		end
		if not model or not model:IsA("Model") or model == (LocalPlayer and LocalPlayer.Character) then
			return false, nil, nil, 0, 0, false, false
		end
		if Players:GetPlayerFromCharacter(model) then
			return false, nil, nil, 0, 0, false, false
		end
		if model:GetAttribute("Dummy") == true or model:GetAttribute("NPCDummy") == true or string.find(string.lower(model.Name), "dummy", 1, true) ~= nil then
			return false, nil, nil, 0, 0, false, false
		end
		if model:GetAttribute("OwnerUserId") ~= nil or model:GetAttribute("Owner") ~= nil or model:GetAttribute("Summoner") ~= nil or model:GetAttribute("IsSummon") == true then
			return false, nil, nil, 0, 0, false, false
		end
		local root = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
		if not root or not root:IsA("BasePart") or root.Position.Y < -450 then
			return false, nil, nil, 0, 0, false, false
		end
		local hum = model:FindFirstChildOfClass("Humanoid")
		local hp = tonumber(model:GetAttribute(nc.HealthAttribute or "NPCHealth"))
		local maxHp = tonumber(model:GetAttribute(nc.MaxHealthAttribute or "NPCMaxHealth"))
		if hp == nil and hum then
			hp = hum.Health
		end
		if maxHp == nil and hum then
			maxHp = hum.MaxHealth
		end
		if not hp or hp <= 0 or (hum and hum.Health <= 0) then
			return false, nil, nil, 0, 0, false, false
		end
		local bossAttr = model:GetAttribute(nc.BossTitleAttribute or "NPCBossTitle")
		local isBoss = (type(bossAttr) == "string" and bossAttr ~= "")
		local isBurrowed = model:GetAttribute(nc.BurrowedAttribute or "NPCBurrowed") == true
		local hurtboxInst = model:FindFirstChild(nc.HurtboxName or "NPCHurtbox")
		local hurtbox = (hurtboxInst and hurtboxInst:IsA("BasePart")) and hurtboxInst or nil
		return true, root, hum, hp, maxHp or hp, isBoss, isBurrowed, hurtbox
	end

	local function findBestEnemy(myPos: Vector3): any
		if not isInLiveRunOrCombat() then
			rt.bossAliveNow = false
			return nil
		end
		local nc = resolveNpcConstants()
		local seen: { [Model]: boolean } = {}
		local candidates: { any } = {}
		local anyBoss = false

		local function collect(inst: Instance)
			if not inst:IsA("Model") or seen[inst] then
				return
			end
			seen[inst] = true
			local ok, root, hum, hp, maxHp, isBoss, isBurrowed, hurtbox = isValidEnemy(inst, nc)
			if ok and root then
				if isBoss then
					anyBoss = true
				end
				local aimP = hurtbox or root
				local isHidden = (inst:GetAttribute(nc.HideHealthAttribute or "NPCHideHealth") == true)
					or (inst:GetAttribute("WeeklySukunaHidden") == true)
				local isDownQ = (inst:GetAttribute("Ragdoll") == true)
					or (inst:GetAttribute(nc.PhysicsControlledAttribute or "NPCPhysicsControlled") == true)
					or (inst:GetAttribute("Grabbed") == true)
				local lowName = string.lower(inst.Name)
				local archName = string.lower(tostring(inst:GetAttribute(nc.ArchetypeAttribute or "NPCArchetype") or ""))
				local isPrisonCage = (string.find(lowName, "lightprison", 1, true) ~= nil)
					or (string.find(archName, "lightprison", 1, true) ~= nil)
				local isPrioritySummon = isPrisonCage
					or (inst:FindFirstChild("WardenModifierHighlight") ~= nil)
					or (string.find(lowName, "agito", 1, true) ~= nil)
					or (string.find(lowName, "warden", 1, true) ~= nil)
					or (string.find(archName, "agito", 1, true) ~= nil)
					or (string.find(archName, "warden", 1, true) ~= nil)
				local isXmasMap = (rt.activeMapKind == "Christmas")
				local isChristmasPhaseLocked = isXmasMap and (
					inst:GetAttribute("Untargetable") ~= nil
					or inst:GetAttribute("PVEPhaseActive") == true
					or inst:GetAttribute("KrampusChainStorm") ~= nil
				)
				local isDormantMimic = (archName == "giftmimic" or string.find(lowName, "giftmimic", 1, true) ~= nil)
					and (isHidden or string.lower(tostring(inst:GetAttribute("NPCActionAnimation") or "")) == "dormant")
				local sameRoom = true
				if isXmasMap and rt.christmasRoomBox then
					local b = rt.christmasRoomBox
					local rp = root.Position
					sameRoom = rp.X >= (b.minX - 12) and rp.X <= (b.maxX + 12)
						and rp.Z >= (b.minZ - 12) and rp.Z <= (b.maxZ + 12)
				end
				table.insert(candidates, {
					model = inst,
					root = root,
					hurtbox = hurtbox,
					hum = hum,
					hp = hp,
					maxHp = maxHp,
					isBoss = isBoss,
					isBurrowed = isBurrowed,
					isHidden = isHidden,
					isDownQuick = isDownQ,
					isPrisonCage = isPrisonCage,
					isPrioritySummon = isPrioritySummon,
					isChristmasPhaseLocked = isChristmasPhaseLocked,
					isDormantMimic = isDormantMimic,
					sameRoom = sameRoom,
					dist = (aimP.Position - myPos).Magnitude,
				})
			end
		end

		local living = Workspace:FindFirstChild("Living")
		if living then
			for _, ch in ipairs(living:GetChildren()) do
				collect(ch)
			end
		end
		local okTag, tagged = pcall(function()
			return CollectionService:GetTagged(nc.Tag or "RegisteredNPC")
		end)
		if okTag and type(tagged) == "table" then
			for _, inst in ipairs(tagged) do
				collect(inst)
			end
		end
		rt.bossAliveNow = anyBoss
		if #candidates == 0 then
			return nil
		end

		local isXmasSort = (rt.activeMapKind == "Christmas")
		table.sort(candidates, function(a, b)
			if isXmasSort and a.sameRoom ~= b.sameRoom then
				return a.sameRoom
			end
			if isXmasSort and a.isChristmasPhaseLocked ~= b.isChristmasPhaseLocked then
				return not a.isChristmasPhaseLocked
			end
			if isXmasSort and a.isDormantMimic ~= b.isDormantMimic then
				return not a.isDormantMimic
			end
			if a.isHidden ~= b.isHidden then
				return not a.isHidden
			end
			if a.isBurrowed ~= b.isBurrowed then
				return not a.isBurrowed
			end
			if a.isPrisonCage ~= b.isPrisonCage then
				return a.isPrisonCage
			end
			if cfg.CCLockMode and a.isPrioritySummon ~= b.isPrioritySummon then
				return a.isPrioritySummon
			end
			if (not a.isBoss and not b.isBoss) and (a.isDownQuick ~= b.isDownQuick) and math.abs(a.dist - b.dist) <= 40 then
				return not a.isDownQuick
			end
			return a.dist < b.dist
		end)
		return candidates[1]
	end

	local function isStunnedNow(): (boolean, string)
		local stunMap = resolveStateCodes()
		local sc = getCombatController("State/StateController")
		for code in pairs(stunMap) do
			if rt.activeStates[code] ~= nil then
				return true, code
			end
			if sc and type(sc.GetState) == "function" then
				local ok, val = pcall(sc.GetState, sc, code)
				if ok and val ~= nil then
					return true, code
				end
			end
		end
		local char, hrp, hum = GameBridge:GetCharacterParts()
		if char then
			local bRoot = char:GetAttribute("BoneRagdollRoot")
			if char:GetAttribute("Ragdoll") == true
				or char:GetAttribute("IsRagdolled") == true
				or (bRoot ~= nil and bRoot ~= false)
			then
				return true, "RagdollAttr"
			end
		end
		if hum then
			local okSt, hState = pcall(hum.GetState, hum)
			if okSt and (hState == Enum.HumanoidStateType.Ragdoll or hState == Enum.HumanoidStateType.FallingDown) then
				return true, "HumanoidRagdoll"
			end
			local isCustomFly = (hrp ~= nil and hrp:FindFirstChild("ZeroSnowFlyBV") ~= nil)
			if okSt and hState == Enum.HumanoidStateType.Physics and not isCustomFly and not hasActiveState("Slide") and not hasActiveState("Rail") then
				return true, "HumanoidPhysics"
			end
			if hum.PlatformStand and not rt.lastHoverActive and not isCustomFly then
				return true, "HumanoidPlatformStand"
			end
		end
		return false, ""
	end

	local function isDomainSkillName(name: string?): boolean
		if type(name) ~= "string" or name == "" then
			return false
		end
		local compact = string.gsub(string.lower(name), "[%s_%-]", "")
		if string.find(compact, "simpledomain", 1, true) ~= nil then
			return false
		end
		for _, pat in ipairs(DOMAIN_SKILL_PATTERNS) do
			local normPat = string.gsub(pat, "[%s_%-]", "")
			if string.find(compact, normPat, 1, true) ~= nil then
				return true
			end
		end
		return string.find(compact, "domain", 1, true) ~= nil
	end

	local function isDomainSkillEntry(entry: any, data: any): boolean
		if type(entry) == "table" and (isDomainSkillName(entry.Name) or isDomainSkillName(entry.DisplayName)) then
			return true
		end
		if type(data) == "table" then
			if data.DomainName ~= nil or data.DomainRange ~= nil or data.DomainDuration ~= nil or data.DomainInnerRange ~= nil or data.ShrineRange ~= nil then
				local cdLow = type(data.CooldownName) == "string" and string.gsub(string.lower(data.CooldownName), "[%s_%-]", "") or ""
				if string.find(cdLow, "simpledomain", 1, true) == nil then
					return true
				end
			end
			if isDomainSkillName(data.DisplayName) or isDomainSkillName(data.CooldownName) then
				return true
			end
			if type(data.HotbarSettings) == "table" and (isDomainSkillName(data.HotbarSettings.Name) or isDomainSkillName(data.HotbarSettings.VariantName)) then
				return true
			end
		end
		return false
	end

	local function shouldForbidDomainInRotation(): boolean
		-- Forbid full Barrier Domains across all PVE maps; only allow fast Special CE variants (Incomplete Shrine / 0.2s Domain)
		return true
	end

	local function getSkillTreeData(): any
		if rt.skillTreeDataRef then
			return rt.skillTreeDataRef
		end
		local rsShared = ReplicatedStorage:FindFirstChild("Shared")
		local dataFolder = rsShared and rsShared:FindFirstChild("Data")
		local progFolder = dataFolder and dataFolder:FindFirstChild("Progression")
		local stInst = progFolder and progFolder:FindFirstChild("SkillTreeData")
		if stInst then
			local mod = GameBridge:SafeRequireTimed(stInst, 0.25)
			if type(mod) == "table" then
				rt.skillTreeDataRef = mod
				return mod
			end
		end
		return nil
	end

	local function isTreeNodeEnabled(agent: string?, nodeId: string?): boolean
		if type(agent) ~= "string" or agent == "" or type(nodeId) ~= "string" or nodeId == "" then
			return false
		end
		local pc = getCombatController("Progression/ProgressionController")
		if pc and type(pc.IsNodeEnabled) == "function" then
			local ok, en = pcall(pc.IsNodeEnabled, pc, agent, nodeId)
			return ok and en == true
		end
		return false
	end

	local function resolveEntryCooldownQuery(entry: any, data: any, abilityName: string?, forceUseCE: boolean?): (string, number)
		local hs = (type(data) == "table" and type(data.HotbarSettings) == "table") and data.HotbarSettings or {}
		local ceVar = (type(entry) == "table" and type(entry.CEVariantSettings) == "table") and entry.CEVariantSettings or {}
		local entrySettings = (type(entry) == "table" and type(entry.Settings) == "table") and entry.Settings or {}
		local ceName = ceVar.CECDName or entrySettings.CECDName or hs.CECDName
		local char = LocalPlayer and LocalPlayer.Character
		local ceSwapLocked = LocalPlayer ~= nil
			and (LocalPlayer:GetAttribute("CESwapLock") ~= nil or LocalPlayer:GetAttribute("TojiCESwapLocked") ~= nil)
		local useCE: boolean
		if forceUseCE ~= nil then
			useCE = (forceUseCE == true) and (type(ceName) == "string" and ceName ~= "")
		else
			useCE = (type(ceName) == "string" and ceName ~= "" and char and char:GetAttribute("Energy") and not ceSwapLocked) and true or false
		end
		local cdName = (type(data) == "table" and data.CooldownName)
			or (type(entry) == "table" and entry.Name)
			or abilityName
			or ""
		local charges = tonumber(entrySettings.Charges or hs.Charges or (type(data) == "table" and data.Charges)) or 1
		local nodeCharges = entrySettings.NodeCharges or hs.NodeCharges or (type(data) == "table" and data.NodeCharges)
		if type(nodeCharges) == "table" and type(nodeCharges.Agent) == "string" and type(nodeCharges.Node) == "string" then
			if isTreeNodeEnabled(nodeCharges.Agent, nodeCharges.Node) and type(nodeCharges.Charges) == "number" then
				if charges > 1 and nodeCharges.Charges == 1 and cdName ~= "" then
					cdName = cdName .. "1"
				end
				charges = nodeCharges.Charges
			end
		end
		if useCE then
			charges = tonumber(ceVar.CECharges or entrySettings.CECharges or hs.CECharges) or 1
			cdName = ceName
		end
		return cdName, charges
	end

	local function isHotbarEntryOnCooldown(entry: any, data: any, cc: any, forceUseCE: boolean?): boolean
		if not cc or type(cc.Check) ~= "function" then
			return false
		end
		local cdName, charges = resolveEntryCooldownQuery(entry, data, nil, forceUseCE)
		if cdName == "" then
			return false
		end
		local okCd, cdRes = pcall(function()
			return (charges > 1 and type(cc.CheckCharges) == "function") and cc:CheckCharges(cdName, charges) or cc:Check(cdName)
		end)
		return okCd and (cdRes == true)
	end

	local function resolveReadyGearName(ac: any, cc: any, now: number): string?
		if not ac or type(ac.ActivateAbility) ~= "function" then
			return nil
		end
		if now < (rt.gearBackoffUntil or 0) then
			return nil
		end
		local ag = GameBridge:GetSharedData("PVE/AugmentGear")
		local gearAttr = (type(ag) == "table" and ag.Attribute) or "GearOverride"
		local gearAb = (LocalPlayer and LocalPlayer:GetAttribute(gearAttr) ~= nil and type(ag) == "table" and ag.Ability)
			or GameBridge:GetDataKey("Gear")
		if type(gearAb) ~= "string" or gearAb == "" or gearAb == "NoGear" then
			return nil
		end
		local onCd = false
		if cc and type(cc.Check) == "function" then
			local okCd, cdRes = pcall(cc.Check, cc, gearAb)
			if okCd and cdRes == true then
				onCd = true
			end
		end
		if onCd then
			return nil
		end
		return gearAb
	end

	local function isCastStateLocked(): boolean
		local sc = getCombatController("State/StateController")
		if not sc then
			return false
		end
		local castCode = getStateCode("Cast")
		local okSt, st = pcall(function()
			return (type(sc.GetState) == "function" and sc:GetState(castCode) ~= nil)
				or (type(sc.IsStateBlocked) == "function" and sc:IsStateBlocked(castCode) == true)
		end)
		return okSt and st == true
	end

	local function isAbilityOnCooldown(ac: any, cc: any, abilityName: string, forceUseCE: boolean?): boolean
		if not cc or type(cc.Check) ~= "function" then
			return false
		end
		local data: any = nil
		if ac and type(ac.GetAbilityData) == "function" then
			local okD, d = pcall(ac.GetAbilityData, ac, abilityName)
			if okD and type(d) == "table" then
				data = d
			end
		end
		local cdName, charges = resolveEntryCooldownQuery(nil, data, abilityName, forceUseCE)
		if cdName == "" then
			return false
		end
		local okCd, cdRes = pcall(function()
			return (charges > 1 and type(cc.CheckCharges) == "function") and cc:CheckCharges(cdName, charges) or cc:Check(cdName)
		end)
		return okCd and (cdRes == true)
	end

	local function isDeltaXMobile(): boolean
		if not UserInputService.TouchEnabled then
			return false
		end
		local execName = ""
		pcall(function()
			local okG, genv = pcall(function()
				return getgenv and getgenv()
			end)
			local fn = (okG and type(genv) == "table" and (genv.identifyexecutor or genv.getexecutorname))
				or rawget(_G, "identifyexecutor")
				or rawget(_G, "getexecutorname")
			if type(fn) ~= "function" then
				local okF, fenv = pcall(function()
					return getfenv and getfenv(0)
				end)
				if okF and type(fenv) == "table" then
					fn = fenv.identifyexecutor or fenv.getexecutorname
				end
			end
			if type(fn) == "function" then
				execName = string.lower(tostring(fn() or ""))
			end
		end)
		if string.find(execName, "delta", 1, true) ~= nil then
			return true
		end
		return (not UserInputService.KeyboardEnabled) and (not UserInputService.MouseEnabled)
	end

	sp.COMMIT_SPECS = {
		DismantleNet = { sec = 1.15, ceSec = 4.25, minSec = 0.28, ceMinSec = 0.55, ignoreEarlyHp = true, aimMode = "Face3D", range = 80, keepGrounded = false },
		Divinity = { sec = 6.8, ceSec = 11.2, minSec = 0.45, ceMinSec = 0.65, ignoreEarlyHp = true, aimMode = "Face3D", range = 70, keepGrounded = false },
		Dismantle = { sec = 2.4, ceSec = 2.4, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "Face3D", range = 42, keepGrounded = true },
		Dissect = { sec = 1.65, ceSec = 2.5, minSec = 0.32, ceMinSec = 0.36, ignoreEarlyHp = true, aimMode = "Face3D", range = 36, keepGrounded = false },
		DivergentKick = { sec = 2.1, ceSec = 2.35, minSec = 0.35, ceMinSec = 0.35, ignoreEarlyHp = true, aimMode = "Face3D", range = 60, keepGrounded = false },
		Dropkick = { sec = 2.25, ceSec = 2.25, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "Face3D", range = 42, keepGrounded = false },
		CursedCross = { sec = 1.25, ceSec = 1.25, minSec = 0.28, ceMinSec = 0.28, ignoreEarlyHp = true, aimMode = "Face3D", range = 42, keepGrounded = false },
		Adjourned = { sec = 1.65, ceSec = 1.65, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "Face3D", range = 45, keepGrounded = false },
		SwallowedFingerBlitz = { sec = 1.9, ceSec = 1.9, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "Face3D", range = 55, keepGrounded = false },
		DivineCombo = { sec = 1.85, ceSec = 1.85, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 32, keepGrounded = false },
		SwordOfExtermination = { sec = 2.2, ceSec = 2.2, minSec = 0.35, ceMinSec = 0.35, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 45, keepGrounded = false },
		DaburaCombo = { sec = 2.8, ceSec = 2.8, minSec = 0.35, ceMinSec = 0.35, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 36, keepGrounded = false },
		AfterimageRush = { sec = 2.3, ceSec = 2.3, minSec = 0.35, ceMinSec = 0.35, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 40, keepGrounded = true },
		BeamVolley = { sec = 1.8, ceSec = 2.1, minSec = 0.32, ceMinSec = 0.35, ignoreEarlyHp = true, aimMode = "Face3D", range = 70, keepGrounded = false },
		BeyondLight = { sec = 2.85, ceSec = 2.85, minSec = 0.38, ceMinSec = 0.38, ignoreEarlyHp = true, aimMode = "Face3D", range = 55, keepGrounded = false },
		DaburaTechniqueReversal = { sec = 2.2, ceSec = 2.2, minSec = 0.35, ceMinSec = 0.35, ignoreEarlyHp = true, aimMode = "Face3D", range = 48, keepGrounded = false },
		FlashKick = { sec = 1.6, ceSec = 1.6, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "Face3D", range = 50, keepGrounded = false },
		PalmFlare = { sec = 1.35, ceSec = 1.35, minSec = 0.28, ceMinSec = 0.28, ignoreEarlyHp = true, aimMode = "Face3D", range = 36, keepGrounded = false },
		SpeedFeint = { sec = 1.1, ceSec = 1.1, minSec = 0.25, ceMinSec = 0.25, ignoreEarlyHp = true, aimMode = "Face3D", range = 45, keepGrounded = false },
		StrayLight = { sec = 1.6, ceSec = 1.6, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "Face3D", range = 80, keepGrounded = false },
		SuperBlackHole = { sec = 5.8, ceSec = 5.8, minSec = 0.55, ceMinSec = 0.55, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 60, keepGrounded = false },
		InfinityBeatdown = { sec = 2.6, ceSec = 2.6, minSec = 0.35, ceMinSec = 0.35, ignoreEarlyHp = true, aimMode = "Face3D", range = 40, keepGrounded = false },
		QueensLove = { sec = 3.2, ceSec = 3.2, minSec = 0.35, ceMinSec = 0.35, ignoreEarlyHp = true, aimMode = "Face3D", range = 45, keepGrounded = false },
		WaterfowlDance = { sec = 3.4, ceSec = 3.4, minSec = 0.38, ceMinSec = 0.38, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 36, keepGrounded = false },
		WaterfowlDanceAwaken = { sec = 3.4, ceSec = 3.4, minSec = 0.38, ceMinSec = 0.38, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 36, keepGrounded = false },
		SukunaRush = { sec = 2.8, ceSec = 2.8, minSec = 0.35, ceMinSec = 0.35, ignoreEarlyHp = true, aimMode = "Face3D", range = 42, keepGrounded = false },
		Slice = { sec = 1.65, ceSec = 1.95, minSec = 0.28, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "Face3D", range = 38, keepGrounded = false },
		Fool = { sec = 2.4, ceSec = 2.4, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "Face3D", range = 34, keepGrounded = false },
		Unleashed = { sec = 2.2, ceSec = 2.2, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "Face3D", range = 42, keepGrounded = false },
		RealJujutsuProg = { sec = 2.4, ceSec = 2.4, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 32, keepGrounded = false },
		LightspeedKick = { sec = 2.8, ceSec = 2.8, minSec = 0.35, ceMinSec = 0.35, ignoreEarlyHp = true, aimMode = "Face3D", range = 40, keepGrounded = false },
		LimitBreaker = { sec = 2.6, ceSec = 2.6, minSec = 0.35, ceMinSec = 0.35, ignoreEarlyHp = true, aimMode = "Face3D", range = 40, keepGrounded = false },
		SuperCuts = { sec = 2.4, ceSec = 2.4, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "Face3D", range = 52, keepGrounded = false },
		ShinjukuBeatdown = { sec = 1.9, ceSec = 1.9, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "Face3D", range = 38, keepGrounded = false },
		JogoCombo = { sec = 2.8, ceSec = 2.8, minSec = 0.35, ceMinSec = 0.35, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 36, keepGrounded = false },
		FrostCombo = { sec = 1.75, ceSec = 1.75, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 34, keepGrounded = false },
		UraumeIceSkate = { sec = 2.6, ceSec = 2.6, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "Face3D", range = 40, keepGrounded = false },
		UraumeSpinKick = { sec = 1.5, ceSec = 1.5, minSec = 0.28, ceMinSec = 0.28, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 32, keepGrounded = false },
		SkullBreaker = { sec = 2.1, ceSec = 2.1, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 34, keepGrounded = false },
		ZombieTackle = { sec = 2.6, ceSec = 2.6, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "Face3D", range = 44, keepGrounded = false },
		CapitalPunishment = { sec = 2.2, ceSec = 2.2, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "Face3D", range = 38, keepGrounded = false },
		SwiftSentence = { sec = 2.5, ceSec = 2.5, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "Face3D", range = 38, keepGrounded = false },
		OrderInTheCourt = { sec = 1.9, ceSec = 1.9, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 34, keepGrounded = false },
		SummaryJudgment = { sec = 2.6, ceSec = 2.6, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 36, keepGrounded = false },
		GavelUppercut = { sec = 1.8, ceSec = 1.8, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 32, keepGrounded = false },
		GavelBoom = { sec = 2.2, ceSec = 2.2, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 34, keepGrounded = false },
		GavelExtend = { sec = 1.45, ceSec = 1.45, minSec = 0.28, ceMinSec = 0.28, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 34, keepGrounded = false },
		GavelSpin = { sec = 1.8, ceSec = 1.8, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 34, keepGrounded = false },
		VaultSlash = { sec = 2.2, ceSec = 2.2, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "Face3D", range = 40, keepGrounded = false },
		RezeSkip = { sec = 1.9, ceSec = 1.9, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "Face3D", range = 45, keepGrounded = false },
		RezeLeg = { sec = 1.85, ceSec = 1.85, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "Face3D", range = 42, keepGrounded = false },
		RezeFirestarter = { sec = 1.75, ceSec = 1.75, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 34, keepGrounded = false },
		RezeHoldStill = { sec = 2.2, ceSec = 2.2, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 34, keepGrounded = false },
		NewShrine = { sec = 6.1, ceSec = 6.1, minSec = 0.55, ceMinSec = 0.55, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 95, keepGrounded = true },
		ImaginaryPurple = { sec = 2.05, ceSec = 2.05, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "CameraLock", range = 125, keepGrounded = false },
		HollowPurple200 = { sec = 5.3, ceSec = 5.3, minSec = 0.55, ceMinSec = 0.55, ignoreEarlyHp = true, aimMode = "CameraLock", range = 145, keepGrounded = true },
		HollowPurpleNew = { sec = 2.95, ceSec = 2.95, minSec = 0.40, ceMinSec = 0.40, ignoreEarlyHp = true, aimMode = "CameraLock", range = 120, keepGrounded = false },
		HollowPurple = { sec = 2.9, ceSec = 2.9, minSec = 0.40, ceMinSec = 0.40, ignoreEarlyHp = true, aimMode = "CameraLock", range = 120, keepGrounded = false },
		MaximumRed = { sec = 2.1, ceSec = 2.1, minSec = 0.34, ceMinSec = 0.34, ignoreEarlyHp = true, aimMode = "CameraLock", range = 95, keepGrounded = false },
		MaximumBlue = { sec = 1.65, ceSec = 1.65, minSec = 0.28, ceMinSec = 0.28, ignoreEarlyHp = true, aimMode = "Face3D", range = 68, keepGrounded = false },
		UnlimitedVoidNew = { sec = 2.1, ceSec = 2.1, minSec = 0.35, ceMinSec = 0.35, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 42, keepGrounded = true },
		DontMove = { sec = 0.9, ceSec = 3.3, minSec = 0.22, ceMinSec = 0.45, ignoreEarlyHp = false, ceIgnoreEarlyHp = true, aimMode = "FaceFlat", ceAimMode = "CameraLock", range = 105, keepGrounded = false },
		Impale = { sec = 1.9, ceSec = 3.2, minSec = 0.32, ceMinSec = 0.42, ignoreEarlyHp = true, aimMode = "Face3D", range = 60, keepGrounded = false },
		TruePotential = { sec = 2.4, ceSec = 2.8, minSec = 0.32, ceMinSec = 0.35, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 30, keepGrounded = false },
		BloodManipulation = { sec = 1.95, ceSec = 1.95, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "CameraLock", range = 50, keepGrounded = false },
		MultiPiercingBlood = { sec = 1.75, ceSec = 1.75, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "CameraLock", range = 95, keepGrounded = false },
		SoulShrine = { sec = 1.65, ceSec = 1.65, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "CameraLock", range = 38, keepGrounded = false },
		MeteorRain = { sec = 1.6, ceSec = 2.85, minSec = 0.28, ceMinSec = 0.42, ignoreEarlyHp = true, aimMode = "Face3D", range = 90, keepGrounded = true },
		IncinerationBeam = { sec = 1.85, ceSec = 1.85, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "CameraLock", range = 85, keepGrounded = false },
		FrostCalm = { sec = 1.85, ceSec = 1.85, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "CameraLock", range = 65, keepGrounded = false },
		FrostCalmMax = { sec = 1.9, ceSec = 1.9, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "CameraLock", range = 70, keepGrounded = false },
		Iceberg = { sec = 3.5, ceSec = 3.5, minSec = 0.40, ceMinSec = 0.40, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 65, keepGrounded = false },
		IceSheet = { sec = 1.25, ceSec = 1.25, minSec = 0.28, ceMinSec = 0.28, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 40, keepGrounded = true },
		Batto = { sec = 1.8, ceSec = 1.8, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 36, keepGrounded = false },
		SwiftCuts = { sec = 1.4, ceSec = 1.4, minSec = 0.28, ceMinSec = 0.28, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 28, keepGrounded = false },
		Superslash = { sec = 1.8, ceSec = 1.8, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 32, keepGrounded = false },
		KillingIntent = { sec = 1.7, ceSec = 1.7, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "Face3D", range = 70, keepGrounded = false },
		HigurumaExecution = { sec = 2.4, ceSec = 2.4, minSec = 0.35, ceMinSec = 0.35, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 32, keepGrounded = false },
		EsoWingSweep = { sec = 1.5, ceSec = 1.5, minSec = 0.28, ceMinSec = 0.28, ignoreEarlyHp = true, aimMode = "CameraLock", range = 65, keepGrounded = false },
		LapseBlue = { sec = 1.35, ceSec = 1.35, minSec = 0.26, ceMinSec = 0.26, ignoreEarlyHp = true, aimMode = "CameraLock", range = 65, keepGrounded = false },
		ReversalRed = { sec = 1.5, ceSec = 1.5, minSec = 0.28, ceMinSec = 0.28, ignoreEarlyHp = true, aimMode = "CameraLock", range = 75, keepGrounded = false },
		Limitless = { sec = 2.2, ceSec = 2.2, minSec = 0.35, ceMinSec = 0.35, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 40, keepGrounded = false },
		QueensGrasp = { sec = 1.8, ceSec = 1.8, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "Face3D", range = 40, keepGrounded = false },
		CursedFlurry = { sec = 1.9, ceSec = 1.9, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 34, keepGrounded = false },
		RuthlessCrush = { sec = 1.8, ceSec = 1.8, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 36, keepGrounded = true },
		ThinIceBreaker = { sec = 1.6, ceSec = 1.6, minSec = 0.28, ceMinSec = 0.28, ignoreEarlyHp = true, aimMode = "Face3D", range = 42, keepGrounded = false },
		BlindSpot = { sec = 1.8, ceSec = 1.8, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "Face3D", range = 55, keepGrounded = false },
		CursedSpiral = { sec = 2.1, ceSec = 2.1, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "Face3D", range = 65, keepGrounded = false },
		RikaOrbit = { sec = 2.0, ceSec = 2.0, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "Face3D", range = 55, keepGrounded = false },
		FutureSight = { sec = 1.4, ceSec = 1.4, minSec = 0.25, ceMinSec = 0.25, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 32, keepGrounded = false },
		JacobsLadder = { sec = 2.6, ceSec = 2.6, minSec = 0.38, ceMinSec = 0.38, ignoreEarlyHp = true, aimMode = "Face3D", range = 85, keepGrounded = false },
		ShrineCleave = { sec = 1.7, ceSec = 1.7, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "Face3D", range = 60, keepGrounded = false },
		PureLove = { sec = 2.4, ceSec = 2.4, minSec = 0.35, ceMinSec = 0.35, ignoreEarlyHp = true, aimMode = "Face3D", range = 90, keepGrounded = false },
		RikaSlam = { sec = 1.6, ceSec = 1.6, minSec = 0.28, ceMinSec = 0.28, ignoreEarlyHp = true, aimMode = "Face3D", range = 40, keepGrounded = false },
		RikaThrow = { sec = 1.6, ceSec = 1.6, minSec = 0.28, ceMinSec = 0.28, ignoreEarlyHp = true, aimMode = "Face3D", range = 65, keepGrounded = false },
		QueensLift = { sec = 1.7, ceSec = 1.7, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "Face3D", range = 40, keepGrounded = false },
		SteelBreaker = { sec = 1.8, ceSec = 1.8, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "Face3D", range = 45, keepGrounded = false },
		IronDrag = { sec = 1.9, ceSec = 1.9, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "Face3D", range = 55, keepGrounded = false },
		SkyFlurry = { sec = 1.9, ceSec = 1.9, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "Face3D", range = 45, keepGrounded = false },
		SkyFold = { sec = 1.7, ceSec = 1.7, minSec = 0.28, ceMinSec = 0.28, ignoreEarlyHp = true, aimMode = "Face3D", range = 45, keepGrounded = false },
		MiniUzumaki = { sec = 2.0, ceSec = 2.0, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "Face3D", range = 75, keepGrounded = false },
		PalmCombo = { sec = 1.9, ceSec = 1.9, minSec = 0.30, ceMinSec = 0.30, ignoreEarlyHp = true, aimMode = "FaceFlat", range = 34, keepGrounded = false },
		KenjakuCurse = { sec = 2.1, ceSec = 2.1, minSec = 0.32, ceMinSec = 0.32, ignoreEarlyHp = true, aimMode = "Face3D", range = 55, keepGrounded = false },
	}

	sp.GROUND_ONLY_SKILLS = {
		NewShrine = true,
		UnlimitedVoidNew = true,
		UnlimitedVoid = true,
		DaburaDomain = true,
		AfterimageRush = true,
		SeniorDomain = true,
		AuthenticMutualLove = true,
		DeadlySentencing = true,
		Dismantle = true,
		MeteorRain = true,
		JogoBeams = true,
		Icefall = true,
		IceSheet = true,
		IceFormation = true,
		YujiPillar = true,
		WebCleaveProg = true,
		SlipperyFloor = true,
		RedCounterProg = true,
		RedCounter = true,
		MahoragaSummoning = true,
		RuthlessCrush = true,
		TojiDashHit = true,
		IsohPull = true,
		ShadowDig = true,
		MahoragaTransform = true,
	}

	sp.GROUND_SHORT_RANGE_SKILLS = {
		Dismantle = true,
		IceSheet = true,
		TojiDashHit = true,
	}

	sp.CHARGE_HOLD_SPECS = {
		Batto = 0.96,
		KillingIntent = 0.90,
		BeamVolley = 0.85,
		StrayLight = 0.78,
		MaximumBlue = 0.58,
		DismantleNet = 0.55,
		FrostCalm = 0.72,
		FrostCalmMax = 0.78,
		EsoWingSweep = 0.72,
		IncinerationBeam = 0.55,
		BloodManipulation = 0.48,
		MultiPiercingBlood = 0.48,
		HollowPurple = 0.55,
		ImaginaryPurple = 0.42,
		ReversalRed = 0.40,
		SteelBreaker = 0.65,
		GavelThrows = 0.45,
		Chant = 4.65,
	}

	sp.CAMERA_AIM_SKILLS = {
		HollowPurple200 = true,
		ImaginaryPurple = true,
		HollowPurpleNew = true,
		HollowPurple = true,
		MaximumRed = true,
		DontMove = true,
		BloodManipulation = true,
		MultiPiercingBlood = true,
		SoulShrine = true,
		LapseBlue = true,
		ReversalRed = true,
		IncinerationBeam = true,
		FrostCalm = true,
		FrostCalmMax = true,
		EsoWingSweep = true,
		DivineDogs = true,
		GammaToad = true,
		SnakeAttack = true,
		DismantleNet = true,
		Divinity = true,
		Impale = true,
		Gridlock = true,
		Flatline = true,
		Cyberpsychosis = true,
		SwallowedFingerBlitz = true,
		SwallowedFingerBeam = true,
		SwallowedFingerSpiritBall = true,
		PolyAI = true,
		WorldCuttingSlam = true,
		AmericanFuga = true,
		SeniorRed = true,
		SeniorBlue = true,
		SeniorPurple = true,
		KechizuBloodSpit = true,
		KechizuBloodBeam = true,
		MiniUzumaki = true,
		NailVolley = true,
		IceDaggers = true,
		Iceberg = true,
		VolcanicEruption = true,
		JogoBeams = true,
		CorruptedDogs = true,
		Elephant = true,
		MaxNue = true,
		Dropkick = true,
		DivergentKick = true,
		Dissect = true,
		Adjourned = true,
		GavelThrows = true,
		SustainedThrow = true,
		RezeBombsAway = true,
		RezeSkip = true,
		RezeFirestarter = true,
		RezeHoldStill = true,
		RezeFingers = true,
		RezeLeg = true,
		RezeHead = true,
		CarInCat = true,
		CursedCross = true,
		CursedSpiral = true,
		IsohPull = true,
		TojiRock = true,
		EsoRotShot = true,
		EsoNeedleVolley = true,
		EsoBloodRain = true,
	}

	-- True ranged projectile/beam/zone commits that stay in medium-ranged band rather than close-sticking behind the target
	sp.RANGED_COMMIT_SKILLS = {
		HollowPurple200 = true,
		ImaginaryPurple = true,
		HollowPurpleNew = true,
		HollowPurple = true,
		MaximumRed = true,
		DontMove = true,
		MultiPiercingBlood = true,
		LapseBlue = true,
		ReversalRed = true,
		IncinerationBeam = true,
		FrostCalm = true,
		FrostCalmMax = true,
		DismantleNet = true,
		Gridlock = true,
		Flatline = true,
		Cyberpsychosis = true,
		SwallowedFingerBeam = true,
		SwallowedFingerSpiritBall = true,
		PolyAI = true,
		AmericanFuga = true,
		SukunaFurnace = true,
		SeniorRed = true,
		SeniorBlue = true,
		SeniorPurple = true,
		KechizuBloodSpit = true,
		KechizuBloodBeam = true,
		MiniUzumaki = true,
		NailVolley = true,
		IceDaggers = true,
		Iceberg = true,
		JogoBeams = true,
		Elephant = true,
		MaxNue = true,
		DivineDogs = true,
		GammaToad = true,
		GavelThrows = true,
		SustainedThrow = true,
		RezeBombsAway = true,
		RezeFingers = true,
		RezeHead = true,
		CarInCat = true,
		EsoRotShot = true,
		EsoNeedleVolley = true,
		EsoBloodRain = true,
		EsoWingSweep = true,
		BeamVolley = true,
		StrayLight = true,
		KillingIntent = true,
		CursedSpiral = true,
		IsohPull = true,
		TojiRock = true,
		JacobsLadder = true,
		PureLove = true,
		RikaThrow = true,
		ShrineCleave = true,
		KenjakuCurse = true,
	}

	function sp.clearTempCamLock()
		if not rt.tempCamLockActive then
			return
		end
		rt.tempCamLockActive = false
		local ccCtrl = getCombatController("Character/CharacterController")
		local ch = ccCtrl and ccCtrl.CameraHandler
		if type(ch) == "table" and ch.ActiveLockTarget ~= nil then
			pcall(function()
				ch.ActiveLockTarget = nil
				local cam = Workspace.CurrentCamera
				if cam and cam.CameraType == Enum.CameraType.Track then
					cam.CameraType = Enum.CameraType.Custom
				end
			end)
		end
	end

	local function clearSkillCommitInsurance()
		rt.skillCommitUntil = 0
		rt.skillCommitMinAt = 0
		rt.skillCommitTarget = nil
		rt.skillCommitStartHp = 0
		rt.skillCommitSkill = ""
		rt.skillCommitIgnoreEarlyHp = false
		rt.skillCommitIsRanged = false
		rt.skillCommitAimMode = "None"
		rt.skillCommitRange = 24
		rt.skillCommitKeepGrounded = false
		rt.skillCommitAnimNames = {}
		sp.clearTempCamLock()
	end

	function sp.getCommitSpec(skillName: string, data: any, useCE: boolean, isPurple200: boolean?): { sec: number, minSec: number, ignoreEarlyHp: boolean, aimMode: string, range: number, keepGrounded: boolean }
		local lookup = isPurple200 and "HollowPurple200" or skillName
		local spec = sp.COMMIT_SPECS[lookup]
		if spec then
			local earlyHpFlag = spec.ignoreEarlyHp
			if useCE and spec.ceIgnoreEarlyHp ~= nil then
				earlyHpFlag = spec.ceIgnoreEarlyHp
			end
			return {
				sec = useCE and (spec.ceSec or spec.sec) or spec.sec,
				minSec = useCE and (spec.ceMinSec or spec.minSec) or spec.minSec,
				ignoreEarlyHp = earlyHpFlag,
				aimMode = useCE and (spec.ceAimMode or spec.aimMode) or spec.aimMode,
				range = spec.range or 45,
				keepGrounded = spec.keepGrounded == true,
			}
		end
		local sec = 0.65
		local isDashOrVel = false
		if type(data) == "table" then
			local explicit = tonumber(data.HitTime or data.AttackTime or data.StartUp or data.WindUp)
			if explicit and explicit > 0 then
				sec = explicit + 0.25
			elseif type(data.Animations) == "table" then
				for _, key in ipairs({
					"Release", "StartUp", "Startup", "Start", "MeleeStart", "WindUp", "Cast", "Pull",
					"Slash", "Kick", "Punch", "Dance", "Rush", "Lunge", "Strike", "Combo", "Leap",
					"Spin", "Blitz", "User", "Main", "Attack", "Attack1", "Barrage", "Shot", "Throw", "Slam", "Hold", "Hit",
				}) do
					local anim = data.Animations[key]
					local len = type(anim) == "table" and tonumber(anim.Length) or nil
					if len and len > 0 then
						sec = math.max(sec, math.min(len * 0.72 + 0.16, 3.2))
					end
				end
			end
			local maxHold = tonumber(data.MaxHoldTime or data.MaxChargeTime)
			if maxHold and maxHold > 0 then
				sec = math.max(sec, math.min(maxHold * 0.85, 1.35) + 0.35)
			end
			if data.KeepVelocity == true then
				isDashOrVel = true
				sec += 0.20
			end
		end
		local clampedSec = math.clamp(sec, 0.35, 3.2)
		return {
			sec = clampedSec,
			minSec = 0.26,
			ignoreEarlyHp = (sp.CAMERA_AIM_SKILLS[lookup] == true) or isDashOrVel or clampedSec >= 0.9,
			aimMode = sp.CAMERA_AIM_SKILLS[lookup] and "Face3D" or "FaceFlat",
			range = sp.CAMERA_AIM_SKILLS[lookup] and 65 or 30,
			keepGrounded = sp.GROUND_ONLY_SKILLS[lookup] == true,
		}
	end

	local function estimateSkillConnectWindow(data: any, skillName: string?, useCE: boolean?): number
		local spec = sp.getCommitSpec(skillName or "", data, useCE == true, false)
		return spec.sec
	end

	local function armSkillCommitInsurance(skillName: string, data: any, now: number, useCE: boolean?, isPurple200: boolean?)
		if not rt.activeTargetModel then
			return
		end
		local spec = sp.getCommitSpec(skillName, data, useCE == true, isPurple200)
		rt.skillCommitUntil = now + spec.sec
		rt.skillCommitMinAt = now + spec.minSec
		rt.skillCommitTarget = rt.activeTargetModel
		rt.skillCommitStartHp = rt.activeTargetHp or 0
		rt.skillCommitSkill = (isPurple200 and "HollowPurple200") or (useCE and (skillName .. " (CE)") or skillName)
		rt.skillCommitIgnoreEarlyHp = spec.ignoreEarlyHp
		rt.skillCommitIsRanged = (sp.RANGED_COMMIT_SKILLS[skillName] == true) or (skillName == "Divinity" and useCE == true)
		rt.skillCommitAimMode = spec.aimMode
		rt.skillCommitRange = spec.range
		rt.skillCommitKeepGrounded = spec.keepGrounded
		local animSet: { [string]: boolean } = {}
		if type(data) == "table" and type(data.Animations) == "table" then
			for k, v in pairs(data.Animations) do
				local kl = string.lower(tostring(k))
				if string.find(kl, "victim", 1, true) == nil and string.find(kl, "camera", 1, true) == nil and kl ~= "idle" then
					if type(v) == "table" and type(v.Name) == "string" and v.Name ~= "" then
						animSet[string.lower(v.Name)] = true
					end
				end
			end
		end
		rt.skillCommitAnimNames = animSet
	end

	function sp.readStores()
		if GameBridge:IsUiBuildMode() then
			return
		end
		local rsClient = ReplicatedStorage:FindFirstChild("Client")
		local reactFolder = rsClient and rsClient:FindFirstChild("React")
		local interfaces = reactFolder and reactFolder:FindFirstChild("Interfaces")
		if not rt.hudStoreRef then
			local hudIf = interfaces and interfaces:FindFirstChild("HUDInterface")
			local stInst = hudIf and hudIf:FindFirstChild("Store")
			if stInst then
				rt.hudStoreRef = GameBridge:SafeRequireTimed(stInst, 0.2)
			end
		end
		if not rt.hotbarStoreRef then
			local hbIf = interfaces and interfaces:FindFirstChild("HotbarInterface")
			local stInst = hbIf and hbIf:FindFirstChild("Store")
			if stInst then
				rt.hotbarStoreRef = GameBridge:SafeRequireTimed(stInst, 0.2)
			end
		end
	end

	local evalTargetDamageFn: ((any, number) -> (boolean, boolean, string, boolean, boolean))? = nil

	function sp.hasCombatState(stateKey: string): boolean
		return hasActiveState(stateKey)
	end

	local function isInterruptAnimName(low: string): boolean
		return string.find(low, "daburadomain", 1, true) ~= nil
			or string.find(low, "gojospawnanim", 1, true) ~= nil
			or string.find(low, "shadowdig", 1, true) ~= nil
			or string.find(low, "mahoragaroar", 1, true) ~= nil
			or string.find(low, "worldcuttingslashhandsign", 1, true) ~= nil
			or string.find(low, "fingerbearerwombspit", 1, true) ~= nil
			or string.find(low, "weeklyfingerbearerwombland", 1, true) ~= nil
			or string.find(low, "bloodmoondive", 1, true) ~= nil
			or string.find(low, "esovow", 1, true) ~= nil
			or string.find(low, "mahoragawheel", 1, true) ~= nil
			or string.find(low, "rctreset", 1, true) ~= nil
	end

	function sp.isTargetInterruptOpen(target: any): boolean
		if type(target) ~= "table" or not target.model or typeof(target.model) ~= "Instance" then
			return false
		end
		local m = target.model
		if m:FindFirstChild("EsoVowPulse") ~= nil then
			return true
		end
		for _, attrName in ipairs({ "WeeklyGojoRCT", "WeeklyDaburaSign", "WeeklySukunaShrine" }) do
			local v = m:GetAttribute(attrName)
			if v ~= nil and v ~= false then
				return true
			end
		end
		local nc = resolveNpcConstants()
		local actAnim = m:GetAttribute(nc.ActionAnimationAttribute or "NPCActionAnimation")
		if type(actAnim) == "string" and actAnim ~= "" and isInterruptAnimName(string.lower(actAnim)) then
			return true
		end
		local tHum = target.hum or m:FindFirstChildOfClass("Humanoid")
		if tHum then
			local anim = tHum:FindFirstChildOfClass("Animator")
			if anim then
				local okTr, tracks = pcall(anim.GetPlayingAnimationTracks, anim)
				if okTr and type(tracks) == "table" then
					for _, tr in ipairs(tracks) do
						if tr.IsPlaying then
							local animName = (tr.Animation and tr.Animation.Name) or tr.Name or ""
							if isInterruptAnimName(string.lower(animName)) then
								return true
							end
						end
					end
				end
			end
		end
		return false
	end

	function sp.getSpecialContext(ac: any, cc: any, hc: any, target: any, groundY: number, now: number): { [string]: any }
		sp.readStores()
		local char = LocalPlayer and LocalPlayer.Character
		local meter = rt.blackFlashMeter or 0
		local empowered = (rt.empoweredUntil or 0) > Workspace:GetServerTimeNow()
		local hudChantCount = 0
		local hudAwActive = false
		local mahoragaActive = false
		if rt.hudStoreRef and type(rt.hudStoreRef.GetState) == "function" then
			local okS, st = pcall(rt.hudStoreRef.GetState, rt.hudStoreRef)
			if okS and type(st) == "table" then
				if type(st.energyToggled) == "boolean" then
					rt.hudEnergyToggled = st.energyToggled
				end
				if type(st.blackFlashRatio) == "number" and not (st.energyEmpowered == true) and not empowered then
					meter = math.clamp(st.blackFlashRatio, 0, 1) * 100
					rt.blackFlashMeter = meter
				end
				if st.energyEmpowered == true then
					empowered = true
					meter = 100
				elseif st.energyEmpowered == false and (rt.empoweredUntil or 0) <= Workspace:GetServerTimeNow() then
					empowered = false
				end
				if st.awakeningActive == true then
					hudAwActive = true
				end
				if type(st.chantBarRatio) == "number" and st.chantBarRatio > 0 then
					hudChantCount = math.floor(math.clamp(st.chantBarRatio, 0, 1) * 4 + 0.05)
				end
				if st.MahoragaVisible == true then
					mahoragaActive = true
				end
			end
		end
		rt.energyEmpowered = empowered
		local bars = empowered and 6 or math.floor((meter + 0.005) / (100 / 6))
		local lockedSkills: { [string]: boolean } = {}
		if rt.hotbarStoreRef and type(rt.hotbarStoreRef.GetState) == "function" then
			local okH, hst = pcall(rt.hotbarStoreRef.GetState, rt.hotbarStoreRef)
			if okH and type(hst) == "table" then
				if type(hst.EnergyBars) == "number" then
					bars = math.max(bars, hst.EnergyBars)
				end
				if type(hst.LockedSkills) == "table" then
					for k, v in pairs(hst.LockedSkills) do
						if v == true and type(k) == "string" then
							lockedSkills[k] = true
						end
					end
				end
			end
		end
		local agent = (ac and type(ac.CurrentAgent) == "string" and ac.CurrentAgent) or tostring(GameBridge:GetDataKey("Agent") or "")
		local awActive = (ac and ac.AwakeningActive == true)
			or rt.awakeningActive == true
			or hudAwActive == true
			or (char and (char:GetAttribute("Awakened") == true or char:GetAttribute("AwakeningActive") == true)) == true
		-- Strict rule: NEVER inspect or activate Special/Energy in Base; only in Awakening AND after bar turns Black Flash (empowered)
		local allowSpecial = (awActive == true) and (empowered == true)
		local ceSwapLocked = (LocalPlayer ~= nil and (LocalPlayer:GetAttribute("CESwapLock") ~= nil or LocalPlayer:GetAttribute("TojiCESwapLocked") ~= nil)) == true
		if not ceSwapLocked and agent ~= "" then
			local stData = getSkillTreeData()
			if stData and type(stData.LocksCursedEnergy) == "function" then
				local okLk, lk = pcall(stData.LocksCursedEnergy, agent, function(nId)
					return isTreeNodeEnabled(agent, nId)
				end)
				if okLk and lk == true then
					ceSwapLocked = true
				end
			end
		end
		local chantCount = math.max((LocalPlayer and tonumber(LocalPlayer:GetAttribute("GojoNewChantCount"))) or 0, hudChantCount)
		local maxBlueOrbActive = (LocalPlayer and LocalPlayer:GetAttribute("MaxBlueOrb") ~= nil) == true
		local toadCannonReady = (char and char:GetAttribute("GardenToadCannon") ~= nil) == true
		local toadActive = toadCannonReady or ((LocalPlayer and (LocalPlayer:GetAttribute("ToadActive") ~= nil or LocalPlayer:GetAttribute("GammaToad") ~= nil)) == true)
		local gardenCasterActive = (char and char:GetAttribute("ChimeraGardenCaster") ~= nil) == true
		local legDisabled = ((LocalPlayer and LocalPlayer:GetAttribute("IsLegDisabled") == true) or (char and char:GetAttribute("IsLegDisabled") == true)) == true
		local esoDecayReady = false
		if agent == "Eso" and type(target) == "table" and target.model and target.root then
			local stacks = tonumber(target.model:GetAttribute("EsoInfection")) or 0
			if stacks >= 2 then
				local _, myHrp = GameBridge:GetCharacterParts()
				local range = 45
				if not rt.augmentQueryRef and not GameBridge:IsUiBuildMode() then
					local rsShared = ReplicatedStorage:FindFirstChild("Shared")
					local uFolder = rsShared and rsShared:FindFirstChild("Utility")
					local aqInst = uFolder and uFolder:FindFirstChild("AugmentQuery")
					if aqInst then
						rt.augmentQueryRef = GameBridge:SafeRequireTimed(aqInst, 0.2)
					end
				end
				if type(rt.augmentQueryRef) == "table" and type(rt.augmentQueryRef.Has) == "function" then
					local okAq, hasAug = pcall(rt.augmentQueryRef.Has, LocalPlayer, "RevealingOnesHand")
					if okAq and hasAug == true then
						range = 120
					end
				end
				if myHrp and (target.root.Position - myHrp.Position).Magnitude <= range then
					esoDecayReady = true
				end
			end
		end

		-- Detect active FX belonging to us (MaxBlueOrb, GammaToad, Incomplete Shrine)
		local shrineFxActive = false
		local fxFolder = Workspace:FindFirstChild("Effects")
		if fxFolder then
			for _, ch in ipairs(fxFolder:GetChildren()) do
				local low = string.lower(ch.Name)
				if not maxBlueOrbActive and string.find(low, "maxblueorb", 1, true) ~= nil then
					maxBlueOrbActive = true
				end
				if not toadActive and (string.find(low, "gammatoad", 1, true) ~= nil or string.find(low, "toad", 1, true) ~= nil) then
					toadActive = true
				end
				if agent == "Sukuna" and now < (rt.ownIncompleteShrineUntil or 0) and (string.find(low, "shrine", 1, true) ~= nil or string.find(low, "openshrine", 1, true) ~= nil or string.find(low, "borderflames", 1, true) ~= nil) then
					shrineFxActive = true
				end
			end
		end

		local inDomain = false
		local inClash = (rt.domainClashActive and now < (rt.domainClashEndAt or 0)) == true
		if LocalPlayer and (LocalPlayer:GetAttribute("InDomain") ~= nil or LocalPlayer:GetAttribute("DomainOwner") ~= nil) then
			inDomain = true
		end
		if char and (char:GetAttribute("InDomain") ~= nil or char:GetAttribute("DomainActive") ~= nil) then
			inDomain = true
		end

		local shrineWindupDone = (now >= ((rt.ownIncompleteShrineStartAt or 0) + 4.85))
		local shrineWindowActive = (now < (rt.ownIncompleteShrineUntil or 0)) and (shrineWindupDone or shrineFxActive) and (not isCastStateLocked())

		local tHpPct = 100
		local tAirDeltaY = 0
		if target and target.root then
			tHpPct = (target.hp / math.max(target.maxHp or 1, 1)) * 100
			tAirDeltaY = target.root.Position.Y - groundY
		end

		local liveRagdoll = false
		local liveGetUp = false
		if type(target) == "table" and target.model and evalTargetDamageFn then
			local _, _, _, isRag, isGu = evalTargetDamageFn(target, now)
			liveRagdoll = (isRag == true)
			liveGetUp = (isGu == true)
		else
			rt.targetRagdollOrDown = false
			rt.targetGetUpIFrame = false
		end

		local ctx: { [string]: any } = {
			agent = agent,
			awakeningActive = awActive,
			allowSpecial = allowSpecial,
			meter = meter,
			bars = bars,
			energyAttr = (char and char:GetAttribute("Energy") == true) or false,
			energyEmpowered = empowered,
			ceSwapLocked = ceSwapLocked,
			lockedSkills = lockedSkills,
			chantCount = chantCount,
			chantReady = (now >= (rt.slotFailUntil["Chant"] or 0))
				and (now >= (rt.serverFailedAt["Chant"] or 0))
				and ((ac and cc and not isAbilityOnCooldown(ac, cc, "Chant")) or false),
			maxBlueOrbActive = maxBlueOrbActive,
			toadActive = toadActive,
			toadCannonReady = toadCannonReady,
			gardenCasterActive = gardenCasterActive,
			esoDecayReady = esoDecayReady,
			legDisabled = legDisabled,
			shrineWindowActive = shrineWindowActive,
			inDomain = inDomain,
			inClash = inClash,
			targetLowExec = (target and target.isBoss and tHpPct <= 38) or false,
			targetAirDeltaY = tAirDeltaY,
			hudEnergyToggled = rt.hudEnergyToggled,
			targetRagdollOrDown = liveRagdoll,
			targetGetUpIFrame = liveGetUp,
			ccLockMode = (cfg.CCLockMode == true),
			targetInterruptOpen = sp.isTargetInterruptOpen(target),
			reserveBars = 0,
			hotbarFlags = {},
		}

		-- Only inspect hotbar CE variant combos / reserves when Awakened AND Special bar is Black Flash empowered
		local hotbar = hc and hc.CurrentHotbar
		if type(hotbar) == "table" then
			local maxSlots = math.max(#hotbar, 6)
			for slot = 1, maxSlots do
				local entry = hotbar[slot]
				if type(entry) == "table" and entry.Type == "Skill" and not entry.Locked and type(entry.Name) == "string" and entry.Name ~= "" then
					local sName = entry.Name
					local data: any = nil
					if ac and type(ac.GetAbilityData) == "function" then
						local okD, d = pcall(ac.GetAbilityData, ac, sName)
						if okD and type(d) == "table" then
							data = d
						end
					end
					ctx.hotbarFlags[sName] = { slot = slot, entry = entry, data = data }
					if sName == "ImaginaryPurple" and agent == "Gojo" and not isHotbarEntryOnCooldown(entry, data, cc, false) then
						ctx.imagPurpleReady = true
					elseif sName == "MaximumBlue" and agent == "Gojo" then
						ctx.maxBlueReady = not isHotbarEntryOnCooldown(entry, data, cc, false)
					end
					if allowSpecial then
						local ceVar = type(entry.CEVariantSettings) == "table" and entry.CEVariantSettings or {}
						local eSet = type(entry.Settings) == "table" and entry.Settings or {}
						local hs = (type(data) == "table" and type(data.HotbarSettings) == "table") and data.HotbarSettings or {}
						local vRawBars = ceVar.VariantBars or eSet.VariantBars or (type(data) == "table" and data.VariantBars) or hs.VariantBars or hs.Bars
						local vBars = (vRawBars ~= nil) and tonumber(vRawBars) or 0
						local ceCdName = ceVar.CECDName or eSet.CECDName or hs.CECDName
						local vHasCE = (type(ceCdName) == "string" and ceCdName ~= "") or (hs.Variant == true) or (eSet.Variant == true) or (vRawBars ~= nil)
						local ceReady = vHasCE and not isHotbarEntryOnCooldown(entry, data, cc, true)

						if sName == "NewShrine" and agent == "Sukuna" and ceReady and not inDomain and not inClash then
							ctx.newShrineReady = true
							ctx.reserveBars = math.max(ctx.reserveBars, 6)
						elseif sName == "Divinity" and agent == "Sukuna" then
							ctx.fugaReady = ceReady
							if shrineWindowActive and ceReady then
								ctx.reserveBars = math.max(ctx.reserveBars, 3)
							end
						elseif sName == "DismantleNet" and agent == "Sukuna" and ceReady then
							ctx.wcsReady = true
							ctx.reserveBars = math.max(ctx.reserveBars, 4)
						elseif sName == "UnlimitedVoidNew" and agent == "Gojo" and eSet.Variant == true and ceReady and not inDomain and not inClash then
							ctx.void02Ready = true
							ctx.reserveBars = math.max(ctx.reserveBars, 3)
						elseif sName == "MaximumRed" and agent == "Gojo" and ceReady then
							ctx.maxRedCEReady = true
							if maxBlueOrbActive then
								ctx.reserveBars = math.max(ctx.reserveBars, 2)
							end
						elseif sName == "MaximumBlue" and agent == "Gojo" and ceReady then
							ctx.maxRedCEReady = true
							if maxBlueOrbActive then
								ctx.reserveBars = math.max(ctx.reserveBars, 2)
							end
						elseif sName == "Impale" and ceReady then
							ctx.reserveBars = math.max(ctx.reserveBars, 3)
						elseif sName == "TruePotential" and ceReady then
							ctx.reserveBars = math.max(ctx.reserveBars, 3)
						elseif sName == "MeteorRain" and ceReady then
							ctx.reserveBars = math.max(ctx.reserveBars, 4)
						elseif sName == "DontMove" and ceReady then
							ctx.reserveBars = math.max(ctx.reserveBars, 4)
						elseif sName == "SwiftCuts" and ceReady then
							ctx.reserveBars = math.max(ctx.reserveBars, 3)
						elseif (sName == "BloodManipulation" or sName == "MultiPiercingBlood" or sName == "MaxNue") and ceReady then
							ctx.reserveBars = math.max(ctx.reserveBars, 3)
						elseif not isDomainSkillEntry(entry, data) and ceReady and vBars >= 3 then
							ctx.reserveBars = math.max(ctx.reserveBars, vBars)
						end
					end
				end
			end
		end
		if allowSpecial and ctx.agent == "Gojo" and ctx.maxBlueReady and ctx.maxRedCEReady then
			ctx.reserveBars = math.max(ctx.reserveBars, 2)
		end
		return ctx
	end

	function sp.canUseDomainVariant(entry: any, data: any, ctx: { [string]: any }, cc: any): (boolean, number, string)
		if not ctx.allowSpecial or ctx.inDomain or ctx.inClash or ctx.ceSwapLocked then
			return false, 0, ""
		end
		local sName = type(entry) == "table" and entry.Name or ""
		local eSet = (type(entry) == "table" and type(entry.Settings) == "table") and entry.Settings or {}
		if sName == "NewShrine" and ctx.agent == "Sukuna" then
			if (ctx.bars >= 6 or ctx.energyEmpowered) and not isHotbarEntryOnCooldown(entry, data, cc, true) then
				return true, 985, "Incomplete Shrine (BlackFlash)"
			end
			return false, 0, ""
		elseif sName == "UnlimitedVoidNew" and ctx.agent == "Gojo" and eSet.Variant == true then
			if (ctx.bars >= 3 or ctx.energyEmpowered) and not isHotbarEntryOnCooldown(entry, data, cc, true) then
				return true, 915, "0.2s Domain (BlackFlash)"
			end
			return false, 0, ""
		end
		return false, 0, ""
	end

	local RAGDOLL_SAFE_SKILLS: { [string]: boolean } = {
		NewShrine = true,
		Divinity = true,
		DismantleNet = true,
		Dismantle = true,
		Slice = true,
		OldSlice = true,
		Unleashed = true,
		WebCleaveProg = true,
		SukunaFurnace = true,
		MaximumBlue = true,
		MaximumRed = true,
		HollowPurple = true,
		HollowPurpleNew = true,
		HollowPurple200 = true,
		ImaginaryPurple = true,
		UnlimitedVoidNew = true,
		UnlimitedVoid = true,
		LapseBlue = true,
		ReversalRed = true,
		Limitless = true,
		MaximumOutputBlue = true,
		ScorchingStep = true,
		IncinerationBeam = true,
		EmberInsects = true,
		VolcanicEruption = true,
		JogoBeams = true,
		MeteorRain = true,
		JogoHands = true,
		Impale = true,
		SwordOfExtermination = true,
		SkullBreaker = true,
		DivineCombo = true,
		GavelUppercut = true,
		GavelBoom = true,
		GavelExtend = true,
		GavelSpin = true,
		GavelThrows = true,
		Adjourned = true,
		SustainedThrow = true,
		VaultSlash = true,
		SwiftSentence = true,
		Superslash = true,
		SuperCuts = true,
		SuperLionsSong = true,
		FinalVow = true,
		RisingStar = true,
		LionsSong = true,
		QuickdrawProg = true,
		DropKick = true,
		Dropkick = true,
		SweepKick = true,
		GroundPound = true,
		RibBreaker = true,
		TojiRock = true,
		IsohSpin = true,
		BrokenCloudTp = true,
		IsohNCCombo = true,
		IsohPull = true,
		TendrilBarrage = true,
		EsoTendrilBarrage = true,
		BloodRain = true,
		EsoBloodRain = true,
		EsoRotShot = true,
		EsoNeedleVolley = true,
		EsoWaspSting = true,
		EsoWingSweep = true,
		EsoDecay = true,
		BlitzRush = true,
		FingerBearerBlitzRush = true,
		SwallowedFingerBlitzRush = true,
		SwallowedFingerBeam = true,
		SwallowedFingerSpiritBall = true,
		SwallowedFingerBlitz = true,
		SwallowedFingerCELunge = true,
		MegaLeap = true,
		MegaSpin = true,
		MegaBarrage = true,
		MaleniaKick = true,
		MaleniaUpslashDownslash = true,
		WaterfowlDance = true,
		WaterfowlDanceAwaken = true,
		TruePotential = true,
		MaxNue = true,
		DoggyDash = true,
		newNue = true,
		ShadowDig = true,
		BullAttack = true,
		CorruptedDogs = true,
		ChimeraShadowGarden = true,
		ChimeraGardenRecast = true,
		Elephant = true,
		FrostCombo = true,
		FrostCalm = true,
		FrostCalmMax = true,
		IceDaggers = true,
		IceFormation = true,
		Icefall = true,
		UraumeIceSkate = true,
		IceSheet = true,
		Iceberg = true,
		BloodManipulation = true,
		MultiPiercingBlood = true,
		CursedSweep = true,
		ShinjukuBeatdown = true,
		YujiPillar = true,
		SoulShrine = true,
		CyberwareMalfunction = true,
		Flatline = true,
		Cyberpsychosis = true,
		Gridlock = true,
		KillingIntent = true,
		DaburaTechniqueReversal = true,
		BeyondLight = true,
		SuperBlackHole = true,
		KechizuBloodSpit = true,
		KechizuBloodBeam = true,
		KechizuBloodRush = true,
		MiniUzumaki = true,
		KenjakuCurse = true,
		NailVolley = true,
		RisingHammer = true,
		NailDown = true,
		Facebreaker = true,
		RezeBombsAway = true,
		RezeSkip = true,
		RezeFirestarter = true,
		RezeHoldStill = true,
		RezeFingers = true,
		RezeLeg = true,
		RezeHead = true,
		RezeFestival = true,
		SeniorRed = true,
		SeniorBlue = true,
		SeniorPurple = true,
		SeniorDomain = true,
		PolyAI = true,
		WorldCuttingSlam = true,
		AmericanFuga = true,
		BenevolentShrine = true,
		CarInCat = true,
		WatchOut = true,
		BoxingGlove = true,
		SlapHand = true,
		SlipperyFloor = true,
		SuperJump = true,
		CursedCross = true,
		QueensGrasp = true,
		CursedFlurry = true,
		SteelBreaker = true,
		ThinIceBreaker = true,
		CursedSpiral = true,
		CursedBarrage = true,
		DivergentExplosion = true,
		Dissect = true,
		Beatdown = true,
		Uppershot = true,
	}

	local RAGDOLL_WHIFF_SKILLS: { [string]: boolean } = {
		Fool = true,
		ComboOnslaught = true,
		InfinityBeatdown = true,
		AwakenedRedReversal = true,
		HigurumaExecution = true,
		TojiDashHit = true,
		SwallowedFingerStompyGrab = true,
		MaleniaGrab = true,
		UnderArrest = true,
		Defibrillator = true,
		RuthlessCrush = true,
		DivergentKick = true,
		OrderInTheCourt = true,
		SummaryJudgment = true,
		CapitalPunishment = true,
	}

	local RAGDOLL_BYPASS_TAGS: { [string]: boolean } = {
		IgnoreRagdoll = true,
		RemoveRagdoll = true,
		UppercutRagdollBypasser = true,
		DownedBounce = true,
		HitRagdollKnockbackDistance = true,
		IsDomain = true,
	}

	local function tableHasRagdollBypassTag(tbl: any, depth: number?): boolean
		if type(tbl) ~= "table" then
			return false
		end
		local d = depth or 0
		for k, v in pairs(tbl) do
			if type(k) == "string" and RAGDOLL_BYPASS_TAGS[k] then
				if k == "HitRagdollKnockbackDistance" then
					if v ~= nil and v ~= false then
						return true
					end
				elseif v == true then
					return true
				end
			elseif type(v) == "string" and RAGDOLL_BYPASS_TAGS[v] then
				return true
			elseif d < 2 and type(v) == "table" then
				if tableHasRagdollBypassTag(v, d + 1) then
					return true
				end
			end
		end
		return false
	end

	function sp.isSkillRagdollSafe(skillName: string, entry: any, data: any, wantEnergy: boolean, isPurple200: boolean): boolean
		if isPurple200 == true or isDomainSkillEntry(entry, data) then
			return true
		end
		if RAGDOLL_WHIFF_SKILLS[skillName] then
			return false
		end
		if skillName == "DontMove" and wantEnergy == true then
			return true
		end
		if RAGDOLL_SAFE_SKILLS[skillName] then
			return true
		end
		if type(data) == "table" then
			if tableHasRagdollBypassTag(data)
				or tableHasRagdollBypassTag(data.CombatTags)
				or tableHasRagdollBypassTag(data.CutTags)
				or tableHasRagdollBypassTag(data.FinalCutTags)
				or tableHasRagdollBypassTag(data.HitSettings)
				or tableHasRagdollBypassTag(data.PvE)
			then
				return true
			end
			if type(data.Player) == "table" then
				if tableHasRagdollBypassTag(data.Player) or tableHasRagdollBypassTag(data.Player.CombatTags) then
					return true
				end
			end
		end
		if type(entry) == "table" and tableHasRagdollBypassTag(entry.Settings) then
			return true
		end
		return false
	end

	local function scoreSlotCandidateInner(slot: number, entry: any, data: any, ctx: { [string]: any }, cc: any, now: number): { [string]: any }?
		local sName = entry.Name
		if sName == "CursedEnergy" or sName == "Chant" then
			return nil
		end
		if ctx.legDisabled and (sName == "LightspeedKick" or sName == "LimitBreaker") then
			return nil
		end
		if type(ctx.lockedSkills) == "table" and ctx.lockedSkills[sName] == true then
			return nil
		end
		if type(ctx.agent) == "string" and ctx.agent ~= "" then
			local stData = getSkillTreeData()
			if stData and type(stData.LocksSkill) == "function" then
				local okLs, isLocked = pcall(stData.LocksSkill, ctx.agent, sName, function(nId)
					return isTreeNodeEnabled(ctx.agent, nId)
				end)
				if okLs and isLocked == true then
					return nil
				end
			end
		end
		if sName == "EsoDecay" and not ctx.esoDecayReady then
			return nil
		end

		if isDomainSkillEntry(entry, data) then
			local allowDom, domScore, domLabel = sp.canUseDomainVariant(entry, data, ctx, cc)
			if not allowDom then
				return nil
			end
			return {
				slot = slot,
				entry = entry,
				data = data,
				skillName = sName,
				score = domScore,
				wantEnergy = true,
				groundRequired = true,
				isPurple200 = false,
				label = domLabel,
			}
		end

		local ceVar = type(entry.CEVariantSettings) == "table" and entry.CEVariantSettings or {}
		local eSet = type(entry.Settings) == "table" and entry.Settings or {}
		local hs = (type(data) == "table" and type(data.HotbarSettings) == "table") and data.HotbarSettings or {}
		local ceCdName = ceVar.CECDName or eSet.CECDName or hs.CECDName
		local rawBars = ceVar.VariantBars or eSet.VariantBars or (type(data) == "table" and data.VariantBars) or hs.VariantBars or hs.Bars
		local hasCE = (type(ceCdName) == "string" and ceCdName ~= "") or (hs.Variant == true) or (eSet.Variant == true) or (rawBars ~= nil)
		local isTojiSwap = (ceCdName == "GunWeapon" or ceCdName == "SoulSplit" or ceCdName == "SoulSplitKatana" or ceCdName == "PlayfulCloud" or ceCdName == "Brokencloud" or ceCdName == "Inverted Spear" or ceCdName == "Fists")
		local reqBars = (rawBars ~= nil) and tonumber(rawBars) or (isTojiSwap and 0 or 2)
		local baseReady = not isHotbarEntryOnCooldown(entry, data, cc, false)
		local ceReady = (ctx.allowSpecial == true) and hasCE and (not ctx.ceSwapLocked) and not isHotbarEntryOnCooldown(entry, data, cc, true)
		local groundReq = (sp.GROUND_ONLY_SKILLS[sName] == true)
			or (type(data) == "table" and (data.NoAir == true or data.GroundedOnly == true))
		if sName == "IceSheet" then
			local myChar = LocalPlayer and LocalPlayer.Character
			if myChar and myChar:GetAttribute("IceSheetWall") ~= nil then
				groundReq = false
			end
		elseif sName == "IceFormation" and isTreeNodeEnabled("Uraume", "Node4") then
			groundReq = false
		elseif sName == "RuthlessCrush" and isTreeNodeEnabled("Yuta", "Node8") then
			groundReq = false
		end

		if sp.GROUND_SHORT_RANGE_SKILLS[sName] and ctx.targetAirDeltaY > 22 then
			return nil
		end

		-- === SUKUNA RULES ===
		if ctx.agent == "Sukuna" then
			if sName == "Divinity" then
				if ctx.allowSpecial and ctx.shrineWindowActive and ceReady then
					return {
						slot = slot, entry = entry, data = data, skillName = sName,
						score = 1000, wantEnergy = true, groundRequired = false, isPurple200 = false,
						label = "Fuga (In Shrine Combo!)",
					}
				end
				-- NEVER cast empty Fuga outside Incomplete Shrine; use 0-bar Kamutoke instead
				if baseReady then
					return {
						slot = slot, entry = entry, data = data, skillName = sName,
						score = ctx.newShrineReady and 690 or 760, wantEnergy = false, groundRequired = false, isPurple200 = false,
						label = "Kamutoke (Safe Lightning)",
					}
				end
				return nil
			elseif sName == "DismantleNet" then
				if ctx.allowSpecial and ceReady then
					return {
						slot = slot, entry = entry, data = data, skillName = sName,
						score = ctx.newShrineReady and 610 or 940, wantEnergy = true, groundRequired = false, isPurple200 = false,
						label = "World Cutting Slash (BlackFlash)",
					}
				elseif baseReady then
					return {
						slot = slot, entry = entry, data = data, skillName = sName,
						score = 710, wantEnergy = false, groundRequired = false, isPurple200 = false,
						label = "Dismantle Net",
					}
				end
				return nil
			end
		end

		-- === GOJO RULES ===
		if ctx.agent == "Gojo" and ctx.awakeningActive then
			if sName == "ImaginaryPurple" then
				if not baseReady then
					return nil
				end
				if ctx.chantCount >= 4 then
					return {
						slot = slot, entry = entry, data = data, skillName = sName,
						score = 1000, wantEnergy = false, groundRequired = true, isPurple200 = true,
						label = "200% Hollow Purple (4/4 Chants)",
					}
				elseif ctx.chantReady and not ctx.targetLowExec then
					-- Hold Slot 3 while Chant charges to 4/4
					return nil
				else
					return {
						slot = slot, entry = entry, data = data, skillName = sName,
						score = 815, wantEnergy = false, groundRequired = false, isPurple200 = false,
						label = "Imaginary Purple",
					}
				end
			elseif sName == "MaximumRed" then
				if ctx.allowSpecial and ctx.maxBlueOrbActive and ceReady then
					return {
						slot = slot, entry = entry, data = data, skillName = sName,
						score = 970, wantEnergy = true, groundRequired = false, isPurple200 = false,
						label = "Maximum Red -> Blue Orb!",
					}
				elseif ctx.allowSpecial and ceReady and (not ctx.maxBlueReady) then
					return {
						slot = slot, entry = entry, data = data, skillName = sName,
						score = 835, wantEnergy = true, groundRequired = false, isPurple200 = false,
						label = "Maximum Red (BlackFlash)",
					}
				elseif baseReady and not ctx.maxBlueReady then
					return {
						slot = slot, entry = entry, data = data, skillName = sName,
						score = 760, wantEnergy = false, groundRequired = false, isPurple200 = false,
						label = "Reversal Red",
					}
				end
				return nil
			elseif sName == "MaximumBlue" then
				-- Note: MaximumRed is the 2-bar CE Variant on Slot 1 MaximumBlue!
				if ctx.allowSpecial and ctx.maxBlueOrbActive and ceReady then
					return {
						slot = slot, entry = entry, data = data, skillName = sName,
						score = 970, wantEnergy = true, groundRequired = false, isPurple200 = false,
						label = "Maximum Red -> Blue Orb!",
					}
				elseif baseReady then
					return {
						slot = slot, entry = entry, data = data, skillName = sName,
						score = (ctx.allowSpecial and ceReady) and 945 or 840,
						wantEnergy = false, groundRequired = false, isPurple200 = false,
						label = "Maximum Blue (Orb)",
					}
				elseif ctx.allowSpecial and ceReady and (now - (rt.lastMaxBlueCastAt or 0)) > 1.8 then
					return {
						slot = slot, entry = entry, data = data, skillName = sName,
						score = 835, wantEnergy = true, groundRequired = false, isPurple200 = false,
						label = "Maximum Red (BlackFlash)",
					}
				end
				return nil
			end
		end

		-- === CHARACTER SPECIAL PRIORITY OVERRIDES ===
		if sName == "Impale" and hasCE then
			if ctx.allowSpecial and ceReady then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 950, wantEnergy = true, groundRequired = groundReq, isPurple200 = false,
					label = "Mahoraga World Cutting Slash",
				}
			elseif baseReady then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 710, wantEnergy = false, groundRequired = groundReq, isPurple200 = false,
					label = "Impale",
				}
			end
			return nil
		elseif sName == "TruePotential" and hasCE then
			if ctx.allowSpecial and ceReady then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 960, wantEnergy = true, groundRequired = groundReq, isPurple200 = false,
					label = "True Potential (8 Black Flash)",
				}
			elseif baseReady then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 700, wantEnergy = false, groundRequired = groundReq, isPurple200 = false,
					label = "True Potential",
				}
			end
			return nil
		elseif sName == "DontMove" and hasCE then
			if ctx.allowSpecial and ceReady then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 965, wantEnergy = true, groundRequired = groundReq, isPurple200 = false,
					label = "Pure Love (BlackFlash)",
				}
			elseif baseReady then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 720, wantEnergy = false, groundRequired = groundReq, isPurple200 = false,
					label = "Cursed Speech",
				}
			end
			return nil
		elseif sName == "MeteorRain" and hasCE then
			if ctx.allowSpecial and ceReady then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 955, wantEnergy = true, groundRequired = true, isPurple200 = false,
					label = "Maximum: Meteor (BlackFlash)",
				}
			elseif baseReady then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 710, wantEnergy = false, groundRequired = true, isPurple200 = false,
					label = "Meteor Rain",
				}
			end
			return nil
		elseif sName == "SwiftCuts" and hasCE then
			if ctx.allowSpecial and ceReady then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 920, wantEnergy = true, groundRequired = groundReq, isPurple200 = false,
					label = "Swift Cuts (BlackFlash)",
				}
			elseif baseReady then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 725, wantEnergy = false, groundRequired = groundReq, isPurple200 = false,
					label = "Swift Cuts",
				}
			end
			return nil
		elseif sName == "HigurumaExecution" and baseReady then
			return {
				slot = slot, entry = entry, data = data, skillName = sName,
				score = ctx.targetLowExec and 995 or 935, wantEnergy = false, groundRequired = groundReq, isPurple200 = false,
				label = "Executioner's Sword",
			}
		elseif sName == "SnakeAttack" and (ctx.toadActive or ctx.toadCannonReady) and baseReady then
			return {
				slot = slot, entry = entry, data = data, skillName = sName,
				score = 930, wantEnergy = false, groundRequired = groundReq, isPurple200 = false,
				label = "Gamma Toad Cannon",
			}
		elseif sName == "SustainedThrow" and baseReady then
			local myChar = LocalPlayer and LocalPlayer.Character
			if myChar and myChar:GetAttribute("HigurumaSustainedOut") ~= nil then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 935, wantEnergy = false, groundRequired = false, isPurple200 = false,
					label = "Sustained Recast",
				}
			end
		elseif sName == "Superslash" and baseReady then
			return {
				slot = slot, entry = entry, data = data, skillName = sName,
				score = 915, wantEnergy = false, groundRequired = groundReq, isPurple200 = false,
				label = "Superslash (Chain)",
			}
		elseif sName == "NailVolley" and hasCE then
			local sinceVolley = now - (rt.nailVolleyCastAt or 0)
			if ctx.allowSpecial and ceReady and sinceVolley >= 0.65 and sinceVolley <= 12.0 then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 945, wantEnergy = true, groundRequired = groundReq, isPurple200 = false,
					label = "Detonate Nails (Combo!)",
				}
			elseif baseReady then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 875, wantEnergy = false, groundRequired = groundReq, isPurple200 = false,
					label = "Nail Volley",
				}
			end
			return nil
		elseif sName == "MaxNue" and hasCE then
			if ctx.allowSpecial and ceReady then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 940, wantEnergy = true, groundRequired = groundReq, isPurple200 = false,
					label = "Summon Agito (BlackFlash)",
				}
			elseif baseReady then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 845, wantEnergy = false, groundRequired = groundReq, isPurple200 = false,
					label = "Thunder Calamity",
				}
			end
			return nil
		elseif isTojiSwap then
			if baseReady then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 735, wantEnergy = false, groundRequired = groundReq, isPurple200 = false,
					label = tostring(entry.DisplayName or sName),
				}
			elseif ctx.allowSpecial and ceReady then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 785, wantEnergy = true, groundRequired = groundReq, isPurple200 = false,
					label = tostring(hs.VariantName or entry.DisplayName or sName) .. " (Swap)",
				}
			end
			return nil
		elseif (sName == "Hairpin" or sName == "Resonance" or sName == "Detonate") and baseReady and (now - (rt.nailVolleyCastAt or 0)) <= 6.5 then
			return {
				slot = slot, entry = entry, data = data, skillName = sName,
				score = 940, wantEnergy = false, groundRequired = groundReq, isPurple200 = false,
				label = sName .. " (Nail Combo)",
			}
		elseif (sName == "IncinerationBeam" or sName == "FrostCalm" or sName == "FrostCalmMax" or sName == "IceSheet") and baseReady then
			return {
				slot = slot, entry = entry, data = data, skillName = sName,
				score = 865, wantEnergy = false, groundRequired = groundReq, isPurple200 = false,
				label = tostring(entry.DisplayName or sName),
			}
		elseif sName == "KillingIntent" or sName == "Batto" or sName == "BloodManipulation" or sName == "MultiPiercingBlood" then
			if ctx.allowSpecial and ceReady then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 905, wantEnergy = true, groundRequired = groundReq, isPurple200 = false,
					label = tostring(entry.DisplayName or sName) .. " (BlackFlash)",
				}
			elseif baseReady then
				return {
					slot = slot, entry = entry, data = data, skillName = sName,
					score = 890, wantEnergy = false, groundRequired = groundReq, isPurple200 = false,
					label = tostring(entry.DisplayName or sName),
				}
			end
			return nil
		end

		-- === GENERIC CE VARIANT + STANDARD SKILLS (Awakened + BlackFlash ONLY) ===
		if ctx.allowSpecial and ceReady then
			return {
				slot = slot, entry = entry, data = data, skillName = sName,
				score = (reqBars >= 3 and (860 + reqBars * 15) or 795),
				wantEnergy = true,
				groundRequired = groundReq,
				isPurple200 = false,
				label = tostring(hs.VariantName or ceVar.VariantName or entry.DisplayName or sName) .. " (BlackFlash)",
			}
		end

		if baseReady then
			local cursorBonus = (slot == rt.skillSlotCursor) and 6 or 0
			local rangedBonus = sp.CAMERA_AIM_SKILLS[sName] and 30 or 0
			return {
				slot = slot, entry = entry, data = data, skillName = sName,
				score = 720 + rangedBonus + cursorBonus - (groundReq and 5 or 0),
				wantEnergy = false,
				groundRequired = groundReq,
				isPurple200 = false,
				label = tostring(entry.DisplayName or sName),
			}
		end
		return nil
	end

	local CC_LOCK_SKILLS: { [string]: boolean } = {
		FrostCalmMax = true,
		FrostCalm = true,
		IceSheet = true,
		Iceberg = true,
		DontMove = true,
		LapseBlue = true,
		SuperBlackHole = true,
		TruePotential = true,
		HigurumaExecution = true,
		WebCleaveProg = true,
	}

	function sp.scoreSlotCandidate(slot: number, entry: any, data: any, ctx: { [string]: any }, cc: any, now: number): { [string]: any }?
		local cand = scoreSlotCandidateInner(slot, entry, data, ctx, cc, now)
		if not cand then
			return nil
		end
		if cand.hasCEVariant == nil then
			local ceVar = (type(entry) == "table" and type(entry.CEVariantSettings) == "table") and entry.CEVariantSettings or {}
			local eSet = (type(entry) == "table" and type(entry.Settings) == "table") and entry.Settings or {}
			local hs = (type(data) == "table" and type(data.HotbarSettings) == "table") and data.HotbarSettings or {}
			local ceCdName = ceVar.CECDName or eSet.CECDName or hs.CECDName
			local rawBars = ceVar.VariantBars or eSet.VariantBars or (type(data) == "table" and data.VariantBars) or hs.VariantBars or hs.Bars
			cand.hasCEVariant = (type(ceCdName) == "string" and ceCdName ~= "")
				or (hs.Variant == true)
				or (eSet.Variant == true)
				or (rawBars ~= nil)
				or isDomainSkillEntry(entry, data)
		end
		if ctx and ctx.targetRagdollOrDown == true then
			if not sp.isSkillRagdollSafe(cand.skillName, entry, data, cand.wantEnergy == true, cand.isPurple200 == true) then
				return nil
			end
		end
		if ctx and ctx.ccLockMode == true then
			if CC_LOCK_SKILLS[cand.skillName] then
				if cand.skillName == "DontMove" and not cand.wantEnergy then
					cand.score = (cand.score or 0) + 135
				else
					cand.score = (cand.score or 0) + 165
				end
			end
			if ctx.targetInterruptOpen == true then
				cand.score = (cand.score or 0) + 180
			end
		end
		return cand
	end

	function sp.selectBestHotbarAction(hc: any, ac: any, cc: any, ctx: { [string]: any }, now: number): { [string]: any }?
		local hotbar = hc and hc.CurrentHotbar
		if type(hotbar) ~= "table" then
			return nil
		end
		local maxSlots = math.max(#hotbar, 6)
		local best: { [string]: any }? = nil
		for slot = 1, maxSlots do
			local entry = hotbar[slot]
			if type(entry) == "table" and (entry.Type == "Skill" or entry.Type == "Tool") and not entry.Locked and type(entry.Name) == "string" and entry.Name ~= "" then
				if now >= (rt.slotFailUntil[slot] or 0) and now >= (rt.serverFailedAt[entry.Name] or 0) then
					local data: any = nil
					if entry.Type == "Skill" and ac and type(ac.GetAbilityData) == "function" then
						local okD, d = pcall(ac.GetAbilityData, ac, entry.Name)
						if okD and type(d) == "table" then
							data = d
						end
					end
					local cand: { [string]: any }? = nil
					if entry.Type == "Skill" then
						cand = sp.scoreSlotCandidate(slot, entry, data, ctx, cc, now)
					elseif not isHotbarEntryOnCooldown(entry, nil, cc, false) then
						cand = {
							slot = slot,
							entry = entry,
							data = nil,
							skillName = entry.Name,
							score = 710,
							wantEnergy = false,
							groundRequired = false,
							isPurple200 = false,
							label = tostring(entry.DisplayName or entry.Name),
						}
					end
					if cand and (not best or cand.score > best.score) then
						best = cand
					end
				end
			end
		end
		return best
	end

	function sp.syncEnergyState(ac: any, cc: any, wantEnergy: boolean, allowSpecial: boolean, now: number): (boolean, boolean)
		local char = LocalPlayer and LocalPlayer.Character
		local curEnergy = (char and char:GetAttribute("Energy") == true) or false
		if rt.pendingCeExpected ~= nil and now < (rt.pendingCeSyncUntil or 0) then
			if curEnergy == rt.pendingCeExpected then
				rt.pendingCeSyncUntil = 0
				rt.pendingCeExpected = nil
			else
				return false, false
			end
		elseif rt.pendingCeExpected ~= nil then
			rt.pendingCeSyncUntil = 0
			rt.pendingCeExpected = nil
		end
		local targetWant = (wantEnergy == true) and (allowSpecial == true)
		if curEnergy == targetWant then
			return (wantEnergy ~= true) or (allowSpecial == true), false
		end
		if targetWant and LocalPlayer and LocalPlayer:GetAttribute("CESwapLock") ~= nil then
			return false, false
		end
		local ceOnCd = false
		if cc and type(cc.Check) == "function" then
			local okCd, onCd = pcall(cc.Check, cc, "CursedEnergy")
			if okCd and onCd == true then
				ceOnCd = true
			end
		end
		if wantEnergy and not allowSpecial then
			-- Absolute guard: NEVER turn Special ON in Base or before Special bar is Black Flash empowered
			if (curEnergy or rt.hudEnergyToggled == true) and ac and type(ac.ActivateAbility) == "function" and (not ceOnCd) and (now - (rt.lastEnergyToggleAt or 0)) >= 0.56 then
				local okTog, resTog = pcall(ac.ActivateAbility, ac, "CursedEnergy")
				if okTog and resTog == true then
					rt.lastEnergyToggleAt = now
					rt.pendingCeExpected = false
					rt.pendingCeSyncUntil = now + 0.35
				end
			end
			return false, false
		end
		if not ac or type(ac.ActivateAbility) ~= "function" then
			return false, false
		end
		if ceOnCd or (now - (rt.lastEnergyToggleAt or 0)) < 0.56 then
			return false, false
		end
		local okTog, resTog = pcall(ac.ActivateAbility, ac, "CursedEnergy")
		if okTog and resTog == true then
			rt.lastEnergyToggleAt = now
			rt.pendingCeExpected = targetWant
			rt.pendingCeSyncUntil = now + 0.35
			return false, true
		end
		return false, false
	end

	function sp.getTargetAimPart(target: any): BasePart?
		if type(target) ~= "table" then
			return nil
		end
		local hb = target.hurtbox
		if hb and typeof(hb) == "Instance" and hb:IsA("BasePart") and hb.Parent then
			return hb
		end
		local model = target.model
		if model and typeof(model) == "Instance" and model:IsA("Model") then
			local nc = resolveNpcConstants()
			local h = model:FindFirstChild(nc.HurtboxName or "NPCHurtbox")
			if h and h:IsA("BasePart") then
				target.hurtbox = h
				return h
			end
		end
		return target.root
	end

	local function evaluateTargetDamageabilityInner(target: any, now: number): (boolean, boolean, string, boolean, boolean)
		if type(target) ~= "table" or not target.model or typeof(target.model) ~= "Instance" then
			return false, false, "", false, false
		end
		local model = target.model
		local hum = target.hum or model:FindFirstChildOfClass("Humanoid")
		local nc = resolveNpcConstants()

		if rt.targetDownModel ~= model then
			rt.targetDownModel = model
			rt.targetWasRagdolled = false
			rt.targetRagdollAt = 0
			rt.targetGetUpIFrameUntil = 0
		end

		if model:GetAttribute(nc.HideHealthAttribute or "NPCHideHealth") == true then
			return true, true, "Target Hidden", false, false
		end
		if model:GetAttribute("WeeklySukunaHidden") == true then
			return true, true, "Boss Hidden", false, false
		end
		if model:GetAttribute("WeeklySukunaOverlap") == true then
			return true, true, "Boss Phase Overlap", false, false
		end
		if model:GetAttribute(nc.AwakeningActivatingAttribute or "NPCAwakeningActivating") == true then
			return true, true, "Boss Awakening", false, false
		end
		if model:GetAttribute(nc.BossBarHeldAttribute or "NPCBossBarHeld") == true then
			return true, true, "Boss Phase Lock", false, false
		end
		if model:GetAttribute("WeeklyGojoEntering") == true then
			return true, true, "Gojo Entering", false, false
		end
		if model:GetAttribute("DaburaSecondPhase") == true or model:GetAttribute("EsoSecondPhase") == true then
			return true, true, "Boss Phase Transition", false, false
		end
		if rt.activeMapKind == "Christmas" and (
			model:GetAttribute("Untargetable") ~= nil
			or model:GetAttribute("PVEPhaseActive") == true
			or model:GetAttribute("KrampusChainStorm") ~= nil
		) then
			return true, true, "Boss Phase/Untargetable", false, false
		end
		if model:GetAttribute("Grabbed") == true then
			return true, true, "Target Grabbed", false, false
		end

		local sr = tonumber(model:GetAttribute(nc.SpawnRiftAttribute or "NPCSpawnRift"))
		if sr and sr > 0 then
			local okT, srvNow = pcall(Workspace.GetServerTimeNow, Workspace)
			if okT and type(srvNow) == "number" then
				local dtSpawn = srvNow - sr
				if dtSpawn >= -0.25 and dtSpawn <= 0.90 then
					return true, true, "Spawn I-Frames", false, false
				end
			end
		end

		for _, attrName in ipairs({ "GetUpIFrame", "gFr" }) do
			if model:GetAttribute(attrName) == true then
				return true, true, "Target GetUp/Evasive I-Frame", false, true
			end
		end
		for _, attrName in ipairs({ "IFrames", "TrueIFrame", "Godmode", "TeleportIFrame", "fr", "tFr", "god.", "tpFr" }) do
			if model:GetAttribute(attrName) == true then
				return true, true, "Target I-Frames", false, false
			end
		end

		local isRagdoll = (model:GetAttribute("Ragdoll") == true)
			or (hum ~= nil and hum:GetAttribute("Ragdoll") == true)
			or (model:GetAttribute("BoneRagdollRoot") ~= nil and model:GetAttribute("BoneRagdollRoot") ~= false)
		if not isRagdoll and type(model.HasTag) == "function" then
			local okTag, hasBR = pcall(model.HasTag, model, "BoneRagdoll")
			if okTag and hasBR == true then
				isRagdoll = true
			end
		end
		if not isRagdoll and hum then
			local okSt, hState = pcall(hum.GetState, hum)
			if okSt and (
				hState == Enum.HumanoidStateType.Ragdoll
				or hum.PlatformStand == true
			) then
				isRagdoll = true
			end
		end

		if isRagdoll then
			rt.targetWasRagdolled = true
			rt.targetRagdollAt = now
			return false, false, "Target Downed/Ragdoll", true, false
		end
		rt.targetWasRagdolled = false
		return false, false, "", false, false
	end

	function sp.evaluateTargetDamageability(target: any, now: number): (boolean, boolean, string, boolean, boolean)
		local holdSkills, holdAll, reason, isRag, isGu = evaluateTargetDamageabilityInner(target, now)
		rt.targetHoldSkills = holdSkills == true
		rt.targetHoldAllAttacks = holdAll == true
		rt.targetHoldReason = reason or ""
		rt.targetRagdollOrDown = isRag == true
		rt.targetGetUpIFrame = isGu == true
		return holdSkills, holdAll, reason, isRag, isGu
	end

	evalTargetDamageFn = sp.evaluateTargetDamageability

	function sp.aimCameraLineThroughChar(_hrp: BasePart, _aimPos: Vector3, _cam: Camera?)
		-- Camera aimbot intentionally removed; silent skill hooks & body orientation handle tracking
	end

	function sp.aimForTarget(hrp: BasePart, target: any, _aimMode: string, _isPurple200: boolean?, _skillName: string?)
		local aimPart = sp.getTargetAimPart(target)
		if not hrp or not aimPart then
			return
		end
		local tPos = aimPart.Position
		local aimPos = tPos + Vector3.new(0, aimPart.Size.Y * 0.14, 0)
		if not hrp.Anchored then
			local flatLook = Vector3.new(aimPos.X, hrp.Position.Y, aimPos.Z)
			if (flatLook - hrp.Position).Magnitude > 0.1 then
				hrp.CFrame = CFrame.lookAt(hrp.Position, flatLook)
			end
		end
	end

	function sp.snapGroundedForCast(hrp: BasePart, hum: Humanoid, target: any, groundY: number): boolean
		if rt.lastHoverActive then
			destroyHoverStabilizer()
		end
		local hipOffset = (hum.HipHeight > 0 and (hrp.Size.Y * 0.5 + hum.HipHeight)) or 3.0
		local standY = math.clamp(groundY + hipOffset, groundY + 2.2, groundY + 4.2)
		if hum.FloorMaterial ~= Enum.Material.Air and math.abs(hrp.Position.Y - standY) <= 4.5 then
			rt.groundSnapAt = 0
			return true
		end
		local aimPart = sp.getTargetAimPart(target)
		local destX, destZ = hrp.Position.X, hrp.Position.Z
		if aimPart then
			local tPos = aimPart.Position
			local flat = Vector3.new(hrp.Position.X - tPos.X, 0, hrp.Position.Z - tPos.Z)
			local dHoriz = flat.Magnitude
			local dir = dHoriz > 0.2 and flat.Unit or Vector3.new(0, 0, 1)
			local desiredHoriz = math.clamp(dHoriz, 6.0, 26.0)
			destX = tPos.X + dir.X * desiredHoriz
			destZ = tPos.Z + dir.Z * desiredHoriz
		end
		local rp = RaycastParams.new()
		rp.FilterType = Enum.RaycastFilterType.Exclude
		local exList: { Instance } = { hrp.Parent :: Instance }
		for _, fn in ipairs({ "Living", "Effects", "Debris", "HitboxParts", "Projectiles" }) do
			local f = Workspace:FindFirstChild(fn)
			if f then
				table.insert(exList, f)
			end
		end
		rp.FilterDescendantsInstances = exList
		local rayHit = Workspace:Raycast(Vector3.new(destX, groundY + 14, destZ), Vector3.new(0, -60, 0), rp)
		local destGroundY = rayHit and rayHit.Position.Y or groundY
		standY = math.clamp(destGroundY + hipOffset, destGroundY + 2.2, destGroundY + 3.6)
		local now = os.clock()
		if (rt.groundSnapAt or 0) > 0 then
			local snapAge = now - rt.groundSnapAt
			if snapAge >= 0.04 and snapAge <= 0.45 and math.abs(hrp.Position.Y - standY) <= 2.4 then
				rt.groundSnapAt = 0
				return true
			elseif snapAge > 0.45 then
				rt.groundSnapAt = 0
			end
		end
		local destPos = Vector3.new(destX, standY, destZ)
		local lookTarget = aimPart and Vector3.new(aimPart.Position.X, destPos.Y, aimPart.Position.Z) or (destPos + Vector3.new(0, 0, -1))
		teleportZeroVel(hrp, CFrame.lookAt(destPos, lookTarget), false, true)
		pcall(hum.ChangeState, hum, Enum.HumanoidStateType.Landed)
		if hum.FloorMaterial ~= Enum.Material.Air then
			rt.groundSnapAt = 0
			return true
		end
		if (rt.groundSnapAt or 0) <= 0 then
			rt.groundSnapAt = now
		end
		return false
	end

	local EXCLUDED_CHAR_HIGHLIGHTS: { [string]: boolean } = {
		WeeklyGojoRedReturn = true,
		SukunasFingerRim = true,
		VolatileFuseHighlight = true,
		WardenModifierHighlight = true,
	}

	function sp.hasDominantRedCharHighlight(char: Model?, ac: any, now: number): boolean
		if not char then
			return false
		end
		local isRedReturnTargetWindow = false
		if rt.activeMapKind == "Gojo" and now >= (rt.skillCommitUntil or 0) and not (ac and ac.CastingAbility ~= nil and ac.CastingAbility ~= false) and not isSoftCombatStateProtected() then
			local fxFolder = Workspace:FindFirstChild("Effects")
			if fxFolder then
				for _, fxCh in ipairs(fxFolder:GetChildren()) do
					if fxCh.Name == "WeeklyBossBolt" and fxCh:FindFirstChildWhichIsA("Trail", true) ~= nil then
						isRedReturnTargetWindow = true
						break
					end
				end
			end
		end
		for _, mc in ipairs(char:GetChildren()) do
			if mc:IsA("Highlight") and mc.Enabled and not EXCLUDED_CHAR_HIGHLIGHTS[mc.Name] then
				local oc = mc.OutlineColor
				local fc = mc.FillColor
				local redOutline = (oc.R > 0.65 and oc.G < 0.35 and oc.B < 0.35 and mc.OutlineTransparency < 0.95)
				local redFill = (fc.R > 0.65 and fc.G < 0.35 and fc.B < 0.35 and mc.FillTransparency < 0.95)
				if redOutline or redFill then
					local isRedReturnTargetMarker = isRedReturnTargetWindow
						and redOutline
						and mc.FillTransparency >= 0.70
						and mc.DepthMode == Enum.HighlightDepthMode.AlwaysOnTop
					if not isRedReturnTargetMarker then
						return true
					end
				end
			end
		end
		return false
	end

	function sp.resolveTrackAnimName(track: AnimationTrack?): string
		if not track then
			return ""
		end
		local animObj = track.Animation
		local rawId = animObj and animObj.AnimationId or ""
		local idDigits = rawId ~= "" and string.match(rawId, "%d+") or nil
		if idDigits then
			local idMap = rt.animIdToNameMap
			if idMap == nil then
				idMap = {}
				rt.animIdToNameMap = idMap
				local rsShared = ReplicatedStorage:FindFirstChild("Shared")
				local dataFolder = rsShared and rsShared:FindFirstChild("Data")
				local animDataMod = dataFolder and dataFolder:FindFirstChild("AnimationData")
				local function ingestAnimTable(tbl: any)
					if type(tbl) ~= "table" then
						return
					end
					for k, v in pairs(tbl) do
						if type(k) == "string" and (type(v) == "number" or type(v) == "string") then
							local d = string.match(tostring(v), "%d+")
							if d and idMap[d] == nil then
								idMap[d] = string.lower(k)
							end
						end
					end
				end
				if animDataMod and animDataMod:IsA("ModuleScript") then
					local cached = GameBridge:GetCachedModule(animDataMod)
					if type(cached) == "table" then
						ingestAnimTable(cached)
					else
						local okRoot, rootTbl = pcall(require, animDataMod)
						if okRoot and type(rootTbl) == "table" then
							ingestAnimTable(rootTbl)
						else
							for _, sub in ipairs(animDataMod:GetDescendants()) do
								if sub:IsA("ModuleScript") then
									local okSub, subTbl = pcall(require, sub)
									if okSub and type(subTbl) == "table" then
										ingestAnimTable(subTbl)
									end
								end
							end
						end
					end
				end
			end
			local mapped = idMap[idDigits]
			if mapped and mapped ~= "" then
				return mapped
			end
		end
		return string.lower(track.Name or (animObj and animObj.Name) or "")
	end

	function sp.isCastOrAnimActive(ac: any): boolean
		local castingNow = (ac and ac.CastingAbility ~= nil and ac.CastingAbility ~= false) and true or false
		if castingNow or isCastStateLocked() then
			return true
		end
		local char, hrp, hum = GameBridge:GetCharacterParts()
		if hrp and hrp.Anchored then
			return true
		end
		if sp.hasDominantRedCharHighlight(char, ac, os.clock()) then
			return true
		end
		if hum then
			local animator = hum:FindFirstChildOfClass("Animator")
			if animator then
				local commitAnims = rt.skillCommitAnimNames
				for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
					if track.IsPlaying then
						local nm = sp.resolveTrackAnimName(track)
						if (type(commitAnims) == "table" and commitAnims[nm] == true)
							or string.find(nm, "kamutoke", 1, true) ~= nil
							or string.find(nm, "worldcut", 1, true) ~= nil
							or string.find(nm, "handsign", 1, true) ~= nil
							or string.find(nm, "furnace", 1, true) ~= nil
							or string.find(nm, "shrine", 1, true) ~= nil
							or string.find(nm, "purple", 1, true) ~= nil
							or string.find(nm, "chant", 1, true) ~= nil
							or string.find(nm, "purelove", 1, true) ~= nil
							or string.find(nm, "meteor", 1, true) ~= nil
							or string.find(nm, "cutscene", 1, true) ~= nil
							or string.find(nm, "finisher", 1, true) ~= nil
							or string.find(nm, "grab", 1, true) ~= nil
							or string.find(nm, "slam", 1, true) ~= nil
							or string.find(nm, "clash", 1, true) ~= nil
							or string.find(nm, "execution", 1, true) ~= nil
							or string.find(nm, "domain", 1, true) ~= nil
							or string.find(nm, "awakening", 1, true) ~= nil
							or string.find(nm, "counter", 1, true) ~= nil
							or string.find(nm, "barrage", 1, true) ~= nil
							or string.find(nm, "blackflash", 1, true) ~= nil
							or string.find(nm, "hollow", 1, true) ~= nil
							or string.find(nm, "fuga", 1, true) ~= nil
							or string.find(nm, "dissect", 1, true) ~= nil
							or string.find(nm, "dismantle", 1, true) ~= nil
							or string.find(nm, "cleave", 1, true) ~= nil
							or string.find(nm, "slice", 1, true) ~= nil
							or string.find(nm, "divinecombo", 1, true) ~= nil
							or string.find(nm, "swordofextermination", 1, true) ~= nil
							or string.find(nm, "divergent", 1, true) ~= nil
							or string.find(nm, "kick", 1, true) ~= nil
							or string.find(nm, "cursedcross", 1, true) ~= nil
							or string.find(nm, "cursedspiral", 1, true) ~= nil
							or string.find(nm, "adjourned", 1, true) ~= nil
							or string.find(nm, "blitz", 1, true) ~= nil
							or string.find(nm, "impale", 1, true) ~= nil
							or string.find(nm, "beatdown", 1, true) ~= nil
							or string.find(nm, "waterfowl", 1, true) ~= nil
							or string.find(nm, "lightspeed", 1, true) ~= nil
							or string.find(nm, "queens", 1, true) ~= nil
							or string.find(nm, "batto", 1, true) ~= nil
							or string.find(nm, "superslash", 1, true) ~= nil
							or string.find(nm, "simplecut", 1, true) ~= nil
							or string.find(nm, "quickdraw", 1, true) ~= nil
							or string.find(nm, "uzumaki", 1, true) ~= nil
							or string.find(nm, "reze", 1, true) ~= nil
							or string.find(nm, "gavel", 1, true) ~= nil
							or string.find(nm, "condemn", 1, true) ~= nil
							or string.find(nm, "repent", 1, true) ~= nil
							or string.find(nm, "appeal", 1, true) ~= nil
							or string.find(nm, "eruption", 1, true) ~= nil
							or string.find(nm, "frost", 1, true) ~= nil
							or string.find(nm, "iceskate", 1, true) ~= nil
							or string.find(nm, "skullbreaker", 1, true) ~= nil
							or string.find(nm, "severingfang", 1, true) ~= nil
							or string.find(nm, "realjujutsu", 1, true) ~= nil
							or string.find(nm, "truejujutsu", 1, true) ~= nil
							or string.find(nm, "supercuts", 1, true) ~= nil
							or string.find(nm, "playful", 1, true) ~= nil
							or string.find(nm, "tackle", 1, true) ~= nil
							or string.find(nm, "dabura", 1, true) ~= nil
							or string.find(nm, "lighttrace", 1, true) ~= nil
							or string.find(nm, "killingintent", 1, true) ~= nil
							or string.find(nm, "palmflare", 1, true) ~= nil
							or string.find(nm, "flashkick", 1, true) ~= nil
							or string.find(nm, "straylight", 1, true) ~= nil
							or string.find(nm, "blackhole", 1, true) ~= nil
							or string.find(nm, "beyondlight", 1, true) ~= nil
						then
							return true
						end
					end
				end
			end
		end
		return false
	end

	function sp.isKamutokeAnimPlaying(): boolean
		local _, _, hum = GameBridge:GetCharacterParts()
		local animator = hum and hum:FindFirstChildOfClass("Animator")
		if animator then
			for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
				if track.IsPlaying then
					local nm = sp.resolveTrackAnimName(track)
					if string.find(nm, "newkamutoke", 1, true) ~= nil or string.find(nm, "kamutoke", 1, true) ~= nil then
						return true
					end
				end
			end
		end
		return false
	end

	function sp.isKamutokeRushActive(): boolean
		local rawCommit = rt.skillCommitSkill or ""
		local activeRaw = string.gsub(rawCommit, " %(CE%)$", "")
		if rt.skillCommitTarget ~= nil and os.clock() < (rt.skillCommitUntil or 0) and activeRaw == "Divinity" and string.sub(rawCommit, -5) ~= " (CE)" then
			return true
		end
		return sp.isKamutokeAnimPlaying()
	end

	function sp.isHardCutsceneOrCinematicLock(ac: any?): boolean
		if isHardCutsceneOrAnchorLocked() then
			return true
		end
		local isKamutokeBlitz = sp.isKamutokeRushActive()
		if hasActiveState("Godmode") or hasActiveState("Counter") or hasActiveState("Reflecting") then
			return true
		end
		if hasActiveState("TrueIFrame") and not isKamutokeBlitz then
			return true
		end
		local char, _, hum = GameBridge:GetCharacterParts()
		local resolvedAc = ac or getCombatController("Ability/AbilityController")
		if sp.hasDominantRedCharHighlight(char, resolvedAc, os.clock()) then
			return true
		end
		if hum then
			local animator = hum:FindFirstChildOfClass("Animator")
			if animator then
				for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
					if track.IsPlaying then
						local nm = sp.resolveTrackAnimName(track)
						if string.find(nm, "cutscene", 1, true) ~= nil
							or string.find(nm, "finisher", 1, true) ~= nil
							or string.find(nm, "execution", 1, true) ~= nil
							or string.find(nm, "awakening", 1, true) ~= nil
							or string.find(nm, "purelove", 1, true) ~= nil
							or string.find(nm, "worldcut", 1, true) ~= nil
							or string.find(nm, "handsign", 1, true) ~= nil
							or string.find(nm, "domain", 1, true) ~= nil
							or string.find(nm, "hollowpurple200", 1, true) ~= nil
						then
							return true
						end
					end
				end
			end
		end
		return false
	end

	function sp.isSkillOrCutsceneProtected(): boolean
		if isHardCutsceneOrAnchorLocked() or isSoftCombatStateProtected() then
			return true
		end
		local now = os.clock()
		local ac = getCombatController("Ability/AbilityController")
		if sp.isCastOrAnimActive(ac) then
			return true
		end
		if rt.skillCommitTarget ~= nil and now < (rt.skillCommitUntil or 0) then
			return true
		end
		return false
	end

	isProtectedCastFn = sp.isSkillOrCutsceneProtected

	function sp.prepareCastAimAndStick(
		hrp: BasePart?,
		hum: Humanoid?,
		target: any?,
		groundY: number?,
		skillName: string,
		data: any,
		wantCE: boolean,
		isPurple200: boolean,
		forceGrounded: boolean,
		now: number
	): boolean
		if not target or not hrp then
			return true
		end
		local spec = sp.getCommitSpec(skillName, data, wantCE, isPurple200)
		local needGround = forceGrounded or spec.keepGrounded or (sp.GROUND_ONLY_SKILLS[skillName] == true)
		if needGround and hum then
			if not sp.snapGroundedForCast(hrp, hum, target, groundY or hrp.Position.Y) then
				return false
			end
		end
		local isRanged = (sp.RANGED_COMMIT_SKILLS[skillName] == true) or (skillName == "Divinity" and wantCE)
		if not isRanged and hum and not rt.targetHoldAllAttacks and not sp.isHardCutsceneOrCinematicLock(nil) and type(sp.computeTargetStickDest) == "function" then
			local aimPart = sp.getTargetAimPart(target) or target.root
			if aimPart and (hrp.Position - aimPart.Position).Magnitude > 6.5 then
				local destPos, aimAt = sp.computeTargetStickDest(hrp, hum, target, aimPart, groundY or hrp.Position.Y, now, needGround)
				teleportZeroVel(hrp, CFrame.lookAt(destPos, aimAt), false, true)
			end
		end
		sp.aimForTarget(hrp, target, spec.aimMode, isPurple200, skillName)
		return true
	end

	function sp.shouldReleaseCharge(name: string, data: any, ctx: { [string]: any }, held: number, castObj: any?): (boolean, string?)
		if name == "Chant" or rt.chantingActive then
			if ctx.chantCount >= 4 then
				return true, "Chant 4/4 Ready (200% Purple!)"
			end
			if held >= 4.75 then
				return true, nil
			end
			return false, nil
		end
		if type(castObj) == "table" and castObj.ManualRelease == true then
			rt.chargeTargetHoldSec = 1.65
			return (held >= 1.65), nil
		end
		local targetHold = sp.CHARGE_HOLD_SPECS[name]
		if not targetHold then
			local maxHold = type(data) == "table" and tonumber(data.MaxHoldTime or data.MaxChargeTime) or nil
			targetHold = (maxHold and maxHold > 0) and math.clamp(maxHold * 0.78, 0.30, 1.05) or 0.32
		end
		rt.chargeTargetHoldSec = targetHold
		return (held >= targetHold), nil
	end

	local RECAST_ELIGIBLE_SKILLS: { [string]: boolean } = {
		Slice = true,
		VaultSlash = true,
		SustainedThrow = true,
		GavelSpin = true,
		Adjourned = true,
		IceSheet = true,
		ChimeraGardenRecast = true,
		WatchOut = true,
		EsoWaspSting = true,
		UraumeIceSkate = true,
		RisingHammer = true,
		FlashKick = true,
		BeamVolley = true,
		SpeedFeint = true,
		LimitBreaker = true,
	}

	function sp.canBypassCastLockRecast(skillName: string, ac: any, now: number): boolean
		if not RECAST_ELIGIBLE_SKILLS[skillName] then
			return false
		end
		local char = LocalPlayer and LocalPlayer.Character
		if char then
			if skillName == "SustainedThrow" and char:GetAttribute("HigurumaSustainedOut") ~= nil then
				return true
			elseif skillName == "IceSheet" and char:GetAttribute("IceSheetWall") ~= nil then
				return true
			elseif skillName == "Slice" and (char:GetAttribute("SliceRecast") == true or char:GetAttribute("Recast") == true) then
				return true
			elseif skillName == "ChimeraGardenRecast" and char:GetAttribute("ChimeraGardenCaster") ~= nil then
				return true
			elseif skillName == "FlashKick" and char:GetAttribute("FlashKickRecast") ~= nil then
				return true
			elseif skillName == "LimitBreaker" and char:GetAttribute("DaburaLightSpeedRun") == true then
				return true
			end
		end
		local abObj = (ac and type(ac.AbilityCache) == "table") and ac.AbilityCache[skillName] or nil
		if type(abObj) == "table" and abObj.IgnoreStateRestrictions == true then
			local win = rt.recentRecastEligible[skillName]
			if type(win) == "number" and now < win then
				return true
			end
		end
		return false
	end

	local function isSkillCommitHoldActive(target: any, hrp: BasePart, now: number): boolean
		local kamAnim = sp.isKamutokeAnimPlaying()
		local kamRush = sp.isKamutokeRushActive()
		local acObj = getCombatController("Ability/AbilityController")
		local animStillGoing = (rt.skillCommitTarget ~= nil and now < ((rt.skillCommitUntil or 0) + 1.25) and sp.isCastOrAnimActive(acObj))
		if (now >= (rt.skillCommitUntil or 0) or not rt.skillCommitTarget) and not kamAnim and not animStillGoing then
			if (rt.skillCommitUntil or 0) > 0 and not isHardCutsceneOrAnchorLocked() then
				clearSkillCommitInsurance()
			end
			return false
		end
		if kamRush and target and target.root and not target.isBurrowed then
			local rawCommit = rt.skillCommitSkill or ""
			if rt.skillCommitTarget ~= target.model or rawCommit == "" or (kamAnim and now >= (rt.skillCommitUntil or 0)) then
				rt.skillCommitTarget = target.model
				rt.skillCommitStartHp = target.hp or 0
				rt.skillCommitSkill = "Divinity"
				rt.skillCommitIgnoreEarlyHp = true
				rt.skillCommitIsRanged = false
				rt.skillCommitAimMode = "Face3D"
				rt.skillCommitRange = 70
				rt.skillCommitKeepGrounded = false
				if kamAnim then
					rt.skillCommitUntil = math.max(rt.skillCommitUntil or 0, now + 0.45)
				end
				rt.skillCommitMinAt = math.max(rt.skillCommitMinAt or 0, now + 0.25)
			end
		elseif not target or not target.root or target.isBurrowed or target.model ~= rt.skillCommitTarget then
			clearSkillCommitInsurance()
			return false
		end
		if not target or not target.root or target.isBurrowed then
			return false
		end
		local m = target.model
		if m and (
			m:GetAttribute("NPCHideHealth") == true
			or m:GetAttribute("WeeklySukunaHidden") == true
			or m:GetAttribute("WeeklyGojoEntering") == true
			or m:GetAttribute("NPCAwakeningActivating") == true
			or m:GetAttribute("NPCBossBarHeld") == true
			or m:GetAttribute("WeeklySukunaOverlap") == true
		) then
			clearSkillCommitInsurance()
			return false
		end
		if isHardCutsceneOrAnchorLocked() or hasActiveState("TrueIFrame") or hasActiveState("Godmode") or hasActiveState("Counter") or hasActiveState("Reflecting") then
			return true
		end
		local aimPart = sp.getTargetAimPart(target) or target.root
		local maxRange = math.max(rt.skillCommitRange or 45, 80)
		if (hrp.Position - aimPart.Position).Magnitude > maxRange then
			clearSkillCommitInsurance()
			return false
		end
		if now >= (rt.skillCommitMinAt or 0) then
			if not rt.skillCommitIgnoreEarlyHp and target.hp < ((rt.skillCommitStartHp or 0) - 0.5) then
				clearSkillCommitInsurance()
				return false
			end
			local ac = getCombatController("Ability/AbilityController")
			if not sp.isCastOrAnimActive(ac) then
				clearSkillCommitInsurance()
				return false
			end
		end
		return true
	end

	local function evaluateCooldownState(): (boolean, number, number, string?)
		local now = os.clock()
		local hc = getCombatController("Hotbar/HotbarController")
		local ac = getCombatController("Ability/AbilityController")
		local cc = getCombatController("Cooldown/CooldownController")
		local readyGear = resolveReadyGearName(ac, cc, now)
		rt.hasReadyGear = readyGear ~= nil
		local hotbar = hc and hc.CurrentHotbar
		if type(hotbar) ~= "table" then
			return (readyGear == nil), 0, 0, readyGear
		end
		local groundY = rt.lastGroundY or 0
		local evalTarget: any = nil
		if rt.activeTargetModel and rt.activeTargetModel.Parent then
			evalTarget = {
				model = rt.activeTargetModel,
				root = rt.activeTargetModel.PrimaryPart,
				hp = rt.activeTargetHp,
				maxHp = 100,
			}
		end
		local ctx = sp.getSpecialContext(ac, cc, hc, evalTarget, groundY, now)
		local maxSlots = math.max(#hotbar, 6)
		local total, ready = 0, 0
		for slot = 1, maxSlots do
			local entry = hotbar[slot]
			if type(entry) == "table" and (entry.Type == "Skill" or entry.Type == "Tool") and not entry.Locked and type(entry.Name) == "string" and entry.Name ~= "" then
				local data: any = nil
				if entry.Type == "Skill" and ac and type(ac.GetAbilityData) == "function" then
					local okD, d = pcall(ac.GetAbilityData, ac, entry.Name)
					if okD and type(d) == "table" then
						data = d
					end
				end
				if isDomainSkillEntry(entry, data) then
					local allowDom = sp.canUseDomainVariant(entry, data, ctx, cc)
					if allowDom then
						total += 1
						if now >= (rt.slotFailUntil[slot] or 0) then
							ready += 1
						end
					end
				elseif entry.Type == "Skill" then
					total += 1
					if now >= (rt.slotFailUntil[slot] or 0) and sp.scoreSlotCandidate(slot, entry, data, ctx, cc, now) ~= nil then
						ready += 1
					end
				else
					total += 1
					if now >= (rt.slotFailUntil[slot] or 0) and not isHotbarEntryOnCooldown(entry, data, cc, false) then
						ready += 1
					end
				end
			end
		end
		if rt.chantingActive or (ctx.agent == "Gojo" and ctx.awakeningActive and ctx.imagPurpleReady and ctx.chantCount < 4 and ctx.chantReady) then
			ready += 1
		end
		return (ready == 0 and readyGear == nil), ready, total, readyGear
	end

	local function getDomainUtility(): any
		if rt._domUtilRef ~= nil then
			return rt._domUtilRef
		end
		local rsShared = ReplicatedStorage:FindFirstChild("Shared")
		local utilFolder = rsShared and rsShared:FindFirstChild("Utility")
		local duInst = utilFolder and utilFolder:FindFirstChild("DomainUtility")
		if duInst then
			local ok, mod = pcall(GameBridge.SafeRequire, GameBridge, duInst, 0.25)
			if ok and type(mod) == "table" then
				rt._domUtilRef = mod
				return mod
			end
		end
		return nil
	end

	local function triggerAwakenNow(ac: any): boolean
		local fired = false
		if ac and type(ac.RequestAwakening) == "function" then
			fired = true
			task.spawn(function()
				local ok, res = pcall(ac.RequestAwakening, ac)
				if not ok or res ~= true then
					pcall(GameBridge.FireClientBridge, GameBridge, "Agent", { Type = "Awaken" })
				end
			end)
		else
			fired = GameBridge:FireClientBridge("Agent", { Type = "Awaken" })
		end
		return fired
	end

	local function handleAwaken()
		if not cfg.AutoAwaken or not isInLiveRunOrCombat() then
			return
		end
		local now = os.clock()
		local ac = getCombatController("Agent/AgentController")
		local pct = (ac and tonumber(ac.AwakeningProgress)) or rt.awakeningPct or 0
		local active = (ac and ac.AwakeningActive == true) or rt.awakeningActive
		local curAgent = (ac and type(ac.CurrentAgent) == "string" and ac.CurrentAgent) or tostring(GameBridge:GetDataKey("Agent") or "")

		-- Megumi ChimeraGardenRecast & Higuruma Retrial override during active combat
		if cfg.AutoFarm and ac and type(ac.AwakenOverride) == "function" and not isCastStateLocked() then
			if curAgent == "Megumi" and active and (now - (rt.lastAwakenOverrideAt or 0)) >= 5.2 then
				rt.lastAwakenOverrideAt = now
				task.spawn(function()
					pcall(ac.AwakenOverride, ac)
				end)
			elseif curAgent == "Higuruma" and (LocalPlayer and LocalPlayer:GetAttribute("RetrialReady") ~= nil) and (now - (rt.lastRetrialTryAt or 0)) >= 2.2 then
				rt.lastRetrialTryAt = now
				task.spawn(function()
					pcall(ac.AwakenOverride, ac)
				end)
			end
		end

		if (now - rt.lastAwakenTryAt) < 0.65 then
			return
		end
		if pct < 100 or active then
			return
		end
		if ac and type(ac.CurrentAgent) == "string" and type(ac.AgentData) == "table" then
			local ad = ac.AgentData[ac.CurrentAgent]
			if type(ad) == "table" and ad.DeathAwakening == true then
				local sc = getCombatController("State/StateController")
				local deadCode = getStateCode("Dead")
				if not (sc and sc:GetState(deadCode) ~= nil) then
					return
				end
			end
		end
		rt.lastAwakenTryAt = now
		if triggerAwakenNow(ac) then
			rt.lastAction = "Auto Awakened (Full Bar)!"
		end
	end

	local function activateHotbarEntry(slot: number, entry: any, hc: any, ac: any, chargeNameOverride: string?): boolean
		if entry.Type == "Skill" then
			if entry.Name == "SnakeAttack" then
				local char = LocalPlayer and LocalPlayer.Character
				if char and char:GetAttribute("GardenToadCannon") ~= nil then
					if GameBridge:FireClientBridge("GardenToadFire", true) then
						return true
					end
				end
			end
			if ac and type(ac.ActivateAbility) == "function" then
				local okA, resA = pcall(ac.ActivateAbility, ac, entry.Name)
				if okA and resA == true then
					if type(ac.CastingAbility) == "table" and ac.CastingAbility.IsActive ~= false then
						rt.chargeObj = ac.CastingAbility
						rt.chargeStartedAt = os.clock()
						rt.chargeAbilityName = chargeNameOverride or entry.Name
					end
					return true
				end
				return false
			elseif type(hc.ActivateSlot) == "function" then
				local okS = pcall(hc.ActivateSlot, hc, slot, "Start")
				if okS then
					task.delay(0.05, function()
						pcall(hc.ActivateSlot, hc, slot, "End")
					end)
					return true
				end
			end
			return false
		elseif entry.Type == "Tool" then
			local char, _, hum = GameBridge:GetCharacterParts()
			local bp = LocalPlayer and LocalPlayer:FindFirstChildOfClass("Backpack")
			local tool = (char and char:FindFirstChild(entry.Name)) or (bp and bp:FindFirstChild(entry.Name))
			if tool and tool:IsA("Tool") then
				if hum and tool.Parent ~= char then
					pcall(hum.EquipTool, hum, tool)
				end
				pcall(tool.Activate, tool)
				return true
			elseif type(hc.ActivateSlot) == "function" then
				local okT = pcall(hc.ActivateSlot, hc, slot, "Start")
				return okT
			end
		end
		return false
	end

	local function handleSkillsAndGear(readyGearHint: string?, target: any?, groundY: number?, holdSkills: boolean?, holdReason: string?): boolean
		if not cfg.AutoFarm or not isInLiveRunOrCombat() then
			return false
		end
		local now = os.clock()
		local hc = getCombatController("Hotbar/HotbarController")
		local ac = getCombatController("Ability/AbilityController")
		local cc = getCombatController("Cooldown/CooldownController")
		local char, hrp, hum = GameBridge:GetCharacterParts()
		local ctx = sp.getSpecialContext(ac, cc, hc, target, groundY or (hrp and hrp.Position.Y or 0), now)

		-- Handle active held / charged abilities (Chant to 4/4, Batto, KillingIntent, MaximumBlue, etc.)
		if ac and ac.CastingAbility ~= nil and ac.CastingAbility ~= false then
			if rt.chargeObj ~= ac.CastingAbility then
				rt.chargeObj = ac.CastingAbility
				rt.chargeStartedAt = now
			end
			local isStuckInactive = (type(ac.CastingAbility) == "table") and (ac.CastingAbility.IsActive == false)
			local held = now - (rt.chargeStartedAt or now)
			if isStuckInactive then
				if held >= 0.12 then
					pcall(function()
						ac.CastingAbility = false
					end)
					rt.chargeObj = nil
					rt.chargeAbilityName = ""
				else
					if rt.m1Active then
						setM1State(false)
					end
					return true
				end
			else
				if rt.m1Active then
					setM1State(false)
				end
				local castName = ""
				if rt.chargeAbilityName ~= "" then
					castName = rt.chargeAbilityName
				elseif type(ac.CastingAbility) == "string" then
					castName = ac.CastingAbility
				elseif type(ac.CastingAbility) == "table" and type(ac.CastingAbility.Name) == "string" then
					castName = ac.CastingAbility.Name
				end
				if target and hrp then
					sp.aimForTarget(hrp, target, "CameraLock", false, castName)
				end
				local castData: any = nil
				if castName ~= "" and type(ac.GetAbilityData) == "function" then
					local okD, d = pcall(ac.GetAbilityData, ac, castName)
					if okD and type(d) == "table" then
						castData = d
					end
				end
				local shouldRel, relNote = sp.shouldReleaseCharge(castName, castData, ctx, held, ac.CastingAbility)
				if shouldRel then
					pcall(function()
						ac:ReleaseAbility(nil, true)
					end)
					if rt.chantingActive or castName == "Chant" then
						rt.chantingActive = false
						rt.lastChantReleaseAt = now
					end
					if relNote then
						rt.lastAction = relNote
					end
					local hardCap = (castName == "Chant") and 5.2 or ((type(ac.CastingAbility) == "table" and ac.CastingAbility.ManualRelease == true) and 2.1 or 1.45)
					if held >= hardCap then
						pcall(function()
							ac.CastingAbility = false
						end)
						rt.chargeObj = nil
						rt.chargeAbilityName = ""
					end
					rt.lastSkillAt = now
				end
				return true
			end
		elseif rt.chargeObj ~= nil or rt.chantingActive then
			rt.chargeObj = nil
			rt.chantingActive = false
			rt.chargeAbilityName = ""
		end

		if (now - rt.lastSkillTryAt) < SKILL_CAST_THROTTLE then
			return false
		end

		local castLocked = isCastStateLocked()

		-- Cancel pending CE swap if we exited Awakening or Black Flash empowerment expired
		if rt.pendingVariantSkill ~= "" and rt.pendingVariantEnergy == true and not ctx.allowSpecial then
			rt.pendingVariantSlot = 0
			rt.pendingVariantSkill = ""
			rt.pendingVariantEnergy = nil
			rt.pendingVariantUntil = 0
			rt.nextNormalSkillAt = 0
		end

		-- Force Energy OFF immediately if ever active in Base form or before Black Flash empowers the bar
		if ctx.energyAttr and not ctx.allowSpecial and not castLocked and not sp.isCastOrAnimActive(ac) then
			sp.syncEnergyState(ac, cc, false, false, now)
		end

		-- If waiting on async CursedEnergy toggle replication from previous frame, complete or timeout cleanly
		if rt.pendingVariantSkill ~= "" and now < (rt.pendingVariantUntil or 0) then
			if ctx.energyAttr == rt.pendingVariantEnergy then
				local pSlot = rt.pendingVariantSlot
				local pSkill = rt.pendingVariantSkill
				local pWantCE = (rt.pendingVariantEnergy == true)
				local hotbar = hc and hc.CurrentHotbar
				local entry = (type(hotbar) == "table" and pSlot > 0) and hotbar[pSlot] or nil
				rt.pendingVariantSlot = 0
				rt.pendingVariantSkill = ""
				rt.pendingVariantEnergy = nil
				rt.pendingVariantUntil = 0
				if not holdSkills and type(entry) == "table" and entry.Name == pSkill and not castLocked then
					local data: any = nil
					if entry.Type == "Skill" and ac and type(ac.GetAbilityData) == "function" then
						local okD, d = pcall(ac.GetAbilityData, ac, entry.Name)
						if okD and type(d) == "table" then
							data = d
						end
					end
					if not ctx.targetRagdollOrDown or sp.isSkillRagdollSafe(pSkill, entry, data, pWantCE, (ctx.agent == "Gojo" and pSkill == "ImaginaryPurple" and ctx.chantCount >= 4)) then
						local pIs200 = (ctx.agent == "Gojo" and pSkill == "ImaginaryPurple" and ctx.chantCount >= 4)
						local pCommitName = (pSkill == "MaximumBlue" and pWantCE) and "MaximumRed" or pSkill
						if not sp.prepareCastAimAndStick(hrp, hum, target, groundY, pCommitName, data, pWantCE, pIs200, sp.GROUND_ONLY_SKILLS[pSkill] == true, now) then
							rt.pendingVariantSlot = pSlot
							rt.pendingVariantSkill = pSkill
							rt.pendingVariantEnergy = pWantCE
							rt.pendingVariantUntil = now + 0.22
							rt.lastSkillTryAt = now
							return true
						end
						if activateHotbarEntry(pSlot, entry, hc, ac, pSkill) then
							if rt.m1Active and (sp.isCastOrAnimActive(ac) or rt.chantingActive) then
								setM1State(false)
							end
							rt.slotFailUntil[pSlot] = nil
							rt.skillSlotCursor = (pSlot % math.max(#hotbar, 6)) + 1
							rt.lastSkillTryAt = now
							rt.lastSkillAt = now
							rt.inAirWeave = false
							if pSkill == "NewShrine" and pWantCE then
								rt.ownIncompleteShrineStartAt = now
								rt.ownIncompleteShrineUntil = now + 22.5
								rt.ownIncompleteShrineOrigin = hrp and hrp.Position or nil
							elseif pSkill == "NailVolley" then
								rt.nailVolleyCastAt = (pWantCE and 0 or now)
							elseif pSkill == "MaximumBlue" then
								rt.lastMaxBlueCastAt = now
							end
							armSkillCommitInsurance(pCommitName, data, now, pWantCE, pIs200)
							rt.lastAction = string.format("Cast [%d] %s", pSlot, tostring(entry.DisplayName or pCommitName))
							return true
						end
					end
				end
			else
				return true
			end
		elseif rt.pendingVariantSkill ~= "" then
			rt.pendingVariantSlot = 0
			rt.pendingVariantSkill = ""
			rt.pendingVariantEnergy = nil
			rt.pendingVariantUntil = 0
			rt.nextNormalSkillAt = 0
		end

		if holdSkills then
			rt.pendingVariantSlot = 0
			rt.pendingVariantSkill = ""
			rt.pendingVariantEnergy = nil
			rt.pendingVariantUntil = 0
			rt.nextNormalSkillAt = 0
			if ctx.energyAttr and not ctx.allowSpecial and not castLocked and not sp.isCastOrAnimActive(ac) then
				sp.syncEnergyState(ac, cc, false, false, now)
			end
			if holdReason and holdReason ~= "" then
				rt.lastAction = "Hold Skills: " .. holdReason
			end
			return false
		end

		-- Gojo Awakening Chant Priority: stack 4/4 Chants BEFORE firing Slot 3 (200% Hollow Purple)
		if ctx.agent == "Gojo" and ctx.awakeningActive and ctx.imagPurpleReady and ctx.chantCount < 4 and ctx.chantReady
			and not castLocked and (now - (rt.lastChantReleaseAt or 0)) >= 0.35 and ac and type(ac.ActivateAbility) == "function"
		then
			if ctx.energyAttr then
				sp.syncEnergyState(ac, cc, false, ctx.allowSpecial == true, now)
			end
			local okC, resC = pcall(ac.ActivateAbility, ac, "Chant")
			if okC and resC == true then
				if rt.m1Active then
					setM1State(false)
				end
				rt.chantingActive = true
				rt.chantStartedAt = now
				rt.chargeAbilityName = "Chant"
				rt.chargeStartedAt = now
				rt.chargeObj = (ac.CastingAbility and ac.CastingAbility ~= false) and ac.CastingAbility or { Name = "Chant" }
				rt.lastSkillTryAt = now
				rt.lastSkillAt = now
				rt.lastAction = string.format("Chanting (%d/4 -> 200%% Purple)", ctx.chantCount)
				return true
			else
				rt.slotFailUntil["Chant"] = now + 1.5
			end
		end

		if hc and type(hc.CurrentHotbar) == "table" then
			local hotbar = hc.CurrentHotbar
			local maxSlots = math.max(#hotbar, 6)
			local cand = sp.selectBestHotbarAction(hc, ac, cc, ctx, now)
			if cand then
				if castLocked and not sp.canBypassCastLockRecast(cand.skillName, ac, now) then
					cand = nil
				end
			end
			if cand then
				-- Sync CursedEnergy ONLY when needed: leave Energy ON for non-variant abilities during Awakening+BlackFlash
				local wantCE = (cand.wantEnergy == true) and (ctx.allowSpecial == true)
				local needEnergySync = wantCE or (not ctx.allowSpecial) or (cand.hasCEVariant == true) or (cand.skillName == "Divinity") or (cand.skillName == "Chant")
				if needEnergySync then
					local synced, justToggled = sp.syncEnergyState(ac, cc, wantCE, ctx.allowSpecial == true, now)
					if not synced then
						if justToggled then
							rt.pendingVariantSlot = cand.slot
							rt.pendingVariantSkill = cand.skillName
							rt.pendingVariantEnergy = wantCE
							rt.pendingVariantUntil = now + 0.22
							rt.lastSkillTryAt = now
							return true
						end
						-- Forbid mis-casting Divinity/Domain/Specials when Energy failed to match
						if (cand.skillName == "Divinity" and cand.wantEnergy) or cand.wantEnergy then
							cand = nil
						elseif isDomainSkillEntry(cand.entry, cand.data) then
							cand = nil
						end
					end
				end

				if cand then
					if not sp.prepareCastAimAndStick(hrp, hum, target, groundY, cand.skillName, cand.data, cand.wantEnergy == true, cand.isPurple200 == true, cand.groundRequired == true, now) then
						rt.lastSkillTryAt = now
						return true
					end
					if activateHotbarEntry(cand.slot, cand.entry, hc, ac, cand.skillName) then
						if rt.m1Active and ((ac and ac.CastingAbility ~= nil and ac.CastingAbility ~= false) or isCastStateLocked() or sp.isCastOrAnimActive(ac)) then
							setM1State(false)
						end
						rt.slotFailUntil[cand.slot] = nil
						rt.recentRecastEligible[cand.skillName] = now + 1.4
						rt.skillSlotCursor = (cand.slot % maxSlots) + 1
						rt.lastSkillTryAt = now
						rt.lastSkillAt = now
						rt.nextNormalSkillAt = 0
						rt.inAirWeave = false
						if cand.skillName == "NewShrine" and cand.wantEnergy then
							rt.ownIncompleteShrineStartAt = now
							rt.ownIncompleteShrineUntil = now + 22.5
							rt.ownIncompleteShrineOrigin = hrp and hrp.Position or nil
						elseif cand.skillName == "NailVolley" then
							rt.nailVolleyCastAt = (cand.wantEnergy and 0 or now)
						elseif cand.skillName == "MaximumBlue" then
							rt.lastMaxBlueCastAt = now
						end
						local commitName = (cand.skillName == "MaximumBlue" and cand.wantEnergy) and "MaximumRed" or cand.skillName
						armSkillCommitInsurance(commitName, cand.data, now, cand.wantEnergy == true, cand.isPurple200 == true)
						rt.lastAction = string.format("Cast [%d] %s", cand.slot, cand.label or tostring(cand.entry.DisplayName or cand.skillName))
						return true
					else
						rt.slotFailUntil[cand.slot] = now + SLOT_FAIL_BACKOFF_SEC
					end
				end
			end
		end

		-- Special Skills outside standard 1..4 hotbar slots (SukunaFurnace, Higuruma Execution/Sustained/Vault, TojiDashHit, Megumi Toad/Garden, ZombieEmerge)
		local hotbarNames = (hc and type(hc.NamesMap) == "table") and hc.NamesMap or {}
		if cfg.AutoFarm and ac and type(ac.ActivateAbility) == "function" then
			local specialOrder: { string }? = nil
			if ctx.agent == "Toji" then
				specialOrder = { "TojiDashHit" }
			elseif ctx.agent == "Zombie" then
				specialOrder = { "ZombieEmerge" }
			elseif ctx.agent == "Megumi" then
				specialOrder = { "ChimeraGardenRecast", "ToadLift" }
			elseif ctx.agent == "Sukuna" and ctx.awakeningActive then
				specialOrder = { "SukunaFurnace" }
			elseif ctx.agent == "Higuruma" and ctx.awakeningActive then
				specialOrder = { "HigurumaExecution", "CapitalPunishment", "VaultSlash", "SwiftSentence", "SustainedThrow", "HigurumaRetrial" }
			end
			if specialOrder then
				local distToT = (target and target.root and hrp) and (target.root.Position - hrp.Position).Magnitude or 999
				for _, spName in ipairs(specialOrder) do
					if hotbarNames[spName] ~= nil then
						continue
					end
					if castLocked and not sp.canBypassCastLockRecast(spName, ac, now) then
						continue
					end
					local spData: any = nil
					if type(ac.GetAbilityData) == "function" then
						local okSd, sd = pcall(ac.GetAbilityData, ac, spName)
						if okSd and type(sd) == "table" then
							spData = sd
						end
					end
					local ragdollOk = (not ctx.targetRagdollOrDown) or sp.isSkillRagdollSafe(spName, nil, spData, false, false)
					local condOk = true
					if spName == "SukunaFurnace" then
						condOk = distToT <= 38
					elseif spName == "TojiDashHit" then
						condOk = distToT <= 28
					elseif spName == "ChimeraGardenRecast" then
						condOk = ctx.gardenCasterActive == true
					elseif spName == "ToadLift" then
						condOk = ctx.toadActive and distToT <= 40 and isTreeNodeEnabled("Megumi", "Node6")
					elseif spName == "SustainedThrow" then
						condOk = (char and char:GetAttribute("HigurumaSustainedOut") ~= nil) == true
					end
					local okSp = ragdollOk
						and condOk
						and (now >= (rt.slotFailUntil[spName] or 0))
						and (now >= (rt.serverFailedAt[spName] or 0))
						and not isAbilityOnCooldown(ac, cc, spName, false)
					if okSp then
						if not sp.prepareCastAimAndStick(hrp, hum, target, groundY, spName, spData, false, false, sp.GROUND_ONLY_SKILLS[spName] == true, now) then
							rt.lastSkillTryAt = now
							return true
						end
						local wasRecastWin = (spName == "VaultSlash") and (now < (rt.recentRecastEligible["VaultSlash"] or 0))
						local okS, resS = pcall(ac.ActivateAbility, ac, spName)
						if okS and resS == true then
							if rt.m1Active and (isCastStateLocked() or sp.isCastOrAnimActive(ac)) then
								setM1State(false)
							end
							rt.slotFailUntil[spName] = nil
							rt.recentRecastEligible[spName] = now + 1.35
							rt.lastSkillTryAt = now
							rt.lastSkillAt = now
							armSkillCommitInsurance(spName, spData, now, false, false)
							rt.lastAction = "Awaken Special: " .. spName
							return true
						elseif wasRecastWin then
							-- VaultSlash.CanUseAbility returns false while executing mid-run Recast()
							rt.recentRecastEligible["VaultSlash"] = nil
							rt.slotFailUntil["VaultSlash"] = now + 1.15
							rt.lastSkillTryAt = now
							rt.lastAction = "Recast: VaultSlash"
							return true
						else
							rt.slotFailUntil[spName] = now + 1.25
						end
					end
				end
			end
		end

		local gearAb = readyGearHint or resolveReadyGearName(ac, cc, now)
		if cfg.AutoFarm and gearAb and ac and type(ac.ActivateAbility) == "function" then
			if castLocked then
				return true
			end
			if target and hrp then
				sp.aimForTarget(hrp, target, "FaceFlat", false, gearAb)
			end
			local okG, resG = pcall(ac.ActivateAbility, ac, gearAb)
			if okG and resG == true then
				if rt.m1Active and (isCastStateLocked() or sp.isCastOrAnimActive(ac)) then
					setM1State(false)
				end
				rt.gearBackoffUntil = 0
				rt.lastSkillTryAt = now
				rt.lastSkillAt = now
				armSkillCommitInsurance(gearAb, nil, now, false, false)
				rt.lastAction = "Used Gear: " .. gearAb
				return true
			else
				rt.gearBackoffUntil = now + 0.75
			end
		end

		-- Only force Energy OFF if outside Awakening / Black Flash empowerment (never drain bar via idle toggles during empowered Awakening)
		if ctx.energyAttr and not ctx.allowSpecial and not castLocked and not sp.isCastOrAnimActive(ac) then
			sp.syncEnergyState(ac, cc, false, false, now)
		end

		rt.lastSkillTryAt = now
		return false
	end

	local function runCombatAttackCycle(hrp: BasePart, hum: Humanoid, distToTarget: number, now: number, maxM1Dist: number?, target: any?, groundY: number?)
		local holdSkills, holdAllAttacks, holdReason, isRagdollOrDown, isGetUpIFrame = false, false, "", false, false
		if target then
			holdSkills, holdAllAttacks, holdReason, isRagdollOrDown, isGetUpIFrame = sp.evaluateTargetDamageability(target, now)
		end
		rt.targetHoldSkills = holdSkills
		rt.targetHoldAllAttacks = holdAllAttacks
		rt.targetHoldReason = holdReason
		rt.targetRagdollOrDown = isRagdollOrDown
		rt.targetGetUpIFrame = isGetUpIFrame

		local allCd, readyCnt, totalCnt, readyGear = evaluateCooldownState()
		rt.allSkillsOnCD = allCd
		rt.readySkillsCount = readyCnt
		rt.totalSkillsCount = totalCnt

		local usedOrBusy = handleSkillsAndGear(readyGear, target, groundY, holdSkills, holdReason)
		if usedOrBusy then
			allCd, readyCnt, totalCnt, readyGear = evaluateCooldownState()
			rt.allSkillsOnCD = allCd
			rt.readySkillsCount = readyCnt
			rt.totalSkillsCount = totalCnt
		end

		if holdAllAttacks then
			if rt.m1Active then
				setM1State(false)
			end
			return
		end

		-- Keep M1 + Skills continuous: only pause M1 during true held/charged cast, Cast lock, Chant, or pending CE toggle
		local ac = getCombatController("Ability/AbilityController")
		local castingNow = (ac and ac.CastingAbility ~= nil and ac.CastingAbility ~= false) and true or false
		local castLocked = isCastStateLocked()
		local castBusy = castingNow or castLocked or rt.chantingActive or (rt.pendingVariantSkill ~= "")

		if castBusy then
			if rt.m1Active then
				setM1State(false)
			end
			return
		end

		local m1Reach = maxM1Dist or 15
		if distToTarget <= m1Reach then
			setM1State(true, hum.FloorMaterial == Enum.Material.Air)
		elseif rt.m1Active then
			setM1State(false)
		end
	end

	local function tryCollectBestDrop(myPos: Vector3, hrp: BasePart, hpPct: number, healsOnly: boolean?): boolean
		if not cfg.AutoFarm or (os.clock() - rt.lastDropTryAt) < 0.75 then
			return false
		end
		if sp.isSkillOrCutsceneProtected() then
			return false
		end
		if not healsOnly and rt.activeTargetModel ~= nil and hpPct >= 70 then
			return false
		end
		local dropsFolder = Workspace:FindFirstChild("PVENPCDrops")
		if not dropsFolder then
			return false
		end
		local bestPart: BasePart? = nil
		local bestDist = healsOnly and 150 or 135
		for _, obj in ipairs(dropsFolder:GetChildren()) do
			local p: BasePart? = nil
			if obj:IsA("BasePart") then
				p = obj
			elseif obj:IsA("Model") then
				p = obj.PrimaryPart or obj:FindFirstChildWhichIsA("BasePart")
			end
			if p and p.Position.Y > -420 then
				local lowDrop = string.lower(obj.Name)
				local isHeal = (string.find(lowDrop, "med", 1, true) ~= nil) or (string.find(lowDrop, "wellspring", 1, true) ~= nil)
				if (not healsOnly or isHeal) and not (isHeal and hpPct > 92) then
					local d = (p.Position - myPos).Magnitude
					if d <= bestDist then
						bestDist = d
						bestPart = p
					end
				end
			end
		end
		if bestPart then
			rt.lastDropTryAt = os.clock()
			teleportZeroVel(hrp, CFrame.new(bestPart.Position + Vector3.new(0, 1.5, 0)), false)
			rt.lastAction = "Pickup drop: " .. bestPart.Name
			return true
		end
		return false
	end

	local function computeTargetStickDest(hrp: BasePart, hum: Humanoid, target: any, aimPart: BasePart, groundY: number, now: number, forceGrounded: boolean?): (Vector3, Vector3, boolean, number)
		local tPos = target.root.Position
		local flatLook = Vector3.new(target.root.CFrame.LookVector.X, 0, target.root.CFrame.LookVector.Z)
		if flatLook.Magnitude < 0.05 then
			flatLook = Vector3.new(0, 0, -1)
		else
			flatLook = flatLook.Unit
		end

		local isXmasMap = (rt.activeMapKind == "Christmas")
		local flankSwitchSec = isXmasMap and (target.isBoss and 0.45 or 0.75) or (cfg.CCLockMode and 0.65 or 1.15)
		if (now - (rt.lastFlankSwitchAt or 0)) >= flankSwitchSec then
			rt.lastFlankSwitchAt = now
			rt.flankSign = -(rt.flankSign or 1)
		end
		local behindDir = -flatLook
		if target.isBoss then
			local flankDeg = isXmasMap and 32 or (cfg.CCLockMode and 28 or 24)
			local rad = math.rad(flankDeg * (rt.flankSign or 1))
			local c, s = math.cos(rad), math.sin(rad)
			behindDir = Vector3.new(behindDir.X * c - behindDir.Z * s, 0, behindDir.X * s + behindDir.Z * c).Unit
		end
		local bodySizeXZ = math.max(aimPart.Size.X, aimPart.Size.Z)
		local approachDist: number
		if isXmasMap and target.isDormantMimic then
			approachDist = 6.5
		elseif cfg.CCLockMode then
			approachDist = target.isBoss
				and math.clamp(bodySizeXZ * 0.50 + 2.8, 3.8, 5.8)
				or math.clamp(math.max(FARM_DISTANCE - 0.2, bodySizeXZ * 0.42 + 2.4), 4.2, 5.8)
		else
			approachDist = target.isBoss
				and math.clamp(bodySizeXZ * 0.55 + 3.4, FARM_DISTANCE, 6.4)
				or math.clamp(math.max(FARM_DISTANCE, bodySizeXZ * 0.45 + 2.5), FARM_DISTANCE, 6.2)
		end
		if rt.targetHoldAllAttacks then
			approachDist = math.max(approachDist, 8.5)
		end

		local standY = groundY + ((hum.HipHeight > 0 and (hrp.Size.Y * 0.5 + hum.HipHeight)) or 3.0)
		standY = math.clamp(standY, groundY + 2.2, groundY + 4.2)
		local targetAirborne = (tPos.Y - groundY) > 12
		local destPos = tPos + behindDir * approachDist + Vector3.new(0, FARM_HEIGHT, 0)
		if rt.activeMapKind == "Gojo" and #rt.gojoMineZones > 0 then
			for _, deg in ipairs({ 0, 70, -70, 125, -125, 180 }) do
				local rad = math.rad(deg)
				local c, s = math.cos(rad), math.sin(rad)
				local testDir = Vector3.new(behindDir.X * c - behindDir.Z * s, 0, behindDir.X * s + behindDir.Z * c).Unit
				local cand = tPos + testDir * approachDist
				local safeSpot = true
				for _, mp in ipairs(rt.gojoMineZones) do
					if Vector3.new(cand.X - mp.X, 0, cand.Z - mp.Z).Magnitude < 15.5 then
						safeSpot = false
						break
					end
				end
				if safeSpot then
					destPos = Vector3.new(cand.X, destPos.Y, cand.Z)
					break
				end
			end
		elseif isXmasMap and (#rt.christmasFrostZones > 0 or #rt.christmasTelegraphs > 0) then
			for _, deg in ipairs({ 0, 55, -55, 110, -110, 165, -165 }) do
				local rad = math.rad(deg)
				local c, s = math.cos(rad), math.sin(rad)
				local testDir = Vector3.new(behindDir.X * c - behindDir.Z * s, 0, behindDir.X * s + behindDir.Z * c).Unit
				local cand = tPos + testDir * approachDist
				local safeSpot = true
				for _, fz in ipairs(rt.christmasFrostZones) do
					if Vector3.new(cand.X - fz.X, 0, cand.Z - fz.Z).Magnitude < 9.5 then
						safeSpot = false
						break
					end
				end
				if safeSpot then
					for _, tg in ipairs(rt.christmasTelegraphs) do
						if Vector3.new(cand.X - tg.pos.X, 0, cand.Z - tg.pos.Z).Magnitude < (tg.radius + 4) then
							safeSpot = false
							break
						end
					end
				end
				if safeSpot then
					destPos = Vector3.new(cand.X, destPos.Y, cand.Z)
					break
				end
			end
		end
		if not targetAirborne or forceGrounded == true then
			destPos = Vector3.new(destPos.X, standY, destPos.Z)
		elseif destPos.Y < (groundY + 2.5) then
			destPos = Vector3.new(destPos.X, groundY + 2.5, destPos.Z)
		end
		if isXmasMap and clampChristmasPos then
			destPos = clampChristmasPos(destPos, groundY)
		end
		local aimAt = Vector3.new(aimPart.Position.X, destPos.Y, aimPart.Position.Z)
		if (aimAt - destPos).Magnitude < 0.1 then
			aimAt = destPos + flatLook
		end
		return destPos, aimAt, targetAirborne, standY
	end
	sp.computeTargetStickDest = computeTargetStickDest

	local function positionAndAttackTarget(hrp: BasePart, hum: Humanoid, target: any, groundY: number, now: number, maxM1Dist: number?): boolean
		local ac = getCombatController("Ability/AbilityController")
		local hardCinematic = sp.isHardCutsceneOrCinematicLock(ac)
		local holdSkillCommit = isSkillCommitHoldActive(target, hrp, now) or sp.isSkillOrCutsceneProtected()
		local aimPart = sp.getTargetAimPart(target) or target.root
		local forceGrounded = holdSkillCommit and (not hardCinematic) and (rt.skillCommitKeepGrounded == true)
		local destPos, aimAt, targetAirborne, standY = computeTargetStickDest(hrp, hum, target, aimPart, groundY, now, forceGrounded)
		if not holdSkillCommit then
			teleportZeroVel(hrp, CFrame.lookAt(destPos, aimAt), false)
		elseif not hardCinematic then
			if rt.lastHoverActive then
				destroyHoverStabilizer()
			end
			local rawCommit = rt.skillCommitSkill or ""
			local isCECommit = string.sub(rawCommit, -5) == " (CE)"
			local rawSkill = string.gsub(rawCommit, " %(CE%)$", "")
			local isRangedCommit = (sp.RANGED_COMMIT_SKILLS[rawSkill] == true) or (rawSkill == "Divinity" and isCECommit)
			if isRangedCommit then
				local rangedCap = math.clamp((rt.skillCommitRange or 40) * 0.25, 7, 15)
				local curDist = (hrp.Position - aimPart.Position).Magnitude
				if curDist > rangedCap then
					local flatAway = Vector3.new(hrp.Position.X - aimPart.Position.X, 0, hrp.Position.Z - aimPart.Position.Z)
					local unitAway = flatAway.Magnitude > 0.2 and flatAway.Unit or Vector3.new(0, 0, 1)
					local targetDist = math.clamp(rangedCap - 2, 6, 13)
					local closeY = (forceGrounded or not targetAirborne) and standY or destPos.Y
					local closePos = Vector3.new(
						aimPart.Position.X + unitAway.X * targetDist,
						closeY,
						aimPart.Position.Z + unitAway.Z * targetDist
					)
					local closeLook = Vector3.new(aimPart.Position.X, closePos.Y, aimPart.Position.Z)
					teleportZeroVel(hrp, CFrame.lookAt(closePos, closeLook), false, true)
				end
			elseif (hrp.Position - destPos).Magnitude > 1.4 then
				teleportZeroVel(hrp, CFrame.lookAt(destPos, aimAt), false, true)
			end
			if rt.skillCommitKeepGrounded and hum.FloorMaterial == Enum.Material.Air and not hrp.Anchored and not isHardCutsceneOrAnchorLocked() then
				sp.snapGroundedForCast(hrp, hum, target, groundY)
			end
			sp.aimForTarget(hrp, target, rt.skillCommitAimMode or "FaceFlat", rawSkill == "HollowPurple200", rawSkill)
		else
			if rt.lastHoverActive then
				destroyHoverStabilizer()
			end
			local rawSkill = string.gsub(rt.skillCommitSkill or "", " %(CE%)$", "")
			sp.aimForTarget(hrp, target, rt.skillCommitAimMode or "FaceFlat", rawSkill == "HollowPurple200", rawSkill)
		end

		runCombatAttackCycle(hrp, hum, (hrp.Position - aimPart.Position).Magnitude, now, maxM1Dist or 15, target, groundY)
		return holdSkillCommit
	end

	function sp.neutralizeAbilityMovers(hrp: BasePart, aimPos: Vector3)
		if not hrp or hrp.Anchored then
			return
		end
		for _, child in ipairs(hrp:GetChildren()) do
			if child:IsA("BodyVelocity") then
				if child.Name ~= "ZeroSnowCombatHoverBV" and child.Name ~= "ZeroSnowFlyBV" then
					pcall(function()
						child.Velocity = Vector3.zero
					end)
				end
			elseif child:IsA("LinearVelocity") then
				pcall(function()
					child.VectorVelocity = Vector3.zero
				end)
			elseif child:IsA("AlignOrientation") or child:IsA("BodyGyro") then
				if (aimPos - hrp.Position).Magnitude > 0.15 then
					pcall(function()
						(child :: any).CFrame = CFrame.lookAt(hrp.Position, aimPos)
					end)
				end
			end
		end
	end

	function sp.followActiveCommit(now: number)
		local kamRush = sp.isKamutokeRushActive()
		local commitLive = (rt.skillCommitTarget ~= nil and now < ((rt.skillCommitUntil or 0) + 1.25))
		if not cfg.AutoFarm or (not kamRush and not commitLive) then
			return
		end
		if rt.inLowHpRetreat or now < rt.stunEvadeUntil or now < rt.manualEvadeUntil or now < rt.bossClimbBreakUntil or rt.inAirWeave or rt.phaseBlinkOut or rt.blockingActive or rt.cachedGojoHazard ~= nil or rt.cachedChristmasHazard ~= nil then
			return
		end
		local tObj = rt.activeTargetObj
		if type(tObj) ~= "table" or not tObj.root or not tObj.root.Parent or tObj.isBurrowed then
			return
		end
		if not kamRush and tObj.model ~= rt.skillCommitTarget then
			return
		end
		local _, hrp, hum = GameBridge:GetCharacterParts()
		if not hrp or not hum or hum.Health <= 0 or sp.isHardCutsceneOrCinematicLock(nil) then
			return
		end
		local aimPart = sp.getTargetAimPart(tObj) or tObj.root
		local aimPos = aimPart.Position + Vector3.new(0, aimPart.Size.Y * 0.14, 0)
		sp.neutralizeAbilityMovers(hrp, aimPos)

		local groundY = rt.activeGroundY or hrp.Position.Y
		if rt.skillCommitIsRanged and not kamRush then
			local flatAway = Vector3.new(hrp.Position.X - aimPart.Position.X, 0, hrp.Position.Z - aimPart.Position.Z)
			local distXZ = flatAway.Magnitude
			local unitAway = distXZ > 0.2 and flatAway.Unit or Vector3.new(0, 0, 1)
			local forceGrounded = (rt.skillCommitKeepGrounded == true) or ((tObj.root.Position.Y - groundY) <= 12)
			local hipOffset = (hum.HipHeight > 0 and (hrp.Size.Y * 0.5 + hum.HipHeight)) or 3.0
			local standY = math.clamp(groundY + hipOffset, groundY + 2.2, groundY + 4.2)
			local keepDist = math.clamp(distXZ, 6.5, 11.5)
			local destY = forceGrounded and standY or math.max(groundY + 2.5, aimPart.Position.Y)
			local pocketPos = Vector3.new(aimPart.Position.X + unitAway.X * keepDist, destY, aimPart.Position.Z + unitAway.Z * keepDist)
			local lookPt = Vector3.new(aimPart.Position.X, pocketPos.Y, aimPart.Position.Z)
			if distXZ < 4.5 or distXZ > 12.5 or math.abs(hrp.Position.Y - pocketPos.Y) > 2.2 then
				teleportZeroVel(hrp, CFrame.lookAt(pocketPos, lookPt), false, true)
			end
		else
			local destPos, aimAt = computeTargetStickDest(hrp, hum, tObj, aimPart, groundY, now, rt.skillCommitKeepGrounded == true)
			local snapTol = kamRush and 0.65 or 0.85
			if (hrp.Position - destPos).Magnitude > snapTol then
				teleportZeroVel(hrp, CFrame.lookAt(destPos, aimAt), false, true)
			end
		end
		local rawSkill = kamRush and "Divinity" or string.gsub(rt.skillCommitSkill or "", " %(CE%)$", "")
		sp.aimForTarget(hrp, tObj, "FaceFlat", rawSkill == "HollowPurple200", rawSkill)
	end

	function sp.stepSkillStickRender()
		if rt.destroyed or not cfg.AutoFarm or not isInLiveRunOrCombat() then
			return
		end
		if isHardCutsceneOrAnchorLocked() then
			return
		end
		local now = os.clock()
		if rt.inLowHpRetreat or now < rt.stunEvadeUntil or now < rt.manualEvadeUntil or now < rt.bossClimbBreakUntil or rt.inAirWeave or rt.phaseBlinkOut or rt.blockingActive or rt.cachedGojoHazard ~= nil or rt.cachedChristmasHazard ~= nil then
			return
		end
		local tObj = rt.activeTargetObj
		if type(tObj) ~= "table" or not tObj.root or not tObj.root.Parent or tObj.isBurrowed then
			return
		end
		local _, hrp, hum = GameBridge:GetCharacterParts()
		if not hrp or not hum or hum.Health <= 0 or hrp.Anchored then
			return
		end
		local kamRush = sp.isKamutokeRushActive()
		local ac = getCombatController("Ability/AbilityController")
		local castingNow = (ac and ac.CastingAbility ~= nil and ac.CastingAbility ~= false) and true or false
		local commitActive = (rt.skillCommitTarget ~= nil and tObj.model == rt.skillCommitTarget and now < ((rt.skillCommitUntil or 0) + 1.25))
		local animActive = sp.isCastOrAnimActive(ac)
		if not kamRush and not commitActive and not castingNow and not animActive then
			return
		end
		if not kamRush and sp.isHardCutsceneOrCinematicLock(ac) then
			return
		end
		local aimPart = sp.getTargetAimPart(tObj) or tObj.root
		if not aimPart or not aimPart.Parent then
			return
		end
		local aimPos = aimPart.Position + Vector3.new(0, aimPart.Size.Y * 0.14, 0)
		sp.neutralizeAbilityMovers(hrp, aimPos)

		local groundY = rt.activeGroundY or hrp.Position.Y
		if rt.skillCommitIsRanged and not kamRush then
			local flatAway = Vector3.new(hrp.Position.X - aimPart.Position.X, 0, hrp.Position.Z - aimPart.Position.Z)
			local distXZ = flatAway.Magnitude
			local unitAway = distXZ > 0.2 and flatAway.Unit or Vector3.new(0, 0, 1)
			local forceGrounded = (rt.skillCommitKeepGrounded == true) or ((tObj.root.Position.Y - groundY) <= 12)
			local hipOffset = (hum.HipHeight > 0 and (hrp.Size.Y * 0.5 + hum.HipHeight)) or 3.0
			local standY = math.clamp(groundY + hipOffset, groundY + 2.2, groundY + 4.2)
			local keepDist = math.clamp(distXZ, 6.5, 11.5)
			local destY = forceGrounded and standY or math.max(groundY + 2.5, aimPart.Position.Y)
			local pocketPos = Vector3.new(aimPart.Position.X + unitAway.X * keepDist, destY, aimPart.Position.Z + unitAway.Z * keepDist)
			local lookPt = Vector3.new(aimPart.Position.X, pocketPos.Y, aimPart.Position.Z)
			if distXZ < 4.5 or distXZ > 12.5 or math.abs(hrp.Position.Y - pocketPos.Y) > 2.2 then
				teleportZeroVel(hrp, CFrame.lookAt(pocketPos, lookPt), false, true)
			elseif (lookPt - hrp.Position).Magnitude > 0.1 then
				pcall(function()
					hrp.AssemblyLinearVelocity = Vector3.zero
					hrp.AssemblyAngularVelocity = Vector3.zero
					hrp.CFrame = CFrame.lookAt(hrp.Position, lookPt)
				end)
			end
		else
			local destPos, aimAt = computeTargetStickDest(hrp, hum, tObj, aimPart, groundY, now, rt.skillCommitKeepGrounded == true)
			if (hrp.Position - destPos).Magnitude > 0.75 then
				teleportZeroVel(hrp, CFrame.lookAt(destPos, aimAt), false, true)
			elseif (aimAt - hrp.Position).Magnitude > 0.1 then
				pcall(function()
					hrp.AssemblyLinearVelocity = Vector3.zero
					hrp.AssemblyAngularVelocity = Vector3.zero
					hrp.CFrame = CFrame.lookAt(hrp.Position, aimAt)
				end)
			end
		end
	end

	local function hasSimpleDomainActive(myPos: Vector3, myChar: Model): boolean
		if myChar:GetAttribute("SimpleDomain") == true then
			return true
		end
		local fxFolder = Workspace:FindFirstChild("Effects")
		if fxFolder then
			for _, ch in ipairs(fxFolder:GetChildren()) do
				local low = string.lower(ch.Name)
				if string.find(low, "simpledomain", 1, true) ~= nil then
					local p = getInstanceWorldPos(ch)
					if p and (p - myPos).Magnitude <= 18 then
						return true
					end
				end
			end
		end
		return false
	end

	local function detectBossDomain(target: any, hrp: BasePart, now: number): any
		local myChar = hrp.Parent
		if not myChar or not myChar:IsA("Model") then
			return nil
		end
		local inClash = (myChar:GetAttribute("Clash") == true) or (rt.domainClashActive and now < rt.domainClashEndAt)
		if rt.domainClashActive and now >= rt.domainClashEndAt then
			rt.domainClashActive = false
		end

		local casting = false
		local active = false
		local center: Vector3? = nil
		local label = ""

		local du = getDomainUtility()
		if type(du) == "table" then
			if type(du.CastingDomains) == "table" then
				for casterModel, info in pairs(du.CastingDomains) do
					if casterModel ~= myChar then
						casting = true
						local cr = (typeof(casterModel) == "Instance" and casterModel:IsA("Model")) and (casterModel:FindFirstChild("HumanoidRootPart") or casterModel.PrimaryPart)
						if cr and cr:IsA("BasePart") then
							center = cr.Position
						elseif type(info) == "table" and typeof(info.Position) == "Vector3" then
							center = info.Position
						end
						label = (typeof(casterModel) == "Instance" and casterModel.Name) or "BossCast"
						break
					end
				end
			end
			if type(du.ActiveDomains) == "table" then
				local lpName = LocalPlayer and string.lower(LocalPlayer.Name) or ""
				local mcName = string.lower(myChar.Name)
				for key, pos in pairs(du.ActiveDomains) do
					if typeof(pos) == "Vector3" then
						local lowKey = string.lower(tostring(key))
						local isMine = (mcName ~= "" and string.find(lowKey, mcName, 1, true) ~= nil)
							or (lpName ~= "" and string.find(lowKey, lpName, 1, true) ~= nil)
						if not isMine then
							active = true
							center = pos
							label = tostring(key)
							break
						end
					end
				end
			end
		end

		local function inspectNpcForDomain(m: Instance?)
			if not m or not m:IsA("Model") or m == myChar or Players:GetPlayerFromCharacter(m) then
				return
			end
			local mRoot = m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart
			local mPos = (mRoot and mRoot:IsA("BasePart")) and mRoot.Position or nil
			if m:GetAttribute("Clash") == true or m:GetAttribute("WeeklySukunaOverlap") == true then
				inClash = true
				center = center or mPos
			end
			if m:GetAttribute("DomainCasting") == true
				or m:GetAttribute("CastingDomain") == true
				or (m:GetAttribute("WeeklyDaburaSign") ~= nil and m:GetAttribute("WeeklyDaburaSign") ~= false)
			then
				casting = true
				center = center or mPos
				if label == "" then
					label = m.Name .. " Cast"
				end
			end
			if m:GetAttribute("WeeklySukunaShrine") ~= nil and m:GetAttribute("WeeklySukunaShrine") ~= false then
				casting = true
				active = true
				center = center or mPos
				if label == "" then
					label = m.Name .. " Shrine"
				end
			end
			if m:GetAttribute("InDomain") ~= nil or m:GetAttribute("Domain") ~= nil then
				active = true
				center = center or mPos
				if label == "" then
					label = m.Name
				end
			end
			local mHum = m:FindFirstChildOfClass("Humanoid")
			local anim = mHum and mHum:FindFirstChildOfClass("Animator")
			if anim then
				local okTr, tracks = pcall(anim.GetPlayingAnimationTracks, anim)
				if okTr and type(tracks) == "table" then
					for _, tr in ipairs(tracks) do
						local tLow = string.lower(tr.Name or "")
						local aId = (tr.Animation and string.lower(tr.Animation.AnimationId or "")) or ""
						if string.find(tLow, "domain", 1, true) ~= nil
							or string.find(tLow, "malevolentshrine", 1, true) ~= nil
							or string.find(tLow, "shrinesign", 1, true) ~= nil
							or string.find(tLow, "unlimitedvoid", 1, true) ~= nil
							or string.find(aId, "domain", 1, true) ~= nil
						then
							casting = true
							center = center or mPos
							label = tr.Name ~= "" and tr.Name or (m.Name .. " DomainCast")
							break
						end
					end
				end
			end
		end

		if target and target.model then
			inspectNpcForDomain(target.model)
		end
		local living = Workspace:FindFirstChild("Living")
		if living then
			for _, ch in ipairs(living:GetChildren()) do
				if not target or ch ~= target.model then
					inspectNpcForDomain(ch)
				end
			end
		end

		if myChar:GetAttribute("InDomain") ~= nil then
			active = true
			if not center and target and target.root then
				center = target.root.Position
			end
		end

		local fxFolder = Workspace:FindFirstChild("Effects")
		if fxFolder then
			local ownShrineLive = now < (rt.ownIncompleteShrineUntil or 0)
			for _, ch in ipairs(fxFolder:GetChildren()) do
				local low = string.lower(ch.Name)
				local isShrineFx = (string.find(low, "shrine", 1, true) ~= nil or string.find(low, "borderflames", 1, true) ~= nil)
					and string.find(low, "malevolentshrine", 1, true) == nil
				if string.find(low, "simpledomain", 1, true) == nil
					and not (ownShrineLive and isShrineFx)
					and (string.find(low, "domain", 1, true) ~= nil
						or string.find(low, "unlimitedvoid", 1, true) ~= nil
						or string.find(low, "malevolentshrine", 1, true) ~= nil
						or string.find(low, "shrine", 1, true) ~= nil)
				then
					local fxPos = getInstanceWorldPos(ch)
					if fxPos and (fxPos - hrp.Position).Magnitude <= 185 then
						if not active and not casting then
							casting = true
							center = fxPos
							label = ch.Name
						end
					end
				end
			end
		end

		if not inClash and not casting and not active then
			return nil
		end
		return {
			inClash = inClash,
			casting = casting,
			active = active,
			center = center or (target and target.root and target.root.Position) or hrp.Position,
			label = (label ~= "" and label) or "Boss Domain",
		}
	end

	local function handleBossDomainCancel(dom: any, target: any, hrp: BasePart, groundY: number, now: number): boolean
		local myChar = hrp.Parent
		if not dom or not myChar or not myChar:IsA("Model") then
			return false
		end
		local agCtrl = getCombatController("Agent/AgentController")
		local ac = getCombatController("Ability/AbilityController")
		local cc = getCombatController("Cooldown/CooldownController")

		local awPct = (agCtrl and tonumber(agCtrl.AwakeningProgress)) or rt.awakeningPct or 0
		local isGojoBoss = (rt.activeMapKind == "Gojo")
		local myHum = myChar:FindFirstChildOfClass("Humanoid")

		-- Never cast Player Domain across any PVE map/boss/mob: respond with SimpleDomain, fast Skills-First interrupt, or escape
		-- 1) Active Domain Clash -> Stay aggressive on target inside clash
		if dom.inClash then
			if target and not target.isBurrowed and myHum then
				positionAndAttackTarget(hrp, myHum, target, groundY, now, 15)
			end
			rt.domainStatusLabel = "Domain Clash Active!"
			rt.modeLabel = "Domain Clash (" .. dom.label .. ")"
			return true
		end

		-- 2) Boss is winding up Domain Cast / Sign -> SimpleDomain (10%); non-Gojo rushes with Skills-First interrupt, Gojo evacuates if no SimpleDomain
		if dom.casting and not dom.active and target and not target.isBurrowed then
			local sdCastReady = hasSimpleDomainActive(hrp.Position, myChar)
			if not sdCastReady and awPct >= 10 and (now - rt.lastSimpleDomAt) >= 1.8 and ac and type(ac.ActivateAbility) == "function" then
				if not isAbilityOnCooldown(ac, cc, "SimpleDomain") then
					rt.lastSimpleDomAt = now
					local okPre, resPre = pcall(ac.ActivateAbility, ac, "SimpleDomain")
					if okPre and resPre == true then
						sdCastReady = true
					end
					rt.lastAction = "SimpleDomain Pre-Cast Shield!"
				end
			end
			if (not isGojoBoss or sdCastReady) and myHum then
				positionAndAttackTarget(hrp, myHum, target, groundY, now, 15)
				rt.domainStatusLabel = isGojoBoss and "SimpleDomain Shield (No Domain)" or "Interrupting Boss Domain (No Domain)"
				rt.modeLabel = isGojoBoss and "Gojo Domain -> SimpleDomain" or "Interrupting Domain Cast!"
				return true
			end
		end

		-- 3) Boss Domain is already active: deploy fast SimpleDomain (no Domain Clash slowdown), else escape outside Domain radius!
		local sdOn = hasSimpleDomainActive(hrp.Position, myChar)
		if not sdOn and awPct >= 10 and (now - rt.lastSimpleDomAt) >= 1.8 and ac and type(ac.ActivateAbility) == "function" then
			if not isAbilityOnCooldown(ac, cc, "SimpleDomain") then
				rt.lastSimpleDomAt = now
				local okSD, resSD = pcall(ac.ActivateAbility, ac, "SimpleDomain")
				if okSD and resSD == true then
					sdOn = true
					rt.lastAction = "Activated SimpleDomain counter!"
				end
			end
		end
		if sdOn then
			rt.domainStatusLabel = "SimpleDomain Active (+15% DMG, No Domain)"
			return false
		end

		if sp.isSkillOrCutsceneProtected() then
			return false
		end

		clearSkillCommitInsurance()
		local dCenter = dom.center
		if (hrp.Position - dCenter).Magnitude < (DOMAIN_SAFE_DIST - 6) then
			if rt.m1Active then
				setM1State(false)
			end
			local outXZ = Vector3.new(hrp.Position.X - dCenter.X, 0, hrp.Position.Z - dCenter.Z)
			if outXZ.Magnitude < 2 and rt.arenaCenter then
				outXZ = Vector3.new(rt.arenaCenter.X - dCenter.X, 0, rt.arenaCenter.Z - dCenter.Z)
			end
			if outXZ.Magnitude < 2 then
				outXZ = Vector3.new(1, 0, 0)
			else
				outXZ = outXZ.Unit
			end
			local escY = isGojoBoss and (groundY + GOJO_EVADE_HEIGHT) or (groundY + 38)
			local escapePos = Vector3.new(dCenter.X + outXZ.X * DOMAIN_SAFE_DIST, escY, dCenter.Z + outXZ.Z * DOMAIN_SAFE_DIST)
			teleportZeroVel(hrp, CFrame.lookAt(escapePos, Vector3.new(dCenter.X, escapePos.Y, dCenter.Z)), true)
			rt.domainStatusLabel = "Escaping Boss Domain (No Domain)"
			rt.modeLabel = isGojoBoss and "Escaping Gojo Domain!" or "Escaping Boss Domain!"
			return true
		end
		return false
	end

	local function detectGojoBlockCue(myChar: Model, hrp: BasePart, target: any, now: number): (boolean, string, Vector3?)
		local pg = LocalPlayer and LocalPlayer:FindFirstChildOfClass("PlayerGui")
		if pg then
			local cueGui = pg:FindFirstChild("TutorialMoveCue")
			if cueGui and cueGui:IsA("ScreenGui") and cueGui.Enabled then
				for _, desc in ipairs(cueGui:GetDescendants()) do
					if desc:IsA("TextLabel") and desc.Visible then
						local low = string.lower(desc.Text or "")
						if string.find(low, "block", 1, true) ~= nil then
							return true, "Blocking Gojo Blue Cue!", nil
						end
					end
				end
			end
		end

		for _, desc in ipairs(hrp:GetDescendants()) do
			if desc:IsA("Sound") and desc.Name == "GojoMaxBlueCharge" and desc.IsPlaying then
				return true, "Blocking Blue Charge!", nil
			elseif desc:IsA("Attachment") and desc.Name == "Mark" and desc:FindFirstChild("Approach") ~= nil then
				return true, "Blocking DebrisBall Mark!", nil
			elseif (desc.Name == "Crackle" or desc.Name == "Lock") and desc:IsA("Attachment") then
				for _, em in ipairs(desc:GetDescendants()) do
					if em:IsA("ParticleEmitter") and em.Enabled then
						return true, "Blocking DebrisBall Mark!", nil
					end
				end
			end
		end

		if rt.activeMapKind ~= "Gojo" then
			return false, "", nil
		end

		local fxFolder = Workspace:FindFirstChild("Effects")
		if fxFolder then
			local myPos = hrp.Position
			for _, ch in ipairs(fxFolder:GetChildren()) do
				if ch.Name == "WeeklyGojoDebrisBallMark" then
					local p = getInstanceWorldPos(ch)
					if p and (p - myPos).Magnitude <= 34 then
						return true, "Blocking Gojo Blue Pull!", nil
					end
				end
			end
		end

		if target and target.hum then
			local anim = target.hum:FindFirstChildOfClass("Animator")
			if anim then
				local okTr, tracks = pcall(anim.GetPlayingAnimationTracks, anim)
				if okTr and type(tracks) == "table" then
					for _, tr in ipairs(tracks) do
						local tLow = string.lower(tr.Name or "")
						if tLow == "gojopullidle" then
							return true, "Blocking Gojo Pull Hold!", nil
						end
					end
				end
			end
		end

		return false, "", nil
	end

	local function hasActiveVisualEmitter(inst: Instance, requireAny: boolean?): boolean
		local sawAny = false
		for _, d in ipairs(inst:GetDescendants()) do
			if d:IsA("ParticleEmitter") or d:IsA("Beam") or d:IsA("Trail") then
				sawAny = true
				if d.Enabled then
					return true
				end
			end
		end
		if requireAny then
			return false
		end
		return not sawAny
	end

	local function scanGojoHazards(myPos: Vector3, groundY: number, bossPos: Vector3?, now: number, target: any): any
		table.clear(rt.gojoMineZones)
		if rt.activeMapKind ~= "Gojo" then
			rt.cachedGojoHazard = nil
			rt.wasUsingPurpleCover = false
			return nil
		end
		if (now - rt.lastFxScanAt) < 0.03 then
			return rt.cachedGojoHazard
		end
		rt.lastFxScanAt = now

		local fxFolder = Workspace:FindFirstChild("Effects")
		local slabsFolder = Workspace:FindFirstChild("WeeklyGojoSlabs")
		local hasPurpleNuke = false
		local hasHollowPurple = false
		local sawBurstFinishVfx = false
		local hasShelterCue = false
		local pgGui = LocalPlayer and LocalPlayer:FindFirstChildOfClass("PlayerGui")
		if pgGui then
			local cue = pgGui:FindFirstChild("ShelterCue")
			if cue then
				if cue:IsA("ScreenGui") then
					if cue.Enabled then
						hasShelterCue = true
					end
				else
					hasShelterCue = true
				end
			end
		end
		if Lighting:FindFirstChild("WeeklyGojoPurpleDim") ~= nil or hasShelterCue then
			hasPurpleNuke = true
			hasHollowPurple = true
		end
		if Lighting:FindFirstChild("WeeklyGojoPurpleFlash") ~= nil then
			sawBurstFinishVfx = true
		end
		local purplePos: Vector3? = nil
		local purpleDir: Vector3? = nil
		local lanePos: Vector3? = nil
		local laneDir: Vector3? = nil
		local purple200BeamPos: Vector3? = nil
		local purple200BeamDir: Vector3? = nil
		local redReturnPos: Vector3? = nil
		local redReturnDir: Vector3? = nil
		local redReturnDist = math.huge
		local myChar = LocalPlayer and LocalPlayer.Character
		local hasRedReturnHighlight = false
		if myChar then
			for _, mc in ipairs(myChar:GetChildren()) do
				if mc:IsA("Highlight") and mc.OutlineColor.R > 0.85 and mc.OutlineColor.G < 0.35 and mc.OutlineColor.B < 0.35 then
					hasRedReturnHighlight = true
					break
				end
			end
		end
		local coverPos: Vector3? = nil
		local coverDist = math.huge
		local dangerPos: Vector3? = nil
		local dangerSide = 34
		local dangerHeight = GOJO_EVADE_HEIGHT
		local dangerReason = ""
		local dangerPriority = false
		local usePerp = false
		local useGroundOrbit = false

		local function isInRedRange(p: Vector3, maxXZ: number): (boolean, number)
			local xz = Vector3.new(p.X - myPos.X, 0, p.Z - myPos.Z).Magnitude
			local d3D = (p - myPos).Magnitude
			return (xz <= maxXZ and d3D <= 165), xz
		end

		if fxFolder then
			for _, ch in ipairs(fxFolder:GetChildren()) do
				local n = ch.Name
				-- Track active Blue Mines on floor for grounded avoidance (do not hover sky for 10s mines!)
				if n == "WeeklyGojoBlueMineSwirl" or n == "WeeklyGojoBlueMineRim" or n == "WeeklyBossOrb" then
					if hasActiveVisualEmitter(ch, false) then
						local mp = getInstanceWorldPos(ch)
						if mp and (mp - myPos).Magnitude <= 50 then
							table.insert(rt.gojoMineZones, mp)
						end
					end
				-- Post-burst UnlimitedPurple VFX (spawned AFTER detonation! WeeklyGojoPurpleShell also spawns during collapse 0.4s before burst, so EXCLUDE it!)
				elseif n == "WeeklyGojoPurpleDust" or n == "WeeklyGojoPurpleLight" then
					sawBurstFinishVfx = true
				elseif n == "WeeklyGojoPurpleAsh" then
					-- Particle emitters turn off after 4s while part persists for 7.2s more; gate on active emitters only!
					if hasActiveVisualEmitter(ch, true) then
						sawBurstFinishVfx = true
					end
				elseif n == "WeeklyBossHollowPurple200" then
					-- Used BOTH in UnlimitedPurple post-burst AND PurpleLane moving beam! Disambiguated below via sawBurstFinishVfx/cover/ray
					if ch:IsA("BasePart") and hasActiveVisualEmitter(ch, true) then
						local lDir3D = ch.CFrame.LookVector
						if lDir3D.Magnitude > 0.05 then
							lDir3D = lDir3D.Unit
							local toMe = myPos - ch.Position
							local fwd = toMe:Dot(lDir3D)
							local closestPt = ch.Position + lDir3D * math.clamp(fwd, 0, 120)
							if fwd >= -12 and (myPos - closestPt).Magnitude <= 26 then
								purple200BeamPos = ch.Position
								purple200BeamDir = lDir3D
							end
						end
					end
				-- Pre-burst UnlimitedPurple markers (while charging/collapsing BEFORE burst)
				elseif n == "WeeklyGojoMaxBlue" then
					if hasActiveVisualEmitter(ch, true) then
						hasPurpleNuke = true
						hasHollowPurple = true
						purplePos = getInstanceWorldPos(ch) or purplePos
					end
				elseif n == "WeeklyGojoPurpleCore" then
					local pl = ch:FindFirstChildWhichIsA("PointLight", true)
					if (pl and pl.Enabled) or hasActiveVisualEmitter(ch, false) then
						hasPurpleNuke = true
						hasHollowPurple = true
						purplePos = getInstanceWorldPos(ch) or purplePos
					end
				elseif n == "WeeklyBossHollowPurple" or n == "HollowPurple" then
					-- BouncingPurple (Scale=0.5, Speed=95, can bounce into the sky!) -> Full 3D ray + sphere check!
					if hasActiveVisualEmitter(ch, true) then
						local pp = getInstanceWorldPos(ch)
						if pp then
							local d3D = (pp - myPos).Magnitude
							local hitRay = false
							local lDir3D = ch:IsA("BasePart") and ch.CFrame.LookVector or Vector3.zero
							if lDir3D.Magnitude > 0.05 then
								lDir3D = lDir3D.Unit
								local toMe = myPos - pp
								local fwd = toMe:Dot(lDir3D)
								local closestPt = pp + lDir3D * math.clamp(fwd, 0, 72)
								if fwd >= -6 and fwd <= 72 and (myPos - closestPt).Magnitude <= 20 then
									hitRay = true
								end
							end
							if d3D <= 46 or hitRay then
								hasHollowPurple = true
								purplePos = pp
								purpleDir = (lDir3D.Magnitude > 0.05) and lDir3D or ((myPos - pp).Magnitude > 0.5 and (myPos - pp).Unit or Vector3.new(1, 0, 0))
								dangerHeight = 26
							end
						end
					end
				elseif n == "WeeklyBossBolt" then
					-- Wave 3 Gojo RedVolley / RedReturn orbs: Speed=55..150, BlackFlashDamage=80 -> tele high into sky to evade!
					local isReturnOrb = hasRedReturnHighlight or (ch:FindFirstChildWhichIsA("Trail", true) ~= nil)
					if isReturnOrb and hasActiveVisualEmitter(ch, true) then
						local bp = getInstanceWorldPos(ch)
						if bp then
							local inRange, dXZ = isInRedRange(bp, 95)
							if inRange and dXZ < redReturnDist then
								redReturnDist = dXZ
								redReturnPos = bp
								local bDir = ch:IsA("BasePart") and ch.CFrame.LookVector or Vector3.zero
								redReturnDir = (bDir.Magnitude > 0.05) and bDir.Unit or ((myPos - bp).Magnitude > 0.5 and (myPos - bp).Unit or Vector3.new(0, 0, 1))
							end
						end
					elseif not dangerPos and hasActiveVisualEmitter(ch) then
						local lp = getInstanceWorldPos(ch)
						if lp and isInRedRange(lp, 95) then
							dangerPos = bossPos or lp
							dangerSide = 44
							dangerHeight = GOJO_RED_EVADE_HEIGHT
							dangerPriority = true
							useGroundOrbit = false
							dangerReason = "High Sky Evade: Gojo Red Bolt!"
						end
					end
				elseif n == "Lane" and ch:IsA("BasePart") then
					local lDir3D = ch.CFrame.LookVector
					if lDir3D.Magnitude >= 0.05 then
						lDir3D = lDir3D.Unit
						local toMe = myPos - ch.Position
						local fwd3 = toMe:Dot(lDir3D)
						local closestPt = ch.Position + lDir3D * math.clamp(fwd3, 0, 160)
						local perp3 = (myPos - closestPt).Magnitude
						if fwd3 >= -8 and perp3 <= 24 then
							hasHollowPurple = true
							lanePos = ch.Position
							laneDir = lDir3D
						end
					end
				elseif n == "WeeklyGojoCoverShade" then
					local beam = ch:FindFirstChildWhichIsA("Beam", true)
					local isBadCrimson = false
					local isFadingPostBurst = false
					if beam then
						if not beam.Enabled then
							isFadingPostBurst = true
						elseif beam.Color then
							local kps = beam.Color.Keypoints
							if kps and #kps > 0 then
								local c = kps[1].Value
								if c.R > 0.40 and c.G < 0.25 and c.B < 0.25 then
									isBadCrimson = true
								elseif (not hasShelterCue) and (beam.LightEmission >= 0.99 or (c.R >= 0.70 and c.G >= 0.82 and c.B >= 0.90)) then
									-- WeeklyGojoCover sets Beam.LightEmission=1 & Color(190,225,255) during post-burst fade after ShelterCue is removed
									isFadingPostBurst = true
									sawBurstFinishVfx = true
								end
							end
						end
					elseif not hasPurpleNuke and not hasShelterCue then
						isFadingPostBurst = true
					end
					if not isBadCrimson and not isFadingPostBurst then
						local sp = getInstanceWorldPos(ch)
						if sp then
							-- Place squarely inside shelter Spot (+5 studs along Shade LookVector) so never clipping slab wall
							if ch:IsA("BasePart") then
								local lookXZ = Vector3.new(ch.CFrame.LookVector.X, 0, ch.CFrame.LookVector.Z)
								if lookXZ.Magnitude > 0.05 then
									sp = ch.Position + lookXZ.Unit * 5.0
								end
							end
							local d = (sp - myPos).Magnitude
							if d < coverDist then
								coverDist = d
								coverPos = sp
							end
						end
					end
				elseif n == "GroundTelegraph" and ch:IsA("BasePart") then
					local teleRadius = math.max(ch.Size.X, ch.Size.Z) / 2.6 + 5
					if (ch.Position - myPos).Magnitude <= teleRadius then
						dangerPos = ch.Position
						dangerSide = math.max(teleRadius + 14, 34)
						dangerHeight = GOJO_EVADE_HEIGHT
						dangerReason = "Fast Evade: Slab Telegraph!"
					end
				elseif n == "WeeklyGojoCarriedSlab" then
					local slabSize = ch:IsA("BasePart") and math.max(ch.Size.X, ch.Size.Z) or 16
					local slabRad = slabSize * 0.65 + 16
					local sp = getInstanceWorldPos(ch)
					if sp and (sp - myPos).Magnitude <= math.max(slabRad, 38) then
						dangerPos = sp
						dangerSide = math.max(slabRad + 12, 38)
						dangerHeight = GOJO_EVADE_HEIGHT + 2
						dangerReason = (slabSize >= 24) and "Fast Evade: Giant Rock Throw!" or "Fast Evade: Rock Throw!"
					end
				elseif not dangerPos and string.find(n, "WeeklyGojoCrush", 1, true) ~= nil then
					if hasActiveVisualEmitter(ch) then
						local hp = getInstanceWorldPos(ch)
						if hp and (hp - myPos).Magnitude <= 16 then
							dangerPos = hp
							dangerSide = 24
							dangerHeight = 26
							dangerReason = "Hopping Over Infinity Crush"
						end
					end
				elseif not dangerPos and (n == "WeeklyBossReversalRedOrb" or n == "WeeklyBossBolt") then
					if hasActiveVisualEmitter(ch) then
						local lp = getInstanceWorldPos(ch)
						if lp and isInRedRange(lp, 95) then
							dangerPos = bossPos or lp
							dangerSide = 44
							dangerHeight = GOJO_RED_EVADE_HEIGHT
							dangerPriority = true
							useGroundOrbit = false
							dangerReason = "High Sky Evade: Gojo Red Shot!"
						end
					end
				elseif not dangerPos and string.find(n, "WeeklyBossWeeklyGojo", 1, true) ~= nil then
					local sp = getInstanceWorldPos(ch)
					if sp and (sp - myPos).Magnitude <= 34 then
						dangerPos = sp
						dangerSide = 38
						dangerHeight = GOJO_EVADE_HEIGHT + 2
						dangerReason = "Dodging Giant Slab!"
					end
				end
			end
		end

		if target and target.model and bossPos then
			local rightArm = target.model:FindFirstChild("Right Arm")
			if rightArm and rightArm:FindFirstChild("Charge") ~= nil then
				if hasActiveVisualEmitter(rightArm) and isInRedRange(bossPos, 115) then
					dangerPos = dangerPos or bossPos
					dangerSide = 44
					dangerHeight = GOJO_RED_EVADE_HEIGHT
					dangerPriority = true
					useGroundOrbit = false
					if dangerReason == "" then
						dangerReason = "High Sky Evade: Red Volley Aim!"
					end
				end
			end
			for _, desc in ipairs(target.model:GetDescendants()) do
				if desc:IsA("Sound") and desc.Name == "HollowPurple200AimLoop" and desc.IsPlaying then
					hasHollowPurple = true
					break
				elseif desc.Name == "HollowCharged" and hasActiveVisualEmitter(desc, true) then
					hasHollowPurple = true
					break
				end
			end
			if target.hum then
				local anim = target.hum:FindFirstChildOfClass("Animator")
				if anim then
					local okTr, tracks = pcall(anim.GetPlayingAnimationTracks, anim)
					if okTr and type(tracks) == "table" then
						for _, tr in ipairs(tracks) do
							local tLow = string.lower(tr.Name or "")
							if tLow == "newhollowtehcniquepurple" or tLow == "hollowpurple200shoot" then
								hasHollowPurple = true
								break
							elseif not dangerPos and tLow == "newmaxbluerelease" then
								if (bossPos - myPos).Magnitude <= 50 then
									dangerPos = bossPos
									dangerSide = 40
									dangerHeight = GOJO_EVADE_HEIGHT
									useGroundOrbit = false
									dangerReason = "Fast Evade: Rock Throw!"
								end
							elseif not dangerPos and (tLow == "reversalrednew" or tLow == "awakenedred") then
								if isInRedRange(bossPos, 120) then
									dangerPos = bossPos
									dangerSide = 44
									dangerHeight = GOJO_RED_EVADE_HEIGHT
									dangerPriority = true
									useGroundOrbit = false
									dangerReason = "High Sky Evade: Gojo Red!"
								end
							elseif not dangerPos and tLow == "limitlessrushfinisheruser" then
								if (bossPos - myPos).Magnitude <= 45 then
									dangerPos = bossPos
									useGroundOrbit = true
									dangerReason = "Ground Orbit: Evading Hunt!"
								end
							end
						end
					end
				end
			end
		end

		if sawBurstFinishVfx and not hasShelterCue then
			rt.purpleBurstDoneUntil = math.max(rt.purpleBurstDoneUntil or 0, now + 2.4)
			rt.gojoHoldOffUntil = 0
		end
		rt.wasUsingPurpleCover = (coverPos ~= nil) or hasShelterCue

		if now < (rt.purpleBurstDoneUntil or 0) and not hasShelterCue then
			-- Ignore residual Purple nuke / fade visuals right after wall detonation finishes
			hasPurpleNuke = false
			coverPos = nil
			purple200BeamPos = nil
			if not lanePos and not purplePos then
				hasHollowPurple = false
			end
		elseif purple200BeamPos and purple200BeamDir and (not sawBurstFinishVfx or hasShelterCue) and not lanePos then
			-- Lone moving WeeklyBossHollowPurple200 (no Dust/Ash/Light) = active PurpleLane projectile!
			lanePos = purple200BeamPos
			laneDir = purple200BeamDir
			hasHollowPurple = true
		end

		local hasLivingSlabs = (slabsFolder ~= nil and #slabsFolder:GetChildren() > 0)
		if (hasPurpleNuke or hasShelterCue) and (not sawBurstFinishVfx or hasShelterCue) and not coverPos and hasLivingSlabs and slabsFolder then
			local refPurple = purplePos or bossPos or myPos
			for _, slab in ipairs(slabsFolder:GetChildren()) do
				local glow = slab:FindFirstChild("WeeklyGojoCoverGlow")
				local safeGlow = true
				if glow and glow:IsA("Highlight") and glow.FillColor.R >= 0.7 then
					safeGlow = false
				end
				if safeGlow then
					local sp = getInstanceWorldPos(slab)
					if sp then
						local away = Vector3.new(sp.X - refPurple.X, 0, sp.Z - refPurple.Z)
						away = away.Magnitude > 0.5 and away.Unit or Vector3.new(0, 0, 1)
						local hideSpot = sp + away * 9
						local d = (hideSpot - myPos).Magnitude
						if d < coverDist then
							coverDist = d
							coverPos = hideSpot
						end
					end
				end
			end
		end

		if hasHollowPurple or hasPurpleNuke or coverPos ~= nil then
			if (hasPurpleNuke or hasShelterCue) and coverPos == nil and (now >= (rt.purpleBurstDoneUntil or 0) or hasShelterCue) then
				rt.gojoHoldOffUntil = math.max(rt.gojoHoldOffUntil, now + 0.35)
			else
				rt.gojoHoldOffUntil = 0
			end
			if coverPos then
				local _, curHrp, curHum = GameBridge:GetCharacterParts()
				local sy = groundY + ((curHum and curHum.HipHeight > 0 and curHrp and (curHrp.Size.Y * 0.5 + curHum.HipHeight)) or 3.0)
				sy = math.clamp(sy, groundY + 2.2, groundY + 4.2)
				rt.cachedGojoHazard = {
					isLethalNuke = true,
					isHollowPurple = true,
					isPriorityEvade = true,
					useCover = true,
					groundOrbit = false,
					pos = Vector3.new(coverPos.X, sy, coverPos.Z),
					reason = "Evading Hollow Purple -> Cover!",
				}
			elseif lanePos and laneDir then
				rt.cachedGojoHazard = {
					isLethalNuke = false,
					isHollowPurple = true,
					isPriorityEvade = true,
					useCover = false,
					groundOrbit = false,
					pos = sp.compute3DPerpEvade(lanePos, laneDir, groundY, 36, myPos),
					reason = "Sidestepping Sky/Ground Purple Beam!",
				}
			elseif purplePos and not hasPurpleNuke then
				local pDir = purpleDir or ((bossPos and target and target.root) and target.root.CFrame.LookVector or Vector3.new(1, 0, 0))
				rt.cachedGojoHazard = {
					isLethalNuke = false,
					isHollowPurple = true,
					isPriorityEvade = true,
					useCover = false,
					groundOrbit = false,
					pos = sp.compute3DPerpEvade(purplePos, pDir, groundY, 36, myPos),
					reason = "3D Evade: Bouncing Purple!",
				}
			elseif bossPos and target and target.root then
				rt.cachedGojoHazard = {
					isLethalNuke = hasPurpleNuke,
					isHollowPurple = true,
					isPriorityEvade = true,
					useCover = false,
					groundOrbit = false,
					pos = sp.compute3DPerpEvade(bossPos, target.root.CFrame.LookVector, groundY, 44, myPos),
					reason = hasPurpleNuke and "Evading 200% Purple (Flank)!" or "Evading Hollow Purple Beam!",
				}
			else
				local awayFrom = purplePos or bossPos or myPos
				rt.cachedGojoHazard = {
					isLethalNuke = hasPurpleNuke,
					isHollowPurple = true,
					isPriorityEvade = true,
					useCover = false,
					groundOrbit = false,
					pos = computeSafeEvadePos(awayFrom, groundY, GOJO_PURPLE_EVADE_HEIGHT, 52, myPos, 130),
					reason = "Evading Hollow Purple (+60y)!",
				}
			end
			return rt.cachedGojoHazard
		end

		if redReturnPos and redReturnDir then
			rt.cachedGojoHazard = {
				isLethalNuke = false,
				isHollowPurple = false,
				isPriorityEvade = true,
				useCover = false,
				groundOrbit = false,
				pos = sp.compute3DPerpEvade(redReturnPos, redReturnDir, groundY, 54, myPos, GOJO_RED_EVADE_HEIGHT),
				reason = "High Sky Evade: RedReturn!",
			}
			return rt.cachedGojoHazard
		end

		if dangerPos then
			if useGroundOrbit and bossPos then
				if (now - (rt.lastOrbitAt or 0)) >= 0.14 then
					rt.lastOrbitAt = now
					rt.orbitAngle = (rt.orbitAngle or 0) + math.rad(72)
				end
				local ang = rt.orbitAngle or 0
				local orbitR = 11.5
				local offX = math.cos(ang) * orbitR
				local offZ = math.sin(ang) * orbitR
				local _, curHrp, curHum = GameBridge:GetCharacterParts()
				local sy = groundY + ((curHum and curHum.HipHeight > 0 and curHrp and (curHrp.Size.Y * 0.5 + curHum.HipHeight)) or 3.0)
				sy = math.clamp(sy, groundY + 2.2, groundY + 4.2)
				rt.cachedGojoHazard = {
					isLethalNuke = false,
					isHollowPurple = false,
					useCover = false,
					groundOrbit = true,
					pos = Vector3.new(bossPos.X + offX, sy, bossPos.Z + offZ),
					reason = dangerReason,
				}
				return rt.cachedGojoHazard
			end
			local safePos: Vector3
			if usePerp and target and target.root then
				safePos = computePerpFlankPos(dangerPos, target.root.CFrame.LookVector, groundY, dangerHeight, dangerSide, myPos)
			else
				safePos = computeSafeEvadePos(dangerPos, groundY, dangerHeight, dangerSide, myPos)
			end
			rt.cachedGojoHazard = {
				isLethalNuke = false,
				isHollowPurple = false,
				isPriorityEvade = dangerPriority,
				useCover = false,
				groundOrbit = false,
				pos = safePos,
				reason = dangerReason,
			}
			return rt.cachedGojoHazard
		end

		rt.cachedGojoHazard = nil
		return nil
	end

	local function tryChristmasVeilAdvance(hrp: BasePart, groundY: number, now: number): (boolean, string)
		if rt.activeMapKind ~= "Christmas" or not cfg.AutoFarm or (now - (rt.lastChristmasVeilTpAt or 0)) < 0.65 then
			return false, ""
		end
		local mapInst = Workspace:FindFirstChild("Map")
		local veils = mapInst and mapInst:FindFirstChild("Veils")
		if not veils then
			return false, ""
		end
		local boxes = getChristmasRoomBoxes()
		local boxByName: { [string]: any } = {}
		for _, b in ipairs(boxes) do
			boxByName[b.name] = b
		end
		local function inStrictBox(pos: Vector3, b: any, pad: number): boolean
			return pos.X >= (b.minX - pad) and pos.X <= (b.maxX + pad)
				and pos.Z >= (b.minZ - pad) and pos.Z <= (b.maxZ + pad)
		end
		local anchors = mapInst and mapInst:FindFirstChild("PVESpawnAnchors")
		for _, stepInfo in ipairs({
			{ veil = "Veil34", room = "Room4", staging = "Room4Staging" },
			{ veil = "Veil23", room = "Room3", staging = "Room3Staging" },
			{ veil = "Veil12", room = "Room2", staging = "Room2Staging" },
		}) do
			local vModel = veils:FindFirstChild(stepInfo.veil)
			local destBox = boxByName[stepInfo.room]
			if vModel and vModel:GetAttribute("PVEVeilState") == "Open" and destBox and not inStrictBox(hrp.Position, destBox, 2) then
				local destPos: Vector3? = nil
				if anchors then
					for _, anc in ipairs(anchors:GetChildren()) do
						if anc:IsA("BasePart") and (anc.Name == stepInfo.staging or anc:GetAttribute("AnchorTag") == stepInfo.staging) then
							destPos = anc.Position
							break
						end
					end
				end
				if not destPos then
					local wall = vModel:FindFirstChild("Wall")
					if wall and wall:IsA("BasePart") then
						local toRoom = Vector3.new(destBox.center.X - wall.Position.X, 0, destBox.center.Z - wall.Position.Z)
						local dir = toRoom.Magnitude > 0.5 and toRoom.Unit or Vector3.new(0, 0, 1)
						destPos = Vector3.new(wall.Position.X + dir.X * 26, groundY, wall.Position.Z + dir.Z * 26)
					end
				end
				if destPos then
					local tpPos = Vector3.new(destPos.X, math.max(destPos.Y + 4.0, groundY + 2.8), destPos.Z)
					local lookPt = Vector3.new(destBox.center.X, tpPos.Y, destBox.center.Z)
					teleportZeroVel(hrp, CFrame.lookAt(tpPos, lookPt), false, true, true)
					rt.lastChristmasVeilTpAt = now
					rt.christmasRoomBox = destBox
					rt.arenaCenter = Vector3.new(destBox.center.X, groundY, destBox.center.Z)
					rt.christmasCeilingY = sampleChristmasCeilingY(tpPos, groundY, hrp.Parent :: Model?)
					rt.lastAction = "Christmas Advance -> " .. stepInfo.room
					return true, stepInfo.room
				end
			end
		end
		return false, ""
	end

	local function scanChristmasHazards(myPos: Vector3, groundY: number, bossPos: Vector3?, now: number, target: any, myChar: Model?): any
		if rt.activeMapKind ~= "Christmas" then
			rt.cachedChristmasHazard = nil
			table.clear(rt.christmasFrostZones)
			table.clear(rt.christmasTelegraphs)
			return nil
		end
		if (now - rt.lastChristmasScanAt) < 0.03 then
			return rt.cachedChristmasHazard
		end
		rt.lastChristmasScanAt = now
		table.clear(rt.christmasFrostZones)
		table.clear(rt.christmasTelegraphs)

		local telegraphs: { { pos: Vector3, radius: number } } = {}
		local lanes: { { cf: CFrame, halfW: number, halfL: number, y: number } } = {}
		local frostZones: { Vector3 } = {}
		local hasCradleWisps = false
		local wispsPos: Vector3? = nil

		local fxFolder = Workspace:FindFirstChild("Effects")
		if fxFolder then
			for _, ch in ipairs(fxFolder:GetChildren()) do
				local n = ch.Name
				if n == "GroundTelegraph" and ch:IsA("BasePart") then
					local sg = ch:FindFirstChildOfClass("SurfaceGui")
					local rim = sg and sg:FindFirstChild("Rim")
					local stroke = rim and rim:FindFirstChildOfClass("UIStroke")
					local zone = sg and sg:FindFirstChild("Zone")
					local activeT = (not stroke or stroke.Transparency < 0.75)
						and (not zone or not zone:IsA("ImageLabel") or zone.ImageTransparency < 0.85)
					if activeT then
						local rad = math.max(ch.Size.X / 2.6, 5)
						local tEntry = { pos = ch.Position, radius = rad }
						table.insert(telegraphs, tEntry)
						table.insert(rt.christmasTelegraphs, tEntry)
					end
				elseif n == "GroundLane" and ch:IsA("BasePart") then
					local sg = ch:FindFirstChildOfClass("SurfaceGui")
					local edges = sg and sg:FindFirstChild("Edges")
					local activeL = (not edges or not edges:IsA("GuiObject") or edges.BackgroundTransparency < 0.85)
					if activeL then
						table.insert(lanes, {
							cf = ch.CFrame,
							halfW = ch.Size.X * 0.5 + 4.5,
							halfL = ch.Size.Z * 0.5 + 4.0,
							y = ch.Position.Y,
						})
					end
				elseif n == "RudolphFrostGlow" then
					if hasActiveVisualEmitter(ch, false) then
						local fp = getInstanceWorldPos(ch)
						if fp then
							table.insert(frostZones, fp)
							table.insert(rt.christmasFrostZones, fp)
						end
					end
				elseif n == "RudolphFrostIce" and ch:IsA("BasePart") and ch.Transparency < 0.82 then
					table.insert(frostZones, ch.Position)
					table.insert(rt.christmasFrostZones, ch.Position)
				elseif n == "KrampusCradleWisps" then
					hasCradleWisps = true
					wispsPos = getInstanceWorldPos(ch) or wispsPos
				end
			end
		end

		local function isPointClear(cand: Vector3, ignoreFrost: boolean?): (boolean, number)
			local minClear = 999
			for _, t in ipairs(telegraphs) do
				local dXZ = Vector3.new(cand.X - t.pos.X, 0, cand.Z - t.pos.Z).Magnitude
				local safeR = t.radius + 5.0
				local skySafe = cand.Y >= (t.pos.Y + (t.radius >= 25 and 28 or 22))
				if not skySafe then
					minClear = math.min(minClear, dXZ - safeR)
					if dXZ < safeR then
						return false, minClear
					end
				end
			end
			for _, l in ipairs(lanes) do
				if cand.Y <= (l.y + 20) then
					local rel = l.cf:PointToObjectSpace(cand)
					local mx = math.abs(rel.X) - l.halfW
					local mz = math.abs(rel.Z) - l.halfL
					local outside = math.max(mx, mz)
					minClear = math.min(minClear, outside)
					if mx <= 0 and mz <= 0 then
						return false, outside
					end
				end
			end
			if not ignoreFrost then
				for _, fp in ipairs(frostZones) do
					if cand.Y <= (groundY + 12) then
						local d = Vector3.new(cand.X - fp.X, 0, cand.Z - fp.Z).Magnitude - 9.5
						minClear = math.min(minClear, d)
						if d < 0 then
							return false, d
						end
					end
				end
			end
			return true, minClear
		end

		local function pickSafeChristmasSpot(avoidPos: Vector3, minSkyY: number, sideDist: number, preferFar: boolean?): Vector3
			local bestPos = computeSafeEvadePos(avoidPos, groundY, minSkyY, sideDist, myPos)
			local bestScore = -math.huge
			local cands: { Vector3 } = { bestPos }
			local ceilY = rt.christmasCeilingY
			local heights = ceilY and { groundY + 4.0, math.min(groundY + 24, ceilY - 6) } or { groundY + minSkyY, groundY + 24, groundY + 4.0 }
			for _, yVal in ipairs(heights) do
				for _, rDist in ipairs({ sideDist, sideDist + 18, 52 }) do
					for deg = 0, 315, 45 do
						local rad = math.rad(deg)
						local raw = Vector3.new(avoidPos.X + math.cos(rad) * rDist, yVal, avoidPos.Z + math.sin(rad) * rDist)
						if clampChristmasPos then
							raw = clampChristmasPos(raw, groundY)
						end
						table.insert(cands, raw)
					end
				end
			end
			for _, c in ipairs(cands) do
				local ok, clearMargin = isPointClear(c, false)
				local distAvoid = (Vector3.new(c.X - avoidPos.X, 0, c.Z - avoidPos.Z)).Magnitude
				local score = (ok and 1000 or clearMargin) + (preferFar and distAvoid or (c.Y > groundY + 16 and 40 or 0))
				if score > bestScore then
					bestScore = score
					bestPos = c
				end
			end
			return bestPos
		end

		if myChar then
			local chainAtt = myChar:FindFirstChild("KrampusChainTo", true)
			if chainAtt then
				local fromPos = bossPos or myPos
				local safePos = pickSafeChristmasSpot(fromPos, CHRISTMAS_EVADE_HEIGHT, CHRISTMAS_CHAIN_BREAK_DIST, true)
				rt.cachedChristmasHazard = {
					isLethalNuke = true,
					isHollowPurple = false,
					isPriorityEvade = true,
					useCover = false,
					groundOrbit = false,
					pos = safePos,
					reason = "Breaking Krampus ChainPull!",
				}
				return rt.cachedChristmasHazard
			end
		end

		local living = Workspace:FindFirstChild("Living")
		if living then
			for _, npc in ipairs(living:GetChildren()) do
				if npc:IsA("Model") and npc ~= myChar and not Players:GetPlayerFromCharacter(npc) then
					local nr = npc:FindFirstChild("HumanoidRootPart") or npc.PrimaryPart
					if nr and nr:IsA("BasePart") then
						local np = nr.Position
						local dNpc = (np - myPos).Magnitude
						if npc:GetAttribute("KrampusChainStorm") ~= nil or npc:GetAttribute("PVEPhaseActive") == true then
							local clearNow = isPointClear(myPos, true)
							if not clearNow or dNpc < 24 or myPos.Y < (groundY + 36) then
								rt.cachedChristmasHazard = {
									isLethalNuke = true,
									isHollowPurple = false,
									isPriorityEvade = true,
									useCover = false,
									groundOrbit = false,
									pos = pickSafeChristmasSpot(np, CHRISTMAS_LOW_HP_HEIGHT, 38, true),
									reason = "Krampus ChainStorm Evade!",
								}
								return rt.cachedChristmasHazard
							end
						end
						if npc:FindFirstChild("VolatileFuseHighlight") and dNpc <= 18 then
							rt.cachedChristmasHazard = {
								isLethalNuke = false,
								isHollowPurple = false,
								isPriorityEvade = true,
								useCover = false,
								groundOrbit = false,
								pos = pickSafeChristmasSpot(np, 28, 24, true),
								reason = "Volatile Fuse Dodge!",
							}
							return rt.cachedChristmasHazard
						end
						local lowNpc = string.lower(npc.Name)
						if string.find(lowNpc, "krampus", 1, true) ~= nil then
							local nHum = npc:FindFirstChildOfClass("Humanoid")
							local anim = nHum and nHum:FindFirstChildOfClass("Animator")
							if anim then
								local okTr, tracks = pcall(anim.GetPlayingAnimationTracks, anim)
								if okTr and type(tracks) == "table" then
									for _, tr in ipairs(tracks) do
										local tLow = string.lower(tr.Name or "")
										if string.find(tLow, "cradle", 1, true) ~= nil and dNpc <= 24 and myPos.Y < (groundY + 18) then
											rt.cachedChristmasHazard = {
												isLethalNuke = false,
												isHollowPurple = false,
												isPriorityEvade = true,
												useCover = false,
												groundOrbit = false,
												pos = pickSafeChristmasSpot(np, 38, 30, true),
												reason = "Krampus Cradle Dodge!",
											}
											return rt.cachedChristmasHazard
										elseif string.find(tLow, "fate", 1, true) ~= nil and dNpc <= 24 and myPos.Y < (groundY + 14) then
											local lookFlat = Vector3.new(nr.CFrame.LookVector.X, 0, nr.CFrame.LookVector.Z)
											local toMe = Vector3.new(myPos.X - np.X, 0, myPos.Z - np.Z)
											if lookFlat.Magnitude > 0.05 and toMe.Magnitude > 0.1 and lookFlat.Unit:Dot(toMe.Unit) > 0.25 then
												rt.cachedChristmasHazard = {
													isLethalNuke = false,
													isHollowPurple = false,
													isPriorityEvade = true,
													useCover = false,
													groundOrbit = false,
													pos = pickSafeChristmasSpot(np, 34, 24, false),
													reason = "Krampus Fate Front Dodge!",
												}
												return rt.cachedChristmasHazard
											end
										elseif (string.find(tLow, "bell", 1, true) ~= nil or string.find(tLow, "leap", 1, true) ~= nil) and np.Y > (groundY + 15) then
											local clearNow = isPointClear(myPos, true)
											if not clearNow then
												rt.cachedChristmasHazard = {
													isLethalNuke = true,
													isHollowPurple = false,
													isPriorityEvade = true,
													useCover = false,
													groundOrbit = false,
													pos = pickSafeChristmasSpot(myPos, CHRISTMAS_EVADE_HEIGHT, 34, true),
													reason = "Krampus Aerial Slam Dodge!",
												}
												return rt.cachedChristmasHazard
											end
										end
									end
								end
							end
						end
					end
				end
			end
		end

		if hasCradleWisps then
			local wp = wispsPos or bossPos or myPos
			if (wp - myPos).Magnitude <= 24 and myPos.Y < (groundY + 18) then
				rt.cachedChristmasHazard = {
					isLethalNuke = false,
					isHollowPurple = false,
					isPriorityEvade = true,
					useCover = false,
					groundOrbit = false,
					pos = pickSafeChristmasSpot(wp, 38, 30, true),
					reason = "Krampus Cradle Dodge!",
				}
				return rt.cachedChristmasHazard
			end
		end

		for _, t in ipairs(telegraphs) do
			local dXZ = Vector3.new(myPos.X - t.pos.X, 0, myPos.Z - t.pos.Z).Magnitude
			if dXZ <= (t.radius + 5.0) and myPos.Y < (t.pos.Y + (t.radius >= 25 and 26 or 20)) then
				local big = t.radius >= 28
				rt.cachedChristmasHazard = {
					isLethalNuke = big,
					isHollowPurple = false,
					isPriorityEvade = true,
					useCover = false,
					groundOrbit = false,
					pos = pickSafeChristmasSpot(t.pos, CHRISTMAS_EVADE_HEIGHT, t.radius + 10, true),
					reason = big and "Krampus Heavy Blast Evade!" or "Christmas Telegraph Evade!",
				}
				return rt.cachedChristmasHazard
			end
		end

		for _, l in ipairs(lanes) do
			if myPos.Y <= (l.y + 20) then
				local rel = l.cf:PointToObjectSpace(myPos)
				if math.abs(rel.X) <= l.halfW and math.abs(rel.Z) <= l.halfL then
					rt.cachedChristmasHazard = {
						isLethalNuke = false,
						isHollowPurple = false,
						isPriorityEvade = true,
						useCover = false,
						groundOrbit = false,
						pos = pickSafeChristmasSpot(myPos, 36, 26, true),
						reason = "Christmas Lane Charge Dodge!",
					}
					return rt.cachedChristmasHazard
				end
			end
		end

		for _, fp in ipairs(frostZones) do
			if myPos.Y <= (groundY + 12) and Vector3.new(myPos.X - fp.X, 0, myPos.Z - fp.Z).Magnitude <= 9.5 then
				rt.cachedChristmasHazard = {
					isLethalNuke = false,
					isHollowPurple = false,
					isPriorityEvade = true,
					useCover = false,
					groundOrbit = false,
					pos = pickSafeChristmasSpot(fp, 26, 18, false),
					reason = "Rudolph Frost Trail Dodge!",
				}
				return rt.cachedChristmasHazard
			end
		end

		rt.cachedChristmasHazard = nil
		return nil
	end

	local function stepCombat()
		if rt.destroyed or GameBridge:IsUiBuildMode() then
			return
		end
		local now = os.clock()
		local active = anyFeatureEnabled()
		local manualEvading = now < rt.manualEvadeUntil
		if not active and not manualEvading then
			if rt.m1Active then
				setM1State(false)
			end
			if rt.blockingActive then
				setBlockState(false)
			end
			if rt.lastHoverActive then
				destroyHoverStabilizer()
			end
			rt.prevPlayerHp = 0
			rt.modeLabel = "Idle"
			return
		end

		local char, hrp, hum = GameBridge:GetCharacterParts()
		if not char or not hrp or not hum or hum.Health <= 0 then
			rt.m1Active = false
			rt.blockingActive = false
			rt.autoBlockUntil = 0
			if rt.lastHoverActive then
				destroyHoverStabilizer()
			end
			rt.inLowHpRetreat = false
			rt.prevPlayerHp = 0
			rt.modeLabel = "No Character"
			return
		end
		if not isInLiveRunOrCombat() then
			if rt.m1Active then
				setM1State(false)
			end
			if rt.blockingActive then
				setBlockState(false)
			end
			if rt.lastHoverActive then
				destroyHoverStabilizer()
			end
			rt.inLowHpRetreat = false
			rt.inAirWeave = false
			rt.prevPlayerHp = 0
			rt.bossClimbBreakUntil = 0
			rt.targetName = "None"
			rt.targetHpText = "-"
			rt.domainStatusLabel = "Clear"
			rt.bossAliveNow = false
			pcall(hum.SetStateEnabled, hum, Enum.HumanoidStateType.Climbing, true)
			rt.modeLabel = "Standby (Outside PVE Map: " .. tostring(PVERun:GetCurrentPlace()) .. ")"
			return
		end

		local maxHp = math.max(hum.MaxHealth, 1)
		local hpPct = (hum.Health / maxHp) * 100
		rt.activeMapKind = detectActiveMapKind(nil)
		if rt.activeMapKind == "Christmas" then
			resolveChristmasRoomState(hrp.Position, rt.lastGroundY or hrp.Position.Y, char)
		else
			rt.christmasRoomBox = nil
			rt.christmasCeilingY = nil
		end

		local sc = getCombatController("State/StateController")
		local wc = getCombatController("Weapon/WeaponController")
		local atkCode = getStateCode("Attack")
		local attackingNow = rt.m1Active
			or (wc and wc.HoldingM1 == true)
			or rt.activeStates[atkCode] ~= nil
			or (sc and type(sc.GetState) == "function" and pcall(sc.GetState, sc, atkCode) and sc:GetState(atkCode) ~= nil)
		if attackingNow then
			if rt.m1ComboStartAt == 0 then
				rt.m1ComboStartAt = now
			end
			rt.lastM1SendAt = now
		elseif not rt.inAirWeave and (now - rt.lastM1SendAt) > 1.0 then
			rt.m1ComboStartAt = 0
		end

		local stunned, stunCode = isStunnedNow()
		local hardCutsceneLocked = isHardCutsceneOrAnchorLocked()
		local tookHit = cfg.AutoFarm and (rt.prevPlayerHp > 0) and (hum.Health < (rt.prevPlayerHp - 1.5))
		rt.prevPlayerHp = hum.Health
		if stunned or tookHit then
			if stunned then
				rt.lastStunLabel = stunCode
				rt.lastStunAt = now
			elseif tookHit then
				rt.lastStunLabel = "HitEvade"
				rt.lastStunAt = now
			end
			if cfg.AutoFarm then
				local isHeavyStun = stunned and (stunCode == "rag" or stunCode == "hSt" or stunCode == "aStun" or stunCode == "tSt" or stunCode == "HumanoidRagdoll" or stunCode == "HumanoidPhysics" or stunCode == "RagdollAttr")
				local evadeSec: number
				if rt.activeMapKind == "Christmas" then
					evadeSec = (isHeavyStun or tookHit or stunCode == "frz") and 0.55 or STUN_EVADE_SEC
				else
					evadeSec = isHeavyStun and HEAVY_STUN_EVADE_SEC or (tookHit and 0.42 or STUN_EVADE_SEC)
				end
				if stunned or (not hardCutsceneLocked and not sp.hasCombatState("TrueIFrame") and not sp.hasCombatState("Godmode") and not (rt.skillCommitIgnoreEarlyHp and rt.skillCommitTarget ~= nil and now < (rt.skillCommitUntil or 0))) then
					rt.stunEvadeUntil = math.max(rt.stunEvadeUntil, now + evadeSec)
					if not hardCutsceneLocked and not sp.hasCombatState("TrueIFrame") and not sp.hasCombatState("Godmode") then
						clearSkillCommitInsurance()
						if rt.blockingActive then
							setBlockState(false)
						end
						rt.autoBlockUntil = 0
						rt.autoBlockLookPos = nil
						rt.autoBlockReason = ""
					end
				end
			end
		elseif rt.stunEvadeUntil > 0 then
			if now >= rt.stunEvadeUntil or sp.hasCombatState("HyperArmor") or sp.hasCombatState("TrueIFrame") or sp.hasCombatState("Godmode") then
				rt.stunEvadeUntil = 0
			end
		end
		local allCd, readyCnt, totalCnt, readyGear = evaluateCooldownState()
		rt.allSkillsOnCD = allCd
		rt.readySkillsCount = readyCnt
		rt.totalSkillsCount = totalCnt
		rt.hasReadyGear = readyGear ~= nil

		local target = findBestEnemy(hrp.Position)
		if target then
			rt.activeTargetModel = target.model
			rt.activeTargetObj = target
			rt.activeTargetHp = target.hp
			rt.targetName = string.format("%s%s", target.isBoss and "[BOSS] " or "", target.model.Name)
			rt.targetHpText = string.format("%d/%d%s", math.round(target.hp), math.round(target.maxHp), target.isBurrowed and " (Burrowed)" or "")
			rt.lastAnchorPos = target.root.Position
		else
			rt.activeTargetModel = nil
			rt.activeTargetObj = nil
			rt.activeTargetHp = 0
			clearSkillCommitInsurance()
			rt.targetName = "None"
			rt.targetHpText = "-"
		end

		local anchorPos = (target and target.root.Position) or (cfg.AutoFarm and rt.lastAnchorPos) or hrp.Position
		if rt.activeMapKind == "Christmas" and (not target or not target.sameRoom) then
			anchorPos = hrp.Position
		end
		local groundY = sampleArenaGroundY(anchorPos, char, (target and target.sameRoom ~= false) and target.model or nil)
		rt.activeGroundY = groundY
		rt.activeMapKind = detectActiveMapKind(target)
		if rt.activeMapKind == "Christmas" then
			resolveChristmasRoomState(hrp.Position, groundY, char)
			if cfg.AutoFarm and (not target or not target.sameRoom) then
				local didAdv, nextRoom = tryChristmasVeilAdvance(hrp, groundY, now)
				if didAdv then
					rt.modeLabel = "Christmas Advance -> " .. nextRoom
					return
				end
			end
		else
			rt.christmasRoomBox = nil
			rt.christmasCeilingY = nil
		end

		local activeRetreatPct = (rt.activeMapKind == "Gojo") and GOJO_LOW_HP_RETREAT_PCT or (rt.activeMapKind == "Christmas" and CHRISTMAS_LOW_HP_RETREAT_PCT or LOW_HP_RETREAT_PCT)
		local activeResumePct = (rt.activeMapKind == "Gojo") and GOJO_LOW_HP_RESUME_PCT or (rt.activeMapKind == "Christmas" and CHRISTMAS_LOW_HP_RESUME_PCT or LOW_HP_RESUME_PCT)
		if cfg.AutoFarm then
			if not rt.inLowHpRetreat and hpPct <= activeRetreatPct then
				rt.inLowHpRetreat = true
				rt.lastAction = string.format("Low HP (%.0f%%) -> Retreating!", hpPct)
			elseif rt.inLowHpRetreat and hpPct >= activeResumePct then
				rt.inLowHpRetreat = false
				rt.lastAction = string.format("HP Recovered (%.0f%%) -> Resuming!", hpPct)
			end
		else
			rt.inLowHpRetreat = false
		end

		if cfg.AutoFarm then
			enforceEnemyNoCollide(target and target.model or nil, now)
			pcall(hum.SetStateEnabled, hum, Enum.HumanoidStateType.Climbing, false)
			if hum:GetState() == Enum.HumanoidStateType.Climbing then
				if now < (rt.purpleBurstDoneUntil or 0) or rt.wasUsingPurpleCover then
					pcall(hum.ChangeState, hum, Enum.HumanoidStateType.Running)
				else
					rt.bossClimbBreakUntil = math.max(rt.bossClimbBreakUntil, now + 0.55)
					rt.lastAction = "Anti-Climb Breakaway!"
				end
			end
		else
			pcall(hum.SetStateEnabled, hum, Enum.HumanoidStateType.Climbing, true)
		end

		handleAwaken()

		hardCutsceneLocked = isHardCutsceneOrAnchorLocked()
		local skillOrCutsceneProtected = hardCutsceneLocked or sp.isSkillOrCutsceneProtected()

		if hardCutsceneLocked then
			if rt.lastHoverActive then
				destroyHoverStabilizer()
			end
			rt.modeLabel = "Cutscene / Anchored Protected"
			return
		end

		local stayStunAir = cfg.AutoFarm and (now < rt.stunEvadeUntil) and not hardCutsceneLocked and not sp.hasCombatState("TrueIFrame") and not sp.hasCombatState("Godmode")
		local gojoHazard = cfg.AutoFarm and scanGojoHazards(hrp.Position, groundY, target and target.root.Position or nil, now, target) or nil
		local xmasHazard = cfg.AutoFarm and scanChristmasHazards(hrp.Position, groundY, target and target.root.Position or nil, now, target, char) or nil
		local activeHazard = gojoHazard or xmasHazard
		local bossDomain = cfg.AutoFarm and detectBossDomain(target, hrp, now) or nil
		if not bossDomain then
			rt.domainStatusLabel = "Clear"
		end

		if activeHazard and (activeHazard.isLethalNuke or activeHazard.isHollowPurple) and (not bossDomain or not bossDomain.inClash) then
			if activeHazard.useCover or activeHazard.isLethalNuke or not skillOrCutsceneProtected then
				if not skillOrCutsceneProtected then
					clearSkillCommitInsurance()
				end
				if rt.blockingActive then
					setBlockState(false)
				end
				if rt.m1Active then
					setM1State(false)
				end
				local lookTarget = Vector3.new(anchorPos.X + 0.01, activeHazard.pos.Y, anchorPos.Z + 1)
				local needHover = (not activeHazard.useCover) and (activeHazard.pos.Y > (groundY + 8))
				teleportZeroVel(hrp, CFrame.lookAt(activeHazard.pos, lookTarget), needHover, activeHazard.useCover == true or activeHazard.isLethalNuke == true)
				rt.modeLabel = activeHazard.reason
				return
			end
		end

		if cfg.AutoFarm and rt.activeMapKind == "Gojo" and now < rt.gojoHoldOffUntil and (now >= (rt.purpleBurstDoneUntil or 0) or rt.wasUsingPurpleCover) and (not bossDomain or not bossDomain.inClash) then
			if not skillOrCutsceneProtected then
				clearSkillCommitInsurance()
			end
			if rt.blockingActive then
				setBlockState(false)
			end
			if rt.m1Active then
				setM1State(false)
			end
			local safeHold = computeSafeEvadePos(anchorPos, groundY, GOJO_PURPLE_EVADE_HEIGHT, 44, hrp.Position)
			local lookTarget = Vector3.new(anchorPos.X + 0.01, safeHold.Y, anchorPos.Z + 1)
			teleportZeroVel(hrp, CFrame.lookAt(safeHold, lookTarget), true, true)
			rt.modeLabel = "Gojo Purple Hold-Off (+60y)"
			return
		end

		if bossDomain and (bossDomain.inClash or not stayStunAir) then
			if not skillOrCutsceneProtected then
				clearSkillCommitInsurance()
			end
			if rt.blockingActive then
				setBlockState(false)
			end
			if handleBossDomainCancel(bossDomain, target, hrp, groundY, now) then
				return
			end
		end

		if not skillOrCutsceneProtected and not stayStunAir and activeHazard and activeHazard.isPriorityEvade and (not bossDomain or not bossDomain.inClash) then
			clearSkillCommitInsurance()
			rt.autoBlockUntil = 0
			rt.autoBlockLookPos = nil
			rt.autoBlockReason = ""
			if rt.blockingActive then
				setBlockState(false)
			end
			if rt.m1Active then
				setM1State(false)
			end
			local lookTarget = Vector3.new(anchorPos.X + 0.01, activeHazard.pos.Y, anchorPos.Z + 1)
			local needHover = (not activeHazard.useCover) and (activeHazard.pos.Y > (groundY + 8))
			teleportZeroVel(hrp, CFrame.lookAt(activeHazard.pos, lookTarget), needHover)
			rt.modeLabel = activeHazard.reason
			return
		end

		if cfg.AutoFarm and not skillOrCutsceneProtected and not stayStunAir then
			local shouldBlock, blockReason, blockLookPos = detectGojoBlockCue(char, hrp, target, now)
			if shouldBlock and now >= (rt.blockCooldownUntil or 0) then
				rt.autoBlockUntil = math.max(rt.autoBlockUntil, now + 0.25)
				rt.autoBlockLookPos = blockLookPos
				rt.autoBlockReason = blockReason
				rt.lastAction = blockReason
			end
			local maxHoldSec = (rt.autoBlockLookPos ~= nil) and 3.6 or 1.45
			local timedOutHold = (rt.blockingActive and rt.blockHoldStartAt > 0 and (now - rt.blockHoldStartAt) > maxHoldSec)
			if now < rt.autoBlockUntil and not timedOutHold then
				clearSkillCommitInsurance()
				if rt.m1Active then
					setM1State(false)
				end
				local facePos = rt.autoBlockLookPos or (target and target.root and target.root.Position or nil)
				if facePos then
					local flat = Vector3.new(hrp.Position.X - facePos.X, 0, hrp.Position.Z - facePos.Z)
					local holdPos: Vector3
					if rt.autoBlockLookPos ~= nil then
						local gy = math.clamp(hrp.Position.Y, groundY + 2.2, groundY + 96)
						holdPos = Vector3.new(hrp.Position.X, gy, hrp.Position.Z)
					elseif flat.Magnitude < 6 or flat.Magnitude > 22 then
						local dir = flat.Magnitude > 0.2 and flat.Unit or Vector3.new(0, 0, 1)
						holdPos = Vector3.new(facePos.X + dir.X * 10, groundY + 2.5, facePos.Z + dir.Z * 10)
					else
						holdPos = Vector3.new(hrp.Position.X, groundY + 2.5, hrp.Position.Z)
					end
					teleportZeroVel(hrp, CFrame.lookAt(holdPos, Vector3.new(facePos.X, holdPos.Y, facePos.Z)), holdPos.Y > (groundY + 7))
				end
				setBlockState(true)
				rt.modeLabel = (rt.autoBlockReason ~= "") and rt.autoBlockReason or "Auto Blocking Gojo Move!"
				return
			elseif rt.blockingActive then
				if timedOutHold then
					rt.blockCooldownUntil = now + ((rt.autoBlockLookPos ~= nil) and 0.08 or 0.40)
				end
				setBlockState(false)
				rt.autoBlockUntil = 0
				rt.autoBlockLookPos = nil
				rt.autoBlockReason = ""
			end
		elseif rt.blockingActive then
			setBlockState(false)
			rt.autoBlockLookPos = nil
			rt.autoBlockReason = ""
		end

		if cfg.AutoFarm and not skillOrCutsceneProtected and not stayStunAir and now >= (rt.purpleBurstDoneUntil or 0) then
			local climbDetected = false
			local function isFootAboveHead(rootPart: BasePart, modelObj: Model?): boolean
				local npcHum = modelObj and modelObj:FindFirstChildOfClass("Humanoid")
				local npcHip = (npcHum and npcHum.HipHeight > 0) and npcHum.HipHeight or (rootPart.Size.Y * 1.1)
				local footY = rootPart.Position.Y - (rootPart.Size.Y * 0.5 + npcHip)
				return footY >= (hrp.Position.Y + 0.45)
			end
			if target and not target.isBurrowed then
				local tPos = target.root.Position
				local horizDist = Vector3.new(hrp.Position.X - tPos.X, 0, hrp.Position.Z - tPos.Z).Magnitude
				if horizDist < 3.6 and isFootAboveHead(target.root, target.model) then
					climbDetected = true
				end
			end
			if not climbDetected then
				local living = Workspace:FindFirstChild("Living")
				if living then
					for _, ch in ipairs(living:GetChildren()) do
						if ch:IsA("Model") and ch ~= char and not Players:GetPlayerFromCharacter(ch)
							and ch:GetAttribute("OwnerUserId") == nil and ch:GetAttribute("IsSummon") ~= true
						then
							local er = ch:FindFirstChild("HumanoidRootPart") or ch.PrimaryPart
							if er and er:IsA("BasePart") then
								local eh = Vector3.new(hrp.Position.X - er.Position.X, 0, hrp.Position.Z - er.Position.Z).Magnitude
								if eh < 3.5 and isFootAboveHead(er, ch) then
									climbDetected = true
									break
								end
							end
						end
					end
				end
			end
			if climbDetected then
				rt.bossClimbBreakUntil = math.max(rt.bossClimbBreakUntil, now + 0.55)
				rt.lastAction = "Anti-Climb Breakaway!"
			end
		end

		local gojoEntering = (rt.activeMapKind == "Gojo" and target and target.model:GetAttribute("WeeklyGojoEntering") == true)
		local gojoRctRaw = (rt.activeMapKind == "Gojo" and target) and target.model:GetAttribute("WeeklyGojoRCT") or nil
		local gojoRctActive = (gojoRctRaw ~= nil and gojoRctRaw ~= false)

		local climbBreak = cfg.AutoFarm and (now < rt.bossClimbBreakUntil)
			and not (isSkillCommitHoldActive(target, hrp, now) and rt.skillCommitIgnoreEarlyHp and hum:GetState() ~= Enum.HumanoidStateType.Climbing)
		local isXmasMap = (rt.activeMapKind == "Christmas")
		local canAirWeave = cfg.AutoFarm
			and target ~= nil
			and not target.isBurrowed
			and rt.allSkillsOnCD
			and not rt.hasReadyGear
			and not skillOrCutsceneProtected
			and not isSkillCommitHoldActive(target, hrp, now)
			and not stayStunAir
			and not rt.inLowHpRetreat
			and not climbBreak
			and not activeHazard
			and not bossDomain
			and not gojoEntering
			and not (isXmasMap and target.isDormantMimic)
			and not rt.blockingActive
		local m1WeaveGate = isXmasMap and 0.42 or 0.70
		local skWeaveGate = isXmasMap and 0.22 or 0.35
		local weaveDur = isXmasMap and 0.65 or 0.55
		local weaveCd = isXmasMap and 0.95 or 1.15
		if not canAirWeave then
			rt.inAirWeave = false
			rt.airWeaveUntil = 0
		elseif rt.inAirWeave then
			if now >= (rt.airWeaveUntil or 0) then
				rt.inAirWeave = false
			end
		elseif (rt.m1ComboStartAt > 0 and (now - rt.m1ComboStartAt) >= m1WeaveGate)
			or (rt.lastSkillAt > 0 and (now - rt.lastSkillAt) >= skWeaveGate and now >= (rt.airWeaveCooldownUntil or 0))
		then
			rt.inAirWeave = true
			rt.airWeaveUntil = now + weaveDur
			rt.airWeaveCooldownUntil = now + weaveCd
			rt.m1ComboStartAt = 0
		end

		if not skillOrCutsceneProtected and rt.inLowHpRetreat and not activeHazard and not gojoEntering and not climbBreak and not stayStunAir then
			clearSkillCommitInsurance()
			if tryCollectBestDrop(hrp.Position, hrp, hpPct, true) then
				rt.modeLabel = "Collecting Heal Drop (Retreat)"
				return
			end
		end

		if not skillOrCutsceneProtected and gojoHazard and gojoHazard.groundOrbit and target and not target.isBurrowed
			and not manualEvading and not rt.inLowHpRetreat and not climbBreak and not stayStunAir and not gojoEntering
		then
			clearSkillCommitInsurance()
			local orbPos = gojoHazard.pos
			local tPos = target.root.Position
			teleportZeroVel(hrp, CFrame.lookAt(orbPos, Vector3.new(tPos.X, orbPos.Y, tPos.Z)), false)
			runCombatAttackCycle(hrp, hum, (hrp.Position - tPos).Magnitude, now, 15, target, groundY)
			rt.modeLabel = gojoHazard.reason
			return
		end

		if (stayStunAir and not hardCutsceneLocked) or (not skillOrCutsceneProtected and (manualEvading or rt.inLowHpRetreat or climbBreak or rt.inAirWeave or (activeHazard and not activeHazard.isLethalNuke and not activeHazard.isHollowPurple) or gojoEntering)) then
			clearSkillCommitInsurance()
			if rt.chantingActive then
				local acRel = getCombatController("Ability/AbilityController")
				if acRel and type(acRel.ReleaseAbility) == "function" then
					pcall(acRel.ReleaseAbility, acRel, nil, true)
				end
				rt.chantingActive = false
			end
			if rt.m1Active then
				setM1State(false)
			end
			local isGojoMap = (rt.activeMapKind == "Gojo")
			local bonusY = (rt.inLowHpRetreat or climbBreak)
				and (isGojoMap and GOJO_LOW_HP_HEIGHT or (isXmasMap and CHRISTMAS_LOW_HP_HEIGHT or math.max(LOW_HP_HOVER_HEIGHT, 38)))
				or (isGojoMap and GOJO_EVADE_HEIGHT or (isXmasMap and CHRISTMAS_EVADE_HEIGHT or AIR_EVADE_HEIGHT))
			local hoverPos: Vector3
			if activeHazard and not manualEvading and not rt.inLowHpRetreat and not climbBreak and not stayStunAir then
				hoverPos = activeHazard.pos
			else
				local sideDist = isGojoMap and 40 or (isXmasMap and 34 or (climbBreak and 34 or EVADE_SIDE_OFFSET))
				hoverPos = computeSafeEvadePos(anchorPos, groundY, bonusY, sideDist, hrp.Position)
			end
			if target and not target.isBurrowed then
				local tPos = target.root.Position
				local gapXZ = Vector3.new(hoverPos.X - tPos.X, 0, hoverPos.Z - tPos.Z).Magnitude
				if gapXZ < (isGojoMap and 22 or (isXmasMap and 18 or 14)) and math.abs(hoverPos.Y - tPos.Y) < (isGojoMap and 26 or (isXmasMap and 22 or 18)) then
					hoverPos = computeSafeEvadePos(tPos, groundY, bonusY + 6, isGojoMap and 42 or 34, hrp.Position)
				end
			end
			if isXmasMap and clampChristmasPos then
				hoverPos = clampChristmasPos(hoverPos, groundY)
			end
			local lookTarget = Vector3.new(anchorPos.X + 0.01, hoverPos.Y, anchorPos.Z + 1)
			teleportZeroVel(hrp, CFrame.lookAt(hoverPos, lookTarget), hoverPos.Y > (groundY + 7), stayStunAir == true and not hardCutsceneLocked)
			if manualEvading then
				rt.modeLabel = "Manual Air Evade"
			elseif climbBreak then
				rt.modeLabel = "Anti-Climb Evade Break"
			elseif rt.inLowHpRetreat then
				rt.modeLabel = string.format("Low-HP Regen (%.0f%% -> %d%%)", hpPct, activeResumePct)
			elseif gojoEntering then
				rt.modeLabel = "Gojo Phase Transition (Safe)"
			elseif stayStunAir then
				rt.modeLabel = "Stun Escape (" .. (rt.lastStunLabel ~= "" and rt.lastStunLabel or "Stun") .. ")"
			elseif activeHazard then
				rt.modeLabel = activeHazard.reason
			else
				rt.modeLabel = isGojoMap and "Gojo High-Sky Weave (+54y)" or (isXmasMap and "Christmas High-Sky Weave" or "Air Evade (Skills CD)")
			end
			return
		end

		if not cfg.AutoFarm or not target then
			clearSkillCommitInsurance()
			if rt.m1Active then
				setM1State(false)
			end
			if rt.lastHoverActive then
				destroyHoverStabilizer()
			end
			if cfg.AutoFarm and not target then
				rt.modeLabel = "Waiting for Enemies"
			else
				rt.modeLabel = cfg.AutoAwaken and "Standby (Auto Awaken Ready)" or "Standby"
			end
			return
		end

		if target.isBurrowed then
			if not skillOrCutsceneProtected then
				clearSkillCommitInsurance()
				if rt.m1Active then
					setM1State(false)
				end
				local safeAbove = computeSafeEvadePos(target.root.Position, groundY, 16, 16, hrp.Position)
				teleportZeroVel(hrp, CFrame.new(safeAbove), true)
			end
			rt.modeLabel = "Waiting Burrowed Enemy"
			return
		end

		if not skillOrCutsceneProtected and not isSkillCommitHoldActive(target, hrp, now) and tryCollectBestDrop(hrp.Position, hrp, hpPct) then
			rt.modeLabel = "Collecting Drop"
			return
		end

		local canPhaseBlink = cfg.PhaseBlinkMode
			and cfg.AutoFarm
			and not stayStunAir
			and not activeHazard
			and not bossDomain
			and not rt.inLowHpRetreat
			and not climbBreak
			and not manualEvading
			and not gojoEntering
			and not target.isBurrowed
			and rt.allSkillsOnCD
			and not rt.hasReadyGear
			and not skillOrCutsceneProtected
			and not sp.isHardCutsceneOrCinematicLock(nil)
		if not canPhaseBlink then
			rt.phaseBlinkOut = false
			rt.phaseBlinkNextSwitchAt = 0
		else
			if rt.phaseBlinkNextSwitchAt == 0 or now >= rt.phaseBlinkNextSwitchAt then
				rt.phaseBlinkOut = not rt.phaseBlinkOut
				if rt.phaseBlinkOut then
					rt.phaseBlinkNextSwitchAt = now + 0.32
				else
					rt.phaseBlinkNextSwitchAt = now + 0.38
				end
			end
			if rt.phaseBlinkOut then
				if rt.m1Active then
					setM1State(false)
				end
				local bAimPart = sp.getTargetAimPart(target) or target.root
				local bFlatLook = Vector3.new(target.root.CFrame.LookVector.X, 0, target.root.CFrame.LookVector.Z)
				local backUnit = bFlatLook.Magnitude >= 0.05 and (-bFlatLook.Unit) or Vector3.new(0, 0, 1)
				local outY = math.max(groundY + 12.5, target.root.Position.Y + 10.5)
				if (outY - target.root.Position.Y) > 16 then
					outY = target.root.Position.Y + 12.5
				end
				local blinkPos = Vector3.new(
					target.root.Position.X + backUnit.X * 21,
					outY,
					target.root.Position.Z + backUnit.Z * 21
				)
				local bDelta = blinkPos - bAimPart.Position
				if bDelta.Magnitude > 30 then
					blinkPos = bAimPart.Position + bDelta.Unit * 28
					if blinkPos.Y < (groundY + 12.5) then
						blinkPos = Vector3.new(blinkPos.X, groundY + 12.5, blinkPos.Z)
					end
				end
				local lookAtBoss = Vector3.new(bAimPart.Position.X, blinkPos.Y, bAimPart.Position.Z)
				teleportZeroVel(hrp, CFrame.lookAt(blinkPos, lookAtBoss), true)
				rt.modeLabel = "Phase Blink (Whiff Out)"
				return
			end
		end

		local holdSkillCommit = positionAndAttackTarget(hrp, hum, target, groundY, now, 15)
		if gojoRctActive then
			rt.modeLabel = "Breaking Gojo RCT!"
		elseif holdSkillCommit then
			rt.modeLabel = "Skill Commit (" .. (rt.skillCommitSkill ~= "" and rt.skillCommitSkill or "Hit Hold") .. ")"
		elseif rt.targetHoldSkills and rt.targetHoldReason ~= "" then
			rt.modeLabel = "Holding Skills (" .. rt.targetHoldReason .. ")"
		elseif rt.activeMapKind == "Gojo" and target.isBoss then
			rt.modeLabel = (not rt.allSkillsOnCD or rt.hasReadyGear) and "Boss Skills Burst (Gojo)" or "Boss M1 Filler (Gojo)"
		elseif isXmasMap and target.isBoss then
			rt.modeLabel = (not rt.allSkillsOnCD or rt.hasReadyGear) and "Boss Skills Burst (Christmas)" or "Boss M1 Filler (Christmas)"
		else
			rt.modeLabel = target.isBoss and ((not rt.allSkillsOnCD or rt.hasReadyGear) and "Boss Skills Burst" or "Boss M1 Filler") or ((not rt.allSkillsOnCD or rt.hasReadyGear) and "Skills Burst (Mobs)" or "M1 Filler (Mobs)")
		end
	end

	local function patchCameraHandlerModule(chMod: any)
		if type(chMod) ~= "table" or rt.chModRef == chMod then
			return
		end
		if type(table.isfrozen) == "function" and table.isfrozen(chMod) then
			return
		end
		rt.chModRef = chMod
		if type(chMod.SetMouseLock) == "function" then
			rt.origSetMouseLock = chMod.SetMouseLock
			chMod.SetMouseLock = function(selfObj, val)
				if not rt.destroyed and isDeltaXMobile() then
					return rt.origSetMouseLock(selfObj, false)
				end
				return rt.origSetMouseLock(selfObj, val)
			end
		end
		if type(chMod.TargetLockOn) == "function" then
			rt.origTargetLockOn = chMod.TargetLockOn
			chMod.TargetLockOn = function(selfObj)
				if not rt.destroyed and isDeltaXMobile() then
					if type(selfObj) == "table" and selfObj.ActiveLockTarget ~= nil then
						return rt.origTargetLockOn(selfObj)
					end
					return
				end
				return rt.origTargetLockOn(selfObj)
			end
		end
	end

	local function restoreCameraHandlerModule()
		if type(rt.chModRef) == "table" then
			pcall(function()
				if rt.origSetMouseLock then
					rt.chModRef.SetMouseLock = rt.origSetMouseLock
				end
				if rt.origTargetLockOn then
					rt.chModRef.TargetLockOn = rt.origTargetLockOn
				end
			end)
		end
		rt.chModRef = nil
		rt.origSetMouseLock = nil
		rt.origTargetLockOn = nil
	end

	local function enforceMobileCamUnlock(deepSync: boolean?)
		if rt.destroyed or GameBridge:IsUiBuildMode() or not isDeltaXMobile() then
			return
		end
		local cam = Workspace.CurrentCamera
		if cam and cam.CameraType == Enum.CameraType.Scriptable then
			return
		end
		pcall(function()
			if UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter then
				UserInputService.MouseBehavior = Enum.MouseBehavior.Default
			end
		end)
		pcall(function()
			local ugs = UserSettings():GetService("UserGameSettings")
			if ugs and ugs.RotationType == Enum.RotationType.CameraRelative then
				ugs.RotationType = Enum.RotationType.MovementRelative
			end
		end)
		if cam and cam.CameraType == Enum.CameraType.Track then
			pcall(function()
				cam.CameraType = Enum.CameraType.Custom
			end)
		end
		local _, _, hum = GameBridge:GetCharacterParts()
		if hum and math.abs(hum.CameraOffset.X) > 0.05 then
			pcall(function()
				hum.CameraOffset = Vector3.new(0, hum.CameraOffset.Y, hum.CameraOffset.Z)
			end)
		end
		if deepSync then
			local chMod = GameBridge:GetCachedController("Character/CameraHandler", false)
			if chMod then
				patchCameraHandlerModule(chMod)
			end
			local ccCtrl = GameBridge:GetCachedController("Character/CharacterController", false)
			local ch = ccCtrl and ccCtrl.CameraHandler
			if type(ch) == "table" then
				if ch.ActiveLockTarget ~= nil and type(ch.TargetLockOn) == "function" then
					pcall(ch.TargetLockOn, ch)
				end
				local okS, shiftOn = false, false
				if chMod and type(chMod.IsShiftLockOn) == "function" then
					okS, shiftOn = pcall(chMod.IsShiftLockOn)
				end
				if (okS and shiftOn == true) or (cam and cam.CameraType == Enum.CameraType.Track) then
					if type(ch.SetMouseLock) == "function" then
						pcall(ch.SetMouseLock, ch, false)
					end
				end
			end
			pcall(RunService.UnbindFromRenderStep, RunService, "CharacterLock")
			local ps = LocalPlayer and LocalPlayer:FindFirstChild("PlayerScripts")
			local pmInst = ps and ps:FindFirstChild("PlayerModule")
			local pm = pmInst and GameBridge:GetCachedModule(pmInst)
			if type(pm) == "table" and type(pm.SetMouseLock) == "function" then
				pcall(pm.SetMouseLock, pm, false)
			end
		end
	end

	local function ensureDeltaMobileAntiCamLock()
		if rt.destroyed or rt.camLockBound or GameBridge:IsUiBuildMode() or not isDeltaXMobile() then
			return
		end
		rt.camLockBound = true
		task.spawn(function()
			getCombatController("Character/CameraHandler")
			getCombatController("Character/CharacterController")
			local ps = LocalPlayer and LocalPlayer:FindFirstChild("PlayerScripts")
			local pmInst = ps and ps:FindFirstChild("PlayerModule")
			if pmInst then
				GameBridge:SafeRequireTimed(pmInst, 0.25)
			end
			enforceMobileCamUnlock(true)
		end)
		local frameTick = 0
		pcall(function()
			RunService:BindToRenderStep(CAM_LOCK_BIND, Enum.RenderPriority.Camera.Value + 1, function()
				if rt.destroyed then
					return
				end
				frameTick += 1
				enforceMobileCamUnlock((frameTick % 20) == 1)
			end)
		end)
		enforceMobileCamUnlock(true)
		task.delay(0.25, function() enforceMobileCamUnlock(true) end)
		task.delay(0.9, function() enforceMobileCamUnlock(true) end)
	end

	local function bindRuntimeLoops()
		if rt.listenersBound or GameBridge:IsUiBuildMode() then
			return
		end
		rt.listenersBound = true
		ensureDeltaMobileAntiCamLock()
		if not rt.camAimBound then
			rt.camAimBound = true
			pcall(function()
				RunService:BindToRenderStep("ZeroSnowPVE_SkillStick", Enum.RenderPriority.Last.Value + 10, function()
					sp.stepSkillStickRender()
				end)
			end)
		end

		local genNet = GameBridge:GetNetwork("GeneralPacket")
		if type(genNet) == "table" and type(genNet.AwakeningUpdate) == "table" and type(genNet.AwakeningUpdate.listen) == "function" then
			pcall(function()
				genNet.AwakeningUpdate.listen(function(val)
					if not rt.destroyed then
						rt.awakeningPct = tonumber(val) or 0
					end
				end)
			end)
		end

		local stNet = GameBridge:GetNetwork("StatePacket")
		if type(stNet) == "table" then
			local stunMap = resolveStateCodes()
			if type(stNet.Add) == "table" and type(stNet.Add.listen) == "function" then
				pcall(function()
					stNet.Add.listen(function(pkt)
						if rt.destroyed or type(pkt) ~= "table" or type(pkt.name) ~= "string" then
							return
						end
						rt.activeStates[pkt.name] = os.clock()
						if stunMap[pkt.name] then
							local tNow = os.clock()
							rt.lastStunLabel = pkt.name
							rt.lastStunAt = tNow
							if cfg.AutoFarm then
								rt.stunEvadeUntil = math.max(rt.stunEvadeUntil, tNow + 0.95)
								if not isHardCutsceneOrAnchorLocked() and not sp.hasCombatState("TrueIFrame") and not sp.hasCombatState("Godmode") then
									clearSkillCommitInsurance()
									if rt.blockingActive then
										setBlockState(false)
									end
									rt.autoBlockUntil = 0
									rt.autoBlockLookPos = nil
									rt.autoBlockReason = ""
								end
							end
						end
					end)
				end)
			end
			if type(stNet.Update) == "table" and type(stNet.Update.listen) == "function" then
				pcall(function()
					stNet.Update.listen(function(pkt)
						if not rt.destroyed and type(pkt) == "table" and type(pkt.name) == "string" then
							rt.activeStates[pkt.name] = os.clock()
						end
					end)
				end)
			end
			if type(stNet.Remove) == "table" and type(stNet.Remove.listen) == "function" then
				pcall(function()
					stNet.Remove.listen(function(pkt)
						if not rt.destroyed and type(pkt) == "table" and type(pkt.name) == "string" then
							rt.activeStates[pkt.name] = nil
						end
					end)
				end)
			end
		end

		local skNet = GameBridge:GetNetwork("SkillsPacket")
		if type(skNet) == "table" then
			if type(skNet.DomainClash) == "table" and type(skNet.DomainClash.listen) == "function" then
				pcall(function()
					skNet.DomainClash.listen(function()
						if not rt.destroyed then
							rt.domainClashActive = true
							rt.domainClashEndAt = os.clock() + 12
						end
					end)
				end)
			end
			if type(skNet.DomainCollisionUpdate) == "table" and type(skNet.DomainCollisionUpdate.listen) == "function" then
				pcall(function()
					skNet.DomainCollisionUpdate.listen(function()
						if not rt.destroyed then
							rt.domainClashActive = true
							rt.domainClashEndAt = os.clock() + 10
						end
					end)
				end)
			end
			if type(skNet.DomainClashHUD) == "table" and type(skNet.DomainClashHUD.listen) == "function" then
				pcall(function()
					skNet.DomainClashHUD.listen(function()
						if not rt.destroyed then
							rt.domainClashActive = true
							rt.domainClashEndAt = os.clock() + 12
						end
					end)
				end)
			end
			if type(skNet.DomainClashHUDCleanup) == "table" and type(skNet.DomainClashHUDCleanup.listen) == "function" then
				pcall(function()
					skNet.DomainClashHUDCleanup.listen(function()
						if not rt.destroyed then
							rt.domainClashActive = false
							rt.domainClashEndAt = 0
						end
					end)
				end)
			end
			if type(skNet.BlackFlashMeter) == "table" and type(skNet.BlackFlashMeter.listen) == "function" then
				pcall(function()
					skNet.BlackFlashMeter.listen(function(val)
						if not rt.destroyed then
							local numVal = tonumber(val) or 0
							if numVal > 0 or not (rt.energyEmpowered and (rt.empoweredUntil or 0) > Workspace:GetServerTimeNow()) then
								rt.blackFlashMeter = numVal
							end
						end
					end)
				end)
			end
			if type(skNet.EnergyUpdate) == "table" and type(skNet.EnergyUpdate.listen) == "function" then
				pcall(function()
					skNet.EnergyUpdate.listen(function(val)
						if not rt.destroyed then
							local numVal = tonumber(val) or 0
							if numVal > 0 or not (rt.energyEmpowered and (rt.empoweredUntil or 0) > Workspace:GetServerTimeNow()) then
								rt.blackFlashMeter = numVal
							end
						end
					end)
				end)
			end
			if type(skNet.EmpoweredTimer) == "table" and type(skNet.EmpoweredTimer.listen) == "function" then
				pcall(function()
					skNet.EmpoweredTimer.listen(function(endsAt)
						if not rt.destroyed then
							local ts = tonumber(endsAt) or 0
							rt.empoweredUntil = ts
							rt.energyEmpowered = ts > Workspace:GetServerTimeNow()
							if rt.energyEmpowered then
								rt.blackFlashMeter = 100
							end
						end
					end)
				end)
			end
		end

		local agBridge = GameBridge:GetClientBridge("Agent")
		if agBridge and type(agBridge.Connect) == "function" then
			pcall(function()
				agBridge:Connect(function(pkt)
					if rt.destroyed or type(pkt) ~= "table" then
						return
					end
					if pkt.Type == "Awakened" then
						rt.awakeningActive = true
					elseif pkt.Type == "AwakenEnd" or pkt.Type == "Unawaken" or pkt.Type == "Reset" then
						rt.awakeningActive = false
					end
				end)
			end)
		end

		local abBridge = GameBridge:GetClientBridge("Ability")
		if abBridge and type(abBridge.Connect) == "function" then
			pcall(function()
				abBridge:Connect(function(pkt)
					if rt.destroyed or type(pkt) ~= "table" then
						return
					end
					if pkt.Type == "Failed" and type(pkt.Name) == "string" and pkt.Name ~= "" then
						local tNow = os.clock()
						rt.serverFailedAt[pkt.Name] = tNow + 1.25
						rt.slotFailUntil[pkt.Name] = math.max(rt.slotFailUntil[pkt.Name] or 0, tNow + 0.55)
						local hc = getCombatController("Hotbar/HotbarController")
						local slotIdx = (hc and type(hc.NamesMap) == "table") and hc.NamesMap[pkt.Name] or nil
						if type(slotIdx) == "number" then
							rt.slotFailUntil[slotIdx] = math.max(rt.slotFailUntil[slotIdx] or 0, tNow + 0.55)
						end
						if pkt.Name == rt.skillCommitSkill then
							clearSkillCommitInsurance()
						end
						if pkt.Name == rt.chargeAbilityName or rt.chargeObj ~= nil then
							rt.chargeObj = nil
							rt.chargeAbilityName = ""
						end
					end
				end)
			end)
		end

		if LocalPlayer and not rt.charConn then
			rt.charConn = LocalPlayer.CharacterAdded:Connect(function()
				table.clear(rt.activeStates)
				rt.m1Active = false
				rt.blockingActive = false
				rt.autoBlockUntil = 0
				rt.autoBlockLookPos = nil
				rt.autoBlockReason = ""
				rt.blockHoldStartAt = 0
				rt.blockCooldownUntil = 0
				rt.skillSlotCursor = 1
				table.clear(rt.slotFailUntil)
				table.clear(rt.serverFailedAt)
				table.clear(rt.recentRecastEligible)
				rt.groundSnapAt = 0
				rt.gearBackoffUntil = 0
				rt.hasReadyGear = false
				rt.activeTargetModel = nil
				rt.activeTargetHp = 0
				clearSkillCommitInsurance()
				rt.gojoHoldOffUntil = 0
				rt.purpleBurstDoneUntil = 0
				rt.wasUsingPurpleCover = false
				rt.inLowHpRetreat = false
				rt.inAirWeave = false
				rt.airWeaveCooldownUntil = 0
				rt.prevPlayerHp = 0
				rt.stunEvadeUntil = 0
				rt.lastStunAt = 0
				rt.bossClimbBreakUntil = 0
				rt.domainClashActive = false
				rt.domainClashEndAt = 0
				rt.cachedGojoHazard = nil
				rt.awakeningActive = false
				rt.blackFlashMeter = 0
				rt.energyEmpowered = false
				rt.empoweredUntil = 0
				rt.pendingCeSyncUntil = 0
				rt.pendingCeExpected = nil
				rt.hudEnergyToggled = nil
				rt.targetRagdollOrDown = false
				rt.targetGetUpIFrame = false
				rt.phaseBlinkOut = false
				rt.phaseBlinkNextSwitchAt = 0
				rt.nextNormalSkillAt = 0
				rt.lastGroundY = nil
				rt.stableFloorY = nil
				rt.arenaCenter = nil
				rt.chargeObj = nil
				rt.chantingActive = false
				rt.chargeAbilityName = ""
				rt.pendingVariantSlot = 0
				rt.pendingVariantSkill = ""
				rt.pendingVariantEnergy = nil
				rt.pendingVariantUntil = 0
				rt.ownIncompleteShrineStartAt = 0
				rt.ownIncompleteShrineUntil = 0
				rt.ownIncompleteShrineOrigin = nil
				rt.nailVolleyCastAt = 0
				rt.lastMaxBlueCastAt = 0
				if isDeltaXMobile() then
					task.delay(0.15, function() enforceMobileCamUnlock(true) end)
					task.delay(0.6, function() enforceMobileCamUnlock(true) end)
				end
			end)
		end

		if not rt.hbConn then
			rt.hbConn = RunService.Heartbeat:Connect(function()
				if rt.destroyed then
					return
				end
				local now = os.clock()
				sp.followActiveCommit(now)
				if (now - rt.lastLoopAt) < 0.05 then
					return
				end
				rt.lastLoopAt = now
				stepCombat()
			end)
		end

		if not rt.stepConn then
			rt.stepConn = RunService.Stepped:Connect(function()
				if rt.destroyed or not cfg.AutoFarm or not isInLiveRunOrCombat() then
					return
				end
				sp.stepSkillStickRender()
				enforceEnemyNoCollide(nil, nil)
				local char = LocalPlayer and LocalPlayer.Character
				local hum = char and char:FindFirstChildOfClass("Humanoid")
				if hum then
					pcall(hum.SetStateEnabled, hum, Enum.HumanoidStateType.Climbing, false)
				end
			end)
		end
	end

	function CombatMod:SetNotifyCallback(cb: (string, string, Color3?, number?) -> ())
		notifyCb = cb
	end

	function CombatMod:BindListeners()
		bindRuntimeLoops()
	end

	function CombatMod:SetAutoFarm(b: boolean)
		cfg.AutoFarm = b == true
		if rt.autoFarmChangedCb then
			pcall(rt.autoFarmChangedCb, cfg.AutoFarm)
		end
		if cfg.AutoFarm then
			bindRuntimeLoops()
		else
			rt.inLowHpRetreat = false
			rt.inAirWeave = false
			rt.airWeaveCooldownUntil = 0
			rt.prevPlayerHp = 0
			rt.stunEvadeUntil = 0
			rt.lastStunAt = 0
			rt.manualEvadeUntil = 0
			rt.bossClimbBreakUntil = 0
			rt.gojoHoldOffUntil = 0
			rt.purpleBurstDoneUntil = 0
			rt.wasUsingPurpleCover = false
			rt.cachedGojoHazard = nil
			rt.cachedChristmasHazard = nil
			rt.christmasRoomBox = nil
			rt.christmasCeilingY = nil
			table.clear(rt.christmasFrostZones)
			table.clear(rt.christmasTelegraphs)
			rt.autoBlockUntil = 0
			rt.autoBlockLookPos = nil
			rt.autoBlockReason = ""
			rt.blockCooldownUntil = 0
			rt.gearBackoffUntil = 0
			table.clear(rt.slotFailUntil)
			table.clear(rt.serverFailedAt)
			table.clear(rt.recentRecastEligible)
			rt.groundSnapAt = 0
			rt.hasReadyGear = false
			rt.activeTargetModel = nil
			rt.activeTargetHp = 0
			rt.pendingVariantSlot = 0
			rt.pendingVariantSkill = ""
			rt.pendingVariantEnergy = nil
			rt.pendingVariantUntil = 0
			rt.nextNormalSkillAt = 0
			rt.chantingActive = false
			rt.chargeAbilityName = ""
			rt.targetDownModel = nil
			rt.targetWasRagdolled = false
			rt.targetRagdollAt = 0
			rt.targetGetUpIFrameUntil = 0
			rt.targetHoldReason = ""
			rt.targetHoldSkills = false
			rt.targetHoldAllAttacks = false
			rt.targetRagdollOrDown = false
			rt.targetGetUpIFrame = false
			rt.pendingCeSyncUntil = 0
			rt.pendingCeExpected = nil
			rt.hudEnergyToggled = nil
			rt.phaseBlinkOut = false
			rt.phaseBlinkNextSwitchAt = 0
			rt.activeTargetObj = nil
			clearSkillCommitInsurance()
			if rt.m1Active then
				setM1State(false)
			end
			if rt.blockingActive then
				setBlockState(false)
			end
			if rt.lastHoverActive then
				destroyHoverStabilizer()
			end
			local _, _, hum = GameBridge:GetCharacterParts()
			if hum then
				pcall(hum.SetStateEnabled, hum, Enum.HumanoidStateType.Climbing, true)
			end
		end
	end

	function CombatMod:SetAutoAwaken(b: boolean)
		cfg.AutoAwaken = b == true
		if cfg.AutoAwaken then
			bindRuntimeLoops()
		end
	end

	function CombatMod:SetCCLockMode(b: boolean)
		cfg.CCLockMode = (b == true)
	end

	function CombatMod:SetPhaseBlinkMode(b: boolean)
		cfg.PhaseBlinkMode = (b == true)
		if not cfg.PhaseBlinkMode then
			rt.phaseBlinkOut = false
			rt.phaseBlinkNextSwitchAt = 0
		end
	end

	CombatMod._sp = sp

	function CombatMod:SetAutoFarmChangedCallback(cb: (boolean) -> ())
		rt.autoFarmChangedCb = cb
		if cb then
			pcall(cb, cfg.AutoFarm)
		end
	end

	function CombatMod:GetAutoAimTarget(): (boolean, Model?, BasePart?)
		if rt.destroyed or not cfg.AutoFarm then
			return false, nil, nil
		end
		local mdl = rt.activeTargetModel
		if not (mdl and mdl.Parent) then
			local _, hrp = GameBridge:GetCharacterParts()
			if hrp then
				local cand = findBestEnemy(hrp.Position)
				if type(cand) == "table" and cand.model then
					mdl = cand.model
				end
			end
		end
		if not (mdl and mdl.Parent) then
			return true, nil, nil
		end
		local nc = resolveNpcConstants()
		local hb = mdl:FindFirstChild(nc.HurtboxName or "NPCHurtbox")
		local aimP = (hb and hb:IsA("BasePart")) and hb or mdl.PrimaryPart
		return true, mdl, aimP
	end

	function CombatMod:GetStatusText(): string
		local char, _, hum = GameBridge:GetCharacterParts()
		local hpStr = hum and string.format("%.0f/%.0f (%.0f%%)", hum.Health, math.max(hum.MaxHealth, 1), (hum.Health / math.max(hum.MaxHealth, 1)) * 100) or "N/A"
		local ac = getCombatController("Agent/AgentController")
		local awPct = (ac and tonumber(ac.AwakeningProgress)) or rt.awakeningPct or 0
		local awAct = (ac and ac.AwakeningActive == true) or rt.awakeningActive
		local awStr = awAct
			and "ACTIVE"
			or ((cfg.AutoAwaken and awPct >= 100) and "100% (Activating)" or string.format("%d%%", math.round(awPct)))
		local bfActive = (rt.empoweredUntil or 0) > Workspace:GetServerTimeNow() or rt.energyEmpowered == true
		local ceBars = bfActive and 6 or math.floor(((rt.blackFlashMeter or 0) + 0.005) / (100 / 6))
		local ceOn = (char and char:GetAttribute("Energy") == true)
		local ceStr = string.format("%d/6%s%s", ceBars, bfActive and " BF" or "", ceOn and " ON" or "")
		local skStr = rt.totalSkillsCount > 0 and string.format("%d/%d Ready", rt.readySkillsCount, rt.totalSkillsCount) or "Unbound"
		local dec = PVERun:GetRunDecision()
		local snap = PVERun:GetRunSnapshot()
		local runStr = (dec and ("Decision (" .. tostring(dec.outcome or "Ended") .. ")"))
			or (snap and tostring(snap.lifecycle or "Active"))
			or "No Run"
		local mapStr = (rt.activeMapKind == "Christmas" and rt.christmasRoomBox and rt.christmasRoomBox.name)
			and ("Christmas/" .. tostring(rt.christmasRoomBox.name))
			or rt.activeMapKind
		return string.format(
			"State: %s | Map: %s | Run: %s | HP: %s | Awaken: %s | Bars: %s\nTarget: %s (%s) | Skills: %s | Domain: %s\nLast: %s",
			rt.modeLabel,
			mapStr,
			runStr,
			hpStr,
			awStr,
			ceStr,
			rt.targetName,
			rt.targetHpText,
			skStr,
			rt.domainStatusLabel,
			rt.lastAction
		)
	end

	function CombatMod:Destroy()
		rt.destroyed = true
		cfg.AutoFarm = false
		cfg.AutoAwaken = false
		cfg.CCLockMode = false
		cfg.PhaseBlinkMode = false
		rt.phaseBlinkOut = false
		rt.phaseBlinkNextSwitchAt = 0
		rt.activeTargetObj = nil
		rt.cachedChristmasHazard = nil
		rt.christmasRoomBox = nil
		rt.christmasCeilingY = nil
		table.clear(rt.christmasFrostZones)
		table.clear(rt.christmasTelegraphs)
		rt.skillCommitAnimNames = {}
		setM1State(false)
		setBlockState(false)
		destroyHoverStabilizer()
		if rt.camLockBound then
			rt.camLockBound = false
			pcall(RunService.UnbindFromRenderStep, RunService, CAM_LOCK_BIND)
		end
		if rt.camAimBound then
			rt.camAimBound = false
			pcall(RunService.UnbindFromRenderStep, RunService, "ZeroSnowPVE_SkillStick")
			pcall(RunService.UnbindFromRenderStep, RunService, "ZeroSnowPVE_CombatAimLock")
		end
		restoreCameraHandlerModule()
		if rt.hbConn then
			rt.hbConn:Disconnect()
			rt.hbConn = nil
		end
		if rt.stepConn then
			rt.stepConn:Disconnect()
			rt.stepConn = nil
		end
		local _, _, hum = GameBridge:GetCharacterParts()
		if hum then
			pcall(hum.SetStateEnabled, hum, Enum.HumanoidStateType.Climbing, true)
		end
		if rt.charConn then
			rt.charConn:Disconnect()
			rt.charConn = nil
		end
	end

	return CombatMod
end)()

-- === MODULE: CombatAssist ===
local CombatAssist = (function()
	local Players = game:GetService("Players")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local RunService = game:GetService("RunService")
	local Workspace = game:GetService("Workspace")

	local LocalPlayer = Players.LocalPlayer

	local cfg = {
		FastCast = false,
		NoCDMobility = false,
		AntiSlowdown = false,
		AutoEvasive = false,
		AutoQTE = false,
		AutoAim = false,
	}
	local aimTargetProvider: (() -> (boolean, Model?, BasePart?))? = nil

	local originals: { [string]: { tbl: any, field: string, fn: any } } = {}
	local wrappers: { [string]: any } = {}
	local installed: { [string]: boolean } = {}
	local origJumpFatigue: { [Model]: { val: any } } = {}
	local qteCancels: { [any]: () -> () } = {}
	local faceBinds: { [string]: boolean } = {}

	local rt = {
		destroyed = false,
		inited = false,
		stateAddedConn = nil :: any,
		evasiveHbConn = nil :: RBXScriptConnection?,
		charConn = nil :: RBXScriptConnection?,
		lastEvasiveAt = 0,
		lastLoopCheckAt = 0,
		lastQteToken = 0,
		rpsIdx = 0,
		stateEnumRef = nil :: any,
		dirEnumRef = nil :: any,
	}

	local MOBILITY_CD_KEYS: { [string]: boolean } = {
		dsh = true,
		Dash = true,
		DashHit = true,
		DashBack = true,
		AirDash = true,
		Geppo = true,
		DoubleJump = true,
		Slide = true,
		RagdollCancel = true,
		RCB = true,
	}

	local TAKABA_TRIVIA_ANSWERS: { [number]: number } = {
		[1] = 2,
		[2] = 4,
		[3] = 2,
		[4] = 4,
		[5] = 3,
		[6] = 3,
		[7] = 4,
		[8] = 2,
		[9] = 2,
		[10] = 1,
		[11] = 4,
		[12] = 3,
	}

	local Assist = {}

	local function isFrozenTable(tbl: any): boolean
		if type(tbl) ~= "table" then
			return true
		end
		if type(table.isfrozen) == "function" then
			local ok, frz = pcall(table.isfrozen, tbl)
			if ok and frz == true then
				return true
			end
		end
		return false
	end

	local function isMobilityCooldownKey(name: any): boolean
		if type(name) ~= "string" or name == "" then
			return false
		end
		if MOBILITY_CD_KEYS[name] then
			return true
		end
		if string.sub(name, 1, 21) == "DaburaLightSpeedDash_" then
			return true
		end
		if string.find(name, "LightSpeed", 1, true) ~= nil then
			return true
		end
		return false
	end

	local function resolveStateEnum(): any
		if rt.stateEnumRef then
			return rt.stateEnumRef
		end
		local rsShared = ReplicatedStorage:FindFirstChild("Shared")
		local enumsFolder = rsShared and rsShared:FindFirstChild("Enums")
		local stFolder = enumsFolder and enumsFolder:FindFirstChild("State")
		local stInst = stFolder and stFolder:FindFirstChild("StateEnum")
		if stInst then
			local mod = GameBridge:SafeRequire(stInst, 0.25)
			if type(mod) == "table" then
				rt.stateEnumRef = mod
				return mod
			end
		end
		return nil
	end

	local function resolveStateCode(key: string, fallback: string): string
		local se = resolveStateEnum()
		if se and type(se[key]) == "string" and se[key] ~= "" then
			return se[key]
		end
		return fallback
	end

	local function resolveDirectionBack(): string
		if not rt.dirEnumRef and not GameBridge:IsUiBuildMode() then
			local rsShared = ReplicatedStorage:FindFirstChild("Shared")
			local enumsFolder = rsShared and rsShared:FindFirstChild("Enums")
			local movFolder = enumsFolder and enumsFolder:FindFirstChild("Movement")
			local dirInst = movFolder and movFolder:FindFirstChild("DirectionEnum")
			if dirInst then
				local mod = GameBridge:SafeRequire(dirInst, 0.25)
				if type(mod) == "table" then
					rt.dirEnumRef = mod
				end
			end
		end
		if rt.dirEnumRef and rt.dirEnumRef.Back ~= nil then
			return rt.dirEnumRef.Back
		end
		return "s"
	end

	local function getCtrl(relPath: string): any
		local cached = GameBridge:GetCachedController(relPath, false)
		if cached ~= nil then
			return cached
		end
		if GameBridge:IsUiBuildMode() then
			return nil
		end
		return GameBridge:TryRequireControllerTimed(relPath, false, 0.25)
	end

	local function getEffectsModule(): any
		if GameBridge:IsUiBuildMode() then
			return nil
		end
		local rsShared = ReplicatedStorage:FindFirstChild("Shared")
		local fxInst = rsShared and rsShared:FindFirstChild("Effects")
		if fxInst and fxInst:IsA("ModuleScript") then
			local cached = GameBridge:GetCachedModule(fxInst)
			if cached ~= nil then
				return cached
			end
			return GameBridge:SafeRequireTimed(fxInst, 0.25)
		end
		return nil
	end

	local function isCutsceneOrAnchored(char: Model?): boolean
		if LocalPlayer and LocalPlayer:GetAttribute("CameraCutscene") == true then
			return true
		end
		if char then
			if char:GetAttribute("CameraCutscene") == true then
				return true
			end
			local hrp = char:FindFirstChild("HumanoidRootPart")
			if hrp and hrp:IsA("BasePart") and hrp.Anchored then
				return true
			end
		end
		return false
	end

	local function ensureNoJumpFatigue(char: Model?)
		if not char or not char.Parent then
			return
		end
		if origJumpFatigue[char] == nil then
			local okCur, curVal = pcall(function()
				return char:GetAttribute("NoJumpFatigue")
			end)
			local prevVal: any = nil
			if okCur then
				prevVal = curVal
			end
			origJumpFatigue[char] = { val = prevVal }
		end
		pcall(function()
			if char:GetAttribute("NoJumpFatigue") ~= true then
				char:SetAttribute("NoJumpFatigue", true)
			end
		end)
	end

	local function restoreAllJumpFatigue()
		local chCtrl = getCtrl("Character/CharacterController")
		for charModel, rec in pairs(origJumpFatigue) do
			if charModel and charModel.Parent then
				pcall(function()
					charModel:SetAttribute("NoJumpFatigue", rec.val)
					local hum = charModel:FindFirstChildOfClass("Humanoid")
					if hum and chCtrl and type(chCtrl.BaseJumpHeight) == "number" then
						hum.JumpHeight = chCtrl.BaseJumpHeight
					end
				end)
			end
		end
		table.clear(origJumpFatigue)
	end

	local function clearCooldownThreads(tbl: any, pred: (string) -> boolean)
		if type(tbl) ~= "table" then
			return
		end
		local toClear: { string } = {}
		for k in pairs(tbl) do
			if type(k) == "string" and pred(k) then
				table.insert(toClear, k)
			end
		end
		for _, k in ipairs(toClear) do
			local v = tbl[k]
			if type(v) == "thread" then
				pcall(task.cancel, v)
			end
			tbl[k] = nil
		end
	end

	local function purgeActiveClientCooldowns()
		local cc = getCtrl("Cooldown/CooldownController")
		if type(cc) == "table" and type(cc.ClientCooldowns) == "table" then
			clearCooldownThreads(cc.ClientCooldowns, function(k)
				if k == "CursedEnergy" then
					return false
				end
				if cfg.FastCast then
					return true
				end
				if cfg.NoCDMobility and isMobilityCooldownKey(k) then
					return true
				end
				return false
			end)
		end
		if cfg.FastCast then
			local sc = getCtrl("State/StateController")
			local castCode = resolveStateCode("Cast", "cst")
			if type(sc) == "table" and type(sc.ClientStates) == "table" and sc.ClientStates[castCode] ~= nil then
				if type(sc.RemoveClientState) == "function" then
					pcall(sc.RemoveClientState, sc, castCode, true)
				else
					sc.ClientStates[castCode] = nil
				end
			end
		end
	end

	local function applyHook(slotKey: string, tbl: any, field: string, makeWrapper: (any) -> any, wantActive: boolean)
		if type(tbl) ~= "table" or isFrozenTable(tbl) then
			return
		end
		local prevOrig = originals[slotKey]
		if prevOrig ~= nil and prevOrig.tbl ~= tbl then
			if type(prevOrig.tbl) == "table" and not isFrozenTable(prevOrig.tbl) and prevOrig.tbl[prevOrig.field] ~= prevOrig.fn then
				pcall(function()
					prevOrig.tbl[prevOrig.field] = prevOrig.fn
				end)
			end
			originals[slotKey] = nil
			wrappers[slotKey] = nil
			installed[slotKey] = false
		end
		if originals[slotKey] == nil then
			local cur = tbl[field]
			if type(cur) == "function" and cur ~= wrappers[slotKey] then
				originals[slotKey] = {
					tbl = tbl,
					field = field,
					fn = cur,
				}
			end
		end
		local orig = originals[slotKey]
		if not orig then
			return
		end
		if wantActive then
			if not wrappers[slotKey] then
				wrappers[slotKey] = makeWrapper(orig.fn)
			end
			if tbl[field] ~= wrappers[slotKey] then
				pcall(function()
					tbl[field] = wrappers[slotKey]
				end)
			end
			installed[slotKey] = (tbl[field] == wrappers[slotKey])
		else
			if tbl[field] ~= orig.fn then
				pcall(function()
					tbl[field] = orig.fn
				end)
			end
			installed[slotKey] = false
		end
	end

	local function registerQteTask(fn: () -> ()): number
		rt.lastQteToken += 1
		local tok = rt.lastQteToken
		qteCancels[tok] = fn
		return tok
	end

	local function clearQteTask(tok: number)
		qteCancels[tok] = nil
	end

	local function cancelAllQteTasks()
		local list: { () -> () } = {}
		for _, fn in pairs(qteCancels) do
			table.insert(list, fn)
		end
		table.clear(qteCancels)
		for _, fn in ipairs(list) do
			pcall(fn)
		end
	end

	local function getSkillsPacket(): any
		return GameBridge:GetNetwork("SkillsPacket", true, 0.4)
	end

	local function resolveTakabaTriviaAnswer(qIdx: any): number
		local idxNum = tonumber(qIdx)
		if idxNum then
			local dataMod = GameBridge:GetSharedData("Ability/Takaba/TakabaAwaken", false, 0.25)
			if type(dataMod) == "table" and type(dataMod.Trivia) == "table" and type(dataMod.Trivia.Questions) == "table" then
				local entry = dataMod.Trivia.Questions[idxNum]
				if type(entry) == "table" and type(entry.Answer) == "number" then
					return entry.Answer
				end
			end
			if TAKABA_TRIVIA_ANSWERS[idxNum] ~= nil then
				return TAKABA_TRIVIA_ANSWERS[idxNum]
			end
		end
		return 1
	end

	local function chooseTakabaEvent(props: any): string
		if type(props) ~= "table" or type(props.Events) ~= "table" then
			return "Trivia"
		end
		local disabledMap: { [string]: boolean } = {}
		if type(props.DisabledEvents) == "table" then
			for _, name in ipairs(props.DisabledEvents) do
				disabledMap[tostring(name)] = true
			end
		end
		for _, name in ipairs(props.Events) do
			if name == "Trivia" and not disabledMap["Trivia"] then
				return "Trivia"
			end
		end
		for _, name in ipairs(props.Events) do
			if not disabledMap[tostring(name)] then
				return tostring(name)
			end
		end
		return tostring(props.Events[1] or "Trivia")
	end

	local function handleCastEffectQte(origFn: any, effectType: any, effectName: any, target: any, props: any): any
		if rt.destroyed or not cfg.AutoQTE or type(effectName) ~= "string" then
			return origFn(effectType, effectName, target, props)
		end
		local myChar = LocalPlayer and LocalPlayer.Character
		local isSelfTarget = (target == nil) or (myChar ~= nil and target == myChar)

		if effectName == "TakabaAwakenEventPrompt" and type(props) == "table" and props.SessionId ~= nil then
			local cancelled = false
			local tok = 0
			tok = registerQteTask(function()
				cancelled = true
			end)
			local sessId = props.SessionId
			local evName = chooseTakabaEvent(props)
			task.delay(0.12, function()
				clearQteTask(tok)
				if cancelled or rt.destroyed or not cfg.AutoQTE then
					return
				end
				local spNet = getSkillsPacket()
				if type(spNet) == "table" and type(spNet.TakabaAwakenEventChoice) == "table" and type(spNet.TakabaAwakenEventChoice.send) == "function" then
					pcall(spNet.TakabaAwakenEventChoice.send, {
						SessionId = sessId,
						EventName = evName,
					})
				end
			end)
			return function()
				cancelled = true
				clearQteTask(tok)
			end
		elseif effectName == "TakabaRockPaperScissorsPrompt" and type(props) == "table" and props.SessionId ~= nil then
			local cancelled = false
			local tok = 0
			tok = registerQteTask(function()
				cancelled = true
			end)
			local sessId = props.SessionId
			rt.rpsIdx = (rt.rpsIdx % 3) + 1
			local choices = { "Rock", "Paper", "Scissors" }
			local choice = choices[rt.rpsIdx]
			task.delay(0.12, function()
				clearQteTask(tok)
				if cancelled or rt.destroyed or not cfg.AutoQTE then
					return
				end
				local spNet = getSkillsPacket()
				if type(spNet) == "table" and type(spNet.TakabaRockPaperScissorsChoice) == "table" and type(spNet.TakabaRockPaperScissorsChoice.send) == "function" then
					pcall(spNet.TakabaRockPaperScissorsChoice.send, {
						SessionId = sessId,
						Choice = choice,
					})
				end
			end)
			return function()
				cancelled = true
				clearQteTask(tok)
			end
		elseif effectName == "TakabaTriviaPrompt" and type(props) == "table" and props.SessionId ~= nil then
			local cancelled = false
			local tok = 0
			tok = registerQteTask(function()
				cancelled = true
			end)
			local sessId = props.SessionId
			local ansIdx = resolveTakabaTriviaAnswer(props.QuestionIndex)
			task.delay(0.12, function()
				clearQteTask(tok)
				if cancelled or rt.destroyed or not cfg.AutoQTE then
					return
				end
				local spNet = getSkillsPacket()
				if type(spNet) == "table" and type(spNet.TakabaTriviaAnswer) == "table" and type(spNet.TakabaTriviaAnswer.send) == "function" then
					pcall(spNet.TakabaTriviaAnswer.send, {
						SessionId = sessId,
						AnswerIndex = ansIdx,
					})
				end
			end)
			return function()
				cancelled = true
				clearQteTask(tok)
			end
		elseif effectName == "SuperCutQTE" and isSelfTarget then
			local cancelled = false
			local tok = 0
			tok = registerQteTask(function()
				cancelled = true
			end)
			task.delay(0.73, function()
				clearQteTask(tok)
				if cancelled or rt.destroyed or not cfg.AutoQTE then
					return
				end
				local spNet = getSkillsPacket()
				if type(spNet) == "table" and type(spNet.MiwaSuperslashQTE) == "table" and type(spNet.MiwaSuperslashQTE.send) == "function" then
					pcall(spNet.MiwaSuperslashQTE.send)
				end
			end)
			return function()
				cancelled = true
				clearQteTask(tok)
			end
		elseif effectName == "SSKRecastQTE" and isSelfTarget then
			local cancelled = false
			local tok = 0
			tok = registerQteTask(function()
				cancelled = true
			end)
			task.delay(0.48, function()
				clearQteTask(tok)
				if cancelled or rt.destroyed or not cfg.AutoQTE then
					return
				end
				local spNet = getSkillsPacket()
				if type(spNet) == "table" and type(spNet.SSKRecastQTE) == "table" and type(spNet.SSKRecastQTE.send) == "function" then
					pcall(spNet.SSKRecastQTE.send)
				end
			end)
			return function()
				cancelled = true
				clearQteTask(tok)
			end
		elseif effectName == "IsohNCRecastQTE" and isSelfTarget then
			local cancelled = false
			local tok = 0
			tok = registerQteTask(function()
				cancelled = true
			end)
			local stepVal = (type(props) == "table" and tonumber(props.Step)) or 1
			task.delay(0.48, function()
				clearQteTask(tok)
				if cancelled or rt.destroyed or not cfg.AutoQTE then
					return
				end
				local spNet = getSkillsPacket()
				if type(spNet) == "table" and type(spNet.IsohNCRecastQTE) == "table" and type(spNet.IsohNCRecastQTE.send) == "function" then
					pcall(spNet.IsohNCRecastQTE.send, {
						Step = stepVal,
						Success = true,
					})
				end
			end)
			return function()
				cancelled = true
				clearQteTask(tok)
			end
		elseif effectName == "CapitalPunishmentQTE" and isSelfTarget and type(props) == "table" and type(props.Session) == "number" then
			local cancelled = false
			local tok = 0
			tok = registerQteTask(function()
				cancelled = true
			end)
			local sessionId = props.Session
			task.delay(0.77, function()
				clearQteTask(tok)
				if cancelled or rt.destroyed or not cfg.AutoQTE then
					return
				end
				GameBridge:FireClientBridge("HigurumaCapitalPunishment", {
					Session = sessionId,
					Kind = "Qte",
					Result = 1,
				})
			end)
			return function()
				cancelled = true
				clearQteTask(tok)
			end
		elseif effectName == "HigurumaExecutionQTE" and isSelfTarget and type(props) == "table" and type(props.Session) == "number" and type(props.Round) == "number" then
			local cancelled = false
			local tok = 0
			tok = registerQteTask(function()
				cancelled = true
			end)
			local sessionId = props.Session
			local roundNum = props.Round
			task.delay(1.11, function()
				clearQteTask(tok)
				if cancelled or rt.destroyed or not cfg.AutoQTE then
					return
				end
				GameBridge:FireClientBridge("HigurumaExecution", {
					Session = sessionId,
					Kind = "Qte",
					Round = roundNum,
					Result = 1,
				})
			end)
			return function()
				cancelled = true
				clearQteTask(tok)
			end
		elseif effectName == "MahoragaDivineQTE" then
			local alive = true
			local sentDefender = false
			local tok = 0
			tok = registerQteTask(function()
				alive = false
			end)
			local isAttacker = (myChar ~= nil and target == myChar)
			if isAttacker then
				task.spawn(function()
					task.wait(0.35)
					local endAt = os.clock() + 12.0
					while alive and not rt.destroyed and cfg.AutoQTE and os.clock() < endAt do
						local spNet = getSkillsPacket()
						if type(spNet) == "table" and type(spNet.DivineLoopAttacker) == "table" and type(spNet.DivineLoopAttacker.send) == "function" then
							pcall(spNet.DivineLoopAttacker.send, true)
						end
						task.wait(0.62)
					end
					clearQteTask(tok)
				end)
			end
			return function()
				alive = false
				clearQteTask(tok)
				if not isAttacker and not sentDefender and not rt.destroyed and cfg.AutoQTE then
					sentDefender = true
					local spNet = getSkillsPacket()
					if type(spNet) == "table" and type(spNet.DivineLoopDefender) == "table" and type(spNet.DivineLoopDefender.send) == "function" then
						pcall(spNet.DivineLoopDefender.send, 126)
					end
				end
			end
		elseif effectName == "DivineComboLoop" then
			local origCleanup = origFn(effectType, effectName, target, props)
			local isAttacker = (myChar ~= nil and target == myChar)
			local isDefender = (not isAttacker) and (myChar ~= nil and type(props) == "table" and props.Target == myChar)
			local alive = true
			local sentDefender = false
			local tok = 0
			tok = registerQteTask(function()
				alive = false
			end)
			if isAttacker then
				task.spawn(function()
					task.wait(0.45)
					local endAt = os.clock() + 12.0
					while alive and not rt.destroyed and cfg.AutoQTE and os.clock() < endAt do
						local spNet = getSkillsPacket()
						if type(spNet) == "table" and type(spNet.DivineLoopAttacker) == "table" and type(spNet.DivineLoopAttacker.send) == "function" then
							pcall(spNet.DivineLoopAttacker.send, true)
						end
						task.wait(0.62)
					end
					clearQteTask(tok)
				end)
			end
			return function(...)
				alive = false
				clearQteTask(tok)
				local cleanRes = nil
				if type(origCleanup) == "function" then
					cleanRes = origCleanup(...)
				end
				if isDefender and not sentDefender and not rt.destroyed and cfg.AutoQTE then
					sentDefender = true
					local spNet = getSkillsPacket()
					if type(spNet) == "table" and type(spNet.DivineLoopDefender) == "table" and type(spNet.DivineLoopDefender.send) == "function" then
						pcall(spNet.DivineLoopDefender.send, 126)
					end
				end
				return cleanRes
			end
		elseif effectName == "OrderTug" then
			local origCleanup = origFn(effectType, effectName, target, props)
			local isParticipant = (type(props) == "table" and props.StoryParent == nil and (props.Side == "Attacker" or props.Side == "Victim"))
			if not isParticipant then
				return origCleanup
			end
			local alive = true
			local tok = 0
			tok = registerQteTask(function()
				alive = false
			end)
			task.spawn(function()
				task.wait(0.38)
				local endAt = os.clock() + 6.5
				while alive and not rt.destroyed and cfg.AutoQTE and os.clock() < endAt do
					local spNet = getSkillsPacket()
					if type(spNet) == "table" and type(spNet.OrderTugPress) == "table" and type(spNet.OrderTugPress.send) == "function" then
						pcall(spNet.OrderTugPress.send)
					end
					task.wait(0.11)
				end
				clearQteTask(tok)
			end)
			return function(...)
				alive = false
				clearQteTask(tok)
				if type(origCleanup) == "function" then
					return origCleanup(...)
				end
			end
		elseif effectName == "ZombieTackleQTE" then
			local origCleanup = origFn(effectType, effectName, target, props)
			local isParticipant = (type(props) == "table" and props.StoryParent == nil and (props.Side == "Zombie" or props.Side == "Victim" or (myChar ~= nil and props.Victim == myChar)))
			if not isParticipant then
				return origCleanup
			end
			local alive = true
			local tok = 0
			tok = registerQteTask(function()
				alive = false
			end)
			task.spawn(function()
				task.wait(0.38)
				local endAt = os.clock() + 6.5
				while alive and not rt.destroyed and cfg.AutoQTE and os.clock() < endAt do
					GameBridge:FireClientBridge("Zombies", { Type = "Mash" })
					task.wait(0.11)
				end
				clearQteTask(tok)
			end)
			return function(...)
				alive = false
				clearQteTask(tok)
				if type(origCleanup) == "function" then
					return origCleanup(...)
				end
			end
		elseif effectName == "UnderArrestClash" and type(props) == "table" and props.SessionId ~= nil then
			local origCleanup = origFn(effectType, effectName, target, props)
			local isParticipant = (props.StoryParent == nil) and (myChar ~= nil and (target == myChar or props.Character1 == myChar or props.Character2 == myChar))
			if not isParticipant then
				return origCleanup
			end
			local alive = true
			local tok = 0
			tok = registerQteTask(function()
				alive = false
			end)
			local sessId = props.SessionId
			local stepSec = math.max(tonumber(props.PressInterval) or 0.085, 0.09)
			local durSec = tonumber(props.Duration) or 2.35
			if type(props.EndTime) == "number" then
				durSec = math.max(props.EndTime - Workspace:GetServerTimeNow(), 0.25)
			end
			durSec = math.clamp(durSec + 0.35, 0.5, 5.5)
			task.spawn(function()
				local endAt = os.clock() + durSec
				while alive and not rt.destroyed and cfg.AutoQTE and os.clock() < endAt do
					local spNet = getSkillsPacket()
					if type(spNet) == "table" and type(spNet.UnderArrestClashPress) == "table" and type(spNet.UnderArrestClashPress.send) == "function" then
						pcall(spNet.UnderArrestClashPress.send, sessId)
					end
					task.wait(stepSec)
				end
				clearQteTask(tok)
			end)
			return function(...)
				alive = false
				clearQteTask(tok)
				if type(origCleanup) == "function" then
					return origCleanup(...)
				end
			end
		end
		return origFn(effectType, effectName, target, props)
	end

	local function tryAutoEvasive(now: number)
		if rt.destroyed or not cfg.AutoEvasive then
			return
		end
		if (now - rt.lastEvasiveAt) < 0.45 then
			return
		end
		local char, hrp, hum = GameBridge:GetCharacterParts()
		if not char or not hrp or not hum or hum.Health <= 0 or isCutsceneOrAnchored(char) then
			return
		end
		local sc = getCtrl("State/StateController")
		local cc = getCtrl("Cooldown/CooldownController")
		if type(sc) ~= "table" or type(sc.GetState) ~= "function" then
			return
		end
		local ragCode = resolveStateCode("Ragdoll", "rag")
		local tStCode = resolveStateCode("TrueStun", "tSt")
		local hStCode = resolveStateCode("HardStun", "hSt")
		local deadCode = resolveStateCode("Dead", "dead")
		local okRag, hasRag = pcall(sc.GetState, sc, ragCode)
		if not okRag or hasRag == nil then
			return
		end
		local okBlock, blocked = pcall(function()
			return sc:GetState(tStCode) ~= nil or sc:GetState(hStCode) ~= nil or sc:GetState(deadCode) ~= nil
		end)
		if okBlock and blocked == true then
			return
		end
		if type(cc) == "table" then
			local srvCds = type(cc.Cooldowns) == "table" and cc.Cooldowns or nil
			if srvCds and (srvCds["RagdollCancel"] ~= nil or srvCds["RCB"] ~= nil) then
				return
			end
			local origCheckRec = originals["Cooldown.Check"]
			local checkFn = (origCheckRec and origCheckRec.fn) or cc.Check
			if type(checkFn) == "function" then
				local okCd, onCd = pcall(function()
					return checkFn(cc, "RagdollCancel") == true or checkFn(cc, "RCB") == true
				end)
				if okCd and onCd == true then
					return
				end
			end
		end
		local inputsNet = GameBridge:GetNetwork("Inputs", true, 0.25)
		local mc = getCtrl("Movement/MovementController")
		if type(mc) ~= "table" or not mc.Bridge or type(mc.Bridge.Fire) ~= "function" then
			return
		end
		rt.lastEvasiveAt = now
		local backDir = resolveDirectionBack()
		pcall(function()
			if type(inputsNet) == "table" and type(inputsNet.Dash) == "table" and type(inputsNet.Dash.send) == "function" then
				inputsNet.Dash.send()
			end
			mc.Bridge:Fire({
				Type = "Dash",
				State = "Ragdoll",
				Direction = backDir,
			})
		end)
	end

	local function syncEvasiveConnections()
		if cfg.AutoEvasive and not rt.destroyed then
			local sc = getCtrl("State/StateController")
			if type(sc) == "table" and sc.StateAddedSignal and type(sc.StateAddedSignal.Connect) == "function" and not rt.stateAddedConn then
				local ragCode = resolveStateCode("Ragdoll", "rag")
				pcall(function()
					rt.stateAddedConn = sc.StateAddedSignal:Connect(function(stName)
						if not rt.destroyed and cfg.AutoEvasive and stName == ragCode then
							task.defer(function()
								tryAutoEvasive(os.clock())
							end)
						end
					end)
				end)
			end
			if not rt.evasiveHbConn then
				rt.evasiveHbConn = RunService.Heartbeat:Connect(function()
					if rt.destroyed or not cfg.AutoEvasive then
						return
					end
					local now = os.clock()
					if (now - rt.lastLoopCheckAt) < 0.15 then
						return
					end
					rt.lastLoopCheckAt = now
					if not rt.stateAddedConn then
						syncEvasiveConnections()
					end
					tryAutoEvasive(now)
				end)
			end
		else
			if rt.stateAddedConn then
				if type(rt.stateAddedConn.Disconnect) == "function" then
					pcall(function()
						rt.stateAddedConn:Disconnect()
					end)
				elseif type(rt.stateAddedConn.Destroy) == "function" then
					pcall(function()
						rt.stateAddedConn:Destroy()
					end)
				end
				rt.stateAddedConn = nil
			end
			if rt.evasiveHbConn then
				rt.evasiveHbConn:Disconnect()
				rt.evasiveHbConn = nil
			end
		end
	end

	local function syncAllHooks()
		if rt.destroyed or GameBridge:IsUiBuildMode() then
			return
		end
		local cc = getCtrl("Cooldown/CooldownController")
		local sc = getCtrl("State/StateController")
		local chCtrl = getCtrl("Character/CharacterController")
		local fxMod = getEffectsModule()
		local projCtrl = getCtrl("Projectile/ProjectileController")
		local movPkt = GameBridge:GetNetwork("MovementPacket", false, 0.25)

		local wantCooldown = cfg.FastCast or cfg.NoCDMobility
		local wantState = cfg.FastCast
		local wantMove = cfg.AntiSlowdown
		local wantQte = cfg.AutoQTE

		if type(cc) == "table" then
			applyHook("Cooldown.Check", cc, "Check", function(origFn)
				return function(selfObj, name, ...)
					if not rt.destroyed and cfg.NoCDMobility and isMobilityCooldownKey(name) then
						return false
					end
					if not rt.destroyed and cfg.FastCast and type(selfObj) == "table" and type(selfObj.ClientCooldowns) == "table" and type(name) == "string" and name ~= "CursedEnergy" then
						local th = selfObj.ClientCooldowns[name]
						if th ~= nil then
							if type(th) == "thread" then
								pcall(task.cancel, th)
							end
							selfObj.ClientCooldowns[name] = nil
						end
					end
					return origFn(selfObj, name, ...)
				end
			end, wantCooldown)

			applyHook("Cooldown.CheckCharges", cc, "CheckCharges", function(origFn)
				return function(selfObj, name, count, ...)
					if not rt.destroyed and cfg.NoCDMobility and isMobilityCooldownKey(name) then
						return false, tostring(name) .. "1"
					end
					return origFn(selfObj, name, count, ...)
				end
			end, wantCooldown)

			applyHook("Cooldown.AddClientCD", cc, "AddClientCD", function(origFn)
				return function(selfObj, name, dur, ...)
					if not rt.destroyed and name ~= "CursedEnergy" then
						if cfg.NoCDMobility and isMobilityCooldownKey(name) then
							return
						end
						if cfg.FastCast then
							return
						end
					end
					return origFn(selfObj, name, dur, ...)
				end
			end, wantCooldown)

			applyHook("Cooldown.Add", cc, "Add", function(origFn)
				return function(selfObj, name, endTime, ...)
					if not rt.destroyed and cfg.NoCDMobility and isMobilityCooldownKey(name) then
						return
					end
					return origFn(selfObj, name, endTime, ...)
				end
			end, cfg.NoCDMobility)
		end

		if type(movPkt) == "table" and type(movPkt.AirDashCD) == "table" then
			applyHook("MovementPacket.AirDashCD.send", movPkt.AirDashCD, "send", function(origFn)
				return function(...)
					if not rt.destroyed and cfg.NoCDMobility then
						return
					end
					return origFn(...)
				end
			end, cfg.NoCDMobility)
		end

		if type(sc) == "table" then
			local castCode = resolveStateCode("Cast", "cst")
			applyHook("State.AddClientState", sc, "AddClientState", function(origFn)
				return function(selfObj, stateName, intensity, ...)
					if not rt.destroyed and cfg.FastCast and (stateName == castCode or stateName == "cst") then
						return
					end
					return origFn(selfObj, stateName, intensity, ...)
				end
			end, wantState)

			applyHook("State.IsStateBlocked", sc, "IsStateBlocked", function(origFn)
				return function(selfObj, stateName, ignoreState, ...)
					if not rt.destroyed and cfg.FastCast and (stateName == castCode or stateName == "cst") and ignoreState == nil then
						local hasServerCast = (type(selfObj) == "table" and type(selfObj.States) == "table" and selfObj.States[castCode] ~= nil)
						if not hasServerCast then
							return origFn(selfObj, stateName, castCode, ...)
						end
					end
					return origFn(selfObj, stateName, ignoreState, ...)
				end
			end, wantState)
		end

		if type(chCtrl) == "table" then
			local sprintCode = resolveStateCode("Sprint", "run")
			local deadCode = resolveStateCode("Dead", "dead")
			applyHook("Character.SetWalkspeed", chCtrl, "SetWalkspeed", function(origFn)
				return function(selfObj, spd, ...)
					if not rt.destroyed and cfg.AntiSlowdown then
						local char = (type(selfObj) == "table" and selfObj.Character) or (LocalPlayer and LocalPlayer.Character)
						local hum = (type(selfObj) == "table" and selfObj.Humanoid) or (char and char:FindFirstChildOfClass("Humanoid"))
						local alive = not hum or hum.Health > 0
						local deadState = false
						if type(sc) == "table" and type(sc.GetState) == "function" then
							local okD, dVal = pcall(sc.GetState, sc, deadCode)
							if okD and dVal ~= nil then
								deadState = true
							end
						end
						if alive and not deadState and not isCutsceneOrAnchored(char) then
							local sprinting = false
							if type(sc) == "table" and type(sc.GetState) == "function" then
								local okSp, spVal = pcall(sc.GetState, sc, sprintCode)
								if okSp and spVal ~= nil then
									sprinting = true
								end
							end
							local floorSpd = sprinting and 21 or 16
							local numSpd = tonumber(spd) or 0
							if numSpd < floorSpd then
								spd = floorSpd
							end
						end
					end
					return origFn(selfObj, spd, ...)
				end
			end, wantMove)

			applyHook("Character.EnableJump", chCtrl, "EnableJump", function(origFn)
				return function(selfObj, en, ...)
					if not rt.destroyed and cfg.AntiSlowdown then
						local char = (type(selfObj) == "table" and selfObj.Character) or (LocalPlayer and LocalPlayer.Character)
						local hum = (type(selfObj) == "table" and selfObj.Humanoid) or (char and char:FindFirstChildOfClass("Humanoid"))
						local alive = not hum or hum.Health > 0
						local deadState = false
						if type(sc) == "table" and type(sc.GetState) == "function" then
							local okD, dVal = pcall(sc.GetState, sc, deadCode)
							if okD and dVal ~= nil then
								deadState = true
							end
						end
						if alive and not deadState and not isCutsceneOrAnchored(char) then
							ensureNoJumpFatigue(char)
							return origFn(selfObj, true, ...)
						end
					end
					return origFn(selfObj, en, ...)
				end
			end, wantMove)
		end

		if type(fxMod) == "table" then
			applyHook("Effects.CastEffect", fxMod, "CastEffect", function(origFn)
				return function(effectType, effectName, target, props, ...)
					return handleCastEffectQte(origFn, effectType, effectName, target, props)
				end
			end, wantQte)
		end

		local wantAim = (not rt.destroyed) and (cfg.AutoAim == true)
		local function getAim()
			if rt.destroyed or not cfg.AutoAim or not aimTargetProvider then
				return nil, nil
			end
			local ok, active, mdl, aimP = pcall(aimTargetProvider)
			if ok and active == true and mdl and aimP and aimP.Parent then
				return mdl, aimP
			end
			return nil, nil
		end
		local function getMyRootPos(): Vector3?
			local ch = LocalPlayer and LocalPlayer.Character
			local hrp = ch and (ch.PrimaryPart or ch:FindFirstChild("HumanoidRootPart"))
			return (hrp and hrp:IsA("BasePart")) and hrp.Position or nil
		end

		if type(projCtrl) == "table" then
			applyHook("Projectile.RequestProjectile", projCtrl, "RequestProjectile", function(origFn)
				return function(selfObj, projName, origin, dir, dmgSrc, clientData, ...)
					if not rt.destroyed and cfg.AutoQTE and projName == "WorldSlashMahoraga" then
						projName = "WorldSlashMahoragaPerfect"
					end
					if not rt.destroyed and cfg.AutoAim and typeof(origin) == "Vector3" then
						local _, aimP = getAim()
						if aimP then
							local d = aimP.Position - origin
							if d.Magnitude > 0.05 then
								dir = d.Unit
							end
						end
					end
					return origFn(selfObj, projName, origin, dir, dmgSrc, clientData, ...)
				end
			end, wantQte or wantAim)
		end

		local rsShared = ReplicatedStorage:FindFirstChild("Shared")
		local tuFolder = rsShared and rsShared:FindFirstChild("Utility")
		local tuInst = tuFolder and tuFolder:FindFirstChild("TargetUtility")
		local tuMod = (tuInst and tuInst:IsA("ModuleScript")) and (GameBridge:GetCachedModule(tuInst) or GameBridge:SafeRequireTimed(tuInst, 0.25)) or nil
		if type(tuMod) == "table" then
			applyHook("TargetUtility.GetMouseAimPoint", tuMod, "GetMouseAimPoint", function(origFn)
				return function(...)
					local _, aimP = getAim()
					if aimP then
						return aimP.Position
					end
					return origFn(...)
				end
			end, wantAim)
			applyHook("TargetUtility.CameraBasedHitPosition", tuMod, "CameraBasedHitPosition", function(origFn)
				return function(dist, includeChars, ...)
					local _, aimP = getAim()
					if aimP then
						return aimP.Position, nil
					end
					return origFn(dist, includeChars, ...)
				end
			end, wantAim)
			applyHook("TargetUtility.MousePos", tuMod, "MousePos", function(origFn)
				return function(range, ...)
					local _, aimP = getAim()
					local myP = aimP and getMyRootPos() or nil
					if aimP and myP then
						local p = aimP.Position
						local r = tonumber(range) or 999
						local d = p - myP
						return (d.Magnitude <= r) and p or (myP + d.Unit * r)
					end
					return origFn(range, ...)
				end
			end, wantAim)
			applyHook("TargetUtility.GetGroundedMousePosition", tuMod, "GetGroundedMousePosition", function(origFn)
				return function(range, originPos, ...)
					local _, aimP = getAim()
					local origin = originPos or (aimP and getMyRootPos() or nil)
					if aimP and origin then
						local r = tonumber(range) or 999
						local tPos = aimP.Position
						local flat = Vector3.new(tPos.X, origin.Y, tPos.Z)
						if (flat - origin).Magnitude > r and (flat - origin).Magnitude > 0.001 then
							flat = origin + (flat - origin).Unit * r
						end
						local mapFolder = Workspace:FindFirstChild("Map")
						if mapFolder then
							local rp = RaycastParams.new()
							rp.FilterType = Enum.RaycastFilterType.Include
							rp.FilterDescendantsInstances = { mapFolder }
							rp.RespectCanCollide = true
							local clampedY = math.clamp(tPos.Y, origin.Y - r, origin.Y + r)
							local hit = Workspace:Raycast(Vector3.new(flat.X, clampedY + 2, flat.Z), Vector3.new(0, -r * 2, 0), rp)
							if hit then
								return hit.Position
							end
						end
						return flat
					end
					return origFn(range, originPos, ...)
				end
			end, wantAim)
			applyHook("TargetUtility.GetOmniDirectionalMousePosition", tuMod, "GetOmniDirectionalMousePosition", function(origFn)
				return function(range, originPos, ...)
					local _, aimP = getAim()
					local origin = originPos or (aimP and getMyRootPos() or nil)
					if aimP and origin then
						local p = aimP.Position
						local r = tonumber(range) or 999
						local d = p - origin
						return (d.Magnitude <= r) and p or (origin + d.Unit * r)
					end
					return origFn(range, originPos, ...)
				end
			end, wantAim)
			applyHook("TargetUtility.GetTargetInMouseDirection", tuMod, "GetTargetInMouseDirection", function(origFn)
				return function(range, width, height, ...)
					local mdl, aimP = getAim()
					local myP = (mdl and aimP) and getMyRootPos() or nil
					if mdl and aimP and myP then
						if (aimP.Position - myP).Magnitude <= ((tonumber(range) or 999) + 12) then
							return mdl
						end
					end
					return origFn(range, width, height, ...)
				end
			end, wantAim)
			applyHook("TargetUtility.GetMouseDirection", tuMod, "GetMouseDirection", function(origFn)
				return function(plr, ...)
					local _, aimP = getAim()
					if aimP and plr and plr.Character then
						local hrp = plr.Character:FindFirstChild("HumanoidRootPart") or plr.Character.PrimaryPart
						if hrp and hrp:IsA("BasePart") then
							local d = aimP.Position - hrp.Position
							if d.Magnitude > 0.01 then
								return d.Unit
							end
						end
					end
					return origFn(plr, ...)
				end
			end, wantAim)
		end

		local rsClient = ReplicatedStorage:FindFirstChild("Client")
		local clUtil = rsClient and rsClient:FindFirstChild("Utility")
		local suInst = clUtil and clUtil:FindFirstChild("SkillsUtility")
		local suMod = (suInst and suInst:IsA("ModuleScript")) and (GameBridge:GetCachedModule(suInst) or GameBridge:SafeRequireTimed(suInst, 0.25)) or nil
		if type(suMod) == "table" then
			applyHook("SkillsUtility.CharacterFaceMouse", suMod, "CharacterFaceMouse", function(origFn)
				return function(charModel, alignObj, forceCam, ...)
					local cleanup = origFn(charModel, alignObj, forceCam, ...)
					if alignObj and typeof(alignObj) == "Instance" then
						rt.rpsIdx += 1
						local bindName = "ZeroSnowFaceTarget_" .. tostring(rt.rpsIdx)
						local activeBind = true
						faceBinds[bindName] = true
						pcall(function()
							RunService:BindToRenderStep(bindName, Enum.RenderPriority.Camera.Value + 2, function()
								if not activeBind or rt.destroyed or not cfg.AutoAim or not alignObj or not alignObj.Parent or not charModel or not charModel.Parent then
									activeBind = false
									faceBinds[bindName] = nil
									pcall(RunService.UnbindFromRenderStep, RunService, bindName)
									return
								end
								local _, aimP = getAim()
								if aimP then
									local okP, pivot = pcall(charModel.GetPivot, charModel)
									if okP and typeof(pivot) == "CFrame" then
										local rootPos = pivot.Position
										if (aimP.Position - rootPos).Magnitude > 0.1 then
											pcall(function()
												alignObj.CFrame = CFrame.new(rootPos, aimP.Position)
											end)
										end
									end
								end
							end)
						end)
						return function(...)
							activeBind = false
							faceBinds[bindName] = nil
							pcall(RunService.UnbindFromRenderStep, RunService, bindName)
							if type(cleanup) == "function" then
								return cleanup(...)
							end
						end
					end
					return cleanup
				end
			end, wantAim)
		end

		local clFeat = rsClient and rsClient:FindFirstChild("Features")
		local abFeat = clFeat and clFeat:FindFirstChild("Ability")
		local abList = abFeat and abFeat:FindFirstChild("Abilities")
		local fbFolder = abList and abList:FindFirstChild("FingerBearer")
		local sfAimInst = fbFolder and fbFolder:FindFirstChild("SwallowedFingerAim")
		local sfAimMod = (sfAimInst and sfAimInst:IsA("ModuleScript")) and (GameBridge:GetCachedModule(sfAimInst) or GameBridge:SafeRequireTimed(sfAimInst, 0.25)) or nil
		if type(sfAimMod) == "table" then
			applyHook("SwallowedFingerAim.Look", sfAimMod, "Look", function(origFn)
				return function(rootPart, ...)
					local _, aimP = getAim()
					if aimP and typeof(rootPart) == "Instance" and rootPart:IsA("BasePart") then
						local d = aimP.Position - rootPart.Position
						local flat = Vector3.new(d.X, 0, d.Z)
						if flat.Magnitude > 0.25 then
							return flat.Unit
						end
					end
					return origFn(rootPart, ...)
				end
			end, wantAim)
		end

		local capriFolder = abList and abList:FindFirstChild("Capri")
		local capriInst = capriFolder and capriFolder:FindFirstChild("CapriAim")
		local capriMod = (capriInst and capriInst:IsA("ModuleScript")) and (GameBridge:GetCachedModule(capriInst) or GameBridge:SafeRequireTimed(capriInst, 0.25)) or nil
		if type(capriMod) == "table" then
			applyHook("CapriAim.Pick", capriMod, "Pick", function(origFn)
				return function(range, width, height, ...)
					local mdl, aimP = getAim()
					local myP = (mdl and aimP) and getMyRootPos() or nil
					if mdl and aimP and myP and (aimP.Position - myP).Magnitude <= ((tonumber(range) or 999) + 12) then
						return mdl
					end
					return origFn(range, width, height, ...)
				end
			end, wantAim)
		end

		local esoFolder = abList and abList:FindFirstChild("Eso")
		local esoInst = esoFolder and esoFolder:FindFirstChild("EsoAim")
		local esoMod = (esoInst and esoInst:IsA("ModuleScript")) and (GameBridge:GetCachedModule(esoInst) or GameBridge:SafeRequireTimed(esoInst, 0.25)) or nil
		if type(esoMod) == "table" then
			applyHook("EsoAim.UsesMouse", esoMod, "UsesMouse", function(origFn)
				return function(...)
					local _, aimP = getAim()
					if aimP then
						return true
					end
					return origFn(...)
				end
			end, wantAim)
		end

		local abCtrl = getCtrl("Ability/AbilityController")
		if type(abCtrl) == "table" and type(abCtrl.Bridge) == "table" and not isFrozenTable(abCtrl.Bridge) and type(abCtrl.Bridge.Fire) == "function" then
			applyHook("AbilityController.Bridge.Fire", abCtrl.Bridge, "Fire", function(origFn)
				return function(selfObj, payload, ...)
					if not rt.destroyed and cfg.AutoAim and type(payload) == "table" and (payload.Type == "Begin" or payload.Type == "Release") and type(payload.Data) == "table" then
						local mdl, aimP = getAim()
						local myP = aimP and getMyRootPos() or nil
						if aimP and myP then
							local delta = aimP.Position - myP
							if delta.Magnitude > 0.05 then
								local dir3D = delta.Unit
								local d = payload.Data
								if typeof(d.CameraLook) == "Vector3" then d.CameraLook = dir3D end
								if typeof(d.Facing) == "Vector3" then d.Facing = dir3D end
								if typeof(d.Aim) == "Vector3" then d.Aim = dir3D end
								if typeof(d.Direction) == "Vector3" then d.Direction = dir3D end
								if payload.Name == "Dismantle" and d.Target == nil and mdl then d.Target = mdl end
							end
						end
					end
					return origFn(selfObj, payload, ...)
				end
			end, wantAim)
		end

		if wantCooldown then
			purgeActiveClientCooldowns()
		end
		if wantMove then
			local char = LocalPlayer and LocalPlayer.Character
			if char then
				ensureNoJumpFatigue(char)
			end
		else
			restoreAllJumpFatigue()
		end
		if not wantQte then
			cancelAllQteTasks()
		end
		syncEvasiveConnections()
		rt.inited = true
	end

	local function restoreAllHooks()
		for slotKey, rec in pairs(originals) do
			if type(rec.tbl) == "table" and not isFrozenTable(rec.tbl) then
				if rec.tbl[rec.field] ~= rec.fn then
					pcall(function()
						rec.tbl[rec.field] = rec.fn
					end)
				end
			end
			installed[slotKey] = false
		end
		restoreAllJumpFatigue()
		cancelAllQteTasks()
		for bindName in pairs(faceBinds) do
			faceBinds[bindName] = nil
			pcall(RunService.UnbindFromRenderStep, RunService, bindName)
		end
	end

	local function bindCharListener()
		if LocalPlayer and not rt.charConn and not rt.destroyed then
			rt.charConn = LocalPlayer.CharacterAdded:Connect(function(char)
				if rt.destroyed then
					return
				end
				if cfg.AntiSlowdown then
					task.defer(function()
						if not rt.destroyed and cfg.AntiSlowdown and char then
							ensureNoJumpFatigue(char)
						end
					end)
				end
			end)
		end
	end

	function Assist:Init()
		if rt.destroyed or GameBridge:IsUiBuildMode() then
			return
		end
		bindCharListener()
		syncAllHooks()
	end

	function Assist:EnsureHooks()
		self:Init()
	end

	function Assist:RestoreAllHooks()
		restoreAllHooks()
	end

	function Assist:SetFastCast(b: boolean)
		cfg.FastCast = (b == true)
		if not rt.destroyed then
			bindCharListener()
			syncAllHooks()
		end
	end

	function Assist:SetNoCDMobility(b: boolean)
		cfg.NoCDMobility = (b == true)
		if not rt.destroyed then
			bindCharListener()
			syncAllHooks()
		end
	end

	function Assist:SetAntiSlowdown(b: boolean)
		cfg.AntiSlowdown = (b == true)
		if not rt.destroyed then
			bindCharListener()
			syncAllHooks()
			if not cfg.AntiSlowdown then
				local chCtrl = getCtrl("Character/CharacterController")
				local _, _, hum = GameBridge:GetCharacterParts()
				if hum and hum.Health > 0 and type(chCtrl) == "table" then
					if type(chCtrl.BaseJumpHeight) == "number" then
						pcall(function()
							hum.JumpHeight = chCtrl.BaseJumpHeight
						end)
					end
					if type(chCtrl.EnableJump) == "function" then
						pcall(chCtrl.EnableJump, chCtrl, true)
					end
				end
			end
		end
	end

	function Assist:SetAutoEvasive(b: boolean)
		cfg.AutoEvasive = (b == true)
		if not rt.destroyed then
			bindCharListener()
			syncAllHooks()
			if cfg.AutoEvasive then
				tryAutoEvasive(os.clock())
			end
		end
	end

	local bossVis = (function()
		local visEnabled = false
		local visDestroyed = false
		local savedHideProps: { [Instance]: { kind: string, LTM: number?, CanCollide: boolean?, Transparency: number?, Enabled: boolean? } } = {}
		local trackedBosses: { [Model]: boolean } = {}
		local modelSaved: { [Model]: { [Instance]: boolean } } = {}
		local modelConns: { [Model]: { RBXScriptConnection } } = {}
		local hideConns: { RBXScriptConnection } = {}

		local BV = {}

		local function isBossModel(m: Instance): boolean
			if not m or not m:IsA("Model") then
				return false
			end
			if LocalPlayer and m == LocalPlayer.Character then
				return false
			end
			if Players:GetPlayerFromCharacter(m) ~= nil then
				return false
			end
			if m:GetAttribute("NPCBossTitle") ~= nil
				or m:GetAttribute("NPCBossBars") ~= nil
				or m:GetAttribute("NPCBossGroupBars") ~= nil
				or m:GetAttribute("WeeklyGojoInfinity") ~= nil
			then
				return true
			end
			local lowName = string.lower(m.Name)
			if string.find(lowName, "weekly", 1, true) ~= nil
				or string.find(lowName, "gojo", 1, true) ~= nil
				or string.find(lowName, "sukuna", 1, true) ~= nil
				or string.find(lowName, "dabura", 1, true) ~= nil
				or string.find(lowName, "eso", 1, true) ~= nil
				or string.find(lowName, "kechizu", 1, true) ~= nil
				or string.find(lowName, "fingerbearer", 1, true) ~= nil
			then
				return true
			end
			local hum = m:FindFirstChildOfClass("Humanoid")
			if hum and hum.MaxHealth >= 1200 then
				return true
			end
			return false
		end

		local function restoreSavedInstance(inst: Instance, rec: any)
			if not inst or not rec then
				return
			end
			pcall(function()
				if not inst.Parent then
					return
				end
				if rec.kind == "BasePart" and inst:IsA("BasePart") then
					if rec.LTM ~= nil then
						inst.LocalTransparencyModifier = rec.LTM
					end
					if rec.CanCollide ~= nil then
						inst.CanCollide = rec.CanCollide
					end
				elseif rec.kind == "Decal" and (inst:IsA("Decal") or inst:IsA("Texture")) then
					if rec.Transparency ~= nil then
						inst.Transparency = rec.Transparency
					end
				elseif rec.kind == "Enabled" then
					if rec.Enabled ~= nil then
						(inst :: any).Enabled = rec.Enabled
					end
				end
			end)
		end

		local function untrackBossModel(m: Model)
			local mConns = modelConns[m]
			modelConns[m] = nil
			if mConns then
				for _, conn in ipairs(mConns) do
					pcall(function()
						conn:Disconnect()
					end)
				end
			end
			local instSet = modelSaved[m]
			modelSaved[m] = nil
			trackedBosses[m] = nil
			if instSet then
				for inst in pairs(instSet) do
					local rec = savedHideProps[inst]
					savedHideProps[inst] = nil
					if rec then
						restoreSavedInstance(inst, rec)
					end
				end
			end
		end

		local function hideBossDescendant(m: Model, inst: Instance)
			if not visEnabled or visDestroyed or not m.Parent or not inst or not inst.Parent then
				return
			end
			local mSet = modelSaved[m]
			local mConns = modelConns[m]
			if not mSet or not mConns then
				return
			end
			if inst:IsA("BasePart") then
				if savedHideProps[inst] == nil then
					savedHideProps[inst] = {
						kind = "BasePart",
						LTM = inst.LocalTransparencyModifier,
						CanCollide = inst.CanCollide,
					}
				end
				mSet[inst] = true
				pcall(function()
					inst.LocalTransparencyModifier = 1
					inst.CanCollide = false
				end)
				table.insert(mConns, inst:GetPropertyChangedSignal("LocalTransparencyModifier"):Connect(function()
					if visEnabled and not visDestroyed and inst.Parent and inst.LocalTransparencyModifier ~= 1 then
						inst.LocalTransparencyModifier = 1
					end
				end))
				table.insert(mConns, inst:GetPropertyChangedSignal("CanCollide"):Connect(function()
					if visEnabled and not visDestroyed and inst.Parent and inst.CanCollide ~= false then
						inst.CanCollide = false
					end
				end))
			elseif inst:IsA("Decal") or inst:IsA("Texture") then
				if savedHideProps[inst] == nil then
					savedHideProps[inst] = {
						kind = "Decal",
						Transparency = inst.Transparency,
					}
				end
				mSet[inst] = true
				pcall(function()
					inst.Transparency = 1
				end)
				table.insert(mConns, inst:GetPropertyChangedSignal("Transparency"):Connect(function()
					if visEnabled and not visDestroyed and inst.Parent and inst.Transparency ~= 1 then
						inst.Transparency = 1
					end
				end))
			elseif inst:IsA("ParticleEmitter")
				or inst:IsA("Beam")
				or inst:IsA("Trail")
				or inst:IsA("Highlight")
				or inst:IsA("BillboardGui")
				or inst:IsA("SurfaceGui")
				or inst:IsA("Light")
			then
				if savedHideProps[inst] == nil then
					savedHideProps[inst] = {
						kind = "Enabled",
						Enabled = (inst :: any).Enabled,
					}
				end
				mSet[inst] = true
				pcall(function()
					(inst :: any).Enabled = false
				end)
				table.insert(mConns, inst:GetPropertyChangedSignal("Enabled"):Connect(function()
					if visEnabled and not visDestroyed and inst.Parent and (inst :: any).Enabled ~= false then
						(inst :: any).Enabled = false
					end
				end))
			end
		end

		local function tryTrackBossModel(inst: Instance)
			if not visEnabled or visDestroyed or not isBossModel(inst) then
				return
			end
			local m = inst :: Model
			if trackedBosses[m] then
				return
			end
			local living = Workspace:FindFirstChild("Living")
			if not living or m.Parent ~= living then
				return
			end
			trackedBosses[m] = true
			modelSaved[m] = {}
			modelConns[m] = {}
			for _, desc in ipairs(m:GetDescendants()) do
				hideBossDescendant(m, desc)
			end
			table.insert(modelConns[m], m.DescendantAdded:Connect(function(desc)
				if visEnabled and not visDestroyed then
					hideBossDescendant(m, desc)
				end
			end))
			table.insert(modelConns[m], m.AncestryChanged:Connect(function(_, newParent)
				local curLiving = Workspace:FindFirstChild("Living")
				if not newParent or newParent ~= curLiving or not m:IsDescendantOf(Workspace) then
					untrackBossModel(m)
				end
			end))
		end

		local function bindLivingWatcher(living: Instance)
			for _, ch in ipairs(living:GetChildren()) do
				tryTrackBossModel(ch)
			end
			table.insert(hideConns, living.ChildAdded:Connect(function(ch)
				if not visEnabled or visDestroyed then
					return
				end
				tryTrackBossModel(ch)
				if ch:IsA("Model") and not trackedBosses[ch] then
					task.delay(0.25, function()
						if visEnabled and not visDestroyed and ch.Parent == living then
							tryTrackBossModel(ch)
						end
					end)
				end
			end))
		end

		local function clearGlobalConns()
			for _, conn in ipairs(hideConns) do
				pcall(function()
					conn:Disconnect()
				end)
			end
			table.clear(hideConns)
		end

		function BV:SetEnabled(on: boolean)
			local nextOn = (on == true) and (not visDestroyed)
			if visEnabled == nextOn and nextOn == false then
				return
			end
			visEnabled = nextOn
			clearGlobalConns()
			if visEnabled then
				local living = Workspace:FindFirstChild("Living")
				if living then
					bindLivingWatcher(living)
				end
				table.insert(hideConns, Workspace.ChildAdded:Connect(function(ch)
					if visEnabled and not visDestroyed and ch.Name == "Living" then
						bindLivingWatcher(ch)
					end
				end))
			else
				local toRestore: { Model } = {}
				for m in pairs(trackedBosses) do
					table.insert(toRestore, m)
				end
				for _, m in ipairs(toRestore) do
					untrackBossModel(m)
				end
				for inst, rec in pairs(savedHideProps) do
					savedHideProps[inst] = nil
					restoreSavedInstance(inst, rec)
				end
			end
		end

		function BV:IsEnabled(): boolean
			return visEnabled
		end

		function BV:GetStatus(): { [string]: any }
			local trackedCount = 0
			for _ in pairs(trackedBosses) do
				trackedCount += 1
			end
			return {
				enabled = visEnabled,
				trackedCount = trackedCount,
				globalConns = #hideConns,
			}
		end

		function BV:Destroy()
			visDestroyed = true
			self:SetEnabled(false)
		end

		return BV
	end)()

	function Assist:SetAutoQTE(b: boolean)
		cfg.AutoQTE = (b == true)
		if not rt.destroyed then
			bindCharListener()
			syncAllHooks()
		end
	end

	function Assist:SetAimTargetProvider(fn: (() -> (boolean, Model?, BasePart?))?)
		aimTargetProvider = fn
	end

	function Assist:SetAutoAimEnabled(b: boolean)
		cfg.AutoAim = (b == true)
		if not rt.destroyed then
			syncAllHooks()
		end
	end

	function Assist:SetHideBossVisuals(b: boolean)
		if rt.destroyed then
			bossVis:SetEnabled(false)
			return
		end
		bossVis:SetEnabled(b == true)
	end

	function Assist:GetConfig(): { [string]: boolean }
		return {
			FastCast = cfg.FastCast,
			NoCDMobility = cfg.NoCDMobility,
			AntiSlowdown = cfg.AntiSlowdown,
			AutoEvasive = cfg.AutoEvasive,
			AutoQTE = cfg.AutoQTE,
			HideBossVisuals = bossVis:IsEnabled(),
		}
	end

	function Assist:GetHookStatus(): { [string]: any }
		local instCopy: { [string]: boolean } = {}
		for k, v in pairs(installed) do
			instCopy[k] = v
		end
		local origCopy: { [string]: boolean } = {}
		for k in pairs(originals) do
			origCopy[k] = true
		end
		return {
			inited = rt.inited,
			destroyed = rt.destroyed,
			installed = instCopy,
			originals = origCopy,
			cfg = self:GetConfig(),
			bossVis = bossVis:GetStatus(),
		}
	end

	function Assist:GetSummaryText(): string
		local active: { string } = {}
		if cfg.FastCast then table.insert(active, "FastCast") end
		if cfg.NoCDMobility then table.insert(active, "NoCDMob") end
		if cfg.AntiSlowdown then table.insert(active, "AntiSlow") end
		if cfg.AutoEvasive then table.insert(active, "AutoEvasive") end
		if cfg.AutoQTE then table.insert(active, "AutoQTE") end
		if bossVis:IsEnabled() then table.insert(active, "HideBoss") end
		if #active == 0 then
			return "None"
		end
		return table.concat(active, ", ")
	end

	Assist._bossVis = bossVis

	Assist._hooks = {
		originals = originals,
		wrappers = wrappers,
		installed = installed,
		origJumpFatigue = origJumpFatigue,
	}

	function Assist:Destroy()
		rt.destroyed = true
		cfg.FastCast = false
		cfg.NoCDMobility = false
		cfg.AntiSlowdown = false
		cfg.AutoEvasive = false
		cfg.AutoQTE = false
		cfg.AutoAim = false
		aimTargetProvider = nil
		bossVis:Destroy()
		syncEvasiveConnections()
		if rt.charConn then
			rt.charConn:Disconnect()
			rt.charConn = nil
		end
		restoreAllHooks()
	end

	return Assist
end)()

CombatAssist:SetAimTargetProvider(function()
	return PVECombat:GetAutoAimTarget()
end)
PVECombat:SetAutoFarmChangedCallback(function(on: boolean)
	CombatAssist:SetAutoAimEnabled(on)
end)

-- === MAIN CONTROLLER (ZeroSnowPVE) ===

local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")
local okVu, VirtualUser = pcall(function()
	return game:GetService("VirtualUser")
end)
if not okVu then
	VirtualUser = nil :: any
end

local STATE_CACHE_KEY = "__ZeroSnowPVE_StateCache"
local SETTINGS_PATH = WINDUI_FOLDER .. "/settings.json"

local function resolveExecGlobal(name: string): any
	local okEnv, genv = pcall(function()
		return getgenv and getgenv()
	end)
	if okEnv and type(genv) == "table" and genv[name] ~= nil then
		return genv[name]
	end
	local okF, fenv = pcall(function()
		return getfenv and getfenv(0)
	end)
	if okF and type(fenv) == "table" and fenv[name] ~= nil then
		return fenv[name]
	end
	return rawget(_G, name)
end

local function getDefaultFeatureStates()
	return {
		AutoFarm = false,
		AutoReplay = false,
		AutoCard = false,
		AutoRevive = false,
		AntiAFK = true,
		Theme = "Dark",
		Transparent = true,
		ToggleKey = "RightShift",
	}
end

local function syncRamSettingsCache(state: { [string]: any })
	local okEnv, genv = pcall(function()
		return getgenv and getgenv()
	end)
	if okEnv and type(genv) == "table" then
		genv[STATE_CACHE_KEY] = state
	end
	rawset(_G, STATE_CACHE_KEY, state)
end

local function loadSettings()
	local defaults = getDefaultFeatureStates()
	local state = table.clone(defaults)

	local isfileFn = resolveExecGlobal("isfile")
	local readfileFn = resolveExecGlobal("readfile")
	local loadedFromDisk = false
	if type(isfileFn) == "function" and type(readfileFn) == "function" then
		local okE, exists = pcall(isfileFn, SETTINGS_PATH)
		if okE and exists then
			local okR, raw = pcall(readfileFn, SETTINGS_PATH)
			if okR and type(raw) == "string" and #raw > 1 then
				local okJ, decoded = pcall(HttpService.JSONDecode, HttpService, raw)
				if okJ and type(decoded) == "table" then
					loadedFromDisk = true
					if decoded.AutoReplay == nil and type(decoded.AutoPlay) == "boolean" then
						decoded.AutoReplay = decoded.AutoPlay
					end
					if decoded.AutoCard == nil and type(decoded.AutoPickAugment) == "boolean" then
						decoded.AutoCard = decoded.AutoPickAugment
					end
					for k, defaultVal in pairs(defaults) do
						if type(decoded[k]) == type(defaultVal) then
							state[k] = decoded[k]
						end
					end
				end
			end
		end
	end

	if not loadedFromDisk then
		local cached = resolveExecGlobal(STATE_CACHE_KEY)
		if type(cached) == "table" then
			if cached.AutoReplay == nil and type(cached.AutoPlay) == "boolean" then
				cached.AutoReplay = cached.AutoPlay
			end
			for k, defaultVal in pairs(defaults) do
				if type(cached[k]) == type(defaultVal) then
					state[k] = cached[k]
				end
			end
		end
	end

	syncRamSettingsCache(state)
	return state
end

local featureStates = loadSettings()

local function saveSettings()
	syncRamSettingsCache(featureStates)
	local writefileFn = resolveExecGlobal("writefile")
	if type(writefileFn) ~= "function" then
		return
	end
	local isfolderFn = resolveExecGlobal("isfolder")
	local makefolderFn = resolveExecGlobal("makefolder")
	pcall(function()
		if type(isfolderFn) == "function" and type(makefolderFn) == "function" then
			if not isfolderFn(WINDUI_FOLDER) then
				makefolderFn(WINDUI_FOLDER)
			end
		elseif type(makefolderFn) == "function" then
			pcall(makefolderFn, WINDUI_FOLDER)
		end
		writefileFn(SETTINGS_PATH, HttpService:JSONEncode(featureStates))
	end)
end

local monitorActive = true
local _unloading = false
local statusPara: any = nil

local function applyAutoFarmBundle(on: boolean)
	local enabled = (on == true)
	PVECombat:SetAutoFarm(enabled)
	PVECombat:SetAutoAwaken(enabled)
	PVECombat:SetCCLockMode(enabled)
	PVECombat:SetPhaseBlinkMode(enabled)

	CombatAssist:SetFastCast(enabled)
	CombatAssist:SetNoCDMobility(enabled)
	CombatAssist:SetAntiSlowdown(enabled)
	CombatAssist:SetAutoEvasive(enabled)
	CombatAssist:SetAutoQTE(enabled)
	CombatAssist:SetHideBossVisuals(false)

	PVERun:SetAutoIntroSkip(enabled)
end

local function applyFeatureStatesToModules()
	applyAutoFarmBundle(featureStates.AutoFarm)
	PVERun:SetAutoReplay(featureStates.AutoReplay)
	PVERun:SetAutoPickAugment(featureStates.AutoCard)
	PVERun:SetAutoRevive(featureStates.AutoRevive)
end

local idledConn: RBXScriptConnection? = nil
if LocalPlayer and VirtualUser then
	idledConn = LocalPlayer.Idled:Connect(function()
		if monitorActive and featureStates.AntiAFK then
			pcall(function()
				VirtualUser:CaptureController()
				VirtualUser:ClickButton2(Vector2.new(0, 0))
			end)
		end
	end)
end

local WindUI = loadWindUI()
if RunService:IsStudio() and not resolveExecGlobal("gethui") and type(WindUI.SetParent) == "function" then
	local pgui = LocalPlayer:FindFirstChildOfClass("PlayerGui") or LocalPlayer:WaitForChild("PlayerGui", 3)
	if pgui then
		pcall(function()
			WindUI:SetParent(pgui)
		end)
	end
end

local isMobile = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
local hubLogoIcon = (CUSTOM_ICON_ID ~= "" and CUSTOM_ICON_ID) or "snowflake"
local initialToggleKey = (Enum.KeyCode :: any)[tostring(featureStates.ToggleKey)]
if typeof(initialToggleKey) ~= "EnumItem" then
	initialToggleKey = Enum.KeyCode.RightShift
end

local Window = WindUI:CreateWindow({
	Title = "ZeroSnowPVE",
	Icon = hubLogoIcon,
	IconSize = 26,
	IconThemed = false,
	Author = "WindUI",
	Folder = WINDUI_FOLDER,
	Size = isMobile and UDim2.fromOffset(500, 360) or UDim2.fromOffset(560, 420),
	MinSize = Vector2.new(400, 300),
	MaxSize = Vector2.new(860, 640),
	SideBarWidth = 155,
	Theme = featureStates.Theme,
	Transparent = featureStates.Transparent,
	Acrylic = false,
	Resizable = true,
	HideSearchBar = true,
	ScrollBarEnabled = true,
	ToggleKey = initialToggleKey,
})

Window:EditOpenButton({
	Title = "ZeroSnowPVE",
	Icon = hubLogoIcon,
	CornerRadius = UDim.new(0, 12),
	StrokeThickness = 2,
	OnlyMobile = false,
	Enabled = true,
	Draggable = true,
})

do
	local function applyLayer(gui: Instance?, order: number)
		if typeof(gui) == "Instance" and gui:IsA("ScreenGui") then
			pcall(function()
				gui.DisplayOrder = order
				gui.ResetOnSpawn = false
			end)
		end
	end
	applyLayer(WindUI.ScreenGui, 510)
	applyLayer(Window.UIElements and Window.UIElements.Main and Window.UIElements.Main:FindFirstAncestorOfClass("ScreenGui"), 510)
	applyLayer(Window.OpenButtonMain and Window.OpenButtonMain.Button and Window.OpenButtonMain.Button:FindFirstAncestorOfClass("ScreenGui"), 510)
	applyLayer(WindUI.DropdownGui, 512)
	applyLayer(WindUI.NotificationGui, 514)
	applyLayer(WindUI.TooltipGui, 515)
end

local function isWindowVisible(): boolean
	return Window ~= nil and not Window.Closed and not Window.Destroyed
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

PVECombat:SetNotifyCallback(notify)
PVERun:SetNotifyCallback(notify)

local function refreshStatusParagraph()
	if statusPara and type(statusPara.SetDesc) == "function" then
		pcall(function()
			statusPara:SetDesc(PVECombat:GetStatusText())
		end)
	end
end

local _isInitializingUi = true
GameBridge:SetUiBuildMode(true)

--====================================================
-- TAB 1: MAIN
--====================================================
do
	local tabMain = Window:Tab({ Title = "Main", Icon = "flame" })

	statusPara = tabMain:Paragraph({
		Title = "Status",
		Desc = PVECombat:GetStatusText(),
	})

	local secAuto = tabMain:Section({ Title = "Auto", Icon = "zap", Opened = true, Box = true })

	secAuto:Toggle({
		Title = "Auto Farm",
		Value = featureStates.AutoFarm,
		Callback = function(on: boolean)
			if _unloading or _isInitializingUi then return end
			featureStates.AutoFarm = (on == true)
			applyAutoFarmBundle(featureStates.AutoFarm)
			saveSettings()
			refreshStatusParagraph()
			notify("Auto Farm", featureStates.AutoFarm and "Enabled" or "Disabled", featureStates.AutoFarm and "circle-check" or "circle-x", 2)
		end,
	})

	secAuto:Toggle({
		Title = "Auto Replay",
		Value = featureStates.AutoReplay,
		Callback = function(on: boolean)
			if _unloading or _isInitializingUi then return end
			featureStates.AutoReplay = (on == true)
			PVERun:SetAutoReplay(featureStates.AutoReplay)
			saveSettings()
			refreshStatusParagraph()
		end,
	})

	secAuto:Toggle({
		Title = "Auto Card",
		Value = featureStates.AutoCard,
		Callback = function(on: boolean)
			if _unloading or _isInitializingUi then return end
			featureStates.AutoCard = (on == true)
			PVERun:SetAutoPickAugment(featureStates.AutoCard)
			saveSettings()
			refreshStatusParagraph()
		end,
	})

	secAuto:Toggle({
		Title = "Auto Revive",
		Value = featureStates.AutoRevive,
		Callback = function(on: boolean)
			if _unloading or _isInitializingUi then return end
			featureStates.AutoRevive = (on == true)
			PVERun:SetAutoRevive(featureStates.AutoRevive)
			saveSettings()
			refreshStatusParagraph()
		end,
	})
end

--====================================================
-- TAB 2: SETTINGS
--====================================================
do
	local tabSettings = Window:Tab({ Title = "Settings", Icon = "settings" })

	local secGen = tabSettings:Section({ Title = "General", Icon = "sliders-horizontal", Opened = true, Box = true })

	secGen:Toggle({
		Title = "Anti-AFK",
		Value = featureStates.AntiAFK,
		Callback = function(on: boolean)
			if _unloading or _isInitializingUi then return end
			featureStates.AntiAFK = (on == true)
			saveSettings()
			notify("Anti-AFK", featureStates.AntiAFK and "Enabled" or "Disabled", featureStates.AntiAFK and "circle-check" or "circle-x", 2)
		end,
	})

	local secUi = tabSettings:Section({ Title = "WindUI", Icon = "palette", Opened = true, Box = true })

	local themes = {}
	pcall(function()
		local m = WindUI:GetThemes()
		if type(m) == "table" then
			for k in pairs(m) do table.insert(themes, k) end
			table.sort(themes)
		end
	end)
	if #themes == 0 then themes = { "Dark" } end

	local savedTheme = tostring(featureStates.Theme or "Dark")
	local hasSavedTheme = false
	for _, t in ipairs(themes) do
		if t == savedTheme then
			hasSavedTheme = true
			break
		end
	end
	if not hasSavedTheme then
		savedTheme = themes[1]
		featureStates.Theme = savedTheme
	end
	pcall(function()
		if type(WindUI.SetTheme) == "function" then
			WindUI:SetTheme(savedTheme)
		end
	end)

	secUi:Dropdown({
		Title = "Theme",
		Values = themes,
		Value = savedTheme,
		Multi = false,
		AllowNone = false,
		Callback = function(sel: any)
			if _unloading or _isInitializingUi then return end
			local t = type(sel) == "table" and sel[1] or sel
			if type(t) == "string" and t ~= "" then
				featureStates.Theme = t
				pcall(function() WindUI:SetTheme(t) end)
				saveSettings()
			end
		end,
	})

	secUi:Toggle({
		Title = "Transparency",
		Value = featureStates.Transparent,
		Callback = function(on: boolean)
			if _unloading or _isInitializingUi then return end
			featureStates.Transparent = (on == true)
			if Window and type(Window.ToggleTransparency) == "function" then
				pcall(function() Window:ToggleTransparency(featureStates.Transparent) end)
			end
			saveSettings()
		end,
	})

	secUi:Keybind({
		Title = "Toggle Key",
		Value = tostring(featureStates.ToggleKey or "RightShift"),
		Callback = function(keyName: string)
			if _unloading or _isInitializingUi then return end
			local nameStr = tostring(keyName or "RightShift")
			local kc = (Enum.KeyCode :: any)[nameStr]
			if typeof(kc) == "EnumItem" and Window then
				featureStates.ToggleKey = nameStr
				Window.ToggleKey = kc
				saveSettings()
			end
		end,
	})
end

pcall(function()
	Window:SelectTab(1)
end)

GameBridge:SetUiBuildMode(false)
_isInitializingUi = false
pcall(applyFeatureStatesToModules)

--====================================================
-- ASYNC PRELOAD & HYDRATION
--====================================================
local function preloadAndHydrateAsync()
	if not monitorActive then
		return
	end
	GameBridge:SetUiBuildMode(false)

	pcall(function()
		local ReplicatedStorage = game:GetService("ReplicatedStorage")
		local pkgs = ReplicatedStorage:FindFirstChild("Packages") or ReplicatedStorage:WaitForChild("Packages", 1.0)
		local bnInst = pkgs and (pkgs:FindFirstChild("BridgeNet") or pkgs:WaitForChild("BridgeNet", 0.8))
		if bnInst then
			GameBridge:SafeRequireTimed(bnInst, 1.2)
		end
		GameBridge:InitPlayerDataSync()
	end)

	local netNames = { "PVERun", "Inputs", "StatePacket", "GeneralPacket", "SkillsPacket", "MovementPacket" }
	for _, netName in ipairs(netNames) do
		if not monitorActive then
			return
		end
		pcall(function()
			GameBridge:GetNetwork(netName, true, 1.2)
		end)
	end
	pcall(function() GameBridge:TryRequireControllerTimed("Agent/AgentController", false, 0.8) end)
	pcall(function() PVERun:BindListeners() end)
	pcall(function() PVECombat:BindListeners() end)
	pcall(function() CombatAssist:Init() end)
	pcall(applyFeatureStatesToModules)

	local sharedPaths = {
		"Modes",
		"NPC/Constants",
		"PVE/Augments",
		"PVE/AugmentGear",
		"PVE/AugmentIndex",
		"PVE/NPCDrops",
		"PVE/RunRules",
	}
	for _, relPath in ipairs(sharedPaths) do
		if not monitorActive then
			return
		end
		pcall(function()
			GameBridge:GetSharedData(relPath, true, 1.0)
		end)
	end

	if monitorActive then
		refreshStatusParagraph()
	end
end

task.spawn(preloadAndHydrateAsync)

--====================================================
-- LIFECYCLE & STATUS MONITOR (1.0s)
--====================================================
local function unloadAll()
	if _unloading then
		return
	end
	_unloading = true
	monitorActive = false
	if idledConn then
		idledConn:Disconnect()
		idledConn = nil
	end
	CombatAssist:Destroy()
	PVERun:Destroy()
	PVECombat:Destroy()
	GameBridge:Destroy()
	if Window and not Window.Destroyed and type(Window.Destroy) == "function" then
		pcall(function() Window:Destroy() end)
	end
	for _, key in ipairs({ "__ZeroSnowPVECleanup", "__WindUIHubCleanup", "__ZeroSnowHubCleanup", "ZeroSnowPVE" }) do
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

rawset(_G, "__ZeroSnowPVECleanup", unloadAll)
rawset(_G, "ZeroSnowPVE", {
	Window = Window,
	GameBridge = GameBridge,
	PVERun = PVERun,
	PVECombat = PVECombat,
	CombatAssist = CombatAssist,
	Unload = unloadAll,
})

task.spawn(function()
	while monitorActive do
		task.wait(1.0)
		if not monitorActive then
			break
		end
		if monitorActive and isWindowVisible() then
			local okMb, isDown = pcall(UserInputService.IsMouseButtonPressed, UserInputService, Enum.UserInputType.MouseButton1)
			if not (okMb and isDown) then
				refreshStatusParagraph()
			end
		end
	end
end)

notify("ZeroSnowPVE", "WindUI Loaded", "sparkles", 2.5)
