-- KYTHON RUBYX - script leve de server hop
-- Executado pelo script principal depois que o timer acaba.
-- O principal ja descarregou o farm antes de chamar isto.

local Players = game:GetService("Players")
local TeleportService = game:GetService("TeleportService")
local HttpService = game:GetService("HttpService")
local CoreGui = game:GetService("CoreGui")

local Player = Players.LocalPlayer

-- avisa o principal que o hop comecou (senao ele faz o teleport de fallback)
getgenv().__HOP_STARTED = true

-- UI simples com contagem de 5 segundos
local gui = Instance.new("ScreenGui")
gui.Name = "KaitunHop"
gui.ResetOnSpawn = false
gui.DisplayOrder = 1000
pcall(function() gui.Parent = CoreGui end)
if not gui.Parent then gui.Parent = Player:WaitForChild("PlayerGui") end

local frame = Instance.new("Frame")
frame.AnchorPoint = Vector2.new(0.5, 0.5)
frame.Position = UDim2.new(0.5, 0, 0.5, 0)
frame.Size = UDim2.fromOffset(280, 110)
frame.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
frame.BorderSizePixel = 0
frame.Parent = gui
local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 16)
corner.Parent = frame
local stroke = Instance.new("UIStroke")
stroke.Color = Color3.fromRGB(235, 40, 40)
stroke.Thickness = 1.5
stroke.Parent = frame

local title = Instance.new("TextLabel")
title.BackgroundTransparency = 1
title.Position = UDim2.fromOffset(16, 12)
title.Size = UDim2.new(1, -32, 0, 22)
title.Font = Enum.Font.GothamBlack
title.TextSize = 16
title.TextColor3 = Color3.fromRGB(255, 255, 255)
title.TextXAlignment = Enum.TextXAlignment.Left
title.Text = "TROCANDO DE SERVER"
title.Parent = frame

local status = Instance.new("TextLabel")
status.BackgroundTransparency = 1
status.Position = UDim2.fromOffset(16, 40)
status.Size = UDim2.new(1, -32, 0, 22)
status.Font = Enum.Font.Code
status.TextSize = 14
status.TextColor3 = Color3.fromRGB(235, 40, 40)
status.TextXAlignment = Enum.TextXAlignment.Left
status.Text = "buscando server..."
status.Parent = frame

local bar = Instance.new("Frame")
bar.Position = UDim2.fromOffset(16, 80)
bar.Size = UDim2.new(1, -32, 0, 6)
bar.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
bar.BorderSizePixel = 0
bar.Parent = frame
local barCorner = Instance.new("UICorner")
barCorner.CornerRadius = UDim.new(1, 0)
barCorner.Parent = bar
local fill = Instance.new("Frame")
fill.Size = UDim2.fromScale(0, 1)
fill.BackgroundColor3 = Color3.fromRGB(235, 40, 40)
fill.BorderSizePixel = 0
fill.Parent = bar
local fillCorner = Instance.new("UICorner")
fillCorner.CornerRadius = UDim.new(1, 0)
fillCorner.Parent = fill

-- escolhe um server publico com vaga (se a API nao responder, usa o teleport normal)
local chosen = nil
pcall(function()
	local url = string.format("https://games.roblox.com/v1/games/%s/servers/Public?sortOrder=Asc&limit=100", tostring(game.PlaceId))
	local body = game:HttpGet(url)
	local data = HttpService:JSONDecode(body)
	local list = {}
	for _, sv in ipairs(data.data or {}) do
		if sv.id and sv.id ~= game.JobId and (sv.playing or 0) < (sv.maxPlayers or 99) then
			table.insert(list, sv.id)
		end
	end
	if #list > 0 then chosen = list[math.random(1, #list)] end
end)

-- contagem de 5 segundos
local total = 5
local t0 = os.clock()
while os.clock() - t0 < total do
	local left = total - (os.clock() - t0)
	status.Text = string.format("teleportando em %.1fs", left)
	fill.Size = UDim2.fromScale(math.clamp((os.clock() - t0) / total, 0, 1), 1)
	task.wait(0.1)
end
status.Text = "teleportando..."
fill.Size = UDim2.fromScale(1, 1)
task.wait(0.2)

-- mostra o erro na UI se o teleport falhar (antes ficava so "teleportando...")
local lastErr = nil
local failedConn = TeleportService.TeleportInitFailed:Connect(function(_, result, msg)
	lastErr = tostring(result) .. (msg and msg ~= "" and (" - " .. tostring(msg)) or "")
	status.Text = "falhou: " .. lastErr
	print("[KaitunHop] TeleportInitFailed: " .. lastErr)
end)

local function tryTeleport()
	local okT, errT = false, nil
	if chosen then
		okT, errT = pcall(function() TeleportService:TeleportToPlaceInstance(game.PlaceId, chosen, Player) end)
	end
	if not okT then
		okT, errT = pcall(function() TeleportService:Teleport(game.PlaceId, Player) end)
	end
	if not okT then
		status.Text = "erro: " .. tostring(errT):sub(1, 40)
		print("[KaitunHop] erro no teleport: " .. tostring(errT))
	end
	return okT
end

tryTeleport()

-- se nao saiu em 6s, tenta de novo (ate 3 vezes)
for attempt = 1, 3 do
	local t1 = os.clock()
	while os.clock() - t1 < 6 do task.wait(0.5) end
	status.Text = "tentando de novo (" .. attempt .. "/3)..."
	tryTeleport()
end
