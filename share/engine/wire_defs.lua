-- What clients are told about items and nodes. The definitions are read the way read_item_definition and
-- read_content_features do it in Luanti, and written like ItemDefinition::serialize and ContentFeatures::serialize.
local E, core = ...
local W = E.write
local u8, u16, u32, f32, text, flag, vec, argb, raw = W.u8, W.u16, W.u32, W.f32, W.text, W.flag, W.vec, W.argb, W.raw
local get_number, get_flag, get_text = E.get_number, E.get_flag, E.get_text
local type, pairs, ipairs, next, tonumber, floor = type, pairs, ipairs, next, tonumber, math.floor

local function numbered(names)
	local out, i = {}, 0
	for name in names:gmatch("%S+") do
		out[name] = i
		i = i + 1
	end
	return out
end
local ITEMS = numbered("none node craft tool")
local DRAWTYPES = numbered("normal airlike liquid flowingliquid glasslike allfaces allfaces_optional torchlike signlike plantlike "
	.. "fencelike raillike nodebox glasslike_framed firelike glasslike_framed_optional mesh plantlike_rooted")
local PARAM2 = numbered("none full flowingliquid facedir wallmounted leveled degrotate meshoptions color colorfacedir "
	.. "colorwallmounted glasslikeliquidlevel colordegrotate 4dir color4dir")
local LIQUIDS = numbered("none flowing source")
local BOXES = numbered("regular fixed wallmounted leveled connected")
local TOUCHES = numbered("long_dig_short_place short_dig_long_place user")
local ANIMATIONS = numbered("none vertical_frames sheet_2d")
local ALPHAS = numbered("blend clip opaque")
local ALIGNS = numbered("node world user")
local SCALABLE = { plantlike = true, signlike = true, torchlike = true, firelike = true, mesh = true, nodebox = true, allfaces = true }
local OPAQUE = { normal = true, liquid = true, flowingliquid = true, nodebox = true, mesh = true }

local function int(t, name, default)
	local v = get_number(t, name)
	return v and E.wrap(v, 32, true) or default
end
local function bool(t, name, default)
	local v = get_flag(t, name)
	if v == nil then return default end
	return v
end
local function str(t, name) return get_text(t, name) or "" end
-- The number behind a name like "nodebox"; what is not known counts as the first.
local function enum(t, name, values) return values[str(t, name)] or 0 end

local function sorted(t)
	local names = {}
	for name in pairs(t) do names[#names + 1] = name end
	table.sort(names)
	return ipairs(names)
end
local function count(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

local function groups(t)
	t = E.read_groups(t)
	u16(count(t))
	for _, name in sorted(t) do
		text(name)
		u16(t[name])
	end
end
local function sound(spec, name)
	local gain, pitch, fade = 1, 1, 0
	if type(spec) == "table" then
		name = get_text(spec, "name") or name
		gain, pitch, fade = get_number(spec, "gain") or gain, get_number(spec, "pitch") or pitch, get_number(spec, "fade") or fade
	elseif type(spec) == "string" or type(spec) == "number" then
		name = tostring(spec)
	end
	text(name or "")
	f32(gain)
	f32(pitch)
	f32(fade)
end
local function animation(t)
	local kind = type(t) == "table" and enum(t, "type", ANIMATIONS) or 0
	u8(kind)
	if kind == 1 then
		u16(int(t, "aspect_w", 16))
		u16(int(t, "aspect_h", 16))
		f32(get_number(t, "length") or 1)
	elseif kind == 2 then
		u8(int(t, "frames_w", 1))
		u8(int(t, "frames_h", 1))
		f32(get_number(t, "frame_length") or 0)
	end
end
E.write_animation, E.write_sound = animation, sound
local function image(v)
	if type(v) == "table" then
		text(str(v, "name"))
		return animation(v.animation)
	end
	text((type(v) == "string" or type(v) == "number") and tostring(v) or "")
	u8(0)
end
local function color(v, default)
	local r, g, b, a
	if v ~= nil then r, g, b, a = E.color(v) end
	return r and { r = r, g = g, b = b, a = a } or default
end
local WHITE, CLEAR = { a = 255, r = 255, g = 255, b = 255 }, { a = 0, r = 0, g = 0, b = 0 }

function E.write_caps(caps)
	u8(5)
	f32(caps.full_punch_interval)
	u16(caps.max_drop_level)
	u32(count(caps.groupcaps))
	for _, name in sorted(caps.groupcaps) do
		local cap = caps.groupcaps[name]
		text(name)
		u16(cap.uses)
		u16(cap.maxlevel)
		u32(count(cap.times))
		for _, rating in sorted(cap.times) do
			u16(rating)
			f32(cap.times[rating])
		end
	end
	u32(count(caps.damage_groups))
	for _, name in sorted(caps.damage_groups) do
		text(name)
		u16(caps.damage_groups[name])
	end
	u16(math.max(0, math.min(caps.punch_attack_uses, 65535)))
end

local function pointable(v)
	v = E.read_pointable(v)
	return v == "blocking" and 2 or v and 1 or 0
end
local function pointabilities(t)
	local lists = { {}, {}, {}, {} }
	for i, name in ipairs({ "nodes", "objects" }) do
		for key, value in pairs(type(t[name]) == "table" and t[name] or {}) do
			key = E.text_key(key)
			local group = key:match("^group:(.*)$")
			lists[2 * i - (group and 0 or 1)][group or key] = pointable(value)
		end
	end
	u8(0)
	for _, list in ipairs(lists) do
		u32(count(list))
		for _, name in sorted(list) do
			text(name)
			u8(list[name])
		end
	end
end

local function wear_bar(bar)
	u8(1)
	u8(bar.blend == "linear" and 1 or 0)
	u16(count(bar.color_stops))
	for _, point in sorted(bar.color_stops) do
		f32(point)
		argb(bar.color_stops[point])
	end
end

local function item(d)
	local def = d.def
	u8(6)
	u8(enum(def, "type", ITEMS))
	text(def.name)
	text(str(def, "description"))
	image(def.inventory_image)
	image(def.wield_image)
	if type(def.wield_scale) == "table" then vec(E.exact_pos(def.wield_scale)) else vec(1, 1, 1) end
	u16(math.max(1, math.min(int(def, "stack_max", 99), 65535)))
	flag(type(def.on_use) == "function")
	flag(bool(def, "liquids_pointable", false))
	text((d.caps or def.name == "") and W.aside(E.write_caps, d.caps or E.read_caps({})) or "")
	groups(def.groups)
	text(get_text(def, "node_placement_prediction") or def.type == "node" and def.name or "")
	local sounds = type(def.sounds) == "table" and def.sounds or {}
	sound(sounds.place)
	sound(sounds.place_failed)
	f32(get_number(def, "range") or -1)
	text(str(def, "palette"))
	argb(color(def.color, WHITE))
	image(def.inventory_overlay)
	image(def.wield_overlay)
	text(str(def, "short_description"))
	local own = type(def.sound) == "table" and def.sound or {}
	sound(own.punch_use)
	sound(own.punch_use_air)
	local param2 = int(def, "place_param2")
	flag(param2)
	if param2 then u8(math.max(0, math.min(param2, 255))) end
	flag(bool(def, "wallmounted_rotate_vertical", false))
	local touch = def.touch_interaction
	for _, name in ipairs({ "pointed_nothing", "pointed_node", "pointed_object" }) do
		u8(type(touch) == "table" and TOUCHES[str(touch, name)] or TOUCHES[touch] or 2)
	end
	text(type(def.pointabilities) == "table" and W.aside(pointabilities, def.pointabilities) or "")
	flag(d.wear_bar)
	if d.wear_bar then wear_bar(d.wear_bar) end
end

local function items()
	u8(0)
	local list = {}
	for id, d in pairs(E.item_defs) do list[#list + 1] = id end
	table.sort(list, function(a, b) return E.item_names[a] < E.item_names[b] end)
	u16(#list)
	for _, id in ipairs(list) do text(W.aside(item, E.item_defs[id])) end
	u16(count(E.aliases))
	for _, name in sorted(E.aliases) do
		text(name)
		text(E.aliases[name])
	end
end

local function tile(v, drawtype, special)
	local tiling, culling = true, true
	if drawtype == "plantlike" or drawtype == "firelike" then tiling, culling = false, false
	elseif drawtype == "mesh" or drawtype == "liquid" then culling = false
	elseif drawtype == "plantlike_rooted" then tiling, culling = not special, not special end
	u8(6)
	if type(v) ~= "table" then
		local there = type(v) == "string" or type(v) == "number"
		text(there and tostring(v) or "")
		u8(0)
		-- A tile that is not given has the values of an empty TileDef.
		if not there then tiling, culling = true, true end
		return u16((culling and 1 or 0) + (tiling and 6 or 0))
	end
	text(get_text(v, "image") or str(v, "name"))
	animation(v.animation)
	local c, scale, align = color(v.color), int(v, "scale", 0) % 256, enum(v, "align_style", ALIGNS)
	u16((bool(v, "backface_culling", culling) and 1 or 0) + (bool(v, "tileable_horizontal", tiling) and 2 or 0)
		+ (bool(v, "tileable_vertical", tiling) and 4 or 0) + (c and 8 or 0) + (scale > 0 and 16 or 0) + (align ~= 0 and 32 or 0))
	if c then
		u8(c.r)
		u8(c.g)
		u8(c.b)
	end
	if scale > 0 then u8(scale) end
	if align ~= 0 then u8(align) end
end
-- Six tiles; the last one given is used for the rest. Lists may start at 0, as in LuaHelper::geti.
local function tiles(list, drawtype, special)
	list = type(list) == "table" and list or {}
	local from = list[0] ~= nil and 0 or 1
	local last
	for i = 0, 5 do
		local v = list[from + i]
		if v == nil and not special then v = last end
		if v ~= nil or last == nil or special then last = v end
		tile(v, drawtype, special)
	end
end

local function box(t)
	local b = {}
	for i = 1, 6 do b[i] = E.f32((tonumber(t[i]) or 0) * 10) end
	for i = 1, 3 do if b[i] > b[i + 3] then b[i], b[i + 3] = b[i + 3], b[i] end end
	return b
end
local function write_box(b) for i = 1, 6 do f32(b[i]) end end
local function boxes(t)
	local out = {}
	if type(t) == "table" then
		if type(t[1]) == "number" then
			out[1] = box(t)
		else
			for i, one in ipairs(t) do out[i] = box(one) end
		end
	end
	u16(#out)
	for _, b in ipairs(out) do write_box(b) end
end
local WALLS = { wall_top = { -5, 5 - 10 / 16, -5, 5, 5, 5 }, wall_bottom = { -5, -5, -5, 5, -5 + 10 / 16, 5 }, wall_side = { -5, -5, -5, -5 + 10 / 16, 5, 5 } }
local function node_box(t)
	u8(6)
	t = type(t) == "table" and t or {}
	local kind = enum(t, "type", BOXES)
	u8(kind)
	if kind == 1 or kind == 3 then
		boxes(t.fixed)
	elseif kind == 2 then
		for _, name in ipairs({ "wall_top", "wall_bottom", "wall_side" }) do write_box(type(t[name]) == "table" and box(t[name]) or WALLS[name]) end
	elseif kind == 4 then
		boxes(t.fixed)
		for _, state in ipairs({ "connect_", "disconnected_" }) do
			for _, side in ipairs({ "top", "bottom", "front", "left", "back", "right" }) do boxes(t[state .. side]) end
		end
		boxes(t.disconnected)
		boxes(t.disconnected_sides)
	end
	return kind
end

local SIDES = { top = 2, bottom = 1, front = 16, left = 32, back = 4, right = 8 }
-- The numbers of all nodes that a name or a group stands for.
local function nodes_named(name, found)
	local group = name:match("^group:(.*)$")
	if not group then
		local id = E.node_ids[E.aliases[name] or name]
		if id then found[id] = true end
		return
	end
	for node, id in pairs(E.node_ids) do
		local d = E.item_defs[E.item_ids[node] or -1]
		if d and d.node and core.get_item_group(node, group) ~= 0 then found[id] = true end
	end
end

local function node(def)
	u8(13)
	text(def.name)
	groups(def.groups)
	u8(def.paramtype == "light" and 1 or 0)
	local param2 = enum(def, "paramtype2", PARAM2)
	u8(param2)
	local kind = enum(def, "drawtype", DRAWTYPES)
	local drawtype = kind == 0 and "normal" or def.drawtype
	u8(kind)
	text(str(def, "mesh"))
	f32(SCALABLE[drawtype] and get_number(def, "visual_scale") or 1)
	u8(6)
	tiles(def.tiles, drawtype)
	tiles(def.overlay_tiles, drawtype)
	u8(6)
	tiles(def.special_tiles, drawtype, true)
	local alpha = OPAQUE[drawtype] and 2 or 1
	if int(def, "alpha", 255) ~= 255 then alpha = 0 end
	local wanted = def.use_texture_alpha
	if wanted == true then alpha = drawtype == "normal" and 1 or 0 elseif wanted then alpha = ALPHAS[wanted] or alpha end
	u8(alpha == 2 and 255 or 0)
	local c = color(def.color, WHITE)
	u8(c.r)
	u8(c.g)
	u8(c.b)
	text(str(def, "palette"))
	u8(int(def, "waving", 0))
	local sides = 0
	for _, side in ipairs(type(def.connect_sides) == "table" and def.connect_sides or {}) do sides = bit.bor(sides, SIDES[side] or 0) end
	u8(sides)
	local liquid = enum(def, "liquidtype", LIQUIDS)
	local found, list = {}, {}
	if liquid == 0 and drawtype == "nodebox" and type(def.node_box) == "table" and def.node_box.type == "connected" then
		for _, name in ipairs(type(def.connects_to) == "table" and def.connects_to or {}) do nodes_named(name, found) end
	end
	for id in pairs(found) do list[#list + 1] = id end
	table.sort(list)
	u16(#list)
	for _, id in ipairs(list) do u16(id) end
	argb(color(def.post_effect_color, CLEAR))
	u8(int(def, "leveled", 0))
	flag(def.paramtype == "light")
	flag(bool(def, "sunlight_propagates", false))
	u8(math.min(int(def, "light_source", 0) % 256, 14))
	flag(bool(def, "is_ground_content", false))
	flag(bool(def, "walkable", true))
	u8(def.pointable == nil and 1 or pointable(def.pointable))
	flag(bool(def, "diggable", true))
	flag(bool(def, "climbable", false))
	flag(bool(def, "buildable_to", false))
	flag(type(def.on_rightclick) == "function")
	u32(int(def, "damage_per_second", 0))
	u8(liquid)
	text(str(def, "liquid_alternative_flowing"))
	text(str(def, "liquid_alternative_source"))
	local viscosity = int(def, "liquid_viscosity", 0)
	u8(viscosity)
	flag(bool(def, "liquid_renewable", true))
	u8(int(def, "liquid_range", 8))
	u8(int(def, "drowning", 0))
	flag(bool(def, "floodable", false))
	node_box(def.node_box)
	node_box(def.selection_box)
	node_box(def.collision_box)
	local sounds = type(def.sounds) == "table" and def.sounds or {}
	sound(sounds.footstep)
	sound(sounds.dig, "__group")
	sound(sounds.dug)
	flag(bool(def, "legacy_facedir_simple", false))
	flag(bool(def, "legacy_wallmounted", false))
	text(get_text(def, "node_dig_prediction") or "air")
	u8(int(def, "leveled_max", 127))
	u8(alpha)
	u8(int(def, "move_resistance", viscosity))
	local swims = def.liquid_move_physics
	if type(swims) ~= "boolean" then swims = swims == nil and liquid ~= 0 end
	flag(swims)
	flag(bool(def, "post_effect_color_shaded", false))
end

local function nothing() end
-- Nodes that no mod defines but modifiers or old blocks name, by number.
local function undefined_nodes()
	local out, count = {}, 0
	local data = E.world_handle and E.answer(E.bl_undefined_nodes(E.world_handle)) or ""
	local at = 1
	while at <= #data do
		local a, b, _, _, c, d = data:byte(at, at + 5)
		local size = c + d * 256
		out[a + b * 256] = { name = data:sub(at + 8, at + 7 + size), groups = { dig_immediate = 2 }, on_rightclick = nothing }
		count, at = count + 1, at + 8 + size
	end
	return out, count
end

local function all_nodes(undefined)
	local n = 0
	for id = 0, 65535 do
		local name = E.node_names[id]
		local d = name and (id < 125 or id > 127) and E.item_defs[E.item_ids[name] or -1]
		local def = d and d.def or undefined[id]
		if def then
			u16(id)
			text(W.aside(node, def))
			n = n + 1
		end
	end
	return n
end
local function nodes(undefined)
	local n
	local list = W.aside(function() n = all_nodes(undefined) end)
	u8(1)
	u16(n)
	W.long(list)
end

-- Both definitions, compressed. They stay the same while the server runs, except when old blocks bring unknown nodes or
-- a mod registers something late, which Luanti discourages but tells to clients that join afterwards.
local ready, known
function E.definitions()
	local undefined, count = undefined_nodes()
	if E.definitions_changed then E.definitions_changed, ready, known = false, nil, nil end
	if count ~= known then
		ready = { items = ready and ready.items or core.compress(W.aside(items), "zstd"), nodes = core.compress(W.aside(nodes, undefined), "zstd") }
		known = count
	end
	return ready
end
