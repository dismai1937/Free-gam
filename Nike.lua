local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera

local savedAngles = {} -- { { name = "Góc 1", cf = CFrame } }
local currentIndex = 0
local isLocked = false
local lockedCFrame = nil

local function getCamera()
	if workspace.CurrentCamera then
		camera = workspace.CurrentCamera
	end
	return camera
end

local function formatCFrameCoords(cf)
	local pos = cf.Position
	local _, yaw, pitch = cf:ToEulerAnglesYXZ()
	local yawDeg = math.deg(yaw)
	local pitchDeg = math.deg(pitch)
	return string.format(
		"Pos: %.1f, %.1f, %.1f | Góc: Y %.1f°, P %.1f°",
		pos.X, pos.Y, pos.Z, yawDeg, pitchDeg
	)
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

-- Tạo giao diện
local pg = player:WaitForChild("PlayerGui")
if pg:FindFirstChild("FixedAngleCamGui") then
	pg.FixedAngleCamGui:Destroy()
end

local sg = Instance.new("ScreenGui")
sg.Name = "FixedAngleCamGui"
sg.ResetOnSpawn = false
sg.Parent = pg

local frame = Instance.new("Frame")
frame.Size = UDim2.new(0, 310, 0, 290)
frame.Position = UDim2.new(0, 15, 0.22, 0)
frame.BackgroundColor3 = Color3.fromRGB(20, 23, 30)
frame.BorderSizePixel = 0
frame.Active = true
frame.Draggable = true
frame.Parent = sg

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -16, 0, 22)
title.Position = UDim2.new(0, 8, 0, 6)
title.BackgroundTransparency = 1
title.TextColor3 = Color3.fromRGB(130, 215, 255)
title.Font = Enum.Font.GothamBold
title.TextSize = 12
title.TextXAlignment = Enum.TextXAlignment.Left
title.Text = "Camera Góc Cố Định"
title.Parent = frame

local coordLabel = Instance.new("TextLabel")
coordLabel.Size = UDim2.new(1, -16, 0, 32)
coordLabel.Position = UDim2.new(0, 8, 0, 30)
coordLabel.BackgroundColor3 = Color3.fromRGB(30, 34, 44)
coordLabel.TextColor3 = Color3.fromRGB(235, 245, 255)
coordLabel.Font = Enum.Font.Code
coordLabel.TextSize = 11
coordLabel.TextWrapped = true
coordLabel.TextXAlignment = Enum.TextXAlignment.Left
coordLabel.Text = "Pos: 0.0, 0.0, 0.0 | Góc: Y 0.0°, P 0.0°"
coordLabel.Parent = frame

local lockBtn = Instance.new("TextButton")
lockBtn.Size = UDim2.new(0.5, -10, 0, 30)
lockBtn.Position = UDim2.new(0, 8, 0, 68)
lockBtn.BackgroundColor3 = Color3.fromRGB(55, 65, 85)
lockBtn.TextColor3 = Color3.new(1, 1, 1)
lockBtn.Font = Enum.Font.GothamBold
lockBtn.TextSize = 11
lockBtn.Text = "Cố Định: TẮT"
lockBtn.Parent = frame

local saveBtn = Instance.new("TextButton")
saveBtn.Size = UDim2.new(0.5, -10, 0, 30)
saveBtn.Position = UDim2.new(0.5, 2, 0, 68)
saveBtn.BackgroundColor3 = Color3.fromRGB(45, 135, 95)
saveBtn.TextColor3 = Color3.new(1, 1, 1)
saveBtn.Font = Enum.Font.GothamBold
saveBtn.TextSize = 11
saveBtn.Text = "+ Lưu Góc Này"
saveBtn.Parent = frame

local prevBtn = Instance.new("TextButton")
prevBtn.Size = UDim2.new(0.33, -8, 0, 28)
prevBtn.Position = UDim2.new(0, 8, 0, 104)
prevBtn.BackgroundColor3 = Color3.fromRGB(45, 85, 145)
prevBtn.TextColor3 = Color3.new(1, 1, 1)
prevBtn.Font = Enum.Font.GothamBold
prevBtn.TextSize = 11
prevBtn.Text = "< Trước"
prevBtn.Parent = frame

local nextBtn = Instance.new("TextButton")
nextBtn.Size = UDim2.new(0.34, -6, 0, 28)
nextBtn.Position = UDim2.new(0.33, 2, 0, 104)
nextBtn.BackgroundColor3 = Color3.fromRGB(45, 85, 145)
nextBtn.TextColor3 = Color3.new(1, 1, 1)
nextBtn.Font = Enum.Font.GothamBold
nextBtn.TextSize = 11
nextBtn.Text = "Sau >"
nextBtn.Parent = frame

local clearAllBtn = Instance.new("TextButton")
clearAllBtn.Size = UDim2.new(0.33, -8, 0, 28)
clearAllBtn.Position = UDim2.new(0.67, 2, 0, 104)
clearAllBtn.BackgroundColor3 = Color3.fromRGB(165, 50, 55)
clearAllBtn.TextColor3 = Color3.new(1, 1, 1)
clearAllBtn.Font = Enum.Font.GothamBold
clearAllBtn.TextSize = 11
clearAllBtn.Text = "Xóa Hết"
clearAllBtn.Parent = frame

local scroll = Instance.new("ScrollingFrame")
scroll.Size = UDim2.new(1, -16, 1, -144)
scroll.Position = UDim2.new(0, 8, 0, 138)
scroll.BackgroundColor3 = Color3.fromRGB(26, 29, 38)
scroll.BorderSizePixel = 0
scroll.ScrollBarThickness = 4
scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
scroll.Parent = frame

local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 5)
layout.Parent = scroll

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
		row.Size = UDim2.new(1, -6, 0, 32)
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
			rebuildAngleList()
		end)
	end

	scroll.CanvasSize = UDim2.new(0, 0, 0, #savedAngles * 37)
	title.Text = string.format("Camera Góc Cố Định (%d góc)", #savedAngles)
end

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
end)

saveBtn.MouseButton1Click:Connect(function()
	local cam = getCamera()
	if not cam then return end
	local cfToSave = (isLocked and lockedCFrame) or cam.CFrame
	table.insert(savedAngles, {
		name = "Góc " .. tostring(#savedAngles + 1),
		cf = cfToSave
	})
	currentIndex = #savedAngles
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
	rebuildAngleList()
end)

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

rebuildAngleList()
