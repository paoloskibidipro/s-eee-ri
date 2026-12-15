-- ============================================================================
-- 👾 KILLER HUB | ENGINE V12.9.4 - SHERIFF SUITE (MULTI-TARGET + WALLCHECK)
-- ============================================================================
local KillerHub = loadstring(game:HttpGet("https://raw.githubusercontent.com/Salayer09/KillerHub/refs/heads/main/Slayer.lua"))()

if getgenv().__KillerHubSheriff_Loaded then
    KillerHub:NotifyWarn("Already Loaded", "Sheriff script is already running.", 4)
    return
end
getgenv().__KillerHubSheriff_Loaded = true

local function Flag(name, default)
    local f = KillerHub.Flags[name]
    if f == nil or f.CurrentValue == nil then return default end
    return f.CurrentValue
end

local EMPTY_TABLE = {}

local Players             = game:GetService("Players")
local LocalPlayer         = Players.LocalPlayer
local ReplicatedStorage   = game:GetService("ReplicatedStorage")
local RunService          = game:GetService("RunService")
local TweenService        = game:GetService("TweenService")
local Stats               = game:GetService("Stats")
local UserInputService    = game:GetService("UserInputService")
local HttpService         = game:GetService("HttpService")
local Camera              = workspace.CurrentCamera

local math_clamp  = math.clamp
local math_abs    = math.abs
local math_pow    = math.pow
local math_min    = math.min
local math_floor  = math.floor
local math_max    = math.max
local math_sqrt   = math.sqrt
local math_acos   = math.acos
local math_rad    = math.rad
local vec2New     = Vector2.new
local vec3New     = Vector3.new
local udim2New    = UDim2.new
local cframeNew   = CFrame.new
local color3RGB   = Color3.fromRGB
local os_clock    = os.clock

local workspace_Gravity = workspace.Gravity
local VECTOR_ZERO       = vec3New(0, 0, 0)

-- ┌─────────────────────────────────────────────────────────────────────────┐
-- │  PREDICTION_BOOST: separado por eje para mayor control fino             │
-- └─────────────────────────────────────────────────────────────────────────┘
local PRED_BOOST_H = 1.12   -- horizontal  (era 1.10 global)
local PRED_BOOST_V = 1.05   -- vertical    (era 1.10 global, menor para estabilidad)

-- ┌─────────────────────────────────────────────────────────────────────────┐
-- │  RELOAD / SHOT TRACKING                                                  │
-- │  lastShotTimestamp   → seteado SÓLO por executeActualShoot (gun shoot)   │
-- │  lastManualShotTime  → seteado SÓLO al disparar manualmente (keybind/btn)│
-- │  isGunReadyToShoot() → compara contra lastShotTimestamp únicamente       │
-- └─────────────────────────────────────────────────────────────────────────┘
local function detectArceusX()
    local fn = rawget(_G, "identifyexecutor") or rawget(_G, "getexecutorname")
    if type(fn) ~= "function" then
        local ok, res = pcall(function() return identifyexecutor or getexecutorname end)
        fn = ok and res or nil
    end
    if type(fn) == "function" then
        local ok, name = pcall(fn)
        if ok and type(name) == "string" then
            return name:lower():find("arceus", 1, true) ~= nil
        end
    end
    return false
end

local IS_ARCEUS_X = detectArceusX()
local BASE_LINE_SCALE = IS_ARCEUS_X and 0.50 or 1.0

local IS_OFFICIAL_MM2 = (game.PlaceId == 142823291 or game.GameId == 66654135)
local GUN_RELOAD_COOLDOWN = 3.5   -- MM2 oficial
local COPY_DEFAULT_COOLDOWN = 1.1 -- Copias de MM2 (armas rápidas 1.0s - 1.2s)
local CachedCopyCooldowns = setmetatable({}, { __mode = "k" })
local lastKnownCopyCooldown = COPY_DEFAULT_COOLDOWN

local lastShotTimestamp  = 0
local lastManualShotTime = 0

local function getWeaponCooldown(gun)
    if IS_OFFICIAL_MM2 then
        return GUN_RELOAD_COOLDOWN
    end
    if gun and CachedCopyCooldowns[gun] ~= nil then
        if CachedCopyCooldowns[gun] then
            lastKnownCopyCooldown = CachedCopyCooldowns[gun]
            return CachedCopyCooldowns[gun]
        end
        return COPY_DEFAULT_COOLDOWN
    end
    local detected = nil
    if gun then
        local attrNames = { "Cooldown", "ReloadTime", "Reload", "FireRate", "ShotCooldown", "Delay" }
        for _, attr in ipairs(attrNames) do
            local v = gun:GetAttribute(attr)
            if type(v) == "number" and v >= 0.4 and v <= 5.0 then
                detected = v
                break
            end
            local child = gun:FindFirstChild(attr, true)
            if child and (child:IsA("NumberValue") or child:IsA("IntValue")) then
                local nv = child.Value
                if type(nv) == "number" and nv >= 0.4 and nv <= 5.0 then
                    detected = nv
                    break
                end
            end
        end
        CachedCopyCooldowns[gun] = detected or false
        if detected then
            lastKnownCopyCooldown = detected
            return detected
        end
    end
    return lastKnownCopyCooldown or COPY_DEFAULT_COOLDOWN
end

local function isGunReadyToShoot(gun)
    return (os_clock() - lastShotTimestamp) >= getWeaponCooldown(gun)
end

-- Retorna si el disparo manual reciente podría generar falso positivo
-- (el usuario apretó shoot mientras recargaba, no hubo disparo real)
local MANUAL_SHOT_GRACE = 0.08   -- 80 ms de gracia para diferencia de timing
local function wasRecentManualShot()
    -- Si el manual fue MÁS NUEVO que el último disparo real + gracia,
    -- significa que se apretó el botón sin que el arma haya disparado.
    return (lastManualShotTime - lastShotTimestamp) > MANUAL_SHOT_GRACE
end

local checkWeaponVisibility  = nil
local recomputeWeaponPresence = nil

if _G.KillerHubLines then
    for _, line in pairs(_G.KillerHubLines) do pcall(function() line:Remove() end) end
end
_G.KillerHubLines = {}

local oldGui = game:GetService("CoreGui"):FindFirstChild("KillerHub_SheriffGui")
if oldGui then oldGui:Destroy() end

-- ═══════════════════════════════════════════════════════════════════════════
-- 📡 NETWORK TELEMETRY
-- ═══════════════════════════════════════════════════════════════════════════
local cachedPingValue  = 0.05
local pingJitterMS     = 0
local networkStability = 1.0
local pingSamples      = {}
local PING_SAMPLE_SIZE = 12   -- +2 muestras → media más suave

local function pushPingSample(ms)
    pingSamples[#pingSamples + 1] = ms
    if #pingSamples > PING_SAMPLE_SIZE then table.remove(pingSamples, 1) end

    if #pingSamples < 4 then
        pingJitterMS      = 0
        networkStability  = 1.0
        return
    end

    local sum = 0
    for i = 1, #pingSamples do sum = sum + pingSamples[i] end
    local avg = sum / #pingSamples

    local variance = 0
    for i = 1, #pingSamples do
        local d = pingSamples[i] - avg
        variance = variance + d * d
    end
    variance     = variance / #pingSamples
    pingJitterMS = math_sqrt(variance)
    -- Estabilidad: menos agresiva con pings altos para no sobre-penalizar
    networkStability = math_clamp(1.0 - (pingJitterMS / 420), 0.40, 1.0)
end

local pingTask = task.spawn(function()
    while task.wait(0.18) do   -- era 0.20, un tick más rápido
        local currentPing = nil
        pcall(function()
            if Stats and Stats.Network and Stats.Network:FindFirstChild("ServerStatsItem") then
                local dataPing = Stats.Network.ServerStatsItem:FindFirstChild("Data Ping")
                if dataPing then currentPing = dataPing:GetValue() / 1000 end
            end
        end)
        if not currentPing or currentPing <= 0 then
            pcall(function()
                if LocalPlayer and LocalPlayer.GetNetworkPing then
                    currentPing = LocalPlayer:GetNetworkPing()
                end
            end)
        end
        if currentPing and currentPing > 0 then
            cachedPingValue = currentPing
            pushPingSample(currentPing * 1000)
        end
    end
end)
KillerHub:AddTask(pingTask)

-- ═══════════════════════════════════════════════════════════════════════════
-- 🎛️ UI SETUP
-- ═══════════════════════════════════════════════════════════════════════════
local TabSheriff = KillerHub:CreateTab("Sheriff", "rbxassetid://15286655815")

TabSheriff:CreateSection("Silent Aim")
TabSheriff:CreateToggle("Sheriff_SilentAim", "Silent Aim", function() end)
TabSheriff:CreateDropdown("Sheriff_ShotType", "Shot Type", {"Normal", "Piercer Bullet"}, function() end)
TabSheriff:CreateKeybind("Sheriff_ShootKey", "Shoot Key", Enum.KeyCode.F, function() end)
TabSheriff:CreateToggle("Sheriff_JumpPred", "Jump Prediction", function() end)
TabSheriff:CreateToggle("Sheriff_WallCheck", "Wall Check", function() end)

TabSheriff:CreateSection("Prediction")
TabSheriff:CreateSlider("Sheriff_HScale", "Horizontal Prediction", 0, 300, function() end, 100)
TabSheriff:CreateSlider("Sheriff_VScale", "Vertical Prediction",   0, 300, function() end, 100)

local sliderPing = TabSheriff:CreateSlider("Sheriff_PingComp", "Ping Compensation", 0, 300, function() end, 50)

local pingLoopThread
TabSheriff:CreateToggle("Sheriff_PrioritizePing", "Prioritize Ping", function(estado)
    if pingLoopThread then task.cancel(pingLoopThread) pingLoopThread = nil end
    if estado then
        pingLoopThread = task.spawn(function()
            while Flag("Sheriff_PrioritizePing", false) do
                local currentMS = math_floor(cachedPingValue * 1000)
                if sliderPing and sliderPing.Set then sliderPing:Set(currentMS) end
                task.wait(0.3)
            end
        end)
    end
end)

TabSheriff:CreateSlider("Sheriff_MinPredDist", "Min Distance Prediction (studs)", 0,  15, function() end, 4)
TabSheriff:CreateSlider("Sheriff_MaxPredDist", "Max Distance Prediction (studs)", 10, 60, function() end, 22)

TabSheriff:CreateSection("Visuals")
TabSheriff:CreateMultiDropdown("Sheriff_Tracers", "Tracers", {
    "Tracer Prediction",
    "Min Tracer Prediction",
    "Lead Time",
    "Lead Time Prediction",
    "Confirm wall check",
    "Prediction X/Y offset"
}, function() end)

local cachedShootButton, cachedScreenGui

TabSheriff:CreateSection("Interface")
TabSheriff:CreateToggle("Sheriff_WeaponDetect", "Weapon Detector",
    function() if recomputeWeaponPresence then recomputeWeaponPresence() end end)
TabSheriff:CreateToggle("Sheriff_ShowButton", "Show Button",
    function() if checkWeaponVisibility then checkWeaponVisibility() end end)

TabSheriff:CreateToggleSlider(
    "Sheriff_CustomBtnSize", "Sheriff_BtnSize",
    "Custom Button Size", 50, 200,
    function(enabled)
        if not cachedShootButton then return end
        local sz = enabled and Flag("Sheriff_BtnSize", 95) or 95
        cachedShootButton.Size = udim2New(0, sz, 0, sz)
    end,
    function(val)
        if not cachedShootButton then return end
        if not Flag("Sheriff_CustomBtnSize", false) then return end
        cachedShootButton.Size = udim2New(0, val, 0, val)
    end,
    false, 95
)

TabSheriff:CreateToggle("Sheriff_LockBtnPos", "Lock Button Position", function() end)

local PageOthers = TabSheriff:CreatePage("Others", "Gear")
PageOthers:CreateSection("Auto Shoot")
PageOthers:CreateToggle("Sheriff_AutoShoot", "Auto shoot", function() end)
PageOthers:CreateDropdown("Sheriff_AutoShootType", "Type Auto shoot", {"Murder visible", "Knife visible"}, function() end)

PageOthers:CreateSection("Wait for Sight")
PageOthers:CreateToggle("Sheriff_WaitSight", "Wait for Sight", function() end)
PageOthers:CreateToggle("Sheriff_CancelOnClick", "Cancel waiting on click", function() end)
PageOthers:CreateSlider("Sheriff_WaitTime", "Wait Time", 5, 67, function() end, 15)

PageOthers:CreateSection("Gun Actions")
PageOthers:CreateToggle("Sheriff_UnEquipGun", "Un-Equip gun", function() end)

-- ═══════════════════════════════════════════════════════════════════════════
-- 🔫 WEAPON & ROLE SYSTEMS
-- ═══════════════════════════════════════════════════════════════════════════
local function isRangedWeapon(tool)
    if not tool or not tool:IsA("Tool") then return false end
    return (tool:FindFirstChild("Shoot") or tool.Name == "Gun" or tool.Name == "Revolver")
end

local function isMeleeWeapon(tool)
    if not tool or not tool:IsA("Tool") then return false end
    return (tool:FindFirstChild("Stab") or tool.Name == "Knife")
end

local function getGunLocation()
    local char = LocalPlayer.Character
    if char then for _, item in pairs(char:GetChildren()) do if isRangedWeapon(item) then return item, char end end end
    local bp = LocalPlayer:FindFirstChild("Backpack")
    if bp then for _, item in pairs(bp:GetChildren()) do if isRangedWeapon(item) then return item, bp end end end
    return nil, nil
end

-- ═══════════════════════════════════════════════════════════════════════════
-- ⚡ DETECCIÓN DE ARMA EVENT-DRIVEN
-- ═══════════════════════════════════════════════════════════════════════════
local hasRangedWeaponCached = false

checkWeaponVisibility = function()
    if not cachedScreenGui then return end
    local showBtn    = Flag("Sheriff_ShowButton", false)
    local useDetect  = Flag("Sheriff_WeaponDetect", false)
    if not showBtn then cachedScreenGui.Enabled = false return end
    if useDetect then
        cachedScreenGui.Enabled = hasRangedWeaponCached
    else
        cachedScreenGui.Enabled = true
    end
end

recomputeWeaponPresence = function()
    hasRangedWeaponCached = (getGunLocation() ~= nil)
    if checkWeaponVisibility then checkWeaponVisibility() end
end

local weaponListenerConns = {}

local function clearWeaponListeners()
    for _, c in ipairs(weaponListenerConns) do pcall(function() c:Disconnect() end) end
    table.clear(weaponListenerConns)
end

local function bindWeaponListeners()
    clearWeaponListeners()
    local char = LocalPlayer.Character
    if char then
        table.insert(weaponListenerConns, char.ChildAdded:Connect(function(c)
            if c:IsA("Tool") then recomputeWeaponPresence() end
        end))
        table.insert(weaponListenerConns, char.ChildRemoved:Connect(function(c)
            if c:IsA("Tool") then recomputeWeaponPresence() end
        end))
    end
    local bp = LocalPlayer:FindFirstChild("Backpack")
    if bp then
        table.insert(weaponListenerConns, bp.ChildAdded:Connect(function(c)
            if c:IsA("Tool") then recomputeWeaponPresence() end
        end))
        table.insert(weaponListenerConns, bp.ChildRemoved:Connect(function(c)
            if c:IsA("Tool") then recomputeWeaponPresence() end
        end))
    end
    recomputeWeaponPresence()
end

KillerHub:AddTask(LocalPlayer.CharacterAdded:Connect(function()
    task.wait(0.15)
    bindWeaponListeners()
end))

do
    local bp = LocalPlayer:FindFirstChild("Backpack")
    if bp then
        table.insert(weaponListenerConns, bp.ChildAdded:Connect(function(c)
            if c:IsA("Tool") then recomputeWeaponPresence() end
        end))
        table.insert(weaponListenerConns, bp.ChildRemoved:Connect(function(c)
            if c:IsA("Tool") then recomputeWeaponPresence() end
        end))
    else
        LocalPlayer.ChildAdded:Connect(function(c)
            if c.Name == "Backpack" then task.wait(0.05) bindWeaponListeners() end
        end)
    end
end

bindWeaponListeners()

-- ═══════════════════════════════════════════════════════════════════════════
-- 🧠 CORE STATE
-- ═══════════════════════════════════════════════════════════════════════════
local smoothedVelocity  = VECTOR_ZERO
local smoothedVisualY   = 0
local lastTargetChar    = nil
local emaDeltaTime      = 0.016
local playerRoles       = {}
local playerDeadStatus  = {}
local duelTeams         = {}
local currentTarget     = nil

local lastPositions    = setmetatable({}, {__mode = "k"})
local lagStates        = setmetatable({}, {__mode = "k"})
local moveConfidence   = setmetatable({}, {__mode = "k"})
local velocityBuffers  = setmetatable({}, {__mode = "k"})

-- ═══════════════════════════════════════════════════════════════════════════
-- 🎯 BUFFERS DE PREDICCIÓN AVANZADA
-- ═══════════════════════════════════════════════════════════════════════════
local VEL_HISTORY_SIZE = 8
local velocityHistory  = setmetatable({}, {__mode = "k"})
local turnDetect       = setmetatable({}, {__mode = "k"})
local airTime          = setmetatable({}, {__mode = "k"})

local function getVelHistory(char)
    local h = velocityHistory[char]
    if not h then
        h = { buf = {}, idx = 0, size = 0, sum = VECTOR_ZERO }
        velocityHistory[char] = h
    end
    return h
end

-- Pesos ligeramente más cargados hacia muestras recientes
local VEL_WEIGHTS = {0.04, 0.05, 0.07, 0.09, 0.13, 0.17, 0.21, 0.24}

local function pushVelocityWeighted(char, vel)
    local h = getVelHistory(char)
    h.idx = h.idx % VEL_HISTORY_SIZE + 1
    h.buf[h.idx] = vel
    if h.size < VEL_HISTORY_SIZE then h.size = h.size + 1 end

    local weighted = VECTOR_ZERO
    local wTotal   = 0
    for i = 1, h.size do
        local realIdx = ((h.idx - i) % VEL_HISTORY_SIZE) + 1
        local v = h.buf[realIdx]
        if v then
            local w = VEL_WEIGHTS[math_max(1, VEL_HISTORY_SIZE - i + 1)] or 0.04
            weighted = weighted + v * w
            wTotal   = wTotal + w
        end
    end
    if wTotal > 0 then weighted = weighted / wTotal end
    return weighted
end

local function getTurnState(char)
    local t = turnDetect[char]
    if not t then
        t = { lastUnit = VECTOR_ZERO, penalty = 1.0, sharpTurnTimer = 0 }
        turnDetect[char] = t
    end
    return t
end

local function updateTurnState(char, newVel, dt)
    local t   = getTurnState(char)
    local mag = newVel.Magnitude

    if mag > 0.8 then
        local unit = newVel.Unit
        if t.lastUnit.Magnitude > 0.5 then
            local dot   = math_clamp(t.lastUnit:Dot(unit), -1, 1)
            local angle = math_acos(dot)
            if angle > math_rad(55) then
                t.sharpTurnTimer = 0.15
            end
        end
        t.lastUnit = unit
    else
        t.lastUnit = VECTOR_ZERO
    end

    if t.sharpTurnTimer > 0 then
        t.sharpTurnTimer = t.sharpTurnTimer - dt
    end

    local targetPenalty = (t.sharpTurnTimer > 0) and 0.55 or 1.0
    t.penalty = t.penalty + (targetPenalty - t.penalty) * math_clamp(8 * dt, 0, 1)
    return t.penalty
end

local function getAirState(char)
    local a = airTime[char]
    if not a then a = { time = 0 } airTime[char] = a end
    return a
end

-- ═══════════════════════════════════════════════════════════════════════════
-- 🎯 STICKY TARGET & WAIT STATE
-- ═══════════════════════════════════════════════════════════════════════════
local stickyTarget     = nil
local stickyTargetTime = 0
local STICKY_DURATION  = 0.12

local handLineIsBlocked  = false
local isWaitingForSight  = false
local waitSightThread    = nil
local Label              = nil
local SubLabel           = nil
local DecalTexture       = nil

local tweenInfoFast = TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local function resetWaitState()
    isWaitingForSight = false
    local threadToCancel = waitSightThread
    waitSightThread = nil

    if DecalTexture then
        TweenService:Create(DecalTexture, tweenInfoFast, {
            Position = udim2New(0.5, 0, 0.44, 0),
            Size     = udim2New(0.38, 0, 0.38, 0)
        }):Play()
    end
    if Label then
        TweenService:Create(Label, tweenInfoFast, {
            Position = udim2New(0, 0, 0.75, 0),
            Size     = udim2New(1, 0, 0.2, 0)
        }):Play()
        Label.Text       = "SHOOT"
        Label.TextColor3 = color3RGB(255, 255, 255)
    end
    -- SubLabel limpiado en resetWaitState siempre
    if SubLabel then SubLabel.Text = "" end

    if threadToCancel and threadToCancel ~= coroutine.running() then
        pcall(function() task.cancel(threadToCancel) end)
    end
end

local function setTarget(nt) currentTarget = nt end

local function getLagState(targetChar)
    local s = lagStates[targetChar]
    if not s then s = { lagFrames = 0, normalFrames = 0, isLagging = false } lagStates[targetChar] = s end
    return s
end

local function getMoveConfidence(targetChar)
    local s = moveConfidence[targetChar]
    if not s then s = { lastSpeed = 0, variance = 0 } moveConfidence[targetChar] = s end
    return s
end

local function getVelocityBuffer(targetChar)
    local v = velocityBuffers[targetChar]
    if not v then v = { lastValidVelocity = VECTOR_ZERO, staticFrames = 0 } velocityBuffers[targetChar] = v end
    return v
end

local function setStickyTarget(plr)
    stickyTarget     = plr
    stickyTargetTime = os_clock()
end

local function clearStickyTarget()
    stickyTarget     = nil
    stickyTargetTime = 0
end

local function getNormalizedTeam(plr)
    if not plr then return nil end
    local dt = duelTeams[plr.Name]
    if dt then return tostring(dt) end
    if plr.Team then return plr.Team.Name end
    return nil
end

local function parsePlayerData(t)
    if type(t) == "table" then
        for name, data in pairs(t) do
            if type(data) == "table" then
                if data.Role then playerRoles[name]       = data.Role end
                if data.Dead ~= nil then playerDeadStatus[name] = data.Dead end
                if data.Team then duelTeams[name]         = data.Team end
            end
        end
    end
end

local PlayerDataChanged = ReplicatedStorage:FindFirstChild("PlayerDataChanged", true)
if PlayerDataChanged and PlayerDataChanged:IsA("RemoteEvent") then
    KillerHub:AddTask(PlayerDataChanged.OnClientEvent:Connect(parsePlayerData))
end

local function updateDuelState(data)
    table.clear(duelTeams)
    if type(data) == "table" then
        parsePlayerData(data)
        if data.Teams then
            for teamName, teamMembers in pairs(data.Teams) do
                if type(teamMembers) == "table" then
                    for _, pName in pairs(teamMembers) do
                        if type(pName) == "string" then duelTeams[pName] = tostring(teamName) end
                    end
                end
            end
        end
    end
end

for _, rem in pairs(ReplicatedStorage:GetDescendants()) do
    if rem:IsA("RemoteEvent") then
        local rName = rem.Name:lower()
        if rName:find("duel") or rName:find("customgame") then
            KillerHub:AddTask(rem.OnClientEvent:Connect(function(...)
                local args = {...}
                for _, arg in ipairs(args) do
                    if type(arg) == "table" then updateDuelState(arg) end
                end
            end))
        elseif rName:find("roundstart") or rName:find("gamestart") then
            KillerHub:AddTask(rem.OnClientEvent:Connect(function(...)
                resetWaitState()
                lastShotTimestamp  = 0
                lastManualShotTime = 0
                table.clear(playerRoles)
                table.clear(playerDeadStatus)
                table.clear(lastPositions)
                table.clear(lagStates)
                table.clear(moveConfidence)
                table.clear(velocityBuffers)
                table.clear(velocityHistory)
                table.clear(turnDetect)
                table.clear(airTime)
                stickyTarget     = nil
                stickyTargetTime = 0
                local args = {...}
                for _, arg in ipairs(args) do
                    if type(arg) == "table" then parsePlayerData(arg) end
                end
            end))
        elseif rName:find("roundover") or rName:find("gameover") or rName:find("roundend") then
            KillerHub:AddTask(rem.OnClientEvent:Connect(function()
                resetWaitState()
                lastShotTimestamp  = 0
                lastManualShotTime = 0
                table.clear(duelTeams)
                table.clear(playerRoles)
                table.clear(playerDeadStatus)
                table.clear(lastPositions)
                table.clear(lagStates)
                table.clear(moveConfidence)
                table.clear(velocityBuffers)
                table.clear(velocityHistory)
                table.clear(turnDetect)
                table.clear(airTime)
                stickyTarget     = nil
                stickyTargetTime = 0
            end))
        end
    end
end

Players.PlayerRemoving:Connect(function(plr)
    duelTeams[plr.Name]       = nil
    playerRoles[plr.Name]     = nil
    playerDeadStatus[plr.Name] = nil
    if stickyTarget == plr then clearStickyTarget() end
end)

-- ═══════════════════════════════════════════════════════════════════════════
-- 🎯 RAYCASTS & TARGETING
-- ═══════════════════════════════════════════════════════════════════════════
local floorCastParams = RaycastParams.new()
floorCastParams.FilterType = Enum.RaycastFilterType.Exclude

local wallCastParams = RaycastParams.new()
wallCastParams.FilterType = Enum.RaycastFilterType.Exclude

local gunCastParams = RaycastParams.new()
gunCastParams.FilterType = Enum.RaycastFilterType.Exclude

local visCastParams = RaycastParams.new()
visCastParams.FilterType = Enum.RaycastFilterType.Exclude

local cachedIgnoreList  = {}
local tempIgnoreBuffer  = {}

local function updateIgnoreListCache()
    table.clear(cachedIgnoreList)
    if LocalPlayer.Character then table.insert(cachedIgnoreList, LocalPlayer.Character) end
    table.insert(cachedIgnoreList, Camera)
end

KillerHub:AddTask(LocalPlayer.CharacterAdded:Connect(function()
    updateIgnoreListCache()
    resetWaitState()
    lastShotTimestamp  = 0
    lastManualShotTime = 0
end))
updateIgnoreListCache()

local function autoEquipWeapon()
    local character = LocalPlayer.Character
    local backpack   = LocalPlayer:FindFirstChild("Backpack")
    if character and character:FindFirstChild("Humanoid") and backpack then
        for _, item in pairs(backpack:GetChildren()) do
            if isRangedWeapon(item) then character.Humanoid:EquipTool(item) break end
        end
    end
end

local function autoUnequipWeapon()
    local character = LocalPlayer.Character
    if character then
        local humanoid = character:FindFirstChildOfClass("Humanoid")
        if humanoid then humanoid:UnequipTools() end
    end
end

-- ═══════════════════════════════════════════════════════════════════════════
-- 🎯 VISIBILIDAD RÁPIDA
-- ═══════════════════════════════════════════════════════════════════════════
local function isCharacterVisibleQuick(targetChar)
    if not targetChar then return false end
    local hrp = targetChar:FindFirstChild("HumanoidRootPart")
    if not hrp then return false end

    local origin    = Camera.CFrame.Position
    local targetPos = hrp.Position
    local direction = targetPos - origin
    if direction.Magnitude < 0.5 then return true end

    table.clear(tempIgnoreBuffer)
    for i = 1, #cachedIgnoreList do tempIgnoreBuffer[i] = cachedIgnoreList[i] end

    visCastParams.FilterDescendantsInstances = tempIgnoreBuffer
    local ray = workspace:Raycast(origin, direction, visCastParams)
    if not ray then return true end
    if ray.Instance:IsDescendantOf(targetChar) then return true end
    return false
end

-- ═══════════════════════════════════════════════════════════════════════════
-- 🎯 SELECCIÓN MULTI-TARGET CON WALLCHECK
-- ═══════════════════════════════════════════════════════════════════════════
local ENEMY_ROLES   = { Murderer = true, Enemy = true, Infected = true }
local MAX_VIS_CHECKS = 4

local function getMurderer()
    local myChar = LocalPlayer.Character
    local myHrp  = myChar and myChar:FindFirstChild("HumanoidRootPart")
    if not myHrp then return currentTarget end

    local myTeam      = getNormalizedTeam(LocalPlayer)
    local isDuelActive = (next(duelTeams) ~= nil)

    local enemies    = {}
    local allPlayers = Players:GetPlayers()

    for i = 1, #allPlayers do
        local pl   = allPlayers[i]
        if pl ~= LocalPlayer and pl.Character then
            local pName  = pl.Name
            local char   = pl.Character
            local hum    = char:FindFirstChildOfClass("Humanoid")
            local hrp    = char:FindFirstChild("HumanoidRootPart")
            local isDead = (hum and hum.Health <= 0) or (playerDeadStatus[pName] == true)

            if not isDead and hrp then
                local isEnemy = false
                local pRole   = playerRoles[pName]
                local pTeam   = getNormalizedTeam(pl)

                if isDuelActive and myTeam and pTeam then
                    if myTeam ~= pTeam then isEnemy = true end
                elseif pRole and ENEMY_ROLES[pRole] then
                    isEnemy = true
                else
                    local hasKnife = false
                    for _, item in pairs(char:GetChildren()) do
                        if isMeleeWeapon(item) then hasKnife = true break end
                    end
                    if not hasKnife and pl:FindFirstChild("Backpack") then
                        for _, item in pairs(pl.Backpack:GetChildren()) do
                            if isMeleeWeapon(item) then hasKnife = true break end
                        end
                    end
                    if hasKnife then playerRoles[pName] = "Murderer" isEnemy = true end
                end

                if isEnemy then
                    local dist = (hrp.Position - myHrp.Position).Magnitude
                    enemies[#enemies + 1] = { player = pl, char = char, hrp = hrp, dist = dist }
                end
            end
        end
    end

    if #enemies == 0 then
        if stickyTarget and (os_clock() - stickyTargetTime) < STICKY_DURATION then
            local char = stickyTarget.Character
            if char then
                local hum = char:FindFirstChildOfClass("Humanoid")
                local hrp = char:FindFirstChild("HumanoidRootPart")
                if hum and hum.Health > 0 and hrp then setTarget(stickyTarget) return stickyTarget end
            end
            clearStickyTarget()
        end
        setTarget(nil)
        return nil
    end

    if #enemies > 1 then
        table.sort(enemies, function(a, b) return a.dist < b.dist end)
    end

    local wallCheck        = Flag("Sheriff_WallCheck", true)
    local shotType         = Flag("Sheriff_ShotType", "Normal")
    local shouldFilterVis  = wallCheck and shotType ~= "Piercer Bullet"
    local chosen           = enemies[1]

    if shouldFilterVis and #enemies > 1 then
        local maxChecks = math_min(#enemies, MAX_VIS_CHECKS)
        for i = 1, maxChecks do
            if isCharacterVisibleQuick(enemies[i].char) then chosen = enemies[i] break end
        end
    end

    local plr = chosen.player
    setTarget(plr)
    setStickyTarget(plr)
    return plr
end

local MURDERER_CACHE_INTERVAL = 0.06
local lastMurdererCalc        = 0
local cachedMurdererResult    = nil

local function getMurdererCached()
    local now = os_clock()
    if (now - lastMurdererCalc) < MURDERER_CACHE_INTERVAL then return cachedMurdererResult end
    lastMurdererCalc     = now
    cachedMurdererResult = getMurderer()
    return cachedMurdererResult
end

-- ═══════════════════════════════════════════════════════════════════════════
-- 🎯 RAYCASTS DETALLADOS
-- ═══════════════════════════════════════════════════════════════════════════
local function isGunBlocked(targetPos, targetChar)
    local char = LocalPlayer.Character
    if not char or not char:FindFirstChild("HumanoidRootPart") then return true end

    local origin = char.HumanoidRootPart.Position
    if char.HumanoidRootPart:FindFirstChild("GunRaycastAttachment") then
        origin = char.HumanoidRootPart.GunRaycastAttachment.WorldPosition
    else
        local rightHand = char:FindFirstChild("RightHand") or char:FindFirstChild("Right Arm")
        if rightHand then origin = rightHand.Position end
    end

    local direction = targetPos - origin
    if direction.Magnitude < 0.1 then return false end

    table.clear(tempIgnoreBuffer)
    for i = 1, #cachedIgnoreList do tempIgnoreBuffer[i] = cachedIgnoreList[i] end

    local currentOrigin = origin
    local rayPasses     = 0
    while direction.Magnitude > 0.1 and rayPasses < 5 do
        rayPasses = rayPasses + 1
        gunCastParams.FilterDescendantsInstances = tempIgnoreBuffer
        local ray = workspace:Raycast(currentOrigin, direction, gunCastParams)
        if not ray then return false end
        local hitInst = ray.Instance
        if targetChar and hitInst:IsDescendantOf(targetChar) then return false end
        if hitInst and hitInst.CanCollide and hitInst.Transparency < 0.8 then
            return true
        else
            table.insert(tempIgnoreBuffer, hitInst)
            currentOrigin = ray.Position + (direction.Unit * 0.05)
            direction     = targetPos - currentOrigin
        end
    end
    return false
end

local function isStrictlyVisible(targetChar, targetPart)
    if not targetChar or not targetPart then return false end
    local origin    = Camera.CFrame.Position
    local targetPos = targetPart.Position

    if isGunBlocked(targetPos, targetChar) then return false end

    local direction = targetPos - origin
    table.clear(tempIgnoreBuffer)
    for i = 1, #cachedIgnoreList do tempIgnoreBuffer[i] = cachedIgnoreList[i] end

    local currentOrigin = origin
    local rayPasses     = 0
    while direction.Magnitude > 0.1 and rayPasses < 5 do
        rayPasses = rayPasses + 1
        visCastParams.FilterDescendantsInstances = tempIgnoreBuffer
        local ray = workspace:Raycast(currentOrigin, direction, visCastParams)
        if not ray then return true end
        local hitInst = ray.Instance
        if hitInst and hitInst:IsDescendantOf(targetChar) then return true end
        if hitInst and hitInst.CanCollide and hitInst.Transparency < 0.8 then
            return false
        else
            table.insert(tempIgnoreBuffer, hitInst)
            currentOrigin = ray.Position + (direction.Unit * 0.05)
            direction     = targetPos - currentOrigin
        end
    end
    return true
end

local function getSmartTargetPart(targetChar)
    if not targetChar then return nil, true end
    local hrp       = targetChar:FindFirstChild("HumanoidRootPart")
    if not hrp then return nil, true end

    local wallCheck = Flag("Sheriff_WallCheck", true)
    local shotType  = Flag("Sheriff_ShotType", "Normal")

    if not wallCheck or shotType == "Piercer Bullet" then return hrp, false end

    local origin    = Camera.CFrame.Position
    table.clear(tempIgnoreBuffer)
    for i = 1, #cachedIgnoreList do tempIgnoreBuffer[i] = cachedIgnoreList[i] end

    local targetPos     = hrp.Position
    local currentOrigin = origin
    local direction     = targetPos - currentOrigin
    local blocked       = false
    local rayPasses     = 0

    while direction.Magnitude > 0.1 and rayPasses < 5 do
        rayPasses = rayPasses + 1
        wallCastParams.FilterDescendantsInstances = tempIgnoreBuffer
        local ray = workspace:Raycast(currentOrigin, direction, wallCastParams)
        if not ray then break end
        local hitInst = ray.Instance
        if hitInst and hitInst:IsDescendantOf(targetChar) then break end
        if hitInst and hitInst.CanCollide and hitInst.Transparency < 0.8 then
            blocked = true break
        else
            table.insert(tempIgnoreBuffer, hitInst)
            currentOrigin = ray.Position + (direction.Unit * 0.05)
            direction     = targetPos - currentOrigin
        end
    end

    if not blocked and isGunBlocked(targetPos, targetChar) then blocked = true end
    return hrp, blocked
end

local floorCache = setmetatable({}, {__mode = "k"})

local function getFloorHeight(targetHrp, targetChar)
    if not targetHrp then return nil end
    local now  = os_clock()
    local posY = targetHrp.Position.Y

    local cached = floorCache[targetChar]
    if cached and (now - cached.Time) < 0.15 and math_abs(posY - cached.BaseY) < 1.5 then
        return cached.FloorY
    end

    floorCastParams.FilterDescendantsInstances = {targetChar, LocalPlayer.Character, Camera}
    local ray    = workspace:Raycast(targetHrp.Position, vec3New(0, -25, 0), floorCastParams)
    local floorY = ray and ray.Position.Y or nil

    floorCache[targetChar] = { FloorY = floorY, BaseY = posY, Time = now }
    return floorY
end

-- ═══════════════════════════════════════════════════════════════════════════
-- ⚡ PREDICTION ENGINE  (mejorado)
-- ═══════════════════════════════════════════════════════════════════════════
local function getPredictedPosition(targetChar, targetPart, customDelta)
    if not targetChar or not targetPart then return nil, nil, nil, nil, nil end
    local hrp      = targetChar:FindFirstChild("HumanoidRootPart")
    local humanoid = targetChar:FindFirstChildOfClass("Humanoid")
    if not hrp or not humanoid or humanoid.Health <= 0 then return nil, nil, nil, nil, nil end

    local activeDT      = customDelta or emaDeltaTime
    local targetPosition = targetPart.Position

    local referencePos = Camera and Camera.CFrame.Position or targetPosition
    local distance     = (targetPosition - referencePos).Magnitude

    local moveMag       = humanoid.MoveDirection.Magnitude
    local rawPhysicsVel = hrp.AssemblyLinearVelocity
    local walkSpeed     = (humanoid.WalkSpeed > 0) and humanoid.WalkSpeed or 16
    local floorMaterial = humanoid.FloorMaterial
    local isAir         = (floorMaterial == Enum.Material.Air)

    local aState = getAirState(targetChar)
    if isAir then
        aState.time = math_min(aState.time + activeDT, 3)
    else
        aState.time = 0
    end

    local calculatedVelY     = rawPhysicsVel.Y
    local realDisplacementSpeed = 0
    local lastData           = lastPositions[targetChar]
    local now                = os_clock()
    local vBuffer            = getVelocityBuffer(targetChar)

    if not lastData then
        lastData = {Pos = hrp.Position, Time = now, RealSpeed = 0}
        lastPositions[targetChar] = lastData
    else
        local dtPrev = now - lastData.Time
        if dtPrev > 0.005 then
            local distMoved = (hrp.Position - lastData.Pos).Magnitude
            realDisplacementSpeed = distMoved / dtPrev
            lastData.RealSpeed    = realDisplacementSpeed

            if distMoved < 0.05 and (moveMag > 0.1 or rawPhysicsVel.Magnitude > 2) then
                vBuffer.staticFrames = vBuffer.staticFrames + 1
            else
                vBuffer.staticFrames = 0
            end

            local realYVel = (hrp.Position.Y - lastData.Pos.Y) / dtPrev
            if math_abs(realYVel) > 0.5 then calculatedVelY = realYVel end
        else
            realDisplacementSpeed = lastData.RealSpeed or 0
        end
        lastData.Pos  = hrp.Position
        lastData.Time = now
    end

    local actualPhysicsH = vec3New(rawPhysicsVel.X, 0, rawPhysicsVel.Z)
    local realSpeedH     = actualPhysicsH.Magnitude

    local effectiveSpeed = math_min(realSpeedH, walkSpeed)
    local intendedVel    = vec3New(
        humanoid.MoveDirection.X * effectiveSpeed, 0,
        humanoid.MoveDirection.Z * effectiveSpeed
    )

    local speedRatio  = math_clamp(realSpeedH / math_max(walkSpeed, 1), 0, 1)
    local rawVelocity = actualPhysicsH:Lerp(intendedVel, speedRatio)

    if vBuffer.staticFrames > 0 and vBuffer.staticFrames <= 8 then
        local decay   = math_clamp(1 - (vBuffer.staticFrames * 0.08), 0.4, 0.95)
        rawVelocity   = vBuffer.lastValidVelocity * decay
    elseif vBuffer.staticFrames > 8 then
        rawVelocity        = VECTOR_ZERO
        smoothedVelocity   = VECTOR_ZERO
    else
        vBuffer.lastValidVelocity = rawVelocity
    end

    local histVel = pushVelocityWeighted(targetChar, rawVelocity)

    local confState  = getMoveConfidence(targetChar)
    local speedDelta = math_abs(realSpeedH - confState.lastSpeed)
    confState.variance  = confState.variance * 0.88 + speedDelta * 0.12
    confState.lastSpeed = realSpeedH
    local moveConfidenceFactor = math_clamp(1 - (confState.variance - 5) / 120, 0.75, 1.0)

    local minDist        = Flag("Sheriff_MinPredDist", 4)
    local maxDist        = Flag("Sheriff_MaxPredDist", 22)
    local distRange      = math_max(maxDist - minDist, 0.1)
    local predictionWeight = math_clamp((distance - minDist) / distRange, 0, 1)

    if lastTargetChar ~= targetChar then
        smoothedVelocity = histVel
        smoothedVisualY  = 0
        lastTargetChar   = targetChar
    end

    local isStopping = (moveMag < 0.1 and histVel.Magnitude < 1.5)
    local isStarting = (moveMag > 0.1 and smoothedVelocity.Magnitude < 1.5)

    local vSmoothAlpha
    if isStopping then
        vSmoothAlpha = 0.85
    elseif isStarting then
        -- Arranque: convergencia más rápida para no llegar tarde
        vSmoothAlpha = 0.28
    else
        vSmoothAlpha = math_clamp(18 * activeDT, 0.24, 0.62)  -- ligeramente más ágil
    end

    smoothedVelocity = smoothedVelocity:Lerp(histVel, vSmoothAlpha)
    if isStopping and smoothedVelocity.Magnitude < 0.3 then smoothedVelocity = VECTOR_ZERO end

    local turnPenalty     = updateTurnState(targetChar, smoothedVelocity, activeDT)
    local stabilityScore  = networkStability * moveConfidenceFactor * turnPenalty

    -- ┌─────────────────────────────────────────────────────────────────────┐
    -- │  LEAD TIME real basado en ping actual + distancia / velocidad bala  │
    -- │  Bala MM2 viaja ~2000 studs/s (estimado del decompile)              │
    -- └─────────────────────────────────────────────────────────────────────┘
    local BULLET_SPEED   = 2000   -- studs/s; ajusta con Cheat Engine si varía
    local bulletTravelT  = distance / BULLET_SPEED
    local networkLatency = cachedPingValue * 0.5  -- RTT/2 = one-way

    local effectiveHLatency = 0
    local effectiveVLatency = 0

    local prioritizePing = Flag("Sheriff_PrioritizePing", false)
    local vScale         = Flag("Sheriff_VScale", 100)
    local hScale         = Flag("Sheriff_HScale", 100)

    if prioritizePing then
        -- Auto: ping + travel time, boosteado por H/V independientes
        local rawMS    = cachedPingValue * 1000
        local autoBase = networkLatency + bulletTravelT
        effectiveHLatency = (autoBase + (pingJitterMS * 0.003)) * PRED_BOOST_H
        local autoVScale  = math_min(rawMS * 0.9, 120)
        effectiveVLatency = (autoVScale / 1000) * PRED_BOOST_V
    else
        effectiveHLatency = ((hScale / 1000) + bulletTravelT) * PRED_BOOST_H
        local cappedVScale = math_min(vScale, 120)
        effectiveVLatency  = (cappedVScale / 1000) * PRED_BOOST_V
    end

    local horizontalShift = vec3New(smoothedVelocity.X, 0, smoothedVelocity.Z)
        * effectiveHLatency
        * predictionWeight
        * stabilityScore

    local verticalShift = VECTOR_ZERO

    if vScale > 0 then
        local isStairMovement = (not isAir and math_abs(calculatedVelY) > 0.8)

        if isAir or isStairMovement then
            local adaptiveYFactor = math_clamp((distance - minDist) / 12, 0, 1) * predictionWeight * stabilityScore
            local vFactor         = effectiveVLatency * adaptiveYFactor

            if isAir then
                if calculatedVelY < -0.5 then
                    local fallSpeed   = math_max(calculatedVelY, -18)
                    local fallingYFactor = fallSpeed * 0.30 * vFactor
                    verticalShift     = vec3New(0, fallingYFactor, 0)
                else
                    local gravityEffect = 0.5 * workspace_Gravity * math_pow(vFactor, 2)
                    local pY            = (calculatedVelY * vFactor) - gravityEffect
                    verticalShift       = vec3New(0, pY, 0)
                end
            elseif isStairMovement then
                verticalShift = vec3New(0, calculatedVelY * vFactor, 0)
            end
        end
    end

    if horizontalShift.Magnitude > 8.5 then horizontalShift = horizontalShift.Unit * 8.5 end
    if verticalShift.Magnitude   > 6.0 then verticalShift   = verticalShift.Unit   * 6.0 end

    local finalPredNoY       = vec3New(targetPosition.X + horizontalShift.X, targetPosition.Y, targetPosition.Z + horizontalShift.Z)
    local minPredNoY         = vec3New(targetPosition.X + horizontalShift.X * 0.4, targetPosition.Y, targetPosition.Z + horizontalShift.Z * 0.4)
    local finalPredWithY     = targetPosition + horizontalShift + verticalShift
    local predXYExaggerated  = targetPosition + (horizontalShift * 1.8) + verticalShift

    local LEAD_TIME_VISUAL_MULT  = 4.2
    local LEAD_TIME_VISUAL_CLAMP = 16

    local rawVisualY  = math_clamp(verticalShift.Y * LEAD_TIME_VISUAL_MULT, -LEAD_TIME_VISUAL_CLAMP, LEAD_TIME_VISUAL_CLAMP)
    local yLerpAlpha  = math_clamp(14 * activeDT, 0.10, 0.35)
    smoothedVisualY   = smoothedVisualY + (rawVisualY - smoothedVisualY) * yLerpAlpha
    local finalLeadPredX = targetPosition + (horizontalShift * LEAD_TIME_VISUAL_MULT) + vec3New(0, smoothedVisualY, 0)

    local floorY = getFloorHeight(hrp, targetChar)
    if floorY then
        local minAllowedY = floorY + (hrp.Size.Y * 0.5) + 0.15
        if finalPredWithY.Y    < minAllowedY then finalPredWithY    = vec3New(finalPredWithY.X,    minAllowedY, finalPredWithY.Z)    end
        if predXYExaggerated.Y < minAllowedY then predXYExaggerated = vec3New(predXYExaggerated.X, minAllowedY, predXYExaggerated.Z) end
        if finalLeadPredX.Y    < minAllowedY then finalLeadPredX    = vec3New(finalLeadPredX.X,    minAllowedY, finalLeadPredX.Z)    end
    end

    return finalPredWithY, finalPredNoY, minPredNoY, predXYExaggerated, finalLeadPredX
end

-- ═══════════════════════════════════════════════════════════════════════════
-- 📊 TRACERS RENDER SETUP
-- ═══════════════════════════════════════════════════════════════════════════
local MinPredictionLine  = Drawing.new("Line")
MinPredictionLine.Color  = color3RGB(4,0,220); MinPredictionLine.Thickness  = 2.0 * BASE_LINE_SCALE; MinPredictionLine.Transparency  = 1.0; MinPredictionLine.ZIndex  = 5

local PredictionLine     = Drawing.new("Line")
PredictionLine.Color     = color3RGB(255,35,35); PredictionLine.Thickness     = 2.0 * BASE_LINE_SCALE; PredictionLine.Transparency     = 1.0; PredictionLine.ZIndex     = 10

local LeadTimeLine       = Drawing.new("Line")
LeadTimeLine.Color       = color3RGB(35,255,35); LeadTimeLine.Thickness       = 1.8 * BASE_LINE_SCALE; LeadTimeLine.Transparency       = 1.0; LeadTimeLine.ZIndex       = 7

local LeadTimePredLine   = Drawing.new("Line")
LeadTimePredLine.Color   = color3RGB(35,255,35); LeadTimePredLine.Thickness   = 1.8 * BASE_LINE_SCALE; LeadTimePredLine.Transparency   = 1.0; LeadTimePredLine.ZIndex   = 8

local ConfirmWallLine    = Drawing.new("Line")
ConfirmWallLine.Color    = color3RGB(0,0,0); ConfirmWallLine.Thickness    = 2.0 * BASE_LINE_SCALE; ConfirmWallLine.Transparency    = 1.0; ConfirmWallLine.ZIndex    = 8

local PredictionXYLine   = Drawing.new("Line")
PredictionXYLine.Color   = color3RGB(170,0,255); PredictionXYLine.Thickness   = 2.0 * BASE_LINE_SCALE; PredictionXYLine.Transparency   = 1.0; PredictionXYLine.ZIndex   = 9

table.insert(_G.KillerHubLines, MinPredictionLine)
table.insert(_G.KillerHubLines, PredictionLine)
table.insert(_G.KillerHubLines, LeadTimeLine)
table.insert(_G.KillerHubLines, LeadTimePredLine)
table.insert(_G.KillerHubLines, ConfirmWallLine)
table.insert(_G.KillerHubLines, PredictionXYLine)


local worldToViewport = Camera.WorldToViewportPoint
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
    if workspace.CurrentCamera then
        Camera = workspace.CurrentCamera
        worldToViewport = Camera.WorldToViewportPoint
    end
end)

local function adaptiveLerp(cur, tgt, baseA)
    if not cur then return tgt end
    local dev = (tgt - cur).Magnitude
    if dev <= 1.5 then return cur:Lerp(tgt, baseA) end
    local soft = baseA * math_clamp(3.5 / dev, 0.45, 1.0)
    return cur:Lerp(tgt, soft)
end

local visPredNoY, visMinPredNoY, visPredXYExaggerated, visFinalLeadPredX

local function hideAllLines()
    PredictionLine.Visible   = false
    MinPredictionLine.Visible = false
    LeadTimeLine.Visible     = false
    LeadTimePredLine.Visible = false
    ConfirmWallLine.Visible  = false
    PredictionXYLine.Visible = false
end

-- ═══════════════════════════════════════════════════════════════════════════
-- 🚀 RENDER LOOP
-- ═══════════════════════════════════════════════════════════════════════════
local renderConn = RunService.RenderStepped:Connect(function(dt)
    emaDeltaTime = emaDeltaTime + 0.2 * (dt - emaDeltaTime)

    local useDetect     = Flag("Sheriff_WeaponDetect", false)
    local tracersTable  = Flag("Sheriff_Tracers", EMPTY_TABLE)

    if useDetect and not hasRangedWeaponCached then hideAllLines() visPredNoY = nil return end

    local showRed         = tracersTable["Tracer Prediction"]    == true
    local showBlue        = tracersTable["Min Tracer Prediction"] == true
    local showGreen       = tracersTable["Lead Time"]             == true
    local showLeadPred    = tracersTable["Lead Time Prediction"]  == true
    local showConfirmWall = tracersTable["Confirm wall check"]    == true
    local showXYOffset    = tracersTable["Prediction X/Y offset"] == true

    if not (showRed or showBlue or showGreen or showLeadPred or showConfirmWall or showXYOffset) then
        hideAllLines() visPredNoY = nil return
    end

    local murderer = getMurdererCached()
    if not murderer or not murderer.Character then hideAllLines() visPredNoY = nil return end

    local targetChar        = murderer.Character
    local visualPart, isBlocked = getSmartTargetPart(targetChar)
    handLineIsBlocked       = isBlocked

    local myChar    = LocalPlayer.Character
    local rightHand = myChar and (myChar:FindFirstChild("RightHand") or myChar:FindFirstChild("Right Arm"))

    local viewportSize  = Camera.ViewportSize
    local screenOrigin  = vec2New(viewportSize.X * 0.5, viewportSize.Y)

    if visualPart then
        local _, predNoY, minPredNoY, predXYExaggerated, finalLeadPredX = getPredictedPosition(targetChar, visualPart, dt)

        if predNoY and minPredNoY then
            local tracerLerpAlpha = math_clamp(42 * dt, 0.25, 0.85)
            if not visPredNoY then
                visPredNoY           = predNoY
                visMinPredNoY        = minPredNoY
                visPredXYExaggerated = predXYExaggerated
                visFinalLeadPredX    = finalLeadPredX
            else
                visPredNoY           = adaptiveLerp(visPredNoY, predNoY, tracerLerpAlpha)
                visMinPredNoY        = adaptiveLerp(visMinPredNoY, minPredNoY, tracerLerpAlpha)
                if predXYExaggerated then visPredXYExaggerated = adaptiveLerp(visPredXYExaggerated, predXYExaggerated, tracerLerpAlpha) end
                if finalLeadPredX    then visFinalLeadPredX    = adaptiveLerp(visFinalLeadPredX,    finalLeadPredX,    tracerLerpAlpha) end
            end

            if showBlue then
                local sp, on = worldToViewport(Camera, visMinPredNoY)
                if on then MinPredictionLine.From = screenOrigin; MinPredictionLine.To = vec2New(sp.X, sp.Y); MinPredictionLine.Visible = true
                else MinPredictionLine.Visible = false end
            else MinPredictionLine.Visible = false end

            if showRed then
                local sp, on = worldToViewport(Camera, visPredNoY)
                if on then PredictionLine.From = screenOrigin; PredictionLine.To = vec2New(sp.X, sp.Y); PredictionLine.Visible = true
                else PredictionLine.Visible = false end
            else PredictionLine.Visible = false end

            if showLeadPred and visFinalLeadPredX then
                local sp, on = worldToViewport(Camera, visFinalLeadPredX)
                if on then LeadTimePredLine.From = screenOrigin; LeadTimePredLine.To = vec2New(sp.X, sp.Y); LeadTimePredLine.Visible = true
                else LeadTimePredLine.Visible = false end
            else LeadTimePredLine.Visible = false end

            if showXYOffset and visPredXYExaggerated then
                local sp, on = worldToViewport(Camera, visPredXYExaggerated)
                if on then PredictionXYLine.From = screenOrigin; PredictionXYLine.To = vec2New(sp.X, sp.Y); PredictionXYLine.Visible = true
                else PredictionXYLine.Visible = false end
            else PredictionXYLine.Visible = false end

            if rightHand and showGreen then
                local targetPosForLead = showLeadPred and visFinalLeadPredX or visPredNoY
                if targetPosForLead then
                    local hSp, hOn = worldToViewport(Camera, rightHand.Position)
                    local pSp, pOn = worldToViewport(Camera, targetPosForLead)
                    if hOn and pOn then
                        LeadTimeLine.Color = color3RGB(35,255,35)
                        LeadTimeLine.From  = vec2New(hSp.X, hSp.Y)
                        LeadTimeLine.To    = vec2New(pSp.X, pSp.Y)
                        LeadTimeLine.Visible = true
                    else LeadTimeLine.Visible = false end
                else LeadTimeLine.Visible = false end
            else LeadTimeLine.Visible = false end
        end

        if showConfirmWall and myChar and myChar:FindFirstChild("HumanoidRootPart") then
            local myHrp = myChar.HumanoidRootPart
            local mSp, mOn = worldToViewport(Camera, myHrp.Position)
            local tSp, tOn = worldToViewport(Camera, visualPart.Position)
            if mOn and tOn then
                ConfirmWallLine.From    = vec2New(mSp.X, mSp.Y)
                ConfirmWallLine.To      = vec2New(tSp.X, tSp.Y)
                ConfirmWallLine.Color   = isBlocked and color3RGB(0,0,0) or color3RGB(130,35,190)
                ConfirmWallLine.Visible = true
            else ConfirmWallLine.Visible = false end
        else ConfirmWallLine.Visible = false end
    else
        hideAllLines() visPredNoY = nil
    end
end)
KillerHub:AddTask(renderConn)

-- ═══════════════════════════════════════════════════════════════════════════
-- 🎯 CORE SHOOT HANDLER
-- ═══════════════════════════════════════════════════════════════════════════
local executeActualShoot

executeActualShoot = function(targetChar, bestPart)
    local shotType  = Flag("Sheriff_ShotType", "Normal")
    local wallCheck = Flag("Sheriff_WallCheck", true)
    local char      = LocalPlayer.Character
    if not char then return false end

    local gun, _ = getGunLocation()
    if not gun then return false end

    local finalPredictedPos = getPredictedPosition(targetChar, bestPart)
    if finalPredictedPos then
        if wallCheck and shotType ~= "Piercer Bullet" then
            local part, isBlocked = getSmartTargetPart(targetChar)
            if not part or isBlocked or isGunBlocked(finalPredictedPos, targetChar) then
                return false
            end
        end

        autoEquipWeapon()

        local activeGun, _ = getGunLocation()
        if activeGun and activeGun:FindFirstChild("Shoot") then
            local originCFrame = char.HumanoidRootPart and char.HumanoidRootPart.CFrame or Camera.CFrame
            if char:FindFirstChild("HumanoidRootPart") and char.HumanoidRootPart:FindFirstChild("GunRaycastAttachment") then
                originCFrame = char.HumanoidRootPart.GunRaycastAttachment.WorldCFrame
            end

            if shotType == "Piercer Bullet" then
                local velH    = vec3New(smoothedVelocity.X, 0, smoothedVelocity.Z)
                local velMagH = velH.Magnitude

                local rayDir
                if velMagH > 0.8 then
                    rayDir = velH.Unit
                else
                    local shooterHrp = char:FindFirstChild("HumanoidRootPart")
                    local shooterPos = shooterHrp and shooterHrp.Position or Camera.CFrame.Position
                    local toTarget   = finalPredictedPos - shooterPos
                    rayDir = vec3New(toTarget.X, 0, toTarget.Z)
                    if rayDir.Magnitude < 0.01 then
                        local cl = Camera.CFrame.LookVector
                        rayDir = vec3New(cl.X, 0, cl.Z)
                    end
                    if rayDir.Magnitude < 0.01 then rayDir = vec3New(0, 0, 1) end
                    rayDir = rayDir.Unit
                end

                local shooterHrp2 = char:FindFirstChild("HumanoidRootPart")
                local shooterPos2 = shooterHrp2 and shooterHrp2.Position or Camera.CFrame.Position
                local dist        = (finalPredictedPos - shooterPos2).Magnitude

                local velBoost      = math_min(velMagH * 0.06, 1.8)
                local dynamicOffset = math_clamp(1.8 + dist * 0.025 + velBoost, 1.8, 6.5)

                local aState = getAirState(targetChar)
                if aState.time > 0.1 then
                    dynamicOffset = dynamicOffset * (1.0 + math_min(aState.time * 0.35, 0.5))
                end

                local spawnOrigin = finalPredictedPos - (rayDir * dynamicOffset)
                originCFrame      = cframeNew(spawnOrigin, finalPredictedPos)
            end

            -- ⚑ ÚNICO LUGAR donde se setea lastShotTimestamp
            activeGun.Shoot:FireServer(originCFrame, cframeNew(finalPredictedPos))
            lastShotTimestamp = os_clock()

            if Flag("Sheriff_UnEquipGun", false) then
                task.delay(0.22, autoUnequipWeapon)
            end

            return true
        end
    end
    return false
end

-- ═══════════════════════════════════════════════════════════════════════════
-- ⏳ WAIT FOR SIGHT — sin "RELOAD" en el label, sin false positive
-- ═══════════════════════════════════════════════════════════════════════════
local function startWaitingForSight(initialTarget)
    resetWaitState()

    local gun, _ = getGunLocation()
    if not gun then return end

    -- ─── Guard: si el botón fue apretado MIENTRAS se recargaba (falso positivo),
    --     y el arma AÚN no está lista, no arrancar el wait — no hubo disparo real.
    if wasRecentManualShot() and not isGunReadyToShoot() then
        -- El usuario apretó durante el reload; no hay nada que esperar
        return
    end

    isWaitingForSight = true

    if DecalTexture then
        TweenService:Create(DecalTexture, tweenInfoFast, {
            Position = udim2New(0.5, 0, 0.28, 0),
            Size     = udim2New(0.38, 0, 0.38, 0)
        }):Play()
    end
    if Label then
        TweenService:Create(Label, tweenInfoFast, {
            Position = udim2New(0, 0, 0.52, 0),
            Size     = udim2New(1, 0, 0.2, 0)
        }):Play()
        Label.Text       = "WAITING..."
        Label.TextColor3 = color3RGB(255, 50, 50)
    end

    local maxWaitTime    = Flag("Sheriff_WaitTime", 15)
    local startTime      = os_clock()
    local lostSightCounter = 0
    local sightTimeAcc   = 0

    waitSightThread = task.spawn(function()
        while isWaitingForSight do
            local currentGun, _ = getGunLocation()
            if not currentGun then resetWaitState() break end

            local elapsed   = os_clock() - startTime
            local remaining = maxWaitTime - elapsed
            if remaining <= 0 then resetWaitState() break end

            -- Label: sólo el tiempo restante del wait. Nada de "RELOAD".
            if SubLabel then
                SubLabel.Text = string.format("%.1fs", math_max(0, remaining))
            end

            local murderer = getMurdererCached()
            if not murderer or not murderer.Character then
                lostSightCounter = lostSightCounter + 0.016
                sightTimeAcc     = 0
                if lostSightCounter > 0.15 then resetWaitState() break end
            else
                local targetChar = murderer.Character
                local hum = targetChar:FindFirstChildOfClass("Humanoid")
                if not hum or hum.Health <= 0 then resetWaitState() break end

                local shotType            = Flag("Sheriff_ShotType", "Normal")
                local bestPart, isBlocked = getSmartTargetPart(targetChar)
                local isClearSight        = bestPart and (not isBlocked or shotType == "Piercer Bullet")

                -- Disparar sólo cuando LOS Y cooldown se cumplen simultáneamente
                if isClearSight and isGunReadyToShoot(currentGun) then
                    lostSightCounter = 0
                    sightTimeAcc     = sightTimeAcc + 0.016
                    if sightTimeAcc >= 0.035 then
                        local shotFired = executeActualShoot(targetChar, bestPart)
                        if shotFired then resetWaitState() break end
                    end
                else
                    -- Si sólo falta el reload: esperar en silencio, timer sigue corriendo
                    lostSightCounter = 0
                    sightTimeAcc     = 0
                end
            end

            RunService.RenderStepped:Wait()
        end
    end)
end

local function fireAtMurdererDirectly()
    local cancelOnClick = Flag("Sheriff_CancelOnClick", false)

    if isWaitingForSight then
        if cancelOnClick then resetWaitState() end
        return
    end

    -- Marcar intento manual ANTES de todo
    lastManualShotTime = os_clock()

    local gun, _ = getGunLocation()
    if not gun then return end

    local shotType    = Flag("Sheriff_ShotType", "Normal")
    local wallCheck   = Flag("Sheriff_WallCheck", true)
    local waitSight   = Flag("Sheriff_WaitSight", false)

    local murderer = getMurdererCached()
    if not murderer or not murderer.Character then return end

    local targetChar          = murderer.Character
    local bestPart, isBlocked = getSmartTargetPart(targetChar)
    local allowWaitSight      = waitSight and (shotType ~= "Piercer Bullet")

    if not isGunReadyToShoot(gun) then
        if allowWaitSight then startWaitingForSight(targetChar) end
        return
    end

    if wallCheck and isBlocked and shotType ~= "Piercer Bullet" then
        if allowWaitSight then startWaitingForSight(targetChar) end
        return
    end

    if bestPart then executeActualShoot(targetChar, bestPart) end
end

-- ═══════════════════════════════════════════════════════════════════════════
-- 🤖 AUTO SHOOT ENGINE
-- ═══════════════════════════════════════════════════════════════════════════
local lastAutoShootTime = 0
local autoShootConn = RunService.Heartbeat:Connect(function()
    if not Flag("Sheriff_AutoShoot", false) then return end
    local now = os_clock()
    if now - lastAutoShootTime < 0.18 then return end

    local gun, _ = getGunLocation()
    if not gun then return end
    if not isGunReadyToShoot(gun) then return end

    local murderer = getMurdererCached()
    if not murderer or not murderer.Character then return end
    local targetChar = murderer.Character

    local autoType = Flag("Sheriff_AutoShootType", "Murder visible")
    if autoType == "Knife visible" then
        local knifeEquipped = false
        for _, item in pairs(targetChar:GetChildren()) do
            if isMeleeWeapon(item) then knifeEquipped = true break end
        end
        if not knifeEquipped then return end
    end

    local bestPart, _ = getSmartTargetPart(targetChar)
    if bestPart and isStrictlyVisible(targetChar, bestPart) then
        lastAutoShootTime = now
        fireAtMurdererDirectly()
    end
end)
KillerHub:AddTask(autoShootConn)

-- ═══════════════════════════════════════════════════════════════════════════
-- ⌨️ KEYBINDS
-- ═══════════════════════════════════════════════════════════════════════════
local function safeGetEnum(enumType, name)
    local ok, result = pcall(function() return enumType[name] end)
    return ok and result or nil
end

local inputConn = UserInputService.InputBegan:Connect(function(input, gameProcessed)
    if gameProcessed then return end
    local targetKeyName = Flag("Sheriff_ShootKey", "F")
    local kc  = safeGetEnum(Enum.KeyCode,       targetKeyName)
    local uit = safeGetEnum(Enum.UserInputType,  targetKeyName)
    if (kc and input.KeyCode == kc) or (uit and input.UserInputType == uit) then
        task.spawn(fireAtMurdererDirectly)
    end
end)
KillerHub:AddTask(inputConn)

-- ═══════════════════════════════════════════════════════════════════════════
-- 🎨 MOBILE GUI
-- ═══════════════════════════════════════════════════════════════════════════
local POS_FILE = "KillerHub_ButtonPos.txt"
local function loadButtonPosition()
    if isfile and readfile and isfile(POS_FILE) then
        local ok, result = pcall(function() return HttpService:JSONDecode(readfile(POS_FILE)) end)
        if ok and type(result) == "table" and result.X and result.Y then
            return udim2New(result.X, 0, result.Y, 0)
        end
    end
    if getgenv().__KillerHub_ButtonPos then return getgenv().__KillerHub_ButtonPos end
    return udim2New(0.7, 0, 0.6, 0)
end

local function saveButtonPosition(pos)
    getgenv().__KillerHub_ButtonPos = pos
    if writefile then
        pcall(function() writefile(POS_FILE, HttpService:JSONEncode({X = pos.X.Scale, Y = pos.Y.Scale})) end)
    end
end

local VoidGui = Instance.new("ScreenGui")
VoidGui.Name = "KillerHub_SheriffGui"; VoidGui.ResetOnSpawn = false; VoidGui.Parent = game:GetService("CoreGui")
KillerHub:AddTask(VoidGui)

local btnSize = 95
if Flag("Sheriff_CustomBtnSize", false) then btnSize = Flag("Sheriff_BtnSize", 95) end

local ShootButton = Instance.new("ImageButton")
ShootButton.Name                 = "ShootButton"
ShootButton.Size                 = udim2New(0, btnSize, 0, btnSize)
ShootButton.Position             = loadButtonPosition()
ShootButton.BackgroundColor3     = color3RGB(15, 6, 26)
ShootButton.BackgroundTransparency = 0.05
ShootButton.BorderSizePixel      = 0
ShootButton.AutoButtonColor      = false
ShootButton.ClipsDescendants     = true
ShootButton.Parent               = VoidGui

cachedScreenGui   = VoidGui
cachedShootButton = ShootButton

local Corner = Instance.new("UICorner")
Corner.CornerRadius = UDim.new(0.28, 0); Corner.Parent = ShootButton

local GlowOverlay = Instance.new("Frame")
GlowOverlay.Size = udim2New(1,0,1,0); GlowOverlay.BackgroundTransparency = 1; GlowOverlay.ZIndex = ShootButton.ZIndex + 1; GlowOverlay.Parent = ShootButton

local GlowCorner = Instance.new("UICorner")
GlowCorner.CornerRadius = UDim.new(0.28, 0); GlowCorner.Parent = GlowOverlay

local UiGradient = Instance.new("UIGradient")
UiGradient.Color = ColorSequence.new({
    ColorSequenceKeypoint.new(0,   color3RGB(24, 8, 43)),
    ColorSequenceKeypoint.new(0.5, color3RGB(131, 46, 222)),
    ColorSequenceKeypoint.new(1,   color3RGB(24, 8, 43))
})
UiGradient.Offset   = vec2New(0, 0); UiGradient.Rotation = 0; UiGradient.Parent = GlowOverlay

local tweenRot = TweenService:Create(UiGradient, TweenInfo.new(3, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1), {Rotation = 360})
tweenRot:Play()
KillerHub:AddTask(tweenRot)

DecalTexture = Instance.new("ImageLabel")
DecalTexture.Name               = "CrosshairDecal"
DecalTexture.Size               = udim2New(0.38, 0, 0.38, 0)
DecalTexture.AnchorPoint        = vec2New(0.5, 0.5)
DecalTexture.Position           = udim2New(0.5, 0, 0.44, 0)
DecalTexture.BackgroundTransparency = 1
DecalTexture.Image              = "rbxassetid://125754446555599"
DecalTexture.ZIndex             = ShootButton.ZIndex + 2; DecalTexture.Parent = ShootButton

local tiLoop   = TweenInfo.new(0.80, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
local rotAnim  = TweenService:Create(DecalTexture, tiLoop, {Rotation = 360})
rotAnim:Play()
KillerHub:AddTask(rotAnim)

Label = Instance.new("TextLabel")
Label.Name                = "ShootLabel"
Label.Size                = udim2New(1, 0, 0.2, 0)
Label.Position            = udim2New(0, 0, 0.75, 0)
Label.BackgroundTransparency = 1
Label.Text                = "SHOOT"
Label.TextColor3          = color3RGB(255, 255, 255)
Label.TextSize            = 14
Label.Font                = Enum.Font.GothamBold
Label.TextScaled          = true
Label.ZIndex              = ShootButton.ZIndex + 2; Label.Parent = ShootButton

local LabelConstraint = Instance.new("UITextSizeConstraint")
LabelConstraint.MaxTextSize = 15; LabelConstraint.MinTextSize = 8; LabelConstraint.Parent = Label

SubLabel = Instance.new("TextLabel")
SubLabel.Name                = "SubTimerLabel"
SubLabel.Size                = udim2New(1, 0, 0.18, 0)
SubLabel.Position            = udim2New(0, 0, 0.74, 0)
SubLabel.BackgroundTransparency = 1
SubLabel.Text                = ""
SubLabel.TextColor3          = color3RGB(255, 255, 255)
SubLabel.TextSize            = 12
SubLabel.Font                = Enum.Font.GothamBold
SubLabel.TextScaled          = true
SubLabel.ZIndex              = ShootButton.ZIndex + 2; SubLabel.Parent = ShootButton

local SubConstraint = Instance.new("UITextSizeConstraint")
SubConstraint.MaxTextSize = 13; SubConstraint.MinTextSize = 7; SubConstraint.Parent = SubLabel

checkWeaponVisibility()

local dragging, dragInput, dragStart, startPos
KillerHub:AddTask(ShootButton.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        TweenService:Create(GlowOverlay, TweenInfo.new(0.01, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {BackgroundTransparency = 0.02}):Play()
        task.spawn(fireAtMurdererDirectly)

        if not Flag("Sheriff_LockBtnPos", false) then
            dragging = true; dragStart = input.Position; startPos = ShootButton.Position
            local cChanged
            cChanged = input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    dragging = false
                    cChanged:Disconnect()
                    saveButtonPosition(ShootButton.Position)
                end
            end)
        end
    end
end))

KillerHub:AddTask(ShootButton.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        TweenService:Create(GlowOverlay, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {BackgroundTransparency = 1}):Play()
        if dragging then dragging = false saveButtonPosition(ShootButton.Position) end
    end
end))

KillerHub:AddTask(ShootButton.InputChanged:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
        dragInput = input
    end
end))

KillerHub:AddTask(UserInputService.InputChanged:Connect(function(input)
    if input == dragInput and dragging and not Flag("Sheriff_LockBtnPos", false) then
        local delta = input.Position - dragStart
        ShootButton.Position = udim2New(
            startPos.X.Scale + (delta.X / Camera.ViewportSize.X), 0,
            startPos.Y.Scale + (delta.Y / Camera.ViewportSize.Y), 0
        )
    end
end))

-- ═══════════════════════════════════════════════════════════════════════════
-- 🎯 SILENT AIM HOOKS
-- ═══════════════════════════════════════════════════════════════════════════
local WeaponService   = nil
local ClientServices  = ReplicatedStorage:FindFirstChild("ClientServices") or ReplicatedStorage:FindFirstChild("Services")
if ClientServices then
    local ws = ClientServices:FindFirstChild("WeaponService") or ClientServices:FindFirstChild("GunService")
    if ws and ws:IsA("ModuleScript") then pcall(function() WeaponService = require(ws) end) end
end

if not WeaponService then
    local descendants = ReplicatedStorage:GetDescendants()
    for i = 1, #descendants do
        local obj = descendants[i]
        if obj:IsA("ModuleScript") then
            local n = obj.Name:lower()
            if n:find("weapon") or n:find("gun") or n:find("shoot") or n:find("tool") then
                local success, mod = pcall(require, obj)
                if success and type(mod) == "table" and (mod.GetTargetPosition or mod.GetMouseTargetCFrame) then
                    WeaponService = mod
                    break
                end
            end
        end
    end
end

if WeaponService then
    local oldGetTargetPosition    = WeaponService.GetTargetPosition
    local oldGetMouseTargetCFrame = WeaponService.GetMouseTargetCFrame
    local lastHookCallTime        = os_clock()
    local frameCachedTime         = 0
    local frameCachedCF           = nil

    local function getPredictedTargetCFrame(customDelta)
        local currentTime = os_clock()
        if currentTime == frameCachedTime then return frameCachedCF end

        local silentAim  = Flag("Sheriff_SilentAim", false)
        if not silentAim then frameCachedTime = currentTime; frameCachedCF = nil; return nil end

        local shotType   = Flag("Sheriff_ShotType", "Normal")
        local useDetect  = Flag("Sheriff_WeaponDetect", false)

        if useDetect and not hasRangedWeaponCached then
            frameCachedTime = currentTime; frameCachedCF = nil; return nil
        end

        local gun, _ = getGunLocation()
        if useDetect and not gun then frameCachedTime = currentTime; frameCachedCF = nil; return nil end

        local murderer = getMurdererCached()
        if not murderer or not murderer.Character then frameCachedTime = currentTime; frameCachedCF = nil; return nil end

        local bestPart, isBlocked = getSmartTargetPart(murderer.Character)
        if not bestPart or (isBlocked and shotType ~= "Piercer Bullet") then
            frameCachedTime = currentTime; frameCachedCF = nil; return nil
        end

        local dt             = customDelta or math_clamp(currentTime - lastHookCallTime, 0.008, 0.033)
        lastHookCallTime     = currentTime

        local finalPredictedPos = getPredictedPosition(murderer.Character, bestPart, dt)
        frameCachedCF  = finalPredictedPos and cframeNew(finalPredictedPos) or nil
        frameCachedTime = currentTime
        return frameCachedCF
    end

    if oldGetTargetPosition then
        WeaponService.GetTargetPosition = function(self, ...)
            local targetCF = getPredictedTargetCFrame()
            return targetCF or oldGetTargetPosition(self, ...)
        end
    end

    if oldGetMouseTargetCFrame then
        WeaponService.GetMouseTargetCFrame = function(self, ...)
            local targetCF = getPredictedTargetCFrame()
            return targetCF or oldGetMouseTargetCFrame(self, ...)
        end
    end
end

-- ═══════════════════════════════════════════════════════════════════════════
-- 🚀 MÓDULO EXTRA (FLICK & TARGET SELECTION)
-- ═══════════════════════════════════════════════════════════════════════════
task.spawn(function()
    task.wait(0.1)

    local TabSheriffObj  = KillerHub:GetTab("Sheriff")
    local PageOthersObj  = TabSheriffObj and TabSheriffObj:GetPage("Others")
    if not PageOthersObj then return end

    PageOthersObj:CreateSection("Flick Shoot")
    PageOthersObj:CreateToggle("Sheriff_FlickShoot",    "Flick Shoot",       function() end)
    PageOthersObj:CreateToggle("Sheriff_AutoShiftLock", "Auto Shift Lock",   function() end)

    local PlayerScripts  = LocalPlayer:WaitForChild("PlayerScripts", 2)
    local PlayerModule   = PlayerScripts and PlayerScripts:FindFirstChild("PlayerModule")

    local function isShiftLockEnabled()
        if PlayerModule then
            local success, cameraModule = pcall(function() return require(PlayerModule).cameras end)
            if success and cameraModule and cameraModule.activeMouseLockController then
                return cameraModule.activeMouseLockController.isMouseLocked == true
            end
        end
        return UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter
    end

    local function forceEnableShiftLock()
        if PlayerModule then
            local success, cameraModule = pcall(function() return require(PlayerModule).cameras end)
            if success and cameraModule and cameraModule.activeMouseLockController then
                if not cameraModule.activeMouseLockController.isMouseLocked then
                    cameraModule.activeMouseLockController:OnMouseLockToggled()
                end
            end
        end
    end

    local isFlicking = false
    local function performFlickAnimation(targetPos)
        if isFlicking then return end
        if Flag("Sheriff_AutoShiftLock", false) then forceEnableShiftLock() end
        if not isShiftLockEnabled() then return end

        isFlicking = true
        local originalCamCF = Camera.CFrame
        local targetCamCF   = cframeNew(Camera.CFrame.Position, targetPos)

        local flickInTween = TweenService:Create(Camera,
            TweenInfo.new(0.09, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
            {CFrame = targetCamCF})
        flickInTween:Play()
        flickInTween.Completed:Wait()

        local flickOutTween = TweenService:Create(Camera,
            TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
            {CFrame = originalCamCF})
        flickOutTween:Play()
        flickOutTween.Completed:Wait()

        isFlicking = false
    end

    local baseExecuteShoot = executeActualShoot
    executeActualShoot = function(targetChar, bestPart)
        if Flag("Sheriff_FlickShoot", false) and targetChar and bestPart then
            local targetPos = bestPart.Position
            task.spawn(function() performFlickAnimation(targetPos) end)
        end
        return baseExecuteShoot(targetChar, bestPart)
    end

    PageOthersObj:CreateSection("Target Selection")

    local customTargetEnabled = false
    local selectedPlayerName  = "None"
    local cachedTargetPlayer  = nil
    local lastTargetCheck     = 0

    PageOthersObj:CreateToggle("Sheriff_ShootPlayers", "Shoot Players", function(estado)
        customTargetEnabled = estado
        if not estado then cachedTargetPlayer = nil end
    end, false)

    local targetDropdown = PageOthersObj:CreateDropdown(
        "Sheriff_SelectedPlayer", "Select Player Target", {"None"},
        function(sel)
            selectedPlayerName  = sel
            cachedTargetPlayer  = (sel ~= "None") and Players:FindFirstChild(sel) or nil
        end, "None"
    )

    targetDropdown:BindToDynamicList(function()
        local list = {"None"}
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LocalPlayer then table.insert(list, p.Name) end
        end
        return list
    end, 3)

    Players.PlayerRemoving:Connect(function(plr)
        if plr.Name == selectedPlayerName then
            selectedPlayerName = "None"
            cachedTargetPlayer = nil
        end
    end)

    local baseGetMurderer = getMurderer
    getMurderer = function()
        if customTargetEnabled and selectedPlayerName ~= "None" then
            local now = os_clock()
            if not cachedTargetPlayer or not cachedTargetPlayer.Parent or (now - lastTargetCheck > 0.1) then
                lastTargetCheck    = now
                cachedTargetPlayer = Players:FindFirstChild(selectedPlayerName)
            end

            if cachedTargetPlayer then
                local char = cachedTargetPlayer.Character
                if char then
                    local hum    = char:FindFirstChildOfClass("Humanoid")
                    local hrp    = char:FindFirstChild("HumanoidRootPart")
                    local isDead = (hum and hum.Health <= 0) or (playerDeadStatus[selectedPlayerName] == true)
                    if not isDead and hrp then
                        setTarget(cachedTargetPlayer)
                        return cachedTargetPlayer
                    end
                end
            end
        end
        return baseGetMurderer()
    end
end)

return KillerHub
