--!nocheck
--[[
	 buh
]]

local CONFIG = {
	Enabled = true,
	TargetPart = "Head",   -- Head | UpperTorso | HumanoidRootPart   (R15 names, seen in your dump: HitPartName="Head")
	FOV = 220,             -- pixel radius around the crosshair
	HitChance = 100,       -- % of your own bullets that get redirected
	WallCheck = true,      -- skip targets you could not actually hit from here
	TeamCheck = true,      -- skip players on your Team (Team property only, see notes)
	TargetNPCs = true,     -- also target bot characters that are not in Players
	ShowFOV = true,
	Debug = false,         -- prints the first 20 HitscanProjectile rays to the console
	DumpSource = true,     -- once: writes Scout/ArenaSources.txt (HitscanProjectile + GunEquipment, full decompile)
}

-- build-dependent values, all taken from the Scout dump
local CALLER_NAME = "HitscanProjectile"  -- Raycast caller module name (dump: ...Client.game.classes.Projectiles.HitscanProjectile)
local MIN_RAY_LENGTH = 100               -- its rays were ~1000 long in all 3 samples; short rays are other systems
local MINE_RADIUS = 15                   -- your bullet origin sat within ~0.1 stud of your character in the dump
local PARTS = {"Head", "UpperTorso", "HumanoidRootPart"}

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local LP = Players.LocalPlayer

local G = (getgenv and getgenv()) or _G
if G.__ArenaSA and G.__ArenaSA.Destroy then pcall(G.__ArenaSA.Destroy) end

local missing = {}
for _, n in ipairs({"hookmetamethod", "getnamecallmethod", "getcallingscript", "checkcaller"}) do
	if type(G[n]) ~= "function" then missing[#missing + 1] = n end
end
if #missing > 0 then
	warn("[ArenaSA] your executor is missing: " .. table.concat(missing, ", "))
	return
end

local State = {Dead = false, Enabled = CONFIG.Enabled, TargetPos = nil, TargetText = "-", MyPos = Vector3.zero,
	Seen = 0, Mine = 0, Redirected = 0, DebugLeft = 20, Part = CONFIG.TargetPart, FOV = CONFIG.FOV}

-- ───────────── the hook ─────────────
-- Rule: no Instance method calls inside this function (they overwrite the namecall method). Targeting is
-- computed every frame outside of it, the hook only reads State.TargetPos.
local function isMine(origin, params)
	local char = LP.Character
	if not char then return false end
	local ok, list = pcall(function() return params.FilterDescendantsInstances end)
	if not (ok and type(list) == "table") then return false end
	return table.find(list, char) ~= nil and (origin - State.MyPos).Magnitude < MINE_RADIUS
end

local newc = newcclosure or function(f) return f end
local setnc = G.setnamecallmethod
local old
old = hookmetamethod(game, "__namecall", newc(function(self, ...)
	if State.Enabled and not State.Dead and getnamecallmethod() == "Raycast" then
		local origin, dir, params = ...
		if self == workspace and typeof(origin) == "Vector3" and typeof(dir) == "Vector3"
			and dir.Magnitude >= MIN_RAY_LENGTH and not checkcaller() then
			local cs = getcallingscript()
			if cs and cs.Name == CALLER_NAME then
				State.Seen += 1
				local mine = isMine(origin, params)
				if mine then State.Mine += 1 end
				if CONFIG.Debug and State.DebugLeft > 0 then
					State.DebugLeft -= 1
					print(string.format("[ArenaSA] ray mag=%.0f mine=%s target=%s", dir.Magnitude, tostring(mine), State.TargetText))
				end
				if mine and State.TargetPos and (CONFIG.HitChance >= 100 or math.random(100) <= CONFIG.HitChance) then
					local aim = State.TargetPos - origin
					if aim.Magnitude > 0.5 then
						State.Redirected += 1
						if setnc then setnc("Raycast") end
						return old(self, origin, aim.Unit * dir.Magnitude, params)
					end
				end
			end
		end
	end
	return old(self, ...)
end))

-- ───────────── targeting (runs every frame) ─────────────
local wallParams = RaycastParams.new()
wallParams.FilterType = Enum.RaycastFilterType.Exclude

local function crosshair(cam)
	if UIS.MouseEnabled and UIS.MouseBehavior ~= Enum.MouseBehavior.LockCenter then
		return UIS:GetMouseLocation()
	end
	return cam.ViewportSize / 2
end

local function validEnemy(model)
	local hum = model:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then return false end
	local plr = Players:GetPlayerFromCharacter(model)
	if plr then
		if plr == LP then return false end
		if CONFIG.TeamCheck and plr.Team ~= nil and plr.Team == LP.Team then return false end
		-- the game filters forcefielded players out of its own ray, so redirecting at them would just miss
		if plr:GetAttribute("ForcefieldActive") then return false end
		return true
	end
	return CONFIG.TargetNPCs
end

local function pickTarget(cam)
	local center = crosshair(cam)
	local char = LP.Character
	local head = char and char:FindFirstChild("Head")
	local eye = head and head.Position or cam.CFrame.Position
	local filter = {cam}
	if char then table.insert(filter, char) end
	wallParams.FilterDescendantsInstances = filter
	local best, bestD, bestName = nil, State.FOV, nil
	for _, model in ipairs(workspace:GetChildren()) do
		if model:IsA("Model") and model ~= char and validEnemy(model) then
			local part = model:FindFirstChild(State.Part) or model:FindFirstChild("HumanoidRootPart")
			if part then
				local sp, on = cam:WorldToViewportPoint(part.Position)
				if on then
					local d = (Vector2.new(sp.X, sp.Y) - center).Magnitude
					if d < bestD then
						local clear = true
						if CONFIG.WallCheck then
							local hit = workspace:Raycast(eye, part.Position - eye, wallParams)
							clear = hit == nil or hit.Instance:IsDescendantOf(model)
						end
						if clear then best, bestD, bestName = part, d, model.Name end
					end
				end
			end
		end
	end
	return best, bestName
end

-- ───────────── panel ─────────────
local gui = Instance.new("ScreenGui")
gui.Name = HttpService:GenerateGUID(false)
gui.ResetOnSpawn, gui.IgnoreGuiInset, gui.DisplayOrder = false, true, 999999
local hui
if type(G.gethui) == "function" then
	local ok, h = pcall(G.gethui)
	if ok then hui = h end
end
if not pcall(function() gui.Parent = hui or game:GetService("CoreGui") end) then gui.Parent = LP:WaitForChild("PlayerGui") end

local function mk(class, props, parent)
	local i = Instance.new(class)
	if i:IsA("GuiObject") then i.BorderSizePixel = 0 end
	for k, v in pairs(props) do i[k] = v end
	i.Parent = parent
	return i
end

local ACC = Color3.fromRGB(157, 112, 255)
local panel = mk("Frame", {AnchorPoint = Vector2.new(0, .5), Position = UDim2.new(0, 10, .5, 0), Size = UDim2.fromOffset(168, 176),
	BackgroundColor3 = Color3.fromRGB(12, 12, 20), BackgroundTransparency = .08}, gui)
mk("UICorner", {CornerRadius = UDim.new(0, 14)}, panel)
mk("UIStroke", {Color = ACC, Thickness = 1.4, Transparency = .25}, panel)
mk("TextLabel", {BackgroundTransparency = 1, Position = UDim2.fromOffset(12, 8), Size = UDim2.new(1, -24, 0, 18), Text = "ARENA SILENT AIM",
	Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = Color3.fromRGB(243, 243, 255), TextXAlignment = Enum.TextXAlignment.Left}, panel)

local function button(y, text, w, x)
	local b = mk("TextButton", {Position = UDim2.fromOffset(x or 10, y), Size = UDim2.fromOffset(w or 148, 34), BackgroundColor3 = Color3.fromRGB(38, 38, 58),
		AutoButtonColor = true, Text = text, Font = Enum.Font.GothamBold, TextSize = 13, TextColor3 = Color3.new(1, 1, 1)}, panel)
	mk("UICorner", {CornerRadius = UDim.new(0, 10)}, b)
	return b
end
local onBtn = button(30, "")
local partBtn = button(70, "")
local fovMinus = button(110, "FOV -", 70, 10)
local fovPlus = button(110, "FOV +", 70, 88)
local info = mk("TextLabel", {BackgroundTransparency = 1, Position = UDim2.fromOffset(12, 148), Size = UDim2.new(1, -24, 0, 24), Text = "",
	Font = Enum.Font.GothamMedium, TextSize = 10, TextColor3 = Color3.fromRGB(152, 152, 186), TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left,
	TextYAlignment = Enum.TextYAlignment.Top}, panel)

local ring = mk("Frame", {AnchorPoint = Vector2.new(.5, .5), BackgroundTransparency = 1, Visible = false, ZIndex = 2}, gui)
mk("UICorner", {CornerRadius = UDim.new(0, 9999)}, ring)
mk("UIStroke", {Color = ACC, Thickness = 1.5, Transparency = .2}, ring)

local function refreshButtons()
	onBtn.Text = State.Enabled and "Silent aim: ON" or "Silent aim: OFF"
	onBtn.BackgroundColor3 = State.Enabled and ACC or Color3.fromRGB(38, 38, 58)
	partBtn.Text = "Target: " .. State.Part
end
onBtn.MouseButton1Click:Connect(function() State.Enabled = not State.Enabled refreshButtons() end)
partBtn.MouseButton1Click:Connect(function()
	local i = table.find(PARTS, State.Part) or 1
	State.Part = PARTS[i % #PARTS + 1]
	refreshButtons()
end)
fovMinus.MouseButton1Click:Connect(function() State.FOV = math.max(40, State.FOV - 30) end)
fovPlus.MouseButton1Click:Connect(function() State.FOV = math.min(700, State.FOV + 30) end)
refreshButtons()

local acc = 0
local conn = RunService.RenderStepped:Connect(function(dt)
	if State.Dead then return end
	local cam = workspace.CurrentCamera
	if not cam then return end
	local char = LP.Character
	local head = char and char:FindFirstChild("Head")
	if head then State.MyPos = head.Position end
	ring.Visible = State.Enabled and CONFIG.ShowFOV
	if ring.Visible then
		local c = crosshair(cam)
		ring.Position = UDim2.fromOffset(c.X, c.Y)
		ring.Size = UDim2.fromOffset(State.FOV * 2, State.FOV * 2)
	end
	if State.Enabled then
		local part, name = pickTarget(cam)
		State.TargetPos = part and part.Position or nil
		State.TargetText = part and (name .. " / " .. part.Name) or "-"
	else
		State.TargetPos, State.TargetText = nil, "-"
	end
	acc += dt
	if acc > .2 then
		acc = 0
		info.Text = string.format("target: %s\nrays %d · mine %d · redirected %d", State.TargetText, State.Seen, State.Mine, State.Redirected)
	end
end)

function G.__ArenaSA_Destroy()
	State.Dead, State.Enabled = true, false
	conn:Disconnect()
	gui:Destroy()
end
G.__ArenaSA = {Destroy = G.__ArenaSA_Destroy, State = State}
print("[ArenaSA] loaded. If 'mine' stays 0 while you shoot, set CONFIG.Debug = true and send me the console lines.")

-- ───────────── one-time source dump (so a fix needs no extra round trip) ─────────────
if CONFIG.DumpSource and type(G.decompile) == "function" and type(G.writefile) == "function" then
	task.spawn(function()
		local out = {}
		local want = {HitscanProjectile = true, GunEquipment = true}
		local done = {}
		local scripts = LP:FindFirstChild("PlayerScripts")
		for _, d in ipairs(scripts and scripts:GetDescendants() or {}) do
			if d:IsA("ModuleScript") and want[d.Name] and not done[d.Name] then
				done[d.Name] = true
				local result
				task.spawn(function()
					local ok, r = pcall(G.decompile, d)
					result = (ok and type(r) == "string") and r or false
				end)
				local t0 = os.clock()
				while result == nil and os.clock() - t0 < 20 do task.wait(.2) end
				out[#out + 1] = "\n--- " .. d:GetFullName() .. " ---\n" .. (result or "-- decompile failed or timed out")
			end
		end
		if #out > 0 then
			if type(G.makefolder) == "function" and type(G.isfolder) == "function" and not G.isfolder("Scout") then pcall(G.makefolder, "Scout") end
			if pcall(G.writefile, "Scout/ArenaSources.txt", table.concat(out, "\n")) then
				print("[ArenaSA] wrote Scout/ArenaSources.txt")
			end
		end
	end)
end
