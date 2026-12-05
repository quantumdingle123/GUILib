-- ==============================================================================
-- [ SYNTAXIS GUI LIBRARY - MODULE: ESP.lua ]
-- Modular 2D Screen-Space ESP Layout:
--   [ Optional Top Icon ]
--   [ Required DisplayName (thick readable text + black outline) ]
--   [ Optional Pill HP Bar (smooth Damage trail + Heal preview animations) ]
--   [ 4-Corner L-Brackets framing the character bounding box ]
-- Works identically in Roblox Studio and executors (zero Drawing.new dependency).
-- ==============================================================================

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local ESP = {}
ESP.__index = ESP

local DEFAULT_ICON = "rbxassetid://71471996876777"

local TWEEN_HP_DROP = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local TWEEN_DAMAGE_TRAIL = TweenInfo.new(0.45, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
local TWEEN_HP_HEAL = TweenInfo.new(0.38, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
local TWEEN_STROKE_FLASH = TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local COLOR_HP_HIGH = Color3.fromRGB(58, 225, 128)
local COLOR_HP_MID = Color3.fromRGB(245, 196, 62)
local COLOR_HP_LOW = Color3.fromRGB(235, 68, 78)
local COLOR_DAMAGE_GHOST = Color3.fromRGB(255, 224, 218)
local COLOR_HEAL_GHOST = Color3.fromRGB(145, 255, 198)

local function hpRatioToColor(ratio)
    ratio = math.clamp(ratio, 0, 1)
    if ratio >= 0.5 then
        local t = (ratio - 0.5) / 0.5
        return COLOR_HP_MID:Lerp(COLOR_HP_HIGH, t)
    else
        local t = ratio / 0.5
        return COLOR_HP_LOW:Lerp(COLOR_HP_MID, t)
    end
end

local function cancelTween(tw)
    if tw then
        pcall(function() tw:Cancel() end)
    end
end

local function makeCorner(parent, radius)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, radius)
    c.Parent = parent
    return c
end

local function makeBorderStroke(parent, thickness, color, transparency)
    local s = Instance.new("UIStroke")
    s.Thickness = thickness or 1
    s.Color = color or Color3.fromRGB(0, 0, 0)
    s.Transparency = transparency or 0
    s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    s.Parent = parent
    return s
end

local function resolveDisplayName(model, player)
    if player and player:IsA("Player") then
        local dn = player.DisplayName
        if type(dn) == "string" and #dn > 0 then
            return dn
        end
        return player.Name
    end
    if model then
        local hum = model:FindFirstChildOfClass("Humanoid")
        if hum and type(hum.DisplayName) == "string" and #hum.DisplayName > 0 then
            return hum.DisplayName
        end
        local attr = model:GetAttribute("DisplayName")
        if type(attr) == "string" and #attr > 0 then
            return attr
        end
        return model.Name
    end
    return "Unknown"
end

local function computeScreenBounds(model, camera)
    if not model or not model.Parent or not camera then return nil end
    local hrp = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart or model:FindFirstChild("Head")
    if not hrp or not hrp:IsA("BasePart") then return nil end

    local centerPos, onScreenCenter = camera:WorldToViewportPoint(hrp.Position)
    if centerPos.Z <= 0.1 then
        return nil
    end

    local okBB, cf, size = pcall(function()
        return model:GetBoundingBox()
    end)
    if not okBB or not cf or not size then
        cf = hrp.CFrame
        size = Vector3.new(4, 5.5, 2)
    end

    local hx = math.min(size.X * 0.5, 3.2)
    local hy = math.min(size.Y * 0.5, 4.0)
    local hz = math.min(size.Z * 0.5, 2.5)

    local minX, minY = math.huge, math.huge
    local maxX, maxY = -math.huge, -math.huge
    local anyInFront = false

    for sx = -1, 1, 2 do
        for sy = -1, 1, 2 do
            for sz = -1, 1, 2 do
                local worldCorner = cf:PointToWorldSpace(Vector3.new(hx * sx, hy * sy, hz * sz))
                local vp = camera:WorldToViewportPoint(worldCorner)
                if vp.Z > 0.1 then
                    anyInFront = true
                    if vp.X < minX then minX = vp.X end
                    if vp.Y < minY then minY = vp.Y end
                    if vp.X > maxX then maxX = vp.X end
                    if vp.Y > maxY then maxY = vp.Y end
                end
            end
        end
    end

    if not anyInFront or minX == math.huge then
        return nil
    end

    local vpSize = camera.ViewportSize
    if maxX < -40 or minX > vpSize.X + 40 or maxY < -40 or minY > vpSize.Y + 40 then
        return nil
    end

    local w = math.max(24, maxX - minX)
    local h = math.max(36, maxY - minY)
    local cx = (minX + maxX) * 0.5
    local cy = (minY + maxY) * 0.5

    return {
        MinX = cx - w * 0.5,
        MaxX = cx + w * 0.5,
        MinY = cy - h * 0.5,
        MaxY = cy + h * 0.5,
        Width = w,
        Height = h,
        CenterX = cx,
        Distance = centerPos.Z,
        OnScreen = onScreenCenter,
    }
end

function ESP.new(lib, config)
    config = config or {}
    local self = setmetatable({}, ESP)

    self._lib = lib
    self._utils = lib and lib.Utils or nil
    self._alive = true
    self._connections = {}
    self._entries = {}
    self._manualTargets = {}
    self._avatarCache = {}

    local hasExplicitCornerColor = (config.CornerColor ~= nil)
    local syncTheme = not hasExplicitCornerColor
    if config.SyncTheme ~= nil then
        syncTheme = (config.SyncTheme == true)
    end

    self._options = {
        Enabled = (config.Enabled ~= false),
        ShowHealthBar = (config.ShowHealthBar ~= false),
        ShowIcon = (config.ShowIcon == true),
        ShowCorners = (config.ShowCorners ~= false),
        IncludeNPCs = (config.IncludeNPCs == true),
        SyncTheme = syncTheme,
        UseGradient = (config.UseGradient ~= false),
        MaxDistance = tonumber(config.MaxDistance) or 600,
        CornerColor = config.CornerColor or Color3.fromRGB(64, 168, 255),
        CornerLight = config.CornerLight or Color3.fromRGB(160, 224, 255),
        CornerDeep = config.CornerDeep or Color3.fromRGB(40, 86, 152),
        CornerThickness = tonumber(config.CornerThickness) or 2,
        TextColor = config.TextColor or Color3.fromRGB(255, 255, 255),
        Icon = config.Icon or DEFAULT_ICON,
        GetIcon = config.GetIcon,
    }
    self._themeSubList = nil
    self._themeSubFn = nil
    self._boundWindow = nil
    self._isRainbow = false

    local gui = Instance.new("ScreenGui")
    gui.Name = "SyntaxisESP_" .. string.format("%06x", math.random(0, 0xFFFFFF))
    gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true
    gui.DisplayOrder = tonumber(config.DisplayOrder) or 500
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    pcall(function() gui:SetAttribute("SyntaxisESP", true) end)

    if self._utils and self._utils.SafeParentScreenGui then
        local ok, err = self._utils:SafeParentScreenGui(gui, config.Parent)
        if not ok then
            warn("[SyntaxisLib][ESP] SafeParentScreenGui failed: " .. tostring(err))
            gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
        end
    else
        gui.Parent = config.Parent or Players.LocalPlayer:WaitForChild("PlayerGui")
    end
    self._gui = gui

    self:_bindTheme(config.Window or (lib and lib._ActiveWindow), config.Theme)
    self:_setupTracking()
    return self
end

function ESP:ApplyTheme(theme)
    if type(theme) == "string" and self._lib and self._lib.Themes and self._lib.Themes.Get then
        theme = self._lib.Themes:Get(theme)
    end
    if type(theme) ~= "table" then return end
    self._isRainbow = (theme.IsRainbow == true)
    if self._isRainbow then
        -- Driven smoothly at 60 FPS in _updateAll() with monotonic HSV stops
        return
    end
    local mid = theme.Accent or theme.Stroke or theme.Accent2
    if typeof(mid) == "Color3" then
        local light = theme.Accent2 or theme.GlassRim or mid:Lerp(Color3.new(1, 1, 1), 0.35)
        local deep = nil
        if typeof(theme.Button) == "ColorSequence" and #theme.Button.Keypoints > 0 then
            deep = theme.Button.Keypoints[1].Value
        elseif typeof(theme.Main) == "ColorSequence" and #theme.Main.Keypoints > 0 then
            deep = theme.Main.Keypoints[#theme.Main.Keypoints].Value
        end
        if typeof(deep) ~= "Color3" then
            deep = mid:Lerp(Color3.new(0, 0, 0), 0.35)
        end
        self._options.CornerLight = light
        self._options.CornerColor = mid
        self._options.CornerDeep = deep
        self._cornerGradDirty = true
    end
end

function ESP:_bindTheme(win, fallbackThemeName)
    self._boundWindow = win
    local initialTheme = nil
    if win and win.Context and win.Context.ActiveTheme then
        initialTheme = win.Context.ActiveTheme
    elseif self._lib and self._lib._ActiveTheme then
        initialTheme = self._lib._ActiveTheme
    elseif self._lib and self._lib.Themes and self._lib.Themes.Get then
        initialTheme = self._lib.Themes:Get(fallbackThemeName or "Sapphire")
    end

    if self._options.SyncTheme and initialTheme then
        self:ApplyTheme(initialTheme)
    end

    local subs = win and win.Context and win.Context.State and win.Context.State.themeSubscribers
    if type(subs) == "table" then
        local fn = function(theme)
            if not self._alive then return end
            if self._options.SyncTheme then
                self:ApplyTheme(theme)
            end
        end
        table.insert(subs, fn)
        self._themeSubList = subs
        self._themeSubFn = fn
    end
end

function ESP:_resolveIcon(entry)
    local opts = self._options
    if type(opts.GetIcon) == "function" then
        local ok, res = pcall(opts.GetIcon, {
            Model = entry.Model,
            Player = entry.Player,
            DisplayName = entry.DisplayName,
        })
        if ok and type(res) == "string" and #res > 0 then
            return res
        end
    end
    if entry.CustomIcon and #entry.CustomIcon > 0 then
        return entry.CustomIcon
    end
    if entry.Model then
        local attr = entry.Model:GetAttribute("ESPIcon")
        if type(attr) == "string" and #attr > 0 then
            return attr
        end
    end
    if entry.Player then
        local uid = entry.Player.UserId
        if self._avatarCache[uid] then
            return self._avatarCache[uid]
        end
        task.spawn(function()
            local ok, thumb = pcall(function()
                return Players:GetUserThumbnailAsync(uid, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size48x48)
            end)
            if ok and type(thumb) == "string" and #thumb > 0 then
                self._avatarCache[uid] = thumb
                if self._alive and entry.IconImg and entry.IconImg.Parent then
                    entry.IconImg.Image = thumb
                end
            end
        end)
    end
    return opts.Icon or DEFAULT_ICON
end

function ESP:_buildEntryUI(model, player, customOpts)
    local root = Instance.new("Frame")
    root.Name = "ESPEntry_" .. tostring(model.Name)
    root.BackgroundTransparency = 1
    root.BorderSizePixel = 0
    root.Size = UDim2.fromScale(1, 1)
    root.Visible = false
    root.Parent = self._gui

    -- 1. 4-Corner L-Brackets (two-layer seamless silhouette + seamless vertex-matched multi-shade gradient)
    -- Using separate outline + fill layers prevents any black stroke seam from cutting across the L-joint.
    local cornerOutlines = {}
    local corners = {}
    local cornerGrads = {}
    local cornerSpecs = {
        { Name = "TL_H", Rot = 0,  Rev = false },
        { Name = "TL_V", Rot = 90, Rev = false },
        { Name = "TR_H", Rot = 0,  Rev = true  },
        { Name = "TR_V", Rot = 90, Rev = false },
        { Name = "BL_H", Rot = 0,  Rev = false },
        { Name = "BL_V", Rot = 90, Rev = true  },
        { Name = "BR_H", Rot = 0,  Rev = true  },
        { Name = "BR_V", Rot = 90, Rev = true  },
    }
    for _, spec in ipairs(cornerSpecs) do
        local name = spec.Name
        local outArm = Instance.new("Frame")
        outArm.Name = name .. "_Outline"
        outArm.BorderSizePixel = 0
        outArm.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
        outArm.BackgroundTransparency = 0.05
        outArm.ZIndex = 2
        makeCorner(outArm, 2)
        outArm.Parent = root
        cornerOutlines[name] = outArm

        local arm = Instance.new("Frame")
        arm.Name = name
        arm.BorderSizePixel = 0
        arm.BackgroundColor3 = Color3.new(1, 1, 1)
        arm.ZIndex = 3
        makeCorner(arm, 1)
        local grad = Instance.new("UIGradient")
        grad.Name = "ShadeGrad"
        grad.Rotation = spec.Rot
        grad.Parent = arm
        arm.Parent = root
        corners[name] = arm
        cornerGrads[name] = { Grad = grad, Rev = spec.Rev }
    end

    -- 2. Optional Pill-Shaped Horizontal HP Bar (right above top corners)
    local hpWrap = Instance.new("Frame")
    hpWrap.Name = "HealthBar"
    hpWrap.AnchorPoint = Vector2.new(0.5, 1)
    hpWrap.Size = UDim2.fromOffset(76, 7)
    hpWrap.BackgroundColor3 = Color3.fromRGB(14, 16, 20)
    hpWrap.BackgroundTransparency = 0.10
    hpWrap.BorderSizePixel = 0
    hpWrap.ClipsDescendants = true
    hpWrap.ZIndex = 4
    makeCorner(hpWrap, 999)
    local hpStroke = makeBorderStroke(hpWrap, 1.5, Color3.fromRGB(0, 0, 0), 0)
    hpWrap.Parent = root

    local healGhost = Instance.new("Frame")
    healGhost.Name = "HealGhost"
    healGhost.Size = UDim2.fromScale(1, 1)
    healGhost.BackgroundColor3 = COLOR_HEAL_GHOST
    healGhost.BackgroundTransparency = 0.15
    healGhost.BorderSizePixel = 0
    healGhost.ZIndex = 1
    makeCorner(healGhost, 999)
    healGhost.Parent = hpWrap

    local dmgGhost = Instance.new("Frame")
    dmgGhost.Name = "DamageGhost"
    dmgGhost.Size = UDim2.fromScale(1, 1)
    dmgGhost.BackgroundColor3 = COLOR_DAMAGE_GHOST
    dmgGhost.BackgroundTransparency = 0.05
    dmgGhost.BorderSizePixel = 0
    dmgGhost.ZIndex = 2
    makeCorner(dmgGhost, 999)
    dmgGhost.Parent = hpWrap

    local mainFill = Instance.new("Frame")
    mainFill.Name = "MainFill"
    mainFill.Size = UDim2.fromScale(1, 1)
    mainFill.BackgroundColor3 = COLOR_HP_HIGH
    mainFill.BorderSizePixel = 0
    mainFill.ZIndex = 3
    makeCorner(mainFill, 999)
    mainFill.Parent = hpWrap

    -- 3. Required Display Name (thick readable font + crisp black outline)
    local nameLbl = Instance.new("TextLabel")
    nameLbl.Name = "NameLabel"
    nameLbl.AnchorPoint = Vector2.new(0.5, 1)
    nameLbl.Size = UDim2.fromOffset(220, 18)
    nameLbl.BackgroundTransparency = 1
    nameLbl.Font = Enum.Font.GothamBlack
    nameLbl.TextSize = 14
    nameLbl.TextColor3 = self._options.TextColor
    nameLbl.TextXAlignment = Enum.TextXAlignment.Center
    nameLbl.TextYAlignment = Enum.TextYAlignment.Bottom
    nameLbl.Text = resolveDisplayName(model, player)
    nameLbl.ZIndex = 4
    local nameStroke = Instance.new("UIStroke")
    nameStroke.Color = Color3.fromRGB(0, 0, 0)
    nameStroke.Thickness = 2.2
    nameStroke.LineJoinMode = Enum.LineJoinMode.Round
    nameStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
    nameStroke.Parent = nameLbl
    nameLbl.Parent = root

    -- 4. Optional Top Icon (centered above Display Name)
    local iconHolder = Instance.new("Frame")
    iconHolder.Name = "IconHolder"
    iconHolder.AnchorPoint = Vector2.new(0.5, 1)
    iconHolder.Size = UDim2.fromOffset(22, 22)
    iconHolder.BackgroundColor3 = Color3.fromRGB(16, 18, 22)
    iconHolder.BackgroundTransparency = 0.12
    iconHolder.BorderSizePixel = 0
    iconHolder.ClipsDescendants = true
    iconHolder.ZIndex = 4
    makeCorner(iconHolder, 999)
    makeBorderStroke(iconHolder, 1.5, Color3.fromRGB(0, 0, 0), 0)
    iconHolder.Parent = root

    local iconImg = Instance.new("ImageLabel")
    iconImg.Name = "Icon"
    iconImg.AnchorPoint = Vector2.new(0.5, 0.5)
    iconImg.Position = UDim2.fromScale(0.5, 0.5)
    iconImg.Size = UDim2.new(1, -2, 1, -2)
    iconImg.BackgroundTransparency = 1
    iconImg.ScaleType = Enum.ScaleType.Fit
    makeCorner(iconImg, 999)
    iconImg.Parent = iconHolder

    local entry = {
        Model = model,
        Player = player,
        CustomIcon = customOpts and customOpts.Icon or nil,
        DisplayName = resolveDisplayName(model, player),
        Root = root,
        Corners = corners,
        CornerOutlines = cornerOutlines,
        CornerGrads = cornerGrads,
        HPWrap = hpWrap,
        HPStroke = hpStroke,
        HealGhost = healGhost,
        DmgGhost = dmgGhost,
        MainFill = mainFill,
        NameLbl = nameLbl,
        IconHolder = iconHolder,
        IconImg = iconImg,
        LastRatio = 1,
        ShakeOffset = 0,
        ShakeUntil = 0,
        AnimGen = 0,
        Tweens = {},
        Conns = {},
    }

    iconImg.Image = self:_resolveIcon(entry)
    self:_bindHumanoid(entry)
    return entry
end

function ESP:_animateHealth(entry, newRatio, instant)
    newRatio = math.clamp(newRatio, 0, 1)
    local oldRatio = entry.LastRatio
    entry.LastRatio = newRatio

    local targetColor = hpRatioToColor(newRatio)
    entry.AnimGen += 1
    local myGen = entry.AnimGen

    cancelTween(entry.Tweens.Main)
    cancelTween(entry.Tweens.Dmg)
    cancelTween(entry.Tweens.Heal)
    cancelTween(entry.Tweens.Stroke)

    if instant or math.abs(newRatio - oldRatio) < 0.001 then
        local sz = UDim2.fromScale(newRatio, 1)
        entry.MainFill.Size = sz
        entry.MainFill.BackgroundColor3 = targetColor
        entry.DmgGhost.Size = sz
        entry.HealGhost.Size = sz
        entry.HPStroke.Color = Color3.fromRGB(0, 0, 0)
        return
    end

    if newRatio < oldRatio then
        -- HP REDUCED (Damage): MainFill drops crisply, DamageGhost holds briefly then glides down + micro shake
        entry.HealGhost.Size = UDim2.fromScale(newRatio, 1)
        if entry.DmgGhost.Size.X.Scale < oldRatio then
            entry.DmgGhost.Size = UDim2.fromScale(oldRatio, 1)
        end

        entry.Tweens.Main = TweenService:Create(entry.MainFill, TWEEN_HP_DROP, {
            Size = UDim2.fromScale(newRatio, 1),
            BackgroundColor3 = targetColor,
        })
        entry.Tweens.Main:Play()

        -- Brief crisp white/red outline flash + micro-kick
        entry.HPStroke.Color = Color3.fromRGB(255, 120, 120)
        entry.Tweens.Stroke = TweenService:Create(entry.HPStroke, TWEEN_STROKE_FLASH, {
            Color = Color3.fromRGB(0, 0, 0),
        })
        entry.Tweens.Stroke:Play()
        entry.ShakeUntil = os.clock() + 0.18

        task.delay(0.16, function()
            if not self._alive or entry.AnimGen ~= myGen or not entry.DmgGhost or not entry.DmgGhost.Parent then
                return
            end
            entry.Tweens.Dmg = TweenService:Create(entry.DmgGhost, TWEEN_DAMAGE_TRAIL, {
                Size = UDim2.fromScale(newRatio, 1),
            })
            entry.Tweens.Dmg:Play()
        end)
    else
        -- HP INCREASED (Heal): HealGhost jumps ahead immediately, MainFill glides smoothly up + mint flash
        entry.DmgGhost.Size = UDim2.fromScale(newRatio, 1)
        entry.HealGhost.Size = UDim2.fromScale(newRatio, 1)

        entry.Tweens.Main = TweenService:Create(entry.MainFill, TWEEN_HP_HEAL, {
            Size = UDim2.fromScale(newRatio, 1),
            BackgroundColor3 = targetColor,
        })
        entry.Tweens.Main:Play()

        entry.HPStroke.Color = COLOR_HEAL_GHOST
        entry.Tweens.Stroke = TweenService:Create(entry.HPStroke, TWEEN_STROKE_FLASH, {
            Color = Color3.fromRGB(0, 0, 0),
        })
        entry.Tweens.Stroke:Play()
    end
end

function ESP:_bindHumanoid(entry)
    local hum = entry.Model:FindFirstChildOfClass("Humanoid")
    if not hum then return end

    local function sync(instant)
        local maxHp = math.max(1, hum.MaxHealth)
        local ratio = math.clamp(hum.Health / maxHp, 0, 1)
        self:_animateHealth(entry, ratio, instant)
    end

    sync(true)
    table.insert(entry.Conns, hum.HealthChanged:Connect(function()
        sync(false)
    end))
    table.insert(entry.Conns, hum:GetPropertyChangedSignal("MaxHealth"):Connect(function()
        sync(false)
    end))
    table.insert(entry.Conns, hum:GetPropertyChangedSignal("DisplayName"):Connect(function()
        entry.DisplayName = resolveDisplayName(entry.Model, entry.Player)
        entry.NameLbl.Text = entry.DisplayName
    end))
end

function ESP:_destroyEntry(model)
    local entry = self._entries[model]
    if not entry then return end
    self._entries[model] = nil
    for _, tw in pairs(entry.Tweens) do cancelTween(tw) end
    for _, c in ipairs(entry.Conns) do pcall(function() c:Disconnect() end) end
    if entry.Root and entry.Root.Parent then
        entry.Root:Destroy()
    end
end

function ESP:_trackModel(model, player, customOpts)
    if not self._alive or not model or not model:IsA("Model") then return end
    if self._entries[model] then return end
    if player and player == Players.LocalPlayer then return end

    local entry = self:_buildEntryUI(model, player, customOpts)
    self._entries[model] = entry

    table.insert(entry.Conns, model.AncestryChanged:Connect(function(_, newParent)
        if not newParent then
            self:_destroyEntry(model)
        end
    end))
end

function ESP:_setupTracking()
    local function hookPlayer(plr)
        if plr == Players.LocalPlayer then return end
        if plr.Character then
            self:_trackModel(plr.Character, plr)
        end
        table.insert(self._connections, plr.CharacterAdded:Connect(function(char)
            if not self._alive then return end
            task.defer(function()
                if char and char.Parent then
                    self:_trackModel(char, plr)
                end
            end)
        end))
        table.insert(self._connections, plr.CharacterRemoving:Connect(function(char)
            self:_destroyEntry(char)
        end))
    end

    for _, plr in ipairs(Players:GetPlayers()) do
        hookPlayer(plr)
    end
    table.insert(self._connections, Players.PlayerAdded:Connect(hookPlayer))
    table.insert(self._connections, Players.PlayerRemoving:Connect(function(plr)
        if plr.Character then
            self:_destroyEntry(plr.Character)
        end
    end))

    local function checkNpc(inst)
        if not self._options.IncludeNPCs then return end
        if inst:IsA("Model") and inst:GetAttribute("ESPTarget") == true then
            self:_trackModel(inst, nil)
        end
    end

    for _, ch in ipairs(workspace:GetChildren()) do
        checkNpc(ch)
    end
    table.insert(self._connections, workspace.ChildAdded:Connect(function(ch)
        task.defer(function()
            if self._alive and ch and ch.Parent then
                checkNpc(ch)
            end
        end)
    end))

    table.insert(self._connections, RunService.RenderStepped:Connect(function()
        self:_updateAll()
    end))
end

function ESP:_updateAll()
    if not self._alive then return end
    local opts = self._options
    local camera = workspace.CurrentCamera
    local now = os.clock()
    local useGrad = (opts.UseGradient == true)
    if self._isRainbow and opts.SyncTheme then
        local h0 = (now * 0.16) % 1
        local c0 = Color3.fromHSV(h0, 0.72, 1.0)
        local c1 = Color3.fromHSV((h0 + 0.08) % 1, 0.72, 1.0)
        local c2 = Color3.fromHSV((h0 + 0.16) % 1, 0.72, 1.0)
        opts.CornerColor = c0
        if useGrad then
            self._gradSeqFwd = ColorSequence.new({
                ColorSequenceKeypoint.new(0.0, c0),
                ColorSequenceKeypoint.new(0.5, c1),
                ColorSequenceKeypoint.new(1.0, c2),
            })
            self._gradSeqRev = ColorSequence.new({
                ColorSequenceKeypoint.new(0.0, c2),
                ColorSequenceKeypoint.new(0.5, c1),
                ColorSequenceKeypoint.new(1.0, c0),
            })
        end
    elseif useGrad and (self._cornerGradDirty or not self._gradSeqFwd) then
        local cL = opts.CornerLight or opts.CornerColor
        local cM = opts.CornerColor
        local cD = opts.CornerDeep or opts.CornerColor
        self._gradSeqFwd = ColorSequence.new({
            ColorSequenceKeypoint.new(0.0, cL),
            ColorSequenceKeypoint.new(0.45, cM),
            ColorSequenceKeypoint.new(1.0, cD),
        })
        self._gradSeqRev = ColorSequence.new({
            ColorSequenceKeypoint.new(0.0, cD),
            ColorSequenceKeypoint.new(0.55, cM),
            ColorSequenceKeypoint.new(1.0, cL),
        })
        self._cornerGradDirty = false
    end

    for model, entry in pairs(self._entries) do
        if not opts.Enabled or not model.Parent or not camera then
            entry.Root.Visible = false
        else
            local b = computeScreenBounds(model, camera)
            if not b or b.Distance > opts.MaxDistance then
                entry.Root.Visible = false
            else
                entry.Root.Visible = true
                local t = math.max(1, math.floor(opts.CornerThickness + 0.5))
                local o = 1
                local armLen = math.clamp(math.floor(math.min(b.Width, b.Height) * 0.24), 8, 22)
                local showCorners = opts.ShowCorners == true
                local c = entry.Corners
                local co = entry.CornerOutlines
                local cg = entry.CornerGrads

                if showCorners then
                    local x1, y1 = math.floor(b.MinX), math.floor(b.MinY)
                    local x2, y2 = math.floor(b.MaxX), math.floor(b.MaxY)

                    local function placeArm(key, px, py, pw, ph)
                        local fill = c[key]
                        fill.Visible = true
                        fill.Position = UDim2.fromOffset(px, py)
                        fill.Size = UDim2.fromOffset(pw, ph)
                        fill.BackgroundColor3 = useGrad and Color3.new(1, 1, 1) or opts.CornerColor

                        local gInfo = cg and cg[key]
                        if gInfo and gInfo.Grad then
                            gInfo.Grad.Enabled = useGrad
                            if useGrad then
                                gInfo.Grad.Color = gInfo.Rev and self._gradSeqRev or self._gradSeqFwd
                            end
                        end

                        local out = co[key]
                        out.Visible = true
                        out.Position = UDim2.fromOffset(px - o, py - o)
                        out.Size = UDim2.fromOffset(pw + o * 2, ph + o * 2)
                    end

                    placeArm("TL_H", x1, y1, armLen, t)
                    placeArm("TL_V", x1, y1, t, armLen)

                    placeArm("TR_H", x2 - armLen, y1, armLen, t)
                    placeArm("TR_V", x2 - t, y1, t, armLen)

                    placeArm("BL_H", x1, y2 - t, armLen, t)
                    placeArm("BL_V", x1, y2 - armLen, t, armLen)

                    placeArm("BR_H", x2 - armLen, y2 - t, armLen, t)
                    placeArm("BR_V", x2 - t, y2 - armLen, t, armLen)
                else
                    for _, arm in pairs(c) do
                        arm.Visible = false
                    end
                    for _, out in pairs(co) do
                        out.Visible = false
                    end
                end

                -- Vertical stack above top of box: [HP Pill (optional)] -> [DisplayName (required)] -> [Icon (optional)]
                local cx = math.floor(b.CenterX + 0.5)
                local topY = math.floor(b.MinY) - 6

                if opts.ShowHealthBar then
                    local shakeX = 0
                    if now < entry.ShakeUntil then
                        local rem = (entry.ShakeUntil - now) / 0.18
                        shakeX = math.floor(math.sin(now * 85) * 2.5 * rem + 0.5)
                    end
                    local barW = math.clamp(math.floor(b.Width), 58, 150)
                    entry.HPWrap.Visible = true
                    entry.HPWrap.Size = UDim2.fromOffset(barW, 7)
                    entry.HPWrap.Position = UDim2.fromOffset(cx + shakeX, topY)
                    topY = topY - 12
                else
                    entry.HPWrap.Visible = false
                end

                entry.NameLbl.Visible = true
                entry.NameLbl.TextColor3 = opts.TextColor
                entry.NameLbl.Position = UDim2.fromOffset(cx, topY)
                topY = topY - 20

                if opts.ShowIcon then
                    entry.IconHolder.Visible = true
                    entry.IconHolder.Position = UDim2.fromOffset(cx, topY)
                else
                    entry.IconHolder.Visible = false
                end
            end
        end
    end
end

function ESP:SetEnabled(enabled)
    self._options.Enabled = (enabled == true)
    if not self._options.Enabled then
        for _, entry in pairs(self._entries) do
            entry.Root.Visible = false
        end
    end
end

function ESP:IsEnabled()
    return self._options.Enabled == true
end

function ESP:SetOption(key, value)
    self._options[key] = value
    if key == "CornerColor" and typeof(value) == "Color3" then
        self._options.SyncTheme = false
        self._isRainbow = false
        self._options.CornerLight = value:Lerp(Color3.new(1, 1, 1), 0.35)
        self._options.CornerDeep = value:Lerp(Color3.new(0, 0, 0), 0.35)
        self._cornerGradDirty = true
    elseif key == "SyncTheme" and value == true then
        local activeTheme = (self._boundWindow and self._boundWindow.Context and self._boundWindow.Context.ActiveTheme)
            or (self._lib and self._lib._ActiveTheme)
        if activeTheme then
            self:ApplyTheme(activeTheme)
        end
    elseif key == "IncludeNPCs" and value == true then
        for _, ch in ipairs(workspace:GetChildren()) do
            if ch:IsA("Model") and ch:GetAttribute("ESPTarget") == true then
                self:_trackModel(ch, nil)
            end
        end
    elseif key == "IncludeNPCs" and value == false then
        for model, entry in pairs(self._entries) do
            if not entry.Player and not self._manualTargets[model] then
                self:_destroyEntry(model)
            end
        end
    end
end

function ESP:GetOptions()
    local copy = {}
    for k, v in pairs(self._options) do copy[k] = v end
    return copy
end

function ESP:AddTarget(model, opts)
    if not model or not model:IsA("Model") then return end
    self._manualTargets[model] = true
    self:_trackModel(model, nil, opts)
end

function ESP:RemoveTarget(model)
    self._manualTargets[model] = nil
    self:_destroyEntry(model)
end

function ESP:Destroy()
    self._alive = false
    if self._themeSubList and self._themeSubFn then
        for i = #self._themeSubList, 1, -1 do
            if self._themeSubList[i] == self._themeSubFn then
                table.remove(self._themeSubList, i)
            end
        end
        self._themeSubList = nil
        self._themeSubFn = nil
    end
    for _, c in ipairs(self._connections) do
        pcall(function() c:Disconnect() end)
    end
    self._connections = {}
    for model in pairs(self._entries) do
        self:_destroyEntry(model)
    end
    if self._gui and self._gui.Parent then
        self._gui:Destroy()
    end
    self._gui = nil
end

return ESP
