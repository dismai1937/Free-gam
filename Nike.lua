local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local VirtualInputManager = game:GetService("VirtualInputManager")
local VirtualUser = game:GetService("VirtualUser")
local HttpService = game:GetService("HttpService")

local player = Players.LocalPlayer
local SAVE_FILE = "skibi_defense_loadout_" .. tostring(game.PlaceId) .. ".json"

local function safeCClosure(fn)
	if type(newcclosure) == "function" then
		local ok, wrapped = pcall(newcclosure, fn)
		if ok and type(wrapped) == "function" then
			return wrapped
		end
	end
	return fn
end

local function isCallerFromScript()
	if type(checkcaller) == "function" then
		local ok, res = pcall(checkcaller)
		if ok then
			return res
		end
	end
	return false
end

player.Idled:Connect(function()
	pcall(function()
		VirtualUser:CaptureController()
		VirtualUser:ClickButton2(Vector2.new())
	end)
end)

local presets = {}
local savedGroupCache = {}
local isRecording = false
local isScriptFiring = false
local isMinimized = false
local isClosed = false
local autoUpgradeAll = false
local autoSpeed2x = false
local autoReplay = false
local autoClickStart = false
local upgradeInterval = 3

local needReapplySpeed = true
local lastWaveNumber = nil

local autoGroupLoops = {}
local capturedUpgradeRemote = nil
local capturedUpgradeArgs = nil

local IGNORED_KEYWORDS = {
	"preview", "ghost", "hover", "look", "rotate", "tilt",
	"head", "neck", "sync", "mouse", "cursor", "aim", "move"
}

local UPGRADE_KEYWORDS = {
	"upgrade", "upgradeall", "upgrade all", "nâng cấp", "up all", "nâng cấp tất cả"
}

local function makeCircle(guiObj)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = guiObj
	return corner
end

local function containsAny(str, list)
	local low = string.lower(tostring(str or ""))
	for _, kw in ipairs(list) do
		if string.find(low, string.lower(kw), 1, true) then
			return true
		end
	end
	return false
end

local function getInstancePath(inst)
	local parts = {}
	local cur = inst
	while cur and cur ~= game do
		table.insert(parts, 1, cur.Name)
		cur = cur.Parent
	end
	return parts
end

local function resolveInstancePath(parts)
	if type(parts) ~= "table" or #parts == 0 then return nil end
	local cur = game
	for _, name in ipairs(parts) do
		cur = cur:FindFirstChild(name)
		if not cur then return nil end
	end
	return cur
end

local function serializeArgs(args)
	local out = {}
	local detectedName = "Unit"
	for i, v in ipairs(args) do
		local t = typeof(v)
		if t == "string" then
			out[i] = { type = "string", val = v }
			if #v > 2 and v ~= "Place" and v ~= "PlaceUnit" and v ~= "Spawn" and v ~= "Deploy" then
				detectedName = v
			end
		elseif t == "number" then
			out[i] = { type = "number", val = v }
		elseif t == "boolean" then
			out[i] = { type = "boolean", val = v }
		elseif t == "CFrame" then
			out[i] = { type = "CFrame", val = { v:GetComponents() } }
		elseif t == "Vector3" then
			out[i] = { type = "Vector3", val = { v.X, v.Y, v.Z } }
		else
			out[i] = { type = "nil", val = nil }
		end
	end
	return out, detectedName
end

local function deserializeArgs(serialized)
	local out = {}
	for i, item in ipairs(serialized) do
		if item.type == "string" or item.type == "number" or item.type == "boolean" then
			out[i] = item.val
		elseif item.type == "CFrame" and type(item.val) == "table" and #item.val == 12 then
			out[i] = CFrame.new(unpack(item.val))
		elseif item.type == "Vector3" and type(item.val) == "table" and #item.val == 3 then
			out[i] = Vector3.new(item.val[1], item.val[2], item.val[3])
		else
			out[i] = nil
		end
	end
	return out
end

local function isDuplicatePreset(unitName, x, z)
	for _, item in ipairs(presets) do
		if item.unitName == unitName and item.x and item.z then
			if math.abs(item.x - x) < 3 and math.abs(item.z - z) < 3 then
				return true
			end
		end
	end
	return false
end

local function saveAllData()
	if type(writefile) ~= "function" then return end
	local savedGroups = {}
	for unitName, cfg in pairs(autoGroupLoops) do
		if type(cfg) == "table" then
			savedGroups[unitName] = {
				enabled = cfg.enabled == true,
				interval = tonumber(cfg.interval) or 5
			}
		end
	end

	local payload = {
		presets = presets,
		groupSettings = savedGroups,
		settings = {
			autoSpeed2x = autoSpeed2x,
			autoUpgradeAll = autoUpgradeAll,
			autoReplay = autoReplay,
			autoClickStart = autoClickStart,
			upgradeInterval = upgradeInterval
		}
	}
	pcall(writefile, SAVE_FILE, HttpService:JSONEncode(payload))
end

local function loadAllData()
	if not (type(isfile) == "function" and type(readfile) == "function") then return end
	local okExists, exists = pcall(isfile, SAVE_FILE)
	if not okExists or not exists then return end
	local okRead, raw = pcall(readfile, SAVE_FILE)
	if not okRead or not raw or raw == "" then return end
	local okJson, decoded = pcall(HttpService.JSONDecode, HttpService, raw)
	if not okJson or type(decoded) ~= "table" then return end

	if type(decoded.presets) == "table" then
		presets = decoded.presets
	elseif #decoded > 0 then
		presets = decoded
	end

	if type(decoded.groupSettings) == "table" then
		savedGroupCache = decoded.groupSettings
	end

	if type(decoded.settings) == "table" then
		local s = decoded.settings
		if type(s.autoSpeed2x) == "boolean" then autoSpeed2x = s.autoSpeed2x end
		if type(s.autoUpgradeAll) == "boolean" then autoUpgradeAll = s.autoUpgradeAll end
		if type(s.autoReplay) == "boolean" then autoReplay = s.autoReplay end
		if type(s.autoClickStart) == "boolean" then autoClickStart = s.autoClickStart end
		if type(s.upgradeInterval) == "number" and s.upgradeInterval >= 0.5 then
			upgradeInterval = s.upgradeInterval
		end
	end
end

loadAllData()

local function isSpotOccupied(x, z)
	if not (x and z) then return false end
	local targetVec = Vector2.new(x, z)
	local char = player.Character

	local searchRoots = {}
	for _, name in ipairs({ "Units", "Towers", "PlacedUnits", "Entities", "Troops" }) do
		local folder = Workspace:FindFirstChild(name)
		if folder then
			table.insert(searchRoots, folder)
		end
	end
	if #searchRoots == 0 then
		searchRoots = { Workspace }
	end

	for _, root in ipairs(searchRoots) do
		for _, obj in ipairs(root:GetChildren()) do
			if obj:IsA("Model") and obj ~= char and not Players:GetPlayerFromCharacter(obj) then
				local lowName = string.lower(obj.Name)
				if not string.find(lowName, "preview", 1, true) and not string.find(lowName, "ghost", 1, true) then
					local pivot = obj:GetPivot().Position
					local dist2D = (Vector2.new(pivot.X, pivot.Z) - targetVec).Magnitude
					if dist2D <= 2.8 then
						return true
					end
				end
			end
		end
	end

	return false
end

local function getButtonText(btn)
	local texts = {}
	if (btn:IsA("TextButton") or btn:IsA("TextLabel")) and btn.Text ~= "" then
		table.insert(texts, btn.Text)
	end
	for _, child in ipairs(btn:GetDescendants()) do
		if (child:IsA("TextLabel") or child:IsA("TextButton")) and child.Text ~= "" then
			table.insert(texts, child.Text)
		end
	end
	return table.concat(texts, " ")
end

local function isButtonActionable(obj)
	if not obj or not (obj:IsA("GuiButton") or obj:IsA("ImageButton") or obj:IsA("TextButton")) then
		return false
	end
	local cur = obj
	while cur and cur ~= game do
		if cur:IsA("ScreenGui") and not cur.Enabled then
			return false
		end
		if cur:IsA("GuiObject") and not cur.Visible then
			return false
		end
		cur = cur.Parent
	end
	return true
end

local function findExactGameButton(exactPhrases, blockedPhrases)
	local pg = player:FindFirstChild("PlayerGui")
	if not pg then return nil end
	local ownGui = pg:FindFirstChild("SkibiDefenseLoadout")
	local testGui = pg:FindFirstChild("SkibiTestGui")

	for _, obj in ipairs(pg:GetDescendants()) do
		if isButtonActionable(obj)
			and (not ownGui or not obj:IsDescendantOf(ownGui))
			and (not testGui or not obj:IsDescendantOf(testGui)) then
			local combined = string.lower(tostring(obj.Name) .. " " .. getButtonText(obj))
			local isBlocked = false
			if blockedPhrases then
				for _, b in ipairs(blockedPhrases) do
					if string.find(combined, string.lower(b), 1, true) then
						isBlocked = true
						break
					end
				end
			end
			if not isBlocked then
				for _, kw in ipairs(exactPhrases) do
					if string.find(combined, string.lower(kw), 1, true) then
						return obj
					end
				end
			end
		end
	end
	return nil
end

local function tapAtScreenPos(x, y)
	pcall(function()
		VirtualInputManager:SendMouseButtonEvent(x, y, 0, true, game, 1)
		task.wait(0.05)
		VirtualInputManager:SendMouseButtonEvent(x, y, 0, false, game, 1)
	end)
end

local function clickGuiButton(btn)
	if not btn or not btn:IsA("GuiButton") then return false end
	local fired = false
	pcall(function()
		if type(firesignal) == "function" then
			firesignal(btn.MouseButton1Click)
			fired = true
		end
	end)
	pcall(function()
		if type(getconnections) == "function" then
			for _, conn in ipairs(getconnections(btn.MouseButton1Click)) do
				conn:Fire()
				fired = true
			end
			for _, conn in ipairs(getconnections(btn.Activated)) do
				conn:Fire()
				fired = true
			end
		end
	end)
	pcall(function()
		btn.Activated:Fire()
		fired = true
	end)
	local absPos = btn.AbsolutePosition
	local absSize = btn.AbsoluteSize
	if absSize.X > 0 and absSize.Y > 0 then
		tapAtScreenPos(absPos.X + absSize.X * 0.5, absPos.Y + absSize.Y * 0.5)
		fired = true
	end
	return fired
end

local function getSpeedButton()
	local pg = player:FindFirstChild("PlayerGui")
	if not pg then return nil end
	return pg:FindFirstChild("speedButton", true)
end

local function isSpeed1x(btn)
	if not btn then return false end
	local checkRoots = { btn, btn.Parent }
	for _, root in ipairs(checkRoots) do
		if root then
			for _, d in ipairs(root:GetDescendants()) do
				if (d:IsA("TextLabel") or d:IsA("TextButton")) and d.Visible and d.Text ~= "" then
					if string.find(string.lower(d.Text), "1x", 1, true) then
						return true
					end
				end
			end
		end
	end
	return false
end

local function getWaveNumber()
	local pg = player:FindFirstChild("PlayerGui")
	if not pg then return nil end
	local ownGui = pg:FindFirstChild("SkibiDefenseLoadout")
	for _, d in ipairs(pg:GetDescendants()) do
		if (d:IsA("TextLabel") or d:IsA("TextButton")) and d.Visible and d.Text ~= "" and (not ownGui or not d:IsDescendantOf(ownGui)) then
			local w = string.match(string.upper(d.Text), "WAVE%s*(%d+)")
			if w then
				return tonumber(w)
			end
		end
	end
	return nil
end

local function pressSpeedButton()
	local btn = getSpeedButton()
	if not btn then return false end
	if btn:IsA("ImageButton") or btn:IsA("TextButton") then
		if type(firesignal) == "function" then
			local ok = pcall(function()
				firesignal(btn.MouseButton1Click)
			end)
			if ok then return true end
		end
		return clickGuiButton(btn)
	end
	return false
end

local function triggerUpgradeAll()
	local btn = findExactGameButton(
		{ "upgrade all", "upgradeall", "up all", "nâng cấp tất cả" },
		{ "skip", "wave", "auto skip" }
	)
	if btn and clickGuiButton(btn) then
		return true
	end

	if capturedUpgradeRemote then
		isScriptFiring = true
		pcall(function()
			if capturedUpgradeRemote:IsA("RemoteEvent") then
				capturedUpgradeRemote:FireServer(unpack(capturedUpgradeArgs or {}))
			elseif capturedUpgradeRemote:IsA("RemoteFunction") then
				task.spawn(function()
					capturedUpgradeRemote:InvokeServer(unpack(capturedUpgradeArgs or {}))
				end)
			end
		end)
		task.defer(function() isScriptFiring = false end)
		return true
	end

	return false
end

local function resolveClickableAncestor(obj)
	local cur = obj
	while cur and cur ~= game do
		if cur:IsA("GuiButton") and isButtonActionable(cur) then
			return cur
		end
		cur = cur.Parent
	end
	return nil
end

local function findStartButton()
	local pg = player:FindFirstChild("PlayerGui")
	if not pg then return nil end
	local ownGui = pg:FindFirstChild("SkibiDefenseLoadout")
	local testGui = pg:FindFirstChild("SkibiTestGui")

	local startPhrases = {
		"click to start", "clicktostart", "tap to start", "taptostart",
		"start game", "start match", "play", "deploy", "start"
	}
	local blockedPhrases = {
		"replay", "play again", "restart", "shop", "store", "settings",
		"auto", "skip", "upgrade", "inventory", "codes", "mute"
	}

	for _, obj in ipairs(pg:GetDescendants()) do
		if (not ownGui or not obj:IsDescendantOf(ownGui))
			and (not testGui or not obj:IsDescendantOf(testGui)) then
			local btn = resolveClickableAncestor(obj)
			if btn then
				local combined = string.lower(tostring(btn.Name) .. " " .. tostring(obj.Name) .. " " .. getButtonText(btn))
				local blocked = false
				for _, b in ipairs(blockedPhrases) do
					if string.find(combined, b, 1, true) then
						blocked = true
						break
					end
				end
				if not blocked then
					for _, kw in ipairs(startPhrases) do
						if string.find(combined, kw, 1, true) then
							return btn
						end
					end
				end
			end
		end
	end

	return nil
end

local function triggerClickToStart()
	local btn = findStartButton()
	if btn then
		return clickGuiButton(btn)
	end
	return false
end

local function triggerReplay()
	local btn = findExactGameButton({ "replay", "play again", "chơi lại" }, nil)
	if btn then
		return clickGuiButton(btn)
	end
	return false
end

local function getGroupedUnits()
	local groups = {}
	local indexByName = {}
	for _, entry in ipairs(presets) do
		local name = tostring(entry.unitName or "Unit")
		local posIdx = indexByName[name]
		if not posIdx then
			table.insert(groups, { unitName = name, items = { entry } })
			indexByName[name] = #groups
			if not autoGroupLoops[name] then
				local cached = savedGroupCache[name]
				local initEnabled = (type(cached) == "table" and cached.enabled == true) or false
				local initInterval = (type(cached) == "table" and tonumber(cached.interval)) or 5
				autoGroupLoops[name] = {
					enabled = initEnabled,
					interval = initInterval,
					wasAutoEnabled = initEnabled
				}
			end
		else
			table.insert(groups[posIdx].items, entry)
		end
	end
	return groups
end

local function removeGroupByName(unitName)
	local kept = {}
	for _, entry in ipairs(presets) do
		if tostring(entry.unitName or "Unit") ~= unitName then
			table.insert(kept, entry)
		end
	end
	presets = kept
	autoGroupLoops[unitName] = nil
	savedGroupCache[unitName] = nil
	saveAllData()
end

local function sendPresetRemote(entry)
	local remote = resolveInstancePath(entry.remotePath)
	if not remote then
		for _, obj in ipairs(game:GetDescendants()) do
			if obj.Name == entry.remoteName and (obj:IsA("RemoteEvent") or obj:IsA("RemoteFunction")) then
				remote = obj
				break
			end
		end
	end
	if not remote then return false end

	local args = deserializeArgs(entry.argsData)
	isScriptFiring = true
	local ok = pcall(function()
		if remote:IsA("RemoteEvent") then
			remote:FireServer(unpack(args))
		elseif remote:IsA("RemoteFunction") then
			task.spawn(function()
				remote:InvokeServer(unpack(args))
			end)
		end
	end)
	task.defer(function() isScriptFiring = false end)
	return ok
end

local gui = Instance.new("ScreenGui")
gui.Name = "SkibiDefenseLoadout"
gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")

local mainFrame = Instance.new("Frame")
mainFrame.Size = UDim2.new(0, 330, 0, 340)
mainFrame.Position = UDim2.new(0, 10, 0.25, 0)
mainFrame.BackgroundColor3 = Color3.fromRGB(20, 22, 28)
mainFrame.BorderSizePixel = 0
mainFrame.Active = true
mainFrame.Draggable = true
mainFrame.Parent = gui

local miniBtn = Instance.new("TextButton")
miniBtn.Size = UDim2.new(0, 88, 0, 30)
miniBtn.Position = UDim2.new(0, 10, 0.25, 0)
miniBtn.BackgroundColor3 = Color3.fromRGB(30, 34, 46)
miniBtn.TextColor3 = Color3.fromRGB(160, 220, 255)
miniBtn.TextSize = 12
miniBtn.Font = Enum.Font.GothamBold
miniBtn.Text = "Skibi (+)"
miniBtn.Visible = false
miniBtn.Active = true
miniBtn.Draggable = true
miniBtn.Parent = gui

local reopenCircleBtn = Instance.new("TextButton")
reopenCircleBtn.Size = UDim2.new(0, 38, 0, 38)
reopenCircleBtn.Position = UDim2.new(0, 10, 0.25, 0)
reopenCircleBtn.BackgroundColor3 = Color3.fromRGB(28, 34, 48)
reopenCircleBtn.TextColor3 = Color3.fromRGB(130, 225, 255)
reopenCircleBtn.TextSize = 14
reopenCircleBtn.Font = Enum.Font.GothamBold
reopenCircleBtn.Text = "S"
reopenCircleBtn.Visible = false
reopenCircleBtn.Active = true
reopenCircleBtn.Draggable = true
reopenCircleBtn.Parent = gui
makeCircle(reopenCircleBtn)

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -74, 0, 24)
title.Position = UDim2.new(0, 8, 0, 6)
title.BackgroundTransparency = 1
title.TextColor3 = Color3.fromRGB(160, 220, 255)
title.TextSize = 12
title.Font = Enum.Font.GothamBold
title.TextXAlignment = Enum.TextXAlignment.Left
title.Text = "Skibi Auto | Anti-AFK: ON"
title.Parent = mainFrame

local collapseBtn = Instance.new("TextButton")
collapseBtn.Size = UDim2.new(0, 24, 0, 24)
collapseBtn.Position = UDim2.new(1, -62, 0, 6)
collapseBtn.BackgroundColor3 = Color3.fromRGB(55, 62, 78)
collapseBtn.TextColor3 = Color3.new(1, 1, 1)
collapseBtn.TextSize = 13
collapseBtn.Font = Enum.Font.GothamBold
collapseBtn.Text = "-"
collapseBtn.Parent = mainFrame

local closeCircleBtn = Instance.new("TextButton")
closeCircleBtn.Size = UDim2.new(0, 24, 0, 24)
closeCircleBtn.Position = UDim2.new(1, -32, 0, 6)
closeCircleBtn.BackgroundColor3 = Color3.fromRGB(185, 52, 58)
closeCircleBtn.TextColor3 = Color3.new(1, 1, 1)
closeCircleBtn.TextSize = 12
closeCircleBtn.Font = Enum.Font.GothamBold
closeCircleBtn.Text = "✕"
closeCircleBtn.Parent = mainFrame
makeCircle(closeCircleBtn)

local recBtn = Instance.new("TextButton")
recBtn.Size = UDim2.new(0.58, -10, 0, 28)
recBtn.Position = UDim2.new(0, 8, 0, 34)
recBtn.BackgroundColor3 = Color3.fromRGB(50, 55, 68)
recBtn.TextColor3 = Color3.new(1, 1, 1)
recBtn.TextSize = 12
recBtn.Font = Enum.Font.GothamBold
recBtn.Text = "Ghi đơn vị: TẮT"
recBtn.Parent = mainFrame

local clearBtn = Instance.new("TextButton")
clearBtn.Size = UDim2.new(0.42, -10, 0, 28)
clearBtn.Position = UDim2.new(0.58, 2, 0, 34)
clearBtn.BackgroundColor3 = Color3.fromRGB(155, 50, 50)
clearBtn.TextColor3 = Color3.new(1, 1, 1)
clearBtn.TextSize = 12
clearBtn.Font = Enum.Font.GothamBold
clearBtn.Text = "Xóa tất cả"
clearBtn.Parent = mainFrame

local clickStartBtn = Instance.new("TextButton")
clickStartBtn.Size = UDim2.new(0.5, -10, 0, 28)
clickStartBtn.Position = UDim2.new(0, 8, 0, 68)
clickStartBtn.BackgroundColor3 = Color3.fromRGB(46, 56, 74)
clickStartBtn.TextColor3 = Color3.new(1, 1, 1)
clickStartBtn.TextSize = 11
clickStartBtn.Font = Enum.Font.GothamBold
clickStartBtn.Text = "Start: TẮT"
clickStartBtn.Parent = mainFrame

local speedBtn = Instance.new("TextButton")
speedBtn.Size = UDim2.new(0.5, -8, 0, 28)
speedBtn.Position = UDim2.new(0.5, 2, 0, 68)
speedBtn.BackgroundColor3 = Color3.fromRGB(160, 45, 55)
speedBtn.TextColor3 = Color3.new(1, 1, 1)
speedBtn.TextSize = 11
speedBtn.Font = Enum.Font.GothamBold
speedBtn.Text = "Auto x2: TẮT"
speedBtn.Parent = mainFrame

local replayToggleBtn = Instance.new("TextButton")
replayToggleBtn.Size = UDim2.new(0.64, -10, 0, 28)
replayToggleBtn.Position = UDim2.new(0, 8, 0, 102)
replayToggleBtn.BackgroundColor3 = Color3.fromRGB(46, 56, 74)
replayToggleBtn.TextColor3 = Color3.new(1, 1, 1)
replayToggleBtn.TextSize = 11
replayToggleBtn.Font = Enum.Font.GothamBold
replayToggleBtn.Text = "Auto Replay: TẮT"
replayToggleBtn.Parent = mainFrame

local upAllNowBtn = Instance.new("TextButton")
upAllNowBtn.Size = UDim2.new(0.36, -8, 0, 28)
upAllNowBtn.Position = UDim2.new(0.64, 2, 0, 102)
upAllNowBtn.BackgroundColor3 = Color3.fromRGB(205, 160, 25)
upAllNowBtn.TextColor3 = Color3.fromRGB(20, 20, 20)
upAllNowBtn.TextSize = 11
upAllNowBtn.Font = Enum.Font.GothamBold
upAllNowBtn.Text = "Up Tất Cả"
upAllNowBtn.Parent = mainFrame

local autoUpSecBox = Instance.new("TextBox")
autoUpSecBox.Size = UDim2.new(0.22, -8, 0, 28)
autoUpSecBox.Position = UDim2.new(0, 8, 0, 136)
autoUpSecBox.BackgroundColor3 = Color3.fromRGB(36, 40, 52)
autoUpSecBox.TextColor3 = Color3.new(1, 1, 1)
autoUpSecBox.TextSize = 12
autoUpSecBox.Font = Enum.Font.GothamBold
autoUpSecBox.ClearTextOnFocus = false
autoUpSecBox.Text = tostring(upgradeInterval)
autoUpSecBox.Parent = mainFrame

local autoUpToggleBtn = Instance.new("TextButton")
autoUpToggleBtn.Size = UDim2.new(0.78, -10, 0, 28)
autoUpToggleBtn.Position = UDim2.new(0.22, 2, 0, 136)
autoUpToggleBtn.BackgroundColor3 = Color3.fromRGB(165, 125, 20)
autoUpToggleBtn.TextColor3 = Color3.new(1, 1, 1)
autoUpToggleBtn.TextSize = 12
autoUpToggleBtn.Font = Enum.Font.GothamBold
autoUpToggleBtn.Text = "Auto Nâng Cấp Tất Cả: TẮT"
autoUpToggleBtn.Parent = mainFrame

local listScroll = Instance.new("ScrollingFrame")
listScroll.Size = UDim2.new(1, -16, 1, -178)
listScroll.Position = UDim2.new(0, 8, 0, 170)
listScroll.BackgroundColor3 = Color3.fromRGB(28, 31, 40)
listScroll.BorderSizePixel = 0
listScroll.ScrollBarThickness = 4
listScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
listScroll.Parent = mainFrame

local uiList = Instance.new("UIListLayout")
uiList.Padding = UDim.new(0, 6)
uiList.Parent = listScroll

local groupAutoButtons = {}

local function setMinimized(state)
	isMinimized = state
	if isClosed then return end
	mainFrame.Visible = not isMinimized
	miniBtn.Visible = isMinimized
end

local function setMenuClosed(state)
	isClosed = state
	reopenCircleBtn.Visible = isClosed
	if isClosed then
		mainFrame.Visible = false
		miniBtn.Visible = false
	else
		mainFrame.Visible = not isMinimized
		miniBtn.Visible = isMinimized
	end
end

collapseBtn.MouseButton1Click:Connect(function()
	setMinimized(true)
end)

miniBtn.MouseButton1Click:Connect(function()
	setMinimized(false)
end)

closeCircleBtn.MouseButton1Click:Connect(function()
	setMenuClosed(true)
end)

reopenCircleBtn.MouseButton1Click:Connect(function()
	setMenuClosed(false)
end)

local function runGroupSmart(group, btnTextTarget)
	local total = #group.items
	local occupiedCount = 0

	for i, entry in ipairs(group.items) do
		if isSpotOccupied(entry.x, entry.z) then
			occupiedCount += 1
		else
			if btnTextTarget then
				btnTextTarget.Text = string.format("Đặt %s (%d/%d)", group.unitName, i, total)
			end
			sendPresetRemote(entry)
			task.wait(0.32)
			if isSpotOccupied(entry.x, entry.z) then
				occupiedCount += 1
			end
		end
	end

	if btnTextTarget then
		btnTextTarget.Text = string.format("Đặt %s (%d/%d)", group.unitName, occupiedCount, total)
	end

	return occupiedCount >= total
end

local function rebuildList()
	groupAutoButtons = {}
	for _, child in ipairs(listScroll:GetChildren()) do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end

	local groups = getGroupedUnits()
	title.Text = string.format("Skibi (%d nhóm | %d ô) | AFK: ON", #groups, #presets)

	for _, group in ipairs(groups) do
		local gName = group.unitName
		local count = #group.items
		local cfg = autoGroupLoops[gName]

		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, -6, 0, 36)
		row.BackgroundColor3 = Color3.fromRGB(40, 44, 56)
		row.BorderSizePixel = 0
		row.Parent = listScroll

		local placeBtn = Instance.new("TextButton")
		placeBtn.Size = UDim2.new(0.44, -2, 1, 0)
		placeBtn.Position = UDim2.new(0, 0, 0, 0)
		placeBtn.BackgroundColor3 = Color3.fromRGB(46, 130, 95)
		placeBtn.TextColor3 = Color3.new(1, 1, 1)
		placeBtn.TextSize = 11
		placeBtn.Font = Enum.Font.GothamBold
		placeBtn.TextTruncate = Enum.TextTruncate.AtEnd
		placeBtn.Text = string.format(" %s (x%d)", gName, count)
		placeBtn.Parent = row

		local secBox = Instance.new("TextBox")
		secBox.Size = UDim2.new(0.15, -2, 1, 0)
		secBox.Position = UDim2.new(0.44, 2, 0, 0)
		secBox.BackgroundColor3 = Color3.fromRGB(24, 27, 35)
		secBox.TextColor3 = Color3.new(1, 1, 1)
		secBox.TextSize = 11
		secBox.Font = Enum.Font.GothamBold
		secBox.ClearTextOnFocus = false
		secBox.Text = tostring(cfg.interval or 5)
		secBox.Parent = row

		local autoGroupBtn = Instance.new("TextButton")
		autoGroupBtn.Size = UDim2.new(0.27, -2, 1, 0)
		autoGroupBtn.Position = UDim2.new(0.59, 2, 0, 0)
		autoGroupBtn.BackgroundColor3 = cfg.enabled and Color3.fromRGB(210, 130, 30) or Color3.fromRGB(65, 72, 90)
		autoGroupBtn.TextColor3 = Color3.new(1, 1, 1)
		autoGroupBtn.TextSize = 11
		autoGroupBtn.Font = Enum.Font.GothamBold
		autoGroupBtn.Text = cfg.enabled and "Auto: ON" or "Auto: OFF"
		autoGroupBtn.Parent = row
		groupAutoButtons[gName] = autoGroupBtn

		local delBtn = Instance.new("TextButton")
		delBtn.Size = UDim2.new(0.14, -2, 1, 0)
		delBtn.Position = UDim2.new(0.86, 2, 0, 0)
		delBtn.BackgroundColor3 = Color3.fromRGB(160, 58, 58)
		delBtn.TextColor3 = Color3.new(1, 1, 1)
		delBtn.TextSize = 12
		delBtn.Font = Enum.Font.GothamBold
		delBtn.Text = "X"
		delBtn.Parent = row

		placeBtn.MouseButton1Click:Connect(function()
			task.spawn(function()
				runGroupSmart(group, placeBtn)
			end)
		end)

		secBox.FocusLost:Connect(function()
			local num = tonumber(secBox.Text)
			if num and num >= 0.5 then
				cfg.interval = num
				saveAllData()
			else
				secBox.Text = tostring(cfg.interval or 5)
			end
		end)

		autoGroupBtn.MouseButton1Click:Connect(function()
			secBox:ReleaseFocus()
			local num = tonumber(secBox.Text)
			if num and num >= 0.5 then
				cfg.interval = num
			end
			cfg.enabled = not cfg.enabled
			cfg.wasAutoEnabled = cfg.enabled
			autoGroupBtn.Text = cfg.enabled and "Auto: ON" or "Auto: OFF"
			autoGroupBtn.BackgroundColor3 = cfg.enabled and Color3.fromRGB(210, 130, 30) or Color3.fromRGB(65, 72, 90)
			saveAllData()
		end)

		delBtn.MouseButton1Click:Connect(function()
			removeGroupByName(gName)
			rebuildList()
		end)
	end

	listScroll.CanvasSize = UDim2.new(0, 0, 0, #groups * 42)
end

local function resetForNewMatch()
	needReapplySpeed = true
	for unitName, cfg in pairs(autoGroupLoops) do
		if cfg and cfg.wasAutoEnabled then
			cfg.enabled = true
			local btn = groupAutoButtons[unitName]
			if btn then
				btn.Text = "Auto: ON"
				btn.BackgroundColor3 = Color3.fromRGB(210, 130, 30)
			end
		end
	end
	saveAllData()
end

local function syncLoadedUI()
	clickStartBtn.Text = autoClickStart and "Start: BẬT" or "Start: TẮT"
	clickStartBtn.BackgroundColor3 = autoClickStart and Color3.fromRGB(45, 150, 130) or Color3.fromRGB(46, 56, 74)

	speedBtn.Text = autoSpeed2x and "Auto x2: BẬT" or "Auto x2: TẮT"
	speedBtn.BackgroundColor3 = autoSpeed2x and Color3.fromRGB(215, 50, 60) or Color3.fromRGB(160, 45, 55)

	replayToggleBtn.Text = autoReplay and "Auto Replay: BẬT" or "Auto Replay: TẮT"
	replayToggleBtn.BackgroundColor3 = autoReplay and Color3.fromRGB(42, 125, 195) or Color3.fromRGB(46, 56, 74)

	autoUpSecBox.Text = tostring(upgradeInterval)
	autoUpToggleBtn.Text = autoUpgradeAll and ("Auto Nâng Cấp Tất Cả: BẬT (" .. upgradeInterval .. "s)") or "Auto Nâng Cấp Tất Cả: TẮT"
	autoUpToggleBtn.BackgroundColor3 = autoUpgradeAll and Color3.fromRGB(45, 155, 95) or Color3.fromRGB(165, 125, 20)

	if autoSpeed2x then
		needReapplySpeed = true
		task.spawn(function()
			task.wait(1)
			if pressSpeedButton() then
				needReapplySpeed = false
			end
		end)
	end
end

recBtn.MouseButton1Click:Connect(function()
	isRecording = not isRecording
	recBtn.Text = isRecording and "Ghi đơn vị: BẬT" or "Ghi đơn vị: TẮT"
	recBtn.BackgroundColor3 = isRecording and Color3.fromRGB(205, 120, 30) or Color3.fromRGB(50, 55, 68)
end)

clearBtn.MouseButton1Click:Connect(function()
	presets = {}
	autoGroupLoops = {}
	savedGroupCache = {}
	saveAllData()
	rebuildList()
end)

speedBtn.MouseButton1Click:Connect(function()
	autoSpeed2x = not autoSpeed2x
	speedBtn.Text = autoSpeed2x and "Auto x2: BẬT" or "Auto x2: TẮT"
	speedBtn.BackgroundColor3 = autoSpeed2x and Color3.fromRGB(215, 50, 60) or Color3.fromRGB(160, 45, 55)
	saveAllData()
	if autoSpeed2x then
		needReapplySpeed = true
		if pressSpeedButton() then
			needReapplySpeed = false
		end
	end
end)

clickStartBtn.MouseButton1Click:Connect(function()
	autoClickStart = not autoClickStart
	clickStartBtn.Text = autoClickStart and "Start: BẬT" or "Start: TẮT"
	clickStartBtn.BackgroundColor3 = autoClickStart and Color3.fromRGB(45, 150, 130) or Color3.fromRGB(46, 56, 74)
	saveAllData()
	if autoClickStart then
		if triggerClickToStart() then
			resetForNewMatch()
		end
	end
end)

replayToggleBtn.MouseButton1Click:Connect(function()
	autoReplay = not autoReplay
	replayToggleBtn.Text = autoReplay and "Auto Replay: BẬT" or "Auto Replay: TẮT"
	replayToggleBtn.BackgroundColor3 = autoReplay and Color3.fromRGB(42, 125, 195) or Color3.fromRGB(46, 56, 74)
	saveAllData()
	if autoReplay then
		if triggerReplay() then
			resetForNewMatch()
		end
	end
end)

upAllNowBtn.MouseButton1Click:Connect(function()
	triggerUpgradeAll()
end)

autoUpSecBox.FocusLost:Connect(function()
	local num = tonumber(autoUpSecBox.Text)
	if num and num >= 0.5 then
		upgradeInterval = num
		saveAllData()
	else
		autoUpSecBox.Text = tostring(upgradeInterval)
	end
end)

autoUpToggleBtn.MouseButton1Click:Connect(function()
	autoUpSecBox:ReleaseFocus()
	local num = tonumber(autoUpSecBox.Text)
	if num and num >= 0.5 then
		upgradeInterval = num
	end
	autoUpgradeAll = not autoUpgradeAll
	autoUpToggleBtn.Text = autoUpgradeAll and ("Auto Nâng Cấp Tất Cả: BẬT (" .. upgradeInterval .. "s)") or "Auto Nâng Cấp Tất Cả: TẮT"
	autoUpToggleBtn.BackgroundColor3 = autoUpgradeAll and Color3.fromRGB(45, 155, 95) or Color3.fromRGB(165, 125, 20)
	saveAllData()
end)

task.spawn(function()
	while true do
		task.wait(1.5)
		if autoClickStart then
			if triggerClickToStart() then
				resetForNewMatch()
			end
		end
	end
end)

task.spawn(function()
	while true do
		task.wait(2.0)
		if autoReplay then
			if triggerReplay() then
				task.wait(2.5)
				resetForNewMatch()
			end
		end
	end
end)

task.spawn(function()
	while true do
		task.wait(2.5)
		if autoSpeed2x then
			local curWave = getWaveNumber()
			if curWave then
				if lastWaveNumber and curWave < lastWaveNumber then
					needReapplySpeed = true
				end
				lastWaveNumber = curWave
			end

			local btn = getSpeedButton()
			if btn and (needReapplySpeed or isSpeed1x(btn)) then
				if pressSpeedButton() then
					needReapplySpeed = false
				end
			end
		end
	end
end)

task.spawn(function()
	while true do
		local waitSec = math.max(0.5, tonumber(upgradeInterval) or 3)
		task.wait(waitSec)
		if autoUpgradeAll then
			triggerUpgradeAll()
		end
	end
end)

task.spawn(function()
	local timers = {}
	while true do
		task.wait(0.25)
		for unitName, cfg in pairs(autoGroupLoops) do
			if cfg and cfg.enabled then
				timers[unitName] = (timers[unitName] or 0) + 0.25
				local targetSec = math.max(0.5, tonumber(cfg.interval) or 5)
				if timers[unitName] >= targetSec then
					timers[unitName] = 0
					for _, group in ipairs(getGroupedUnits()) do
						if group.unitName == unitName then
							local isFull = runGroupSmart(group, nil)
							if isFull then
								cfg.enabled = false
								local btn = groupAutoButtons[unitName]
								if btn then
									btn.Text = "Đủ (" .. #group.items .. ")"
									btn.BackgroundColor3 = Color3.fromRGB(40, 120, 160)
								end
							end
							break
						end
					end
				end
			else
				timers[unitName] = 0
			end
		end
	end
end)

if type(hookmetamethod) == "function" and type(getnamecallmethod) == "function" then
	pcall(function()
		local oldNamecall
		oldNamecall = hookmetamethod(game, "__namecall", safeCClosure(function(self, ...)
			local method = getnamecallmethod()
			local args = { ... }

			if not isScriptFiring and not isCallerFromScript() and (method == "FireServer" or method == "InvokeServer") then
				if containsAny(self.Name, UPGRADE_KEYWORDS) then
					capturedUpgradeRemote = self
					capturedUpgradeArgs = args
				end

				if isRecording and not containsAny(self.Name, IGNORED_KEYWORDS) then
					local posX, posZ = nil, nil
					for _, v in ipairs(args) do
						if typeof(v) == "CFrame" then
							posX, posZ = math.floor(v.X), math.floor(v.Z)
							break
						elseif typeof(v) == "Vector3" then
							posX, posZ = math.floor(v.X), math.floor(v.Z)
							break
						end
					end

					if posX and posZ then
						local serialized, unitName = serializeArgs(args)
						if not isDuplicatePreset(unitName, posX, posZ) then
							table.insert(presets, {
								unitName = unitName,
								remoteName = self.Name,
								remotePath = getInstancePath(self),
								x = posX,
								z = posZ,
								posLabel = string.format("%d, %d", posX, posZ),
								argsData = serialized
							})
							saveAllData()
							task.defer(rebuildList)
						end
					end
				end
			end

			return oldNamecall(self, ...)
		end))
	end)
end

rebuildList()
syncLoadedUI()
