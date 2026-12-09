-- Dragon Adventures Controller v3 (Delta / mobile friendly)
-- Auto Collect + Auto Kill + built-in diagnostics (Scan Nearby, List Remotes, Remote Spy)
-- Re-running it replaces the old copy. Close it with the X button.

if _G.DragonController and _G.DragonController.Destroy then
    pcall(_G.DragonController.Destroy)
end

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local VirtualUser = game:GetService("VirtualUser")
local player = Players.LocalPlayer

----------------------------------------------------------------
-- CONFIG (also editable live through the two text boxes in the menu)
----------------------------------------------------------------
local CONFIG = {
    keywords = { "coin", "gold", "gem", "orb", "pickup", "collect", "drop", "loot", "treasure", "chest" },
    mobFilter = "",          -- empty = any Humanoid. Or a name part like "slime" to target models by name
    collectInterval = 0.5,
    killInterval = 0.2,
    rescanEvery = 3,
    maxDistance = 200,
    standOffset = Vector3.new(0, 0, 4),

    -- Fill these in after the Remote Spy shows you the real attack remote:
    -- _G.DragonController.Config.attackRemote = game.ReplicatedStorage.SomeRemote
    attackRemote = nil,
    attackArgs = function(mobModel) return mobModel end,
}

----------------------------------------------------------------
-- STATE / HELPERS
----------------------------------------------------------------
local State = { alive = true, collect = false, kill = false, teleport = true }
local force = { collect = false, mob = false }
local connections = {}
local statusLabel, logLabel, logScroll
local logLines = {}

local hasTouch = type(firetouchinterest) == "function"
local hasPrompt = type(fireproximityprompt) == "function"
local hasClick = type(fireclickdetector) == "function"

local function setStatus(text)
    if statusLabel then statusLabel.Text = text end
end

local function addLog(text)
    logLines[#logLines + 1] = text
    while #logLines > 80 do table.remove(logLines, 1) end
    if logLabel then
        logLabel.Text = table.concat(logLines, "\n")
        task.defer(function()
            if logScroll then
                logScroll.CanvasPosition = Vector2.new(0, logScroll.AbsoluteCanvasSize.Y)
            end
        end)
    end
end

local function nameMatches(name)
    name = name:lower()
    for _, key in ipairs(CONFIG.keywords) do
        if key ~= "" and name:find(key, 1, true) then return true end
    end
    return false
end

local function getRoot()
    local char = player.Character
    return char and char:FindFirstChild("HumanoidRootPart")
end

local function isPlayerCharacter(model)
    for _, p in ipairs(Players:GetPlayers()) do
        if p.Character == model then return true end
    end
    return false
end

local function modelRoot(model)
    return model:FindFirstChild("HumanoidRootPart")
        or model.PrimaryPart
        or model:FindFirstChildWhichIsA("BasePart", true)
end

local function instPos(inst)
    if not inst then return nil end
    if inst:IsA("BasePart") then return inst.Position end
    if inst:IsA("Model") then
        local ok, cf = pcall(function() return inst:GetPivot() end)
        if ok then return cf.Position end
    end
    return nil
end

----------------------------------------------------------------
-- AUTO COLLECT
----------------------------------------------------------------
local collectCache = {}

local function rescanCollect()
    local list = {}
    for _, obj in ipairs(workspace:GetDescendants()) do
        if obj:IsA("BasePart") then
            if nameMatches(obj.Name) then list[#list + 1] = obj end
        elseif obj:IsA("ProximityPrompt") or obj:IsA("ClickDetector") then
            local p = obj.Parent
            if p and nameMatches(p.Name) then list[#list + 1] = obj end
        end
    end
    collectCache = list
end

local function collectOne(root, obj)
    if obj:IsA("BasePart") then
        if hasTouch then
            pcall(function()
                firetouchinterest(root, obj, 0)
                firetouchinterest(root, obj, 1)
            end)
        else
            pcall(function()
                local old = root.CFrame
                root.CFrame = obj.CFrame
                task.wait(0.05)
                root.CFrame = old
            end)
        end
    elseif obj:IsA("ProximityPrompt") then
        if hasPrompt then pcall(fireproximityprompt, obj) end
    elseif obj:IsA("ClickDetector") then
        if hasClick then pcall(fireclickdetector, obj) end
    end
end

task.spawn(function()
    local lastScan = 0
    while State.alive do
        if State.collect then
            local root = getRoot()
            if root then
                if force.collect or os.clock() - lastScan > CONFIG.rescanEvery then
                    rescanCollect()
                    lastScan = os.clock()
                    force.collect = false
                end
                local n = 0
                for _, obj in ipairs(collectCache) do
                    if not State.collect or not State.alive then break end
                    if obj.Parent then
                        collectOne(root, obj)
                        n = n + 1
                    end
                end
                setStatus("Collect: " .. n .. " matching items")
            end
        end
        task.wait(CONFIG.collectInterval)
    end
end)

----------------------------------------------------------------
-- AUTO KILL
----------------------------------------------------------------
local mobCache = {}

local function rescanMobs()
    local filter = CONFIG.mobFilter:lower()
    local list, seen = {}, {}
    for _, obj in ipairs(workspace:GetDescendants()) do
        local model
        if filter ~= "" then
            if obj:IsA("Model") and obj.Name:lower():find(filter, 1, true) then
                model = obj
            end
        elseif obj:IsA("Humanoid") then
            model = obj.Parent
        end
        if model and model:IsA("Model") and not seen[model] and not isPlayerCharacter(model) then
            seen[model] = true
            list[#list + 1] = model
        end
    end
    mobCache = list
end

local function nearestMob(root)
    local best, bestDist = nil, CONFIG.maxDistance
    for _, model in ipairs(mobCache) do
        if model.Parent then
            local hum = model:FindFirstChildOfClass("Humanoid")
            if not hum or hum.Health > 0 then
                local mr = modelRoot(model)
                if mr then
                    local d = (mr.Position - root.Position).Magnitude
                    if d < bestDist then best, bestDist = model, d end
                end
            end
        end
    end
    return best
end

local function equipTool()
    local char = player.Character
    if not char then return nil end
    local tool = char:FindFirstChildOfClass("Tool")
    if tool then return tool end
    local bp = player:FindFirstChildOfClass("Backpack")
    local hum = char:FindFirstChildOfClass("Humanoid")
    if bp and hum then
        local t = bp:FindFirstChildOfClass("Tool")
        if t then
            pcall(function() hum:EquipTool(t) end)
            return t
        end
    end
    return nil
end

local function attack(mob)
    if CONFIG.attackRemote then
        pcall(function() CONFIG.attackRemote:FireServer(CONFIG.attackArgs(mob)) end)
    end
    local tool = equipTool()
    if tool then
        pcall(function() tool:Activate() end)
    end
    -- simulated click as a fallback for click-to-attack games
    pcall(function() VirtualUser:ClickButton1(Vector2.new(0, 0)) end)
end

task.spawn(function()
    local lastScan = 0
    while State.alive do
        if State.kill then
            local root = getRoot()
            if root then
                if force.mob or os.clock() - lastScan > 1 then
                    rescanMobs()
                    lastScan = os.clock()
                    force.mob = false
                end
                local mob = nearestMob(root)
                if mob then
                    local mr = modelRoot(mob)
                    if State.teleport and mr then
                        local pos = (mr.CFrame * CFrame.new(CONFIG.standOffset)).Position
                        root.CFrame = CFrame.lookAt(pos, Vector3.new(mr.Position.X, pos.Y, mr.Position.Z))
                    end
                    attack(mob)
                    setStatus("Attacking: " .. mob.Name)
                else
                    setStatus("Kill: no target in range (" .. #mobCache .. " known)")
                end
            end
        end
        task.wait(CONFIG.killInterval)
    end
end)

----------------------------------------------------------------
-- DIAGNOSTICS
----------------------------------------------------------------
local function scanNearby(radius)
    local root = getRoot()
    if not root then addLog("No character found") return end
    local char = player.Character
    local groups = {}

    local function add(kind, pos)
        local d = (pos - root.Position).Magnitude
        if d > radius then return end
        local g = groups[kind]
        if not g then
            g = { count = 0, nearest = d }
            groups[kind] = g
        end
        g.count = g.count + 1
        if d < g.nearest then g.nearest = d end
    end

    for _, o in ipairs(workspace:GetDescendants()) do
        if not (char and o:IsDescendantOf(char)) then
            if o:IsA("ProximityPrompt") or o:IsA("ClickDetector") then
                local p = o.Parent
                local pos = instPos(p)
                if pos then add(o.ClassName .. " on " .. p.Name, pos) end
            elseif o:IsA("Humanoid") then
                local m = o.Parent
                local pos = instPos(m)
                if pos and not isPlayerCharacter(m) then add("Humanoid in " .. m.Name, pos) end
            elseif o:IsA("BasePart") then
                if o:FindFirstChildOfClass("TouchTransmitter") then
                    add("TouchPart " .. o.Name, o.Position)
                elseif nameMatches(o.Name) then
                    add("Part " .. o.Name, o.Position)
                end
            end
        end
    end

    local rows = {}
    for kind, g in pairs(groups) do
        rows[#rows + 1] = { kind = kind, count = g.count, nearest = g.nearest }
    end
    table.sort(rows, function(a, b) return a.nearest < b.nearest end)

    addLog("--- Scan (" .. radius .. " studs) ---")
    if #rows == 0 then addLog("nothing found") end
    for i = 1, math.min(#rows, 25) do
        local r = rows[i]
        addLog(("%s x%d (%.0fm)"):format(r.kind, r.count, r.nearest))
    end
end

local function listRemotes()
    local hits, others = {}, {}
    local hot = { "attack", "hit", "damage", "fight", "combat", "collect", "coin", "gold", "pickup", "reward", "claim" }
    for _, o in ipairs(ReplicatedStorage:GetDescendants()) do
        if o:IsA("RemoteEvent") or o:IsA("RemoteFunction") then
            local path = o:GetFullName():gsub("^ReplicatedStorage%.", "")
            local lower = path:lower()
            local isHot = false
            for _, h in ipairs(hot) do
                if lower:find(h, 1, true) then isHot = true break end
            end
            if isHot then hits[#hits + 1] = "* " .. path else others[#others + 1] = path end
        end
    end
    addLog("--- Remotes: " .. (#hits + #others) .. " total (* = likely relevant) ---")
    for _, p in ipairs(hits) do addLog(p) end
    for i = 1, math.min(#others, 30) do addLog(others[i]) end
    if #others > 30 then addLog("... +" .. (#others - 30) .. " more") end
end

-- Remote spy (hook is installed once and reused, so re-running the script never stacks hooks)
_G.__DragonSpy = _G.__DragonSpy or { cb = nil, hooked = false }
local Spy = _G.__DragonSpy

local function installSpyHook()
    if Spy.hooked then return true end
    if type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" then
        return false
    end
    local ok = pcall(function()
        local old
        local handler = function(self, ...)
            local method = getnamecallmethod()
            local cb = Spy.cb
            if cb and (method == "FireServer" or method == "InvokeServer") then
                task.defer(cb, self, method, ...)
            end
            if type(setnamecallmethod) == "function" then setnamecallmethod(method) end
            return old(self, ...)
        end
        if type(newcclosure) == "function" then handler = newcclosure(handler) end
        old = hookmetamethod(game, "__namecall", handler)
    end)
    Spy.hooked = ok
    return ok
end

local function fmt(v, depth)
    local t = typeof(v)
    if t == "string" then
        return '"' .. v:sub(1, 30) .. '"'
    elseif t == "Instance" then
        return v.Name .. "(" .. v.ClassName .. ")"
    elseif t == "table" then
        depth = depth or 0
        if depth >= 1 then return "{...}" end
        local parts, n = {}, 0
        for k, val in pairs(v) do
            n = n + 1
            if n > 4 then parts[#parts + 1] = "..." break end
            parts[#parts + 1] = tostring(k) .. "=" .. fmt(val, depth + 1)
        end
        return "{" .. table.concat(parts, ", ") .. "}"
    end
    return tostring(v)
end

local lastKey, lastTime = nil, 0
local function spyCallback(remote, method, ...)
    if not State.alive then return end
    local ok, line = pcall(function()
        local args = table.pack(...)
        local parts = {}
        for i = 1, math.min(args.n, 5) do parts[#parts + 1] = fmt(args[i]) end
        local path = remote:GetFullName():gsub("^ReplicatedStorage%.", "")
        return path .. ":" .. method:sub(1, 1) .. "(" .. table.concat(parts, ", ") .. ")"
    end)
    if not ok then return end
    if line == lastKey and os.clock() - lastTime < 0.5 then return end
    lastKey, lastTime = line, os.clock()
    addLog(line)
end

----------------------------------------------------------------
-- GUI
----------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "DragonController"
gui.ResetOnSpawn = false

local parented = false
if type(gethui) == "function" then
    parented = pcall(function() gui.Parent = gethui() end)
end
if not parented then
    parented = pcall(function() gui.Parent = game:GetService("CoreGui") end)
end
if not parented then
    gui.Parent = player:WaitForChild("PlayerGui")
end

local FULL_H = 414
local frame = Instance.new("Frame")
frame.Size = UDim2.new(0, 250, 0, FULL_H)
frame.Position = UDim2.new(0, 10, 0, 40)
frame.BackgroundColor3 = Color3.fromRGB(28, 28, 36)
frame.BorderSizePixel = 0
frame.Parent = gui
Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 10)

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -90, 0, 34)
title.Position = UDim2.new(0, 10, 0, 0)
title.BackgroundTransparency = 1
title.Text = "Dragon Controller v3"
title.TextColor3 = Color3.new(1, 1, 1)
title.Font = Enum.Font.GothamBold
title.TextSize = 14
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = frame

local function makeButton(text, x, y, w, h, parent)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(0, w, 0, h)
    b.Position = UDim2.new(0, x, 0, y)
    b.BackgroundColor3 = Color3.fromRGB(60, 60, 78)
    b.BorderSizePixel = 0
    b.Text = text
    b.TextColor3 = Color3.new(1, 1, 1)
    b.Font = Enum.Font.GothamBold
    b.TextSize = 12
    b.Parent = parent
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 8)
    return b
end

local function makeBox(placeholder, text, y, parent)
    local tb = Instance.new("TextBox")
    tb.Size = UDim2.new(0, 230, 0, 28)
    tb.Position = UDim2.new(0, 10, 0, y)
    tb.BackgroundColor3 = Color3.fromRGB(45, 45, 60)
    tb.BorderSizePixel = 0
    tb.PlaceholderText = placeholder
    tb.PlaceholderColor3 = Color3.fromRGB(130, 130, 150)
    tb.Text = text
    tb.TextColor3 = Color3.new(1, 1, 1)
    tb.Font = Enum.Font.Gotham
    tb.TextSize = 12
    tb.ClearTextOnFocus = false
    tb.TextXAlignment = Enum.TextXAlignment.Left
    tb.Parent = parent
    Instance.new("UICorner", tb).CornerRadius = UDim.new(0, 6)
    local pad = Instance.new("UIPadding", tb)
    pad.PaddingLeft = UDim.new(0, 8)
    return tb
end

local minBtn = makeButton("-", 170, 4, 34, 26, frame)
local closeBtn = makeButton("X", 208, 4, 34, 26, frame)
closeBtn.BackgroundColor3 = Color3.fromRGB(170, 55, 55)

local body = Instance.new("Frame")
body.Size = UDim2.new(1, 0, 1, -34)
body.Position = UDim2.new(0, 0, 0, 34)
body.BackgroundTransparency = 1
body.Parent = frame

local kwBox = makeBox("coin keywords, comma separated", table.concat(CONFIG.keywords, ","), 4, body)
local mobBox = makeBox("mob name (empty = any Humanoid)", "", 36, body)

local collectBtn = makeButton("Collect: OFF", 10, 68, 110, 34, body)
local killBtn = makeButton("Kill: OFF", 130, 68, 110, 34, body)
local tpBtn = makeButton("Teleport: ON", 10, 106, 110, 34, body)
local scanBtn = makeButton("Scan Nearby", 130, 106, 110, 34, body)
local remotesBtn = makeButton("List Remotes", 10, 144, 110, 34, body)
local spyBtn = makeButton("Spy: OFF", 130, 144, 110, 34, body)
local copyBtn = makeButton("Copy Log", 10, 182, 110, 34, body)
local clearBtn = makeButton("Clear Log", 130, 182, 110, 34, body)

statusLabel = Instance.new("TextLabel")
statusLabel.Size = UDim2.new(1, -20, 0, 18)
statusLabel.Position = UDim2.new(0, 10, 0, 222)
statusLabel.BackgroundTransparency = 1
statusLabel.Text = "Ready"
statusLabel.TextColor3 = Color3.fromRGB(190, 190, 210)
statusLabel.Font = Enum.Font.Gotham
statusLabel.TextSize = 12
statusLabel.TextXAlignment = Enum.TextXAlignment.Left
statusLabel.Parent = body

logScroll = Instance.new("ScrollingFrame")
logScroll.Size = UDim2.new(0, 230, 0, 130)
logScroll.Position = UDim2.new(0, 10, 0, 244)
logScroll.BackgroundColor3 = Color3.fromRGB(18, 18, 24)
logScroll.BorderSizePixel = 0
logScroll.ScrollBarThickness = 4
logScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
logScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
logScroll.Parent = body
Instance.new("UICorner", logScroll).CornerRadius = UDim.new(0, 6)

logLabel = Instance.new("TextLabel")
logLabel.Size = UDim2.new(1, -8, 0, 0)
logLabel.Position = UDim2.new(0, 4, 0, 2)
logLabel.AutomaticSize = Enum.AutomaticSize.Y
logLabel.BackgroundTransparency = 1
logLabel.Text = ""
logLabel.TextColor3 = Color3.fromRGB(170, 230, 170)
logLabel.Font = Enum.Font.Code
logLabel.TextSize = 11
logLabel.TextWrapped = true
logLabel.TextXAlignment = Enum.TextXAlignment.Left
logLabel.TextYAlignment = Enum.TextYAlignment.Top
logLabel.Parent = logScroll

local ON_COLOR = Color3.fromRGB(45, 140, 75)
local OFF_COLOR = Color3.fromRGB(60, 60, 78)

local function refreshButtons()
    collectBtn.Text = "Collect: " .. (State.collect and "ON" or "OFF")
    collectBtn.BackgroundColor3 = State.collect and ON_COLOR or OFF_COLOR
    killBtn.Text = "Kill: " .. (State.kill and "ON" or "OFF")
    killBtn.BackgroundColor3 = State.kill and ON_COLOR or OFF_COLOR
    tpBtn.Text = "Teleport: " .. (State.teleport and "ON" or "OFF")
    tpBtn.BackgroundColor3 = State.teleport and ON_COLOR or OFF_COLOR
    local spyOn = Spy.cb ~= nil
    spyBtn.Text = "Spy: " .. (spyOn and "ON" or "OFF")
    spyBtn.BackgroundColor3 = spyOn and ON_COLOR or OFF_COLOR
end
refreshButtons()

collectBtn.Activated:Connect(function()
    State.collect = not State.collect
    force.collect = true
    refreshButtons()
    setStatus(State.collect and "Collect started" or "Collect stopped")
end)

killBtn.Activated:Connect(function()
    State.kill = not State.kill
    force.mob = true
    refreshButtons()
    setStatus(State.kill and "Kill started" or "Kill stopped")
end)

tpBtn.Activated:Connect(function()
    State.teleport = not State.teleport
    refreshButtons()
end)

scanBtn.Activated:Connect(function() scanNearby(40) end)
remotesBtn.Activated:Connect(listRemotes)

spyBtn.Activated:Connect(function()
    if Spy.cb then
        Spy.cb = nil
        addLog("Spy off")
    else
        if installSpyHook() then
            Spy.cb = spyCallback
            addLog("Spy on: now do the action manually")
        else
            addLog("Spy not supported by this executor")
        end
    end
    refreshButtons()
end)

copyBtn.Activated:Connect(function()
    local clip = setclipboard or toclipboard
    if type(clip) == "function" then
        pcall(clip, table.concat(logLines, "\n"))
        setStatus("Log copied")
    else
        setStatus("Copy not supported, screenshot it")
    end
end)

clearBtn.Activated:Connect(function()
    logLines = {}
    logLabel.Text = ""
end)

kwBox.FocusLost:Connect(function()
    local list = {}
    for word in kwBox.Text:gmatch("[^,]+") do
        word = word:match("^%s*(.-)%s*$"):lower()
        if word ~= "" then list[#list + 1] = word end
    end
    if #list > 0 then
        CONFIG.keywords = list
        force.collect = true
        setStatus("Keywords updated (" .. #list .. ")")
    end
end)

mobBox.FocusLost:Connect(function()
    CONFIG.mobFilter = mobBox.Text:match("^%s*(.-)%s*$")
    force.mob = true
    setStatus(CONFIG.mobFilter == "" and "Mob filter: any Humanoid" or ("Mob filter: " .. CONFIG.mobFilter))
end)

local minimized = false
minBtn.Activated:Connect(function()
    minimized = not minimized
    body.Visible = not minimized
    frame.Size = minimized and UDim2.new(0, 250, 0, 34) or UDim2.new(0, 250, 0, FULL_H)
    minBtn.Text = minimized and "+" or "-"
end)

-- Dragging (touch + mouse) from the title bar
local dragging, dragStart, startPos = false, nil, nil

title.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = true
        dragStart = input.Position
        startPos = frame.Position
        input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then dragging = false end
        end)
    end
end)

connections[#connections + 1] = UserInputService.InputChanged:Connect(function(input)
    if dragging and (input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.MouseMovement) then
        local delta = input.Position - dragStart
        frame.Position = UDim2.new(
            startPos.X.Scale, startPos.X.Offset + delta.X,
            startPos.Y.Scale, startPos.Y.Offset + delta.Y
        )
    end
end)

----------------------------------------------------------------
-- CLEANUP
----------------------------------------------------------------
local function destroy()
    State.alive = false
    State.collect = false
    State.kill = false
    Spy.cb = nil
    for _, c in ipairs(connections) do
        pcall(function() c:Disconnect() end)
    end
    pcall(function() gui:Destroy() end)
    _G.DragonController = nil
end

closeBtn.Activated:Connect(destroy)
_G.DragonController = { Destroy = destroy, State = State, Config = CONFIG }

addLog("Loaded. touch=" .. tostring(hasTouch) .. " prompt=" .. tostring(hasPrompt) .. " click=" .. tostring(hasClick))
addLog("hook=" .. tostring(type(hookmetamethod) == "function") .. " clipboard=" .. tostring((setclipboard or toclipboard) ~= nil))
