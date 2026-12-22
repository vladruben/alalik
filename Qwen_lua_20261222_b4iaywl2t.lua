--!nocheck
-- ═══════════════════════════════════════════════════════════════
--  Barbara Combat Runtime — Empoeirados (Русская версия)
--  Silent Aim + No Spread + No Recoil + Prediction + ESP
-- ═══════════════════════════════════════════════════════════════

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local localPlayer = Players.LocalPlayer

assert(game.GameId == 121030991128752, "⚠ Скрипт создан только для Empoeirados!")

-- ═══════════════════════════════════════════════════════════════
--  Runtime система (управление жизненным циклом)
-- ═══════════════════════════════════════════════════════════════
local previous = _G.__BarbaraCombatRuntime
if previous and previous.cleanup then
    previous.cleanup()
end

local active = true
local cleanups = {}
local runtime = {gameRef = game}

function runtime.alive()
    return active
end

function runtime.onCleanup(callback)
    table.insert(cleanups, callback)
end

function runtime.connect(signal, callback)
    local connection = signal:Connect(callback)
    runtime.onCleanup(function()
        connection:Disconnect()
    end)
    return connection
end

function runtime.override(target, key, replacement)
    local original = target[key]
    target[key] = replacement
    runtime.onCleanup(function()
        if runtime.gameRef == game and target[key] == replacement then
            target[key] = original
        end
    end)
end

function runtime.cleanup()
    if not active then return end
    active = false
    for index = #cleanups, 1, -1 do
        local ok, err = pcall(cleanups[index])
        if not ok then
            warn("Barbara: ошибка очистки — " .. tostring(err))
        end
    end
    if _G.__BarbaraCombatRuntime == runtime then
        _G.__BarbaraCombatRuntime = nil
    end
end

_G.__BarbaraCombatRuntime = runtime

-- ═══════════════════════════════════════════════════════════════
--  Загрузка контроллеров
-- ═══════════════════════════════════════════════════════════════
local controllers = localPlayer:WaitForChild("PlayerScripts"):WaitForChild("Controllers")
local State = require(controllers:WaitForChild("State"))
local Camera = require(controllers:WaitForChild("Camera"))
local Ballistics = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Ballistics"))

-- ═══════════════════════════════════════════════════════════════
--  Настройки (расширенные с ESP)
-- ═══════════════════════════════════════════════════════════════
local settings = {
    -- Бой
    silentAim = true,
    noSpread = true,
    noRecoil = true,
    prediction = true,
    fovRadius = 150,
    showFov = true,
    maxDistance = 500,
    
    -- ESP
    espEnabled = true,
    espBoxes = true,
    espNames = true,
    espHealth = true,
    espDistance = true,
    espTracers = false,
    espMaxDistance = 1000,
}

-- ═══════════════════════════════════════════════════════════════
--  Система друзей
-- ═══════════════════════════════════════════════════════════════
local friendStatus = {}
local function refreshFriend(player)
    if player == localPlayer then return end
    friendStatus[player] = nil
    task.spawn(function()
        local ok, isFriend = pcall(localPlayer.IsFriendsWith, localPlayer, player.UserId)
        if runtime.alive() and player.Parent == Players then
            friendStatus[player] = ok and isFriend or nil
        end
    end)
end

for _, player in Players:GetPlayers() do
    refreshFriend(player)
end
runtime.connect(Players.PlayerAdded, refreshFriend)
runtime.connect(Players.PlayerRemoving, function(player)
    friendStatus[player] = nil
end)

-- ═══════════════════════════════════════════════════════════════
--  Raycast параметры
-- ═══════════════════════════════════════════════════════════════
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

-- ═══════════════════════════════════════════════════════════════
--  Функции прицеливания
-- ═══════════════════════════════════════════════════════════════
local function targetPoint(part, origin)
    local point = part.Position
    local weapon = State.Weapon
    local spec = weapon and weapon.Spec
    
    if settings.prediction and spec and spec.Mode ~= "Hitscan" 
        and type(spec.Velocity) == "number" and spec.Velocity > 0 then
        local flightTime = (point - origin).Magnitude / spec.Velocity
        point += part.AssemblyLinearVelocity * flightTime
        local gravity = type(spec.Gravity) == "number" and spec.Gravity or workspace.Gravity
        point += Vector3.new(0, 0.5 * gravity * flightTime * flightTime, 0)
    end
    
    return point
end

local function pickTarget(origin)
    local camera = workspace.CurrentCamera
    if not camera then return nil end
    
    local center = camera.ViewportSize * 0.5
    local bestPoint = nil
    local bestScreenDistance = settings.fovRadius
    local bestDistance = math.huge
    
    local weapon = State.Weapon
    local weaponRange = weapon and type(weapon.Range) == "number" and weapon.Range > 0 
        and weapon.Range or math.huge
    local range = math.min(settings.maxDistance, weaponRange)
    
    rayParams.FilterDescendantsInstances = {localPlayer.Character}
    
    for _, player in Players:GetPlayers() do
        if player ~= localPlayer and friendStatus[player] == false then
            local character = player.Character
            local humanoid = character and character:FindFirstChildOfClass("Humanoid")
            local part = character and (character:FindFirstChild("Head") 
                or character:FindFirstChild("HumanoidRootPart"))
            
            if humanoid and humanoid.Health > 0 and part and part:IsA("BasePart") then
                local projected, onScreen = camera:WorldToViewportPoint(part.Position)
                local screenDistance = (Vector2.new(projected.X, projected.Y) - center).Magnitude
                
                if onScreen and projected.Z > 0 and screenDistance <= bestScreenDistance then
                    local point = targetPoint(part, origin)
                    local delta = point - origin
                    local distance = delta.Magnitude
                    
                    if distance > 0.05 and distance <= range then
                        local hit = workspace:Raycast(origin, part.Position - origin, rayParams)
                        if hit and hit.Instance:IsDescendantOf(character) 
                            and (screenDistance < bestScreenDistance or distance < bestDistance) then
                            bestPoint = point
                            bestScreenDistance = screenDistance
                            bestDistance = distance
                        end
                    end
                end
            end
        end
    end
    
    return bestPoint
end

-- ═══════════════════════════════════════════════════════════════
--  Переопределение Ballistics (Silent Aim / No Spread / No Recoil)
-- ═══════════════════════════════════════════════════════════════
local originalSpreadDirection = Ballistics.spreadDirection
runtime.override(Ballistics, "spreadDirection", function(direction, spread, seed)
    if settings.silentAim and State.Weapon then
        local origin = State.ShotOrigin or State.Muzzle
        if typeof(origin) == "Vector3" then
            local point = pickTarget(origin)
            if point then
                return (point - origin).Unit
            end
        end
    end
    if settings.noSpread then
        return direction
    end
    return originalSpreadDirection(direction, spread, seed)
end)

local originalRecoilKick = Ballistics.recoilKick
runtime.override(Ballistics, "recoilKick", function(...)
    if settings.noRecoil then
        return Vector2.zero
    end
    return originalRecoilKick(...)
end)

local originalAddRecoil = Camera.addRecoil
runtime.override(Camera, "addRecoil", function(...)
    if settings.noRecoil then return nil end
    return originalAddRecoil(...)
end)

local originalCameraKick = Camera.kick
runtime.override(Camera, "kick", function(...)
    if settings.noRecoil then return nil end
    return originalCameraKick(...)
end)

-- ═══════════════════════════════════════════════════════════════
--  Загрузка Fluent UI
-- ═══════════════════════════════════════════════════════════════
local fluentSource = game:HttpGet("https://github.com/dawid-scripts/Fluent/releases/latest/download/main.lua")
local fluentChunk, compileError = loadstring(fluentSource)
assert(fluentChunk, compileError)
local Fluent = fluentChunk()

-- ═══════════════════════════════════════════════════════════════
--  Создание окна (русский интерфейс)
-- ═══════════════════════════════════════════════════════════════
local Window = Fluent:CreateWindow({
    Title = "Barbara",
    SubTitle = "Empoeirados • Combat",
    TabWidth = 160,
    Size = UDim2.fromOffset(580, 460),
    Acrylic = true,
    Theme = "Dark",
    MinimizeKey = Enum.KeyCode.LeftControl,
})

-- ═══════════════════════════════════════════════════════════════
--  FOV круг
-- ═══════════════════════════════════════════════════════════════
local fovCircle = Drawing.new("Circle")
fovCircle.Radius = settings.fovRadius
fovCircle.Color = Color3.fromRGB(80, 190, 255)
fovCircle.Thickness = 2
fovCircle.Filled = false
fovCircle.Transparency = 1
fovCircle.Visible = false

runtime.onCleanup(function()
    fovCircle:Remove()
    Fluent:Destroy()
end)

runtime.connect(RunService.RenderStepped, function()
    local camera = workspace.CurrentCamera
    if camera then
        fovCircle.Position = camera.ViewportSize * 0.5
        fovCircle.Radius = settings.fovRadius
        fovCircle.Visible = settings.silentAim and settings.showFov
    else
        fovCircle.Visible = false
    end
end)

-- ═══════════════════════════════════════════════════════════════
--  ESP система
-- ═══════════════════════════════════════════════════════════════
local espDrawings = {}

local function createESP(player)
    if espDrawings[player] then return end
    
    local box = Drawing.new("Square")
    box.Thickness = 1
    box.Filled = false
    box.Color = Color3.fromRGB(255, 255, 255)
    box.Visible = false
    
    local name = Drawing.new("Text")
    name.Size = 13
    name.Font = 2
    name.Center = true
    name.Outline = true
    name.Color = Color3.fromRGB(255, 255, 255)
    name.Visible = false
    
    local health = Drawing.new("Text")
    health.Size = 12
    health.Font = 2
    health.Center = true
    health.Outline = true
    health.Color = Color3.fromRGB(0, 255, 0)
    health.Visible = false
    
    local distance = Drawing.new("Text")
    distance.Size = 11
    distance.Font = 2
    distance.Center = true
    distance.Outline = true
    distance.Color = Color3.fromRGB(200, 200, 200)
    distance.Visible = false
    
    local tracer = Drawing.new("Line")
    tracer.Thickness = 1
    tracer.Color = Color3.fromRGB(255, 255, 255)
    tracer.Visible = false
    
    espDrawings[player] = {
        Box = box,
        Name = name,
        Health = health,
        Distance = distance,
        Tracer = tracer
    }
end

local function removeESP(player)
    local esp = espDrawings[player]
    if esp then
        pcall(function() esp.Box:Remove() end)
        pcall(function() esp.Name:Remove() end)
        pcall(function() esp.Health:Remove() end)
        pcall(function() esp.Distance:Remove() end)
        pcall(function() esp.Tracer:Remove() end)
        espDrawings[player] = nil
    end
end

for _, player in Players:GetPlayers() do
    if player ~= localPlayer then
        createESP(player)
    end
end

runtime.connect(Players.PlayerAdded, function(player)
    if player ~= localPlayer then
        createESP(player)
    end
end)

runtime.connect(Players.PlayerRemoving, removeESP)

runtime.connect(RunService.RenderStepped, function()
    if not settings.espEnabled then
        for _, esp in pairs(espDrawings) do
            esp.Box.Visible = false
            esp.Name.Visible = false
            esp.Health.Visible = false
            esp.Distance.Visible = false
            esp.Tracer.Visible = false
        end
        return
    end
    
    local camera = workspace.CurrentCamera
    local myChar = localPlayer.Character
    local myRoot = myChar and myChar:FindFirstChild("HumanoidRootPart")
    
    if not myRoot then return end
    
    for player, esp in pairs(espDrawings) do
        local char = player.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        local head = char and char:FindFirstChild("Head")
        local humanoid = char and char:FindFirstChildOfClass("Humanoid")
        
        if char and root and head and humanoid and humanoid.Health > 0 then
            local dist = (root.Position - myRoot.Position).Magnitude
            
            if dist <= settings.espMaxDistance then
                local rootPos, onScreen = camera:WorldToViewportPoint(root.Position)
                local headPos = camera:WorldToViewportPoint(head.Position)
                
                if onScreen and rootPos.Z > 0 then
                    local height = math.abs(headPos.Y - rootPos.Y)
                    local width = height * 0.5
                    local topY = math.min(headPos.Y, rootPos.Y)
                    local topLeft = Vector2.new(rootPos.X - width * 0.5, topY)
                    
                    -- Box
                    if settings.espBoxes then
                        esp.Box.Visible = true
                        esp.Box.Size = Vector2.new(width, height)
                        esp.Box.Position = topLeft
                    else
                        esp.Box.Visible = false
                    end
                    
                    -- Name
                    if settings.espNames then
                        esp.Name.Visible = true
                        esp.Name.Text = player.Name
                        esp.Name.Position = Vector2.new(rootPos.X, topY - 15)
                    else
                        esp.Name.Visible = false
                    end
                    
                    -- Health
                    if settings.espHealth then
                        esp.Health.Visible = true
                        esp.Health.Text = math.floor(humanoid.Health) .. " HP"
                        esp.Health.Position = Vector2.new(rootPos.X, topY + height + 2)
                        
                        local hpRatio = humanoid.Health / humanoid.MaxHealth
                        if hpRatio > 0.6 then
                            esp.Health.Color = Color3.fromRGB(0, 255, 0)
                        elseif hpRatio > 0.3 then
                            esp.Health.Color = Color3.fromRGB(255, 255, 0)
                        else
                            esp.Health.Color = Color3.fromRGB(255, 0, 0)
                        end
                    else
                        esp.Health.Visible = false
                    end
                    
                    -- Distance
                    if settings.espDistance then
                        esp.Distance.Visible = true
                        esp.Distance.Text = math.floor(dist) .. " studs"
                        esp.Distance.Position = Vector2.new(rootPos.X, topY + height + 16)
                    else
                        esp.Distance.Visible = false
                    end
                    
                    -- Tracer
                    if settings.espTracers then
                        esp.Tracer.Visible = true
                        esp.Tracer.From = Vector2.new(camera.ViewportSize.X * 0.5, camera.ViewportSize.Y)
                        esp.Tracer.To = Vector2.new(rootPos.X, rootPos.Y)
                    else
                        esp.Tracer.Visible = false
                    end
                else
                    esp.Box.Visible = false
                    esp.Name.Visible = false
                    esp.Health.Visible = false
                    esp.Distance.Visible = false
                    esp.Tracer.Visible = false
                end
            else
                esp.Box.Visible = false
                esp.Name.Visible = false
                esp.Health.Visible = false
                esp.Distance.Visible = false
                esp.Tracer.Visible = false
            end
        else
            esp.Box.Visible = false
            esp.Name.Visible = false
            esp.Health.Visible = false
            esp.Distance.Visible = false
            esp.Tracer.Visible = false
        end
    end
end)

-- ═══════════════════════════════════════════════════════════════
--  Вкладки UI
-- ═══════════════════════════════════════════════════════════════
local CombatTab = Window:AddTab({Title = "⚔ Бой", Icon = "crosshair"})
local ESPTab = Window:AddTab({Title = "👁 ESP", Icon = "eye"})
local SettingsTab = Window:AddTab({Title = "⚙ Настройки", Icon = "settings"})

-- ───────────────────────────────────────────────────────────────
--  Вкладка: Бой
-- ───────────────────────────────────────────────────────────────
local CombatSection = CombatTab:AddSection("Основные функции")

CombatSection:AddToggle("BarbaraSilentAim", {
    Title = "Тихий прицел",
    Description = "Автоматическое наведение на цель в радиусе FOV",
    Default = settings.silentAim,
    Callback = function(value) settings.silentAim = value end,
})

CombatSection:AddToggle("BarbaraNoSpread", {
    Title = "Без разброса",
    Description = "Убирает разброс пуль",
    Default = settings.noSpread,
    Callback = function(value) settings.noSpread = value end,
})

CombatSection:AddToggle("BarbaraNoRecoil", {
    Title = "Без отдачи",
    Description = "Убирает отдачу оружия",
    Default = settings.noRecoil,
    Callback = function(value) settings.noRecoil = value end,
})

CombatSection:AddToggle("BarbaraPrediction", {
    Title = "Предсказание",
    Description = "Компенсирует движение и гравитацию цели",
    Default = settings.prediction,
    Callback = function(value) settings.prediction = value end,
})

-- ───────────────────────────────────────────────────────────────
--  Вкладка: ESP
-- ───────────────────────────────────────────────────────────────
local ESPSection = ESPTab:AddSection("Визуальные эффекты")

ESPSection:AddToggle("BarbaraESPEnabled", {
    Title = "Включить ESP",
    Description = "Показывать информацию об игроках",
    Default = settings.espEnabled,
    Callback = function(value) settings.espEnabled = value end,
})

ESPSection:AddToggle("BarbaraESPBoxes", {
    Title = "Коробки",
    Description = "Рисовать рамки вокруг игроков",
    Default = settings.espBoxes,
    Callback = function(value) settings.espBoxes = value end,
})

ESPSection:AddToggle("BarbaraESPNames", {
    Title = "Имена",
    Description = "Показывать имена игроков",
    Default = settings.espNames,
    Callback = function(value) settings.espNames = value end,
})

ESPSection:AddToggle("BarbaraESPHealth", {
    Title = "Здоровье",
    Description = "Показывать HP игроков",
    Default = settings.espHealth,
    Callback = function(value) settings.espHealth = value end,
})

ESPSection:AddToggle("BarbaraESPDistance", {
    Title = "Дистанция",
    Description = "Показывать расстояние до игроков",
    Default = settings.espDistance,
    Callback = function(value) settings.espDistance = value end,
})

ESPSection:AddToggle("BarbaraESPTracers", {
    Title = "Трейсеры",
    Description = "Линии от центра экрана к игрокам",
    Default = settings.espTracers,
    Callback = function(value) settings.espTracers = value end,
})

ESPSection:AddSlider("BarbaraESPMaxDist", {
    Title = "Макс. дистанция ESP",
    Description = "Не показывать игроков дальше этого расстояния",
    Default = settings.espMaxDistance,
    Min = 100,
    Max = 5000,
    Rounding = 0,
    Callback = function(value) settings.espMaxDistance = value end,
})

-- ───────────────────────────────────────────────────────────────
--  Вкладка: Настройки
-- ───────────────────────────────────────────────────────────────
local SettingsSection = SettingsTab:AddSection("Параметры боя")

SettingsSection:AddSlider("BarbaraFov", {
    Title = "Радиус FOV",
    Description = "Радиус круга в пикселях",
    Default = settings.fovRadius,
    Min = 20,
    Max = 600,
    Rounding = 0,
    Callback = function(value) settings.fovRadius = value end,
})

SettingsSection:AddToggle("BarbaraShowFov", {
    Title = "Показать FOV круг",
    Description = "Отображает радиус действия тихого прицела",
    Default = settings.showFov,
    Callback = function(value) settings.showFov = value end,
})

SettingsSection:AddSlider("BarbaraMaxDistance", {
    Title = "Максимальная дистанция",
    Description = "Игнорировать цели дальше этого расстояния",
    Default = settings.maxDistance,
    Min = 10,
    Max = 2000,
    Rounding = 0,
    Callback = function(value) settings.maxDistance = value end,
})

SettingsSection:AddParagraph({
    Title = "Управление",
    Content = "• Левый Ctrl — свернуть/развернуть окно\n"
        .. "• Тихий прицел работает автоматически\n"
        .. "• Друзья Roblox исключены из целей",
})

-- ═══════════════════════════════════════════════════════════════
--  Завершение
-- ═══════════════════════════════════════════════════════════════
Window:SelectTab(1)

print("✅ Barbara v2.0 (Русская версия) загружена")
print("🎯 Тихий прицел: " .. (settings.silentAim and "ВКЛ" or "ВЫКЛ"))
print("🚫 Без разброса: " .. (settings.noSpread and "ВКЛ" or "ВЫКЛ"))
print("🚫 Без отдачи: " .. (settings.noRecoil and "ВКЛ" or "ВЫКЛ"))
print("👁 ESP: " .. (settings.espEnabled and "ВКЛ" or "ВЫКЛ"))
print("👥 Проверка друзей: ВКЛ")
