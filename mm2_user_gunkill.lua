--[[
  MM2 Farm v8
  Configurar ANTES do loadstring (tudo opcional):
    getgenv().FarmMode = "TP"              -- "TP" | "Fast" | "Underground"
    getgenv().FarmEnabled = true
    getgenv().FarmHopInterval = 300
    getgenv().FarmKillAura = true
    getgenv().FarmServerHop = true
    getgenv().FarmAutoRejoin = true
    getgenv().FarmRespawnOnFull = false
    getgenv().FarmAvoidMurder = false
    getgenv().FarmSnow = false
    getgenv().FarmSnowOnly = false
    getgenv().FarmGinger = false
    getgenv().FarmGingerOnly = false
    getgenv().SheriffEnabled = false       -- motor do xerife (pega arma e mata murder). desligado por padrao
    getgenv().SheriffSpoof = false         -- spoof de velocidade/posicao do motor
    getgenv().SheriffFov = false           -- so mira dentro do FOV

  Ganchos opcionais (funcoes):
    genv.FarmGetRole(player)  -> {Role = "Murderer"|"Sheriff"|"Innocent", Dead = bool, Killed = bool}

  NAO TESTADO NO JOGO.
--]]

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local TeleportService = game:GetService("TeleportService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local CoreGui = game:GetService("CoreGui")

local Player = Players.LocalPlayer
local genv = getgenv()

----------------------------------------------------------------------
-- Remove as telas DeviceSelect e Loading (do device_spoofer.lua).
-- Espera 3s pra o auto-select do Phone clicar antes de remover.
----------------------------------------------------------------------
task.delay(3, function()
	while alive() do
		pcall(function()
			local playerGui = Player:FindFirstChildOfClass("PlayerGui")
			if not playerGui then return end
			for _, name in ipairs({ "DeviceSelect", "Loading" }) do
				local ui = playerGui:FindFirstChild(name)
				if ui then
					ui:Destroy()
					print("[MM2Farm] UI removida: " .. name)
				end
			end
		end)
		task.wait(0.5)
	end
end)

----------------------------------------------------------------------
-- Auto selecionar o device "Phone" na tela DeviceSelect (PlayerGui > DeviceSelect > Container > Phone)
----------------------------------------------------------------------
task.spawn(function()
	local function findDeviceSelect()
		local pg = Player:FindFirstChildOfClass("PlayerGui")
		local ds = pg and pg:FindFirstChild("DeviceSelect", true)
		if not ds then
			local cg = game:GetService("CoreGui")
			ds = cg:FindFirstChild("DeviceSelect", true)
		end
		return ds
	end
	-- o "Phone" pode ser Frame com um botao dentro: acha o GuiButton
	local function findPhoneButton(ds)
		local phone = ds and ds:FindFirstChild("Phone", true)
		if not phone then return nil end
		if phone:IsA("GuiButton") then return phone end
		for _, d in ipairs(phone:GetDescendants()) do
			if d:IsA("GuiButton") then return d end
		end
		return nil
	end
	local deadline = os.clock() + 60
	while os.clock() < deadline do
		local ds = findDeviceSelect()
		local btn = findPhoneButton(ds)
		if btn then
			-- 1) dispara todos os sinais de clique do botao
			if type(firesignal) == "function" then
				pcall(firesignal, btn.Activated)
				pcall(firesignal, btn.MouseButton1Down)
				pcall(firesignal, btn.MouseButton1Up)
				pcall(firesignal, btn.MouseButton1Click)
			end
			-- 2) clique real na posicao do botao (mobile e PC)
			pcall(function()
				local vim = game:GetService("VirtualInputManager")
				local guiService = game:GetService("GuiService")
				local inset = guiService:GetGuiInset()
				local pos = btn.AbsolutePosition + btn.AbsoluteSize / 2
				vim:SendMouseButtonEvent(pos.X, pos.Y + inset.Y, 0, true, game, 0)
				task.wait(0.05)
				vim:SendMouseButtonEvent(pos.X, pos.Y + inset.Y, 0, false, game, 0)
			end)
			print("[MM2Farm] DeviceSelect: tentou clicar no Phone")
			task.wait(1.5)
		elseif not ds then
			-- tela ja sumiu ou ainda nao apareceu
		end
		task.wait(0.5)
	end
end)

----------------------------------------------------------------------
-- REJOIN (declarado AQUI, antes do server hop que usa REJOIN.leaving)
----------------------------------------------------------------------
local REJOIN = { busy = false, tries = 0, leaving = false }
local NO_REJOIN_REASONS = { "same account", "another device", "different device", "banned", "anti stealer" }

----------------------------------------------------------------------
-- Utilidades
----------------------------------------------------------------------
local function weakTable() return setmetatable({}, { __mode = "k" }) end
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
local function cfg(name, default)
	local v = genv[name]
	if v == nil then return default end
	return v
end

local MODES = { "TP", "Fast", "Under Map" }
local function normMode(v)
	v = string.lower(tostring(v or ""))
	if v == "fast" then return "Fast" end
	if v == "underground" or v == "under" or v == "undermap" or v == "under map" then return "Under Map" end
	return "TP"
end

genv.__MM2FarmGen = (genv.__MM2FarmGen or 0) + 1
local GEN = genv.__MM2FarmGen
local function alive() return genv.__MM2FarmGen == GEN end

----------------------------------------------------------------------
-- Configuracao
----------------------------------------------------------------------
local CFG = {
	mode = normMode(cfg("FarmMode", "TP")),
	hopInterval = tonumber(cfg("FarmHopInterval", 300)) or 300,
	speedUnder = 21,
	speedFast = 24,
	speedTp = 25,
	skipSeconds = 30,
	ghostSkipSeconds = 180,
	targetMaxSeconds = 8,
	stuckRadius = 1.5,
	stuckWindow = 3,
	gunTimeout = 6,
	hideCacheSeconds = 10,
}

local OPT = {
	killAura = cfg("FarmKillAura", true),
	serverHop = cfg("FarmServerHop", true),
	autoRejoin = cfg("FarmAutoRejoin", true),
	respawnOnFull = cfg("FarmRespawnOnFull", false),
	avoidMurder = cfg("FarmAvoidMurder", false),
	snow = cfg("FarmSnow", false),
	snowOnly = cfg("FarmSnowOnly", false),
	ginger = cfg("FarmGinger", false),
	gingerOnly = cfg("FarmGingerOnly", false),
	antiKick = cfg("FarmAntiKick", true),
	pickGun = cfg("FarmPickGun", true),
	shootOnFull = cfg("FarmShootOnFull", true),
	sheriffAutoShoot = false, -- so atira com saco cheio (ver shootOnFull)
	sheriffAutoGun = cfg("SheriffAutoGun", true),
	sheriffSilent = cfg("SheriffSilent", true),
	sheriff = cfg("SheriffEnabled", true),
	sheriffSpoof = cfg("SheriffSpoof", false),
	sheriffFov = cfg("SheriffFov", false),
	autoGunKill = cfg("AutoGunKill", true),
	roleFarm = cfg("RoleFarmEnabled", false),
}

-- toggle unico: "Auto gun + kill murder" liga/desliga o conjunto
local GUNKILL_KEYS = { "pickGun", "shootOnFull", "killAura", "sheriff", "sheriffAutoGun", "sheriffSilent" }
local function syncGunKill()
	for _, k in ipairs(GUNKILL_KEYS) do OPT[k] = OPT.autoGunKill == true end
end
syncGunKill()

----------------------------------------------------------------------
-- Estado
----------------------------------------------------------------------
local TP

local S = {
	enabled = cfg("FarmEnabled", true) ~= false,
	sawRound = false,
	round = false,
	active = false,
	session = 0,
	total = 0,
	snowSession = 0,
	gingerSession = 0,
	full = {},
	collectedCount = {},
	inFull = false,
	forcedFull = false,
	status = "Aguardando",
	statusKind = "wait",
	dist = nil,
	hopRemaining = CFG.hopInterval,
	lastCoinAt = 0,
	roundSeen = false,
	connections = {},
	containers = {},
	containersAt = 0,
	snowPresent = false,
	gingerPresent = false,
	murdererPos = nil,
	murdererChar = nil,
	murdererAt = 0,
	role = nil,
	roleAt = 0,
	bagAt = 0,
	bagFull = false,
	skipUntil = weakTable(),
	pendingUntil = weakTable(),
	tries = weakTable(),
	hideCache = weakTable(),
	respawnPending = false,
	lastRespawn = 0,
	killT = 0,
	sheriffShots = 0,
	murdersKilled = 0,
}

local M = {
	phase = "idle",
	coin = nil,
	goT = 0,
	riseAt = 0,
	dwell = nil,
	pickT = 0,
	touchAt = 0,
	firstJump = true,
}

TP = {
	ct = nil,
	valid = weakTable(),
	lastAt = 0,
	lastPos = nil,
	seenEv = 0,
	evAt = 0,
	touching = false,
	coin = nil,
	at = 0,
	hide = nil,
	touchC = nil,
	touchT = 0,
	ctAt = 0,
	rpAt = 0,
	tpLat = 0.1,
	cold = nil,
	start = nil,
}

local homeCF, homeAt = nil, 0
local WD = { coin = nil, since = 0, pos = nil, posAt = 0 }

----------------------------------------------------------------------
-- Eventos snow / ginger
----------------------------------------------------------------------
local SNOW_PATTERNS = { "snow", "flake" }
local GINGER_PATTERNS = { "ginger", "cookie", "biscuit" }

local function matchKind(kind, patterns)
	if type(kind) ~= "string" then return false end
	kind = kind:lower()
	for _, p in ipairs(patterns) do
		if kind:find(p, 1, true) then return true end
	end
	return false
end

local function isSnowCoin(coin)
	return matchKind(coin:GetAttribute("CoinID"), SNOW_PATTERNS)
		or matchKind(coin:GetAttribute("CoinType"), SNOW_PATTERNS)
		or matchKind(coin.Name, SNOW_PATTERNS)
end

local function isGingerCoin(coin)
	return matchKind(coin:GetAttribute("CoinID"), GINGER_PATTERNS)
		or matchKind(coin:GetAttribute("CoinType"), GINGER_PATTERNS)
		or matchKind(coin.Name, GINGER_PATTERNS)
end

local function isWantedEventCoin(coin)
	return (OPT.snow and isSnowCoin(coin)) or (OPT.ginger and isGingerCoin(coin))
end

----------------------------------------------------------------------
-- Personagem
----------------------------------------------------------------------
local function getChar()
	local char = Player.Character
	if not char then return nil end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local root = char:FindFirstChild("HumanoidRootPart")
	if not hum or not root or hum.Health <= 0 then return nil end
	return char, hum, root
end

local function mover(root, hum)
	local bv = root:FindFirstChild("PulseFarmBV")
	if not bv then
		bv = Instance.new("BodyVelocity")
		bv.Name = "PulseFarmBV"
		bv.MaxForce = Vector3.new(9e9, 9e9, 9e9)
		bv.P = 30000
		bv.Velocity = Vector3.zero
		bv.Parent = root
	end
	if hum and not hum.PlatformStand then hum.PlatformStand = true end
	return bv
end

local function moveTo(root, bv, dest, dt, speed)
	local d = dest - root.Position
	local dist = d.Magnitude
	bv.Velocity = dist < 0.05 and Vector3.zero or d.Unit * math.min(speed, dist / math.max(dt, 1 / 60))
	return dist
end

----------------------------------------------------------------------
-- Containers e moedas
----------------------------------------------------------------------
local function containers()
	local now = os.clock()
	if now - S.containersAt < 0.5 then return S.containers end
	S.containersAt = now
	local list, seen = {}, {}
	for _, obj in ipairs(Workspace:GetChildren()) do
		local c = obj:FindFirstChild("CoinContainer")
		if c and not seen[c] and c:IsDescendantOf(Workspace) then
			seen[c] = true
			table.insert(list, c)
		end
	end
	for _, coin in ipairs(CollectionService:GetTagged("ServerCoinPart")) do
		local c = coin.Parent
		if c and not seen[c] and c ~= Workspace and c:IsDescendantOf(Workspace) then
			seen[c] = true
			table.insert(list, c)
		end
	end
	local foundSnow, foundGinger = false, false
	for _, c in ipairs(list) do
		for _, coin in ipairs(c:GetChildren()) do
			if coin:IsA("BasePart") and not coin:GetAttribute("Collected") then
				if OPT.snow and not foundSnow and isSnowCoin(coin) then foundSnow = true end
				if OPT.ginger and not foundGinger and isGingerCoin(coin) then foundGinger = true end
			end
		end
	end
	S.snowPresent, S.gingerPresent = foundSnow, foundGinger
	S.containers = list
	return list
end

local function isSkipped(coin)
	local t = S.skipUntil[coin]
	return t ~= nil and os.clock() < t
end

local function skipCoin(coin, seconds)
	S.skipUntil[coin] = os.clock() + (seconds or CFG.skipSeconds)
	S.hideCache[coin] = nil
end

local function isPending(coin)
	local t = S.pendingUntil[coin]
	return t ~= nil and os.clock() < t
end

local function validCoin(coin)
	if genv.__pulseAntiCoin then return false end
	if not coin or not coin:IsA("BasePart") then return false end
	if not coin:IsDescendantOf(Workspace) then return false end
	if not coin:FindFirstChild("TouchInterest") or coin:GetAttribute("Collected") then return false end
	if isSkipped(coin) then return false end
	if coin.Size.Magnitude < 0.2 then
		skipCoin(coin, CFG.ghostSkipSeconds)
		return false
	end
	if coin.CanTouch == false and not (TP.ct and TP.ct[coin]) then
		skipCoin(coin, CFG.ghostSkipSeconds)
		return false
	end
	local id = coin:GetAttribute("CoinID")
	if id ~= nil and S.full[id] then return false end
	local wanted = isWantedEventCoin(coin)
	local eventPresent = (OPT.snow and S.snowPresent) or (OPT.ginger and S.gingerPresent)
	if eventPresent and not wanted then return false end
	local only = (OPT.snow and OPT.snowOnly) or (OPT.ginger and OPT.gingerOnly)
	if only and not wanted then return false end
	return true
end

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
pcall(function() rayParams.RespectCanCollide = true end)

local function floorY(pos, up, depth)
	local ignore = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p.Character then table.insert(ignore, p.Character) end
	end
	for _, c in ipairs(containers()) do table.insert(ignore, c) end
	rayParams.FilterDescendantsInstances = ignore
	local hit = Workspace:Raycast(pos + Vector3.new(0, up, 0), Vector3.new(0, -depth, 0), rayParams)
	return hit and hit.Position.Y or nil
end

local function hideSpot(coin)
	local now = os.clock()
	local cached = S.hideCache[coin]
	if cached and now - cached.at < CFG.hideCacheSeconds then return cached end
	local p = coin.Position
	local surface = floorY(p, 0.5, 40) or (p.Y - 3)
	local hide = Vector3.new(p.X, surface - 3.8, p.Z)
	local info = { hide = hide, at = now, exposed = floorY(hide, 0, 7) ~= nil }
	S.hideCache[coin] = info
	return info
end

local function hideFromRoot(root)
	local floor = floorY(root.Position, 9, 30)
	if not floor then return root.Position end
	local p = root.Position
	return Vector3.new(p.X, math.min(p.Y, floor - 3.8), p.Z)
end

----------------------------------------------------------------------
-- Papeis
----------------------------------------------------------------------
local function getRole(p)
	if type(genv.FarmGetRole) == "function" then
		local ok, r = pcall(genv.FarmGetRole, p)
		if ok and type(r) == "table" then return r end
	end
	local c = p.Character
	local bp = p:FindFirstChildOfClass("Backpack")
	local function has(n)
		return (c and c:FindFirstChild(n)) or (bp and bp:FindFirstChild(n))
	end
	if has("Knife") then return { Role = "Murderer", Dead = false, Killed = false } end
	if has("Gun") then return { Role = "Sheriff", Dead = false, Killed = false } end
	return { Role = "Innocent", Dead = false, Killed = false }
end

----------------------------------------------------------------------
-- Checagem de partida: le o CurrentRoundClient (mesmo modulo que o motor do amigo usa).
-- Se o jogador local nao esta na tabela de papeis, ele nao esta numa partida.
----------------------------------------------------------------------
local roundModule, roundModuleTried = nil, 0
local function getRoundModule()
	if roundModule then return roundModule end
	-- tenta de novo a cada 1s (antes tentava uma vez so e ficava sem o modulo pra sempre)
	local t = os.clock()
	if t - roundModuleTried < 1 then return nil end
	roundModuleTried = t
	local rs = ReplicatedStorage
	local candidates = {
		rs:FindFirstChild("CurrentRoundClient", true),
		rs:FindFirstChild("Modules") and rs.Modules:FindFirstChild("CurrentRoundClient"),
		rs:FindFirstChild("Client") and rs.Client:FindFirstChild("CurrentRoundClient"),
	}
	for _, m in ipairs(candidates) do
		if m and m:IsA("ModuleScript") then
			local ok, src = pcall(require, m)
			if ok and type(src) == "table" and type(src.GetLatestPlayerData) == "function" then
				roundModule = src
				return src
			end
		end
	end
	return nil
end

local inMatchCache, inMatchAt = false, 0
local roundModuleWarned = false

local function playerDead()
	local hum = Player.Character and Player.Character:FindFirstChildOfClass("Humanoid")
	return hum ~= nil and hum.Health <= 0
end

-- Esta dentro do lobby? (caixa do modelo Lobby/RegularLobby, mesmo jeito que o script do amigo faz)
local function insideLobby(root)
	if not root then return false end
	local lobby = Workspace:FindFirstChild("RegularLobby") or Workspace:FindFirstChild("Lobby")
	if not lobby then return false end
	local ok, cf, size = pcall(function() return lobby:GetBoundingBox() end)
	if not ok or not cf then return false end
	local l = cf:PointToObjectSpace(root.Position)
	return math.abs(l.X) < size.X / 2 and math.abs(l.Y) < size.Y / 2 and math.abs(l.Z) < size.Z / 2
end

local function inMatch(now)
	if now - inMatchAt < 0.5 then return inMatchCache end
	inMatchAt = now
	local result = false
	if not S.sawRound then inMatchCache = false; return false end
	local mod = getRoundModule()
	if not mod and not roundModuleWarned then
		roundModuleWarned = true
		print("[MM2Farm] CurrentRoundClient nao achado: usando sinal dos remotes")
	end
	if mod then
		-- o modulo e a fonte principal. NAO usa posicao: o TP volta pro spawn do lobby entre as moedas
		local ok, roles = pcall(mod.GetLatestPlayerData)
		if ok and type(roles) == "table" then
			local entry = roles[Player.Name]
			result = entry ~= nil and (type(entry) ~= "table" or (entry.Role ~= nil and entry.Dead ~= true and entry.Killed ~= true))
		end
	else
		-- sem modulo: so o sinal dos remotes (RoundStart/CoinsStarted/RoundEndFade).
		-- NAO usa posicao aqui: o TP volta pro spawn do lobby entre as moedas.
		result = S.round
	end
	inMatchCache = result
	return result
end

local function myRole(now)
	if now - S.roleAt < 0.3 then return S.role end
	S.roleAt = now
	S.role = getRole(Player)
	return S.role
end

local function murdererPos(now)
	if now - S.murdererAt < 0.3 then return S.murdererPos end
	S.murdererAt = now
	S.murdererPos, S.murdererChar = nil, nil
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= Player and p.Character then
			local r = getRole(p)
			if r.Role == "Murderer" and not r.Dead and not r.Killed then
				local root = p.Character:FindFirstChild("HumanoidRootPart")
				if root then
					S.murdererPos = root.Position
					S.murdererChar = p.Character
					break
				end
			end
		end
	end
	return S.murdererPos
end

local function murderPenalty(pos, m)
	if not m then return 0 end
	local d = (pos - m).Magnitude
	if d < 24 then return OPT.avoidMurder and 1000000 or 300 end
	if d < 48 then return (48 - d) * 2 end
	return 0
end

----------------------------------------------------------------------
-- Escolha de moeda (Fast / Under Map)
----------------------------------------------------------------------
local function pickCoin(pos, m)
	local best, bestScore
	for _, c in ipairs(containers()) do
		if not c:IsDescendantOf(Workspace) then continue end
		for _, coin in ipairs(c:GetChildren()) do
			if validCoin(coin) and not isPending(coin) then
				local score
				if CFG.mode == "Under Map" then
					local info = hideSpot(coin)
					score = (info.hide - pos).Magnitude + math.max(0, coin.Position.Y - info.hide.Y) * 1.2
					if info.exposed then score += 25 end
				else
					score = (coin.Position - pos).Magnitude
				end
				score += murderPenalty(coin.Position, m)
				if not bestScore or score < bestScore then best, bestScore = coin, score end
			end
		end
	end
	if best and OPT.avoidMurder and bestScore >= 1000000 then return nil end
	return best
end

----------------------------------------------------------------------
-- Toque (firetouchinterest)
----------------------------------------------------------------------
local function touch(char, coin)
	if type(firetouchinterest) ~= "function" or not char or not coin or not coin.Parent then return end
	if genv.__pulseInvis and genv.__pulseInvis.active then
		genv.__pulseInvisPause = os.clock() + 0.35
	end
	for _, name in ipairs({ "Head", "UpperTorso", "Torso", "LowerTorso", "HumanoidRootPart" }) do
		local part = char:FindFirstChild(name)
		if part then
			pcall(function()
				firetouchinterest(part, coin, 0)
				firetouchinterest(part, coin, 1)
			end)
		end
	end
end

----------------------------------------------------------------------
-- TP
----------------------------------------------------------------------
local function home(now)
	if homeCF and now - homeAt < 5 then return homeCF end
	homeAt, homeCF = now, nil
	local lobby = Workspace:FindFirstChild("Lobby")
	local spawns = lobby and lobby:FindFirstChild("Spawns")
	if not spawns then return nil end
	local total, count = Vector3.zero, 0
	for _, part in ipairs(spawns:GetDescendants()) do
		if part:IsA("BasePart") then total += part.Position; count += 1 end
	end
	if count > 0 then homeCF = CFrame.new(total / count + Vector3.new(0, 4, 0)) end
	return homeCF
end

local function tpRestore()
	if TP.ct then
		for coin in pairs(TP.ct) do
			if coin.Parent and not coin:GetAttribute("Collected") then
				pcall(function() coin.CanTouch = true end)
			end
		end
	end
	TP.ct = nil
end

local function tpSetTouch(target)
	TP.ct = TP.ct or weakTable()
	for coin in pairs(TP.ct) do
		if coin ~= target and coin.Parent then continue end
		if coin.Parent then pcall(function() coin.CanTouch = true end) end
		TP.ct[coin] = nil
	end
	for _, c in ipairs(containers()) do
		if not c:IsDescendantOf(Workspace) then continue end
		for _, coin in ipairs(c:GetChildren()) do
			if coin ~= target and not TP.ct[coin] and coin:IsA("BasePart")
				and coin.CanTouch and coin:FindFirstChild("TouchInterest") then
				TP.ct[coin] = true
				pcall(function() coin.CanTouch = false end)
			end
		end
	end
end

local function tpPick(m, previous, current)
	local coins = {}
	for _, c in ipairs(containers()) do
		if c:IsDescendantOf(Workspace) then
			for _, coin in ipairs(c:GetChildren()) do
				if validCoin(coin) then
					table.insert(coins, coin)
					TP.valid[coin] = true
				end
			end
		end
	end
	if #coins == 0 then return nil end
	if previous and (coins[1].Position - previous).Magnitude > 1000 then previous = nil end
	local best, lowest, currentScore
	for _, coin in ipairs(coins) do
		local nearest, second, third = math.huge, math.huge, math.huge
		for _, other in ipairs(coins) do
			if other ~= coin then
				local d = (other.Position - coin.Position).Magnitude
				if d < nearest then nearest, second, third = d, nearest, second
				elseif d < second then second, third = d, second
				elseif d < third then third = d end
			end
		end
		local score
		if previous then
			score = (coin.Position - previous).Magnitude + 0.25 * (math.min(nearest, 120) + math.min(second, 120))
		else
			score = math.min(nearest, 300) + math.min(second, 300) + math.min(third, 300)
		end
		score += murderPenalty(coin.Position, m)
		if coin == current then currentScore = score end
		if not lowest or score < lowest then best, lowest = coin, score end
	end
	if best and OPT.avoidMurder and lowest >= 1000000 then return nil end
	return best, lowest, currentScore
end

local function tpReference(root)
	local event = TP.evAt
	if not event or event <= TP.seenEv then return end
	TP.seenEv = event
	if event <= TP.lastAt then return end
	TP.lastAt = event
	if TP.touchC and event - TP.touchT < 1.5 then
		TP.lastPos = TP.touchC.Position
		return
	end
	local nearest, selected
	if root then
		for coin in pairs(TP.valid) do
			if coin.Parent and coin:GetAttribute("Collected") then
				local d = (coin.Position - root.Position).Magnitude
				if d < 14 and (not nearest or d < nearest) then nearest, selected = d, coin end
			end
		end
	end
	if selected then
		TP.lastPos = selected.Position
		return
	end
	TP.lastPos, TP.cold = nil, event + 3
end

local function tpReset()
	tpRestore()
	TP.coin, TP.touching, TP.touchC, TP.hide = nil, false, nil, nil
	TP.lastPos, TP.cold = nil, nil
end

local function tickTP(char, root, bv, now, m)
	local homeCF = home(now) or TP.start
	TP.start = TP.start or root.CFrame
	bv.Velocity = Vector3.zero
	tpReference(root)

	local function returnHome(phase, force)
		M.phase = phase
		if homeCF and (force or (root.Position - homeCF.Position).Magnitude > 6) then
			root.CFrame = homeCF
		end
		root.AssemblyLinearVelocity = Vector3.zero
	end

	if TP.cold and now < TP.cold then
		returnHome("wait")
		return
	end

	local coin = TP.coin
	if coin then
		local collected = not validCoin(coin)
		local done = false
		if collected then
			if TP.touching then
				if now > TP.lastAt then TP.lastAt = now end
				TP.lastPos = coin.Position
				local latency = now - (TP.at or now)
				if latency > 0 and latency < 0.6 then
					TP.tpLat = clamp(TP.tpLat * 0.8 + latency * 0.2, 0.03, 0.3)
				end
			end
			done = true
		elseif TP.touching and now - TP.at > 0.9 then
			skipCoin(coin)
			done = true
		end
		if done then
			TP.coin, TP.touching = nil, false
			tpRestore()
			returnHome("home", true)
			return
		end
	end

	if not TP.coin then
		local target = tpPick(m, TP.lastPos)
		if not target then
			tpRestore()
			returnHome("home")
			S.status, S.statusKind, S.dist = "Sem moedas", "wait", nil
			return
		end
		TP.coin, TP.touching, TP.at = target, false, now
		TP.hide = hideSpot(target).hide
		tpSetTouch(target)
		TP.ctAt = now
	end

	coin = TP.coin
	if now - TP.ctAt > 0.1 then
		TP.ctAt = now
		tpSetTouch(coin)
	end

	if not TP.touching and now - TP.rpAt > 0.2 then
		TP.rpAt = now
		local target, score, currentScore = tpPick(m, TP.lastPos, coin)
		if target and target ~= coin and (not currentScore or score + 2 < currentScore) then
			coin, TP.coin, TP.at = target, target, now
			TP.hide = hideSpot(target).hide
			tpSetTouch(target)
			TP.ctAt = now
		end
	end

	local arrival = now
	if TP.lastPos and (coin.Position - TP.lastPos).Magnitude < 1000 then
		arrival = math.max(TP.lastAt, TP.lastAt + (coin.Position - TP.lastPos).Magnitude / CFG.speedTp - 0.4 * TP.tpLat)
	end

	if not TP.touching and now < arrival - 0.35 then
		returnHome("wait")
		return
	end

	root.CFrame = CFrame.new(TP.hide)
	root.AssemblyLinearVelocity = Vector3.zero
	if TP.touching or now >= arrival then
		if not TP.touching then TP.touching, TP.at = true, now end
		TP.touchC, TP.touchT = coin, now
		touch(char, coin)
		M.phase = "tp"
		S.lastCoinAt = now
		S.status, S.statusKind, S.dist = "Coletando", "ok", (coin.Position - root.Position).Magnitude
		return
	end
	M.phase = "wait"
end

----------------------------------------------------------------------
-- Fast e Under Map
----------------------------------------------------------------------
local function resetMove()
	M.coin, M.phase, M.dwell = nil, "idle", nil
end

local function tickFast(char, root, bv, dt, now, m)
	local coin = M.coin
	if coin and not validCoin(coin) then M.coin, coin = nil, nil end
	if not coin and now - M.pickT > 0.3 then
		M.pickT = now
		coin = pickCoin(root.Position, m)
		if coin then M.coin, M.goT = coin, now end
	end
	if not coin then
		S.status, S.statusKind, S.dist = "Procurando", "wait", nil
		return
	end
	-- anda ate a moeda com velocidade limitada (sem teleporte)
	local dest = coin.Position + Vector3.new(0, 1, 0)
	local dist = moveTo(root, bv, dest, dt, CFG.speedFast)
	if dist < 4 then
		touch(char, coin)
		S.pendingUntil[coin] = now + 0.9
		M.coin = nil
		S.lastCoinAt = now
		S.status, S.statusKind, S.dist = "Coletando", "ok", dist
	elseif now - M.goT > dist / CFG.speedFast + 4 then
		skipCoin(coin)
		M.coin = nil
		S.status, S.statusKind, S.dist = "Pulando moeda", "wait", dist
	else
		S.status, S.statusKind, S.dist = "Indo", "ok", dist
	end
end

local function tickUnder(char, root, bv, dt, now, m)
	local coin = M.coin
	if coin and not validCoin(coin) then
		M.coin, M.phase, coin = nil, "go", nil
	end
	if not coin and now - M.pickT > 0.3 then
		M.pickT = now
		coin = pickCoin(root.Position, m)
		if coin then M.coin, M.phase, M.goT = coin, "go", now end
	end
	if not coin then
		moveTo(root, bv, root.Position, dt, CFG.speedUnder)
		S.status, S.statusKind, S.dist = "Procurando", "wait", nil
		return
	end
	local hide = hideSpot(coin).hide
	if M.phase ~= "rise" then
		if M.firstJump then
			M.firstJump = false
			root.CFrame = CFrame.new(hide)
			root.AssemblyLinearVelocity = Vector3.zero
		end
		local dist = moveTo(root, bv, hide, dt, CFG.speedUnder)
		if dist < 0.7 then
			M.phase, M.riseAt, M.dwell = "rise", now, nil
		elseif now - M.goT > dist / CFG.speedUnder + 4 then
			skipCoin(coin)
			M.coin = nil
		end
		S.status, S.statusKind, S.dist = "Indo", "ok", dist
		return
	end
	local tries = S.tries[coin] or 0
	local gap = math.max(0.6, 4.5 - 0.45 * tries)
	local dest = Vector3.new(hide.X, math.max(coin.Position.Y - gap, hide.Y), hide.Z)
	local dist = moveTo(root, bv, dest, dt, CFG.speedUnder)
	if now - M.touchAt >= 1 / 30 then
		M.touchAt = now
		touch(char, coin)
	end
	if dist < 0.3 then
		M.dwell = M.dwell or now
		if now - M.dwell >= 0.1 then
			S.tries[coin] = tries + 1
			if S.tries[coin] >= 4 then skipCoin(coin) else S.pendingUntil[coin] = now + 0.9 end
			M.coin, M.dwell, M.phase = nil, nil, "go"
			S.lastCoinAt = now
		end
	elseif now - M.riseAt > 1.4 then
		skipCoin(coin)
		M.coin, M.phase = nil, "go"
	end
	S.status, S.statusKind, S.dist = "Coletando", "ok", dist
end

----------------------------------------------------------------------
-- Kill All (murderer, saco cheio)
----------------------------------------------------------------------
local function killAll()
	local char, _, root = getChar()
	if not root then return end
	local knife = char:FindFirstChild("Knife")
	if not knife then
		local bp = Player:FindFirstChildOfClass("Backpack")
		knife = bp and bp:FindFirstChild("Knife")
		if knife and knife:IsA("Tool") then knife.Parent = char end
	end
	if not knife or type(firetouchinterest) ~= "function" then return end
	local handle = knife:FindFirstChild("Handle") or knife:FindFirstChildWhichIsA("BasePart")
	if not handle then return end
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= Player and p.Character then
			local th = p.Character:FindFirstChildOfClass("Humanoid")
			if th and th.Health > 0 then
				for _, name in ipairs({ "HumanoidRootPart", "UpperTorso", "Torso", "LowerTorso", "Head" }) do
					local part = p.Character:FindFirstChild(name)
					if part then
						pcall(function()
							firetouchinterest(handle, part, 0)
							firetouchinterest(handle, part, 1)
						end)
					end
				end
				pcall(function() knife:Activate() end)
			end
		end
	end
end

----------------------------------------------------------------------
-- Saco cheio
----------------------------------------------------------------------
local function isFull()
	if S.forcedFull then return true end
	local any, all = false, true
	for _, f in pairs(S.full) do
		any = true
		if not f then all = false end
	end
	return any and all
end

local function checkBag(now)
	if now - S.bagAt < 1 then return S.bagFull end
	S.bagAt = now
	S.bagFull = false
	local gui = Player:FindFirstChild("PlayerGui")
	local main = gui and gui:FindFirstChild("MainGUI")
	local g = main and main:FindFirstChild("Game")
	local bag = g and g:FindFirstChild("CoinBags")
	if bag and bag.Visible then
		for _, item in ipairs(bag:GetDescendants()) do
			if item:IsA("GuiObject") and item.Visible and string.lower(item.Name):find("full", 1, true) then
				S.bagFull = true
				break
			end
		end
	end
	return S.bagFull
end

local function doRespawn()
	local c = Player.Character
	if not c then return end
	local h = c:FindFirstChildOfClass("Humanoid")
	if h and h.Health > 0 then h.Health = 0 end
	pcall(function() c:BreakJoints() end)
end

----------------------------------------------------------------------
-- Reset
----------------------------------------------------------------------
local function resetAll(hum)
	tpReset()
	resetMove()
	local char = Player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local bv = root and root:FindFirstChild("PulseFarmBV")
	if bv then bv:Destroy() end
	if hum and hum.PlatformStand then hum.PlatformStand = false end
	WD.coin = nil
end

local function roundReset(keepCollected)
	if not keepCollected then S.collectedCount = {} end
	S.full = {}
	S.forcedFull = false
	S.inFull = false
	S.skipUntil, S.pendingUntil, S.tries, S.hideCache = weakTable(), weakTable(), weakTable(), weakTable()
	M.firstJump = true
	tpReset()
	resetMove()
	WD.coin = nil
end

----------------------------------------------------------------------
-- Pegar arma automaticamente (so inocente, sem arma, arma no chao)
-- A arma no chao e a part chamada "GunDrop" (mesmo nome que o motor do amigo usa).
----------------------------------------------------------------------
local gunDropCache, gunDropAt = nil, 0
local function findGunDrop(now)
	if now - gunDropAt < 0.3 then
		if gunDropCache and gunDropCache.Parent and gunDropCache:IsDescendantOf(Workspace) then return gunDropCache end
		gunDropCache = nil
	end
	gunDropAt = now
	for _, part in ipairs(Workspace:GetDescendants()) do
		if part.Name == "GunDrop" and part:IsA("BasePart") then
			gunDropCache = part
			return part
		end
	end
	return nil
end

----------------------------------------------------------------------
-- PONTO DE TIRO (copia do amigo: FarmMotion.canShootAt / findShootSpot, linhas 23589-23633)
-- Teleporta pro ponto onde o tiro no murder sai sem ser visto, e atira. Sem ir ate o murder.
----------------------------------------------------------------------
local FarmMotion = {}
function FarmMotion.canShootAt(context, position, root)
	local environment, workspace = context.environment, context.workspace
	local character = root.Parent
	local head = character and character:FindFirstChild("Head")
	if not head then return true end
	local attachment = root:FindFirstChild("GunRaycastAttachment")
	local ray = environment.RaycastParams.new()
	ray.FilterType, ray.FilterDescendantsInstances = environment.Enum.RaycastFilterType.Exclude, {character}
	if not attachment then
		local overlap = environment.OverlapParams.new()
		overlap.FilterType, overlap.FilterDescendantsInstances = environment.Enum.RaycastFilterType.Exclude, {character}
		return #workspace:GetPartBoundsInBox(environment.CFrame.new(position + environment.Vector3.new(0, 1, 0)),
			environment.Vector3.new(5, 4.5, 5), overlap) == 0
	end
	local vector, frame = environment.Vector3, environment.CFrame
	local headLocal, muzzle = root.CFrame:PointToObjectSpace(head.Position), attachment.CFrame
	local offsets = {vector.zero, vector.new(0.2, 0, 0), vector.new(-0.2, 0, 0), vector.new(0, 0.2, 0), vector.new(0, -0.2, 0)}
	local function clear(pose)
		local endpoint = (pose * muzzle).Position
		for _, offset in offsets do
			local origin = pose * (headLocal + offset)
			local direction = endpoint - origin
			if direction.Magnitude > 0.001 and workspace:Raycast(origin, direction * ((direction.Magnitude + 0.6) / direction.Magnitude), ray) then return false end
		end
		return true
	end
	for index = 0, 7 do
		local pose = frame.new(position) * frame.Angles(0, index * math.pi / 4, 0)
		if clear(pose) and clear(pose * frame.Angles(0, math.rad(25), 0)) and clear(pose * frame.Angles(0, -math.rad(25), 0)) then return true end
	end
	return false
end

function FarmMotion.findShootSpot(context, root, position, startDepth)
	local vector = context.environment.Vector3
	local minimum = context.workspace.FallenPartsDestroyHeight + 25
	local depth = startDepth or 0
	for offset = depth, depth + 48, 2 do
		local candidate = position - vector.new(0, offset, 0)
		if candidate.Y < minimum then break end
		if FarmMotion.canShootAt(context, candidate, root) then return candidate, offset end
	end
	return position - vector.new(0, depth, 0), depth
end


local shootCtx = {environment = getfenv(), workspace = Workspace}
local shootState = {spot = nil, spotD = nil, spotT = 0, at = 0}
local function nearestAlivePlayer(root)
	local best, bestD
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= Player and p.Character then
			local h = p.Character:FindFirstChildOfClass("Humanoid")
			local r = p.Character:FindFirstChild("HumanoidRootPart")
			if h and h.Health > 0 and r and r.Position.Y > Workspace.FallenPartsDestroyHeight + 30 then
				local d = (r.Position - root.Position).Magnitude
				if not bestD or d < bestD then best, bestD = p.Character, d end
			end
		end
	end
	return best
end

local function shootSpotFor(root, now)
	local spot = shootState.spot
	if not spot or Vector3.new(spot.X - root.Position.X, 0, spot.Z - root.Position.Z).Magnitude > 10 then
		local base = hideFromRoot(root)
		shootState.spot, shootState.spotD = FarmMotion.findShootSpot(shootCtx, root, base, 0)
		shootState.spotT = now
	end
	return shootState.spot
end

local function shootMurderFromSpot(char, root, bv, now)
	local hum = char:FindFirstChildOfClass("Humanoid")
	if not char:FindFirstChild("Gun") then
		local bp = Player:FindFirstChildOfClass("Backpack")
		local gun = bp and bp:FindFirstChild("Gun")
		if gun and hum then pcall(function() hum:EquipTool(gun) end) end
		return false
	end
	local spot = shootSpotFor(root, now)
	if not spot then return false end
	root.CFrame = CFrame.new(spot)
	root.AssemblyLinearVelocity = Vector3.zero
	bv.Velocity = Vector3.zero
	-- se o motor de tiro nao ligou, nao fica parado na posicao
	if type(genv.__pulseShotMurder) ~= "function" then
		if not shootState.warned then
			shootState.warned = true
			print("[MM2Farm] motor de tiro (__pulseShotMurder) NAO existe: o SheriffRuntime nao iniciou")
		end
		S.status, S.statusKind, S.dist = "Motor de tiro desligado (ver console)", "wait", nil
		return false
	end
	-- cooldown depois de falhas seguidas: libera o personagem por 4s
	if shootState.blockUntil and now < shootState.blockUntil then return false end
	shootState.blockUntil = nil
	if now - shootState.at >= 0.2 then
		shootState.at = now
		-- o __pulseShotMurder devolve false: ele nao acha o murder pelo RoleData. usa o murder que o farm ja achou (S.murdererChar)
		local aim = sheriffCtxRef and sheriffCtxRef.aim
		local target = S.murdererChar
		local ok, res
		if target and aim and type(aim.fireFor) == "function" then
			ok, res = pcall(aim.fireFor, target, true, false)
		else
			ok, res = pcall(genv.__pulseShotMurder)
		end
		if not ok or res ~= true then
			shootState.fails = (shootState.fails or 0) + 1
			print("[MM2Farm] tiro nao saiu (" .. tostring(shootState.fails) .. "): " .. (ok and tostring(res) or tostring(res)))
			if shootState.fails >= 3 then
				-- o motor recusa o tiro: para de tentar por 20s (antes ficava indo e voltando pro mesmo ponto)
				shootState.fails, shootState.blockUntil = 0, now + 20
				S.status, S.statusKind = "Motor nao atirou, pausando tiro", "wait"
				print("[MM2Farm] tiro bloqueado por 20s: motor de mira recusando o disparo")
				return false
			end
		else
			shootState.fails = 0
		end
	end
	S.status, S.statusKind, S.dist = "Atirando no murder", "ok", nil
	return true
end

-- existe moeda valida (nao pendente) pra pegar agora?
local function anyCoinAvailable()
	for _, c in ipairs(containers()) do
		if c:IsDescendantOf(Workspace) then
			for _, coin in ipairs(c:GetChildren()) do
				if validCoin(coin) and not isPending(coin) then return true end
			end
		end
	end
	return false
end

local function pickupGun(char, root, bv, dt, now)
	if OPT.pickGun ~= true then return false end
	if char:FindFirstChild("Gun") then return false end
	local bp = Player:FindFirstChildOfClass("Backpack")
	if bp and bp:FindFirstChild("Gun") then return false end
	local role = S.role
	if role and role.Role ~= "Innocent" then return false end
	local drop = findGunDrop(now)
	if not drop then return false end
	local dist = (drop.Position - root.Position).Magnitude
	root.CFrame = CFrame.new(drop.Position + Vector3.new(0, 1, 0))
	root.AssemblyLinearVelocity = Vector3.zero
	bv.Velocity = Vector3.zero
	touch(char, drop)
	S.status, S.statusKind, S.dist = "Pegando arma", "ok", dist
	return true
end

----------------------------------------------------------------------
-- Passo principal do farm
----------------------------------------------------------------------
local sheriffCtxRef = nil

local function step(dt)
	if sheriffCtxRef and sheriffCtxRef.configuration and sheriffCtxRef.configuration.sheriff then
		local sc = sheriffCtxRef.configuration.sheriff
		sc.autoShoot = OPT.sheriffAutoShoot == true
		sc.autoGun = OPT.sheriffAutoGun == true
		sc.silentAim = OPT.sheriffSilent == true
		sc.fov.on = OPT.sheriffFov == true
	end
	local now = os.clock()
	local char, hum, root = getChar()

	if not S.round and inMatch(now) then
		for _, c in ipairs(containers()) do
			if #c:GetChildren() > 0 then
				S.round = true
				roundReset(true)
				break
			end
		end
	end

	local inGame = inMatch(now)
	if not inGame then
		S.round = false
		if TP.coin or M.coin then tpReset(); resetMove(); WD.coin = nil end
	end
	-- entrou no meio da rodada: so comeca depois do proximo RoundStart/CoinsStarted
	if OPT.sheriff and S.sheriffError and not S.sheriffShown then
		S.sheriffShown = true
		print("[MM2Farm v8] xerife erro: " .. S.sheriffError)
	end
	S.active = S.enabled and inGame and S.roundSeen and S.round and root ~= nil
	if not S.active then
		if M.phase ~= "idle" or TP.coin or TP.ct then resetAll(hum) end
		S.status, S.statusKind, S.dist = not S.enabled and "Pausado" or (not inGame and (playerDead() and "Morto, aguardando" or "Fora da partida") or "Aguardando rodada"), "wait", nil
		return
	end

	local bv = mover(root, hum)
	local m = murdererPos(now)
	local role = myRole(now)
	local full = isFull() or checkBag(now)

	-- PRIORIDADE: 1) encher o saco de moeda  2) pegar a arma  3) matar murder / todo mundo
	if not full and not anyCoinAvailable() then
		if false then return end
		if OPT.shootOnFull and m and shootMurderFromSpot(char, root, bv, now) then return end
		if OPT.killAura and role.Role == "Murderer" and now - S.killT >= 0.15 then
			S.killT = now
			killAll()
			S.status, S.statusKind, S.dist = "Matando murder", "ok", nil
			return
		end
	end

	if full then
		S.inFull = true
		tpReset()
		resetMove()
		WD.coin = nil

		-- saco cheio: prioridade 2 (arma) antes de matar
		if false then return end
		-- saco cheio + tenho arma + tem murder: atira do ponto de tiro (prioridade 3)
		if OPT.shootOnFull and m and shootMurderFromSpot(char, root, bv, now) then return end

		if OPT.killAura and role.Role == "Murderer" and now - S.killT >= 0.15 then
			S.killT = now
			killAll()
		end

		if OPT.respawnOnFull and not S.respawnPending and now - S.lastRespawn > 3 then
			S.respawnPending = true
			S.lastRespawn = now
			S.forcedFull = true
			task.delay(0.4, function()
				S.respawnPending = false
				doRespawn()
			end)
		end

		local h = home(now)
		if CFG.mode == "TP" and h then
			root.CFrame = h
			root.AssemblyLinearVelocity = Vector3.zero
			bv.Velocity = Vector3.zero
		else
			if not M.hold or (M.hold - root.Position).Magnitude > 60 then
				M.hold = hideFromRoot(root)
			end
			moveTo(root, bv, M.hold, dt, CFG.speedUnder)
		end
		S.status, S.statusKind, S.dist = "Cheio, aguardando", "ok", nil
		return
	end
	S.inFull = false
	M.hold = nil

	local tgt = (CFG.mode == "TP" and TP.coin) or M.coin
	if tgt ~= WD.coin then
		WD.coin, WD.since = tgt, now
		WD.pos, WD.posAt = root.Position, now
	end
	if tgt then
		local travel = 0
		if CFG.mode == "TP" and tgt:IsA("BasePart") then
			travel = (tgt.Position - root.Position).Magnitude / CFG.speedTp
		end
		local function dropTarget()
			if CFG.mode == "TP" then
				TP.coin, TP.touching = nil, false
				tpRestore()
			end
			M.coin, M.phase, M.dwell = nil, "go", nil
		end
		if now - WD.since > CFG.targetMaxSeconds + travel then
			skipCoin(tgt, CFG.ghostSkipSeconds)
			dropTarget()
			WD.coin = nil
			S.status, S.statusKind = "Moeda sem hitbox, pulando", "wait"
			return
		elseif now - WD.posAt > CFG.stuckWindow then
			if CFG.mode ~= "TP" and (root.Position - WD.pos).Magnitude < CFG.stuckRadius then
				skipCoin(tgt, CFG.ghostSkipSeconds)
				dropTarget()
				WD.coin = nil
				S.status, S.statusKind = "Travado, trocando moeda", "wait"
				return
			end
			WD.pos, WD.posAt = root.Position, now
		end
	else
		WD.coin = nil
	end

	if CFG.mode == "Under Map" then
		tickUnder(char, root, bv, dt, now, m)
	elseif CFG.mode == "Fast" then
		tickFast(char, root, bv, dt, now, m)
	else
		tickTP(char, root, bv, now, m)
	end
end

----------------------------------------------------------------------
-- Bloqueador de kick (so kick chamado pelo cliente/script).
-- Kick vindo do servidor (anti-cheat, server cheio, etc.) NAO da pra bloquear daqui:
-- nesse caso o auto rejoin ja cuida.
----------------------------------------------------------------------
local kicksBlocked = 0
local function installAntiKick()
	if not OPT.antiKick or type(hookfunction) ~= "function" then return false end
	local ok, err = pcall(function()
		local original
		local wrapper = function(self, ...)
			if self == Player then
				kicksBlocked += 1
				print("[MM2Farm] kick do cliente bloqueado (" .. kicksBlocked .. ")")
				return
			end
			return original(self, ...)
		end
		if type(newcclosure) == "function" then wrapper = newcclosure(wrapper) end
		original = hookfunction(Player.Kick, wrapper)
	end)
	if not ok then warn("[MM2Farm] antikick nao instalou: " .. tostring(err)) end
	return ok
end
installAntiKick()

----------------------------------------------------------------------
-- Eventos do jogo
----------------------------------------------------------------------
task.spawn(function()
	local remotes = ReplicatedStorage:WaitForChild("Remotes", 20)
	local gameplay = remotes and remotes:WaitForChild("Gameplay", 20)
	if not gameplay or not alive() then return end
	local function on(name, fn)
		local r = gameplay:FindFirstChild(name)
		if r and r:IsA("RemoteEvent") then table.insert(S.connections, r.OnClientEvent:Connect(fn)) end
	end
	on("RoundStart", function()
		S.round, S.sawRound = true, true
		S.roundSeen = true
		roundReset(false)
	end)
	on("CoinsStarted", function()
		S.round, S.sawRound = true, true
		S.roundSeen = true
		roundReset(true)
	end)
	on("RoundEndFade", function()
		S.round, S.sawRound = false, false
		S.roundSeen = false
		roundReset(false)
	end)
	on("CoinCollected", function(kind, count, maximum)
		TP.evAt = os.clock()
		S.lastCoinAt = os.clock()
		if type(kind) ~= "string" then kind = "Coin" end
		if type(count) == "number" and type(maximum) == "number" then
			S.full[kind] = count >= maximum
		end
		local prev = S.collectedCount[kind] or 0
		local added = 1
		if type(count) == "number" then
			added = count >= prev and (count - prev) or count
			S.collectedCount[kind] = count
		end
		if added > 0 then
			S.session += added
			S.total += added
			if matchKind(kind, SNOW_PATTERNS) then S.snowSession += added end
			if matchKind(kind, GINGER_PATTERNS) then S.gingerSession += added end
		end
	end)
end)

table.insert(S.connections, RunService.Heartbeat:Connect(function(dt)
	if not alive() then return end
	local ok, err = pcall(step, dt)
	if not ok then
		S.err = tostring(err)
		S.status, S.statusKind = "Erro (ver console)", "wait"
	end
end))

table.insert(S.connections, RunService.Stepped:Connect(function()
	if not alive() or not S.active then return end
	local char = Player.Character
	if not char then return end
	for _, part in ipairs(char:GetDescendants()) do
		if part:IsA("BasePart") and part.CanCollide then part.CanCollide = false end
	end
end))

table.insert(S.connections, Player.CharacterAdded:Connect(function()
	resetAll(nil)
	M.firstJump = true
	S.forcedFull = false
	S.inFull = false
	S.full = {}
	S.respawnPending = false
	WD.coin = nil
end))

----------------------------------------------------------------------
-- Server hop (usa REJOIN.leaving, que ja esta declarado no topo)
----------------------------------------------------------------------
task.spawn(function()
	local remaining = CFG.hopInterval
	while alive() do
		task.wait(1)
		if not OPT.serverHop then
			remaining = CFG.hopInterval
			S.hopRemaining = remaining
			continue
		end
		local collecting = S.statusKind == "ok" and (os.clock() - S.lastCoinAt) < 5
		if not collecting or not S.active then
			remaining -= 1
		end
		if remaining <= 0 then
			if collecting then
				remaining = 3
			else
				remaining = CFG.hopInterval
				REJOIN.leaving = true
				pcall(function() TeleportService:Teleport(game.PlaceId, Player) end)
			end
		end
		S.hopRemaining = math.max(0, remaining)
	end
end)

----------------------------------------------------------------------
-- Auto rejoin
----------------------------------------------------------------------
-- Rejoin igual ao do script do amigo: escolhe outro server com vaga (ordem crescente de players),
-- se nao achar, entra num server qualquer. Dispara em qualquer erro/kick.
local rejoinBusy = false
local function onKicked(message)
	if not OPT.autoRejoin or rejoinBusy or REJOIN.leaving or not alive() then return end
	rejoinBusy = true
	print("[MM2Farm] rejoin: " .. tostring(message or "(sem texto)"))
	task.spawn(function()
		local chosen = nil
		local url = string.format("https://games.roblox.com/v1/games/%s/servers/Public?sortOrder=Asc&limit=100", tostring(game.PlaceId))
		local ok, body = pcall(function() return game:HttpGet(url) end)
		if ok and type(body) == "string" then
			local okJ, data = pcall(function() return game:GetService("HttpService"):JSONDecode(body) end)
			if okJ and type(data) == "table" and type(data.data) == "table" then
				local list = {}
				for _, sv in ipairs(data.data) do
					if sv.id and sv.id ~= game.JobId and (sv.playing or 0) < (sv.maxPlayers or 99) then
						table.insert(list, sv.id)
					end
				end
				if #list > 0 then chosen = list[math.random(1, #list)] end
			end
		end
		if chosen then
			pcall(function() TeleportService:TeleportToPlaceInstance(game.PlaceId, chosen, Player) end)
		else
			pcall(function() TeleportService:Teleport(game.PlaceId, Player) end)
		end
		task.wait(15)
		rejoinBusy = false
	end)
end

table.insert(S.connections, GuiService.ErrorMessageChanged:Connect(function(message)
	if type(message) == "string" and message ~= "" then onKicked(message) end
end))

task.spawn(function()
	local promptGui = CoreGui:WaitForChild("RobloxPromptGui", 20)
	local overlay = promptGui and promptGui:WaitForChild("promptOverlay", 20)
	if not overlay or not alive() then return end
	table.insert(S.connections, overlay.ChildAdded:Connect(function(prompt)
		if prompt.Name ~= "ErrorPrompt" then return end
		task.wait(0.5)
		local msg = ""
		pcall(function() msg = GuiService:GetErrorMessage() end)
		if msg == "" then
			pcall(function()
				for _, label in ipairs(prompt:GetDescendants()) do
					if label:IsA("TextLabel") and #label.Text > #msg then msg = label.Text end
				end
			end)
		end
		onKicked(msg ~= "" and msg or "disconnected")
	end))
end)

----------------------------------------------------------------------
-- UI (v8 premium, compacta, com abas FARM / XERIFE)
----------------------------------------------------------------------
pcall(function()
	local old = CoreGui:FindFirstChild("MM2FarmV8")
	if old then old:Destroy() end
end)

local THEME = {
	panel = Color3.fromRGB(11, 10, 17),
	panelTop = Color3.fromRGB(24, 18, 38),
	card = Color3.fromRGB(19, 18, 28),
	cardHover = Color3.fromRGB(30, 27, 44),
	stroke = Color3.fromRGB(52, 46, 76),
	accent = Color3.fromRGB(170, 130, 255),
	accent2 = Color3.fromRGB(255, 120, 200),
	text = Color3.fromRGB(242, 240, 252),
	sub = Color3.fromRGB(140, 136, 170),
	ok = Color3.fromRGB(70, 235, 170),
	warn = Color3.fromRGB(255, 185, 70),
	gold = Color3.fromRGB(255, 218, 120),
	blue = Color3.fromRGB(140, 180, 255),
	off = Color3.fromRGB(56, 52, 76),
}

local function corner(obj, r)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r)
	c.Parent = obj
	return c
end

local function new(class, props, parent)
	local o = Instance.new(class)
	for k, v in pairs(props) do o[k] = v end
	if parent then o.Parent = parent end
	return o
end

local function tween(obj, time, props, style, dir)
	local t = TweenService:Create(obj, TweenInfo.new(time, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out), props)
	t:Play()
	return t
end

local gui = new("ScreenGui", { Name = "MM2FarmV8", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 50 }, CoreGui)
gui.Enabled = false -- UI antiga desligada, agora usa a NightZ

local W, H_FULL, H_MIN = 258, 364, 42
local frame = new("Frame", {
	Size = UDim2.new(0, W, 0, H_FULL),
	Position = UDim2.new(0, 20, 0, 60),
	BackgroundColor3 = THEME.panel,
	BorderSizePixel = 0,
	Active = true,
	ClipsDescendants = true,
}, gui)
corner(frame, 16)
local frameScale = new("UIScale", { Scale = 0.9 }, frame)
tween(frameScale, 0.4, { Scale = 1 }, Enum.EasingStyle.Back)

local edge = new("UIStroke", { Color = THEME.accent, Thickness = 1.2, Transparency = 0.25 }, frame)
local edgeGrad = new("UIGradient", {
	Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, THEME.accent),
		ColorSequenceKeypoint.new(0.5, THEME.accent2),
		ColorSequenceKeypoint.new(1, THEME.accent),
	}),
}, edge)
task.spawn(function()
	while alive() and gui.Parent do
		edgeGrad.Rotation = (edgeGrad.Rotation + 2) % 360
		task.wait(0.03)
	end
end)

-- brilho no topo
local glow = new("Frame", {
	Size = UDim2.new(1, 0, 0, 90),
	BackgroundColor3 = THEME.panelTop,
	BorderSizePixel = 0,
	ZIndex = 0,
}, frame)
new("UIGradient", { Color = ColorSequence.new(THEME.panelTop, THEME.panel), Rotation = 90 }, glow)

-- cabecalho
local header = new("Frame", {
	Size = UDim2.new(1, 0, 0, H_MIN),
	BackgroundTransparency = 1,
	Active = true,
}, frame)

local logo = new("Frame", {
	Size = UDim2.new(0, 24, 0, 24),
	Position = UDim2.new(0, 10, 0.5, -12),
	BackgroundColor3 = THEME.accent,
	BorderSizePixel = 0,
}, header)
corner(logo, 8)
new("UIGradient", { Color = ColorSequence.new(THEME.accent, THEME.accent2), Rotation = 135 }, logo)
new("TextLabel", {
	Size = UDim2.new(1, 0, 1, 0),
	BackgroundTransparency = 1,
	Text = "◆",
	Font = Enum.Font.GothamBlack,
	TextSize = 12,
	TextColor3 = Color3.fromRGB(20, 14, 32),
}, logo)

new("TextLabel", {
	Size = UDim2.new(1, -120, 0, 16),
	Position = UDim2.new(0, 42, 0, 7),
	BackgroundTransparency = 1,
	Text = "MM2 Farm",
	Font = Enum.Font.GothamBlack,
	TextSize = 13,
	TextColor3 = THEME.text,
	TextXAlignment = Enum.TextXAlignment.Left,
}, header)
local subTitle = new("TextLabel", {
	Size = UDim2.new(1, -120, 0, 12),
	Position = UDim2.new(0, 42, 0, 23),
	BackgroundTransparency = 1,
	Text = "v8 · kicks bloqueados: 0",
	Font = Enum.Font.Gotham,
	TextSize = 9,
	TextColor3 = THEME.sub,
	TextXAlignment = Enum.TextXAlignment.Left,
}, header)

local function headerBtn(x, text)
	local b = new("TextButton", {
		Size = UDim2.new(0, 24, 0, 24),
		Position = UDim2.new(1, x, 0.5, -12),
		BackgroundColor3 = Color3.fromRGB(34, 30, 50),
		BorderSizePixel = 0,
		Text = text,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = Color3.fromRGB(205, 200, 230),
		AutoButtonColor = false,
	}, header)
	corner(b, 7)
	b.MouseEnter:Connect(function() tween(b, 0.15, { BackgroundColor3 = Color3.fromRGB(52, 46, 78) }) end)
	b.MouseLeave:Connect(function() tween(b, 0.15, { BackgroundColor3 = Color3.fromRGB(34, 30, 50) }) end)
	return b
end
local closeBtn = headerBtn(-32, "✕")
local minBtn = headerBtn(-60, "–")

local body = new("Frame", {
	Size = UDim2.new(1, 0, 1, -H_MIN),
	Position = UDim2.new(0, 0, 0, H_MIN),
	BackgroundTransparency = 1,
}, frame)

-- chip de status
local chip = new("Frame", {
	Size = UDim2.new(1, -20, 0, 30),
	Position = UDim2.new(0, 10, 0, 0),
	BackgroundColor3 = THEME.card,
	BorderSizePixel = 0,
}, body)
corner(chip, 10)
new("UIStroke", { Color = THEME.stroke, Thickness = 1 }, chip)
local chipDot = new("Frame", {
	Size = UDim2.new(0, 7, 0, 7),
	Position = UDim2.new(0, 12, 0.5, -3),
	BackgroundColor3 = THEME.ok,
	BorderSizePixel = 0,
}, chip)
corner(chipDot, 4)
local lblStatus = new("TextLabel", {
	Size = UDim2.new(0.62, -28, 1, 0),
	Position = UDim2.new(0, 26, 0, 0),
	BackgroundTransparency = 1,
	Text = "Aguardando",
	Font = Enum.Font.GothamBold,
	TextSize = 10,
	TextColor3 = THEME.text,
	TextXAlignment = Enum.TextXAlignment.Left,
}, chip)
local lblDist = new("TextLabel", {
	Size = UDim2.new(0.38, -10, 1, 0),
	Position = UDim2.new(0.62, 0, 0, 0),
	BackgroundTransparency = 1,
	Text = "",
	Font = Enum.Font.Gotham,
	TextSize = 9,
	TextColor3 = THEME.sub,
	TextXAlignment = Enum.TextXAlignment.Right,
}, chip)

-- tiles 2x2
local function statTile(col, row, label, color)
	local tile = new("Frame", {
		Size = UDim2.new(0.5, -15, 0, 40),
		Position = UDim2.new(col * 0.5, col == 0 and 10 or 5, 0, 38 + row * 46),
		BackgroundColor3 = THEME.card,
		BorderSizePixel = 0,
	}, body)
	corner(tile, 10)
	new("UIStroke", { Color = THEME.stroke, Thickness = 1 }, tile)
	new("TextLabel", {
		Size = UDim2.new(1, -14, 0, 11),
		Position = UDim2.new(0, 9, 0, 6),
		BackgroundTransparency = 1,
		Text = label,
		Font = Enum.Font.Gotham,
		TextSize = 8,
		TextColor3 = THEME.sub,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, tile)
	local value = new("TextLabel", {
		Size = UDim2.new(1, -14, 0, 18),
		Position = UDim2.new(0, 9, 0, 18),
		BackgroundTransparency = 1,
		Text = "0",
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = Color3.fromRGB(255, 255, 255),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, tile)
	new("UIGradient", { Color = ColorSequence.new(color, THEME.text) }, value)
	return value
end

local valSession = statTile(0, 0, "SESSÃO", THEME.gold)
local valTotal = statTile(1, 0, "TOTAL", THEME.gold)
local valEvent = statTile(0, 1, "NEVE / GENGIBRE", THEME.blue)
local valHop = statTile(1, 1, "PRÓX. HOP", THEME.blue)

-- barra de saco cheio
local barBg = new("Frame", {
	Size = UDim2.new(1, -20, 0, 4),
	Position = UDim2.new(0, 10, 0, 134),
	BackgroundColor3 = THEME.off,
	BorderSizePixel = 0,
}, body)
corner(barBg, 2)
local barFill = new("Frame", {
	Size = UDim2.new(0, 0, 1, 0),
	BackgroundColor3 = THEME.accent,
	BorderSizePixel = 0,
}, barBg)
corner(barFill, 2)
new("UIGradient", { Color = ColorSequence.new(THEME.accent, THEME.accent2) }, barFill)

-- abas
local TAB_Y = 146
local function makeTab(i, text, desc)
	local b = new("TextButton", {
		Size = UDim2.new(1 / 3, -10, 0, 26),
		Position = UDim2.new((i - 1) / 3, 5, 0, TAB_Y),
		BackgroundColor3 = THEME.card,
		BorderSizePixel = 0,
		Text = text,
		Font = Enum.Font.GothamBlack,
		TextSize = 9,
		TextColor3 = THEME.sub,
		AutoButtonColor = false,
	}, body)
	corner(b, 8)
	b:SetAttribute("desc", desc)
	return b
end
local tabFarm = makeTab(1, "FARM", "Coleta de moedas e modos de farm")
local tabSheriff = makeTab(2, "XERIFE", "Pega a arma e mata o murder")
local tabRole = makeTab(3, "ROLE", "Role farm (liga ao reexecutar)")
local tabDesc = new("TextLabel", {
	Size = UDim2.new(1, -20, 0, 12), Position = UDim2.new(0, 10, 0, TAB_Y + 28),
	BackgroundTransparency = 1, Font = Enum.Font.Gotham, TextSize = 9,
	TextColor3 = THEME.sub, TextXAlignment = Enum.TextXAlignment.Left, Text = "",
}, body)

local function pageFrame()
	return new("Frame", {
		Size = UDim2.new(1, 0, 0, 110),
		Position = UDim2.new(0, 0, 0, 190),
		BackgroundTransparency = 1,
	}, body)
end
local farmPage = pageFrame()
local sheriffPage = pageFrame()
local rolePage = pageFrame()
sheriffPage.Visible = false
rolePage.Visible = false

local function switchRow(page, col, row, label, key)
	local btn = new("TextButton", {
		Size = UDim2.new(0.5, -14, 0, 28),
		Position = UDim2.new(col * 0.5, col == 0 and 10 or 4, 0, row * 33),
		BackgroundColor3 = THEME.card,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
	}, page)
	corner(btn, 8)
	local stroke = new("UIStroke", { Color = THEME.stroke, Thickness = 1 }, btn)
	local lbl = new("TextLabel", {
		Size = UDim2.new(1, -34, 1, 0),
		Position = UDim2.new(0, 8, 0, 0),
		BackgroundTransparency = 1,
		Text = label,
		Font = Enum.Font.GothamBold,
		TextSize = 9,
		TextColor3 = THEME.text,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, btn)
	local pillBg = new("Frame", {
		Size = UDim2.new(0, 24, 0, 13),
		Position = UDim2.new(1, -30, 0.5, -6),
		BackgroundColor3 = THEME.off,
		BorderSizePixel = 0,
	}, btn)
	corner(pillBg, 7)
	local knob = new("Frame", {
		Size = UDim2.new(0, 9, 0, 9),
		Position = UDim2.new(0, 2, 0.5, -4),
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		BorderSizePixel = 0,
	}, pillBg)
	corner(knob, 5)

	local function paint(animated)
		local on = OPT[key] == true
		local t = animated and 0.2 or 0
		local bgc = on and THEME.ok or THEME.off
		local kp = on and UDim2.new(1, -11, 0.5, -4) or UDim2.new(0, 2, 0.5, -4)
		local sc = on and THEME.ok or THEME.stroke
		local tc = on and THEME.text or THEME.sub
		if t > 0 then
			tween(pillBg, t, { BackgroundColor3 = bgc })
			tween(knob, t, { Position = kp })
			tween(stroke, t, { Color = sc })
			tween(lbl, t, { TextColor3 = tc })
		else
			pillBg.BackgroundColor3, knob.Position, stroke.Color, lbl.TextColor3 = bgc, kp, sc, tc
		end
	end
	paint(false)
	btn.MouseEnter:Connect(function() tween(btn, 0.15, { BackgroundColor3 = THEME.cardHover }) end)
	btn.MouseLeave:Connect(function() tween(btn, 0.15, { BackgroundColor3 = THEME.card }) end)
	btn.Activated:Connect(function()
		OPT[key] = not OPT[key]
		paint(true)
	end)
	return btn
end

-- FARM: 5 toggles em 3 linhas
switchRow(farmPage, 0, 0, "Kill Aura", "killAura")
switchRow(farmPage, 1, 0, "Respawn cheio", "respawnOnFull")
switchRow(farmPage, 0, 1, "Evitar murder", "avoidMurder")
switchRow(farmPage, 1, 1, "Server hop", "serverHop")
switchRow(farmPage, 0, 2, "Pegar arma", "pickGun")

-- XERIFE: 3 toggles
local gunKillBtn = switchRow(sheriffPage, 0, 0, "Auto gun + kill murder", "autoGunKill")
gunKillBtn.Activated:Connect(syncGunKill)

local map = { farm = tabFarm, sheriff = tabSheriff, role = tabRole }
local function selectTab(name)
	farmPage.Visible = name == "farm"
	sheriffPage.Visible = name == "sheriff"
	rolePage.Visible = name == "role"
	for key, btn in pairs(map) do
		local on = key == name
		tween(btn, 0.15, { BackgroundColor3 = on and THEME.accent or THEME.card, TextColor3 = on and Color3.fromRGB(20, 14, 32) or THEME.sub })
	end
	tabDesc.Text = map[name]:GetAttribute("desc") or ""
end
tabFarm.Activated:Connect(function() selectTab("farm") end)
tabSheriff.Activated:Connect(function() selectTab("sheriff") end)
tabRole.Activated:Connect(function() selectTab("role") end)
selectTab("farm")

-- o botao do role farm agora fica na aba ROLE
switchRow(rolePage, 0, 0, "Role farm", "roleFarm")

-- modo + iniciar (rodape)
local modeBtn = new("TextButton", {
	Size = UDim2.new(0.5, -14, 0, 30),
	Position = UDim2.new(0, 10, 1, -38),
	BackgroundColor3 = Color3.fromRGB(30, 24, 48),
	BorderSizePixel = 0,
	Text = "",
	AutoButtonColor = false,
}, body)
corner(modeBtn, 9)
new("UIStroke", { Color = THEME.accent, Thickness = 1 }, modeBtn)
local lblMode = new("TextLabel", {
	Size = UDim2.new(1, 0, 1, 0),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBold,
	TextSize = 9,
	TextColor3 = THEME.accent,
	Text = "Modo: " .. CFG.mode,
}, modeBtn)

local startBtn = new("TextButton", {
	Size = UDim2.new(0.5, -14, 0, 30),
	Position = UDim2.new(0.5, 4, 1, -38),
	BackgroundColor3 = THEME.accent,
	BorderSizePixel = 0,
	Text = "",
	AutoButtonColor = false,
}, body)
corner(startBtn, 9)
new("UIGradient", { Color = ColorSequence.new(THEME.accent, THEME.accent2) }, startBtn)
local lblStart = new("TextLabel", {
	Size = UDim2.new(1, 0, 1, 0),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBlack,
	TextSize = 10,
	TextColor3 = Color3.fromRGB(20, 14, 32),
	Text = "PAUSAR",
}, startBtn)

for _, b in ipairs({ modeBtn, startBtn }) do
	b.MouseEnter:Connect(function() tween(b, 0.15, { BackgroundTransparency = 0.12 }) end)
	b.MouseLeave:Connect(function() tween(b, 0.15, { BackgroundTransparency = 0 }) end)
end

local function swapText(lbl, text)
	if lbl.Text == text then return end
	tween(lbl, 0.12, { TextTransparency = 1 }).Completed:Wait()
	lbl.Text = text
	tween(lbl, 0.18, { TextTransparency = 0 })
end

modeBtn.Activated:Connect(function()
	local idx = 1
	for i, name in ipairs(MODES) do if name == CFG.mode then idx = i end end
	CFG.mode = MODES[(idx % #MODES) + 1]
	swapText(lblMode, "Modo: " .. CFG.mode)
	resetAll(select(2, getChar()))
	roundReset(true)
end)

startBtn.Activated:Connect(function()
	S.enabled = not S.enabled
	if not S.enabled then resetAll(select(2, getChar())) end
end)

-- arrastar
do
	local dragging, dragStart, startPos
	header.InputBegan:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
			dragging, dragStart, startPos = true, i.Position, frame.Position
		end
	end)
	table.insert(S.connections, UserInputService.InputChanged:Connect(function(i)
		if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
			local d = i.Position - dragStart
			frame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
		end
	end))
	table.insert(S.connections, UserInputService.InputEnded:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end))
end

local minimized = false
minBtn.Activated:Connect(function()
	minimized = not minimized
	if minimized then
		body.Visible = false
		tween(frame, 0.3, { Size = UDim2.new(0, W, 0, H_MIN) }, Enum.EasingStyle.Quad)
		minBtn.Text = "+"
	else
		tween(frame, 0.3, { Size = UDim2.new(0, W, 0, H_FULL) }, Enum.EasingStyle.Quad)
		task.delay(0.15, function() body.Visible = true end)
		minBtn.Text = "–"
	end
end)

local function shutdown()
	S.enabled, S.round = false, false
	resetAll(select(2, getChar()))
	for _, c in ipairs(S.connections) do
		if c.Connected then c:Disconnect() end
	end
	genv.__MM2FarmGen += 1
	tween(frameScale, 0.2, { Scale = 0.9 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In).Completed:Wait()
	gui:Destroy()
end
closeBtn.Activated:Connect(shutdown)

-- loop da UI
local lastStatus = nil
task.spawn(function()
	while alive() and gui.Parent do
		tween(chipDot, 0.3, { BackgroundColor3 = S.statusKind == "ok" and THEME.ok or THEME.warn })
		if S.status ~= lastStatus then
			lastStatus = S.status
			swapText(lblStatus, S.status)
		end
		lblDist.Text = S.dist and string.format("%.0f studs", S.dist) or ""
		valSession.Text = tostring(S.session)
		valTotal.Text = tostring(S.total)
		valEvent.Text = ("%d / %d"):format(S.snowSession, S.gingerSession)
		local hm, hs = math.floor(S.hopRemaining / 60), S.hopRemaining % 60
		valHop.Text = ("%02d:%02d"):format(hm, hs)
		tween(barFill, 0.4, { Size = UDim2.new(S.inFull and 1 or 0, 0, 1, 0) })
		lblStart.Text = S.enabled and "PAUSAR" or "INICIAR"
		subTitle.Text = ("v8 · kicks bloqueados: %d"):format(kicksBlocked)
		task.wait(0.25)
	end
end)

----------------------------------------------------------------------
-- MOTOR DO XERIFE (o bloco abaixo e o motor copiado do script do amigo)
-- Liga/desliga por OPT.sheriff. Precisa do context (montado abaixo).
----------------------------------------------------------------------
-- FovTarget (do script do amigo, 4204-4314)
local FovTarget = {}

function FovTarget.isInside(context, character)
	local settings = context.configuration.sheriff.fov
	if not settings or not settings.on then return true end
	if tonumber(settings.size) and tonumber(settings.size) >= 1500 then return character ~= nil end

	local part = character and (character:FindFirstChild("HumanoidRootPart") or character:FindFirstChild("Head"))
	if not part then return false end

	local camera = context.workspace.CurrentCamera
	if not camera then return true end

	local ok, inside = pcall(function()
		local point, visible = camera:WorldToViewportPoint(part.Position)
		if not visible or point.Z <= 0 then return false end

		local viewport = camera.ViewportSize
		local x, y = point.X - viewport.X * 0.5, point.Y - viewport.Y * 0.5
		local radius = tonumber(settings.size) or 220
		return x * x + y * y <= radius * radius
	end)

	return ok and inside or false
end

function FovTarget.hasMurderer(context)
	local roles = context.roles()

	for _, player in ipairs(context.players:GetPlayers()) do
		if player == context.localPlayer then
			continue
		end

		local role = roles[player.Name]
		if not role or role.Role ~= "Murderer" or role.Dead == true or role.Killed == true then
			continue
		end

		local character = player.Character
		if not character then
			continue
		end

		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if not humanoid or humanoid.Health <= 0 then
			continue
		end

		if character:FindFirstChild("HumanoidRootPart") or character:FindFirstChild("Head") then
			return true
		end
	end

	return false
end

local FovController = {}
FovController.__index = FovController

function FovController.create(context)
	return setmetatable({
		context = context, environment = context.environment, state = context.state, settings = context.settings,
		renderers = context.renderers, isLocked = context.isLocked,
		lastFrame = context.environment.os.clock(), nextLockCheck = 0, locked = false,
	}, FovController)
end

function FovController.setEnabled(controller, enabled)
	controller.settings.on = not not enabled
	controller:refresh()
end

function FovController.refresh(controller)
	local state = controller.state

	if not controller.settings.on then
		if state.screen then state.screen.Enabled = false end
		return
	end

	controller.context.ensure()
	if state.screen then state.screen.Enabled = true end
	if controller.context.redraw then controller.context.redraw() end
end

function FovController.step(controller)
	local environment = controller.environment
	local settings = controller.settings
	local state = controller.state
	local now = environment.os.clock()
	local delta = environment.math.clamp(now - controller.lastFrame, 0, 0.1)
	controller.lastFrame = now

	if not settings.on or not state.screen or not state.renderer or not state.renderer.holder.Parent then
		return
	end

	if now >= controller.nextLockCheck then
		controller.nextLockCheck = now + 0.1
		local ok, locked = environment.pcall(controller.isLocked)
		controller.locked = ok and locked or false
	end

	local color = environment.Color3.fromRGB(settings.r, settings.g, settings.b)
	local lockColor = environment.Color3.fromRGB(settings.lr, settings.lg, settings.lb)
	local opacity = 1 - environment.math.clamp((environment.tonumber(settings.tr) or 20) / 100, 0, 1)
	controller.renderers.render(state.renderer, environment.tonumber(settings.size) or 220, color, lockColor,
		controller.locked, settings.fill == true, settings.fa, settings.style, settings.anim ~= false, delta, opacity)
end


do -- motor do xerife (script do amigo, copiado sem alteracao)
-- RoleData / RoleCache (4097-4202)
local RoleData = {}

function RoleData.infer(player)
	local character = player.Character
	if not character then return end

	for _, tool in ipairs(character:GetChildren()) do
		if not tool:IsA("Tool") then
			continue
		end

		local name = string.lower(tool.Name)
		if string.find(name, "knife", 1, true) then return "Murderer" end
		if string.find(name, "gun", 1, true) then return "Sheriff" end
	end
end

function RoleData.source(context)
	local state = context.state
	if state.source then return state.source end

	local storage = context.storage
	local function fromFolder(folder)
		return RoleData._load(context.environment, folder and folder:FindFirstChild("CurrentRoundClient"))
	end

	state.source = fromFolder(storage:FindFirstChild("Modules"))
		or RoleData._load(context.environment, storage:FindFirstChild("CurrentRoundClient"))
		or fromFolder(storage:FindFirstChild("Client"))

	if state.source then return state.source end

	local modules = storage:FindFirstChild("Modules")
	local client = modules and modules:FindFirstChild("Client")
	state.source = fromFolder(client)

	return state.source
end

function RoleData.refresh(context)
	local state = context.state
	local source = RoleData.source(context)

	if source then
		local ok, roles = context.environment.pcall(function() return source.GetLatestPlayerData() end)
		if ok and type(roles) == "table" then state.roles = roles end
		return
	end

	local roles = {}
	for _, player in ipairs(context.players:GetPlayers()) do
		local role = RoleData.infer(player)
		if not role then
			continue
		end

		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local dead = humanoid and humanoid.Health <= 0 or false
		roles[player.Name] = {Role = role, Dead = dead, Killed = false}
	end

	state.roles = roles
end

function RoleData._load(environment, module)
	if not module or not module:IsA("ModuleScript") then return end

	local ok, source = environment.pcall(environment.require, module)
	if not ok or type(source) ~= "table" or type(source.GetLatestPlayerData) ~= "function" then return end

	return source
end

local RoleCache = {}

function RoleCache.create(context)
	local environment = context.environment
	local state = context.state
	state.refreshing = false
	state.lastRefresh = 0

	return function()
		if not state.refreshing and environment.os.clock() - state.lastRefresh >= 0.25 then
			state.refreshing = true
			environment.task.spawn(function()
				environment.pcall(context.refresh)
				state.lastRefresh = environment.os.clock()
				state.refreshing = false
			end)
		end

		return state.roles
	end
end

function RoleData.create(context)
	local state = {roles = {}}
	local data = {environment = context.environment, storage = context.storage, players = context.players, state = state}
	local getRoles = RoleCache.create({
		environment = context.environment, state = state,
		refresh = function() RoleData.refresh(data) end,
	})

	return getRoles, state
end
-- GunFeature: installEsp + installAuto (7448-7720)
local GunFeature = {}

function GunFeature.installEsp(context)
	local environment = context.environment
	local workspace, player = context.workspace, context.player
	local drops = setmetatable({}, {__mode = "k"})
	local watching, checkedAt, current, adornee = false, 0, nil, nil
	local billboard, highlight, onDrop

	local function remember(part)
		if part.Name == "GunDrop" and part:IsA("BasePart") then
			drops[part] = true
			if onDrop then environment.task.spawn(onDrop, part) end
		end
	end
	local function findDrop()
		if not watching then
			watching = true
			context.connect(workspace.DescendantAdded, remember)
			for _, part in ipairs(workspace:GetDescendants()) do remember(part) end
		end
		for part in pairs(drops) do
			if part.Parent and part.Name == "GunDrop" and part:IsDescendantOf(workspace) then return part end
			drops[part] = nil
		end
		return nil
	end
	local function refresh()
		local now = environment.os.clock()
		if now - checkedAt < 0.1 then return end
		checkedAt, current, adornee = now, nil, nil
		local drop = findDrop()
		if drop then
			current, adornee = drop, drop
			return
		end
		for _, object in ipairs(workspace:GetChildren()) do
			if object:IsA("Tool") and (object.Name == "Gun" or object:FindFirstChild("Shoot"))
				and not context.players:GetPlayerFromCharacter(object.Parent) then
				local part = object:FindFirstChild("Handle") or object:FindFirstChildWhichIsA("BasePart")
				if part then
					current, adornee = object, part
					return
				end
			end
		end
	end
	local function clear()
		if billboard then
			pcall(function() billboard:Destroy() end)
			billboard = nil
		end
		if highlight then
			pcall(function() highlight:Destroy() end)
			highlight = nil
		end
	end
	context.connect(context.runService.RenderStepped, function()
		if not context.configuration.sheriff.gunEsp then
			clear()
			return
		end
		refresh()
		if not current or not adornee or not adornee.Parent then
			clear()
			return
		end
		local color = environment.Color3.fromRGB(255, 210, 60)
		if not billboard or not billboard.Parent then
			billboard = environment.Instance.new("BillboardGui")
			billboard.Name, billboard.Size = "PulseGunESP", environment.UDim2.fromOffset(120, 28)
			billboard.StudsOffsetWorldSpace = environment.Vector3.new(0, 2, 0)
			billboard.AlwaysOnTop = true
			local label = environment.Instance.new("TextLabel")
			label.BackgroundTransparency, label.Size = 1, environment.UDim2.fromScale(1, 1)
			label.Font, label.TextSize, label.Text = environment.Enum.Font.GothamBold, 14, "GUN"
			label.TextColor3, label.TextStrokeTransparency, label.Parent = color, 0.4, billboard
			pcall(function() billboard.Parent = context.coreGui end)
			if billboard.Parent ~= context.coreGui then billboard.Parent = player:FindFirstChildOfClass("PlayerGui") end
			pcall(function() environment.getgenv().__pulseBBMirror.add(billboard) end)
		end
		billboard.Adornee = adornee
		if not highlight or not highlight.Parent then
			highlight = environment.Instance.new("Highlight")
			highlight.Name, highlight.DepthMode = "PulseGunHL", environment.Enum.HighlightDepthMode.AlwaysOnTop
			highlight.FillColor, highlight.OutlineColor = color, color
			highlight.FillTransparency, highlight.OutlineTransparency = 0.4, 0
			pcall(function() highlight.Parent = context.coreGui end)
			if highlight.Parent ~= context.coreGui then pcall(function() highlight.Parent = adornee end) end
		end
		if highlight.Adornee ~= adornee then highlight.Adornee = adornee end
	end)
	context.section:Toggle({Text = "Gun ESP", Default = context.defaults.sheriff.gunEsp,
		Callback = function(enabled) context.configuration.sheriff.gunEsp = enabled end})
	return clear, {
		findDrop = findDrop,
		find = function()
			local drop = findDrop()
			if drop then return drop, drop end
			refresh()
			if current and adornee and adornee.Parent then return current, adornee end
			return nil, nil
		end,
		onDrop = function(callback) onDrop = callback end,
	}
end

function GunFeature.installAuto(context)
	local environment = context.environment
	local globals, player = environment.getgenv(), context.player
	local settings = context.configuration.sheriff
	local state = {drop = nil, t0 = 0, n = 0, fullT = 0, log = {}}
	local picking = false
	globals.__pulseAutoGun = state

	local function log(message)
		table.insert(state.log, string.format("%.2f %s", environment.os.clock(), message))
		if #state.log > 30 then table.remove(state.log, 1) end
	end
	local function gun()
		local character = player.Character
		local held = character and character:FindFirstChild("Gun")
		if held then return held end
		local backpack = player:FindFirstChild("Backpack")
		return backpack and backpack:FindFirstChild("Gun")
	end
	local function root()
		local character = player.Character
		return character and character:FindFirstChild("HumanoidRootPart")
	end
	local function allowed(force)
		if not force and not settings.autoGun or gun() then return false end
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not humanoid or humanoid.Health <= 0 then return false end
		local ok, roles = pcall(context.roles)
		local info = ok and type(roles) == "table" and roles[player.Name]
		if type(info) == "table" then
			if info.Dead == true or info.Killed == true then return false end
			local role = info.Role and tostring(info.Role):lower() or ""
			return role ~= "murderer" and role ~= "sheriff"
		end
		if ok and type(roles) == "table" and next(roles) ~= nil then return false end
		if character:FindFirstChild("Knife") then return false end
		local backpack = player:FindFirstChildOfClass("Backpack")
		return not (backpack and backpack:FindFirstChild("Knife"))
	end
	local function touch(object, part, full)
		local ownRoot = root()
		if not ownRoot or not part or not part.Parent or not environment.firetouchinterest then return false end
		local function fire(first, second)
			environment.firetouchinterest(first, second, 0)
			environment.firetouchinterest(first, second, 1)
		end
		pcall(fire, ownRoot, part)
		if full then
			local character = player.Character
			if character then
				for _, child in ipairs(character:GetChildren()) do
					if child:IsA("BasePart") and child ~= ownRoot then pcall(fire, child, part) end
				end
			end
			if object and object ~= part then
				for _, child in ipairs(object:GetDescendants()) do
					if child:IsA("BasePart") and child ~= part then pcall(fire, ownRoot, child) end
				end
			end
		end
		return true
	end
	local function pauseInvisibility(drop)
		local invisible = globals.__pulseInvis
		if not invisible or not invisible.active then return end
		local now = environment.os.clock()
		if globals.__pulseInvisPauseDrop ~= drop then
			globals.__pulseInvisPauseDrop, globals.__pulseInvisPauseN = drop, 0
		end
		if (tonumber(globals.__pulseInvisPause) or 0) < now and (globals.__pulseInvisPauseN or 0) < 4 then
			globals.__pulseInvisPauseN = (globals.__pulseInvisPauseN or 0) + 1
			globals.__pulseInvisPause = now + 0.6
		end
	end
	local function attempt(force)
		if not allowed(force) then return false end
		local object, part = context.drops.find()
		if not part then return false end
		local ownRoot = root()
		if not force and (tonumber(settings.agDist) or 1000) < 1000 and ownRoot
			and (ownRoot.Position - part.Position).Magnitude > (tonumber(settings.agDist) or 1000) then return false end
		local now = environment.os.clock()
		if state.drop ~= part then
			state.drop, state.t0, state.n, state.fullT, state.goneT = part, now, 0, 0, nil
			local distance = ownRoot and math.floor((ownRoot.Position - part.Position).Magnitude) or -1
			log("DROP d=" .. distance)
		end
		pauseInvisibility(object)
		local full = now - state.fullT > 0.12
		if full then state.fullT = now end
		if touch(object, part, full) then state.n += 1 end
		return true
	end
	globals.__pulsePickUpGun = function()
		if picking or gun() then return false end
		picking = true
		environment.task.spawn(function()
			local started, found = environment.os.clock(), false
			log("BIND")
			while context.isAlive() and environment.os.clock() - started < 2 and not gun() do
				local ok, success = pcall(attempt, true)
				if ok and success then
					found = true
				end
				if not found and environment.os.clock() - started > 0.25 then
					break
				end
				context.runService.Heartbeat:Wait()
			end
			picking = false
		end)
		return true
	end
	context.drops.onDrop(function(part)
		if not settings.autoGun then return end
		local started = environment.os.clock()
		while part.Parent and environment.os.clock() - started < 0.6 and not part:FindFirstChildOfClass("TouchTransmitter") do
			context.runService.Heartbeat:Wait()
		end
		if part.Parent then pcall(attempt) end
	end)
	environment.task.spawn(function()
		pcall(context.drops.findDrop)
		local hadGun = false
		while context.isAlive() do
			context.runService.Heartbeat:Wait()
			local hasGun, drop = gun() ~= nil, state.drop
			if drop then
				local now = environment.os.clock()
				if hasGun and not hadGun then
					log("GOT n=" .. state.n .. " dt=" .. string.format("%.2f", now - state.t0))
					state.drop = nil
				end
				if not (hasGun and not hadGun) and not drop.Parent then
					state.goneT = state.goneT or now
					if hasGun or now - state.goneT > 0.6 then
						log((hasGun and "GOT" or "GONE") .. " n=" .. state.n .. " dt=" .. string.format("%.2f", state.goneT - state.t0))
						state.drop, state.goneT = nil, nil
					end
				end
			end
			if settings.autoGun then pcall(attempt) end
			hadGun = hasGun
		end
	end)
	context.section:Toggle({Text = "Auto Pickup Gun", Default = context.defaults.sheriff.autoGun,
		Callback = function(enabled) settings.autoGun = enabled end, Settings = function()
			context.section:Slider({Text = "Pickup Distance", Min = 10, Max = 1000,
				Default = tonumber(settings.agDist) or 1000, Decimals = 0,
				Display = function(value)
					value = tonumber(value) or 0
					return value >= 1000 and "∞" or tostring(math.floor(value))
				end,
				Callback = function(value) settings.agDist = value end})
		end})
	local key = globals.__pulseBindFromName(settings.grabKey)
	context.section:Keybind({Text = "Pick Up Gun", Default = key, Callback = function(value)
		key = value
		settings.grabKey = value and value.Name or ""
	end})
	context.connect(context.inputService.InputBegan, function(input)
		if not globals.__pulseBindReady() or not globals.__pulseBindHit(input, key) then return end
		if globals.__pulsePickUpGun then pcall(globals.__pulsePickUpGun) end
	end)
end
-- AntiAim (30422-30766)
local AntiAim = {}

function AntiAim.initialize(configuration)
	if type(configuration.fakepos) ~= "table" then configuration.fakepos = {} end
	local settings = configuration.fakepos
	local version = tonumber(settings.v) or 0
	if tonumber(settings.power) == nil or version < 3 then settings.power = 5 end
	if settings.vel == nil then settings.vel = true end
	if settings.md == nil then settings.md = true end
	if settings.side == nil or version < 4 then settings.side = true end
	if version < 5 then settings.mode, settings.dir, settings.smart, settings.power = "Desync", "Random", true, 10 end
	if settings.mode ~= "Desync" and settings.mode ~= "Prediction" then settings.mode = "Desync" end
	if type(settings.dir) ~= "string" then settings.dir = "Random" end
	if settings.smart == nil then settings.smart = true end
	settings.v, settings.on = 5, false
	return settings
end

function AntiAim.bindCharacter(state, character)
	local context, environment = state.context, state.context.environment
	state.character, state.active = character, false
	for _, connection in state.characterConnections do pcall(function() connection:Disconnect() end) end
	state.characterConnections = {}

	if character then
		local function onTool(tool)
			if tool:IsA("Tool") then state.toolAt = environment.os.clock() end
		end
		table.insert(state.characterConnections, context.connect(character.ChildAdded, onTool))
		table.insert(state.characterConnections, context.connect(character.ChildRemoved, onTool))
	end
	state.savedVelocity, state.spoofVelocity, state.savedDirection, state.spoofDirection = nil, nil, nil, nil
	state.savedFrame, state.spoofFrame = nil, nil
	state.root = character and character:FindFirstChild("HumanoidRootPart") or nil
	state.humanoid = character and character:FindFirstChildOfClass("Humanoid") or nil
end

function AntiAim.restore(state)
	state.active = false
	local root, humanoid = state.root, state.humanoid
	if state.savedFrame and state.spoofFrame and root and root.Parent then
		local current = root.CFrame
		if (current.Position - state.spoofFrame.Position).Magnitude < 0.01
			and current.LookVector:Dot(state.spoofFrame.LookVector) > 0.9999 then root.CFrame = state.savedFrame end
	end
	if state.spoofVelocity and state.savedVelocity and root and root.Parent then
		local current = root.AssemblyLinearVelocity
		local spoofDistance, originalDistance = (current - state.spoofVelocity).Magnitude, (current - state.savedVelocity).Magnitude
		if spoofDistance < 0.05 then root.AssemblyLinearVelocity = state.savedVelocity end
		if spoofDistance >= 0.05 and spoofDistance < originalDistance then
			local vector = state.context.environment.Vector3
			root.AssemblyLinearVelocity = vector.new(state.savedVelocity.X, math.min(current.Y, state.savedVelocity.Y), state.savedVelocity.Z)
			state.leakFix = (state.leakFix or 0) + 1
		end
	end
	if state.spoofDirection and state.savedDirection and humanoid and humanoid.Parent then
		if (humanoid.MoveDirection - state.spoofDirection).Magnitude < 0.05 then humanoid:Move(state.savedDirection, false) end
	end
	state.savedVelocity, state.spoofVelocity, state.savedDirection, state.spoofDirection = nil, nil, nil, nil
	state.savedFrame, state.spoofFrame = nil, nil
	state.restores += 1
end

function AntiAim.tryRestore(state)
	if not state.active then return end
	local ok = pcall(AntiAim.restore, state)
	if ok then return end
	state.active = false
	state.savedVelocity, state.spoofVelocity, state.savedDirection, state.spoofDirection = nil, nil, nil, nil
	state.savedFrame, state.spoofFrame = nil, nil
end

function AntiAim.ownedMover(state)
	local root = state.root
	if not root or not root.Parent then return false end
	for _, child in root:GetChildren() do
		if child.Name == "PulseFarmBV" or child.Name == "PulseFarmBG" or child:GetAttribute("PulseMine") then return true end
	end
	return false
end

function AntiAim.busy(state, now)
	local globals = state.context.environment.getgenv()
	if now < (tonumber(globals.__pulseShotHold) or 0) or now - (state.toolAt or 0) < 0.35 then return true end
	if globals.__pulseFlyActive or globals.__pulseManualFling or globals.__pulseTouchFlinging or globals.__pulseFlingTargetChar then return true end
	if state.context.configuration.autoFlingSheriff then return true end
	if globals.__pulseInvis and globals.__pulseInvis.active then return true end
	if (tonumber(globals.__pulseBombJumpUntil) or 0) > now then return true end
	local farm = globals.__pulseFarmAPI
	if farm and farm.getEnabled and farm.getEnabled() then return true end
	return state.hasMover
end

function AntiAim.threat(state, position)
	local context = state.context
	local roles = context.roles()
	if type(roles) ~= "table" then return nil end
	local own = roles[context.player.Name]
	local murderer = own ~= nil and tostring(own.Role) == "Murderer"
	local closest, distance

	for _, player in context.players:GetPlayers() do
		if player == context.player then continue end
		local role = roles[player.Name]
		if not role or role.Dead == true or role.Killed == true then continue end
		local name = tostring(role.Role)
		if murderer and name ~= "Sheriff" and name ~= "Hero" then continue end
		if not murderer and name ~= "Murderer" then continue end
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
		if not root then continue end
		local current = (root.Position - position).Magnitude
		if not distance or current < distance then closest, distance = root, current end
	end
	return closest
end

function AntiAim.spoofVector(state, now, power)
	local vector, settings = state.context.environment.Vector3, state.cfg
	local function random() return math.random() * 2 - 1 end
	if settings.dir == "Underground" then return vector.new(random() * power * 0.15, -power, random() * power * 0.15) end
	if settings.dir == "Sky" then return vector.new(random() * power * 0.15, power, random() * power * 0.15) end
	if settings.dir == "Spin" then
		state.angle = (state.angle + 0.9 + math.random() * 0.6) % (2 * math.pi)
		return vector.new(math.cos(state.angle) * power, random() * power * 0.35, math.sin(state.angle) * power)
	end
	if settings.dir == "Jitter" then
		if not state.jitterDirection or now >= state.jitterUntil then
			local direction = vector.new(random(), random() * 0.4, random())
			state.jitterDirection = direction.Magnitude > 0.1 and direction.Unit or vector.xAxis
			state.jitterUntil = now + 0.25 + math.random() * 0.25
		end
		state.flip = -state.flip
		return state.jitterDirection * (power * 1.6 * state.flip)
	end
	return vector.new((math.random() < 0.5 and -1 or 1) * power, random() * power,
		(math.random() < 0.5 and -1 or 1) * power)
end

function AntiAim.nearCoin(state, position, now)
	local context = state.context
	if now - state.coinAt > 1 or not (state.coinContainer and state.coinContainer.Parent) then
		state.coinAt, state.coinContainer = now, nil
		for _, child in context.workspace:GetChildren() do
			local container = child:FindFirstChild("CoinContainer")
			if container then state.coinContainer = container; break end
		end
		if state.coinContainer then state.coinParams.FilterDescendantsInstances = {state.coinContainer} end
	end
	if not state.coinContainer then return false end
	return #context.workspace:GetPartBoundsInRadius(position, state.coinR or 14, state.coinParams) > 0
end

function AntiAim.shouldPause(state, character, position, now)
	if now - state.pauseAt < 0.08 then return state.pauseValue end
	state.pauseAt = now
	local context, environment = state.context, state.context.environment
	local knife, gun = character:FindFirstChild("Knife"), character:FindFirstChild("Gun")
	local pause = (knife or gun) and context.inputService:IsMouseButtonPressed(environment.Enum.UserInputType.MouseButton1) or false
	if knife and not pause then
		local globals = environment.getgenv()
		pause = globals.__pulseKillAuraOn or globals.__pulseGetKillAll and globals.__pulseGetKillAll() or false
		if not pause then
			for _, player in context.players:GetPlayers() do
				if player == context.player then continue end
				local target = player.Character
				local root = target and target:FindFirstChild("HumanoidRootPart")
				local humanoid = target and target:FindFirstChildOfClass("Humanoid")
				if root and humanoid and humanoid.Health > 0 and (root.Position - position).Magnitude < (state.stabR or 16) then
					pause = true
					break
				end
			end
		end
	end
	if not pause then
		local ok, near = pcall(AntiAim.nearCoin, state, position, now)
		pause = ok and near or false
	end
	state.pauseValue = pause
	return pause
end

function AntiAim.desync(state, character, position, now)
	local context, settings = state.context, state.cfg
	local role = context.roles()[context.player.Name]
	if not role or role.Dead == true or role.Killed == true then state.mode = "idle"; return end
	if settings.smart ~= false and AntiAim.shouldPause(state, character, position, now) then state.mode = "pause"; return end

	local vector = context.environment.Vector3
	local power = 32767 * math.clamp(tonumber(settings.power) or 10, 1, 10) / 10
	local spoof = AntiAim.spoofVector(state, now, power)
	state.active = true
	state.savedVelocity = state.root.AssemblyLinearVelocity
	state.spoofVelocity = vector.new(math.clamp(spoof.X, -32767, 32767), math.clamp(spoof.Y, -32767, 32767),
		math.clamp(spoof.Z, -32767, 32767))
	state.root.AssemblyLinearVelocity = state.spoofVelocity
	if context.environment.sethiddenproperty then pcall(context.environment.sethiddenproperty, state.root, "NetworkIsSleeping", false) end

	if settings.md ~= false then
		if not state.direction or now >= state.directionUntil then
			local angle = math.random() * 2 * math.pi
			state.direction = vector.new(math.cos(angle), 0, math.sin(angle))
			state.directionUntil = now + 0.15 + math.random() * 0.3
		end
		state.savedDirection, state.spoofDirection = state.humanoid.MoveDirection, state.direction
		state.humanoid:Move(state.spoofDirection, false)
	end
	state.mode, state.desyncAt, state.frames = "desync", now, state.frames + 1
end

function AntiAim.predict(state, position, now)
	local context, settings = state.context, state.cfg
	local environment, vector = context.environment, context.environment.Vector3
	state.mode = "prediction"
	if now >= state.threatAt then
		state.threatAt = now + 0.25
		local ok, threat = pcall(AntiAim.threat, state, position)
		state.threat = ok and threat or nil
		if not state.threat and environment.typeof(state.force) == "Instance" and state.force.Parent then state.threat = state.force end
	end
	if not state.threat or not state.threat.Parent then return end

	local delta = position - state.threat.Position
	delta = vector.new(delta.X, 0, delta.Z)
	if delta.Magnitude < 0.5 then return end
	local direction = delta.Unit
	local side = vector.new(-direction.Z, 0, direction.X)
	local velocity, frame = state.root.AssemblyLinearVelocity, state.root.CFrame
	local horizontal = vector.new(velocity.X, 0, velocity.Z)
	local lateral = horizontal:Dot(side)
	local facing = frame.LookVector:Dot(side) >= 0 and side or -side
	if math.abs(lateral) > 3 then
		state.side = lateral > 0 and -1 or 1
		state.sideUntil = now + 0.25 + math.random() * 0.35
	end
	if math.abs(lateral) <= 3 and settings.side ~= false and now >= state.sideUntil then state.side = facing:Dot(side) > 0 and 1 or -1 end
	if math.abs(lateral) <= 3 and settings.side == false and now >= state.sideUntil then
		state.side = math.random() < 0.5 and -1 or 1
		state.sideUntil = now + 0.6 + math.random() * 1.2
	end

	local spoofDirection = side * state.side
	local speed = math.max(10 + math.clamp(tonumber(settings.power) or 5, 1, 10) * 9, horizontal.Magnitude)
	state.active = true
	if settings.vel ~= false then
		state.savedVelocity = velocity
		state.spoofVelocity = vector.new(spoofDirection.X * speed, velocity.Y, spoofDirection.Z * speed)
		state.root.AssemblyLinearVelocity = state.spoofVelocity
	end
	if settings.md ~= false then
		state.savedDirection, state.spoofDirection = state.humanoid.MoveDirection, spoofDirection
		state.humanoid:Move(spoofDirection, false)
	end
	if settings.side ~= false then
		local fake = environment.CFrame.lookAt(frame.Position, frame.Position + facing)
		local muzzle = rawget(environment.getgenv(), "__pulseMuzzle")
		if muzzle and muzzle.poseClear and not muzzle.poseClear(fake) then
			local opposite = environment.CFrame.lookAt(frame.Position, frame.Position - facing)
			fake = muzzle.poseClear(opposite) and opposite or nil
			state.sideSkips = (state.sideSkips or 0) + (fake and 0 or 1)
		end
		if fake then
			state.savedFrame, state.spoofFrame = frame, fake
			state.root.CFrame = fake
			state.sideFrames, state.sideAt, state.fakeCF = (state.sideFrames or 0) + 1, now, fake
		end
	end
	state.frames += 1
end

function AntiAim.step(state)
	local context, settings = state.context, state.cfg
	if state.active or not settings.on then return end
	if settings.mode == "Prediction" and settings.vel == false and settings.md == false and settings.side == false then return end

	local character = context.player.Character
	if character ~= state.character then AntiAim.bindCharacter(state, character) end
	if not (state.root and state.root.Parent) then state.root = character and character:FindFirstChild("HumanoidRootPart") or nil end
	if not (state.humanoid and state.humanoid.Parent) then state.humanoid = character and character:FindFirstChildOfClass("Humanoid") or nil end
	local root, humanoid = state.root, state.humanoid
	if not root or not humanoid or humanoid.Health <= 0 or humanoid.Sit or state.invalidStates[humanoid:GetState()] then return end

	local now = context.environment.os.clock()
	if now >= state.moverAt then state.moverAt, state.hasMover = now + 0.1, AntiAim.ownedMover(state) end
	if AntiAim.busy(state, now) then state.mode = "busy"; return end
	if settings.mode ~= "Prediction" then AntiAim.desync(state, character, root.Position, now); return end
	AntiAim.predict(state, root.Position, now)
end

function AntiAim.controls(state, section)
	local settings = state.cfg
	section:Header("Anti-Aim")
	section:Toggle({Text = "Anti Aim", Default = false, Callback = function(value) settings.on = not not value end, Settings = function()
		section:Dropdown({Text = "AA Mode", Default = settings.mode, Options = {{code = "Desync", label = "Desync"},
			{code = "Prediction", label = "Prediction"}}, Callback = function(value)
			if value == "Desync" or value == "Prediction" then settings.mode = value end
		end})
		section:Dropdown({Text = "Direction", Default = settings.dir, Options = {{code = "Random", label = "Random"},
			{code = "Jitter", label = "Jitter"}, {code = "Spin", label = "Spin"}, {code = "Underground", label = "Underground"},
			{code = "Sky", label = "Sky"}}, Callback = function(value) if type(value) == "string" then settings.dir = value end end})
		section:Slider({Text = "Spoof Strength", Min = 1, Max = 10, Default = settings.power, Decimals = 0,
			Callback = function(value) settings.power = value end})
		section:Toggle({Text = "Smart Pause", Default = settings.smart ~= false, Callback = function(value) settings.smart = not not value end})
		section:Toggle({Text = "Spoof Velocity", Default = settings.vel == true, Callback = function(value) settings.vel = not not value end})
		section:Toggle({Text = "Spoof Move Direction", Default = settings.md == true, Callback = function(value) settings.md = not not value end})
		section:Toggle({Text = "Side Profile", Default = settings.side == true, Callback = function(value) settings.side = not not value end})
	end})
end

function AntiAim.install(context)
	local environment, globals = context.environment, context.environment.getgenv()
	local settings = AntiAim.initialize(context.configuration)
	local invalid = environment.Enum.HumanoidStateType
	local state = {context = context, cfg = settings, frames = 0, restores = 0, side = 1, sideUntil = 0, threatAt = 0,
		angle = 0, flip = 1, jitterUntil = 0, directionUntil = 0, pauseAt = 0, pauseValue = false, coinAt = -10,
		moverAt = 0, hasMover = false, active = false, characterConnections = {}, invalidStates = {}}
	for _, name in {"Dead", "Seated", "Climbing", "Physics", "PlatformStanding", "Ragdoll", "FallingDown", "Swimming", "GettingUp"} do
		state.invalidStates[invalid[name]] = true
	end
	state.coinParams = environment.OverlapParams.new()
	state.coinParams.FilterType = environment.Enum.RaycastFilterType.Include
	globals.__pulseFakePos = {active = false, off = environment.Vector3.zero}
	globals.__pulseAntiAim = state
	pcall(function() if tonumber(environment.getfflag("WorldStepMax")) < 0 then environment.setfflag("WorldStepMax", "30") end end)

	context.connect(context.runService.Heartbeat, function()
		AntiAim.tryRestore(state)
		if settings.on then environment.task.defer(function()
			if not pcall(AntiAim.step, state) then AntiAim.tryRestore(state) end
		end) end
	end)
	context.connect(context.runService.PreSimulation, function() AntiAim.tryRestore(state) end)
	pcall(function() context.runService:UnbindFromRenderStep("PulseFakePos") end)
	pcall(function() context.runService:BindToRenderStep("PulseFakePos", environment.Enum.RenderPriority.First.Value, function() AntiAim.tryRestore(state) end) end)
	context.connect(context.player.CharacterAdded, function(character) AntiAim.bindCharacter(state, character) end)
	if context.player.Character then AntiAim.bindCharacter(state, context.player.Character) end
	AntiAim.controls(state, context.section)
	return state, function()
		AntiAim.tryRestore(state)
		settings.on = false
		for _, connection in state.characterConnections do pcall(function() connection:Disconnect() end) end
		pcall(function() context.runService:UnbindFromRenderStep("PulseFakePos") end)
		globals.__pulseFakePos.active, globals.__pulseFakePos.off = false, environment.Vector3.zero
	end
end
-- MuzzleGuard (30768-30997)
local MuzzleGuard = {}

function MuzzleGuard.parts(state)
	local character = state.context.player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local head = character and character:FindFirstChild("Head")
	local muzzle = root and root:FindFirstChild("GunRaycastAttachment")
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not character or not character:FindFirstChild("Gun") or not root or not head or not muzzle or not humanoid or humanoid.Health <= 0 then return nil end
	return character, root, head, muzzle, humanoid
end

function MuzzleGuard.lineClear(state, origin, finish)
	local context = state.context
	local delta = finish - origin
	local distance = delta.Magnitude
	if distance < 0.001 then return true end

	local hit = context.workspace:Raycast(origin, delta * ((distance + (state.ext or 0.6)) / distance), state.rayParams)
	if not hit then return true end
	local model = hit.Instance and hit.Instance:FindFirstAncestorOfClass("Model")
	local aim = rawget(context.environment.getgenv(), "__pulseAimX")
	return model ~= nil and model:FindFirstChildOfClass("Humanoid") ~= nil and aim ~= nil and aim.target == model
end

function MuzzleGuard.nearby(state, root)
	local context, vector = state.context, state.context.environment.Vector3
	table.clear(state.nearby)
	if state.nearOff then return end
	local aim = rawget(context.environment.getgenv(), "__pulseAimX")
	local target = aim and aim.target
	for _, player in context.players:GetPlayers() do
		if player == context.player then continue end
		local character = player.Character
		if not character or character == target then continue end
		local other = character:FindFirstChild("HumanoidRootPart")
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if not other or not humanoid or humanoid.Health <= 0 or (other.Position - root.Position).Magnitude >= 12 then continue end
		local velocity = other.AssemblyLinearVelocity
		table.insert(state.nearby, other.Position)
		table.insert(state.nearby, other.Position + vector.new(velocity.X, 0, velocity.Z) * (state.nearLead or 0.25))
	end
	state.nearN = #state.nearby / 2
end

function MuzzleGuard.nearClear(state, origin, finish)
	local delta, vector = finish - origin, state.context.environment.Vector3
	local denominator = math.max(delta:Dot(delta), 1e-6)
	for _, position in state.nearby do
		for _, height in {1.5, 0, -1.5} do
			local point = position + vector.new(0, height, 0)
			local closest = origin + delta * math.clamp((point - origin):Dot(delta) / denominator, 0, 1)
			if (closest - point).Magnitude < (state.nearR or 2) then return false end
		end
	end
	return true
end

function MuzzleGuard.clearPose(state, frame, head, muzzle, thorough)
	local environment = state.context.environment
	local finish, origin = (frame * muzzle).Position, frame * head
	if not MuzzleGuard.lineClear(state, origin, finish) then return false end
	if not thorough then return true end

	local vector = environment.Vector3
	for _, offset in {vector.new(0.2, 0, 0), vector.new(-0.2, 0, 0), vector.new(0, 0.2, 0), vector.new(0, -0.2, 0)} do
		if not MuzzleGuard.lineClear(state, frame * (head + offset), finish) then return false end
	end
	if not MuzzleGuard.nearClear(state, origin, finish) then return false end
	if state.yawTol == false then return true end

	for _, angle in {math.rad(25), math.rad(-25)} do
		local rotated = frame * environment.CFrame.Angles(0, angle, 0)
		local from, to = rotated * head, (rotated * muzzle).Position
		if not MuzzleGuard.lineClear(state, from, to) or not MuzzleGuard.nearClear(state, from, to) then return false end
	end
	return true
end

function MuzzleGuard.findPose(state, current, head, muzzle)
	local context, environment = state.context, state.context.environment
	local frame, vector = environment.CFrame, environment.Vector3
	local look = vector.new(current.LookVector.X, 0, current.LookVector.Z)
	if look.Magnitude < 0.05 then look = vector.new(0, 0, -1) end
	local yaw, position = math.atan2(-look.X, -look.Z), current.Position
	if state.lastYaw then
		local candidate = frame.new(position) * frame.Angles(0, yaw + state.lastYaw, 0)
		if MuzzleGuard.clearPose(state, candidate, head, muzzle, true) then return candidate end
	end

	for index = 1, 23 do
		local offset = math.ceil(index / 2) * (index % 2 == 1 and 1 or -1) * math.pi / 12
		local candidate = frame.new(position) * frame.Angles(0, yaw + offset, 0)
		if not MuzzleGuard.clearPose(state, candidate, head, muzzle, false) then continue end
		if MuzzleGuard.clearPose(state, candidate, head, muzzle, true) then state.lastYaw = offset; return candidate end
	end

	for _, radius in {1, 2, 3} do
		for index = 0, 7 do
			local angle = index * math.pi / 4
			local point = position + vector.new(math.cos(angle), 0, math.sin(angle)) * radius
			if context.workspace:Raycast(position, point - position, state.rayParams) then continue end
			if #context.workspace:GetPartBoundsInBox(frame.new(point), vector.new(1.6, 4.2, 1.6), state.overlapParams) > 0 then continue end
			for rotation = 0, 11 do
				local candidate = frame.new(point) * frame.Angles(0, yaw + rotation * math.pi / 6, 0)
				if not MuzzleGuard.clearPose(state, candidate, head, muzzle, false) then continue end
				if MuzzleGuard.clearPose(state, candidate, head, muzzle, true) then return candidate end
			end
		end
	end
	return nil
end

function MuzzleGuard.reset(state)
	local hold = state.hold
	if hold.cf and hold.humanoid and hold.humanoid.Parent and hold.autoRotate ~= nil then
		pcall(function() hold.humanoid.AutoRotate = hold.autoRotate end)
	end
	hold.cf, hold.fixedPosition, hold.autoRotate, hold.humanoid, hold.root = nil, nil, nil, nil, nil
end

function MuzzleGuard.hold(state)
	local hold = state.hold
	if not hold.cf then return end
	local root = hold.root
	if not root or not root.Parent then MuzzleGuard.reset(state); return end

	local environment = state.context.environment
	local position = hold.fixedPosition or root.Position
	root.CFrame = environment.CFrame.new(position) * hold.cf.Rotation
	if hold.fixedPosition then root.AssemblyLinearVelocity = environment.Vector3.new(0, root.AssemblyLinearVelocity.Y, 0) end
end

function MuzzleGuard.poseClear(state, frame)
	local character, root, head, muzzle = MuzzleGuard.parts(state)
	if not character or state.character ~= character then return true end
	local headPosition = root.CFrame:PointToObjectSpace(head.Position)
	local pose = state.context.environment.CFrame.new(root.Position) * frame.Rotation
	return MuzzleGuard.clearPose(state, pose, headPosition, muzzle.CFrame, true)
end

function MuzzleGuard.step(state)
	local context, environment = state.context, state.context.environment
	local globals = environment.getgenv()
	local character, root, head, muzzle, humanoid = MuzzleGuard.parts(state)
	if not character or globals.__pulseManualFling or globals.__pulseTouchFlinging or globals.__pulseFlingTargetChar
		or globals.__pulseInvis and globals.__pulseInvis.active == true or globals.__pulseMuzzleOff then
		if state.hold.cf then MuzzleGuard.reset(state) end
		state.at, state.guarding = nil, false
		return
	end

	local now = environment.os.clock()
	if state.character ~= character then
		state.character = character
		state.rayParams.FilterDescendantsInstances, state.overlapParams.FilterDescendantsInstances = {character}, {character}
		state.at = nil
		MuzzleGuard.reset(state)
	end
	local current = root.CFrame
	local headPosition, muzzleFrame = current:PointToObjectSpace(head.Position), muzzle.CFrame
	state.frames += 1
	MuzzleGuard.nearby(state, root)
	local clear = MuzzleGuard.clearPose(state, current, headPosition, muzzleFrame, true)
	if not clear and not MuzzleGuard.lineClear(state, current * headPosition, (current * muzzleFrame).Position) then state.hardAt = now end

	if (state.wantUntil or 0) > now then
		if not clear and now >= (state.nextFind or 0) then
			local candidate = MuzzleGuard.findPose(state, current, headPosition, muzzleFrame)
			if not candidate then state.nextFind = now + (state.findGap or 0.1) end
			if candidate then
				local hold = state.hold
				if not hold.cf then hold.autoRotate, hold.humanoid = humanoid.AutoRotate, humanoid end
				humanoid.AutoRotate = false
				hold.cf, hold.root = candidate, root
				local delta = candidate.Position - current.Position
				hold.fixedPosition = environment.Vector3.new(delta.X, 0, delta.Z).Magnitude > 0.3 and candidate.Position or nil
				root.CFrame = candidate
				state.guardFrames, clear = state.guardFrames + 1, true
			end
		end
		globals.__pulseShotHold = math.max(tonumber(globals.__pulseShotHold) or 0, now + 0.2)
	end
	if (state.wantUntil or 0) <= now and state.hold.cf then MuzzleGuard.reset(state) end
	state.guarding = state.hold.cf ~= nil

	local antiAim = state.aaWait ~= false and rawget(globals, "__pulseAntiAim")
	local spoofRecent = antiAim and antiAim.sideAt and now - antiAim.sideAt < 0.03
	if spoofRecent and clear and environment.typeof(antiAim.fakeCF) == "CFrame" and state.aaCheck ~= false then
		local pose = environment.CFrame.new(current.Position) * antiAim.fakeCF.Rotation
		if MuzzleGuard.clearPose(state, pose, headPosition, muzzleFrame, true) then spoofRecent = false end
	end
	state.spoofRecent = not not spoofRecent
	if clear then
		if state.blocked or not state.at or spoofRecent then state.clearSince = now end
		state.blocked = false
	end
	if not clear then
		if not state.blocked then state.blockedAt = now end
		state.blocked, state.blockedFrames = true, state.blockedFrames + 1
	end
	state.at = now
end

function MuzzleGuard.install(context)
	local environment, globals = context.environment, context.environment.getgenv()
	local state = {context = context, alive = true, clearSince = 0, blocked = false, guarding = false,
		frames = 0, guardFrames = 0, blockedFrames = 0, nearby = {}, hold = {}}
	state.rayParams = environment.RaycastParams.new()
	state.rayParams.FilterType = environment.Enum.RaycastFilterType.Exclude
	state.overlapParams = environment.OverlapParams.new()
	state.overlapParams.FilterType, state.overlapParams.RespectCanCollide = environment.Enum.RaycastFilterType.Exclude, true
	state.request = function(duration) state.wantUntil = math.max(state.wantUntil or 0, environment.os.clock() + (duration or 0.5)) end
	state.poseClear = function(frame) return MuzzleGuard.poseClear(state, frame) end
	globals.__pulseMuzzle = state

	context.connect(context.runService.Heartbeat, function() pcall(MuzzleGuard.hold, state) end)
	context.connect(context.runService.PreSimulation, function()
		pcall(MuzzleGuard.hold, state)
		if not pcall(MuzzleGuard.step, state) then state.at = nil end
	end)
	pcall(function() context.runService:UnbindFromRenderStep("PulseMuzzleHold") end)
	pcall(function() context.runService:BindToRenderStep("PulseMuzzleHold", environment.Enum.RenderPriority.Camera.Value + 1,
		function() pcall(MuzzleGuard.hold, state) end) end)
	return state, function()
		pcall(MuzzleGuard.reset, state)
		state.alive = false
		pcall(function() context.runService:UnbindFromRenderStep("PulseMuzzleHold") end)
	end
end
-- AimCalibration ... SheriffRuntime (19536-23287)
local AimCalibration = {}

function AimCalibration.create()
	local state = {alive = true, conns = {}, D = 0.18, J = 0.12, L = 0.15, Lsd = 0.045, Lnr = 0.14, Lnrsd = 0.05,
		pingCal = 0.05, echo = 0.07, k = 1, cooldown = 3.2, cdFloor = 2.6, hist = {}, others = {},
		err = {md = 0.6, cv = 1.2, mdE = 0.8, mdL = 0.8, fly = 1.4, mdv = 1.4, arc = 1.4, stop = 2,
			half = 1.5, res = 0.25, arc3 = 0.8, airStop = 0.6, airRev = 0.6},
		log = {}, stats = {fired = 0, hit = 0, miss = 0}, file = "PulseHub/aimx_state.json",
		lastAccepted = 0, minAuto = 0.9, minManual = 0.2, pca3 = true, lagRef = 0.12, lagDB = {}, lagPool = {},
		shift = 0, useLagJ = true, useLagL = false, airV2 = true, colFirst = true, airLag = true, airT = 0.07,
		tauGridMin = -0.05, tauGridStep = 0.01, tauGridN = 51}
	state.shiftJ = function() return state.useLagJ and state.shift or 0 end
	state.shiftL = function() return state.useLagL and state.shift or 0 end
	return state
end

function AimCalibration.load(context, state)
	pcall(function()
		local environment = context.environment
		if not environment.isfile or not environment.isfile(state.file) then return end
		local saved = context.http:JSONDecode(environment.readfile(state.file))
		if type(saved) ~= "table" then return end
		local calibrated = tonumber(saved.pingCal) ~= nil
		if calibrated and tonumber(saved.L) then state.L = math.clamp(tonumber(saved.L), -0.1, 0.45) end
		if calibrated and tonumber(saved.Lsd) then state.Lsd = math.clamp(tonumber(saved.Lsd), 0.035, 0.12) end
		if tonumber(saved.D) then state.D = math.clamp(tonumber(saved.D), 0.06, 0.32) end
		if tonumber(saved.vsLock) == 1 or tonumber(saved.vsLock) == -1 then state.vsLock = tonumber(saved.vsLock) end
		if tonumber(saved.cooldown) then state.cooldown = math.min(math.clamp(tonumber(saved.cooldown), state.cdFloor, 6), 3.2) end
		if calibrated and tonumber(saved.hits) then state.calib = tonumber(saved.hits) end
		if tonumber(saved.Lnr) then state.Lnr = math.clamp(tonumber(saved.Lnr), 0, 0.5) end
		if tonumber(saved.Lnrsd) then state.Lnrsd = math.clamp(tonumber(saved.Lnrsd), 0.03, 0.12) end
		if tonumber(saved.nrHits) then state.nrCalib = tonumber(saved.nrHits) end
		if type(saved.skipT) == "boolean" then state.skipTransparent = saved.skipT end
		if type(saved.backpack) == "boolean" then state.backpackOk = saved.backpack end
		if tonumber(saved.pingCal) then state.pingCal = math.clamp(tonumber(saved.pingCal), 0, 1) end
		if tonumber(saved.lag) then state.lagPrior = math.clamp(tonumber(saved.lag), 0.04, 0.45) end
		if calibrated and type(saved.tauLog) == "table" and #saved.tauLog == state.tauGridN then
			state.tauLog = {}
			for index, value in saved.tauLog do state.tauLog[index] = (tonumber(value) or 0) * 0.5 end
			state.tauShots = tonumber(saved.tauShots) or 0
		end
	end)
end

function AimCalibration.save(context, state)
	pcall(function()
		local environment = context.environment
		if not environment.writefile then return end
		if environment.isfolder and environment.makefolder and not environment.isfolder("PulseHub") then environment.makefolder("PulseHub") end
		local data = {vsLock = state.vsLock, L = state.L, Lsd = state.Lsd, D = state.D, cooldown = state.cooldown,
			hits = state.calib or 0, skipT = state.skipTransparent, backpack = state.backpackOk, Lnr = state.Lnr,
			Lnrsd = state.Lnrsd, nrHits = state.nrCalib or 0, pingCal = state.pingCal, lag = state.lagPrior,
			tauLog = state.tauLog, tauShots = state.tauShots}
		environment.writefile(state.file, context.http:JSONEncode(data))
	end)
end

function AimCalibration.median(values)
	if #values == 0 then return nil end
	local sorted = table.clone(values)
	table.sort(sorted)
	local count = #sorted
	if count % 2 == 1 then return sorted[(count + 1) / 2] end
	return (sorted[count / 2] + sorted[count / 2 + 1]) * 0.5
end

function AimCalibration.watchLag(context, state, options)
	local player, character, root, humanoid, now = options.player, options.character, options.root, options.humanoid, options.time
	local entry = state.lagDB[player.UserId] or {js = {}}
	state.lagDB[player.UserId] = entry
	if entry.c ~= character then entry.c, entry.py, entry.ev = character, nil, nil end
	local status, height = humanoid:GetState(), root.Position.Y
	if entry.py then
		local event = entry.ev
		if event then
			if height <= event.ymin + 0.05 then
				if height < event.ymin then event.ymin = height end
				event.tmin = now
			end
			if height > event.ymin + 0.3 and height - entry.py > 0.25 then
				local lag = event.tmin - event.t0 + 0.008
				if lag > 0.04 and lag < 0.5 then
					table.insert(entry.js, lag)
					if #entry.js > 7 then table.remove(entry.js, 1) end
					table.insert(state.lagPool, lag)
					if #state.lagPool > 40 then table.remove(state.lagPool, 1) end
					state.lagVer, state.lagCount = (state.lagVer or 0) + 1, (state.lagCount or 0) + 1
					if state.lagCount % 8 == 0 and #state.lagPool >= 8 then
						state.lagPrior = AimCalibration.median(state.lagPool)
						AimCalibration.save(context, state)
					end
				end
				entry.ev = nil
			end
			if entry.ev and now - event.t0 > 0.6 then entry.ev = nil end
		end
		if not event and status == context.environment.Enum.HumanoidStateType.Jumping
			and entry.pst ~= context.environment.Enum.HumanoidStateType.Jumping then
			entry.ev = {t0 = now, ymin = height, tmin = now}
		end
	end
	entry.py, entry.pst = height, status
end

function AimCalibration.lagOf(context, state, character)
	local player
	if character then
		local cached = state.lagCP
		if cached and state.lagCC == character and cached.Character == character and cached.Parent then player = cached end
		if not player then
			player = context.players:GetPlayerFromCharacter(character)
			state.lagCC, state.lagCP = character, player
		end
	end
	local entry, version = player and state.lagDB[player.UserId], state.lagVer or 0
	local median
	if entry and #entry.js > 0 then
		if entry.medVer ~= version or entry.medN ~= #entry.js then
			entry.medVer, entry.medN, entry.med = version, #entry.js, AimCalibration.median(entry.js)
		end
		median = entry.med
	end
	local poolMedian
	if #state.lagPool >= 4 then
		if state.poolMedVer ~= version or state.poolMedN ~= #state.lagPool or state.poolMedT ~= state.lagPool then
			state.poolMedVer, state.poolMedN, state.poolMedT = version, #state.lagPool, state.lagPool
			state.poolMed = AimCalibration.median(state.lagPool)
		end
		poolMedian = state.poolMed
	end
	poolMedian = poolMedian or state.lagPrior
	local result
	if median and poolMedian then result = (median * #entry.js + poolMedian * 3) / (#entry.js + 3) end
	if not result then result = poolMedian or median and #entry.js >= 2 and median or nil end
	if not result then return 0 end
	return math.clamp(result - state.lagRef, -0.07, 0.25)
end

function AimCalibration.pingShift(context, state)
	if not state.pingCal then return 0 end
	local ok, ping = pcall(context.player.GetNetworkPing, context.player)
	if not ok or type(ping) ~= "number" then return 0 end
	return math.clamp(ping - state.pingCal, -0.06, 0.25)
end

function AimCalibration.taus(context, state, mode, airborne, scale)
	local mean, deviation = state.L, state.Lsd
	if mode == "nr" then mean, deviation = state.Lnr, state.Lnrsd end
	mean += AimCalibration.pingShift(context, state) + (state.useLagL and state.shift or 0)
	deviation *= scale or (airborne and (state.tauSdKAir or 2.5) or (state.tauSdK or 4))
	local count, step, samples, total = state.tauN or 3, state.tauStep or 0.75, {}, 0
	for index = -count, count do
		local time = mean + index * deviation * step
		if state.tauClamp == true and time <= -0.15 then time = -0.149 + (index + count) * 0.001 end
		if time <= -0.15 then continue end
		local weight = math.exp(-0.5 * (index * step) ^ 2)
		table.insert(samples, {tau = time, w = weight})
		if index == 0 then samples.mid = #samples end
		total += weight
	end
	for _, sample in ipairs(samples) do sample.w /= total end
	return samples
end

function AimCalibration.shotTrajectory(shot)
	local samples = {}
	for _, sample in shot.pre or {} do table.insert(samples, sample) end
	local last = samples[#samples] and samples[#samples].t or -math.huge
	for _, sample in shot.post or {} do
		if sample.t <= last then continue end
		table.insert(samples, sample)
		last = sample.t
	end
	return samples
end

function AimCalibration.tauInit(state)
	if type(state.tauLog) == "table" and #state.tauLog == state.tauGridN then return end
	state.tauLog = {}
	local mean, deviation = state.L, math.max(state.Lsd * 1.5, 0.05)
	for index = 1, state.tauGridN do
		local tau = state.tauGridMin + (index - 1) * state.tauGridStep
		state.tauLog[index] = -0.5 * ((tau - mean) / deviation) ^ 2
	end
end

function AimCalibration.tauApply(state)
	local prior, weighted, maximum = 0.12 + (state.pingCal or 0.05), {}, -math.huge
	for index, value in state.tauLog do
		local tau = state.tauGridMin + (index - 1) * state.tauGridStep
		weighted[index] = value - 0.5 * ((tau - prior) / 0.05) ^ 2
		maximum = math.max(maximum, weighted[index])
	end
	local probabilities, total = {}, 0
	for index, value in weighted do
		probabilities[index] = math.exp(value - maximum)
		total += probabilities[index]
	end
	local mean, cumulative, median = 0, 0, nil
	for index = 1, state.tauGridN do
		local tau = state.tauGridMin + (index - 1) * state.tauGridStep
		mean += tau * probabilities[index] / total
		cumulative += probabilities[index] / total
		if not median and cumulative >= 0.5 then median = tau end
	end
	local variance = 0
	for index = 1, state.tauGridN do
		local tau = state.tauGridMin + (index - 1) * state.tauGridStep
		variance += (tau - mean) ^ 2 * probabilities[index] / total
	end
	state.L = math.clamp(median or mean, -0.05, 0.45)
	state.Lsd = math.clamp(math.sqrt(variance), 0.035, 0.09)
end

function AimCalibration.tauEvidence(context, state, shot, hit, endpoint)
	if shot.mode == "nr" or not shot.body or shot.offLine then return nil end
	local trajectory = AimCalibration.shotTrajectory(shot)
	if #trajectory < 6 then return nil end
	AimCalibration.tauInit(state)
	local path = shot.e - shot.o
	local direction, rayLength, limit = path.Unit, path.Magnitude + 400, math.huge
	if not hit and context.environment.typeof(endpoint) == "Vector3" then limit = (endpoint - shot.o).Magnitude + 0.5 end
	local first, last = trajectory[1].t, trajectory[#trajectory].t
	local shift = (shot.pingS or 0) + (shot.shift or 0)
	local low, high
	for index = 1, state.tauGridN do
		local tau = state.tauGridMin + (index - 1) * state.tauGridStep
		local time, probability = shot.t + tau + shift, nil
		if time < first or time > last then probability = hit and 0.6 or 1 end
		if time >= first and time <= last then
			local position = state.posAt(trajectory, time)
			local collision, core = state.hitsBody(shot.body, position, shot.o, direction, rayLength)
			local beforeLimit = collision ~= nil and collision < limit
			if hit then probability = beforeLimit and 1 or 0.1 end
			if not hit then probability = core and core < limit and (state.missCoreLike or 0.3) or (beforeLimit and (state.missLike or 0.7) or 1) end
			if beforeLimit then low, high = low or tau, tau end
		end
		state.tauLog[index] = state.tauLog[index] * 0.97 + math.log(probability)
	end
	AimCalibration.tauApply(state)
	state.tauShots = (state.tauShots or 0) + 1
	return low, high
end

local AimGeometry = {}
local AIM_AXES = {"X", "Y", "Z"}

function AimGeometry.at(samples, time)
	local count = #samples
	if count == 0 then return nil end
	if time >= samples[count].t then return samples[count], count end
	if time <= samples[1].t then return samples[1], 1 end
	local low, high = 1, count
	while low < high do
		local middle = math.floor((low + high + 1) / 2)
		if samples[middle].t <= time then low = middle end
		if samples[middle].t > time then high = middle - 1 end
	end
	return samples[low], low
end

function AimGeometry.posAt(samples, time)
	local sample, index = AimGeometry.at(samples, time)
	if not sample then return nil end
	local nextSample = samples[index + 1]
	if not nextSample or time <= sample.t then return sample.p end
	local alpha = math.clamp((time - sample.t) / math.max(0.0001, nextSample.t - sample.t), 0, 1)
	return sample.p:Lerp(nextSample.p, alpha)
end

function AimGeometry.kinVelocity(environment, samples, time, period)
	period = period or 0.1
	if #samples < 2 or time - period < samples[1].t then return nil end
	local current, previous = AimGeometry.posAt(samples, time), AimGeometry.posAt(samples, time - period)
	if not current or not previous then return nil end
	local average = (current - previous) / period
	local midpoint = AimGeometry.posAt(samples, time - period * 0.5)
	local recent = midpoint and (current - midpoint) / (period * 0.5) or average
	if (average - recent).Magnitude < 0.35 * math.max(average.Magnitude, recent.Magnitude) + 3 then
		return recent.Magnitude < 400 and recent or environment.Vector3.zero
	end
	local point = AimGeometry.posAt(samples, time - 0.025)
	local velocity = point and (current - point) / 0.025 or environment.Vector3.zero
	if velocity.Magnitude > 300 then return environment.Vector3.zero end
	return velocity
end

function AimGeometry.slab(options)
	local near, far = -math.huge, options.distance
	local origin, direction, half = options.origin, options.direction, options.half
	for _, axis in AIM_AXES do
		local position, velocity, radius = origin[axis], direction[axis], half[axis]
		if math.abs(velocity) < 1e-9 then
			if math.abs(position) > radius then return nil end
			continue
		end
		local first, last = (-radius - position) / velocity, (radius - position) / velocity
		if first > last then first, last = last, first end
		near, far = math.max(near, first), math.min(far, last)
		if near > far then return nil end
	end
	if near <= 0 then return nil end
	return near
end

function AimGeometry.rayBox(options)
	return AimGeometry.slab({origin = options.frame:PointToObjectSpace(options.origin),
		direction = options.frame:VectorToObjectSpace(options.direction), half = options.half, distance = options.distance})
end

function AimGeometry.bodyModel(environment, character, fullSize)
	local root = character:FindFirstChild("HumanoidRootPart")
	if not root then return nil end
	local candidates = {}
	for _, child in character:GetChildren() do
		if child:IsA("BasePart") then table.insert(candidates, child); continue end
		if not (child:IsA("Accessory") or child:IsA("Tool")) then continue end
		local handle = child:FindFirstChild("Handle")
		if handle and handle:IsA("BasePart") and handle.Size.Magnitude < 7 then table.insert(candidates, handle) end
	end
	local vector, frame = environment.Vector3, environment.CFrame
	local parts, detached, radius = {}, {}, 0
	local low = vector.new(math.huge, math.huge, math.huge)
	local high = vector.new(-math.huge, -math.huge, -math.huge)
	for _, part in candidates do
		if not part.CanQuery then continue end
		local relative = root.CFrame:ToObjectSpace(part.CFrame)
		local core = part == root or part.Name == "UpperTorso" or part.Name == "LowerTorso" or part.Name == "Torso" or part.Name == "Head"
		local half = part.Size * ((core or fullSize) and 0.5 or 0.43)
		if relative.Position.Magnitude > 7 then
			table.insert(detached, {cf = part.CFrame, half = half})
			continue
		end
		table.insert(parts, {rel = relative, half = half, core = core})
		for _, x in {-1, 1} do
			for _, y in {-1, 1} do
				for _, z in {-1, 1} do
					local point = relative * vector.new(half.X * x, half.Y * y, half.Z * z)
					low = vector.new(math.min(low.X, point.X), math.min(low.Y, point.Y), math.min(low.Z, point.Z))
					high = vector.new(math.max(high.X, point.X), math.max(high.Y, point.Y), math.max(high.Z, point.Z))
					radius = math.max(radius, point.Magnitude)
				end
			end
		end
	end
	if #parts == 0 and #detached == 0 then return nil end
	table.sort(parts, function(first, second) return first.core and not second.core end)
	local coreCount = 0
	for _, part in parts do if part.core then coreCount += 1 end end
	local body = {parts = parts, detached = detached, rot = root.CFrame - root.CFrame.Position, rad = radius + 0.05, nCore = coreCount}
	if #parts > 0 then body.bcf, body.bhalf = frame.new((low + high) * 0.5), (high - low) * 0.5 end
	return body
end

function AimGeometry.hitsBody(environment, options)
	local body, position, origin, direction, distance = options.body, options.position, options.origin, options.direction, options.distance
	local parts = body.parts
	if #parts == 0 then return nil end
	local dx, dy, dz = origin.X - position.X, origin.Y - position.Y, origin.Z - position.Z
	if body.rad then
		local along = -(dx * direction.X + dy * direction.Y + dz * direction.Z)
		if along < -body.rad or along > distance + body.rad then return nil end
		if dx * dx + dy * dy + dz * dz - along * along > body.rad * body.rad then return nil end
	end
	if body.cd ~= direction then
		body.cd = direction
		body.cld = body.rot:VectorToObjectSpace(direction)
		for _, part in parts do part.ld = part.rel:VectorToObjectSpace(body.cld) end
	end
	local localOrigin = body.rot:VectorToObjectSpace(environment.Vector3.new(dx, dy, dz))
	if body.bcf then
		local center, half = body.bcf.Position, body.bhalf
		local relative = environment.Vector3.new(localOrigin.X - center.X, localOrigin.Y - center.Y, localOrigin.Z - center.Z)
		local padded = environment.Vector3.new(half.X + 0.01, half.Y + 0.01, half.Z + 0.01)
		local hit = AimGeometry.slab({origin = relative, direction = body.cld, half = padded, distance = distance})
		if not hit and (math.abs(relative.X) > half.X or math.abs(relative.Y) > half.Y or math.abs(relative.Z) > half.Z) then return nil end
	end
	local coreHit, nearest
	for index, part in parts do
		if index == (body.nCore or 0) + 1 and coreHit then return coreHit, coreHit end
		local point = part.rel:PointToObjectSpace(localOrigin)
		local hit = AimGeometry.slab({origin = point, direction = part.ld, half = part.half, distance = distance})
		if hit then
			nearest = nearest and math.min(nearest, hit) or hit
			if part.core then coreHit = coreHit and math.min(coreHit, hit) or hit end
		end
	end
	return nearest, coreHit
end

function AimGeometry.hitsDetached(body, origin, direction, distance)
	local nearest
	for _, part in body.detached do
		local hit = AimGeometry.rayBox({frame = part.cf, half = part.half, origin = origin, direction = direction, distance = distance})
		if hit then nearest = nearest and math.min(nearest, hit) or hit end
	end
	return nearest
end

local AimMotion = {}

function AimMotion.velocityFit(environment, state, samples, time)
	local cache = state.vfCache
	if cache and cache.h == samples and cache.t == time and cache.n == #samples then return cache.deg, cache.mag end
	local lag, window = state.velLagFit or 0.16, state.velFitWin or 0.6
	local angles, speeds = {}, {}
	for index = #samples, 2, -2 do
		local sample = samples[index]
		if time - sample.t > window then break end
		if sample.t > time + 1e-6 or environment.typeof(sample.v) ~= "Vector3" then continue end
		local x, z = sample.v.X, sample.v.Z
		local speed = math.sqrt(x * x + z * z)
		if speed <= (state.velFitMinV or 30) or speed >= 400 then continue end
		local previous = AimGeometry.at(samples, sample.t - lag)
		local direction = previous and previous.md
		if not direction or direction.X * direction.X + direction.Z * direction.Z <= 0.25 then continue end
		local angle = (math.atan2(z, x) - math.atan2(direction.Z, direction.X) + math.pi) % (2 * math.pi) - math.pi
		table.insert(angles, math.abs(angle))
		table.insert(speeds, speed / math.max(1, previous.ws or 16))
	end
	local degrees, magnitude
	if #angles >= (state.velFitNeed or 8) then
		degrees, magnitude = math.deg(AimCalibration.median(angles)), AimCalibration.median(speeds)
	end
	state.vfCache = {h = samples, t = time, n = #samples, deg = degrees, mag = magnitude}
	return degrees, magnitude
end

function AimMotion.speedFactor(environment, state, samples)
	if #samples < 10 then return 1 end
	local time, ratios = samples[#samples].t, {}
	for index = #samples, 2, -3 do
		local sample = samples[index]
		if time - sample.t >= 1.5 then break end
		local past = sample.t - 0.2 >= samples[1].t and AimGeometry.posAt(samples, sample.t - 0.2) or nil
		local direction = AimGeometry.at(samples, sample.t - state.D)
		local previous = AimGeometry.at(samples, sample.t - state.D - 0.2)
		if not past or not direction or not previous or sample.air then continue end
		if direction.md.Magnitude <= 0.9 or previous.md.Magnitude <= 0.9 or direction.md:Dot(previous.md) <= 0.95 then continue end
		local velocity = (sample.p - past) / 0.2
		local speed = math.sqrt(velocity.X * velocity.X + velocity.Z * velocity.Z)
		local expected = direction.ws * direction.md.Magnitude
		if expected > 4 and speed > 2 then table.insert(ratios, speed / expected) end
	end
	local factor = #ratios >= 5 and math.clamp(AimCalibration.median(ratios), 0.4, 8) or 1
	if state.kFit == true then
		local degrees, magnitude = AimMotion.velocityFit(environment, state, samples, time)
		if degrees and magnitude and degrees < (state.velFitDeg or 25) and magnitude > math.max(state.kFitMin or 1.6, factor * 1.4) then
			factor = math.clamp(magnitude, 0.4, 8)
		end
	end
	return factor
end

function AimMotion.currentFactor(state, samples, time, factor)
	local weight = state.kLocW or 0
	if weight <= 0 then return factor end
	local window = state.kLocWin or 0.25
	local current, previous = AimGeometry.posAt(samples, time), AimGeometry.posAt(samples, time - window)
	if not current or not previous then return factor end
	local x, z = 0, 0
	for index = 0, 4 do
		local sample = AimGeometry.at(samples, time - window + (index + 0.5) * window / 5 - state.D)
		if not sample or sample.air then return factor end
		x += sample.md.X * sample.ws * window / 5
		z += sample.md.Z * sample.ws * window / 5
	end
	local expected = math.sqrt(x * x + z * z)
	if expected < (state.kLocMin or 1.5) then return factor end
	local actual = current - previous
	local ratio = math.sqrt(actual.X * actual.X + actual.Z * actual.Z) / expected
	if ratio >= factor * (state.kLocThr or 0.6) then return factor end
	return factor + (math.max(ratio, 0.15) - factor) * weight
end

function AimMotion.jumpTime(environment, state, samples, time)
	local types, lead = environment.Enum.HumanoidStateType, state.jFlagLead or 0
	local flagged
	for index = #samples, 2, -1 do
		local sample, previous = samples[index], samples[index - 1]
		if time - sample.t >= 0.4 + state.shiftJ() then break end
		if flagged and flagged - sample.t > (state.jFlagWin or 0.15) then break end
		if sample.t > time then continue end
		if sample.jump and not previous.jump and not flagged then
			if lead <= 0 then return sample.t + state.J + state.shiftJ() - time end
			flagged = sample.t
		end
		if sample.st == types.Jumping and previous.st ~= types.Jumping and not previous.air then
			return sample.t + state.J + state.shiftJ() - time
		end
		if sample.st == types.Freefall and sample.jump and not previous.air
			and previous.st ~= types.Jumping and previous.st ~= types.Freefall then
			return sample.t + state.J + state.shiftJ() - time
		end
		if state.ffJump == true and sample.st == types.Freefall and not sample.air and not previous.air
			and (previous.st == types.Running or previous.st == types.RunningNoPhysics or previous.st == types.Landed) then
			return sample.t + state.J + state.shiftJ() - time
		end
	end
	if flagged then return flagged + state.J + state.shiftJ() - lead - time end
	return nil
end

function AimMotion.averageDirection(environment, samples, time, window)
	local x, z, count = 0, 0, 0
	for index = #samples, 1, -1 do
		local sample = samples[index]
		if sample.t > time then continue end
		if time - sample.t > window then break end
		x, z, count = x + sample.md.X, z + sample.md.Z, count + 1
	end
	if count == 0 then return nil end
	return environment.Vector3.new(x / count, 0, z / count)
end

function AimMotion.directionTrust(environment, state, samples, time)
	local total, count = 0, 0
	local vector, types = environment.Vector3, environment.Enum.HumanoidStateType
	for index = #samples, 2, -3 do
		local sample = samples[index]
		if time - sample.t > 0.6 then break end
		local before, after = AimGeometry.posAt(samples, sample.t - 0.3), AimGeometry.posAt(samples, sample.t)
		local expected = AimGeometry.at(samples, sample.t - state.D)
		if not before or not after or not expected or sample.t - 0.3 < samples[1].t then continue end
		local velocity = (after - before) / 0.3
		local actual = vector.new(velocity.X, 0, velocity.Z)
		local direction = vector.new(expected.md.X, 0, expected.md.Z)
		local speed, magnitude, score = actual.Magnitude, direction.Magnitude, nil
		if speed > 6 and magnitude > 0.5 then score = actual.Unit:Dot(direction.Unit) end
		if speed > 6 and magnitude <= 0.1 and not sample.air then score = -0.3 end
		if speed > 6 and magnitude <= 0.1 and sample.air and (sample.st == types.PlatformStanding or sample.st == types.Physics) then score = -0.5 end
		if speed < 1 and magnitude > 0.5 and not sample.air then score = -0.3 end
		if speed < 1 and magnitude <= 0.5 then score = 1 end
		if score then total, count = total + score, count + 1 end
	end
	if count < 6 then return 1 end
	return math.clamp((total / count - 0.15) / 0.6, 0, 1)
end

function AimMotion.estimateDelay(environment, state, samples, time)
	if #samples < 30 or time - samples[1].t < 1.5 then return nil end
	local vector = environment.Vector3
	local velocities, times, moving = {}, {}, 0
	local cursor = math.max(samples[1].t + 0.45, time - 2)
	while cursor <= time - 0.05 do
		local before, after = AimGeometry.posAt(samples, cursor - 0.05), AimGeometry.posAt(samples, cursor + 0.05)
		if before and after then
			local velocity = (after - before) / 0.1
			velocity = vector.new(velocity.X, 0, velocity.Z)
			table.insert(velocities, velocity)
			table.insert(times, cursor)
			if velocity.Magnitude > 3 then moving += 1 end
		end
		cursor += 0.05
	end
	if moving < 6 then return nil end
	local factor, current = state.k or 1, state.D
	local best, bestError, currentError
	for index = 0, 17 do
		local delay, error = 0.05 + index * 0.02, 0
		for sampleIndex, at in times do
			local sample = AimGeometry.at(samples, at - delay)
			if not sample then continue end
			local expected = vector.new(sample.md.X, 0, sample.md.Z) * (sample.ws * factor)
			error += math.min((velocities[sampleIndex] - expected).Magnitude, 20) ^ 2
		end
		if not bestError or error < bestError then best, bestError = delay, error end
		if math.abs(delay - current) < 0.011 then currentError = error end
	end
	return best, bestError, currentError
end

function AimMotion.clusters(environment, state, samples, time)
	local positions = {}
	for index = #samples, 1, -1 do
		if time - samples[index].t > 0.6 then break end
		table.insert(positions, samples[index].p)
	end
	if #positions < 8 then return nil end
	local jumps, reversals, previous = 0, 0, nil
	for index = 2, #positions do
		local delta = positions[index] - positions[index - 1]
		if delta.Magnitude <= 8 then continue end
		jumps += 1
		if previous and delta:Dot(previous) < -0.3 * delta.Magnitude * previous.Magnitude then reversals += 1 end
		previous = delta
	end
	if jumps < 3 or state.clusterRev and reversals < state.clusterRev then return nil end
	local first, second = positions[1], positions[1]
	for _, position in positions do
		if (position - first).Magnitude > (second - first).Magnitude then second = position end
	end
	for _ = 1, 6 do
		local sumFirst, countFirst, sumSecond, countSecond = environment.Vector3.zero, 0, environment.Vector3.zero, 0
		for _, position in positions do
			if (position - first).Magnitude <= (position - second).Magnitude then
				sumFirst, countFirst = sumFirst + position, countFirst + 1
				continue
			end
			sumSecond, countSecond = sumSecond + position, countSecond + 1
		end
		if countFirst > 0 then first = sumFirst / countFirst end
		if countSecond > 0 then second = sumSecond / countSecond end
		state.clusterW = {countFirst / #positions, countSecond / #positions}
	end
	return {{p = first, w = state.clusterW[1]}, {p = second, w = state.clusterW[2]}}
end

function AimMotion.oscillation(environment, state, samples, time)
	local positions = {}
	for index = #samples, 1, -1 do
		local sample = samples[index]
		if sample.t > time then continue end
		if time - sample.t > 0.45 then break end
		table.insert(positions, sample.p)
	end
	if #positions < 8 then return nil end
	local vector, horizontal = environment.Vector3, state.oscXZ ~= false
	local length, low, high = 0, positions[1], positions[1]
	for index = 2, #positions do
		local delta, position = positions[index] - positions[index - 1], positions[index]
		if horizontal then delta = vector.new(delta.X, 0, delta.Z) end
		length += delta.Magnitude
		low = vector.new(math.min(low.X, position.X), math.min(low.Y, position.Y), math.min(low.Z, position.Z))
		high = vector.new(math.max(high.X, position.X), math.max(high.Y, position.Y), math.max(high.Z, position.Z))
	end
	local displacement, range = positions[1] - positions[#positions], high - low
	if horizontal then displacement, range = vector.new(displacement.X, 0, displacement.Z), vector.new(range.X, 0, range.Z) end
	if length <= displacement.Magnitude * 3 + 6 or range.Magnitude <= 2.5 or range.Magnitude >= 12 then return nil end
	if state.oscMinRev then
		local segment, previous, reversals = state.oscSeg or 3, nil, 0
		for index = 1, #positions - segment, segment do
			local delta = positions[index] - positions[index + segment]
			if horizontal then delta = vector.new(delta.X, 0, delta.Z) end
			if delta.Magnitude <= 0.3 then continue end
			if previous and delta:Dot(previous) < -0.3 * delta.Magnitude * previous.Magnitude then reversals += 1 end
			previous = delta
		end
		if reversals < state.oscMinRev then return nil end
	end
	local result = {}
	for index = 1, #positions, math.max(1, math.floor(#positions / 8)) do table.insert(result, positions[index]) end
	return result
end

function AimMotion.repeatTrajectory(samples, time, period, duration)
	local current, previous = AimGeometry.posAt(samples, time), AimGeometry.posAt(samples, time - period)
	if not current or not previous or time - period < samples[1].t then return nil end
	local offset, trajectory, count = current - previous, {}, math.max(2, math.ceil(duration * 60))
	for index = 0, count do
		local elapsed = duration * index / count
		local at = time + elapsed - period
		while at > time do at -= period end
		table.insert(trajectory, {tau = elapsed, p = AimGeometry.posAt(samples, at) + offset})
	end
	return trajectory
end

function AimMotion.findRepeat(environment, state, samples, time)
	if #samples < 30 then return nil end
	local window, minimum = state.repWin or 1, state.repTMin or 0.25
	local maximum = math.min(state.repTMax or 1.6, time - samples[1].t - window)
	if maximum < minimum + 0.05 then return nil end
	local positions, mean = {}, environment.Vector3.zero
	for index = 0, 15 do
		positions[index] = AimGeometry.posAt(samples, time - index * window / 16)
		mean += positions[index]
	end
	mean /= 16
	local variance = 0
	for index = 0, 15 do
		local delta = positions[index] - mean
		variance += delta.X * delta.X + delta.Z * delta.Z
	end
	local amplitude = math.sqrt(variance / 16)
	if amplitude < (state.repAmp or 1.5) then return nil end
	local function errorFor(period)
		local error = 0
		for index = 0, 15 do
			local delta = positions[index] - AimGeometry.posAt(samples, time - index * window / 16 - period)
			error += delta.X * delta.X + delta.Z * delta.Z + delta.Y * delta.Y * 0.2
		end
		return math.sqrt(error / 16)
	end
	local periods, cursor = {}, minimum
	while cursor <= maximum do table.insert(periods, cursor); cursor += 1 / 30 end
	local best, bestError
	for _, period in periods do
		local error = errorFor(period)
		if not bestError or error < bestError then best, bestError = period, error end
	end
	for _, offset in {-1 / 60, 1 / 60} do
		local period = best + offset
		if period < minimum or period > maximum then continue end
		local error = errorFor(period)
		if error < bestError then best, bestError = period, error end
	end
	return best, bestError, amplitude
end

function AimMotion.accelerationFit(environment, state, samples, time, window)
	local sums = {{0, 0, 0}, {0, 0, 0}, {0, 0, 0}}
	local count, sumT, sumHalfT2, sumT2, sumT3, sumT4 = 0, 0, 0, 0, 0, 0
	for index = #samples, 1, -1 do
		local sample = samples[index]
		if sample.t > time then continue end
		local t = sample.t - time
		if t < -window then break end
		local halfT2 = 0.5 * t * t
		count, sumT, sumHalfT2 = count + 1, sumT + t, sumHalfT2 + halfT2
		sumT2, sumT3, sumT4 = sumT2 + t * t, sumT3 + t * halfT2, sumT4 + halfT2 * halfT2
		for axis, value in {sample.p.X, sample.p.Y, sample.p.Z} do
			sums[axis][1] += value
			sums[axis][2] += value * t
			sums[axis][3] += value * halfT2
		end
	end
	if count < (state.caMinN or 6) then return nil end
	local determinant = count * (sumT2 * sumT4 - sumT3 * sumT3)
		- sumT * (sumT * sumT4 - sumT3 * sumHalfT2) + sumHalfT2 * (sumT * sumT3 - sumT2 * sumHalfT2)
	if math.abs(determinant) < 1e-12 then return nil end
	local function solve(values)
		local a, b, c = values[1], values[2], values[3]
		local position = a * (sumT2 * sumT4 - sumT3 * sumT3) - sumT * (b * sumT4 - sumT3 * c)
			+ sumHalfT2 * (b * sumT3 - sumT2 * c)
		local velocity = count * (b * sumT4 - sumT3 * c) - a * (sumT * sumT4 - sumT3 * sumHalfT2)
			+ sumHalfT2 * (sumT * c - b * sumHalfT2)
		local acceleration = count * (sumT2 * c - b * sumT3) - sumT * (sumT * c - b * sumHalfT2)
			+ a * (sumT * sumT3 - sumT2 * sumHalfT2)
		return position / determinant, velocity / determinant, acceleration / determinant
	end
	local px, vx, ax = solve(sums[1])
	local py, vy, ay = solve(sums[2])
	local pz, vz, az = solve(sums[3])
	local vector = environment.Vector3
	local acceleration = vector.new(ax, ay, az)
	if acceleration.Magnitude > (state.caAmax or 900) then acceleration = acceleration.Unit * (state.caAmax or 900) end
	return vector.new(px, py, pz), vector.new(vx, vy, vz), acceleration
end

function AimMotion.accelerationTrajectory(context, state, samples, time, duration)
	local position, velocity, acceleration = AimMotion.accelerationFit(context.environment, state, samples, time, state.caWin or 0.17)
	if not position then return nil end
	local trajectory, elapsed = {{tau = 0, p = position}}, 0
	while elapsed < duration do
		elapsed += 1 / 60
		table.insert(trajectory, {tau = elapsed, p = position + velocity * elapsed + acceleration * (0.5 * elapsed * elapsed)})
	end
	return trajectory
end

function AimMotion.arcTrajectory(environment, samples, time, duration)
	local current, previous = AimGeometry.kinVelocity(environment, samples, time, 0.06), AimGeometry.kinVelocity(environment, samples, time - 0.07, 0.06)
	if not current or not previous or current.Magnitude < 8 or previous.Magnitude < 8 then return nil end
	local cross = previous:Cross(current)
	local sine = cross.Magnitude / (previous.Magnitude * current.Magnitude)
	local cosine = previous.Unit:Dot(current.Unit)
	local turn = math.clamp(math.atan2(sine, cosine) / 0.07, -8, 8)
	local position = AimGeometry.posAt(samples, time) or samples[#samples].p
	local trajectory, speed, direction = {{tau = 0, p = position}}, current.Magnitude, current.Unit
	local axis = cross.Magnitude > 1e-6 and cross.Unit or environment.Vector3.yAxis
	local step, elapsed = 1 / 60, 0
	cosine, sine = math.cos(turn * step), math.sin(turn * step)
	while elapsed < duration do
		elapsed += step
		direction = (direction * cosine + axis:Cross(direction) * sine + axis * axis:Dot(direction) * (1 - cosine)).Unit
		position += direction * speed * step
		table.insert(trajectory, {tau = elapsed, p = position})
	end
	return trajectory
end

function AimMotion.anomaly(state, samples, time)
	if state.anomDetect == false then return nil end
	local last, first = #samples, #samples
	while first > 1 and time - samples[first - 1].t <= 0.6 do first -= 1 end
	if last - first + 1 < 12 then return nil end
	local held, totalHeld = 0, 0
	for index = first + 1, last do
		local elapsed = samples[index].t - samples[index - 1].t
		if elapsed <= 0 then continue end
		local distance = (samples[index].p - samples[index - 1].p).Magnitude
		if distance < 0.001 then held += elapsed; continue end
		if held >= 0.04 and distance > math.max(0.5, held * 8) and distance < held * 60 + 3 then totalHeld += held end
		held = 0
	end
	local cursor, prior, previous, jumps = samples[first].t, nil, nil, 0
	while cursor <= time do
		local current = AimGeometry.posAt(samples, cursor)
		if prior then
			local change = (current - previous - (previous - prior)).Magnitude
			if change > 1.3 and change < 25 then jumps += 1 end
		end
		cursor, prior, previous = cursor + 1 / 60, previous, current
	end
	local duration = samples[last].t - samples[first].t
	if duration <= 0.2 then return nil end
	local average, fraction = (samples[last].p - samples[first].p).Magnitude / duration, totalHeld / duration
	if jumps >= 5 or average > 4 and fraction > 0.35 then return {jumps = jumps, holdFrac = fraction, avg = average} end
	return nil
end

function AimMotion.orbitFit(environment, state, samples, time, duration)
	if state.orbit ~= true or #samples < 8 or time - samples[1].t < 0.65 then return nil end
	local times, xs, zs, previous, distance = {}, {}, {}, nil, 0
	for index = 0, 36 do
		local elapsed = -0.6 + index / 60
		local position = AimGeometry.posAt(samples, time + elapsed)
		if not position then return nil end
		table.insert(times, elapsed)
		table.insert(xs, position.X)
		table.insert(zs, position.Z)
		if previous then distance += math.sqrt((position.X - previous.X) ^ 2 + (position.Z - previous.Z) ^ 2) end
		previous = position
	end
	if distance / 0.6 < 22 then return nil end
	local count, sumT, sumTT, sumX, sumZ, sumTX, sumTZ = #times, 0, 0, 0, 0, 0, 0
	for index, elapsed in times do
		sumT, sumTT, sumX, sumZ = sumT + elapsed, sumTT + elapsed * elapsed, sumX + xs[index], sumZ + zs[index]
		sumTX, sumTZ = sumTX + elapsed * xs[index], sumTZ + elapsed * zs[index]
	end
	local determinant = count * sumTT - sumT * sumT
	if math.abs(determinant) < 1e-9 then return nil end
	local velocityX, velocityZ = (count * sumTX - sumT * sumX) / determinant, (count * sumTZ - sumT * sumZ) / determinant
	local originX, originZ, linearError = (sumX - velocityX * sumT) / count, (sumZ - velocityZ * sumT) / count, 0
	for index, elapsed in times do
		linearError += (originX + velocityX * elapsed - xs[index]) ^ 2 + (originZ + velocityZ * elapsed - zs[index]) ^ 2
	end
	local function fit(turn)
		local matrix = {}
		for row = 1, 6 do matrix[row] = {0, 0, 0, 0, 0, 0, 0} end
		for index, elapsed in times do
			local cosine, sine = math.cos(turn * elapsed), math.sin(turn * elapsed)
			local x, z = {1, elapsed, 0, 0, cosine, -sine}, {0, 0, 1, elapsed, sine, cosine}
			for row = 1, 6 do
				for column = 1, 6 do matrix[row][column] += x[row] * x[column] + z[row] * z[column] end
				matrix[row][7] += x[row] * xs[index] + z[row] * zs[index]
			end
		end
		for column = 1, 6 do
			local pivot = column
			for row = column + 1, 6 do if math.abs(matrix[row][column]) > math.abs(matrix[pivot][column]) then pivot = row end end
			if math.abs(matrix[pivot][column]) < 1e-9 then return nil end
			matrix[column], matrix[pivot] = matrix[pivot], matrix[column]
			for row = 1, 6 do
				if row == column then continue end
				local factor = matrix[row][column] / matrix[column][column]
				if factor == 0 then continue end
				for index = column, 7 do matrix[row][index] -= factor * matrix[column][index] end
			end
		end
		local values, error = {}, 0
		for row = 1, 6 do values[row] = matrix[row][7] / matrix[row][row] end
		for index, elapsed in times do
			local cosine, sine = math.cos(turn * elapsed), math.sin(turn * elapsed)
			local dx = values[1] + values[2] * elapsed + values[5] * cosine - values[6] * sine - xs[index]
			local dz = values[3] + values[4] * elapsed + values[5] * sine + values[6] * cosine - zs[index]
			error += dx * dx + dz * dz
		end
		return values, error
	end
	local best, bestError, bestTurn
	for _, turn in {4.5, 6, 7.5, 9, 11, 13, 16, -4.5, -6, -7.5, -9, -11, -13, -16} do
		local values, error = fit(turn)
		if values and (not bestError or error < bestError) then best, bestError, bestTurn = values, error, turn end
	end
	if not best then return nil end
	local radius, deviation = math.sqrt(best[5] ^ 2 + best[6] ^ 2), math.sqrt(bestError / count)
	if radius < 1.2 or radius > 15 or deviation > 0.6 or bestError > linearError * 0.3 then return nil end
	local height, trajectory = (AimGeometry.posAt(samples, time) or samples[#samples].p).Y, {}
	for index = 0, math.ceil(duration * 60) do
		local elapsed = index / 60
		local cosine, sine = math.cos(bestTurn * elapsed), math.sin(bestTurn * elapsed)
		local position = environment.Vector3.new(best[1] + best[2] * elapsed + best[5] * cosine - best[6] * sine,
			height, best[3] + best[4] * elapsed + best[5] * sine + best[6] * cosine)
		table.insert(trajectory, {tau = elapsed, p = position})
	end
	return trajectory, radius, bestTurn, deviation
end

function AimMotion.jitterAxis(context, state, samples, time, duration)
	local recent = {}
	for index = #samples, 1, -1 do
		local sample = samples[index]
		if sample.t > time then continue end
		if time - sample.t > (state.jitWin or 0.25) then break end
		table.insert(recent, sample)
	end
	local count = #recent
	if count < (state.jitMinN or 8) then return nil end
	local x, z = 0, 0
	for _, sample in recent do x, z = x + sample.p.X, z + sample.p.Z end
	x, z = x / count, z / count
	local xx, xz, zz = 0, 0, 0
	for _, sample in recent do
		local dx, dz = sample.p.X - x, sample.p.Z - z
		xx, xz, zz = xx + dx * dx, xz + dx * dz, zz + dz * dz
	end
	xx, xz, zz = xx / count, xz / count, zz / count
	local sum, determinant = xx + zz, xx * zz - xz * xz
	local root = math.sqrt(math.max(0, sum * sum / 4 - determinant))
	local maximum, minimum = sum / 2 + root, math.max(sum / 2 - root, 0)
	if maximum < (state.jitMinVar or 9) or maximum < minimum * (state.jitRatio or 9) then return nil end
	local vector = context.environment.Vector3
	local axis = math.abs(xz) > 1e-6 and vector.new(maximum - zz, 0, xz) or (xx >= zz and vector.new(1, 0, 0) or vector.new(0, 0, 1))
	axis = axis.Unit
	local previous, sign, reversals = count, 0, 0
	for index = count - 1, 1, -1 do
		local before, after = recent[previous], recent[index]
		local elapsed = after.t - before.t
		if elapsed < 0.02 then continue end
		local velocity = ((after.p.X - before.p.X) * axis.X + (after.p.Z - before.p.Z) * axis.Z) / elapsed
		if math.abs(velocity) > (state.jitMinV or 50) then
			local nextSign = velocity > 0 and 1 or -1
			if sign ~= 0 and nextSign ~= sign then reversals += 1 end
			sign = nextSign
		end
		previous = index
	end
	if reversals < (state.jitMinRev or 2) then return nil end
	local projections = {}
	for _, sample in recent do table.insert(projections, (sample.p.X - x) * axis.X + (sample.p.Z - z) * axis.Z) end
	table.sort(projections)
	local low, high = projections[math.max(1, math.floor(count * 0.05))], projections[math.min(count, math.ceil(count * 0.95))]
	local half = (high - low) / 2
	if half < (state.jitMinHalf or 3) or half > (state.jitMaxHalf or 45) then return nil end
	local center, latest = (low + high) / 2, recent[1]
	local normal = vector.new(-axis.Z, 0, axis.X)
	local perpendicular, floor = (latest.p.X - x) * normal.X + (latest.p.Z - z) * normal.Z, latest.p.Y
	for index = #samples, 1, -1 do
		if time - samples[index].t > (state.jitFloorWin or 1) then break end
		floor = math.min(floor, samples[index].p.Y)
	end
	local velocity = context.environment.typeof(latest.v) == "Vector3" and latest.v.Y or 0
	local height = latest.p.Y
	if state.jitBall ~= false then
		local elapsed = duration or 0.16
		height = math.max(height + velocity * elapsed - 0.5 * (state.G or context.workspace.Gravity) * elapsed * elapsed, floor)
	end
	return {c = vector.new(x + axis.X * center + normal.X * perpendicular, height, z + axis.Z * center + normal.Z * perpendicular),
		u = axis, nv = normal, half = half, rev = reversals, sdPerp = math.sqrt(minimum)}
end

function AimMotion.clampTrajectory(workspace, state, trajectory, parameters)
	if state.kinClamp ~= true or not trajectory or #trajectory < 3 or not parameters then return trajectory end
	local index = 1
	while index < #trajectory do
		local nextIndex = math.min(index + 2, #trajectory)
		local origin = trajectory[index].p
		local direction = trajectory[nextIndex].p - origin
		if direction.Magnitude > 0.001 then
			local hit = workspace:Raycast(origin, direction, parameters)
			if hit then
				local position = hit.Position - direction / direction.Magnitude * (state.kinStandoff or 0.6)
				for rest = index + 1, #trajectory do trajectory[rest].p = position end
				break
			end
		end
		index = nextIndex
	end
	return trajectory
end

function AimMotion.recentSpeed(environment, samples, time, window)
	local maximum = 0
	for index = #samples, 2, -1 do
		local sample = samples[index]
		if time - sample.t > window then break end
		if sample.t > time + 1e-6 then continue end
		local speed
		if environment.typeof(sample.v) == "Vector3" then
			speed = math.sqrt(sample.v.X * sample.v.X + sample.v.Z * sample.v.Z)
		end
		if not speed and sample.t - 0.1 >= samples[1].t then
			local previous = AimGeometry.posAt(samples, sample.t - 0.1)
			if previous then speed = math.sqrt((sample.p.X - previous.X) ^ 2 + (sample.p.Z - previous.Z) ^ 2) / 0.1 end
		end
		if speed and speed < 400 and speed > maximum then maximum = speed end
	end
	return maximum
end

function AimMotion.mode(environment, samples)
	local sample = samples and samples[#samples]
	if not sample then return "std" end
	local types = environment.Enum.HumanoidStateType
	if sample.st == types.PlatformStanding or sample.st == types.Physics or sample.st == types.Seated or sample.st == types.Ragdoll then
		return "nr"
	end
	return "std"
end

function AimMotion.flightLike(context, state, samples, time)
	local sample = samples[#samples]
	if not sample then return false end
	local types = context.environment.Enum.HumanoidStateType
	local function airborne(status)
		return status == types.Freefall or status == types.Jumping or status == types.Flying
			or status == types.PlatformStanding or status == types.Physics
	end
	if not airborne(sample.st) then return false end
	local duration = 0
	for index = #samples, 1, -1 do
		if not airborne(samples[index].st) then break end
		duration = time - samples[index].t
	end
	if duration < (state.caAirT or 0.6) then return false end
	local past, current = AimGeometry.posAt(samples, time - 0.3), AimGeometry.posAt(samples, time)
	if not past or not current or (current - past).Magnitude / 0.3 < (state.caMinSpd or 28) then return false end
	local gravity, count, ballistic = state.G or context.workspace.Gravity, 0, 0
	for index = 0, 10 do
		local at = time - 0.05 - index * 0.05
		if at - 0.05 < time - duration then break end
		local before, middle, after = AimGeometry.posAt(samples, at - 0.05), AimGeometry.posAt(samples, at), AimGeometry.posAt(samples, at + 0.05)
		if not before or not middle or not after then continue end
		local acceleration = (after.Y - 2 * middle.Y + before.Y) / 0.0025000000000000005
		count += 1
		if math.abs(acceleration + gravity) < gravity * (state.caBallTol or 0.35) then ballistic += 1 end
	end
	return count >= 6 and ballistic / count < (state.caBallFrac or 0.35)
end

function AimMotion.trajectoryAt(trajectory, time)
	if time <= 0 then return trajectory[1].p end
	for index = 2, #trajectory do
		local current, previous = trajectory[index], trajectory[index - 1]
		if current.tau < time then continue end
		return previous.p:Lerp(current.p, (time - previous.tau) / math.max(1e-6, current.tau - previous.tau))
	end
	return trajectory[#trajectory].p
end

function AimMotion.despike(environment, state, samples)
	if state.spikeOn ~= true or #samples < 4 then return samples end
	local cache = state.spikeCache
	if cache and cache.src == samples and cache.n == #samples and cache.t == samples[#samples].t then return cache.view end
	local threshold, duration, slack = state.spikeJump or 6, state.spikeDur or 0.1, state.spikeSlack or 40
	local spikes, view, segment, index, changed = {}, {samples[1]}, 1, 2, false
	while index <= #samples do
		local sample, count = samples[index], #view
		local previous, anchor = view[count], view[math.max(segment, count - 6)]
		local velocity = previous.t - anchor.t > 0.001 and (previous.p - anchor.p) / (previous.t - anchor.t) or environment.Vector3.zero
		local delta = math.max(sample.t - previous.t, 1 / 240)
		if (sample.p - (previous.p + velocity * delta)).Magnitude <= threshold + slack * delta then
			table.insert(view, sample)
			index += 1
			continue
		end
		local recovery, nextIndex = nil, index + 1
		while nextIndex <= #samples and samples[nextIndex].t - sample.t <= duration do
			local elapsed = math.max(samples[nextIndex].t - previous.t, 1 / 240)
			if (samples[nextIndex].p - (previous.p + velocity * elapsed)).Magnitude <= threshold + slack * elapsed then
				recovery = nextIndex
				break
			end
			nextIndex += 1
		end
		if recovery then
			table.insert(spikes, sample.t)
			index, changed = recovery, true
			continue
		end
		if nextIndex > #samples then
			local recent = 0
			for _, time in spikes do if samples[#samples].t - time < (state.spikeMem or 2) then recent += 1 end end
			if recent >= (state.spikeNeed or 1) then changed = true; break end
			if (sample.p - previous.p).Magnitude > 60 then view, changed = {}, true end
			segment = #view + 1
			for rest = index, #samples do table.insert(view, samples[rest]) end
			break
		end
		if (sample.p - previous.p).Magnitude > 60 then view, changed = {}, true end
		segment = #view + 1
		table.insert(view, sample)
		index += 1
	end
	local result = changed and view or samples
	if #result < 2 then result = samples end
	state.spikeCache = {src = samples, n = #samples, t = samples[#samples].t, view = result}
	return result
end

function AimMotion.velocityTrajectory(context, state, samples, time, duration, parameters, fit)
	local environment, workspace = context.environment, context.workspace
	local vector, types = environment.Vector3, environment.Enum.HumanoidStateType
	local sample = AimGeometry.at(samples, time) or samples[#samples]
	local position = AimGeometry.posAt(samples, time) or sample.p
	local velocity = environment.typeof(sample.v) == "Vector3" and sample.v
		or AimGeometry.kinVelocity(environment, samples, time, 0.08) or vector.zero
	local x, y, z = velocity.X, velocity.Y, velocity.Z
	local speed = math.sqrt(x * x + z * z)
	local turn, lag, accelerationWeight = state.velOm or 1.2, state.velLag or 0.17, state.velAcc or 0.5
	if fit then
		turn, lag, accelerationWeight = state.velOmFit or 20, state.velLagFit or 0.16, state.velAccFit or 0
		if state.velKinScale == true and speed > 1 then
			local _, index = AimGeometry.at(samples, time)
			local distance, expected = 0, 0
			index = index or #samples
			while index > 1 and time - samples[index - 1].t <= (state.velKinWin or 0.3) do
				local previous, current = samples[index - 1], samples[index]
				local dx, dz = current.p.X - previous.p.X, current.p.Z - previous.p.Z
				distance += math.sqrt(dx * dx + dz * dz)
				if environment.typeof(previous.v) == "Vector3" then
					expected += math.sqrt(previous.v.X ^ 2 + previous.v.Z ^ 2) * (current.t - previous.t)
				end
				index -= 1
			end
			if expected > 5 then
				local scale = math.clamp(distance / expected, state.velKinLo or 0.6, state.velKinHi or 1.15)
				x, z, speed = x * scale, z * scale, speed * scale
			end
		end
	end
	local acceleration, previous = 0, AimGeometry.at(samples, time - 0.05)
	if accelerationWeight ~= 0 and previous and previous ~= sample and sample.t > previous.t + 0.01 then
		local prior = environment.typeof(previous.v) == "Vector3" and previous.v
			or AimGeometry.kinVelocity(environment, samples, previous.t, 0.08)
		if prior then
			acceleration = math.clamp((speed - math.sqrt(prior.X ^ 2 + prior.Z ^ 2)) / (sample.t - previous.t), -300, 300)
				* accelerationWeight
		end
	end
	local flying = AimMotion.mode(environment, samples) == "nr" or AimMotion.flightLike(context, state, samples, time)
	local airborne = not flying and (sample.st == types.Freefall or sample.st == types.Jumping or sample.air or math.abs(y) > 8)
	local floor
	local function findFloor()
		local hit = workspace:Raycast(position, vector.new(0, -60, 0), parameters)
		floor = hit and hit.Position.Y + (sample.hh or 2) + 1 or nil
	end
	if airborne then findFloor() end
	local hop
	if state.velHop ~= false and not flying and environment.typeof(sample.v) == "Vector3" then
		local _, last = AimGeometry.at(samples, time)
		last = last or #samples
		for index = last, 2, -1 do
			local landed = samples[index]
			if time - landed.t > (state.velHopWin or 0.35) then break end
			if landed.st ~= types.Landed or samples[index - 1].st == types.Landed then continue end
			local jumped, flagged = false, state.velHopFlag == false
			for nextIndex = index, last do
				local currentVelocity = samples[nextIndex].v
				if environment.typeof(currentVelocity) == "Vector3" and currentVelocity.Y > 20 then jumped = true; break end
			end
			if not flagged then
				for previousIndex = last, 1, -1 do
					local current = samples[previousIndex]
					if current.t < landed.t - 0.3 then break end
					if current.jump then flagged = true; break end
				end
			end
			if not jumped and flagged then hop = landed.t + (state.velHopLag or 0.2) - time end
			break
		end
	end
	local gravity, angularSpeed, direction = state.G or workspace.Gravity, 0, nil
	if fit and state.velExtK and state.velExtK > 0 then
		local window = state.velExtWin or 0.1
		local current, past = AimGeometry.at(samples, time), AimGeometry.at(samples, time - window)
		if current and past and current.md.X ^ 2 + current.md.Z ^ 2 > 0.25 and past.md.X ^ 2 + past.md.Z ^ 2 > 0.25 then
			direction = math.atan2(current.md.Z, current.md.X)
			local difference = (direction - math.atan2(past.md.Z, past.md.X) + math.pi) % (2 * math.pi) - math.pi
			angularSpeed = math.clamp(difference / window, -(state.velExtMax or 15), state.velExtMax or 15) * state.velExtK
		end
	end
	local trajectory, elapsed, px, py, pz = {{tau = 0, p = position}}, 0, position.X, position.Y, position.Z
	local step = 1 / 60
	while elapsed < duration do
		elapsed += step
		if turn > 0 and speed > 1 then
			local history = AimGeometry.at(samples, math.min(time + elapsed - lag, time))
			local movement = history and history.md
			if movement and movement.X ^ 2 + movement.Z ^ 2 > 0.01 then
				local angle, target = math.atan2(z, x), math.atan2(movement.Z, movement.X)
				if direction and elapsed > lag then target = direction + angularSpeed * (elapsed - lag) end
				local difference = (target - angle + math.pi) % (2 * math.pi) - math.pi
				angle += math.clamp(difference, -turn * step, turn * step)
				x, z = math.cos(angle) * speed, math.sin(angle) * speed
			end
		end
		if acceleration ~= 0 and speed > 1 then
			local nextSpeed = math.max(0, speed + acceleration * step)
			x, z, speed = x / speed * nextSpeed, z / speed * nextSpeed, nextSpeed
		end
		if hop and elapsed >= hop then
			y, hop = state.velHopV or 46, nil
			if not airborne then findFloor(); airborne = true end
		end
		if airborne then y -= gravity * step end
		px, py, pz = px + x * step, py + y * step, pz + z * step
		if floor and py < floor then py, y = floor, 0 end
		table.insert(trajectory, {tau = elapsed, p = vector.new(px, py, pz)})
	end
	if flying then return trajectory end
	return AimMotion.clampTrajectory(workspace, state, trajectory, parameters)
end

function AimMotion.arcVelocity(environment, samples, time, position, velocity)
	local vector = environment.Vector3
	local horizontal = vector.new(velocity.X, 0, velocity.Z)
	local before, middle = AimGeometry.posAt(samples, time - 0.07), AimGeometry.posAt(samples, time - 0.035)
	if not before or not middle or time - 0.07 < samples[1].t then return horizontal, horizontal.Magnitude, 0 end
	local ax, az, bx, bz, cx, cz = before.X, before.Z, middle.X, middle.Z, position.X, position.Z
	local denominator = 2 * (ax * (bz - cz) + bx * (cz - az) + cx * (az - bz))
	if math.abs(denominator) <= 1e-4 then return horizontal, horizontal.Magnitude, 0 end
	local centerX = ((ax * ax + az * az) * (bz - cz) + (bx * bx + bz * bz) * (cz - az)
		+ (cx * cx + cz * cz) * (az - bz)) / denominator
	local centerZ = ((ax * ax + az * az) * (cx - bx) + (bx * bx + bz * bz) * (ax - cx)
		+ (cx * cx + cz * cz) * (bx - ax)) / denominator
	local radius = math.sqrt((cx - centerX) ^ 2 + (cz - centerZ) ^ 2)
	if radius <= 0.5 or radius >= 150 then return horizontal, horizontal.Magnitude, 0 end
	local angle = math.atan2(cz - centerZ, cx - centerX) - math.atan2(bz - centerZ, bx - centerX)
	if angle > math.pi then angle -= 2 * math.pi end
	if angle < -math.pi then angle += 2 * math.pi end
	local turn = math.clamp(angle / 0.035, -40, 40)
	local tangent = vector.new(-(cz - centerZ), 0, cx - centerX) * turn
	return tangent, tangent.Magnitude, turn
end

function AimMotion.simulate(context, state, samples, options)
	local environment, workspace = context.environment, context.workspace
	local vector, types = environment.Vector3, environment.Enum.HumanoidStateType
	local time, delay, kind, duration = options.time, options.delay, options.kind, options.duration
	local factor, parameters, jumps = options.factor, options.parameters, options.jumps
	if kind == "vel" or kind == "velf" then
		return AimMotion.velocityTrajectory(context, state, samples, time, duration, parameters, kind == "velf")
	end
	local sample = AimGeometry.at(samples, time) or samples[#samples]
	local position = AimGeometry.posAt(samples, time) or sample.p
	local velocity = AimGeometry.kinVelocity(environment, samples, time, 0.08) or vector.zero
	local step = 1 / 60
	if kind == "fly" or kind == "mdv" or kind == "arc" then
		local trajectory, elapsed = {{tau = 0, p = position}}, 0
		local horizontal = vector.new(velocity.X, 0, velocity.Z)
		local speed, turn = horizontal.Magnitude, 0
		if kind == "arc" then horizontal, speed, turn = AimMotion.arcVelocity(environment, samples, time, position, velocity) end
		while elapsed < duration do
			elapsed += step
			if kind == "fly" then
				table.insert(trajectory, {tau = elapsed, p = position + velocity * elapsed})
				continue
			end
			if kind == "mdv" then
				local history = AimGeometry.at(samples, math.min(time + elapsed - delay, time))
				local direction = history and vector.new(history.md.X, 0, history.md.Z)
				if direction and direction.Magnitude > 0.1 then horizontal = direction.Unit * speed end
			end
			if kind == "arc" then
				local cosine, sine = math.cos(turn * step), math.sin(turn * step)
				horizontal = vector.new(horizontal.X * cosine - horizontal.Z * sine, 0, horizontal.X * sine + horizontal.Z * cosine)
			end
			position += horizontal * step + vector.new(0, velocity.Y * step, 0)
			table.insert(trajectory, {tau = elapsed, p = position})
		end
		if AimMotion.mode(environment, samples) == "nr" then return trajectory end
		return AimMotion.clampTrajectory(workspace, state, trajectory, parameters)
	end
	local horizontal, vertical, gravity = vector.new(velocity.X, 0, velocity.Z), velocity.Y, state.G or workspace.Gravity
	local height, climbing = sample.hh or 2, sample.st == types.Climbing
	local floor = workspace:Raycast(position, vector.new(0, -(height + 6), 0), parameters)
	local groundDistance = floor and position.Y - floor.Position.Y or nil
	if state.riseFix == true and not climbing and vertical > 4 and (sample.st == types.Freefall or sample.st == types.Jumping) then
		local minimum, minimumTime = math.huge, nil
		for index = #samples, 1, -1 do
			local history = samples[index]
			if history.t > time then continue end
			if time - history.t > 0.4 then break end
			minimum = math.min(minimum, history.p.Y)
		end
		for index = #samples, 1, -1 do
			local history = samples[index]
			if history.t > time then continue end
			if time - history.t > 0.4 then break end
			if history.p.Y <= minimum + 0.15 then minimumTime = history.t; break end
		end
		local elapsed = minimumTime and time - minimumTime or 1
		if elapsed < 0.35 and position.Y - minimum > 0.3 then vertical = math.max(vertical, (sample.jp or 50) - gravity * elapsed) end
	end
	local airborne = (sample.air or math.abs(vertical) > 8 or not floor) and not climbing
	if groundDistance and groundDistance > height + 2.2 then airborne = true end
	if state.jForceTmp and not sample.air and not climbing and floor then vertical, airborne = 0, false end
	if airborne and state.airFix ~= false and sample.air and floor and groundDistance and groundDistance <= height + 2.2
		and math.abs(vertical) < (state.airFixVy or 2.5)
		and (sample.st == types.Running or sample.st == types.RunningNoPhysics or sample.st == types.Landed) then airborne = false end
	if airborne and not climbing then
		local valid, count, sumT, sumTT, sumY, sumTY = true, 0, 0, 0, 0, 0
		for index = #samples, 1, -1 do
			local history = samples[index]
			if history.t > time then continue end
			local elapsed = history.t - time
			if elapsed < -0.12 then break end
			if not history.air and math.abs(elapsed) > 0.02 then valid = false; break end
			local adjusted = history.p.Y + 0.5 * gravity * elapsed * elapsed
			count, sumT, sumTT = count + 1, sumT + elapsed, sumTT + elapsed * elapsed
			sumY, sumTY = sumY + adjusted, sumTY + elapsed * adjusted
		end
		local denominator = count * sumTT - sumT * sumT
		if valid and count >= 4 and math.abs(denominator) > 1e-9 then
			local fittedVelocity = (count * sumTY - sumT * sumY) / denominator
			local fittedHeight = (sumY - fittedVelocity * sumT) / count
			if math.abs(fittedVelocity) < 120 and math.abs(fittedHeight - position.Y) < 3 then
				position, vertical = vector.new(position.X, fittedHeight, position.Z), fittedVelocity
			end
		end
	end
	local groundOffset = groundDistance and not airborne and groundDistance or height + 1
	local jumpAt, landAt, reJumpAt, suppressFalling
	if state.airV2 and jumps and kind ~= "cv" and not climbing and airborne then
		local jumpDelay, landExtra = state.J + state.shiftJ(), state.landExtra or 0
		local start = time - jumpDelay - 0.03 - landExtra
		local first, found = #samples, false
		while first > 2 and samples[first - 1].t >= start do first -= 1 end
		for index = math.max(first, 2), #samples do
			local current, previous = samples[index], samples[index - 1]
			if current.t > time then break end
			local eventTime = math.max(0, current.t + jumpDelay - time)
			if (current.st == types.Landed or current.st == types.Running or current.st == types.RunningNoPhysics)
				and (previous.st == types.Freefall or previous.st == types.Jumping) then
				if not landAt and not reJumpAt then landAt = math.max(0, current.t + jumpDelay + landExtra - time) end
				found = true
				continue
			end
			if current.st == types.Jumping and previous.st ~= types.Jumping and not reJumpAt and vertical < 15 then
				found, reJumpAt = true, math.max(eventTime, landAt and landAt + step or 0)
			end
		end
		if not found and (sample.st == types.Running or sample.st == types.RunningNoPhysics or sample.st == types.Landed)
			and math.abs(vertical) < 6 then vertical, airborne, suppressFalling = 0, false, true end
	end
	if jumps and kind ~= "cv" and not climbing then
		local jump = AimMotion.jumpTime(environment, state, samples, time)
		if jump and state.jShiftTmp then jump += state.jShiftTmp end
		jump = jump or state.jForceTmp
		if jump and jump >= 0 and not airborne then jumpAt = jump end
		if jump and jump < 0 and jump > -0.22 then
			local predicted = (sample.jp or 50) - gravity * -jump
			if vertical < predicted then vertical, airborne = predicted, true end
		end
	end
	local trajectory, directionCache = {{tau = 0, p = position}}, kind == "mds" and {} or nil
	local climbFix, elapsed, stepIndex = climbing and state.climbFix == true, 0, 0
	if climbFix then horizontal *= 0.2 end
	while elapsed < duration do
		elapsed, stepIndex = elapsed + step, stepIndex + 1
		if climbFix then
			local history = AimGeometry.at(samples, math.min(time + elapsed - delay, time))
			if history and history.md.Magnitude < 0.1 then vertical = 0 end
		end
		if kind ~= "cv" and not climbing then
			local historyTime = math.min(time + elapsed - delay, time)
			local history = AimGeometry.at(samples, historyTime)
			if history then
				local direction = history.md
				if directionCache then
					local key = math.floor(historyTime * 60 + 0.5)
					direction = directionCache[key] or AimMotion.averageDirection(environment, samples, historyTime, state.mdsW or 0.35) or direction
					directionCache[key] = direction
				end
				local target = vector.new(direction.X, 0, direction.Z) * (history.ws * factor)
				local blend = 1
				if state.gndLag == true then blend = math.min(1, step / (state.gndT or 0.06)) end
				if airborne and state.airLag then blend = math.min(1, step / state.airT) end
				if blend == 1 then horizontal = target end
				if blend ~= 1 then horizontal += (target - horizontal) * blend end
			end
		end
		if landAt and airborne and elapsed >= landAt and vertical <= 0 then
			if state.rehopTmp then vertical, airborne, suppressFalling = sample.jp or 50, true, false
			else vertical, airborne, suppressFalling = 0, false, true end
			landAt = nil
		end
		if reJumpAt and elapsed >= reJumpAt then vertical, airborne, suppressFalling, reJumpAt, jumpAt = sample.jp or 50, true, false, nil, nil end
		if jumpAt and not airborne and elapsed >= jumpAt then vertical, airborne, jumpAt = sample.jp or 50, true, nil end
		local displacement = horizontal * step
		if displacement.Magnitude > 1e-4 and stepIndex % 2 == 0 then
			local hit = workspace:Raycast(position + vector.new(0, -0.5, 0), displacement.Unit * (displacement.Magnitude * 2 + 1.2), parameters)
			if hit and math.abs(hit.Normal.Y) < 0.5 then
				local normal = vector.new(hit.Normal.X, 0, hit.Normal.Z)
				if normal.Magnitude > 0.001 then
					normal = normal.Unit
					local into = horizontal:Dot(normal)
					if into < 0 then horizontal -= normal * into; displacement = horizontal * step end
				end
			end
		end
		local nextY = position.Y
		local wasAirborne = airborne
		if climbing then nextY += vertical * step end
		if not climbing and airborne then
			vertical -= gravity * step
			nextY += vertical * step
			if vertical < 0 then
				local hit = workspace:Raycast(vector.new(position.X + displacement.X, position.Y, position.Z + displacement.Z),
					vector.new(0, nextY - position.Y - groundOffset - 0.3, 0), parameters)
				if hit then
					nextY, airborne, vertical = hit.Position.Y + groundOffset, false, 0
					if state.rehopTmp then vertical, airborne = sample.jp or 50, true end
				end
			end
		end
		if not climbing and not wasAirborne and stepIndex % 3 == 0 then
			local hit = workspace:Raycast(vector.new(position.X + displacement.X, position.Y + 1.5, position.Z + displacement.Z),
				vector.new(0, -(groundOffset + 4), 0), parameters)
			if hit then nextY = position.Y + math.clamp(hit.Position.Y + groundOffset - position.Y, -1.5, 1.5) end
			if not hit and not suppressFalling then vertical, airborne = 0, true end
		end
		position = vector.new(position.X + displacement.X, nextY, position.Z + displacement.Z)
		table.insert(trajectory, {tau = elapsed, p = position})
	end
	return trajectory
end

function AimMotion.hypotheses(context, state, samples, options)
	local environment = context.environment
	local vector, time, duration, parameters = environment.Vector3, options.time, options.duration, options.parameters
	state.jShiftTmp, state.jForceTmp = nil, nil
	local delay, untrusted = state.D, false
	if state.trustScale ~= false and state.useTrust ~= false then
		untrusted = AimMotion.directionTrust(environment, state, samples, time) < (state.trustScaleT or 0.6)
	end
	if state.estDOn == true then
		local estimated, error, current = AimMotion.estimateDelay(environment, state, samples, time)
		if estimated and current and error < current * (state.estDGain or 0.8) then delay = estimated end
		state.lastDD = delay
	end
	delay = state.dFix or delay
	if state.pdUse == true and state.pdOverride then delay = state.pdOverride end
	local function errorFor(kind, fallback)
		local value = state.err[kind]
		if state.airV2 then value = state.err["W" .. kind] or value end
		return value or fallback
	end
	local trajectories = {}
	local factor = AimMotion.currentFactor(state, samples, time, state.k or 1)
	local function add(kind, sampleDelay, error, weight, jumps)
		local scale = state.modern == false and 0.8 or (state.hpScale or 1.6)
		if state.modern ~= false and samples[#samples].air then scale = state.hpScaleAir or 0.8 end
		if untrusted then scale = state.hpScaleLie or 0.8 end
		local model = kind == "cv" and "cv" or kind == "mdS" and "mds" or "md"
		local trajectory = AimMotion.simulate(context, state, samples, {time = time, delay = sampleDelay, kind = model,
			duration = duration, factor = factor, parameters = parameters, jumps = jumps})
		table.insert(trajectories, {kind = kind, w = weight * math.exp(-(error * error) / scale), traj = trajectory})
	end
	add("md", delay, errorFor("md"), state.hpMd or 1.2, true)
	add("mdE", delay - 0.05, errorFor("mdE"), state.hpEL or 0.8, true)
	add("mdL", delay + 0.05, errorFor("mdL"), state.hpEL or 0.8, true)
	if state.hpMdS and state.hpMdS > 0 then add("mdS", delay, errorFor("mdS", 0.8), state.hpMdS, true) end
	add("cv", 0, errorFor("cv"), state.hpCv or 0.7, false)
	if state.dWide ~= false and state.modern ~= false and not untrusted then
		add("mdL", delay + 0.12, errorFor("mdL"), state.dWideW1 or 0.3, true)
		add("mdL", delay + 0.25, errorFor("mdL"), state.dWideW2 or 0.15, true)
	end
	if state.dEarly ~= false and state.modern ~= false and delay > 0.11 and not untrusted then
		add("mdE", delay - 0.1, errorFor("mdE"), state.dEarlyW or 0.15, true)
	end
	if state.rehopW then
		local jumps, jumping = 0, environment.Enum.HumanoidStateType.Jumping
		for index = #samples, 2, -1 do
			if time - samples[index].t > (state.rehopT or 2.5) then break end
			if samples[index].st == jumping and samples[index - 1].st ~= jumping then jumps += 1 end
		end
		state.lastJumps = jumps
		if jumps >= (state.rehopN or 2) then
			state.rehopTmp = true
			pcall(add, "mdH", delay, errorFor("md"), state.rehopW, true)
			state.rehopTmp = nil
		end
	end
	local airDuration = 0
	for index = #samples, 1, -1 do
		if not samples[index].air then break end
		airDuration = time - samples[index].t
	end
	local scale = state.hpScale2 or 0.8
	local function addModel(kind, sampleDelay, weight, error, better)
		local trajectory = AimMotion.simulate(context, state, samples, {time = time, delay = sampleDelay, kind = kind,
			duration = duration, factor = 1, parameters = parameters, jumps = false})
		table.insert(trajectories, {kind = kind, w = weight * math.exp(-(error * error) / scale), traj = trajectory, better = better})
	end
	addModel("fly", 0, airDuration > 1.2 and 1.4 or 0.35, errorFor("fly", 1.4))
	local velocity = AimGeometry.kinVelocity(environment, samples, time, 0.08) or vector.zero
	local fast = vector.new(velocity.X, 0, velocity.Z).Magnitude > 22
	addModel("mdv", delay, fast and 1 or 0.3, errorFor("mdv", 1.4))
	addModel("arc", 0, fast and 1 or 0.3, errorFor("arc", 1.4))
	if state.velOn ~= false then
		local sample = AimGeometry.at(samples, time) or samples[#samples]
		local current = environment.typeof(sample.v) == "Vector3" and sample.v or velocity
		local speed = vector.new(current.X, 0, current.Z).Magnitude
		if state.fastWin then speed = math.max(speed, AimMotion.recentSpeed(environment, samples, time, state.fastWin)) end
		if speed > (state.velMin or 30) then
			addModel("vel", 0, state.hpVel or 1.2, errorFor("vel", 1.4))
			if state.velF ~= false then
				addModel("velf", 0, state.hpVelF or 1.2, errorFor("velf", 1.4), errorFor("velf", 9) < errorFor("vel", 9))
			end
		end
	end
	local position = AimGeometry.posAt(samples, time) or samples[#samples].p
	if fast or state.stopAll == true and vector.new(velocity.X, 0, velocity.Z).Magnitude > 6 and not samples[#samples].air then
		local stopWeight, halfWeight
		if fast then
			stopWeight = 0.8 * math.exp(-errorFor("stop", 2) ^ 2 / scale)
			halfWeight = 0.8 * math.exp(-errorFor("half", 1.5) ^ 2 / scale)
		end
		if not fast then
			stopWeight = 1.2 * math.exp(-(errorFor("md") ^ 2) / 0.8) * (state.stopW or 0.1)
			halfWeight = stopWeight
		end
		table.insert(trajectories, {kind = "stop", w = stopWeight, traj = {{tau = 0, p = position}, {tau = duration, p = position}}})
		local half = {}
		for index = 0, math.ceil(duration * 60) do
			local elapsed = index / 60
			table.insert(half, {tau = elapsed, p = position + velocity * (elapsed * 0.5)})
		end
		table.insert(trajectories, {kind = "half", w = halfWeight, traj = half})
	end
	local last, types = samples[#samples], environment.Enum.HumanoidStateType
	local jump = AimMotion.jumpTime(environment, state, samples, time)
	if state.ffgJump == true and last.st == types.Freefall and not last.air and not jump then
		local index = #samples
		while index > 1 and samples[index - 1].st == types.Freefall and not samples[index - 1].air do index -= 1 end
		if time - samples[index].t < (state.ffgMax or 0.3) then
			for _, variant in {{0, 0.5}, {0.05, 0.45}, {0.1, 0.35}, {0.2, 0.2}} do
				state.jForceTmp = variant[1]
				add("mdJa", delay, errorFor("md"), variant[2] * (state.ffgW or 1), true)
			end
			state.jForceTmp = nil
		end
	end
	if state.jumpAny == true and not jump and not last.air and last.st ~= types.Climbing then
		local weight = state.jumpAnyW or 0.1
		state.jForceTmp = 0.02
		add("mdJa", delay, errorFor("md"), weight, true)
		state.jForceTmp = 0.1
		add("mdJa", delay, errorFor("md"), weight * 0.7, true)
		state.jForceTmp = nil
	end
	if jump then
		add("mdNJ", delay, errorFor("md"), state.njW or 0.4, false)
		if state.jVar ~= false and not last.air then
			local variants = {{-0.1, "mdJe", 0.6}, {0.1, "mdJl", 0.45}}
			if state.jVarW ~= false then
				local multiplier = state.jvMul or 1
				variants = {{-0.18, "mdJe", 0.35 * multiplier * (state.jvEarly or 1)},
					{-0.09, "mdJe", 0.55 * multiplier * (state.jvEarly or 1)},
					{0.09, "mdJl", 0.45 * multiplier}, {0.18, "mdJl", 0.25 * multiplier}}
			end
			for _, variant in variants do
				state.jShiftTmp = variant[1]
				add(variant[2], delay, errorFor("md"), variant[3], true)
			end
			state.jShiftTmp = nil
		end
	end
	if state.airV2 and AimMotion.mode(environment, samples) ~= "nr" then
		local base = trajectories[1].traj
		for _, hypothesis in trajectories do
			if hypothesis.kind ~= "mdv" and hypothesis.kind ~= "arc" and hypothesis.kind ~= "stop" and hypothesis.kind ~= "half" then continue end
			local combined = {}
			for index = 0, math.ceil(duration * 60) do
				local elapsed = index / 60
				local point = AimMotion.trajectoryAt(hypothesis.traj, elapsed)
				table.insert(combined, {tau = elapsed, p = vector.new(point.X, AimMotion.trajectoryAt(base, elapsed).Y, point.Z)})
			end
			hypothesis.traj = combined
		end
	end
	local clusters = AimMotion.clusters(environment, state, samples, time)
	for index, cluster in clusters or {} do
		table.insert(trajectories, {kind = "cl" .. index, w = 1.5 * cluster.w,
			traj = {{tau = 0, p = cluster.p}, {tau = duration, p = cluster.p}}})
	end
	local oscillation = AimMotion.oscillation(environment, state, samples, time)
	if oscillation then
		state.oscMode = environment.os.clock()
		for index, point in oscillation do
			table.insert(trajectories, {kind = "osc" .. index, w = 1.6 / #oscillation,
				traj = {{tau = 0, p = point}, {tau = duration, p = point}}})
		end
	end
	local repeated = state.repInfo
	if state.repOn ~= false and repeated and math.abs(time - repeated.tEnd) < 0.35 and repeated.fit < (state.repFitMax or 1.2) then
		local trajectory = AimMotion.repeatTrajectory(samples, time, repeated.T, duration)
		if trajectory then
			local error = errorFor("rep", 3)
			table.insert(trajectories, {kind = "rep", w = (state.repW or 1.2) * math.exp(-(error * error) / scale), traj = trajectory})
		end
	end
	local total, kept, keptWeight = 0, {}, 0
	for _, hypothesis in trajectories do total += hypothesis.w end
	for _, hypothesis in trajectories do
		hypothesis.w /= math.max(total, 1e-6)
		if hypothesis.w < 0.03 then continue end
		table.insert(kept, hypothesis)
		keptWeight += hypothesis.w
	end
	for _, hypothesis in kept do hypothesis.w /= math.max(keptWeight, 1e-6) end
	return kept
end

function AimMotion.backtest(context, state, history, parameters)
	local environment = context.environment
	local samples = AimMotion.despike(environment, state, history)
	if #samples < 20 then return end
	local time, mode = samples[#samples].t, AimMotion.mode(environment, samples)
	local latency = math.clamp((mode == "nr" and state.Lnr or state.L) + state.shiftL(), 0.08, 0.45)
	local start = time - latency
	if start - 0.2 < samples[1].t then return end
	local actual = AimGeometry.posAt(samples, time)
	local previous = AimGeometry.posAt(samples, start)
	local velocity = AimGeometry.kinVelocity(environment, samples, start, 0.08) or environment.Vector3.zero
	local airborne = false
	for index = #samples, 1, -1 do
		if samples[index].t < start - 0.1 then break end
		if samples[index].air then airborne = true; break end
	end
	local factor = AimMotion.currentFactor(state, samples, start, state.k or 1)
	local kinds = {"md", "cv", "mdE", "mdL", "fly", "mdv", "arc", "stop", "half", "mdS"}
	if state.velOn ~= false then table.insert(kinds, "vel"); table.insert(kinds, "velf") end
	local errors, movementHeight = {}, nil
	local function yieldIfNeeded()
		if state.btSlice and coroutine.isyieldable() and environment.os.clock() - (state.btT or 0) > (state.btBudget or 0.0006) then coroutine.yield() end
	end
	for _, kind in kinds do
		local delay = (kind == "md" or kind == "mdv" or kind == "mdS") and state.D
			or kind == "mdE" and state.D - 0.05 or kind == "mdL" and state.D + 0.05 or 0
		local prediction
		if kind == "stop" then prediction = previous end
		if kind == "half" then prediction = previous + velocity * (latency * 0.5) end
		if not prediction then
			local model = (kind == "cv" or kind == "fly" or kind == "mdv" or kind == "arc" or kind == "vel" or kind == "velf") and kind
				or kind == "mdS" and "mds" or "md"
			local trajectory = AimMotion.simulate(context, state, samples, {time = start, delay = delay, kind = model,
				duration = latency, factor = factor, parameters = parameters, jumps = true})
			prediction = AimMotion.trajectoryAt(trajectory, latency)
		end
		if kind == "md" then movementHeight = prediction.Y end
		local error = environment.Vector3.new(prediction.X - actual.X, 0, prediction.Z - actual.Z).Magnitude
		errors[kind] = error
		state.err[kind] = (state.err[kind] or 0.8) + (math.min(error, 6) - (state.err[kind] or 0.8)) * 0.08
		if state.airV2 then
			local height = prediction.Y
			if movementHeight and mode ~= "nr" and (kind == "mdv" or kind == "arc" or kind == "stop" or kind == "half") then height = movementHeight end
			local vertical = airborne and (height - actual.Y) * 0.45 or 0
			local combined = math.sqrt(error * error + vertical * vertical)
			local key, old = "W" .. kind, state.err["W" .. kind] or state.err[kind]
			state.err[key] = old + (math.min(combined, 6) - old) * 0.08
		end
		yieldIfNeeded()
	end
	if state.repOn ~= false then
		local repeated = state.repInfo
		if repeated and repeated.tEnd <= start + 0.001 and time - repeated.tEnd < 0.5 and repeated.fit < (state.repFitMax or 1.2) then
			local trajectory = AimMotion.repeatTrajectory(samples, start, repeated.T, latency)
			if trajectory then
				local point = AimMotion.trajectoryAt(trajectory, latency)
				local error = environment.Vector3.new(point.X - actual.X, 0, point.Z - actual.Z).Magnitude
				local vertical, old = airborne and (point.Y - actual.Y) * 0.45 or 0, state.err.rep or 3
				state.err.rep = old + (math.min(error, 6) - old) * 0.08
				local weighted = state.err.Wrep or old
				state.err.Wrep = weighted + (math.min(math.sqrt(error * error + vertical * vertical), 6) - weighted) * 0.08
			end
		end
		if not repeated or repeated.tEnd > start + 0.001 or time - repeated.tEnd >= 0.5 or repeated.fit >= (state.repFitMax or 1.2) then
			local old = state.err.rep or 3
			state.err.rep = old + (4 - old) * 0.08
			state.err.Wrep = state.err.rep
		end
		yieldIfNeeded()
		local period, error, amplitude = AimMotion.findRepeat(environment, state, samples, time)
		state.repInfo = period and {T = period, fit = error, amp = amplitude, tEnd = time} or nil
	end
	if (actual - AimGeometry.posAt(samples, start)).Magnitude > latency * 4 then
		if errors.mdE + 0.05 < errors.md and errors.mdE <= errors.mdL then state.D = math.clamp(state.D - 0.002, 0.06, 0.32) end
		if not (errors.mdE + 0.05 < errors.md and errors.mdE <= errors.mdL) and errors.mdL + 0.05 < errors.md and errors.mdL < errors.mdE then
			state.D = math.clamp(state.D + 0.002, 0.06, 0.32)
		end
	end
	if state.dPrior ~= false and state.modern ~= false then state.D = math.clamp(state.D + ((state.dCenter or 0.158) - state.D) * 0.01, 0.1, 0.24) end
end

local AimPlan = {}
local AIM_AIR_MIX = {{0.8, 0.15}, {-0.8, 0.15}, {2.4, 0.1}, {-2.4, 0.1}, {4.5, 0.05}, {-4.5, 0.05}, {7, 0.025}, {-7, 0.025}}
local AIM_TAKEOFF_MIX = {{-1, 0.08}, {1.5, 0.17}, {3, 0.22}, {4.5, 0.15}, {6.5, 0.13}}

function AimPlan.points(context, state, options)
	local environment, samples = context.environment, options.samples
	local vector, types = environment.Vector3, environment.Enum.HumanoidStateType
	local time, mode, hypotheses, taus = options.time, options.mode, options.hypotheses, options.taus
	local latest = samples[#samples]
	local shift = state.useLagL and state.shift or 0
	local latency = math.clamp((mode == "nr" and state.Lnr or state.L) + shift, 0.08, 0.45)
	local jumpWeight, jumpDelay = 0, 0
	if mode == "std" and not latest.air and latest.st ~= types.Climbing and not AimMotion.jumpTime(environment, state, samples, time) then
		local jumps = 0
		for index = #samples, 2, -1 do
			if time - samples[index].t > 3 then break end
			if samples[index].air and not samples[index - 1].air then jumps += 1 end
		end
		jumpWeight = latest.jump and 0.6 or (jumps >= 2 and 0.35 or 0.1)
		if latest.st == types.Freefall then
			for index = #samples, 2, -1 do
				local current, previous = samples[index], samples[index - 1]
				if time - current.t > 0.3 then break end
				if current.st == types.Freefall and previous.st ~= types.Freefall and not previous.air then
					jumpWeight, jumpDelay = 0.75, math.max(0, current.t + state.J + state.shiftJ() - time)
					break
				end
			end
		end
	end
	local function heightSpan(window)
		local minimum, maximum = math.huge, -math.huge
		for index = #samples, 1, -1 do
			local sample = samples[index]
			if time - sample.t > window then break end
			minimum, maximum = math.min(minimum, sample.p.Y), math.max(maximum, sample.p.Y)
		end
		return maximum - minimum
	end
	local stuck = false
	if state.stuckFix ~= false and latest.st == types.Freefall and not latest.air then
		local index = #samples
		while index > 1 and samples[index].st == types.Freefall and not samples[index].air do index -= 1 end
		stuck = time - samples[index].t >= 0.2 and heightSpan(0.5) < (state.stuckSpan or 1.2)
	end
	local falseAir = false
	if state.airFix ~= false and latest.air and (latest.st == types.Running or latest.st == types.RunningNoPhysics or latest.st == types.Landed) then
		local velocity = AimGeometry.kinVelocity(environment, samples, time, 0.15)
		falseAir = velocity and math.abs(velocity.Y) < (state.airFixVy or 2.5) or false
	end
	local kineticAir = false
	if state.kinAir ~= false and mode == "std" and not stuck and not latest.air and latest.st ~= types.Climbing then
		local velocity = AimGeometry.kinVelocity(environment, samples, time, 0.1)
		kineticAir = velocity and math.abs(velocity.Y) > (state.kinAirVy or 12) and heightSpan(0.4) > (state.kinAirSpan or 2) or false
	end
	state.lastKinAir = kineticAir
	local airborne = mode == "std" and not stuck and not falseAir
		and (latest.air or kineticAir or latest.st == types.Freefall or latest.st == types.Jumping or latest.st == types.Climbing)
	local points, indexed = {}, {}
	local function add(position, weight)
		local key = math.floor(position.X * 4 + 0.5) .. ":" .. math.floor(position.Y * 4 + 0.5) .. ":" .. math.floor(position.Z * 4 + 0.5)
		local point = indexed[key]
		if point then point.w += weight; return end
		point = {p = position, w = weight}
		indexed[key] = point
		table.insert(points, point)
	end
	for _, hypothesis in hypotheses do
		local error = state.err[hypothesis.kind] or state.err.md
		for index, tau in ipairs(taus) do
			local position = tau.tau >= 0 and AimMotion.trajectoryAt(hypothesis.traj, tau.tau)
				or (AimGeometry.posAt(samples, time + tau.tau) or AimMotion.trajectoryAt(hypothesis.traj, 0))
			local spread = tau.tau > 0 and math.min(error * (tau.tau / latency), 6) * 0.8 * (state.spreadK or 1) or 0
			local weight = hypothesis.w * tau.w
			local jump = jumpWeight > 0 and tau.tau > 0.005 and jumpWeight or 0
			local remaining = weight * (1 - jump)
			if jump > 0 then
				local elapsed = math.max(0, tau.tau - jumpDelay)
				local height = math.max(0, (latest.jp or 50) * elapsed - 0.5 * (state.G or context.workspace.Gravity) * elapsed * elapsed)
				add(position + vector.new(0, height, 0), weight * jump)
			end
			if airborne and tau.tau > 0.005 then
				local scale = math.clamp(tau.tau / 0.15, 0.3, 1.5)
				local actualAir = latest.air or latest.st == types.Climbing
				local mix = actualAir and (state.airMix or AIM_AIR_MIX) or (state.takeoffMix or AIM_TAKEOFF_MIX)
				local distance = actualAir and (state.airMixK or 1) or (state.takeMixK or 1)
				local multiplier = actualAir and (state.airMixW or 1) or (state.takeMixW or 1)
				local left = 1
				for _, entry in mix do
					add(position + vector.new(0, entry[1] * scale * distance, 0), remaining * entry[2] * multiplier)
					left -= entry[2] * multiplier
				end
				remaining *= left
			end
			if spread > 0.6 and hypothesis.w > 0.12 and math.abs(index - (#taus + 1) / 2) <= 1 then
				local previous = tau.tau >= 0.01 and AimMotion.trajectoryAt(hypothesis.traj, tau.tau - 0.01) or position
				local direction = vector.new(position.X - previous.X, 0, position.Z - previous.Z)
				direction = direction.Magnitude > 0.001 and direction.Unit or vector.new(1, 0, 0)
				local side = vector.new(-direction.Z, 0, direction.X)
				add(position, remaining * 0.4)
				add(position + side * spread, remaining * 0.15)
				add(position - side * spread, remaining * 0.15)
				add(position + direction * spread, remaining * 0.15)
				add(position - direction * spread, remaining * 0.15)
				continue
			end
			add(position, remaining)
		end
	end
	local raw = state.histRaw or samples
	local jitter = state.jitOn ~= false and AimMotion.jitterAxis(context, state, raw, raw[#raw].t, latency + (options.planDelay or 0)) or nil
	state.lastJit = jitter
	if jitter then
		local share = state.jitShare or 0.85
		for _, point in points do point.w *= 1 - share end
		local along = state.jitAlong or {-2.9, -1.5, -0.45, 0.45, 1.5, 2.9}
		local across = state.jitPerp or {{0, 0.46}, {4, 0.14}, {-4, 0.14}, {11, 0.13}, {-11, 0.13}}
		local heights = state.jitDy or {-1.25, 0.57, 4.2}
		local weight = share / (#along * #heights)
		for _, distance in along do
			local center = jitter.c + jitter.u * (distance * jitter.half)
			for _, offset in across do
				local position = center + jitter.nv * offset[1]
				for _, height in heights do add(position + vector.new(0, height, 0), weight * offset[2]) end
			end
		end
	end
	local total = 0
	for _, point in points do total += point.w end
	local kept, center, weight = {}, vector.zero, 0
	for _, point in points do
		if point.w < total * 0.0015 then continue end
		table.insert(kept, point)
		center, weight = center + point.p * point.w, weight + point.w
	end
	center /= math.max(weight, 1e-6)
	return {points = kept, center = center, weight = weight, airborne = airborne, stuck = stuck, jitter = jitter, latency = latency}
end

local AimTarget = {}

function AimTarget.murderer(context, roles)
	local globals = context.environment.getgenv and context.environment.getgenv()
	local duel = globals and rawget(globals, "__pulseDuel")
	if duel and duel.on and duel.pick then return duel.pick() end
	for _, player in context.players:GetPlayers() do
		local role = roles[player.Name]
		if player == context.player or not role or role.Role ~= "Murderer" or role.Dead == true or role.Killed == true then continue end
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if humanoid and humanoid.Health > 0 and character:FindFirstChild("HumanoidRootPart") then return player, character end
	end
	return nil
end

function AimTarget.sample(context, state, character)
	local root = character:FindFirstChild("HumanoidRootPart")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not root or not humanoid then return nil end
	local jumpPower = humanoid.UseJumpPower and humanoid.JumpPower or math.sqrt(2 * (state.G or context.workspace.Gravity) * humanoid.JumpHeight)
	return {t = context.environment.os.clock(), p = root.Position, cf = root.CFrame, md = humanoid.MoveDirection,
		ws = humanoid.WalkSpeed, v = root.AssemblyLinearVelocity, st = humanoid:GetState(),
		air = humanoid.FloorMaterial == context.environment.Enum.Material.Air, jump = humanoid.Jump, hh = humanoid.HipHeight, jp = jumpPower}
end

function AimTarget.moveParams(context)
	local environment = context.environment
	local parameters = environment.RaycastParams.new()
	parameters.FilterType, parameters.IgnoreWater, parameters.RespectCanCollide = environment.Enum.RaycastFilterType.Exclude, true, true
	local characters = {}
	for _, player in context.players:GetPlayers() do if player.Character then table.insert(characters, player.Character) end end
	parameters.FilterDescendantsInstances = characters
	return parameters
end

function AimTarget.serverRay(context, state, origin, direction, extra, includePassthrough)
	local environment = context.environment
	local ignored = {}
	if includePassthrough then
		pcall(function() for _, object in context.collection:GetTagged("WeaponPassthrough") do table.insert(ignored, object) end end)
	end
	if context.player.Character then table.insert(ignored, context.player.Character) end
	for _, object in extra or {} do table.insert(ignored, object) end
	local parameters = environment.RaycastParams.new()
	parameters.FilterType, parameters.IgnoreWater = environment.Enum.RaycastFilterType.Exclude, true
	for _ = 1, 12 do
		parameters.FilterDescendantsInstances = ignored
		local hit = context.workspace:Raycast(origin, direction, parameters)
		if not hit then return nil end
		if not state.skipTransparent or hit.Instance.Transparency < 1 then return hit end
		table.insert(ignored, hit.Instance)
	end
	return nil
end

function AimTarget.insideSolid(context, state, position, collisionGroup)
	local environment = context.environment
	local probe = state.probePart
	if not probe then
		probe = environment.Instance.new("Part")
		probe.Size, probe.Anchored, probe.CanCollide, probe.CanQuery, probe.CanTouch = environment.Vector3.new(0.6, 0.6, 0.6), true, false, false, false
		state.probePart = probe
	end
	probe.CFrame = environment.CFrame.new(position)
	local parameters = environment.OverlapParams.new()
	parameters.FilterType, parameters.RespectCanCollide = environment.Enum.RaycastFilterType.Exclude, true
	local characters = {}
	for _, player in context.players:GetPlayers() do if player.Character then table.insert(characters, player.Character) end end
	parameters.FilterDescendantsInstances = characters
	if collisionGroup then pcall(function() parameters.CollisionGroup = collisionGroup end) end
	local ok, parts = pcall(context.workspace.GetPartsInPart, context.workspace, probe, parameters)
	if not ok then return nil end
	for _, part in parts do
		if not part.CanQuery or not part.CanCollide then continue end
		local model = part:FindFirstAncestorOfClass("Model")
		if not model or not model:FindFirstChildOfClass("Humanoid") then return part end
	end
	return nil
end

function AimTarget.track(context, state, roles)
	local environment = context.environment
	local globals = environment.getgenv and environment.getgenv()
	local world = globals and rawget(globals, "__pulseWorldBase")
	state.G = type(world) == "table" and tonumber(world.Gravity) or context.workspace.Gravity
	local _, target = AimTarget.murderer(context, roles)
	if state.forced and state.forced.Parent then target = state.forced end
	if state.queued and state.queued.c and state.queued.c.Parent then target = state.queued.c end
	if target ~= state.target then state.target, state.hist = target, {} end
	local now = environment.os.clock()
	for _, player in context.players:GetPlayers() do
		if player == context.player then continue end
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if root and humanoid then
			AimCalibration.watchLag(context, state, {player = player, character = character, root = root, humanoid = humanoid, time = now})
		end
	end
	state.shift = target and AimCalibration.lagOf(context, state, target) or 0
	if target then
		local sample = AimTarget.sample(context, state, target)
		local position = sample and sample.p
		local far = position and (position.X ~= position.X or position.Y ~= position.Y or position.Z ~= position.Z
			or position.Magnitude > (state.dsFar or 1000000))
		if far then
			local desync = state.ds
			if not desync or desync.c ~= target then desync = {c = target}; state.ds = desync end
			if not desync.farAt or desync.backAt then
				table.clear(state.hist)
				state.hcut, desync.since = environment.os.clock(), sample.t
			end
			desync.farAt, desync.backAt, sample = sample.t, nil, nil
		end
		if sample and state.ds and state.ds.c == target and state.ds.farAt and not state.ds.backAt then
			state.ds.backAt = sample.t
			table.clear(state.hist)
			if state.say then state.say(string.format("DESYNC back %s after %.2fs", target.Name, sample.t - (state.ds.since or state.ds.farAt))) end
		end
		if sample then
			local history, previous = state.hist, state.hist[#state.hist]
			if not previous or sample.t - previous.t >= 1 / 240 then
				if previous and (sample.p - previous.p).Magnitude > 8 then state.jumps = (state.jumps or 0) + 1 end
				if previous and (sample.p - previous.p).Magnitude > 60 and state.spikeOn ~= true then
					table.clear(history)
					state.hcut = environment.os.clock()
				end
				table.insert(history, sample)
				if state.spoofOn ~= false and environment.typeof(sample.v) == "Vector3" and previous
					and sample.v.Magnitude >= (state.spoofMin or 400) then
					local ok, estimated = pcall(AimGeometry.kinVelocity, environment, history, sample.t, 0.1)
					if not ok or environment.typeof(estimated) ~= "Vector3" then
						estimated = (sample.p - previous.p) / math.max(sample.t - previous.t, 1 / 240)
					end
					if estimated.Magnitude < sample.v.Magnitude * (state.spoofK or 0.25) then sample.vr, sample.v = sample.v, estimated end
				end
				while #history > 2 and sample.t - history[1].t > 3 do table.remove(history, 1) end
			end
		end
	end
	state.othersC, state.othersData, state.othersDirty = target, roles, true
end

function AimTarget.others(context, state)
	if not state.othersDirty then return state.others or {} end
	state.othersDirty = false
	local globals = context.environment.getgenv and context.environment.getgenv()
	local duel = globals and rawget(globals, "__pulseDuel")
	if not duel or not duel.on or not duel.pick then duel = nil end
	local others = {}
	for _, player in context.players:GetPlayers() do
		local character = player.Character
		if player == context.player or character == state.othersC or duel and duel.foes[player.Name] then continue end
		local role = (state.othersData or {})[player.Name]
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not root or not humanoid or not (humanoid.Health > 0) or role and (role.Dead or role.Killed) then continue end
		table.insert(others, {c = character, p = root.Position, md = humanoid.MoveDirection, ws = humanoid.WalkSpeed})
	end
	state.others = others
	return others
end

function AimTarget.innocentRisk(context, state, options)
	local vector = context.environment.Vector3
	for _, other in AimTarget.others(context, state) do
		if other.c == options.character then continue end
		local predicted = other.p + vector.new(other.md.X, 0, other.md.Z) * (other.ws * math.max(state.L, 0.15))
		for _, position in {other.p, predicted, (other.p + predicted) * 0.5} do
			local closest = options.origin + options.direction * math.clamp((position - options.origin):Dot(options.direction), 0, options.distance)
			local height = position.Y - closest.Y
			if vector.new(position.X - closest.X, 0, position.Z - closest.Z).Magnitude < (state.innocentMargin or 3.5)
				and height > -3.8 and height < 4.8 then return true end
		end
	end
	return false
end

function AimTarget.selfShift(context, state)
	local environment = context.environment
	local globals = environment.getgenv and environment.getgenv()
	local invisible = globals and rawget(globals, "__pulseInvis")
	if type(invisible) ~= "table" or not invisible.active or environment.typeof(invisible.real) ~= "CFrame" then return environment.Vector3.zero end
	if environment.os.clock() - (tonumber(invisible.realAt) or 0) > (state.shiftFresh or 0.3) then return environment.Vector3.zero end
	local character = context.player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root then return environment.Vector3.zero end
	local shift = invisible.real.Position - root.Position
	if shift.Magnitude < 190000 or shift.Magnitude > 210000 then return environment.Vector3.zero end
	return shift
end

function AimTarget.visible(context, state, character)
	local own = context.player.Character
	local head = own and own:FindFirstChild("Head")
	if not head then return false end
	local origin = head.Position + AimTarget.selfShift(context, state)
	for _, name in {"HumanoidRootPart", "Head", "UpperTorso", "Torso"} do
		local part = character:FindFirstChild(name)
		if part and not AimTarget.serverRay(context, state, origin, part.Position - origin, {character}) then return true end
	end
	return false
end

function AimTarget.gun(context, state)
	local character = context.player.Character
	local gun = character and character:FindFirstChild("Gun")
	if gun then return gun end
	local backpack = context.player:FindFirstChild("Backpack")
	return state.backpackOk and backpack and backpack:FindFirstChild("Gun") or nil
end

function AimTarget.muzzleState(context, state)
	local character = context.player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local head = character and character:FindFirstChild("Head")
	local attachment = root and root:FindFirstChild("GunRaycastAttachment")
	if not root or not head or not attachment then return false end
	local parameters = context.environment.RaycastParams.new()
	parameters.FilterDescendantsInstances = {character}
	local blocked = context.workspace:Raycast(head.Position + AimTarget.selfShift(context, state), attachment.WorldPosition - head.Position, parameters) ~= nil
	return blocked, root, head, attachment, parameters
end

function AimTarget.guardInfo(context)
	local environment = context.environment
	local globals = environment.getgenv and environment.getgenv()
	local guard = globals and rawget(globals, "__pulseMuzzle")
	if type(guard) ~= "table" or not guard.alive or not guard.at or environment.os.clock() - guard.at > 0.15 then return nil end
	return guard
end

function AimTarget.clearMuzzle(context, state)
	if state.mzGate == false then return true end
	local guard = AimTarget.guardInfo(context)
	if not guard then return true end
	local now = context.environment.os.clock()
	local margin = math.clamp((state.mzBase or 0.21) + context.player:GetNetworkPing() * (state.mzPingK or 0.5), 0.1, 0.35)
	if not guard.blocked and now - (guard.clearSince or 0) >= margin then return true end
	if guard.request then guard.request(state.mzHoldFor or 0.3) end
	if state.mzSaidAt == nil or now - state.mzSaidAt > 1 then
		state.mzSaidAt = now
		if state.say then
			state.say(string.format("muzzle %s, stepping out (clear %.0fms, need %.0fms)", guard.blocked and "blocked" or "fresh",
				guard.blocked and 0 or (now - (guard.clearSince or now)) * 1000, margin * 1000))
		end
	end
	if guard.blocked then return false, now + 0.02 end
	return false, guard.clearSince + margin
end

function AimPlan.scoreLine(context, state, options)
	local line, body, points = options.line, options.body, options.points
	local detachedWeight = options.detachedWeight
	local path = line.e - line.o
	line.len, line.d = path.Magnitude, path / path.Magnitude
	local hits, score = {}, 0
	if detachedWeight < 1 then
		for index, point in points do
			local hit, core = AimGeometry.hitsBody(context.environment, {body = body, position = point.p,
				origin = line.o, direction = line.d, distance = line.len + 400})
			if not hit then continue end
			hits[index] = {hit, core}
			score += core and point.w or point.w * 0.3
		end
		score *= 1 - detachedWeight
	end
	local detached
	if detachedWeight > 0 then
		detached = AimGeometry.hitsDetached(body, line.o, line.d, line.len + 400)
		if detached then score += detachedWeight end
	end
	if options.threshold and score <= options.threshold then
		line.score, line.pruned = score, true
		return score
	end
	local obstruction = AimTarget.serverRay(context, state, line.o, line.d * (line.len + 0.1), {options.character})
	local distance = obstruction and (obstruction.Position - line.o).Magnitude or math.huge
	local function between(near, far)
		local result = 0
		if detachedWeight < 1 then
			for index, point in points do
				local hit = hits[index]
				if not hit then continue end
				if hit[2] and hit[2] < far and hit[2] > near then result += point.w; continue end
				if hit[1] < far and hit[1] > near then result += point.w * 0.3 end
			end
			result *= 1 - detachedWeight
		end
		if detached and detached < far and detached > near then result += detachedWeight end
		return result
	end
	score = between(0, distance)
	if obstruction and state.wallStart == true and not line.o2 then
		local origin = obstruction.Position + line.d * 0.08
		local traveled = (origin - line.o).Magnitude
		local remaining = line.len + 0.1 - traveled
		if remaining > 0.5 then
			local second = AimTarget.serverRay(context, state, origin, line.d * remaining, {options.character})
			local secondDistance = second and (second.Position - line.o).Magnitude or math.huge
			if secondDistance > distance + 0.3 then
				local afterWall = between(traveled, secondDistance)
				if afterWall > score + 0.001 then line.o2, score = origin, afterWall end
			end
		end
	end
	line.score = score
	return score
end

function AimPlan.candidates(context, state, options)
	local environment, samples, cloud = context.environment, options.samples, options.cloud
	local vector, types = environment.Vector3, environment.Enum.HumanoidStateType
	local time, mode, hypotheses, taus = options.time, options.mode, options.hypotheses, options.taus
	local points, center, weight = cloud.points, cloud.center, cloud.weight
	local latest, jitter, anomaly = samples[#samples], cloud.jitter, options.anomaly
	local detachedWeight = #options.body.detached > 0 and (#options.body.parts == 0 and 1 or 0.5) or 0
	local targetCenter = center
	if detachedWeight >= 1 then
		targetCenter = vector.zero
		for _, part in options.body.detached do targetCenter += part.cf.Position end
		targetCenter /= #options.body.detached
	end
	local candidates = {}
	local function add(origin, endpoint, kind)
		if (endpoint - origin).Magnitude >= 0.5 then table.insert(candidates, {o = origin, e = endpoint, kind = kind}) end
	end
	local firstTau, lastTau = taus[1].tau, taus[#taus].tau
	local sorted = table.clone(hypotheses)
	table.sort(sorted, function(first, second) return first.w > second.w end)
	local best = {}
	for index = 1, math.min(3, #sorted) do if sorted[index].w > 0.07 then table.insert(best, sorted[index]) end end
	local velocity = AimGeometry.kinVelocity(environment, samples, time, 0.08) or vector.zero
	local fast = mode == "nr" or vector.new(velocity.X, 0, velocity.Z).Magnitude > 22
	local speed = vector.new(velocity.X, 0, velocity.Z).Magnitude
	if state.fastWin then speed = math.max(speed, AimMotion.recentSpeed(environment, samples, time, state.fastWin)) end
	local preferVelocityFit = false
	if state.velfPref == true and speed > (state.velfPrefV or 60) then
		for _, hypothesis in hypotheses do
			if hypothesis.kind ~= "velf" or not hypothesis.better then continue end
			preferVelocityFit = true
			if not table.find(best, hypothesis) then table.insert(best, hypothesis) end
			break
		end
	end
	state.lastVelfMode = preferVelocityFit
	local function endpoints(hypothesis)
		local first = firstTau >= 0 and AimMotion.trajectoryAt(hypothesis.traj, firstTau)
			or (AimGeometry.posAt(samples, time + firstTau) or AimMotion.trajectoryAt(hypothesis.traj, 0))
		return first, AimMotion.trajectoryAt(hypothesis.traj, lastTau)
	end
	if fast then
		for _, hypothesis in best do
			local first, last = endpoints(hypothesis)
			local delta = last - first
			if delta.Magnitude <= 1 or math.abs(delta.Unit.Y) <= 0.25 then continue end
			local direction = delta.Unit
			for _, height in {0.35, 0.9} do
				local offset = vector.new(0, height, 0)
				add(first + offset - direction * 2.5, last + offset + direction * 1.5, "chord:" .. hypothesis.kind .. ":" .. height)
			end
		end
	end
	local takeoff = cloud.airborne and not (latest.air or latest.st == types.Climbing)
	if takeoff and state.pca3 then
		local xx, xy, xz, yy, yz, zz = 0, 0, 0, 0, 0, 0
		for _, point in points do
			local dx, dy, dz = point.p.X - center.X, point.p.Y - center.Y, point.p.Z - center.Z
			xx, xy, xz = xx + point.w * dx * dx, xy + point.w * dx * dy, xz + point.w * dx * dz
			yy, yz, zz = yy + point.w * dy * dy, yz + point.w * dy * dz, zz + point.w * dz * dz
		end
		xx, xy, xz, yy, yz, zz = xx / weight, xy / weight, xz / weight, yy / weight, yz / weight, zz / weight
		local function multiply(axis)
			return vector.new(xx * axis.X + xy * axis.Y + xz * axis.Z,
				xy * axis.X + yy * axis.Y + yz * axis.Z, xz * axis.X + yz * axis.Y + zz * axis.Z)
		end
		local axis = vector.new(0.3, 1, 0.2)
		for _ = 1, 24 do
			local nextAxis = multiply(axis)
			if nextAxis.Magnitude < 1e-9 then break end
			axis = nextAxis.Unit
		end
		local extent = math.sqrt(math.max(axis:Dot(multiply(axis)), 0)) * 2.2 + 2
		for _, height in {0.35, 0.9} do
			for _, sign in {1, -1} do
				local direction, middle = axis * sign, center + vector.new(0, height, 0)
				add(middle - direction * (extent + 1.5), middle + direction * (extent + 1), "pca3:" .. height)
			end
		end
	end
	local slopes = takeoff and state.pca3 and {0, 0.35, 0.7, -0.35, -0.7, 1.4, -1.4} or {0, 0.35, 0.7}
	for _, hypothesis in best do
		local first, last = endpoints(hypothesis)
		local delta = vector.new(last.X - first.X, 0, last.Z - first.Z)
		if delta.Magnitude <= 0.6 then continue end
		local direction, middle, half = delta.Unit, (first + last) * 0.5, delta.Magnitude * 0.5 + 1.2
		for _, height in {0.35, 0.9} do
			for _, slope in slopes do
				local centerAtHeight = middle + vector.new(0, height, 0)
				local axis = (direction + vector.new(0, -slope, 0)).Unit
				local extent = half / math.max(0.35, axis:Dot(direction))
				add(centerAtHeight - axis * (extent + 1.5), centerAtHeight + axis * (extent + 1),
					"rail:" .. hypothesis.kind .. ":" .. height .. ":" .. slope)
			end
		end
	end
	if not (takeoff and state.noPcaTake == true) then
		local xx, xz, zz = 0, 0, 0
		for _, point in points do
			local dx, dz = point.p.X - center.X, point.p.Z - center.Z
			xx, xz, zz = xx + point.w * dx * dx, xz + point.w * dx * dz, zz + point.w * dz * dz
		end
		local sum, determinant = xx + zz, xx * zz - xz * xz
		local eigenvalue = sum / 2 + math.sqrt(math.max(0, sum * sum / 4 - determinant))
		local axis = math.abs(xz) > 1e-6 and vector.new(eigenvalue - zz, 0, xz)
			or (xx >= zz and vector.new(1, 0, 0) or vector.new(0, 0, 1))
		if axis.Magnitude > 1e-6 then
			axis = axis.Unit
			local extent = math.sqrt(math.max(eigenvalue, 0)) * 2 + 1.5
			for _, height in state.pcaOffs or {0, 0.5, 0.9} do
				for _, slope in {0, 0.2, 0.55} do
					for _, sign in {1, -1} do
						local direction, middle = (axis * sign + vector.new(0, -slope, 0)).Unit, center + vector.new(0, height, 0)
						add(middle - direction * (extent + 1.5), middle + direction * (extent + 1), "pca")
					end
				end
			end
		end
	end
	local clusters = AimMotion.clusters(environment, state, samples, time)
	if clusters then
		local first, second = clusters[1].p + vector.new(0, 0.5, 0), clusters[2].p + vector.new(0, 0.5, 0)
		if (second - first).Magnitude > 1 then
			local direction = (second - first).Unit
			add(first - direction * 2.5, second + direction * 2, "cluster")
			add(second + direction * 2.5, first - direction * 2, "clusterR")
		end
	end
	local oscillation = AimMotion.oscillation(environment, state, samples, time)
	if oscillation and #oscillation >= 2 then
		local largest, first, second = -1, oscillation[1], oscillation[2]
		for left = 1, #oscillation do
			for right = left + 1, #oscillation do
				local distance = (oscillation[left] - oscillation[right]).Magnitude
				if distance > largest then largest, first, second = distance, oscillation[left], oscillation[right] end
			end
		end
		if largest > 1 then
			local direction = (second - first).Unit
			for _, height in {0.35, 0.9} do
				local offset = vector.new(0, height, 0)
				add(first + offset - direction * 2.5, second + offset + direction * 2, "osc")
				add(second + offset + direction * 2.5, first + offset - direction * 2, "oscR")
			end
		end
	end
	if jitter then
		local extent = jitter.half * (state.jitExtK or 3.2) + (state.jitExt or 6)
		for _, height in state.jitOffs or {0, 0.8, 1.6, 2.4} do
			local middle = jitter.c + vector.new(0, height, 0)
			add(middle - jitter.u * extent, middle + jitter.u * extent, "jit")
			add(middle + jitter.u * extent, middle - jitter.u * extent, "jitR")
		end
	end
	if anomaly and anomaly.holdFrac > 0.2 and state.holdLines ~= false then
		local direction
		for _, hypothesis in hypotheses do
			if hypothesis.kind ~= "md" then continue end
			local first, last = AimMotion.trajectoryAt(hypothesis.traj, 0), AimMotion.trajectoryAt(hypothesis.traj, math.min(options.duration, 0.3))
			local delta = vector.new(last.X - first.X, 0, last.Z - first.Z)
			if delta.Magnitude > 0.5 and (state.lastTrust or 1) >= 0.6 then direction = delta.Unit end
		end
		local movement = anomaly.vel and vector.new(anomaly.vel.X, 0, anomaly.vel.Z)
		if not direction and movement and movement.Magnitude > 2 then direction = movement.Unit end
		if direction then
			local extent = (movement and movement.Magnitude or 16) * (lastTau + 0.25) + 2
			for _, height in {0.35, 0.9} do
				local middle = latest.p + vector.new(0, height, 0)
				add(middle - direction * 4, middle + direction * extent, "hold")
				add(middle + direction * (extent + 3), middle - direction * 3, "holdR")
			end
		end
	end
	local frozen = options.frozen
	if frozen then
		local extent = frozen.ws * (state.k or 1) * (frozen.T + lastTau + 0.3) + 4
		for _, height in {0.35, 0.9} do
			local middle = frozen.p + vector.new(0, height, 0)
			add(middle - frozen.dir * 4, middle + frozen.dir * extent, "frz")
		end
	end
	local middleTau = taus[state.tMidL == true and taus.mid or math.ceil(#taus / 2)].tau
	if anomaly and (state.reslAll == true or (anomaly.jumps or 0) >= 5) then
		local positions = {}
		for _, hypothesis in hypotheses do
			if hypothesis.kind == "res" then table.insert(positions, AimMotion.trajectoryAt(hypothesis.traj, middleTau)) end
		end
		local count = 0
		for left = 1, #positions do
			for right = left + 1, #positions do
				if count >= 18 then break end
				local first, last = positions[left], positions[right]
				if vector.new(last.X - first.X, 0, last.Z - first.Z).Magnitude <= 1.2 or (left + right) % 3 ~= 0 then continue end
				local direction = (last - first).Unit
				for _, height in {0.35, 0.9} do
					local offset = vector.new(0, height, 0)
					add(first + offset - direction * 3, last + offset + direction * 3, "resl")
				end
				count += 1
			end
		end
	end
	local function clearance(position, height)
		local hit = AimTarget.serverRay(context, state, position, vector.new(0, height, 0), {options.character})
		if hit then return math.max(1.5, (hit.Position - position).Magnitude - 0.3) end
		return height
	end
	if not (state.colFastMax and state.fastWin and speed > state.colFastMax) then
		add(targetCenter + vector.new(0.02, clearance(targetCenter, 9), 0.02), targetCenter + vector.new(0, -5, 0), "column")
	end
	if cloud.airborne then
		for _, hypothesis in best do
			local position = middleTau >= 0 and AimMotion.trajectoryAt(hypothesis.traj, middleTau) or targetCenter
			local height = clearance(position, 10)
			if not (state.colFastMax and speed > state.colFastMax) then
				add(position + vector.new(0.02, height, 0.02), position + vector.new(0, -7, 0), "colH:" .. hypothesis.kind)
			end
			if state.tiltCols ~= false and mode ~= "nr" and not (state.tiltFastMax and speed > state.tiltFastMax) then
				local before = AimMotion.trajectoryAt(hypothesis.traj, math.max(0, middleTau - 0.05))
				local after = AimMotion.trajectoryAt(hypothesis.traj, middleTau + 0.05)
				local movement = vector.new(after.X - before.X, 0, after.Z - before.Z)
				if movement.Magnitude > 0.2 then
					for _, degrees in {30, 55} do
						local angle = math.rad(degrees)
						for _, sign in {1, -1} do
							local direction = (movement.Unit * (math.sin(angle) * sign) + vector.new(0, math.cos(angle), 0)).Unit
							add(position + direction * 8, position - direction * 7, "tilt:" .. degrees)
						end
					end
				end
			end
		end
	end
	local character = context.player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local attachment = root and root:FindFirstChild("GunRaycastAttachment")
	local muzzle = attachment and attachment.WorldPosition or root and root.Position
	if muzzle then
		muzzle += AimTarget.selfShift(context, state)
		local endpoint = targetCenter + vector.new(0, 0.5, 0)
		local delta = endpoint - muzzle
		if delta.Magnitude > 1 then
			if delta.Magnitude < (state.losMax or 900) then add(muzzle, endpoint + delta.Unit * 3, "los") end
			add(endpoint - delta.Unit * 6, endpoint + delta.Unit * 3, "losNear")
		end
	end
	return {lines = candidates, detachedWeight = detachedWeight, targetCenter = targetCenter, speed = speed, muzzle = muzzle,
		preferVelocityFit = preferVelocityFit}
end

function AimPlan.select(context, state, options)
	local environment, samples, cloud, candidates = context.environment, options.samples, options.cloud, options.candidates
	local vector, latest = environment.Vector3, samples[#samples]
	local velocity = AimGeometry.kinVelocity(environment, samples, options.time, 0.08) or vector.zero
	local groundMoving = not cloud.airborne and vector.new(velocity.X, 0, velocity.Z).Magnitude > (state.gmSpeed or 6)
	local bouncy = false
	if state.bounceK then
		local low, high = math.huge, -math.huge
		for index = #samples, 1, -1 do
			if options.time - samples[index].t > (state.bounceT or 1.5) then break end
			low, high = math.min(low, samples[index].p.Y), math.max(high, samples[index].p.Y)
		end
		bouncy = high - low > (state.bounceY or 4)
	end
	state.lastBouncy = bouncy
	local best
	local function consider(line)
		local column = line.kind:find("^column") or line.kind:find("^colH")
		local tilt = line.kind:find("^tilt")
		local airPenalty = (latest.air or latest.st == environment.Enum.HumanoidStateType.Climbing) and (state.airPen or 0.8) or (state.takePen or 0.65)
		local threshold = best and best.score + 0.001 or nil
		if threshold and cloud.airborne and not column and not tilt then threshold /= airPenalty end
		local score = AimPlan.scoreLine(context, state, {line = line, body = options.body, points = cloud.points,
			detachedWeight = candidates.detachedWeight, character = options.character, threshold = threshold})
		if line.pruned then return end
		local skipPenalty = cloud.jitter and state.jitNoPen and line.kind:find("^jit") ~= nil
		if line.o2 then line.o, line.len, line.kind = line.o2, (line.e - line.o2).Magnitude, line.kind .. "+w" end
		if bouncy and not skipPenalty and not column then score *= state.bounceK end
		if state.tiltK and tilt then score *= state.tiltK end
		if cloud.airborne and state.airNonColK and not skipPenalty and not column and not tilt then score *= state.airNonColK end
		if groundMoving and state.railPref ~= false and column then score *= state.railK or 0.72 end
		if candidates.preferVelocityFit and not skipPenalty and not line.kind:find("^rail:velf") and not line.kind:find("^chord:velf") then
			score *= state.velfOtherK or 0.75
		end
		if cloud.airborne and not skipPenalty and not column and not tilt then score *= airPenalty end
		line.score = score
		if score <= 0.02 then return end
		local hit = AimTarget.serverRay(context, state, line.o, line.d * 600, {options.character}, true)
		line.reach = hit and (hit.Position - line.o).Magnitude or 600
		if AimTarget.innocentRisk(context, state, {origin = line.o, direction = line.d, distance = line.reach, character = options.character}) then
			line.risky, state.riskyN = true, (state.riskyN or 0) + 1
			return
		end
		if not best or score > best.score + 0.001 then best = line end
	end
	local lines = candidates.lines
	for _, line in lines do if line.kind == "los" or line.kind == "losNear" then consider(line) end end
	if cloud.jitter and state.jitOnly then
		local filtered = {}
		for _, line in lines do
			if line.kind:find("^jit") or line.kind == "los" or line.kind == "losNear" then table.insert(filtered, line) end
		end
		lines = filtered
	end
	if cloud.jitter and state.jitFirst ~= false then
		for _, line in lines do
			if not line.kind:find("^jit") then continue end
			consider(line)
			line.done = true
		end
	end
	if state.colFirst then
		local order = {column = 1, colH = 2, tilt = 2, hold = 2, holdR = 2, resl = 3, pca3 = 3, chord = 4, rail = 5, pca = 6}
		for index, line in lines do line.ord = (order[line.kind:match("^[^:+]+") ] or 7) * 1000 + index end
		table.sort(lines, function(first, second) return first.ord < second.ord end)
	end
	state.riskyN = 0
	local deadline, evaluated = environment.os.clock() + (state.candBudget or 0.012), 0
	for _, line in lines do
		if line.kind == "los" or line.kind == "losNear" or line.done then continue end
		consider(line)
		evaluated += 1
		if best and (best.score > 0.995 or environment.os.clock() > deadline) then break end
	end
	state.lastEval = evaluated .. "/" .. #lines
	if best and best.score < 0.995 then
		local direction = best.d
		local vertical = math.abs(direction.Y) > 0.9 and vector.new(1, 0, 0) or vector.new(0, 1, 0)
		local first = direction:Cross(vertical).Unit
		local second, original = direction:Cross(first).Unit, best
		local column = original.kind:find("^column") or original.kind:find("^colH")
		local skip = column and state.colRefine ~= true or state.rRefine ~= true
		local multiplier = column and state.colRefineK or 1
		for _, offset in {first * 0.3, -first * 0.3, second * 0.3, -second * 0.3, first * 0.6, -first * 0.6} do
			if skip or environment.os.clock() > deadline + 0.003 then break end
			consider({o = original.o + offset * multiplier, e = original.e + offset * multiplier, kind = original.kind .. "+r"})
		end
		if state.refineRot == true and best and best.score < 0.995 then
			local original = best
			local axis = original.d or (original.e - original.o).Unit
			local pivot = original.o + axis * (candidates.targetCenter - original.o):Dot(axis)
			local backward, forward = (pivot - original.o).Magnitude, (original.e - pivot).Magnitude
			local basis = axis:Cross(math.abs(axis.Y) > 0.9 and vector.new(1, 0, 0) or vector.new(0, 1, 0)).Unit
			for _, rotationAxis in {basis, axis:Cross(basis).Unit} do
				for _, degrees in {6, -6, 12, -12} do
					if environment.os.clock() > deadline + 0.006 then break end
					local angle = math.rad(degrees)
					local rotated = (axis * math.cos(angle) + rotationAxis:Cross(axis) * math.sin(angle)
						+ rotationAxis * rotationAxis:Dot(axis) * (1 - math.cos(angle))).Unit
					consider({o = pivot - rotated * backward, e = pivot + rotated * forward, kind = original.kind .. "+a"})
				end
			end
		end
	end
	if (not best or best.score < (state.pbBelow or 0.3)) and state.pbFallback ~= false then
		for _, direction in {vector.new(0, 1, 0), vector.new(0, -1, 0), vector.new(1, 0, 0), vector.new(-1, 0, 0),
			vector.new(0, 0, 1), vector.new(0, 0, -1), vector.new(0.7, 0.7, 0), vector.new(-0.7, 0.7, 0),
			vector.new(0, 0.7, 0.7), vector.new(0, 0.7, -0.7)} do
			direction = direction.Unit
			consider({o = candidates.targetCenter - direction * (state.pbBack or 2.2),
				e = candidates.targetCenter + direction * (state.pbFwd or 3), kind = "pb"})
		end
	end
	if best then
		for _, kind in {"los", "losNear"} do
			if kind == "losNear" and best.kind == "los" then break end
			for _, line in lines do
				if line.kind == kind and line.score and not line.risky and line.reach and line.score >= 0.985 and line.score >= best.score - 0.005 then
					best = line
					break
				end
			end
		end
	end
	if state.inWall ~= false and vector.new(velocity.X, 0, velocity.Z).Magnitude < 4 then
		local root = options.character:FindFirstChild("HumanoidRootPart")
		local wall = root and AimTarget.insideSolid(context, state, root.Position, root.CollisionGroup)
		if wall then
			if state.lastInWall ~= wall then
				state.lastInWall = wall
				if state.say then state.say("target inside " .. wall:GetFullName()) end
			end
			local center = candidates.targetCenter
			local muzzle = candidates.muzzle or center + vector.new(0, 0, 5)
			local direction = vector.new(center.X - muzzle.X, 0, center.Z - muzzle.Z)
			direction = direction.Magnitude > 0.1 and direction.Unit or vector.new(0, 0, 1)
			local height = vector.new(0, 0.5, 0)
			local inside = {{o = center + height - direction * 2.2, e = center + height + direction * 3, kind = "inW"},
				{o = center + vector.new(0.02, 3.3, 0.02), e = center - vector.new(0, 4, 0), kind = "inWc"}}
			if state.inWallInside ~= false then
				local half, frame = wall.Size * 0.5, wall.CFrame
				local function contains(position)
					local point = frame:PointToObjectSpace(position)
					return math.abs(point.X) < half.X - 0.05 and math.abs(point.Y) < half.Y - 0.05 and math.abs(point.Z) < half.Z - 0.05
				end
				local side = vector.new(-direction.Z, 0, direction.X)
				for _, axis in {direction, side, -side, -direction} do
					for _, distance in {0.5, 1, 1.6, 2.4} do
						local origin = center + height - axis * distance
						if not contains(origin) then continue end
						table.insert(inside, {o = origin, e = center + height + axis * 3, kind = "inWi"})
						break
					end
				end
				for _, distance in {1.2, 2.2, 3.2} do
					local origin = center + vector.new(0.02, distance, 0.02)
					if not contains(origin) then continue end
					table.insert(inside, {o = origin, e = center - vector.new(0, 4, 0), kind = "inWci"})
					break
				end
			end
			for _, line in inside do
				local previous = best
				best = nil
				consider(line)
				local found = best
				best = previous
				if found and (not best or found.score >= best.score - 0.02) then best = found end
			end
		end
	end
	return best, lines
end

function AimPlan.resolve(environment, state, samples, options)
	local time, duration, hypotheses, anomaly = options.time, options.duration, options.hypotheses, options.anomaly
	local vector = environment.Vector3
	local function recent(window)
		local first, indices = #samples, {}
		while first > 1 and time - samples[first - 1].t <= window do first -= 1 end
		for index = first, #samples do table.insert(indices, index) end
		return indices
	end
	local function fit(indices)
		local sum, weighted, sumTime, sumSquared = vector.zero, vector.zero, 0, 0
		for _, index in indices do
			local sample, elapsed = samples[index], samples[index].t - time
			sumTime, sumSquared = sumTime + elapsed, sumSquared + elapsed * elapsed
			sum, weighted = sum + sample.p, weighted + sample.p * elapsed
		end
		local count = #indices
		local denominator = count * sumSquared - sumTime * sumTime
		local velocity = denominator > 1e-9 and (weighted * count - sum * sumTime) / denominator or vector.zero
		return (sum - velocity * sumTime) / count, velocity
	end
	local indices = recent(anomaly.jumps >= 6 and 1 or 0.7)
	if #indices < 6 then return hypotheses end
	local base, velocity = fit(indices)
	local errors = {}
	for _, index in indices do table.insert(errors, (samples[index].p - (base + velocity * (samples[index].t - time))).Magnitude) end
	local median, filtered = AimCalibration.median(errors) or 0, {}
	for index, sampleIndex in indices do if errors[index] <= median * 3 + 3 then table.insert(filtered, sampleIndex) end end
	if #filtered >= 6 then base, velocity = fit(filtered) end
	local horizontal = vector.new(velocity.X, 0, velocity.Z)
	if horizontal.Magnitude > 150 then horizontal = horizontal.Unit * 150 end
	local movement = vector.new(horizontal.X, samples[#samples].air and math.clamp(velocity.Y, -60, 60) or 0, horizontal.Z)
	local offsets = {}
	for _, index in recent(0.6) do
		local offset = samples[index].p - (base + velocity * (samples[index].t - time))
		if offset.Magnitude <= 25 then table.insert(offsets, offset) end
	end
	if #offsets == 0 then offsets[1] = vector.zero end
	local motion
	for _, hypothesis in hypotheses do if hypothesis.kind == "md" then motion = hypothesis end end
	local models = {}
	if motion and (state.lastTrust or 1) >= 0.6 and anomaly.holdFrac > 0.2 and state.resMd ~= false then
		local start = AimMotion.trajectoryAt(motion.traj, 0)
		table.insert(models, {w = 0.6, at = function(elapsed) return AimMotion.trajectoryAt(motion.traj, elapsed) - start + base end})
		table.insert(models, {w = 0.4, at = function(elapsed) return base + movement * elapsed end})
	end
	if #models == 0 then table.insert(models, {w = 1, at = function(elapsed) return base + movement * elapsed end}) end
	local result = {}
	for _, hypothesis in hypotheses do hypothesis.w *= 0.25; table.insert(result, hypothesis) end
	local count = math.min(10, #offsets)
	for _, model in models do
		local steps, trajectory = math.max(2, math.ceil(duration * 30)), {}
		for index = 0, steps do
			local elapsed = duration * index / steps
			table.insert(trajectory, {tau = elapsed, p = model.at(elapsed)})
		end
		for index = 1, count do
			local offset = offsets[math.clamp(math.floor((index - 0.5) / count * #offsets) + 1, 1, #offsets)]
			local shifted = {}
			for _, point in trajectory do table.insert(shifted, {tau = point.tau, p = point.p + offset}) end
			table.insert(result, {kind = "res", w = 0.75 * model.w / count, traj = shifted})
		end
	end
	anomaly.vel, anomaly.base = movement, base
	return result
end

function AimPlan.prepare(context, state, options)
	local samples, time, duration, parameters = options.samples, options.time, options.duration, options.parameters
	local environment, mode = context.environment, options.mode
	local vector = environment.Vector3
	local hypotheses = AimMotion.hypotheses(context, state, samples, {time = time, duration = duration, parameters = parameters})
	local anomaly = AimMotion.anomaly(state, samples, time)
	local trust = state.useTrust == false and 1 or AimMotion.directionTrust(environment, state, samples, time)
	state.lastTrust = trust
	if trust < 0.98 then
		local affected = {md = true, mdE = true, mdL = true, mdNJ = true, mdv = true, mdJe = true, mdJl = true, mdJa = true}
		for _, hypothesis in hypotheses do if affected[hypothesis.kind] then hypothesis.w *= math.max(trust, 0.03) end end
	end
	local velocity = AimGeometry.kinVelocity(environment, samples, time, 0.08) or vector.zero
	if mode == "nr" or velocity.Magnitude > 28 then
		local trajectory = AimMotion.arcTrajectory(environment, samples, time, duration)
		if mode ~= "nr" and not AimMotion.flightLike(context, state, samples, time) then
			trajectory = AimMotion.clampTrajectory(context.workspace, state, trajectory, parameters)
		end
		if trajectory then
			local maximum, hasVelocity, betterFit = 0, false, false
			for _, hypothesis in hypotheses do
				maximum = math.max(maximum, hypothesis.w)
				if hypothesis.kind == "vel" or hypothesis.kind == "velf" then hasVelocity = true end
				if hypothesis.kind == "velf" and hypothesis.better then betterFit = true end
			end
			local factor = hasVelocity and state.arc3VelK or 0.8
			if betterFit and state.arc3VelfK then factor = state.arc3VelfK end
			local floor = betterFit and state.arc3FloorF ~= false and 0 or 0.15
			table.insert(hypotheses, {kind = "arc3", w = math.max(maximum * factor, floor), traj = trajectory})
		end
	end
	local accelerated = false
	if (state.caW or 0) > 0 and (mode == "nr" or AimMotion.flightLike(context, state, samples, time)) then
		local trajectory = AimMotion.accelerationTrajectory(context, state, samples, time, duration)
		if trajectory then
			local maximum = 0
			for _, hypothesis in hypotheses do
				maximum = math.max(maximum, hypothesis.w)
				if hypothesis.kind ~= "arc3" then hypothesis.w *= state.caOthers or 1 end
			end
			table.insert(hypotheses, {kind = "ca", w = math.max(maximum * state.caW, 0.15), traj = trajectory})
			state.lastCA, accelerated = environment.os.clock(), true
		end
	end
	local canOrbit = not accelerated and mode ~= "nr" and not samples[#samples].air
	if canOrbit and state.orbitFastMax and AimMotion.recentSpeed(environment, samples, time, state.fastWin or 1) > state.orbitFastMax then canOrbit = false end
	local orbit = canOrbit and AimMotion.orbitFit(environment, state, samples, time, duration) or nil
	if orbit then
		local maximum = 0
		for _, hypothesis in hypotheses do
			maximum = math.max(maximum, hypothesis.w)
			hypothesis.w *= 0.35
		end
		table.insert(hypotheses, {kind = "orbit", w = math.max(maximum, 0.3) * 1.5, traj = orbit})
		state.lastOrbit = environment.os.clock()
	end
	local frozen
	if state.frz == true then
		local last, index = samples[#samples], #samples
		while index > 1 and (samples[index - 1].p - last.p).Magnitude < 0.001 do index -= 1 end
		local elapsed, movement = time - samples[index].t, vector.new(last.md.X, 0, last.md.Z)
		if elapsed >= (state.frzMin or 0.04) and elapsed < 1.5 and movement.Magnitude > 0.5 and not last.air then
			local direction, speed = movement.Unit, (last.ws or 16) * (state.k or 1)
			local maximum, moving, stationary = 0, {}, {}
			for _, hypothesis in hypotheses do maximum = math.max(maximum, hypothesis.w) end
			for step = 0, math.ceil(duration * 60) do
				local offset = step / 60
				table.insert(moving, {tau = offset, p = last.p + direction * (speed * (elapsed + offset))})
				table.insert(stationary, {tau = offset, p = last.p})
			end
			table.insert(hypotheses, {kind = "frzGo", w = math.max(maximum, 0.2) * (state.frzW or 1), traj = moving})
			table.insert(hypotheses, {kind = "frzStay", w = math.max(maximum, 0.2) * (state.frzStayW or 0.5), traj = stationary})
			state.lastFrz = environment.os.clock()
			frozen = {T = elapsed, dir = direction, p = last.p, ws = last.ws or 16}
		end
	end
	if state.airRev == true and mode == "std" and samples[#samples].air then
		local movement
		for _, hypothesis in hypotheses do if hypothesis.kind == "md" then movement = hypothesis end end
		if movement and #movement.traj >= 3 then
			local stop, reverse = {}, {}
			local pivot = AimMotion.trajectoryAt(movement.traj, 0.05)
			for _, point in movement.traj do
				if point.tau <= 0.05 then table.insert(stop, point); table.insert(reverse, point); continue end
				local position = AimMotion.trajectoryAt(movement.traj, point.tau)
				local dx, dz = position.X - pivot.X, position.Z - pivot.Z
				table.insert(stop, {tau = point.tau, p = vector.new(pivot.X, position.Y, pivot.Z)})
				table.insert(reverse, {tau = point.tau, p = vector.new(pivot.X - dx, position.Y, pivot.Z - dz)})
			end
			local total = 0
			for _, hypothesis in hypotheses do total += hypothesis.w end
			table.insert(hypotheses, {kind = "airStop", w = total * 0.06, traj = stop})
			table.insert(hypotheses, {kind = "airRev", w = total * 0.06, traj = reverse})
		end
	end
	if anomaly and state.resolver == true and not (state.resSpikeOff == true and (anomaly.jumps or 0) >= 5) then
		hypotheses = AimPlan.resolve(environment, state, samples,
			{time = time, duration = duration, hypotheses = hypotheses, anomaly = anomaly})
	end
	state.lastAnom = anomaly
	local total = 0
	for _, hypothesis in hypotheses do total += hypothesis.w end
	if total > 0 then for _, hypothesis in hypotheses do hypothesis.w /= total end end
	return {hypotheses = hypotheses, anomaly = anomaly, frozen = frozen}
end

function AimPlan.raw(context, state, character, requireSight)
	local samples, environment = state.hist, context.environment
	if #samples < 8 or not character or not character.Parent then return nil end
	if requireSight and not AimTarget.visible(context, state, character) then return nil, nil, "no line of sight" end
	state.shift = AimCalibration.lagOf(context, state, character)
	local body = AimGeometry.bodyModel(environment, character)
	if not body then return nil end
	local parameters, time = AimTarget.moveParams(context), samples[#samples].t
	local latest, mode = samples[#samples], AimMotion.mode(environment, samples)
	local types, vector = environment.Enum.HumanoidStateType, environment.Vector3
	local airborne = latest.air or latest.st == types.Freefall or latest.st == types.Jumping
	local scale = airborne and not latest.air and state.tauSdKTake or nil
	if state.tauFastK then
		local speed = environment.typeof(latest.v) == "Vector3" and vector.new(latest.v.X, 0, latest.v.Z).Magnitude or 0
		local velocity = AimGeometry.kinVelocity(environment, samples, time, 0.08)
		if velocity then speed = math.max(speed, vector.new(velocity.X, 0, velocity.Z).Magnitude) end
		if speed > (state.tauFastV or 60) then scale = state.tauFastK end
	end
	local taus, started = AimCalibration.taus(context, state, mode, airborne, scale), environment.os.clock()
	local planDelay = math.clamp(started - time + (state.planDur or 0.01), 0, 0.15)
	for _, tau in ipairs(taus) do tau.tau += planDelay end
	local duration = taus[#taus].tau + 0.05
	local prepared = AimPlan.prepare(context, state, {samples = samples, time = time, duration = duration, parameters = parameters, mode = mode})
	local cloud = AimPlan.points(context, state, {samples = samples, time = time, mode = mode, hypotheses = prepared.hypotheses,
		taus = taus, planDelay = planDelay})
	local candidates = AimPlan.candidates(context, state, {samples = samples, time = time, mode = mode, hypotheses = prepared.hypotheses,
		taus = taus, cloud = cloud, body = body, anomaly = prepared.anomaly, frozen = prepared.frozen, duration = duration, character = character})
	local best, lines = AimPlan.select(context, state, {samples = samples, time = time, body = body, cloud = cloud,
		candidates = candidates, character = character})
	state.planDur = (state.planDur or 0.01) + (math.clamp(environment.os.clock() - started, 0, 0.1) - (state.planDur or 0.01)) * 0.3
	if not best then return nil, lines end
	best.hyps, best.samples, best.tNow, best.mode, best.anom = prepared.hypotheses, #cloud.points, time, mode, prepared.anomaly ~= nil
	best.spike = prepared.anomaly ~= nil and (prepared.anomaly.jumps or 0) >= 5
	local velocity = AimGeometry.kinVelocity(environment, samples, time, 0.08) or vector.zero
	local flatSpeed = 0
	if state.fastFlat ~= false and time - samples[1].t >= 0.3 then
		local previous = AimGeometry.posAt(samples, time - 0.3)
		for index = 1, 18 do
			local position = AimGeometry.posAt(samples, time - 0.3 + index / 60)
			if position and previous then flatSpeed += vector.new(position.X - previous.X, 0, position.Z - previous.Z).Magnitude end
			previous = position
		end
		flatSpeed /= 0.3
	end
	best.fast = mode == "nr" or velocity.Magnitude > 60 or flatSpeed > 26
	best.fresh = #samples < 2 or samples[#samples].t - samples[1].t < (state.freshSpan or 2.5)
	best.lowTrust = (state.lastTrust or 1) < (state.trustScaleT or 0.6)
	local index = #samples
	while index > 1 and (samples[index - 1].p - latest.p).Magnitude < 0.001 do index -= 1 end
	local frozen = time - samples[index].t
	if frozen >= 0.04 and frozen < 1.5 and vector.new(latest.md.X, 0, latest.md.Z).Magnitude > 0.5 then best.frozenT = frozen end
	best.air = (cloud.airborne or latest.st == types.Jumping or AimMotion.jumpTime(environment, state, samples, time) ~= nil) and not cloud.stuck
	best.takeoff = best.air and not (latest.air or latest.st == types.Climbing)
	return best, lines
end

function AimPlan.plan(context, state, character, requireSight)
	local original = state.hist
	local filtered = AimMotion.despike(context.environment, state, original)
	if filtered == original then return AimPlan.raw(context, state, character, requireSight) end
	if state.jitNoDespike ~= false and state.jitOn ~= false and #original > 0
		and AimMotion.jitterAxis(context, state, original, original[#original].t, state.L) then
		return AimPlan.raw(context, state, character, requireSight)
	end
	state.hist, state.histRaw = filtered, original
	local ok, result = pcall(AimPlan.raw, context, state, character, requireSight)
	state.hist, state.histRaw = original, nil
	if not ok then error(result, 0) end
	return result
end

local AimTiming = {}

function AimTiming.configure(state, settings)
	state.window, state.airPatT2, state.maxThink = 0.95, 0.9, 0.1
	state.quick100, state.q100Need, state.q100Floor = true, 0, 0
	state.hpMdS, state.mdsW, state.jFlagLead, state.landExtra = 0.6, 0.2, 0.05, 0.06
	state.spikeOn, state.spikeNeed, state.caW, state.caOthers = true, 2, 1, 0.25
	state.orbit, state.kinClamp, state.colFastMax, state.tiltFastMax = true, true, 40, 40
	state.fastWin, state.arc3VelK, state.tauFastK, state.oscMinRev = 1, 0.3, 0.75, 2
	state.jitOn, state.jitNoDespike, state.autoCalmV, state.autoCalmMax = true, false, 40, 4
	state.orbitFastMax, state.clusterRev = 60, 1
	AimTiming.apply(state, settings)
end

function AimTiming.apply(state, settings)
	state.quick100 = settings.shotTiming == "Instant"
	state.maxThink = state.quick100 and 0.1 or 0.8
end

function AimTiming.need(state, plan, elapsed)
	if state.quick100 == true then
		if plan and (plan.fast or plan.anom) and elapsed < (state.cheatWait or 0) then return state.cheatNeed or 0.6 end
		local initial = state.q100Need or 0.6
		return initial - (initial - (state.q100Floor or 0.15)) * math.clamp(elapsed / (state.q100Ramp or 0.07), 0, 1)
	end
	local initial = 0.55 - 0.3 * math.clamp(elapsed / 0.6, 0, 1) ^ 1.5
	if plan and plan.spike and state.spikeImm == true then return math.min(initial, 0.15) end
	if plan and (plan.anom or plan.fast) and state.anomImm == true then return math.min(initial, 0.15) end
	if plan and plan.takeoff and state.takeHold and elapsed < state.takeHold and not plan.fast and not plan.fresh then return 2 end
	if plan and plan.air and state.airPat ~= false and state.modern ~= false and not plan.fast and not plan.fresh then
		if elapsed < (plan.takeoff and state.takeT or state.airPatT or 0.8) then return state.airPatNeed or 0.95 end
		local second = state.airPatT2 == nil and 1.1 or state.airPatT2
		if second and elapsed < second then return state.airPatNeed2 or 0.6 end
		return 0
	end
	if plan and plan.frozenT and state.frzWait == true then
		if elapsed < (state.frzWaitT or 0.6) then return state.frzNeed or 0.95 end
		return 0
	end
	if plan and state.quick ~= false and not plan.fast and not plan.fresh then
		local need = state.modern == false and 0.6 or (state.quickNeed or 0.7)
		if plan.lowTrust and state.trustScale ~= false then need = state.quickNeedLie or 0.6 end
		if elapsed < (state.quickWin or 0.3) then return need end
		local second = state.quickWin2 == nil and 0.8 or state.quickWin2
		if second and elapsed < second then
			local value = math.min(need, state.quickNeed2 or 0.7)
			local target = state.quickRampTo == nil and 0.55 or state.quickRampTo
			if target then
				local first = state.quickWin or 0.3
				value += (math.min(target, value) - value) * math.clamp((elapsed - first) / math.max(second - first, 0.001), 0, 1)
			end
			return value
		end
		return 0
	end
	if plan and plan.air and state.airWait ~= false then
		if elapsed < 0.75 then return 0.9 end
		if elapsed < 0.9 then return 0.6 end
		return 0.25
	end
	if state.groundWait ~= false then
		if elapsed < 0.35 then return 0.9 end
		if elapsed < 0.7 then return 0.75 end
		if elapsed < 0.9 then return 0.5 end
		return 0.25
	end
	return initial
end

function AimTiming.pathSpeed(environment, samples, time, window)
	local previous, distance, first = nil, 0, nil
	for index = #samples, 1, -1 do
		local sample = samples[index]
		if time - sample.t > window then break end
		if previous then distance += environment.Vector3.new(previous.X - sample.p.X, 0, previous.Z - sample.p.Z).Magnitude end
		previous, first = sample.p, sample.t
	end
	if not first or time - first < 0.05 then return 0 end
	return distance / (time - first)
end

function AimTiming.autoNeed(context, state, plan, elapsed)
	local now, target = context.environment.os.clock(), state.target
	local desync = state.ds
	if desync and desync.backAt and (not target or desync.c == target) and now - desync.backAt < (state.dsWinT or 0.9) then
		return math.max(state.dsNeedMin or 0.3, (state.dsNeed or 0.6) - 2 * (now - desync.backAt))
	end
	local spoof = state.sp
	if spoof and not spoof.on and spoof.c == target and spoof.endAt and now - spoof.endAt < (state.spWinT or 0.9) then
		return math.max(state.dsNeedMin or 0.3, (state.dsNeed or 0.6) - 2 * (now - spoof.endAt))
	end
	if state.autoPatient == false then return AimTiming.need(state, plan, elapsed) end
	local quick = state.quick100
	state.quick100 = false
	local ok, need = pcall(AimTiming.need, state, plan, elapsed)
	state.quick100 = quick
	need = ok and need or 0.5
	if plan and (plan.fast or plan.anom) then need = math.max(need, state.autoFastNeed or 0.45) end
	if state.autoCalmV and elapsed < (state.autoCalmMax or 2.5) then
		local history = state.hist
		if history and #history > 1 and AimTiming.pathSpeed(context.environment, history, history[#history].t, state.autoCalmWin or 0.2) > state.autoCalmV then
			need = math.max(need, state.autoCalmNeed or 2)
		end
	end
	return need
end

local AimEngine = {}

function AimEngine.spoofVelocity(environment, state, character)
	if state.spoofOn == false or state.target ~= character or #state.hist < 4 then return nil end
	local samples, count, spoofed, velocity = state.hist, 0, 0, nil
	local time = samples[#samples].t
	for index = #samples, 1, -1 do
		local sample = samples[index]
		if time - sample.t > 0.35 then break end
		count += 1
		if sample.vr then spoofed, velocity = spoofed + 1, velocity or sample.vr end
	end
	if count < 4 or spoofed < count * 0.6 or not velocity then return nil end
	return velocity
end

function AimEngine.spoofPlan(context, state, plan, character)
	local velocity = AimEngine.spoofVelocity(context.environment, state, character)
	if not velocity or velocity.Magnitude < 1 then return nil end
	local highest, position
	for _, hypothesis in plan.hyps or {} do if not highest or hypothesis.w > highest.w then highest = hypothesis end end
	if highest and highest.traj then
		local ok, predicted = pcall(AimMotion.trajectoryAt, highest.traj, state.L + state.shiftL())
		if ok and context.environment.typeof(predicted) == "Vector3" then position = predicted end
	end
	if not position then
		local root = character:FindFirstChild("HumanoidRootPart")
		local direction = (plan.e - plan.o).Unit
		if root then position = plan.o + direction * (root.Position - plan.o):Dot(direction) end
	end
	if not position or position.X ~= position.X then return nil end
	local sign, distance = state.vsLock or state.vsNext or 1, math.clamp(velocity.Magnitude * (state.spoofT or 0.1), 80, 9000)
	local origin, direction = position + velocity.Unit * (distance * sign), velocity.Unit * -sign
	if AimTarget.innocentRisk(context, state, {origin = origin, direction = direction, distance = distance + 250, character = character}) then
		if state.say then state.say("SPOOF skip: innocent on line") end
		return nil
	end
	local result = table.clone(plan)
	result.o, result.e, result.kind, result.anom = origin, position + direction * 2, tostring(plan.kind) .. (sign > 0 and "+vs" or "-vs"), true
	if state.say then
		state.say(string.format("SPOOF v=(%.0f,%.0f,%.0f) sign=%d D=%.0f p=(%.1f,%.1f,%.1f)",
			velocity.X, velocity.Y, velocity.Z, sign, distance, position.X, position.Y, position.Z))
	end
	return result, sign
end

function AimEngine.send(context, state, plan, character, reason, clickTime)
	local environment = context.environment
	local gun = AimTarget.gun(context, state)
	local shoot = gun and gun:FindFirstChild("Shoot")
	if not shoot or plan.o.X ~= plan.o.X or plan.e.X ~= plan.e.X or (plan.e - plan.o).Magnitude < 0.3 then return false end
	local sign
	if context.configuration.sheriff.wallbang and state.spoofOn ~= false and state.spShots == true then
		local ok, alternate, alternateSign = pcall(AimEngine.spoofPlan, context, state, plan, character)
		if ok and alternate then plan, sign = alternate, alternateSign end
	end
	local globals, now = environment.getgenv(), environment.os.clock()
	pcall(function() globals.__pulseShotHold = now + (state.holdFor or 0.35) end)
	pcall(function()
		local antiAim = rawget(globals, "__pulseAntiAim")
		if antiAim and antiAim.desyncAt and environment.os.clock() - antiAim.desyncAt < 0.2 then
			globals.__pulseShotHold = math.max(tonumber(globals.__pulseShotHold) or 0, environment.os.clock() + 0.45)
		end
	end)
	local root, previous = character:FindFirstChild("HumanoidRootPart"), state.pending
	state.pending = {t = environment.os.clock(), o = plan.o, e = plan.e, kind = plan.kind, score = plan.score, c = character,
		reason = reason, tp = root and root.Position, manual = reason ~= "auto",
		tries = previous and previous.c == character and previous.retry and previous.tries + 1 or 0,
		mode = plan.mode or "std", shift = state.shiftL(), lag = state.shift, anom = plan.anom, vsSign = sign}
	local blocked = false
	pcall(function() blocked = AimTarget.muzzleState(context, state) end)
	local guard, geometry = AimTarget.guardInfo(context), nil
	pcall(function()
		local own = context.player.Character
		local ownRoot, head = own and own:FindFirstChild("HumanoidRootPart"), own and own:FindFirstChild("Head")
		local muzzle = ownRoot and ownRoot:FindFirstChild("GunRaycastAttachment")
		local camera, shift = context.workspace.CurrentCamera, AimTarget.selfShift(context, state)
		geometry = {hp = ownRoot and ownRoot.Position + shift, hl = ownRoot and ownRoot.CFrame.LookVector,
			hd = head and head.Position + shift, mz = muzzle and muzzle.WorldPosition + shift,
			cp = camera and camera.CFrame.Position, cl = camera and camera.CFrame.LookVector}
	end)
	local hook = globals.__pulseAim
	if hook then hook.bypass = true end
	local sent = pcall(function() shoot:FireServer(environment.CFrame.new(plan.o, plan.e), environment.CFrame.new(plan.e)) end)
	if hook then hook.bypass = false end
	if guard and guard.request and (guard.guarding or guard.blocked) then guard.request(state.mzAfter or 0.2) end
	if sent then
		state.stats.fired += 1
		local pending = state.pending
		if pending then
			pending.mz = guard and (guard.blocked and "noPose" or (guard.guarding and "guard" or "clear")) or (blocked and "blocked" or "clear")
			if guard and not guard.blocked then pending.mzAge = environment.os.clock() - (guard.clearSince or 0) end
			pending.me, pending.pre, pending.post = geometry, state.target == character and table.clone(state.hist) or {}, {}
			pending.pingS = AimCalibration.pingShift(context, state)
			pcall(function() pending.body = AimGeometry.bodyModel(environment, character, true) end)
			local connection
			connection = context.runService.Heartbeat:Connect(function()
				if environment.os.clock() - pending.t > 0.66 or not character.Parent then connection:Disconnect(); return end
				local sample = AimTarget.sample(context, state, character)
				if sample then table.insert(pending.post, sample) end
			end)
		end
	end
	pcall(function()
		local highest
		for _, hypothesis in plan.hyps or {} do if not highest or hypothesis.w > highest.w then highest = hypothesis end end
		if not highest or not state.pending then return end
		state.pending.top = highest.kind
		state.pending.pred = {AimMotion.trajectoryAt(highest.traj, 0), AimMotion.trajectoryAt(highest.traj, 0.05), AimMotion.trajectoryAt(highest.traj, 0.1)}
		local sample = state.hist[#state.hist]
		state.pending.info = sample and string.format("st=%s md=(%.2f,%.2f) ws=%.0f air=%s", tostring(sample.st.Name),
			sample.md.X, sample.md.Z, sample.ws, tostring(sample.air)) or "?"
	end)
	local path = -1
	pcall(function()
		local history = state.hist
		if state.target ~= character or #history <= 2 then return end
		local time, previous, distance = history[#history].t, nil, 0
		for index = 0, 30 do
			local position = AimGeometry.posAt(history, time - 3 + index * 0.1)
			if position and previous then distance += environment.Vector3.new(position.X - previous.X, 0, position.Z - previous.Z).Magnitude end
			previous = position
		end
		path = distance
	end)
	if state.pending then state.pending.mvPath = path end
	return sent
end

function AimEngine.fireFor(context, state, character, manual, requireSight)
	if not character or not character.Parent then return false end
	local environment, now = context.environment, context.environment.os.clock()
	local root = character:FindFirstChild("HumanoidRootPart")
	local own = context.player.Character
	local ownRoot = own and own:FindFirstChild("HumanoidRootPart")
	if root and ownRoot then
		local position = root.Position
		local far = position.X ~= position.X or position.Y ~= position.Y or position.Z ~= position.Z or position.Magnitude > (state.dsFar or 1000000)
		if far then
			if manual then state.dsArm = {c = character, untilT = now + (state.dsArmT or 1.2), needLos = requireSight} end
			return manual and true or false
		end
		local spoof = state.sp
		if spoof and spoof.on and spoof.c == character and now >= (state.spPassUntil or 0) then
			if manual then
				state.spArm = {c = character, untilT = now + (state.spArmT or 2), needLos = requireSight}
				return true
			end
			if now - spoof.since < (state.spAutoWait or 2.5) then return false end
		end
		if ((position - ownRoot.Position - AimTarget.selfShift(context, state)).Magnitude > (state.maxDist or 3000)
			or position.Y < context.workspace.FallenPartsDestroyHeight + 20) and root.AssemblyLinearVelocity.Magnitude > (state.flungSpeed or 350) then
			return false
		end
	end
	if state.pending and not state.pending.dead and now - state.pending.t < 0.5 or state.queued then return manual and true or false end
	local function queue()
		state.queued = {c = character, needLos = requireSight, clickAt = now, waitFrom = now, manual = true}
	end
	if state.target ~= character then
		state.forced, state.forcedAt = character, now
		if manual then queue(); return true end
		return false
	end
	if now - state.lastAccepted < state.cooldown then
		if manual then
			local remaining = state.cooldown - (now - state.lastAccepted)
			if remaining < (state.maxThink or 0.1) - 0.02 then queue() end
			return true
		end
		return false
	end
	local clear, retry = AimTarget.clearMuzzle(context, state)
	if not clear and retry then
		if manual then queue() end
		return manual
	end
	local plan = state.plan(character, requireSight)
	if not plan then
		if manual then queue() end
		return manual and true or false
	end
	local need = state.minAuto
	if not manual then
		if not state.autoFrom or now - (state.autoLast or 0) > 0.5 then state.autoFrom = now end
		state.autoLast = now
		need = AimTiming.autoNeed(context, state, plan, now - state.autoFrom)
	end
	if plan.score >= (manual and AimTiming.need(state, plan, 0) or need) then
		state.autoFrom = nil
		return state.send(plan, character, manual and "manual" or "auto", now)
	end
	if not manual then return false end
	queue()
	state.queued.plans, state.queued.bestScore = 1, plan.score
	return true
end

function AimEngine.flushQueue(context, state)
	local queued = state.queued
	if not queued then return end
	local now = context.environment.os.clock()
	queued.clickAt, queued.waitFrom = queued.clickAt or now, queued.waitFrom or queued.clickAt or now
	local deadline = queued.clickAt + (state.maxThink or 0.1)
	if queued.hardUntil then deadline = math.max(deadline, queued.hardUntil) end
	if now > deadline + (state.capGrace or 0.03) or not (queued.c and queued.c.Parent) or not AimTarget.gun(context, state) then
		state.queued = nil
		return
	end
	if now - state.lastAccepted < state.cooldown then queued.nr = (queued.nr or 0) + 1; return end
	if state.target ~= queued.c then queued.tm = (queued.tm or 0) + 1; return end
	local root = queued.c:FindFirstChild("HumanoidRootPart")
	if root then
		local position = root.Position
		if position.X ~= position.X or position.Y ~= position.Y or position.Z ~= position.Z or position.Magnitude > (state.dsFar or 1000000) then
			state.dsArm, state.queued = {c = queued.c, untilT = now + (state.dsArmT or 1.2), needLos = queued.needLos}, nil
			return
		end
	end
	local spoof = state.sp
	if spoof and spoof.on and spoof.c == queued.c and now >= (state.spPassUntil or 0) then
		state.spArm, state.queued = {c = queued.c, untilT = now + (state.spArmT or 2), needLos = queued.needLos}, nil
		return
	end
	local cost = (state.frameDt or 0.017) * 1.2 + (state.planCost or 0.006)
	local lastChance = now + cost > deadline
	if not AimTarget.clearMuzzle(context, state) then
		queued.mzWait = true
		local guard = AimTarget.guardInfo(context)
		local hardAt, hardAge = guard and guard.hardAt, state.mzHardAge or 0.13
		if hardAt and now - hardAt < hardAge then
			local hardUntil = math.min(queued.clickAt + (state.mzHardCap or 0.22), hardAt + hardAge)
			if not queued.hardUntil or hardUntil > queued.hardUntil then
				queued.hardUntil = hardUntil
				deadline = math.max(deadline, hardUntil)
				lastChance = now + cost > deadline
			end
		end
		if not lastChance then queued.mzw = (queued.mzw or 0) + 1; return end
		queued.mzForced = true
	end
	if queued.nextPlan and now < queued.nextPlan and not lastChance then return end
	queued.nextPlan = now + (state.planGap or 0.035)
	local started = context.environment.os.clock()
	local plan = state.plan(queued.c, queued.needLos)
	state.planCost = (state.planCost or 0.006) + (math.min(context.environment.os.clock() - started, 0.05) - (state.planCost or 0.006)) * 0.2
	queued.plans = (queued.plans or 0) + 1
	if not plan then return end
	queued.bestScore = queued.bestScore and math.max(queued.bestScore, plan.score) or plan.score
	local elapsed = now - queued.clickAt
	if lastChance or plan.score >= AimTiming.need(state, plan, elapsed)
		or now + (state.planGap or 0.035) > deadline and plan.score >= (state.lastChance or 0.1) then
		state.queued = nil
		state.send(plan, queued.c, queued.mzForced and "queue-mz" or "queue", queued.clickAt)
	end
end

function AimEngine.record(context, state, shot, result, endpoint, part)
	local environment = context.environment
	environment.task.delay(0.7, function()
		pcall(function()
			local function jsonVector(value)
				if environment.typeof(value) ~= "Vector3" then return "null" end
				return string.format("[%.3f,%.3f,%.3f]", value.X, value.Y, value.Z)
			end
			local geometry = shot.me
			local me = "null"
			if geometry then
				me = string.format('{"hp":%s,"hl":%s,"hd":%s,"mz":%s,"cp":%s,"cl":%s}',
					jsonVector(geometry.hp), jsonVector(geometry.hl), jsonVector(geometry.hd),
					jsonVector(geometry.mz), jsonVector(geometry.cp), jsonVector(geometry.cl))
			end
			local rows = {}
			for _, sample in AimCalibration.shotTrajectory(shot) do
				if sample.t < shot.t - 0.6 or sample.t > shot.t + 0.65 then continue end
				local velocity = environment.typeof(sample.v) == "Vector3" and sample.v or environment.Vector3.zero
				table.insert(rows, string.format("[%.4f,%.3f,%.3f,%.3f,%.2f,%.2f,%.1f,%d,%s,%s,%.1f,%.1f,%.1f]",
					sample.t - shot.t, sample.p.X, sample.p.Y, sample.p.Z, sample.md.X, sample.md.Z, sample.ws,
					sample.st.Value, sample.air and "1" or "0", sample.jump and "1" or "0", velocity.X, velocity.Y, velocity.Z))
			end
			local line = string.format('{"t":%.3f,"kind":"%s","score":%.3f,"res":"%s","part":"%s","o":[%.3f,%.3f,%.3f],"e":[%.3f,%.3f,%.3f],"end":%s,"L":%.3f,"D":%.3f,"k":%.2f,"emd":%.2f,"ecv":%.2f,"reason":"%s","ping":%.3f,"mz":"%s","mv":%.1f,"me":%s,"rows":[%s]}',
				shot.t, tostring(shot.kind), shot.score or -1, result, tostring(part), shot.o.X, shot.o.Y, shot.o.Z,
				shot.e.X, shot.e.Y, shot.e.Z, jsonVector(endpoint), state.L, state.D, state.k, state.err.md, state.err.cv,
				tostring(shot.reason), context.player:GetNetworkPing(), tostring(shot.mz), shot.mvPath or -1, me, table.concat(rows, ","))
			local file = "PulseHub/aimx_shots.jsonl"
			if environment.isfile(file) then environment.appendfile(file, line .. "\n"); return end
			environment.writefile(file, line .. "\n")
		end)
	end)
end

function AimEngine.onFired(context, state, tool, start, endpoint, hit)
	local environment = context.environment
	local shot, own = state.pending, false
	pcall(function()
		own = environment.typeof(tool) == "Instance" and context.player.Character ~= nil and tool:IsDescendantOf(context.player.Character)
	end)
	if not own then return end
	local previous = state.trueAccepted or 0
	state.lastAccepted = environment.os.clock() - state.echo * 0.5
	state.trueAccepted = state.lastAccepted
	if not shot then return end
	state.pending = nil
	local latency = environment.os.clock() - shot.t
	state.echo += (latency - state.echo) * 0.3
	state.lastAccepted, state.trueAccepted = shot.t, shot.t
	local gap = shot.t - previous
	pcall(function()
		if environment.typeof(start) ~= "Vector3" or environment.typeof(endpoint) ~= "Vector3" or not shot.o or not shot.e then return end
		local path = shot.e - shot.o
		if path.Magnitude <= 0.01 then return end
		local direction, delta = path.Unit, endpoint - shot.o
		if (delta - direction * delta:Dot(direction)).Magnitude > 1.5 or (start - shot.o).Magnitude > 0.5 then shot.offLine = true end
	end)
	if gap > 2.4 and gap < state.cooldown + 0.25 then
		state.cdLo = math.max((state.cdLo or 0) - 0.001, 0)
		state.cooldown = math.clamp(math.max(math.min(state.cooldown, gap) - 0.04, state.cdLo), state.cdFloor, 5.5)
	end
	local success = environment.typeof(hit) == "Instance" and shot.c and hit:IsDescendantOf(shot.c)
	if success then
		state.stats.hit += 1
		local history, direction = state.hist, (shot.e - shot.o).Unit
		local velocity = AimGeometry.kinVelocity(environment, history, math.min(shot.t, history[#history] and history[#history].t or shot.t), 0.1)
			or environment.Vector3.zero
		local horizontal = environment.Vector3.new(velocity.X, 0, velocity.Z)
		local core = hit.Name == "HumanoidRootPart" or hit.Name == "UpperTorso" or hit.Name == "LowerTorso" or hit.Name == "Torso"
		local estimate, error
		if (core and horizontal.Magnitude > 8 or velocity.Magnitude > 40) and velocity.Magnitude > 1
			and math.abs(velocity.Unit:Dot(direction)) > 0.6 and environment.typeof(endpoint) == "Vector3" and #history > 0 then
			local last = history[#history]
			for offset = -0.15, 0.45, 0.005 do
				local time = shot.t + offset
				local position = time <= last.t and AimGeometry.posAt(history, time) or last.p + velocity * (time - last.t)
				if not position then continue end
				local delta = endpoint + direction * 0.5 - position
				local perpendicular = (delta - direction * delta:Dot(direction)).Magnitude
				local current = math.abs(delta:Dot(direction)) + perpendicular * 0.25
				if not error or current < error then error, estimate = current, offset end
			end
		end
		local accepted = estimate and error and error < (core and 2 or 3) and estimate or nil
		environment.task.delay(0.7, function()
			if shot.anom or (shot.mvPath or 0) >= (state.tauMissMaxV or 60) and state.tauFastHits ~= true then return end
			local ok = pcall(AimCalibration.tauEvidence, context, state, shot, true, endpoint)
			if ok and state.tauShots then AimCalibration.save(context, state) end
		end)
		if accepted and shot.mode == "nr" then
			state.nrCalib = (state.nrCalib or 0) + 1
			local difference = estimate - state.Lnr - AimCalibration.pingShift(context, state) - (shot.shift or 0)
			state.Lnr = math.clamp(state.Lnr + difference * (state.nrCalib < 4 and 0.4 or 0.15), 0, 0.5)
			state.Lnrsd = math.clamp(state.Lnrsd + (math.abs(difference) - state.Lnrsd) * 0.2, 0.03, 0.12)
		end
		if accepted and shot.mode ~= "nr" and not shot.anom then state.calib = (state.calib or 0) + 1 end
		if shot.vsSign then state.vsLock, state.vsNext, state.vsMiss = shot.vsSign, nil, 0 end
		AimCalibration.save(context, state)
		AimEngine.record(context, state, shot, "hit", endpoint, hit.Name)
		return
	end
	state.stats.miss += 1
	if shot.vsSign then
		if state.vsLock then
			state.vsMiss = (state.vsMiss or 0) + 1
			if state.vsMiss >= 3 then
				state.vsLock, state.vsMiss, state.vsNext = nil, 0, -shot.vsSign
				AimCalibration.save(context, state)
			end
		end
		if not state.vsLock then state.vsNext = -shot.vsSign end
	end
	AimEngine.record(context, state, shot, "miss", endpoint, environment.typeof(hit) == "Instance" and hit:GetFullName() or "nil")
	environment.task.delay(0.7, function()
		if shot.anom or (shot.mvPath or 0) >= (state.tauMissMaxV or 60) then return end
		local ok = pcall(AimCalibration.tauEvidence, context, state, shot, false, endpoint)
		if ok and state.tauShots then AimCalibration.save(context, state) end
	end)
end

function AimEngine.tick(context, state, runtime)
	if not state.alive then return end
	local environment = context.environment
	local now = environment.os.clock()
	if not state.forced and not state.queued then
		local gun = false
		pcall(function()
			local character, backpack = context.player.Character, context.player:FindFirstChildOfClass("Backpack")
			gun = character ~= nil and character:FindFirstChild("Gun") ~= nil or backpack ~= nil and backpack:FindFirstChild("Gun") ~= nil
		end)
		if not gun then
			if now - runtime.lastNoGun < 0.1 then return end
			runtime.lastNoGun = now
		end
	end
	pcall(function() AimTarget.track(context, state, context.roles()) end)
	now = environment.os.clock()
	local spoof = state.sp
	if spoof.c ~= state.target then spoof.c, spoof.on, spoof.since, spoof.endAt = state.target, false, 0, nil end
	if state.target then
		local ok, velocity = pcall(AimEngine.spoofVelocity, environment, state, state.target)
		local active = ok and environment.typeof(velocity) == "Vector3"
		if active and not spoof.on then spoof.on, spoof.since = true, now end
		if not active and spoof.on then spoof.on, spoof.endAt = false, now end
	end
	local armed = state.spArm
	if armed then
		if not armed.c or not armed.c.Parent then state.spArm = nil end
		if armed.c and armed.c.Parent and state.target == armed.c and not state.queued and #state.hist >= 8 then
			local active = spoof.on and spoof.c == armed.c
			if active and now > armed.untilT or not active then
				state.spArm, state.spPassUntil = nil, now + 0.6
				pcall(state.fireFor, armed.c, true, armed.needLos)
			end
		end
	end
	armed = state.dsArm
	if armed then
		if now > armed.untilT or not armed.c or not armed.c.Parent then state.dsArm = nil end
		local desync = state.ds
		if state.dsArm and state.target == armed.c and desync and desync.backAt and desync.c == armed.c
			and now - desync.backAt < (state.dsWinT or 0.9) and #state.hist >= 8 and not state.queued then
			state.dsArm = nil
			pcall(state.fireFor, armed.c, true, armed.needLos)
		end
	end
	if state.hbLast then state.frameDt = (state.frameDt or 0.017) + (math.clamp(now - state.hbLast, 0.004, 0.2) - (state.frameDt or 0.017)) * 0.1 end
	state.hbLast = now
	if not state.btCo and state.target and now - runtime.lastBacktest > 0.1 then
		runtime.lastBacktest = now
		local samples, parameters = table.clone(state.hist), AimTarget.moveParams(context)
		state.btCo = coroutine.create(function()
			state.btSlice = true
			pcall(AimMotion.backtest, context, state, samples, parameters)
			state.btSlice = false
		end)
	end
	if state.btCo then
		state.btT = environment.os.clock()
		local ok = coroutine.resume(state.btCo)
		if not ok or coroutine.status(state.btCo) == "dead" then state.btCo, state.btSlice = nil, false end
	end
	if state.target and now - runtime.lastFactor > 0.5 then
		runtime.lastFactor = now
		local ok, factor = pcall(AimMotion.speedFactor, environment, state, state.hist)
		if ok then state.k = factor end
	end
	if state.queued then pcall(AimEngine.flushQueue, context, state) end
	if state.autoRotateRestore and now > (state.autoRotateUntil or 0) then
		pcall(function() state.autoRotateRestore.AutoRotate = true end)
		state.autoRotateRestore = nil
	end
	local pending = state.pending
	if pending and not pending.dead and now - pending.t > math.max(0.28, state.echo * 2.5, context.player:GetNetworkPing() * 2.2 + 0.15) then
		pending.dead = true
		local gap, character = pending.t - (state.trueAccepted or 0), context.player.Character
		local holding = character ~= nil and character:FindFirstChild("Gun") ~= nil
		if holding and gap < state.cooldown + 0.6 and not pending.anom then
			if gap > 2.4 then state.cdLo = math.max(state.cdLo or 0, gap + 0.03) end
			state.cooldown = math.clamp(math.max(state.cooldown + 0.1, state.cdLo or 0), state.cdFloor, 5.5)
			state.lastAccepted = math.max(state.lastAccepted, now - state.cooldown + 0.12)
		end
		if pending.manual and pending.tries < 3 and pending.c and pending.c.Parent then
			pending.retry = true
			state.queued = {c = pending.c, needLos = false, clickAt = now, waitFrom = now, manual = true, hardUntil = now + 0.25}
		end
	end
	if state.forced and (not state.forced.Parent or now - (state.forcedAt or now) > 5) then state.forced = nil end
end

function AimEngine.install(context)
	local environment = context.environment
	local globals = environment.getgenv()
	local previous = rawget(globals, "__pulseAimXPrev")
	if type(previous) == "table" and type(previous.stop) == "function" then pcall(previous.stop) end
	local state, runtime = AimCalibration.create(), {lastNoGun = 0, lastBacktest = 0, lastFactor = 0}
	AimTiming.configure(state, context.configuration.sheriff)
	state.sp = {c = nil, on = false, since = 0, endAt = nil}
	state.posAt = AimGeometry.posAt
	state.hitsBody = function(body, position, origin, direction, distance)
		return AimGeometry.hitsBody(environment, {body = body, position = position, origin = origin, direction = direction, distance = distance})
	end
	state.say = function(message)
		table.insert(state.log, environment.os.date("%H:%M:%S") .. " " .. message)
		if #state.log > 300 then table.remove(state.log, 1) end
		if not state.logFile then return end
		pcall(function()
			local line = state.log[#state.log] .. "\n"
			if environment.isfile(state.logFile) then environment.appendfile(state.logFile, line); return end
			environment.writefile(state.logFile, line)
		end)
	end
	state.stop = function()
		state.alive = false
		if state.stopInventory then state.stopInventory() end
		for _, connection in state.conns do pcall(function() connection:Disconnect() end) end
	end
	state.plan = function(character, requireSight) return AimPlan.plan(context, state, character, requireSight) end
	state.send = function(plan, character, reason, clickTime) return AimEngine.send(context, state, plan, character, reason, clickTime) end
	state.fireFor = function(character, manual, requireSight) return AimEngine.fireFor(context, state, character, manual, requireSight) end
	state.applyTiming = function() AimTiming.apply(state, context.configuration.sheriff) end
	state.ready = function() return environment.os.clock() - state.lastAccepted >= state.cooldown end
	state.muzzleState = function() return AimTarget.muzzleState(context, state) end
	state.spActive = function(character) return state.sp.on and state.sp.c == character end
	state.spHot = function(character)
		return not state.sp.on and state.sp.c == character and state.sp.endAt ~= nil and environment.os.clock() - state.sp.endAt < (state.spWinT or 0.9)
	end
	state.dsHot = function(character)
		return state.ds ~= nil and state.ds.backAt ~= nil and (not character or state.ds.c == character)
			and environment.os.clock() - state.ds.backAt < (state.dsWinT or 0.9)
	end
	globals.__pulseAimX, globals.__pulseAimXPrev = state, state
	AimCalibration.load(context, state)
	pcall(function()
		if environment.isfolder and environment.makefolder and not environment.isfolder("PulseHub") then environment.makefolder("PulseHub") end
	end)
	state.logFile = "PulseHub/aimx_log.txt"
	environment.task.spawn(function()
		local services = context.storage:WaitForChild("ClientServices", 10)
		local weapons = services and services:WaitForChild("WeaponService", 10)
		local fired = weapons and weapons:WaitForChild("GunFired", 10)
		if not fired or not state.alive then return end
		table.insert(state.conns, context.connect(fired.OnClientEvent, function(...)
			if state.alive then pcall(AimEngine.onFired, context, state, ...) end
		end))
	end)
	table.insert(state.conns, context.connect(context.runService.Heartbeat, function() AimEngine.tick(context, state, runtime) end))
	pcall(state.say, string.format("start L=%.3f sd=%.3f D=%.3f", state.L, state.Lsd, state.D))
	return state
end

local SheriffRuntime = {}

function SheriffRuntime.target(context)
	local globals = context.environment.getgenv()
	local duel = rawget(globals, "__pulseDuel")
	if duel and duel.on then return duel.pick() end
	local roles = context.roles()
	for _, player in context.players:GetPlayers() do
		local role, character = roles[player.Name], player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if role and role.Role == "Murderer" and role.Dead ~= true and role.Killed ~= true and humanoid and humanoid.Health > 0 then
			return player, character
		end
	end
	return nil
end

function SheriffRuntime.gun(context)
	local character = context.player.Character
	local equipped = character and character:FindFirstChild("Gun")
	if equipped then return equipped end
	local backpack = context.player:FindFirstChild("Backpack")
	return backpack and backpack:FindFirstChild("Gun") or nil
end

function SheriffRuntime.flick(context, character, manual)
	if context.flicking or not SheriffRuntime.gun(context) then return end
	local environment, settings = context.environment, context.configuration.sheriff
	local camera = context.workspace.CurrentCamera
	local function target() return character:FindFirstChild("HumanoidRootPart") or character:FindFirstChild("Head") end
	if not camera or not target() then return end
	context.flicking = true
	local own = context.player.Character
	local root = own and own:FindFirstChild("HumanoidRootPart")
	local cameraStart, rootStart = camera.CFrame, root and root.CFrame
	local duration = math.clamp(0.35 - (settings.flickSpeed or 6) * 0.032, 0.02, 0.35)
	if settings.flickMouse ~= false and type(environment.mousemoverel) == "function" then
		local inset = environment.Vector2.new(0, 36)
		pcall(function() inset = context.guiService:GetGuiInset() end)
		local steps, movedX, movedY = math.max(1, math.floor(duration / 0.008)), 0, 0
		for index = 1, steps do
			if not context.isAlive() then context.flicking = false; return end
			local part = target()
			if not part then break end
			local position, visible = camera:WorldToViewportPoint(part.Position)
			if not visible then break end
			local x, y
			if context.inputService.MouseBehavior == environment.Enum.MouseBehavior.LockCenter then
				x, y = camera.ViewportSize.X * 0.5, camera.ViewportSize.Y * 0.5
			end
			if not x then
				local mouse = context.inputService:GetMouseLocation()
				x, y = mouse.X, mouse.Y - inset.Y
			end
			local remaining = steps - index + 1
			local dx, dy = (position.X - x) / remaining, (position.Y - y) / remaining
			movedX, movedY = movedX + dx, movedY + dy
			pcall(environment.mousemoverel, dx, dy)
			context.runService.RenderStepped:Wait()
		end
		if not context.isAlive() then context.flicking = false; return end
		pcall(context.aim.fireFor, character, manual, not settings.wallbang)
		local fraction = math.clamp((settings.flickReturn or 100) / 100, 0, 1)
		if fraction > 0 and (movedX ~= 0 or movedY ~= 0) then
			for _ = 1, steps do
				if not context.isAlive() then context.flicking = false; return end
				pcall(environment.mousemoverel, -movedX * fraction / steps, -movedY * fraction / steps)
				context.runService.RenderStepped:Wait()
			end
		end
		context.flicking = false
		return
	end
	local started = environment.os.clock()
	while environment.os.clock() - started < duration do
		if not context.isAlive() then context.flicking = false; return end
		local alpha, part = (environment.os.clock() - started) / duration, target()
		if part then
			pcall(function() camera.CFrame = cameraStart:Lerp(environment.CFrame.lookAt(cameraStart.Position, part.Position), alpha) end)
			if root and root.Parent then
				pcall(function()
					local point = environment.Vector3.new(part.Position.X, root.Position.Y, part.Position.Z)
					root.CFrame = root.CFrame:Lerp(environment.CFrame.lookAt(root.Position, point), alpha)
				end)
			end
		end
		context.runService.RenderStepped:Wait()
	end
	local part = target()
	if part then
		pcall(function() camera.CFrame = environment.CFrame.lookAt(cameraStart.Position, part.Position) end)
		if root and root.Parent then
			pcall(function() root.CFrame = environment.CFrame.lookAt(root.Position, environment.Vector3.new(part.Position.X, root.Position.Y, part.Position.Z)) end)
		end
	end
	if not context.isAlive() then context.flicking = false; return end
	pcall(context.aim.fireFor, character, manual, not settings.wallbang)
	local fraction, current = math.clamp((settings.flickReturn or 100) / 100, 0, 1), camera.CFrame
	local destination, rootCurrent = current:Lerp(cameraStart, fraction), root and root.CFrame
	local rootDestination = rootStart and rootCurrent and rootCurrent:Lerp(rootStart, fraction) or nil
	started = environment.os.clock()
	while environment.os.clock() - started < duration do
		if not context.isAlive() then context.flicking = false; return end
		local alpha = (environment.os.clock() - started) / duration
		pcall(function() camera.CFrame = current:Lerp(destination, alpha) end)
		if root and root.Parent and rootDestination and rootCurrent then pcall(function() root.CFrame = rootCurrent:Lerp(rootDestination, alpha) end) end
		context.runService.RenderStepped:Wait()
	end
	pcall(function() camera.CFrame = destination end)
	context.flicking = false
end

function SheriffRuntime.installHooks(context)
	local environment, settings = context.environment, context.configuration.sheriff
	local globals = environment.getgenv()
	globals.__pulseAim = globals.__pulseAim or {}
	local aim = globals.__pulseAim
	aim.on, aim.silent = not not settings.silentAim, false
	if not aim.origFire then
		pcall(function()
			local remote = environment.Instance.new("RemoteEvent")
			aim.origFire = remote.FireServer
			remote:Destroy()
		end)
	end
	local function targetPart()
		local duel = rawget(globals, "__pulseDuel")
		if duel and duel.on then
			local _, character = duel.pick(globals.__pulseFovOK)
			if not character then _, character = duel.pick() end
			return character and (character:FindFirstChild("HumanoidRootPart") or character:FindFirstChild("Head")) or nil
		end
		local _, character = SheriffRuntime.target(context)
		return character and (character:FindFirstChild("HumanoidRootPart") or character:FindFirstChild("Head")) or nil
	end
	aim.fire = function()
		local part = targetPart()
		local character = part and part.Parent
		if not character then return false end
		if globals.__pulseFovOK and not globals.__pulseFovOK(character) then return false end
		if settings.aimType == "Flick Shot" then
			if context.flicking then return true end
			if not SheriffRuntime.gun(context) or not context.workspace.CurrentCamera then return true end
			environment.task.spawn(SheriffRuntime.flick, context, character, true)
			return true
		end
		context.aim.fireFor(character, true, not settings.wallbang)
		return true
	end
	local pointInstalled = false
	local function installPointHook()
		if pointInstalled then return true end
		pcall(function()
			local services = context.storage:FindFirstChild("ClientServices")
			local module = services and services:FindFirstChild("WeaponService")
			local weapons = module and environment.require(module)
			if not weapons then return end
			local saved = globals.__pulseAimWS
			if saved and weapons.GetTargetPosition == saved.tgt and weapons.GetMouseTargetCFrame == saved.mouse then pointInstalled = true; return end
			local oldMouse, oldTarget = weapons.GetMouseTargetCFrame, weapons.GetTargetPosition
			local function position()
				if globals.__pulseAim and globals.__pulseAim.bypass then return nil end
				if not settings.silentAim and settings.aimType ~= "Flick Shot" then return nil end
				local own = context.player.Character
				if not own or not own:FindFirstChild("Gun") then return nil end
				local part = targetPart()
				if not part or globals.__pulseFovOK and not globals.__pulseFovOK(part.Parent) then return nil end
				return part.Position
			end
			local function mouse(self, ...)
				local point = position()
				if point then return environment.CFrame.new(point) end
				return oldMouse(self, ...)
			end
			local function target(self, ...)
				local point = position()
				if point then return environment.CFrame.new(point) end
				return oldTarget(self, ...)
			end
			weapons.GetMouseTargetCFrame, weapons.GetTargetPosition = mouse, target
			if weapons.GetMouseTargetCFrame == mouse and weapons.GetTargetPosition == target then
				globals.__pulseAimWS, pointInstalled = {mouse = mouse, tgt = target, origMouse = oldMouse, origTarget = oldTarget}, true
			end
		end)
		return pointInstalled
	end
	aim.installAimPointHook = installPointHook
	globals.__pulseAimGen = (globals.__pulseAimGen or 0) + 1
	local generation, hooked, notifiedLimited, notifiedMissing = globals.__pulseAimGen, false, false, false
	globals.__pulseHookCapOK = function()
		if type(environment.newcclosure) ~= "function" then return false end
		local original = function(value) return value end
		local ok, wrapper = pcall(environment.newcclosure, original)
		if not ok or type(wrapper) ~= "function" or wrapper == original then return false end
		local success, slow = pcall(function()
			local started = environment.os.clock()
			for index = 1, 3000 do wrapper(index) end
			return environment.os.clock() - started > 0.15
		end)
		return not (success and slow)
	end
	local function installNamecall()
		if hooked then return true end
		if type(environment.hookmetamethod) ~= "function" or type(environment.getnamecallmethod) ~= "function"
			or type(environment.newcclosure) ~= "function" or not globals.__pulseHookCapOK() then return false end
		local original
		local function intercept(remote, ...)
			local ok, method = pcall(environment.getnamecallmethod)
			local current = globals.__pulseAim
			if not ok or method ~= "FireServer" or not current or not current.on or current.bypass or globals.__pulseAimGen ~= generation then
				return original(remote, ...)
			end
			if environment.checkcaller then
				local success, caller = pcall(environment.checkcaller)
				if success and caller then return original(remote, ...) end
			end
			local handled = false
			pcall(function()
				if remote.Name == "Shoot" and remote.Parent and remote.Parent.Name == "Gun" and current.fire then handled = current.fire(remote) end
			end)
			if handled then return end
			return original(remote, ...)
		end
		local ok = pcall(function() original = environment.hookmetamethod(environment.__hostGame or environment.game, "__namecall", environment.newcclosure(intercept)) end)
		hooked = hooked or ok
		return hooked
	end
	local function notify(message)
		pcall(function() environment.game:GetService("StarterGui"):SetCore("SendNotification", {Title = "Aryze Hub", Text = message, Duration = 7}) end)
	end
	aim.installHook = function()
		if installNamecall() then return true end
		if installPointHook() then
			if not notifiedLimited then notifiedLimited = true; notify("Silent Aim: limited mode (V2 only, no Wallbang)") end
			return true
		end
		if not notifiedMissing then notifiedMissing = true; notify("Silent Aim: executor has no hooks. Use Auto Shoot.") end
		return false
	end
	if settings.silentAim then aim.installHook() end
end

function SheriffRuntime.install(context)
	local environment, settings = context.environment, context.configuration.sheriff
	local globals = environment.getgenv()
	local function allowed(character) return FovTarget.isInside({configuration = context.configuration, workspace = context.workspace}, character) end
	local function shoot(character, manual)
		if not character or not allowed(character) then return end
		if settings.aimType == "Flick Shot" then environment.task.spawn(SheriffRuntime.flick, context, character, manual); return end
		context.aim.fireFor(character, manual, not settings.wallbang)
	end
	globals.__pulseShotMurder = function()
		if not SheriffRuntime.gun(context) then return false end
		local player, character = SheriffRuntime.target(context)
		if not player or not character or not allowed(character) then return false end
		local own = context.player.Character
		local humanoid = own and own:FindFirstChildOfClass("Humanoid")
		if humanoid and not own:FindFirstChild("Gun") then
			local backpack = context.player:FindFirstChild("Backpack")
			local gun = backpack and backpack:FindFirstChild("Gun")
			if gun then
				pcall(function() humanoid:EquipTool(gun) end)
				local started = environment.os.clock()
				while not own:FindFirstChild("Gun") and environment.os.clock() - started < 0.5 do context.runService.Heartbeat:Wait() end
			end
		end
		if settings.aimType == "Universal" then
			local camera = context.workspace.CurrentCamera
			local target = character:FindFirstChild("HumanoidRootPart") or character:FindFirstChild("Head")
			if camera and target then pcall(function() camera.CFrame = environment.CFrame.lookAt(camera.CFrame.Position, target.Position) end) end
			context.aim.fireFor(character, true, not settings.wallbang)
			return true
		end
		shoot(character, true)
		return true
	end
	context.connect(context.runService.RenderStepped, function()
		local own = context.player.Character
		if settings.aimType ~= "Universal" or not own or not own:FindFirstChild("Gun") then return end
		local _, character = SheriffRuntime.target(context)
		local target = character and (character:FindFirstChild("HumanoidRootPart") or character:FindFirstChild("Head"))
		local camera = context.workspace.CurrentCamera
		if target and camera then pcall(function() camera.CFrame = camera.CFrame:Lerp(environment.CFrame.lookAt(camera.CFrame.Position, target.Position), 0.65) end) end
	end)
	local lastAuto, lastEquip = 0, 0
	context.connect(context.runService.Heartbeat, function()
		local aim, now = context.aim, environment.os.clock()
		local rapid = aim.alive and (aim.dsHot(aim.target) or aim.spHot(aim.target) or aim.spActive(aim.target))
		local interval = rapid and (aim.dsGap or 0.04) or 0.2
		if not settings.autoShoot or now - lastAuto <= interval or not SheriffRuntime.gun(context) then return end
		local player, character = SheriffRuntime.target(context)
		if not player or not character then return end
		pcall(function()
			if not allowed(character) then return end
			local own = context.player.Character
			local humanoid = own and own:FindFirstChildOfClass("Humanoid")
			if not humanoid or not (humanoid.Health > 0) then return end
			if not own:FindFirstChild("Gun") then
				if now - lastEquip < 1 then return end
				if not settings.wallbang then
					local head, root = own:FindFirstChild("Head"), character:FindFirstChild("HumanoidRootPart")
					if not head or not root then return end
					local parameters = environment.RaycastParams.new()
					parameters.FilterType, parameters.FilterDescendantsInstances = environment.Enum.RaycastFilterType.Exclude, {own, character}
					local hit = context.workspace:Raycast(head.Position, root.Position - head.Position, parameters)
					if hit and hit.Instance.Transparency < 0.9 then return end
				end
				local backpack = context.player:FindFirstChild("Backpack")
				local gun = backpack and backpack:FindFirstChild("Gun")
				if not gun then return end
				lastEquip = environment.os.clock()
				humanoid:EquipTool(gun)
				return
			end
			shoot(character, false)
		end)
		lastAuto = now
	end)
	SheriffRuntime.installHooks(context)
end

-- ligacao: mesma ordem do script do amigo (linhas 53898-54092)
-- Configuration (copia exata do amigo, linhas 3517-3727; sem o baked/JSON pronto)
local Configuration = {}
function Configuration.defaults(versions)
	return {
		active = true, antiFling = false, autoFlingSheriff = false,
		bhop = false, bhopKey = "", bhopPower = 5, bhopSound = true, bombJump = false,
		infJump = false, infJumpKey = "",
		afk = {on = true},
		invis = {on = false, key = ""},
		noclip = {on = false, key = ""},
		noclipCam = {on = false, key = ""},
		spin = {on = false, key = "", speed = 10},
		fly = {on = false, key = "", speed = 60, method = "Classic"},
		fakepos = {on = false, mode = "Orbit", rate = 6, amp = 3, face = true},
		xray = {on = false, strength = 0.7},
		farm = {method = "Under Map", speed = 21, fastSpeed = 24, tpSpeed = 25, tpDelay = 3,
			rejoin = true, zShoot = true, zKill = true, zFling = true, snow = false, snowOnly = false, ginger = false, gingerOnly = false},
		trade = {value = false},
		ui = {theme = "iOS", font = "Gotham", transparency = 0, stretch = 0, size = 1, lang = "en"},
		uis = {style = "Neon"},
		versions = versions or {},
		sheriff = {
			autoKill = false, wallbang = false, predEx = 0, autoShoot = false, shotTiming = "Accurate",
			aimVer = "V4", aimType = "Classic", gunEsp = false, silentAim = false, pblank = false,
			resolver = false, predict = 0.13, autoGun = false, flickMouse = true, flickSpeed = 6, flickReturn = 100,
			fov = {on = false, size = 220, r = 120, g = 220, b = 255},
		},
		rolesp = {
			on = false, murderer = true, sheriff = true, hero = true, innocent = true,
			highlight = true, showDist = true, showRole = true, showName = true, maxDist = 0,
			box = false, boxOwn = false, boxStyle = "Full", boxCol = {r = 255, g = 255, b = 255},
			skeleton = false, skelOwn = false, skelCol = {r = 0, g = 255, b = 140},
			tracers = false, tracerFrom = "Bottom",
		},
	}
end

function Configuration.merge(defaults, saved)
	local result = Configuration._copy(defaults)

	if type(saved) == "table" then
		Configuration._overlay(result, saved)
	end

	return result
end

function Configuration.defaultView(settings, versions)
	return setmetatable(Configuration.defaults(versions), {__index = function(_, key) return settings[key] end})
end

function Configuration._copy(value)
	if type(value) ~= "table" then return value end

	local result = {}
	for key, child in pairs(value) do
		result[key] = Configuration._copy(child)
	end

	return result
end

function Configuration._overlay(target, source)
	for key, value in pairs(source) do
		if type(value) == "table" and type(target[key]) == "table" then
			Configuration._overlay(target[key], value)
			continue
		end

		target[key] = Configuration._copy(value)
	end
end

function Configuration.migrate(settings)
	if type(settings.invis) == "table" then
		settings.invis.on = false
	end

	local sheriff = settings.sheriff
	if type(sheriff) == "table" then
		if not sheriff.aimV3Mig then
			sheriff.aimVer = "V3"
			sheriff.aimV3Mig = true
		end

		sheriff.aimVer = "V4"
		sheriff.aimV4Mig = true
	end

	local reserved = {W = true, A = true, S = true, D = true, Up = true, Down = true,
		Left = true, Right = true, Space = true}
	local function clearBinding(parent, key)
		if type(parent) == "table" and reserved[parent[key]] then
			parent[key] = ""
		end
	end

	clearBinding(settings, "bhopKey")
	clearBinding(settings, "bombJumpKey")
	clearBinding(settings, "infJumpKey")
	clearBinding(settings.invis, "key")
	clearBinding(settings.fly, "key")
	clearBinding(settings.spin, "key")
	clearBinding(sheriff, "shootKey")
	clearBinding(settings.ui, "menuKey")
end

function Configuration.load(environment, httpService, versions)
	local settings = Configuration.defaults(versions)
	settings.ctrl = {}

	if type(environment.isfile) ~= "function" or type(environment.readfile) ~= "function" then
		return settings
	end

	pcall(function()
		local key = environment.accountKey()
		local path = "PulseHubMM2_config_" .. key .. ".json"
		-- first run on this account: adopt the old shared file once so nobody loses their setup
		if not environment.isfile(path) and environment.isfile("PulseHubMM2_config.json") then path = "PulseHubMM2_config.json" end
		local saved

		for attempt = 1, 5 do
			if not environment.isfile(path) then return end

			local contents = environment.readfile(path)
			if type(contents) ~= "string" or contents == "" then return end

			local ok, decoded = pcall(httpService.JSONDecode, httpService, contents)
			if ok and type(decoded) == "table" then
				saved = decoded
				break
			end

			if attempt < 5 then environment.task.wait(0.3) end
		end

		if not saved then
			pcall(function()
				local backup = "PulseHubMM2_config_" .. key .. ".bak.json"
				if not environment.isfile(backup) then return end

				local contents = environment.readfile(backup)
				if type(contents) == "string" and contents ~= "" then
					local ok, decoded = pcall(httpService.JSONDecode, httpService, contents)
					if ok and type(decoded) == "table" then saved = decoded end
				end
			end)
		end

		-- Restore what this account had enabled last time.
		if saved then settings = Configuration.merge(settings, saved) end
		Configuration.migrate(settings)
	end)

	return settings
end

function Configuration.snapshot(context)
	local environment = context.environment
	local settings = context.sanitize(context.settings) or {}

	environment.pcall(function()
		if environment.type(settings.invis) == "table" then
			settings.invis.on = false
		end
	end)

	local animations
	environment.pcall(function()
		local controller = environment.rawget(environment.getgenv(), "__pulseFA")

		if controller and environment.type(controller.config) == "table" then
			animations = context.json:JSONEncode(controller.config)
		end
	end)

	if not animations then
		environment.pcall(function()
			if environment.isfile and environment.isfile("BundleAnimations/config.json") then
				animations = environment.readfile("BundleAnimations/config.json")
			end
		end)
	end

	local visuals, skins, nova
	local components = context.components

	environment.pcall(function()
		if components.visSnap then
			visuals = components.visSnap()
		end
	end)
	environment.pcall(function()
		if components.skinsSnap then
			skins = components.skinsSnap()
			return
		end

		if environment.isfile and environment.isfile("PulseHub/mm2_skins.json") then
			skins = environment.readfile("PulseHub/mm2_skins.json")
		end
	end)
	environment.pcall(function()
		nova = components.novaSnap()
	end)

	return {
		v = 1, game = "mm2", s = settings, fa = animations,
		vis = visuals, skins = skins, nova = nova, dev = components.devKind(),
	}
end


local function sheriffWire()
	local environment = getfenv()
	-- global do menu do amigo (InputBindings), que o GunFeature chama. sem menu: devolve nil
	local g = environment.getgenv()
	if type(rawget(g, "__pulseBindFromName")) ~= "function" then
		g.__pulseBindFromName = function() return nil end
	end
	-- mesmo caso: o atalho de teclado do menu do amigo. sem menu, nunca dispara
	if type(rawget(g, "__pulseBindReady")) ~= "function" then g.__pulseBindReady = function() return false end end
	if type(rawget(g, "__pulseBindHit")) ~= "function" then g.__pulseBindHit = function() return false end end
	local stubSection = setmetatable({}, { __index = function() return function() end end })
	local function connect(signal, callback)
		local connection = signal:Connect(callback)
		table.insert(S.connections, connection)
		return connection
	end
	if type(environment.accountKey) ~= "function" then
		environment.accountKey = function() return tostring(Player.UserId) end
	end
	local settings = Configuration.load(environment, game:GetService("HttpService"), {})
	if type(settings.sheriff) ~= "table" then settings.sheriff = {} end
	local sheriffCfg = settings.sheriff
	sheriffCfg.autoShoot = OPT.sheriffAutoShoot == true
	sheriffCfg.autoGun = OPT.sheriffAutoGun == true
	sheriffCfg.silentAim = OPT.sheriffSilent == true
	sheriffCfg.fov = type(sheriffCfg.fov) == "table" and sheriffCfg.fov or {}
	sheriffCfg.fov.on = OPT.sheriffFov == true
	local defaults = Configuration.defaultView(settings, {})
	local roles = RoleData.create({environment = environment, storage = ReplicatedStorage, players = Players})
	local context = {environment = environment, configuration = settings, defaults = defaults, section = stubSection,
		workspace = Workspace, players = Players, player = Player, roles = roles, runService = RunService,
		inputService = UserInputService, http = game:GetService("HttpService"), storage = ReplicatedStorage,
		collection = CollectionService, guiService = GuiService, coreGui = CoreGui, connect = connect,
		isAlive = alive}
	local _, gunDrops = GunFeature.installEsp(context)
	context.drops = gunDrops
	GunFeature.installAuto(context)
	local _, stopAntiAim = AntiAim.install(context)
	local _, stopMuzzleGuard = MuzzleGuard.install(context)
	context.aim = AimEngine.install(context)
	environment.getgenv().__pulseFovOK = function(character) return FovTarget.isInside(context, character) end
	sheriffCtxRef = context
	SheriffRuntime.install(context)
	return context
end

S.sheriffError = nil
if OPT.sheriff then
	local okWire, errWire = pcall(sheriffWire)
	if not okWire then
		S.sheriffError = tostring(errWire)
		warn("[MM2Farm v8] xerife nao iniciou: " .. tostring(errWire))
	end
end
end

do -- role farm (copiado do script do amigo, desligado por padrao: RoleFarmEnabled)
-- role_farm.lua: copia exata do script do amigo (FarmMotion 23474-24031, FarmRuntime duelo 24206-24328, RoleFarm 24996-25352)
-- stubs no fim: duel (modulo de duelo), aim.ready, context.translation/section. SEM o menu do amigo.


local FarmState = {}
local FARM_ROLES = {Zombie = true, Survivor = true, Vampire = true, Hunter = true, Villager = true, Freezer = true, Runner = true}
local FARM_OPTIONS = {"respawnOnFull", "antiFling", "avoidMurder", "autoFling", "killAura", "pickGun", "shootOnFull"}

function FarmState.create(context)
	local state = {enabled = false, round = false, active = false, session = 0, total = 0, rate = 0,
		respawnOnFull = false, antiFling = false, avoidMurder = false, autoFling = false, killAura = true,
		pickGun = true, shootOnFull = true, collected = {}, full = {}, skipped = {}, containers = {}, containersAt = 0,
		bagItems = {}, bagAt = 0, coinsStarted = 0, knownRound = false, forcedFull = false, snowSession = 0, snowPresent = false, gingerSession = 0, gingerPresent = false}
	local environment = context.environment
	pcall(function()
		local path = "PulseFarmMM2_config_" .. environment.accountKey() .. ".json"
		if not environment.isfile or not environment.readfile then return end
		if not environment.isfile(path) then path = "PulseFarmMM2_config.json" end
		if not environment.isfile(path) then return end
		local saved = context.http:JSONDecode(environment.readfile(path))
		if type(saved) ~= "table" then return end
		if type(saved.totalCoins) == "number" then state.total = saved.totalCoins end
		for _, key in FARM_OPTIONS do if type(saved[key]) == "boolean" then state[key] = saved[key] end end
	end)
	return state
end

function FarmState.save(context, state)
	if type(context.environment.writefile) ~= "function" then return end
	pcall(function()
		local saved = {totalCoins = state.total}
		for _, key in FARM_OPTIONS do saved[key] = state[key] end
		context.environment.writefile("PulseFarmMM2_config_" .. context.environment.accountKey() .. ".json", context.http:JSONEncode(saved))
	end)
end

function FarmState.roundStart(state, now, coinsStarted)
	state.round, state.skipped = true, {}
	if not coinsStarted then state.collected = {} end
	table.clear(state.full)
	state.forcedFull, state.coinsStarted, state.knownRound = false, coinsStarted and now or 0, true
	if not coinsStarted then state.active = false end
end

function FarmState.roundEnd(state)
	state.round, state.active, state.collected, state.forcedFull, state.coinsStarted = false, false, {}, false, 0
end

FarmState.SNOW_PATTERNS = {"snow", "flake"}

function FarmState.isSnowKind(kind)
	if type(kind) ~= "string" then return false end
	kind = kind:lower()
	for _, pattern in FarmState.SNOW_PATTERNS do if kind:find(pattern, 1, true) then return true end end
	return false
end

function FarmState.isSnowCoin(coin)
	if not coin then return false end
	return FarmState.isSnowKind(coin:GetAttribute("CoinID")) or FarmState.isSnowKind(coin:GetAttribute("CoinType"))
		or FarmState.isSnowKind(coin.Name)
end

-- Christmas event: gingerbread pickups. Matched loosely on CoinID / CoinType / part name,
-- so it still works if the event token is called "Gingerbread", "GingerbreadMan", "Cookie", etc.
FarmState.GINGER_PATTERNS = {"ginger", "cookie", "biscuit"}

function FarmState.isGingerKind(kind)
	if type(kind) ~= "string" then return false end
	kind = kind:lower()
	for _, pattern in FarmState.GINGER_PATTERNS do if kind:find(pattern, 1, true) then return true end end
	return false
end

function FarmState.isGingerCoin(coin)
	if not coin then return false end
	return FarmState.isGingerKind(coin:GetAttribute("CoinID")) or FarmState.isGingerKind(coin:GetAttribute("CoinType"))
		or FarmState.isGingerKind(coin.Name)
end

-- True when the coin is an event coin the user has switched on (snow and/or gingerbread).
function FarmState.isWantedEventCoin(farm, coin)
	return (farm.snow == true and FarmState.isSnowCoin(coin)) or (farm.ginger == true and FarmState.isGingerCoin(coin))
end

function FarmState.coinCollected(state, now, kind, count, maximum)
	if state.coinsStarted == 0 then state.coinsStarted = now end
	if type(kind) == "string" and type(count) == "number" and type(maximum) == "number" then state.full[kind] = count >= maximum end
	local name = type(kind) == "string" and kind or "Coin"
	local previous = state.collected[name] or 0
	if not state.knownRound and state.collected[name] == nil and type(count) == "number" and count > 1 then previous = count - 1 end
	local added = 1
	if type(count) == "number" then
		added = count >= previous and count - previous or count
		state.collected[name] = count
	end
	if added > 0 then state.session, state.total, state.dirty = state.session + added, state.total + added, true end
	if added > 0 and FarmState.isSnowKind(name) then state.snowSession = state.snowSession + added end
	if added > 0 and FarmState.isGingerKind(name) then state.gingerSession = state.gingerSession + added end
	return added
end

function FarmState.refreshBag(context, state)
	local gui = context.player:FindFirstChild("PlayerGui")
	local main = gui and gui:FindFirstChild("MainGUI")
	local game = main and main:FindFirstChild("Game")
	state.bag, state.bagItems = game and game:FindFirstChild("CoinBags") or nil, {}
	if not state.bag then return end
	for _, item in state.bag:GetDescendants() do
		if item.Name == "Full" and item:IsA("GuiObject") and not item:FindFirstAncestorWhichIsA("LuaSourceContainer") then
			table.insert(state.bagItems, item)
		end
	end
end

function FarmState.isFull(context, state, now)
	if state.forcedFull then return true end
	if state.coinsStarted == 0 then return false end
	local any, all = false, true
	for _, full in state.full do any = true; if not full then all = false end end
	if any and all then return true end
	if now - state.coinsStarted < 2 then return false end
	if not state.bag or not state.bag.Parent or now - state.bagAt > 2 then
		state.bagAt = now
		FarmState.refreshBag(context, state)
	end
	if not state.bag or not state.bag.Visible then return false end
	for _, item in state.bagItems do if item.Parent and item.Visible then return true end end
	return false
end

function FarmState.validCoin(context, state, coin)
	if context.environment.getgenv().__pulseAntiCoin or not coin or not coin.Parent or not coin:IsA("BasePart") then return false end
	if not coin:FindFirstChild("TouchInterest") or coin:GetAttribute("Collected") or state.skipped[coin] then return false end
	local id = coin:GetAttribute("CoinID")
	if id ~= nil and state.full[id] then return false end
	local farm = context.configuration.farm
	local wanted = FarmState.isWantedEventCoin(farm, coin)
	local eventPresent = (farm.snow == true and state.snowPresent) or (farm.ginger == true and state.gingerPresent)
	if eventPresent and not wanted then return false end
	local only = (farm.snow == true and farm.snowOnly == true) or (farm.ginger == true and farm.gingerOnly == true)
	if only and not wanted then return false end
	return true
end

function FarmState.containers(context, state, now)
	if now - state.containersAt < 0.5 then return state.containers end
	state.containersAt = now
	local containers, seen = {}, {}
	for _, object in context.workspace:GetChildren() do
		local container = object:FindFirstChild("CoinContainer")
		if container and not seen[container] then seen[container] = true; table.insert(containers, container) end
	end
	for _, coin in context.collection:GetTagged("ServerCoinPart") do
		local container = coin.Parent
		if container and not seen[container] and container ~= context.workspace and container:IsDescendantOf(context.workspace) then
			seen[container] = true
			table.insert(containers, container)
		end
	end
	state.containers = containers
	local snowFound, gingerFound = false, false
	local farm = context.configuration.farm
	if farm.snow == true or farm.ginger == true then
		for _, container in containers do
			for _, coin in container:GetChildren() do
				if coin:IsA("BasePart") and not coin:GetAttribute("Collected") and not state.skipped[coin]
					and not (state.full[coin:GetAttribute("CoinID")]) then
					if farm.snow == true and not snowFound and FarmState.isSnowCoin(coin) then snowFound = true end
					if farm.ginger == true and not gingerFound and FarmState.isGingerCoin(coin) then gingerFound = true end
				end
				if (snowFound or farm.snow ~= true) and (gingerFound or farm.ginger ~= true) then break end
			end
		end
	end
	state.snowPresent, state.gingerPresent = snowFound, gingerFound
	return containers
end

function FarmState.canFarm(context, state, roles)
	if context.environment.getgenv().__pulseRoleFarmHold or type(roles) ~= "table" then return false end
	local role = roles[context.player.Name]
	if not role or not role.Role then return false end
	if role.Dead ~= true and role.Killed ~= true then return true end
	local character = context.player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	return FARM_ROLES[tostring(role.Role)] == true and humanoid ~= nil and humanoid.Health > 0
end


local FarmRuntime = {}
local duel = { isFoe = function() return false end, alive = function() return false end }

local FarmMotion = {}

function FarmMotion.create()
	return {phase = "idle", gotT = 0, learn = {}, tries = 0, got = 0, fails = 0, info = {}, skip = {}, pending = {},
		att = {}, gapT = 4.5, tp = {}, containerAt = 0, containers = {}, filterAt = 0}
end

function FarmMotion.parts(character)
	local parts = {}
	if not character then return parts end
	local head = character:FindFirstChild("Head")
	if head then table.insert(parts, head) end
	for _, child in character:GetChildren() do
		if not child:IsA("Accessory") then continue end
		local handle = child:FindFirstChild("Handle")
		if handle then table.insert(parts, handle) end
	end
	for _, name in {"UpperTorso", "Torso", "HumanoidRootPart", "LowerTorso"} do
		local part = character:FindFirstChild(name)
		if part then table.insert(parts, part) end
	end
	return parts
end

function FarmMotion.touch(context, character, coin)
	local environment = context.environment
	if type(environment.firetouchinterest) ~= "function" or not character or not coin or not coin.Parent then return end
	local globals = environment.getgenv()
	if globals.__pulseInvis and globals.__pulseInvis.active then globals.__pulseInvisPause = environment.os.clock() + 0.35 end
	for _, part in FarmMotion.parts(character) do
		pcall(function() environment.firetouchinterest(part, coin, 0); environment.firetouchinterest(part, coin, 1) end)
	end
end

function FarmMotion.containers(context, state, motion, now)
	if now - motion.containerAt > 1 then
		motion.containerAt = now
		motion.containers = FarmState.containers(context, state, now)
	end
	return motion.containers
end

function FarmMotion.rayParams(context, state, motion, now)
	if not motion.rayParams then
		motion.rayParams = context.environment.RaycastParams.new()
		motion.rayParams.FilterType = context.environment.Enum.RaycastFilterType.Exclude
		pcall(function() motion.rayParams.RespectCanCollide = true end)
	end
	if now - motion.filterAt > 1 then
		motion.filterAt = now
		local ignored = {}
		for _, player in context.players:GetPlayers() do if player.Character then table.insert(ignored, player.Character) end end
		for _, container in FarmMotion.containers(context, state, motion, now) do table.insert(ignored, container) end
		motion.rayParams.FilterDescendantsInstances = ignored
	end
	return motion.rayParams
end

function FarmMotion.floor(context, state, motion, position, offset, depth, now)
	local vector = context.environment.Vector3
	local hit = context.workspace:Raycast(position + vector.new(0, offset or 0.5, 0), vector.new(0, -(depth or 50), 0),
		FarmMotion.rayParams(context, state, motion, now))
	return hit and hit.Position.Y or nil
end

function FarmMotion.coinInfo(context, state, motion, coin, now)
	if motion.info[coin] then return motion.info[coin] end
	local position = coin.Position
	local surface = FarmMotion.floor(context, state, motion, position, 0.5, 40, now) or position.Y - 3
	local hide = context.environment.Vector3.new(position.X, surface - 3.8, position.Z)
	local info = {surf = surface, hide = hide, exposed = FarmMotion.floor(context, state, motion, hide, 0, 7, now) ~= nil}
	motion.info[coin] = info
	return info
end

function FarmMotion.murderPenalty(state, position, murderer)
	if not murderer then return 0 end
	local distance = (position - murderer).Magnitude
	if distance < 24 then return state.avoidMurder and 1000000 or 300 end
	if distance < 48 then return (48 - distance) * 2 end
	return 0
end

function FarmMotion.choose(context, state, motion, position, murderer, now)
	local chosen, lowest
	for _, container in FarmMotion.containers(context, state, motion, now) do
		if not container.Parent then continue end
		for _, coin in container:GetChildren() do
			if not FarmState.validCoin(context, state, coin) or (motion.skip[coin] or 0) >= now or motion.pending[coin] then continue end
			local info = FarmMotion.coinInfo(context, state, motion, coin, now)
			local score = (info.hide - position).Magnitude + math.max(0, coin.Position.Y - info.hide.Y) * 1.2
			if info.exposed then score += 25 end
			score += FarmMotion.murderPenalty(state, coin.Position, murderer)
			if not lowest or score < lowest then chosen, lowest = coin, score end
		end
	end
	if chosen and state.avoidMurder and lowest >= 1000000 then return nil end
	return chosen, lowest
end

function FarmMotion.jump(context, motion, root, destination, forced, now)
	if not forced and (destination - root.Position).Magnitude <= 1000 then return false end
	root.CFrame = context.environment.CFrame.new(destination)
	root.AssemblyLinearVelocity, root.AssemblyAngularVelocity = context.environment.Vector3.zero, context.environment.Vector3.zero
	motion.goT, motion.jumps = now, (motion.jumps or 0) + 1
	return true
end

function FarmMotion.hideAt(context, state, motion, root, now)
	local floor = FarmMotion.floor(context, state, motion, root.Position, 9, 30, now)
	if not floor then return root.Position end
	local position = root.Position
	return context.environment.Vector3.new(position.X, math.min(position.Y, floor - 3.8), position.Z)
end

function FarmMotion.canShootAt(context, position, root)
	local environment, workspace = context.environment, context.workspace
	local character = root.Parent
	local head = character and character:FindFirstChild("Head")
	if not head then return true end
	local attachment = root:FindFirstChild("GunRaycastAttachment")
	local ray = environment.RaycastParams.new()
	ray.FilterType, ray.FilterDescendantsInstances = environment.Enum.RaycastFilterType.Exclude, {character}
	if not attachment then
		local overlap = environment.OverlapParams.new()
		overlap.FilterType, overlap.FilterDescendantsInstances = environment.Enum.RaycastFilterType.Exclude, {character}
		return #workspace:GetPartBoundsInBox(environment.CFrame.new(position + environment.Vector3.new(0, 1, 0)),
			environment.Vector3.new(5, 4.5, 5), overlap) == 0
	end
	local vector, frame = environment.Vector3, environment.CFrame
	local headLocal, muzzle = root.CFrame:PointToObjectSpace(head.Position), attachment.CFrame
	local offsets = {vector.zero, vector.new(0.2, 0, 0), vector.new(-0.2, 0, 0), vector.new(0, 0.2, 0), vector.new(0, -0.2, 0)}
	local function clear(pose)
		local endpoint = (pose * muzzle).Position
		for _, offset in offsets do
			local origin = pose * (headLocal + offset)
			local direction = endpoint - origin
			if direction.Magnitude > 0.001 and workspace:Raycast(origin, direction * ((direction.Magnitude + 0.6) / direction.Magnitude), ray) then return false end
		end
		return true
	end
	for index = 0, 7 do
		local pose = frame.new(position) * frame.Angles(0, index * math.pi / 4, 0)
		if clear(pose) and clear(pose * frame.Angles(0, math.rad(25), 0)) and clear(pose * frame.Angles(0, -math.rad(25), 0)) then return true end
	end
	return false
end

function FarmMotion.findShootSpot(context, root, position, startDepth)
	local vector = context.environment.Vector3
	local minimum = context.workspace.FallenPartsDestroyHeight + 25
	local depth = startDepth or 0
	for offset = depth, depth + 48, 2 do
		local candidate = position - vector.new(0, offset, 0)
		if candidate.Y < minimum then break end
		if FarmMotion.canShootAt(context, candidate, root) then return candidate, offset end
	end
	return position - vector.new(0, depth, 0), depth
end

function FarmMotion.shootSpot(context, state, motion, root, now)
	local spot = motion.spot
	local vector = context.environment.Vector3
	if not spot or vector.new(spot.X - root.Position.X, 0, spot.Z - root.Position.Z).Magnitude > 10 then
		motion.spotBase = FarmMotion.hideAt(context, state, motion, root, now)
		motion.spot, motion.spotD = FarmMotion.findShootSpot(context, root, motion.spotBase, 0)
		motion.spotT = now
		return motion.spot
	end
	if (spot - root.Position).Magnitude < 1 and now - (motion.spotT or 0) > 1 then
		local guard = rawget(context.environment.getgenv(), "__pulseMuzzle")
		if type(guard) == "table" and guard.at and now - guard.at < 0.2 and guard.blocked then
			motion.spot, motion.spotD = FarmMotion.findShootSpot(context, root, motion.spotBase or spot, (motion.spotD or 0) + 2)
		end
		motion.spotT = now
	end
	return motion.spot
end

function FarmMotion.skip(context, state, coin)
	state.skipped[coin] = true
	context.environment.task.delay(30, function() state.skipped[coin] = nil end)
end

function FarmMotion.underMap(context, state, motion, options)
	local now, root, velocity, gyro, character = options.time, options.root, options.velocity, options.gyro, options.character
	local murderer, gun = options.murderer, options.gun
	local speed = math.clamp(tonumber(context.configuration.farm.speed) or 21, 8, 22)
	local coin = motion.coin
	if gun then coin = gun end
	if not gun then
		if coin and not FarmState.validCoin(context, state, coin) then
			if motion.phase == "rise" and motion.riseFrom then
				table.insert(motion.learn, coin.Position.Y - root.Position.Y)
				if #motion.learn > 60 then table.remove(motion.learn, 1) end
			end
			motion.got, motion.coin, motion.phase, coin = motion.got + 1, nil, "go", nil
		end
		if not coin or motion.phase == "go" and now - (motion.pickT or 0) > 0.3 then
			motion.pickT = now
			local candidate, score = FarmMotion.choose(context, state, motion, root.Position, murderer, now)
			if candidate and candidate ~= coin then
				local current
				if coin and FarmState.validCoin(context, state, coin) then
					local info = FarmMotion.coinInfo(context, state, motion, coin, now)
					current = (info.hide - root.Position).Magnitude + math.max(0, coin.Position.Y - info.hide.Y) * 1.2
						+ (info.exposed and 25 or 0) + FarmMotion.murderPenalty(state, coin.Position, murderer)
				end
				if not current or score + 6 < current then
					motion.coin, motion.phase, motion.goT, motion.tries, coin = candidate, "go", now, motion.tries + 1, candidate
				end
			end
		end
	end
	if not coin then
		FarmMotion.move(context, root, velocity, gyro, FarmMotion.hideAt(context, state, motion, root, now), options.delta, speed)
		motion.phase = "wait"
		return
	end
	local info = FarmMotion.coinInfo(context, state, motion, coin, now)
	if motion.phase ~= "rise" then
		if motion.phase ~= "go" then motion.phase, motion.goT = "go", now end
		local force = state.firstJump and coin ~= gun
		if force then state.firstJump = false end
		FarmMotion.jump(context, motion, root, info.hide, force, now)
		local distance = FarmMotion.move(context, root, velocity, gyro, info.hide, options.delta, speed)
		if distance < 0.7 then motion.phase, motion.riseFrom, motion.dwellFrom = "rise", now, nil; return end
		if now - (motion.goT or now) > distance / math.max(speed, 1) + 4 then
			FarmMotion.skip(context, state, coin)
			motion.coin, motion.gunTarget, motion.fails, motion.phase = nil, nil, motion.fails + 1, "go"
		end
		return
	end
	if murderer and coin ~= gun then
		local distance = context.environment.Vector3.new(coin.Position.X - murderer.X, 0, coin.Position.Z - murderer.Z).Magnitude
		if distance < 12 then motion.skip[coin], motion.coin, motion.phase = now + 3, nil, "go"; return end
	end
	local attempts = motion.att[coin] or 0
	local gap = math.max(0.6, motion.gapT - 0.45 * attempts)
	local destination = context.environment.Vector3.new(info.hide.X, math.max(coin.Position.Y - gap, info.hide.Y), info.hide.Z)
	local distance = FarmMotion.move(context, root, velocity, gyro, destination, options.delta, speed)
	if now - (motion.touchAt or 0) >= 1 / 30 then motion.touchAt = now; FarmMotion.touch(context, character, coin) end
	if distance < 0.3 then
		motion.dwellFrom = motion.dwellFrom or now
		if now - motion.dwellFrom >= 0.1 + (coin == gun and 0.25 or 0) then
			motion.att[coin] = attempts + 1
			if attempts + 1 >= 4 then FarmMotion.skip(context, state, coin); motion.fails += 1 end
			if attempts + 1 < 4 then motion.pending[coin] = {t = now + 0.9, gap = gap} end
			if coin == gun then motion.gunTarget = nil end
			motion.coin, motion.dwellFrom, motion.phase = nil, nil, "go"
			return
		end
	end
	if now - (motion.riseFrom or now) > 1.4 then
		FarmMotion.skip(context, state, coin)
		if coin == gun then motion.gunTarget = nil end
		motion.coin, motion.fails, motion.phase = nil, motion.fails + 1, "go"
	end
end

function FarmMotion.fast(context, state, motion, options)
	local now, root, velocity, gyro, character = options.time, options.root, options.velocity, options.gyro, options.character
	local gun, murderer = options.gun, options.murderer
	local speed = math.clamp(tonumber(context.configuration.farm.fastSpeed) or 24, 8, 24)
	local coin = motion.coin
	if coin and coin ~= gun and (not FarmState.validCoin(context, state, coin) or motion.pending[coin]) then
		if not FarmState.validCoin(context, state, coin) then motion.got += 1 end
		motion.coin, coin = nil, nil
	end
	local target = gun
	if not target then
		if not coin or now - (motion.pickT or 0) > 0.3 then
			motion.pickT = now
			local best, lowest
			for _, container in FarmMotion.containers(context, state, motion, now) do
				if not container.Parent then continue end
				for _, candidate in container:GetChildren() do
					if not FarmState.validCoin(context, state, candidate) or (motion.skip[candidate] or 0) >= now or motion.pending[candidate] then continue end
					local score = (candidate.Position - root.Position).Magnitude + FarmMotion.murderPenalty(state, candidate.Position, murderer)
					if not lowest or score < lowest then best, lowest = candidate, score end
				end
			end
			if best and state.avoidMurder and lowest >= 1000000 then best = nil end
			if best and best ~= coin and (not coin or lowest + 6 < (coin.Position - root.Position).Magnitude + FarmMotion.murderPenalty(state, coin.Position, murderer)) then
				motion.coin, motion.goT, motion.tries, coin = best, now, motion.tries + 1, best
			end
		end
		target = coin
	end
	if not target then velocity.Velocity, motion.phase = context.environment.Vector3.zero, "wait"; return end
	motion.phase = "go"
	local force = state.firstJump and target ~= gun
	if force then state.firstJump = false end
	FarmMotion.jump(context, motion, root, target.Position, force, now)
	local distance = FarmMotion.move(context, root, velocity, gyro, target.Position, options.delta, speed)
	if distance < 4 then FarmMotion.touch(context, character, target) end
	if distance < 1 then
		motion.dwellFrom = motion.dwellFrom or now
		if now - motion.dwellFrom >= (target == gun and 0.25 or 0.05) then
			if target == gun then motion.gunTarget = nil end
			if target ~= gun then motion.pending[target] = {t = now + 0.9} end
			motion.coin, motion.dwellFrom = nil, nil
		end
		return
	end
	motion.dwellFrom = nil
	if now - (motion.goT or now) > distance / speed + 4 then
		FarmMotion.skip(context, state, target)
		if target == gun then motion.gunTarget = nil end
		motion.coin, motion.fails = nil, motion.fails + 1
	end
end

function FarmMotion.setTouch(context, state, motion, target, now)
	local teleport = motion.tp
	teleport.ct = teleport.ct or {}
	for coin in teleport.ct do
		if coin ~= target and coin.Parent then continue end
		if coin.Parent then pcall(function() coin.CanTouch = true end) end
		teleport.ct[coin] = nil
	end
	for _, container in FarmMotion.containers(context, state, motion, now) do
		if not container.Parent then continue end
		for _, coin in container:GetChildren() do
			if coin == target or teleport.ct[coin] or not coin:IsA("BasePart") or not coin.CanTouch or not coin:FindFirstChild("TouchInterest") then continue end
			teleport.ct[coin] = true
			pcall(function() coin.CanTouch = false end)
		end
	end
end

function FarmMotion.restoreTouch(motion)
	local teleport = motion.tp
	if not teleport or not teleport.ct then return end
	for coin in teleport.ct do
		if coin.Parent and not coin:GetAttribute("Collected") then pcall(function() coin.CanTouch = true end) end
	end
	teleport.ct = nil
end

function FarmMotion.teleportPick(context, state, motion, now, murderer, previous, current)
	local coins, teleport = {}, motion.tp
	for _, container in FarmMotion.containers(context, state, motion, now) do
		if not container.Parent then continue end
		for _, coin in container:GetChildren() do
			if not FarmState.validCoin(context, state, coin) or (motion.skip[coin] or 0) >= now then continue end
			table.insert(coins, coin)
			teleport.valid = teleport.valid or setmetatable({}, {__mode = "k"})
			teleport.valid[coin] = true
		end
	end
	if #coins == 0 then return nil end
	if previous and (coins[1].Position - previous).Magnitude > 1000 then previous = nil end
	local best, lowest, currentScore
	for _, coin in coins do
		local nearest, second, third = math.huge, math.huge, math.huge
		for _, other in coins do
			if other == coin then continue end
			local distance = (other.Position - coin.Position).Magnitude
			if distance < nearest then nearest, second, third = distance, nearest, second; continue end
			if distance < second then second, third = distance, second; continue end
			if distance < third then third = distance end
		end
		local score = previous and ((coin.Position - previous).Magnitude + 0.25 * (math.min(nearest, 120) + math.min(second, 120)))
			or math.min(nearest, 300) + math.min(second, 300) + math.min(third, 300)
		score += FarmMotion.murderPenalty(state, coin.Position, murderer)
		if coin == current then currentScore = score end
		if not lowest or score < lowest then best, lowest = coin, score end
	end
	if best and state.avoidMurder and lowest >= 1000000 then return nil end
	return best, lowest, currentScore
end

function FarmMotion.home(context, motion, now)
	if motion.homeCF and now - (motion.homeAt or 0) < 5 then return motion.homeCF end
	motion.homeAt, motion.homeCF = now, nil
	local lobby = context.workspace:FindFirstChild("Lobby")
	local spawns = lobby and lobby:FindFirstChild("Spawns")
	if not spawns then return nil end
	local total, count = context.environment.Vector3.zero, 0
	for _, part in spawns:GetDescendants() do
		if part:IsA("BasePart") then total, count = total + part.Position, count + 1 end
	end
	if count > 0 then motion.homeCF = context.environment.CFrame.new(total / count + context.environment.Vector3.new(0, 4, 0)) end
	return motion.homeCF
end

function FarmMotion.teleportReference(context, state, motion, root, now, tickTime)
	local teleport = motion.tp
	if teleport.lastAt == nil then
		teleport.lastAt = motion.evAt or 0
		if motion.evAt and now - motion.evAt < 20 then teleport.lastPos = motion.evPos end
		teleport.seenEv = motion.evAt or 0
		if not motion.evAt and state.coinsStarted > 0 and tickTime - state.coinsStarted > 5 then teleport.cold = now + 2.5 end
	end
	local event = motion.evAt
	if not event or event <= (teleport.seenEv or 0) then return end
	teleport.seenEv = event
	if event <= teleport.lastAt then return end
	teleport.lastAt = event
	if teleport.touchC and event - (teleport.touchT or 0) < 1.5 then teleport.lastPos = teleport.touchC.Position; return end
	local position, nearest, selected = root and root.Position, nil, nil
	for coin in teleport.valid or {} do
		if not coin.Parent or not coin:GetAttribute("Collected") or not position then continue end
		local distance = (coin.Position - position).Magnitude
		if distance < 14 and (not nearest or distance < nearest) then nearest, selected = distance, coin end
	end
	if selected then teleport.lastPos = selected.Position; return end
	teleport.lastPos, teleport.cold = nil, event + 3
end

function FarmMotion.teleport(context, state, motion, options)
	local now, root, velocity, character, gun = options.time, options.root, options.velocity, options.character, options.gun
	local teleport = motion.tp
	local home = FarmMotion.home(context, motion, now) or teleport.start
	teleport.start = teleport.start or root.CFrame
	velocity.Velocity = context.environment.Vector3.zero
	FarmMotion.teleportReference(context, state, motion, root, now, options.tickTime)
	local function returnHome(phase, force)
		motion.phase = phase
		if home and (force or (root.Position - home.Position).Magnitude > 6) then root.CFrame = home end
		root.AssemblyLinearVelocity = context.environment.Vector3.zero
	end
	if teleport.cold and not gun and now < teleport.cold then returnHome("wait"); return end
	local coin = teleport.coin
	if coin then
		local isGun = coin == gun
		local collected = isGun and (coin.Parent == nil or options.hasGun) or not isGun and not FarmState.validCoin(context, state, coin)
		local done = false
		if collected then
			if isGun then motion.gunTarget = nil end
			if not isGun and coin:GetAttribute("Collected") then motion.got += 1 end
			if not isGun and teleport.touching then
				if now > teleport.lastAt then teleport.lastAt = now end
				teleport.lastPos = coin.Position
				local latency = now - (teleport.at or now)
				if latency > 0 and latency < 0.6 then motion.tpLat = math.clamp((motion.tpLat or 0.1) * 0.8 + latency * 0.2, 0.03, 0.3) end
			end
			done = true
		end
		if not collected then
			if teleport.touching and now - teleport.at > 0.9 then
				FarmMotion.skip(context, state, coin)
				motion.fails += 1
				if isGun then motion.gunTarget = nil end
				done = true
			end
			if gun and not isGun then done = true end
		end
		if done then teleport.coin, teleport.touching = nil, false; returnHome("home", true); return end
	end
	if options.full and not gun then returnHome("full"); return end
	if not teleport.coin then
		local target = gun or FarmMotion.teleportPick(context, state, motion, now, options.murderer, teleport.lastPos)
		if not target then returnHome("home"); return end
		teleport.coin, teleport.touching, teleport.at = target, false, now
		teleport.hide = target == gun and target.Position or FarmMotion.coinInfo(context, state, motion, target, now).hide
		motion.tries += 1
		FarmMotion.setTouch(context, state, motion, target, now)
		teleport.ctAt = now
	end
	coin = teleport.coin
	if now - (teleport.ctAt or 0) > 0.1 then
		teleport.ctAt = now
		FarmMotion.setTouch(context, state, motion, coin, now)
	end
	local isGun = coin == gun
	if not isGun and not teleport.touching and now - (teleport.rpAt or 0) > 0.2 then
		teleport.rpAt = now
		local target, score, currentScore = FarmMotion.teleportPick(context, state, motion, now, options.murderer, teleport.lastPos, coin)
		if target and target ~= coin and (not currentScore or score + 2 < currentScore) then
			coin, teleport.coin, teleport.at = target, target, now
			teleport.hide = FarmMotion.coinInfo(context, state, motion, target, now).hide
			FarmMotion.setTouch(context, state, motion, target, now)
			teleport.ctAt = now
		end
	end
	local arrival = now
	if not isGun and teleport.lastPos and (coin.Position - teleport.lastPos).Magnitude < 1000 then
		local speed = math.clamp(tonumber(context.configuration.farm.tpSpeed) or 25, 10, 26)
		arrival = math.max(teleport.lastAt, teleport.lastAt + (coin.Position - teleport.lastPos).Magnitude / speed - 0.4 * (motion.tpLat or 0.1))
	end
	if not teleport.touching and now < arrival - 0.35 then returnHome("wait"); return end
	root.CFrame = context.environment.CFrame.new(teleport.hide)
	root.AssemblyLinearVelocity = context.environment.Vector3.zero
	if teleport.touching or now >= arrival then
		if not teleport.touching then teleport.touching, teleport.at = true, now end
		teleport.touchC, teleport.touchT = coin, now
		FarmMotion.touch(context, character, coin)
		motion.phase = "tp"
		return
	end
	motion.phase = "wait"
end

function FarmMotion.ensureMover(context, root, humanoid, withoutGyro)
	local environment = context.environment
	local velocity = root:FindFirstChild("PulseFarmBV")
	if not velocity then
		velocity = environment.Instance.new("BodyVelocity")
		velocity.Name, velocity.MaxForce, velocity.P = "PulseFarmBV", environment.Vector3.new(9e9, 9e9, 9e9), 30000
		velocity.Velocity = environment.Vector3.zero
		velocity:SetAttribute("PulseMine", true)
		velocity.Parent = root
	end
	local gyro = root:FindFirstChild("PulseFarmBG")
	if withoutGyro and gyro then pcall(function() gyro:Destroy() end); gyro = nil end
	if not withoutGyro and not gyro then
		gyro = environment.Instance.new("BodyGyro")
		gyro.Name, gyro.MaxTorque, gyro.P = "PulseFarmBG", environment.Vector3.new(9e9, 9e9, 9e9), 30000
		gyro:SetAttribute("PulseMine", true)
		gyro.CFrame = environment.CFrame.lookAt(root.Position, root.Position + environment.Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z + 1e-4))
		gyro.Parent = root
	end
	if humanoid and not humanoid.PlatformStand then pcall(function() humanoid.PlatformStand = true end) end
	return velocity, gyro
end

function FarmMotion.move(context, root, velocity, gyro, destination, delta, speed)
	local direction = destination - root.Position
	local distance = direction.Magnitude
	velocity.Velocity = distance < 0.05 and context.environment.Vector3.zero or direction.Unit * math.min(speed, distance / math.max(delta, 1 / 60))
	local horizontal = context.environment.Vector3.new(direction.X, 0, direction.Z)
	if gyro and horizontal.Magnitude > 0.4 then gyro.CFrame = context.environment.CFrame.lookAt(root.Position, root.Position + horizontal.Unit) end
	return distance
end

function FarmMotion.reset(context, motion, character)
	pcall(function()
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if root then
			for _, name in {"PulseFarmBV", "PulseFarmBG"} do local object = root:FindFirstChild(name); if object then object:Destroy() end end
		end
		if humanoid and humanoid.PlatformStand then
			humanoid.PlatformStand = false
			if humanoid.Health > 0 then humanoid:ChangeState(context.environment.Enum.HumanoidStateType.GettingUp) end
		end
	end)
	if motion.ctRestore then pcall(motion.ctRestore) end
	motion.phase, motion.coin, motion.hold = "idle", nil, nil
end

function FarmMotion.updatePending(context, state, motion, now)
	for coin, entry in motion.pending do
		if type(entry) ~= "table" then continue end
		if FarmState.validCoin(context, state, coin) then
			if now > entry.t then
				motion.pending[coin] = nil
				motion.gapT, motion.miss = math.max(1, motion.gapT - 0.25), (motion.miss or 0) + 1
			end
			continue
		end
		motion.pending[coin] = nil
		motion.gapT, motion.ok = math.min(6, motion.gapT + 0.08), (motion.ok or 0) + 1
	end
end


function FarmRuntime.zombie(context)
	local duel = rawget(context.environment.getgenv(), "__pulseDuel")
	if type(duel) == "table" and duel.on and duel.mode == "Zombie" then return duel end
	return nil
end

function FarmRuntime.zombieTarget(context, motion, root, duel)
	if not duel or duel.mine ~= "prey" or context.configuration.farm.zShoot == false then return nil end
	local best, bestDistance, current, currentDistance
	for _, player in context.players:GetPlayers() do
		if not duel.isFoe(player) then continue end
		local character = duel.alive(player)
		local target = character and character:FindFirstChild("HumanoidRootPart")
		if not target or target.Position.Y <= context.workspace.FallenPartsDestroyHeight + 30 then continue end
		local distance = (target.Position - root.Position).Magnitude
		if not bestDistance or distance < bestDistance then best, bestDistance = character, distance end
		if character == motion.zCur then current, currentDistance = character, distance end
	end
	if current and best ~= current and currentDistance < bestDistance + 8 then best = current end
	motion.zCur = best
	return best
end

function FarmRuntime.zombieFling(context, state, motion, duel, root, now)
	local environment, globals = context.environment, context.environment.getgenv()
	local fling = rawget(globals, "__pulseFlingPersist")
	if state.flinging or environment.tick() - (state.lastFling or 0) < 1 or type(fling) ~= "function" then return end
	motion.zfs = motion.zfs or {}
	local best, lowest
	for _, player in context.players:GetPlayers() do
		if not duel.isFoe(player) or now < (motion.zfs[player] or 0) then continue end
		local character = duel.alive(player)
		local target = character and character:FindFirstChild("HumanoidRootPart")
		if not target or target.Position.Y <= context.workspace.FallenPartsDestroyHeight + 30 then continue end
		local backpack = player:FindFirstChildOfClass("Backpack")
		local gun = character:FindFirstChild("Gun") or backpack and backpack:FindFirstChild("Gun")
		local score = (target.Position - root.Position).Magnitude + (gun and 0 or 100000)
		if not lowest or score < lowest then best, lowest = player, score end
	end
	if not best then return end
	state.flinging, state.lastFling = true, environment.tick()
	local antiFling = state.antiFling
	state.antiFling = false
	environment.task.spawn(function()
		local ok, result = pcall(fling, best, {time = 12, stop = function()
			local character = context.player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			return not state.enabled or not state.round or not humanoid or humanoid.Health <= 0 or not FarmRuntime.zombie(context)
				or not duel.isFoe(best) or context.configuration.farm.zFling == false
		end})
		state.antiFling, state.flinging, state.lastFling = antiFling, false, environment.tick()
		if not ok or not result then motion.zfs[best] = environment.os.clock() + 6 end
	end)
end

function FarmRuntime.killAll(context)
	local character, environment = context.player.Character, context.environment
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not root or not humanoid or humanoid.Health <= 0 then return end
	local knife = character:FindFirstChild("Knife")
	if not knife then
		local backpack = context.player:FindFirstChild("Backpack")
		knife = backpack and backpack:FindFirstChild("Knife")
		if knife and knife:IsA("Tool") then knife.Parent = character end
	end
	if not knife then return end
	local handle = knife:FindFirstChild("Handle") or knife:FindFirstChildWhichIsA("BasePart")
	if not handle or not environment.firetouchinterest then return end
	for _, player in context.players:GetPlayers() do
		if player == context.player or not player.Character then continue end
		local target = player.Character
		local targetHumanoid, targetRoot = target:FindFirstChild("Humanoid"), target:FindFirstChild("HumanoidRootPart")
		if not targetHumanoid or targetHumanoid.Health <= 0 or not targetRoot then continue end
		for _, name in {"HumanoidRootPart", "UpperTorso", "Torso", "LowerTorso", "Head"} do
			local part = target:FindFirstChild(name)
			if not part then continue end
			pcall(function()
				environment.firetouchinterest(handle, part, 0)
				environment.firetouchinterest(handle, part, 1)
				environment.firetouchinterest(part, handle, 0)
				environment.firetouchinterest(part, handle, 1)
			end)
		end
		pcall(function() knife:Activate() end)
	end
end

function FarmRuntime.shoot(context, motion, target)
	local character = context.player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not target or not character or not humanoid or humanoid.Health <= 0 then return false end
	if not character:FindFirstChild("Gun") then
		local backpack = context.player:FindFirstChild("Backpack")
		local gun = backpack and backpack:FindFirstChild("Gun")
		if not gun then return false end
		pcall(function() humanoid:EquipTool(gun) end)
		return true
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	local gyro = root and root:FindFirstChild("PulseFarmBG")
	if gyro then pcall(function() gyro:Destroy() end) end
	local globals = context.environment.getgenv()
	local aim = rawget(globals, "__pulseAimX")
	if aim and aim.alive and type(aim.fireFor) == "function" then
		if (type(aim.ready) ~= "function" or aim.ready()) and not aim.queued
			and not (aim.pending and not aim.pending.dead and context.environment.os.clock() - (aim.pending.t or 0) < 0.5) then
			local ok, sent = pcall(aim.fireFor, target, true, false)
			if ok and sent then motion.shots, motion.shotAt = (motion.shots or 0) + 1, context.environment.os.clock() end
		end
		return true
	end
	if type(globals.__pulseShotMurder) == "function" then pcall(globals.__pulseShotMurder) end
	return true
end

function FarmRuntime.resetMotion(motion)
	FarmMotion.restoreTouch(motion)
	motion.coin, motion.hold, motion.gunTarget = nil, nil, nil
	motion.info, motion.skip, motion.pending, motion.att, motion.tp = {}, {}, {}, {}, {}
	if motion.phase ~= "idle" then motion.phase = "go" end
end


local RoleFarm = {}

function RoleFarm.hold(context, state, value)
	value = not not value
	if value then state.acted = true end
	if state.holding == value then return end
	state.holding = value
	context.environment.getgenv().__pulseRoleFarmHold = value or nil
end

function RoleFarm.mine(context)
	local ok, roles = pcall(context.roles)
	if not ok or type(roles) ~= "table" then return nil, {} end
	local role = roles[context.player.Name]
	if type(role) ~= "table" or not role.Role or role.Dead == true or role.Killed == true then return nil, roles end
	return tostring(role.Role), roles
end

function RoleFarm.who(context, roles, roleName)
	for name, role in roles do
		if type(role) ~= "table" or not role.Role or role.Dead == true or role.Killed == true
			or not tostring(role.Role):lower():find(roleName) then continue end
		local player = context.players:FindFirstChild(name)
		local character = player and player ~= context.player and player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if humanoid and humanoid.Health > 0 then return player, character end
	end
	return nil, nil
end

function RoleFarm.lobby(context)
	local lobby = context.workspace:FindFirstChild("RegularLobby") or context.workspace:FindFirstChild("Lobby")
	if not lobby then return nil end
	local spawns = lobby:FindFirstChild("Spawns")
	local spawn = spawns and spawns:FindFirstChildWhichIsA("BasePart") or lobby:FindFirstChildWhichIsA("SpawnLocation", true)
	return spawn and spawn.CFrame + context.environment.Vector3.new(0, 4, 0) or nil
end

function RoleFarm.toLobby(context, state)
	local character = context.player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local destination = RoleFarm.lobby(context)
	if not root or not destination then return false end
	if (root.Position - destination.Position).Magnitude < 300 then return true end
	pcall(function()
		root.AssemblyLinearVelocity, root.AssemblyAngularVelocity = context.environment.Vector3.zero, context.environment.Vector3.zero
		root.CFrame = destination
	end)
	state.lastTp = context.environment.os.clock()
	return true
end

function RoleFarm.gun(context)
	local character = context.player.Character
	local gun = character and character:FindFirstChild("Gun")
	if gun then return gun, true end
	local backpack = context.player:FindFirstChildOfClass("Backpack")
	return backpack and backpack:FindFirstChild("Gun"), false
end

function RoleFarm.shoot(context, state, roles)
	local _, target = RoleFarm.who(context, roles, "murder")
	if not target then return false end
	local gun, equipped = RoleFarm.gun(context)
	if not gun then return false end
	if not equipped then
		local character = context.player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if humanoid then pcall(function() humanoid:EquipTool(gun) end) end
		return true
	end
	state.target = target.Name
	local globals = context.environment.getgenv()
	local aim = rawget(globals, "__pulseAimX")
	if type(aim) == "table" and aim.alive and type(aim.fireFor) == "function" then
		pcall(aim.fireFor, target, false, false)
		return true
	end
	if type(globals.__pulseShotMurder) == "function" then pcall(globals.__pulseShotMurder) end
	return true
end

function RoleFarm.stabAll(context, roles)
	local environment, character = context.environment, context.player.Character
	local knife = character and character:FindFirstChild("Knife")
	if not knife then
		local backpack = context.player:FindFirstChildOfClass("Backpack")
		local stored = backpack and backpack:FindFirstChild("Knife")
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if stored and stored:IsA("Tool") and humanoid then pcall(function() humanoid:EquipTool(stored) end) end
		knife = character and character:FindFirstChild("Knife")
	end
	if not knife or not environment.firetouchinterest then return 0 end
	local handle = knife:FindFirstChild("Handle") or knife:FindFirstChildWhichIsA("BasePart")
	if not handle then return 0 end
	local count = 0
	for _, player in context.players:GetPlayers() do
		local role = player ~= context.player and roles[player.Name]
		if type(role) ~= "table" or role.Dead == true or role.Killed == true then continue end
		local target = player.Character
		local humanoid = target and target:FindFirstChildOfClass("Humanoid")
		if not humanoid or humanoid.Health <= 0 then continue end
		count += 1
		for _, name in {"HumanoidRootPart", "UpperTorso", "Torso", "LowerTorso", "Head"} do
			local part = target:FindFirstChild(name)
			if not part then continue end
			pcall(function()
				environment.firetouchinterest(handle, part, 0)
				environment.firetouchinterest(handle, part, 1)
				environment.firetouchinterest(part, handle, 0)
				environment.firetouchinterest(part, handle, 1)
			end)
		end
	end
	if count > 0 then pcall(function() knife:Activate() end) end
	return count
end

function RoleFarm.touch(context, drop)
	local character, environment = context.player.Character, context.environment
	if not character or not drop or not environment.firetouchinterest then return end
	for _, part in character:GetChildren() do
		if not part:IsA("BasePart") then continue end
		pcall(function() environment.firetouchinterest(part, drop, 0); environment.firetouchinterest(part, drop, 1) end)
	end
end

function RoleFarm.grab(context, state)
	local drop = context.drops.findDrop()
	if not drop then return false end
	local function alive()
		local character = context.player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		return humanoid and humanoid.Health > 0
	end
	local started = context.environment.os.clock()
	while context.environment.os.clock() - started < 0.6 and drop.Parent and not RoleFarm.gun(context) and alive() do
		RoleFarm.touch(context, drop)
		context.runService.Heartbeat:Wait()
	end
	if RoleFarm.gun(context) then return true end
	if not drop.Parent then return false end
	local character = context.player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root then return false end
	started = context.environment.os.clock()
	while context.environment.os.clock() - started < 1.2 and drop.Parent and not RoleFarm.gun(context) and alive() do
		pcall(function()
			root.AssemblyLinearVelocity = context.environment.Vector3.zero
			root.CFrame = context.environment.CFrame.new(drop.Position + context.environment.Vector3.new(0, 2.5, 0))
		end)
		RoleFarm.touch(context, drop)
		context.runService.Heartbeat:Wait()
	end
	local picked = RoleFarm.gun(context) ~= nil
	RoleFarm.toLobby(context, state)
	return picked
end

function RoleFarm.count(context, state, roles)
	for name, role in roles do
		if name == context.player.Name or type(role) ~= "table" then continue end
		if role.Dead ~= true and role.Killed ~= true then state.seen[name] = true; continue end
		if not state.seen[name] then continue end
		state.seen[name] = nil
		if state.state == "Killing" or state.state == "Shooting" and state.target == name then state.kills += 1 end
	end
end

function RoleFarm.expInnocent(context, state, roles)
	if RoleFarm.gun(context) then
		RoleFarm.toLobby(context, state)
		state.state = "Shooting"
		RoleFarm.shoot(context, state, roles)
		return
	end
	local _, sheriff = RoleFarm.who(context, roles, "sheriff")
	if not sheriff then _, sheriff = RoleFarm.who(context, roles, "hero") end
	local now = context.environment.os.clock()
	if sheriff and now >= state.flingWait and (state.flung[sheriff] or 0) < 4 then
		state.flung[sheriff] = (state.flung[sheriff] or 0) + 1
		state.state = "Flinging"
		local fling = rawget(context.environment.getgenv(), "__pulseFlingDown")
		local ok, result = false, nil
		if type(fling) == "function" then ok, result = pcall(fling, sheriff, 0.8, {home = RoleFarm.lobby(context)}) end
		state.flingWait = context.environment.os.clock() + (ok and result == true and 2.5 or 0.5)
		RoleFarm.toLobby(context, state)
		return
	end
	if context.drops.findDrop() then state.state = "Picking Gun"; RoleFarm.grab(context, state); return end
	RoleFarm.toLobby(context, state)
	state.state = "Surviving"
end

function RoleFarm.step(context, state)
	local enabled = state.on
	if not (enabled.inno or enabled.sheriff or enabled.murder or enabled.exp) then
		state.state, state.role = "Off", nil
		RoleFarm.hold(context, state, false)
		return
	end
	local role, roles = RoleFarm.mine(context)
	state.role = role
	local character = context.player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not role or not humanoid or humanoid.Health <= 0 then
		state.state = "Waiting"
		RoleFarm.hold(context, state, false)
		if not role then table.clear(state.seen) end
		return
	end
	RoleFarm.count(context, state, roles)
	local name = role:lower()
	if name:find("murder") and (enabled.murder or enabled.exp) then
		RoleFarm.hold(context, state, true)
		state.state = "Killing"
		RoleFarm.stabAll(context, roles)
		return
	end
	if name == "sheriff" and (enabled.sheriff or enabled.exp) or name == "hero" and enabled.exp then
		RoleFarm.hold(context, state, true)
		RoleFarm.toLobby(context, state)
		state.state = "Shooting"
		RoleFarm.shoot(context, state, roles)
		return
	end
	if name == "hero" and enabled.inno then
		RoleFarm.hold(context, state, true)
		RoleFarm.toLobby(context, state)
		state.state = "Surviving"
		return
	end
	if name ~= "hero" and not name:find("murder") and name ~= "sheriff" and enabled.exp then
		RoleFarm.hold(context, state, true)
		RoleFarm.expInnocent(context, state, roles)
		return
	end
	if name ~= "hero" and not name:find("murder") and name ~= "sheriff" and enabled.inno then
		RoleFarm.hold(context, state, true)
		RoleFarm.toLobby(context, state)
		state.state = "Surviving"
		return
	end
	RoleFarm.hold(context, state, false)
	state.state = "Waiting"
end

function RoleFarm.install(context)
	local environment, globals = context.environment, context.environment.getgenv()
	local state = {on = {inno = false, sheriff = false, murder = false, exp = false}, state = "Off", role = nil,
		log = {}, drops = {}, holding = false, acted = false, wins = 0, kills = 0, seen = {},
		flung = setmetatable({}, {__mode = "k"}), flingWait = 0, lastTp = 0, conns = {}}
	state.say = function(message)
		table.insert(state.log, string.format("%s %s", environment.os.date("%H:%M:%S"), tostring(message)))
		if #state.log > 40 then table.remove(state.log, 1) end
	end
	state.mine = function() return RoleFarm.mine(context) end
	state.hold = function(value) RoleFarm.hold(context, state, value) end
	state.step = function() return RoleFarm.step(context, state) end
	state.toLobby = function() return RoleFarm.toLobby(context, state) end
	state.gun = function() return RoleFarm.gun(context) end
	state.shoot = function(roles) return RoleFarm.shoot(context, state, roles) end
	state.stabAll = function(roles) return RoleFarm.stabAll(context, roles) end
	globals.__pulseRoleFarm = state
	environment.task.spawn(function()
		while context.isAlive() do
			environment.task.wait(0.1)
			local ok, message = pcall(RoleFarm.step, context, state)
			if not ok then pcall(state.say, "ERR " .. tostring(message)); environment.task.wait(1) end
		end
		RoleFarm.hold(context, state, false)
	end)
	environment.task.spawn(function()
		local remotes = context.storage:WaitForChild("Remotes", 30)
		local gameplay = remotes and remotes:WaitForChild("Gameplay", 30)
		local victory = gameplay and gameplay:WaitForChild("VictoryScreen", 30)
		if not victory or not context.isAlive() then return end
		table.insert(state.conns, context.connect(victory.OnClientEvent, function(_, mode, winner)
			local sounds = rawget(globals, "__pulseGameSounds")
			local winners = type(sounds) == "table" and sounds.WIN and sounds.WIN[tostring(mode)]
			if state.acted and winners and winners[tostring(winner)] == true then state.wins += 1 end
			pcall(state.say, "END " .. tostring(mode) .. " " .. tostring(winner))
			state.acted = false
		end))
	end)
	local function stop()
		state.on.inno, state.on.sheriff, state.on.murder, state.on.exp = false, false, false, false
		RoleFarm.hold(context, state, false)
		for _, connection in state.conns do pcall(function() connection:Disconnect() end) end
		globals.__pulseRoleFarmUI = nil
	end
	return state, stop
end

function RoleFarm.controls(context, state)
	local section, environment = context.section, context.environment
	section:Sub("Role")
	section:Header("Stats")
	local grid, cards = section:Grid({Columns = 2, Height = 66, MinWidth = 150}), {}
	for _, options in {{"Role", "Accent", "user-round"}, {"Status", "Success", "activity"},
		{"Wins", "Warning", "trophy"}, {"Kills", "Info", "swords"}, {"Level", "Accent", "chart-no-axes-column"},
		{"Prestige", "Warning", "crown"}} do
		pcall(function() cards[options[1]] = grid:Card({Name = options[1], Value = "-", Tone = options[2], Icon = options[3]}) end)
	end
	section:Header("Role Farm")
	for _, option in {{"Innocent Win Farm", "inno"}, {"Sheriff Win Farm", "sheriff"},
		{"Murderer Kill Farm", "murder"}, {"EXP Farm", "exp"}} do
		section:Toggle({Text = option[1], Default = false, Callback = function(value) state.on[option[2]] = value end})
	end
	local prestige = {on = false, last = 0, done = 0}
	state.prestige = prestige
	section:Toggle({Text = "Auto Prestige", Default = false, Callback = function(value) prestige.on = not not value end})
	local numerals = {[0] = "0", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X"}
	local function level()
		if prestige.pd == nil then
			prestige.pd = false
			pcall(function()
				local modules = context.storage:WaitForChild("Modules", 5)
				prestige.lm = environment.require(modules:WaitForChild("LevelModule", 5))
				prestige.pd = environment.require(modules:WaitForChild("ProfileData", 5))
			end)
		end
		if not prestige.pd or not prestige.lm then return nil, nil end
		local ok, value = pcall(prestige.lm.GetLevel, prestige.pd.NewXP)
		return ok and tonumber(value) or nil, tonumber(prestige.pd.Prestige) or 0
	end
	environment.task.spawn(function()
		while context.isAlive() do
			environment.task.wait(2)
			pcall(function()
				local current, rank = level()
				if not current then return end
				prestige.level, prestige.pres = current, rank
				if not prestige.on or current < 100 or rank >= 10 or environment.os.clock() - prestige.last <= 15 then return end
				local remotes = context.storage:FindFirstChild("Remotes")
				local inventory = remotes and remotes:FindFirstChild("Inventory")
				local remote = inventory and inventory:FindFirstChild("Prestige")
				if not remote or not remote:IsA("RemoteEvent") then return end
				prestige.last = environment.os.clock()
				remote:FireServer()
				prestige.done += 1
			end)
		end
	end)
	environment.task.spawn(function()
		while context.isAlive() do
			environment.task.wait(0.4)
			pcall(function()
				local values = {Role = state.role and context.translation.tr(state.role) or "-", Status = context.translation.tr(state.state),
					Wins = state.wins, Kills = state.kills, Level = prestige.level or "-",
					Prestige = prestige.pres and (numerals[prestige.pres] or tostring(prestige.pres)) or "-"}
				for name, card in cards do if card then card:Set(tostring(values[name])) end end
			end)
		end
	end)
end


----------------------------------------------------------------------
-- Ligacao (sem o menu do amigo). Roda o RoleFarm com context minimo.
-- Liga/desliga pelas flags do state.on (inno, sheriff, murder, exp). Tudo desligado por padrao.
----------------------------------------------------------------------
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local GuiService = game:GetService("GuiService")
local CoreGui = game:GetService("CoreGui")

local genv = getgenv()
local ROLE_FARM_ENABLED = genv.RoleFarmEnabled == true or OPT.roleFarm == true

local function buildRoleContext()
	local environment = getfenv()
	local stubSection = setmetatable({}, { __index = function() return function() end end })
	local translation = setmetatable({}, { __index = function(_, k) return tostring(k) end })
	local function connect(signal, callback)
		local c = signal:Connect(callback)
		return c
	end
	local roles = function()
		local out = {}
		for _, p in ipairs(Players:GetPlayers()) do out[p.Name] = {Role = "Innocent", Dead = false, Killed = false} end
		return out
	end
	return {
		environment = environment, player = Players.LocalPlayer, players = Players, workspace = Workspace,
		storage = ReplicatedStorage, runService = RunService, inputService = UserInputService,
		collection = CollectionService, guiService = GuiService, coreGui = CoreGui,
		section = stubSection, translation = translation, roles = roles, connect = connect,
		isAlive = function() return true end, drops = {findDrop = function() return nil end},
		configuration = {farm = {}, sheriff = {}}, defaults = {farm = {}, sheriff = {}},
		aim = {ready = function() return false end},
	}
end

if ROLE_FARM_ENABLED then
	local okRole, errRole = pcall(function()
		local ctx = buildRoleContext()
		RoleFarm.install(ctx)
	end)
	if not okRole then warn("[MM2Farm] role farm nao iniciou: " .. tostring(errRole)) end
end
end

----------------------------------------------------------------------
-- MATAR MURDER (metodo proprio, direto no remote Gun.Shoot)
-- nao usa o motor de mira nem o tp pro chao: equipa a arma e manda o
-- FireServer com a mesma assinatura que o amigo usa (linha 6111):
-- CFrame da origem + CFrame do destino. roda so com autoGunKill ligado
-- e so dentro da partida.
----------------------------------------------------------------------
-- alcance da arma: nao achei constante no script do amigo. chute, ajusta aqui
local GUN_RANGE = 60

-- linha de visao: raycast da origem ate o alvo, ignora os dois personagens.
-- se bater em parede, o tiro nao sai.
local function hasLineOfSight(origin, targetChar, targetPos)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { Player.Character, targetChar }
	local dir = targetPos - origin
	local hit = Workspace:Raycast(origin, dir, params)
	return hit == nil
end

-- acha o murder: primeiro pelo CurrentRoundClient (mesma fonte do amigo),
-- depois pelo getRole (faca na mochila/personagem) como reserva
local function findMurderer()
	local mod = getRoundModule()
	if mod then
		local ok, roles = pcall(mod.GetLatestPlayerData)
		if ok and type(roles) == "table" then
			for name, e in pairs(roles) do
				if type(e) == "table" and e.Role == "Murderer" and e.Dead ~= true and e.Killed ~= true then
					local p = Players:FindFirstChild(name)
					if p and p ~= Player and p.Character then return p end
				end
			end
		end
	end
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= Player and p.Character then
			local r = getRole(p)
			if r.Role == "Murderer" and not r.Dead and not r.Killed then return p end
		end
	end
	return nil
end

-- aproximacao: BodyVelocity proprio, so pra chegar no alcance
local approachBV
local function approachTo(root, dest, speed)
	if not approachBV or approachBV.Parent ~= root then
		if approachBV then approachBV:Destroy() end
		approachBV = Instance.new("BodyVelocity")
		approachBV.MaxForce = Vector3.new(4e5, 4e5, 4e5)
		approachBV.Parent = root
	end
	local d = dest - root.Position
	local dist = d.Magnitude
	approachBV.Velocity = dist < 0.5 and Vector3.zero or d.Unit * math.min(speed, dist * 4)
end

local function stopApproach()
	if approachBV then approachBV:Destroy(); approachBV = nil end
end

local NZ_WINDOW
-- ===== NightZ UI library (copiada do arquivo enviado) =====
local NightZ = (function()
local Players: Players = game:GetService("Players")
local TweenService: TweenService = game:GetService("TweenService")
local RunService: RunService = game:GetService("RunService")
local UserInputService: UserInputService = game:GetService("UserInputService")
local CoreGui: CoreGui = game:GetService("CoreGui")
local InsertService: InsertService = game:GetService("InsertService")
local HttpService: HttpService = game:GetService("HttpService")

local NightZSettings = {
    Logo = "rbxassetid://99478014179947",
    Glow = "rbxassetid://127417757716538",
    Topo = "rbxassetid://131358528667987",
    DevicePath = "NightZ/Device.json",
    Size = Vector2.new(960, 660),
    Accent = Color3.fromRGB(235, 40, 40),
    AccentDeep = Color3.fromRGB(95, 9, 11),
    Surface = Color3.fromRGB(17, 17, 20),
    Black = Color3.fromRGB(6, 6, 7),
    White = Color3.fromRGB(250, 250, 250),
    Muted = Color3.fromRGB(165, 165, 172),
    FrontSign = -1,
    SideSign = 1,
    NoGethui = false,
    Folder = "NightZ",
    ToggleKey = Enum.KeyCode.RightControl,
    Icons = {
        ["swords"] = "rbxassetid://121269994906309",
        ["zap"] = "rbxassetid://92903770725027",
        ["eye"] = "rbxassetid://127610307163102",
        ["server"] = "rbxassetid://76014017390530",
        ["save"] = "rbxassetid://85647365869803",
        ["settings"] = "rbxassetid://137160583372151",
        ["message-circle"] = "rbxassetid://140396679292419",
        ["sliders-horizontal"] = "rbxassetid://106956847098135",
        ["crosshair"] = "rbxassetid://96540695322546",
        ["crown"] = "rbxassetid://115037727318634",
        ["globe"] = "rbxassetid://71756905856178",
        ["tag"] = "rbxassetid://92979743806353",
        ["arrow-left"] = "rbxassetid://107407814139868",
        ["chevron-right"] = "rbxassetid://122935920580153",
        ["user"] = "rbxassetid://111882894665866",
    },
    Fonts = {
        Heavy = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Heavy),
        Bold = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold),
        Medium = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Medium),
    },
    Poses = {
        Home = { Yaw = 28, Pitch = 4, Distance = 3.05, Fov = 17, Lift = 0.07, Shift = 0 },
        Page = { Yaw = 28, Pitch = 10, Distance = 3, Fov = 17, Lift = 0, Shift = 0 },
        About = { Yaw = 84, Pitch = 3, Distance = 2.4, Fov = 17, Lift = 0, Shift = -130 },
        Intro = { Yaw = 90, Pitch = 2, Distance = 2.5, Fov = 17, Lift = 0.02, Shift = 0 },
        IntroNear = { Yaw = 90, Pitch = 3, Distance = 2.2, Fov = 17, Lift = 0.02, Shift = 0 },
    },
    IntroWipe = 2.8,
    IntroHold = 0.9,
    IntroReveal = 2,
    Dim = { Home = 1, Page = 0.72, Tab = 0.36, About = 0.86 },
    Scale = 0.8,
    GhostY = 186,
    BadgeTilt = 29,
    BadgeSpin = 90,
    CarParts = {
        { Name = "Carbon1", Mesh = "rbxassetid://96885118544362", Size = Vector3.new(5.1137, 1.0817, 2.0712), Position = Vector3.new(0.0452, 0.5830, -0.0000) },
        { Name = "Cover1", Mesh = "rbxassetid://128815395666130", Size = Vector3.new(3.6145, 0.5400, 2.0300), Position = Vector3.new(0.0000, 0.3700, 0.0000) },
        { Name = "Dash1", Mesh = "rbxassetid://111741507523362", Size = Vector3.new(0.0120, 0.0420, 1.0013), Position = Vector3.new(-0.9500, 0.8150, 0.0000) },
        { Name = "Glass1", Mesh = "rbxassetid://116142228796539", Size = Vector3.new(3.7597, 0.6063, 1.5593), Position = Vector3.new(-0.0500, 0.7912, 0.0000) },
        { Name = "GlossBlack1", Mesh = "rbxassetid://82937876311316", Size = Vector3.new(4.3215, 0.9579, 2.0071), Position = Vector3.new(0.3758, 0.5739, 0.0000) },
        { Name = "Glow1", Mesh = "rbxassetid://76291700910901", Size = Vector3.new(0.7128, 0.5886, 1.8855), Position = Vector3.new(-1.9336, 0.5589, -0.0000) },
        { Name = "Gun1", Mesh = "rbxassetid://78144924814802", Size = Vector3.new(3.6207, 0.6007, 1.9900), Position = Vector3.new(0.0000, 0.3700, 0.0000) },
        { Name = "Light1", Mesh = "rbxassetid://94558931971558", Size = Vector3.new(0.6913, 0.5621, 1.8365), Position = Vector3.new(-1.9250, 0.5478, -0.0000) },
        { Name = "Logo1", Mesh = "rbxassetid://85676145000940", Size = Vector3.new(0.1310, 0.0731, 0.1500), Position = Vector3.new(-2.2019, 0.6127, 0.0000) },
        { Name = "Paint1", Mesh = "rbxassetid://72456424034231", Size = Vector3.new(1.8256, 0.7764, 2.0420), Position = Vector3.new(1.5063, 0.5218, 0.0000) },
        { Name = "Paint2", Mesh = "rbxassetid://108194475163777", Size = Vector3.new(1.3975, 0.7281, 2.0420), Position = Vector3.new(-1.6946, 0.4548, 0.0000) },
        { Name = "Paint3", Mesh = "rbxassetid://70715501449707", Size = Vector3.new(1.6095, 0.7205, 2.0219), Position = Vector3.new(-0.1985, 0.4863, -0.0000) },
        { Name = "Tail1", Mesh = "rbxassetid://87090353621085", Size = Vector3.new(0.4425, 0.5206, 1.7966), Position = Vector3.new(2.2994, 0.6160, 0.0000) },
        { Name = "TailGlow1", Mesh = "rbxassetid://97875385361027", Size = Vector3.new(0.5050, 0.5831, 1.8586), Position = Vector3.new(2.2992, 0.6162, 0.0000) },
        { Name = "Text1", Mesh = "rbxassetid://123692243246315", Size = Vector3.new(0.0040, 0.0456, 0.1971), Position = Vector3.new(2.5040, 0.5263, -0.0015) },
        { Name = "Tire1", Mesh = "rbxassetid://75032771680899", Size = Vector3.new(3.7600, 0.7400, 2.0080), Position = Vector3.new(0.0000, 0.3700, 0.0000) },
        { Name = "Trim1", Mesh = "rbxassetid://104420356737513", Size = Vector3.new(4.6220, 1.0530, 2.0414), Position = Vector3.new(0.2910, 0.5235, 0.0000) },
    },
    TabTurn = 14,
    SlideTime = 1.05,
    SlideDrop = 34,
    Looks = {
        { Prefix = "TailGlow", Color = Color3.fromRGB(255, 30, 24), Transparency = 0.8 },
        { Prefix = "Glow", Color = Color3.fromRGB(255, 255, 255), Transparency = 0.82 },
        { Prefix = "Tail", Color = Color3.fromRGB(255, 46, 38), Transparency = 0 },
        { Prefix = "Light", Color = Color3.fromRGB(255, 255, 255), Transparency = 0 },
        { Prefix = "Dash", Color = Color3.fromRGB(255, 255, 255), Transparency = 0 },
        { Prefix = "Text", Color = Color3.fromRGB(255, 255, 255), Transparency = 0 },
    },
}

local NightZ = {}
local InstanceUtility = {}
local CardUtility = {}
local CarUtility = {}
local CameraUtility = {}
local PageUtility = {}
local TabUtility = {}
local ControlUtility = {}
local SectionUtility = {}
local WindowUtility = {}
local IntroUtility = {}
local DeviceUtility = {}
local LanguageUtility = { Dropdowns = setmetatable({}, { __mode = "k" }) }
local ConfigUtility = {}
local SearchUtility = {}

InstanceUtility.Junk = function()
    local Chars = {}

    for index = 1, math.random(8, 14) do
        Chars[index] = string.char(if math.random() < 0.5 then math.random(65, 90) else math.random(97, 122))
    end

    return table.concat(Chars)
end

InstanceUtility.Create = function(ClassName: string, Properties: { [string]: any }, Parent: Instance?)
    local Object = Instance.new(ClassName)

    for Name, Value in pairs(Properties) do
        Object[Name] = Value
    end

    if not Properties.Name or ClassName == "ScreenGui" then
        Object.Name = InstanceUtility.Junk()
    end

    Object.Parent = Parent

    return Object
end

InstanceUtility.Tween = function(Object: Instance, Time: number, Goal: { [string]: any })
    TweenService:Create(Object, TweenInfo.new(Time, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), Goal):Play()
end

InstanceUtility.Slide = function(Object: Instance, Goal: { [string]: any })
    TweenService:Create(Object, TweenInfo.new(NightZSettings.SlideTime, Enum.EasingStyle.Exponential, Enum.EasingDirection.Out), Goal):Play()
end

InstanceUtility.Text = function(Parent: Instance, Text: string, Size: number, FontFace: Font, Color: Color3, Position: UDim2)
    return InstanceUtility.Create("TextLabel", {
        BackgroundTransparency = 1,
        AutomaticSize = Enum.AutomaticSize.XY,
        Position = Position,
        FontFace = FontFace,
        Text = Text,
        TextSize = Size,
        TextColor3 = Color,
        TextXAlignment = Enum.TextXAlignment.Left,
        RichText = true,
    }, Parent)
end

InstanceUtility.Icon = function(Parent: Instance, Name: string, Size: number, Position: UDim2, Color: Color3)
    return InstanceUtility.Create("ImageLabel", {
        BackgroundTransparency = 1,
        Size = UDim2.fromOffset(Size, Size),
        Position = Position,
        Image = NightZSettings.Icons[Name] or "",
        ImageColor3 = Color,
    }, Parent)
end

InstanceUtility.GetHost = function(NoGethui: boolean?)
    if not NoGethui and not NightZSettings.NoGethui and typeof(gethui) == "function" then
        local ok, Host = pcall(gethui)
        if ok and Host then return Host end
    end

    local ok = pcall(function()
        return CoreGui.Name
    end)
    if ok then return CoreGui end

    return Players.LocalPlayer:WaitForChild("PlayerGui")
end

CardUtility.Create = function(Parent: Instance, Size: UDim2, Position: UDim2)
    local Card = InstanceUtility.Create("TextButton", {
        Size = Size,
        Position = Position,
        BackgroundColor3 = Color3.new(1, 1, 1),
        BackgroundTransparency = 0.07,
        AutoButtonColor = false,
        Text = "",
    }, Parent)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 22) }, Card)

    InstanceUtility.Create("UIGradient", {
        Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0, NightZSettings.AccentDeep),
            ColorSequenceKeypoint.new(0.8, NightZSettings.Surface),
            ColorSequenceKeypoint.new(1, NightZSettings.Surface),
        }),
    }, Card)

    local Stroke = InstanceUtility.Create("UIStroke", {
        Color = Color3.new(1, 1, 1),
        Thickness = 1.5,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
    }, Card)

    InstanceUtility.Create("UIGradient", {
        Color = ColorSequence.new(Color3.fromRGB(255, 52, 46)),
        Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0.15),
            NumberSequenceKeypoint.new(0.82, 1),
            NumberSequenceKeypoint.new(1, 1),
        }),
    }, Stroke)

    Card.MouseEnter:Connect(function()
        InstanceUtility.Tween(Stroke, 0.25, { Thickness = 2.4 })
    end)

    Card.MouseLeave:Connect(function()
        InstanceUtility.Tween(Stroke, 0.25, { Thickness = 1.5 })
    end)

    return Card
end

CardUtility.Tile = function(Card: Instance, Icon: string, Position: UDim2)
    local Tile = InstanceUtility.Create("Frame", {
        Size = UDim2.fromOffset(50, 50),
        Position = Position,
        BackgroundColor3 = NightZSettings.Accent,
        BackgroundTransparency = 0.82,
    }, Card)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 16) }, Tile)
    InstanceUtility.Create("UIStroke", { Color = Color3.fromRGB(255, 70, 62), Transparency = 0.55 }, Tile)
    InstanceUtility.Icon(Tile, Icon, 26, UDim2.fromOffset(12, 12), NightZSettings.White)

    return Tile
end

CarUtility.GetLook = function(Part: BasePart)
    for _, Look in ipairs(NightZSettings.Looks) do
        if string.sub(Part.Name, 1, #Look.Prefix) == Look.Prefix then return Look end
    end
end

CarUtility.Paint = function(Part: BasePart)
    local Look = CarUtility.GetLook(Part)

    Part.Color = Look and Look.Color or Color3.new(1, 1, 1)
    Part.Material = Look and Enum.Material.Neon or Enum.Material.SmoothPlastic
    Part.Transparency = Look and Look.Transparency or 0
    Part.Anchored = true
    Part.CastShadow = false
end

CarUtility.AddBadge = function(Model: Model, Info: { [string]: any })
    local Plate = InstanceUtility.Create("Part", {
        Name = "Badge",
        Size = Vector3.new(0.125, 0.002, 0.125),
        CFrame = CFrame.new(Info.Position + Vector3.new(0, 0.006, 0)) * CFrame.Angles(0, 0, math.rad(NightZSettings.BadgeTilt)) * CFrame.Angles(0, math.rad(NightZSettings.BadgeSpin), 0),
        Transparency = 1,
        Anchored = true,
        CastShadow = false,
    }, Model)

    InstanceUtility.Create("Decal", { Face = Enum.NormalId.Top, Texture = NightZSettings.Logo }, Plate)
end

CarUtility.Build = function(Model: Model, Info: { [string]: any })
    local ok, Part = pcall(function()
        return InsertService:CreateMeshPartAsync(Info.Mesh, Enum.CollisionFidelity.Box, Enum.RenderFidelity.Performance)
    end)
    if not ok then return end

    Part.Name = Info.Name
    Part.Size = Info.Size
    Part.CFrame = CFrame.new(Info.Position)
    CarUtility.Paint(Part)
    Part.Parent = Model

    if string.sub(Info.Name, 1, 4) ~= "Logo" then return end

    CarUtility.AddBadge(Model, Info)
end

CarUtility.Load = function(Window: { [string]: any })
    local Model = Instance.new("Model")
    local left = #NightZSettings.CarParts
    local start = os.clock()

    for _, Info in ipairs(NightZSettings.CarParts) do
        task.spawn(function()
            CarUtility.Build(Model, Info)
            left -= 1
        end)
    end

    while left > 0 and os.clock() - start < 25 do
        task.wait(0.1)
    end

    if #Model:GetChildren() == 0 then return end

    Model.Parent = Window.Viewport

    local cf, size = Model:GetBoundingBox()
    local front = size.X > size.Z and cf.XVector or cf.ZVector

    Window.Car = {
        Model = Model,
        Center = cf.Position,
        Length = math.max(size.X, size.Z),
        Front = front * NightZSettings.FrontSign,
        Up = cf.YVector,
        Side = front:Cross(cf.YVector) * NightZSettings.SideSign * NightZSettings.FrontSign,
    }
end

CameraUtility.Copy = function(Pose: { [string]: number })
    local out = {}

    for Name, Value in pairs(Pose) do
        out[Name] = Value
    end

    return out
end

CameraUtility.Go = function(Window: { [string]: any }, Queue: { { [string]: number } })
    Window.Queue = Queue
    Window.Goal = table.remove(Queue, 1)
    Window.Speed = 1.5
end

CameraUtility.GetGap = function(Window: { [string]: any })
    local Pose = Window.Pose
    local Goal = Window.Goal

    return math.abs(Pose.Yaw - Goal.Yaw) / 60 + math.abs(Pose.Pitch - Goal.Pitch) / 40 + math.abs(Pose.Distance - Goal.Distance)
end

CameraUtility.Step = function(Window: { [string]: any }, dt: number)
    local Car = Window.Car
    if not Car then return end

    local Pose = Window.Pose
    local Goal = Window.Goal
    local moving = #Window.Queue > 0

    for Name, Value in pairs(Goal) do
        moving = moving or math.abs(Pose[Name] - Value) > 0.01
    end

    Window.Viewport.Visible = not Window.Lite and Window.Open ~= false and not Window.Sliding
    if Window.Lite then return end
    if not moving and Window.Settled == Goal then return end

    Window.Settled = if moving then nil else Goal
    Window.Speed = math.min(7, Window.Speed + dt * 9)

    local k = 1 - math.exp(-dt * Window.Speed)

    for Name, Value in pairs(Goal) do
        Pose[Name] = Pose[Name] + (Value - Pose[Name]) * k
    end

    if #Window.Queue > 0 and CameraUtility.GetGap(Window) < 0.12 then
        Window.Goal = table.remove(Window.Queue, 1)
        Window.Speed = 1.5
    end

    local yaw = math.rad(Pose.Yaw)
    local pitch = math.rad(Pose.Pitch)
    local dir = Car.Front * math.sin(yaw) * math.cos(pitch) + Car.Side * math.cos(yaw) * math.cos(pitch) + Car.Up * math.sin(pitch)
    local target = Car.Center + Car.Up * Pose.Lift * Car.Length
    local up = Pose.Pitch > 75 and Car.Front or Car.Up

    Window.Camera.FieldOfView = Pose.Fov
    Window.Camera.CFrame = CFrame.lookAt(target + dir * Pose.Distance * Car.Length, target, up)
    Window.Viewport.Position = UDim2.fromOffset(Pose.Shift, 0)
end

PageUtility.GetSlot = function(Name: string)
    if Name == "Home" then return 0 end
    if Name == "Page" then return 1 end
    if Name == "About" then return 3 end

    return 2
end

PageUtility.Create = function(Window: { [string]: any }, Name: string)
    local Page = InstanceUtility.Create("Frame", {
        Name = Name,
        Size = UDim2.fromScale(1, 1),
        Position = UDim2.fromScale(PageUtility.GetSlot(Name), 0),
        BackgroundTransparency = 1,
    }, Window.Layout)

    Window.Pages[Name] = Page

    return Page
end



PageUtility.GetPose = function(Window: { [string]: any }, Name: string)
    local Poses = NightZSettings.Poses
    local Tab = Window.TabByPage[Name]
    if not Tab and Name ~= "Page" then return Poses[Name] end

    local Pose = CameraUtility.Copy(Poses.Page)
    local step = 180 / math.max(1, #Window.Tabs)

    Pose.Yaw = Poses.Page.Yaw + step * ((Tab and Tab.Index or Window.Hover) - 1) + (Tab and NightZSettings.TabTurn or 0)

    return Pose
end

PageUtility.Show = function(Window: { [string]: any }, Name: string)
    if Window.Current == Name then return end

    local New = Window.Pages[Name]
    local Section = Window.TabByPage[Name] and "Page" or Name

    for _, Tab in ipairs(Window.Tabs) do
        Tab.Page.Visible = Tab.Page == New or Tab.PageName == Window.Current
    end

    local Old = Window.Pages[Window.Current]

    CameraUtility.Go(Window, { PageUtility.GetPose(Window, Name) })
    Window.Current = Name

    New.Position = UDim2.new(PageUtility.GetSlot(Name), 0, 0, NightZSettings.SlideDrop)
    InstanceUtility.Slide(New, { Position = UDim2.fromScale(PageUtility.GetSlot(Name), 0) })
    InstanceUtility.Slide(Old, { Position = UDim2.new(PageUtility.GetSlot(Old.Name), 0, 0, NightZSettings.SlideDrop) })
    InstanceUtility.Slide(Window.Layout, { Position = UDim2.fromScale(-PageUtility.GetSlot(Name), 0) })

    if Window.TabByPage[Old.Name] and PageUtility.GetSlot(Old.Name) == PageUtility.GetSlot(Name) then
        Old.Visible = false
    end

    task.delay(0.6, function()
        if Window.TabByPage[Old.Name] and Window.Current ~= Old.Name then
            Old.Visible = false
        end
    end)
    InstanceUtility.Tween(Window.Dim, 0.45, { BackgroundTransparency = NightZSettings.Dim[Name] or NightZSettings.Dim.Tab })
    InstanceUtility.Tween(Window.Ghost, 0.45, { TextTransparency = Name == "Home" and 0.74 or 1 })
    InstanceUtility.Tween(Window.GlowImage, 0.45, { ImageTransparency = Name == "Home" and 0.35 or 0.6 })

    for Key, Button in pairs(Window.NavButtons) do
        InstanceUtility.Tween(Button, 0.3, { TextColor3 = Key == Section and Color3.new(1, 1, 1) or NightZSettings.Muted })
    end

    WindowUtility.MovePill(Window, Section)
end

PageUtility.BuildHome = function(Window: { [string]: any })
    local Page = PageUtility.Create(Window, "Home")
    local Fonts = NightZSettings.Fonts

    InstanceUtility.Text(Page, "W E L C O M E   T O", 13, Fonts.Bold, NightZSettings.Muted, UDim2.fromOffset(46, 114))

    local Row = InstanceUtility.Create("Frame", {
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(40, 132),
        AutomaticSize = Enum.AutomaticSize.XY,
    }, Page)

    InstanceUtility.Create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 16), SortOrder = Enum.SortOrder.LayoutOrder }, Row)
    InstanceUtility.Text(Row, "KAITUN", 68, Fonts.Heavy, NightZSettings.White, UDim2.new()).LayoutOrder = 1
    InstanceUtility.Text(Row, "RUBY", 68, Fonts.Heavy, NightZSettings.Accent, UDim2.new()).LayoutOrder = 2
    
    InstanceUtility.Create("Frame", {
        Size = UDim2.fromOffset(50, 3),
        Position = UDim2.fromOffset(46, 238),
        BackgroundColor3 = NightZSettings.Accent,
        BorderSizePixel = 0,
    }, Page)

    InstanceUtility.Text(Page, '<font color="#EB2828">BEST</font>  SCRIPT  <font color="#EB2828">M2</font>', 15, Fonts.Bold, Color3.fromRGB(205, 205, 210), UDim2.fromOffset(110, 230))
    InstanceUtility.Text(Page, "Q U I C K   T A B S", 11, Fonts.Bold, NightZSettings.Muted, UDim2.fromOffset(44, 494))

    Window.Quick = InstanceUtility.Create("ScrollingFrame", {
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Position = UDim2.fromOffset(36, 514),
        Size = UDim2.fromOffset(888, 104),
        CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.X,
        ScrollingDirection = Enum.ScrollingDirection.X,
        ScrollBarThickness = 0,
        ScrollBarImageTransparency = 1,
    }, Page)

    InstanceUtility.Create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 12), SortOrder = Enum.SortOrder.LayoutOrder }, Window.Quick)
    InstanceUtility.Create("UIPadding", { PaddingLeft = UDim.new(0, 4), PaddingTop = UDim.new(0, 4), PaddingRight = UDim.new(0, 4) }, Window.Quick)

    PageUtility.BuildBanner(Window, Page)
end

PageUtility.BuildBanner = function(Window: { [string]: any }, Page: Instance)
    local Fonts = NightZSettings.Fonts

    local Banner = InstanceUtility.Create("Frame", {
        Position = UDim2.fromOffset(40, 278),
        Size = UDim2.fromOffset(880, 196),
        BackgroundColor3 = NightZSettings.Surface,
        BackgroundTransparency = 0.25,
        ClipsDescendants = true,
        Visible = false,
    }, Page)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 30) }, Banner)

    local Stroke = InstanceUtility.Create("UIStroke", { Color = Color3.new(1, 1, 1), Thickness = 1.5 }, Banner)
    InstanceUtility.Create("UIGradient", {
        Color = ColorSequence.new(NightZSettings.Accent),
        Rotation = 20,
        Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0.2),
            NumberSequenceKeypoint.new(0.6, 0.95),
            NumberSequenceKeypoint.new(1, 0.6),
        }),
    }, Stroke)

    local Glyph = InstanceUtility.Text(Banner, "M", 300, Fonts.Heavy, NightZSettings.Accent, UDim2.fromOffset(640, -70))
    Glyph.TextTransparency = 0.86

    InstanceUtility.Text(Banner, "K A I T U N   R U B Y", 12, Fonts.Bold, NightZSettings.Accent, UDim2.fromOffset(34, 30))
    InstanceUtility.Text(Banner, "Fast. Good. Murder.", 38, Fonts.Heavy, NightZSettings.White, UDim2.fromOffset(32, 50))
    InstanceUtility.Text(Banner, "Fast  ·  Good  ·  Auto Gun  ·  Murder Only", 15, Fonts.Medium, NightZSettings.Muted, UDim2.fromOffset(34, 100))

    local Chips = InstanceUtility.Create("Frame", {
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(32, 134),
        AutomaticSize = Enum.AutomaticSize.XY,
    }, Banner)

    InstanceUtility.Create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder }, Chips)

    for Order, Label in ipairs({ "MM2 FARM", "AUTO SAVE", "LITE MODE" }) do
        local Chip = InstanceUtility.Create("TextLabel", {
            AutomaticSize = Enum.AutomaticSize.X,
            Size = UDim2.fromOffset(0, 32),
            BackgroundColor3 = if Order == 3 then NightZSettings.Accent else Color3.new(1, 1, 1),
            BackgroundTransparency = if Order == 3 then 0.15 else 0.92,
            FontFace = Fonts.Bold,
            Text = Label,
            TextSize = 12,
            TextColor3 = NightZSettings.White,
            LayoutOrder = Order,
        }, Chips)

        InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Chip)
        InstanceUtility.Create("UIPadding", { PaddingLeft = UDim.new(0, 16), PaddingRight = UDim.new(0, 16) }, Chip)
    end

    Window.Banner = Banner
end

SearchUtility.GetPath = function(Holder: { [string]: any })
    local Path = {}
    local Node = Holder

    while Node do
        local Label = Node.Title or (Node.Pill and Node.Pill.Text) or (Node.PageName and Node.Name)

        if Label then
            table.insert(Path, 1, Label)
        end

        Node = Node.Parent
    end

    return table.concat(Path, "  >  ")
end

SearchUtility.Go = function(Window: { [string]: any }, Entry: { [string]: any })
    local Node = Entry.Holder
    local SubTab = nil

    while Node and not Node.PageName do
        if Node.Pill then
            SubTab = Node
        end

        Node = Node.Parent
    end

    if not Node then return end

    PageUtility.Show(Window, Node.PageName)

    if SubTab then
        TabUtility.Select(Node, SubTab)
    end

    task.delay(NightZSettings.SlideTime, function()
        local Container = SubTab and SubTab.Container or Node.Container
        local y = (Entry.Row.AbsolutePosition.Y - Container.AbsolutePosition.Y) / Window.Scale.Scale

        Container.CanvasPosition = Vector2.new(0, math.max(0, Container.CanvasPosition.Y + y - 130))
        Entry.Row.BackgroundColor3 = NightZSettings.Accent
        Entry.Row.BackgroundTransparency = 0.55
        InstanceUtility.Tween(Entry.Row, 1.6, { BackgroundTransparency = 1 })
    end)
end

SearchUtility.Match = function(Entry: { [string]: any }, Query: string)
    local Title = Entry.Row:FindFirstChild("Title")
    local Text = string.lower((Title and Title.Text or "") .. " " .. Entry.Name .. " " .. Entry.Desc .. " " .. SearchUtility.GetPath(Entry.Holder))

    return string.find(Text, Query, 1, true) ~= nil
end

SearchUtility.AddResult = function(Window: { [string]: any }, Entry: { [string]: any }, Order: number)
    local Title = Entry.Row:FindFirstChild("Title")

    local Result = InstanceUtility.Create("TextButton", {
        Size = UDim2.new(1, -8, 0, 58),
        BackgroundColor3 = NightZSettings.Surface,
        BackgroundTransparency = 0.1,
        AutoButtonColor = false,
        Text = "",
        LayoutOrder = Order,
    }, Window.Results)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 16) }, Result)
    InstanceUtility.Create("UIStroke", { Color = NightZSettings.Accent, Transparency = 0.7 }, Result)
    InstanceUtility.Text(Result, Title and Title.Text or "", 16, NightZSettings.Fonts.Bold, NightZSettings.White, UDim2.fromOffset(20, 10))
    InstanceUtility.Text(Result, SearchUtility.GetPath(Entry.Holder), 12, NightZSettings.Fonts.Medium, NightZSettings.Accent, UDim2.fromOffset(20, 33))
    InstanceUtility.Icon(Result, "chevron-right", 18, UDim2.new(1, -40, 0.5, -9), NightZSettings.Accent)

    Result.MouseButton1Click:Connect(function()
        SearchUtility.Go(Window, Entry)
    end)
end

SearchUtility.Refresh = function(Window: { [string]: any })
    local Query = string.lower(Window.SearchBox.Text)

    for _, Child in ipairs(Window.Results:GetChildren()) do
        if Child:IsA("GuiObject") then
            Child:Destroy()
        end
    end

    Window.Results.Visible = Query ~= ""
    Window.Grid.Visible = Query == ""

    if Query == "" then return end

    local found = 0

    for _, Entry in ipairs(Window.Index) do
        if found < 40 and Entry.Row.Parent and SearchUtility.Match(Entry, Query) then
            found += 1
            SearchUtility.AddResult(Window, Entry, found)
        end
    end
end

SearchUtility.Build = function(Window: { [string]: any }, Page: Instance)
    Window.SearchBox = InstanceUtility.Create("TextBox", {
        Position = UDim2.fromOffset(548, 150),
        Size = UDim2.fromOffset(380, 46),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BackgroundTransparency = 0.93,
        FontFace = NightZSettings.Fonts.Medium,
        PlaceholderText = "Search any feature...",
        PlaceholderColor3 = Color3.fromRGB(120, 120, 128),
        Text = "",
        TextSize = 15,
        TextColor3 = NightZSettings.White,
        TextXAlignment = Enum.TextXAlignment.Left,
        ClearTextOnFocus = false,
    }, Page)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Window.SearchBox)
    InstanceUtility.Create("UIPadding", { PaddingLeft = UDim.new(0, 46), PaddingRight = UDim.new(0, 18) }, Window.SearchBox)
    InstanceUtility.Create("UIStroke", { Color = NightZSettings.Accent, Transparency = 0.6, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, Window.SearchBox)
    InstanceUtility.Icon(Window.SearchBox, "eye", 18, UDim2.new(0, -30, 0.5, -9), NightZSettings.Accent)

    Window.Results = InstanceUtility.Create("ScrollingFrame", {
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Position = UDim2.fromOffset(36, 216),
        Size = UDim2.fromOffset(892, 420),
        CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollBarThickness = 2,
        ScrollBarImageColor3 = NightZSettings.Accent,
        Visible = false,
    }, Page)

    InstanceUtility.Create("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, Window.Results)
    InstanceUtility.Create("UIPadding", { PaddingLeft = UDim.new(0, 4), PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 12) }, Window.Results)

    Window.SearchBox:GetPropertyChangedSignal("Text"):Connect(function()
        SearchUtility.Refresh(Window)
    end)
end

PageUtility.BuildPage = function(Window: { [string]: any })
    local Page = PageUtility.Create(Window, "Page")
    local Fonts = NightZSettings.Fonts

    InstanceUtility.Text(Page, "A L L   T A B S", 12, Fonts.Bold, NightZSettings.Accent, UDim2.fromOffset(46, 128))
    InstanceUtility.Text(Page, "Page", 40, Fonts.Heavy, NightZSettings.White, UDim2.fromOffset(42, 146))

    Window.Grid = InstanceUtility.Create("ScrollingFrame", {
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Position = UDim2.fromOffset(36, 216),
        Size = UDim2.fromOffset(892, 420),
        CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollBarThickness = 0,
        ScrollBarImageTransparency = 1,
    }, Page)

    InstanceUtility.Create("UIGridLayout", { CellSize = UDim2.fromOffset(284, 102), CellPadding = UDim2.fromOffset(14, 16), SortOrder = Enum.SortOrder.LayoutOrder }, Window.Grid)
    InstanceUtility.Create("UIPadding", { PaddingLeft = UDim.new(0, 4), PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 12) }, Window.Grid)

    SearchUtility.Build(Window, Page)
end

PageUtility.AddInfo = function(Parent: Instance, y: number, Icon: string, Label: string, Value: string)
    local Card = CardUtility.Create(Parent, UDim2.fromOffset(362, 90), UDim2.fromOffset(558, y))

    CardUtility.Tile(Card, Icon, UDim2.fromOffset(18, 20))
    InstanceUtility.Text(Card, Label, 11, NightZSettings.Fonts.Bold, Color3.fromRGB(235, 70, 66), UDim2.fromOffset(86, 22))
    InstanceUtility.Text(Card, Value, 18, NightZSettings.Fonts.Bold, NightZSettings.White, UDim2.fromOffset(86, 42))

    return Card
end

PageUtility.BuildAbout = function(Window: { [string]: any }, Config: { [string]: any }) -- desativada (sem About)
    local Page = PageUtility.Create(Window, "About")
    local Fonts = NightZSettings.Fonts
    local Subscription = Config.Subscription or {}
    local now = os.time()
    local started = Subscription.Started or now
    local expires = Subscription.Expires or now
    local left = math.max(0, math.ceil((expires - now) / 86400))
    local used = math.clamp((now - started) / math.max(1, expires - started), 0, 1)

    InstanceUtility.Text(Page, "O W N E R", 12, Fonts.Bold, NightZSettings.Accent, UDim2.fromOffset(562, 140))
    local Head = InstanceUtility.Create("Frame", {
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(558, 156),
        AutomaticSize = Enum.AutomaticSize.XY,
    }, Page)

    InstanceUtility.Create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 14), VerticalAlignment = Enum.VerticalAlignment.Center, SortOrder = Enum.SortOrder.LayoutOrder }, Head)
    local OwnerLabel = InstanceUtility.Text(Head, Config.Owner or "Night", 54, Fonts.Heavy, NightZSettings.White, UDim2.new())
    OwnerLabel.LayoutOrder = 1

    local Version = InstanceUtility.Create("TextLabel", {
        AutomaticSize = Enum.AutomaticSize.X,
        Size = UDim2.fromOffset(0, 26),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BackgroundTransparency = 0.9,
        FontFace = Fonts.Bold,
        Text = Config.Version or "",
        TextSize = 13,
        TextColor3 = Color3.fromRGB(220, 220, 226),
        LayoutOrder = 2,
    }, Head)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Version)
    InstanceUtility.Create("UIPadding", { PaddingLeft = UDim.new(0, 13), PaddingRight = UDim.new(0, 13) }, Version)

    local FitOwner = function()
        local Params = Instance.new("GetTextBoundsParams")
        Params.Text = OwnerLabel.Text
        Params.Font = Fonts.Heavy
        Params.Size = 54
        Params.Width = math.huge

        local ok, Bounds = pcall(game:GetService("TextService").GetTextBoundsAsync, game:GetService("TextService"), Params)
        local room = 362 - (if Version.Text ~= "" then #Version.Text * 8 + 40 else 0)
        if not ok then return end

        OwnerLabel.TextSize = if Bounds.X <= room then 54 else math.max(22, math.floor(54 * room / Bounds.X))
    end

    task.spawn(FitOwner)
    OwnerLabel:GetPropertyChangedSignal("Text"):Connect(function()
        task.spawn(FitOwner)
    end)

    InstanceUtility.Text(Page, Config.About or "", 15, Fonts.Medium, Color3.fromRGB(170, 170, 178), UDim2.fromOffset(562, 226))

    local Card = CardUtility.Create(Page, UDim2.fromOffset(362, 128), UDim2.fromOffset(558, 270))

    CardUtility.Tile(Card, "crown", UDim2.fromOffset(18, 20))
    InstanceUtility.Text(Card, "S U B S C R I P T I O N", 11, Fonts.Bold, Color3.fromRGB(235, 70, 66), UDim2.fromOffset(86, 20))
    InstanceUtility.Text(Card, Subscription.Plan or "Free", 21, Fonts.Bold, NightZSettings.White, UDim2.fromOffset(86, 40))
    InstanceUtility.Text(Card, "Expires in " .. left .. " days", 13, Fonts.Medium, Color3.fromRGB(175, 175, 182), UDim2.fromOffset(20, 84))

    local Date = InstanceUtility.Text(Card, os.date("%d %b %Y", expires), 13, Fonts.Bold, Color3.fromRGB(225, 225, 230), UDim2.new(1, -20, 0, 84))
    Date.AnchorPoint = Vector2.new(1, 0)

    local Badge = InstanceUtility.Create("TextLabel", {
        Size = UDim2.fromOffset(72, 26),
        Position = UDim2.new(1, -92, 0, 22),
        BackgroundColor3 = NightZSettings.Accent,
        FontFace = Fonts.Bold,
        Text = Subscription.Status or "ACTIVE",
        TextSize = 12,
        TextColor3 = Color3.new(1, 1, 1),
    }, Card)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Badge)

    local Track = InstanceUtility.Create("Frame", {
        Size = UDim2.new(1, -40, 0, 5),
        Position = UDim2.fromOffset(20, 108),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BackgroundTransparency = 0.9,
        BorderSizePixel = 0,
    }, Card)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Track)

    local Fill = InstanceUtility.Create("Frame", {
        Size = UDim2.fromScale(used, 1),
        BackgroundColor3 = NightZSettings.Accent,
        BorderSizePixel = 0,
    }, Track)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Fill)

    PageUtility.AddInfo(Page, 412, "message-circle", "D I S C O R D", Config.Discord or "")
    PageUtility.AddInfo(Page, 516, "globe", "W E B S I T E", Config.Website or "")
end

SectionUtility.GetColumns = function(Tab: { [string]: any })
    if Tab.Columns then return Tab.Columns end

    local Holder = InstanceUtility.Create("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
    }, Tab.Container)

    Tab.Columns = {}

    for Index = 0, 1 do
        local Column = InstanceUtility.Create("Frame", {
            Size = UDim2.new(0.5, -7, 0, 0),
            Position = UDim2.new(Index * 0.5, Index * 7, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundTransparency = 1,
        }, Holder)

        InstanceUtility.Create("UIListLayout", { Padding = UDim.new(0, 14), SortOrder = Enum.SortOrder.LayoutOrder }, Column)
        table.insert(Tab.Columns, Column)
    end

    return Tab.Columns
end

SectionUtility.AddSection = function(Tab: { [string]: any }, Config: { [string]: any })
    local Columns = SectionUtility.GetColumns(Tab)
    local Fonts = NightZSettings.Fonts

    Tab.SectionCount = (Tab.SectionCount or 0) + 1

    local Card = InstanceUtility.Create("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundColor3 = NightZSettings.Surface,
        BackgroundTransparency = 0.12,
        LayoutOrder = Tab.SectionCount,
    }, Columns[(Tab.SectionCount - 1) % 2 + 1])

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 22) }, Card)
    InstanceUtility.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }, Card)
    InstanceUtility.Create("UIPadding", { PaddingBottom = UDim.new(0, 10) }, Card)

    local Stroke = InstanceUtility.Create("UIStroke", {
        Color = Color3.new(1, 1, 1),
        Thickness = 1.2,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
    }, Card)

    InstanceUtility.Create("UIGradient", {
        Color = ColorSequence.new(Color3.fromRGB(255, 52, 46)),
        Rotation = 35,
        Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0.3),
            NumberSequenceKeypoint.new(0.7, 1),
            NumberSequenceKeypoint.new(1, 1),
        }),
    }, Stroke)

    local Head = InstanceUtility.Create("Frame", {
        Size = UDim2.new(1, 0, 0, 80),
        BackgroundTransparency = 1,
    }, Card)

    InstanceUtility.Text(Head, string.upper(Config.Name), 18, Fonts.Heavy, NightZSettings.White, UDim2.fromOffset(22, 20))

    local Desc = InstanceUtility.Text(Head, Config.Desc or "", 13, Fonts.Medium, Color3.fromRGB(160, 160, 168), UDim2.fromOffset(22, 45))
    Desc.AutomaticSize = Enum.AutomaticSize.None
    Desc.Size = UDim2.new(1, -110, 0, 30)
    Desc.TextWrapped = true
    Desc.TextYAlignment = Enum.TextYAlignment.Top

    CardUtility.Tile(Head, Config.Icon or "settings", UDim2.new(1, -72, 0, 15))

    local Body = InstanceUtility.Create("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        LayoutOrder = 1,
    }, Card)

    InstanceUtility.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }, Body)

    return {
        Window = Tab.Window,
        Parent = Tab,
        Title = Config.Name,
        Container = Body,
        Compact = true,
        AddToggle = ControlUtility.AddToggle,
        AddButton = ControlUtility.AddButton,
        AddSlider = ControlUtility.AddSlider,
        AddDropdown = ControlUtility.AddDropdown,
        AddInput = ControlUtility.AddInput,
        AddColor = ControlUtility.AddColor,
        AddKeybind = ControlUtility.AddKeybind,
        AddLabel = ControlUtility.AddLabel,
    }
end

ControlUtility.Row = function(Tab: { [string]: any }, Name: string, Desc: string?)
    local h = (Tab.Compact and 46 or 64) + (Desc and 16 or 0)
    local y = Tab.Compact and 15 or 22

    local Row = InstanceUtility.Create("TextButton", {
        Size = UDim2.new(1, 0, 0, h),
        BackgroundColor3 = NightZSettings.Surface,
        BackgroundTransparency = Tab.Compact and 1 or 0.12,
        AutoButtonColor = false,
        Text = "",
    }, Tab.Container)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 20) }, Row)
    InstanceUtility.Create("UIStroke", { Color = Color3.new(1, 1, 1), Transparency = Tab.Compact and 1 or 0.9, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, Row)
    InstanceUtility.Text(Row, Name, Tab.Compact and 15 or 17, Tab.Compact and NightZSettings.Fonts.Medium or NightZSettings.Fonts.Bold, NightZSettings.White, UDim2.fromOffset(22, y)).Name = "Title"

    if Desc then
        InstanceUtility.Text(Row, Desc, 12, NightZSettings.Fonts.Medium, Color3.fromRGB(130, 130, 138), UDim2.fromOffset(22, y + 21))
    end

    if Tab.Window then
        table.insert(Tab.Window.Index, { Row = Row, Name = Name, Desc = Desc or "", Holder = Tab })
    end

    return Row
end

ControlUtility.Register = function(Tab: { [string]: any }, Config: { [string]: any }, Control: { [string]: any })
    Control.SetName = function(Text: string)
        Control.Row.Title.Text = Text
    end

    if not Config.Flag then return end

    Control.Default = Config.Default
    Tab.Window.Flags[Config.Flag] = Control
end

ControlUtility.AddToggle = function(Tab: { [string]: any }, Config: { [string]: any })
    local Row = ControlUtility.Row(Tab, Config.Name, Config.Desc)
    local Toggle = { Value = Config.Default == true }

    local Track = InstanceUtility.Create("Frame", {
        Size = UDim2.fromOffset(52, 28),
        Position = UDim2.new(1, -74, 0.5, -14),
        BackgroundColor3 = Color3.fromRGB(58, 58, 64),
    }, Row)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Track)

    local Knob = InstanceUtility.Create("Frame", {
        Size = UDim2.fromOffset(22, 22),
        Position = UDim2.fromOffset(3, 3),
        BackgroundColor3 = Color3.new(1, 1, 1),
    }, Track)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Knob)

    Toggle.Set = function(Value: boolean)
        Toggle.Value = Value

        InstanceUtility.Tween(Track, 0.25, { BackgroundColor3 = Value and NightZSettings.Accent or Color3.fromRGB(58, 58, 64) })
        InstanceUtility.Tween(Knob, 0.25, { Position = UDim2.fromOffset(Value and 27 or 3, 3) })

        if Config.Callback then
            task.spawn(Config.Callback, Value)
        end
    end

    Row.MouseButton1Click:Connect(function()
        Toggle.Set(not Toggle.Value)
    end)

    if Toggle.Value then
        Toggle.Set(true)
    end

    Toggle.Row = Row
    ControlUtility.Register(Tab, Config, Toggle)

    return Toggle
end

ControlUtility.AddButton = function(Tab: { [string]: any }, Config: { [string]: any })
    local Row = ControlUtility.Row(Tab, Config.Name, Config.Desc)

    InstanceUtility.Icon(Row, "chevron-right", 20, UDim2.new(1, -44, 0.5, -10), NightZSettings.Accent)

    Row.MouseButton1Click:Connect(function()
        if not Config.Callback then return end

        task.spawn(Config.Callback)
    end)

    return Row
end

ControlUtility.GetAlpha = function(Target: GuiObject, Position: Vector3)
    local x = (Position.X - Target.AbsolutePosition.X) / Target.AbsoluteSize.X
    local y = (Position.Y - Target.AbsolutePosition.Y) / Target.AbsoluteSize.Y

    return math.clamp(x, 0, 1), math.clamp(y, 0, 1)
end

ControlUtility.IsPress = function(Input: InputObject)
    if Input.UserInputType == Enum.UserInputType.MouseButton1 then return true end
    if Input.UserInputType == Enum.UserInputType.Touch then return true end
end

ControlUtility.IsMove = function(Input: InputObject)
    if Input.UserInputType == Enum.UserInputType.MouseMovement then return true end
    if Input.UserInputType == Enum.UserInputType.Touch then return true end
end

ControlUtility.Drag = function(Target: GuiObject, Move: (number, number) -> ())
    Target.Active = true

    Target.InputBegan:Connect(function(Input: InputObject)
        if not ControlUtility.IsPress(Input) then return end

        local Changed
        local Ended

        Move(ControlUtility.GetAlpha(Target, Input.Position))

        Changed = UserInputService.InputChanged:Connect(function(Other: InputObject)
            if not ControlUtility.IsMove(Other) then return end

            Move(ControlUtility.GetAlpha(Target, Other.Position))
        end)

        Ended = UserInputService.InputEnded:Connect(function(Other: InputObject)
            if not ControlUtility.IsPress(Other) then return end

            Changed:Disconnect()
            Ended:Disconnect()
        end)
    end)
end

ControlUtility.Head = function(Row: Instance, Height: number)
    return InstanceUtility.Create("TextButton", {
        Size = UDim2.new(1, 0, 0, Height),
        BackgroundTransparency = 1,
        AutoButtonColor = false,
        Text = "",
    }, Row)
end

ControlUtility.AddSlider = function(Tab: { [string]: any }, Config: { [string]: any })
    local Row = ControlUtility.Row(Tab, Config.Name, Config.Desc)
    local Min = Config.Min or 0
    local Max = Config.Max or 100
    local Step = Config.Step or 1
    local Slider = { Value = Min }
    local top = Row.Size.Y.Offset

    Row.Size = UDim2.new(1, 0, 0, top + 20)

    local Label = InstanceUtility.Text(Row, "", 14, NightZSettings.Fonts.Bold, NightZSettings.Accent, UDim2.new(1, -22, 0, top / 2 - 8))
    Label.AnchorPoint = Vector2.new(1, 0)

    local Bar = InstanceUtility.Create("Frame", {
        Size = UDim2.new(1, -44, 0, 22),
        Position = UDim2.fromOffset(22, top - 10),
        BackgroundTransparency = 1,
    }, Row)

    local Track = InstanceUtility.Create("Frame", {
        Size = UDim2.new(1, 0, 0, 6),
        Position = UDim2.new(0, 0, 0.5, -3),
        BackgroundColor3 = Color3.fromRGB(58, 58, 64),
        BorderSizePixel = 0,
    }, Bar)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Track)

    local Fill = InstanceUtility.Create("Frame", {
        Size = UDim2.fromScale(0, 1),
        BackgroundColor3 = NightZSettings.Accent,
        BorderSizePixel = 0,
    }, Track)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Fill)

    local Knob = InstanceUtility.Create("Frame", {
        Size = UDim2.fromOffset(16, 16),
        Position = UDim2.new(0, -8, 0.5, -8),
        BackgroundColor3 = Color3.new(1, 1, 1),
    }, Track)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Knob)

    Slider.Set = function(Value: number)
        local v = math.clamp(Min + math.floor((Value - Min) / Step + 0.5) * Step, Min, Max)
        local alpha = (v - Min) / (Max - Min)

        Label.Text = string.format("%." .. (Config.Decimals or 0) .. "f", v) .. (Config.Suffix or "")
        InstanceUtility.Tween(Fill, 0.15, { Size = UDim2.fromScale(alpha, 1) })
        InstanceUtility.Tween(Knob, 0.15, { Position = UDim2.new(alpha, -8, 0.5, -8) })

        if v == Slider.Value then return end

        Slider.Value = v

        if Config.Callback then
            task.spawn(Config.Callback, v)
        end
    end

    ControlUtility.Drag(Bar, function(x: number)
        Slider.Set(Min + (Max - Min) * x)
    end)

    Slider.Set(Config.Default or Min)

    Slider.Row = Row
    ControlUtility.Register(Tab, Config, Slider)

    return Slider
end

ControlUtility.GetChoice = function(Dropdown: { [string]: any }, Values: { string })
    if not Dropdown.Multi then return Dropdown.Value or "None" end

    local out = {}

    for _, Name in ipairs(Values) do
        if Dropdown.Picked[Name] then
            table.insert(out, Name)
        end
    end

    if #out == 0 then return "None" end

    return table.concat(out, ", ")
end

ControlUtility.AddDropdown = function(Tab: { [string]: any }, Config: { [string]: any })
    local Row = ControlUtility.Row(Tab, Config.Name, Config.Desc)
    local Values = Config.Values or {}
    local Dropdown = { Value = Config.Default, Multi = Config.Multi == true, Open = false, Options = {} }
    local top = Row.Size.Y.Offset

    if Dropdown.Multi then
        Dropdown.Value = {}
    end

    Row.ClipsDescendants = true

    local Label = InstanceUtility.Text(Row, "", 14, NightZSettings.Fonts.Medium, NightZSettings.Muted, UDim2.new(1, -50, 0, top / 2 - 8))
    Label.AnchorPoint = Vector2.new(1, 0)
    Label.AutomaticSize = Enum.AutomaticSize.None
    Label.Size = UDim2.fromOffset(170, 16)
    Label.TextXAlignment = Enum.TextXAlignment.Right
    Label.TextTruncate = Enum.TextTruncate.AtEnd

    local Arrow = InstanceUtility.Icon(Row, "chevron-right", 18, UDim2.new(1, -40, 0, top / 2 - 9), NightZSettings.Accent)
    Arrow.Rotation = 90

    local List = InstanceUtility.Create("ScrollingFrame", {
        Size = UDim2.new(1, -24, 0, math.min(#Values, 6) * 36),
        CanvasSize = UDim2.fromOffset(0, #Values * 36),
        BorderSizePixel = 0,
        ScrollBarThickness = 2,
        ScrollBarImageColor3 = NightZSettings.Accent,
        Position = UDim2.fromOffset(12, top),
        BackgroundTransparency = 1,
    }, Row)

    InstanceUtility.Create("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }, List)

    Dropdown.Refresh = function()
        Label:SetAttribute("En", nil)
        Label.Text = LanguageUtility.Say(ControlUtility.GetChoice(Dropdown, Values))
        LanguageUtility.Dropdowns[Dropdown] = true

        for Name, Option in pairs(Dropdown.Options) do
            local on = Dropdown.Multi and Dropdown.Picked[Name] or Dropdown.Value == Name

            InstanceUtility.Tween(Option, 0.2, { BackgroundTransparency = on and 0.84 or 1, TextColor3 = on and NightZSettings.White or NightZSettings.Muted })
        end
    end

    Dropdown.Toggle = function(Open: boolean)
        Dropdown.Open = Open

        InstanceUtility.Tween(Row, 0.4, { Size = UDim2.new(1, 0, 0, Open and top + math.min(#Values, 6) * 36 + 8 or top) })
        InstanceUtility.Tween(Arrow, 0.4, { Rotation = Open and 270 or 90 })
    end

    Dropdown.Set = function(Value: any)
        if Dropdown.Multi then
            local picked, list = {}, {}

            for Key, On in pairs(type(Value) == "table" and Value or {}) do
                picked[if type(Key) == "number" then On else Key] = true
            end

            for _, Name in ipairs(Values) do
                if picked[Name] then
                    table.insert(list, Name)
                end
            end

            for Name in pairs(picked) do
                if not table.find(list, Name) then
                    table.insert(list, Name)
                end
            end

            Dropdown.Picked, Value = picked, list
        end

        Dropdown.Value = Value
        Dropdown.Refresh()

        if Config.Callback then
            task.spawn(Config.Callback, Value)
        end
    end

    Dropdown.Pick = function(Name: string)
        if not Dropdown.Multi then
            Dropdown.Toggle(false)
            Dropdown.Set(Name)

            return
        end

        Dropdown.Picked[Name] = not Dropdown.Picked[Name] or nil
        Dropdown.Set(Dropdown.Picked)
    end

    Dropdown.AddOption = function(Order: number, Name: string)
        local Option = InstanceUtility.Create("TextButton", {
            Size = UDim2.new(1, 0, 0, 34),
            BackgroundColor3 = NightZSettings.Accent,
            BackgroundTransparency = 1,
            AutoButtonColor = false,
            FontFace = NightZSettings.Fonts.Medium,
            Text = Name,
            TextSize = 14,
            TextColor3 = NightZSettings.Muted,
            TextXAlignment = Enum.TextXAlignment.Left,
            LayoutOrder = Order,
        }, List)

        InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 10) }, Option)
        InstanceUtility.Create("UIPadding", { PaddingLeft = UDim.new(0, 12) }, Option)

        Option.MouseButton1Click:Connect(function()
            Dropdown.Pick(Name)
        end)

        Dropdown.Options[Name] = Option
    end

    Dropdown.SetValues = function(New: { string })
        for _, Option in pairs(Dropdown.Options) do
            Option:Destroy()
        end

        Values = New
        Dropdown.Options = {}
        List.Size = UDim2.new(1, -24, 0, math.min(#Values, 6) * 36)
        List.CanvasSize = UDim2.fromOffset(0, #Values * 36)

        for Order, Name in ipairs(Values) do
            Dropdown.AddOption(Order, Name)
        end

        Dropdown.Toggle(Dropdown.Open)
        Dropdown.Refresh()
    end

    for Order, Name in ipairs(Values) do
        Dropdown.AddOption(Order, Name)
    end

    ControlUtility.Head(Row, top).MouseButton1Click:Connect(function()
        Dropdown.Toggle(not Dropdown.Open)
    end)

    if Dropdown.Multi then
        Dropdown.Picked = {}
        Dropdown.Value = {}

        for _, Name in ipairs(Config.Default or {}) do
            Dropdown.Picked[Name] = true
            table.insert(Dropdown.Value, Name)
        end
    end

    Dropdown.Refresh()

    Dropdown.Row = Row
    ControlUtility.Register(Tab, Config, Dropdown)

    return Dropdown
end

ControlUtility.AddInput = function(Tab: { [string]: any }, Config: { [string]: any })
    local Row = ControlUtility.Row(Tab, Config.Name, Config.Desc)
    local Input = { Value = Config.Default or "" }

    local Box = InstanceUtility.Create("TextBox", {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -22, 0.5, 0),
        Size = UDim2.fromOffset(170, 32),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BackgroundTransparency = 0.93,
        FontFace = NightZSettings.Fonts.Medium,
        Text = Input.Value,
        PlaceholderText = Config.Placeholder or "Type here",
        PlaceholderColor3 = Color3.fromRGB(110, 110, 118),
        TextSize = 14,
        TextColor3 = NightZSettings.White,
        ClearTextOnFocus = false,
        ClipsDescendants = true,
    }, Row)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 10) }, Box)
    InstanceUtility.Create("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }, Box)

    local Stroke = InstanceUtility.Create("UIStroke", {
        Color = Color3.new(1, 1, 1),
        Transparency = 0.88,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
    }, Box)

    Input.Set = function(Value: string)
        Input.Value = Value
        Box.Text = Value

        if Config.Callback then
            task.spawn(Config.Callback, Config.Numeric and tonumber(Value) or Value)
        end
    end

    Input.SetPlaceholder = function(Text: string)
        Box.PlaceholderText = Text
    end

    Box.Focused:Connect(function()
        InstanceUtility.Tween(Stroke, 0.2, { Color = NightZSettings.Accent, Transparency = 0.2 })
    end)

    Box.FocusLost:Connect(function()
        InstanceUtility.Tween(Stroke, 0.2, { Color = Color3.new(1, 1, 1), Transparency = 0.88 })

        if Config.Numeric and not tonumber(Box.Text) then
            Box.Text = Input.Value

            return
        end

        Input.Set(Box.Text)
    end)

    Row.MouseButton1Click:Connect(function()
        Box:CaptureFocus()
    end)

    Input.Row = Row
    ControlUtility.Register(Tab, Config, Input)

    return Input
end

ControlUtility.AddColor = function(Tab: { [string]: any }, Config: { [string]: any })
    local Row = ControlUtility.Row(Tab, Config.Name, Config.Desc)
    local Picker = { Value = Config.Default or NightZSettings.Accent, Open = false }
    local top = Row.Size.Y.Offset
    local h, s, v = Picker.Value:ToHSV()

    Row.ClipsDescendants = true

    local Swatch = InstanceUtility.Create("Frame", {
        Size = UDim2.fromOffset(44, 24),
        Position = UDim2.new(1, -66, 0, top / 2 - 12),
        BackgroundColor3 = Picker.Value,
    }, Row)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 8) }, Swatch)
    InstanceUtility.Create("UIStroke", { Color = Color3.new(1, 1, 1), Transparency = 0.7 }, Swatch)

    local Square = InstanceUtility.Create("Frame", {
        Size = UDim2.new(1, -84, 0, 120),
        Position = UDim2.fromOffset(22, top + 10),
        BackgroundColor3 = Color3.fromHSV(h, 1, 1),
    }, Row)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 10) }, Square)

    local Light = InstanceUtility.Create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(1, 1, 1) }, Square)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 10) }, Light)
    InstanceUtility.Create("UIGradient", { Transparency = NumberSequence.new(0, 1) }, Light)

    local Dark = InstanceUtility.Create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(0, 0, 0) }, Square)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 10) }, Dark)
    InstanceUtility.Create("UIGradient", { Transparency = NumberSequence.new(1, 0), Rotation = 90 }, Dark)

    local Dot = InstanceUtility.Create("Frame", {
        Size = UDim2.fromOffset(12, 12),
        AnchorPoint = Vector2.new(0.5, 0.5),
        BackgroundTransparency = 1,
        ZIndex = 2,
    }, Square)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Dot)
    InstanceUtility.Create("UIStroke", { Color = Color3.new(1, 1, 1), Thickness = 2 }, Dot)

    local Hue = InstanceUtility.Create("Frame", {
        Size = UDim2.fromOffset(18, 120),
        Position = UDim2.new(1, -40, 0, top + 10),
        BackgroundColor3 = Color3.new(1, 1, 1),
    }, Row)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 9) }, Hue)

    local Keys = {}

    for Index = 0, 6 do
        table.insert(Keys, ColorSequenceKeypoint.new(Index / 6, Color3.fromHSV(Index / 6, 1, 1)))
    end

    InstanceUtility.Create("UIGradient", { Color = ColorSequence.new(Keys), Rotation = 90 }, Hue)

    local Mark = InstanceUtility.Create("Frame", {
        Size = UDim2.new(1, 6, 0, 4),
        AnchorPoint = Vector2.new(0.5, 0.5),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BorderSizePixel = 0,
    }, Hue)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Mark)

    Picker.Refresh = function()
        Picker.Value = Color3.fromHSV(h, s, v)
        Swatch.BackgroundColor3 = Picker.Value
        Square.BackgroundColor3 = Color3.fromHSV(h, 1, 1)
        Dot.Position = UDim2.fromScale(s, 1 - v)
        Mark.Position = UDim2.fromScale(0.5, h)

        if Config.Callback then
            task.spawn(Config.Callback, Picker.Value)
        end
    end

    Picker.Set = function(Value: Color3)
        h, s, v = Value:ToHSV()
        Picker.Refresh()
    end

    ControlUtility.Drag(Square, function(x: number, y: number)
        s = x
        v = 1 - y
        Picker.Refresh()
    end)

    ControlUtility.Drag(Hue, function(x: number, y: number)
        h = y
        Picker.Refresh()
    end)

    Picker.Toggle = function(Open: boolean)
        Picker.Open = Open
        InstanceUtility.Tween(Row, 0.4, { Size = UDim2.new(1, 0, 0, Open and top + 144 or top) })
    end

    ControlUtility.Head(Row, top).MouseButton1Click:Connect(function()
        Picker.Toggle(not Picker.Open)
    end)

    Dot.Position = UDim2.fromScale(s, 1 - v)
    Mark.Position = UDim2.fromScale(0.5, h)

    Picker.Row = Row
    ControlUtility.Register(Tab, Config, Picker)

    return Picker
end

ControlUtility.AddLabel = function(Tab: { [string]: any }, Text: string)
    local Label = InstanceUtility.Text(Tab.Container, Text, 13, NightZSettings.Fonts.Medium, NightZSettings.Muted, UDim2.new())

    Label.AutomaticSize = Enum.AutomaticSize.Y
    Label.Size = UDim2.new(1, 0, 0, 0)
    Label.TextWrapped = true

    InstanceUtility.Create("UIPadding", { PaddingLeft = UDim.new(0, 22), PaddingRight = UDim.new(0, 22), PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8) }, Label)

    return Label
end

ControlUtility.AddKeybind = function(Tab: { [string]: any }, Config: { [string]: any })
    local Row = ControlUtility.Row(Tab, Config.Name, Config.Desc)
    local Keybind = { Value = Config.Default, Listening = false }

    local Pill = InstanceUtility.Create("TextLabel", {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -22, 0.5, 0),
        Size = UDim2.fromOffset(0, 28),
        AutomaticSize = Enum.AutomaticSize.X,
        BackgroundColor3 = Color3.new(1, 1, 1),
        BackgroundTransparency = 0.9,
        FontFace = NightZSettings.Fonts.Bold,
        Text = "",
        TextSize = 13,
        TextColor3 = NightZSettings.White,
    }, Row)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 8) }, Pill)
    InstanceUtility.Create("UIPadding", { PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12) }, Pill)

    Keybind.Set = function(Value: Enum.KeyCode?)
        Keybind.Value = Value
        Keybind.Listening = false
        Pill.Text = Value and Value.Name or "None"
    end

    Keybind.Press = function(Input: InputObject, Processed: boolean)
        if Input.UserInputType ~= Enum.UserInputType.Keyboard then return end

        if Keybind.Listening then
            Keybind.Set(Input.KeyCode ~= Enum.KeyCode.Escape and Input.KeyCode or nil)

            return
        end

        if Processed then return end
        if Input.KeyCode ~= Keybind.Value then return end
        if not Config.Callback then return end

        task.spawn(Config.Callback)
    end

    Row.MouseButton1Click:Connect(function()
        Keybind.Listening = true
        Pill.Text = "..."
    end)

    table.insert(Tab.Window.Connections, UserInputService.InputBegan:Connect(Keybind.Press))

    Keybind.Set(Config.Default)
    Keybind.Row = Row
    ControlUtility.Register(Tab, Config, Keybind)

    return Keybind
end

TabUtility.CreateContainer = function(Parent: Instance, Slot: number)
    local Container = InstanceUtility.Create("ScrollingFrame", {
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Position = UDim2.fromScale(Slot, 0),
        Size = UDim2.fromScale(1, 1),
        CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollBarThickness = 0,
        ScrollBarImageTransparency = 1,
    }, Parent)

    InstanceUtility.Create("UIListLayout", { Padding = UDim.new(0, 12), SortOrder = Enum.SortOrder.LayoutOrder }, Container)
    InstanceUtility.Create("UIPadding", { PaddingLeft = UDim.new(0, 2), PaddingRight = UDim.new(0, 2), PaddingTop = UDim.new(0, 2), PaddingBottom = UDim.new(0, 12) }, Container)

    return Container
end

TabUtility.Select = function(Tab: { [string]: any }, SubTab: { [string]: any })
    InstanceUtility.Slide(Tab.Slides, { Position = UDim2.fromScale(-SubTab.Slot, 0) })

    for _, Other in ipairs(Tab.SubTabs) do
        InstanceUtility.Slide(Other.Container, { Position = UDim2.new(Other.Slot, 0, 0, Other == SubTab and 0 or NightZSettings.SlideDrop) })
    end

    for _, Other in ipairs(Tab.SubTabs) do
        InstanceUtility.Tween(Other.Pill, 0.25, { BackgroundTransparency = Other == SubTab and 0 or 0.9, BackgroundColor3 = Other == SubTab and NightZSettings.Accent or Color3.new(1, 1, 1) })
    end
end

TabUtility.AddSubTab = function(Tab: { [string]: any }, Name: string)
    local Pill = InstanceUtility.Create("TextButton", {
        AutomaticSize = Enum.AutomaticSize.X,
        Size = UDim2.fromOffset(0, 40),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BackgroundTransparency = 0.9,
        AutoButtonColor = false,
        FontFace = NightZSettings.Fonts.Bold,
        Text = Name,
        TextSize = 15,
        TextColor3 = Color3.new(1, 1, 1),
    }, Tab.Pills)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Pill)
    InstanceUtility.Create("UIPadding", { PaddingLeft = UDim.new(0, 22), PaddingRight = UDim.new(0, 22) }, Pill)

    local SubTab = {
        Window = Tab.Window,
        Parent = Tab,
        Pill = Pill,
        Slot = #Tab.SubTabs,
        Container = TabUtility.CreateContainer(Tab.Slides, #Tab.SubTabs),
        AddSection = SectionUtility.AddSection,
        AddToggle = ControlUtility.AddToggle,
        AddButton = ControlUtility.AddButton,
        AddSlider = ControlUtility.AddSlider,
        AddDropdown = ControlUtility.AddDropdown,
        AddInput = ControlUtility.AddInput,
        AddColor = ControlUtility.AddColor,
        AddKeybind = ControlUtility.AddKeybind,
        AddLabel = ControlUtility.AddLabel,
    }

    table.insert(Tab.SubTabs, SubTab)
    Tab.HasSubTabs = true
    Tab.Container.Visible = false
    Tab.Clip.Visible = true

    Pill.MouseButton1Click:Connect(function()
        TabUtility.Select(Tab, SubTab)
    end)

    if #Tab.SubTabs == 1 then
        TabUtility.Select(Tab, SubTab)
    end

    return SubTab
end

TabUtility.AddCard = function(Window: { [string]: any }, Tab: { [string]: any }, Parent: Instance, Wide: boolean)
    local Card = CardUtility.Create(Parent, Wide and UDim2.fromOffset(284, 102) or UDim2.fromOffset(211, 96), UDim2.new())
    local Fonts = NightZSettings.Fonts

    Card.LayoutOrder = Tab.Index

    if Wide then
        CardUtility.Tile(Card, Tab.Icon, UDim2.fromOffset(18, 26))
        InstanceUtility.Text(Card, Tab.Name, 19, Fonts.Bold, NightZSettings.White, UDim2.fromOffset(84, 27))
        InstanceUtility.Text(Card, Tab.Desc, 13, Fonts.Medium, Color3.fromRGB(160, 160, 168), UDim2.fromOffset(84, 56))
        InstanceUtility.Text(Card, string.format("%02d", Tab.Index), 10, Fonts.Bold, Color3.fromRGB(120, 120, 128), UDim2.new(1, -36, 0, 14))
    else
        InstanceUtility.Text(Card, Tab.Name, 23, Fonts.Heavy, NightZSettings.White, UDim2.fromOffset(20, 15))

        local Desc = InstanceUtility.Text(Card, Tab.Desc, 13, Fonts.Medium, Color3.fromRGB(175, 165, 168), UDim2.fromOffset(21, 46))
        Desc.AutomaticSize = Enum.AutomaticSize.None
        Desc.Size = UDim2.fromOffset(112, 40)
        Desc.TextWrapped = true
        Desc.TextYAlignment = Enum.TextYAlignment.Top

        InstanceUtility.Icon(Card, Tab.Icon, 36, UDim2.new(1, -56, 0.5, -18), NightZSettings.Accent)
    end

    Card.MouseButton1Click:Connect(function()
        PageUtility.Show(Window, Tab.PageName)
    end)

    Card.MouseEnter:Connect(function()
        if not Wide then return end
        if Window.Current ~= "Page" then return end

        Window.Hover = Tab.Index
        CameraUtility.Go(Window, { PageUtility.GetPose(Window, "Page") })
    end)

    return Card
end

WindowUtility.AddTab = function(Window: { [string]: any }, Config: { [string]: any })
    local Fonts = NightZSettings.Fonts
    local Index = #Window.Tabs + 1
    local PageName = "Tab" .. Index
    local Page = PageUtility.Create(Window, PageName)

    local Tab = {
        Window = Window,
        Name = string.upper(Config.Name),
        Desc = Config.Desc or "",
        Icon = Config.Icon or "settings",
        Index = Index,
        PageName = PageName,
        Page = Page,
        SubTabs = {},
        HasSubTabs = false,
        AddSubTab = TabUtility.AddSubTab,
        AddSection = SectionUtility.AddSection,
        AddToggle = ControlUtility.AddToggle,
        AddButton = ControlUtility.AddButton,
        AddSlider = ControlUtility.AddSlider,
        AddDropdown = ControlUtility.AddDropdown,
        AddInput = ControlUtility.AddInput,
        AddColor = ControlUtility.AddColor,
        AddKeybind = ControlUtility.AddKeybind,
        AddLabel = ControlUtility.AddLabel,
    }

    local Back = InstanceUtility.Create("TextButton", {
        Size = UDim2.fromOffset(44, 44),
        Position = UDim2.fromOffset(42, 132),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BackgroundTransparency = 0.9,
        AutoButtonColor = false,
        Text = "",
    }, Page)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Back)
    InstanceUtility.Icon(Back, "arrow-left", 22, UDim2.fromOffset(11, 11), NightZSettings.White)
    InstanceUtility.Text(Page, "P A G E   /   " .. Tab.Name, 11, Fonts.Bold, NightZSettings.Accent, UDim2.fromOffset(102, 132))
    InstanceUtility.Text(Page, Tab.Name, 32, Fonts.Heavy, NightZSettings.White, UDim2.fromOffset(100, 146))

    Tab.Pills = InstanceUtility.Create("Frame", {
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(42, 204),
        Size = UDim2.fromOffset(880, 40),
    }, Page)

    InstanceUtility.Create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder }, Tab.Pills)

    Tab.Container = TabUtility.CreateContainer(Page, 0)
    Tab.Container.Position = UDim2.fromOffset(40, 204)
    Tab.Container.Size = UDim2.fromOffset(880, 430)

    Tab.Clip = InstanceUtility.Create("Frame", {
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(40, 262),
        Size = UDim2.fromOffset(880, 372),
        ClipsDescendants = true,
        Visible = false,
    }, Page)

    Tab.Slides = InstanceUtility.Create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) }, Tab.Clip)
    Page.Visible = false

    Back.MouseButton1Click:Connect(function()
        PageUtility.Show(Window, "Page")
    end)

    table.insert(Window.Tabs, Tab)
    Window.TabByPage[PageName] = Tab

    TabUtility.AddCard(Window, Tab, Window.Quick, false)
    TabUtility.AddCard(Window, Tab, Window.Grid, true)

    return Tab
end

WindowUtility.Dialog = function(Window: { [string]: any }, Config: { [string]: any })
    local Fonts = NightZSettings.Fonts
    local Dialog = {}

    local Shade = InstanceUtility.Create("TextButton", {
        Size = UDim2.fromScale(1, 1),
        BackgroundColor3 = Color3.new(0, 0, 0),
        BackgroundTransparency = 1,
        AutoButtonColor = false,
        Text = "",
        ZIndex = 40,
    }, Window.Main)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 56) }, Shade)

    local Card = InstanceUtility.Create("Frame", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 1.5),
        Size = UDim2.fromOffset(460, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundColor3 = NightZSettings.Surface,
    }, Shade)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 26) }, Card)
    InstanceUtility.Create("UIListLayout", { Padding = UDim.new(0, 12), SortOrder = Enum.SortOrder.LayoutOrder }, Card)
    InstanceUtility.Create("UIPadding", { PaddingLeft = UDim.new(0, 28), PaddingRight = UDim.new(0, 28), PaddingTop = UDim.new(0, 26), PaddingBottom = UDim.new(0, 24) }, Card)

    local Stroke = InstanceUtility.Create("UIStroke", { Color = Color3.new(1, 1, 1), Thickness = 1.5 }, Card)

    InstanceUtility.Create("UIGradient", {
        Color = ColorSequence.new(Color3.fromRGB(255, 52, 46)),
        Rotation = 35,
        Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0.15),
            NumberSequenceKeypoint.new(0.8, 1),
            NumberSequenceKeypoint.new(1, 1),
        }),
    }, Stroke)

    local title = Config.Title or "KAITUN RUBY"
    InstanceUtility.Text(Card, if string.find(title, "[\128-\255]") then title else string.upper(title), 22, Fonts.Heavy, NightZSettings.White, UDim2.new())

    local Content = InstanceUtility.Text(Card, Config.Content or "", 15, Fonts.Medium, NightZSettings.Muted, UDim2.new())
    Content.AutomaticSize = Enum.AutomaticSize.Y
    Content.Size = UDim2.new(1, 0, 0, 0)
    Content.TextWrapped = true
    Content.LayoutOrder = 1

    local Buttons = InstanceUtility.Create("Frame", {
        Size = UDim2.new(1, 0, 0, 54),
        BackgroundTransparency = 1,
        LayoutOrder = 2,
    }, Card)

    InstanceUtility.Create("UIListLayout", {
        FillDirection = Enum.FillDirection.Horizontal,
        HorizontalAlignment = Enum.HorizontalAlignment.Right,
        VerticalAlignment = Enum.VerticalAlignment.Bottom,
        Padding = UDim.new(0, 10),
        SortOrder = Enum.SortOrder.LayoutOrder,
    }, Buttons)

    Dialog.Close = function()
        InstanceUtility.Slide(Card, { Position = UDim2.fromScale(0.5, 1.5) })
        InstanceUtility.Tween(Shade, 0.5, { BackgroundTransparency = 1 })
        task.delay(0.6, Shade.Destroy, Shade)
    end

    for Order, Info in ipairs(Config.Buttons or { { Name = "OK", Primary = true } }) do
        local Button = InstanceUtility.Create("TextButton", {
            AutomaticSize = Enum.AutomaticSize.X,
            Size = UDim2.fromOffset(0, 42),
            BackgroundColor3 = Info.Primary and NightZSettings.Accent or Color3.new(1, 1, 1),
            BackgroundTransparency = Info.Primary and 0 or 0.9,
            AutoButtonColor = false,
            FontFace = Fonts.Bold,
            Text = Info.Name,
            TextSize = 15,
            TextColor3 = NightZSettings.White,
            LayoutOrder = Order,
        }, Buttons)

        InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Button)
        InstanceUtility.Create("UIPadding", { PaddingLeft = UDim.new(0, 24), PaddingRight = UDim.new(0, 24) }, Button)

        Button.MouseButton1Click:Connect(function()
            Dialog.Close()

            if Info.Callback then
                task.spawn(Info.Callback)
            end
        end)
    end

    InstanceUtility.Tween(Shade, 0.5, { BackgroundTransparency = 0.3 })
    InstanceUtility.Slide(Card, { Position = UDim2.fromScale(0.5, 0.5) })

    return Dialog
end

WindowUtility.Notify = function(Window: { [string]: any }, Config: { [string]: any })
    local Slot = InstanceUtility.Create("Frame", {
        Size = UDim2.new(1, 0, 0, 82),
        BackgroundTransparency = 1,
    }, Window.Toasts)

    local Card = InstanceUtility.Create("Frame", {
        Size = UDim2.fromScale(1, 1),
        Position = UDim2.fromScale(1.3, 0),
        BackgroundColor3 = NightZSettings.Surface,
    }, Slot)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 20) }, Card)

    local Stroke = InstanceUtility.Create("UIStroke", { Color = Color3.new(1, 1, 1), Thickness = 1.5 }, Card)

    InstanceUtility.Create("UIGradient", {
        Color = ColorSequence.new(Color3.fromRGB(255, 52, 46)),
        Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0.15),
            NumberSequenceKeypoint.new(0.8, 1),
            NumberSequenceKeypoint.new(1, 1),
        }),
    }, Stroke)

    InstanceUtility.Text(Card, string.upper(Config.Title or "KAITUN RUBY"), 16, NightZSettings.Fonts.Heavy, NightZSettings.White, UDim2.fromOffset(20, 16))

    local Content = InstanceUtility.Text(Card, Config.Content or "", 13, NightZSettings.Fonts.Medium, NightZSettings.Muted, UDim2.fromOffset(20, 40))
    Content.AutomaticSize = Enum.AutomaticSize.None
    Content.Size = UDim2.new(1, -40, 0, 32)
    Content.TextWrapped = true
    Content.TextYAlignment = Enum.TextYAlignment.Top
    Content.TextTruncate = Enum.TextTruncate.AtEnd

    InstanceUtility.Slide(Card, { Position = UDim2.new() })

    task.delay(Config.Time or 4, function()
        InstanceUtility.Slide(Card, { Position = UDim2.fromScale(1.3, 0) })
        task.delay(0.8, Slot.Destroy, Slot)
    end)
end

ConfigUtility.Pack = function(Control: { [string]: any })
    local Value = Control.Value

    if typeof(Value) == "Color3" then return { Color = Value:ToHex() } end
    if typeof(Value) == "EnumItem" then return { Key = Value.Name } end

    return Value
end

ConfigUtility.Unpack = function(Value: any)
    if type(Value) ~= "table" then return Value end
    if Value.Color then return Color3.fromHex(Value.Color) end
    if Value.Key then return Enum.KeyCode[Value.Key] end

    return Value
end

ConfigUtility.Save = function(Window: { [string]: any }, Name: string)
    if not writefile then return end

    local out = {}

    for Flag, Control in pairs(Window.Flags) do
        if not Control.NoSave then
            out[Flag] = ConfigUtility.Pack(Control)
        end
    end

    if not isfolder(NightZSettings.Folder) then
        makefolder(NightZSettings.Folder)
    end

    writefile(NightZSettings.Folder .. "/" .. Name .. ".json", HttpService:JSONEncode(out))

    return true
end

ConfigUtility.Load = function(Window: { [string]: any }, Name: string)
    if not readfile then return end
    if not isfile(NightZSettings.Folder .. "/" .. Name .. ".json") then return end

    local ok, data = pcall(HttpService.JSONDecode, HttpService, readfile(NightZSettings.Folder .. "/" .. Name .. ".json"))
    if not ok then return end

    for Flag, Value in pairs(data) do
        if Window.Flags[Flag] and not Window.Flags[Flag].NoSave then
            Window.Flags[Flag].Set(ConfigUtility.Unpack(Value))
        end
    end

    return true
end

WindowUtility.SetOpen = function(Window: { [string]: any }, Open: boolean)
    Window.Open = Open
    Window.Home = if Open then Window.Home or Window.Main.Position else Window.Main.Position
    Window.Main.Visible = true

    local Tween = TweenService:Create(Window.Main, TweenInfo.new(0.45, Enum.EasingStyle.Back, Open and Enum.EasingDirection.Out or Enum.EasingDirection.In), {
        Position = Open and Window.Home or Window.Home + UDim2.fromScale(0, 1.2),
    })

    Window.Sliding = true

    Tween.Completed:Connect(function()
        Window.Sliding = false
        if Window.Open then return end

        Window.Main.Visible = false
    end)

    Tween:Play()
    InstanceUtility.Tween(Window.ToggleStroke, 0.3, { Transparency = Open and 0.2 or 0.6 })
end

WindowUtility.BuildToggle = function(Window: { [string]: any })
    local Button = InstanceUtility.Create("ImageButton", {
        Name = "Toggle",
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0, 70, 0, 110),
        Size = UDim2.fromOffset(46, 46),
        BackgroundColor3 = NightZSettings.Black,
        AutoButtonColor = false,
        Image = "",
        ZIndex = 10,
    }, Window.Gui)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Button)

    Window.ToggleStroke = InstanceUtility.Create("UIStroke", {
        Color = NightZSettings.Accent,
        Thickness = 2,
        Transparency = 0.2,
    }, Button)

    InstanceUtility.Create("TextLabel", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromScale(0.9, 0.9),
        BackgroundTransparency = 1,
        Text = "KB",
        TextColor3 = NightZSettings.Accent,
        Font = Enum.Font.Michroma,
        TextScaled = true,
        ZIndex = 10,
    }, Button)
    InstanceUtility.Create("ImageLabel", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromScale(0.72, 0.72),
        BackgroundTransparency = 1,
        Image = NightZSettings.Logo,
        ZIndex = 11,
    }, Button)

    local Scale = InstanceUtility.Create("UIScale", { Scale = 1 }, Button)
    local origin
    local start
    local moved = false

    Button.InputBegan:Connect(function(Input: InputObject)
        if Input.UserInputType ~= Enum.UserInputType.MouseButton1 and Input.UserInputType ~= Enum.UserInputType.Touch then return end

        origin = Input.Position
        start = Button.Position
        moved = false
        InstanceUtility.Tween(Scale, 0.15, { Scale = 0.9 })
    end)

    table.insert(Window.Connections, UserInputService.InputChanged:Connect(function(Input: InputObject)
        if not origin then return end
        if Input.UserInputType ~= Enum.UserInputType.MouseMovement and Input.UserInputType ~= Enum.UserInputType.Touch then return end

        local d = Input.Position - origin

        if d.Magnitude > 6 then
            moved = true
        end

        if not moved then return end

        Button.Position = UDim2.new(start.X.Scale, start.X.Offset + d.X, start.Y.Scale, start.Y.Offset + d.Y)
    end))

    table.insert(Window.Connections, UserInputService.InputEnded:Connect(function(Input: InputObject)
        if not origin then return end
        if Input.UserInputType ~= Enum.UserInputType.MouseButton1 and Input.UserInputType ~= Enum.UserInputType.Touch then return end

        origin = nil
        InstanceUtility.Tween(Scale, 0.2, { Scale = 1 })

        if moved then return end

        WindowUtility.SetOpen(Window, not Window.Open)
    end))

    Window.ToggleButton = Button
end

WindowUtility.Fit = function(Window: { [string]: any })
    local Viewport = workspace.CurrentCamera.ViewportSize
    local Size = NightZSettings.Size

    Window.Scale.Scale = math.min(NightZSettings.Scale, (Viewport.X - 24) / Size.X, (Viewport.Y - 24) / Size.Y)
end

WindowUtility.MovePill = function(Window: { [string]: any }, Name: string)
    local Button = Window.NavButtons[Name]
    local s = Window.Scale.Scale

    InstanceUtility.Tween(Window.NavPill, 0.55, {
        Position = UDim2.fromOffset((Button.AbsolutePosition.X - Window.NavList.AbsolutePosition.X) / s, 0),
        Size = UDim2.fromOffset(Button.AbsoluteSize.X / s, 40),
    })
end

WindowUtility.BuildTop = function(Window: { [string]: any }, Config: { [string]: any })
    local Fonts = NightZSettings.Fonts

    local Top = InstanceUtility.Create("Frame", {
        Name = "Top",
        Size = UDim2.new(1, 0, 0, 104),
        BackgroundTransparency = 1,
        ZIndex = 6,
    }, Window.Main)

    InstanceUtility.Create("TextLabel", {
        BackgroundTransparency = 1,
        Size = UDim2.fromOffset(64, 64),
        Position = UDim2.fromOffset(30, 26),
        Text = "KB",
        TextColor3 = NightZSettings.Accent,
        Font = Enum.Font.Bangers,
        TextScaled = true,
    }, Top)
    InstanceUtility.Create("ImageLabel", {
        BackgroundTransparency = 1,
        Size = UDim2.fromOffset(64, 64),
        Position = UDim2.fromOffset(30, 26),
        Image = NightZSettings.Logo,
    }, Top)

    InstanceUtility.Text(Top, Config.Title or "KAITUN RUBY", 25, Fonts.Heavy, NightZSettings.White, UDim2.fromOffset(104, 32))
    InstanceUtility.Text(Top, Config.SubTitle or "K A I T U N", 12, Fonts.Bold, NightZSettings.Accent, UDim2.fromOffset(106, 64))

    local Nav = InstanceUtility.Create("Frame", {
        BackgroundColor3 = Color3.new(1, 1, 1),
        BackgroundTransparency = 0.93,
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -40, 0, 30),
        Size = UDim2.fromOffset(0, 52),
        AutomaticSize = Enum.AutomaticSize.X,
    }, Top)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Nav)
    InstanceUtility.Create("UIStroke", { Color = Color3.new(1, 1, 1), Transparency = 0.88 }, Nav)
    InstanceUtility.Create("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6), PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6) }, Nav)

    Window.NavPill = InstanceUtility.Create("Frame", {
        Size = UDim2.fromOffset(0, 40),
        BackgroundColor3 = NightZSettings.Accent,
    }, Nav)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Window.NavPill)

    Window.NavList = InstanceUtility.Create("Frame", {
        BackgroundTransparency = 1,
        Size = UDim2.fromOffset(0, 40),
        AutomaticSize = Enum.AutomaticSize.X,
        ZIndex = 2,
    }, Nav)

    InstanceUtility.Create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, SortOrder = Enum.SortOrder.LayoutOrder }, Window.NavList)

    for Order, Name in ipairs({ "Home", "Page" }) do
        local Button = InstanceUtility.Create("TextButton", {
            AutomaticSize = Enum.AutomaticSize.X,
            Size = UDim2.fromOffset(0, 40),
            BackgroundTransparency = 1,
            AutoButtonColor = false,
            FontFace = Fonts.Bold,
            Text = Name,
            TextSize = 18,
            TextColor3 = Name == "Home" and Color3.new(1, 1, 1) or NightZSettings.Muted,
            LayoutOrder = Order,
        }, Window.NavList)

        InstanceUtility.Create("UIPadding", { PaddingLeft = UDim.new(0, 22), PaddingRight = UDim.new(0, 22) }, Button)

        Button.MouseButton1Click:Connect(function()
            PageUtility.Show(Window, Name)
        end)

        Window.NavButtons[Name] = Button
    end

    task.delay(0.2, WindowUtility.MovePill, Window, "Home")

    local origin
    local start

    Top.InputBegan:Connect(function(Input: InputObject)
        if Input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end

        origin = Input.Position
        start = Window.Main.Position
    end)

    Window.DragEnd = UserInputService.InputEnded:Connect(function(Input: InputObject)
        if Input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end

        origin = nil
    end)

    Window.DragMove = UserInputService.InputChanged:Connect(function(Input: InputObject)
        if not origin then return end
        if Input.UserInputType ~= Enum.UserInputType.MouseMovement then return end

        local d = Input.Position - origin
        Window.Main.Position = UDim2.new(start.X.Scale, start.X.Offset + d.X, start.Y.Scale, start.Y.Offset + d.Y)
    end)
end

WindowUtility.BuildStage = function(Window: { [string]: any })
    local Main = Window.Main

    Window.GlowImage = InstanceUtility.Create("ImageLabel", {
        BackgroundTransparency = 1,
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromOffset(480, 380),
        Size = UDim2.fromOffset(1100, 620),
        Image = NightZSettings.Glow,
        ImageColor3 = Color3.fromRGB(200, 16, 18),
        ImageTransparency = 0.35,
        ZIndex = 1,
    }, Main)

    Window.Ghost = InstanceUtility.Create("TextLabel", {
        BackgroundTransparency = 1,
        Size = UDim2.fromOffset(300, 96),
        Position = UDim2.fromOffset(0, NightZSettings.GhostY),
        FontFace = NightZSettings.Fonts.Heavy,
        Text = "KAITUNRUBY",
        TextSize = 96,
        TextColor3 = Color3.fromRGB(255, 52, 46),
        TextTransparency = 0.74,
        ZIndex = 2,
    }, Main)

    InstanceUtility.Create("UIScale", { Scale = 3.2 }, Window.Ghost)

    Window.Viewport = InstanceUtility.Create("ViewportFrame", {
        BackgroundTransparency = 1,
        Size = UDim2.fromScale(1, 1),
        Ambient = Color3.new(1, 1, 1),
        LightColor = Color3.new(0, 0, 0),
        LightDirection = Vector3.new(0, -1, 0),
        ZIndex = 3,
    }, Main)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 56) }, Window.Viewport)

    Window.Camera = InstanceUtility.Create("Camera", { FieldOfView = 17 }, Window.Viewport)
    Window.Viewport.CurrentCamera = Window.Camera

    Window.Dim = InstanceUtility.Create("Frame", {
        Size = UDim2.fromScale(1, 1),
        BackgroundColor3 = Color3.fromRGB(4, 4, 5),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 4,
    }, Main)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 56) }, Window.Dim)
end

LanguageUtility.Translate = function(Window: { [string]: any }, Item: Instance)
    if not Item:IsA("TextLabel") and not Item:IsA("TextButton") then return end

    local english = Item:GetAttribute("En")
    if not english then
        english = Item.Text
        if not (Window.Dictionary or {})[english] then return end

        Item:SetAttribute("En", english)
    end

    local vietnamese = (Window.Dictionary or {})[english]
    Item.Text = if Window.Language == "Tiáº¿ng Viá»‡t" and vietnamese then vietnamese else english
end

LanguageUtility.Say = function(Text: string)
    local Window = LanguageUtility.Window
    if not Window or Window.Language ~= "Tiáº¿ng Viá»‡t" then return Text end

    local parts = {}

    for part in string.gmatch(Text, "[^,]+") do
        part = string.gsub(part, "^%s+", "")
        table.insert(parts, (Window.Dictionary or {})[part] or part)
    end

    return table.concat(parts, ", ")
end

LanguageUtility.Apply = function(Window: { [string]: any })
    for _, Item in Window.Gui:GetDescendants() do
        LanguageUtility.Translate(Window, Item)
    end

    for Dropdown in LanguageUtility.Dropdowns do
        pcall(Dropdown.Refresh)
    end
end

DeviceUtility.Read = function()
    local ok, kind = pcall(function()
        return HttpService:JSONDecode(readfile(NightZSettings.DevicePath)).Device
    end)

    return if ok and (kind == "Strong" or kind == "Weak") then kind else nil
end

DeviceUtility.Apply = function(Window: { [string]: any }, Kind: string)
    pcall(function()
        if not isfolder("NightZ") then
            makefolder("NightZ")
        end

        writefile(NightZSettings.DevicePath, HttpService:JSONEncode({ Device = Kind }))
    end)

    DeviceUtility.Blur(Window, false)
    Window.Lite = Kind == "Weak"
    Window.Banner.Visible = Window.Lite
    Window.Settled = nil
    Window.Queue = {}

    IntroUtility.Prepare(Window)
    task.spawn(IntroUtility.Play, Window)
end

DeviceUtility.Blur = function(Window: { [string]: any }, On: boolean)
    if On and not Window.SetupBlur then
        Window.SetupBlur = Instance.new("BlurEffect")
        Window.SetupBlur.Size = 0
        Window.SetupBlur.Parent = game:GetService("Lighting")
        TweenService:Create(Window.SetupBlur, TweenInfo.new(0.5), { Size = 14 }):Play()
    elseif not On and Window.SetupBlur then
        local Blur = Window.SetupBlur
        Window.SetupBlur = nil
        TweenService:Create(Blur, TweenInfo.new(0.6), { Size = 0 }):Play()
        task.delay(0.7, Blur.Destroy, Blur)
    end
end

DeviceUtility.Ask = function(Window: { [string]: any }, Config: { [string]: any }, Device: string?)
    if (not Config.Language and Config.OnLanguage) or not Device then
        DeviceUtility.Blur(Window, true)
    end

    if not Config.Language and Config.OnLanguage then
        WindowUtility.Dialog(Window, {
            Title = "LANGUAGE / NGÃ”N NGá»®",
            Content = "Pick the hub language.\nChá»n ngÃ´n ngá»¯ cho hub.",
            Buttons = {
                { Name = "English", Callback = function()
                    Config.Language = "English"
                    pcall(Config.OnLanguage, "English")
                    DeviceUtility.Ask(Window, Config, Device)
                end },
                { Name = "Tiáº¿ng Viá»‡t", Primary = true, Callback = function()
                    Config.Language = "Tiáº¿ng Viá»‡t"
                    pcall(Config.OnLanguage, "Tiáº¿ng Viá»‡t")
                    DeviceUtility.Ask(Window, Config, Device)
                end },
            },
        })

        return
    end

    if Device then
        DeviceUtility.Blur(Window, false)
        task.spawn(IntroUtility.Play, Window)

        return
    end

    local isVietnamese = Config.Language == "Tiáº¿ng Viá»‡t"

    WindowUtility.Dialog(Window, {
        Title = if isVietnamese then "THIáº¾T Bá»Š Cá»¦A Báº N" else "YOUR DEVICE",
        Content = if isVietnamese
            then "MÃ¡y máº¡nh: cÃ³ siÃªu xe 3D lÃ m ná»n giao diá»‡n, ráº¥t Ä‘áº¹p nhÆ°ng náº·ng.\nMÃ¡y yáº¿u / Ä‘iá»‡n thoáº¡i: bá» xe, thay báº±ng banner nháº¹.\nÄá»•i láº¡i Ä‘Æ°á»£c trong Settings."
            else "Strong PC: a 3D supercar sits behind the interface, looks great but heavy.\nWeak PC / phone: no car, a light banner instead.\nYou can change this later in Settings.",
        Buttons = {
            { Name = if isVietnamese then "MÃ¡y Yáº¿u" else "Weak", Callback = function()
                DeviceUtility.Apply(Window, "Weak")
            end },
            { Name = if isVietnamese then "MÃ¡y Máº¡nh" else "Strong", Primary = true, Callback = function()
                DeviceUtility.Apply(Window, "Strong")
            end },
        },
    })
end

IntroUtility.Prepare = function(Window: { [string]: any })
    Window.Pose = CameraUtility.Copy(NightZSettings.Poses.Intro)
    Window.Goal = NightZSettings.Poses.Intro
    Window.Viewport.Ambient = Color3.new(0, 0, 0)
    Window.Viewport.ImageTransparency = 1
    Window.Main.BackgroundColor3 = Color3.new(0, 0, 0)
    Window.Layout.Position = UDim2.fromScale(0, 1)
    Window.Main.Top.Position = UDim2.fromOffset(0, -120)
    Window.Ghost.TextTransparency = 1
    Window.GlowImage.ImageTransparency = 1
    Window.Topo.ImageTransparency = 1
end

IntroUtility.AddCover = function(Window: { [string]: any }, Sign: number)
    local side = if Sign > 0 then 1 else 0

    local Cover = InstanceUtility.Create("Frame", {
        AnchorPoint = Vector2.new(side, 0),
        BackgroundColor3 = Color3.new(0, 0, 0),
        BorderSizePixel = 0,
        Position = UDim2.fromScale(side, 0),
        Size = UDim2.fromScale(0.5, 1),
        ZIndex = 4,
    }, Window.Main)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 56) }, Cover)

    TweenService:Create(Cover, TweenInfo.new(NightZSettings.IntroWipe, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
        Size = UDim2.fromScale(0.17, 1),
    }):Play()

    task.delay(NightZSettings.IntroWipe, function()
        TweenService:Create(Cover, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
            Size = UDim2.fromScale(0, 1),
        }):Play()
    end)

    return Cover
end

IntroUtility.Finish = function(Window: { [string]: any })
    InstanceUtility.Slide(Window.Layout, { Position = UDim2.fromScale(-PageUtility.GetSlot(Window.Current), 0) })
    InstanceUtility.Slide(Window.Main.Top, { Position = UDim2.new() })
    InstanceUtility.Tween(Window.Main, 1.2, { BackgroundColor3 = NightZSettings.Black })
    InstanceUtility.Tween(Window.Ghost, 1.2, { TextTransparency = 0.74 })
    InstanceUtility.Tween(Window.GlowImage, 1.2, { ImageTransparency = 0.35 })
    InstanceUtility.Tween(Window.Topo, 1.2, { ImageTransparency = 0.8 })
end

IntroUtility.Play = function(Window: { [string]: any })
    if not Window.Lite and not Window.Car then
        CarUtility.Load(Window)
    end

    if not Window.Car or Window.Lite then
        IntroUtility.Finish(Window)

        return
    end

    local Covers = { IntroUtility.AddCover(Window, 1), IntroUtility.AddCover(Window, -1) }

    Window.Viewport.ImageTransparency = 0
    task.wait(NightZSettings.IntroWipe + NightZSettings.IntroHold)

    for _, Cover in ipairs(Covers) do
        Cover:Destroy()
    end

    CameraUtility.Go(Window, { NightZSettings.Poses.IntroNear })
    InstanceUtility.Tween(Window.Viewport, NightZSettings.IntroReveal, { Ambient = Color3.new(1, 1, 1) })
    task.wait(NightZSettings.IntroReveal * 0.7)

    CameraUtility.Go(Window, { NightZSettings.Poses.Home })
    task.wait(0.55)

    IntroUtility.Finish(Window)
end

NightZ.CreateWindow = function(Config: { [string]: any })
    local Window = {
        Pages = {},
        Tabs = {},
        TabByPage = {},
        NavButtons = {},
        Flags = {},
        Index = {},
        Connections = {},
        Current = "Home",
        Open = true,
        Hover = 1,
        Queue = {},
        Speed = 1.5,
        Pose = CameraUtility.Copy(NightZSettings.Poses.Home),
        Goal = NightZSettings.Poses.Home,
        AddTab = WindowUtility.AddTab,
    }

    LanguageUtility.Window = Window

    Window.Gui = InstanceUtility.Create("ScreenGui", {
        Name = game:GetService("HttpService"):GenerateGUID(false):gsub("-", ""):sub(1, 12),
        ResetOnSpawn = false,
        IgnoreGuiInset = true,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
        DisplayOrder = 9999,
    }, InstanceUtility.GetHost(Config.NoGethui))

    Window.Toasts = InstanceUtility.Create("Frame", {
        AnchorPoint = Vector2.new(1, 1),
        Position = UDim2.new(1, -24, 1, -24),
        Size = UDim2.fromOffset(340, 600),
        BackgroundTransparency = 1,
        ZIndex = 5,
    }, Window.Gui)

    InstanceUtility.Create("UIListLayout", { Padding = UDim.new(0, 10), VerticalAlignment = Enum.VerticalAlignment.Bottom, SortOrder = Enum.SortOrder.LayoutOrder }, Window.Toasts)

    Window.Main = InstanceUtility.Create("Frame", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(NightZSettings.Size.X, NightZSettings.Size.Y),
        BackgroundColor3 = NightZSettings.Black,
        ClipsDescendants = true,
    }, Window.Gui)

    InstanceUtility.Create("UICorner", { CornerRadius = UDim.new(0, 56) }, Window.Main)
    InstanceUtility.Create("UIStroke", { Color = Color3.fromRGB(255, 70, 70), Transparency = 0.72, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, Window.Main)

    Window.Scale = InstanceUtility.Create("UIScale", { Scale = NightZSettings.Scale }, Window.Main)
    WindowUtility.Fit(Window)
    table.insert(Window.Connections, workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
        WindowUtility.Fit(Window)
    end))

    Window.Topo = InstanceUtility.Create("ImageLabel", {
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        Image = NightZSettings.Topo,
        ImageColor3 = Color3.fromRGB(255, 120, 120),
        ImageTransparency = 1,
        ScaleType = Enum.ScaleType.Crop,
    }, Window.Main)

    WindowUtility.BuildStage(Window)
    Window.Layout = InstanceUtility.Create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ZIndex = 5 }, Window.Main)

    PageUtility.BuildHome(Window)
    PageUtility.BuildPage(Window)
    WindowUtility.BuildTop(Window, Config)

    local device = DeviceUtility.Read()
    Window.Lite = device == "Weak"
    Window.Banner.Visible = Window.Lite

    IntroUtility.Prepare(Window)

    task.defer(DeviceUtility.Ask, Window, Config, device)

    Window.Step = RunService.Heartbeat:Connect(function(dt: number)
        CameraUtility.Step(Window, dt)
    end)

    Window.SetDevice = function(Kind: string)
        DeviceUtility.Apply(Window, Kind)
    end

    Window.Restart = function()
        Config.Language = nil
        pcall(delfile, NightZSettings.DevicePath)
        IntroUtility.Prepare(Window)
        DeviceUtility.Ask(Window, Config, nil)
    end

    Window.SetLanguage = function(Language: string)
        Window.Language = Language
        LanguageUtility.Apply(Window)
    end

    Window.LanguageHook = Window.Gui.DescendantAdded:Connect(function(Item: Instance)
        if Window.Language ~= "Tiáº¿ng Viá»‡t" then return end

        task.defer(LanguageUtility.Translate, Window, Item)
    end)

    Window.Key = UserInputService.InputBegan:Connect(function(Input: InputObject, Processed: boolean)
        if Processed then return end
        if Input.KeyCode ~= NightZSettings.ToggleKey then return end

        WindowUtility.SetOpen(Window, not Window.Open)
    end)

    WindowUtility.BuildToggle(Window)

    Window.SetOpen = function(Open: boolean)
        WindowUtility.SetOpen(Window, Open)
    end

    Window.Show = function(Name: string)
        PageUtility.Show(Window, Name)
    end

    Window.Notify = function(Info: { [string]: any })
        WindowUtility.Notify(Window, Info)
    end

    Window.Save = function(Name: string)
        return ConfigUtility.Save(Window, Name)
    end

    Window.Load = function(Name: string)
        return ConfigUtility.Load(Window, Name)
    end

    Window.Dialog = function(Info: { [string]: any })
        return WindowUtility.Dialog(Window, Info)
    end

    Window.Destroy = function()
        if Window.SetupBlur then
            Window.SetupBlur:Destroy()
        end

        Window.LanguageHook:Disconnect()
        Window.Step:Disconnect()
        Window.Key:Disconnect()
        Window.DragEnd:Disconnect()
        Window.DragMove:Disconnect()

        for _, Connection in ipairs(Window.Connections) do
            Connection:Disconnect()
        end

        Window.Gui:Destroy()
    end

    return Window
end

return NightZ
end)()

-- notify estilo Night Hub (Title + Content), toast no topo que some sozinho
local notifyGui = new("ScreenGui", { Name = "MM2Notify", ResetOnSpawn = false, DisplayOrder = 80, IgnoreGuiInset = true }, CoreGui)
local notifyFrame = new("Frame", {
	Size = UDim2.new(0, 220, 0, 40), Position = UDim2.new(0.5, -110, 0, -50),
	BackgroundColor3 = THEME.bg, BorderSizePixel = 0,
}, notifyGui)
corner(notifyFrame, 10)
new("UIStroke", { Color = THEME.accent, Thickness = 1 }, notifyFrame)
local notifyTitle = new("TextLabel", {
	Size = UDim2.new(1, -16, 0, 16), Position = UDim2.new(0, 8, 0, 5), BackgroundTransparency = 1,
	Font = Enum.Font.GothamBlack, TextSize = 11, TextColor3 = THEME.text, TextXAlignment = Enum.TextXAlignment.Left, Text = "",
}, notifyFrame)
local notifyBody = new("TextLabel", {
	Size = UDim2.new(1, -16, 0, 14), Position = UDim2.new(0, 8, 0, 21), BackgroundTransparency = 1,
	Font = Enum.Font.Gotham, TextSize = 9, TextColor3 = THEME.sub, TextXAlignment = Enum.TextXAlignment.Left, Text = "",
}, notifyFrame)
local notifyToken = 0
local function notifyOld(title, content, secs)
	notifyToken += 1
	local my = notifyToken
	notifyTitle.Text, notifyBody.Text = title or "", content or ""
	tween(notifyFrame, 0.25, { Position = UDim2.new(0.5, -110, 0, 12) })
	task.delay(secs or 2.5, function()
		if my == notifyToken then tween(notifyFrame, 0.25, { Position = UDim2.new(0.5, -110, 0, -50) }) end
	end)
end

local function notify(title, content, secs)
	if NZ_WINDOW then NZ_WINDOW.Notify({ Title = title or "", Content = content or "", Time = secs or 3 }) end
end

-- ponto de tiro: 15 studs do murder, em 12 angulos; pega o que tem visao e fica mais perto de voce
local KILL_DIST = 15
local lastKillTp = 0
local function findKillSpot(mRoot, mChar)
	local own = Player.Character and Player.Character:FindFirstChild("HumanoidRootPart")
	local best, bestD
	for i = 0, 11 do
		local ang = i * math.pi / 6
		local spot = mRoot.Position + Vector3.new(math.cos(ang), 0, math.sin(ang)) * KILL_DIST
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = { Player.Character, mChar }
		local down = Workspace:Raycast(spot + Vector3.new(0, 10, 0), Vector3.new(0, -30, 0), params)
		if down then spot = down.Position + Vector3.new(0, 3, 0) else spot = spot + Vector3.new(0, 1, 0) end
		if hasLineOfSight(spot + Vector3.new(0, 1.5, 0), mChar, mRoot.Position) then
			local d = own and (spot - own.Position).Magnitude or 0
			if not bestD or d < bestD then best, bestD = spot, d end
		end
	end
	return best
end

local function directShoot()
	local char = Player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not hum or hum.Health <= 0 or not root then return end

	local gun = char:FindFirstChild("Gun")
	if not gun then
		stopApproach()
		local bp = Player:FindFirstChildOfClass("Backpack")
		local g = bp and bp:FindFirstChild("Gun")
		if g then pcall(function() hum:EquipTool(g) end) end
		return
	end
	local shoot = gun:FindFirstChild("Shoot")
	if not shoot then return end

	local p = findMurderer()
	if p and p.Character then
		do
			do
				local mRoot = p.Character:FindFirstChild("HumanoidRootPart")
				if mRoot then
					local origin = root.Position + Vector3.new(0, 1.5, 0)
					local toM = mRoot.Position - origin
					local dist = toM.Magnitude
					if dist > KILL_DIST + 4 then
						-- longe demais: TP pro ponto de tiro (1 TP a cada 1.5s)
						if os.clock() - lastKillTp > 1.5 then
							local spot = findKillSpot(mRoot, p.Character)
							if spot then
								lastKillTp = os.clock()
								notify("Kill murder", "TP pro ponto de tiro (15 studs)")
								root.CFrame = CFrame.new(spot)
								root.AssemblyLinearVelocity = Vector3.zero
							end
						end
						return
					end
					stopApproach()
					if not hasLineOfSight(origin, p.Character, mRoot.Position) then return end
					pcall(function()
						shoot:FireServer(CFrame.new(origin, mRoot.Position), CFrame.new(mRoot.Position))
					end)
					return
				end
			end
		end
	end
	stopApproach()
end

task.spawn(function()
	while alive() do
		if OPT.autoGunKill and inMatch(os.clock()) and (isFull() or checkBag(os.clock())) then
			pcall(directShoot)
		end
		task.wait(0.25)
	end
end)

-- ===== UI NightZ: abas e controles ligados ao OPT/CFG =====
NZ_WINDOW = NightZ.CreateWindow({})

local nzFarm = NZ_WINDOW:AddTab({ Name = "Farm", Desc = "Coleta de moedas e modos de farm", Icon = "swords" })
nzFarm:AddDropdown({
	Name = "Modo", Desc = "Como anda ate a moeda", Values = MODES, Default = CFG.mode,
	Callback = function(v)
		CFG.mode = v
		resetAll(select(2, getChar()))
		roundReset(true)
	end,
})
nzFarm:AddToggle({ Name = "Kill Aura", Desc = "Faca no murder", Default = OPT.killAura, Callback = function(v) OPT.killAura = v end })
nzFarm:AddToggle({ Name = "Respawn cheio", Desc = "Reseta quando o saco enche", Default = OPT.respawnOnFull, Callback = function(v) OPT.respawnOnFull = v end })
nzFarm:AddToggle({ Name = "Evitar murder", Desc = "Foge do murder", Default = OPT.avoidMurder, Callback = function(v) OPT.avoidMurder = v end })
nzFarm:AddToggle({ Name = "Server hop", Desc = "Troca de server por timer", Default = OPT.serverHop, Callback = function(v) OPT.serverHop = v end })
nzFarm:AddDropdown({
	Name = "Tempo do hop",
	Desc = "Tempo ate trocar de server",
	Default = "5 min",
	Values = { "1 min", "2 min", "5 min", "10 min", "20 min" },
	Callback = function(v)
		local mins = tonumber(string.match(v, "%d+")) or 5
		CFG.hopInterval = mins * 60
	end,
})
nzFarm:AddToggle({ Name = "Pegar arma", Desc = "Pega a arma no chao", Default = OPT.pickGun, Callback = function(v) OPT.pickGun = v end })
nzFarm:AddToggle({ Name = "Auto rejoin", Desc = "Reentra sozinho se cair", Default = OPT.autoRejoin, Callback = function(v) OPT.autoRejoin = v end })
nzFarm:AddToggle({ Name = "Anti kick", Desc = "Protege contra kick de posicao", Default = OPT.antiKick, Callback = function(v) OPT.antiKick = v end })
nzFarm:AddToggle({ Name = "Moeda snow", Desc = "Coleta as moedas de neve", Default = OPT.snow, Callback = function(v) OPT.snow = v end })
nzFarm:AddToggle({ Name = "Snow only", Desc = "So moedas de neve", Default = OPT.snowOnly, Callback = function(v) OPT.snowOnly = v end })
nzFarm:AddToggle({ Name = "Moeda ginger", Desc = "Coleta as moedas de gingerbread", Default = OPT.ginger, Callback = function(v) OPT.ginger = v end })
nzFarm:AddToggle({ Name = "Ginger only", Desc = "So moedas de gingerbread", Default = OPT.gingerOnly, Callback = function(v) OPT.gingerOnly = v end })

local nzXerife = NZ_WINDOW:AddTab({ Name = "Xerife", Desc = "Pega a arma e mata o murder", Icon = "zap" })
nzXerife:AddToggle({
	Name = "Auto gun + kill murder", Desc = "Liga o conjunto do xerife",
	Default = OPT.autoGunKill,
	Callback = function(v)
		OPT.autoGunKill = v
		syncGunKill()
		notify("Auto gun + kill murder", v and "ligado" or "desligado")
	end,
})

local nzRole = NZ_WINDOW:AddTab({ Name = "Role", Desc = "Role farm (reexecute pra aplicar)", Icon = "eye" })
nzRole:AddToggle({
	Name = "Role farm", Desc = "Liga o modo de papeis",
	Default = OPT.roleFarm,
	Callback = function(v)
		OPT.roleFarm = v
		notify("Role farm", "reexecute o script pra aplicar")
	end,
})
