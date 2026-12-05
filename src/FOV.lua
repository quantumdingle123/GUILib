-- ==============================================================================
-- [ SYNTAXIS GUI LIBRARY - MODULE: FOV.lua ]
-- Modular 2D Screen-Space FOV Reticle with Twin Chasing Dragons Orbit & Theme Sync.
-- ==============================================================================

local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Players = game:GetService("Players")

local FOV = {}
FOV.__index = FOV

local DEFAULT_DRAGON_RING = "rbxassetid://102680497921771"

local function makeCorner(parent, radius)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, radius or 999)
    c.Parent = parent
    return c
end

local function makeStroke(parent, thickness, color, transparency)
    local s = Instance.new("UIStroke")
    s.Thickness = thickness or 1.2
    s.Color = color or Color3.fromRGB(255, 255, 255)
    s.Transparency = transparency or 0
    s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    s.Parent = parent
    return s
end

local function extractThemeShades(theme)
    if type(theme) ~= "table" then
        return Color3.fromRGB(160, 224, 255), Color3.fromRGB(64, 168, 255), Color3.fromRGB(40, 86, 152)
    end
    local mid = theme.Accent or theme.Stroke or Color3.fromRGB(64, 168, 255)
    local light = theme.Accent2 or theme.GlassRim or mid:Lerp(Color3.new(1, 1, 1), 0.38)
    local deep = nil
    if typeof(theme.Button) == "ColorSequence" and #theme.Button.Keypoints > 0 then
        deep = theme.Button.Keypoints[1].Value
    elseif typeof(theme.Main) == "ColorSequence" and #theme.Main.Keypoints > 0 then
        deep = theme.Main.Keypoints[#theme.Main.Keypoints].Value
    end
    if typeof(deep) ~= "Color3" then
        deep = mid:Lerp(Color3.new(0, 0, 0), 0.35)
    end
    return light, mid, deep
end

local function makeDragonGradientSeq(light, mid, deep)
    return ColorSequence.new({
        ColorSequenceKeypoint.new(0.00, light),
        ColorSequenceKeypoint.new(0.32, mid),
        ColorSequenceKeypoint.new(0.68, deep),
        ColorSequenceKeypoint.new(1.00, light),
    })
end

local function makeRainbowGradientSeq(phase)
    local h0 = phase % 1
    return ColorSequence.new({
        ColorSequenceKeypoint.new(0.00, Color3.fromHSV(h0, 0.72, 1.0)),
        ColorSequenceKeypoint.new(0.33, Color3.fromHSV((h0 + 0.10) % 1, 0.72, 1.0)),
        ColorSequenceKeypoint.new(0.66, Color3.fromHSV((h0 + 0.20) % 1, 0.72, 1.0)),
        ColorSequenceKeypoint.new(1.00, Color3.fromHSV((h0 + 0.30) % 1, 0.72, 1.0)),
    }), Color3.fromHSV(h0, 0.72, 1.0)
end

function FOV.new(lib, config)
    config = config or {}
    local self = setmetatable({}, FOV)

    self._lib = lib
    self._utils = lib and lib.Utils or nil
    self._alive = true
    self._connections = {}
    self._rotation = tonumber(config.StartRotation) or 0
    self._center = Vector2.new(0, 0)
    self._themeSubList = nil
    self._themeSubFn = nil
    self._boundWindow = nil
    self._isRainbow = false

    local hasExplicitColor = (config.Color ~= nil)
    local syncTheme = not hasExplicitColor
    if config.SyncTheme ~= nil then
        syncTheme = (config.SyncTheme == true)
    end

    self._options = {
        Enabled = (config.Enabled ~= false),
        Radius = math.clamp(tonumber(config.Radius) or 115, 36, 420),
        SpinEnabled = (config.SpinEnabled ~= false),
        SpinSpeed = tonumber(config.SpinSpeed) or 38, -- degrees per second (clockwise)
        ShowDragons = (config.ShowDragons ~= false),
        ShowInnerRing = (config.ShowInnerRing == true),
        ShowCenterDot = (config.ShowCenterDot == true),
        FollowMouse = (config.FollowMouse == true),
        SyncTheme = syncTheme,
        UseGradient = (config.UseGradient ~= false),
        Color = config.Color or Color3.fromRGB(64, 168, 255),
        ColorLight = config.ColorLight or Color3.fromRGB(160, 224, 255),
        ColorDeep = config.ColorDeep or Color3.fromRGB(40, 86, 152),
        Transparency = math.clamp(tonumber(config.Transparency) or 0.04, 0, 0.95),
        InnerRingTransparency = math.clamp(tonumber(config.InnerRingTransparency) or 0.52, 0, 1),
        DragonScale = math.clamp(tonumber(config.DragonScale) or 1.22, 0.85, 1.8),
        DragonAsset = (type(config.DragonAsset) == "string" and #config.DragonAsset > 0) and config.DragonAsset or DEFAULT_DRAGON_RING,
    }

    local gui = Instance.new("ScreenGui")
    gui.Name = "SyntaxisFOV_" .. string.format("%06x", math.random(0, 0xFFFFFF))
    gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true
    gui.DisplayOrder = tonumber(config.DisplayOrder) or 510
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    pcall(function() gui:SetAttribute("SyntaxisFOV", true) end)

    if self._utils and self._utils.SafeParentScreenGui then
        local ok, err = self._utils:SafeParentScreenGui(gui, config.Parent)
        if not ok then
            warn("[SyntaxisLib][FOV] SafeParentScreenGui failed: " .. tostring(err))
            gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
        end
    else
        gui.Parent = config.Parent or Players.LocalPlayer:WaitForChild("PlayerGui")
    end
    self._gui = gui

    self:_buildUI()
    self:_bindTheme(config.Window or (lib and lib._ActiveWindow), config.Theme)
    self:_applyStyle()

    table.insert(self._connections, RunService.RenderStepped:Connect(function(dt)
        self:_step(dt)
    end))

    return self
end

function FOV:_buildUI()
    local root = Instance.new("Frame")
    root.Name = "FOVRoot"
    root.AnchorPoint = Vector2.new(0.5, 0.5)
    root.Position = UDim2.fromScale(0.5, 0.5)
    root.Size = UDim2.fromOffset(self._options.Radius * 2, self._options.Radius * 2)
    root.BackgroundTransparency = 1
    root.BorderSizePixel = 0
    root.Visible = self._options.Enabled
    root.Parent = self._gui
    self._root = root

    -- Subtle inner FOV boundary ring (shadow + themed stroke)
    local ringShadow = Instance.new("Frame")
    ringShadow.Name = "InnerRingShadow"
    ringShadow.AnchorPoint = Vector2.new(0.5, 0.5)
    ringShadow.Position = UDim2.fromScale(0.5, 0.5)
    ringShadow.Size = UDim2.new(1, 2, 1, 2)
    ringShadow.BackgroundTransparency = 1
    ringShadow.BorderSizePixel = 0
    ringShadow.ZIndex = 1
    makeCorner(ringShadow, 999)
    self._ringShadowStroke = makeStroke(ringShadow, 2.2, Color3.fromRGB(0, 0, 0), 0.58)
    ringShadow.Parent = root
    self._ringShadow = ringShadow

    local innerRing = Instance.new("Frame")
    innerRing.Name = "InnerRing"
    innerRing.AnchorPoint = Vector2.new(0.5, 0.5)
    innerRing.Position = UDim2.fromScale(0.5, 0.5)
    innerRing.Size = UDim2.fromScale(1, 1)
    innerRing.BackgroundTransparency = 1
    innerRing.BorderSizePixel = 0
    innerRing.ZIndex = 2
    makeCorner(innerRing, 999)
    self._innerRingStroke = makeStroke(innerRing, 1.3, Color3.new(1, 1, 1), self._options.InnerRingTransparency)
    local ringGrad = Instance.new("UIGradient")
    ringGrad.Name = "InnerRingGradient"
    ringGrad.Rotation = 35
    ringGrad.Color = makeDragonGradientSeq(self._options.ColorLight, self._options.Color, self._options.ColorDeep)
    ringGrad.Parent = self._innerRingStroke
    self._innerRingGrad = ringGrad
    innerRing.Parent = root
    self._innerRing = innerRing

    -- Rotating twin-dragon orbit layer (soft black shadow behind multi-shade theme-gradient dragons)
    local dragonShadow = Instance.new("ImageLabel")
    dragonShadow.Name = "DragonRingShadow"
    dragonShadow.AnchorPoint = Vector2.new(0.5, 0.5)
    dragonShadow.Position = UDim2.new(0.5, 1, 0.5, 1)
    dragonShadow.Size = UDim2.fromScale(self._options.DragonScale, self._options.DragonScale)
    dragonShadow.BackgroundTransparency = 1
    dragonShadow.BorderSizePixel = 0
    dragonShadow.Image = self._options.DragonAsset
    dragonShadow.ImageColor3 = Color3.fromRGB(0, 0, 0)
    dragonShadow.ImageTransparency = 0.42
    dragonShadow.ScaleType = Enum.ScaleType.Fit
    dragonShadow.ZIndex = 3
    dragonShadow.Parent = root
    self._dragonShadow = dragonShadow

    local dragonImg = Instance.new("ImageLabel")
    dragonImg.Name = "DragonRing"
    dragonImg.AnchorPoint = Vector2.new(0.5, 0.5)
    dragonImg.Position = UDim2.fromScale(0.5, 0.5)
    dragonImg.Size = UDim2.fromScale(self._options.DragonScale, self._options.DragonScale)
    dragonImg.BackgroundTransparency = 1
    dragonImg.BorderSizePixel = 0
    dragonImg.Image = self._options.DragonAsset
    dragonImg.ImageColor3 = Color3.new(1, 1, 1)
    dragonImg.ImageTransparency = self._options.Transparency
    dragonImg.ScaleType = Enum.ScaleType.Fit
    dragonImg.ZIndex = 4
    local dragonGrad = Instance.new("UIGradient")
    dragonGrad.Name = "DragonGradient"
    dragonGrad.Rotation = 35
    dragonGrad.Color = makeDragonGradientSeq(self._options.ColorLight, self._options.Color, self._options.ColorDeep)
    dragonGrad.Parent = dragonImg
    self._dragonGrad = dragonGrad
    dragonImg.Parent = root
    self._dragonImg = dragonImg

    -- Optional center dot
    local dot = Instance.new("Frame")
    dot.Name = "CenterDot"
    dot.AnchorPoint = Vector2.new(0.5, 0.5)
    dot.Position = UDim2.fromScale(0.5, 0.5)
    dot.Size = UDim2.fromOffset(4, 4)
    dot.BackgroundColor3 = self._options.Color
    dot.BorderSizePixel = 0
    dot.ZIndex = 5
    makeCorner(dot, 999)
    makeStroke(dot, 1, Color3.fromRGB(0, 0, 0), 0.15)
    dot.Parent = root
    self._dot = dot
end

function FOV:ApplyTheme(theme)
    if type(theme) == "string" and self._lib and self._lib.Themes and self._lib.Themes.Get then
        theme = self._lib.Themes:Get(theme)
    end
    if type(theme) ~= "table" then return end
    self._isRainbow = (theme.IsRainbow == true)
    if self._isRainbow then
        -- Driven smoothly at 60 FPS in _step() with monotonic HSV stops (no 25Hz stepping)
        return
    end
    local light, mid, deep = extractThemeShades(theme)
    self._options.ColorLight = light
    self._options.Color = mid
    self._options.ColorDeep = deep
    self:_applyStyle()
end

function FOV:_bindTheme(win, fallbackThemeName)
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

function FOV:_applyStyle()
    local opts = self._options
    local diam = math.floor(opts.Radius * 2 + 0.5)

    if self._root then
        self._root.Visible = opts.Enabled == true
        self._root.Size = UDim2.fromOffset(diam, diam)
    end

    if self._innerRing then
        self._innerRing.Visible = opts.ShowInnerRing == true
    end
    if self._ringShadow then
        self._ringShadow.Visible = opts.ShowInnerRing == true
    end
    local gradSeq = makeDragonGradientSeq(opts.ColorLight, opts.Color, opts.ColorDeep)

    if self._innerRingStroke then
        self._innerRingStroke.Color = opts.UseGradient and Color3.new(1, 1, 1) or opts.Color
        self._innerRingStroke.Transparency = opts.InnerRingTransparency
    end
    if self._innerRingGrad then
        self._innerRingGrad.Enabled = (opts.UseGradient == true)
        self._innerRingGrad.Color = gradSeq
    end

    if self._dragonImg then
        self._dragonImg.Visible = opts.ShowDragons == true
        self._dragonImg.Image = opts.DragonAsset
        self._dragonImg.ImageColor3 = opts.UseGradient and Color3.new(1, 1, 1) or opts.Color
        self._dragonImg.ImageTransparency = opts.Transparency
        self._dragonImg.Size = UDim2.fromScale(opts.DragonScale, opts.DragonScale)
    end
    if self._dragonGrad then
        self._dragonGrad.Enabled = (opts.UseGradient == true)
        self._dragonGrad.Color = gradSeq
    end
    if self._dragonShadow then
        self._dragonShadow.Visible = opts.ShowDragons == true
        self._dragonShadow.Image = opts.DragonAsset
        self._dragonShadow.ImageTransparency = math.clamp(0.45 + opts.Transparency * 0.5, 0, 1)
        self._dragonShadow.Size = UDim2.fromScale(opts.DragonScale, opts.DragonScale)
    end

    if self._dot then
        self._dot.Visible = opts.ShowCenterDot == true
        self._dot.BackgroundColor3 = opts.Color
    end
end

function FOV:_step(dt)
    if not self._alive or not self._root then return end
    local opts = self._options
    if not opts.Enabled then
        self._root.Visible = false
        return
    end
    self._root.Visible = true

    -- Update center position (mouse or viewport center)
    if opts.FollowMouse then
        local mPos = UserInputService:GetMouseLocation()
        self._center = Vector2.new(mPos.X, mPos.Y)
        self._root.Position = UDim2.fromOffset(math.floor(mPos.X + 0.5), math.floor(mPos.Y + 0.5))
    else
        local cam = workspace.CurrentCamera
        local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
        self._center = Vector2.new(vp.X * 0.5, vp.Y * 0.5)
        self._root.Position = UDim2.fromOffset(math.floor(self._center.X + 0.5), math.floor(self._center.Y + 0.5))
    end

    -- Smooth 60 FPS monotonic HSV Rainbow sweep when Rainbow theme is active
    if self._isRainbow and opts.SyncTheme then
        local rbSeq, rbLead = makeRainbowGradientSeq(os.clock() * 0.16)
        if opts.UseGradient then
            if self._dragonGrad then
                self._dragonGrad.Enabled = true
                self._dragonGrad.Color = rbSeq
            end
            if self._dragonImg then
                self._dragonImg.ImageColor3 = Color3.new(1, 1, 1)
            end
            if self._innerRingGrad then
                self._innerRingGrad.Enabled = true
                self._innerRingGrad.Color = rbSeq
            end
            if self._innerRingStroke then
                self._innerRingStroke.Color = Color3.new(1, 1, 1)
            end
        else
            if self._dragonImg then self._dragonImg.ImageColor3 = rbLead end
            if self._innerRingStroke then self._innerRingStroke.Color = rbLead end
        end
        if self._dot then self._dot.BackgroundColor3 = rbLead end
    end

    -- Smooth clockwise dragon orbit rotation
    if opts.SpinEnabled and opts.SpinSpeed ~= 0 then
        self._rotation = (self._rotation + opts.SpinSpeed * dt) % 360
    end
    if self._dragonImg then
        self._dragonImg.Rotation = self._rotation
    end
    if self._dragonShadow then
        self._dragonShadow.Rotation = self._rotation
    end
end

function FOV:SetEnabled(enabled)
    self._options.Enabled = (enabled == true)
    self:_applyStyle()
end

function FOV:IsEnabled()
    return self._options.Enabled == true
end

function FOV:SetRadius(radius)
    self._options.Radius = math.clamp(tonumber(radius) or 115, 36, 420)
    self:_applyStyle()
end

function FOV:GetRadius()
    return self._options.Radius
end

function FOV:SetSpinSpeed(degPerSec)
    self._options.SpinSpeed = tonumber(degPerSec) or 0
end

function FOV:GetCenter()
    return self._center
end

function FOV:IsPointInside(screenPos)
    if typeof(screenPos) ~= "Vector2" then return false end
    return (screenPos - self._center).Magnitude <= self._options.Radius
end

function FOV:SetOption(key, value)
    if key == "Radius" then
        self:SetRadius(value)
        return
    elseif key == "SpinSpeed" then
        self:SetSpinSpeed(value)
        return
    end

    self._options[key] = value
    if key == "Color" and typeof(value) == "Color3" then
        self._options.SyncTheme = false
        self._isRainbow = false
        self._options.ColorLight = value:Lerp(Color3.new(1, 1, 1), 0.35)
        self._options.ColorDeep = value:Lerp(Color3.new(0, 0, 0), 0.35)
    elseif key == "SyncTheme" and value == true then
        local activeTheme = (self._boundWindow and self._boundWindow.Context and self._boundWindow.Context.ActiveTheme)
            or (self._lib and self._lib._ActiveTheme)
        if activeTheme then
            self:ApplyTheme(activeTheme)
        end
    end
    self:_applyStyle()
end

function FOV:GetOptions()
    local copy = {}
    for k, v in pairs(self._options) do copy[k] = v end
    return copy
end

function FOV:Destroy()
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
    if self._gui and self._gui.Parent then
        self._gui:Destroy()
    end
    self._gui = nil
    self._root = nil
end

return FOV
