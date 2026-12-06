-- ==============================================================================
-- [ SYNTAXIS GUI LIBRARY - MODULE: ScheduleIsland.lua ]
-- Top-Center Dynamic Island Work Schedule Timer with Real Spring Physics,
-- CanvasGroup Choreography, Middle-Left Status Dot, Stacked Active + "Next:"
-- Pill Layout, Queue Preview, Pause/Skip Controls, and Live Theme Sync.
-- ==============================================================================

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local okGuiSvc, GuiService = pcall(function()
    return game:GetService("GuiService")
end)
if not okGuiSvc then
    GuiService = nil
end

local ScheduleIsland = {}
ScheduleIsland.__index = ScheduleIsland

local COMPACT_W = 252
local COMPACT_H = 46
local COMPACT_RADIUS = 23
local EXPANDED_W = 308
local EXPANDED_RADIUS = 18
local ANIM_TIME = 0.20 -- 200ms core morph response
local NOISE_TEXTURE = "rbxassetid://9968344105"
local GLOW_HALO_TEXTURE = "rbxassetid://79945388980275"

local TWEEN_CONTENT_IN = TweenInfo.new(0.18, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local TWEEN_CONTENT_OUT = TweenInfo.new(0.09, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local TWEEN_FAST = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local TWEEN_HANDOFF = TweenInfo.new(ANIM_TIME, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)

-- Tuned iOS Dynamic Island spring constants (200ms snappy response)
-- Opening: slight organic overshoot (~4% bounce); Closing: crisp high-damping snap
local SPRING_OPEN_FREQ = 24.0
local SPRING_OPEN_DAMP = 0.74
local SPRING_CLOSE_FREQ = 26.0
local SPRING_CLOSE_DAMP = 0.88

local function stepSpring(pos, vel, target, freq, damp, dt)
    local f = freq
    local k = f * f
    local c = 2 * damp * f
    local acc = -k * (pos - target) - c * vel
    vel = vel + acc * dt
    pos = pos + vel * dt
    if math.abs(pos - target) < 0.08 and math.abs(vel) < 0.5 then
        return target, 0
    end
    return pos, vel
end

local function formatClock(sec)
    sec = math.max(0, math.floor((tonumber(sec) or 0) + 0.5))
    if sec >= 3600 then
        local hrs = math.floor(sec / 3600)
        local mins = math.floor((sec % 3600) / 60)
        local rem = sec % 60
        return string.format("%02d:%02d:%02d", hrs, mins, rem)
    end
    local mins = math.floor(sec / 60)
    local rem = sec % 60
    return string.format("%02d:%02d", mins, rem)
end

local function computeTopOffset(activeGui)
    local topY = 8
    if not activeGui or not GuiService then
        return topY
    end
    local insetTopLeft = Vector2.new(0, 0)
    local barMinY, barMaxY = nil, nil
    pcall(function()
        local tl = GuiService:GetGuiInset()
        if tl then insetTopLeft = tl end
    end)
    pcall(function()
        local rect = GuiService.TopbarInset
        if rect then
            barMinY = rect.Min.Y
            barMaxY = rect.Max.Y
        end
    end)
    if barMinY == nil or barMaxY == nil or (barMaxY - barMinY) <= 0 then
        barMinY = 0
        barMaxY = insetTopLeft.Y
    end
    local barHeight = barMaxY - barMinY
    if barHeight <= 0 then
        return topY
    end
    local centerRawY = (barHeight >= 46) and (barMaxY - 24) or (barMinY + barHeight * 0.5)
    local rawTop = centerRawY - (COMPACT_H * 0.5)
    local guiAbsY = 0
    pcall(function() guiAbsY = activeGui.AbsolutePosition.Y end)
    local guiRawZeroTop = guiAbsY + insetTopLeft.Y
    return math.max(6, math.floor((rawTop - guiRawZeroTop) + 0.5))
end

local function resolveAccent(theme)
    local accent = (theme and theme.Accent) or Color3.fromRGB(64, 168, 255)
    local luma = accent.R * 0.299 + accent.G * 0.587 + accent.B * 0.114
    if luma < 0.42 and theme then
        return (theme.Accent2 or theme.GlassRim or Color3.fromRGB(220, 230, 245))
    end
    return accent
end

local function computeSurfaceColors(theme)
    local baseDark = Color3.fromRGB(14, 15, 19)
    local dropBg = (theme and (theme.DropBg or theme.RowBg)) or baseDark
    local cardBg = (theme and (theme.CardBg or theme.BoxBg)) or Color3.fromRGB(24, 26, 34)
    local topCol = baseDark:Lerp(cardBg, 0.36)
    local botCol = baseDark:Lerp(dropBg, 0.48)
    return topCol, botCol
end

local function normalizeTask(entry, defaultDuration)
    if type(entry) == "string" then
        return {
            Name = entry,
            Duration = defaultDuration,
        }
    elseif type(entry) == "table" then
        return {
            Name = tostring(entry.Name or entry.Title or "Task"),
            Duration = (entry.Duration ~= nil) and math.max(1, tonumber(entry.Duration) or defaultDuration) or nil,
            OnStart = entry.OnStart,
            OnEnd = entry.OnEnd,
        }
    end
    return nil
end

function ScheduleIsland.new(lib, config)
    config = config or {}
    local self = setmetatable({}, ScheduleIsland)

    self._lib = lib
    self._utils = lib and lib.Utils or nil
    self._alive = true
    self._connections = {}
    self._themeSubList = nil
    self._themeSubFn = nil
    self._boundWindow = nil
    self._isRainbow = false
    self._expandGen = 0

    self._queue = {}
    self._currentIndex = 1
    self._elapsed = 0
    self._running = false
    self._paused = false
    self._expanded = false
    self._editing = false
    self._visible = (config.Visible ~= false) and (config.Enabled ~= false)
    self._loop = (config.Loop ~= false)
    self._hideWhenIdle = (config.HideWhenIdle == true)
    self._defaultDuration = tonumber(config.DefaultDuration) or 20
    self._onTaskChanged = config.OnTaskChanged
    self._onPauseChanged = config.OnPauseChanged
    self._onQueueComplete = config.OnQueueComplete
    self._onReorder = config.OnReorder
    self._manualMode = false
    self._manualNextName = nil

    -- Live spring states (Width, Height, CornerRadius, PressScale)
    self._curW, self._velW, self._tgtW = COMPACT_W, 0, COMPACT_W
    self._curH, self._velH, self._tgtH = COMPACT_H, 0, COMPACT_H
    self._curR, self._velR, self._tgtR = COMPACT_RADIUS, 0, COMPACT_RADIUS
    self._curScale, self._velScale, self._tgtScale = 1, 0, 1

    self._accent = Color3.fromRGB(64, 168, 255)
    self._accent2 = Color3.fromRGB(160, 224, 255)
    self._subText = Color3.fromRGB(196, 210, 232)
    self._strokeCol = Color3.fromRGB(120, 178, 242)
    self._btnBg = Color3.fromRGB(36, 56, 92)
    self._btnHover = Color3.fromRGB(52, 82, 134)

    local gui = Instance.new("ScreenGui")
    gui.Name = "SyntaxisScheduleIsland_" .. string.format("%06x", math.random(0, 0xFFFFFF))
    gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true
    gui.DisplayOrder = tonumber(config.DisplayOrder) or 520
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    pcall(function() gui:SetAttribute("SyntaxisScheduleIsland", true) end)

    if self._utils and self._utils.SafeParentScreenGui then
        local ok, err = self._utils:SafeParentScreenGui(gui, config.Parent)
        if not ok then
            warn("[SyntaxisLib][ScheduleIsland] SafeParentScreenGui failed: " .. tostring(err))
            gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
        end
    else
        gui.Parent = config.Parent or Players.LocalPlayer:WaitForChild("PlayerGui")
    end
    self._gui = gui
    self._topOffset = tonumber(config.TopOffset) or computeTopOffset(gui)

    self:_buildUI()
    self:_bindTheme(config.Window or (lib and lib._ActiveWindow), config.Theme)

    if type(config.Tasks) == "table" and #config.Tasks > 0 then
        self:SetQueue(config.Tasks, config.AutoStart ~= false)
    else
        self:_refreshDisplay()
    end

    table.insert(self._connections, RunService.RenderStepped:Connect(function(dt)
        self:_step(dt)
    end))

    -- Collapse smoothly when clicking outside while expanded
    table.insert(self._connections, UserInputService.InputBegan:Connect(function(input)
        if not self._alive or not self._expanded then return end
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            local pos = input.Position
            if self._pill and self._pill.Visible then
                local p = self._pill.AbsolutePosition
                local s = self._pill.AbsoluteSize
                local inside = (pos.X >= p.X and pos.X <= p.X + s.X and pos.Y >= p.Y and pos.Y <= p.Y + s.Y)
                if not inside then
                    self:SetExpanded(false)
                end
            end
        end
    end))

    return self
end

function ScheduleIsland:_tween(inst, info, props)
    if not inst or not inst.Parent then return nil end
    local tw = TweenService:Create(inst, info, props)
    tw:Play()
    return tw
end

function ScheduleIsland:_buildUI()
    -- Clean self-contained Dynamic Island capsule (no clunky offset shadow)
    local pill = Instance.new("Frame")
    pill.Name = "IslandPill"
    pill.AnchorPoint = Vector2.new(0.5, 0)
    pill.Position = UDim2.new(0.5, 0, 0, self._topOffset)
    pill.Size = UDim2.fromOffset(COMPACT_W, COMPACT_H)
    pill.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    pill.BackgroundTransparency = 0.02
    pill.BorderSizePixel = 0
    pill.ClipsDescendants = true
    pill.Visible = self._visible
    pill.ZIndex = 2
    pill.Parent = self._gui
    self._pill = pill
    self._holder = pill

    local uiScale = Instance.new("UIScale")
    uiScale.Scale = 1
    uiScale.Parent = pill
    self._uiScale = uiScale

    local pillCorner = Instance.new("UICorner")
    pillCorner.CornerRadius = UDim.new(0, COMPACT_RADIUS)
    pillCorner.Parent = pill
    self._pillCorner = pillCorner

    local pillGrad = Instance.new("UIGradient")
    pillGrad.Rotation = 90
    pillGrad.Parent = pill
    self._pillGrad = pillGrad

    local pillStroke = Instance.new("UIStroke")
    pillStroke.Thickness = 1.15
    pillStroke.Transparency = 0.42
    pillStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    pillStroke.Parent = pill
    self._pillStroke = pillStroke

    -- Subtle matte noise grain matching SyntaxisLib's tactile panels
    local grain = Instance.new("ImageLabel")
    grain.Name = "MatteGrain"
    grain.Size = UDim2.fromScale(1, 1)
    grain.BackgroundTransparency = 1
    grain.Image = NOISE_TEXTURE
    grain.ImageTransparency = 0.94
    grain.ScaleType = Enum.ScaleType.Tile
    grain.TileSize = UDim2.fromOffset(128, 128)
    grain.ZIndex = 2
    grain.Parent = pill

    -- Clickable Header Area (always 46px tall at top of island)
    local headerBtn = Instance.new("TextButton")
    headerBtn.Name = "HeaderButton"
    headerBtn.Size = UDim2.new(1, 0, 0, COMPACT_H)
    headerBtn.BackgroundTransparency = 1
    headerBtn.Text = ""
    headerBtn.AutoButtonColor = false
    headerBtn.ZIndex = 7
    headerBtn.Parent = pill

    -- Middle-Left Status Dot (vertically centered in the 46px capsule like iOS Dynamic Island)
    -- Uses a fixed-size feathered radial glow ImageLabel with pure GPU cosine alpha breathing
    -- (zero pixel-snapping, zero hard edges, zero wrap/reset seam!)
    local dotRing = Instance.new("ImageLabel")
    dotRing.Name = "StatusDotHalo"
    dotRing.AnchorPoint = Vector2.new(0.5, 0.5)
    dotRing.Position = UDim2.new(0, 20, 0, COMPACT_H * 0.5)
    dotRing.Size = UDim2.fromOffset(26, 26)
    dotRing.BackgroundTransparency = 1
    dotRing.BorderSizePixel = 0
    dotRing.Image = GLOW_HALO_TEXTURE
    dotRing.ImageColor3 = self._accent
    dotRing.ImageTransparency = 0.45
    dotRing.ScaleType = Enum.ScaleType.Fit
    dotRing.ZIndex = 4
    dotRing.Parent = pill
    self._dotRing = dotRing

    local dot = Instance.new("Frame")
    dot.Name = "StatusDot"
    dot.AnchorPoint = Vector2.new(0.5, 0.5)
    dot.Position = UDim2.new(0, 20, 0, COMPACT_H * 0.5)
    dot.Size = UDim2.fromOffset(8, 8)
    dot.BackgroundColor3 = self._accent
    dot.BorderSizePixel = 0
    dot.ZIndex = 5
    local dotCorner = Instance.new("UICorner")
    dotCorner.CornerRadius = UDim.new(1, 0)
    dotCorner.Parent = dot
    dot.Parent = pill
    self._dot = dot

    -- Text container (centered vertically alongside middle-left dot, clear of bottom progress bar)
    local textBox = Instance.new("Frame")
    textBox.Name = "HeaderTextBox"
    textBox.Position = UDim2.new(0, 34, 0, 5)
    textBox.Size = UDim2.new(1, -48, 0, 32)
    textBox.BackgroundTransparency = 1
    textBox.ClipsDescendants = true
    textBox.ZIndex = 5
    textBox.Parent = pill
    self._textBox = textBox

    -- Top line left: Active Feature Name
    local titleLbl = Instance.new("TextLabel")
    titleLbl.Name = "ActiveTitle"
    titleLbl.Position = UDim2.new(0, 0, 0, 0)
    titleLbl.Size = UDim2.new(1, -72, 0, 17)
    titleLbl.BackgroundTransparency = 1
    titleLbl.Font = Enum.Font.GothamBold
    titleLbl.TextSize = 13
    titleLbl.TextColor3 = Color3.fromRGB(255, 255, 255)
    titleLbl.TextXAlignment = Enum.TextXAlignment.Left
    titleLbl.TextYAlignment = Enum.TextYAlignment.Center
    titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
    titleLbl.Text = "Idle"
    titleLbl.ZIndex = 5
    titleLbl.Parent = textBox
    self._titleLbl = titleLbl

    -- Top line right: Fixed-width tabular monospace Countdown Timer (fits HH:MM:SS cleanly)
    local timerLbl = Instance.new("TextLabel")
    timerLbl.Name = "TimerLabel"
    timerLbl.AnchorPoint = Vector2.new(1, 0)
    timerLbl.Position = UDim2.new(1, 0, 0, 0)
    timerLbl.Size = UDim2.new(0, 68, 0, 17)
    timerLbl.BackgroundTransparency = 1
    timerLbl.Font = Enum.Font.RobotoMono
    timerLbl.TextSize = 12
    timerLbl.TextColor3 = self._accent2
    timerLbl.TextXAlignment = Enum.TextXAlignment.Right
    timerLbl.TextYAlignment = Enum.TextYAlignment.Center
    timerLbl.Text = "--:--"
    timerLbl.ZIndex = 5
    if self._utils and self._utils.ApplyTabularFont then
        self._utils:ApplyTabularFont(timerLbl, Enum.FontWeight.Bold)
    end
    timerLbl.Parent = textBox
    self._timerLbl = timerLbl

    -- Second line (tiny subtitle): Next: <Next Feature>
    local nextLbl = Instance.new("TextLabel")
    nextLbl.Name = "NextSubtitle"
    nextLbl.Position = UDim2.new(0, 0, 0, 17)
    nextLbl.Size = UDim2.new(1, -18, 0, 14)
    nextLbl.BackgroundTransparency = 1
    nextLbl.Font = Enum.Font.GothamMedium
    nextLbl.TextSize = 10
    nextLbl.TextColor3 = self._subText
    nextLbl.TextTransparency = 0.18
    nextLbl.TextXAlignment = Enum.TextXAlignment.Left
    nextLbl.TextYAlignment = Enum.TextYAlignment.Center
    nextLbl.TextTruncate = Enum.TextTruncate.AtEnd
    nextLbl.Text = "Next: None"
    nextLbl.ZIndex = 5
    nextLbl.Parent = textBox
    self._nextLbl = nextLbl

    -- Subtle chevron indicator on second line right
    local chev = Instance.new("TextLabel")
    chev.Name = "Chevron"
    chev.AnchorPoint = Vector2.new(1, 0.5)
    chev.Position = UDim2.new(1, 0, 0, 24)
    chev.Size = UDim2.fromOffset(14, 14)
    chev.BackgroundTransparency = 1
    chev.Font = Enum.Font.GothamBold
    chev.TextSize = 10
    chev.TextColor3 = self._subText
    chev.TextTransparency = 0.35
    chev.Text = "v"
    chev.ZIndex = 5
    chev.Parent = textBox
    self._chev = chev

    -- Inset bottom progress bar: cleanly inside the flat bottom zone (never overlaps curved pill ends!)
    local progTrack = Instance.new("Frame")
    progTrack.Name = "ProgressTrack"
    progTrack.AnchorPoint = Vector2.new(0.5, 1)
    progTrack.Position = UDim2.new(0.5, 0, 0, COMPACT_H - 4)
    progTrack.Size = UDim2.new(1, -56, 0, 2)
    progTrack.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    progTrack.BackgroundTransparency = 0.88
    progTrack.BorderSizePixel = 0
    progTrack.ClipsDescendants = true
    progTrack.ZIndex = 5
    local ptCorner = Instance.new("UICorner")
    ptCorner.CornerRadius = UDim.new(1, 0)
    ptCorner.Parent = progTrack
    progTrack.Parent = pill

    local progFill = Instance.new("Frame")
    progFill.Name = "ProgressFill"
    progFill.Size = UDim2.fromScale(1, 1)
    progFill.BackgroundColor3 = Color3.new(1, 1, 1)
    progFill.BorderSizePixel = 0
    progFill.ZIndex = 5
    local pfCorner = Instance.new("UICorner")
    pfCorner.CornerRadius = UDim.new(1, 0)
    pfCorner.Parent = progFill
    local progGrad = Instance.new("UIGradient")
    progGrad.Parent = progFill
    progFill.Parent = progTrack
    self._progFill = progFill
    self._progGrad = progGrad

    -- Expandable Drawer wrapped in CanvasGroup for true iOS fade + scale choreography (no clipped text!)
    local drawer = Instance.new("CanvasGroup")
    drawer.Name = "ExpandedDrawer"
    drawer.Position = UDim2.new(0, 0, 0, COMPACT_H + 2)
    drawer.Size = UDim2.new(1, 0, 1, -(COMPACT_H + 2))
    drawer.BackgroundTransparency = 1
    drawer.BorderSizePixel = 0
    drawer.GroupTransparency = 1
    drawer.Visible = false
    drawer.ZIndex = 5
    drawer.Parent = pill
    self._drawer = drawer

    local drawerScale = Instance.new("UIScale")
    drawerScale.Scale = 0.94
    drawerScale.Parent = drawer
    self._drawerScale = drawerScale

    local divider = Instance.new("Frame")
    divider.Name = "Divider"
    divider.Position = UDim2.new(0, 14, 0, 0)
    divider.Size = UDim2.new(1, -28, 0, 1)
    divider.BackgroundColor3 = self._strokeCol
    divider.BackgroundTransparency = 0.72
    divider.BorderSizePixel = 0
    divider.ZIndex = 5
    divider.Parent = drawer
    self._divider = divider

    local upNextHdr = Instance.new("TextLabel")
    upNextHdr.Name = "UpNextHeader"
    upNextHdr.Position = UDim2.new(0, 14, 0, 6)
    upNextHdr.Size = UDim2.new(1, -28, 0, 14)
    upNextHdr.BackgroundTransparency = 1
    upNextHdr.Font = Enum.Font.GothamBold
    upNextHdr.TextSize = 9.5
    upNextHdr.TextColor3 = self._subText
    upNextHdr.TextTransparency = 0.32
    upNextHdr.TextXAlignment = Enum.TextXAlignment.Left
    upNextHdr.Text = "UP NEXT"
    upNextHdr.ZIndex = 5
    upNextHdr.Parent = drawer
    self._upNextHdr = upNextHdr

    -- Queue rows container (up to 3 upcoming in view mode; up to 4 including #1 in Edit mode)
    local queueList = Instance.new("Frame")
    queueList.Name = "QueueList"
    queueList.Position = UDim2.new(0, 14, 0, 22)
    queueList.Size = UDim2.new(1, -28, 0, 94)
    queueList.BackgroundTransparency = 1
    queueList.ZIndex = 5
    queueList.Parent = drawer
    self._queueRows = {}

    for i = 1, 4 do
        local row = Instance.new("Frame")
        row.Name = "QueueRow_" .. i
        row.Position = UDim2.new(0, 0, 0, (i - 1) * 23)
        row.Size = UDim2.new(1, 0, 0, 21)
        row.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
        row.BackgroundTransparency = 0.94
        row.BorderSizePixel = 0
        row.Visible = false
        row.ZIndex = 5
        local rc = Instance.new("UICorner")
        rc.CornerRadius = UDim.new(0, 6)
        rc.Parent = row
        row.Parent = queueList

        local idxLbl = Instance.new("TextLabel")
        idxLbl.Position = UDim2.new(0, 7, 0, 0)
        idxLbl.Size = UDim2.new(0, 18, 1, 0)
        idxLbl.BackgroundTransparency = 1
        idxLbl.Font = Enum.Font.GothamBold
        idxLbl.TextSize = 10
        idxLbl.TextColor3 = self._accent
        idxLbl.TextXAlignment = Enum.TextXAlignment.Left
        idxLbl.Text = "#" .. (i + 1)
        idxLbl.ZIndex = 6
        idxLbl.Parent = row

        local nameLbl = Instance.new("TextLabel")
        nameLbl.Position = UDim2.new(0, 26, 0, 0)
        nameLbl.Size = UDim2.new(1, -86, 1, 0)
        nameLbl.BackgroundTransparency = 1
        nameLbl.Font = Enum.Font.GothamMedium
        nameLbl.TextSize = 11
        nameLbl.TextColor3 = Color3.fromRGB(240, 244, 250)
        nameLbl.TextXAlignment = Enum.TextXAlignment.Left
        nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
        nameLbl.ZIndex = 6
        nameLbl.Parent = row

        local durLbl = Instance.new("TextLabel")
        durLbl.AnchorPoint = Vector2.new(1, 0)
        durLbl.Position = UDim2.new(1, -7, 0, 0)
        durLbl.Size = UDim2.new(0, 56, 1, 0)
        durLbl.BackgroundTransparency = 1
        durLbl.Font = Enum.Font.RobotoMono
        durLbl.TextSize = 10
        durLbl.TextColor3 = self._subText
        durLbl.TextTransparency = 0.2
        durLbl.TextXAlignment = Enum.TextXAlignment.Right
        durLbl.ZIndex = 6
        if self._utils and self._utils.ApplyTabularFont then
            self._utils:ApplyTabularFont(durLbl, Enum.FontWeight.Medium)
        end
        durLbl.Parent = row

        local moveWrap = Instance.new("Frame")
        moveWrap.Name = "MoveControls"
        moveWrap.AnchorPoint = Vector2.new(1, 0.5)
        moveWrap.Position = UDim2.new(1, -5, 0.5, 0)
        moveWrap.Size = UDim2.new(0, 42, 0, 17)
        moveWrap.BackgroundTransparency = 1
        moveWrap.Visible = false
        moveWrap.ZIndex = 7
        moveWrap.Parent = row

        local function makeMoveBtn(bName, glyph, xOff)
            local mb = Instance.new("TextButton")
            mb.Name = bName
            mb.Position = UDim2.new(0, xOff, 0, 0)
            mb.Size = UDim2.new(0, 19, 1, 0)
            mb.BackgroundColor3 = self._btnBg
            mb.BackgroundTransparency = 0.18
            mb.BorderSizePixel = 0
            mb.AutoButtonColor = false
            mb.Font = Enum.Font.GothamBold
            mb.TextSize = 11
            mb.TextColor3 = Color3.fromRGB(255, 255, 255)
            mb.Text = glyph
            mb.ZIndex = 7
            local mc = Instance.new("UICorner")
            mc.CornerRadius = UDim.new(0, 5)
            mc.Parent = mb
            local ms = Instance.new("UIStroke")
            ms.Thickness = 1
            ms.Color = self._strokeCol
            ms.Transparency = 0.52
            ms.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
            ms.Parent = mb
            mb.Parent = moveWrap
            mb.MouseEnter:Connect(function()
                if mb.Active then
                    self:_tween(mb, TWEEN_FAST, { BackgroundColor3 = self._btnHover, BackgroundTransparency = 0.04 })
                end
            end)
            mb.MouseLeave:Connect(function()
                self:_tween(mb, TWEEN_FAST, { BackgroundColor3 = self._btnBg, BackgroundTransparency = 0.18 })
            end)
            return mb, ms
        end

        local upBtn, upStroke = makeMoveBtn("MoveUp", "^", 0)
        local downBtn, downStroke = makeMoveBtn("MoveDown", "v", 23)

        local slotIdx = i
        upBtn.MouseButton1Click:Connect(function()
            self:_moveQueueRow(slotIdx, -1)
        end)
        downBtn.MouseButton1Click:Connect(function()
            self:_moveQueueRow(slotIdx, 1)
        end)

        self._queueRows[i] = {
            Row = row,
            Idx = idxLbl,
            Name = nameLbl,
            Dur = durLbl,
            MoveWrap = moveWrap,
            UpBtn = upBtn,
            UpStroke = upStroke,
            DownBtn = downBtn,
            DownStroke = downStroke,
        }
    end

    -- Bottom Action Buttons: Pause/Resume, Skip >, and Edit (with clean spacing)
    local actions = Instance.new("Frame")
    actions.Name = "ActionRow"
    actions.AnchorPoint = Vector2.new(0, 1)
    actions.Position = UDim2.new(0, 14, 1, -10)
    actions.Size = UDim2.new(1, -28, 0, 28)
    actions.BackgroundTransparency = 1
    actions.ZIndex = 6
    actions.Parent = drawer

    local function makeActionBtn(name, text, xScale, xOffset, wScale, wOffset)
        local btn = Instance.new("TextButton")
        btn.Name = name
        btn.Position = UDim2.new(xScale, xOffset, 0, 0)
        btn.Size = UDim2.new(wScale, wOffset, 1, 0)
        btn.BackgroundColor3 = self._btnBg
        btn.BackgroundTransparency = 0.12
        btn.BorderSizePixel = 0
        btn.AutoButtonColor = false
        btn.Font = Enum.Font.GothamBold
        btn.TextSize = 11.5
        btn.TextColor3 = Color3.fromRGB(255, 255, 255)
        btn.Text = text
        btn.ZIndex = 6
        local bc = Instance.new("UICorner")
        bc.CornerRadius = UDim.new(0, 8)
        bc.Parent = btn
        local bs = Instance.new("UIStroke")
        bs.Thickness = 1
        bs.Color = self._strokeCol
        bs.Transparency = 0.45
        bs.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
        bs.Parent = btn
        btn.Parent = actions

        btn.MouseEnter:Connect(function()
            if name == "EditButton" and self._editing then return end
            self:_tween(btn, TWEEN_FAST, { BackgroundColor3 = self._btnHover, BackgroundTransparency = 0.02 })
        end)
        btn.MouseLeave:Connect(function()
            if name == "EditButton" and self._editing then return end
            self:_tween(btn, TWEEN_FAST, { BackgroundColor3 = self._btnBg, BackgroundTransparency = 0.12 })
        end)
        return btn, bs
    end

    self._pauseBtn, self._pauseStroke = makeActionBtn("PauseButton", "Pause", 0, 0, 0.37, -4)
    self._skipBtn, self._skipStroke = makeActionBtn("SkipButton", "Skip >", 0.37, 2, 0.37, -4)
    self._editBtn, self._editStroke = makeActionBtn("EditButton", "Edit", 0.74, 4, 0.26, -4)

    -- Tactile iOS press squish -> spring release into expand/collapse
    headerBtn.MouseButton1Down:Connect(function()
        self._tgtScale = 0.965
    end)
    headerBtn.MouseButton1Up:Connect(function()
        self._tgtScale = 1
    end)
    headerBtn.MouseLeave:Connect(function()
        self._tgtScale = 1
    end)
    headerBtn.MouseButton1Click:Connect(function()
        self._tgtScale = 1
        self:SetExpanded(not self._expanded)
    end)

    self._pauseBtn.MouseButton1Click:Connect(function()
        self:TogglePause()
    end)

    self._skipBtn.MouseButton1Click:Connect(function()
        self:Skip()
    end)

    self._editBtn.MouseButton1Click:Connect(function()
        self:SetEditing(not self._editing)
    end)
end

function ScheduleIsland:ApplyTheme(theme)
    if type(theme) == "string" and self._lib and self._lib.Themes and self._lib.Themes.Get then
        theme = self._lib.Themes:Get(theme)
    end
    if type(theme) ~= "table" then return end

    self._isRainbow = (theme.IsRainbow == true)
    local topCol, botCol = computeSurfaceColors(theme)
    local accent = resolveAccent(theme)
    local accent2 = theme.Accent2 or theme.GlassRim or accent:Lerp(Color3.new(1, 1, 1), 0.38)
    local subText = theme.SubText or Color3.fromRGB(205, 218, 238)
    local strokeCol = theme.Stroke or accent

    self._accent = accent
    self._accent2 = accent2
    self._subText = subText
    self._strokeCol = strokeCol

    local btnCol = (typeof(theme.Button) == "ColorSequence" and #theme.Button.Keypoints > 0)
        and theme.Button.Keypoints[1].Value or (theme.BoxBg or Color3.fromRGB(36, 56, 92))
    local btnHov = (typeof(theme.ButtonHover) == "ColorSequence" and #theme.ButtonHover.Keypoints > 0)
        and theme.ButtonHover.Keypoints[1].Value or btnCol:Lerp(accent, 0.35)
    self._btnBg = btnCol:Lerp(Color3.fromRGB(16, 17, 21), 0.25)
    self._btnHover = btnHov

    if self._pillGrad then
        self._pillGrad.Color = ColorSequence.new(topCol, botCol)
    end
    if self._pillStroke and not self._isRainbow then
        self._pillStroke.Color = strokeCol
    end
    if self._divider then
        self._divider.BackgroundColor3 = strokeCol
    end
    if self._nextLbl then
        self._nextLbl.TextColor3 = subText
    end
    if self._chev then
        self._chev.TextColor3 = subText
    end
    if self._upNextHdr then
        self._upNextHdr.TextColor3 = subText
    end
    if self._timerLbl and not self._isRainbow then
        self._timerLbl.TextColor3 = accent2
    end
    if self._progGrad and not self._isRainbow then
        self._progGrad.Color = ColorSequence.new(accent, accent2)
    end
    if not self._paused and self._running and not self._isRainbow then
        if self._dot then self._dot.BackgroundColor3 = accent end
        if self._dotRing then self._dotRing.ImageColor3 = accent end
    end
    for _, r in ipairs(self._queueRows) do
        r.Idx.TextColor3 = accent
        r.Dur.TextColor3 = subText
        if r.UpBtn then
            r.UpBtn.BackgroundColor3 = self._btnBg
            r.UpStroke.Color = strokeCol
        end
        if r.DownBtn then
            r.DownBtn.BackgroundColor3 = self._btnBg
            r.DownStroke.Color = strokeCol
        end
    end
    if self._pauseBtn then
        self._pauseBtn.BackgroundColor3 = self._btnBg
        self._pauseStroke.Color = strokeCol
    end
    if self._skipBtn then
        self._skipBtn.BackgroundColor3 = self._btnBg
        self._skipStroke.Color = strokeCol
    end
    if self._editBtn then
        self._editBtn.BackgroundColor3 = self._editing and accent or self._btnBg
        self._editStroke.Color = self._editing and accent2 or strokeCol
    end
end

function ScheduleIsland:_bindTheme(win, fallbackThemeName)
    self._boundWindow = win
    local initialTheme = nil
    if win and win.Context and win.Context.ActiveTheme then
        initialTheme = win.Context.ActiveTheme
    elseif self._lib and self._lib._ActiveTheme then
        initialTheme = self._lib._ActiveTheme
    elseif self._lib and self._lib.Themes and self._lib.Themes.Get then
        initialTheme = self._lib.Themes:Get(fallbackThemeName or "Sapphire")
    end
    if initialTheme then
        self:ApplyTheme(initialTheme)
    end

    local subs = win and win.Context and win.Context.State and win.Context.State.themeSubscribers
    if type(subs) == "table" then
        local fn = function(theme)
            if not self._alive then return end
            self:ApplyTheme(theme)
        end
        table.insert(subs, fn)
        self._themeSubList = subs
        self._themeSubFn = fn
    end
end

function ScheduleIsland:_getNextIndex(offset)
    local n = #self._queue
    if n <= 1 or offset >= n then return nil end
    local idx = self._currentIndex + offset
    if self._loop then
        return ((idx - 1) % n) + 1
    else
        if idx <= n then return idx end
        return nil
    end
end

function ScheduleIsland:_getEditSlotIndex(slot)
    local n = #self._queue
    if n == 0 or slot < 1 or slot > n then return nil end
    if slot == 1 then
        return self._currentIndex
    end
    return self:_getNextIndex(slot - 1)
end

function ScheduleIsland:_computeExpandedHeight()
    local shown = 0
    if self._editing then
        shown = math.min(4, #self._queue)
    else
        for i = 1, 3 do
            if self:_getNextIndex(i) ~= nil then
                shown = shown + 1
            end
        end
    end
    local queueH = (shown > 0) and (shown * 23 + 26) or 26
    return COMPACT_H + 2 + queueH + 40
end

function ScheduleIsland:SetExpanded(expanded)
    expanded = (expanded == true)
    if self._expanded == expanded then return end
    self._expanded = expanded
    self._expandGen = self._expandGen + 1
    local gen = self._expandGen

    self._tgtW = expanded and EXPANDED_W or COMPACT_W
    self._tgtH = expanded and self:_computeExpandedHeight() or COMPACT_H
    self._tgtR = expanded and EXPANDED_RADIUS or COMPACT_RADIUS

    if self._chev then
        self:_tween(self._chev, TWEEN_HANDOFF, { Rotation = expanded and 180 or 0 })
    end

    if expanded then
        self:_refreshQueueRows()
        if self._drawer then
            self._drawer.Visible = true
            self._drawer.GroupTransparency = 1
            if self._drawerScale then self._drawerScale.Scale = 0.94 end
            -- iOS choreography: slight 35ms lead for capsule expansion, then crisp fade + scale in
            task.delay(0.035, function()
                if self._alive and self._expandGen == gen and self._drawer then
                    self:_tween(self._drawer, TWEEN_CONTENT_IN, { GroupTransparency = 0 })
                    if self._drawerScale then
                        self:_tween(self._drawerScale, TWEEN_CONTENT_IN, { Scale = 1 })
                    end
                end
            end)
        end
    else
        if self._editing then
            self:SetEditing(false)
        end
        -- Fade drawer content out cleanly BEFORE capsule finishes shrinking (no clipped text!)
        if self._drawer then
            self:_tween(self._drawer, TWEEN_CONTENT_OUT, { GroupTransparency = 1 })
            if self._drawerScale then
                self:_tween(self._drawerScale, TWEEN_CONTENT_OUT, { Scale = 0.94 })
            end
            task.delay(0.11, function()
                if self._alive and self._expandGen == gen and not self._expanded and self._drawer then
                    self._drawer.Visible = false
                end
            end)
        end
    end
end

function ScheduleIsland:IsExpanded()
    return self._expanded == true
end

function ScheduleIsland:_pulseHandoff()
    if not self._titleLbl or not self._nextLbl then return end
    -- Organic Dynamic Island width pulse on task switch
    self._velW = self._velW + 180
    self._titleLbl.Position = UDim2.new(0, 0, 0, 7)
    self._titleLbl.TextTransparency = 0.65
    self._nextLbl.Position = UDim2.new(0, 0, 0, 23)
    self._nextLbl.TextTransparency = 0.75
    self:_tween(self._titleLbl, TWEEN_HANDOFF, { Position = UDim2.new(0, 0, 0, 0), TextTransparency = 0 })
    self:_tween(self._nextLbl, TWEEN_HANDOFF, { Position = UDim2.new(0, 0, 0, 17), TextTransparency = 0.18 })
    if self._pillStroke then
        self._pillStroke.Transparency = 0.08
        self:_tween(self._pillStroke, TWEEN_HANDOFF, { Transparency = 0.42 })
    end
end

function ScheduleIsland:SetEditing(editing)
    editing = (editing == true)
    if self._editing == editing then return end
    self._editing = editing

    if self._editBtn then
        self._editBtn.Text = editing and "Done" or "Edit"
        self:_tween(self._editBtn, TWEEN_FAST, {
            BackgroundColor3 = editing and self._accent or self._btnBg,
            BackgroundTransparency = editing and 0.04 or 0.12,
        })
        if self._editStroke then
            self._editStroke.Color = editing and self._accent2 or self._strokeCol
        end
    end
    self:_refreshQueueRows()
    if self._expanded then
        self._tgtH = self:_computeExpandedHeight()
    end
end

function ScheduleIsland:IsEditing()
    return self._editing == true
end

function ScheduleIsland:_moveQueueRow(rowSlot, delta)
    if not self._editing then return end
    local maxSlots = math.min(4, #self._queue)
    local targetSlot = rowSlot + delta
    if targetSlot < 1 or targetSlot > maxSlots then return end
    local idxA = self:_getEditSlotIndex(rowSlot)
    local idxB = self:_getEditSlotIndex(targetSlot)
    if not idxA or not idxB or idxA == idxB then return end

    -- Swap tasks in queue; if #1 changed, restart timer for the new #1 active task
    local touchesActive = (idxA == self._currentIndex or idxB == self._currentIndex)
    self._queue[idxA], self._queue[idxB] = self._queue[idxB], self._queue[idxA]
    if touchesActive then
        self._elapsed = 0
        local newActive = self._queue[self._currentIndex]
        if newActive and type(self._onTaskChanged) == "function" then
            pcall(self._onTaskChanged, newActive, self._currentIndex)
        end
    end
    self:_refreshDisplay()

    -- Smooth 180ms swap slide animation + subtle highlight pulse on the moved row
    local rowMoved = self._queueRows[targetSlot]
    local rowOther = self._queueRows[rowSlot]
    local yFrom = (rowSlot - 1) * 23
    local yTo = (targetSlot - 1) * 23
    if rowMoved and rowMoved.Row then
        rowMoved.Row.Position = UDim2.new(0, 0, 0, yFrom)
        rowMoved.Row.BackgroundColor3 = self._accent
        rowMoved.Row.BackgroundTransparency = 0.72
        self:_tween(rowMoved.Row, TWEEN_CONTENT_IN, {
            Position = UDim2.new(0, 0, 0, yTo),
            BackgroundColor3 = Color3.fromRGB(255, 255, 255),
            BackgroundTransparency = 0.94,
        })
    end
    if rowOther and rowOther.Row then
        rowOther.Row.Position = UDim2.new(0, 0, 0, yTo)
        self:_tween(rowOther.Row, TWEEN_CONTENT_IN, {
            Position = UDim2.new(0, 0, 0, yFrom),
        })
    end

    if type(self._onReorder) == "function" then
        local names = {}
        for _, t in ipairs(self._queue) do
            table.insert(names, t.Name)
        end
        pcall(self._onReorder, names, self._queue)
    end
end

function ScheduleIsland:_refreshQueueRows()
    local isEdit = (self._editing == true) and (#self._queue > 1)
    local visibleCount = 0
    if isEdit then
        visibleCount = math.min(4, #self._queue)
    else
        for i = 1, 3 do
            if self:_getNextIndex(i) ~= nil then
                visibleCount = visibleCount + 1
            end
        end
    end

    for i = 1, 4 do
        local rowInfo = self._queueRows[i]
        local idx = nil
        if isEdit then
            if i <= visibleCount then
                idx = self:_getEditSlotIndex(i)
            end
        elseif i <= 3 then
            idx = self:_getNextIndex(i)
        end

        if idx and self._queue[idx] then
            local t = self._queue[idx]
            rowInfo.Row.Visible = true
            rowInfo.Idx.Text = isEdit and ("#" .. i) or ("#" .. (i + 1))
            rowInfo.Name.Text = t.Name
            rowInfo.Name.Size = isEdit and UDim2.new(1, -76, 1, 0) or UDim2.new(1, -86, 1, 0)
            rowInfo.Dur.Text = t.Duration and formatClock(t.Duration) or "Live"
            rowInfo.Dur.Visible = not isEdit
            if rowInfo.MoveWrap then
                rowInfo.MoveWrap.Visible = isEdit
                if isEdit then
                    local canUp = (i > 1)
                    local canDown = (i < visibleCount)
                    rowInfo.UpBtn.Active = canUp
                    rowInfo.UpBtn.TextTransparency = canUp and 0 or 0.65
                    rowInfo.UpBtn.BackgroundTransparency = canUp and 0.18 or 0.65
                    rowInfo.DownBtn.Active = canDown
                    rowInfo.DownBtn.TextTransparency = canDown and 0 or 0.65
                    rowInfo.DownBtn.BackgroundTransparency = canDown and 0.18 or 0.65
                end
            end
        else
            rowInfo.Row.Visible = false
        end
    end
    if self._upNextHdr then
        if visibleCount == 0 then
            self._upNextHdr.Text = "QUEUE EMPTY"
        elseif isEdit then
            self._upNextHdr.Text = "EDIT ORDER"
        else
            self._upNextHdr.Text = "UP NEXT"
        end
    end
end

function ScheduleIsland:_refreshDisplay()
    local cur = self._queue[self._currentIndex]
    if not cur or not self._running then
        if self._titleLbl then self._titleLbl.Text = "Schedule Idle" end
        if self._timerLbl then self._timerLbl.Text = "--:--" end
        if self._nextLbl then self._nextLbl.Text = "Next: None" end
        if self._progFill then self._progFill.Size = UDim2.fromScale(0, 1) end
        local idleCol = Color3.fromRGB(130, 138, 152)
        if self._dot then self._dot.BackgroundColor3 = idleCol end
        if self._dotRing then
            self._dotRing.ImageColor3 = idleCol
            self._dotRing.ImageTransparency = 0.85
        end
        if self._pauseBtn then self._pauseBtn.Text = "Start" end
        if self._pill and self._hideWhenIdle then
            self._pill.Visible = false
        end
        self:_refreshQueueRows()
        return
    end

    if self._pill then
        self._pill.Visible = self._visible
    end
    if self._titleLbl then
        self._titleLbl.Text = cur.Name
    end
    local nextName = self._manualMode and self._manualNextName or nil
    if not nextName then
        local nextIdx = self:_getNextIndex(1)
        nextName = (nextIdx and self._queue[nextIdx]) and self._queue[nextIdx].Name or "Done"
    end
    if self._nextLbl then
        self._nextLbl.Text = "Next: " .. tostring(nextName)
    end
    if self._pauseBtn then
        self._pauseBtn.Text = self._paused and "Resume" or "Pause"
    end
    local dotCol = self._paused and Color3.fromRGB(250, 196, 82) or self._accent
    if self._dot then self._dot.BackgroundColor3 = dotCol end
    if self._dotRing then self._dotRing.ImageColor3 = dotCol end
    self:_refreshQueueRows()
    if self._expanded then
        self._tgtH = self:_computeExpandedHeight()
    end
end

function ScheduleIsland:_advance(isSkip)
    if #self._queue == 0 then
        self._running = false
        self:_refreshDisplay()
        return
    end

    local prevTask = self._queue[self._currentIndex]
    if prevTask and type(prevTask.OnEnd) == "function" then
        pcall(prevTask.OnEnd, prevTask, isSkip == true)
    end

    local nextIdx = self:_getNextIndex(1)
    if not nextIdx then
        self._running = false
        self._elapsed = 0
        self:_refreshDisplay()
        if type(self._onQueueComplete) == "function" then
            pcall(self._onQueueComplete)
        end
        return
    end

    self._currentIndex = nextIdx
    self._elapsed = 0
    local curTask = self._queue[self._currentIndex]
    if curTask and type(curTask.OnStart) == "function" then
        pcall(curTask.OnStart, curTask)
    end
    if type(self._onTaskChanged) == "function" then
        pcall(self._onTaskChanged, curTask, self._currentIndex)
    end
    self:_refreshDisplay()
    self:_pulseHandoff()
end

function ScheduleIsland:_step(dt)
    if not self._alive or not self._pill then return end
    local stepDt = math.min(dt, 1 / 30)

    -- 1. Real 2nd-order Spring Physics for Dynamic Island morph (interruptible & velocity-preserving!)
    local freq = self._expanded and SPRING_OPEN_FREQ or SPRING_CLOSE_FREQ
    local damp = self._expanded and SPRING_OPEN_DAMP or SPRING_CLOSE_DAMP

    if self._curW ~= self._tgtW or self._velW ~= 0 then
        self._curW, self._velW = stepSpring(self._curW, self._velW, self._tgtW, freq, damp, stepDt)
    end
    if self._curH ~= self._tgtH or self._velH ~= 0 then
        self._curH, self._velH = stepSpring(self._curH, self._velH, self._tgtH, freq, damp, stepDt)
    end
    if self._curR ~= self._tgtR or self._velR ~= 0 then
        self._curR, self._velR = stepSpring(self._curR, self._velR, self._tgtR, freq, damp, stepDt)
    end
    if self._curScale ~= self._tgtScale or self._velScale ~= 0 then
        self._curScale, self._velScale = stepSpring(self._curScale, self._velScale, self._tgtScale, 32, 0.78, stepDt)
    end

    self._pill.Size = UDim2.fromOffset(math.max(120, math.floor(self._curW + 0.5)), math.max(36, math.floor(self._curH + 0.5)))
    if self._pillCorner then
        self._pillCorner.CornerRadius = UDim.new(0, math.max(8, math.floor(self._curR + 0.5)))
    end
    if self._uiScale then
        -- Responsive mobile scale so top-center pill never crowds top-left icons or top-right StatusBar
        local vp = self._gui and self._gui.AbsoluteSize or Vector2.new(1280, 720)
        local vw = math.max(vp.X, 1)
        local vh = math.max(vp.Y, 1)
        local isTouchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
        local isCompact = isTouchOnly or vw <= 960 or vh <= 500
        local respScale = isCompact and math.clamp((vw * 0.27) / COMPACT_W, 0.68, 0.86) or 1
        self._uiScale.Scale = math.clamp(self._curScale * respScale, 0.62, 1.06)
    end

    -- 2. 60 FPS smooth monotonic Rainbow sync
    if self._isRainbow then
        local h0 = (os.clock() * 0.16) % 1
        local c0 = Color3.fromHSV(h0, 0.72, 1.0)
        local c1 = Color3.fromHSV((h0 + 0.14) % 1, 0.72, 1.0)
        if self._pillStroke then self._pillStroke.Color = c0 end
        if self._timerLbl then self._timerLbl.TextColor3 = c1 end
        if self._progGrad then self._progGrad.Color = ColorSequence.new(c0, c1) end
        if self._running and not self._paused then
            if self._dot then self._dot.BackgroundColor3 = c0 end
            if self._dotRing then self._dotRing.ImageColor3 = c0 end
        end
    end

    if not self._running then return end
    local cur = self._queue[self._currentIndex]
    if not cur then return end

    if not self._paused then
        self._elapsed = self._elapsed + dt
    end

    -- Pure GPU cosine alpha breathing on fixed-size feathered radial glow (100% silky, zero snapping)
    if self._dotRing then
        if not self._paused then
            local breathe = 0.5 - 0.5 * math.cos(os.clock() * 2.8) -- smooth 0..1..0 continuous wave
            self._dotRing.ImageTransparency = 0.82 - breathe * 0.68 -- 0.82 (soft) <-> 0.14 (radiant)
            if self._dot then
                self._dot.BackgroundTransparency = 0.14 - breathe * 0.14
            end
        else
            self._dotRing.ImageTransparency = 0.72
            if self._dot then
                self._dot.BackgroundTransparency = 0
            end
        end
    end

    if cur.Duration then
        local rem = math.max(0, cur.Duration - self._elapsed)
        if self._timerLbl then
            self._timerLbl.Text = self._paused and "PAUSED" or formatClock(rem)
        end
        local ratio = math.clamp(rem / cur.Duration, 0, 1)
        if self._progFill then
            self._progFill.Size = UDim2.fromScale(ratio, 1)
        end
        if not self._paused and self._elapsed >= cur.Duration then
            self:_advance(false)
        end
    else
        if self._timerLbl then
            self._timerLbl.Text = self._paused and "PAUSED" or formatClock(self._elapsed)
        end
        if self._progFill then
            local wave = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(os.clock() * 2.2))
            self._progFill.Size = UDim2.fromScale(wave, 1)
        end
    end
end

function ScheduleIsland:SetQueue(tasks, autoStart)
    self._manualMode = false
    self._manualNextName = nil
    local oldCur = self._queue[self._currentIndex]
    local oldName = oldCur and oldCur.Name or nil
    local oldDuration = oldCur and oldCur.Duration or nil

    local normalized = {}
    if type(tasks) == "table" then
        for _, item in ipairs(tasks) do
            local norm = normalizeTask(item, self._defaultDuration)
            if norm then
                table.insert(normalized, norm)
            end
        end
    end
    self._queue = normalized

    if #self._queue == 0 then
        self._currentIndex = 1
        self._running = false
        self:_refreshDisplay()
        return
    end

    local foundIdx = nil
    if oldName and self._running then
        for i, t in ipairs(self._queue) do
            if t.Name == oldName then
                foundIdx = i
                break
            end
        end
    end
    if foundIdx then
        self._currentIndex = foundIdx
        if self._queue[foundIdx].Duration ~= oldDuration then
            self._elapsed = 0
        end
    else
        self._currentIndex = 1
        self._elapsed = 0
    end

    if autoStart ~= false then
        self._running = true
        self._paused = false
    end
    self:_refreshDisplay()
end

function ScheduleIsland:SetCurrent(name, duration, nextName)
    self._manualMode = true
    self._manualNextName = nextName
    self._queue = {
        { Name = tostring(name or "Task"), Duration = duration and math.max(1, tonumber(duration) or 10) or nil }
    }
    self._currentIndex = 1
    self._elapsed = 0
    self._running = true
    self._paused = false
    self:_refreshDisplay()
    self:_pulseHandoff()
end

function ScheduleIsland:Start()
    if #self._queue == 0 then return end
    self._running = true
    self._paused = false
    self._elapsed = 0
    local cur = self._queue[self._currentIndex]
    if cur and type(cur.OnStart) == "function" then
        pcall(cur.OnStart, cur)
    end
    self:_refreshDisplay()
    self:_pulseHandoff()
end

function ScheduleIsland:Pause()
    if not self._running or self._paused then return end
    self._paused = true
    if type(self._onPauseChanged) == "function" then
        pcall(self._onPauseChanged, true)
    end
    self:_refreshDisplay()
end

function ScheduleIsland:Resume()
    if not self._running then
        self:Start()
        return
    end
    if not self._paused then return end
    self._paused = false
    if type(self._onPauseChanged) == "function" then
        pcall(self._onPauseChanged, false)
    end
    self:_refreshDisplay()
end

function ScheduleIsland:TogglePause()
    if not self._running then
        self:Start()
    elseif self._paused then
        self:Resume()
    else
        self:Pause()
    end
end

function ScheduleIsland:Skip()
    if #self._queue == 0 then return end
    self._running = true
    self:_advance(true)
end

function ScheduleIsland:Stop()
    self._running = false
    self._paused = false
    self._elapsed = 0
    self:_refreshDisplay()
end

function ScheduleIsland:SetVisible(visible)
    self._visible = (visible == true)
    if self._pill then
        self._pill.Visible = self._visible and not (self._hideWhenIdle and not self._running)
    end
end

function ScheduleIsland:SetEnabled(enabled)
    self:SetVisible(enabled == true)
end

function ScheduleIsland:IsEnabled()
    return self._visible == true
end

function ScheduleIsland:GetState()
    local cur = self._queue[self._currentIndex]
    local nextIdx = self:_getNextIndex(1)
    return {
        Running = self._running,
        Paused = self._paused,
        Expanded = self._expanded,
        CurrentTask = cur and cur.Name or nil,
        NextTask = (nextIdx and self._queue[nextIdx]) and self._queue[nextIdx].Name or self._manualNextName,
        Remaining = (cur and cur.Duration) and math.max(0, cur.Duration - self._elapsed) or nil,
        Elapsed = self._elapsed,
        QueueCount = #self._queue,
    }
end

function ScheduleIsland:Destroy()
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
    self._pill = nil
    self._holder = nil
end

return ScheduleIsland
