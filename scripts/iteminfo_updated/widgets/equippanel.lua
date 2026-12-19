-- Bottom right panel with the stats of the equipped items.
-- Blocks are right aligned and stacked bottom to top (hands, body, head), and only
-- rebuilt / re-laid out when something they display actually changed.

local Widget = require "widgets/widget"
local Image = require "widgets/image"
local NineSlice = require "widgets/nineslice"
local StatsView = require "iteminfo_updated/widgets/statsview"
local Stats = require "iteminfo_updated/stats"

local IIU = ITEMINFO_UPDATED
local CFG = IIU.config

local REFRESH_TIME = .2
local MINIMAP_GAP = 10 -- screen pixels between a minimap and the panel
local PROBE_OFFSET = 100 -- HUD units, for GetScreenFactor
local ICON_SIZE = 64
local CLASSIC = CFG.ui_style == "classic"
-- Classic uses the original panel's geometry (widgets/iteminfo_equip.lua: ImageSpacing 20, no padding;
-- iteminfo_equip_manager.lua: EQUIP_SPACING 10)
local ICON_GAP = CLASSIC and 20 or 12
local BLOCK_PADDING = CLASSIC and 0 or 6
local BLOCK_SPACING = CLASSIC and 10 or 12
local BACKPACK_CLEARANCE = 230 -- width of the side backpack widget, in HUD units

--------------------------------------------------------------------------

local EquipBlock = Class(Widget, function(self, equipslot, owner)
	Widget._ctor(self, "ItemInfoEquipBlock")
	self.equipslot = equipslot
	self.owner = owner
	self:SetClickable(false)

	if CFG.equip_background > 0 then
		-- Same framed panel as the tooltip (15px corners sit outside the NineSlice centre)
		self.bg = self:AddChild(NineSlice("images/iteminfo_panel.xml"))
		self.bg:SetTint(1, 1, 1, math.min(1, CFG.equip_background / .45))
	end
	self.icon = self:AddChild(Image())
	self.view = self:AddChild(StatsView(0, CFG.ui_style))

	self.item = nil
	self.image = nil
	self.signature = nil
	self.width = 0
	self.height = 0

	self:Hide()
end)

function EquipBlock:GetSize()
	return self.width, self.height
end

function EquipBlock:Layout()
	local view_w, view_h = self.view:GetSize()
	local content_w = ICON_SIZE + (view_w > 0 and ICON_GAP + view_w or 0)
	local content_h = math.max(ICON_SIZE, view_h)

	self.width = content_w + BLOCK_PADDING * 2
	self.height = content_h + BLOCK_PADDING * 2

	local left = -content_w / 2
	self.icon:SetPosition(left + ICON_SIZE / 2, 0)
	self.view:SetPosition(left + ICON_SIZE + ICON_GAP + view_w / 2, 0)
	if self.bg ~= nil then
		self.bg:SetSize(math.max(1, self.width - 30), math.max(1, self.height - 30))
	end
end

-- Returns true when the block's size or visibility changed
function EquipBlock:Refresh()
	local inventory = self.owner.replica.inventory
	local item = inventory ~= nil and inventory:GetEquippedItem(self.equipslot) or nil
	if item ~= nil and (not item:IsValid() or item.replica.inventoryitem == nil) then
		item = nil
	end

	local rows, signature = nil, ""
	if item ~= nil then
		rows, signature = Stats.GetRows(item, self.owner, self.owner, true)
	end

	-- Nothing to show: hide and forget everything, so re-equipping the same item rebuilds it
	-- The original panel showed every equipped item, even without stats (e.g. a backpack)
	if item == nil or (#rows == 0 and not CLASSIC) then
		local was_shown = self.shown
		self.item = nil
		self.image = nil
		self.signature = nil
		self.view:Clear()
		self:Hide()
		return was_shown
	end

	local changed = false

	local inventoryitem = item.replica.inventoryitem
	local atlas, image = inventoryitem:GetAtlas(), inventoryitem:GetImage()
	if item ~= self.item or image ~= self.image then
		self.item = item
		self.image = image
		if atlas ~= nil and image ~= nil then
			self.icon:SetTexture(atlas, image)
			self.icon:SetSize(ICON_SIZE, ICON_SIZE)
		end
	end

	if signature ~= self.signature then
		self.signature = signature
		local old_w, old_h = self.width, self.height
		self.view:SetRows(rows)
		self:Layout()
		changed = old_w ~= self.width or old_h ~= self.height
	end

	if not self.shown then
		self:Show()
		changed = true
	end

	return changed
end

--------------------------------------------------------------------------

local ItemInfoEquipPanel = Class(Widget, function(self, controls)
	Widget._ctor(self, "ItemInfoEquipPanel")
	self.controls = controls
	self.owner = controls.owner
	self:SetClickable(false)
	self:SetScale(CFG.equip_scale)
	self.scale_probe = self:AddChild(Widget("ItemInfoScaleProbe"))
	self.scale_probe:SetPosition(PROBE_OFFSET, 0, 0)

	self.base_x = -CFG.margin_h
	self.target_x = self.base_x
	self:SetPosition(self.base_x, CFG.margin_v, 0)

	self.blocks = {}
	local slots = {}
	if CFG.show_hands then
		table.insert(slots, EQUIPSLOTS.HANDS)
	end
	if CFG.show_body then
		table.insert(slots, EQUIPSLOTS.BODY)
		-- Extra slots added by mods (backpack, amulet...), shown with the body. Sorted so the
		-- order never changes. The beard slot (Wilson's skill) holds no stats.
		local extra = {}
		local seen = {}
		for _, slot in pairs(EQUIPSLOTS) do
			if type(slot) == "string" and not seen[slot] and slot ~= EQUIPSLOTS.HANDS and slot ~= EQUIPSLOTS.HEAD
				and slot ~= EQUIPSLOTS.BODY and slot ~= EQUIPSLOTS.BEARD then
				seen[slot] = true -- mods sometimes alias several names to one slot
				table.insert(extra, slot)
			end
		end
		table.sort(extra)
		for _, slot in ipairs(extra) do
			table.insert(slots, slot)
		end
	end
	if CFG.show_head then
		table.insert(slots, EQUIPSLOTS.HEAD)
	end
	for _, equipslot in ipairs(slots) do
		table.insert(self.blocks, self:AddChild(EquipBlock(equipslot, self.owner)))
	end

	self.timer = REFRESH_TIME
	if #self.blocks > 0 then
		self:StartUpdating()
	end
end)

function ItemInfoEquipPanel:Layout()
	local y = 0
	local width = 0
	for _, block in ipairs(self.blocks) do
		if block.shown then
			local w, h = block:GetSize()
			width = math.max(width, w)
			if CLASSIC then
				-- Exactly the original stacking (iteminfo_equip_manager.lua OnUpdate + iteminfo_equip.lua
				-- UpdateChildrenPos, which offset the content by the block position a second time):
				-- centered on the margin point, content centre at 2 * (y + h/2 * scale), y += h/2 + spacing * scale
				local scale = CFG.equip_scale
				block:SetPosition(0, 2 * (y + h / 2 * scale))
				y = y + h / 2 + BLOCK_SPACING * scale
			else
				-- Right aligned to the margin, stacked upward
				block:SetPosition(-w / 2, y + h / 2)
				y = y + h + BLOCK_SPACING
			end
		end
	end
	self.content_w, self.content_h = width, y
end

function ItemInfoEquipPanel:IsSideBackpackOpen()
	local inv = self.controls.inv
	if inv == nil or inv.integrated_backpack then
		return false
	end
	local inventory = self.owner.replica.inventory
	local overflow = inventory ~= nil and inventory:GetOverflowContainer() or nil
	return overflow ~= nil and overflow:IsOpenedBy(self.owner)
end

-- Minimap mods (Minimap HUD and its circular forks) add controls.minimap_small with a mapsize.
-- Returns how far up the panel must move so it sits above the minimap, or 0 when they don't overlap.
-- Screen pixels per HUD unit that GetScale() leaves out (the HUD roots' proportional scale mode): read from a
-- probe child at a known offset. 1 when it can't be measured.
function ItemInfoEquipPanel:GetScreenFactor()
	local probe = self.scale_probe
	if probe == nil or not probe.inst:IsValid() then
		return 1
	end
	local own = self:GetScale().x
	local factor = own > 0 and (probe:GetWorldPosition().x - self:GetWorldPosition().x) / (PROBE_OFFSET * own) or 0
	return factor > .01 and factor or 1
end

-- Screen rectangles (centre x, y, half width, half height) of the minimap mods on screen
function ItemInfoEquipPanel:GetMinimapRects(factor)
	local rects = {}
	local controls = self.controls
	-- Minimap HUD and its forks
	local small = controls.minimap_small
	if small ~= nil and small:IsVisible() and type(small.mapsize) == "table" then
		local pos, scale = small:GetWorldPosition(), small:GetScale()
		table.insert(rects, { pos.x, pos.y, (small.mapsize.w or 0) / 2 * scale.x * factor, (small.mapsize.h or 0) / 2 * scale.y * factor })
	end
	-- Round minimap HUD (a circle; its own screen scale includes the scale mode)
	local round = controls.rmh_map
	if round ~= nil and round:IsVisible() and round.user_visible ~= false and type(round.diameter) == "number" then
		local pos = round:GetWorldPosition()
		local ok, sx, sy = pcall(round.GetScreenScale, round, pos)
		if not ok or type(sx) ~= "number" or type(sy) ~= "number" then
			local scale = round:GetScale()
			sx, sy = scale.x * factor, scale.y * factor
		end
		table.insert(rects, { pos.x, pos.y, round.diameter / 2 * sx, round.diameter / 2 * sy })
	end
	return rects
end

function ItemInfoEquipPanel:GetMinimapOffset(x)
	local parent = self.parent
	if not CFG.avoid_minimap or parent == nil or (self.content_h or 0) <= 0 then
		return 0
	end
	local factor = self:GetScreenFactor()
	local rects = self:GetMinimapRects(factor)
	if #rects == 0 then
		return 0
	end
	local origin, ps = parent:GetWorldPosition(), parent:GetScale().y * factor
	-- Panel rectangle on screen at its normal place: right aligned at x, stacked up from margin_v
	local right = origin.x + x * ps
	local left = right - self.content_w * CFG.equip_scale * ps
	local bottom = origin.y + CFG.margin_v * ps
	local top = bottom + self.content_h * CFG.equip_scale * ps
	local lift = 0
	for _, r in ipairs(rects) do
		local cx, cy, hw, hh = r[1], r[2], r[3], r[4]
		if not (cx + hw < left or cx - hw > right or cy + hh < bottom or cy - hh > top) then
			lift = math.max(lift, (cy + hh + MINIMAP_GAP - bottom) / ps)
		end
	end
	return lift
end

function ItemInfoEquipPanel:UpdateBackpackOffset()
	local x = self.base_x
	if CFG.avoid_backpack and self:IsSideBackpackOpen() then
		x = math.min(x, -BACKPACK_CLEARANCE)
	end
	local y = CFG.margin_v + self:GetMinimapOffset(x)
	if x ~= self.target_x or math.abs(y - (self.target_y or CFG.margin_v)) > 1 then
		self.target_x, self.target_y = x, y
		local pos = self:GetPosition()
		self:CancelMoveTo()
		self:MoveTo(pos, Vector3(x, y, 0), .15)
	end
end

function ItemInfoEquipPanel:DoUpdate(dt)
	if not IIU.enabled then
		if self.shown then
			self:Hide()
		end
		return
	elseif not self.shown then
		self:Show()
		self.timer = REFRESH_TIME
	end

	self.timer = self.timer + dt
	if self.timer < REFRESH_TIME then
		return
	end
	self.timer = 0

	local changed = false
	for _, block in ipairs(self.blocks) do
		if block:Refresh() then
			changed = true
		end
	end
	if changed then
		self:Layout()
	end

	self:UpdateBackpackOffset()
end

-- An error here must never crash the game: log it once, hide, and try again next refresh
function ItemInfoEquipPanel:OnUpdate(dt)
	if self.retry_time ~= nil then
		if GetTime() < self.retry_time then
			return
		end
		self.retry_time = nil
	end
	local ok, err = pcall(self.DoUpdate, self, dt)
	if not ok then
		if not self.failed then
			self.failed = true
			print("[Item Info Reworked] Equipped panel error: "..tostring(err))
		end
		self.timer = 0
		self.retry_time = GetTime() + 5
		pcall(self.Hide, self)
	end
end

return ItemInfoEquipPanel
