-- What mods can do to players only: where they look, what they see on their screen, the sky, the light and how they move.
-- For entities and objects that are gone these methods return nothing.
local E, core = ...
local methods, get, W = E.object_methods, E.object_state, E.write
local text, number, wrap, f32, float = E.text, E.number, E.wrap, E.f32, E.float
local message, send = E.message, E.send
local type, pairs, ipairs, tonumber, error, min, max = type, pairs, ipairs, tonumber, error, math.min, math.max
local RAD, DEG = f32(f32(math.pi) / f32(180)), f32(f32(180) / f32(math.pi))

local function method(name, f)
	methods[name] = function(o, ...)
		local s = get(o, name)
		if s and s.player then return f(s, ...) end
	end
end
local function whole(v, n) return wrap(number(v, n, 3), 32, true) end
local function reply(s) send(s.player.peer) end

-- Fields of a mod's table, or `default`.
local function flag_in(t, name, default)
	local v = E.get_flag(t, name)
	if v == nil then return default end
	return v
end
local function text_in(t, name, default) return E.get_text(t, name) or default end
local function float_in(t, name, default)
	local v = E.get_number(t, name)
	return v and f32(v) or default
end
local function int_in(t, name, default)
	local v = E.get_number(t, name)
	return v and wrap(v, 32, true) or default
end
local function copy_color(c) return { a = c.a, r = c.r, g = c.g, b = c.b } end
local function color_in(v, default)
	if v == nil then return default end
	local r, g, b, a = E.color(v)
	return r and { a = a, r = r, g = g, b = b } or default
end
local function rgb(a, r, g, b) return { a = a, r = r, g = g, b = b } end
local function need_table(t, name)
	if type(t) ~= "table" then error(("bad argument #1 to '%s' (table expected, got %s)"):format(name, type(t)), 4) end
	return t
end

-- Looking ------------------------------------------------------------------------------------------------------------

method("get_look_dir", function(s)
	local pitch, yaw = f32(-s.pitch * RAD), f32((E.body_of(s).turned[1] + 90) * RAD)
	return E.push_vector(f32(math.cos(pitch) * math.cos(yaw)), f32(math.sin(pitch)), f32(math.cos(pitch) * math.sin(yaw)))
end)
method("get_look_vertical", function(s) return f32(s.pitch * RAD) end)
method("get_look_horizontal", function(s) return f32(E.body_of(s).turned[1] * RAD) end)
local function look_up(s, pitch)
	s.pitch, s.dirty = f32(float(pitch, 2) * DEG), true
	E.send_place(s)
end
local function look_round(s, yaw)
	E.body_of(s).turned[1], s.dirty = f32(float(yaw, 2) * DEG), true
	E.send_place(s)
end
method("set_look_vertical", look_up)
method("set_look_horizontal", look_round)
method("get_look_pitch", function(s)
	E.deprecated("Deprecated call to get_look_pitch, use get_look_vertical instead", 3)
	return f32(-s.pitch * RAD)
end)
method("get_look_yaw", function(s)
	E.deprecated("Deprecated call to get_look_yaw, use get_look_horizontal instead", 3)
	return f32((E.body_of(s).turned[1] + 90) * RAD)
end)
method("set_look_pitch", function(s, pitch)
	E.deprecated("Deprecated call to set_look_pitch, use set_look_vertical instead.", 3)
	look_up(s, pitch)
end)
method("set_look_yaw", function(s, yaw)
	E.deprecated("Deprecated call to set_look_yaw, use set_look_horizontal instead.", 3)
	look_round(s, yaw)
end)
method("set_fov", function(s, fov, multiply, time)
	fov, multiply, time = float(fov, 2), multiply and true or false, tonumber(time) and f32(tonumber(time)) or 0
	local old = s.view or { 0, false, 0 }
	if old[1] == fov and old[2] == multiply and old[3] == time then return end
	s.view = { fov, multiply, time }
	message(0x36)
	W.f32(fov)
	W.flag(multiply)
	W.f32(time)
	reply(s)
end)
method("get_fov", function(s)
	local v = s.view or { 0, false, 0 }
	return v[1], v[2], v[3]
end)
local MODES = { any = 0, first = 1, third = 2, third_front = 3 }
method("set_camera", function(s, t)
	if t == nil then
		s.camera = "any"
	else
		need_table(t, "set_camera")
		if MODES[t.mode] then s.camera = t.mode end
	end
	message(0x48)
	W.u8(MODES[s.camera or "any"])
	reply(s)
end)
method("get_camera", function(s) return { mode = s.camera or "any" } end)
local ZERO = { 0, 0, 0 }
method("set_eye_offset", function(s, first, third, front)
	local function read(v) return v ~= nil and { E.exact_pos(v) } or { 0, 0, 0 } end
	local function near(v) return { max(-10, min(v[1], 10)), max(-10, min(v[2], 15)), max(-5, min(v[3], 5)) } end
	first, third, front = read(first), near(read(third)), near(read(front ~= nil and front or third))
	local new = { first, third, front }
	local same = true
	for i, v in ipairs(new) do for j = 1, 3 do same = same and v[j] == (s.eyes and s.eyes[i] or ZERO)[j] end end
	if same then return end
	s.eyes = new
	message(0x52)
	for _, v in ipairs(new) do W.vec(v[1], v[2], v[3]) end
	reply(s)
end)
method("get_eye_offset", function(s)
	local e = s.eyes or { ZERO, ZERO, ZERO }
	return E.push_vector(unpack(e[1])), E.push_vector(unpack(e[2])), E.push_vector(unpack(e[3]))
end)
method("set_local_animation", function(s, stand, walk, dig, both, speed)
	local frames = {}
	for i, v in ipairs({ stand or false, walk or false, dig or false, both or false }) do frames[i] = v and { E.exact_pair(v) } or { 0, 0 } end
	s.local_frames, s.local_speed = frames, speed == nil and 30 or float(speed, 6)
	message(0x51)
	for _, v in ipairs(frames) do
		W.f32(v[1])
		W.f32(v[2])
	end
	W.f32(s.local_speed)
	reply(s)
end)
method("get_local_animation", function(s)
	local f = s.local_frames or { { 0, 0 }, { 0, 0 }, { 0, 0 }, { 0, 0 } }
	return E.push_vector2(unpack(f[1])), E.push_vector2(unpack(f[2])), E.push_vector2(unpack(f[3])), E.push_vector2(unpack(f[4])), s.local_speed or 0
end)

-- The player itself --------------------------------------------------------------------------------------------------

method("get_breath", function(s) return s.breath end)
method("set_breath", function(s, breath) E.set_player_breath(s, wrap(number(breath, 2), 16)) end)
method("respawn", function(s)
	E.respawn_player(s)
	return true
end)
method("set_flags", function(s, t)
	if type(t) ~= "table" then error("expected a table of flags", 0) end
	s.drowning, s.breathing, s.hurting = flag_in(t, "drowning", s.drowning), flag_in(t, "breathing", s.breathing), flag_in(t, "node_damage", s.hurting)
end)
method("get_flags", function(s) return { drowning = s.drowning, breathing = s.breathing, node_damage = s.hurting } end)
local meta = E.metadata_class("PlayerMetaRef", function(o)
	local s = E.players[o._ref] and get(E.players[o._ref])
	return s and s.fields
end, function(o) get(E.players[o._ref]).dirty = true end)
local function meta_of(s) return setmetatable({ _ref = s.name }, meta) end
method("get_meta", meta_of)
method("set_attribute", function(s, name, value)
	E.deprecated("Deprecated call to set_attribute, use MetaDataRef methods instead.", 3)
	meta_of(s):set_string(name, value == nil and "" or text(value, 3))
	return value
end)
method("get_attribute", function(s, name)
	E.deprecated("Deprecated call to get_attribute, use MetaDataRef methods instead.", 3)
	return meta_of(s):get(name)
end)

local KEYS = { "up", "down", "left", "right", "jump", "aux1", "sneak", "dig", "place", "zoom" }
method("get_player_control_bits", function(s) return s.keys % 1024 end)
methods.get_player_control = function(o)
	local s = get(o, "get_player_control")
	if not s or not s.player then return {} end
	local out = {}
	for i, name in ipairs(KEYS) do out[name] = math.floor(s.keys / 2 ^ (i - 1)) % 2 == 1 end
	out.LMB, out.RMB = out.dig, out.place
	out.movement_x, out.movement_y = f32(f32(math.sin(s.walk_way)) * s.walk_speed), f32(f32(math.cos(s.walk_way)) * s.walk_speed)
	return out
end
local bits = methods.get_player_control_bits
methods.get_player_control_bits = function(o) return bits(o) or 0 end

method("set_physics_override", function(s, t)
	need_table(t, "set_physics_override")
	local p, any = s.physics, false
	local function put(name, v)
		if v ~= nil and p[name] ~= v then p[name], any = v, true end
	end
	for _, name in ipairs({ "speed", "jump", "gravity" }) do put(name, float_in(t, name)) end
	for _, name in ipairs({ "sneak", "sneak_glitch", "new_move" }) do put(name, flag_in(t, name)) end
	for _, name in ipairs(E.physics_order) do put(name, float_in(t, name)) end
	if any then s.changed.physics = true end
end)
method("get_physics_override", function(s) return E.copy_table(s.physics) end)

method("set_inventory_formspec", function(s, spec)
	spec = text(spec, 2)
	if spec == s.formspec and not s.formspec_overridden then return end
	s.formspec, s.formspec_overridden = spec, false
	E.send_formspec(s)
end)
method("get_inventory_formspec", function(s) return s.formspec end)
method("set_formspec_prepend", function(s, spec)
	spec = text(spec, 2)
	if spec == s.prepend then return end
	s.prepend = spec
	message(0x61)
	W.text(spec)
	reply(s)
end)
method("get_formspec_prepend", function(s) return s.prepend end)
method("send_mapblock", function(s, pos)
	local x, y, z = E.strict_pos(pos)
	return E.send_block(s.player, x, y, z)
end)

-- What is drawn over the picture -------------------------------------------------------------------------------------

local TYPES = { [0] = "image", "text", "statbar", "inventory", "waypoint", "image_waypoint", "compass", "minimap", "hotbar" }
local TYPE_IDS = {}
for id, name in pairs(TYPES) do TYPE_IDS[name] = id end
-- Each thing that can change: its number, its field, and how it is sent.
local STATS = { position = { 0, "position", "pair" }, pos = { 0, "position", "pair" }, name = { 1, "name", "text" }, scale = { 2, "scale", "pair" },
	text = { 3, "text", "text" }, number = { 4, "number", "int" }, item = { 5, "item", "int" }, precision = { 5, "item", "int" },
	direction = { 6, "direction", "int" }, alignment = { 7, "alignment", "pair" }, offset = { 8, "offset", "pair" },
	world_pos = { 9, "world_pos", "vec" }, size = { 10, "size", "pair" }, z_index = { 11, "z_index", "int" }, text2 = { 12, "text2", "text" },
	style = { 13, "style", "int" }, hideable = { 14, "hideable", "flag" } }

local function pair_in(t, name, default) return type(t[name]) == "table" and { E.exact_pair(t[name]) } or default or { 0, 0 } end
local function c_text(s) return s:match("^%Z*") end
local function read_hud(t)
	local kind, old = E.get_text(t, "type"), E.get_text(t, "hud_elem_type")
	if old then
		if kind and old ~= kind then
			E.deprecated('Ambiguous HUD element fields "type" and "hud_elem_type", "type" will be used.', 4)
		else
			kind = old
			E.deprecated('Deprecated "hud_elem_type" field, use "type" instead.', 4)
		end
	end
	local id = TYPE_IDS[kind] or 1
	local e = { type = id, position = pair_in(t, "position"), scale = pair_in(t, "scale"), size = pair_in(t, "size"),
		name = text_in(t, "name", ""), text = text_in(t, "text", ""), number = int_in(t, "number", 0) % 4294967296 }
	if id == 4 then
		local precision = int_in(t, "precision", 10)
		if precision < 0 then error("Waypoint precision must be non-negative", 0) end
		e.item = precision + 1
	else
		e.item = int_in(t, "item", 0) % 4294967296
	end
	e.direction = int_in(t, "direction", 0) % 4294967296
	e.z_index = max(-32768, min(32767, int_in(t, "z_index", 0)))
	e.text2 = text_in(t, "text2", "")
	if e.direction == 0 then e.direction = int_in(t, "dir", 0) % 4294967296 end
	e.alignment = pair_in(t, "alignment", id == 3 and { 1, 1 } or nil)
	e.offset = pair_in(t, "offset")
	e.world_pos = type(t.world_pos) == "table" and { E.exact_pos(t.world_pos) } or { 0, 0, 0 }
	e.style = int_in(t, "style", 0) % 4294967296
	e.hideable = flag_in(t, "hideable", true)
	if id == 2 and e.size[1] == 0 and e.size[2] == 0 then E.deprecated("Deprecated usage of statbar without size!", 4) end
	return e
end
local function pair(v)
	W.f32(v[1])
	W.f32(v[2])
end
method("hud_add", function(s, t)
	local e = read_hud(need_table(t, "hud_add"))
	local id = 0
	while s.hud[id] do id = id + 1 end
	s.hud[id] = e
	message(0x49)
	W.u32(id)
	W.u8(e.type)
	pair(e.position)
	W.text(e.name)
	pair(e.scale)
	W.text(e.text)
	W.u32(e.number)
	W.u32(e.item)
	W.u32(e.direction)
	pair(e.alignment)
	pair(e.offset)
	W.vec(e.world_pos[1], e.world_pos[2], e.world_pos[3])
	pair(e.size)
	W.u16(e.z_index)
	W.text(e.text2)
	W.u32(e.style)
	W.flag(e.hideable)
	reply(s)
	return id
end)
method("hud_remove", function(s, id)
	id = whole(id, 2)
	if not s.hud[id] then return end
	s.hud[id] = nil
	message(0x4a)
	W.u32(id)
	reply(s)
	return true
end)
method("hud_change", function(s, id, stat, value)
	id = whole(id, 2)
	local e = s.hud[id]
	if not e then return end
	stat = text(stat, 3)
	local how = STATS[stat]
	if not how then
		E.log_once(2, "Unknown HUD stat type: " .. stat)
		return false
	end
	local field, kind = how[2], how[3]
	if kind == "pair" then
		value = { E.exact_pair(value) }
	elseif kind == "vec" then
		value = { E.exact_pos(value) }
	elseif kind == "text" then
		value = text(value, 4)
	elseif kind == "flag" then
		value = value == nil or value and true or false
	elseif stat == "z_index" then
		value = max(-32768, min(32767, wrap(number(value, 4), 32, true)))
	else
		value = wrap(number(value, 4), 32)
		if stat == "precision" and e.type == 4 then value = (value + 1) % 4294967296 end
	end
	e[field] = value
	message(0x4b)
	W.u32(id)
	W.u8(how[1])
	if kind == "pair" then pair(value) elseif kind == "vec" then W.vec(value[1], value[2], value[3]) elseif kind == "text" then W.text(value) else
		W.u32(kind == "flag" and (value and 1 or 0) or value)
	end
	reply(s)
	return true
end)
local function push_hud(e)
	local out = { type = TYPES[e.type], name = c_text(e.name), text = c_text(e.text), number = e.number, item = e.item, direction = e.direction,
		dir = e.direction, z_index = e.z_index, text2 = c_text(e.text2), style = e.style, hideable = e.hideable,
		world_pos = E.push_vector(unpack(e.world_pos)) }
	for _, name in ipairs({ "position", "scale", "offset", "alignment", "size" }) do out[name] = E.push_vector2(unpack(e[name])) end
	if e.type == 4 then out.precision = e.item == 0 and 10 or e.item - 1 end
	return out
end
method("hud_get", function(s, id)
	local e = s.hud[whole(id, 2)]
	return e and push_hud(e) or nil
end)
method("hud_get_all", function(s)
	local out = {}
	for id, e in pairs(s.hud) do out[id] = push_hud(e) end
	return out
end)
local PARTS = { "hotbar", "healthbar", "crosshair", "wielditem", "breathbar", "minimap", "minimap_radar", "basic_debug", "chat" }
method("hud_set_flags", function(s, t)
	local flags, mask = 0, 0
	for i, name in ipairs(PARTS) do
		local v = E.get_flag(t, name)
		if v ~= nil then
			mask = mask + 2 ^ (i - 1)
			if v then flags = flags + 2 ^ (i - 1) end
		end
	end
	local new = bit.bor(bit.band(s.hud_flags, bit.bnot(mask)), flags)
	if new == s.hud_flags then return end
	message(0x4c)
	W.u32(flags)
	W.u32(mask)
	reply(s)
	s.hud_flags = new
	core.run_callbacks(core.registered_playerevents, 0, s.ref, "hud_changed")
end)
method("hud_get_flags", function(s)
	local out = {}
	for i, name in ipairs(PARTS) do out[name] = math.floor(s.hud_flags / 2 ^ (i - 1)) % 2 == 1 end
	return out
end)
local function set_param(s, id, value)
	message(0x4d)
	W.u16(id)
	W.text(value)
	reply(s)
end
method("hud_set_hotbar_itemcount", function(s, count)
	count = whole(count, 2)
	if count <= 0 or count > 32 then return end
	if count ~= s.hotbar then
		s.hotbar = count
		set_param(s, 1, "\0\0\0" .. string.char(count))
	end
	return true
end)
method("hud_get_hotbar_itemcount", function(s) return E.hotbar_size(s) end)
for i, name in ipairs({ "hotbar_image", "hotbar_selected_image" }) do
	method("hud_set_" .. name, function(s, image)
		image = text(image, 2)
		if (s[name] or "") ~= image then
			s[name] = image
			set_param(s, i + 1, image)
		end
		-- Luanti returns its last argument.
		return image
	end)
	method("hud_get_" .. name, function(s) return s[name] or "" end)
end
local MAPS = { off = 0, surface = 1, radar = 2, texture = 3 }
method("set_minimap_modes", function(s, modes, selected)
	need_table(modes, "set_minimap_modes")
	selected = wrap(number(selected, 3), 16)
	local list = {}
	for _, t in ipairs(modes) do
		if type(t) == "table" then
			local kind = text_in(t, "type", "")
			if MAPS[kind] then
				list[#list + 1] = { MAPS[kind], text_in(t, "label", ""), max(1, min(512, int_in(t, "size", 0))),
					kind == "texture" and text_in(t, "texture", "") or "", kind == "texture" and int_in(t, "scale", 1) or 1 }
			else
				E.log(2, ('Minimap mode of unknown type "%s" ignored.'):format(kind))
			end
		end
	end
	message(0x62)
	W.u16(#list)
	W.u16(selected)
	for _, m in ipairs(list) do
		W.u16(m[1])
		W.text(m[2])
		W.u16(m[3])
		W.text(m[4])
		W.u16(m[5])
	end
	reply(s)
end)

-- Sky and light ------------------------------------------------------------------------------------------------------

local function new_sky()
	return { bgcolor = rgb(255, 255, 255, 255), type = "regular", textures = {}, clouds = true,
		day_sky = rgb(255, 97, 181, 245), day_horizon = rgb(255, 144, 211, 246), dawn_sky = rgb(255, 180, 186, 250),
		dawn_horizon = rgb(255, 186, 193, 240), night_sky = rgb(255, 0, 107, 255), night_horizon = rgb(255, 64, 144, 255),
		indoors = rgb(255, 100, 100, 100), fog_sun_tint = rgb(255, 244, 125, 29), fog_moon_tint = rgb(255, 128, 153, 204),
		fog_tint_type = "default", body_orbit_tilt = -1024, fog_distance = -1, fog_start = -1, fog_color = rgb(0, 0, 0, 0), auto_dim = true }
end
local function new_sun() return { visible = true, texture = "sun.png", tonemap = "sun_tonemap.png", sunrise = "sunrisebg.png", sunrise_visible = true, scale = 1 } end
local function new_moon() return { visible = true, texture = "moon.png", tonemap = "moon_tonemap.png", scale = 1 } end
local function new_stars() return { visible = true, count = 1000, star_color = rgb(105, 235, 235, 255), scale = 1, day_opacity = 0, star_seed = 0 } end
local function new_clouds()
	return { density = f32(0.4), color = rgb(229, 240, 240, 255), ambient = rgb(255, 0, 0, 0), shadow = rgb(255, 204, 204, 204), height = 120,
		thickness = 16, speed = { 0, -2 } }
end
-- What a player has, from a field that is empty until somebody changes it.
local function own(s, name, new)
	if not s[name] then s[name] = new() end
	return s[name]
end
local COLORS = { "day_sky", "day_horizon", "dawn_sky", "dawn_horizon", "night_sky", "night_horizon", "indoors" }

local function send_sky(s)
	local k = s.sky
	message(0x4f)
	W.argb(k.bgcolor)
	W.text(k.type)
	W.flag(k.clouds)
	W.argb(k.fog_sun_tint)
	W.argb(k.fog_moon_tint)
	W.text(k.fog_tint_type)
	if k.type == "skybox" then
		W.u16(#k.textures)
		for _, name in ipairs(k.textures) do W.text(name) end
	elseif k.type == "regular" then
		for _, name in ipairs(COLORS) do W.argb(k[name]) end
	end
	W.f32(k.body_orbit_tilt)
	W.u16(k.fog_distance)
	W.f32(k.fog_start)
	W.argb(k.fog_color)
	W.flag(k.auto_dim)
	reply(s)
end
local function send_sun(s)
	local k = s.sun
	message(0x5a)
	W.flag(k.visible)
	W.text(k.texture)
	W.text(k.tonemap)
	W.text(k.sunrise)
	W.flag(k.sunrise_visible)
	W.f32(k.scale)
	reply(s)
end
local function send_moon(s)
	local k = s.moon
	message(0x5b)
	W.flag(k.visible)
	W.text(k.texture)
	W.text(k.tonemap)
	W.f32(k.scale)
	reply(s)
end
local function send_stars(s)
	local k = s.stars
	message(0x5c)
	W.flag(k.visible)
	W.u32(k.count)
	W.argb(k.star_color)
	W.f32(k.scale)
	W.f32(k.day_opacity)
	W.u64(k.star_seed)
	reply(s)
end
local function read_textures(list)
	local out = {}
	for i, name in ipairs(list) do out[i] = text(name, 1) end
	return out
end
local function is_color(t) return tonumber(t.r) ~= nil or tonumber(t.g) ~= nil or tonumber(t.b) ~= nil end
methods.set_sky = function(o, ...)
	local s = get(o, "set_sky")
	if not s or not s.player then return end
	local t, kind, textures, clouds = ...
	local k = E.copy_table(own(s, "sky", new_sky))
	if t == nil and select("#", ...) < 2 then
		k = new_sky()
	elseif type(t) == "table" and not is_color(t) then
		k.bgcolor = color_in(t.base_color, k.bgcolor)
		if t.body_orbit_tilt ~= nil then k.body_orbit_tilt = max(-60, min(60, float(t.body_orbit_tilt, 2))) end
		if t.type ~= nil then k.type = text(t.type, 2) end
		k.textures = type(t.textures) == "table" and k.type == "skybox" and read_textures(t.textures) or {}
		if #k.textures ~= 6 and #k.textures ~= 0 then error("Skybox expects 6 textures!", 0) end
		k.clouds = flag_in(t, "clouds", k.clouds)
		local c = t.sky_color
		if type(c) == "table" then
			for _, name in ipairs(COLORS) do k[name] = color_in(c[name], k[name]) end
			k.fog_sun_tint = color_in(c.fog_sun_tint, rgb(255, 255, 255, 255))
			k.fog_moon_tint = color_in(c.fog_moon_tint, rgb(255, 255, 255, 255))
			if c.fog_tint_type ~= nil then k.fog_tint_type = text(c.fog_tint_type, 2) end
		end
		if type(t.fog) == "table" then
			k.fog_distance = wrap(int_in(t.fog, "fog_distance", k.fog_distance), 16, true)
			k.fog_start = float_in(t.fog, "fog_start", k.fog_start)
			k.fog_color = color_in(t.fog.fog_color, k.fog_color)
		end
		k.auto_dim = flag_in(t, "auto_dim_skybox", k.auto_dim)
	else
		E.deprecated("Deprecated call to set_sky, please check lua_api.md", 2)
		k.bgcolor, k.type = color_in(t, rgb(255, 255, 255, 255)), text(kind, 3)
		k.textures = type(textures) == "table" and read_textures(textures) or {}
		if k.type == "skybox" and #k.textures ~= 6 then error("Skybox expects 6 textures.", 0) end
		k.clouds = true
		if type(clouds) == "boolean" then k.clouds = clouds end
		-- Sun, moon and stars belonged to the regular sky.
		local plain = k.type == "regular"
		local sun, moon, stars = own(s, "sun", new_sun), own(s, "moon", new_moon), own(s, "stars", new_stars)
		sun.visible, sun.sunrise_visible, moon.visible, stars.visible = plain, plain, plain, plain
		send_sun(s)
		send_moon(s)
		send_stars(s)
	end
	s.sky = k
	send_sky(s)
end
local function push_sky_color(k)
	local out = { fog_sun_tint = copy_color(k.fog_sun_tint), fog_moon_tint = copy_color(k.fog_moon_tint), fog_tint_type = k.fog_tint_type }
	if k.type == "regular" then for _, name in ipairs(COLORS) do out[name] = copy_color(k[name]) end end
	return out
end
method("get_sky", function(s, as_table)
	local k, textures = own(s, "sky", new_sky), {}
	for i, name in ipairs(k.textures) do textures[i] = name end
	if not as_table then
		E.deprecated("Deprecated call to get_sky, please check lua_api.md", 3)
		return copy_color(k.bgcolor), k.type, textures, k.clouds
	end
	return { base_color = copy_color(k.bgcolor), type = k.type, body_orbit_tilt = k.body_orbit_tilt ~= -1024 and k.body_orbit_tilt or nil,
		textures = textures, clouds = k.clouds, auto_dim_skybox = k.auto_dim, sky_color = push_sky_color(k),
		fog = { fog_distance = k.fog_distance >= 0 and k.fog_distance or -1, fog_start = k.fog_start >= 0 and k.fog_start or -1, fog_color = copy_color(k.fog_color) } }
end)
method("get_sky_color", function(s)
	E.deprecated("Deprecated call to get_sky_color, use get_sky instead", 3)
	return push_sky_color(own(s, "sky", new_sky))
end)
local function part(name, new, change, tell)
	method("set_" .. name, function(s, t)
		local k = new()
		if t ~= nil then
			k = E.copy_table(own(s, name, new))
			change(k, need_table(t, "set_" .. name))
		end
		s[name] = k
		tell(s)
	end)
	method("get_" .. name, function(s)
		local out = E.copy_table(own(s, name, new))
		if name == "clouds" then out.speed = { x = out.speed[1], y = out.speed[2] } end
		return out
	end)
end
part("sun", new_sun, function(k, t)
	k.visible, k.texture, k.tonemap = flag_in(t, "visible", k.visible), text_in(t, "texture", k.texture), text_in(t, "tonemap", k.tonemap)
	k.sunrise, k.sunrise_visible = text_in(t, "sunrise", k.sunrise), flag_in(t, "sunrise_visible", k.sunrise_visible)
	k.scale = float_in(t, "scale", k.scale)
end, send_sun)
part("moon", new_moon, function(k, t)
	k.visible, k.texture, k.tonemap = flag_in(t, "visible", k.visible), text_in(t, "texture", k.texture), text_in(t, "tonemap", k.tonemap)
	k.scale = float_in(t, "scale", k.scale)
end, send_moon)
part("stars", new_stars, function(k, t)
	k.visible, k.count = flag_in(t, "visible", k.visible), int_in(t, "count", k.count) % 4294967296
	k.star_color, k.scale = color_in(t.star_color, k.star_color), float_in(t, "scale", k.scale)
	k.day_opacity, k.star_seed = float_in(t, "day_opacity", k.day_opacity), int_in(t, "star_seed", k.star_seed)
end, send_stars)
part("clouds", new_clouds, function(k, t)
	k.density, k.height, k.thickness = float_in(t, "density", k.density), float_in(t, "height", k.height), float_in(t, "thickness", k.thickness)
	k.color, k.ambient, k.shadow = color_in(t.color, k.color), color_in(t.ambient, k.ambient), color_in(t.shadow, k.shadow)
	if type(t.speed) == "table" then k.speed = { float_in(t.speed, "x", 0), float_in(t.speed, "z", 0) } end
end, function(s)
	local k = s.clouds
	message(0x54)
	W.f32(k.density)
	W.argb(k.color)
	W.argb(k.ambient)
	W.f32(k.height)
	W.f32(k.thickness)
	pair(k.speed)
	W.argb(k.shadow)
	reply(s)
end)
method("override_day_night_ratio", function(s, ratio)
	if ratio ~= nil then
		ratio = float(ratio, 2)
		if ratio < 0 or ratio > 1 then error("bad argument #1 to 'override_day_night_ratio' (value must be between 0 and 1)", 3) end
	end
	s.day_ratio = ratio
	message(0x50)
	W.flag(ratio)
	W.u16(math.floor(f32((ratio or 0) * 65535)))
	reply(s)
end)
method("get_day_night_ratio", function(s) return s.day_ratio end)

local function new_lighting()
	return { shadows = { intensity = 0, tint = rgb(255, 0, 0, 0), direction = { 0, 0, 0 } }, saturation = 1,
		exposure = { luminance_min = -3, luminance_max = -3, exposure_correction = 0, speed_dark_bright = 1000, speed_bright_dark = 1000, center_weight_power = 1 },
		volumetric_light = { strength = 0 }, bloom = { intensity = f32(0.05), strength_factor = 1, radius = 1 },
		static = { ao_gamma = f32(1.8) } }
end
local EXPOSURE = { "luminance_min", "luminance_max", "exposure_correction", "speed_dark_bright", "speed_bright_dark", "center_weight_power" }
method("set_lighting", function(s, t)
	local k = new_lighting()
	if t ~= nil then
		need_table(t, "set_lighting")
		k = own(s, "lighting", new_lighting)
		if type(t.shadows) == "table" then
			k.shadows.intensity = float_in(t.shadows, "intensity", k.shadows.intensity)
			k.shadows.tint = color_in(t.shadows.tint, k.shadows.tint)
			if t.shadows.direction ~= nil then k.shadows.direction = { E.exact_pos(t.shadows.direction) } end
		end
		k.saturation = float_in(t, "saturation", k.saturation)
		if type(t.exposure) == "table" then for _, name in ipairs(EXPOSURE) do k.exposure[name] = float_in(t.exposure, name, k.exposure[name]) end end
		if type(t.volumetric_light) == "table" then
			k.volumetric_light.strength = max(0, min(1, float_in(t.volumetric_light, "strength", k.volumetric_light.strength)))
		end
		if type(t.bloom) == "table" then
			for _, name in ipairs({ "intensity", "strength_factor", "radius" }) do k.bloom[name] = float_in(t.bloom, name, k.bloom[name]) end
		end
		if type(t.static) == "table" then
			local curve = t.static.light_curve
			if curve ~= nil then
				need_table(curve, "set_lighting")
				local new, any = {}, false
				for i = 1, 16 do
					any = any or curve[i] ~= nil
					new[i] = wrap(tonumber(curve[i]) or 0, 8)
				end
				k.static.light_curve = any and new or nil
			end
			k.static.ao_gamma = float_in(t.static, "ao_gamma", k.static.ao_gamma)
		end
	end
	s.lighting = k
	message(0x63)
	W.f32(k.shadows.intensity)
	W.f32(k.saturation)
	for _, name in ipairs(EXPOSURE) do W.f32(k.exposure[name]) end
	W.f32(k.volumetric_light.strength)
	W.argb(k.shadows.tint)
	W.f32(k.bloom.intensity)
	W.f32(k.bloom.strength_factor)
	W.f32(k.bloom.radius)
	W.vec(unpack(k.shadows.direction))
	W.flag(k.static.light_curve)
	for _, v in ipairs(k.static.light_curve or {}) do W.u8(v) end
	W.f32(k.static.ao_gamma)
	reply(s)
end)
method("get_lighting", function(s)
	local out = E.copy_table(own(s, "lighting", new_lighting))
	out.shadows.direction = E.push_vector(unpack(out.shadows.direction))
	out.static.light_curve = out.static.light_curve or {}
	return out
end)
