local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")
local CoreGui = game:GetService("CoreGui")

local env = (getgenv and getgenv()) or _G
if type(env._LowOctaneHubCleanup) == "function" then
    pcall(env._LowOctaneHubCleanup)
end

local LocalPlayer = Players.LocalPlayer
local CharactersFolder = Workspace:WaitForChild("Characters", 10)
local OutfitsFolder = ReplicatedStorage:FindFirstChild("Outfits")

local alive = true
local connections = {}
local function trackConn(conn)
    if conn then table.insert(connections, conn) end
    return conn
end

-- === TETAPAN AWAL ===
local Settings = {
    -- ESP
    ESPEnabled = true,
    ESPBox = true,
    ESPHealth = true,
    ESPWeapon = true,
    ESPDistance = true,
    ESPTracer = false,
    ShowTeammates = false,

    -- Aimbot (mousemoverel)
    AimbotEnabled = true,
    AimKeyMode = "RMB", -- "RMB" | "LeftAlt" | "E"
    AimPart = "Head",   -- "Head" | "UTorso"
    AimSmooth = 4,      -- 1 = snap pantas, lebih tinggi = lebih licin
    FOVRadius = 150,
    ShowFOV = true,
    WallCheck = true,

    -- Hitbox Expander
    HitboxEnabled = false,
    HitboxPart = "Head", -- "Head" | "UTorso"
    HitboxSize = 4,
    HitboxTransparency = 0.75,

    -- Umum
    TeamCheck = true,
    ToggleUIKey = Enum.KeyCode.RightShift,
}

-- === PETA OUTFIT PASUKAN (Parsely vs Euphoric) ===
local function collectTextureIds(folder)
    local set = {}
    if not folder then return set end
    for _, d in ipairs(folder:GetDescendants()) do
        if d:IsA("SurfaceAppearance") and d.ColorMap ~= "" then
            set[d.ColorMap] = true
        elseif d:IsA("MeshPart") and d.TextureID ~= "" then
            set[d.TextureID] = true
        end
    end
    return set
end

local parselyAll = collectTextureIds(OutfitsFolder and OutfitsFolder:FindFirstChild("Parsely"))
local euphoricAll = collectTextureIds(OutfitsFolder and OutfitsFolder:FindFirstChild("Euphoric"))

local ParselyOnly, EuphoricOnly = {}, {}
for id in pairs(parselyAll) do
    if not euphoricAll[id] then ParselyOnly[id] = true end
end
for id in pairs(euphoricAll) do
    if not parselyAll[id] then EuphoricOnly[id] = true end
end

local function detectCharacterTeam(charModel)
    local cc = charModel:FindFirstChild("Character_C")
    local human = cc and cc:FindFirstChild("Human")
    if not human then return nil end

    local pHits, eHits = 0, 0
    for _, d in ipairs(human:GetDescendants()) do
        local id = (d:IsA("SurfaceAppearance") and d.ColorMap)
            or (d:IsA("MeshPart") and d.TextureID)
            or ""
        if id ~= "" then
            if ParselyOnly[id] then pHits += 1 end
            if EuphoricOnly[id] then eHits += 1 end
        end
    end
    if pHits > eHits then return "Parsely" end
    if eHits > pHits then return "Euphoric" end
    return nil
end

local function isEnemyTeam(charTeam)
    if not Settings.TeamCheck then return true end
    local myTeam = LocalPlayer.Team and LocalPlayer.Team.Name
    if not myTeam or not charTeam then return true end
    return myTeam ~= charTeam
end

-- === CACHE DATA CHARACTER (Elak imbas outfit setiap frame) ===
local charCache = {} -- [charModel] = { team, head, torso, root, hum, weapon, esp, origHitboxes }

local function getWeaponName(charModel)
    for _, child in ipairs(charModel:GetChildren()) do
        if child:IsA("Model") and child.Name ~= "Character_C" and child.Name ~= "RagdollRig" then
            local clean = child.Name:gsub("_LOD$", "")
            if not clean:lower():find("grenade") then
                return clean
            end
        end
    end
    return ""
end

local function createESPObjects()
    local box = Drawing.new("Square")
    box.Thickness = 1.5
    box.Filled = false
    box.Visible = false
    box.ZIndex = 2

    local boxOutline = Drawing.new("Square")
    boxOutline.Thickness = 3
    boxOutline.Filled = false
    boxOutline.Color = Color3.fromRGB(0, 0, 0)
    boxOutline.Visible = false
    boxOutline.ZIndex = 1

    local tracer = Drawing.new("Line")
    tracer.Thickness = 1.2
    tracer.Visible = false
    tracer.ZIndex = 1

    local hpBg = Drawing.new("Line")
    hpBg.Thickness = 3.5
    hpBg.Color = Color3.fromRGB(15, 15, 15)
    hpBg.Visible = false
    hpBg.ZIndex = 1

    local hpBar = Drawing.new("Line")
    hpBar.Thickness = 2
    hpBar.Visible = false
    hpBar.ZIndex = 2

    local label = Drawing.new("Text")
    label.Size = 13
    label.Center = true
    label.Outline = true
    label.Font = Drawing.Fonts and Drawing.Fonts.Plex or 2
    label.Visible = false
    label.ZIndex = 3

    return {
        Box = box,
        BoxOutline = boxOutline,
        Tracer = tracer,
        HpBg = hpBg,
        HpBar = hpBar,
        Label = label,
    }
end

local function hideESP(esp)
    if not esp then return end
    esp.Box.Visible = false
    esp.BoxOutline.Visible = false
    esp.Tracer.Visible = false
    esp.HpBg.Visible = false
    esp.HpBar.Visible = false
    esp.Label.Visible = false
end

local function destroyESP(esp)
    if not esp then return end
    for _, obj in pairs(esp) do
        pcall(function() obj:Remove() end)
    end
end

local function restoreHitboxForEntry(entry)
    if not entry or not entry.origHitboxes then return end
    for part, orig in pairs(entry.origHitboxes) do
        if part and part.Parent then
            part.Size = orig.Size
            part.Transparency = orig.Transparency
            part.CanCollide = orig.CanCollide
            part.Massless = orig.Massless
        end
    end
    table.clear(entry.origHitboxes)
end

local function applyHitbox(entry, isEnemy)
    local shouldExpand = Settings.HitboxEnabled and isEnemy and entry.hum and entry.hum.Health > 0
    if not shouldExpand then
        restoreHitboxForEntry(entry)
        return
    end

    local targetPart = (Settings.HitboxPart == "UTorso" and entry.torso) or entry.head
    if not targetPart or not targetPart.Parent then return end

    -- Jika bertukar part (cth Head -> UTorso), pulihkan part lain dulu
    for part, _ in pairs(entry.origHitboxes) do
        if part ~= targetPart then
            local orig = entry.origHitboxes[part]
            if part and part.Parent then
                part.Size = orig.Size
                part.Transparency = orig.Transparency
                part.CanCollide = orig.CanCollide
                part.Massless = orig.Massless
            end
            entry.origHitboxes[part] = nil
        end
    end

    if not entry.origHitboxes[targetPart] then
        entry.origHitboxes[targetPart] = {
            Size = targetPart.Size,
            Transparency = targetPart.Transparency,
            CanCollide = targetPart.CanCollide,
            Massless = targetPart.Massless,
        }
    end

    local sz = Settings.HitboxSize
    targetPart.Size = Vector3.new(sz, sz, sz)
    targetPart.Transparency = Settings.HitboxTransparency
    targetPart.CanCollide = false
    targetPart.Massless = true
end

local function removeCharacterEntry(charModel)
    local entry = charCache[charModel]
    if not entry then return end
    restoreHitboxForEntry(entry)
    destroyESP(entry.esp)
    charCache[charModel] = nil
end

local function findChildPart(parent, name)
    if not parent then return nil end
    for _, c in ipairs(parent:GetChildren()) do
        if c.Name == name and c:IsA("BasePart") then
            return c
        end
    end
    return nil
end

local function registerCharacter(charModel)
    if not alive or not charModel or not charModel:IsA("Model") then return end
    if charCache[charModel] then return end

    task.spawn(function()
        local cc = charModel:FindFirstChild("Character_C") or charModel:WaitForChild("Character_C", 4)
        if not alive or not cc or not charModel.Parent then return end
        if cc:FindFirstChild("Dead") then return end

        -- Watak pemain sendiri tiada Humanoid di dalam Character_C
        local hum = cc:FindFirstChildOfClass("Humanoid")
        if not hum then
            task.wait(0.25)
            hum = cc:FindFirstChildOfClass("Humanoid")
            if not hum then return end
        end

        local human = cc:FindFirstChild("Human") or cc:WaitForChild("Human", 3)
        if not alive or not human or not charModel.Parent then return end

        local upperBody = human:FindFirstChild("UpperBody") or human:WaitForChild("UpperBody", 2)
        local capsule = cc:FindFirstChild("Capsule")

        local head = findChildPart(human, "Head")
        local torso = findChildPart(upperBody, "UTorso") or findChildPart(upperBody, "MTorso")
        local root = findChildPart(upperBody, "HumanoidRootPart") or (capsule and findChildPart(capsule, "RootPart")) or torso or head

        if not alive or not head or not charModel.Parent then return end

        local entry = {
            model = charModel,
            cc = cc,
            hum = hum,
            head = head,
            torso = torso or head,
            root = root or head,
            team = detectCharacterTeam(charModel),
            weapon = getWeaponName(charModel),
            lastMetaCheck = os.clock(),
            esp = createESPObjects(),
            origHitboxes = {},
        }
        charCache[charModel] = entry
    end)
end

if CharactersFolder then
    for _, c in ipairs(CharactersFolder:GetChildren()) do
        registerCharacter(c)
    end
    trackConn(CharactersFolder.ChildAdded:Connect(registerCharacter))
    trackConn(CharactersFolder.ChildRemoved:Connect(removeCharacterEntry))
end

-- === FOV CIRCLE ===
local FOVCircle = Drawing.new("Circle")
FOVCircle.Thickness = 1.4
FOVCircle.NumSides = 64
FOVCircle.Filled = false
FOVCircle.Color = Color3.fromRGB(255, 255, 255)
FOVCircle.Transparency = 0.75
FOVCircle.Radius = Settings.FOVRadius
FOVCircle.Visible = false

-- === WALL CHECK & AIMBOT HELPERS ===
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

local function isPartVisible(cam, targetPart, targetChar)
    if not Settings.WallCheck then return true end
    local origin = cam.CFrame.Position
    local dir = targetPart.Position - origin

    local ignoreList = {cam}
    if CharactersFolder then
        for charModel, _ in pairs(charCache) do
            if charModel ~= targetChar then
                table.insert(ignoreList, charModel)
            end
        end
        -- Abaikan watak sendiri juga
        for _, c in ipairs(CharactersFolder:GetChildren()) do
            local cc = c:FindFirstChild("Character_C")
            if cc and not cc:FindFirstChildOfClass("Humanoid") then
                table.insert(ignoreList, c)
            end
        end
    end
    for _, fName in ipairs({"RainStreaks", "Debris", "Gunshots", "Gizmos"}) do
        local f = Workspace:FindFirstChild(fName)
        if f then table.insert(ignoreList, f) end
    end

    rayParams.FilterDescendantsInstances = ignoreList
    local res = Workspace:Raycast(origin, dir, rayParams)
    if not res then return true end
    return res.Instance:IsDescendantOf(targetChar)
end

local function isAimKeyHeld()
    if UserInputService:GetFocusedTextBox() then return false end
    if Settings.AimKeyMode == "RMB" then
        return UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)
    elseif Settings.AimKeyMode == "LeftAlt" then
        return UserInputService:IsKeyDown(Enum.KeyCode.LeftAlt)
    elseif Settings.AimKeyMode == "E" then
        return UserInputService:IsKeyDown(Enum.KeyCode.E)
    end
    return false
end

-- === GUI MENU ===
local guiParent = (gethui and gethui()) or CoreGui
if guiParent:FindFirstChild("LowOctaneHub") then
    guiParent.LowOctaneHub:Destroy()
end

local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "LowOctaneHub"
ScreenGui.ResetOnSpawn = false
ScreenGui.Parent = guiParent

local EXPANDED_H = 482
local MainFrame = Instance.new("Frame")
MainFrame.Size = UDim2.new(0, 240, 0, EXPANDED_H)
MainFrame.Position = UDim2.new(0.03, 0, 0.18, 0)
MainFrame.BackgroundColor3 = Color3.fromRGB(22, 23, 30)
MainFrame.BorderSizePixel = 0
MainFrame.Parent = ScreenGui
Instance.new("UICorner", MainFrame).CornerRadius = UDim.new(0, 8)

local stroke = Instance.new("UIStroke", MainFrame)
stroke.Color = Color3.fromRGB(65, 70, 88)
stroke.Thickness = 1.5

local TopBar = Instance.new("Frame")
TopBar.Size = UDim2.new(1, 0, 0, 32)
TopBar.BackgroundColor3 = Color3.fromRGB(32, 34, 44)
TopBar.BorderSizePixel = 0
TopBar.Parent = MainFrame
Instance.new("UICorner", TopBar).CornerRadius = UDim.new(0, 8)

local Title = Instance.new("TextLabel")
Title.Size = UDim2.new(1, -64, 1, 0)
Title.Position = UDim2.new(0, 10, 0, 0)
Title.BackgroundTransparency = 1
Title.Text = "LOW OCTANE | Hub"
Title.TextColor3 = Color3.fromRGB(255, 255, 255)
Title.Font = Enum.Font.GothamBold
Title.TextSize = 13
Title.TextXAlignment = Enum.TextXAlignment.Left
Title.Parent = TopBar

local MinBtn = Instance.new("TextButton")
MinBtn.Size = UDim2.new(0, 24, 0, 24)
MinBtn.Position = UDim2.new(1, -54, 0, 4)
MinBtn.BackgroundColor3 = Color3.fromRGB(50, 52, 66)
MinBtn.Text = "-"
MinBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
MinBtn.Font = Enum.Font.GothamBold
MinBtn.TextSize = 15
MinBtn.Parent = TopBar
Instance.new("UICorner", MinBtn).CornerRadius = UDim.new(0, 6)

local CloseBtn = Instance.new("TextButton")
CloseBtn.Size = UDim2.new(0, 24, 0, 24)
CloseBtn.Position = UDim2.new(1, -28, 0, 4)
CloseBtn.BackgroundColor3 = Color3.fromRGB(150, 48, 56)
CloseBtn.Text = "X"
CloseBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
CloseBtn.Font = Enum.Font.GothamBold
CloseBtn.TextSize = 12
CloseBtn.Parent = TopBar
Instance.new("UICorner", CloseBtn).CornerRadius = UDim.new(0, 6)

local dragging, dragInput, dragStart, startPos
trackConn(TopBar.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = true
        dragStart = input.Position
        startPos = MainFrame.Position
    end
end))
trackConn(UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = false
    end
end))
trackConn(TopBar.InputChanged:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseMovement then
        dragInput = input
    end
end))
trackConn(UserInputService.InputChanged:Connect(function(input)
    if input == dragInput and dragging then
        local delta = input.Position - dragStart
        MainFrame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
    end
end))

local Container = Instance.new("Frame")
Container.Size = UDim2.new(1, -16, 1, -40)
Container.Position = UDim2.new(0, 8, 0, 36)
Container.BackgroundTransparency = 1
Container.Parent = MainFrame

local UIList = Instance.new("UIListLayout", Container)
UIList.Padding = UDim.new(0, 5)

local minimized = false
trackConn(MinBtn.MouseButton1Click:Connect(function()
    minimized = not minimized
    Container.Visible = not minimized
    MainFrame.Size = minimized and UDim2.new(0, 240, 0, 32) or UDim2.new(0, 240, 0, EXPANDED_H)
    MinBtn.Text = minimized and "+" or "-"
end))

local function cleanupAll()
    if not alive then return end
    alive = false
    for _, conn in ipairs(connections) do
        pcall(function() conn:Disconnect() end)
    end
    table.clear(connections)
    for charModel, _ in pairs(charCache) do
        removeCharacterEntry(charModel)
    end
    pcall(function() FOVCircle:Remove() end)
    if ScreenGui and ScreenGui.Parent then
        ScreenGui:Destroy()
    end
    if env._LowOctaneHubCleanup == cleanupAll then
        env._LowOctaneHubCleanup = nil
    end
end
env._LowOctaneHubCleanup = cleanupAll

trackConn(CloseBtn.MouseButton1Click:Connect(cleanupAll))
trackConn(UserInputService.InputBegan:Connect(function(input, gp)
    if gp then return end
    if input.KeyCode == Settings.ToggleUIKey and ScreenGui and ScreenGui.Parent then
        ScreenGui.Enabled = not ScreenGui.Enabled
    end
end))

local function addToggle(text, default, cb)
    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(1, 0, 0, 28)
    btn.BackgroundColor3 = default and Color3.fromRGB(44, 136, 84) or Color3.fromRGB(44, 46, 58)
    btn.Text = text .. ": " .. (default and "ON" or "OFF")
    btn.TextColor3 = Color3.fromRGB(255, 255, 255)
    btn.Font = Enum.Font.GothamSemibold
    btn.TextSize = 12
    btn.Parent = Container
    Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 6)

    local st = default
    trackConn(btn.MouseButton1Click:Connect(function()
        st = not st
        btn.BackgroundColor3 = st and Color3.fromRGB(44, 136, 84) or Color3.fromRGB(44, 46, 58)
        btn.Text = text .. ": " .. (st and "ON" or "OFF")
        cb(st)
    end))
end

local function addCycler(label, options, startIdx, fmt, cb)
    local idx = startIdx
    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(1, 0, 0, 26)
    btn.BackgroundColor3 = Color3.fromRGB(36, 38, 48)
    btn.Text = label .. ": " .. fmt(options[idx])
    btn.TextColor3 = Color3.fromRGB(210, 215, 230)
    btn.Font = Enum.Font.Gotham
    btn.TextSize = 11
    btn.Parent = Container
    Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 6)

    trackConn(btn.MouseButton1Click:Connect(function()
        idx = (idx % #options) + 1
        btn.Text = label .. ": " .. fmt(options[idx])
        cb(options[idx])
    end))
end

addToggle("ESP (Box/HP/Weapon)", Settings.ESPEnabled, function(v) Settings.ESPEnabled = v end)
addToggle("ESP Tracers", Settings.ESPTracer, function(v) Settings.ESPTracer = v end)
addToggle("Show Teammates", Settings.ShowTeammates, function(v) Settings.ShowTeammates = v end)
addToggle("Aimbot", Settings.AimbotEnabled, function(v) Settings.AimbotEnabled = v end)
addCycler("Aim Key", {"RMB", "LeftAlt", "E"}, 1, function(v) return v end, function(v) Settings.AimKeyMode = v end)
addCycler("Aim Target", {"Head", "UTorso"}, 1, function(v) return v end, function(v) Settings.AimPart = v end)
addCycler("Aim Smoothing", {1.5, 3, 4, 6, 9}, 3, function(v) return tostring(v) end, function(v) Settings.AimSmooth = v end)
addCycler("FOV Size", {80, 120, 150, 220, 300}, 3, function(v) return tostring(v) end, function(v) Settings.FOVRadius = v end)
addToggle("Wall Check", Settings.WallCheck, function(v) Settings.WallCheck = v end)
addToggle("Hitbox Expander", Settings.HitboxEnabled, function(v) Settings.HitboxEnabled = v end)
addCycler("Hitbox Part", {"Head", "UTorso"}, 1, function(v) return v end, function(v) Settings.HitboxPart = v end)
addCycler("Hitbox Size", {2.5, 4, 6, 8}, 2, function(v) return tostring(v) end, function(v) Settings.HitboxSize = v end)
addToggle("Team Check", Settings.TeamCheck, function(v) Settings.TeamCheck = v end)

local HintLbl = Instance.new("TextLabel")
HintLbl.Size = UDim2.new(1, 0, 0, 18)
HintLbl.BackgroundTransparency = 1
HintLbl.Text = "RightShift: Hide / Show Menu"
HintLbl.TextColor3 = Color3.fromRGB(150, 160, 180)
HintLbl.Font = Enum.Font.Gotham
HintLbl.TextSize = 10
HintLbl.Parent = Container

-- === GELUNG UTAMA (ESP + HITBOX + AIMBOT) ===
trackConn(RunService.RenderStepped:Connect(function()
    if not alive then return end
    local cam = Workspace.CurrentCamera
    if not cam then return end

    local vp = cam.ViewportSize
    local screenCenter = Vector2.new(vp.X * 0.5, vp.Y * 0.5)
    local mouseLoc = UserInputService:GetMouseLocation()
    local aimOrigin2D = (UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter) and screenCenter or mouseLoc

    FOVCircle.Position = aimOrigin2D
    FOVCircle.Radius = Settings.FOVRadius
    FOVCircle.Visible = Settings.AimbotEnabled and Settings.ShowFOV

    local bestAimTarget = nil
    local bestAimDist2D = Settings.FOVRadius
    local now = os.clock()

    for charModel, entry in pairs(charCache) do
        if not charModel.Parent or entry.cc:FindFirstChild("Dead") or not entry.hum or entry.hum.Health <= 0 then
            hideESP(entry.esp)
            restoreHitboxForEntry(entry)
            if not charModel.Parent or entry.cc:FindFirstChild("Dead") then
                removeCharacterEntry(charModel)
            end
        else
            -- Refresh outfit team & senjata sekali setiap 1.2s
            if now - entry.lastMetaCheck > 1.2 then
                entry.lastMetaCheck = now
                if not entry.team then
                    entry.team = detectCharacterTeam(charModel)
                end
                entry.weapon = getWeaponName(charModel)
            end

            local headPos = entry.head.Position
            local dist3D = (cam.CFrame.Position - headPos).Magnitude
            -- Abaikan jika berada di ruang tunggu/spawn (Y > 4000) atau kamera di dalam kepala sendiri
            if headPos.Y > 4000 or dist3D < 2.2 then
                hideESP(entry.esp)
                restoreHitboxForEntry(entry)
            else
                local isEnemy = isEnemyTeam(entry.team)
                applyHitbox(entry, isEnemy)

                -- Kira Aimbot target terbaik dalam FOV
                if Settings.AimbotEnabled and isEnemy then
                    local aimPart = (Settings.AimPart == "UTorso" and entry.torso) or entry.head
                    if aimPart and aimPart.Parent then
                        local sp, onScreen = cam:WorldToViewportPoint(aimPart.Position)
                        if onScreen and sp.Z > 0 then
                            local d2 = (Vector2.new(sp.X, sp.Y) - aimOrigin2D).Magnitude
                            if d2 < bestAimDist2D and isPartVisible(cam, aimPart, charModel) then
                                bestAimDist2D = d2
                                bestAimTarget = Vector2.new(sp.X, sp.Y)
                            end
                        end
                    end
                end

                -- Render ESP
                local showThis = Settings.ESPEnabled and (isEnemy or Settings.ShowTeammates)
                if not showThis then
                    hideESP(entry.esp)
                else
                    local topWorld = headPos + Vector3.new(0, 0.75, 0)
                    local botWorld = entry.root.Position - Vector3.new(0, 2.2, 0)
                    local top2D, topVis = cam:WorldToViewportPoint(topWorld)
                    local bot2D, botVis = cam:WorldToViewportPoint(botWorld)

                    if (topVis or botVis) and top2D.Z > 0 and bot2D.Z > 0 then
                        local h = math.max(12, math.abs(bot2D.Y - top2D.Y))
                        local w = h * 0.58
                        local x = top2D.X - w * 0.5
                        local y = top2D.Y
                        local col = isEnemy and Color3.fromRGB(255, 75, 75) or Color3.fromRGB(80, 235, 140)

                        local esp = entry.esp
                        if Settings.ESPBox then
                            esp.BoxOutline.Size = Vector2.new(w, h)
                            esp.BoxOutline.Position = Vector2.new(x, y)
                            esp.BoxOutline.Visible = true

                            esp.Box.Size = Vector2.new(w, h)
                            esp.Box.Position = Vector2.new(x, y)
                            esp.Box.Color = col
                            esp.Box.Visible = true
                        else
                            esp.Box.Visible = false
                            esp.BoxOutline.Visible = false
                        end

                        if Settings.ESPHealth then
                            local hpFrac = math.clamp(entry.hum.Health / math.max(1, entry.hum.MaxHealth), 0, 1)
                            local barX = x - 5
                            esp.HpBg.From = Vector2.new(barX, y)
                            esp.HpBg.To = Vector2.new(barX, y + h)
                            esp.HpBg.Visible = true

                            esp.HpBar.From = Vector2.new(barX, y + h)
                            esp.HpBar.To = Vector2.new(barX, y + h - (h * hpFrac))
                            esp.HpBar.Color = Color3.fromRGB(math.floor(255 * (1 - hpFrac)), math.floor(255 * hpFrac), 60)
                            esp.HpBar.Visible = true
                        else
                            esp.HpBg.Visible = false
                            esp.HpBar.Visible = false
                        end

                        if Settings.ESPTracer then
                            esp.Tracer.From = Vector2.new(vp.X * 0.5, vp.Y)
                            esp.Tracer.To = Vector2.new(top2D.X, y + h)
                            esp.Tracer.Color = col
                            esp.Tracer.Visible = true
                        else
                            esp.Tracer.Visible = false
                        end

                        local textParts = {}
                        if Settings.ESPDistance then
                            table.insert(textParts, string.format("[%dm]", math.floor(dist3D)))
                        end
                        if Settings.ESPHealth then
                            table.insert(textParts, string.format("%dHP", math.floor(entry.hum.Health)))
                        end
                        if Settings.ESPWeapon and entry.weapon ~= "" then
                            table.insert(textParts, entry.weapon)
                        end
                        if #textParts > 0 then
                            esp.Label.Text = table.concat(textParts, " | ")
                            esp.Label.Position = Vector2.new(top2D.X, y - 16)
                            esp.Label.Color = col
                            esp.Label.Visible = true
                        else
                            esp.Label.Visible = false
                        end
                    else
                        hideESP(entry.esp)
                    end
                end
            end
        end
    end

    -- Gerakkan Aimbot apabila butang ditekan
    if Settings.AimbotEnabled and bestAimTarget and isAimKeyHeld() and type(mousemoverel) == "function" then
        local delta = bestAimTarget - aimOrigin2D
        local smooth = math.max(1, Settings.AimSmooth)
        mousemoverel(delta.X / smooth, delta.Y / smooth)
    end
end))
