-- SpecAlias: name your Primary/Secondary talent specs and give each an on-screen icon.
local ADDON = ...
local LABELS = { "Primary", "Secondary" }
local QUESTION_MARK = "Interface\\Icons\\INV_Misc_QuestionMark"
local db, display, category
local panel, rows, picker, colorSwatch
local sliders, checks, layoutRows, ruleDropdowns = {}, {}, {}, {}

-- Content the wrong-spec glow can watch, keyed by IsInInstance()'s instance type.
local CONTENT = {
	{ key = "party", name = "Dungeons" },
	{ key = "raid", name = "Raids" },
	{ key = "pvp", name = "Battlegrounds" },
	{ key = "arena", name = "Arenas" },
	{ key = "none", name = "Open world" },
}

local function activeGroup()
	local SI = C_SpecializationInfo
	return SI and SI.GetActiveSpecGroup and SI.GetActiveSpecGroup() or 1
end

-- Macro icon lists give file IDs; a typed name like "spell_holy_holybolt" lives in Interface\Icons.
local function texturePath(icon)
	if type(icon) == "string" and not icon:find("[\\/]") then return "Interface\\Icons\\" .. icon end
	return icon
end

local function specName(group)
	return db.names[group] or LABELS[group]
end

-- True when the glow is on and where you are calls for the other spec.
local function wrongSpec()
	if not db.glow then return false end
	local _, instanceType = IsInInstance()
	local wanted = db.glowRules[instanceType or "none"]
	return wanted ~= nil and wanted ~= activeGroup()
end

-- Talent panel tabs ----------------------------------------------------------

-- WoW Forever's talents page (Blizzard_PlayerSpells) has its own dual-spec tab row.
local function tabSystem()
	local talents = PlayerSpellsFrame and PlayerSpellsFrame.TalentsFrame
	return talents and talents.TabSystem
end

local function refreshTabs()
	local ts = tabSystem()
	if not ts then return end
	local tabs = {}
	for i, child in ipairs({ ts:GetChildren() }) do
		if child:IsObjectType("Button") and child.Text then
			child.specAliasOrder = child.tabID or i
			tabs[#tabs + 1] = child
		end
	end
	table.sort(tabs, function(a, b) return a.specAliasOrder < b.specAliasOrder end)

	for group = 1, 2 do
		local tab = tabs[group]
		if tab then
			-- Remember Blizzard's own label and width so clearing a name restores them.
			tab.specAliasLabel = tab.specAliasLabel or tab.Text:GetText()
			tab.specAliasWidth = tab.specAliasWidth or tab:GetWidth()
			tab.Text:SetText(db.names[group] or tab.specAliasLabel)
			tab:SetWidth(math.max(tab.specAliasWidth, tab.Text:GetStringWidth() + 24))
		end
	end
	if ts.Layout then ts:Layout() end
end

-- On-screen icon -------------------------------------------------------------

local function savePosition()
	local point, _, relPoint, x, y = display:GetPoint()
	db.iconPoint = { point, relPoint, x, y }
end

-- Textures can't round their corners, and masks can only cut (intersect), so a
-- rounded rectangle is drawn as a horizontal band, a vertical band and four
-- corner pieces, each corner masked to a quarter circle.
local CIRCLE_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local ICON_CROP = 0.07 -- trims the border baked into most game icons

local function newShape(layer, crop)
	local shape = { crop = crop or 0, pieces = {}, masks = {} }
	for i = 1, 6 do
		local piece = display:CreateTexture(nil, layer)
		if piece.SetSnapToPixelGrid then
			piece:SetSnapToPixelGrid(false)
			piece:SetTexelSnappingBias(0)
		end
		shape.pieces[i] = piece
		if i > 2 then
			local mask = display:CreateMaskTexture()
			mask:SetTexture(CIRCLE_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
			piece:AddMaskTexture(mask)
			shape.masks[i - 2] = mask
		end
	end
	return shape
end

-- Lays the shape over the icon's square grown by outset on every side.
local function layoutShape(shape, size, outset, radius)
	local left, top = outset, outset
	local w, h = size + 2 * outset, size + 2 * outset
	local r = math.min(radius, w / 2, h / 2)
	local span = 1 - 2 * shape.crop
	local function place(region, x, y, pw, ph, withCoords)
		region:ClearAllPoints()
		region:SetPoint("TOPLEFT", display, "TOPLEFT", x - left, top - y)
		region:SetSize(math.max(pw, 0.01), math.max(ph, 0.01))
		if withCoords then
			region:SetTexCoord(shape.crop + x / w * span, shape.crop + (x + pw) / w * span,
				shape.crop + y / h * span, shape.crop + (y + ph) / h * span)
		end
	end
	local rounded = r >= 0.5
	local p = shape.pieces
	place(p[1], 0, rounded and r or 0, w, rounded and h - 2 * r or h, true)
	place(p[2], r, 0, w - 2 * r, h, true)
	p[1]:SetShown(h - 2 * r >= 0.5 or not rounded)
	p[2]:SetShown(rounded and w - 2 * r >= 0.5)
	for i, corner in ipairs({ { 0, 0 }, { 1, 0 }, { 0, 1 }, { 1, 1 } }) do
		local cx, cy = corner[1], corner[2]
		place(p[i + 2], cx * (w - r), cy * (h - r), r, r, true)
		place(shape.masks[i], cx * (w - 2 * r), cy * (h - 2 * r), 2 * r, 2 * r)
		p[i + 2]:SetShown(rounded)
	end
end

local function fillShape(shape, texture, r, g, b, a)
	for _, piece in ipairs(shape.pieces) do
		if texture then piece:SetTexture(texture) else piece:SetColorTexture(r, g, b, a) end
	end
end

-- Each style says which controls apply: sized uses the thickness, tinted the
-- color; a shape fixes the icon's shape (and hides Rounding).
--
-- Game art is fitted round the icon, in icon sizes: art is the texture's size,
-- x/y its middle's offset from the icon's middle, outer the width of its
-- visible outer edge (where the wrong-spec glow starts). Edge borders are drawn
-- by a backdrop: edge is its edge size, inset how far it sits outside the icon.
-- Fits come from how other Forever addons place the same art.
local BORDER_STYLES = {
	{ key = "none", name = "None" },
	{ key = "solid", name = "Solid", sized = true, tinted = true },
	-- LibDBIcon's layout: a 53px ring over a 20px icon inset by (7, -5).
	{ key = "ring", name = "Minimap ring", shape = "circle", file = "Interface\\Minimap\\MiniMap-TrackingBorder",
		art = 53 / 20, x = 0.475, y = -0.575, outer = 1.45 },
	{ key = "portrait", name = "Portrait frame", shape = "circle",
		atlas = "ui-frame-genericplayerchoice-portrait-border", art = 1, outer = 1 },
	{ key = "badge", name = "Badge ring", shape = "circle", atlas = "AutoQuest-badgeborder", art = 24 / 22, outer = 24 / 22 },
	{ key = "faction", name = "Faction ring", shape = "circle", atlas = "Map_Faction_Ring",
		art = 71 / 60, y = -2 / 60, outer = 71 / 60 },
	{ key = "select", name = "Selection ring", shape = "circle", atlas = "charactercreate-ring-select", art = 1.5, outer = 1.35 },
	-- The action button's slot: 66px over a 36px button, one unit down; 37 of its 64px show.
	{ key = "slot", name = "Action slot", shape = "square", file = "Interface\\Buttons\\UI-Quickslot2",
		art = 66 / 36, y = -1 / 36, outer = 37 / 64 * 66 / 36 },
	{ key = "spell", name = "Spell border", shape = "square", atlas = "Adventures-Spell-Border", art = 1.14, outer = 1.14 },
	{ key = "thin", name = "Thin frame", shape = "square", atlas = "communities-create-avatar-border-hover", art = 1.05, outer = 1.05 },
	{ key = "thick", name = "Thick frame", shape = "square", atlas = "communities-create-avatar-border-selected", art = 1.08, outer = 1.08 },
	{ key = "tooltip", name = "Tooltip edge", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edge = 0.4, inset = 0.08 },
	{ key = "goldDialog", name = "Dialog edge (gold)", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border", edge = 0.6, inset = 0.17 },
	{ key = "dialog", name = "Dialog edge", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", edge = 0.6, inset = 0.17 },
}

-- Some atlases are only known from the retail and classic clients, so styles
-- whose atlas this client lacks aren't offered.
local function available(style)
	if not style.atlas then return true end
	return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(style.atlas) ~= nil
end

local function borderStyle()
	for _, style in ipairs(BORDER_STYLES) do
		if style.key == db.borderStyle and available(style) then return style end
	end
	return BORDER_STYLES[1]
end

local function isRound(style)
	return style.shape == "circle" or (not style.shape and db.rounding >= 100)
end

local function setArt(texture, style)
	if style.atlas then
		texture:SetAtlas(style.atlas, false)
	else
		texture:SetTexture(style.file)
		texture:SetTexCoord(0, 1, 0, 1) -- an atlas set before leaves its crop
	end
end

local function placeArt(texture, style, size)
	texture:SetSize(size * style.art, size * style.art)
	texture:ClearAllPoints()
	texture:SetPoint("CENTER", display, "CENTER", size * (style.x or 0), size * (style.y or 0))
end

local function drawIcon(size)
	local style = borderStyle()
	local icon = db.icons[activeGroup()]
	local rounding = style.shape == "circle" and 100 or style.shape == "square" and 0 or db.rounding
	local radius = rounding / 100 * size / 2
	fillShape(display.icon, texturePath(icon) or QUESTION_MARK)
	layoutShape(display.icon, size, 0, radius)

	-- The solid border is a plate behind the icon, larger by the thickness all round.
	local solid = style.key == "solid"
	for _, piece in ipairs(display.border.pieces) do
		if not solid then piece:Hide() end
	end
	if solid then
		local t, c = db.borderSize, db.borderColor
		fillShape(display.border, nil, c.r, c.g, c.b, c.a)
		layoutShape(display.border, size, t, radius > 0 and radius + t or 0)
	end

	local hasArt = style.art ~= nil
	display.art:SetShown(hasArt)
	if hasArt then
		setArt(display.art, style)
		placeArt(display.art, style, size)
	end

	local edged = style.edgeFile ~= nil
	display.edge:SetShown(edged)
	if edged then
		local inset = size * style.inset
		display.edge:ClearAllPoints()
		display.edge:SetPoint("TOPLEFT", -inset, inset)
		display.edge:SetPoint("BOTTOMRIGHT", inset, -inset)
		display.edge:SetBackdrop({ edgeFile = style.edgeFile, edgeSize = math.max(4, size * style.edge) })
	end

	-- The border's visible outer edge, where the wrong-spec glow starts.
	local outer = size
	if solid then outer = size + 2 * db.borderSize
	elseif hasArt then outer = size * style.outer
	elseif edged then outer = size * (1 + 2 * style.inset) end

	-- Blizzard sizes the proc glow 1.4x the button (the highlight texture 62/36).
	local spread = display.alert.proc and 1.4 or 62 / 36
	display.alert:SetSize(outer * spread, outer * spread)
	-- Round glow: the border art lit up in gold, and circles behind it that
	-- reach past its outer edge.
	for _, artGlow in ipairs(display.artGlow) do
		if hasArt then
			setArt(artGlow, style)
			artGlow:SetBlendMode("ADD")
			artGlow:SetVertexColor(1, 0.82, 0.4)
			placeArt(artGlow, style, size)
		end
	end
	for i, halo in ipairs(display.halo) do
		local across = outer + size * 0.08 * i
		halo:SetSize(across, across)
		halo:SetPoint("CENTER")
	end
end

local function updateDisplay()
	local p = db.iconPoint or { "CENTER", "CENTER", 0, 150 }
	display:ClearAllPoints()
	display:SetPoint(p[1], UIParent, p[2], p[3], p[4])
	display:SetSize(db.iconSize, db.iconSize)
	drawIcon(db.iconSize)
	local icon = db.icons[activeGroup()]
	-- Unlocked, it shows even without an icon so it can be placed.
	display:EnableMouse(not db.locked)
	if db.locked then display:EnableKeyboard(false) end
	display.unlocked:SetShown(not db.locked)
	display.grip:SetShown(not db.locked)
	local glowing = wrongSpec()
	-- Blizzard's proc glow is square art, so a round icon gets its own glow.
	local style = borderStyle()
	local round = isRound(style)
	local halo = glowing and round
	for _, part in ipairs(display.roundGlow) do
		-- The gold copy lights up the border art, so it needs art under it.
		part:SetShown(halo and (style.art ~= nil or not part.art))
		if halo ~= part.pulse:IsPlaying() then
			if halo then part.pulse:Play() else part.pulse:Stop() end
		end
	end
	local proc = glowing and not round
	local alert = display.alert
	if proc and not alert:IsShown() then
		alert:Show()
		if alert.proc then
			alert.ProcStartAnim:Play() -- the burst, then the loop follows
			alert.looping = true
		end
	elseif not proc and alert:IsShown() then
		if alert.proc then
			alert.looping = nil
			alert.ProcStartAnim:Stop()
			alert.ProcLoop:Stop()
		end
		alert:Hide()
	end
	-- Shown without an icon when unlocked (to place it) or glowing (to warn).
	display:SetShown(db.showIcon and (icon ~= nil or not db.locked or glowing))
end

local NUDGE = { UP = { 0, 1 }, DOWN = { 0, -1 }, LEFT = { -1, 0 }, RIGHT = { 1, 0 } }

-- Arrow keys nudge the icon while the mouse is over it (unlocked only, since a
-- locked icon ignores the mouse). Other keys pass through to the game.
local function nudge(self, key)
	local step = NUDGE[key]
	-- Changing key propagation is blocked in combat, so the keyboard is never taken then.
	self:SetPropagateKeyboardInput(not step)
	if not step then return end
	if not db.iconPoint then savePosition() end
	local distance = IsShiftKeyDown() and 10 or 1
	db.iconPoint[3] = db.iconPoint[3] + step[1] * distance
	db.iconPoint[4] = db.iconPoint[4] + step[2] * distance
	updateDisplay()
end

local function createDisplay()
	display = CreateFrame("Frame", nil, UIParent)
	display:SetClampedToScreen(true)
	display:SetMovable(true)
	display:SetResizable(true)
	if display.SetResizeBounds then display:SetResizeBounds(16, 16, 256, 256) end
	display:RegisterForDrag("LeftButton")
	display:SetScript("OnDragStart", function(self) self:StartMoving() end)
	display:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		savePosition()
	end)
	display:SetScript("OnEnter", function(self)
		if not InCombatLockdown() then self:EnableKeyboard(true) end
	end)
	display:SetScript("OnLeave", function(self) self:EnableKeyboard(false) end)
	display:SetScript("OnKeyDown", nudge)

	display.icon = newShape("ARTWORK", ICON_CROP)
	display.border = newShape("BACKGROUND")
	-- Border art (ring, frames) over the icon's edge; edge borders on a backdrop.
	display.art = display:CreateTexture(nil, "OVERLAY", nil, 1)
	display.edge = CreateFrame("Frame", nil, display, "BackdropTemplate")
	display.edge:SetFrameLevel(display:GetFrameLevel() + 1)
	-- Wrong-spec warning: Blizzard's spell proc glow, as on an action button.
	local made, alert = pcall(CreateFrame, "Frame", nil, display, "ActionButtonSpellAlertTemplate")
	if made and alert and type(alert.ProcStartAnim) == "table" and type(alert.ProcLoop) == "table" then
		alert.proc = true
		-- Forever's template doesn't stop its loop as it hides (updateDisplay
		-- does), so it's restarted when shown again with the icon.
		alert:HookScript("OnShow", function(self)
			if self.looping then self.ProcLoop:Play() end
		end)
	else
		-- Without the template: the action button's yellow highlight, pulsing.
		if made and alert and alert.Hide then alert:Hide() end
		alert = CreateFrame("Frame", nil, display)
		local glow = alert:CreateTexture(nil, "OVERLAY")
		glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
		glow:SetBlendMode("ADD")
		glow:SetAllPoints()
		local pulse = alert:CreateAnimationGroup()
		pulse:SetLooping("BOUNCE")
		local fade = pulse:CreateAnimation("Alpha")
		fade:SetFromAlpha(1)
		fade:SetToAlpha(0.3)
		fade:SetDuration(0.6)
		alert:SetScript("OnShow", function() pulse:Play() end)
		alert:SetScript("OnHide", function() pulse:Stop() end)
	end
	alert:SetPoint("CENTER")
	alert:SetFrameLevel(display:GetFrameLevel() + 3)
	alert:Hide()
	display.alert = alert

	-- Round icons: the border art lit up in gold (drawn three times, since
	-- light added to dark metal is faint; drawIcon sets its art), over a halo
	-- of centered gold circles behind the icon that brightens toward it. All
	-- pulse together.
	display.roundGlow = {}
	local function roundPart(layer, sublevel, art)
		local part = display:CreateTexture(nil, layer, nil, sublevel)
		if art then
			part.art = true
		else
			part:SetColorTexture(1, 0.82, 0.4, 0.3)
			local mask = display:CreateMaskTexture()
			mask:SetTexture(CIRCLE_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
			mask:SetAllPoints(part)
			part:AddMaskTexture(mask)
		end
		part:SetBlendMode("ADD")
		part:Hide()
		part.pulse = part:CreateAnimationGroup()
		part.pulse:SetLooping("BOUNCE")
		local fade = part.pulse:CreateAnimation("Alpha")
		fade:SetFromAlpha(1)
		fade:SetToAlpha(0.35)
		fade:SetDuration(0.5)
		display.roundGlow[#display.roundGlow + 1] = part
		return part
	end
	display.artGlow, display.halo = {}, {}
	for i = 1, 3 do
		display.artGlow[i] = roundPart("OVERLAY", 3, true)
		display.halo[i] = roundPart("BACKGROUND", -8)
	end
	-- Follows the corner grip live while sizing.
	display:SetScript("OnSizeChanged", function(_, w, h) drawIcon(math.min(w, h)) end)
	display.unlocked = display:CreateTexture(nil, "OVERLAY")
	display.unlocked:SetAllPoints()
	display.unlocked:SetColorTexture(0, 1, 0, 0.25)

	local grip = CreateFrame("Button", nil, display)
	grip:SetSize(16, 16)
	grip:SetPoint("BOTTOMRIGHT")
	grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
	grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
	grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
	grip:SetScript("OnMouseDown", function() display:StartSizing("BOTTOMRIGHT") end)
	grip:SetScript("OnMouseUp", function()
		display:StopMovingOrSizing()
		db.iconSize = math.floor(math.min(display:GetSize()) + 0.5)
		savePosition()
		updateDisplay()
		if sliders.iconSize then sliders.iconSize:SetValue(db.iconSize) end
	end)
	display.grip = grip
end

-- Settings -------------------------------------------------------------------

local function updatePanel()
	if not panel then return end
	for group, row in ipairs(rows) do
		local icon = db.icons[group]
		row.name:SetText(db.names[group] or "")
		row.icon.texture:SetTexture(texturePath(icon) or QUESTION_MARK)
		row.icon.texture:SetDesaturated(icon == nil)
		row.clear:SetEnabled(icon ~= nil)
	end
	for key, slider in pairs(sliders) do
		slider:SetValue(db[key])
		slider.value:SetText(db[key] .. slider.suffix)
	end
	for _, entry in ipairs(checks) do entry.check:SetChecked(entry.get()) end
	local c = db.borderColor
	colorSwatch.color:SetColorTexture(c.r, c.g, c.b, c.a)
	-- Refresh the shown choice, which may be a spec that was just renamed.
	for _, dropdown in ipairs(ruleDropdowns) do dropdown:GenerateMenu() end

	-- Stack the rows below Size, hiding the ones that don't apply.
	local style = borderStyle()
	local y = -324
	for _, row in ipairs(layoutRows) do
		local shown = not row.visible or row.visible(style) == true
		row.frame:SetShown(shown)
		if shown then
			row.frame:SetPoint("TOPLEFT", 0, y)
			y = y - 32
		end
	end
end

local function setName(group, name)
	name = strtrim(name or "")
	db.names[group] = name ~= "" and name or nil
	refreshTabs()
	updatePanel()
end

local function setIcon(group, icon)
	db.icons[group] = icon
	updateDisplay()
	updatePanel()
end

-- Icon picker ----------------------------------------------------------------

local COLS, ROWS, CELL = 10, 6, 36
local ICONS_URL = "https://www.wowhead.com/forever/icons"
local icons, pickerGroup, pickerRow = nil, 1, 0

-- Built lazily: the game's icon lists are large and only needed while picking.
local function iconList()
	if not icons then
		icons = {}
		for _, fill in ipairs({ "GetLooseMacroIcons", "GetMacroIcons", "GetLooseMacroItemIcons", "GetMacroItemIcons" }) do
			if _G[fill] then _G[fill](icons) end
		end
	end
	return icons
end

local function renderPicker()
	local list = iconList()
	local lastRow = math.max(0, math.ceil(#list / COLS) - ROWS)
	pickerRow = math.max(0, math.min(pickerRow, lastRow))
	for i, cell in ipairs(picker.cells) do
		local icon = list[pickerRow * COLS + i]
		cell.icon = icon
		cell.texture:SetTexture(icon and texturePath(icon))
		cell:SetShown(icon ~= nil)
	end
	picker.position:SetFormattedText("%d / %d", pickerRow + 1, lastRow + 1)
end

local function pageButton(text, step)
	local button = CreateFrame("Button", nil, picker, "UIPanelButtonTemplate")
	button:SetSize(28, 22)
	button:SetText(text)
	button:SetScript("OnClick", function()
		pickerRow = pickerRow + step
		renderPicker()
	end)
	return button
end

local function createPicker()
	picker = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
	picker:SetSize(COLS * CELL + 24, ROWS * CELL + 120)
	picker:SetPoint("CENTER")
	picker:SetFrameStrata("FULLSCREEN_DIALOG")
	picker:SetToplevel(true)
	picker:EnableMouse(true)
	picker:SetBackdrop({
		bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
		edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
		edgeSize = 16,
		insets = { left = 4, right = 4, top = 4, bottom = 4 },
	})
	picker:SetBackdropColor(0, 0, 0, 0.95)
	picker:EnableMouseWheel(true)
	picker:SetScript("OnMouseWheel", function(_, delta)
		pickerRow = pickerRow - delta
		renderPicker()
	end)

	picker.title = picker:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	picker.title:SetPoint("TOPLEFT", 12, -12)
	CreateFrame("Button", nil, picker, "UIPanelCloseButton"):SetPoint("TOPRIGHT")

	picker.cells = {}
	for i = 1, COLS * ROWS do
		local cell = CreateFrame("Button", nil, picker)
		cell:SetSize(CELL - 4, CELL - 4)
		cell:SetPoint("TOPLEFT", 12 + (i - 1) % COLS * CELL, -34 - math.floor((i - 1) / COLS) * CELL)
		cell.texture = cell:CreateTexture(nil, "ARTWORK")
		cell.texture:SetAllPoints()
		cell:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
		cell:SetScript("OnClick", function(self)
			setIcon(pickerGroup, self.icon)
			picker:Hide()
		end)
		picker.cells[i] = cell
	end

	local bottom = -42 - ROWS * CELL
	local prev = pageButton("<", -ROWS)
	prev:SetPoint("TOPLEFT", 12, bottom)
	picker.position = picker:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	picker.position:SetPoint("LEFT", prev, "RIGHT", 8, 0)
	pageButton(">", ROWS):SetPoint("LEFT", picker.position, "RIGHT", 8, 0)

	local custom = CreateFrame("EditBox", nil, picker, "InputBoxTemplate")
	custom:SetSize(140, 22)
	custom:SetAutoFocus(false)
	custom:SetPoint("TOPRIGHT", -14, bottom)
	custom:SetScript("OnEnterPressed", function(self)
		local text = strtrim(self:GetText())
		if text ~= "" then
			setIcon(pickerGroup, tonumber(text) or text)
			picker:Hide()
		end
		self:SetText("")
		self:ClearFocus()
	end)
	custom:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	local customLabel = picker:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	customLabel:SetPoint("RIGHT", custom, "LEFT", -10, 0)
	customLabel:SetText("ID or name:")

	-- Addons can't open a browser, so the link is a read-only box to copy from.
	local link = CreateFrame("EditBox", nil, picker, "InputBoxTemplate")
	link:SetSize(240, 22)
	link:SetAutoFocus(false)
	link:SetPoint("TOPRIGHT", -14, bottom - 28)
	link:SetScript("OnShow", function(self) self:SetText(ICONS_URL) end)
	link:SetScript("OnTextChanged", function(self, userInput)
		if userInput then
			self:SetText(ICONS_URL)
			self:HighlightText()
		end
	end)
	link:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
	link:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	link:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	link:SetText(ICONS_URL)
	local linkLabel = picker:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	linkLabel:SetPoint("RIGHT", link, "LEFT", -10, 0)
	linkLabel:SetText("Browse icons (copy):")
	picker:Hide()
end

local function openPicker(group)
	if not picker then createPicker() end
	pickerGroup = group
	picker.title:SetFormattedText("Choose an icon for your %s spec", LABELS[group])
	picker:Show()
	renderPicker()
end

local function createPanel()
	panel = CreateFrame("Frame")
	panel.name = "SpecAlias"

	local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText("SpecAlias")
	local about = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	about:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
	about:SetText("Names replace the Primary and Secondary tab labels on the talent panel. Leave a name empty to keep the original.")

	rows = {}
	for group, label in ipairs(LABELS) do
		local y = -60 - group * 44
		local text = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		text:SetPoint("TOPLEFT", 16, y - 6)
		text:SetText(label)

		local name = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
		name:SetSize(180, 24)
		name:SetAutoFocus(false)
		name:SetMaxLetters(32)
		name:SetPoint("TOPLEFT", 110, y)
		name:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
		name:SetScript("OnEscapePressed", function(self)
			self:SetText(db.names[group] or "")
			self:ClearFocus()
		end)
		name:HookScript("OnEditFocusLost", function(self) setName(group, self:GetText()) end)

		local icon = CreateFrame("Button", nil, panel)
		icon:SetSize(32, 32)
		icon:SetPoint("LEFT", name, "RIGHT", 16, 0)
		icon.texture = icon:CreateTexture(nil, "ARTWORK")
		icon.texture:SetAllPoints()
		icon:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
		icon:SetScript("OnClick", function() openPicker(group) end)
		icon:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText("Choose icon")
			GameTooltip:Show()
		end)
		icon:SetScript("OnLeave", GameTooltip_Hide)

		local clear = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
		clear:SetSize(80, 22)
		clear:SetText("No icon")
		clear:SetPoint("LEFT", icon, "RIGHT", 8, 0)
		clear:SetScript("OnClick", function() setIcon(group, nil) end)

		rows[group] = { name = name, icon = icon, clear = clear }
	end

	local header = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	header:SetPoint("TOPLEFT", 16, -210)
	header:SetText("On-screen icon")
	local hint = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	hint:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -6)
	hint:SetText("Shows your active spec's icon. Unlock it to drag it, and resize it from its corner.")

	local function label(parent, text, x, y)
		local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		fs:SetPoint("TOPLEFT", x, y)
		fs:SetText(text)
		return fs
	end

	-- Rows below Size are stacked by updatePanel, which skips those that don't
	-- apply (unused by the border style, or glow options while it's off).
	-- visible(style) decides; no visible = always.
	local function newRow(visible)
		local row = CreateFrame("Frame", nil, panel)
		row:SetSize(600, 28)
		layoutRows[#layoutRows + 1] = { frame = row, visible = visible }
		return row
	end

	local function makeCheck(parent, text, x, y, get, set)
		local check = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
		check:SetPoint("TOPLEFT", x, y)
		check:SetScript("OnClick", function(self)
			set(self:GetChecked())
			updateDisplay()
			updatePanel()
		end)
		local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		fs:SetPoint("LEFT", check, "RIGHT", 2, 0)
		fs:SetText(text)
		checks[#checks + 1] = { check = check, get = get }
		return fs
	end

	local function makeSlider(parent, y, text, key, min, max, suffix)
		label(parent, text, 16, y)
		local slider = CreateFrame("Slider", nil, parent)
		slider:EnableMouse(true)
		slider:SetOrientation("HORIZONTAL")
		slider:SetSize(200, 16)
		slider:SetPoint("TOPLEFT", 110, y + 2)
		slider:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
		local track = slider:CreateTexture(nil, "BACKGROUND")
		track:SetColorTexture(0, 0, 0, 0.6)
		track:SetPoint("LEFT")
		track:SetPoint("RIGHT")
		track:SetHeight(6)
		slider:SetMinMaxValues(min, max)
		slider:SetValueStep(1)
		slider:SetObeyStepOnDrag(true)
		slider.suffix = suffix or ""
		slider.value = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		slider.value:SetPoint("LEFT", slider, "RIGHT", 10, 0)
		slider:SetScript("OnValueChanged", function(self, value)
			value = math.floor(value + 0.5)
			self.value:SetText(value .. self.suffix)
			if value ~= db[key] then
				db[key] = value
				updateDisplay()
			end
		end)
		sliders[key] = slider
	end

	makeCheck(panel, "Show on-screen icon", 12, -248, function() return db.showIcon end, function(v) db.showIcon = v end)
	makeCheck(panel, "Lock position and size", 250, -248, function() return db.locked end, function(v) db.locked = v end)
	makeSlider(panel, -292, "Size", "iconSize", 16, 256)

	local styleRow = newRow()
	label(styleRow, "Border style", 16, -6)
	local styleDropdown = CreateFrame("DropdownButton", nil, styleRow, "WowStyle1DropdownTemplate")
	styleDropdown:SetWidth(160)
	styleDropdown:SetPoint("TOPLEFT", 110, 0)
	styleDropdown:SetupMenu(function(_, root)
		for _, style in ipairs(BORDER_STYLES) do
			if available(style) then
				root:CreateRadio(style.name, function() return db.borderStyle == style.key end, function()
					db.borderStyle = style.key
					updateDisplay()
					updatePanel()
				end)
			end
		end
	end)

	makeSlider(newRow(function(style) return not style.shape end), -6, "Rounding", "rounding", 0, 100, "%")
	makeSlider(newRow(function(style) return style.sized end), -6, "Thickness", "borderSize", 1, 32, " px")

	local colorRow = newRow(function(style) return style.tinted end)
	label(colorRow, "Border color", 16, -6)
	colorSwatch = CreateFrame("Button", nil, colorRow)
	colorSwatch:SetSize(20, 20)
	colorSwatch:SetPoint("TOPLEFT", 110, -2)
	local edge = colorSwatch:CreateTexture(nil, "BACKGROUND")
	edge:SetAllPoints()
	edge:SetColorTexture(1, 1, 1, 1)
	colorSwatch.color = colorSwatch:CreateTexture(nil, "ARTWORK")
	colorSwatch.color:SetPoint("TOPLEFT", 1, -1)
	colorSwatch.color:SetPoint("BOTTOMRIGHT", -1, 1)
	colorSwatch:SetScript("OnClick", function()
		local c = db.borderColor
		local before = { r = c.r, g = c.g, b = c.b, a = c.a }
		local function apply(color)
			if color then
				c.r, c.g, c.b, c.a = color.r, color.g, color.b, color.a
			else
				c.r, c.g, c.b = ColorPickerFrame:GetColorRGB()
				c.a = ColorPickerFrame:GetColorAlpha()
			end
			updateDisplay()
			updatePanel()
		end
		ColorPickerFrame:SetupColorPickerAndShow({
			r = c.r, g = c.g, b = c.b, opacity = c.a, hasOpacity = true,
			swatchFunc = function() apply() end,
			opacityFunc = function() apply() end,
			cancelFunc = function() apply(before) end,
		})
	end)

	local resetRow = newRow()
	local reset = CreateFrame("Button", nil, resetRow, "UIPanelButtonTemplate")
	reset:SetSize(120, 22)
	reset:SetPoint("TOPLEFT", 16, -4)
	reset:SetText("Reset position")
	reset:SetScript("OnClick", function()
		db.iconPoint = nil
		updateDisplay()
	end)
	local nudgeHelp = resetRow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	nudgeHelp:SetPoint("LEFT", reset, "RIGHT", 12, 0)
	nudgeHelp:SetText("Tip: while unlocked, hover the icon and use the arrow keys to nudge it (hold Shift for 10 px).")

	-- Wrong-spec glow: off by default; its choices show only while it's on.
	local glowRow = newRow()
	local glowLabel = makeCheck(glowRow, "Glow when in the wrong spec", 12, 0,
		function() return db.glow end, function(v) db.glow = v end)
	local glowHelp = glowRow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	glowHelp:SetPoint("LEFT", glowLabel, "RIGHT", 12, 0)
	glowHelp:SetText("Pick the spec each kind of content needs.")

	local glowOn = function() return db.glow end
	local ruleRow
	for i, content in ipairs(CONTENT) do
		local col = (i - 1) % 3
		if col == 0 then ruleRow = newRow(glowOn) end
		local x = 16 + col * 195
		label(ruleRow, content.name, x, -6)
		local dropdown = CreateFrame("DropdownButton", nil, ruleRow, "WowStyle1DropdownTemplate")
		dropdown:SetWidth(100)
		dropdown:SetPoint("TOPLEFT", x + 88, 0)
		dropdown:SetupMenu(function(_, root)
			local function choice(text, group)
				root:CreateRadio(text, function() return db.glowRules[content.key] == group end, function()
					db.glowRules[content.key] = group
					updateDisplay()
				end)
			end
			choice("Any", nil)
			choice(specName(1), 1)
			choice(specName(2), 2)
		end)
		ruleDropdowns[#ruleDropdowns + 1] = dropdown
	end

	panel:SetScript("OnShow", updatePanel)
	panel:SetScript("OnHide", function() if picker then picker:Hide() end end)

	if Settings and Settings.RegisterCanvasLayoutCategory then
		category = Settings.RegisterCanvasLayoutCategory(panel, "SpecAlias")
		Settings.RegisterAddOnCategory(category)
	end
end

-- Startup --------------------------------------------------------------------

local function initDB()
	db = SpecAliasDB or {}
	-- v1 stored the two names as db[1] and db[2].
	db.names = db.names or { db[1], db[2] }
	db[1], db[2] = nil, nil
	db.icons = db.icons or {}
	db.iconSize = db.iconSize or 48
	db.locked = db.locked ~= false
	db.showIcon = db.showIcon ~= false
	db.rounding = db.rounding or 0
	-- Before border styles, a thickness of 0 meant no border.
	db.borderStyle = db.borderStyle or ((db.borderSize or 0) > 0 and "solid" or "none")
	db.borderStyle = borderStyle().key -- styles that were removed fall back to None
	db.borderSize = (db.borderSize or 0) > 0 and db.borderSize or 2
	db.borderColor = db.borderColor or { r = 0, g = 0, b = 0, a = 1 }
	db.borderSides = nil -- per-side borders were removed
	db.glow = db.glow == true
	db.glowRules = db.glowRules or {} -- instance type -> spec group; missing = any
	SpecAliasDB = db
end

local hooked
local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("ACTIVE_TALENT_GROUP_CHANGED")
events:SetScript("OnEvent", function(_, event, name)
	if event == "ADDON_LOADED" and name == ADDON then
		initDB()
		createDisplay()
		createPanel()
	end
	if not db then return end
	local ts = tabSystem()
	if ts and not hooked then
		hooked = true
		PlayerSpellsFrame.TalentsFrame:HookScript("OnShow", refreshTabs)
		if ts.SetTab then hooksecurefunc(ts, "SetTab", refreshTabs) end
	end
	refreshTabs()
	updateDisplay()
end)

SLASH_SPECALIAS1 = "/specalias"
SlashCmdList.SPECALIAS = function()
	if category then Settings.OpenToCategory(category:GetID()) end
end
