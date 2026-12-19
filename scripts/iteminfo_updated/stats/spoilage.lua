-- Spoilage: how fast an item spoils where it is (mirrors components/perishable.lua Update), its freshness
-- and the time until stale / rotten.

local ItemState = require "iteminfo_updated/stats/itemstate"

local Spoilage = {}

local function FindInContainer(holder, tag)
	local container = holder.replica.container
	if container ~= nil and container.FindItem ~= nil then
		local ok, found = pcall(container.FindItem, container, function(v) return v:HasTag(tag) end)
		return ok and found ~= nil
	end
	return false
end

local function LightPreserverRate(holder)
	return FindInContainer(holder, "fulllighter") and 0 or TUNING.PERISH_MUSHROOM_LIGHT_MULT
end

-- Containers / owners with a server side "preserver" component, by prefab.
-- Return nil when the preserver doesn't affect this item (the game then falls back to 1).
local PRESERVERS =
{
	beargerfur_sack = function() return TUNING.BEARGERFUR_SACK_PRESERVER_RATE end,
	fish_box = function() return TUNING.FISH_BOX_PRESERVER_RATE end,
	saltbox = function() return TUNING.PERISH_SALTBOX_MULT end,
	seedpouch = function() return TUNING.SEEDPOUCH_PRESERVER_RATE end,
	alterguardianhat = function() return 0 end,
	alterguardianhatshard = function() return 0 end,
	pirate_stash = function() return 0 end,
	mushroom_light = LightPreserverRate,
	mushroom_light2 = LightPreserverRate,
	wurt = function(holder, item) return item:HasTag("fish") and TUNING.WURT_FISH_PRESERVER_RATE or nil end,
	-- These depend on server only state (sisturn skill, trawler lowered, WX modules): rate 1 unless active.
	sisturn = function() return nil end,
	ocean_trawler = function() return nil end,
	wx78 = function() return nil end,
	wx78_inventorycontainer = function() return nil end,
}

local function GetPreserverFn(holder)
	local fn = PRESERVERS[holder.prefab]
	if fn == nil and holder.prefab ~= nil and holder.prefab:find("lantern_post", 1, true) then
		fn = LightPreserverRate
	end
	return fn
end

local function GetAmbientTemperature(holder)
	-- Defined by components/temperatureoverrider.lua, which a client may never load (rawget: strict mode)
	local GetTemperatureAtXZ = rawget(_G, "GetTemperatureAtXZ")
	if holder ~= nil and not holder:HasTag("pocketdimension_container") and GetTemperatureAtXZ ~= nil and holder.Transform ~= nil then
		local x, y, z = holder.Transform:GetWorldPosition()
		local ok, temp = pcall(GetTemperatureAtXZ, x, z)
		if ok and type(temp) == "number" then
			return temp
		end
	end
	return TheWorld.state.temperature
end

-- Worn items that make the wearer's own inventory a fridge (heater.equippedheataffectsinventory, endothermic):
-- the Chilled Amulet (prefabs/amulet.lua blue). Clients can't see heaters, so they go by prefab.
local INVENTORY_COOLERS = { blueamulet = true }

-- Only game versions with the rewritten components/perishable.lua have this rule (DST mobile is older; its
-- CalcModifier_Internal, if any, is a stub from another file). Checked only while such an item is worn.
local function GameCoolsInventory()
	local ok, Perishable = pcall(require, "components/perishable")
	local fn = ok and type(Perishable) == "table" and Perishable.CalcModifier_Internal or nil
	local debug_lib = rawget(_G, "debug")
	if type(fn) ~= "function" or debug_lib == nil then
		return false
	end
	local info = debug_lib.getinfo(fn, "S")
	return info ~= nil and type(info.source) == "string" and info.source:find("components/perishable", 1, true) ~= nil
end

-- perishable.lua CalcModifier_Internal: does something the holder wears cool (true) or warm (false) its
-- inventory? nil when nothing does.
local function GetEquippedCooling(item, holder)
	local inventory = holder.components ~= nil and holder.components.inventory or nil
	if inventory ~= nil then
		local fridge = nil
		for _, v in pairs(inventory.equipslots) do
			local heater = v ~= item and v.components.heater or nil
			if heater ~= nil and heater.equippedheataffectsinventory then
				local heat, carriedmult = heater:GetEquippedHeat()
				if heat ~= nil then
					if heater:IsExothermic() then
						if heat * carriedmult > 0 then
							return false
						end
					elseif heater:IsEndothermic() and heat * carriedmult <= 0 then
						fridge = true
					end
				end
			end
		end
		return fridge
	end
	local replica = holder.replica.inventory
	local equips = replica ~= nil and replica.GetEquips ~= nil and replica:GetEquips() or nil
	if type(equips) == "table" then
		for _, v in pairs(equips) do
			if v ~= item and INVENTORY_COOLERS[v.prefab] then
				return GameCoolsInventory() or nil
			end
		end
	end
	return nil
end

-- Mirrors components/perishable.lua CalcModifier_Internal (rewritten in the Dec 2026 update)
function Spoilage.GetPerishModifier(item, holder)
	local perishable = item.components ~= nil and item.components.perishable or nil
	if perishable ~= nil and perishable.CalcModifier_Internal ~= nil then
		-- Hosts: the game's own formula
		local ok, rate = pcall(perishable.CalcModifier_Internal, perishable, holder, GetAmbientTemperature(holder or item))
		if ok and type(rate) == "number" then
			return rate
		end
	end

	local modifier = 1

	if holder ~= nil then
		local frozen = item:HasTag("frozen")
		local live_preserver = holder.components ~= nil and holder.components.preserver or nil
		local preserver = live_preserver ~= nil or GetPreserverFn(holder) ~= nil
		local fridge, checkequip
		if preserver then
			if live_preserver ~= nil then
				-- Hosts: the real component, exact for every container including new / modded ones
				local ok, rate = pcall(live_preserver.GetPerishRateMultiplier, live_preserver, item)
				modifier = ok and type(rate) == "number" and rate or modifier
			else
				modifier = GetPreserverFn(holder)(holder, item) or modifier
			end
			-- A preserver that cools like a fridge counts as one; one that warms ignores worn coolers
			-- (needs the holder's heater: hosts only)
			local heater = holder.components ~= nil and holder.components.heater or nil
			fridge = modifier <= TUNING.PERISH_FRIDGE_MULT and heater ~= nil and heater:IsEndothermic()
			checkequip = fridge or not (modifier > 0 and heater ~= nil and heater:IsExothermic())
		elseif holder:HasTag("fridge") then
			fridge = true
			checkequip = false
		else
			fridge = false
			checkequip = true
		end

		if checkequip then
			local cooling = GetEquippedCooling(item, holder)
			if cooling ~= nil then
				fridge = cooling
			end
		end

		if fridge then
			modifier = math.min(modifier,
				frozen and not holder:HasTag("nocool") and not holder:HasTag("lowcool") and
				TUNING.PERISH_COLD_FROZEN_MULT or
				TUNING.PERISH_FRIDGE_MULT)
		end

		if not preserver and checkequip then
			if holder:HasTag("foodpreserver") then
				modifier = math.min(modifier, TUNING.PERISH_FOOD_PRESERVER_MULT)
			elseif holder:HasTag("cage") and item:HasTag("small_livestock") then
				modifier = math.min(modifier, TUNING.PERISH_CAGE_MULT)
			end
		end

		if holder:HasTag("spoiler") then
			modifier = modifier * TUNING.PERISH_GROUND_MULT
		end
	else
		modifier = TUNING.PERISH_GROUND_MULT
	end

	if item.replica.inventoryitem ~= nil and item.replica.inventoryitem:IsWet() then
		modifier = modifier * TUNING.PERISH_WET_MULT
	end

	local temperature = GetAmbientTemperature(holder or item)
	if temperature < 0 then
		if item:HasTag("frozen") then
			modifier = math.min(modifier, TUNING.PERISH_COLD_FROZEN_MULT)
		else
			modifier = modifier * TUNING.PERISH_WINTER_MULT
		end
	end
	if temperature > TUNING.OVERHEAT_TEMP then
		modifier = modifier * TUNING.PERISH_SUMMER_MULT
	end

	return modifier * TUNING.PERISH_GLOBAL_MULT
end

-- Freshness (0-1), time until stale (nil once stale) and time until rotten
function Spoilage.Compute(item, data, holder)
	if data.perishable == nil then
		return nil
	end
	local perishtime = data.perishable.perishtime
	local modifier = Spoilage.GetPerishModifier(item, holder)
	local percent = ItemState.GetPerishPercent(item, modifier / perishtime)
	if percent == nil then
		return nil
	end
	local function TimeUntil(target)
		if modifier <= 0 then
			return math.huge
		end
		return math.max(0, (percent - target) * perishtime / modifier)
	end
	return percent, percent > TUNING.PERISH_FRESH and TimeUntil(TUNING.PERISH_FRESH) or nil, TimeUntil(0)
end

return Spoilage
