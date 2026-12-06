-- ==============================================================================
-- [ SYNTAXIS GUI LIBRARY - MODULE: AntiAFK.lua ]
-- Anti-cheat safe, PC & Mobile compatible, toggleable Anti-AFK controller.
-- Primary: Disables LocalPlayer.Idled connections via getconnections() (zero fake input).
-- Fallback: Connects to LocalPlayer.Idled -> VirtualUser:CaptureController() + ClickButton2()
--           only when Idled fires (never on a timer loop).
-- Clean lifecycle: Restores disabled connections & disconnects listeners on off / re-execute.
-- ==============================================================================

local Players = game:GetService("Players")

local AntiAFK = {}
AntiAFK.__index = AntiAFK

local ENV_CLEANUP_KEY = "_SyntaxisAntiAFKCleanup"
local _lastWarnTime = 0

local function warnRateLimited(msg)
    local now = os.clock()
    if now - _lastWarnTime >= 5 then
        _lastWarnTime = now
        warn("[SyntaxisLib][AntiAFK] " .. tostring(msg))
    end
end

local function getSharedEnv()
    if type(getgenv) == "function" then
        local ok, env = pcall(getgenv)
        if ok and type(env) == "table" then
            return env
        end
    end
    return nil
end

local function getConnectionsFn()
    if type(getconnections) == "function" then
        return getconnections
    end
    local env = getSharedEnv()
    if env and type(env.getconnections) == "function" then
        return env.getconnections
    end
    return nil
end

local function resolveLocalPlayer()
    local lp = Players.LocalPlayer
    if lp then return lp end
    local ok, waited = pcall(function()
        return Players:GetPropertyChangedSignal("LocalPlayer"):Wait() and Players.LocalPlayer
    end)
    return (ok and waited) or Players.LocalPlayer
end

function AntiAFK.new()
    -- Clean up any leftover instance from a previous script execution
    local env = getSharedEnv()
    if env and type(env[ENV_CLEANUP_KEY]) == "function" then
        pcall(env[ENV_CLEANUP_KEY])
        env[ENV_CLEANUP_KEY] = nil
    end

    local self = setmetatable({
        _enabled = false,
        _mode = "off", -- "off" | "getconnections" | "virtualuser"
        _disabledConns = {},
        _idledConn = nil,
        _virtualUser = nil,
        _listeners = {},
    }, AntiAFK)

    if env then
        env[ENV_CLEANUP_KEY] = function()
            self:Disable()
        end
    end

    return self
end

function AntiAFK:_notifyListeners()
    for _, fn in ipairs(self._listeners) do
        pcall(fn, self._enabled, self._mode)
    end
end

function AntiAFK:OnChanged(callback)
    if type(callback) ~= "function" then return function() end end
    table.insert(self._listeners, callback)
    return function()
        for i = #self._listeners, 1, -1 do
            if self._listeners[i] == callback then
                table.remove(self._listeners, i)
            end
        end
    end
end

function AntiAFK:_restoreDisabledConnections()
    if #self._disabledConns == 0 then return end
    for i = #self._disabledConns, 1, -1 do
        local conn = self._disabledConns[i]
        self._disabledConns[i] = nil
        pcall(function()
            if conn and type(conn.Enable) == "function" then
                conn:Enable()
            end
        end)
    end
end

function AntiAFK:_disconnectFallback()
    if self._idledConn then
        pcall(function()
            self._idledConn:Disconnect()
        end)
        self._idledConn = nil
    end
end

function AntiAFK:Enable()
    if self._enabled then
        return true, self._mode
    end

    local lp = resolveLocalPlayer()
    if not lp then
        warnRateLimited("LocalPlayer unavailable; cannot enable Anti-AFK.")
        return false, "off"
    end

    -- Reset any stale state before enabling
    self:_disconnectFallback()
    self:_restoreDisabledConnections()

    -- Primary Method: Disable LocalPlayer.Idled connections silently via getconnections()
    local getConns = getConnectionsFn()
    if getConns then
        local okGet, conns = pcall(getConns, lp.Idled)
        if okGet and type(conns) == "table" and #conns > 0 then
            local disabledCount = 0
            for _, conn in ipairs(conns) do
                local okDis = pcall(function()
                    local isEnabled = true
                    if conn.Enabled ~= nil then
                        isEnabled = (conn.Enabled == true)
                    end
                    if isEnabled and type(conn.Disable) == "function" then
                        conn:Disable()
                        table.insert(self._disabledConns, conn)
                        disabledCount = disabledCount + 1
                    end
                end)
                if not okDis then
                    -- Individual connection unsupported; continue checking others
                end
            end
            if disabledCount > 0 then
                self._enabled = true
                self._mode = "getconnections"
                self:_notifyListeners()
                return true, self._mode
            end
        end
    end

    -- Universal Fallback: Connect to LocalPlayer.Idled and invoke VirtualUser only when Idled fires
    local okVU, vu = pcall(function()
        return self._virtualUser or game:GetService("VirtualUser")
    end)
    if not okVU or not vu then
        warnRateLimited("VirtualUser service unavailable: " .. tostring(vu))
        return false, "off"
    end
    self._virtualUser = vu

    local okConn, conn = pcall(function()
        return lp.Idled:Connect(function()
            if not self._enabled then return end
            local okAct, errAct = pcall(function()
                vu:CaptureController()
                vu:ClickButton2(Vector2.new())
            end)
            if not okAct then
                warnRateLimited("VirtualUser idle handler failed: " .. tostring(errAct))
            end
        end)
    end)

    if not okConn or not conn then
        warnRateLimited("Failed to connect LocalPlayer.Idled fallback: " .. tostring(conn))
        return false, "off"
    end

    self._idledConn = conn
    self._enabled = true
    self._mode = "virtualuser"
    self:_notifyListeners()
    return true, self._mode
end

function AntiAFK:Disable()
    local wasEnabled = self._enabled
    self._enabled = false
    self._mode = "off"
    self:_disconnectFallback()
    self:_restoreDisabledConnections()
    if wasEnabled then
        self:_notifyListeners()
    end
end

function AntiAFK:SetEnabled(enabled)
    if enabled == true then
        return self:Enable()
    else
        self:Disable()
        return false, "off"
    end
end

function AntiAFK:IsEnabled()
    return self._enabled == true
end

function AntiAFK:GetMode()
    return self._mode
end

function AntiAFK:Destroy()
    self:Disable()
    self._listeners = {}
    local env = getSharedEnv()
    if env and env[ENV_CLEANUP_KEY] then
        env[ENV_CLEANUP_KEY] = nil
    end
end

-- Shared default controller instance
local defaultInstance = AntiAFK.new()

AntiAFK._default = defaultInstance

function AntiAFK:GetDefault()
    return defaultInstance
end

return AntiAFK
