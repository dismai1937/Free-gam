local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera
local SAVE_FILE = "full_cam_10spot_" .. tostring(game.PlaceId) .. ".json"
local MEM_KEY = "__FullCam10SpotSave_" .. tostring(game.PlaceId)

local TARGET_SPOT_COUNT = 10

local savedAngles = {} -- { { name = "Góc 1", cf = CFrame } }
local currentIndex = 0
local isLocked = false
local lockedCFrame = nil
local isMenuOff = false
local savedStandPos = nil -- Vector3 chỗ đứng nhân vật

local isRecording = false
local isFiring = false
local spots = {} -- { { name, remoteName, remotePath, x, z, argsData } }

local IGNORED_KEYWORDS = {
	"preview", "ghost", "hover", "look", "rotate", "tilt",
	"head", "neck", "sync", "mouse", "cursor", "aim", "move"
}

local function safeCClosure(fn)
	if type(newcclosure) == "function" then
		local ok, w = pcall(newcclosure, fn)
		if ok and type(w) == "function" then return w end
	end
	return fn
end

local function isFromScript()
	if type(checkcaller) == "function" then
		local ok, r = pcall(checkcaller)
		if ok then return r end
	end
	return false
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

local function resolveInstancePath(parts, fallbackName)
	if type(parts) == "table" and #parts > 0 then
		local cur = game
		for _, name in ipairs(parts) do
			cur = cur:FindFirstChild(name)
			if not cur then break end
		end
		if cur and (cur:IsA("RemoteEvent") or cur:IsA("RemoteFunction")) then
			return cur
		end
	end
	if fallbackName then
		for _, obj in ipairs(game:GetDescendants()) do
			if obj.Name == fallbackName and (obj:IsA("RemoteEvent") or obj:IsA("RemoteFunction")) then
				return obj
			end
		end
	end
	return nil
end

local function extractXZ(args)
	for _, v in ipairs(args) do
		if typeof(v) == "Vector3" then
			return v.X, v.Z
		elseif typeof(v) == "CFrame" then
			return v.Position.X, v.Position.Z
		end
	end
	return nil, nil
end

local function isTooClose(list, x, z, minDist)
	minDist = minDist or 1.35
	for _, item in ipairs(list) do
		if item.x and item.z then
			local dist = math.sqrt((item.x - x) ^ 2 + (item.z - z) ^ 2)
			if dist < minDist then
				return true
			end
		end
	end
	return false
end

local function serializeArgs(args, dx, dz)
	dx = dx or 0
	dz = dz or 0
	local out = {}
	for i, v in ipairs(args) do
		local t = typeof(v)
		if t == "string" or t == "number" or t == "boolean" then
			out[i] = { type = t, val = v }
		elseif t == "Vector3" then
			out[i] = { type = "Vector3", val = { v.X + dx, v.Y, v.Z + dz } }
		elseif t == "CFrame" then
			local c = { v:GetComponents() }
			c[1] = c[1] + dx
			c[3] = c[3] + dz
			out[i] = { type = "CFrame", val = c }
		else
			out[i] = { type = "nil", val = nil }
		end
	end
	return out
end

local function deserializeArgs(serialized)
	local out = {}
	for i, item in ipairs(serialized or {}) do
		if item.type == "string" or item.type == "number" or item.type == "boolean" then
			out[i] = item.val
		elseif item.type == "Vector3" and type(item.val) == "table" and #item.val == 3 then
			out[i] = Vector3.new(item.val[1], item.val[2], item.val[3])
		elseif item.type == "CFrame" and type(item.val) == "table" and #item.val == 12 then
			out[i] = CFrame.new(unpack(item.val))
		else
			out[i] = nil
		end
	end
	return out
end

local function getCamera()
	if workspace.CurrentCamera then
		camera = workspace.CurrentCamera
	end
	return camera
end

local function getCharacterRoot()
	local char = player.Character
	if not char then return nil, nil end
	local hrp = char:FindFirstChild("HumanoidRootPart") or char:FindFirstChildWhichIsA("BasePart")
	return char, hrp
end

local function getCurrentStandPos()
	local _, hrp = getCharacterRoot()
	if hrp then
		return hrp.Position
	end
	return nil
end

local function teleportCharacterToPos(pos)
	if not pos then return false end
	local char, hrp = getCharacterRoot()
	if not char or not hrp then return false end

	local targetCFrame = CFrame.new(pos.X, pos.Y + 3, pos.Z)
	pcall(function()
		if char.PrimaryPart then
			char:PivotTo(targetCFrame)
		else
			hrp.CFrame = targetCFrame
		end
		hrp.AssemblyLinearVelocity = Vector3.zero
		hrp.AssemblyAngularVelocity = Vector3.zero
	end)
	return true
end

local function formatCFrameCoords(cf)
	local pos = cf.Position
	local _, yaw, pitch = cf:ToEulerAnglesYXZ()
	local yawDeg = math.deg(yaw)
	local pitchDeg = math.deg(pitch)
	return string.format(
		"Cam: %.1f, %.1f, %.1f | Y %.1f°, P %.1f°",
		pos.X, pos.Y, pos.Z, yawDeg, pitchDeg
	)
end

local function formatStandLabel(pos)
	if not pos then
		return "Chỗ đứng: Chưa ghi"
	end
	return string.format("Chỗ đứng: %.1f, %.1f, %.1f", pos.X, pos.Y, pos.Z)
end

local function serializeCFrame(cf)
	if not cf then return nil end
	return { cf:GetComponents() }
end

local function deserializeCFrame(comp)
	if type(comp) == "table" and #comp == 12 then
		return CFrame.new(unpack(comp))
	end
	return nil
end

local function serializeVector3(vec)
	if not vec then return nil end
	return { vec.X, vec.Y, vec.Z }
end

local function deserializeVector3(arr)
	if type(arr) == "table" and #arr == 3 then
		return Vector3.new(arr[1], arr[2], arr[3])
	end
	return nil
end

local function parseNumbersFromInput(rawText)
	if type(rawText) ~= "string" then return {} end
	local nums = {}
	for numStr in string.gmatch(rawText, "[-+]?%d+%.?%d*") do
		local val = tonumber(numStr)
		if val then
			table.insert(nums, val)
		end
	end
	return nums
end

local function buildCFrameFromInput(rawText)
	local nums = parseNumbersFromInput(rawText)
	if #nums < 3 then return nil end
	local x, y, z = nums[1], nums[2], nums[3]
	local yawDeg = nums[4] or 0
	local pitchDeg = nums[5] or 0
	local basePos = CFrame.new(x, y, z)
	local rot = CFrame.fromEulerAnglesYXZ(math.rad(pitchDeg), math.rad(yawDeg), 0)
	return basePos * rot
end

local function buildPosFromInput(rawText)
	local nums = parseNumbersFromInput(rawText)
	if #nums < 3 then return nil end
	return Vector3.new(nums[1], nums[2], nums[3])
end

local function applyCFrame(cf)
	local cam = getCamera()
	if not cam or not cf then return end
	cam.CameraType = Enum.CameraType.Scriptable
	cam.CFrame = cf
	lockedCFrame = cf
end

local function releaseLock()
	isLocked = false
	local cam = getCamera()
	if cam then
		cam.CameraType = Enum.CameraType.Custom
	end
end

local function saveAllData()
	local serializedAngles = {}
	for i, item in ipairs(savedAngles) do
		if item and item.cf then
			table.insert(serializedAngles, {
				name = tostring(item.name or ("Góc " .. tostring(i))),
				cf = serializeCFrame(item.cf)
			})
		end
	end

	local payload = {
		angles = serializedAngles,
		currentIndex = currentIndex,
		isLocked = isLocked,
		lockedCFrame = lockedCFrame and serializeCFrame(lockedCFrame) or nil,
		isMenuOff = isMenuOff,
		savedStandPos = serializeVector3(savedStandPos),
		spots = spots
	}

	if type(getgenv) == "function" then
		pcall(function() getgenv()[MEM_KEY] = payload end)
	end
	if type(writefile) == "function" then
		pcall(writefile, SAVE_FILE, HttpService:JSONEncode(payload))
	end
end

local function loadAllData()
	local decoded = nil
	if type(isfile) == "function" and type(readfile) == "function" then
		local okEx, ex = pcall(isfile, SAVE_FILE)
		if okEx and ex then
			local okR, raw = pcall(readfile, SAVE_FILE)
			if okR and raw and raw ~= "" then
				local okJ, j = pcall(HttpService.JSONDecode, HttpService, raw)
				if okJ and type(j) == "table" then decoded = j end
			end
		end
	end
	if not decoded and type(getgenv) == "function" then
		pcall(function()
			local m = getgenv()[MEM_KEY]
			if type(m) == "table" then decoded = m end
		end)
	end
	if type(decoded) ~= "table" then return end

	if type(decoded.isMenuOff) == "boolean" then
		isMenuOff = decoded.isMenuOff
	end

	savedStandPos = deserializeVector3(decoded.savedStandPos)

	if type(decoded.spots) == "table" then
		spots = decoded.spots
	end

	savedAngles = {}
	if type(decoded.angles) == "table" then
		for i, rawItem in ipairs(decoded.angles) do
			local cf = deserializeCFrame(rawItem.cf)
			if cf then
				table.insert(savedAngles, {
					name = tostring(rawItem.name or ("Góc " .. tostring(i))),
					cf = cf
				})
			end
		end
	end

	if #savedAngles > 0 then
		currentIndex = math.clamp(tonumber(decoded.currentIndex) or 1, 1, #savedAngles)
	else
		currentIndex = 0
	end

	local savedLockCF = deserializeCFrame(decoded.lockedCFrame)
	if decoded.isLocked == true then
		local targetCF = savedLockCF or (currentIndex > 0 and savedAngles[currentIndex] and savedAngles[currentIndex].cf)
		if targetCF then
			isLocked = true
			lockedCFrame = targetCF
		end
	end
end

loadAllData()

local function fireEntry(entry)
	if not entry then return end
	local remote = resolveInstancePath(entry.remotePath, entry.remoteName)
	if not remote then return end
	local args = deserializeArgs(entry.argsData)

	isFiring = true
	pcall(function()
		if remote:IsA("RemoteEvent") then
			remote:FireServer(unpack(args))
		elseif remote:IsA("RemoteFunction") then
			task.spawn(function() remote:InvokeServer(unpack(args)) end)
		end
	end)
	task.defer(function() isFiring = false end)
end

local function generateTenRandomSpots(remoteInst, args)
	local baseX, baseZ = extractXZ(args)
	if not (baseX and baseZ) then return false end

	local path = getInstancePath(remoteInst)
	local newList = {
		{
			name = "Chỗ #1",
			remoteName = remoteInst.Name,
			remotePath = path,
			x = baseX,
			z = baseZ,
			argsData = serializeArgs(args, 0, 0)
		}
	}

	local guard = 0
	while #newList < TARGET_SPOT_COUNT and guard < 200 do
		guard += 1
		local mag = 1.6 + (math.random(0, 380) / 100)
		local angle = math.random() * math.pi * 2
		local dx = math.cos(angle) * mag
		local dz = math.sin(angle) * mag
		local nx = baseX + dx
		local nz = baseZ + dz

		if not isTooClose(newList, nx, nz, 1.35) then
			table.insert(newList, {
				name = "Chỗ #" .. tostring(#newList + 1),
				remoteName = remoteInst.Name,
				remotePath = path,
				x = nx,
				z = nz,
				argsData = serializeArgs(args, dx, dz)
			})
		end
	end

	while #newList < TARGET_SPOT_COUNT do
		local idx = #newList + 1
		local dx = math.random(-45, 45) / 10
		local dz = math.random(-45, 45) / 10
		table.insert(newList, {
			name = "Chỗ #" .. tostring(idx),
			remoteName = remoteInst.Name,
			remotePath = path,
			x = baseX + dx,
			z = baseZ + dz,
			argsData = serializeArgs(args, dx, dz)
		})
	end

	spots = newList
	saveAllData()
	return true
end

-- Tạo giao diện Full
local pg = player:WaitForChild("PlayerGui")
if pg:FindFirstChild("FullCam10SpotGui") then
	pg.FullCam10SpotGui:Destroy()
end

local sg = Instance.new("ScreenGui")
sg.Name = "FullCam10SpotGui"
sg.ResetOnSpawn = false
sg.Parent = pg

local frame = Instance.new("Frame")
frame.Size = UDim2.new(0, 326, 0, 444)
frame.Position = UDim2.new(0, 15, 0.12, 0)
frame.BackgroundColor3 = Color3.fromRGB(20, 23, 30)
frame.BorderSizePixel = 0
frame.Active = true
frame.Draggable = true
frame.Parent = sg

local breakerSwitch = Instance.new("TextButton")
breakerSwitch.Size = UDim2.new(0, 56, 0, 24)
breakerSwitch.Position = frame.Position
breakerSwitch.BackgroundColor3 = Color3.fromRGB(185, 52, 58)
breakerSwitch.TextColor3 = Color3.new(1, 1, 1)
breakerSwitch.Font = Enum.Font.GothamBold
breakerSwitch.TextSize = 10
breakerSwitch.Text = "⚡ OFF"
breakerSwitch.Visible = false
breakerSwitch.Active = true
breakerSwitch.Draggable = true
breakerSwitch.Parent = sg

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -66, 0, 22)
title.Position = UDim2.new(0, 8, 0, 6)
title.BackgroundTransparency = 1
title.TextColor3 = Color3.fromRGB(130, 215, 255)
title.Font = Enum.Font.GothamBold
title.TextSize = 12
title.TextXAlignment = Enum.TextXAlignment.Left
title.Text = "Full: Cam + Tele + 10 Chỗ"
title.Parent = frame

local offBtn = Instance.new("TextButton")
offBtn.Size = UDim2.new(0, 50, 0, 22)
offBtn.Position = UDim2.new(1, -58, 0, 6)
offBtn.BackgroundColor3 = Color3.fromRGB(185, 52, 58)
offBtn.TextColor3 = Color3.new(1, 1, 1)
offBtn.Font = Enum.Font.GothamBold
offBtn.TextSize = 10
offBtn.Text = "⚡ TẮT"
offBtn.Parent = frame

local coordLabel = Instance.new("TextLabel")
coordLabel.Size = UDim2.new(1, -16, 0, 22)
coordLabel.Position = UDim2.new(0, 8, 0, 30)
coordLabel.BackgroundColor3 = Color3.fromRGB(30, 34, 44)
coordLabel.TextColor3 = Color3.fromRGB(235, 245, 255)
coordLabel.Font = Enum.Font.Code
coordLabel.TextSize = 11
coordLabel.TextTruncate = Enum.TextTruncate.AtEnd
coordLabel.TextXAlignment = Enum.TextXAlignment.Left
coordLabel.Text = "Cam: 0.0, 0.0, 0.0 | Y 0.0°, P 0.0°"
coordLabel.Parent = frame

local standLabel = Instance.new("TextLabel")
standLabel.Size = UDim2.new(1, -16, 0, 20)
standLabel.Position = UDim2.new(0, 8, 0, 55)
standLabel.BackgroundColor3 = Color3.fromRGB(28, 36, 46)
standLabel.TextColor3 = Color3.fromRGB(155, 225, 190)
standLabel.Font = Enum.Font.Code
standLabel.TextSize = 11
standLabel.TextTruncate = Enum.TextTruncate.AtEnd
standLabel.TextXAlignment = Enum.TextXAlignment.Left
standLabel.Text = formatStandLabel(savedStandPos)
standLabel.Parent = frame

local inputBox = Instance.new("TextBox")
inputBox.Size = UDim2.new(1, -16, 0, 24)
inputBox.Position = UDim2.new(0, 8, 0, 79)
inputBox.BackgroundColor3 = Color3.fromRGB(34, 38, 50)
inputBox.TextColor3 = Color3.new(1, 1, 1)
inputBox.PlaceholderColor3 = Color3.fromRGB(145, 155, 175)
inputBox.Font = Enum.Font.Code
inputBox.TextSize = 11
inputBox.ClearTextOnFocus = false
inputBox.PlaceholderText = "Tọa độ X, Y, Z [, Yaw, Pitch] hoặc chỗ đứng"
inputBox.Text = savedStandPos and string.format("%.1f, %.1f, %.1f", savedStandPos.X, savedStandPos.Y, savedStandPos.Z) or ""
inputBox.Parent = frame

local recordStandBtn = Instance.new("TextButton")
recordStandBtn.Size = UDim2.new(0.5, -10, 0, 24)
recordStandBtn.Position = UDim2.new(0, 8, 0, 107)
recordStandBtn.BackgroundColor3 = Color3.fromRGB(45, 135, 95)
recordStandBtn.TextColor3 = Color3.new(1, 1, 1)
recordStandBtn.Font = Enum.Font.GothamBold
recordStandBtn.TextSize = 11
recordStandBtn.Text = "Ghi Chỗ Đứng"
recordStandBtn.Parent = frame

local teleStandBtn = Instance.new("TextButton")
teleStandBtn.Size = UDim2.new(0.5, -10, 0, 24)
teleStandBtn.Position = UDim2.new(0.5, 2, 0, 107)
teleStandBtn.BackgroundColor3 = Color3.fromRGB(125, 70, 185)
teleStandBtn.TextColor3 = Color3.new(1, 1, 1)
teleStandBtn.Font = Enum.Font.GothamBold
teleStandBtn.TextSize = 11
teleStandBtn.Text = "Tele"
teleStandBtn.Parent = frame

local applyInputBtn = Instance.new("TextButton")
applyInputBtn.Size = UDim2.new(0.5, -10, 0, 24)
applyInputBtn.Position = UDim2.new(0, 8, 0, 135)
applyInputBtn.BackgroundColor3 = Color3.fromRGB(70, 115, 185)
applyInputBtn.TextColor3 = Color3.new(1, 1, 1)
applyInputBtn.Font = Enum.Font.GothamBold
applyInputBtn.TextSize = 11
applyInputBtn.Text = "Áp Dụng Góc"
applyInputBtn.Parent = frame

local saveInputBtn = Instance.new("TextButton")
saveInputBtn.Size = UDim2.new(0.5, -10, 0, 24)
saveInputBtn.Position = UDim2.new(0.5, 2, 0, 135)
saveInputBtn.BackgroundColor3 = Color3.fromRGB(52, 115, 135)
saveInputBtn.TextColor3 = Color3.new(1, 1, 1)
saveInputBtn.Font = Enum.Font.GothamBold
saveInputBtn.TextSize = 11
saveInputBtn.Text = "+ Lưu Góc Nhập"
saveInputBtn.Parent = frame

local lockBtn = Instance.new("TextButton")
lockBtn.Size = UDim2.new(0.5, -10, 0, 24)
lockBtn.Position = UDim2.new(0, 8, 0, 163)
lockBtn.BackgroundColor3 = Color3.fromRGB(55, 65, 85)
lockBtn.TextColor3 = Color3.new(1, 1, 1)
lockBtn.Font = Enum.Font.GothamBold
lockBtn.TextSize = 11
lockBtn.Text = "Cố Định: TẮT"
lockBtn.Parent = frame

local saveCurrentBtn = Instance.new("TextButton")
saveCurrentBtn.Size = UDim2.new(0.5, -10, 0, 24)
saveCurrentBtn.Position = UDim2.new(0.5, 2, 0, 163)
saveCurrentBtn.BackgroundColor3 = Color3.fromRGB(45, 110, 145)
saveCurrentBtn.TextColor3 = Color3.new(1, 1, 1)
saveCurrentBtn.Font = Enum.Font.GothamBold
saveCurrentBtn.TextSize = 11
saveCurrentBtn.Text = "+ Lưu Cam Này"
saveCurrentBtn.Parent = frame

local prevBtn = Instance.new("TextButton")
prevBtn.Size = UDim2.new(0.33, -8, 0, 22)
prevBtn.Position = UDim2.new(0, 8, 0, 191)
prevBtn.BackgroundColor3 = Color3.fromRGB(45, 85, 145)
prevBtn.TextColor3 = Color3.new(1, 1, 1)
prevBtn.Font = Enum.Font.GothamBold
prevBtn.TextSize = 11
prevBtn.Text = "< Trước"
prevBtn.Parent = frame

local nextBtn = Instance.new("TextButton")
nextBtn.Size = UDim2.new(0.34, -6, 0, 22)
nextBtn.Position = UDim2.new(0.33, 2, 0, 191)
nextBtn.BackgroundColor3 = Color3.fromRGB(45, 85, 145)
nextBtn.TextColor3 = Color3.new(1, 1, 1)
nextBtn.Font = Enum.Font.GothamBold
nextBtn.TextSize = 11
nextBtn.Text = "Sau >"
nextBtn.Parent = frame

local clearAllBtn = Instance.new("TextButton")
clearAllBtn.Size = UDim2.new(0.33, -8, 0, 22)
clearAllBtn.Position = UDim2.new(0.67, 2, 0, 191)
clearAllBtn.BackgroundColor3 = Color3.fromRGB(165, 50, 55)
clearAllBtn.TextColor3 = Color3.new(1, 1, 1)
clearAllBtn.Font = Enum.Font.GothamBold
clearAllBtn.TextSize = 11
clearAllBtn.Text = "Xóa Góc"
clearAllBtn.Parent = frame

-- Khu vực 10 chỗ ngẫu nhiên + nút đặt rộng cho Auto Click
local recSpotBtn = Instance.new("TextButton")
recSpotBtn.Size = UDim2.new(0.68, -10, 0, 28)
recSpotBtn.Position = UDim2.new(0, 8, 0, 218)
recSpotBtn.BackgroundColor3 = Color3.fromRGB(55, 65, 85)
recSpotBtn.TextColor3 = Color3.new(1, 1, 1)
recSpotBtn.Font = Enum.Font.GothamBold
recSpotBtn.TextSize = 11
recSpotBtn.Text = "Ghi 1 Lần -> 10 Chỗ: TẮT"
recSpotBtn.Parent = frame

local clearSpotBtn = Instance.new("TextButton")
clearSpotBtn.Size = UDim2.new(0.32, -8, 0, 28)
clearSpotBtn.Position = UDim2.new(0.68, 0, 0, 218)
clearSpotBtn.BackgroundColor3 = Color3.fromRGB(165, 52, 58)
clearSpotBtn.TextColor3 = Color3.new(1, 1, 1)
clearSpotBtn.Font = Enum.Font.GothamBold
clearSpotBtn.TextSize = 11
clearSpotBtn.Text = "Xóa Chỗ"
clearSpotBtn.Parent = frame

local randPlaceBtn = Instance.new("TextButton")
randPlaceBtn.Size = UDim2.new(1, -16, 0, 74)
randPlaceBtn.Position = UDim2.new(0, 8, 0, 250)
randPlaceBtn.BackgroundColor3 = Color3.fromRGB(45, 135, 95)
randPlaceBtn.TextColor3 = Color3.new(1, 1, 1)
randPlaceBtn.Font = Enum.Font.GothamBold
randPlaceBtn.TextSize = 14
randPlaceBtn.Text = string.format("Đặt Ngẫu Nhiên (%d chỗ)", #spots)
randPlaceBtn.Parent = frame

-- Danh sách góc camera đã lưu
local scroll = Instance.new("ScrollingFrame")
scroll.Size = UDim2.new(1, -16, 1, -336)
scroll.Position = UDim2.new(0, 8, 0, 328)
scroll.BackgroundColor3 = Color3.fromRGB(26, 29, 38)
scroll.BorderSizePixel = 0
scroll.ScrollBarThickness = 4
scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
scroll.Parent = frame

local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 5)
layout.Parent = scroll

local function refreshSpotBtn()
	randPlaceBtn.Text = string.format("Đặt Ngẫu Nhiên (%d chỗ)", #spots)
end

local function applyMenuBreakerState(off)
	isMenuOff = off
	if isMenuOff then
		breakerSwitch.Position = frame.Position
		frame.Visible = false
		breakerSwitch.Visible = true
	else
		frame.Position = breakerSwitch.Position
		breakerSwitch.Visible = false
		frame.Visible = true
	end
	saveAllData()
end

offBtn.MouseButton1Click:Connect(function()
	applyMenuBreakerState(true)
end)

breakerSwitch.MouseButton1Click:Connect(function()
	applyMenuBreakerState(false)
end)

local function updateLockButtonUI()
	lockBtn.Text = isLocked and "Cố Định: BẬT" or "Cố Định: TẮT"
	lockBtn.BackgroundColor3 = isLocked and Color3.fromRGB(205, 115, 30) or Color3.fromRGB(55, 65, 85)
end

local function switchToAngle(idx)
	if #savedAngles == 0 then return end
	if idx < 1 then
		idx = #savedAngles
	elseif idx > #savedAngles then
		idx = 1
	end
	currentIndex = idx
	local item = savedAngles[currentIndex]
	if item and item.cf then
		isLocked = true
		applyCFrame(item.cf)
		updateLockButtonUI()
		saveAllData()
	end
end

local function rebuildAngleList()
	for _, child in ipairs(scroll:GetChildren()) do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end

	for i, item in ipairs(savedAngles) do
		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, -6, 0, 30)
		row.BackgroundColor3 = (i == currentIndex) and Color3.fromRGB(45, 62, 88) or Color3.fromRGB(38, 42, 54)
		row.BorderSizePixel = 0
		row.Parent = scroll

		local selectBtn = Instance.new("TextButton")
		selectBtn.Size = UDim2.new(0.78, -2, 1, 0)
		selectBtn.Position = UDim2.new(0, 0, 0, 0)
		selectBtn.BackgroundTransparency = 1
		selectBtn.TextColor3 = Color3.new(1, 1, 1)
		selectBtn.Font = Enum.Font.GothamBold
		selectBtn.TextSize = 11
		selectBtn.TextXAlignment = Enum.TextXAlignment.Left
		selectBtn.TextTruncate = Enum.TextTruncate.AtEnd
		local p = item.cf.Position
		selectBtn.Text = string.format(" %s (%.0f, %.0f, %.0f)", item.name, p.X, p.Y, p.Z)
		selectBtn.Parent = row

		local delBtn = Instance.new("TextButton")
		delBtn.Size = UDim2.new(0.22, -2, 1, 0)
		delBtn.Position = UDim2.new(0.78, 2, 0, 0)
		delBtn.BackgroundColor3 = Color3.fromRGB(165, 52, 58)
		delBtn.TextColor3 = Color3.new(1, 1, 1)
		delBtn.Font = Enum.Font.GothamBold
		delBtn.TextSize = 11
		delBtn.Text = "Xóa"
		delBtn.Parent = row

		selectBtn.MouseButton1Click:Connect(function()
			switchToAngle(i)
			rebuildAngleList()
		end)

		delBtn.MouseButton1Click:Connect(function()
			table.remove(savedAngles, i)
			if #savedAngles == 0 then
				currentIndex = 0
				releaseLock()
				updateLockButtonUI()
			else
				if currentIndex > #savedAngles then
					currentIndex = #savedAngles
				elseif currentIndex == i then
					currentIndex = math.clamp(i, 1, #savedAngles)
					if isLocked then
						applyCFrame(savedAngles[currentIndex].cf)
					end
				end
			end
			saveAllData()
			rebuildAngleList()
		end)
	end

	scroll.CanvasSize = UDim2.new(0, 0, 0, #savedAngles * 35)
	title.Text = string.format("Cam (%d) | Chỗ (%d)", #savedAngles, #spots)
end

recSpotBtn.MouseButton1Click:Connect(function()
	isRecording = not isRecording
	recSpotBtn.Text = isRecording and "Ghi 1 Lần -> 10 Chỗ: BẬT" or "Ghi 1 Lần -> 10 Chỗ: TẮT"
	recSpotBtn.BackgroundColor3 = isRecording and Color3.fromRGB(205, 120, 30) or Color3.fromRGB(55, 65, 85)
end)

randPlaceBtn.MouseButton1Click:Connect(function()
	if #spots == 0 then return end
	local pick = spots[math.random(1, #spots)]
	randPlaceBtn.Text = "Đặt: " .. tostring(pick.name or "Chỗ")
	fireEntry(pick)
	task.delay(0.45, refreshSpotBtn)
end)

clearSpotBtn.MouseButton1Click:Connect(function()
	spots = {}
	saveAllData()
	refreshSpotBtn()
	rebuildAngleList()
end)

recordStandBtn.MouseButton1Click:Connect(function()
	local pos = getCurrentStandPos()
	if pos then
		savedStandPos = pos
		standLabel.Text = formatStandLabel(pos)
		inputBox.Text = string.format("%.1f, %.1f, %.1f", pos.X, pos.Y, pos.Z)
		saveAllData()
	else
		standLabel.Text = "Chỗ đứng: Không tìm thấy nhân vật"
	end
end)

teleStandBtn.MouseButton1Click:Connect(function()
	local targetPos = buildPosFromInput(inputBox.Text) or savedStandPos
	if targetPos then
		savedStandPos = targetPos
		standLabel.Text = formatStandLabel(targetPos)
		teleportCharacterToPos(targetPos)
		saveAllData()
	else
		standLabel.Text = "Chỗ đứng: Hãy ghi chỗ đứng hoặc nhập X, Y, Z"
	end
end)

applyInputBtn.MouseButton1Click:Connect(function()
	local cf = buildCFrameFromInput(inputBox.Text)
	if cf then
		isLocked = true
		applyCFrame(cf)
		updateLockButtonUI()
		saveAllData()
	else
		coordLabel.Text = "Nhập tối thiểu 3 số: X, Y, Z [, Yaw, Pitch]"
	end
end)

saveInputBtn.MouseButton1Click:Connect(function()
	local cf = buildCFrameFromInput(inputBox.Text)
	if cf then
		table.insert(savedAngles, {
			name = "Góc " .. tostring(#savedAngles + 1),
			cf = cf
		})
		currentIndex = #savedAngles
		isLocked = true
		applyCFrame(cf)
		updateLockButtonUI()
		saveAllData()
		rebuildAngleList()
	else
		coordLabel.Text = "Nhập tối thiểu 3 số: X, Y, Z [, Yaw, Pitch]"
	end
end)

lockBtn.MouseButton1Click:Connect(function()
	local cam = getCamera()
	if not cam then return end
	if not isLocked then
		isLocked = true
		lockedCFrame = cam.CFrame
		cam.CameraType = Enum.CameraType.Scriptable
	else
		releaseLock()
	end
	updateLockButtonUI()
	saveAllData()
end)

saveCurrentBtn.MouseButton1Click:Connect(function()
	local cam = getCamera()
	if not cam then return end
	local cfToSave = (isLocked and lockedCFrame) or cam.CFrame
	table.insert(savedAngles, {
		name = "Góc " .. tostring(#savedAngles + 1),
		cf = cfToSave
	})
	currentIndex = #savedAngles
	saveAllData()
	rebuildAngleList()
end)

prevBtn.MouseButton1Click:Connect(function()
	switchToAngle(currentIndex - 1)
	rebuildAngleList()
end)

nextBtn.MouseButton1Click:Connect(function()
	switchToAngle(currentIndex + 1)
	rebuildAngleList()
end)

clearAllBtn.MouseButton1Click:Connect(function()
	savedAngles = {}
	currentIndex = 0
	releaseLock()
	updateLockButtonUI()
	saveAllData()
	rebuildAngleList()
end)

if type(hookmetamethod) == "function" and type(getnamecallmethod) == "function" then
	pcall(function()
		local old
		old = hookmetamethod(game, "__namecall", safeCClosure(function(self, ...)
			local m = getnamecallmethod()
			local args = { ... }

			if isRecording and not isFiring and not isFromScript() and (m == "FireServer" or m == "InvokeServer") then
				if not containsAny(self.Name, IGNORED_KEYWORDS) then
					local hasCoord = false
					for _, v in ipairs(args) do
						if typeof(v) == "Vector3" or typeof(v) == "CFrame" then
							hasCoord = true
							break
						end
					end

					if hasCoord then
						isRecording = false
						generateTenRandomSpots(self, args)
						task.defer(function()
							recSpotBtn.Text = "Ghi 1 Lần -> 10 Chỗ: TẮT"
							recSpotBtn.BackgroundColor3 = Color3.fromRGB(55, 65, 85)
							refreshSpotBtn()
							rebuildAngleList()
						end)
					end
				end
			end

			return old(self, ...)
		end))
	end)
end

if isLocked and lockedCFrame then
	task.defer(function()
		applyCFrame(lockedCFrame)
	end)
end

RunService.RenderStepped:Connect(function()
	local cam = getCamera()
	if not cam then return end
	if isLocked and lockedCFrame then
		if cam.CameraType ~= Enum.CameraType.Scriptable then
			cam.CameraType = Enum.CameraType.Scriptable
		end
		cam.CFrame = lockedCFrame
	end
	coordLabel.Text = formatCFrameCoords(cam.CFrame)
end)

updateLockButtonUI()
refreshSpotBtn()
rebuildAngleList()
applyMenuBreakerState(isMenuOff)
