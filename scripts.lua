--[[
	ZeroSnowHub — Jujutsu Beatdown (LocalScript)
	Client controller for StarterPlayer.StarterPlayerScripts and PC/Mobile Executors (single-file bundle).
	UI Framework: WindUI v1.6.66 (ZeroSnow Crystal Obsidian Theme).
	Tabs: PVE Lobby, Upgrades & Loot, Quests & Shop, Teleports & Move, Settings.
]]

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

-- === MODULE: ZeroSnowUILib (WindUI v1.6.66 Adapter) ===
local ZeroSnowUI = (function()
--[[
	ZeroSnowHub UI Framework — WindUI v1.6.66 Adapter (In-Memory Only)
	Loads WindUI v1.6.66 over HTTP into RAM with sandboxed no-op FS globals
	so neither WindUI nor the script creates folders/files in executor workspace.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local WINDUI_URLS = {
	"https://github.com/Footagesus/WindUI/releases/download/1.6.66/main.lua",
	"https://raw.githubusercontent.com/Footagesus/WindUI/main/dist/main.lua",
}
local CUSTOM_ICON_ID = "" -- Optional: set rbxassetid://... if uploaded to Roblox
local DEFAULT_ICON = "snowflake"

local TAB_ICONS: { [string]: string } = {
	["PVE Lobby"] = "swords",
	["Upgrades & Loot"] = "gem",
	["Quests & Shop"] = "shopping-bag",
	["Teleports & Move"] = "navigation",
	["Combat & Farm"] = "flame",
	["Cards & Replay"] = "layers",
	["Settings"] = "settings",
}

local cachedWindUI: any = nil
local lowEndModeEnabled = false

local function getExecGlobal(name: string): any
	local okEnv, genv = pcall(function()
		return getgenv and getgenv()
	end)
	if okEnv and type(genv) == "table" and genv[name] ~= nil then
		return genv[name]
	end
	return rawget(_G, name)
end

local function resolveExecFn(name: string): any
	local fn = getExecGlobal(name)
	if type(fn) == "function" then
		return fn
	end
	return nil
end

local function httpGetText(url: string): string?
	local okDirect, directBody = pcall(function()
		return game:HttpGet(url, true)
	end)
	if okDirect and type(directBody) == "string" and #directBody > 50000 then
		return directBody
	end

	local synTbl = getExecGlobal("syn")
	local httpTbl = getExecGlobal("http")
	local reqFn = resolveExecFn("request")
		or resolveExecFn("http_request")
		or (type(synTbl) == "table" and synTbl.request)
		or (type(httpTbl) == "table" and httpTbl.request)
	if type(reqFn) == "function" then
		local okReq, res = pcall(reqFn, { Url = url, Method = "GET" })
		if okReq and type(res) == "table" and type(res.Body) == "string" and #res.Body > 50000 then
			return res.Body
		end
	end
	return nil
end

local function loadWindUISource(): string
	local cachedSrc = rawget(_G, "__ZeroSnowWindUISrc")
	if type(cachedSrc) == "string" and #cachedSrc > 50000 then
		return cachedSrc
	end

	for _, url in ipairs(WINDUI_URLS) do
		local body = httpGetText(url)
		if body then
			rawset(_G, "__ZeroSnowWindUISrc", body)
			return body
		end
	end

	error("[ZeroSnowUI] Failed to fetch WindUI v1.6.66 from remote release.")
end

-- Run WindUI chunk with no-op executor FS globals so it never creates workspace folders/files
local function runSandboxedWindUIChunk(chunk: () -> any, loadFn: any): any
	local getEnvFn = resolveExecFn("getfenv") or getfenv
	local setEnvFn = resolveExecFn("setfenv") or setfenv
	if type(getEnvFn) == "function" and type(setEnvFn) == "function" then
		local baseEnv = getEnvFn(chunk)
		local function noop() end
		local sandboxEnv
		sandboxEnv = setmetatable({
			makefolder = noop,
			writefile = noop,
			delfile = noop,
			delfolder = noop,
			isfolder = function(): boolean return true end,
			isfile = function(): boolean return false end,
			readfile = function(): string return "" end,
			listfiles = function(): { string } return {} end,
			loadstring = function(code: string, chunkName: string?)
				local fn, err = loadFn(code, chunkName)
				if type(fn) == "function" then
					pcall(setEnvFn, fn, sandboxEnv)
				end
				return fn, err
			end,
		}, {
			__index = baseEnv,
			__newindex = baseEnv,
		})
		pcall(setEnvFn, chunk, sandboxEnv)
	end
	return chunk()
end

local function registerZeroSnowTheme(windUI: any)
	if type(windUI.AddTheme) ~= "function" then
		return
	end
	pcall(function()
		windUI:AddTheme({
			Name = "ZeroSnow",
			Accent = Color3.fromHex("#111A2B"),
			Dialog = Color3.fromHex("#0D1422"),
			Outline = Color3.fromHex("#38BDF8"),
			Text = Color3.fromHex("#F0F9FF"),
			Placeholder = Color3.fromHex("#94A3B8"),
			Background = Color3.fromHex("#070B13"),
			Button = Color3.fromHex("#1E3A5F"),
			Icon = Color3.fromHex("#38BDF8"),
			Toggle = Color3.fromHex("#38BDF8"),
			Slider = Color3.fromHex("#00E5FF"),
			Checkbox = Color3.fromHex("#00E5FF"),
			PanelBackground = Color3.fromHex("#0F172A"),
			PanelBackgroundTransparency = 0.35,
			SliderIcon = Color3.fromHex("#7DD3FC"),
			Primary = Color3.fromHex("#00E5FF"),
			LabelBackground = Color3.fromHex("#0B1220"),
			LabelBackgroundTransparency = 0.25,
			ElementBackground = Color3.fromHex("#111B2E"),
			ElementBackgroundTransparency = 0.08,
			TabBackground = Color3.fromHex("#0E1626"),
			TabBackgroundHover = Color3.fromHex("#162540"),
			TabBackgroundHoverTransparency = 0,
			TabBackgroundActive = Color3.fromHex("#1B3154"),
			TabBackgroundActiveTransparency = 0,
		})
		if type(windUI.SetTheme) == "function" then
			windUI:SetTheme("ZeroSnow")
		end
	end)
end

local function ensureWindUILoaded(): any
	local injected = getExecGlobal("__ZeroSnowWindUILib")
	if type(injected) == "table" and type(injected.CreateWindow) == "function" then
		cachedWindUI = injected
		registerZeroSnowTheme(cachedWindUI)
		return cachedWindUI
	end

	if cachedWindUI and cachedWindUI.ScreenGui and cachedWindUI.ScreenGui.Parent then
		return cachedWindUI
	end

	local src = loadWindUISource()
	local loadFn = resolveExecFn("loadstring") or loadstring
	if type(loadFn) ~= "function" then
		error("[ZeroSnowUI] loadstring unavailable in current environment.")
	end

	local chunk, compileErr = loadFn(src)
	if type(chunk) ~= "function" then
		error("[ZeroSnowUI] WindUI compile failed: " .. tostring(compileErr))
	end

	local lib = runSandboxedWindUIChunk(chunk, loadFn)
	if type(lib) ~= "table" or type(lib.CreateWindow) ~= "function" then
		error("[ZeroSnowUI] WindUI chunk did not return a valid library table.")
	end

	cachedWindUI = lib
	if lowEndModeEnabled then
		cachedWindUI.TransparencyValue = 0
	end
	registerZeroSnowTheme(cachedWindUI)
	return cachedWindUI
end

local function inferActionIcon(label: string): string
	local lo = string.lower(label)
	if string.find(lo, "start", 1, true) or string.find(lo, "join", 1, true) or string.find(lo, "play", 1, true) then
		return "play"
	elseif string.find(lo, "refresh", 1, true) or string.find(lo, "reset", 1, true) or string.find(lo, "rejoin", 1, true) then
		return "rotate-ccw"
	elseif string.find(lo, "unload", 1, true) or string.find(lo, "stop", 1, true) or string.find(lo, "quit", 1, true) then
		return "power"
	elseif string.find(lo, "hide", 1, true) then
		return "eye-off"
	elseif string.find(lo, "minimize", 1, true) then
		return "minimize-2"
	elseif string.find(lo, "center", 1, true) then
		return "crosshair"
	elseif string.find(lo, "buy", 1, true) or string.find(lo, "shop", 1, true) or string.find(lo, "crate", 1, true) then
		return "shopping-bag"
	elseif string.find(lo, "claim", 1, true) or string.find(lo, "redeem", 1, true) then
		return "gift"
	elseif string.find(lo, "teleport", 1, true) or string.find(lo, "tp", 1, true) then
		return "navigation"
	end
	return "mouse-pointer-click"
end

local function makeSuppressibleCallback(userCb: ((...any) -> ())?, startSuppressed: boolean?)
	local suppressed = (startSuppressed == true)
	local function wrapped(...)
		if not suppressed and type(userCb) == "function" then
			userCb(...)
		end
	end
	local function runMaybeSilent(silent: boolean?, fn: () -> ())
		if silent then
			suppressed = true
			local ok, err = pcall(fn)
			suppressed = false
			if not ok then
				warn("[ZeroSnowUI] Widget update failed: " .. tostring(err))
			end
		else
			local ok, err = pcall(fn)
			if not ok then
				warn("[ZeroSnowUI] Widget update failed: " .. tostring(err))
			end
		end
	end
	return wrapped, function(v: boolean)
		suppressed = v
	end, runMaybeSilent
end

local ZeroSnowUILib = {}

function ZeroSnowUILib:GetIcon(): string
	return (CUSTOM_ICON_ID ~= "" and CUSTOM_ICON_ID) or DEFAULT_ICON
end

function ZeroSnowUILib:SetLowEndMode(enabled: boolean)
	lowEndModeEnabled = (enabled == true)
	if cachedWindUI then
		cachedWindUI.TransparencyValue = lowEndModeEnabled and 0 or 0.15
	end
end

function ZeroSnowUILib:CreateWindow(cfg: {
	Name: string?,
	Subtitle: string?,
	ToggleKey: Enum.KeyCode?,
	DisplayOrder: number?,
	Icon: string?,
})
	cfg = cfg or {}
	local winTitle = tostring(cfg.Name or "ZeroSnowHub")

	local windUI = ensureWindUILoaded()
	local displayIcon = (type(cfg.Icon) == "string" and cfg.Icon ~= "" and cfg.Icon)
		or (CUSTOM_ICON_ID ~= "" and CUSTOM_ICON_ID)
		or DEFAULT_ICON

	if RunService:IsStudio() and not resolveExecFn("gethui") then
		local lp = Players.LocalPlayer
		local pgui = lp and (lp:FindFirstChildOfClass("PlayerGui") or lp:WaitForChild("PlayerGui", 3))
		if pgui and windUI.SetParent then
			pcall(function()
				windUI:SetParent(pgui)
			end)
		end
	end

	local openGrad = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromHex("#00E5FF")),
		ColorSequenceKeypoint.new(0.5, Color3.fromHex("#38BDF8")),
		ColorSequenceKeypoint.new(1, Color3.fromHex("#2563EB")),
	})

	local windWin = windUI:CreateWindow({
		Title = winTitle,
		Author = tostring(cfg.Subtitle or "Jujutsu Beatdown"),
		Icon = displayIcon,
		IconSize = 24,
		IconRadius = 6,
		IconThemed = false,
		Size = UDim2.fromOffset(600, 470),
		MinSize = Vector2.new(460, 340),
		MaxSize = Vector2.new(940, 700),
		Transparent = not lowEndModeEnabled,
		Theme = "ZeroSnow",
		Resizable = true,
		SideBarWidth = 175,
		HideSearchBar = false,
		ScrollBarEnabled = true,
		ToggleKey = cfg.ToggleKey or Enum.KeyCode.RightShift,
		Topbar = {
			Height = 52,
			ButtonsType = "Default",
		},
		OpenButton = {
			Title = winTitle,
			Icon = displayIcon,
			CornerRadius = UDim.new(1, 0),
			StrokeThickness = 2,
			Color = openGrad,
			OnlyMobile = false,
			Enabled = true,
			Draggable = true,
		},
	})

	pcall(function()
		windWin:EditOpenButton({
			Title = winTitle,
			Icon = displayIcon,
			CornerRadius = UDim.new(1, 0),
			StrokeThickness = 2,
			Color = openGrad,
			OnlyMobile = false,
			Enabled = true,
			Draggable = true,
		})
	end)

	pcall(function()
		windWin:Tag({
			Title = "WindUI v1.6.66",
			Color = Color3.fromHex("#00E5FF"),
			Radius = 8,
		})
	end)

	local baseOrder = tonumber(cfg.DisplayOrder) or 500
	pcall(function()
		if windUI.ScreenGui then windUI.ScreenGui.DisplayOrder = baseOrder end
		if windUI.DropdownGui then windUI.DropdownGui.DisplayOrder = baseOrder + 5 end
		if windUI.NotificationGui then windUI.NotificationGui.DisplayOrder = baseOrder + 10 end
		if windUI.TooltipGui then windUI.TooltipGui.DisplayOrder = baseOrder + 15 end
	end)

	local Window = {}
	local tabIndexToName: { [number]: string } = {}
	local nextTabIdx = 0
	local tabChangedCallbacks: { (string) -> () } = {}
	local buttonHandlesByFrame: { [Instance]: any } = setmetatable({}, { __mode = "k" })

	if windWin.TabModule and type(windWin.TabModule.OnChange) == "function" then
		windWin.TabModule:OnChange(function(idx: number)
			windWin.CurrentTab = idx
			local tName = tabIndexToName[idx] or ""
			for _, cb in ipairs(tabChangedCallbacks) do
				task.spawn(cb, tName)
			end
		end)
	end

	function Window:IsVisible(): boolean
		return not windWin.Closed and not windWin.Destroyed
	end

	function Window:IsMinimized(): boolean
		return windWin.Closed == true
	end

	function Window:Center()
		if type(windWin.SetToTheCenter) == "function" then
			pcall(function() windWin:SetToTheCenter() end)
		end
	end

	function Window:GetActiveTabName(): string
		local idx = windWin.TabModule and windWin.TabModule.SelectedTab or windWin.CurrentTab or 1
		return tabIndexToName[idx] or ""
	end

	function Window:SetToggleKey(newKey: Enum.KeyCode)
		if typeof(newKey) == "EnumItem" then
			if type(windWin.SetToggleKey) == "function" then
				pcall(function() windWin:SetToggleKey(newKey) end)
			else
				windWin.ToggleKey = newKey
			end
		end
	end

	function Window:OnTabChanged(cb: (string) -> ())
		if type(cb) == "function" then
			table.insert(tabChangedCallbacks, cb)
		end
	end

	function Window:SetVisible(visible: boolean)
		pcall(function()
			if visible then
				if windWin.Closed then
					windWin:Open()
				end
			else
				if not windWin.Closed then
					windWin:Close()
				end
			end
		end)
	end

	function Window:SetMinimized(minimized: boolean)
		Window:SetVisible(not minimized)
	end

	function Window:Notify(notifyCfg: {
		Title: string?,
		Content: string?,
		Duration: number?,
		Color: Color3?,
		Icon: string?,
	})
		notifyCfg = notifyCfg or {}
		pcall(function()
			windUI:Notify({
				Title = tostring(notifyCfg.Title or winTitle),
				Content = tostring(notifyCfg.Content or ""),
				Duration = tonumber(notifyCfg.Duration) or 3,
				Icon = notifyCfg.Icon or displayIcon,
				IconThemed = false,
			})
		end)
	end

	function Window:Destroy()
		table.clear(tabChangedCallbacks)
		pcall(function()
			if type(windWin.Destroy) == "function" then
				windWin:Destroy()
			end
		end)
		cachedWindUI = nil
	end

	function Window:GetWindWindow(): any
		return windWin
	end

	function Window:GetButtonHandleForFrame(inst: Instance?): any
		return inst and buttonHandlesByFrame[inst] or nil
	end

	function Window:CreateTab(tabName: string)
		nextTabIdx = nextTabIdx + 1
		local myIdx = nextTabIdx
		tabIndexToName[myIdx] = tabName

		local windTab = windWin:Tab({
			Title = tabName,
			Icon = TAB_ICONS[tabName] or DEFAULT_ICON,
			Locked = false,
		})

		if myIdx == 1 then
			pcall(function()
				windWin:SelectTab(1)
			end)
		end

		local currentSection: any = nil
		local function getTargetParent(): any
			return currentSection or windTab
		end

		local Tab = {}

		function Tab:CreateSection(sectionTitle: string)
			local okSec, sec = pcall(function()
				return windTab:Section({
					Title = tostring(sectionTitle or "Section"),
					Opened = true,
					Box = true,
				})
			end)
			if okSec and sec then
				currentSection = sec
				return sec
			end
			currentSection = nil
			return windTab
		end

		function Tab:CreateParagraph(paraCfg: {
			Title: string?,
			Content: string?,
			FixedHeight: number?,
			MinHeight: number?,
			AccentColor: Color3?,
			Image: string?,
			ImageSize: number?,
		})
			paraCfg = paraCfg or {}
			local curTitle = tostring(paraCfg.Title or "")
			local curContent = tostring(paraCfg.Content or " ")
			local imgVal = (type(paraCfg.Image) == "string" and paraCfg.Image ~= "") and paraCfg.Image or nil
			local elem = getTargetParent():Paragraph({
				Title = (curTitle ~= "" and curTitle) or "Info",
				Desc = curContent,
				Image = imgVal,
				ImageSize = paraCfg.ImageSize or 30,
				IconThemed = false,
			})

			local handle = {}
			function handle:Set(newCfg: any)
				if type(newCfg) == "table" then
					if newCfg.Title ~= nil then
						curTitle = tostring(newCfg.Title)
						if elem.SetTitle then elem:SetTitle(curTitle) end
					end
					if newCfg.Content ~= nil then
						curContent = tostring(newCfg.Content)
						if elem.SetDesc then elem:SetDesc(curContent) end
					end
				elseif newCfg ~= nil then
					curContent = tostring(newCfg)
					if elem.SetDesc then elem:SetDesc(curContent) end
				end
			end
			function handle:Get(): { Title: string, Content: string }
				return { Title = curTitle, Content = curContent }
			end
			return handle
		end

		function Tab:CreateButton(btnCfg: {
			Name: string?,
			Text: string?,
			Description: string?,
			AccentColor: Color3?,
			BadgeText: string?,
			Callback: (() -> ())?,
		})
			btnCfg = btnCfg or {}
			local label = tostring(btnCfg.Name or btnCfg.Text or "Button")
			local elem = getTargetParent():Button({
				Title = label,
				Desc = btnCfg.Description,
				Icon = inferActionIcon(label),
				Color = btnCfg.AccentColor,
				Locked = false,
				Callback = btnCfg.Callback or function() end,
			})
			local handle = { Instance = elem and elem.ElementFrame }
			function handle:SetTitle(newLabel: string)
				if elem and elem.SetTitle then
					elem:SetTitle(tostring(newLabel))
				end
			end
			function handle:SetText(newLabel: string)
				handle:SetTitle(newLabel)
			end
			if elem and elem.ElementFrame then
				buttonHandlesByFrame[elem.ElementFrame] = handle
			end
			return handle
		end

		function Tab:CreateButtonRow(rowCfg: {
			Columns: number?,
			Height: number?,
			Buttons: { { Text: string?, Name: string?, Description: string?, Color: Color3?, AccentColor: Color3?, Callback: (() -> ())? } },
		})
			rowCfg = rowCfg or {}
			local parent = getTargetParent()
			local rowObj = (type(parent.HStack) == "function" and parent:HStack()) or parent:Group()
			for idx, bCfg in ipairs(rowCfg.Buttons or {}) do
				local bTitle = tostring(bCfg.Text or bCfg.Name or ("Button " .. tostring(idx)))
				local bElem = rowObj:Button({
					Title = bTitle,
					Desc = bCfg.Description,
					Icon = inferActionIcon(bTitle),
					Color = bCfg.Color or bCfg.AccentColor,
					Locked = false,
					Callback = bCfg.Callback or function() end,
				})
				if bElem and bElem.ElementFrame then
					bElem.ElementFrame.Name = "Btn_" .. tostring(idx)
					buttonHandlesByFrame[bElem.ElementFrame] = {
						Instance = bElem.ElementFrame,
						SetTitle = function(_self, txt: string)
							if bElem.SetTitle then bElem:SetTitle(tostring(txt)) end
						end,
						SetText = function(_self, txt: string)
							if bElem.SetTitle then bElem:SetTitle(tostring(txt)) end
						end,
					}
				end
			end
			return rowObj and rowObj.ElementFrame
		end

		function Tab:CreateToggle(tglCfg: {
			Name: string,
			Description: string?,
			CurrentValue: boolean?,
			Callback: ((boolean) -> ())?,
		})
			tglCfg = tglCfg or { Name = "Toggle" }
			local curVal = (tglCfg.CurrentValue == true)
			local userCb = tglCfg.Callback
			local wrapped, _, runMaybeSilent = makeSuppressibleCallback(function(v: boolean)
				curVal = (v == true)
				if type(userCb) == "function" then
					userCb(curVal)
				end
			end, false)

			local elem = getTargetParent():Toggle({
				Title = tostring(tglCfg.Name or "Toggle"),
				Desc = tglCfg.Description,
				Value = curVal,
				Callback = wrapped,
			})

			local handle = {}
			function handle:Set(newVal: boolean, skipCallback: boolean?)
				curVal = (newVal == true)
				runMaybeSilent(skipCallback == true, function()
					if elem and elem.Set then
						elem:Set(curVal, not (skipCallback == true), lowEndModeEnabled)
					end
				end)
			end
			function handle:Get(): boolean
				return curVal
			end
			return handle
		end

		function Tab:CreateSlider(sldCfg: {
			Name: string,
			Description: string?,
			Range: { number },
			Increment: number?,
			Suffix: string?,
			CurrentValue: number?,
			Callback: ((number) -> ())?,
		})
			sldCfg = sldCfg or { Name = "Slider", Range = { 0, 100 } }
			local rangeMin = tonumber(sldCfg.Range and sldCfg.Range[1]) or 0
			local rangeMax = tonumber(sldCfg.Range and sldCfg.Range[2]) or 100
			local step = tonumber(sldCfg.Increment) or 1
			local curVal = math.clamp(tonumber(sldCfg.CurrentValue) or rangeMin, rangeMin, rangeMax)
			local userCb = sldCfg.Callback

			local wrapped, _, runMaybeSilent = makeSuppressibleCallback(function(v: any)
				local n = tonumber(v)
				if n ~= nil then
					curVal = math.clamp(n, rangeMin, rangeMax)
					if type(userCb) == "function" then
						userCb(curVal)
					end
				end
			end, false)

			local descText = sldCfg.Description
			if type(sldCfg.Suffix) == "string" and sldCfg.Suffix ~= "" then
				local unitNote = string.format("Range: %s-%s%s", tostring(rangeMin), tostring(rangeMax), sldCfg.Suffix)
				descText = descText and (descText .. " (" .. unitNote .. ")") or unitNote
			end

			local elem = getTargetParent():Slider({
				Title = tostring(sldCfg.Name or "Slider"),
				Desc = descText,
				Step = step,
				Value = {
					Min = rangeMin,
					Max = rangeMax,
					Default = curVal,
				},
				IsTextbox = true,
				Callback = wrapped,
			})

			local handle = {}
			function handle:Set(newVal: number, skipCallback: boolean?)
				local clamped = math.clamp(tonumber(newVal) or curVal, rangeMin, rangeMax)
				curVal = clamped
				runMaybeSilent(skipCallback == true, function()
					if elem and elem.Set then
						elem:Set(clamped)
					end
				end)
			end
			function handle:Get(): number
				return curVal
			end
			return handle
		end

		function Tab:CreateDropdown(drpCfg: {
			Name: string,
			Description: string?,
			Options: { string }?,
			MultiSelect: boolean?,
			CurrentOption: any?,
			AllowEmpty: boolean?,
			Callback: ((any) -> ())?,
		})
			drpCfg = drpCfg or { Name = "Dropdown" }
			local isMulti = (drpCfg.MultiSelect == true)
			local optsList = table.clone(drpCfg.Options or {})
			local curSel: any = drpCfg.CurrentOption
			if curSel == nil then
				curSel = isMulti and {} or optsList[1]
			end
			local userCb = drpCfg.Callback

			local wrapped, setSuppressed, runMaybeSilent = makeSuppressibleCallback(function(selected: any)
				curSel = selected
				if type(userCb) == "function" then
					userCb(selected)
				end
			end, true)

			local elem = getTargetParent():Dropdown({
				Title = tostring(drpCfg.Name or "Dropdown"),
				Desc = drpCfg.Description,
				Values = optsList,
				Value = curSel,
				Multi = isMulti,
				AllowNone = (drpCfg.AllowEmpty == true) or isMulti,
				SearchBarEnabled = (#optsList >= 8),
				Callback = wrapped,
			})
			setSuppressed(false)

			local handle = {}
			function handle:Set(optionOrList: any, skipCallback: boolean?)
				curSel = optionOrList
				runMaybeSilent(skipCallback == true, function()
					if elem and elem.Select then
						elem:Select(optionOrList)
					end
				end)
			end
			function handle:Get(): any
				return curSel
			end
			function handle:GetList(): { string }
				return table.clone(optsList)
			end
			function handle:Refresh(newOptions: { string }, preserveSelection: boolean?, skipCallback: boolean?)
				optsList = table.clone(newOptions or {})
				if not preserveSelection then
					curSel = isMulti and {} or optsList[1]
				end
				runMaybeSilent(skipCallback == true, function()
					if elem and elem.Refresh then
						elem:Refresh(optsList)
						if elem.Select then
							elem:Select(curSel)
						end
					end
				end)
			end
			return handle
		end

		function Tab:CreateInput(inpCfg: {
			Name: string,
			Description: string?,
			PlaceholderText: string?,
			DefaultText: string?,
			Callback: ((string, boolean?) -> ())?,
		})
			inpCfg = inpCfg or { Name = "Input" }
			local curText = tostring(inpCfg.DefaultText or "")
			local userCb = inpCfg.Callback

			local wrapped, setSuppressed = makeSuppressibleCallback(function(text: string)
				curText = tostring(text or "")
				if type(userCb) == "function" then
					userCb(curText, true)
				end
			end, true)

			local elem = getTargetParent():Input({
				Title = tostring(inpCfg.Name or "Input"),
				Desc = inpCfg.Description,
				Type = "Input",
				Placeholder = tostring(inpCfg.PlaceholderText or "Enter text..."),
				Value = curText,
				Callback = wrapped,
			})
			setSuppressed(false)

			local handle = {}
			function handle:Get(): string
				if elem and elem.Value ~= nil then
					return tostring(elem.Value)
				end
				return curText
			end
			function handle:Set(newText: string)
				curText = tostring(newText or "")
				setSuppressed(true)
				pcall(function()
					if elem and elem.Set then
						elem:Set(curText)
					end
				end)
				setSuppressed(false)
			end
			return handle
		end

		return Tab
	end

	return Window
end

return ZeroSnowUILib
end)()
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
			badModules[inst] = true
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

-- === MODULE: LobbyQueueModule ===
local LobbyQueue = (function()
	local Players = game:GetService("Players")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local LocalPlayer = Players.LocalPlayer

	local QueueMod = {}
	local notifyCb: ((string, string, Color3?, number?) -> ())? = nil
	local stateSyncCb: (() -> ())? = nil

	local EVENT_OPTIONS = {
		{ Label = "Alien Sorcerer Invasion", Id = "AlienSorcererInvasion" },
		{ Label = "Special Grade Threat", Id = "SpecialGradeThreat" },
		{ Label = "Night Parade (If Playable)", Id = "NightParade" },
		{ Label = "Boss Rush (If Playable)", Id = "BossRush" },
	}
	local DIFF_OPTIONS = {
		{ Label = "Grade 4", Id = "Grade4" },
		{ Label = "Grade 3", Id = "Grade3" },
		{ Label = "Grade 2", Id = "Grade2" },
		{ Label = "Grade 1", Id = "Grade1" },
		{ Label = "Special Grade", Id = "SpecialGrade" },
		{ Label = "Challenge", Id = "Challenge" },
	}
	local MODE_ID_BY_DEST = {
		Main = "Battlegrounds",
		PVELobby = "PvE",
		MatchmakingLobby = "Ranked",
	}

	local config = {
		EventId = "AlienSorcererInvasion",
		DifficultyId = "Grade4",
		PartySize = 4,
		FriendsOnly = false,
		Mutators = false,
		Hardcore = false,
		AutoJoinPad = false,
		AutoConfirm = false,
		AutoAcceptPortal = false,
		AutoIntroSkip = false,
		AutoPickAugment = false,
		AutoRevive = false,
	}

	local currentSession: any = nil
	local currentRunSnap: any = nil
	local lastPortalPromptId: number? = nil
	local pendingModePortalDest: string? = nil
	local pendingModePortalUntil = 0
	local lastConfirmedKey = ""
	local lastQueueError = ""
	local lastIntroVoteAt = 0
	local lastSelfReviveAt = 0
	local running = true
	local queueListenersBound = false
	local portalListenersBound = false
	local runListenersBound = false

	local function resolveEventMaps()
		local qd = GameBridge:GetSharedData("PVE/QueueDefinitions")
		local labels: { string } = {}
		local labelToId: { [string]: string } = {}
		local idToLabel: { [string]: string } = {}
		if type(qd) == "table" and type(qd.EventOrder) == "table" and type(qd.Events) == "table" then
			for _, id in ipairs(qd.EventOrder) do
				if type(id) == "string" and id ~= "" then
					local def = qd.Events[id]
					local disp = (type(def) == "table" and type(def.DisplayName) == "string" and def.DisplayName ~= "") and def.DisplayName or id
					local playable = true
					if type(qd.IsEventPlayable) == "function" then
						local okP, resP = pcall(qd.IsEventPlayable, id)
						playable = okP and (resP == true)
					end
					local lbl = playable and disp or (disp .. " [Locked]")
					table.insert(labels, lbl)
					labelToId[lbl] = id
					idToLabel[id] = lbl
				end
			end
		end
		if #labels == 0 then
			for _, item in ipairs(EVENT_OPTIONS) do
				table.insert(labels, item.Label)
				labelToId[item.Label] = item.Id
				idToLabel[item.Id] = item.Label
			end
		end
		return labels, labelToId, idToLabel
	end

	local function resolveDiffMaps()
		local diffs = GameBridge:GetSharedData("PVE/Difficulties")
		local labels: { string } = {}
		local labelToId: { [string]: string } = {}
		local idToLabel: { [string]: string } = {}
		if type(diffs) == "table" and type(diffs.Order) == "table" and type(diffs.Definitions) == "table" then
			for _, id in ipairs(diffs.Order) do
				if type(id) == "string" and id ~= "" then
					local def = diffs.Definitions[id]
					local lbl = (type(def) == "table" and type(def.DisplayName) == "string" and def.DisplayName ~= "") and def.DisplayName or id
					table.insert(labels, lbl)
					labelToId[lbl] = id
					idToLabel[id] = lbl
				end
			end
		end
		if #labels == 0 then
			for _, item in ipairs(DIFF_OPTIONS) do
				table.insert(labels, item.Label)
				labelToId[item.Label] = item.Id
				idToLabel[item.Id] = item.Label
			end
		end
		return labels, labelToId, idToLabel
	end

	local function getLiveSession(): any
		local qc = GameBridge:GetController("QueueController", true)
		if type(qc) == "table" and type(qc.Session) == "table" then
			currentSession = qc.Session
		end
		return currentSession
	end

	local function isInRoster(sess: any): boolean
		if type(sess) ~= "table" or type(sess.rosterUserIds) ~= "table" or not LocalPlayer then
			return false
		end
		return table.find(sess.rosterUserIds, LocalPlayer.UserId) ~= nil
	end

	local function sanitizeHardcore(): boolean
		if not config.Hardcore then
			return false
		end
		local hc = GameBridge:GetSharedData("PVE/Hardcore")
		if type(hc) == "table" and type(hc.Allows) == "function" then
			local okH, resH = pcall(hc.Allows, config.DifficultyId)
			if okH then
				return resH == true
			end
		end
		return config.DifficultyId == "Grade1" or config.DifficultyId == "SpecialGrade" or config.DifficultyId == "Challenge"
	end

	function QueueMod:GetMutatorSummary(diffId: string?): string
		local targetDiff = diffId or config.DifficultyId
		local muts = GameBridge:GetSharedData("PVE/Mutators")
		local diffs = GameBridge:GetSharedData("PVE/Difficulties")
		local ids: { string } = {}
		if type(muts) == "table" and type(muts.ListEligible) == "function" then
			local okM, list = pcall(muts.ListEligible, targetDiff)
			if okM and type(list) == "table" then
				for _, id in ipairs(list) do
					if type(id) == "string" then
						table.insert(ids, id)
					end
				end
			end
		end
		if #ids == 0 and type(diffs) == "table" and type(diffs.Definitions) == "table" then
			local def = diffs.Definitions[targetDiff]
			if type(def) == "table" and type(def.Pool) == "table" then
				for _, id in ipairs(def.Pool) do
					if type(id) == "string" then
						table.insert(ids, id)
					end
				end
			end
		end
		if #ids == 0 then
			return "Random wave mutators (when eligible)"
		end
		local names: { string } = {}
		local defs = type(muts) == "table" and type(muts.Definitions) == "table" and muts.Definitions or nil
		for _, id in ipairs(ids) do
			local mDef = defs and defs[id]
			local disp = (type(mDef) == "table" and type(mDef.Name) == "string") and mDef.Name or id
			table.insert(names, disp)
		end
		return table.concat(names, ", ")
	end

	local function bindListeners()
		if not queueListenersBound then
			local pveQueue = GameBridge:GetNetwork("PVEQueue")
			if type(pveQueue) == "table" then
				queueListenersBound = true
				pcall(function()
					if pveQueue.Snapshot and type(pveQueue.Snapshot.listen) == "function" then
						pveQueue.Snapshot.listen(function(snap)
							if not running or type(snap) ~= "table" then
								return
							end
							currentSession = snap
							if type(snap.error) == "string" and snap.error ~= "" then
								lastQueueError = snap.error
							end
							if config.AutoConfirm and snap.state == "Choosing" and isInRoster(snap) then
								local key = tostring(snap.sessionId) .. ":" .. tostring(snap.revision)
								if key ~= lastConfirmedKey then
									task.delay(0.18, function()
										if running and config.AutoConfirm then
											QueueMod:ConfirmQueue(false)
										end
									end)
								end
							end
						end)
					end
					if pveQueue.Error and type(pveQueue.Error.listen) == "function" then
						pveQueue.Error.listen(function(errPkt)
							if not running or type(errPkt) ~= "table" then
								return
							end
							local code = tostring(errPkt.code or "QueueError")
							lastQueueError = code
							if notifyCb then
								notifyCb("PVE Queue Error", code, Color3.fromRGB(248, 113, 113), 3.5)
							end
						end)
					end
					if pveQueue.Closed and type(pveQueue.Closed.listen) == "function" then
						pveQueue.Closed.listen(function(closed)
							if not running then
								return
							end
							if currentSession and type(closed) == "table" and closed.sessionId == currentSession.sessionId then
								currentSession = nil
								lastConfirmedKey = ""
							end
						end)
					end
				end)
			end
		end

		if not portalListenersBound then
			local pvePortal = GameBridge:GetNetwork("PVEPortal")
			if type(pvePortal) == "table" then
				portalListenersBound = true
				pcall(function()
					if pvePortal.Prompt and type(pvePortal.Prompt.listen) == "function" then
						pvePortal.Prompt.listen(function(promptData)
							if not running or type(promptData) ~= "table" then
								return
							end
							lastPortalPromptId = promptData.promptId
							local dest = tostring(promptData.destination or "")
							local shouldAuto = config.AutoAcceptPortal
								or (pendingModePortalDest ~= nil and os.clock() < pendingModePortalUntil and (pendingModePortalDest == dest or dest ~= ""))
							if shouldAuto and pvePortal.Respond and type(pvePortal.Respond.send) == "function" then
								pendingModePortalDest = nil
								pendingModePortalUntil = 0
								task.defer(function()
									pcall(function()
										pvePortal.Respond.send({
											promptId = promptData.promptId,
											accepted = true,
										})
									end)
									if notifyCb then
										notifyCb("PVE Portal", "Accepted travel to " .. dest, Color3.fromRGB(52, 211, 153), 2.5)
									end
								end)
							end
						end)
					end
					if pvePortal.TravelFailed and type(pvePortal.TravelFailed.listen) == "function" then
						pvePortal.TravelFailed.listen(function(pkt)
							if not running or type(pkt) ~= "table" then
								return
							end
							if notifyCb then
								notifyCb("PVE Portal", "Portal travel failed (#" .. tostring(pkt.promptId or "?") .. ")", Color3.fromRGB(248, 113, 113), 3)
							end
						end)
					end
				end)
			end
		end

		if not runListenersBound then
			local pveRun = GameBridge:GetNetwork("PVERun")
			if type(pveRun) == "table" then
				runListenersBound = true
				pcall(function()
					if pveRun.Snapshot and type(pveRun.Snapshot.listen) == "function" then
						pveRun.Snapshot.listen(function(snap)
							if running and type(snap) == "table" then
								currentRunSnap = snap
							end
						end)
					end
					if pveRun.IntroSkipState and type(pveRun.IntroSkipState.listen) == "function" then
						pveRun.IntroSkipState.listen(function(st)
							if not running or type(st) ~= "table" then
								return
							end
							if config.AutoIntroSkip and st.open == true and (os.clock() - lastIntroVoteAt >= 3.0) then
								QueueMod:VoteIntroSkip(true)
							end
						end)
					end
					if pveRun.AugmentOffer and type(pveRun.AugmentOffer.listen) == "function" then
						pveRun.AugmentOffer.listen(function(offer)
							if not running or not config.AutoPickAugment or type(offer) ~= "table" then
								return
							end
							if offer.offerId ~= nil then
								task.delay(0.25, function()
									if running and config.AutoPickAugment then
										local net = GameBridge:GetNetwork("PVERun")
										if net and net.AugmentPick and type(net.AugmentPick.send) == "function" then
											pcall(function()
												net.AugmentPick.send({
													offerId = offer.offerId,
													index = 1,
												})
											end)
											if notifyCb then
												notifyCb("Auto Augment", "Picked offered augment card #1", Color3.fromRGB(52, 211, 153), 2)
											end
										end
									end
								end)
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
										QueueMod:RequestSelfRevive(true)
									end
								end)
							end
						end)
					end
				end)
			end
		end
	end

	function QueueMod:SetNotifyCallback(cb)
		notifyCb = cb
	end

	function QueueMod:SetStateSyncCallback(cb)
		stateSyncCb = cb
	end

	function QueueMod:GetEventOptions()
		return resolveEventMaps()
	end

	function QueueMod:GetDifficultyOptions()
		return resolveDiffMaps()
	end

	function QueueMod:SetEventId(id: string)
		if type(id) == "string" and id ~= "" then
			config.EventId = id
		end
	end

	function QueueMod:SetDifficultyId(id: string)
		if type(id) == "string" and id ~= "" then
			config.DifficultyId = id
		end
	end

	function QueueMod:SetPartySize(n: number)
		config.PartySize = math.clamp(math.round(tonumber(n) or 4), 1, 4)
	end

	function QueueMod:SetFriendsOnly(b: boolean)
		config.FriendsOnly = b == true
	end

	function QueueMod:SetMutators(b: boolean)
		config.Mutators = b == true
	end

	function QueueMod:SetHardcore(b: boolean)
		config.Hardcore = b == true
	end

	function QueueMod:SetAutoJoinPad(b: boolean)
		config.AutoJoinPad = b == true
	end

	function QueueMod:SetAutoConfirm(b: boolean)
		config.AutoConfirm = b == true
	end

	function QueueMod:SetAutoAcceptPortal(b: boolean)
		config.AutoAcceptPortal = b == true
	end

	function QueueMod:SetAutoIntroSkip(b: boolean)
		config.AutoIntroSkip = b == true
	end

	function QueueMod:SetAutoPickAugment(b: boolean)
		config.AutoPickAugment = b == true
	end

	function QueueMod:SetAutoRevive(b: boolean)
		config.AutoRevive = b == true
	end

	function QueueMod:GetConfig()
		return config
	end

	function QueueMod:GetCurrentPlace(): string
		local modes = GameBridge:GetSharedData("Modes")
		if type(modes) == "table" and type(modes.CurrentPlace) == "function" then
			local ok, place = pcall(modes.CurrentPlace)
			if ok and type(place) == "string" and place ~= "" then
				return place
			end
		end
		return "Unknown"
	end

	local function invokeModesFolder(fnNames: { string }, useTimedFallback: boolean, ...): (boolean, string?)
		local client = ReplicatedStorage:FindFirstChild("Client")
		local features = client and client:FindFirstChild("Features")
		local modesDir = features and features:FindFirstChild("Modes")
		if not modesDir then
			return false, nil
		end
		local extraArgs = table.pack(...)
		for _, child in ipairs(modesDir:GetChildren()) do
			if child:IsA("ModuleScript") then
				local mod = useTimedFallback and GameBridge:SafeRequire(child, 0.25) or GameBridge:GetCachedModule(child)
				if type(mod) == "table" then
					for _, fnName in ipairs(fnNames) do
						if type(mod[fnName]) == "function" then
							local ok = pcall(function()
								mod[fnName](mod, table.unpack(extraArgs, 1, extraArgs.n))
							end)
							if ok then
								return true, fnName
							end
						end
					end
				end
			end
		end
		return false, nil
	end

	function QueueMod:BindListeners()
		bindListeners()
	end

	function QueueMod:OpenModesUI(): (boolean, string)
		local okCached = invokeModesFolder({ "Open", "Show", "Toggle", "OpenMenu" }, false)
		if okCached then
			return true, "Opened Modes Menu"
		end
		local okGui, guiName = GameBridge:EnablePlayerGuiFallback({ "Modes", "Gamemodes", "ModeSelect", "GameModes" })
		if okGui then
			return true, "Opened Modes UI (" .. tostring(guiName) .. ")"
		end
		local okTimed = invokeModesFolder({ "Open", "Show", "Toggle", "OpenMenu" }, true)
		if okTimed then
			return true, "Opened Modes Menu"
		end
		return false, "Modes UI not initialized in this place"
	end

	function QueueMod:SwitchGameMode(destPlace: string): (boolean, string)
		local curPlace = self:GetCurrentPlace()
		if curPlace == destPlace then
			return false, "Already in " .. destPlace
		end

		local modeId = MODE_ID_BY_DEST[destPlace] or destPlace
		local modes = GameBridge:GetSharedData("Modes")
		if type(modes) == "table" and type(modes.Order) == "table" then
			for _, entry in ipairs(modes.Order) do
				if type(entry) == "table" and entry.Destination == destPlace and type(entry.Id) == "string" then
					modeId = entry.Id
					break
				end
			end
		end

		-- Fire Gamemodes Network / ClientBridge first (non-blocking)
		local gmNet = GameBridge:GetNetwork("Gamemodes")
		if type(gmNet) == "table" then
			for _, pktName in ipairs({ "Travel", "Switch", "Join", "Teleport", "Select" }) do
				local pkt = gmNet[pktName]
				if type(pkt) == "table" and type(pkt.send) == "function" then
					local ok = pcall(function()
						pkt.send({ id = modeId, destination = destPlace, mode = modeId })
					end)
					if ok then
						return true, "Sent Gamemodes." .. pktName .. " -> " .. destPlace
					end
				end
			end
		end

		for _, bridgeName in ipairs({ "Gamemodes", "Modes" }) do
			if GameBridge:FireClientBridge(bridgeName, {
				Type = "Travel",
				Id = modeId,
				Mode = modeId,
				Destination = destPlace,
			}) then
				return true, "Requested " .. bridgeName .. " switch -> " .. destPlace
			end
		end

		-- Try already-cached Modes controller, then bounded timed require on click
		local okCached = invokeModesFolder({ "Switch", "Teleport", "Travel", "Join", "SelectMode" }, false, modeId, destPlace)
		if okCached then
			return true, "Requested mode switch -> " .. destPlace
		end
		local okTimed = invokeModesFolder({ "Switch", "Teleport", "Travel", "Join", "SelectMode" }, true, modeId, destPlace)
		if okTimed then
			return true, "Requested mode switch -> " .. destPlace
		end

		-- Fallback for PVELobby -> Main via Driver & PVEPortal
		if destPlace == "Main" then
			pendingModePortalDest = "Main"
			pendingModePortalUntil = os.clock() + 8
			if lastPortalPromptId ~= nil then
				local pvePortal = GameBridge:GetNetwork("PVEPortal")
				if type(pvePortal) == "table" and pvePortal.Respond and type(pvePortal.Respond.send) == "function" then
					local okP = pcall(function()
						pvePortal.Respond.send({
							promptId = lastPortalPromptId,
							accepted = true,
						})
					end)
					if okP then
						return true, "Responded to PVEPortal -> Main"
					end
				end
			end
			return self:RideDriverToMain()
		end

		return false, "Gamemodes bridge unavailable for " .. destPlace
	end

	function QueueMod:VoteIntroSkip(silent: boolean?): (boolean, string)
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

	function QueueMod:RequestSelfRevive(silent: boolean?): (boolean, string)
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

	function QueueMod:ReturnToPVELobby(): (boolean, string)
		local pveRun = GameBridge:GetNetwork("PVERun")
		if type(pveRun) ~= "table" or not pveRun.RequestReturnHub or type(pveRun.RequestReturnHub.send) ~= "function" then
			return false, "RequestReturnHub packet unavailable"
		end
		local ok, err = pcall(pveRun.RequestReturnHub.send)
		return ok, ok and "Requested return to PVE Lobby" or tostring(err)
	end

	function QueueMod:GetNearestOpenPad(allowAnyFallback: boolean?): (Model?, BasePart?)
		local scriptables = GameBridge:GetScriptables()
		local padsFolder = scriptables and scriptables:FindFirstChild("QueuePads")
		if not padsFolder then
			return nil, nil
		end
		local _, hrp = GameBridge:GetCharacterParts()
		local origin = hrp and hrp.Position or Vector3.zero
		local bestOpen: Model? = nil
		local bestOpenPart: BasePart? = nil
		local bestOpenDist = math.huge
		local bestAny: Model? = nil
		local bestAnyPart: BasePart? = nil
		local bestAnyDist = math.huge

		for _, padModel in ipairs(padsFolder:GetChildren()) do
			if padModel:IsA("Model") then
				local padPart = padModel:FindFirstChild("Pad")
				if padPart and padPart:IsA("BasePart") then
					local dist = (padPart.Position - origin).Magnitude
					local isOpen = padModel:GetAttribute("QueueOpen") == true
					if isOpen and dist < bestOpenDist then
						bestOpenDist = dist
						bestOpen = padModel
						bestOpenPart = padPart
					end
					if dist < bestAnyDist then
						bestAnyDist = dist
						bestAny = padModel
						bestAnyPart = padPart
					end
				end
			end
		end

		if bestOpen then
			return bestOpen, bestOpenPart
		end
		if allowAnyFallback then
			return bestAny, bestAnyPart
		end
		return nil, nil
	end

	function QueueMod:JoinNearestPad(): (boolean, string)
		local padModel, padPart = self:GetNearestOpenPad(true)
		if not padModel or not padPart then
			return false, "No QueuePads found in Workspace.Scriptables"
		end
		local ok, msg = GameBridge:TeleportTo(padPart.CFrame, 3.2)
		if not ok then
			return false, msg
		end
		return true, "Moved onto " .. padModel.Name .. (padModel:GetAttribute("QueueOpen") == true and " (Open)" or " (Fallback)")
	end

	function QueueMod:ConfirmQueue(forceManual: boolean?): (boolean, string)
		local sess = getLiveSession()
		if not sess then
			return false, "No active PVE queue session (step onto a pad first)"
		end
		if sess.state ~= "Choosing" and not forceManual then
			return false, "Queue state is " .. tostring(sess.state)
		end
		local qd = GameBridge:GetSharedData("PVE/QueueDefinitions")
		if type(qd) == "table" and type(qd.IsEventPlayable) == "function" then
			local okP, playable = pcall(qd.IsEventPlayable, config.EventId)
			if okP and not playable then
				return false, config.EventId .. " is not currently playable"
			end
		end
		local pveQueue = GameBridge:GetNetwork("PVEQueue")
		if type(pveQueue) ~= "table" or not pveQueue.ConfirmConfiguration then
			return false, "PVEQueue network module unavailable"
		end
		local key = tostring(sess.sessionId) .. ":" .. tostring(sess.revision)
		lastConfirmedKey = key
		local hcFlag = sanitizeHardcore()
		local ok, err = pcall(function()
			pveQueue.ConfirmConfiguration.send({
				sessionId = sess.sessionId,
				revision = sess.revision,
				eventId = config.EventId,
				difficultyId = config.DifficultyId,
				partySize = config.PartySize,
				friendsOnly = config.FriendsOnly,
				mutators = config.Mutators,
				hardcore = hcFlag,
			})
		end)
		if not ok then
			return false, tostring(err)
		end
		return true, string.format("Confirmed %s (%s, %dP%s)", config.EventId, config.DifficultyId, config.PartySize, hcFlag and ", HC" or "")
	end

	function QueueMod:CancelChoosing(): (boolean, string)
		local sess = getLiveSession()
		if not sess then
			return false, "No active queue session"
		end
		local pveQueue = GameBridge:GetNetwork("PVEQueue")
		if type(pveQueue) ~= "table" or not pveQueue.CancelChoosing then
			return false, "PVEQueue unavailable"
		end
		local ok = pcall(function()
			pveQueue.CancelChoosing.send({
				sessionId = sess.sessionId,
				revision = sess.revision,
			})
		end)
		return ok, ok and "Cancelled choosing" or "Failed to cancel choosing"
	end

	function QueueMod:LeaveQueue(): (boolean, string)
		local sess = getLiveSession()
		if not sess then
			return false, "Not in a queue session"
		end
		local pveQueue = GameBridge:GetNetwork("PVEQueue")
		if type(pveQueue) ~= "table" or not pveQueue.Leave then
			return false, "PVEQueue unavailable"
		end
		local ok = pcall(function()
			pveQueue.Leave.send({
				sessionId = sess.sessionId,
				revision = sess.revision,
			})
		end)
		return ok, ok and "Left PVE queue" or "Failed to leave queue"
	end

	function QueueMod:RideDriverToMain(): (boolean, string)
		local s = GameBridge:GetScriptables()
		local driver = s and (s:FindFirstChild("PVEShuttle") and s.PVEShuttle:FindFirstChild("Driver") or s:FindFirstChild("Driver"))
		if not driver then
			return false, "Driver NPC not found"
		end
		local okTp, msgTp = GameBridge:TeleportTo(driver:GetPivot().Position + Vector3.new(0, 0, 5), 2.5)
		if not okTp then
			return false, msgTp
		end
		task.wait(0.15)
		local prompt = driver:FindFirstChild("PVEDriverPrompt", true)
		if prompt and prompt:IsA("ProximityPrompt") then
			GameBridge:TriggerPrompt(prompt)
		end
		return true, "Interacted with Driver (Portal prompt)"
	end

	function QueueMod:GetStatusText(): string
		local sess = getLiveSession()
		local openCount = 0
		local s = GameBridge:GetScriptables()
		local pads = s and s:FindFirstChild("QueuePads")
		if pads then
			for _, p in ipairs(pads:GetChildren()) do
				if p:GetAttribute("QueueOpen") == true then
					openCount += 1
				end
			end
		end
		local sessText = "Idle (Not in Queue)"
		if type(sess) == "table" then
			local rosterN = type(sess.rosterUserIds) == "table" and #sess.rosterUserIds or 0
			sessText = string.format("%s | State: %s | Roster: %d", tostring(sess.padId or "?"), tostring(sess.state or "?"), rosterN)
		elseif type(currentRunSnap) == "table" then
			sessText = string.format(
				"Run: %s | Wave %d/%d (%s)",
				tostring(currentRunSnap.lifecycle or "?"),
				tonumber(currentRunSnap.waveIndex) or 0,
				tonumber(currentRunSnap.waveTotal) or 0,
				tostring(currentRunSnap.difficultyId or "?")
			)
		end
		local placeStr = self:GetCurrentPlace()
		local errSuffix = (lastQueueError ~= "") and (" | Err: " .. lastQueueError) or ""
		return string.format(
			"Place: %s | Queue: %s | Open Pads: %d%s\nTarget: %s • %s • %dP%s%s%s\nAuto Join: %s | Confirm: %s | Portal: %s | Run Helpers: %s/%s/%s",
			placeStr,
			sessText,
			openCount,
			errSuffix,
			config.EventId,
			config.DifficultyId,
			config.PartySize,
			config.FriendsOnly and " • FriendsOnly" or "",
			config.Mutators and " • Mutators" or "",
			sanitizeHardcore() and " • HARDCORE" or "",
			config.AutoJoinPad and "ON" or "OFF",
			config.AutoConfirm and "ON" or "OFF",
			config.AutoAcceptPortal and "ON" or "OFF",
			config.AutoIntroSkip and "Skip" or "-",
			config.AutoPickAugment and "Aug" or "-",
			config.AutoRevive and "Rev" or "-"
		)
	end

	task.spawn(function()
		while running do
			task.wait(0.85)
			if not running then
				break
			end
			if not GameBridge:IsUiBuildMode() then
				bindListeners()
				local sess = getLiveSession()
				if config.AutoJoinPad then
					if not sess or not isInRoster(sess) then
						local padModel, padPart = QueueMod:GetNearestOpenPad(false)
						if padModel and padPart then
							local _, hrp = GameBridge:GetCharacterParts()
							if hrp and (hrp.Position - padPart.Position).Magnitude > 14 then
								GameBridge:TeleportTo(padPart.CFrame, 3.2)
							end
						end
					end
				end
				if config.AutoConfirm and sess and sess.state == "Choosing" and isInRoster(sess) then
					local key = tostring(sess.sessionId) .. ":" .. tostring(sess.revision)
					if key ~= lastConfirmedKey then
						QueueMod:ConfirmQueue(false)
					end
				end
				if stateSyncCb then
					pcall(stateSyncCb)
				end
			end
		end
	end)

	function QueueMod:Destroy()
		running = false
	end

	return QueueMod
end)()

-- === MODULE: ProgressionLootModule ===
local ProgressionLoot = (function()
	local Players = game:GetService("Players")
	local Workspace = game:GetService("Workspace")

	local ProgMod = {}
	local notifyCb: ((string, string, Color3?, number?) -> ())? = nil
	local running = true
	local progListenersBound = false
	local popupBridgeConn: any = nil

	local cachedProfile: any = nil
	local cachedLootSlots: { [number]: any } = {}
	local cachedAvailLoot: any = nil
	local selectedStat = "ALL"
	local targetPointAgent = "AUTO"
	local cratePriority = "HIGHEST"
	local autoUpgradeEnabled = false
	local autoCratesEnabled = false
	local autoTurboCratesEnabled = false
	local instantSkipAnimEnabled = false
	local autoPickPointEnabled = true
	local autoAugmentClaimEnabled = false
	local lastUpgradeAt = 0
	local lastCrateActionAt = 0
	local lastAutoPickAt = 0
	local lastAugmentClaimAt = 0
	local lastErrorToastAt = 0
	local lastPopupResultAt = 0
	local lastDataSyncAt = 0
	local hourglassWaitUntil = 0
	local lastTurboNotifyAt = 0
	local openAllInFlightUntil = 0
	local highestKnownSlot = 6
	local rejectedLockedSlots: { [number]: number } = {}
	local turboStepScheduled = false
	local openBusyUntil = 0
	local openInFlightAt: { [number]: number } = {}
	local pickInFlightAt: { [number]: number } = {}
	local manualOpenSeqRunning = false
	local scheduleTurboStep: () -> ()

	local CRATE_TIER_ORDER = {
		SpecialCrate = 6,
		BoomCrate = 5,
		RiftCrate = 4,
		FreshLoot = 3,
		ScrapCrate = 2,
		TutorialCrate = 1,
	}

	local function getStatOrder(): { string }
		local pveData = GameBridge:GetSharedData("PVE/ProgressionPVE")
		if type(pveData) == "table" and type(pveData.UpgradeOrder) == "table" then
			return pveData.UpgradeOrder
		end
		return {
			"MaxHealth",
			"Damage",
			"Speed",
			"Recover",
			"Cooldown",
			"AwakeningGain",
			"AwakeningDuration",
			"AugmentChoices",
			"Respawn",
		}
	end

	local function getCurrentProfile(): any
		local pveCtrl = GameBridge:GetController("PVE/PVEProgressionController", false)
		if type(pveCtrl) == "table" and type(pveCtrl.Store) == "table" and type(pveCtrl.Store.GetState) == "function" then
			local ok, st = pcall(function()
				return pveCtrl.Store:GetState()
			end)
			if ok and type(st) == "table" and type(st.profile) == "table" then
				cachedProfile = st.profile
			end
		end
		return cachedProfile
	end

	local function getPvECoins(): number
		local prof = getCurrentProfile()
		if type(prof) == "table" and type(prof.pveCoins) == "number" then
			return prof.pveCoins
		end
		local pdCoins = GameBridge:GetDataKey("PvE/PvECoins")
		return type(pdCoins) == "number" and pdCoins or 0
	end

	local function getGems(): number
		local g = GameBridge:GetDataKey("Gems")
		return type(g) == "number" and g or 0
	end

	local function firePopup(payload: any): boolean
		local progCtrl = GameBridge:GetController("Progression/ProgressionController", false)
		if type(progCtrl) == "table" and type(progCtrl.Bridge) == "table" and type(progCtrl.Bridge.Fire) == "function" then
			local ok = pcall(function()
				progCtrl.Bridge:Fire(payload)
			end)
			if ok then
				return true
			end
		end
		return GameBridge:FireClientBridge("Popup", payload)
	end

	local function ensurePopupListener()
		if GameBridge:IsUiBuildMode() or popupBridgeConn ~= nil or not running then
			return
		end
		pcall(function()
			local progCtrl = GameBridge:GetController("Progression/ProgressionController", false)
			local bridge = (type(progCtrl) == "table" and progCtrl.Bridge) or GameBridge:GetClientBridge("Popup")
			if bridge and type(bridge.Connect) == "function" then
				popupBridgeConn = bridge:Connect(function(pkt)
					if not running or type(pkt) ~= "table" then
						return
					end
					if pkt.Type == "LootProgressionResult" then
						openBusyUntil = 0
						if type(pkt.LootSlots) == "table" then
							lastPopupResultAt = os.clock()
							for k, v in pairs(pkt.LootSlots) do
								local slotNum: number? = nil
								if type(k) == "number" then
									slotNum = math.floor(k)
								elseif type(k) == "string" then
									local m = string.match(k, "^Slot(%d+)$") or string.match(k, "^(%d+)$")
									if m then
										slotNum = tonumber(m)
									end
								end
								if slotNum and slotNum >= 1 then
									if slotNum > highestKnownSlot then
										highestKnownSlot = slotNum
									end
									cachedLootSlots[slotNum] = v
								end
							end
						end
						if type(pkt.AvailableLoot) == "table" then
							lastPopupResultAt = os.clock()
							cachedAvailLoot = pkt.AvailableLoot
						end
						if pkt.OpenedSlot ~= nil then
							openInFlightAt[pkt.OpenedSlot] = nil
						end
						if pkt.PickedSlot ~= nil then
							pickInFlightAt[pkt.PickedSlot] = nil
							openInFlightAt[pkt.PickedSlot] = nil
						end
						if pkt.Success == false and pkt.Slot ~= nil and type(pkt.Reason) == "string" and string.find(string.lower(pkt.Reason), "lock", 1, true) then
							local lockedIdx = tonumber(pkt.Slot)
							if lockedIdx then
								rejectedLockedSlots[lockedIdx] = os.clock() + 30
							end
						end
						if pkt.ItemUse ~= nil then
							hourglassWaitUntil = 0
							local nowToast = os.clock()
							if notifyCb and (not autoTurboCratesEnabled or nowToast - lastTurboNotifyAt >= 2.0) then
								lastTurboNotifyAt = nowToast
								if type(pkt.UsedItem) == "table" then
									local nSlots = type(pkt.UsedItem.Slots) == "table" and #pkt.UsedItem.Slots or 0
									notifyCb("Cursed Hourglass", string.format("Shortened timers on %d crate(s)", nSlots), Color3.fromRGB(52, 211, 153), 2.5)
								elseif not autoTurboCratesEnabled and type(pkt.Reason) == "string" and pkt.Reason ~= "" then
									notifyCb("Cursed Hourglass", pkt.Reason, Color3.fromRGB(251, 191, 36), 2.5)
								end
							end
						end
						if pkt.Success and pkt.OpenedSlot ~= nil and type(pkt.Reward) == "table" then
							local bonus = pkt.Reward.Bonus
							if type(bonus) == "table" and bonus.Pick == true and (autoPickPointEnabled or autoTurboCratesEnabled or instantSkipAnimEnabled) then
								local pickSlot = pkt.OpenedSlot
								task.spawn(function()
									if running and (autoPickPointEnabled or autoTurboCratesEnabled or instantSkipAnimEnabled) then
										ProgMod:ClaimPendingPoints(pickSlot, true)
									end
								end)
							end
						end
						if (autoTurboCratesEnabled or instantSkipAnimEnabled) and scheduleTurboStep then
							scheduleTurboStep()
						end
					end
				end)
			end
		end)
	end

	local dataSyncBound = false
	local function bindListeners()
		if not dataSyncBound then
			dataSyncBound = true
			GameBridge:OnPlayerDataUpdated(function(pathVal)
				if not running then
					return
				end
				if pathVal == nil or type(pathVal) ~= "string" or pathVal == "LootBoxes" or pathVal == "LootItems" or pathVal == "BonusLootSlots" or string.find(pathVal, "Loot", 1, true) then
					lastDataSyncAt = os.clock()
					if pathVal == nil or pathVal == "LootBoxes" or pathVal == "LootItems" then
						hourglassWaitUntil = 0
					end
					if (autoTurboCratesEnabled or instantSkipAnimEnabled) and scheduleTurboStep then
						scheduleTurboStep()
					end
				end
			end)
		end
		if not progListenersBound then
			local net = GameBridge:GetNetwork("PVEProgression")
			if type(net) == "table" then
				progListenersBound = true
				pcall(function()
					if net.ProfileSnapshot and type(net.ProfileSnapshot.listen) == "function" then
						net.ProfileSnapshot.listen(function(snap)
							if running and type(snap) == "table" then
								cachedProfile = snap
							end
						end)
					end
					if net.Error and type(net.Error.listen) == "function" then
						net.Error.listen(function(errPkt)
							if not running or type(errPkt) ~= "table" then
								return
							end
							local now = os.clock()
							if notifyCb and (now - lastErrorToastAt >= 1.5) then
								lastErrorToastAt = now
								local statNote = errPkt.stat and (" (" .. tostring(errPkt.stat) .. ")") or ""
								notifyCb("PVE Upgrade", tostring(errPkt.code or "Error") .. statNote, Color3.fromRGB(248, 113, 113), 3)
							end
						end)
					end
					if net.RequestProfile and type(net.RequestProfile.send) == "function" then
						pcall(net.RequestProfile.send)
					end
				end)
			end
		end
		ensurePopupListener()
	end

	function ProgMod:SetNotifyCallback(cb)
		notifyCb = cb
	end

	function ProgMod:SetSelectedStat(statKey: string)
		selectedStat = (type(statKey) == "string" and statKey ~= "") and statKey or "ALL"
	end

	function ProgMod:GetSelectedStat(): string
		return selectedStat
	end

	function ProgMod:SetPointTargetAgent(agentOrAuto: string)
		targetPointAgent = (type(agentOrAuto) == "string" and agentOrAuto ~= "") and agentOrAuto or "AUTO"
	end

	function ProgMod:GetPointTargetAgent(): string
		return targetPointAgent
	end

	function ProgMod:SetCratePriority(prio: string)
		cratePriority = (type(prio) == "string" and prio ~= "") and prio or "HIGHEST"
	end

	function ProgMod:GetCratePriority(): string
		return cratePriority
	end

	function ProgMod:SetAutoUpgrade(enabled: boolean)
		autoUpgradeEnabled = enabled == true
	end

	function ProgMod:SetAutoCrates(enabled: boolean)
		autoCratesEnabled = enabled == true
	end

	function ProgMod:SetAutoTurboCrates(enabled: boolean)
		autoTurboCratesEnabled = enabled == true
		if autoTurboCratesEnabled and scheduleTurboStep then
			scheduleTurboStep()
		end
	end

	function ProgMod:SetAutoChestFarm(enabled: boolean)
		local on = (enabled == true)
		autoCratesEnabled = false
		autoTurboCratesEnabled = on
		instantSkipAnimEnabled = on
		autoPickPointEnabled = on
		if on then
			if scheduleTurboStep then
				scheduleTurboStep()
			end
		else
			openAllInFlightUntil = 0
			hourglassWaitUntil = 0
		end
	end

	function ProgMod:SetInstantSkipCrateAnim(enabled: boolean)
		instantSkipAnimEnabled = enabled == true
		if instantSkipAnimEnabled and scheduleTurboStep then
			scheduleTurboStep()
		end
	end

	function ProgMod:SetAutoPickPoint(enabled: boolean)
		autoPickPointEnabled = enabled == true
	end

	function ProgMod:SetAutoAugmentClaim(enabled: boolean)
		autoAugmentClaimEnabled = enabled == true
	end

	function ProgMod:GetPointAgentOptions(): ({ string }, { [string]: string }, { [string]: string })
		local labels = { "Equipped Character (Auto)" }
		local labelToId: { [string]: string } = { ["Equipped Character (Auto)"] = "AUTO" }
		local idToLabel: { [string]: string } = { AUTO = "Equipped Character (Auto)" }
		local progAgents = GameBridge:GetSharedData("Progression/ProgressionAgents")
		if type(progAgents) == "table" and type(progAgents.List) == "function" then
			local okL, list = pcall(progAgents.List)
			if okL and type(list) == "table" then
				for _, item in ipairs(list) do
					local name: string? = nil
					local disp: string? = nil
					if type(item) == "table" and type(item.Name) == "string" then
						name = item.Name
						disp = type(item.DisplayName) == "string" and item.DisplayName or item.Name
					elseif type(item) == "string" then
						name = item
						disp = item
					end
					if name and name ~= "" and not idToLabel[name] then
						local lbl = string.format("%s [%s]", tostring(disp or name), name)
						table.insert(labels, lbl)
						labelToId[lbl] = name
						idToLabel[name] = lbl
					end
				end
			end
		end
		if #labels == 1 then
			for _, pair in ipairs({
				{ Id = "Gojo", Label = "The Honored One [Gojo]" },
				{ Id = "Sukuna", Label = "The King of Curses [Sukuna]" },
				{ Id = "Megumi", Label = "Shadow Prodigy [Megumi]" },
			}) do
				table.insert(labels, pair.Label)
				labelToId[pair.Label] = pair.Id
				idToLabel[pair.Id] = pair.Label
			end
		end
		return labels, labelToId, idToLabel
	end

	function ProgMod:GetCrateTypeOptions(): ({ string }, { [string]: string }, { [string]: string })
		local labels = { "Highest Tier First (Auto)", "Lowest Tier First" }
		local labelToId: { [string]: string } = {
			["Highest Tier First (Auto)"] = "HIGHEST",
			["Lowest Tier First"] = "LOWEST",
		}
		local idToLabel: { [string]: string } = {
			HIGHEST = "Highest Tier First (Auto)",
			LOWEST = "Lowest Tier First",
		}
		local lootData = GameBridge:GetSharedData("Progression/LootData")
		local orderedIds = { "SpecialCrate", "BoomCrate", "RiftCrate", "FreshLoot", "ScrapCrate", "TutorialCrate" }
		for _, id in ipairs(orderedIds) do
			local info = type(lootData) == "table" and lootData[id]
			local disp = (type(info) == "table" and type(info.DisplayName) == "string") and info.DisplayName or id
			local lbl = string.format("%s [%s]", disp, id)
			table.insert(labels, lbl)
			labelToId[lbl] = id
			idToLabel[id] = lbl
		end
		return labels, labelToId, idToLabel
	end

	function ProgMod:GetCurrentPointAgent(): (string?, boolean)
		if type(targetPointAgent) == "string" and targetPointAgent ~= "" and targetPointAgent ~= "AUTO" then
			return targetPointAgent, false
		end

		local lp = Players.LocalPlayer
		local ac = GameBridge:GetController("Agent/AgentController", false)
		local acAgent = (type(ac) == "table" and type(ac.CurrentAgent) == "string") and ac.CurrentAgent or nil
		local rawAgent = GameBridge:GetDataKey("Agent")
			or acAgent
			or (lp and lp:GetAttribute("Agent"))
			or (lp and lp.Character and lp.Character:GetAttribute("Agent"))

		local progAgents = GameBridge:GetSharedData("Progression/ProgressionAgents")
		local validList: any = nil
		if type(progAgents) == "table" and type(progAgents.List) == "function" then
			local okL, resL = pcall(progAgents.List)
			if okL and type(resL) == "table" and #resL > 0 then
				validList = resL
			end
		end

		if type(rawAgent) == "string" and rawAgent ~= "" then
			if type(progAgents) == "table" and type(progAgents.IsValid) == "function" then
				local okV, isValid = pcall(progAgents.IsValid, rawAgent)
				if okV and isValid == true then
					return rawAgent, false
				end
			elseif not validList then
				return rawAgent, false
			end
			if type(validList) == "table" then
				for _, item in ipairs(validList) do
					local name = (type(item) == "table" and item.Name) or (type(item) == "string" and item)
					if name == rawAgent then
						return rawAgent, false
					end
				end
			end
		end

		if type(validList) == "table" then
			local first = validList[1]
			local firstName = (type(first) == "table" and type(first.Name) == "string" and first.Name)
				or (type(first) == "string" and first)
			if firstName and firstName ~= "" then
				return firstName, true
			end
		end
		return "Gojo", true
	end

	function ProgMod:GetStatOptions(): ({ string }, { [string]: string }, { [string]: string })
		local pveData = GameBridge:GetSharedData("PVE/ProgressionPVE")
		local labels = { "ALL (Cheapest First)" }
		local map: { [string]: string } = { ["ALL (Cheapest First)"] = "ALL" }
		local idToLabel: { [string]: string } = { ALL = "ALL (Cheapest First)" }
		local upgradesTbl = (type(pveData) == "table" and type(pveData.Upgrades) == "table") and pveData.Upgrades or nil
		for _, statKey in ipairs(getStatOrder()) do
			if type(statKey) == "string" and statKey ~= "" then
				local upg = upgradesTbl and upgradesTbl[statKey]
				local disp = (type(upg) == "table" and type(upg.DisplayName) == "string") and upg.DisplayName or statKey
				local lbl = string.format("%s [%s]", disp, statKey)
				table.insert(labels, lbl)
				map[lbl] = statKey
				idToLabel[statKey] = lbl
			end
		end
		return labels, map, idToLabel
	end

	function ProgMod:PickCheapestStat(profile: any?): (string?, number?)
		local pveData = GameBridge:GetSharedData("PVE/ProgressionPVE")
		if type(pveData) ~= "table" or type(pveData.GetUpgradeCost) ~= "function" then
			return nil, nil
		end
		local alloc = (type(profile) == "table" and type(profile.statAllocations) == "table") and profile.statAllocations or {}
		local bestStat: string? = nil
		local bestCost = math.huge
		for _, statKey in ipairs(getStatOrder()) do
			local lvl = tonumber(alloc[statKey]) or 0
			local okC, cost = pcall(pveData.GetUpgradeCost, statKey, lvl)
			if okC and type(cost) == "number" and cost < bestCost then
				bestCost = cost
				bestStat = statKey
			end
		end
		if bestStat then
			return bestStat, bestCost
		end
		return nil, nil
	end

	function ProgMod:BuyUpgrade(statOverride: string?): (boolean, string)
		local net = GameBridge:GetNetwork("PVEProgression")
		if type(net) ~= "table" or not net.BuyUpgrade or type(net.BuyUpgrade.send) ~= "function" then
			return false, "PVEProgression network unavailable"
		end
		local prof = getCurrentProfile()
		local pveData = GameBridge:GetSharedData("PVE/ProgressionPVE")
		local targetStat = statOverride or selectedStat
		local cost: number? = nil

		if targetStat == "ALL" then
			local picked, pickedCost = self:PickCheapestStat(prof)
			if not picked then
				return false, prof and "All upgrades maxed or profile unavailable" or "Requesting profile first (step near Vendor or playtest)"
			end
			targetStat = picked
			cost = pickedCost
		elseif type(pveData) == "table" and type(pveData.GetUpgradeCost) == "function" and type(prof) == "table" and type(prof.statAllocations) == "table" then
			local lvl = tonumber(prof.statAllocations[targetStat]) or 0
			local okC, c = pcall(pveData.GetUpgradeCost, targetStat, lvl)
			if okC then
				cost = c
				if not cost then
					return false, tostring(targetStat) .. " is already maxed"
				end
			end
		end

		local coins = getPvECoins()
		if prof and type(cost) == "number" and coins < cost then
			return false, string.format("Need %d PvE Coins (have %d) for %s", cost, math.floor(coins), tostring(targetStat))
		end

		local ok, err = pcall(function()
			net.BuyUpgrade.send({ stat = targetStat })
		end)
		if not ok then
			return false, tostring(err)
		end
		return true, "Requested upgrade: " .. tostring(targetStat)
	end

	function ProgMod:RefreshProfile()
		local net = GameBridge:GetNetwork("PVEProgression")
		if type(net) == "table" and net.RequestProfile and type(net.RequestProfile.send) == "function" then
			pcall(net.RequestProfile.send)
		end
	end

	local function tryOpenUpgradeVendorCtrl(pveCtrl: any): boolean
		if type(pveCtrl) == "table" and type(pveCtrl.Open) == "function" and pveCtrl.Interface ~= nil and pveCtrl.Store ~= nil then
			local ok = pcall(function()
				pveCtrl:Open()
			end)
			return ok
		end
		return false
	end

	function ProgMod:OpenUpgradeVendorUI(): (boolean, string)
		if tryOpenUpgradeVendorCtrl(GameBridge:GetCachedController("PVE/PVEProgressionController", false)) then
			return true, "Opened Upgrade Vendor UI"
		end
		local prompt = GameBridge:FindScriptablePrompt({ "UpgradeVendorPrompt" })
		if prompt then
			local okP, msgP = GameBridge:TriggerPrompt(prompt)
			if okP then
				return true, msgP
			end
		end
		local okGui, guiName = GameBridge:EnablePlayerGuiFallback({ "PVEProgression", "UpgradeVendor" })
		if okGui then
			self:RefreshProfile()
			return true, "Opened Vendor UI (" .. tostring(guiName) .. ")"
		end
		if tryOpenUpgradeVendorCtrl(GameBridge:TryRequireControllerTimed("PVE/PVEProgressionController", false, 0.3)) then
			return true, "Opened Upgrade Vendor UI"
		end
		return false, "UpgradeVendor unavailable"
	end

	local function tryOpenLootChestCtrl(progCtrl: any): boolean
		if type(progCtrl) ~= "table" then
			return false
		end
		if type(progCtrl.OpenLoot) == "function" then
			local ok = pcall(function()
				progCtrl:OpenLoot()
			end)
			if ok then
				return true
			end
		end
		if type(progCtrl.LootInterface) == "table" and type(progCtrl.LootInterface.Show) == "function" then
			local okShow = pcall(function()
				progCtrl.LootInterface:Show()
			end)
			if okShow then
				return true
			end
		end
		return false
	end

	function ProgMod:OpenLootChestUI(): (boolean, string)
		if tryOpenLootChestCtrl(GameBridge:GetCachedController("Progression/ProgressionController", false)) then
			return true, "Opened Loot Chest UI"
		end
		local prompt = GameBridge:FindScriptablePrompt({ "LootChestPrompt" })
		if prompt then
			local okP, msgP = GameBridge:TriggerPrompt(prompt)
			if okP then
				return true, msgP
			end
		end
		local okGui, guiName = GameBridge:EnablePlayerGuiFallback({ "Loot", "LootChest" })
		if okGui then
			return true, "Opened Loot UI (" .. tostring(guiName) .. ")"
		end
		if tryOpenLootChestCtrl(GameBridge:TryRequireControllerTimed("Progression/ProgressionController", false, 0.3)) then
			return true, "Opened Loot Chest UI"
		end
		return false, "LootChest unavailable"
	end

	local function parseSlotIndex(key: any): number?
		if type(key) == "number" then
			return math.floor(key)
		elseif type(key) == "string" then
			local m = string.match(key, "^Slot(%d+)$") or string.match(key, "^(%d+)$")
			if m then
				return tonumber(m)
			end
		end
		return nil
	end

	local function resolveUiElementText(inst: Instance): string
		if inst:IsA("TextButton") or inst:IsA("TextLabel") then
			local direct = inst.Text
			if type(direct) == "string" and direct ~= "" then
				return direct
			end
		end
		for _, desc in ipairs(inst:GetDescendants()) do
			if desc:IsA("TextLabel") and type(desc.Text) == "string" and desc.Text ~= "" then
				return desc.Text
			end
		end
		return ""
	end

	local function isGuiChainVisible(inst: Instance, stopAt: Instance?): boolean
		local cur: Instance? = inst
		while cur and cur ~= stopAt do
			if cur:IsA("GuiObject") and not cur.Visible then
				return false
			elseif cur:IsA("LayerCollector") and not cur.Enabled then
				return false
			end
			cur = cur.Parent
		end
		return true
	end

	local function findLootScreenGui(): Instance?
		local lp = Players.LocalPlayer
		local pg = lp and lp:FindFirstChild("PlayerGui")
		if not pg then
			return nil
		end
		for _, ch in ipairs(pg:GetChildren()) do
			if ch:IsA("ScreenGui") and (ch.Name == "Loot" or ch.Name == "LootChest") then
				return ch
			end
		end
		for _, ch in ipairs(pg:GetChildren()) do
			if ch:IsA("ScreenGui") then
				local lo = string.lower(ch.Name)
				if string.find(lo, "loot", 1, true) then
					return ch
				end
			end
		end
		return nil
	end

	local function fireGuiButton(btn: GuiButton?): boolean
		if not btn then
			return false
		end
		local fired = false
		pcall(function()
			local g = getgenv and getgenv()
			local fs = (type(g) == "table" and g.firesignal) or rawget(_G, "firesignal")
			if type(fs) == "function" then
				pcall(fs, btn.Activated)
				pcall(fs, btn.MouseButton1Click)
				fired = true
			end
		end)
		if fired then
			return true
		end
		pcall(function()
			local g = getgenv and getgenv()
			local gc = (type(g) == "table" and g.getconnections) or rawget(_G, "getconnections")
			if type(gc) == "function" then
				for _, sig in ipairs({ btn.Activated, btn.MouseButton1Click }) do
					local okC, conns = pcall(gc, sig)
					if okC and type(conns) == "table" then
						for _, conn in ipairs(conns) do
							if type(conn.Fire) == "function" then
								pcall(conn.Fire, conn)
								fired = true
							elseif type(conn.Function) == "function" then
								task.spawn(conn.Function)
								fired = true
							end
						end
					end
				end
			end
		end)
		return fired
	end

	local function findLootGuiButton(lootGui: Instance?, matchPattern: string): GuiButton?
		if not lootGui then
			return nil
		end
		for _, desc in ipairs(lootGui:GetDescendants()) do
			if desc:IsA("GuiButton") and desc.Active ~= false and isGuiChainVisible(desc, lootGui) then
				local txt = string.lower((resolveUiElementText(desc):gsub("^%s+", ""):gsub("%s+$", "")))
				if txt ~= "" and string.find(txt, matchPattern) then
					return desc
				end
			end
		end
		return nil
	end

	local function inspectLootGuiSlots(lootGui: Instance?): ({ [number]: boolean }, { [number]: GuiButton })
		local uiLocked: { [number]: boolean } = {}
		local uiInsertBtns: { [number]: GuiButton } = {}
		if not lootGui or not isGuiChainVisible(lootGui, nil) then
			return uiLocked, uiInsertBtns
		end
		for _, desc in ipairs(lootGui:GetDescendants()) do
			local slotIdx = parseSlotIndex(desc.Name)
			if slotIdx and slotIdx >= 1 and slotIdx <= 12 and desc:IsA("GuiObject") and desc.Visible then
				local sawInsertBtn: GuiButton? = nil
				local sawUnlockText = false
				local sawActionText = false
				for _, childDesc in ipairs(desc:GetDescendants()) do
					if childDesc:IsA("GuiButton") and isGuiChainVisible(childDesc, desc) then
						local t = string.lower(resolveUiElementText(childDesc))
						if string.find(t, "insert", 1, true) then
							sawInsertBtn = childDesc
							sawActionText = true
						elseif string.find(t, "unlock", 1, true) then
							sawUnlockText = true
						elseif string.find(t, "open", 1, true) then
							sawActionText = true
						end
					elseif childDesc:IsA("TextLabel") and isGuiChainVisible(childDesc, desc) then
						local t = string.lower(childDesc.Text or "")
						if string.find(t, "unlock", 1, true) then
							sawUnlockText = true
						elseif string.find(t, "open", 1, true) or string.find(t, "pick", 1, true) then
							sawActionText = true
						end
					end
				end
				if sawInsertBtn then
					uiInsertBtns[slotIdx] = sawInsertBtn
					uiLocked[slotIdx] = false
				elseif sawUnlockText then
					uiLocked[slotIdx] = true
				elseif sawActionText then
					uiLocked[slotIdx] = false
				end
				if slotIdx > highestKnownSlot then
					highestKnownSlot = slotIdx
				end
			end
		end
		return uiLocked, uiInsertBtns
	end

	local function getLootSnapshot()
		local progCtrl = GameBridge:GetController("Progression/ProgressionController", false)
		local storeState: any = nil
		if type(progCtrl) == "table" and type(progCtrl.LootStore) == "table" and type(progCtrl.LootStore.GetState) == "function" then
			local okSt, st = pcall(function()
				return progCtrl.LootStore:GetState()
			end)
			if okSt and type(st) == "table" then
				storeState = st
			end
		end

		local lootBoxes = GameBridge:GetDataKey("LootBoxes")
		local lootSlotsMod = GameBridge:GetSharedData("Progression/LootSlots")
		local bonusSlots = GameBridge:GetDataKey("BonusLootSlots") or 0
		local modTotal = (type(lootSlotsMod) == "table" and type(lootSlotsMod.Total) == "number") and lootSlotsMod.Total or 0
		local unlockedVal: number? = nil
		if type(lootSlotsMod) == "table" and type(lootSlotsMod.Unlocked) == "function" then
			local okU, resU = pcall(lootSlotsMod.Unlocked, bonusSlots)
			if okU and type(resU) == "number" then
				unlockedVal = resU
			end
		end
		local fallbackTotal = math.max(6, modTotal, highestKnownSlot)
		local unlocked = unlockedVal
			or (storeState and tonumber(storeState.unlockedSlots))
			or math.clamp(2 + (tonumber(bonusSlots) or 0), 2, fallbackTotal)

		local pdSlots = (type(lootBoxes) == "table" and type(lootBoxes.LootSlots) == "table") and lootBoxes.LootSlots or nil
		local storeSlots = (storeState and type(storeState.lootSlots) == "table") and storeState.lootSlots or nil
		local preferPopupCache = (lastPopupResultAt > lastDataSyncAt) and (os.clock() - lastPopupResultAt <= 0.8)
		local lootGui = findLootScreenGui()
		local uiLocked, uiInsertBtns = inspectLootGuiSlots(lootGui)

		for _, tbl in ipairs({ pdSlots, storeSlots, cachedLootSlots }) do
			if type(tbl) == "table" then
				for k, _ in pairs(tbl) do
					local idx = parseSlotIndex(k)
					if idx and idx > highestKnownSlot then
						highestKnownSlot = idx
					end
				end
			end
		end
		local totalSlots = math.max(fallbackTotal, unlocked, highestKnownSlot)

		local emptySlots: { number } = {}
		local readyOpenSlots: { number } = {}
		local pendingPickSlots: { number } = {}
		local countingCount = 0
		local maxRemainingSec = 0
		local nowServer = math.floor(Workspace:GetServerTimeNow())
		local nowClock = os.clock()

		for i = 1, totalSlots do
			local slotData: any = nil
			if preferPopupCache and type(cachedLootSlots[i]) == "table" then
				slotData = table.clone(cachedLootSlots[i])
			end
			if not slotData and pdSlots then
				local rawPd = pdSlots["Slot" .. tostring(i)] or pdSlots[i]
				if type(rawPd) == "table" then
					slotData = table.clone(rawPd)
				end
			end
			if not slotData and storeSlots then
				local rawSt = storeSlots[i] or storeSlots["Slot" .. tostring(i)]
				if type(rawSt) == "table" then
					slotData = table.clone(rawSt)
				end
			elseif slotData and storeSlots then
				local rawSt = storeSlots[i] or storeSlots["Slot" .. tostring(i)]
				if type(rawSt) == "table" and rawSt.PointsPending == true and slotData.PointsPending == nil then
					slotData.PointsPending = true
				end
			end
			if not slotData and type(cachedLootSlots[i]) == "table" and (pdSlots == nil and storeSlots == nil) then
				slotData = cachedLootSlots[i]
			end

			if type(slotData) == "table" and type(slotData.Id) == "string" and slotData.Id ~= "" then
				if slotData.PointsPending == true then
					table.insert(pendingPickSlots, i)
				else
					local readyAt = tonumber(slotData.ReadyAt) or 0
					if slotData.Ready == true or readyAt <= nowServer then
						table.insert(readyOpenSlots, i)
					else
						countingCount += 1
						local rem = readyAt - nowServer
						if rem > maxRemainingSec then
							maxRemainingSec = rem
						end
					end
				end
			else
				local isLocked = (rejectedLockedSlots[i] ~= nil and nowClock < rejectedLockedSlots[i])
					or (uiLocked[i] == true)
					or (type(slotData) == "table" and slotData.Locked == true)
				if not isLocked then
					local definitelyUnlocked = (uiInsertBtns[i] ~= nil)
						or (i <= unlocked and uiLocked[i] ~= true)
						or (type(slotData) == "table" and slotData.Locked == false)
					if definitelyUnlocked then
						table.insert(emptySlots, i)
					end
				end
			end
		end

		local availList: { { Id: string, Count: number } } = {}
		local rawAvail = (preferPopupCache and type(cachedAvailLoot) == "table" and cachedAvailLoot)
			or (type(lootBoxes) == "table" and type(lootBoxes.AvailableLoot) == "table" and lootBoxes.AvailableLoot)
			or (storeState and type(storeState.availableLoot) == "table" and storeState.availableLoot)
			or (type(cachedAvailLoot) == "table" and cachedAvailLoot)
		if type(rawAvail) == "table" then
			for k, v in pairs(rawAvail) do
				if type(v) == "table" and type(v.Id) == "string" then
					local n = math.floor(tonumber(v.Count or v.Amount or v.Quantity) or 1)
					if n > 0 then
						table.insert(availList, { Id = v.Id, Count = n })
					end
				elseif type(k) == "string" then
					local n = math.floor(tonumber(v) or 0)
					if n > 0 then
						table.insert(availList, { Id = k, Count = n })
					end
				end
			end
		end

		return readyOpenSlots, pendingPickSlots, unlocked, emptySlots, availList, storeState, countingCount, maxRemainingSec
	end

	function ProgMod:GetHourglassCount(): number
		local lootItemsMod = GameBridge:GetSharedData("Progression/LootItems")
		local path = (type(lootItemsMod) == "table" and type(lootItemsMod.Path) == "string") and lootItemsMod.Path or "LootItems"
		local rawItems = GameBridge:GetDataKey(path)
		if type(lootItemsMod) == "table" and type(lootItemsMod.Count) == "function" then
			local okC, cnt = pcall(lootItemsMod.Count, rawItems, "CursedHourglass")
			if okC and type(cnt) == "number" then
				return cnt
			end
		end
		if type(rawItems) == "table" and type(rawItems.CursedHourglass) == "number" then
			return math.max(0, math.floor(rawItems.CursedHourglass))
		end
		return 0
	end

	function ProgMod:UseHourglassBurst(finishAll: boolean?): (boolean, string)
		ensurePopupListener()
		local count = self:GetHourglassCount()
		if count <= 0 then
			return false, "No Cursed Hourglass in inventory"
		end
		local _, _, _, _, _, _, countingCount, maxRemainingSec = getLootSnapshot()
		if countingCount <= 0 or maxRemainingSec <= 0 then
			return false, "No crates currently counting down"
		end
		local needed = (finishAll == true) and math.max(1, math.ceil(maxRemainingSec / 1800)) or 1
		local toSend = math.min(count, needed)
		local sent = 0
		for _ = 1, toSend do
			if firePopup({
				Type = "LootItemUse",
				Item = "CursedHourglass",
			}) then
				sent += 1
			else
				break
			end
		end
		if sent > 0 then
			hourglassWaitUntil = os.clock() + 0.32
			return true, string.format("Used %dx Cursed Hourglass (-%dm on %d crate)", sent, sent * 30, countingCount)
		end
		return false, "Popup bridge unavailable"
	end

	function ProgMod:UseCursedHourglass(): (boolean, string)
		return self:UseHourglassBurst(false)
	end

	local function getOpenQueueMod(): any
		return GameBridge:GetCachedController("Progression/OpenQueue", false)
			or GameBridge:TryRequireControllerTimed("Progression/OpenQueue", false, 0.2)
	end

	local function getRevealWorldMod(): any
		return GameBridge:GetCachedController("Progression/RevealWorld", false)
			or GameBridge:TryRequireControllerTimed("Progression/RevealWorld", false, 0.2)
	end

	function ProgMod:SkipRevealAnimation(): (boolean, boolean)
		local skipped = false
		local waitingBatch = false
		local progCtrl = GameBridge:GetCachedController("Progression/ProgressionController", false)
		local storeState = (type(progCtrl) == "table" and type(progCtrl.LootStore) == "table" and type(progCtrl.LootStore.GetState) == "function")
			and progCtrl.LootStore:GetState()
			or nil
		local lootGui = findLootScreenGui()
		local oq = getOpenQueueMod()
		local isBusy = type(oq) == "table" and type(oq.Busy) == "function" and oq.Busy() == true
		local isRevealTable = type(storeState) == "table" and type(storeState.reveal) == "table"
		local isRevealOpen = type(storeState) == "table" and (storeState.revealOpen == true or isRevealTable)
		local isSummary = isRevealTable and storeState.reveal.Summary == true

		-- First always fire SKIP & GIVE POINT on active reveal so OpenAll jumps to Summary and claims points
		if isBusy or isRevealOpen then
			if type(storeState) == "table" and type(storeState.skipQueue) == "function" then
				pcall(storeState.skipQueue)
			end
			local skipBtn = findLootGuiButton(lootGui, "^skip$")
			if skipBtn then
				fireGuiButton(skipBtn)
			end
			local giveBtn = findLootGuiButton(lootGui, "give%s*point")
			if giveBtn then
				fireGuiButton(giveBtn)
			end

			local readyNow = getLootSnapshot()
			local stillBatchOpening = isBusy and not isSummary and #readyNow > 0 and os.clock() < openAllInFlightUntil
			if stillBatchOpening then
				-- Keep OpenAll batch running while skipping animations until Summary renders
				waitingBatch = true
				return false, true
			end

			skipped = true
			openAllInFlightUntil = 0
			if type(storeState) == "table" and type(storeState.collectReveal) == "function" then
				pcall(storeState.collectReveal, "Close")
			end
			local collectBtn = findLootGuiButton(lootGui, "^collect$")
			if collectBtn then
				fireGuiButton(collectBtn)
			end
			if type(oq) == "table" and type(oq.Cancel) == "function" then
				pcall(oq.Cancel)
			end
			if type(progCtrl) == "table" and type(progCtrl.LootStore) == "table" and type(progCtrl.LootStore.SetState) == "function" then
				pcall(function()
					progCtrl.LootStore:SetState({
						revealOpen = false,
						reveal = false,
						usingItem = false,
					})
				end)
			end
			local rw = getRevealWorldMod()
			if type(rw) == "table" and type(rw.End) == "function" then
				pcall(rw.End)
			end
		end
		return skipped, waitingBatch
	end

	function ProgMod:GetLootSummary(): (number, number, { number }, { { Id: string, Count: number } }, number, number)
		local readyOpenSlots, pendingPickSlots, unlocked, emptySlots, availList, _, countingCount = getLootSnapshot()
		return #readyOpenSlots, unlocked, emptySlots, availList, #pendingPickSlots, countingCount
	end

	function ProgMod:ClaimPendingPoints(slotOnly: number?, silent: boolean?): (boolean, string)
		ensurePopupListener()
		local targetAgent, isFallback = self:GetCurrentPointAgent()
		if not targetAgent or targetAgent == "" then
			return false, "Could not resolve target Character"
		end

		local _, pendingPickSlots = getLootSnapshot()
		local targetSlots: { number } = {}
		if type(slotOnly) == "number" then
			table.insert(targetSlots, slotOnly)
		else
			for _, s in ipairs(pendingPickSlots) do
				table.insert(targetSlots, s)
			end
		end

		if #targetSlots == 0 then
			return false, "No pending Points waiting in Loot"
		end

		local now = os.clock()
		local claimed = 0
		for _, slotIdx in ipairs(targetSlots) do
			if now - (pickInFlightAt[slotIdx] or 0) >= 0.25 then
				pickInFlightAt[slotIdx] = now
				local sent = firePopup({
					Type = "LootBoxPickAgent",
					Slot = slotIdx,
					Agent = targetAgent,
				})
				if sent then
					claimed += 1
				else
					pickInFlightAt[slotIdx] = nil
				end
			end
		end

		if claimed > 0 then
			local tag = isFallback and (targetAgent .. " [Fallback]") or targetAgent
			if not silent and notifyCb then
				notifyCb("Point Auto-Pick", string.format("Picked %s for %d pending slot(s)", tag, claimed), Color3.fromRGB(52, 211, 153), 2.5)
			end
			return true, string.format("Sent Point to %s (%d slot)", tag, claimed)
		end
		return false, "Point pick already in flight"
	end

	function ProgMod:OpenNextReadyCrate(allowAutoPick: boolean?): (boolean, string)
		ensurePopupListener()
		local readyOpenSlots, pendingPickSlots = getLootSnapshot()
		local doPick = (allowAutoPick == true) or autoPickPointEnabled

		local claimedCount = 0
		if #pendingPickSlots > 0 and doPick then
			local okClaim = self:ClaimPendingPoints(nil, true)
			if okClaim then
				claimedCount = #pendingPickSlots
			end
		end

		local now = os.clock()
		for _, slotIdx in ipairs(readyOpenSlots) do
			if now - (openInFlightAt[slotIdx] or 0) >= 2.2 then
				openInFlightAt[slotIdx] = now
				openBusyUntil = now + 2.0
				if firePopup({ Type = "LootBoxOpen", Slot = slotIdx }) then
					return true, string.format("Opened Slot %d", slotIdx)
				end
				openInFlightAt[slotIdx] = nil
				openBusyUntil = 0
			end
		end

		if claimedCount > 0 then
			return true, string.format("Claimed %d pending Point(s)", claimedCount)
		end
		if #pendingPickSlots > 0 then
			return false, string.format("%d slot(s) waiting for Point pick (use Claim Points)", #pendingPickSlots)
		end
		return false, "No ready crates to open"
	end

	local function fireOpenSlotsInstant(readySlots: { number }, allowAutoPick: boolean?): number
		local now = os.clock()
		local opened = 0
		for _, slotIdx in ipairs(readySlots) do
			if now - (openInFlightAt[slotIdx] or 0) >= 0.35 then
				openInFlightAt[slotIdx] = now
				if firePopup({ Type = "LootBoxOpen", Slot = slotIdx }) then
					opened += 1
				else
					openInFlightAt[slotIdx] = nil
				end
			end
		end
		if opened > 0 and (allowAutoPick == true or autoPickPointEnabled or autoTurboCratesEnabled or instantSkipAnimEnabled) then
			openBusyUntil = os.clock() + 0.2
		end
		return opened
	end

	local function triggerNativeOpenAll(storeState: any): (boolean, string)
		local lootGui = findLootScreenGui()
		local oq = getOpenQueueMod()
		local openAllBtn = findLootGuiButton(lootGui, "^open%s*all")
		if openAllBtn and fireGuiButton(openAllBtn) then
			local nowSt = (type(storeState) == "table" and storeState) or nil
			local progCtrl = GameBridge:GetCachedController("Progression/ProgressionController", false)
			if type(progCtrl) == "table" and type(progCtrl.LootStore) == "table" then
				nowSt = progCtrl.LootStore:GetState()
			end
			local busy = (type(oq) == "table" and type(oq.Busy) == "function" and oq.Busy() == true)
				or (type(nowSt) == "table" and nowSt.revealOpen == true)
			if busy then
				openAllInFlightUntil = os.clock() + 1.2
				if type(nowSt) == "table" and type(nowSt.skipQueue) == "function" then
					pcall(nowSt.skipQueue)
				end
				return true, "Triggered OPEN ALL button"
			end
		end
		if type(storeState) == "table" and type(storeState.openAll) == "function" then
			pcall(storeState.openAll)
			local progCtrl = GameBridge:GetCachedController("Progression/ProgressionController", false)
			local afterSt = (type(progCtrl) == "table" and type(progCtrl.LootStore) == "table") and progCtrl.LootStore:GetState() or storeState
			local busy = (type(oq) == "table" and type(oq.Busy) == "function" and oq.Busy() == true)
				or (type(afterSt) == "table" and afterSt.revealOpen == true)
			if busy then
				openAllInFlightUntil = os.clock() + 1.2
				if type(afterSt) == "table" and type(afterSt.skipQueue) == "function" then
					pcall(afterSt.skipQueue)
				end
				return true, "Triggered LootStore.openAll"
			end
		end
		return false, "native openAll inactive"
	end

	function ProgMod:OpenAllReadyInstant(allowAutoPick: boolean?): (boolean, string)
		ensurePopupListener()
		local _, waitingBatch = self:SkipRevealAnimation()
		if waitingBatch then
			return true, "OPEN ALL batch finishing + skipping reveal..."
		end

		local readyOpenSlots, pendingPickSlots, _, _, _, storeState = getLootSnapshot()
		local doPick = (allowAutoPick == true) or autoPickPointEnabled or autoTurboCratesEnabled or instantSkipAnimEnabled

		local claimedNow = 0
		if #pendingPickSlots > 0 and doPick then
			local okPick = self:ClaimPendingPoints(nil, true)
			if okPick then
				claimedNow = #pendingPickSlots
			end
		end

		local openAllBtn = findLootGuiButton(findLootScreenGui(), "^open%s*all")
		if #readyOpenSlots >= 2 or openAllBtn ~= nil then
			local okAll, allMsg = triggerNativeOpenAll(storeState)
			if okAll then
				if not autoTurboCratesEnabled and not instantSkipAnimEnabled then
					task.spawn(function()
						local deadline = os.clock() + 3.0
						while running and os.clock() < deadline do
							local doneSkip = self:SkipRevealAnimation()
							self:ClaimPendingPoints(nil, true)
							if doneSkip then
								task.wait(0.08)
								self:ClaimPendingPoints(nil, true)
								break
							end
							task.wait(0.06)
						end
					end)
				end
				return true, string.format("%s (%d crates)", allMsg, math.max(#readyOpenSlots, 2))
			end
		end

		if #readyOpenSlots == 0 then
			if claimedNow > 0 then
				return true, string.format("Claimed %d pending Point(s)", claimedNow)
			end
			if #pendingPickSlots > 0 then
				return false, string.format("%d Point(s) waiting — enable Auto Pick or click Claim Pending Points", #pendingPickSlots)
			end
			return false, "No ready crates to open"
		end

		local opened = fireOpenSlotsInstant(readyOpenSlots, doPick)
		local msgs: { string } = {}
		if claimedNow > 0 then
			table.insert(msgs, string.format("Claimed %d Point(s)", claimedNow))
		end
		if opened > 0 then
			table.insert(msgs, string.format("Instant-opened %d crate(s)", opened))
		end
		if #msgs > 0 then
			return true, table.concat(msgs, " | ")
		end
		return false, "Crates open in progress or bridge unavailable"
	end

	function ProgMod:OpenAllReadyCrates(): (boolean, string)
		return self:OpenAllReadyInstant(autoPickPointEnabled)
	end

	local function pickCrateByPriority(availList: { { Id: string, Count: number } }): string?
		if #availList == 0 then
			return nil
		end
		if cratePriority ~= "HIGHEST" and cratePriority ~= "LOWEST" then
			for _, item in ipairs(availList) do
				if item.Id == cratePriority then
					return item.Id
				end
			end
			return nil
		end
		local lootData = GameBridge:GetSharedData("Progression/LootData")
		local function crateScore(crateId: string): number
			if CRATE_TIER_ORDER[crateId] then
				return CRATE_TIER_ORDER[crateId] * 100000
			end
			local info = type(lootData) == "table" and lootData[crateId]
			if type(info) == "table" and type(info.OpenSeconds) == "number" then
				return info.OpenSeconds
			end
			return 0
		end
		local sorted = table.clone(availList)
		table.sort(sorted, function(a, b)
			local sa, sb = crateScore(a.Id), crateScore(b.Id)
			if sa == sb then
				return a.Id < b.Id
			end
			if cratePriority == "LOWEST" then
				return sa < sb
			end
			return sa > sb
		end)
		return sorted[1].Id
	end

	function ProgMod:InsertAllAvailableCrates(): (boolean, string)
		ensurePopupListener()
		local _, _, unlocked, emptySlots, availList = getLootSnapshot()
		if #emptySlots == 0 then
			return false, string.format("All %d unlocked slots are already full", unlocked)
		end
		if #availList == 0 then
			return false, "No available crates in bag"
		end

		local workingAvail: { { Id: string, Count: number } } = {}
		for _, entry in ipairs(availList) do
			if entry.Count > 0 then
				table.insert(workingAvail, { Id = entry.Id, Count = entry.Count })
			end
		end

		local inserted = 0
		local lastCrateId = ""
		for _, slotIdx in ipairs(emptySlots) do
			local nonEmpty = {}
			for _, item in ipairs(workingAvail) do
				if item.Count > 0 then
					table.insert(nonEmpty, item)
				end
			end
			if #nonEmpty == 0 then
				break
			end
			local crateId = pickCrateByPriority(nonEmpty)
			if not crateId then
				break
			end
			for _, item in ipairs(workingAvail) do
				if item.Id == crateId then
					item.Count -= 1
					break
				end
			end
			if firePopup({
				Type = "LootBoxInsert",
				Slot = slotIdx,
				Crate = crateId,
			}) then
				inserted += 1
				lastCrateId = crateId
			end
		end

		if inserted > 0 then
			return true, string.format("Filled %d/%d empty slot(s) (%s)", inserted, #emptySlots, lastCrateId)
		end
		return false, string.format("No matching %s crates or bridge unavailable", tostring(cratePriority))
	end

	function ProgMod:InsertAvailableCrate(): (boolean, string)
		return self:InsertAllAvailableCrates()
	end

	local function tryOpenAugmentIndexCtrl(menu: any): boolean
		if type(menu) == "table" and type(menu.Open) == "function" then
			return pcall(menu.Open) == true
		end
		return false
	end

	function ProgMod:OpenAugmentIndexUI(): (boolean, string)
		if tryOpenAugmentIndexCtrl(GameBridge:GetCachedController("PVE/AugmentIndex/Menu", false)) then
			return true, "Opened Augment Index"
		end
		local prompt = GameBridge:FindScriptablePrompt({ "AugmentIndexPrompt" })
		if prompt then
			local okP, msgP = GameBridge:TriggerPrompt(prompt)
			if okP then
				return true, msgP
			end
		end
		local okGui, guiName = GameBridge:EnablePlayerGuiFallback({ "AugmentIndex" })
		if okGui then
			return true, "Opened Augment Index (" .. tostring(guiName) .. ")"
		end
		if tryOpenAugmentIndexCtrl(GameBridge:TryRequireControllerTimed("PVE/AugmentIndex/Menu", false, 0.3)) then
			return true, "Opened Augment Index"
		end
		return false, "AugmentIndex unavailable"
	end

	function ProgMod:ClaimAllAugmentGems(): (boolean, string)
		local augData = GameBridge:GetSharedData("PVE/AugmentIndex")
		local idx = GameBridge:GetDataKey("PvE/AugmentIndex")
		if type(augData) ~= "table" or type(augData.Claimable) ~= "function" or type(idx) ~= "table" then
			return false, "Augment Index data not loaded"
		end
		local okC, list, gems = pcall(augData.Claimable, idx)
		if not okC or type(list) ~= "table" or #list == 0 then
			return false, "No claimable Augment Index gems"
		end
		local ok = GameBridge:FireClientBridge("AugmentIndex", { ClaimAll = true })
		return ok, ok and string.format("Claimed %d augment(s) (+%d Gems)", #list, tonumber(gems) or 0) or "Bridge unavailable"
	end

	function ProgMod:GetStatusText(): string
		local prof = getCurrentProfile()
		local readyCount, unlocked, emptySlots, availList, pendingCount, countingCount = self:GetLootSummary()
		local availCount = 0
		for _, item in ipairs(availList) do
			availCount += item.Count
		end
		local claimableAugs, claimableGems = 0, 0
		local augData = GameBridge:GetSharedData("PVE/AugmentIndex")
		local idx = GameBridge:GetDataKey("PvE/AugmentIndex")
		if type(augData) == "table" and type(augData.Claimable) == "function" and type(idx) == "table" then
			local okC, list, g = pcall(augData.Claimable, idx)
			if okC then
				claimableAugs = type(list) == "table" and #list or 0
				claimableGems = tonumber(g) or 0
			end
		end
		local totalLvls = 0
		local pveData = GameBridge:GetSharedData("PVE/ProgressionPVE")
		if type(pveData) == "table" and type(pveData.GetTotalLevels) == "function" and type(prof) == "table" and type(prof.statAllocations) == "table" then
			local okL, lvls = pcall(pveData.GetTotalLevels, prof.statAllocations)
			if okL and type(lvls) == "number" then
				totalLvls = lvls
			end
		end
		local pointAgent = self:GetCurrentPointAgent() or "?"
		local hgCount = self:GetHourglassCount()
		return string.format(
			"PvE Coins: %d | Gems: %d | Upgrades: %d | Point Char: %s\nCrates: %d Ready / %d Counting / %d Pending / %d Slots (%d Empty, %d Bag) | Hourglass: %d\nCrate Mode: %s | Augment Index Claimable: %d (+%d Gems)",
			math.floor(getPvECoins()),
			math.floor(getGems()),
			totalLvls,
			tostring(pointAgent),
			readyCount,
			countingCount,
			pendingCount,
			unlocked,
			#emptySlots,
			availCount,
			hgCount,
			tostring(cratePriority),
			claimableAugs,
			claimableGems
		)
	end

	local function runTurboOrInstantStep()
		if not running or GameBridge:IsUiBuildMode() then
			return
		end
		bindListeners()
		local now = os.clock()

		local cancelledReveal = false
		local waitingBatch = false
		if instantSkipAnimEnabled or autoTurboCratesEnabled then
			cancelledReveal, waitingBatch = ProgMod:SkipRevealAnimation()
		end

		local readyOpenSlots, pendingPickSlots, _, emptySlots, availList, storeState, countingCount, maxRemainingSec = getLootSnapshot()

		if #pendingPickSlots > 0 and (autoPickPointEnabled or autoTurboCratesEnabled or instantSkipAnimEnabled) then
			ProgMod:ClaimPendingPoints(nil, true)
		end

		local openAllBtnPresent = findLootGuiButton(findLootScreenGui(), "^open%s*all") ~= nil
		if not waitingBatch and (autoTurboCratesEnabled or cancelledReveal) and (#readyOpenSlots > 0 or openAllBtnPresent) then
			if #readyOpenSlots >= 2 or openAllBtnPresent then
				local okAll = triggerNativeOpenAll(storeState)
				if not okAll and #readyOpenSlots > 0 then
					fireOpenSlotsInstant(readyOpenSlots, true)
				end
			else
				fireOpenSlotsInstant(readyOpenSlots, true)
			end
		end

		if autoTurboCratesEnabled and not waitingBatch then
			if #emptySlots > 0 and #availList > 0 then
				ProgMod:InsertAllAvailableCrates()
			end
			if countingCount > 0 and maxRemainingSec > 0 and now >= hourglassWaitUntil then
				if ProgMod:GetHourglassCount() > 0 then
					ProgMod:UseHourglassBurst(true)
				end
			end
		end
	end

	scheduleTurboStep = function()
		if turboStepScheduled or not running then
			return
		end
		turboStepScheduled = true
		task.defer(function()
			turboStepScheduled = false
			if running and (autoTurboCratesEnabled or instantSkipAnimEnabled) then
				runTurboOrInstantStep()
			end
		end)
	end

	function ProgMod:BindListeners()
		bindListeners()
	end

	task.spawn(function()
		while running do
			task.wait((autoTurboCratesEnabled or instantSkipAnimEnabled) and 0.08 or 0.85)
			if not running then
				break
			end
			if not GameBridge:IsUiBuildMode() then
				bindListeners()
				local now = os.clock()
				if autoTurboCratesEnabled or instantSkipAnimEnabled then
					runTurboOrInstantStep()
				end
				if autoUpgradeEnabled and now - lastUpgradeAt >= 0.9 then
					lastUpgradeAt = now
					local prof = getCurrentProfile()
					if not prof then
						ProgMod:RefreshProfile()
					else
						local pveData = GameBridge:GetSharedData("PVE/ProgressionPVE")
						local target: string? = selectedStat
						local cost: number? = nil
						if target == "ALL" then
							target, cost = ProgMod:PickCheapestStat(prof)
						elseif type(pveData) == "table" and type(pveData.GetUpgradeCost) == "function" and type(prof.statAllocations) == "table" then
							local okC, c = pcall(pveData.GetUpgradeCost, target, prof.statAllocations[target] or 0)
							if okC then
								cost = c
							end
						end
						if target and type(cost) == "number" and getPvECoins() >= cost then
							ProgMod:BuyUpgrade(target)
						end
					end
				end
				if autoPickPointEnabled and not autoCratesEnabled and not autoTurboCratesEnabled and now - lastAutoPickAt >= 0.45 then
					lastAutoPickAt = now
					local _, _, _, _, pendingCount = ProgMod:GetLootSummary()
					if pendingCount > 0 then
						ProgMod:ClaimPendingPoints(nil, true)
					end
				end
				if autoCratesEnabled and not autoTurboCratesEnabled and now - lastCrateActionAt >= 0.6 then
					lastCrateActionAt = now
					local readyCount, _, emptySlots, availList, pendingCount = ProgMod:GetLootSummary()
					if pendingCount > 0 and autoPickPointEnabled then
						ProgMod:ClaimPendingPoints(nil, true)
					elseif readyCount > 0 then
						ProgMod:OpenAllReadyInstant(autoPickPointEnabled)
					elseif #emptySlots > 0 and #availList > 0 then
						ProgMod:InsertAllAvailableCrates()
					end
				end
				if autoAugmentClaimEnabled and now - lastAugmentClaimAt >= 2.0 then
					lastAugmentClaimAt = now
					local augData = GameBridge:GetSharedData("PVE/AugmentIndex")
					local idx = GameBridge:GetDataKey("PvE/AugmentIndex")
					if type(augData) == "table" and type(augData.Claimable) == "function" and type(idx) == "table" then
						local okC, list = pcall(augData.Claimable, idx)
						if okC and type(list) == "table" and #list > 0 then
							ProgMod:ClaimAllAugmentGems()
						end
					end
				end
			end
		end
	end)

	function ProgMod:Destroy()
		running = false
		if popupBridgeConn and type(popupBridgeConn.Disconnect) == "function" then
			pcall(function()
				popupBridgeConn:Disconnect()
			end)
			popupBridgeConn = nil
		end
	end

	return ProgMod
end)()

-- === MODULE: QuestsShopModule ===
local QuestsShop = (function()
	local Players = game:GetService("Players")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")

	local QSMod = {}
	local notifyCb: ((string, string, Color3?, number?) -> ())? = nil
	local running = true
	local questListenersBound = false
	local shopListenersBound = false
	local codeBridgeConn: any = nil

	local cachedQuests: { [string]: any } = {}
	local resumeAttemptAt: { [string]: number } = {}
	local autoQuestsEnabled = false
	local lastQuestScanAt = 0

	local FALLBACK_CODE_ERRORS = {
		used = "Code has already been redeemed.",
		err = "Couldn't redeem this code. Try again.",
		inv = "This code does not exist.",
		exp = "Code has expired.",
		ns = "Code is not yet available.",
		cons = "Code has reached its max uses.",
	}

	local EXCLUDED_SKILLTREE = {
		Dabura = true,
		Eso = true,
		FingerBearer = true,
		Kechizu = true,
		MahoragaTest = true,
		Malenia = true,
		MegaKnight = true,
		SeniorGojo = true,
		SeniorThukuna = true,
		Yuuji = true,
	}

	local function getQuestMap(): { [string]: any }
		local qc = GameBridge:GetController("Quest/QuestController", false)
		if type(qc) == "table" and type(qc.Quests) == "table" then
			for k, v in pairs(qc.Quests) do
				cachedQuests[k] = v
			end
		end
		return cachedQuests
	end

	local function getQuestStates()
		local st = GameBridge:GetSharedData("Quests/States")
		if type(st) == "table" and type(st.States) == "table" and type(st.Actions) == "table" then
			return st.States, st.Actions
		end
		return {
			Locked = 1,
			Available = 2,
			Active = 3,
			Paused = 4,
			Claimable = 5,
			Completed = 6,
		}, {
			Accept = 1,
			Resume = 2,
			Claim = 3,
			Equip = 4,
		}
	end

	local function bindListeners()
		if not questListenersBound then
			local qNet = GameBridge:GetNetwork("Quests")
			if type(qNet) == "table" then
				questListenersBound = true
				pcall(function()
					if qNet.Status and type(qNet.Status.listen) == "function" then
						qNet.Status.listen(function(pkt)
							if not running or type(pkt) ~= "table" then
								return
							end
							if pkt.Full then
								table.clear(cachedQuests)
							end
							if type(pkt.Entries) == "table" then
								for _, entry in ipairs(pkt.Entries) do
									if type(entry) == "table" and type(entry.QuestId) == "string" then
										cachedQuests[entry.QuestId] = entry
									end
								end
							end
							if type(pkt.Removed) == "table" then
								for _, qid in ipairs(pkt.Removed) do
									if type(qid) == "string" then
										cachedQuests[qid] = nil
									end
								end
							end
						end)
					end
					if qNet.RequestReady and type(qNet.RequestReady.send) == "function" then
						pcall(qNet.RequestReady.send)
					end
				end)
			end
		end

		if not shopListenersBound then
			local itemNet = GameBridge:GetNetwork("ItemShop")
			if type(itemNet) == "table" and itemNet.Result and type(itemNet.Result.listen) == "function" then
				shopListenersBound = true
				pcall(function()
					itemNet.Result.listen(function(res)
						if not running or type(res) ~= "table" or not notifyCb then
							return
						end
						local itemName = tostring(res.item or "Item")
						local code = tostring(res.code or "Unknown")
						if code == "Bought" then
							notifyCb("Item Shop", "Purchased " .. itemName, Color3.fromRGB(52, 211, 153), 3)
						else
							local waitSec = tonumber(res.wait) or 0
							local extra = waitSec > 0 and string.format(" (%ds)", waitSec) or ""
							notifyCb("Item Shop", string.format("%s: %s%s", itemName, code, extra), Color3.fromRGB(251, 191, 36), 3.5)
						end
					end)
				end)
			end
		end

		if codeBridgeConn == nil then
			local popupBridge = GameBridge:GetClientBridge("Popup")
			if popupBridge and type(popupBridge.Connect) == "function" then
				pcall(function()
					codeBridgeConn = popupBridge:Connect(function(pkt)
						if not running or type(pkt) ~= "table" or not notifyCb then
							return
						end
						if pkt.Type == "FailCode" then
							local msg = FALLBACK_CODE_ERRORS[tostring(pkt.Status or "")] or ("Code error: " .. tostring(pkt.Status or "Failed"))
							notifyCb("Redeem Code", msg, Color3.fromRGB(248, 113, 113), 4)
						elseif pkt.Type == "SuccessCode" then
							notifyCb("Redeem Code", string.format("Redeemed +%s %s", tostring(pkt.RewardValue or ""), tostring(pkt.RewardType or "")), Color3.fromRGB(52, 211, 153), 4)
						end
					end)
				end)
			end
		end
	end

	function QSMod:SetNotifyCallback(cb)
		notifyCb = cb
	end

	function QSMod:SetAutoQuests(enabled: boolean)
		autoQuestsEnabled = enabled == true
	end

	function QSMod:GetQuestCounts(): (number, number, number, number)
		local states = getQuestStates()
		local avail, active, claimable, paused = 0, 0, 0, 0
		for _, entry in pairs(getQuestMap()) do
			if type(entry) == "table" then
				if entry.State == states.Available then
					avail += 1
				elseif entry.State == states.Active then
					active += 1
				elseif entry.State == states.Claimable then
					claimable += 1
				elseif entry.State == states.Paused then
					paused += 1
				end
			end
		end
		return avail, active, claimable, paused
	end

	function QSMod:AcceptAndClaimAllQuests(isAuto: boolean?): (boolean, string)
		local qNet = GameBridge:GetNetwork("Quests")
		if type(qNet) ~= "table" or not qNet.Action or type(qNet.Action.send) ~= "function" then
			return false, "Quests network unavailable"
		end
		local states, actions = getQuestStates()
		if qNet.RequestReady and type(qNet.RequestReady.send) == "function" then
			pcall(qNet.RequestReady.send)
		end
		local accepted, resumed, claimed = 0, 0, 0
		local now = os.clock()
		for qid, entry in pairs(getQuestMap()) do
			if type(entry) == "table" then
				if entry.State == states.Available then
					local ok = pcall(function()
						qNet.Action.send({ QuestId = qid, Action = actions.Accept })
					end)
					if ok then
						accepted += 1
					end
				elseif entry.State == states.Claimable then
					local ok = pcall(function()
						qNet.Action.send({ QuestId = qid, Action = actions.Claim })
					end)
					if ok then
						claimed += 1
					end
				elseif entry.State == states.Paused then
					if not isAuto or (now - (resumeAttemptAt[qid] or 0) >= 6) then
						resumeAttemptAt[qid] = now
						local ok = pcall(function()
							qNet.Action.send({ QuestId = qid, Action = actions.Resume })
						end)
						if ok then
							resumed += 1
						end
					end
				end
			end
		end
		if accepted == 0 and resumed == 0 and claimed == 0 then
			return false, "No available, paused, or claimable quests"
		end
		return true, string.format("Accepted %d, Resumed %d, Claimed %d quest(s)", accepted, resumed, claimed)
	end

	function QSMod:GetAgentOptions(): ({ string }, { [string]: string }, { [string]: string })
		local labels: { string } = {}
		local map: { [string]: string } = {}
		local idToLabel: { [string]: string } = {}
		local shared = ReplicatedStorage:FindFirstChild("Shared")
		local data = shared and shared:FindFirstChild("Data")
		local agentFolder = data and data:FindFirstChild("Agent")
		local unlockedAgents = GameBridge:GetDataKey("UnlockedAgents")
		local progAgents = GameBridge:GetSharedData("Progression/ProgressionAgents")

		local function isSkillTreeValid(agentId: string): boolean
			if type(progAgents) == "table" and type(progAgents.IsValid) == "function" then
				local okV, resV = pcall(progAgents.IsValid, agentId)
				if okV then
					return resV == true
				end
			end
			return EXCLUDED_SKILLTREE[agentId] ~= true
		end

		local rows: { { Id: string, Label: string, Bucket: number, Order: number } } = {}
		if agentFolder then
			for _, m in ipairs(agentFolder:GetDescendants()) do
				if m:IsA("ModuleScript") then
					local d = GameBridge:GetCachedModule(m)
					if type(d) == "table" and not d.Disabled and not d.ManualGive then
						local disp = (type(d.DisplayName) == "string" and d.DisplayName ~= "") and d.DisplayName or m.Name
						local isUnlocked = not d.PrivatePlusOnly and (not d.Unlockable or (type(unlockedAgents) == "table" and unlockedAgents[m.Name] == true))
						local treeValid = isSkillTreeValid(m.Name)
						local bucket = (isUnlocked and treeValid and 1)
							or (isUnlocked and 2)
							or (treeValid and 3)
							or 4
						local tag = d.PrivatePlusOnly and " [PS+]" or (d.Unlockable and (isUnlocked and "" or " [Unlock]") or "")
						local lbl = string.format("%s (%s)%s", disp, m.Name, tag)
						table.insert(rows, {
							Id = m.Name,
							Label = lbl,
							Bucket = bucket,
							Order = (type(d.IconOrder) == "number") and d.IconOrder or 9999,
						})
					end
				end
			end
		end

		table.sort(rows, function(a, b)
			if a.Bucket ~= b.Bucket then
				return a.Bucket < b.Bucket
			end
			if a.Order ~= b.Order then
				return a.Order < b.Order
			end
			return a.Id < b.Id
		end)

		for _, r in ipairs(rows) do
			if not idToLabel[r.Id] then
				table.insert(labels, r.Label)
				map[r.Label] = r.Id
				idToLabel[r.Id] = r.Label
			end
		end
		if #labels == 0 then
			labels = { "The Honored One (Gojo)", "The King of Curses (Sukuna)", "Shadow Prodigy (Megumi)" }
			map[labels[1]] = "Gojo"
			map[labels[2]] = "Sukuna"
			map[labels[3]] = "Megumi"
			idToLabel.Gojo = labels[1]
			idToLabel.Sukuna = labels[2]
			idToLabel.Megumi = labels[3]
		end
		return labels, map, idToLabel
	end

	function QSMod:SwitchAgent(agentId: string): (boolean, string)
		if type(agentId) ~= "string" or agentId == "" then
			return false, "Invalid agent"
		end
		local ac = GameBridge:GetController("Agent/AgentController", false)
		if type(ac) == "table" and type(ac.ChangeCharacterRequest) == "function" and GameBridge:IsPlayerDataControllerLoaded() then
			local ok = pcall(function()
				ac:ChangeCharacterRequest(agentId)
			end)
			if ok then
				return true, "Requested Agent: " .. agentId
			end
		end
		local fired = GameBridge:FireClientBridge("Agent", { Type = "Change", Name = agentId })
		return fired, fired and ("Sent Agent switch: " .. agentId) or "Agent bridge unavailable"
	end

	local function tryOpenSkillTreeCtrl(pc: any, agentId: string): boolean
		if type(pc) == "table" and type(pc.OpenTree) == "function" and pc.ProgressionInterface ~= nil then
			local ok, res = pcall(function()
				return pc:OpenTree(agentId)
			end)
			return ok and res == true
		end
		return false
	end

	function QSMod:OpenSkillTree(agentId: string): (boolean, string)
		if tryOpenSkillTreeCtrl(GameBridge:GetCachedController("Progression/ProgressionController", false), agentId) then
			return true, "Opened Skill Tree: " .. agentId
		end
		local okGui, guiName = GameBridge:EnablePlayerGuiFallback({ "Progression", "SkillTree" })
		if okGui then
			return true, "Opened Skill Tree UI (" .. tostring(guiName) .. ")"
		end
		if tryOpenSkillTreeCtrl(GameBridge:TryRequireControllerTimed("Progression/ProgressionController", false, 0.3), agentId) then
			return true, "Opened Skill Tree: " .. agentId
		end
		return false, "Skill Tree unavailable for " .. tostring(agentId)
	end

	function QSMod:GetItemShopOptions(): ({ string }, { [string]: string }, { [string]: string })
		local itemData = GameBridge:GetSharedData("ItemData")
		local labels: { string } = {}
		local map: { [string]: string } = {}
		local idToLabel: { [string]: string } = {}
		if type(itemData) == "table" and type(itemData.ShopOrder) == "table" and type(itemData.Items) == "table" then
			for _, id in ipairs(itemData.ShopOrder) do
				if type(id) == "string" and id ~= "" then
					local info = itemData.Items[id]
					local disp = (type(info) == "table" and type(info.DisplayName) == "string") and info.DisplayName or id
					local price = (type(info) == "table" and info.Price ~= nil) and tostring(info.Price) or "?"
					local lbl = string.format("%s (%sG)", disp, price)
					if map[lbl] ~= nil then
						lbl = string.format("%s (%sG) [%s]", disp, price, id)
					end
					table.insert(labels, lbl)
					map[lbl] = id
					idToLabel[id] = lbl
				end
			end
		end
		if #labels == 0 then
			labels = { "Hammer Shatter (100G)" }
			map[labels[1]] = "HammerShatter"
			idToLabel.HammerShatter = labels[1]
		end
		return labels, map, idToLabel
	end

	function QSMod:BuyShopItem(itemId: string): (boolean, string)
		local net = GameBridge:GetNetwork("ItemShop")
		if type(net) ~= "table" or not net.Buy or type(net.Buy.send) ~= "function" then
			return false, "ItemShop network unavailable"
		end
		local ok, err = pcall(function()
			net.Buy.send({ item = itemId })
		end)
		return ok, ok and ("Purchased request sent: " .. tostring(itemId)) or tostring(err)
	end

	local function tryOpenItemShopCtrl(itemShop: any): boolean
		if type(itemShop) == "table" and type(itemShop.Open) == "function" and GameBridge:IsPlayerDataControllerLoaded() then
			return pcall(itemShop.Open) == true
		end
		return false
	end

	function QSMod:OpenShopUI(): (boolean, string)
		if tryOpenItemShopCtrl(GameBridge:GetCachedController("Item/Shop", false)) then
			return true, "Opened Item Shop UI"
		end
		local okGui, guiName = GameBridge:EnablePlayerGuiFallback({ "ItemShop" })
		if okGui then
			return true, "Opened Item Shop (" .. tostring(guiName) .. ")"
		end
		local prompt = GameBridge:FindScriptablePrompt({ "ItemShopPrompt", "JovaPrompt", "ShopPrompt" })
		if prompt then
			local okP, msgP = GameBridge:TriggerPrompt(prompt)
			if okP then
				return true, msgP
			end
		end
		if GameBridge:IsPlayerDataControllerLoaded() and tryOpenItemShopCtrl(GameBridge:TryRequireControllerTimed("Item/Shop", false, 0.3)) then
			return true, "Opened Item Shop UI"
		end
		return false, "Item Shop UI not initialized yet (step near Jova NPC)"
	end

	local function tryOpenGemShopCtrl(sc: any): boolean
		if type(sc) ~= "table" then
			return false
		end
		if type(sc.OpenShop) == "function" then
			local ok = pcall(function()
				sc:OpenShop("Shop")
			end)
			if ok then
				return true
			end
		end
		if type(sc.ShopInterface) == "table" and type(sc.ShopInterface.Show) == "function" then
			if type(sc.ShopStore) == "table" and type(sc.ShopStore.SetState) == "function" then
				pcall(function()
					sc.ShopStore:SetState({ displayMode = "Shop" })
				end)
			end
			local okShow = pcall(function()
				sc.ShopInterface:Show()
			end)
			if okShow then
				return true
			end
		end
		return false
	end

	function QSMod:OpenGemShopUI(): (boolean, string)
		if tryOpenGemShopCtrl(GameBridge:GetCachedController("Popups/ShopController", false)) then
			return true, "Opened Gem & Gacha Shop"
		end
		local okGui, guiName = GameBridge:EnablePlayerGuiFallback({ "Shop" })
		if okGui then
			return true, "Opened Shop UI (" .. tostring(guiName) .. ")"
		end
		if tryOpenGemShopCtrl(GameBridge:TryRequireControllerTimed("Popups/ShopController", false, 0.3)) then
			return true, "Opened Gem & Gacha Shop"
		end
		return false, "Gem Shop UI not initialized"
	end

	local function tryOpenCodesCtrl(pc: any): boolean
		if type(pc) == "table" and type(pc.CodeInterface) == "table" and type(pc.CodeInterface.Show) == "function" then
			return pcall(function()
				pc.CodeInterface:Show()
			end) == true
		end
		return false
	end

	function QSMod:OpenCodesUI(): (boolean, string)
		if tryOpenCodesCtrl(GameBridge:GetCachedController("Popups/PopupController", false)) then
			return true, "Opened Codes UI"
		end
		local okGui, guiName = GameBridge:EnablePlayerGuiFallback({ "Code", "Codes" })
		if okGui then
			return true, "Opened Codes UI (" .. tostring(guiName) .. ")"
		end
		if tryOpenCodesCtrl(GameBridge:TryRequireControllerTimed("Popups/PopupController", false, 0.3)) then
			return true, "Opened Codes UI"
		end
		return false, "Codes UI not initialized"
	end

	function QSMod:RedeemCode(codeText: string): (boolean, string)
		local trimmed = string.gsub(tostring(codeText or ""), "^%s*(.-)%s*$", "%1")
		if trimmed == "" then
			return false, "Enter a code first"
		end
		local ok = GameBridge:FireClientBridge("Popup", {
			Type = "RedeemCode",
			Code = trimmed,
		})
		return ok, ok and ("Submitted code: " .. trimmed) or "Popup bridge unavailable"
	end

	function QSMod:GetStatusText(): string
		local avail, active, claimable, paused = self:GetQuestCounts()
		local lp = Players.LocalPlayer
		local ac = GameBridge:GetCachedController("Agent/AgentController", false)
		local acAgent = (type(ac) == "table" and type(ac.CurrentAgent) == "string" and ac.CurrentAgent ~= "") and ac.CurrentAgent or nil
		local curAgent = GameBridge:GetDataKey("Agent")
			or acAgent
			or (lp and lp:GetAttribute("Agent"))
			or (lp and lp.Character and lp.Character:GetAttribute("Agent"))
			or "Unknown"
		local gems = GameBridge:GetDataKey("Gems")
		return string.format(
			"Current Agent: %s | Gems: %d\nQuests — Claimable: %d | Active: %d | Available: %d | Paused: %d\nAuto Quests: %s",
			tostring(curAgent),
			type(gems) == "number" and math.floor(gems) or 0,
			claimable,
			active,
			avail,
			paused,
			autoQuestsEnabled and "ON" or "OFF"
		)
	end

	function QSMod:BindListeners()
		bindListeners()
	end

	task.spawn(function()
		while running do
			task.wait(1.0)
			if not running then
				break
			end
			if not GameBridge:IsUiBuildMode() then
				bindListeners()
				if autoQuestsEnabled and os.clock() - lastQuestScanAt >= 1.5 then
					lastQuestScanAt = os.clock()
					local avail, _, claimable, paused = QSMod:GetQuestCounts()
					if avail > 0 or claimable > 0 or paused > 0 then
						QSMod:AcceptAndClaimAllQuests(true)
					end
				end
			end
		end
	end)

	function QSMod:Destroy()
		running = false
		if codeBridgeConn and type(codeBridgeConn.Disconnect) == "function" then
			pcall(function()
				codeBridgeConn:Disconnect()
			end)
			codeBridgeConn = nil
		end
	end

	return QSMod
end)()

-- === MODULE: MovementTeleportModule ===
local MoveTP = (function()
	local Players = game:GetService("Players")
	local RunService = game:GetService("RunService")
	local UserInputService = game:GetService("UserInputService")
	local Workspace = game:GetService("Workspace")

	local LocalPlayer = Players.LocalPlayer
	local Mod = {}
	local RENDER_BIND_NAME = "ZeroSnowHub_MoveOverride"

	local antiAfkEnabled = true
	local walkSpeedEnabled = false
	local walkSpeedVal = 32
	local jumpPowerEnabled = false
	local jumpPowerVal = 75
	local flyEnabled = false
	local flySpeedVal = 65
	local noclipEnabled = false
	local infiniteJumpEnabled = false

	local defaultWalkSpeed: number? = nil
	local defaultJumpPower: number? = nil
	local savedCollide: { [BasePart]: boolean } = {}
	local renderBound = false

	local flyBV: BodyVelocity? = nil
	local flyBG: BodyGyro? = nil
	local idledConn: RBXScriptConnection? = nil
	local jumpReqConn: RBXScriptConnection? = nil
	local heartbeatConn: RBXScriptConnection? = nil
	local steppedConn: RBXScriptConnection? = nil
	local charAddedConn: RBXScriptConnection? = nil
	local destroyed = false

	local function getTeleportDestinations(): ({ string }, { [string]: () -> (CFrame | Vector3)? })
		local order: { string } = {}
		local resolvers: { [string]: () -> (CFrame | Vector3)? } = {}

		local function add(label: string, fn: () -> (CFrame | Vector3)?)
			table.insert(order, label)
			resolvers[label] = fn
		end

		add("SpawnLocation", function()
			local sf = Workspace:FindFirstChild("SpawnFolder")
			local sp = sf and sf:FindFirstChildWhichIsA("SpawnLocation", true) or Workspace:FindFirstChildWhichIsA("SpawnLocation", true)
			return sp and sp.CFrame or Vector3.new(29.2, -120, -18.1)
		end)
		add("Upgrade Vendor", function()
			local s = GameBridge:GetScriptables()
			local v = s and s:FindFirstChild("Vendor")
			return v and (v:GetPivot() * CFrame.new(0, 0, 5)) or Vector3.new(0, -118.9, -58.3)
		end)
		add("Loot Chest", function()
			local s = GameBridge:GetScriptables()
			local c = s and s:FindFirstChild("LootChest")
			return c and (c:GetPivot().Position + Vector3.new(0, 0, 6)) or Vector3.new(-58.4, -113.4, -59.2)
		end)
		add("Driver (Main World)", function()
			local s = GameBridge:GetScriptables()
			local d = s and (s:FindFirstChild("PVEShuttle") and s.PVEShuttle:FindFirstChild("Driver") or s:FindFirstChild("Driver"))
			return d and (d:GetPivot().Position + Vector3.new(0, 0, 5)) or Vector3.new(0, -118.9, -18.3)
		end)
		add("Augment Index", function()
			local s = GameBridge:GetScriptables()
			local a = s and s:FindFirstChild("AugmentIndex")
			return a and (a:GetPivot().Position + Vector3.new(0, 2, 5)) or Vector3.new(-29.2, -119.5, -35)
		end)
		add("NPC: Avanti", function()
			local s = GameBridge:GetScriptables()
			local npcs = s and s:FindFirstChild("DialogueNPCs")
			local av = npcs and npcs:FindFirstChild("Avanti")
			return av and (av:GetPivot().Position + Vector3.new(0, 0, 5)) or Vector3.new(-87.7, -117.7, -36.3)
		end)
		add("NPC: Speedbash", function()
			local s = GameBridge:GetScriptables()
			local npcs = s and s:FindFirstChild("DialogueNPCs")
			local sb = npcs and npcs:FindFirstChild("Speedbash")
			return sb and (sb:GetPivot().Position + Vector3.new(0, 0, 5)) or Vector3.new(58.4, -118.8, -32.9)
		end)
		add("Nearest Open Queue Pad", function()
			local _, padPart = LobbyQueue:GetNearestOpenPad(true)
			return padPart and padPart.CFrame or nil
		end)

		for idx = 1, 8 do
			local padName = "Pad" .. tostring(idx)
			add("Queue " .. padName, function()
				local s = GameBridge:GetScriptables()
				local qp = s and s:FindFirstChild("QueuePads")
				local pm = qp and qp:FindFirstChild(padName)
				local part = pm and pm:FindFirstChild("Pad")
				return (part and part:IsA("BasePart")) and part.CFrame or nil
			end)
		end

		return order, resolvers
	end

	local function destroyFlyInstances()
		if flyBV then
			pcall(function()
				flyBV:Destroy()
			end)
			flyBV = nil
		end
		if flyBG then
			pcall(function()
				flyBG:Destroy()
			end)
			flyBG = nil
		end
		local _, _, hum = GameBridge:GetCharacterParts()
		if hum then
			pcall(function()
				if hum.PlatformStand then
					hum.PlatformStand = false
				end
			end)
		end
	end

	local function restoreNoclipParts()
		for part, orig in pairs(savedCollide) do
			if part and part.Parent then
				pcall(function()
					part.CanCollide = orig
				end)
			end
		end
		table.clear(savedCollide)
	end

	local function applySpeedAndJump(hum: Humanoid)
		if walkSpeedEnabled then
			if defaultWalkSpeed == nil then
				defaultWalkSpeed = hum.WalkSpeed
			end
			hum.WalkSpeed = walkSpeedVal
		elseif defaultWalkSpeed ~= nil then
			hum.WalkSpeed = defaultWalkSpeed
			defaultWalkSpeed = nil
		end

		if jumpPowerEnabled then
			if defaultJumpPower == nil then
				defaultJumpPower = hum.JumpPower
			end
			pcall(function()
				hum:SetStateEnabled(Enum.HumanoidStateType.Jumping, true)
				hum.UseJumpPower = true
				hum.JumpPower = jumpPowerVal
			end)
		elseif defaultJumpPower ~= nil then
			pcall(function()
				hum.JumpPower = defaultJumpPower :: number
			end)
			defaultJumpPower = nil
		end
	end

	local function unbindMoveRenderStep()
		if renderBound then
			renderBound = false
			pcall(function()
				RunService:UnbindFromRenderStep(RENDER_BIND_NAME)
			end)
		end
	end

	local function syncMoveRenderStep()
		if not destroyed and (walkSpeedEnabled or jumpPowerEnabled) then
			if not renderBound then
				renderBound = true
				-- Run after game MovementController (Camera.Value) so WalkSpeed/JumpPower aren't overwritten each frame
				RunService:BindToRenderStep(RENDER_BIND_NAME, Enum.RenderPriority.Camera.Value + 5, function()
					if destroyed or (not walkSpeedEnabled and not jumpPowerEnabled) then
						return
					end
					local _, _, hum = GameBridge:GetCharacterParts()
					if hum and hum.Health > 0 then
						applySpeedAndJump(hum)
					end
				end)
			end
		else
			unbindMoveRenderStep()
		end
	end

	local function setupAntiAfk()
		if idledConn then
			return
		end
		if LocalPlayer then
			idledConn = LocalPlayer.Idled:Connect(function()
				if not antiAfkEnabled or destroyed then
					return
				end
				pcall(function()
					local vu = game:GetService("VirtualUser")
					vu:CaptureController()
					vu:ClickButton2(Vector2.zero)
				end)
			end)
		end
	end

	jumpReqConn = UserInputService.JumpRequest:Connect(function()
		if not infiniteJumpEnabled or destroyed then
			return
		end
		local _, _, hum = GameBridge:GetCharacterParts()
		if hum and hum.Health > 0 then
			pcall(function()
				hum:ChangeState(Enum.HumanoidStateType.Jumping)
			end)
		end
	end)

	function Mod:SetAntiAfk(enabled: boolean)
		antiAfkEnabled = enabled == true
	end

	function Mod:SetWalkSpeed(enabled: boolean, val: number?)
		walkSpeedEnabled = enabled == true
		if type(val) == "number" then
			walkSpeedVal = math.clamp(math.round(val), 8, 200)
		end
		local _, _, hum = GameBridge:GetCharacterParts()
		if hum then
			applySpeedAndJump(hum)
		end
		syncMoveRenderStep()
	end

	function Mod:SetJumpPower(enabled: boolean, val: number?)
		jumpPowerEnabled = enabled == true
		if type(val) == "number" then
			jumpPowerVal = math.clamp(math.round(val), 20, 250)
		end
		local _, _, hum = GameBridge:GetCharacterParts()
		if hum then
			applySpeedAndJump(hum)
		end
		syncMoveRenderStep()
	end

	function Mod:ResetMovementDefaults()
		walkSpeedEnabled = false
		jumpPowerEnabled = false
		walkSpeedVal = 32
		jumpPowerVal = 75
		unbindMoveRenderStep()
		local _, _, hum = GameBridge:GetCharacterParts()
		if hum then
			applySpeedAndJump(hum)
			pcall(function()
				if defaultWalkSpeed == nil and hum.WalkSpeed > 24 then
					hum.WalkSpeed = 16
				end
				if defaultJumpPower == nil and hum.JumpPower > 60 then
					hum.JumpPower = 50
				end
			end)
		end
	end

	function Mod:SetInfiniteJump(enabled: boolean)
		infiniteJumpEnabled = enabled == true
	end

	function Mod:SetFly(enabled: boolean, speed: number?)
		flyEnabled = enabled == true
		if type(speed) == "number" then
			flySpeedVal = math.clamp(math.round(speed), 15, 250)
		end
		if not flyEnabled then
			destroyFlyInstances()
		end
	end

	function Mod:SetNoclip(enabled: boolean)
		noclipEnabled = enabled == true
		if not noclipEnabled then
			restoreNoclipParts()
		end
	end

	function Mod:GetTeleportOptions(): { string }
		local order = getTeleportDestinations()
		return order
	end

	function Mod:TeleportToName(destName: string): (boolean, string)
		local _, resolvers = getTeleportDestinations()
		local fn = resolvers[destName]
		if not fn then
			return false, "Unknown destination: " .. tostring(destName)
		end
		local target = fn()
		if not target then
			return false, destName .. " not found in Workspace"
		end
		return GameBridge:TeleportTo(target, 3.0)
	end

	local function getPromptPosition(parentInst: Instance?): Vector3?
		if not parentInst then
			return nil
		end
		if parentInst:IsA("BasePart") then
			return parentInst.Position
		elseif parentInst:IsA("Attachment") then
			return parentInst.WorldPosition
		end
		return nil
	end

	function Mod:InteractNearestPrompt(): (boolean, string)
		local s = GameBridge:GetScriptables()
		if not s then
			return false, "Workspace.Scriptables not found"
		end
		local _, hrp = GameBridge:GetCharacterParts()
		local origin = hrp and hrp.Position or Vector3.zero
		local bestPrompt: ProximityPrompt? = nil
		local bestDist = math.huge
		for _, desc in ipairs(s:GetDescendants()) do
			if desc:IsA("ProximityPrompt") and desc.Enabled then
				local pos = getPromptPosition(desc.Parent)
				if pos then
					local d = (pos - origin).Magnitude
					if d < bestDist then
						bestDist = d
						bestPrompt = desc
					end
				end
			end
		end
		if not bestPrompt then
			return false, "No enabled prompt found"
		end
		if bestDist > (bestPrompt.MaxActivationDistance or 12) then
			local targetPos = getPromptPosition(bestPrompt.Parent)
			if targetPos then
				GameBridge:TeleportTo(targetPos + Vector3.new(0, 0, 4), 2.5)
				task.wait(0.1)
			end
		end
		local ok, msg = GameBridge:TriggerPrompt(bestPrompt)
		return ok, ok and (msg .. ": " .. bestPrompt.ObjectText) or msg
	end

	function Mod:GetStatusText(): string
		local _, hrp, hum = GameBridge:GetCharacterParts()
		local posStr = hrp and string.format("%.1f, %.1f, %.1f", hrp.Position.X, hrp.Position.Y, hrp.Position.Z) or "No Character"
		local ws = hum and math.round(hum.WalkSpeed) or 0
		local jp = hum and math.round(hum.JumpPower) or 0
		return string.format(
			"Pos: %s\nWalkSpeed: %d (%s) | JumpPower: %d (%s) | InfJump: %s\nFly: %s (%d) | Noclip: %s | Anti-AFK: %s",
			posStr,
			ws,
			walkSpeedEnabled and "Custom" or "Default",
			jp,
			jumpPowerEnabled and "Custom" or "Default",
			infiniteJumpEnabled and "ON" or "OFF",
			flyEnabled and "ON" or "OFF",
			flySpeedVal,
			noclipEnabled and "ON" or "OFF",
			antiAfkEnabled and "ON" or "OFF"
		)
	end

	setupAntiAfk()

	heartbeatConn = RunService.Heartbeat:Connect(function()
		if destroyed then
			return
		end
		local char, hrp, hum = GameBridge:GetCharacterParts()
		if not char or not hrp or not hum or hum.Health <= 0 then
			destroyFlyInstances()
			return
		end

		if flyEnabled then
			local cam = Workspace.CurrentCamera
			if not cam then
				return
			end
			if not flyBV or flyBV.Parent ~= hrp then
				destroyFlyInstances()
				local bv = Instance.new("BodyVelocity")
				bv.Name = "ZeroSnowFlyBV"
				bv.MaxForce = Vector3.new(1e6, 1e6, 1e6)
				bv.Velocity = Vector3.zero
				bv.Parent = hrp
				flyBV = bv

				local bg = Instance.new("BodyGyro")
				bg.Name = "ZeroSnowFlyBG"
				bg.MaxTorque = Vector3.new(1e6, 1e6, 1e6)
				bg.P = 25000
				bg.CFrame = cam.CFrame
				bg.Parent = hrp
				flyBG = bg
			end

			hum.PlatformStand = true
			if flyBG then
				flyBG.CFrame = cam.CFrame
			end

			local moveVec = Vector3.zero
			if not UserInputService:GetFocusedTextBox() then
				if UserInputService:IsKeyDown(Enum.KeyCode.W) then moveVec += cam.CFrame.LookVector end
				if UserInputService:IsKeyDown(Enum.KeyCode.S) then moveVec -= cam.CFrame.LookVector end
				if UserInputService:IsKeyDown(Enum.KeyCode.D) then moveVec += cam.CFrame.RightVector end
				if UserInputService:IsKeyDown(Enum.KeyCode.A) then moveVec -= cam.CFrame.RightVector end
				if UserInputService:IsKeyDown(Enum.KeyCode.Space) then moveVec += Vector3.new(0, 1, 0) end
				if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) or UserInputService:IsKeyDown(Enum.KeyCode.C) then
					moveVec -= Vector3.new(0, 1, 0)
				end
			end
			if moveVec.Magnitude < 0.05 and hum.MoveDirection.Magnitude > 0.05 then
				moveVec = hum.MoveDirection
			end
			if flyBV then
				flyBV.Velocity = moveVec.Magnitude > 0.05 and (moveVec.Unit * flySpeedVal) or Vector3.zero
			end
		elseif flyBV or flyBG then
			destroyFlyInstances()
		end
	end)

	steppedConn = RunService.Stepped:Connect(function()
		if destroyed or not noclipEnabled then
			return
		end
		local char = LocalPlayer and LocalPlayer.Character
		if not char then
			return
		end
		for _, part in ipairs(char:GetDescendants()) do
			if part:IsA("BasePart") then
				if savedCollide[part] == nil then
					savedCollide[part] = part.CanCollide
				end
				if part.CanCollide then
					part.CanCollide = false
				end
			end
		end
	end)

	if LocalPlayer then
		charAddedConn = LocalPlayer.CharacterAdded:Connect(function()
			defaultWalkSpeed = nil
			defaultJumpPower = nil
			table.clear(savedCollide)
			destroyFlyInstances()
			syncMoveRenderStep()
		end)
	end

	function Mod:Destroy()
		destroyed = true
		antiAfkEnabled = false
		walkSpeedEnabled = false
		jumpPowerEnabled = false
		infiniteJumpEnabled = false
		flyEnabled = false
		noclipEnabled = false
		unbindMoveRenderStep()
		destroyFlyInstances()
		restoreNoclipParts()
		local _, _, hum = GameBridge:GetCharacterParts()
		if hum then
			applySpeedAndJump(hum)
		end
		for _, c in ipairs({ idledConn, jumpReqConn, heartbeatConn, steppedConn, charAddedConn }) do
			if c then
				c:Disconnect()
			end
		end
		idledConn = nil
		jumpReqConn = nil
		heartbeatConn = nil
		steppedConn = nil
		charAddedConn = nil
	end

	return Mod
end)()

-- === MAIN CONTROLLER ===

local Players = game:GetService("Players")

local COLOR_OK = Color3.fromRGB(52, 211, 153)
local COLOR_WARN = Color3.fromRGB(251, 191, 36)
local COLOR_ERR = Color3.fromRGB(248, 113, 113)
local COLOR_INFO = Color3.fromRGB(56, 189, 248)
local COLOR_FROST = Color3.fromRGB(125, 211, 252)
local COLOR_PURPLE = Color3.fromRGB(192, 132, 252)


local TOGGLE_KEY_OPTIONS = {
	"RightShift",
	"Insert",
	"RightControl",
	"F4",
	"F6",
	"Home",
	"End",
	"BackSlash",
}

local function resolveToggleKeyEnum(keyName: any): Enum.KeyCode
	if type(keyName) == "string" and keyName ~= "" then
		local okK, kc = pcall(function()
			return (Enum.KeyCode :: any)[keyName]
		end)
		if okK and typeof(kc) == "EnumItem" and kc.EnumType == Enum.KeyCode then
			return kc
		end
	end
	return Enum.KeyCode.RightShift
end

local function getDefaultFeatureStates()
	return {
		AutoJoinPad = false,
		AutoConfirmQueue = false,
		AutoAcceptPortal = false,
		AutoIntroSkip = false,
		AutoPickAugment = false,
		AutoRevive = false,
		AutoUpgrade = false,
		AutoChestFarm = false,
		AutoAugmentClaim = false,
		AutoQuests = false,
		CustomWalkSpeed = false,
		WalkSpeedValue = 32,
		CustomJumpPower = false,
		JumpPowerValue = 75,
		Fly = false,
		FlySpeed = 65,
		Noclip = false,
		InfiniteJump = false,
		LowEndMode = false,
		AntiAFK = true,
		PartySize = 4,
		FriendsOnly = false,
		Mutators = false,
		Hardcore = false,
		EventId = "AlienSorcererInvasion",
		DifficultyId = "Grade4",
		SelectedStat = "ALL",
		PointTargetAgent = "AUTO",
		CratePriority = "HIGHEST",
		ToggleKey = "RightShift",
	}
end

local featureStates = getDefaultFeatureStates()


local _isResetting = false
local monitorActive = true

local uiControls: { [string]: any } = {}
local queueStatusPara: any
local progStatusPara: any
local questStatusPara: any
local moveStatusPara: any

local function applyFeatureStatesToModules()
	LobbyQueue:SetEventId(featureStates.EventId)
	LobbyQueue:SetDifficultyId(featureStates.DifficultyId)
	LobbyQueue:SetPartySize(featureStates.PartySize)
	LobbyQueue:SetFriendsOnly(featureStates.FriendsOnly)
	LobbyQueue:SetMutators(featureStates.Mutators)
	LobbyQueue:SetHardcore(featureStates.Hardcore)
	LobbyQueue:SetAutoJoinPad(featureStates.AutoJoinPad)
	LobbyQueue:SetAutoConfirm(featureStates.AutoConfirmQueue)
	LobbyQueue:SetAutoAcceptPortal(featureStates.AutoAcceptPortal)
	LobbyQueue:SetAutoIntroSkip(featureStates.AutoIntroSkip)
	LobbyQueue:SetAutoPickAugment(featureStates.AutoPickAugment)
	LobbyQueue:SetAutoRevive(featureStates.AutoRevive)

	ProgressionLoot:SetSelectedStat(featureStates.SelectedStat)
	ProgressionLoot:SetPointTargetAgent(featureStates.PointTargetAgent)
	ProgressionLoot:SetCratePriority(featureStates.CratePriority)
	ProgressionLoot:SetAutoUpgrade(featureStates.AutoUpgrade)
	ProgressionLoot:SetAutoChestFarm(featureStates.AutoChestFarm)
	ProgressionLoot:SetAutoAugmentClaim(featureStates.AutoAugmentClaim)

	QuestsShop:SetAutoQuests(featureStates.AutoQuests)

	MoveTP:SetWalkSpeed(featureStates.CustomWalkSpeed, featureStates.WalkSpeedValue)
	MoveTP:SetJumpPower(featureStates.CustomJumpPower, featureStates.JumpPowerValue)
	MoveTP:SetInfiniteJump(featureStates.InfiniteJump)
	MoveTP:SetFly(featureStates.Fly, featureStates.FlySpeed)
	MoveTP:SetNoclip(featureStates.Noclip)
	MoveTP:SetAntiAfk(featureStates.AntiAFK)
	ZeroSnowUI:SetLowEndMode(featureStates.LowEndMode)
end

applyFeatureStatesToModules()

local Window = ZeroSnowUI:CreateWindow({
	Name = "ZeroSnowHub",
	Subtitle = "Jujutsu Beatdown",
	ToggleKey = resolveToggleKeyEnum(featureStates.ToggleKey),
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

LobbyQueue:SetNotifyCallback(notify)
ProgressionLoot:SetNotifyCallback(notify)
QuestsShop:SetNotifyCallback(notify)


local catalogState = {
	evLabelToId = {} :: { [string]: string },
	evIdToLabel = {} :: { [string]: string },
	diffLabelToId = {} :: { [string]: string },
	diffIdToLabel = {} :: { [string]: string },
	statLabelToId = {} :: { [string]: string },
	statIdToLabel = {} :: { [string]: string },
	pointLabelToId = {} :: { [string]: string },
	pointIdToLabel = {} :: { [string]: string },
	crateLabelToId = {} :: { [string]: string },
	crateIdToLabel = {} :: { [string]: string },
	agentLabelToId = {} :: { [string]: string },
	agentIdToLabel = {} :: { [string]: string },
	itemLabelToId = {} :: { [string]: string },
	itemIdToLabel = {} :: { [string]: string },
	tpOptions = {} :: { string },
	selectedAgentId = "Gojo",
	selectedItemId = "HammerShatter",
	selectedTp = "SpawnLocation",
	sigEvents = "",
	sigDiffs = "",
	sigStats = "",
	sigPointAgents = "",
	sigAgents = "",
	sigItems = "",
}

local function copyMapInto(dst: { [string]: string }, src: { [string]: string }?)
	table.clear(dst)
	if type(src) == "table" then
		for k, v in pairs(src) do
			dst[k] = v
		end
	end
end

local function buildTabSafe(Tab: any, tabName: string, builder: (any) -> ())
	local okTab, errTab = xpcall(function()
		builder(Tab)
	end, function(err)
		local dbgTb = (type(debug) == "table" and type(debug.traceback) == "function") and debug.traceback or nil
		if dbgTb then
			local okDbg, tb = pcall(dbgTb, tostring(err), 2)
			if okDbg and tb then
				return tb
			end
		end
		return tostring(err)
	end)
	if not okTab then
		warn("[ZeroSnowHub] Tab build error (" .. tabName .. "): " .. tostring(errTab))
		pcall(function()
			Tab:CreateParagraph({
				Title = "Tab Load Error (" .. tabName .. ")",
				Content = tostring(errTab),
				AccentColor = COLOR_ERR,
			})
		end)
	end
end

-- Pre-create all 5 tabs & sidebar buttons before building any tab content
local tabPVELobby = Window:CreateTab("PVE Lobby")
local tabUpgrades = Window:CreateTab("Upgrades & Loot")
local tabQuests = Window:CreateTab("Quests & Shop")
local tabMove = Window:CreateTab("Teleports & Move")
local tabSettings = Window:CreateTab("Settings")

GameBridge:SetUiBuildMode(true)

--====================================================
-- TAB 1: PVE LOBBY
--====================================================
buildTabSafe(tabPVELobby, "PVE Lobby", function(Tab)
	queueStatusPara = Tab:CreateParagraph({
		Title = "PVE Queue & Lobby Status",
		Content = LobbyQueue:GetStatusText(),
		MinHeight = 76,
		AccentColor = COLOR_INFO,
	})

	Tab:CreateSection("Queue Configuration")

	local evOptions, evL2I, evI2L = LobbyQueue:GetEventOptions()
	copyMapInto(catalogState.evLabelToId, evL2I)
	copyMapInto(catalogState.evIdToLabel, evI2L)
	catalogState.sigEvents = table.concat(evOptions, "|")

	uiControls.EventDropdown = Tab:CreateDropdown({
		Name = "Event Stage",
		Options = evOptions,
		CurrentOption = catalogState.evIdToLabel[LobbyQueue:GetConfig().EventId] or evOptions[1],
		Callback = function(selectedLabel: string)
			if _isResetting then return end
			local id = catalogState.evLabelToId[selectedLabel] or selectedLabel
			featureStates.EventId = id
			LobbyQueue:SetEventId(id)
			queueStatusPara:Set({ Content = LobbyQueue:GetStatusText() })
		end,
	})

	local diffOptions, diffL2I, diffI2L = LobbyQueue:GetDifficultyOptions()
	copyMapInto(catalogState.diffLabelToId, diffL2I)
	copyMapInto(catalogState.diffIdToLabel, diffI2L)
	catalogState.sigDiffs = table.concat(diffOptions, "|")

	uiControls.DifficultyDropdown = Tab:CreateDropdown({
		Name = "Difficulty Grade",
		Options = diffOptions,
		CurrentOption = catalogState.diffIdToLabel[LobbyQueue:GetConfig().DifficultyId] or diffOptions[1],
		Callback = function(selectedLabel: string)
			if _isResetting then return end
			local id = catalogState.diffLabelToId[selectedLabel] or selectedLabel
			featureStates.DifficultyId = id
			LobbyQueue:SetDifficultyId(id)
			queueStatusPara:Set({ Content = LobbyQueue:GetStatusText() })
		end,
	})

	uiControls.PartySizeSlider = Tab:CreateSlider({
		Name = "Party Size",
		Range = { 1, 4 },
		Increment = 1,
		Suffix = " Players",
		CurrentValue = featureStates.PartySize,
		Callback = function(val: number)
			if _isResetting then return end
			featureStates.PartySize = val
			LobbyQueue:SetPartySize(val)
			queueStatusPara:Set({ Content = LobbyQueue:GetStatusText() })
		end,
	})

	uiControls.FriendsOnly = Tab:CreateToggle({
		Name = "Friends Only",
		CurrentValue = featureStates.FriendsOnly,
		Callback = function(on: boolean)
			if _isResetting then return end
			featureStates.FriendsOnly = (on == true)
			LobbyQueue:SetFriendsOnly(on)
			queueStatusPara:Set({ Content = LobbyQueue:GetStatusText() })
		end,
	})

	uiControls.Mutators = Tab:CreateToggle({
		Name = "Enable Mutators",
		Description = "Enables random eligible wave mutators for your chosen Difficulty Grade",
		CurrentValue = featureStates.Mutators,
		Callback = function(on: boolean)
			if _isResetting then return end
			featureStates.Mutators = (on == true)
			LobbyQueue:SetMutators(on)
			queueStatusPara:Set({ Content = LobbyQueue:GetStatusText() })
			if on then
				notify("Mutators Pool", LobbyQueue:GetMutatorSummary(), COLOR_INFO, 3)
			end
		end,
	})

	uiControls.Hardcore = Tab:CreateToggle({
		Name = "Hardcore Mode (Grade 1+)",
		Description = "1.4x Coins, no revives or drops (requires Grade 1, Special Grade, or Challenge)",
		CurrentValue = featureStates.Hardcore,
		Callback = function(on: boolean)
			if _isResetting then return end
			featureStates.Hardcore = (on == true)
			LobbyQueue:SetHardcore(on)
			queueStatusPara:Set({ Content = LobbyQueue:GetStatusText() })
		end,
	})

	Tab:CreateSection("Queue Automation & Controls")

	Tab:CreateButton({
		Name = "Join Nearest Open Queue Pad",
		Description = "Teleports onto the closest open PVE train pad",
		AccentColor = COLOR_OK,
		BadgeText = "Join",
		Callback = function()
			local ok, msg = LobbyQueue:JoinNearestPad()
			queueStatusPara:Set({ Content = LobbyQueue:GetStatusText() })
			notify("Queue Pad", msg, ok and COLOR_OK or COLOR_WARN, 2.5)
		end,
	})

	uiControls.AutoJoinPad = Tab:CreateToggle({
		Name = "Auto Join Open Pad",
		Description = "Automatically moves onto an open queue pad when not in a roster",
		CurrentValue = featureStates.AutoJoinPad,
		Callback = function(on: boolean)
			if _isResetting then return end
			featureStates.AutoJoinPad = (on == true)
			LobbyQueue:SetAutoJoinPad(on)
			queueStatusPara:Set({ Content = LobbyQueue:GetStatusText() })
			notify("Auto Join Pad", on and "Enabled" or "Disabled", on and COLOR_OK or COLOR_ERR, 2)
		end,
	})

	uiControls.AutoConfirmQueue = Tab:CreateToggle({
		Name = "Auto Confirm & Launch",
		Description = "Automatically sends ConfirmConfiguration whenever queue enters Choosing",
		CurrentValue = featureStates.AutoConfirmQueue,
		Callback = function(on: boolean)
			if _isResetting then return end
			featureStates.AutoConfirmQueue = (on == true)
			LobbyQueue:SetAutoConfirm(on)
			queueStatusPara:Set({ Content = LobbyQueue:GetStatusText() })
			notify("Auto Confirm", on and "Enabled" or "Disabled", on and COLOR_OK or COLOR_ERR, 2)
		end,
	})

	Tab:CreateButtonRow({
		Height = 36,
		Buttons = {
			{
				Text = "Confirm Now",
				Color = COLOR_OK,
				Callback = function()
					local ok, msg = LobbyQueue:ConfirmQueue(true)
					notify("PVE Queue", msg, ok and COLOR_OK or COLOR_WARN, 2.5)
				end,
			},
			{
				Text = "Cancel Pick",
				Color = COLOR_WARN,
				Callback = function()
					local ok, msg = LobbyQueue:CancelChoosing()
					notify("PVE Queue", msg, ok and COLOR_INFO or COLOR_WARN, 2)
				end,
			},
			{
				Text = "Leave Pad",
				Color = COLOR_ERR,
				Callback = function()
					local ok, msg = LobbyQueue:LeaveQueue()
					notify("PVE Queue", msg, ok and COLOR_INFO or COLOR_WARN, 2)
				end,
			},
		},
	})

	Tab:CreateSection("Mode Switch & Portal")

	uiControls.AutoAcceptPortal = Tab:CreateToggle({
		Name = "Auto Accept Travel Prompts",
		CurrentValue = featureStates.AutoAcceptPortal,
		Callback = function(on: boolean)
			if _isResetting then return end
			featureStates.AutoAcceptPortal = (on == true)
			LobbyQueue:SetAutoAcceptPortal(on)
			queueStatusPara:Set({ Content = LobbyQueue:GetStatusText() })
		end,
	})

	Tab:CreateButtonRow({
		Height = 36,
		Buttons = {
			{
				Text = "Main World",
				Color = COLOR_INFO,
				Callback = function()
					local ok, msg = LobbyQueue:SwitchGameMode("Main")
					notify("Mode Switch", msg, ok and COLOR_OK or COLOR_WARN, 2.5)
				end,
			},
			{
				Text = "PVE Lobby",
				Color = COLOR_PURPLE,
				Callback = function()
					local ok, msg = LobbyQueue:SwitchGameMode("PVELobby")
					notify("Mode Switch", msg, ok and COLOR_OK or COLOR_WARN, 2.5)
				end,
			},
			{
				Text = "Ranked",
				Color = COLOR_FROST,
				Callback = function()
					local ok, msg = LobbyQueue:SwitchGameMode("MatchmakingLobby")
					notify("Mode Switch", msg, ok and COLOR_OK or COLOR_WARN, 2.5)
				end,
			},
			{
				Text = "Modes UI",
				Callback = function()
					local ok, msg = LobbyQueue:OpenModesUI()
					notify("Modes Menu", msg, ok and COLOR_OK or COLOR_WARN, 2)
				end,
			},
		},
	})

	Tab:CreateButton({
		Name = "Ride Driver to Main World",
		AccentColor = COLOR_INFO,
		BadgeText = "Ride",
		Callback = function()
			local ok, msg = LobbyQueue:RideDriverToMain()
			notify("Driver Portal", msg, ok and COLOR_OK or COLOR_WARN, 2.5)
		end,
	})

	Tab:CreateSection("PVE Run Helpers")

	uiControls.AutoIntroSkip = Tab:CreateToggle({
		Name = "Auto Intro Skip Vote",
		CurrentValue = featureStates.AutoIntroSkip,
		Callback = function(on: boolean)
			if _isResetting then return end
			featureStates.AutoIntroSkip = (on == true)
			LobbyQueue:SetAutoIntroSkip(on)
			queueStatusPara:Set({ Content = LobbyQueue:GetStatusText() })
		end,
	})

	uiControls.AutoPickAugment = Tab:CreateToggle({
		Name = "Auto Pick Augment",
		Description = "Automatically selects the first offered augment card during PVE runs",
		CurrentValue = featureStates.AutoPickAugment,
		Callback = function(on: boolean)
			if _isResetting then return end
			featureStates.AutoPickAugment = (on == true)
			LobbyQueue:SetAutoPickAugment(on)
			queueStatusPara:Set({ Content = LobbyQueue:GetStatusText() })
		end,
	})

	uiControls.AutoRevive = Tab:CreateToggle({
		Name = "Auto Revive (Free Self-Revive)",
		CurrentValue = featureStates.AutoRevive,
		Callback = function(on: boolean)
			if _isResetting then return end
			featureStates.AutoRevive = (on == true)
			LobbyQueue:SetAutoRevive(on)
			queueStatusPara:Set({ Content = LobbyQueue:GetStatusText() })
		end,
	})

	Tab:CreateButtonRow({
		Height = 36,
		Buttons = {
			{
				Text = "Return to PVE Lobby",
				Color = COLOR_WARN,
				Callback = function()
					local ok, msg = LobbyQueue:ReturnToPVELobby()
					notify("PVE Run", msg, ok and COLOR_OK or COLOR_WARN, 2.5)
				end,
			},
			{
				Text = "Skip Intro",
				Color = COLOR_INFO,
				Callback = function()
					local ok, msg = LobbyQueue:VoteIntroSkip(false)
					notify("PVE Run", msg, ok and COLOR_OK or COLOR_WARN, 2)
				end,
			},
			{
				Text = "Self Revive",
				Color = COLOR_OK,
				Callback = function()
					local ok, msg = LobbyQueue:RequestSelfRevive(false)
					notify("PVE Run", msg, ok and COLOR_OK or COLOR_WARN, 2)
				end,
			},
		},
	})
end)

--====================================================
-- TAB 2: UPGRADES & LOOT
--====================================================
buildTabSafe(tabUpgrades, "Upgrades & Loot", function(Tab)
	progStatusPara = Tab:CreateParagraph({
		Title = "Progression & Loot Telemetry",
		Content = ProgressionLoot:GetStatusText(),
		MinHeight = 76,
		AccentColor = COLOR_PURPLE,
	})

	Tab:CreateSection("PVE Stat Upgrades (Vendor)")

	local statOptions, statL2I, statI2L = ProgressionLoot:GetStatOptions()
	copyMapInto(catalogState.statLabelToId, statL2I)
	copyMapInto(catalogState.statIdToLabel, statI2L)
	catalogState.sigStats = table.concat(statOptions, "|")

	uiControls.TargetStatDropdown = Tab:CreateDropdown({
		Name = "Target Stat Upgrade",
		Options = statOptions,
		CurrentOption = catalogState.statIdToLabel[featureStates.SelectedStat] or statOptions[1],
		Callback = function(selectedLabel: string)
			if _isResetting then return end
			local key = catalogState.statLabelToId[selectedLabel] or "ALL"
			featureStates.SelectedStat = key
			ProgressionLoot:SetSelectedStat(key)
		end,
	})

	uiControls.AutoUpgrade = Tab:CreateToggle({
		Name = "Auto Buy Upgrades",
		Description = "Automatically upgrades selected stat (or cheapest) when PvE Coins allow",
		CurrentValue = featureStates.AutoUpgrade,
		Callback = function(on: boolean)
			if _isResetting then return end
			featureStates.AutoUpgrade = (on == true)
			ProgressionLoot:SetAutoUpgrade(on)
			notify("Auto Upgrade", on and "Enabled" or "Disabled", on and COLOR_OK or COLOR_ERR, 2)
		end,
	})

	Tab:CreateButtonRow({
		Height = 36,
		Buttons = {
			{
				Text = "Buy Upgrade Now",
				Color = COLOR_OK,
				Callback = function()
					local ok, msg = ProgressionLoot:BuyUpgrade()
					progStatusPara:Set({ Content = ProgressionLoot:GetStatusText() })
					notify("PVE Upgrade", msg, ok and COLOR_OK or COLOR_WARN, 2.5)
				end,
			},
			{
				Text = "Open Vendor UI",
				Color = COLOR_INFO,
				Callback = function()
					local ok, msg = ProgressionLoot:OpenUpgradeVendorUI()
					notify("Upgrade Vendor", msg, ok and COLOR_OK or COLOR_WARN, 2)
				end,
			},
		},
	})

	Tab:CreateSection("Loot Chest & Crates")

	local pointOptions, pointL2I, pointI2L = ProgressionLoot:GetPointAgentOptions()
	copyMapInto(catalogState.pointLabelToId, pointL2I)
	copyMapInto(catalogState.pointIdToLabel, pointI2L)
	catalogState.sigPointAgents = table.concat(pointOptions, "|")

	uiControls.PointAgentDropdown = Tab:CreateDropdown({
		Name = "Target Point Character",
		Options = pointOptions,
		CurrentOption = catalogState.pointIdToLabel[featureStates.PointTargetAgent] or pointOptions[1],
		Callback = function(selectedLabel: string)
			if _isResetting then return end
			local id = catalogState.pointLabelToId[selectedLabel] or "AUTO"
			featureStates.PointTargetAgent = id
			ProgressionLoot:SetPointTargetAgent(id)
			progStatusPara:Set({ Content = ProgressionLoot:GetStatusText() })
		end,
	})

	local crateOptions, crateL2I, crateI2L = ProgressionLoot:GetCrateTypeOptions()
	copyMapInto(catalogState.crateLabelToId, crateL2I)
	copyMapInto(catalogState.crateIdToLabel, crateI2L)

	uiControls.CrateTypeDropdown = Tab:CreateDropdown({
		Name = "Crate Type / Priority",
		Options = crateOptions,
		CurrentOption = catalogState.crateIdToLabel[featureStates.CratePriority] or crateOptions[1],
		Callback = function(selectedLabel: string)
			if _isResetting then return end
			local prio = catalogState.crateLabelToId[selectedLabel] or "HIGHEST"
			featureStates.CratePriority = prio
			ProgressionLoot:SetCratePriority(prio)
			progStatusPara:Set({ Content = ProgressionLoot:GetStatusText() })
		end,
	})

	uiControls.AutoChestFarm = Tab:CreateToggle({
		Name = "Auto Chest Farm (Full + Hourglass + Open All)",
		Description = "Fills full unlocked slots, bursts Cursed Hourglasses, triggers Open All, skips reveal/card-flip & gives points continuously",
		CurrentValue = featureStates.AutoChestFarm,
		Callback = function(on: boolean)
			if _isResetting then return end
			featureStates.AutoChestFarm = (on == true)
			ProgressionLoot:SetAutoChestFarm(on)
			progStatusPara:Set({ Content = ProgressionLoot:GetStatusText() })
			notify("Auto Chest Farm", on and "Enabled" or "Disabled", on and COLOR_OK or COLOR_ERR, 2)
		end,
	})

	Tab:CreateSection("Augment Index")

	uiControls.AutoAugmentClaim = Tab:CreateToggle({
		Name = "Auto Claim Augment Index Gems",
		CurrentValue = featureStates.AutoAugmentClaim,
		Callback = function(on: boolean)
			if _isResetting then return end
			featureStates.AutoAugmentClaim = (on == true)
			ProgressionLoot:SetAutoAugmentClaim(on)
			notify("Augment Index", on and "Auto Claim ON" or "Auto Claim OFF", on and COLOR_OK or COLOR_ERR, 2)
		end,
	})

	Tab:CreateButtonRow({
		Height = 36,
		Buttons = {
			{
				Text = "Claim All Gems",
				Color = COLOR_PURPLE,
				Callback = function()
					local ok, msg = ProgressionLoot:ClaimAllAugmentGems()
					progStatusPara:Set({ Content = ProgressionLoot:GetStatusText() })
					notify("Augment Index", msg, ok and COLOR_OK or COLOR_WARN, 2.5)
				end,
			},
			{
				Text = "Open Index Book",
				Color = COLOR_INFO,
				Callback = function()
					local ok, msg = ProgressionLoot:OpenAugmentIndexUI()
					notify("Augment Index", msg, ok and COLOR_OK or COLOR_WARN, 2)
				end,
			},
		},
	})
end)

--====================================================
-- TAB 3: QUESTS & SHOP
--====================================================
buildTabSafe(tabQuests, "Quests & Shop", function(Tab)
	questStatusPara = Tab:CreateParagraph({
		Title = "Quests & Agent Status",
		Content = QuestsShop:GetStatusText(),
		MinHeight = 76,
		AccentColor = COLOR_WARN,
	})

	Tab:CreateSection("Quests")

	uiControls.AutoQuests = Tab:CreateToggle({
		Name = "Auto Accept & Claim Quests",
		Description = "Accepts available, resumes paused, and claims completed quests",
		CurrentValue = featureStates.AutoQuests,
		Callback = function(on: boolean)
			if _isResetting then return end
			featureStates.AutoQuests = (on == true)
			QuestsShop:SetAutoQuests(on)
			questStatusPara:Set({ Content = QuestsShop:GetStatusText() })
			notify("Auto Quests", on and "Enabled" or "Disabled", on and COLOR_OK or COLOR_ERR, 2)
		end,
	})

	Tab:CreateButton({
		Name = "Accept, Resume & Claim Quests Now",
		AccentColor = COLOR_OK,
		BadgeText = "Claim",
		Callback = function()
			local ok, msg = QuestsShop:AcceptAndClaimAllQuests(false)
			questStatusPara:Set({ Content = QuestsShop:GetStatusText() })
			notify("Quests", msg, ok and COLOR_OK or COLOR_WARN, 2.5)
		end,
	})

	Tab:CreateSection("Agent & Skill Tree")

	local agentOptions, agentL2I, agentI2L = QuestsShop:GetAgentOptions()
	copyMapInto(catalogState.agentLabelToId, agentL2I)
	copyMapInto(catalogState.agentIdToLabel, agentI2L)
	catalogState.sigAgents = table.concat(agentOptions, "|")
	catalogState.selectedAgentId = catalogState.agentLabelToId[agentOptions[1]] or "Gojo"

	uiControls.AgentDropdown = Tab:CreateDropdown({
		Name = "Select Agent",
		Options = agentOptions,
		CurrentOption = agentOptions[1],
		Callback = function(selectedLabel: string)
			catalogState.selectedAgentId = catalogState.agentLabelToId[selectedLabel] or selectedLabel
		end,
	})

	Tab:CreateButtonRow({
		Height = 36,
		Buttons = {
			{
				Text = "Switch Agent",
				Color = COLOR_OK,
				Callback = function()
					local ok, msg = QuestsShop:SwitchAgent(catalogState.selectedAgentId)
					questStatusPara:Set({ Content = QuestsShop:GetStatusText() })
					notify("Agent Select", msg, ok and COLOR_OK or COLOR_WARN, 2.5)
				end,
			},
			{
				Text = "Open Skill Tree",
				Color = COLOR_PURPLE,
				Callback = function()
					local ok, msg = QuestsShop:OpenSkillTree(catalogState.selectedAgentId)
					notify("Skill Tree", msg, ok and COLOR_OK or COLOR_WARN, 2.5)
				end,
			},
		},
	})

	Tab:CreateSection("Item Shop & Codes")

	local itemOptions, itemL2I, itemI2L = QuestsShop:GetItemShopOptions()
	copyMapInto(catalogState.itemLabelToId, itemL2I)
	copyMapInto(catalogState.itemIdToLabel, itemI2L)
	catalogState.sigItems = table.concat(itemOptions, "|")
	catalogState.selectedItemId = catalogState.itemLabelToId[itemOptions[1]] or "HammerShatter"

	uiControls.ShopItemDropdown = Tab:CreateDropdown({
		Name = "Select Shop Item",
		Options = itemOptions,
		CurrentOption = itemOptions[1],
		Callback = function(selectedLabel: string)
			catalogState.selectedItemId = catalogState.itemLabelToId[selectedLabel] or selectedLabel
		end,
	})

	Tab:CreateButtonRow({
		Height = 36,
		Buttons = {
			{
				Text = "Buy Selected Item",
				Color = COLOR_WARN,
				Callback = function()
					local ok, msg = QuestsShop:BuyShopItem(catalogState.selectedItemId)
					notify("Item Shop", msg, ok and COLOR_OK or COLOR_WARN, 2.5)
				end,
			},
			{
				Text = "Item Shop UI",
				Color = COLOR_INFO,
				Callback = function()
					local ok, msg = QuestsShop:OpenShopUI()
					notify("Item Shop", msg, ok and COLOR_OK or COLOR_WARN, 2)
				end,
			},
			{
				Text = "Gem Shop UI",
				Color = COLOR_PURPLE,
				Callback = function()
					local ok, msg = QuestsShop:OpenGemShopUI()
					notify("Gem Shop", msg, ok and COLOR_OK or COLOR_WARN, 2)
				end,
			},
		},
	})

	uiControls.CodeInput = Tab:CreateInput({
		Name = "Redeem Code",
		PlaceholderText = "Enter promo code...",
		ClearTextOnFocus = false,
	})

	Tab:CreateButtonRow({
		Height = 36,
		Buttons = {
			{
				Text = "Submit Code",
				Color = COLOR_OK,
				Callback = function()
					local text = uiControls.CodeInput and uiControls.CodeInput:Get() or ""
					local ok, msg = QuestsShop:RedeemCode(text)
					notify("Codes", msg, ok and COLOR_OK or COLOR_WARN, 2.5)
				end,
			},
			{
				Text = "Open Codes UI",
				Color = COLOR_INFO,
				Callback = function()
					local ok, msg = QuestsShop:OpenCodesUI()
					notify("Codes", msg, ok and COLOR_OK or COLOR_WARN, 2)
				end,
			},
		},
	})
end)

--====================================================
-- TAB 4: TELEPORTS & MOVE
--====================================================
buildTabSafe(tabMove, "Teleports & Move", function(Tab)
	moveStatusPara = Tab:CreateParagraph({
		Title = "Position & Movement Telemetry",
		Content = MoveTP:GetStatusText(),
		MinHeight = 76,
		AccentColor = COLOR_FROST,
	})

	Tab:CreateSection("Lobby Teleports")

	local tpOptions = MoveTP:GetTeleportOptions()
	catalogState.tpOptions = tpOptions
	catalogState.selectedTp = tpOptions[1] or "SpawnLocation"

	uiControls.TeleportDropdown = Tab:CreateDropdown({
		Name = "Lobby Destination",
		Options = tpOptions,
		CurrentOption = catalogState.selectedTp,
		Callback = function(opt: string)
			catalogState.selectedTp = opt
		end,
	})

	Tab:CreateButtonRow({
		Height = 36,
		Buttons = {
			{
				Text = "Teleport",
				Color = COLOR_INFO,
				Callback = function()
					local ok, msg = MoveTP:TeleportToName(catalogState.selectedTp)
					moveStatusPara:Set({ Content = MoveTP:GetStatusText() })
					notify("Teleport", msg .. " -> " .. catalogState.selectedTp, ok and COLOR_OK or COLOR_WARN, 2)
				end,
			},
			{
				Text = "Nearest Prompt",
				Color = COLOR_OK,
				Callback = function()
					local ok, msg = MoveTP:InteractNearestPrompt()
					notify("Interact", msg, ok and COLOR_OK or COLOR_WARN, 2)
				end,
			},
		},
	})

	Tab:CreateButtonRow({
		Height = 34,
		Buttons = {
			{
				Text = "Vendor",
				Callback = function()
					local ok, msg = MoveTP:TeleportToName("Upgrade Vendor")
					notify("Teleport", ok and "At Upgrade Vendor" or msg, ok and COLOR_OK or COLOR_WARN, 2)
				end,
			},
			{
				Text = "Loot Chest",
				Callback = function()
					local ok, msg = MoveTP:TeleportToName("Loot Chest")
					notify("Teleport", ok and "At Loot Chest" or msg, ok and COLOR_OK or COLOR_WARN, 2)
				end,
			},
			{
				Text = "Driver",
				Callback = function()
					local ok, msg = MoveTP:TeleportToName("Driver (Main World)")
					notify("Teleport", ok and "At Driver" or msg, ok and COLOR_OK or COLOR_WARN, 2)
				end,
			},
			{
				Text = "Open Pad",
				Callback = function()
					local ok, msg = MoveTP:TeleportToName("Nearest Open Queue Pad")
					notify("Teleport", ok and "At Open Queue Pad" or msg, ok and COLOR_OK or COLOR_WARN, 2)
				end,
			},
		},
	})

	Tab:CreateSection("Character Movement")

	uiControls.WalkSpeedToggle = Tab:CreateToggle({
		Name = "Custom WalkSpeed",
		CurrentValue = featureStates.CustomWalkSpeed,
		Callback = function(on: boolean)
			if _isResetting then return end
			featureStates.CustomWalkSpeed = (on == true)
			MoveTP:SetWalkSpeed(on, featureStates.WalkSpeedValue)
			moveStatusPara:Set({ Content = MoveTP:GetStatusText() })
		end,
	})

	uiControls.WalkSpeedSlider = Tab:CreateSlider({
		Name = "WalkSpeed Value",
		Range = { 16, 120 },
		Increment = 1,
		Suffix = " ws",
		CurrentValue = featureStates.WalkSpeedValue,
		Callback = function(val: number)
			if _isResetting then return end
			featureStates.WalkSpeedValue = val
			MoveTP:SetWalkSpeed(featureStates.CustomWalkSpeed, val)
			moveStatusPara:Set({ Content = MoveTP:GetStatusText() })
		end,
	})

	uiControls.JumpPowerToggle = Tab:CreateToggle({
		Name = "Custom JumpPower",
		CurrentValue = featureStates.CustomJumpPower,
		Callback = function(on: boolean)
			if _isResetting then return end
			featureStates.CustomJumpPower = (on == true)
			MoveTP:SetJumpPower(on, featureStates.JumpPowerValue)
			moveStatusPara:Set({ Content = MoveTP:GetStatusText() })
		end,
	})

	uiControls.JumpPowerSlider = Tab:CreateSlider({
		Name = "JumpPower Value",
		Range = { 50, 180 },
		Increment = 1,
		Suffix = " jp",
		CurrentValue = featureStates.JumpPowerValue,
		Callback = function(val: number)
			if _isResetting then return end
			featureStates.JumpPowerValue = val
			MoveTP:SetJumpPower(featureStates.CustomJumpPower, val)
			moveStatusPara:Set({ Content = MoveTP:GetStatusText() })
		end,
	})

	uiControls.InfiniteJumpToggle = Tab:CreateToggle({
		Name = "Infinite Jump",
		CurrentValue = featureStates.InfiniteJump,
		Callback = function(on: boolean)
			if _isResetting then return end
			featureStates.InfiniteJump = (on == true)
			MoveTP:SetInfiniteJump(on)
			moveStatusPara:Set({ Content = MoveTP:GetStatusText() })
		end,
	})

	uiControls.FlyToggle = Tab:CreateToggle({
		Name = "Fly Mode (WASD + Space/Ctrl)",
		CurrentValue = featureStates.Fly,
		Callback = function(on: boolean)
			if _isResetting then return end
			featureStates.Fly = (on == true)
			MoveTP:SetFly(on, featureStates.FlySpeed)
			moveStatusPara:Set({ Content = MoveTP:GetStatusText() })
			notify("Fly Mode", on and "Enabled" or "Disabled", on and COLOR_OK or COLOR_ERR, 2)
		end,
	})

	uiControls.FlySpeedSlider = Tab:CreateSlider({
		Name = "Fly Speed",
		Range = { 20, 200 },
		Increment = 5,
		Suffix = " spd",
		CurrentValue = featureStates.FlySpeed,
		Callback = function(val: number)
			if _isResetting then return end
			featureStates.FlySpeed = val
			MoveTP:SetFly(featureStates.Fly, val)
			moveStatusPara:Set({ Content = MoveTP:GetStatusText() })
		end,
	})

	uiControls.NoclipToggle = Tab:CreateToggle({
		Name = "Noclip",
		CurrentValue = featureStates.Noclip,
		Callback = function(on: boolean)
			if _isResetting then return end
			featureStates.Noclip = (on == true)
			MoveTP:SetNoclip(on)
			moveStatusPara:Set({ Content = MoveTP:GetStatusText() })
			notify("Noclip", on and "Enabled" or "Disabled", on and COLOR_OK or COLOR_ERR, 2)
		end,
	})

	Tab:CreateButton({
		Name = "Reset Speed & Jump",
		Description = "Disables custom speed/jump overrides and restores default values",
		AccentColor = COLOR_WARN,
		BadgeText = "Reset",
		Callback = function()
			_isResetting = true
			featureStates.CustomWalkSpeed = false
			featureStates.CustomJumpPower = false
			featureStates.WalkSpeedValue = 32
			featureStates.JumpPowerValue = 75
			MoveTP:ResetMovementDefaults()
			if uiControls.WalkSpeedToggle then uiControls.WalkSpeedToggle:Set(false, true) end
			if uiControls.JumpPowerToggle then uiControls.JumpPowerToggle:Set(false, true) end
			if uiControls.WalkSpeedSlider then uiControls.WalkSpeedSlider:Set(32, true) end
			if uiControls.JumpPowerSlider then uiControls.JumpPowerSlider:Set(75, true) end
			_isResetting = false
			moveStatusPara:Set({ Content = MoveTP:GetStatusText() })
			notify("Movement", "Restored default WalkSpeed & JumpPower", COLOR_INFO, 2)
		end,
	})
end)

--====================================================
-- RESET, CATALOG SYNC & REFRESH HELPERS
--====================================================
local function refreshActiveTabStatus(tabName: string)
	if tabName == "PVE Lobby" and queueStatusPara then
		queueStatusPara:Set({ Content = LobbyQueue:GetStatusText() })
	elseif tabName == "Upgrades & Loot" and progStatusPara then
		progStatusPara:Set({ Content = ProgressionLoot:GetStatusText() })
	elseif tabName == "Quests & Shop" and questStatusPara then
		questStatusPara:Set({ Content = QuestsShop:GetStatusText() })
	elseif tabName == "Teleports & Move" and moveStatusPara then
		moveStatusPara:Set({ Content = MoveTP:GetStatusText() })
	end
end

local function syncCatalogDropdown(
	ctrl: any,
	sigKey: string,
	prevId: string?,
	opts: { string },
	l2i: { [string]: string },
	i2l: { [string]: string },
	dstL2I: { [string]: string },
	dstI2L: { [string]: string },
	onResolved: ((string, boolean) -> ())?
)
	if not ctrl then
		return
	end
	local sig = table.concat(opts, "|")
	if sig == (catalogState :: any)[sigKey] then
		return
	end
	;(catalogState :: any)[sigKey] = sig
	copyMapInto(dstL2I, l2i)
	copyMapInto(dstI2L, i2l)
	ctrl:Refresh(opts, true, true)
	local keptExact = (type(prevId) == "string" and dstI2L[prevId] ~= nil)
	local lbl = (keptExact and dstI2L[prevId :: string]) or opts[1]
	if lbl then
		ctrl:Set(lbl, true)
		local resolvedId = dstL2I[lbl] or (keptExact and (prevId :: string)) or lbl
		if onResolved then
			onResolved(resolvedId, not keptExact)
		end
	end
end

local function refreshDeferredCatalogs()
	if not monitorActive then
		return
	end
	pcall(function()
		GameBridge:InitPlayerDataSync()

		local evOpts, evL2I, evI2L = LobbyQueue:GetEventOptions()
		syncCatalogDropdown(
			uiControls.EventDropdown,
			"sigEvents",
			LobbyQueue:GetConfig().EventId or featureStates.EventId,
			evOpts,
			evL2I,
			evI2L,
			catalogState.evLabelToId,
			catalogState.evIdToLabel,
			function(resolvedId, didFallback)
				if didFallback then
					featureStates.EventId = resolvedId
					LobbyQueue:SetEventId(resolvedId)
				end
			end
		)

		local diffOpts, diffL2I, diffI2L = LobbyQueue:GetDifficultyOptions()
		syncCatalogDropdown(
			uiControls.DifficultyDropdown,
			"sigDiffs",
			LobbyQueue:GetConfig().DifficultyId or featureStates.DifficultyId,
			diffOpts,
			diffL2I,
			diffI2L,
			catalogState.diffLabelToId,
			catalogState.diffIdToLabel,
			function(resolvedId, didFallback)
				if didFallback then
					featureStates.DifficultyId = resolvedId
					LobbyQueue:SetDifficultyId(resolvedId)
				end
			end
		)

		local statOpts, statL2I, statI2L = ProgressionLoot:GetStatOptions()
		syncCatalogDropdown(
			uiControls.TargetStatDropdown,
			"sigStats",
			ProgressionLoot:GetSelectedStat() or featureStates.SelectedStat,
			statOpts,
			statL2I,
			statI2L,
			catalogState.statLabelToId,
			catalogState.statIdToLabel,
			function(resolvedId, didFallback)
				if didFallback then
					featureStates.SelectedStat = resolvedId
					ProgressionLoot:SetSelectedStat(resolvedId)
				end
			end
		)

		local ptOpts, ptL2I, ptI2L = ProgressionLoot:GetPointAgentOptions()
		syncCatalogDropdown(
			uiControls.PointAgentDropdown,
			"sigPointAgents",
			ProgressionLoot:GetPointTargetAgent() or featureStates.PointTargetAgent,
			ptOpts,
			ptL2I,
			ptI2L,
			catalogState.pointLabelToId,
			catalogState.pointIdToLabel,
			function(resolvedId, didFallback)
				if didFallback then
					featureStates.PointTargetAgent = resolvedId
					ProgressionLoot:SetPointTargetAgent(resolvedId)
				end
			end
		)

		local agOpts, agL2I, agI2L = QuestsShop:GetAgentOptions()
		syncCatalogDropdown(
			uiControls.AgentDropdown,
			"sigAgents",
			catalogState.selectedAgentId,
			agOpts,
			agL2I,
			agI2L,
			catalogState.agentLabelToId,
			catalogState.agentIdToLabel,
			function(resolvedId)
				catalogState.selectedAgentId = resolvedId or "Gojo"
			end
		)

		local itemOpts, itemL2I, itemI2L = QuestsShop:GetItemShopOptions()
		syncCatalogDropdown(
			uiControls.ShopItemDropdown,
			"sigItems",
			catalogState.selectedItemId,
			itemOpts,
			itemL2I,
			itemI2L,
			catalogState.itemLabelToId,
			catalogState.itemIdToLabel,
			function(resolvedId)
				catalogState.selectedItemId = resolvedId or "HammerShatter"
			end
		)
	end)
end

GameBridge:OnPlayerDataUpdated(function()
	task.defer(refreshDeferredCatalogs)
	task.defer(function()
		if monitorActive then
			refreshActiveTabStatus(Window:GetActiveTabName())
		end
	end)
end)

local function updateHideButtonLabel(keyName: string)
	local label = "Hide (" .. tostring(keyName) .. ")"
	local btn = uiControls.HideMenuBtn
	if type(btn) == "table" and type(btn.SetTitle) == "function" then
		btn:SetTitle(label)
	elseif typeof(btn) == "Instance" then
		local h = Window:GetButtonHandleForFrame(btn)
		if h and type(h.SetTitle) == "function" then
			h:SetTitle(label)
		elseif btn:IsA("TextButton") then
			btn.Text = label
		end
	end
end

local function resetAllFeaturesToDefault(reason: string?)
	if _isResetting then
		return
	end
	_isResetting = true

	local defaults = getDefaultFeatureStates()
	for k, v in pairs(defaults) do
		featureStates[k] = v
	end

	applyFeatureStatesToModules()
	MoveTP:ResetMovementDefaults()
	Window:SetToggleKey(resolveToggleKeyEnum(featureStates.ToggleKey))
	updateHideButtonLabel(featureStates.ToggleKey)

	local resetBoolMap = {
		FriendsOnly = false,
		Mutators = false,
		Hardcore = false,
		AutoJoinPad = false,
		AutoConfirmQueue = false,
		AutoAcceptPortal = false,
		AutoIntroSkip = false,
		AutoPickAugment = false,
		AutoRevive = false,
		AutoUpgrade = false,
		AutoChestFarm = false,
		AutoAugmentClaim = false,
		AutoQuests = false,
		WalkSpeedToggle = false,
		JumpPowerToggle = false,
		InfiniteJumpToggle = false,
		FlyToggle = false,
		NoclipToggle = false,
		LowEndMode = false,
		AntiAfkToggle = true,
	}
	for ctrlKey, val in pairs(resetBoolMap) do
		if uiControls[ctrlKey] and uiControls[ctrlKey].Set then
			uiControls[ctrlKey]:Set(val, true)
		end
	end

	if uiControls.PartySizeSlider then uiControls.PartySizeSlider:Set(4, true) end
	if uiControls.WalkSpeedSlider then uiControls.WalkSpeedSlider:Set(32, true) end
	if uiControls.JumpPowerSlider then uiControls.JumpPowerSlider:Set(75, true) end
	if uiControls.FlySpeedSlider then uiControls.FlySpeedSlider:Set(65, true) end

	if uiControls.EventDropdown then
		local lbl = catalogState.evIdToLabel[defaults.EventId]
		if lbl then uiControls.EventDropdown:Set(lbl, true) end
	end
	if uiControls.DifficultyDropdown then
		local lbl = catalogState.diffIdToLabel[defaults.DifficultyId]
		if lbl then uiControls.DifficultyDropdown:Set(lbl, true) end
	end
	if uiControls.TargetStatDropdown then
		local lbl = catalogState.statIdToLabel[defaults.SelectedStat]
		if lbl then uiControls.TargetStatDropdown:Set(lbl, true) end
	end
	if uiControls.PointAgentDropdown then
		local lbl = catalogState.pointIdToLabel[defaults.PointTargetAgent]
		if lbl then uiControls.PointAgentDropdown:Set(lbl, true) end
	end
	if uiControls.CrateTypeDropdown then
		local lbl = catalogState.crateIdToLabel[defaults.CratePriority]
		if lbl then uiControls.CrateTypeDropdown:Set(lbl, true) end
	end
	if uiControls.AgentDropdown then
		local agOpts = QuestsShop:GetAgentOptions()
		if agOpts[1] then
			uiControls.AgentDropdown:Set(agOpts[1], true)
			catalogState.selectedAgentId = catalogState.agentLabelToId[agOpts[1]] or "Gojo"
		end
	end
	if uiControls.ShopItemDropdown then
		local itemOpts = QuestsShop:GetItemShopOptions()
		if itemOpts[1] then
			uiControls.ShopItemDropdown:Set(itemOpts[1], true)
			catalogState.selectedItemId = catalogState.itemLabelToId[itemOpts[1]] or "HammerShatter"
		end
	end
	if uiControls.TeleportDropdown and catalogState.tpOptions[1] then
		uiControls.TeleportDropdown:Set(catalogState.tpOptions[1], true)
		catalogState.selectedTp = catalogState.tpOptions[1]
	end
	if uiControls.ToggleKeyDropdown then
		uiControls.ToggleKeyDropdown:Set(defaults.ToggleKey, true)
	end
	if uiControls.CodeInput then
		uiControls.CodeInput:Set("")
	end

	refreshActiveTabStatus(Window:GetActiveTabName())

	_isResetting = false
	notify("ZeroSnowHub", reason or "Reset all features to default!", COLOR_INFO, 3.5)
end

--====================================================
-- TAB 5: SETTINGS
--====================================================
local unloadAll: () -> ()

buildTabSafe(tabSettings, "Settings", function(Tab)
	Tab:CreateSection("Hub Settings")

	uiControls.AntiAfkToggle = Tab:CreateToggle({
		Name = "Anti-AFK",
		CurrentValue = featureStates.AntiAFK,
		Callback = function(enabled: boolean)
			if _isResetting then return end
			featureStates.AntiAFK = (enabled == true)
			MoveTP:SetAntiAfk(enabled)
			notify("Anti-AFK", enabled and "Enabled" or "Disabled", enabled and COLOR_OK or COLOR_ERR, 2)
		end,
	})

	uiControls.LowEndMode = Tab:CreateToggle({
		Name = "Low-End Mode (Instant UI)",
		Description = "Disables UI tween animations for lower frame overhead",
		CurrentValue = featureStates.LowEndMode,
		Callback = function(enabled: boolean)
			if _isResetting then return end
			featureStates.LowEndMode = (enabled == true)
			ZeroSnowUI:SetLowEndMode(enabled)
		end,
	})

	uiControls.ToggleKeyDropdown = Tab:CreateDropdown({
		Name = "Menu Toggle Key",
		Options = TOGGLE_KEY_OPTIONS,
		CurrentOption = featureStates.ToggleKey,
		Callback = function(keyName: string)
			if _isResetting then return end
			featureStates.ToggleKey = keyName
			Window:SetToggleKey(resolveToggleKeyEnum(keyName))
			updateHideButtonLabel(keyName)
			notify("Toggle Key", "Menu shortcut set to " .. tostring(keyName), COLOR_INFO, 2)
		end,
	})

	local navRow = Tab:CreateButtonRow({
		Height = 36,
		Buttons = {
			{
				Text = "Center Menu",
				Color = COLOR_INFO,
				Callback = function()
					Window:Center()
				end,
			},
			{
				Text = "Minimize",
				Color = COLOR_FROST,
				Callback = function()
					Window:SetMinimized(not Window:IsMinimized())
				end,
			},
			{
				Text = "Hide (" .. tostring(featureStates.ToggleKey) .. ")",
				Color = COLOR_WARN,
				Callback = function()
					Window:SetVisible(false)
				end,
			},
		},
	})
	if navRow then
		uiControls.HideMenuBtn = navRow:FindFirstChild("Btn_3")
	end

	Tab:CreateSection("Hub Info & Session")

	Tab:CreateParagraph({
		Title = "ZeroSnowHub — Crystal Edition",
		Image = ZeroSnowUI:GetIcon(),
		ImageSize = 36,
		Content = "Powered by WindUI v1.6.66 • In-Memory Mode (Zero Workspace Files).",
		MinHeight = 60,
		AccentColor = COLOR_INFO,
	})

	Tab:CreateButtonRow({
		Height = 36,
		Buttons = {
			{
				Text = "Reset Features",
				Color = COLOR_WARN,
				Callback = function()
					resetAllFeaturesToDefault("Reset all features to initial default state!")
				end,
			},
			{
				Text = "Unload Hub",
				Color = COLOR_ERR,
				Callback = function()
					if unloadAll then
						unloadAll()
					end
				end,
			},
		},
	})
end)

GameBridge:SetUiBuildMode(false)

--====================================================
-- ASYNC PRELOAD & HYDRATION (WATCHDOG-GUARDED)
--====================================================
local function preloadAndHydrateAsync()
	if not monitorActive then
		return
	end
	GameBridge:SetUiBuildMode(false)

	pcall(function()
		local ReplicatedStorage = game:GetService("ReplicatedStorage")
		local pkgs = ReplicatedStorage:FindFirstChild("Packages") or ReplicatedStorage:WaitForChild("Packages", 0.5)
		local bnInst = pkgs and (pkgs:FindFirstChild("BridgeNet") or pkgs:WaitForChild("BridgeNet", 0.4))
		if bnInst then
			GameBridge:SafeRequireTimed(bnInst, 0.4)
		end
		GameBridge:InitPlayerDataSync()
	end)

	local netNames = { "PVEQueue", "PVEPortal", "PVERun", "PVEProgression", "Quests", "ItemShop", "Gamemodes" }
	for _, netName in ipairs(netNames) do
		if not monitorActive then
			return
		end
		pcall(function()
			GameBridge:GetNetwork(netName, true, 0.4)
		end)
	end
	pcall(function() LobbyQueue:BindListeners() end)
	pcall(function() ProgressionLoot:BindListeners() end)
	pcall(function() QuestsShop:BindListeners() end)
	pcall(function() GameBridge:TryRequireControllerTimed("Progression/ProgressionController", false, 0.35) end)
	pcall(function() GameBridge:TryRequireControllerTimed("Progression/OpenQueue", false, 0.35) end)

	local sharedPaths = {
		"Modes",
		"PVE/QueueDefinitions",
		"PVE/Difficulties",
		"PVE/Mutators",
		"PVE/Hardcore",
		"PVE/ProgressionPVE",
		"PVE/AugmentIndex",
		"Progression/LootSlots",
		"Progression/LootItems",
		"Progression/LootData",
		"Quests/States",
		"ItemData",
	}
	for _, relPath in ipairs(sharedPaths) do
		if not monitorActive then
			return
		end
		pcall(function()
			GameBridge:GetSharedData(relPath, true, 0.4)
		end)
	end

	pcall(function()
		local ReplicatedStorage = game:GetService("ReplicatedStorage")
		local shared = ReplicatedStorage:FindFirstChild("Shared") or ReplicatedStorage:WaitForChild("Shared", 0.4)
		local data = shared and (shared:FindFirstChild("Data") or shared:WaitForChild("Data", 0.4))
		local agentFolder = data and (data:FindFirstChild("Agent") or data:WaitForChild("Agent", 0.4))
		if agentFolder then
			local deadline = os.clock() + 4.0
			for i, m in ipairs(agentFolder:GetDescendants()) do
				if not monitorActive or os.clock() > deadline then
					break
				end
				if m:IsA("ModuleScript") then
					GameBridge:SafeRequireTimed(m, 0.4)
					if i % 6 == 0 then
						task.wait()
					end
				end
			end
		end
	end)

	if monitorActive then
		pcall(function()
			GameBridge:GetSharedData("Progression/ProgressionAgents", true, 0.4)
		end)
	end

	if monitorActive then
		refreshDeferredCatalogs()
		refreshActiveTabStatus(Window:GetActiveTabName())
	end
end

task.spawn(preloadAndHydrateAsync)

--====================================================
-- LIFECYCLE & STATUS MONITOR (1.5s)
--====================================================
Window:OnTabChanged(function(tabName: string)
	if monitorActive then
		refreshActiveTabStatus(tabName)
	end
end)

unloadAll = function()
	monitorActive = false
	LobbyQueue:Destroy()
	ProgressionLoot:Destroy()
	QuestsShop:Destroy()
	MoveTP:Destroy()
	GameBridge:Destroy()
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
	GameBridge = GameBridge,
	LobbyQueue = LobbyQueue,
	ProgressionLoot = ProgressionLoot,
	QuestsShop = QuestsShop,
	MoveTP = MoveTP,
	ResetToDefault = resetAllFeaturesToDefault,
	Unload = unloadAll,
})

task.spawn(function()
	local catalogRefreshTicks = 0
	while monitorActive do
		task.wait(1.5)
		if not monitorActive then
			break
		end
		catalogRefreshTicks += 1
		if catalogRefreshTicks <= 8 or (catalogRefreshTicks % 4 == 0) then
			refreshDeferredCatalogs()
		end
		if monitorActive and Window:IsVisible() and not Window:IsMinimized() then
			if not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
				refreshActiveTabStatus(Window:GetActiveTabName())
			end
		end
	end
end)

notify("ZeroSnowHub", "Jujutsu Beatdown • Anti-AFK ON", COLOR_INFO, 2.5)
