local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")

local player = Players.LocalPlayer
local SAVE_FILE = "test_2spot_" .. tostring(game.PlaceId) .. ".json"
local MEM_KEY = "__Test2SpotSave_" .. tostring(game.PlaceId)

local isRecording = false
local isFiring = false
local spots = {} -- { { name, remotePath, remoteName, argsData } }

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

local function saveSpots()
	local payload = { spots = spots }
	if type(getgenv) == "function" then
		pcall(function() getgenv()[MEM_KEY] = payload end)
	end
	if type(writefile) == "function" then
		pcall(writefile, SAVE_FILE, HttpService:JSONEncode(payload))
	end
end

local function loadSpots()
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
	if type(decoded) == "table" and type(decoded.spots) == "table" then
		spots = decoded.spots
	end
end

loadSpots()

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

local pg = player:WaitForChild("PlayerGui")
if pg:FindFirstChild("Test2SpotGui") then pg.Test2SpotGui:Destroy() end

local sg = Instance.new("ScreenGui")
sg.Name = "Test2SpotGui"
sg.ResetOnSpawn = false
sg.Parent = pg

local f = Instance.new("Frame")
f.Size = UDim2.new(0, 224, 0, 118)
f.Position = UDim2.new(0, 15, 0.25, 0)
f.BackgroundColor3 = Color3.fromRGB(22, 26, 35)
f.BorderSizePixel = 0
f.Active = true
f.Draggable = true
f.Parent = sg

local recBtn = Instance.new("TextButton")
recBtn.Size = UDim2.new(1, -12, 0, 28)
recBtn.Position = UDim2.new(0, 6, 0, 6)
recBtn.BackgroundColor3 = Color3.fromRGB(55, 65, 85)
recBtn.TextColor3 = Color3.new(1, 1, 1)
recBtn.Font = Enum.Font.GothamBold
recBtn.TextSize = 11
recBtn.Text = "Ghi 1 Đơn (+Chỗ 2): TẮT"
recBtn.Parent = f

local randPlaceBtn = Instance.new("TextButton")
randPlaceBtn.Size = UDim2.new(1, -12, 0, 32)
randPlaceBtn.Position = UDim2.new(0, 6, 0, 40)
randPlaceBtn.BackgroundColor3 = Color3.fromRGB(45, 135, 95)
randPlaceBtn.TextColor3 = Color3.new(1, 1, 1)
randPlaceBtn.Font = Enum.Font.GothamBold
randPlaceBtn.TextSize = 11
randPlaceBtn.Text = string.format("Đặt Ngẫu Nhiên (%d chỗ)", #spots)
randPlaceBtn.Parent = f

local clearBtn = Instance.new("TextButton")
clearBtn.Size = UDim2.new(1, -12, 0, 26)
clearBtn.Position = UDim2.new(0, 6, 0, 78)
clearBtn.BackgroundColor3 = Color3.fromRGB(165, 52, 58)
clearBtn.TextColor3 = Color3.new(1, 1, 1)
clearBtn.Font = Enum.Font.GothamBold
clearBtn.TextSize = 11
clearBtn.Text = "Xóa Chỗ"
clearBtn.Parent = f

local function refreshBtn()
	randPlaceBtn.Text = string.format("Đặt Ngẫu Nhiên (%d chỗ)", #spots)
end

recBtn.MouseButton1Click:Connect(function()
	isRecording = not isRecording
	recBtn.Text = isRecording and "Ghi 1 Đơn (+Chỗ 2): BẬT" or "Ghi 1 Đơn (+Chỗ 2): TẮT"
	recBtn.BackgroundColor3 = isRecording and Color3.fromRGB(205, 120, 30) or Color3.fromRGB(55, 65, 85)
end)

randPlaceBtn.MouseButton1Click:Connect(function()
	if #spots == 0 then return end
	local pick = spots[math.random(1, #spots)]
	randPlaceBtn.Text = "Đặt: " .. tostring(pick.name or "Chỗ")
	fireEntry(pick)
	task.delay(0.6, refreshBtn)
end)

clearBtn.MouseButton1Click:Connect(function()
	spots = {}
	saveSpots()
	refreshBtn()
end)

if type(hookmetamethod) == "function" and type(getnamecallmethod) == "function" then
	pcall(function()
		local old
		old = hookmetamethod(game, "__namecall", safeCClosure(function(self, ...)
			local m = getnamecallmethod()
			local args = { ... }

			if isRecording and not isFiring and not isFromScript() and (m == "FireServer" or m == "InvokeServer") then
				local hasCoord = false
				for _, v in ipairs(args) do
					if typeof(v) == "Vector3" or typeof(v) == "CFrame" then
						hasCoord = true
						break
					end
				end

				if hasCoord then
					isRecording = false
					recBtn.Text = "Ghi 1 Đơn (+Chỗ 2): TẮT"
					recBtn.BackgroundColor3 = Color3.fromRGB(55, 65, 85)

					local path = getInstancePath(self)
					spots = {
						{
							name = "Chỗ 1",
							remoteName = self.Name,
							remotePath = path,
							argsData = serializeArgs(args, 0, 0)
						},
						{
							name = "Chỗ 2",
							remoteName = self.Name,
							remotePath = path,
							argsData = serializeArgs(args, 2.5, -2.5)
						}
					}
					saveSpots()
					task.defer(refreshBtn)
				end
			end

			return old(self, ...)
		end))
	end)
end
