-- How an object looks and what it collides with: reading properties from mods' tables and giving them back.
local E, core = ...
local ffi, bit = E.ffi, bit
local type, tonumber, tostring, error, f32 = type, tonumber, tostring, error, E.f32
local floor, ceil = math.floor, math.ceil

local function cut(v) return v < 0 and ceil(v) or floor(v) end
-- Whole numbers of the given size, as C++ makes them from any number.
local function wrap(v, bits, signed)
	if not (v > -9.2e18 and v < 9.2e18) then return 0 end
	v = cut(v) % 2 ^ bits
	return signed and v >= 2 ^ (bits - 1) and v - 2 ^ bits or v
end
E.wrap = wrap

local function mismatch(name, wanted, value)
	E.log_once(2, ("Invalid field \"%s\" (expected %s got %s)."):format(name, wanted, type(value)))
end
-- Fields of a table that a mod gave, or nil where they are missing or of the wrong type.
local function get_number(t, name)
	local v = t[name]
	if type(v) == "number" then return v end
	if v == nil then return nil end
	local n = type(v) == "string" and tonumber(v)
	if n then return n end
	mismatch(name, "number", v)
end
local function get_flag(t, name)
	local v = t[name]
	if type(v) == "boolean" then return v end
	if v ~= nil then mismatch(name, "boolean", v) end
end
local function get_text(t, name)
	local v = t[name]
	if type(v) == "string" then return v end
	if type(v) == "number" then return tostring(v) end
	if v ~= nil then mismatch(name, "string", v) end
end
E.get_number, E.get_flag, E.get_text = get_number, get_flag, get_text

-- Up to the first zero byte, for text that Luanti passes on as a C string.
local function c_text(s) return s:match("^%Z*") end

local logged = {}
function E.log_once(level, message)
	if logged[message] then return end
	logged[message] = true
	E.log(level, message)
end

-- Two numbers from a table like { x = 1, y = 2 }.
local function pair(v)
	local x, y = E.read_vector2(v)
	if x == nil then error("Invalid vector coordinate x (value is nil).", 0) end
	if y == nil then error("Invalid vector coordinate y (value is nil).", 0) end
	return f32(tonumber(x) or 0), f32(tonumber(y) or 0)
end
E.read_pair = pair

local function read_pointable(v)
	if type(v) == "boolean" then return v end
	if v == "blocking" then return v end
	if type(v) ~= "string" and type(v) ~= "number" then E.text(v, 1, 3) end
	error("Invalid pointable type", 0)
end
E.read_pointable = read_pointable

local function read_box(t)
	local b = {}
	for i = 1, 6 do b[i] = f32(tonumber(t[i]) or 0) end
	for i = 1, 3 do if b[i] > b[i + 3] then b[i], b[i + 3] = b[i + 3], b[i] end end
	return b
end
E.read_box = read_box
local function copy_box(b) return { b[1], b[2], b[3], b[4], b[5], b[6] } end

local VISUALS, STEPS = {}, { legacy = 0, floaty = 1, rigid = 2 }
for v in ("unknown sprite upright_sprite cube mesh item wielditem node"):gmatch("%S+") do VISUALS[v] = true end

local function white() return { a = 255, r = 255, g = 255, b = 255 } end
local function read_color(v)
	local r, g, b, a = E.color(v)
	return r and { a = a, r = r, g = g, b = b }
end
local function copy_color(c) return { a = c.a, r = c.r, g = c.g, b = c.b } end

function E.new_properties()
	return { hp_max = 1, breath_max = 0, physical = false, collide_with_objects = true,
		collisionbox = { -0.5, -0.5, -0.5, 0.5, 0.5, 0.5 }, selectionbox = { -0.5, -0.5, -0.5, 0.5, 0.5, 0.5 }, rotate = false,
		pointable = true, visual = "sprite", mesh = "", size_x = 1, size_y = 1, size_z = 1, textures = { "no_texture.png" },
		colors = {}, node = 127, node_param1 = 0, node_param2 = 0, div_x = 1, div_y = 1, base_x = 0, base_y = 0,
		is_visible = true, makes_footstep_sound = false, stepheight = 0, eye_height = 1.625, automatic_rotate = 0,
		face_dir = false, face_offset = 0, face_speed = -1, backface_culling = true, glow = 0, nametag = "",
		nametag_color = white(), nametag_bgcolor = false, nametag_fontsize = false, nametag_scale_z = false, infotext = "",
		static_save = true, wield_item = "", zoom_fov = 0, use_texture_alpha = false, shaded = true, show_on_minimap = false,
		step_up_mode = "legacy", damage_texture_modifier = "^[brighten" }
end

local FLAGS = { "is_visible", "makes_footstep_sound" }
local LATE_FLAGS = { "use_texture_alpha", "shaded", "show_on_minimap" }

-- Changes the properties `p` of the object `s` to what a mod's table says. `fallback` is for tables where Luanti does not
-- expect `node`, because mods use that name for something else.
function E.read_properties(s, p, t, fallback)
	if t == nil then return end
	if type(t) ~= "table" then error("bad argument #-1 to 'set_properties' (table expected, got " .. type(t) .. ")", 3) end
	local v = get_number(t, "hp_max")
	if v then
		v = wrap(v, 32, true)
		p.hp_max = v < 0 and 0 or v > 65535 and 65535 or v
		if p.hp_max == 0 and not s.player then error("The hp_max property may not be 0 for entities!", 0) end
		if p.hp_max < s.hp then E.set_object_hp(s, p.hp_max) end
	end
	v = get_number(t, "breath_max")
	if v then
		p.breath_max = wrap(v, 16)
		if s.player and p.breath_max < s.breath then E.set_player_breath(s, p.breath_max) end
	end
	v = get_flag(t, "physical") if v ~= nil then p.physical = v end
	v = get_flag(t, "collide_with_objects") if v ~= nil then p.collide_with_objects = v end
	local box = t.collisionbox
	if type(box) == "table" then p.collisionbox = read_box(box) else box = nil end
	v = t.selectionbox
	if type(v) == "table" then
		local rotate = get_flag(v, "rotate")
		if rotate ~= nil then p.rotate = rotate end
		p.selectionbox = read_box(v)
	elseif box then
		p.selectionbox = copy_box(p.collisionbox)
	end
	v = t.pointable
	if v ~= nil then p.pointable = read_pointable(v) end
	v = get_text(t, "visual")
	if v then
		if not VISUALS[v] then
			E.log_once(2, "Unsupported ObjectVisual: " .. v)
			v = "unknown"
		end
		p.visual = v
	end
	v = get_text(t, "mesh") if v then p.mesh = v end
	v = t.visual_size
	if type(v) == "table" then
		local x, y = pair(v)
		p.size_x, p.size_y = x, y
		p.size_z = f32(tonumber(v.z) or p.size_x)
	end
	v = t.textures
	if type(v) == "table" then
		p.textures = {}
		for i, name in ipairs(v) do
			if type(name) ~= "string" then E.log_once(2, "Textures must be strings, got " .. type(name)) end
			p.textures[i] = type(name) == "string" and c_text(name) or ""
			if #p.textures[i] > 65535 then p.textures[i] = "" end
		end
	end
	v = t.colors
	if type(v) == "table" then
		p.colors = {}
		for i, c in ipairs(v) do p.colors[i] = read_color(c) or white() end
	end
	if not fallback and type(t.node) == "table" then p.node, p.node_param1, p.node_param2 = E.node_of(t.node) end
	v = t.spritediv
	if type(v) == "table" then
		local x, y = pair(v)
		p.div_x, p.div_y = wrap(x, 16, true), wrap(y, 16, true)
	end
	v = t.initial_sprite_basepos
	if type(v) == "table" then
		local x, y = pair(v)
		p.base_x, p.base_y = wrap(x, 16, true), wrap(y, 16, true)
	end
	for _, name in ipairs(FLAGS) do
		v = get_flag(t, name)
		if v ~= nil then p[name] = v end
	end
	v = get_number(t, "stepheight") if v then p.stepheight = f32(f32(v) * 10) end
	v = get_number(t, "eye_height") if v then p.eye_height = f32(v) end
	v = get_number(t, "automatic_rotate") if v then p.automatic_rotate = f32(v) end
	v = t.automatic_face_movement_dir
	if type(v) == "boolean" then
		p.face_dir, p.face_offset = v, 0
	elseif tonumber(v) then
		p.face_dir, p.face_offset = true, f32(tonumber(v))
	end
	v = get_number(t, "automatic_face_movement_max_rotation_per_sec") if v then p.face_speed = f32(v) end
	v = get_flag(t, "backface_culling") if v ~= nil then p.backface_culling = v end
	v = get_number(t, "glow") if v then p.glow = wrap(v, 8, true) end
	v = get_text(t, "nametag") if v then p.nametag = v end
	v = t.nametag_color
	if v ~= nil then p.nametag_color = read_color(v) or p.nametag_color end
	v = t.nametag_bgcolor
	if v then p.nametag_bgcolor = read_color(v) or p.nametag_bgcolor elseif v == false then p.nametag_bgcolor = false end
	v = t.nametag_fontsize
	if v then p.nametag_fontsize = wrap(tonumber(v) or 0, 32) elseif v == false then p.nametag_fontsize = false end
	v = get_flag(t, "nametag_scale_z") if v ~= nil then p.nametag_scale_z = v end
	v = get_text(t, "infotext") if v then p.infotext = v end
	v = get_flag(t, "static_save") if v ~= nil then p.static_save = v end
	v = t.wield_item
	if v ~= nil then p.wield_item = E.stack_methods.to_string(E.globals_item_stack(v)) end
	v = get_number(t, "zoom_fov") if v then p.zoom_fov = f32(v) end
	for _, name in ipairs(LATE_FLAGS) do
		v = get_flag(t, name)
		if v ~= nil then p[name] = v end
	end
	v = get_text(t, "step_up_mode")
	if v then
		if not STEPS[v] then error("Unsupported step_up_mode: " .. v, 0) end
		p.step_up_mode = v
	end
	v = get_text(t, "damage_texture_modifier") if v then p.damage_texture_modifier = v end
	E.check_property_lengths(p)
end

-- Clients can only be sent so much text.
function E.check_property_lengths(p)
	for _, name in ipairs({ "nametag", "infotext", "wield_item" }) do
		if #p[name] > 65535 then
			E.log(2, "ObjectProperties::validate(): " .. name .. " has excessive length, clearing it.")
			p[name] = ""
		end
	end
end

function E.push_properties(p)
	local textures, colors = {}, {}
	for i, name in ipairs(p.textures) do textures[i] = name end
	for i, c in ipairs(p.colors) do colors[i] = copy_color(c) end
	local selection = copy_box(p.selectionbox)
	selection.rotate = p.rotate
	local face = false
	if p.face_dir then face = p.face_offset end
	return { hp_max = p.hp_max, breath_max = p.breath_max, physical = p.physical, collide_with_objects = p.collide_with_objects,
		collisionbox = copy_box(p.collisionbox), selectionbox = selection, pointable = p.pointable, visual = p.visual,
		mesh = p.mesh, visual_size = E.push_vector(p.size_x, p.size_y, p.size_z), textures = textures, colors = colors,
		node = E.push_node(p.node, p.node_param1, p.node_param2), spritediv = E.push_vector2(p.div_x, p.div_y),
		initial_sprite_basepos = E.push_vector2(p.base_x, p.base_y), is_visible = p.is_visible,
		makes_footstep_sound = p.makes_footstep_sound, stepheight = f32(p.stepheight / 10), eye_height = p.eye_height,
		automatic_rotate = p.automatic_rotate, automatic_face_movement_dir = face,
		automatic_face_movement_max_rotation_per_sec = p.face_speed, backface_culling = p.backface_culling, glow = p.glow,
		nametag = p.nametag, nametag_color = copy_color(p.nametag_color),
		nametag_bgcolor = p.nametag_bgcolor and copy_color(p.nametag_bgcolor), nametag_fontsize = p.nametag_fontsize,
		nametag_scale_z = p.nametag_scale_z, infotext = p.infotext, static_save = p.static_save, wield_item = p.wield_item,
		zoom_fov = p.zoom_fov, use_texture_alpha = p.use_texture_alpha, shaded = p.shaded,
		damage_texture_modifier = p.damage_texture_modifier, show_on_minimap = p.show_on_minimap, step_up_mode = p.step_up_mode }
end

-- Tells the engine what matters for movement. The numbers are the flags in bodies.blood.
local PHYSICAL, BUMPS, FACES, STEP_MODE, KEPT = 4, 8, 16, 5, 256
local OTHERS = bit.bnot(PHYSICAL + BUMPS + FACES + 3 * 2 ^ STEP_MODE + KEPT)
function E.apply_properties(body, p)
	local c = p.collisionbox
	for i = 0, 2 do body.box_lo[i], body.box_hi[i] = c[i + 1], c[i + 4] end
	body.step_height, body.spin, body.face_offset, body.face_speed = p.stepheight, p.automatic_rotate, p.face_offset, p.face_speed
	body.flags = bit.bor(bit.band(body.flags, OTHERS), p.physical and PHYSICAL or 0, p.collide_with_objects and BUMPS or 0,
		p.face_dir and FACES or 0, STEPS[p.step_up_mode] * 2 ^ STEP_MODE, p.static_save and KEPT or 0)
end

-- Entities whose definition still has properties outside of `initial_properties`, which is an old way.
local KEYS = {}
for name in ("hp_max breath_max physical collide_with_objects collisionbox selectionbox pointable visual mesh visual_size "
	.. "textures colors spritediv initial_sprite_basepos is_visible makes_footstep_sound stepheight eye_height automatic_rotate "
	.. "automatic_face_movement_dir automatic_face_movement_max_rotation_per_sec backface_culling glow nametag nametag_color "
	.. "nametag_bgcolor nametag_fontsize nametag_scale_z infotext static_save wield_item zoom_fov use_texture_alpha shaded "
	.. "show_on_minimap step_up_mode damage_texture_modifier"):gmatch("%S+") do KEYS[#KEYS + 1] = name end
local warned = {}
-- Returns whether there are any such properties at all.
function E.has_old_properties(name, entity)
	for _, key in ipairs(KEYS) do
		if entity[key] ~= nil then
			if not warned[name] then
				warned[name] = true
				E.deprecated("Reading initial object properties directly from an entity definition is deprecated, "
					.. "move it to the 'initial_properties' table instead. (Property '" .. key .. "' in entity '" .. name .. "')", 3)
			end
			return true
		end
	end
	return false
end
