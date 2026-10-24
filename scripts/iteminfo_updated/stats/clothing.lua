-- Clothing: sanity from equipment (mirrors components/equippable.lua GetDapperness and the characters'
-- sanity.get_equippable_dappernessfn / no_moisture_penalty overrides), and who may equip an item.

local Combat = require "iteminfo_updated/stats/combat"

local Clothing = {}

local NO_MOISTURE_PENALTY = { wurt = true, wormwood = true }

-- King's Cane: its sanity drain follows its corruption (prefabs/king_cane.lua GetDappernessFn). Clients only get the
-- corruption as the level (0-3, the same thresholds) of its networked fx, which is a highlight child of the cane, or
-- of the player holding it (SetFxOwner; highlightchild.syncowner is networked).
local KING_CANE_DRAIN = { "CRAZINESS_TINY", "CRAZINESS_SMALL", "CRAZINESS_MED" }

local function KingCaneDapperness(item, owner)
	local inventory = owner.replica ~= nil and owner.replica.inventory or nil
	local held = inventory ~= nil and inventory:GetEquippedItem(EQUIPSLOTS.HANDS) == item
	for _, fx in ipairs((held and owner or item).highlightchildren or {}) do
		if fx.prefab == "king_cane_fx" and fx.level ~= nil then
			local drain = TUNING[KING_CANE_DRAIN[fx.level:value()] or ""]
			return type(drain) == "number" and drain or 0
		end
	end
	return nil -- fx not here (yet): the cached value
end

function Clothing.GetDapperness(item, equippable, owner)
	-- Hosts: exactly what components/sanity.lua Recalc uses
	local sanity = owner.components ~= nil and owner.components.sanity or nil
	local live_equippable = item.components ~= nil and item.components.equippable or nil
	if sanity ~= nil and live_equippable ~= nil then
		local ok, value = pcall(function()
			local dapperness = sanity.get_equippable_dappernessfn ~= nil and sanity.get_equippable_dappernessfn(owner, live_equippable)
				or live_equippable:GetDapperness(owner, sanity.no_moisture_penalty)
			return dapperness * (sanity.dapperness_mult or 1)
		end)
		if ok and type(value) == "number" then
			return value
		end
	end

	local dapperness = equippable.dapperness
	if item.prefab == "king_cane" then
		dapperness = KingCaneDapperness(item, owner) or dapperness
	end
	if equippable.flipdapperonmerms and owner:HasTag("merm") then
		dapperness = -dapperness
	end
	if not NO_MOISTURE_PENALTY[owner.prefab] and item.replica.inventoryitem ~= nil and item.replica.inventoryitem:IsWet() then
		dapperness = dapperness + TUNING.WET_ITEM_DAPPERNESS
	end

	-- (shadow items: only drains are resisted, prefabs/waxwell.lua / wanda.lua GetEquippableDapperness)
	if owner.prefab == "walter" then
		return equippable.is_magic_dapperness and dapperness or 0
	elseif owner.prefab == "waxwell" and item:HasTag("shadow_item") and dapperness < 0 then
		return dapperness * TUNING.WAXWELL_SHADOW_ITEM_RESISTANCE
	elseif owner.prefab == "wanda" and item:HasTag("shadow_item") and dapperness < 0 then
		local age = Combat.GetWandaAgeState(owner)
		return dapperness * ((age == "old" and TUNING.WANDA_SHADOW_RESISTANCE_OLD)
			or (age == "normal" and TUNING.WANDA_SHADOW_RESISTANCE_NORMAL)
			or TUNING.WANDA_SHADOW_RESISTANCE_YOUNG)
	end
	return dapperness
end

function Clothing.CanEquip(item, owner)
	local inventoryitem = item.replica.inventoryitem
	local tag = inventoryitem ~= nil and inventoryitem:GetEquipRestrictedTag() or nil
	return tag == nil or owner:HasTag(tag)
end

return Clothing
