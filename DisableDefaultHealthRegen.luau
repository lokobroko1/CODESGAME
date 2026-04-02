--[[
    +------------------------------------------------------------------------------+
    |              DISABLE DEFAULT HEALTH REGENERATION - SERVER                     |
    |                    Must be in ServerScriptService                             |
    |         FIXED: Respects Robux Double Health (MaxHealth > 100)                 |
    |         FIX V2: Longer wait for mobile, tracks MaxHealth changes              |
    |         FIX V2: Won't false-detect damage when MaxHealth changes              |
    +------------------------------------------------------------------------------+
]]

local Players = game:GetService("Players")

-- Configuration
local LOBBY_START_X = -75
local LOBBY_END_X = 75
local HEALTH_REGEN_RATE = 5 -- HP per second in lobby
local REGEN_DELAY_AFTER_DAMAGE = 2 -- seconds

-- Player data for tracking damage
local playerHealthData = {}

local function IsInLobby(character)
	if not character then return false end
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if not hrp then return false end

	local x = hrp.Position.X
	return x >= LOBBY_START_X and x <= LOBBY_END_X
end

local function SetupCharacter(player, character)
	-- Wait for humanoid
	local humanoid = character:WaitForChild("Humanoid", 10)
	if not humanoid then return end

	-- MOBILE FIX: Wait longer for the character to fully load on mobile
	-- The default Health script may not be added immediately on slower devices
	task.wait(0.3)

	-- CRITICAL: Remove the default Health script
	local healthScript = character:FindFirstChild("Health")
	if healthScript then
		healthScript:Destroy()
		print("[HealthSystem] ? Destroyed default Health script for " .. player.Name)
	end

	-- Also check for any script that might regenerate health
	for _, child in pairs(character:GetChildren()) do
		if child:IsA("Script") and child.Name == "Health" then
			child:Destroy()
			print("[HealthSystem] ? Destroyed additional Health script for " .. player.Name)
		end
	end

	-- Initialize player health tracking
	-- Track MaxHealth so we can distinguish MaxHealth changes from damage
	playerHealthData[player.UserId] = {
		lastHealth = humanoid.Health,
		lastMaxHealth = humanoid.MaxHealth,
		lastDamageTime = 0,
		lastRegenTime = tick()
	}

	-- Monitor for the Health script being re-added (can happen on mobile with delay)
	local childAddedConn
	childAddedConn = character.ChildAdded:Connect(function(child)
		if child.Name == "Health" and child:IsA("Script") then
			child:Destroy()
			print("[HealthSystem] ??? Blocked Health script re-add for " .. player.Name)
		end
	end)

	-- MOBILE FIX: Check again after a longer delay for mobile devices
	task.spawn(function()
		task.wait(1.0)
		if character and character.Parent then
			local lateHealthScript = character:FindFirstChild("Health")
			if lateHealthScript and lateHealthScript:IsA("Script") then
				lateHealthScript:Destroy()
				print("[HealthSystem] ??? Late-destroyed Health script for " .. player.Name .. " (mobile delay)")
			end
		end

		-- Check one more time even later (some mobile devices are very slow)
		task.wait(2.0)
		if character and character.Parent then
			local veryLateHealthScript = character:FindFirstChild("Health")
			if veryLateHealthScript and veryLateHealthScript:IsA("Script") then
				veryLateHealthScript:Destroy()
				print("[HealthSystem] ??? Very-late-destroyed Health script for " .. player.Name .. " (slow mobile)")
			end
		end
	end)

	-- Track damage - FIXED: Properly handle MaxHealth changes without false damage detection
	humanoid.HealthChanged:Connect(function(newHealth)
		local data = playerHealthData[player.UserId]
		if not data then return end

		local currentMaxHealth = humanoid.MaxHealth

		-- Check if MaxHealth changed since last update
		if currentMaxHealth ~= data.lastMaxHealth then
			-- MaxHealth changed (e.g., Double Health boost applied/removed)
			-- Do NOT count this as damage
			data.lastMaxHealth = currentMaxHealth
			data.lastHealth = newHealth
			return
		end

		-- If health decreased and it's not from a MaxHealth change, it's real damage
		if newHealth < data.lastHealth - 0.1 then
			data.lastDamageTime = tick()
		end

		data.lastHealth = newHealth
	end)

	-- Also track MaxHealth changes directly
	humanoid:GetPropertyChangedSignal("MaxHealth"):Connect(function()
		local data = playerHealthData[player.UserId]
		if not data then return end

		-- Update tracked MaxHealth so HealthChanged doesn't false-trigger
		data.lastMaxHealth = humanoid.MaxHealth
		-- Also update lastHealth to current health to prevent false damage on next tick
		data.lastHealth = humanoid.Health
	end)

	print("[HealthSystem] ? Setup complete for " .. player.Name)
end

local function OnPlayerAdded(player)
	-- Setup current character
	if player.Character then
		SetupCharacter(player, player.Character)
	end

	-- Setup future characters
	player.CharacterAdded:Connect(function(character)
		-- MOBILE FIX: Slightly longer delay for character to be fully ready
		task.wait(0.2)
		SetupCharacter(player, character)
	end)
end

local function OnPlayerRemoving(player)
	playerHealthData[player.UserId] = nil
end

-- Connect events
Players.PlayerAdded:Connect(OnPlayerAdded)
Players.PlayerRemoving:Connect(OnPlayerRemoving)

-- Setup existing players
for _, player in pairs(Players:GetPlayers()) do
	OnPlayerAdded(player)
end

-- Main regeneration loop - SERVER CONTROLLED
game:GetService("RunService").Heartbeat:Connect(function(dt)
	for _, player in pairs(Players:GetPlayers()) do
		local character = player.Character
		if not character then continue end

		local humanoid = character:FindFirstChild("Humanoid")
		if not humanoid or humanoid.Health <= 0 then continue end

		local data = playerHealthData[player.UserId]
		if not data then continue end

		-- Keep MaxHealth tracking in sync
		if data.lastMaxHealth ~= humanoid.MaxHealth then
			data.lastMaxHealth = humanoid.MaxHealth
			data.lastHealth = humanoid.Health
		end

		-- Check if player is in lobby
		local inLobby = IsInLobby(character)

		-- Check if enough time has passed since last damage
		local timeSinceDamage = tick() - data.lastDamageTime
		local canRegen = timeSinceDamage >= REGEN_DELAY_AFTER_DAMAGE

		-- Only regenerate if IN lobby and can regen
		-- NOTE: Use humanoid.MaxHealth (NOT hardcoded 100) to support Double Health boost
		if inLobby and canRegen and humanoid.Health < humanoid.MaxHealth then
			local regenAmount = HEALTH_REGEN_RATE * dt
			humanoid.Health = math.min(humanoid.Health + regenAmount, humanoid.MaxHealth)
			data.lastHealth = humanoid.Health -- Update to prevent false damage detection
		end
	end
end)

print("? [HealthSystem] V2 Server-side health regeneration control ACTIVE")
print("   - Default regen:  DISABLED")
print("   - Lobby regen: ENABLED (X: " .. LOBBY_START_X .. " to " .. LOBBY_END_X .. ")")
print("   - Double Health: SUPPORTED (respects MaxHealth > 100)")
print("   - Mobile Fix: Extended Health script removal, MaxHealth change tracking")