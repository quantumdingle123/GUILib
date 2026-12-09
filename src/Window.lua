-- ==============================================================================
-- [ SYNTAXIS GUI LIBRARY - MODULE: Window.lua ]
-- Manages Window lifecycle, Sidebar tabs, Theme engine, Transparency engine, and Cleanup.
-- ==============================================================================

local RunService = game:GetService("RunService")

local WINDOW_BLUR_NAME = "Syntaxis_WindowBlur"
local DEFAULT_LOADER_ICON = "rbxassetid://71471996876777"
local DEFAULT_TOGGLE_ICON = "rbxassetid://124076227136175"
local ORB_BLACK_BG = Color3.fromRGB(15, 15, 18)

local function resolveOrbAccent(theme)
    local accent = (theme and theme.Accent) or Color3.fromRGB(64, 168, 255)
    local luma = accent.R * 0.299 + accent.G * 0.587 + accent.B * 0.114
    if luma < 0.45 and theme then
        local fallback = theme.Accent2 or theme.GlassRim or Color3.fromRGB(228, 234, 244)
        local rim = theme.GlassRim or Color3.fromRGB(255, 255, 255)
        return fallback:Lerp(rim, 0.35)
    end
    return accent
end

local Window = {}

function Window:Create(lib, config)
    config = config or {}
    local Themes = lib.Themes
    local Animations = lib.Animations
    local Utils = lib.Utils
    local Modals = lib.Modals
    local Components = lib.Components
    local Panels = lib.Panels

    if Utils and Utils.ElevateIdentity then
        Utils:ElevateIdentity(7)
    end

    local rawGuiName = config.GuiName
    local isCamouflage = (config.Camouflage ~= false)

    local cleanupContainers = {}
    if Utils and Utils.GetCleanupContainers then
        cleanupContainers = Utils:GetCleanupContainers(config.Parent)
    else
        pcall(function() table.insert(cleanupContainers, Utils:GetSafeParent()) end)
    end
    for _, container in ipairs(cleanupContainers) do
        local okChildren, children = pcall(function() return container:GetChildren() end)
        if okChildren and type(children) == "table" then
            for _, child in ipairs(children) do
                pcall(function()
                    if child:GetAttribute("SyntaxisInstance") == true
                       or (rawGuiName and (child.Name == rawGuiName or child.Name == (tostring(rawGuiName) .. "_StatusBar")))
                       or child.Name == "SyntaxHubGUI"
                       or child.Name == "SyntaxHubStatusBar" then
                        child:Destroy()
                    end
                end)
            end
        end
    end

    local okLighting, resolvedBlurParent = pcall(function()
        return config.BlurParent or game:GetService("Lighting")
    end)
    local blurParent = (okLighting and typeof(resolvedBlurParent) == "Instance") and resolvedBlurParent or nil
    if blurParent then
        local okBlurChildren, blurChildren = pcall(function() return blurParent:GetChildren() end)
        if okBlurChildren and type(blurChildren) == "table" then
            for _, child in ipairs(blurChildren) do
                pcall(function()
                    if child:IsA("BlurEffect") and child.Name == WINDOW_BLUR_NAME then
                        child:Destroy()
                    end
                end)
            end
        end
    end

    local mainUI = Instance.new("ScreenGui")
    if rawGuiName then
        mainUI.Name = rawGuiName
    elseif isCamouflage then
        local randId = string.format("%08x", math.random(0x10000000, 0x7FFFFFFF))
        mainUI.Name = "G_" .. randId
    else
        mainUI.Name = "SyntaxHubGUI"
    end

    mainUI.ResetOnSpawn = false
    mainUI.DisplayOrder = 999999999
    -- Sibling ZIndexBehavior prevents translucent parent containers from rendering over child text/toggles
    mainUI.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    pcall(function() mainUI:SetAttribute("SyntaxisInstance", true) end)

    local sharedState = config.State or {}
    sharedState.activeStealButtons = sharedState.activeStealButtons or {}
    sharedState.themeSubscribers = sharedState.themeSubscribers or {}
    sharedState.themeName = config.Theme or sharedState.themeName or "Sapphire"
    if sharedState.isOpn == nil then sharedState.isOpn = true end
    sharedState.curCat = sharedState.curCat or 1
    sharedState.spSortChoice = sharedState.spSortChoice or "Value (Money/s)"
    sharedState.spSortIndex = sharedState.spSortIndex or 1

    local activeTheme = Themes:Get(sharedState.themeName)

    local ctx = {
        Library = lib,
        Themes = Themes,
        Animations = Animations,
        Utils = Utils,
        Modals = Modals,
        Components = Components,
        Panels = Panels,
        ScreenGui = mainUI,
        State = sharedState,
        ActiveTheme = activeTheme,
        Connections = {},
        Tabs = {},
        TabButtons = {},
        ThemeButtons = {},
        SearchIndex = {},
        Categories = {},
        IsAlive = true
    }

    function ctx:RegisterSearchItem(title, desc, itemObj, categoryObj)
        if not self.SearchIndex then self.SearchIndex = {} end
        local inst = (type(itemObj) == "table" and itemObj.Instance) or itemObj
        table.insert(self.SearchIndex, {
            Title = tostring(title or ""),
            Desc = tostring(desc or ""),
            Instance = inst,
            Category = categoryObj
        })
    end

    local winSize = config.Size or UDim2.new(0, 510, 0, 345)

    local function mutedStroke(col, amt)
        if Utils and Utils.MutedStrokeColor then
            return Utils:MutedStrokeColor(col, amt)
        end
        return col
    end

    local function matteChassisSeq(mainSeq, dropBg)
        local base = dropBg or Color3.fromRGB(16, 18, 22)
        if typeof(mainSeq) ~= "ColorSequence" then
            return ColorSequence.new(base)
        end
        local out = {}
        for _, kp in ipairs(mainSeq.Keypoints) do
            table.insert(out, ColorSequenceKeypoint.new(kp.Time, kp.Value:Lerp(base, 0.18)))
        end
        return ColorSequence.new(out)
    end

    local function matteWellSeq(mainSeq, dropBg)
        local base = dropBg or Color3.fromRGB(14, 16, 20)
        local deep = base:Lerp(Color3.fromRGB(8, 10, 14), 0.35)
        if typeof(mainSeq) ~= "ColorSequence" then
            return ColorSequence.new(deep, base)
        end
        local out = {}
        for _, kp in ipairs(mainSeq.Keypoints) do
            local tone = deep:Lerp(kp.Value, 0.24)
            table.insert(out, ColorSequenceKeypoint.new(kp.Time, tone))
        end
        return ColorSequence.new(out)
    end

    local function applyBorderStroke(stroke)
        if Utils and Utils.ApplyBorderStroke then
            return Utils:ApplyBorderStroke(stroke)
        end
        if stroke and stroke:IsA("UIStroke") then
            stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
            pcall(function()
                stroke.BorderStrokePosition = Enum.BorderStrokePosition.Inner
            end)
        end
        return stroke
    end

    local SHADOW_LAYERS_SPEC = {
        { spread = 2,  alpha = 0.065 },
        { spread = 4,  alpha = 0.060 },
        { spread = 6,  alpha = 0.056 },
        { spread = 8,  alpha = 0.052 },
        { spread = 10, alpha = 0.048 },
        { spread = 12, alpha = 0.044 },
        { spread = 14, alpha = 0.040 },
        { spread = 16, alpha = 0.036 },
        { spread = 19, alpha = 0.032 },
        { spread = 22, alpha = 0.028 },
        { spread = 25, alpha = 0.024 },
        { spread = 28, alpha = 0.020 },
        { spread = 31, alpha = 0.016 },
        { spread = 34, alpha = 0.013 },
        { spread = 37, alpha = 0.010 },
        { spread = 40, alpha = 0.007 },
    }

    local winShadow = Instance.new("Frame", mainUI)
    winShadow.Name = "WindowShadow"
    winShadow.AnchorPoint = Vector2.new(0.5, 0.5)
    winShadow.Position = UDim2.new(0.5, 0, 0.5, 0)
    winShadow.Size = winSize
    winShadow.BackgroundTransparency = 1
    winShadow.BorderSizePixel = 0
    winShadow.ClipsDescendants = false
    winShadow.ZIndex = 1

    local shadowLayers = {}
    for idx, spec in ipairs(SHADOW_LAYERS_SPEC) do
        local baseTrans = 1 - spec.alpha
        local layer = Instance.new("Frame", winShadow)
        layer.Name = "ShadowShell_" .. idx
        layer.AnchorPoint = Vector2.new(0.5, 0.5)
        layer.Position = UDim2.fromScale(0.5, 0.5)
        layer.Size = UDim2.new(1, spec.spread * 2, 1, spec.spread * 2)
        layer.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
        layer.BackgroundTransparency = baseTrans
        layer.BorderSizePixel = 0
        layer.ZIndex = 1
        local corner = Utils:RoundCorner(layer, 22 + spec.spread)
        table.insert(shadowLayers, {
            Frame = layer,
            Corner = corner,
            Spread = spec.spread,
            BaseTrans = baseTrans,
        })
    end

    local frm = Instance.new("Frame", mainUI)
    frm.Name = "MainFrame"
    frm.AnchorPoint = Vector2.new(0.5, 0.5)
    frm.Position = UDim2.new(0.5, 0, 0.5, 0)
    frm.Size = winSize
    frm.ClipsDescendants = true
    frm.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    frm.BackgroundTransparency = 0
    frm.BorderSizePixel = 0
    frm.ZIndex = 2
    Utils:RoundCorner(frm, 22)

    local function syncShadow()
        local fSize = frm.Size
        local ratio = (winSize.X.Offset > 0) and math.clamp(fSize.X.Offset / winSize.X.Offset, 0, 1) or 1
        winShadow.AnchorPoint = frm.AnchorPoint
        winShadow.Position = frm.Position
        winShadow.Size = fSize
        winShadow.Visible = frm.Visible and (fSize.X.Offset > 4 or fSize.X.Scale > 0)
        for _, entry in ipairs(shadowLayers) do
            local exp = math.floor(entry.Spread * 2 * ratio + 0.5)
            entry.Frame.Size = UDim2.new(1, exp, 1, exp)
            if entry.Corner then
                entry.Corner.CornerRadius = UDim.new(0, math.floor((22 + entry.Spread) * ratio + 0.5))
            end
        end
    end
    syncShadow()
    table.insert(ctx.Connections, frm:GetPropertyChangedSignal("Position"):Connect(syncShadow))
    table.insert(ctx.Connections, frm:GetPropertyChangedSignal("Size"):Connect(syncShadow))
    table.insert(ctx.Connections, frm:GetPropertyChangedSignal("Visible"):Connect(syncShadow))

    local frmGrad = Utils:MakeGradient(frm, 135)
    local frmStr = applyBorderStroke(Instance.new("UIStroke", frm))
    frmStr.Thickness = 1
    frmStr.Color = mutedStroke(activeTheme.Stroke, 0.35)
    frmStr.Transparency = 0.25

    if Utils.ApplySurfaceMaterial then
        Utils:ApplySurfaceMaterial(frm, {
            Mode = "Chassis",
            CornerRadius = 22,
            GrainTransparency = 0.90,
            OrganicTransparency = 0.92,
            ZIndex = 1,
        })
    end

    local topBar = Instance.new("Frame", frm)
    topBar.Name = "TitleBar"
    topBar.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    topBar.BackgroundTransparency = 0.999
    topBar.Size = UDim2.new(1, 0, 0, 48)
    topBar.BorderSizePixel = 0
    topBar.ZIndex = 2
    topBar.Active = true

    local topBarGrad = Utils:MakeGradient(topBar, 0)

    local enableSearch = (config.SearchBar ~= false)

    local topTxt = Instance.new("TextLabel", topBar)
    topTxt.BackgroundTransparency = 1
    topTxt.Position = enableSearch and UDim2.new(0, 16, 0, 0) or UDim2.new(0, 0, 0, 0)
    topTxt.Size = enableSearch and UDim2.new(1, -184, 1, 0) or UDim2.new(1, 0, 1, 0)
    topTxt.Font = Enum.Font.GothamBold
    topTxt.TextSize = 17
    topTxt.TextColor3 = Color3.fromRGB(255, 255, 255)
    topTxt.TextXAlignment = enableSearch and Enum.TextXAlignment.Left or Enum.TextXAlignment.Center
    topTxt.TextYAlignment = Enum.TextYAlignment.Center
    topTxt.Text = tostring(config.Title or "Syntaxis")
    topTxt.Active = false

    local searchHolder, searchStroke, searchInp, clearBtn, clearBarA, clearBarB
    local searchFocused = false
    if enableSearch then
        searchHolder = Instance.new("Frame", topBar)
        searchHolder.Name = "SearchBar"
        searchHolder.Size = UDim2.new(0, 154, 0, 26)
        searchHolder.AnchorPoint = Vector2.new(1, 0.5)
        searchHolder.Position = UDim2.new(1, -12, 0.5, 0)
        searchHolder.BackgroundColor3 = activeTheme.DropBg or activeTheme.BoxBg
        searchHolder.BackgroundTransparency = 0.04
        searchHolder.BorderSizePixel = 0
        searchHolder.ClipsDescendants = true
        searchHolder.Active = true
        searchHolder.ZIndex = 5
        Utils:RoundCorner(searchHolder, 999)

        searchStroke = applyBorderStroke(Instance.new("UIStroke", searchHolder))
        searchStroke.Thickness = 1
        searchStroke.Color = mutedStroke(activeTheme.Stroke, 0.55)
        searchStroke.Transparency = 0.38

        local searchIcon = Instance.new("ImageLabel", searchHolder)
        searchIcon.Name = "Icon"
        searchIcon.AnchorPoint = Vector2.new(0, 0.5)
        searchIcon.Size = UDim2.new(0, 13, 0, 13)
        searchIcon.Position = UDim2.new(0, 9, 0.5, 0)
        searchIcon.BackgroundTransparency = 1
        searchIcon.BorderSizePixel = 0
        searchIcon.Image = "rbxassetid://117573377085352"
        searchIcon.ImageColor3 = Color3.fromRGB(185, 210, 240)
        searchIcon.ScaleType = Enum.ScaleType.Fit
        searchIcon.Active = false
        searchIcon.ZIndex = 6

        searchInp = Instance.new("TextBox", searchHolder)
        searchInp.Name = "Input"
        searchInp.Size = UDim2.new(1, -50, 1, 0)
        searchInp.Position = UDim2.new(0, 26, 0, 0)
        searchInp.BackgroundTransparency = 1
        searchInp.Font = Enum.Font.GothamMedium
        searchInp.TextSize = 11
        searchInp.TextColor3 = Color3.fromRGB(255, 255, 255)
        searchInp.PlaceholderColor3 = Color3.fromRGB(150, 175, 210)
        searchInp.PlaceholderText = "Search..."
        searchInp.Text = ""
        searchInp.ClearTextOnFocus = false
        searchInp.TextXAlignment = Enum.TextXAlignment.Left
        searchInp.ClipsDescendants = true
        searchInp.Active = true
        searchInp.ZIndex = 6

        clearBtn = Instance.new("TextButton", searchHolder)
        clearBtn.Name = "ClearBtn"
        clearBtn.Size = UDim2.new(0, 18, 0, 18)
        clearBtn.AnchorPoint = Vector2.new(1, 0.5)
        clearBtn.Position = UDim2.new(1, -4, 0.5, 0)
        clearBtn.BackgroundColor3 = activeTheme.SwitchOff or activeTheme.BoxBg
        clearBtn.BackgroundTransparency = 1
        clearBtn.AutoButtonColor = false
        clearBtn.Text = ""
        clearBtn.Visible = false
        clearBtn.Active = true
        clearBtn.ZIndex = 7
        Utils:RoundCorner(clearBtn, 999)

        clearBarA = Instance.new("Frame", clearBtn)
        clearBarA.Name = "BarA"
        clearBarA.AnchorPoint = Vector2.new(0.5, 0.5)
        clearBarA.Position = UDim2.new(0.5, 0, 0.5, 0)
        clearBarA.Size = UDim2.new(0, 9, 0, 2)
        clearBarA.Rotation = 45
        clearBarA.BackgroundColor3 = activeTheme.SubText
        clearBarA.BackgroundTransparency = 0.05
        clearBarA.BorderSizePixel = 0
        clearBarA.ZIndex = 8
        Utils:RoundCorner(clearBarA, 999)

        clearBarB = Instance.new("Frame", clearBtn)
        clearBarB.Name = "BarB"
        clearBarB.AnchorPoint = Vector2.new(0.5, 0.5)
        clearBarB.Position = UDim2.new(0.5, 0, 0.5, 0)
        clearBarB.Size = UDim2.new(0, 9, 0, 2)
        clearBarB.Rotation = -45
        clearBarB.BackgroundColor3 = activeTheme.SubText
        clearBarB.BackgroundTransparency = 0.05
        clearBarB.BorderSizePixel = 0
        clearBarB.ZIndex = 8
        Utils:RoundCorner(clearBarB, 999)
    end

    local legacyCustomIcon = (config.Icon and config.Icon ~= DEFAULT_LOADER_ICON) and config.Icon or nil
    local orbIconAsset = config.ToggleIcon or legacyCustomIcon or DEFAULT_TOGGLE_ICON
    local shouldTintOrbIcon = (config.ToggleIconTint ~= nil) and (config.ToggleIconTint == true) or (orbIconAsset == DEFAULT_TOGGLE_ICON)
    local initialOrbAccent = resolveOrbAccent(activeTheme)

    local tglBtn = Instance.new("TextButton", mainUI)
    tglBtn.Name = "Toggle"
    tglBtn.AnchorPoint = Vector2.new(0.5, 0.5)
    tglBtn.Size = UDim2.new(0, 52, 0, 52)
    tglBtn.Position = UDim2.new(0, 44, 0.5, 0)
    tglBtn.BackgroundColor3 = ORB_BLACK_BG
    tglBtn.BackgroundTransparency = 0.05
    tglBtn.BorderSizePixel = 0
    tglBtn.Text = ""
    tglBtn.AutoButtonColor = false
    tglBtn.ClipsDescendants = true
    local tglCorner = Utils:RoundCorner(tglBtn, 14)
    tglCorner.CornerRadius = UDim.new(0.27, 0)
    Animations:AttachTactile(tglBtn, ctx.Connections)

    local tglStr = Instance.new("UIStroke", tglBtn)
    tglStr.Thickness = 2.5
    tglStr.Transparency = 0
    tglStr.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    tglStr.Color = initialOrbAccent

    local tglIcon = Instance.new("ImageLabel", tglBtn)
    tglIcon.Name = "Emblem"
    tglIcon.AnchorPoint = Vector2.new(0.5, 0.5)
    tglIcon.Position = UDim2.fromScale(0.5, 0.5)
    tglIcon.Size = UDim2.fromScale(0.76, 0.76)
    tglIcon.BackgroundTransparency = 1
    tglIcon.BorderSizePixel = 0
    tglIcon.ScaleType = Enum.ScaleType.Fit
    tglIcon.Image = orbIconAsset
    tglIcon.ImageColor3 = shouldTintOrbIcon and initialOrbAccent or Color3.new(1, 1, 1)

    local side = Instance.new("Frame", frm)
    side.Name = "Sidebar"
    side.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    side.BackgroundTransparency = 0.04
    side.BorderSizePixel = 0
    side.Position = UDim2.new(0, 10, 0, 50)
    side.Size = UDim2.new(0, 126, 1, -60)
    side.ClipsDescendants = true
    side.ZIndex = 2
    Utils:RoundCorner(side, 16)

    local sideGrad = Utils:MakeGradient(side, 135)
    local sideStr = applyBorderStroke(Instance.new("UIStroke", side))
    sideStr.Thickness = 1
    sideStr.Color = mutedStroke(activeTheme.Stroke, 0.55)
    sideStr.Transparency = 0.38

    if Utils.ApplySurfaceMaterial then
        Utils:ApplySurfaceMaterial(side, {
            Mode = "Well",
            CornerRadius = 16,
            GrainTransparency = 0.92,
            OrganicTransparency = 0.94,
            ZIndex = 1,
        })
    end

    local sideBtns = Instance.new("Frame", side)
    sideBtns.Name = "TabList"
    sideBtns.Size = UDim2.fromScale(1, 1)
    sideBtns.BackgroundTransparency = 1
    sideBtns.BorderSizePixel = 0
    sideBtns.ZIndex = 3

    local sidePad = Instance.new("UIPadding", sideBtns)
    sidePad.PaddingTop = UDim.new(0, 10)
    sidePad.PaddingBottom = UDim.new(0, 10)
    sidePad.PaddingLeft = UDim.new(0, 8)
    sidePad.PaddingRight = UDim.new(0, 8)

    local sideLay = Instance.new("UIListLayout", sideBtns)
    sideLay.Padding = UDim.new(0, 6)
    sideLay.SortOrder = Enum.SortOrder.LayoutOrder

    local sideSlider = Instance.new("Frame", side)
    sideSlider.Name = "ActiveTabSlider"
    sideSlider.AnchorPoint = Vector2.new(0, 0.5)
    sideSlider.Position = UDim2.new(0, 12, 0, 29)
    sideSlider.Size = UDim2.new(0, 3.5, 0, 18)
    sideSlider.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    sideSlider.BorderSizePixel = 0
    sideSlider.ZIndex = 6
    sideSlider.Visible = false
    sideSlider:SetAttribute("NoTrans", true)
    Utils:RoundCorner(sideSlider, 999)

    local cntFrame = Instance.new("Frame", frm)
    cntFrame.Name = "ContentFrame"
    cntFrame.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    cntFrame.BackgroundTransparency = 0.04
    cntFrame.BorderSizePixel = 0
    cntFrame.Position = UDim2.new(0, 144, 0, 50)
    cntFrame.Size = UDim2.new(1, -154, 1, -60)
    cntFrame.ClipsDescendants = true
    cntFrame.ZIndex = 2
    Utils:RoundCorner(cntFrame, 16)

    local cntGrad = Utils:MakeGradient(cntFrame, 135)
    local cntStr = applyBorderStroke(Instance.new("UIStroke", cntFrame))
    cntStr.Thickness = 1
    cntStr.Color = mutedStroke(activeTheme.Stroke, 0.55)
    cntStr.Transparency = 0.38

    if Utils.ApplySurfaceMaterial then
        Utils:ApplySurfaceMaterial(cntFrame, {
            Mode = "Well",
            CornerRadius = 16,
            GrainTransparency = 0.92,
            OrganicTransparency = 0.94,
            ZIndex = 1,
        })
    end

    local pageLbl = Instance.new("TextLabel", cntFrame)
    pageLbl.BackgroundTransparency = 1
    pageLbl.Position = UDim2.new(0, 14, 0, 10)
    pageLbl.Size = UDim2.new(1, -28, 0, 22)
    pageLbl.Font = Enum.Font.GothamBold
    pageLbl.TextSize = 16
    pageLbl.TextColor3 = Color3.fromRGB(255, 255, 255)
    pageLbl.TextXAlignment = Enum.TextXAlignment.Center
    pageLbl.TextTruncate = Enum.TextTruncate.AtEnd
    pageLbl.Text = "Farm"
    pageLbl.ZIndex = 3

    local pgLine = Instance.new("Frame", cntFrame)
    pgLine.AnchorPoint = Vector2.new(0.5, 0)
    pgLine.Size = UDim2.new(0, 0, 0, 2.5)
    pgLine.Position = UDim2.new(0.5, 0, 0, 33)
    pgLine.BorderSizePixel = 0
    pgLine.ZIndex = 3
    pgLine:SetAttribute("NoTrans", true)
    Utils:RoundCorner(pgLine, 999)

    local pgLineGrad = Instance.new("UIGradient", pgLine)
    pgLineGrad.Transparency = NumberSequence.new{
        NumberSequenceKeypoint.new(0, 1),
        NumberSequenceKeypoint.new(0.14, 0),
        NumberSequenceKeypoint.new(0.86, 0),
        NumberSequenceKeypoint.new(1, 1),
    }

    local pgsHold = Instance.new("Frame", cntFrame)
    pgsHold.Name = "PagesHolder"
    pgsHold.BackgroundTransparency = 1
    pgsHold.Position = UDim2.new(0, 8, 0, 44)
    pgsHold.Size = UDim2.new(1, -16, 1, -50)
    pgsHold.ClipsDescendants = true
    pgsHold.ZIndex = 3

    local searchEmptyState = Instance.new("Frame", cntFrame)
    searchEmptyState.Name = "SearchEmptyState"
    searchEmptyState.BackgroundTransparency = 1
    searchEmptyState.Position = UDim2.new(0, 8, 0, 44)
    searchEmptyState.Size = UDim2.new(1, -16, 1, -50)
    searchEmptyState.Visible = false
    searchEmptyState.ZIndex = 12

    local emptyCard = Instance.new("Frame", searchEmptyState)
    emptyCard.Name = "Card"
    emptyCard.AnchorPoint = Vector2.new(0.5, 0.5)
    emptyCard.Position = UDim2.fromScale(0.5, 0.48)
    emptyCard.Size = UDim2.new(0, 260, 0, 118)
    emptyCard.BackgroundColor3 = activeTheme.CardBg
    emptyCard.BackgroundTransparency = 0.03
    emptyCard.BorderSizePixel = 0
    emptyCard.ClipsDescendants = true
    emptyCard.ZIndex = 13
    Utils:RoundCorner(emptyCard, 14)

    local emptyStroke = applyBorderStroke(Instance.new("UIStroke", emptyCard))
    emptyStroke.Thickness = 1
    emptyStroke.Transparency = 0.35
    emptyStroke.Color = mutedStroke(activeTheme.Stroke, 0.55)

    if Utils.ApplySurfaceMaterial then
        Utils:ApplySurfaceMaterial(emptyCard, {
            Mode = "Card",
            CornerRadius = 14,
            GrainTransparency = 0.92,
            ZIndex = 13,
        })
    end

    local emptyTitle = Instance.new("TextLabel", emptyCard)
    emptyTitle.Size = UDim2.new(1, -24, 0, 20)
    emptyTitle.Position = UDim2.new(0, 12, 0, 18)
    emptyTitle.BackgroundTransparency = 1
    emptyTitle.Font = Enum.Font.GothamBold
    emptyTitle.TextSize = 13.5
    emptyTitle.TextColor3 = Color3.fromRGB(255, 255, 255)
    emptyTitle.Text = "No matching controls"
    emptyTitle.ZIndex = 14

    local emptySub = Instance.new("TextLabel", emptyCard)
    emptySub.Size = UDim2.new(1, -24, 0, 18)
    emptySub.Position = UDim2.new(0, 12, 0, 40)
    emptySub.BackgroundTransparency = 1
    emptySub.Font = Enum.Font.GothamMedium
    emptySub.TextSize = 11
    emptySub.TextColor3 = activeTheme.SubText
    emptySub.TextTruncate = Enum.TextTruncate.AtEnd
    emptySub.Text = "Try a different keyword or clear search"
    emptySub.ZIndex = 14

    local emptyClearBtn = Instance.new("TextButton", emptyCard)
    emptyClearBtn.Name = "ClearSearchButton"
    emptyClearBtn.AnchorPoint = Vector2.new(0.5, 0)
    emptyClearBtn.Position = UDim2.new(0.5, 0, 0, 72)
    emptyClearBtn.Size = UDim2.new(0, 108, 0, 28)
    emptyClearBtn.BackgroundColor3 = activeTheme.Accent
    emptyClearBtn.BackgroundTransparency = 0.10
    emptyClearBtn.BorderSizePixel = 0
    emptyClearBtn.AutoButtonColor = false
    emptyClearBtn.Font = Enum.Font.GothamBold
    emptyClearBtn.TextSize = 11.5
    emptyClearBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
    emptyClearBtn.Text = "Clear Search"
    emptyClearBtn.ZIndex = 14
    Utils:RoundCorner(emptyClearBtn, 999)
    Animations:AttachTactile(emptyClearBtn, ctx.Connections)

    local popupLayer = Instance.new("Frame", frm)
    popupLayer.Name = "PopupOverlayLayer"
    popupLayer.Size = UDim2.new(1, 0, 1, -48)
    popupLayer.Position = UDim2.new(0, 0, 0, 48)
    popupLayer.BackgroundTransparency = 1
    popupLayer.ZIndex = 50

    ctx.MainFrame = frm
    ctx.Sidebar = side
    ctx.ContentFrame = cntFrame
    ctx.PagesHolder = pgsHold
    ctx.PopupLayer = popupLayer
    ctx.ToggleOrb = tglBtn
    ctx.ToggleIcon = tglIcon

    local okParent, parentResultOrErr = false, "Utils.SafeParentScreenGui unavailable"
    if Utils and Utils.SafeParentScreenGui then
        okParent, parentResultOrErr = Utils:SafeParentScreenGui(mainUI, config.Parent)
    else
        local safeContainer = Utils:GetSafeParent()
        if safeContainer then
            if Utils and Utils.ProtectGui then Utils:ProtectGui(mainUI) end
            okParent = pcall(function() mainUI.Parent = safeContainer end)
            parentResultOrErr = okParent and safeContainer or "Failed to parent ScreenGui"
        end
    end
    if not okParent then
        ctx.IsAlive = false
        pcall(function() mainUI:Destroy() end)
        local msg = "[SyntaxisLib] Failed to attach Main UI to any container: " .. tostring(parentResultOrErr)
        warn(msg)
        error(msg)
    end

    local destroyBlurFn = nil
    local destroyStatusBarFn = nil
    local okDestroyConn, destroyConn = pcall(function()
        return mainUI.Destroying:Connect(function()
            ctx.IsAlive = false
            if destroyBlurFn then destroyBlurFn() end
            if destroyStatusBarFn then destroyStatusBarFn() end
        end)
    end)
    if okDestroyConn and destroyConn then
        table.insert(ctx.Connections, destroyConn)
    end
    local okAncestryConn, ancestryConn = pcall(function()
        return mainUI.AncestryChanged:Connect(function(_, newParent)
            if newParent == nil then
                ctx.IsAlive = false
                if destroyBlurFn then destroyBlurFn() end
                if destroyStatusBarFn then destroyStatusBarFn() end
            end
        end)
    end)
    if okAncestryConn and ancestryConn then
        table.insert(ctx.Connections, ancestryConn)
    end

    Utils:MakeDraggable(topBar, frm, ctx.Connections)
    Utils:MakeDraggable(tglBtn, tglBtn, ctx.Connections)

    local statusBar = nil
    if config.StatusBar ~= false and lib and lib.StatusBar and type(lib.StatusBar.Create) == "function" then
        local okSb, sbOrErr = pcall(function()
            return lib.StatusBar:Create(ctx, config)
        end)
        if okSb and sbOrErr then
            statusBar = sbOrErr
            ctx.StatusBar = sbOrErr
            destroyStatusBarFn = function()
                if statusBar and type(statusBar.Destroy) == "function" then
                    local targetSb = statusBar
                    statusBar = nil
                    ctx.StatusBar = nil
                    pcall(function() targetSb:Destroy() end)
                end
            end
        elseif not okSb then
            warn("[SyntaxisLib] StatusBar init failed: " .. tostring(sbOrErr))
        end
    end

    local semiBoldWeight = nil
    pcall(function() semiBoldWeight = Enum.FontWeight.SemiBold end)

    local sldrUI = {}
    local currentTransPct = 0
    local transFmt = Utils:CreateNumericFormatter(0, 100, 1, "%", {
        TextSize = 12,
        Weight = semiBoldWeight,
        Padding = 4
    })
    local prevGrad, prevStr, prevTxt

    local function setCatVis(idx, hov, skipTweens)
        local data = ctx.TabButtons[idx]
        if not data or not ctx.ActiveTheme then return end
        local th = ctx.ActiveTheme
        if sharedState.curCat == idx then
            local activeLeft = th.Accent
            local accentLuma = activeLeft.R * 0.299 + activeLeft.G * 0.587 + activeLeft.B * 0.114
            if accentLuma > 0.52 then
                activeLeft = activeLeft:Lerp(th.CardBg or Color3.fromRGB(30, 34, 46), 0.42)
            end
            local activeRight = th.Accent:Lerp(th.Accent2 or th.Accent, 0.45)
            data.Gradient.Color = ColorSequence.new{
                ColorSequenceKeypoint.new(0, activeRight),
                ColorSequenceKeypoint.new(1, activeLeft)
            }
            data.Stroke.Color = th.Accent2
            data.Stroke.Transparency = 0.18
            data.Button.BackgroundTransparency = 0.02
            data.Label.TextColor3 = Color3.fromRGB(255, 255, 255)
            data.Indicator.BackgroundTransparency = 1
            if not skipTweens then
                Animations:Tween(data.Label, Animations.Fast, { Position = UDim2.new(0, 16, 0, 10) })
            end
        else
            data.Gradient.Color = hov and th.ButtonHover or th.Button
            data.Stroke.Color = mutedStroke(th.Stroke, 0.52)
            data.Stroke.Transparency = 0.38
            data.Button.BackgroundTransparency = 0.06
            data.Label.TextColor3 = th.Text
            data.Indicator.BackgroundTransparency = 1
            if not skipTweens then
                Animations:Tween(data.Label, Animations.Fast, { Position = UDim2.new(0, 14, 0, 10) })
            end
        end
    end

    local function setThmVis(sName, bName, hov)
        local thm = Themes.Palettes[bName]
        local d = ctx.ThemeButtons[bName]
        if not d or not thm then return end
        local isSel = (sName == bName)

        d.BarFill.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
        d.BarFill.BackgroundTransparency = 0
        d.Gradient.Rotation = thm.IsRainbow and 0 or 135
        d.Gradient.Color = thm.Preview or thm.Main
        d.Label.TextColor3 = Color3.new(1, 1, 1)
        d.Label.Font = isSel and Enum.Font.GothamBold or Enum.Font.GothamSemibold

        if isSel then
            Animations:Tween(d.Stroke, Animations.Fast, {
                Color = Color3.fromRGB(255, 255, 255),
                Thickness = 2,
                Transparency = 0
            })
            Animations:Tween(d.SelectedStripe, Animations.Fast, {
                Size = UDim2.new(0, 3, 0, 16),
                BackgroundTransparency = 0
            })
            Animations:Tween(d.Label, Animations.Fast, {
                Position = UDim2.new(0, 17, 0, 0)
            })
        elseif hov then
            Animations:Tween(d.Stroke, Animations.Fast, {
                Color = thm.GlassRim or Color3.fromRGB(255, 255, 255),
                Thickness = 1.4,
                Transparency = 0.18
            })
            Animations:Tween(d.SelectedStripe, Animations.Fast, {
                Size = UDim2.new(0, 0, 0, 12),
                BackgroundTransparency = 1
            })
            Animations:Tween(d.Label, Animations.Fast, {
                Position = UDim2.new(0, 15, 0, 0)
            })
        else
            Animations:Tween(d.Stroke, Animations.Fast, {
                Color = thm.Stroke,
                Thickness = 1,
                Transparency = 0.42
            })
            Animations:Tween(d.SelectedStripe, Animations.Fast, {
                Size = UDim2.new(0, 0, 0, 12),
                BackgroundTransparency = 1
            })
            Animations:Tween(d.Label, Animations.Fast, {
                Position = UDim2.new(0, 12, 0, 0)
            })
        end
    end

    local pendingUnderlineUpdate = false
    local pageTitleTween, pgLineTween

    local function updatePageUnderline()
        if not frm.Visible or not ctx.IsAlive then return end
        local tw = pageLbl.TextBounds.X
        if tw <= 0 and pageLbl.Text ~= "" and Utils and Utils.MeasureTextWidth then
            tw = Utils:MeasureTextWidth(pageLbl.Text, pageLbl.TextSize, pageLbl.FontFace, pageLbl.Font)
        end
        local maxW = math.max(24, cntFrame.AbsoluteSize.X - 28)
        local targetW = math.clamp(math.floor(tw + 10 + 0.5), 24, maxW)
        pendingUnderlineUpdate = false
        if pgLineTween then
            pcall(function() pgLineTween:Cancel() end)
            pgLineTween = nil
        end
        pgLine.Size = UDim2.new(0, 0, 0, 2.5)
        pgLine.BackgroundTransparency = 0.25
        pgLineTween = Animations:Tween(pgLine, TweenInfo.new(0.30, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
            Size = UDim2.new(0, targetW, 0, 2.5),
            BackgroundTransparency = 0,
        })
    end

    table.insert(ctx.Connections, frm:GetPropertyChangedSignal("Visible"):Connect(function()
        if frm.Visible and (pendingUnderlineUpdate or pgLine.Size.X.Offset <= 1) then
            task.defer(updatePageUnderline)
        end
    end))

    local function swapCat(idx)
        if sharedState.activeOpenedDropdown then
            sharedState.activeOpenedDropdown()
        end
        local changedTab = (sharedState.curCat ~= idx)
        sharedState.curCat = idx
        for i, d in ipairs(ctx.Tabs) do
            if d.Page then
                d.Page.Visible = (i == idx)
            end
            setCatVis(i, ctx.TabButtons[i] and ctx.TabButtons[i].IsHovered == true, false)
        end
        if ctx.Tabs[idx] then
            sideSlider.Visible = true
            local targetSliderY = 10 + (idx - 1) * 44 + 19
            Animations:Tween(sideSlider, TweenInfo.new(0.26, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
                Position = UDim2.new(0, 12, 0, targetSliderY)
            })
            if changedTab and frm.Visible then
                pgsHold.Position = UDim2.new(0, 8, 0, 50)
                Animations:Tween(pgsHold, TweenInfo.new(0.18, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
                    Position = UDim2.new(0, 8, 0, 44)
                })
            else
                pgsHold.Position = UDim2.new(0, 8, 0, 44)
            end
            if pageTitleTween then
                pcall(function() pageTitleTween:Cancel() end)
                pageTitleTween = nil
            end
            pageLbl.Text = ctx.Tabs[idx].Title
            if changedTab and frm.Visible then
                pageLbl.Position = UDim2.new(0, 14, 0, 14)
                pageLbl.TextTransparency = 0.65
                pageTitleTween = Animations:Tween(pageLbl, TweenInfo.new(0.20, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
                    Position = UDim2.new(0, 14, 0, 10),
                    TextTransparency = 0,
                })
            else
                pageLbl.Position = UDim2.new(0, 14, 0, 10)
                pageLbl.TextTransparency = 0
            end
            pendingUnderlineUpdate = true
            task.spawn(function()
                task.wait()
                if frm.Visible then
                    updatePageUnderline()
                end
            end)
            if ctx.Tabs[idx].OnShow then
                pcall(ctx.Tabs[idx].OnShow)
            end
        end
    end

    local function filterSearch(rawQuery)
        if not enableSearch then return end
        if sharedState.activeOpenedDropdown then
            sharedState.activeOpenedDropdown()
        end
        local query = tostring(rawQuery or ""):lower():match("^%s*(.-)%s*$")
        local isSearching = (#query > 0)
        if clearBtn then clearBtn.Visible = isSearching end

        local matchingCategories = {}

        if not isSearching then
            searchEmptyState.Visible = false
            for _, item in ipairs(ctx.SearchIndex) do
                if item.Instance and item.Instance:IsA("GuiObject") then
                    item.Instance.Visible = true
                end
            end
            for _, cat in ipairs(ctx.Categories) do
                if cat.Frame and cat.Frame:IsA("GuiObject") then
                    cat.Frame.Visible = true
                end
                if cat.SetOpen then
                    cat:SetOpen(cat.DefaultOpen or false)
                end
            end
            return
        end

        for _, item in ipairs(ctx.SearchIndex) do
            local tMatch = string.find(item.Title:lower(), query, 1, true) ~= nil
            local dMatch = string.find(item.Desc:lower(), query, 1, true) ~= nil
            local matched = tMatch or dMatch
            if item.Instance and item.Instance:IsA("GuiObject") then
                item.Instance.Visible = matched
            end
            if matched and item.Category then
                matchingCategories[item.Category] = true
            end
        end

        local currentHasMatch = false
        local firstMatchTabIdx = nil
        local matchTotal = 0

        for _, cat in ipairs(ctx.Categories) do
            local catTitleMatch = string.find((cat.Title or ""):lower(), query, 1, true) ~= nil
            if catTitleMatch then
                if cat.Frame and cat.Frame:IsA("GuiObject") then
                    cat.Frame.Visible = true
                end
                for _, item in ipairs(ctx.SearchIndex) do
                    if item.Category == cat and item.Instance and item.Instance:IsA("GuiObject") then
                        item.Instance.Visible = true
                    end
                end
                if cat.SetOpen then cat:SetOpen(true) end
                matchingCategories[cat] = true
            elseif matchingCategories[cat] then
                if cat.Frame and cat.Frame:IsA("GuiObject") then
                    cat.Frame.Visible = true
                end
                if cat.SetOpen then cat:SetOpen(true) end
            else
                if cat.Frame and cat.Frame:IsA("GuiObject") then
                    cat.Frame.Visible = false
                end
            end

            if matchingCategories[cat] and cat.Frame then
                matchTotal = matchTotal + 1
                for tIdx, tabData in ipairs(ctx.Tabs) do
                    if tabData.Page and cat.Frame:IsDescendantOf(tabData.Page) then
                        if tIdx == sharedState.curCat then
                            currentHasMatch = true
                        elseif not firstMatchTabIdx then
                            firstMatchTabIdx = tIdx
                        end
                    end
                end
            end
        end

        if matchTotal == 0 then
            emptySub.Text = "Nothing matched \"" .. tostring(rawQuery or ""):match("^%s*(.-)%s*$") .. "\""
            searchEmptyState.Visible = true
        else
            searchEmptyState.Visible = false
            if not currentHasMatch and firstMatchTabIdx then
                swapCat(firstMatchTabIdx)
            end
        end
    end

    local function applyTrans(val)
        val = math.clamp(tonumber(val) or 0, 0, 100)
        local a = val / 100
        currentTransPct = math.clamp(math.floor(val + 0.5), 0, 100)
        if sldrUI.ValTxt then
            sldrUI.ValTxt.Text = transFmt.Format(currentTransPct)
            sldrUI.Fil.Size = UDim2.new(a, 0, 1, 0)
            sldrUI.Kn.Position = UDim2.new(a, -8, 0.5, -8)
        end

        local function doT(inst)
            local okNoTrans, noTrans = pcall(function() return inst:GetAttribute("NoTrans") end)
            if okNoTrans and noTrans then return end
            if inst:IsA("GuiObject") then
                local okGetBg, origBg = pcall(function() return inst:GetAttribute("OrigBg") end)
                if not okGetBg or origBg == nil then
                    origBg = inst.BackgroundTransparency
                    pcall(function() inst:SetAttribute("OrigBg", origBg) end)
                end
                if origBg < 1 then
                    inst.BackgroundTransparency = origBg + ((1 - origBg) * (a * 0.78))
                end
            end
            if inst:IsA("UIStroke") then
                local okGetStr, origStr = pcall(function() return inst:GetAttribute("OrigStr") end)
                if not okGetStr or origStr == nil then
                    origStr = inst.Transparency
                    pcall(function() inst:SetAttribute("OrigStr", origStr) end)
                end
                inst.Transparency = origStr + ((1 - origStr) * (a * 0.35))
            end
        end
        doT(frm)
        for _, entry in ipairs(shadowLayers) do
            entry.Frame.BackgroundTransparency = entry.BaseTrans + ((1 - entry.BaseTrans) * (a * 0.78))
        end
        for _, child in ipairs(frm:GetDescendants()) do doT(child) end
    end

    local rainbowConn = nil

    local function applyThemeVisuals(t, isLiveTick, displayName)
        ctx.ActiveTheme = t
        if lib then
            lib._ActiveTheme = t
        end

        topTxt.TextColor3 = Color3.new(1, 1, 1)
        pageLbl.TextColor3 = Color3.new(1, 1, 1)
        frmGrad.Color = matteChassisSeq(t.Main, t.DropBg)
        topBarGrad.Color = t.Topbar
        sideGrad.Color = matteWellSeq(t.Main, t.DropBg)
        cntGrad.Color = matteWellSeq(t.Main, t.DropBg)
        frmStr.Color = mutedStroke(t.Stroke, 0.35)
        sideStr.Color = mutedStroke(t.Stroke, 0.55)
        cntStr.Color = mutedStroke(t.Stroke, 0.55)
        local orbAccent = resolveOrbAccent(t)
        tglBtn.BackgroundColor3 = ORB_BLACK_BG
        tglStr.Color = orbAccent
        if shouldTintOrbIcon then
            tglIcon.ImageColor3 = orbAccent
        end
        pgLine.BackgroundColor3 = t.Accent

        if sldrUI.Txt then
            sldrUI.Txt.TextColor3 = Color3.new(1, 1, 1)
            if sldrUI.ValTxt then sldrUI.ValTxt.TextColor3 = t.Accent2 end
            sldrUI.Grad.Color = t.Topbar
            sldrUI.Str.Color = mutedStroke(t.Stroke, 0.55)
            sldrUI.Trk.BackgroundColor3 = t.SwitchOff
            sldrUI.Fil.BackgroundColor3 = t.Accent
            sldrUI.Kn.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
        end
        if prevTxt then
            prevTxt.TextColor3 = Color3.new(1, 1, 1)
            prevGrad.Color = t.Preview or t.Main
            prevStr.Color = t.Accent
            if not isLiveTick then
                prevTxt.Text = "Current Theme: " .. (t.Name or displayName or "Sapphire")
            end
        end
        if ctx.SpSortBtn then ctx.SpSortBtn.BackgroundColor3 = t.BoxBg end
        if ctx.SpSortStr then ctx.SpSortStr.Color = mutedStroke(t.Stroke, 0.55) end
        if searchHolder and searchStroke then
            searchHolder.BackgroundColor3 = t.DropBg or t.BoxBg
            searchStroke.Color = searchFocused and t.Accent or mutedStroke(t.Stroke, 0.55)
        end
        sideSlider.BackgroundColor3 = t.Accent2 or Color3.new(1, 1, 1)
        emptyCard.BackgroundColor3 = t.CardBg
        emptyStroke.Color = mutedStroke(t.Stroke, 0.55)
        emptySub.TextColor3 = t.SubText
        emptyClearBtn.BackgroundColor3 = t.Accent
        if clearBtn then
            clearBtn.BackgroundColor3 = t.SwitchOff or t.BoxBg
            if clearBarA then clearBarA.BackgroundColor3 = t.SubText end
            if clearBarB then clearBarB.BackgroundColor3 = t.SubText end
        end

        for i = 1, #ctx.Tabs do
            local tabBtn = ctx.TabButtons[i]
            setCatVis(i, tabBtn and tabBtn.IsHovered == true, isLiveTick == true)
        end
        for _, subFn in ipairs(sharedState.themeSubscribers) do pcall(subFn, t, isLiveTick) end
    end

    local function loadTheme(n)
        if rainbowConn then
            rainbowConn:Disconnect()
            rainbowConn = nil
        end

        local t = Themes.Palettes[n]
        if not t then
            t = Themes.Palettes.Sapphire
            n = "Sapphire"
        end
        sharedState.themeName = n

        local initialTheme = t.IsRainbow and Themes:GetRainbowSnapshot(os.clock() * 0.16) or t
        applyThemeVisuals(initialTheme, false, n)
        for bName in pairs(ctx.ThemeButtons) do setThmVis(n, bName, false) end
        if config.OnThemeChanged then pcall(config.OnThemeChanged, n, initialTheme) end

        if t.IsRainbow then
            local lastTick = 0
            rainbowConn = RunService.Heartbeat:Connect(function()
                if not ctx.IsAlive or sharedState.themeName ~= n then
                    if rainbowConn then
                        rainbowConn:Disconnect()
                        rainbowConn = nil
                    end
                    return
                end
                if not frm.Visible then
                    local now = os.clock()
                    if now - lastTick < 0.04 then return end
                    lastTick = now
                    local liveSnap = Themes:GetRainbowSnapshot(now * 0.16)
                    ctx.ActiveTheme = liveSnap
                    if lib then
                        lib._ActiveTheme = liveSnap
                    end
                    local liveOrbAccent = resolveOrbAccent(liveSnap)
                    tglStr.Color = liveOrbAccent
                    if shouldTintOrbIcon then
                        tglIcon.ImageColor3 = liveOrbAccent
                    end
                    if statusBar and type(statusBar.ApplyThemeColors) == "function" then
                        statusBar:ApplyThemeColors(liveSnap)
                    end
                    for _, subFn in ipairs(sharedState.themeSubscribers) do
                        pcall(subFn, liveSnap, true)
                    end
                    return
                end
                local now = os.clock()
                if now - lastTick < 0.04 then return end
                lastTick = now
                applyThemeVisuals(Themes:GetRainbowSnapshot(now * 0.16), true, n)
            end)
        end
    end

    local function registerSidebarButton(tabData, idx)
        local btn = Instance.new("TextButton", sideBtns)
        btn.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
        btn.BackgroundTransparency = 0.06
        btn.Size = UDim2.new(1, 0, 0, 38)
        btn.BorderSizePixel = 0
        btn.Text = ""
        btn.AutoButtonColor = false
        btn.ClipsDescendants = true
        btn.LayoutOrder = idx
        Utils:RoundCorner(btn, 12)
        Animations:AttachTactile(btn, ctx.Connections)

        local g = Utils:MakeGradient(btn, 135)
        local s = applyBorderStroke(Instance.new("UIStroke", btn))
        s.Thickness = 1
        s.Transparency = 0.35

        local ind = Instance.new("Frame", btn)
        ind.Size = UDim2.new(0, 0, 0, 18)
        ind.Position = UDim2.new(0, 4, 0.5, -9)
        ind.BorderSizePixel = 0
        ind:SetAttribute("NoTrans", true)
        Utils:RoundCorner(ind, 999)

        local lbl = Instance.new("TextLabel", btn)
        lbl.BackgroundTransparency = 1
        lbl.Position = UDim2.new(0, 14, 0, 10)
        lbl.Size = UDim2.new(1, -18, 0, 18)
        lbl.Font = Enum.Font.GothamBold
        lbl.TextSize = 12
        lbl.TextColor3 = Color3.fromRGB(255, 255, 255)
        lbl.TextXAlignment = Enum.TextXAlignment.Left
        lbl.Text = tabData.Name

        ctx.TabButtons[idx] = { Button = btn, Gradient = g, Stroke = s, Label = lbl, Indicator = ind, IsHovered = false }

        table.insert(ctx.Connections, btn.MouseEnter:Connect(function()
            ctx.TabButtons[idx].IsHovered = true
            setCatVis(idx, true)
        end))
        table.insert(ctx.Connections, btn.MouseLeave:Connect(function()
            ctx.TabButtons[idx].IsHovered = false
            setCatVis(idx, false)
        end))
        table.insert(ctx.Connections, btn.MouseButton1Click:Connect(function() swapCat(idx) end))
        setCatVis(idx, false)
    end

    local blurEnabled = (config.BackgroundBlur ~= false)
    local blurSize = math.clamp(tonumber(config.BackgroundBlurSize) or 16, 0, 56)
    local deferInitialBlur = (config._DeferInitialBlur == true)
    local windowBlur = nil
    local blurTween = nil

    local function destroyBlur()
        if blurTween then
            pcall(function() blurTween:Cancel() end)
            blurTween = nil
        end
        if windowBlur then
            local target = windowBlur
            windowBlur = nil
            ctx.WindowBlur = nil
            pcall(function() target:Destroy() end)
        end
    end
    destroyBlurFn = destroyBlur

    local function ensureWindowBlur(initialSize)
        if windowBlur then
            local okAlive, hasParent = pcall(function()
                return windowBlur.Parent ~= nil
            end)
            if okAlive and hasParent then
                return windowBlur
            end
            windowBlur = nil
            ctx.WindowBlur = nil
        end
        if not blurParent then return nil end
        local okBlur, created = pcall(function()
            local b = Instance.new("BlurEffect")
            b.Name = WINDOW_BLUR_NAME
            b.Size = initialSize or 0
            b.Enabled = (initialSize or 0) > 0
            pcall(function() b:SetAttribute("SyntaxisInstance", true) end)
            b.Parent = blurParent
            return b
        end)
        if okBlur and created then
            windowBlur = created
            ctx.WindowBlur = created
            return created
        end
        return nil
    end

    local function shouldBlurBeActive()
        return ctx.IsAlive
            and (not deferInitialBlur)
            and blurEnabled
            and (blurSize > 0)
            and (sharedState.isOpn == true)
    end

    local function syncWindowBlur(skipTween)
        if blurTween then
            pcall(function() blurTween:Cancel() end)
            blurTween = nil
        end

        local active = shouldBlurBeActive()
        if active then
            local initial = skipTween and blurSize or 0
            if windowBlur then
                pcall(function()
                    if windowBlur.Parent ~= nil and windowBlur.Enabled then
                        initial = windowBlur.Size
                    end
                end)
            end
            local blur = ensureWindowBlur(initial)
            if not blur then return end

            pcall(function()
                blur.Enabled = true
            end)
            if skipTween then
                pcall(function()
                    blur.Size = blurSize
                end)
            else
                local thisTween = nil
                pcall(function()
                    thisTween = Animations:Tween(blur, Animations.Smooth, { Size = blurSize })
                end)
                blurTween = thisTween
                if thisTween then
                    pcall(function()
                        thisTween.Completed:Connect(function(playbackState)
                            if blurTween == thisTween and playbackState == Enum.PlaybackState.Completed then
                                blurTween = nil
                            end
                        end)
                    end)
                else
                    pcall(function()
                        blur.Size = blurSize
                    end)
                end
            end
        else
            if not windowBlur then return end
            local okParent, hasParent = pcall(function() return windowBlur.Parent ~= nil end)
            if not okParent or not hasParent then
                windowBlur = nil
                ctx.WindowBlur = nil
                return
            end
            if skipTween then
                pcall(function()
                    windowBlur.Size = 0
                    windowBlur.Enabled = false
                end)
            else
                local thisTween = nil
                pcall(function()
                    thisTween = Animations:Tween(windowBlur, Animations.Smooth, { Size = 0 })
                end)
                blurTween = thisTween
                if thisTween then
                    pcall(function()
                        thisTween.Completed:Connect(function(playbackState)
                            if blurTween ~= thisTween or playbackState ~= Enum.PlaybackState.Completed then
                                return
                            end
                            blurTween = nil
                            if not shouldBlurBeActive() and windowBlur then
                                pcall(function()
                                    windowBlur.Size = 0
                                    windowBlur.Enabled = false
                                end)
                            end
                        end)
                    end)
                else
                    pcall(function()
                        windowBlur.Size = 0
                        windowBlur.Enabled = false
                    end)
                end
            end
        end
    end

    local opnSz = frm.Size
    local function openUi()
        frm.Visible = true
        frm.Size = UDim2.new(0, 0, 0, 0)
        Animations:Tween(frm, Animations.Smooth, { Size = opnSz })
        sharedState.isOpn = true
        syncWindowBlur(false)
    end

    local function closeUi()
        if sharedState.activeOpenedDropdown then
            sharedState.activeOpenedDropdown()
        end
        sharedState.isOpn = false
        syncWindowBlur(false)
        local outTw = Animations:Tween(frm, Animations.Smooth, { Size = UDim2.new(0, 0, 0, 0) })
        if outTw then
            outTw.Completed:Connect(function()
                if not sharedState.isOpn then frm.Visible = false end
            end)
        else
            frm.Visible = false
        end
    end

    local function toggleUi()
        if sharedState.isOpn then
            closeUi()
        else
            openUi()
        end
        return sharedState.isOpn == true
    end

    table.insert(ctx.Connections, tglBtn.MouseButton1Click:Connect(toggleUi))

    if enableSearch and searchInp then
        table.insert(ctx.Connections, searchInp:GetPropertyChangedSignal("Text"):Connect(function()
            filterSearch(searchInp.Text)
        end))

        table.insert(ctx.Connections, searchInp.FocusLost:Connect(function()
            searchFocused = false
            filterSearch(searchInp.Text)
            Animations:Tween(searchStroke, Animations.Fast, {
                Color = mutedStroke(ctx.ActiveTheme.Stroke, 0.55),
                Transparency = 0.38
            })
            Animations:Tween(searchHolder, Animations.Fast, {
                BackgroundTransparency = 0.04
            })
        end))

        table.insert(ctx.Connections, searchInp.Focused:Connect(function()
            searchFocused = true
            Animations:Tween(searchStroke, Animations.Fast, {
                Color = ctx.ActiveTheme.Accent,
                Transparency = 0.15
            })
            Animations:Tween(searchHolder, Animations.Fast, {
                BackgroundTransparency = 0.01
            })
        end))

        table.insert(ctx.Connections, emptyClearBtn.MouseButton1Click:Connect(function()
            searchInp.Text = ""
            filterSearch("")
        end))

        if clearBtn then
            table.insert(ctx.Connections, clearBtn.MouseEnter:Connect(function()
                Animations:Tween(clearBtn, Animations.Fast, { BackgroundTransparency = 0.35 })
                if clearBarA then
                    Animations:Tween(clearBarA, Animations.Fast, {
                        BackgroundColor3 = Color3.fromRGB(255, 255, 255),
                        BackgroundTransparency = 0
                    })
                end
                if clearBarB then
                    Animations:Tween(clearBarB, Animations.Fast, {
                        BackgroundColor3 = Color3.fromRGB(255, 255, 255),
                        BackgroundTransparency = 0
                    })
                end
            end))

            table.insert(ctx.Connections, clearBtn.MouseLeave:Connect(function()
                Animations:Tween(clearBtn, Animations.Fast, { BackgroundTransparency = 1 })
                if clearBarA then
                    Animations:Tween(clearBarA, Animations.Fast, {
                        BackgroundColor3 = ctx.ActiveTheme.SubText,
                        BackgroundTransparency = 0.05
                    })
                end
                if clearBarB then
                    Animations:Tween(clearBarB, Animations.Fast, {
                        BackgroundColor3 = ctx.ActiveTheme.SubText,
                        BackgroundTransparency = 0.05
                    })
                end
            end))

            table.insert(ctx.Connections, clearBtn.MouseButton1Click:Connect(function()
                searchInp.Text = ""
                filterSearch("")
            end))
        end
    end

    -- ==========================================================================
    -- PUBLIC WINDOW OBJECT API
    -- ==========================================================================
    local WinObj = {
        Context = ctx,
        ScreenGui = mainUI,
        MainFrame = frm,
        ToggleOrb = tglBtn,
        ToggleIcon = tglIcon,
        StatusBar = statusBar,
        SearchBar = searchHolder,
        SearchInput = searchInp
    }

    function WinObj:SetSearch(query)
        if searchInp then
            searchInp.Text = tostring(query or "")
            filterSearch(searchInp.Text)
        end
    end

    function WinObj:ClearSearch()
        if searchInp then
            searchInp.Text = ""
            filterSearch("")
        end
    end

    function WinObj:GetSearch()
        return (searchInp and searchInp.Text) or ""
    end

    function WinObj:GetActiveTheme()
        return ctx.ActiveTheme
    end

    function WinObj:SetTheme(themeName)
        loadTheme(themeName)
    end

    function WinObj:SetTransparency(val)
        applyTrans(val)
    end

    function WinObj:SelectTab(idx)
        swapCat(idx)
    end

    function WinObj:ShowWarningModal(title, text)
        Modals:ShowWarning(ctx, title, text)
    end

    function WinObj:ShowDiscordModal(inviteUrl)
        Modals:ShowDiscord(ctx, inviteUrl)
    end

    function WinObj:Notify(opts)
        Modals:Notify(ctx, opts)
    end

    function WinObj:SetVisible(vis)
        if vis then openUi() else closeUi() end
    end

    function WinObj:IsOpen()
        return sharedState.isOpn == true
    end

    function WinObj:Toggle()
        return toggleUi()
    end

    function WinObj:SetBlur(enabled, size)
        if enabled ~= nil then
            blurEnabled = (enabled == true)
        end
        if size ~= nil then
            local parsed = tonumber(size)
            if parsed then
                blurSize = math.clamp(parsed, 0, 56)
            end
        end
        syncWindowBlur(false)
    end

    function WinObj:GetBlur()
        return blurEnabled, blurSize
    end

    function WinObj:_CompleteDeferredBlur(skipTween)
        deferInitialBlur = false
        syncWindowBlur(skipTween == true)
    end

    function WinObj:SetStatusBarVisible(vis)
        if statusBar and type(statusBar.SetVisible) == "function" then
            statusBar:SetVisible(vis == true)
        end
    end

    function WinObj:IsStatusBarVisible()
        if statusBar and type(statusBar.IsVisible) == "function" then
            return statusBar:IsVisible()
        end
        return false
    end

    function WinObj:SetStatusBarExpanded(expand)
        if statusBar and type(statusBar.SetExpanded) == "function" then
            statusBar:SetExpanded(expand == true)
        end
    end

    function WinObj:GetStatusBar()
        return statusBar
    end

    function WinObj:CreateTab(tabName, pageTitle)
        if Utils and Utils.ElevateIdentity then Utils:ElevateIdentity(7) end
        local idx = #ctx.Tabs + 1
        local pg = Instance.new("ScrollingFrame", pgsHold)
        pg.Name = tostring(tabName) .. "Page"
        pg.Size = UDim2.new(1, 0, 1, 0)
        pg.BackgroundTransparency = 1
        pg.BorderSizePixel = 0
        pg.ScrollBarThickness = 3
        pg.AutomaticCanvasSize = Enum.AutomaticSize.Y
        pg.CanvasSize = UDim2.new(0, 0, 0, 0)
        pg.Visible = (idx == 1)

        local pad = Instance.new("UIPadding", pg)
        pad.PaddingTop = UDim.new(0, 6)
        pad.PaddingBottom = UDim.new(0, 16)
        pad.PaddingLeft = UDim.new(0, 4)
        pad.PaddingRight = UDim.new(0, 8)

        local lay = Instance.new("UIListLayout", pg)
        lay.Padding = UDim.new(0, 10)
        lay.SortOrder = Enum.SortOrder.LayoutOrder

        local tabData = {
            Name = tostring(tabName),
            Title = tostring(pageTitle or tabName),
            Page = pg,
            NextOrder = 0
        }
        ctx.Tabs[idx] = tabData
        registerSidebarButton(tabData, idx)

        local TabObj = {
            Page = pg,
            Index = idx
        }

        function TabObj:CreateCategory(catTitle, defaultOpen, explicitOrder)
            local ord = explicitOrder
            if not ord then
                tabData.NextOrder = tabData.NextOrder + 1
                ord = tabData.NextOrder
            end
            return Components:CreateCategory(ctx, catTitle, pg, ord, defaultOpen)
        end

        return TabObj, pg
    end

    function WinObj:CreatePriorityTab(tabName, pageTitle, opts)
        if Utils and Utils.ElevateIdentity then Utils:ElevateIdentity(7) end
        local idx = #ctx.Tabs + 1
        local priorityPg = Instance.new("ScrollingFrame", pgsHold)
        priorityPg.Name = "PriorityPage"
        priorityPg.Size = UDim2.new(1, 0, 1, 0)
        priorityPg.BackgroundTransparency = 1
        priorityPg.BorderSizePixel = 0
        priorityPg.ScrollBarThickness = 3
        priorityPg.ScrollBarImageColor3 = ctx.ActiveTheme.Accent
        priorityPg.AutomaticCanvasSize = Enum.AutomaticSize.Y
        priorityPg.CanvasSize = UDim2.new(0, 0, 0, 0)
        priorityPg.Visible = (idx == 1)

        local priorityPad = Instance.new("UIPadding", priorityPg)
        priorityPad.PaddingTop = UDim.new(0, 6)
        priorityPad.PaddingBottom = UDim.new(0, 16)
        priorityPad.PaddingLeft = UDim.new(0, 4)
        priorityPad.PaddingRight = UDim.new(0, 8)

        local priorityLayout = Instance.new("UIListLayout", priorityPg)
        priorityLayout.Padding = UDim.new(0, 8)
        priorityLayout.SortOrder = Enum.SortOrder.LayoutOrder

        local renderFn = Panels:SetupPriorityPanel(ctx, priorityPg, opts)

        local tabData = {
            Name = tostring(tabName or "Priority"),
            Title = tostring(pageTitle or "Task Priority"),
            Page = priorityPg,
            OnShow = renderFn
        }
        ctx.Tabs[idx] = tabData
        registerSidebarButton(tabData, idx)

        return {
            Page = priorityPg,
            Render = renderFn,
            Index = idx
        }, renderFn
    end

    function WinObj:CreateStealPanelTab(tabName, pageTitle, opts)
        if Utils and Utils.ElevateIdentity then Utils:ElevateIdentity(7) end
        local idx = #ctx.Tabs + 1
        local stealPanelPg = Instance.new("Frame", pgsHold)
        stealPanelPg.Name = "StealPanelPage"
        stealPanelPg.Size = UDim2.new(1, 0, 1, 0)
        stealPanelPg.BackgroundTransparency = 1
        stealPanelPg.Visible = (idx == 1)

        local renderFn = Panels:SetupStealPanel(ctx, stealPanelPg, opts)

        local tabData = {
            Name = tostring(tabName or "Steal Panel"),
            Title = tostring(pageTitle or "Steal Panel"),
            Page = stealPanelPg,
            OnShow = renderFn
        }
        ctx.Tabs[idx] = tabData
        registerSidebarButton(tabData, idx)

        return {
            Page = stealPanelPg,
            Render = renderFn,
            Index = idx
        }, renderFn
    end

    function WinObj:CreateSettingsTab(tabName, pageTitle, opts)
        if Utils and Utils.ElevateIdentity then Utils:ElevateIdentity(7) end
        opts = opts or {}
        local idx = #ctx.Tabs + 1
        local setPg = Instance.new("Frame", pgsHold)
        setPg.Name = "SettingsPage"
        setPg.Size = UDim2.new(1, 0, 1, 0)
        setPg.BackgroundTransparency = 1
        setPg.Visible = (idx == 1)

        local thmScrl = Instance.new("ScrollingFrame", setPg)
        thmScrl.Size = UDim2.new(1, 0, 1, -132)
        thmScrl.BackgroundTransparency = 1
        thmScrl.BorderSizePixel = 0
        thmScrl.ScrollBarThickness = 3
        thmScrl.CanvasSize = UDim2.new(0, 0, 0, 0)
        thmScrl.AutomaticCanvasSize = Enum.AutomaticSize.Y

        local thmPad = Instance.new("UIPadding", thmScrl)
        thmPad.PaddingTop = UDim.new(0, 3)
        thmPad.PaddingBottom = UDim.new(0, 3)
        thmPad.PaddingLeft = UDim.new(0, 3)
        thmPad.PaddingRight = UDim.new(0, 5)

        local thmGrid = Instance.new("UIGridLayout", thmScrl)
        thmGrid.CellPadding = UDim2.new(0, 8, 0, 6)
        thmGrid.CellSize = UDim2.new(0.5, -4, 0, 29)
        thmGrid.SortOrder = Enum.SortOrder.LayoutOrder

        -- Built-in Toggleable Anti-AFK Card (PC & Mobile, anti-cheat safe)
        local antiAfkBox = Instance.new("Frame", setPg)
        antiAfkBox.Name = "AntiAFKCard"
        antiAfkBox.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
        antiAfkBox.BackgroundTransparency = 0.03
        antiAfkBox.Position = UDim2.new(0, 0, 1, -126)
        antiAfkBox.Size = UDim2.new(1, 0, 0, 34)
        antiAfkBox.BorderSizePixel = 0
        antiAfkBox.ClipsDescendants = true
        Utils:RoundCorner(antiAfkBox, 12)
        local antiAfkGrad = Utils:MakeGradient(antiAfkBox, 135)
        antiAfkGrad.Color = ctx.ActiveTheme.Topbar
        local antiAfkStr = applyBorderStroke(Instance.new("UIStroke", antiAfkBox))
        antiAfkStr.Thickness = 1
        antiAfkStr.Color = mutedStroke(ctx.ActiveTheme.Stroke, 0.55)
        antiAfkStr.Transparency = 0.38

        local antiAfkLbl = Instance.new("TextLabel", antiAfkBox)
        antiAfkLbl.Name = "AntiAFKTitle"
        antiAfkLbl.BackgroundTransparency = 1
        antiAfkLbl.Position = UDim2.new(0, 10, 0, 0)
        antiAfkLbl.Size = UDim2.new(1, -72, 1, 0)
        antiAfkLbl.Font = Enum.Font.GothamMedium
        antiAfkLbl.TextSize = 12
        antiAfkLbl.TextColor3 = Color3.fromRGB(255, 255, 255)
        antiAfkLbl.TextXAlignment = Enum.TextXAlignment.Left
        antiAfkLbl.Text = "Anti-AFK"

        local antiAfkTrack = Instance.new("Frame", antiAfkBox)
        antiAfkTrack.Name = "SwitchTrack"
        antiAfkTrack.AnchorPoint = Vector2.new(1, 0.5)
        antiAfkTrack.Position = UDim2.new(1, -10, 0.5, 0)
        antiAfkTrack.Size = UDim2.new(0, 38, 0, 20)
        antiAfkTrack.BackgroundColor3 = ctx.ActiveTheme.SwitchOff or Color3.fromRGB(24, 32, 48)
        antiAfkTrack.BorderSizePixel = 0
        antiAfkTrack:SetAttribute("NoTrans", true)
        Utils:RoundCorner(antiAfkTrack, 999)

        local antiAfkKnob = Instance.new("Frame", antiAfkTrack)
        antiAfkKnob.Name = "Knob"
        antiAfkKnob.AnchorPoint = Vector2.new(0, 0.5)
        antiAfkKnob.Position = UDim2.new(0, 2, 0.5, 0)
        antiAfkKnob.Size = UDim2.new(0, 16, 0, 16)
        antiAfkKnob.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
        antiAfkKnob.BorderSizePixel = 0
        antiAfkKnob:SetAttribute("NoTrans", true)
        Utils:RoundCorner(antiAfkKnob, 999)

        local antiAfkBtn = Instance.new("TextButton", antiAfkBox)
        antiAfkBtn.Name = "AntiAFKToggleButton"
        antiAfkBtn.Size = UDim2.fromScale(1, 1)
        antiAfkBtn.BackgroundTransparency = 1
        antiAfkBtn.Text = ""
        antiAfkBtn.AutoButtonColor = false
        antiAfkBtn.ZIndex = 4

        local function syncAntiAfkVisual(state, mode, animate)
            local thm = ctx.ActiveTheme or activeTheme
            local targetBg = state and (thm.Accent or Color3.fromRGB(64, 168, 255)) or (thm.SwitchOff or Color3.fromRGB(24, 32, 48))
            local targetPos = state and UDim2.new(1, -18, 0.5, 0) or UDim2.new(0, 2, 0.5, 0)
            if animate then
                Animations:Tween(antiAfkTrack, Animations.Fast, { BackgroundColor3 = targetBg })
                Animations:Tween(antiAfkKnob, Animations.Fast, { Position = targetPos })
            else
                antiAfkTrack.BackgroundColor3 = targetBg
                antiAfkKnob.Position = targetPos
            end
        end

        syncAntiAfkVisual(WinObj:IsAntiAFKEnabled(), WinObj:GetAntiAFKMode(), false)

        table.insert(sharedState.themeSubscribers, function(t)
            if not ctx.IsAlive then return end
            antiAfkGrad.Color = t.Topbar
            antiAfkStr.Color = mutedStroke(t.Stroke, 0.55)
            local isOn = WinObj:IsAntiAFKEnabled()
            antiAfkTrack.BackgroundColor3 = isOn and (t.Accent or Color3.fromRGB(64, 168, 255)) or (t.SwitchOff or Color3.fromRGB(24, 32, 48))
        end)

        if lib and lib.AntiAFK and lib.AntiAFK.GetDefault then
            local unsub = lib.AntiAFK:GetDefault():OnChanged(function(st, md)
                if ctx.IsAlive then
                    syncAntiAfkVisual(st, md, true)
                end
            end)
            table.insert(ctx.Connections, { Disconnect = unsub })
        end

        table.insert(ctx.Connections, antiAfkBtn.MouseButton1Click:Connect(function()
            local nextState = not WinObj:IsAntiAFKEnabled()
            local okState, mode = WinObj:SetAntiAFK(nextState)
            syncAntiAfkVisual(okState, mode, true)
            if opts.OnAntiAFKChanged then
                pcall(opts.OnAntiAFKChanged, okState, mode)
            end
        end))

        sldrUI.Bg = Instance.new("Frame", setPg)
        sldrUI.Bg.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
        sldrUI.Bg.BackgroundTransparency = 0.03
        sldrUI.Bg.Position = UDim2.new(0, 0, 1, -86)
        sldrUI.Bg.Size = UDim2.new(1, 0, 0, 42)
        sldrUI.Bg.BorderSizePixel = 0
        sldrUI.Bg.ClipsDescendants = true
        Utils:RoundCorner(sldrUI.Bg, 12)
        sldrUI.Grad = Utils:MakeGradient(sldrUI.Bg, 135)
        sldrUI.Str = applyBorderStroke(Instance.new("UIStroke", sldrUI.Bg))
        sldrUI.Str.Thickness = 1
        sldrUI.Str.Color = mutedStroke(activeTheme.Stroke, 0.55)
        sldrUI.Str.Transparency = 0.38

        sldrUI.Txt = Instance.new("TextLabel", sldrUI.Bg)
        sldrUI.Txt.BackgroundTransparency = 1
        sldrUI.Txt.Position = UDim2.new(0, 10, 0, 4)
        sldrUI.Txt.Size = UDim2.new(1, -(transFmt.ReservedWidth + 28), 0, 15)
        sldrUI.Txt.Font = Enum.Font.GothamMedium
        sldrUI.Txt.TextSize = 12
        sldrUI.Txt.TextColor3 = Color3.fromRGB(255, 255, 255)
        sldrUI.Txt.TextXAlignment = Enum.TextXAlignment.Left
        sldrUI.Txt.TextTruncate = Enum.TextTruncate.AtEnd
        sldrUI.Txt.Text = "Transparency"

        sldrUI.ValTxt = Instance.new("TextLabel", sldrUI.Bg)
        sldrUI.ValTxt.Name = "TransparencyValue"
        sldrUI.ValTxt.BackgroundTransparency = 1
        sldrUI.ValTxt.AnchorPoint = Vector2.new(1, 0)
        sldrUI.ValTxt.Position = UDim2.new(1, -10, 0, 4)
        sldrUI.ValTxt.Size = UDim2.new(0, transFmt.ReservedWidth, 0, 15)
        sldrUI.ValTxt.TextSize = 12
        sldrUI.ValTxt.TextColor3 = Color3.fromRGB(255, 255, 255)
        sldrUI.ValTxt.TextXAlignment = Enum.TextXAlignment.Right
        Utils:ApplyTabularFont(sldrUI.ValTxt, semiBoldWeight)
        sldrUI.ValTxt.Text = transFmt.Format(currentTransPct)

        sldrUI.Trk = Instance.new("Frame", sldrUI.Bg)
        sldrUI.Trk.BackgroundColor3 = Color3.fromRGB(24, 34, 54)
        sldrUI.Trk.BorderSizePixel = 0
        sldrUI.Trk.Position = UDim2.new(0, 10, 0, 24)
        sldrUI.Trk.Size = UDim2.new(1, -20, 0, 6)
        sldrUI.Trk:SetAttribute("NoTrans", true)
        Utils:RoundCorner(sldrUI.Trk, 999)

        sldrUI.Fil = Instance.new("Frame", sldrUI.Trk)
        sldrUI.Fil.BorderSizePixel = 0
        sldrUI.Fil.Size = UDim2.new(0, 0, 1, 0)
        sldrUI.Fil:SetAttribute("NoTrans", true)
        Utils:RoundCorner(sldrUI.Fil, 999)

        sldrUI.Kn = Instance.new("TextButton", sldrUI.Trk)
        sldrUI.Kn.Text = ""
        sldrUI.Kn.AutoButtonColor = false
        sldrUI.Kn.BorderSizePixel = 0
        sldrUI.Kn.Size = UDim2.new(0, 16, 0, 16)
        sldrUI.Kn.Position = UDim2.new(0, -8, 0.5, -8)
        sldrUI.Kn.ZIndex = 3
        sldrUI.Kn:SetAttribute("NoTrans", true)
        Utils:RoundCorner(sldrUI.Kn, 999)

        sldrUI.HitZone = Instance.new("TextButton", sldrUI.Trk)
        sldrUI.HitZone.Name = "HitZone"
        sldrUI.HitZone.Text = ""
        sldrUI.HitZone.AutoButtonColor = false
        sldrUI.HitZone.BackgroundTransparency = 1
        sldrUI.HitZone.BorderSizePixel = 0
        sldrUI.HitZone.AnchorPoint = Vector2.new(0.5, 0.5)
        sldrUI.HitZone.Position = UDim2.new(0.5, 0, 0.5, 0)
        sldrUI.HitZone.Size = UDim2.new(1, 16, 0, 22)
        sldrUI.HitZone.ZIndex = 2
        sldrUI.HitZone:SetAttribute("NoTrans", true)

        local prevBox = Instance.new("Frame", setPg)
        prevBox.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
        prevBox.BackgroundTransparency = 0.02
        prevBox.Position = UDim2.new(0, 0, 1, -36)
        prevBox.Size = UDim2.new(1, 0, 0, 34)
        prevBox.BorderSizePixel = 0
        prevBox.ClipsDescendants = true
        Utils:RoundCorner(prevBox, 12)
        prevGrad = Utils:MakeGradient(prevBox, 135)
        prevStr = applyBorderStroke(Instance.new("UIStroke", prevBox))
        prevStr.Thickness = 1
        prevStr.Transparency = 0.25

        prevTxt = Instance.new("TextLabel", prevBox)
        prevTxt.BackgroundTransparency = 1
        prevTxt.Position = UDim2.new(0, 12, 0, 0)
        prevTxt.Size = UDim2.new(1, -24, 1, 0)
        prevTxt.Font = Enum.Font.GothamSemibold
        prevTxt.TextSize = 12
        prevTxt.TextColor3 = Color3.fromRGB(255, 255, 255)
        prevTxt.TextXAlignment = Enum.TextXAlignment.Left
        prevTxt.Text = "Current Theme: " .. tostring(sharedState.themeName)

        local orderedThemes = Themes.GetOrderedNames and Themes:GetOrderedNames() or {}
        if #orderedThemes == 0 then
            for name in pairs(Themes.Palettes) do table.insert(orderedThemes, name) end
        end

        for orderIdx, n in ipairs(orderedThemes) do
            local td = Themes.Palettes[n]
            local btn = Instance.new("TextButton", thmScrl)
            btn.Name = n .. "Button"
            btn.Text = ""
            btn.BackgroundTransparency = 1
            btn.AutoButtonColor = false
            btn.BorderSizePixel = 0
            btn.LayoutOrder = td.Order or orderIdx

            local barFill = Instance.new("Frame", btn)
            barFill.Name = "BarFill"
            barFill.Size = UDim2.new(1, 0, 1, 0)
            barFill.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
            barFill.BackgroundTransparency = 0
            barFill.BorderSizePixel = 0
            barFill.ClipsDescendants = true
            barFill.ZIndex = 2
            barFill:SetAttribute("NoTrans", true)
            Utils:RoundCorner(barFill, 10)

            local g = Utils:MakeGradient(barFill, td.IsRainbow and 0 or 135)
            g.Color = td.Preview or td.Main

            local s = applyBorderStroke(Instance.new("UIStroke", barFill))
            s.Thickness = 1
            s.Color = td.Stroke
            s.Transparency = 0.42

            local selStripe = Instance.new("Frame", btn)
            selStripe.Name = "SelectedStripe"
            selStripe.AnchorPoint = Vector2.new(0, 0.5)
            selStripe.Position = UDim2.new(0, 8, 0.5, 0)
            selStripe.Size = UDim2.new(0, 0, 0, 12)
            selStripe.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
            selStripe.BackgroundTransparency = 1
            selStripe.BorderSizePixel = 0
            selStripe.ZIndex = 4
            selStripe:SetAttribute("NoTrans", true)
            Utils:RoundCorner(selStripe, 999)

            local lbl = Instance.new("TextLabel", btn)
            lbl.Name = "ThemeLabel"
            lbl.BackgroundTransparency = 1
            lbl.Position = UDim2.new(0, 12, 0, 0)
            lbl.Size = UDim2.new(1, -22, 1, 0)
            lbl.Font = Enum.Font.GothamSemibold
            lbl.TextSize = 12
            lbl.TextColor3 = Color3.fromRGB(255, 255, 255)
            lbl.TextXAlignment = Enum.TextXAlignment.Left
            lbl.TextTruncate = Enum.TextTruncate.AtEnd
            lbl.Text = n
            lbl.ZIndex = 4

            ctx.ThemeButtons[n] = {
                Button = btn,
                BarFill = barFill,
                Gradient = g,
                Stroke = s,
                SelectedStripe = selStripe,
                Label = lbl
            }

            table.insert(ctx.Connections, btn.MouseEnter:Connect(function()
                setThmVis(sharedState.themeName, n, true)
            end))
            table.insert(ctx.Connections, btn.MouseLeave:Connect(function()
                setThmVis(sharedState.themeName, n, false)
            end))
            table.insert(ctx.Connections, btn.MouseButton1Click:Connect(function()
                loadTheme(n)
                if opts.OnThemeSelected then opts.OnThemeSelected(n) end
                local bSz = winSize
                Animations:Tween(frm, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
                    Size = UDim2.new(0, bSz.X.Offset + 10, 0, bSz.Y.Offset + 8)
                })
                task.delay(0.16, function()
                    Animations:Tween(frm, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Size = bSz })
                end)
            end))
        end

        Utils:BindSliderDrag(
            { sldrUI.HitZone, sldrUI.Kn, sldrUI.Trk },
            sldrUI.Trk,
            ctx.Connections,
            function(pos)
                local relX = math.clamp(pos.X - sldrUI.Trk.AbsolutePosition.X, 0, sldrUI.Trk.AbsoluteSize.X)
                local pct = (relX / math.max(sldrUI.Trk.AbsoluteSize.X, 1)) * 100
                applyTrans(pct)
            end,
            function()
                if opts.OnTransparencyChanged then opts.OnTransparencyChanged(currentTransPct) end
            end
        )

        local tabData = {
            Name = tostring(tabName or "Settings"),
            Title = tostring(pageTitle or "Settings"),
            Page = setPg
        }
        ctx.Tabs[idx] = tabData
        registerSidebarButton(tabData, idx)

        return {
            Page = setPg,
            Index = idx
        }
    end

    function WinObj:Initialize()
        swapCat(1)
        loadTheme(sharedState.themeName)
        applyTrans(config.Transparency or 0)
        syncWindowBlur(false)
    end

    function WinObj:SetAntiAFK(enabled)
        if lib and lib.SetAntiAFK then
            return lib:SetAntiAFK(enabled == true)
        end
        return false, "off"
    end

    function WinObj:IsAntiAFKEnabled()
        if lib and lib.IsAntiAFKEnabled then
            return lib:IsAntiAFKEnabled()
        end
        return false
    end

    function WinObj:GetAntiAFKMode()
        if lib and lib.GetAntiAFKMode then
            return lib:GetAntiAFKMode()
        end
        return "off"
    end

    if config.AntiAFK == true then
        WinObj:SetAntiAFK(true)
    end

    function WinObj:Destroy()
        ctx.IsAlive = false
        deferInitialBlur = false
        destroyBlur()
        if destroyStatusBarFn then
            destroyStatusBarFn()
        elseif statusBar and type(statusBar.Destroy) == "function" then
            pcall(function() statusBar:Destroy() end)
            statusBar = nil
            ctx.StatusBar = nil
        end
        WinObj.StatusBar = nil
        local activeLoader = WinObj._ActiveLoader or ctx.ActiveLoader
        if activeLoader and type(activeLoader.Destroy) == "function" then
            pcall(function() activeLoader:Destroy() end)
        end
        WinObj._ActiveLoader = nil
        ctx.ActiveLoader = nil
        if rainbowConn then
            rainbowConn:Disconnect()
            rainbowConn = nil
        end
        if sharedState.activeOpenedDropdown then
            pcall(sharedState.activeOpenedDropdown)
        end
        for _, conn in ipairs(ctx.Connections) do
            pcall(function() conn:Disconnect() end)
        end
        table.clear(ctx.Connections)
        if lib and lib.AntiAFK and lib.AntiAFK.GetDefault then
            pcall(function() lib.AntiAFK:GetDefault():Disable() end)
        end
        if mainUI then
            pcall(function() mainUI:Destroy() end)
        end
        if lib and lib._ActiveWindow == WinObj then
            lib._ActiveWindow = nil
        end
    end

    if (not deferInitialBlur) and (sharedState.isOpn == true) and frm.Visible then
        syncWindowBlur(false)
    end

    if lib then
        lib._ActiveWindow = WinObj
        lib._ActiveTheme = ctx.ActiveTheme
    end

    return WinObj
end

return Window
