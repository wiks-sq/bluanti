-- core.settings and Settings(file): the engine keeps the values, these objects hold a number for them.
local E, core = ...
local ffi, engine, text = E.ffi, E.engine, E.text
local methods = {}
local meta = E.class("Settings", methods)

local function self_of(o)
	if not E.is(o, methods) then error("bad argument #1 (Settings expected)", 3) end
	return o._id
end

local function get(id, name)
	local n = E.bl_setting_get(engine, id, name, #name)
	if n < 0 then return nil end
	return E.answer(n)
end

local DISALLOWED = {}
for name in ("main_menu_script shader_path texture_path screenshot_path serverlist_file serverlist_url map-dir contentdb_url "
	.. "curl_verify_cert update_information_url prometheus_listener_address"):gmatch("%S+") do DISALLOWED[name] = true end

-- Whether a mod may change the setting. Only the server's own settings are protected.
local function writable(o, name)
	if o._id ~= 0 then return true end
	if name:sub(1, 7) == "secure." then error("Attempted to set secure setting.", 3) end
	if DISALLOWED[name] then error("Attempted to set disallowed setting.", 3) end
	if name == "mg_name" or name == "mg_flags" then
		E.log(1, "Tried to set global setting " .. name .. ", ignoring. core.set_mapgen_setting() should be used instead.")
		return false
	end
	return true
end

local function set(o, name, value)
	if E.bl_setting_set(engine, o._id, name, #name, value, #value) == 0 then
		error("Invalid sequence found in setting parameters", 3)
	end
end

-- The value as text. A group has none, and asking for it is an error.
local function get_text(id, name)
	local value = get(id, name)
	if value == nil and E.bl_setting_get(engine, id, name, #name) == -2 then error("Setting [" .. name .. "] not found.", 3) end
	return value
end
function methods.get(o, name) return (get_text(self_of(o), text(name, 1))) end
function methods.get_bool(o, name, default)
	name = text(name, 1)
	local id = self_of(o)
	local value = get_text(id, name)
	if value ~= nil then return core.is_yes(value) end
	if type(default) == "boolean" then return default end
	return nil
end
function methods.has(o, name)
	name = text(name, 1)
	return E.bl_setting_get(engine, self_of(o), name, #name) ~= -1
end
function methods.set(o, name, value)
	self_of(o)
	name, value = text(name, 1), text(value, 2)
	if writable(o, name) then set(o, name, value) end
end
function methods.set_bool(o, name, value)
	self_of(o)
	name = text(name, 1)
	if writable(o, name) then set(o, name, value and "true" or "false") end
end
function methods.remove(o, name)
	self_of(o)
	name = text(name, 1)
	if not writable(o, name) then return nil end
	return E.bl_setting_remove(engine, o._id, name, #name) == 1
end
function methods.get_names(o)
	local out = {}
	for name in E.answer(E.bl_setting_names(engine, self_of(o))):gmatch("(%Z+)%z") do out[#out + 1] = name end
	return out
end
function methods.write(o)
	self_of(o)
	if o._read_only then error("Settings: writing " .. o._path .. " not allowed with mod security on.", 2) end
	return E.bl_setting_write(engine, o._id) == 1
end
function methods.to_table(o)
	local out = {}
	for _, name in ipairs(methods.get_names(o)) do out[name] = get(o._id, name) end
	return out
end

-- "1,2,3", "(1, 2, 3)" and "1 2 3".
local function read_pos(value)
	value = (value or ""):match("^%s*(.-)%s*$")
	value = value:match("^%(%s*(.-)%s*%)$") or value
	local x, y, z = value:match("^([^%s,]+)[ ,]%s*([^%s,]+)[ ,]%s*([^%s,]+)$")
	x, y, z = tonumber(x), tonumber(y), tonumber(z)
	if x and y and z then return E.push_vector(E.f32(x), E.f32(y), E.f32(z)) end
end
function methods.get_pos(o, name) return read_pos(get(self_of(o), text(name, 1))) end
local function pos_text(x, y, z) return ("(%g,%g,%g)"):format(E.f32(x), E.f32(y), E.f32(z)) end
function methods.set_pos(o, name, pos)
	self_of(o)
	name = text(name, 1)
	local x, y, z = E.read_vector(pos)
	if writable(o, name) then set(o, name, pos_text(x, y, z)) end
end

-- Flags: a list of names, each with "no" in front to turn it off. These settings have them.
local FLAGS = {
	anticheat_flags = "digging interaction movement",
	mg_flags = "caves dungeons light decorations biomes ores",
	mgcarpathian_spflags = "caverns rivers",
	mgflat_spflags = "lakes hills caverns",
	mgfractal_spflags = "terrain",
	mgv5_spflags = "caverns",
	mgv6_spflags = "jungles biomeblend mudflow snowbiomes flat trees temples",
	mgv7_spflags = "mountains ridges floatlands caverns",
	mgvalleys_spflags = "altitude_chill humid_rivers vary_river_depth altitude_dry",
}
local NOISE_FLAGS = "defaults eased absvalue pointbuffer simplex"

-- Applies the flags in `value` to the table `flags`, for the names in `known`.
local function read_flags(value, known, flags)
	for word in value:gmatch("[^,]+") do
		local name, on = word:match("^[ \t]*(.*)$"):lower(), true
		if name:sub(1, 2) == "no" then name, on = name:sub(3), false end
		if (" " .. known .. " "):find(" " .. name .. " ", 1, true) then flags[name] = on end
	end
	return flags
end
function methods.get_flags(o, name)
	local id = self_of(o)
	name = text(name, 1)
	local known = FLAGS[name]
	if not known then return nil end
	local flags = {}
	for flag in known:gmatch("%S+") do flags[flag] = false end
	-- Each file changes only what it names.
	for _, layer in ipairs(id == 0 and { -3, -2, -1 } or { id }) do
		local value = get(layer, name)
		if value then read_flags(value, known, flags) end
	end
	return flags
end

-- Like C's atof: reads as much of a number as there is.
local function leading_number(s)
	return tonumber((s:match("^%s*[+-]?%d+%.?%d*[eE][+-]?%d+") or s:match("^%s*[+-]?%d+%.?%d*") or s:match("^%s*[+-]?%.%d+") or "0"):match("%S+")) or 0
end
local function leading_int(s) return tonumber(s:match("^%s*([+-]?%d+)")) or 0 end

local function noise(n)
	n.offset, n.scale, n.persistence, n.lacunarity = E.f32(n.offset), E.f32(n.scale), E.f32(n.persistence), E.f32(n.lacunarity)
	n.persist = n.persistence
	local on = {}
	for flag in NOISE_FLAGS:gmatch("%S+") do if n.flags[flag] then on[#on + 1] = flag end end
	n.flags = table.concat(on, ", ")
	return n
end

-- Noise parameters are kept as a group, or on one line: offset, scale, (spread), seed, octaves, persistence, lacunarity.
function E.noise_setting(id, name)
	local group = E.bl_setting_group(engine, id, name, #name)
	local out = { offset = 0, scale = 1, seed = 12345, octaves = 3, persistence = 0.6, lacunarity = 2, flags = { defaults = true } }
	if group == 0 then
		local value = get(id, name)
		if not value then return nil end
		local at = 1
		local function next_part(separator)
			local stop = value:find(separator, at, true) or #value + 1
			local part = value:sub(at, stop - 1)
			at = stop + 1
			return part
		end
		out.offset, out.scale = leading_number(next_part(",")), leading_number(next_part(","))
		next_part("(")
		out.spread = E.push_vector(leading_number(next_part(",")), leading_number(next_part(",")), leading_number(next_part(")")))
		next_part(",")
		out.seed, out.octaves = leading_int(next_part(",")), leading_int(next_part(","))
		out.persistence = leading_number(next_part(","))
		if at <= #value then out.lacunarity = leading_number(value:sub(at)) end
		return noise(out)
	end
	for _, field in ipairs({ "offset", "scale", "persistence", "lacunarity" }) do
		local value = get(group, field)
		if value then out[field] = leading_number(value) end
	end
	for _, field in ipairs({ "seed", "octaves" }) do
		local value = get(group, field)
		if value then out[field] = leading_int(value) end
	end
	out.spread = read_pos(get(group, "spread")) or E.push_vector(250, 250, 250)
	out.flags = read_flags(get(group, "flags") or "", NOISE_FLAGS, {})
	E.bl_setting_close(engine, group)
	return noise(out)
end

function E.set_noise_setting(id, name, np)
	if type(np) ~= "table" then error("bad argument #2 (table expected)", 3) end
	local group = E.bl_setting_open(engine, "", 0)
	local function put(field, value)
		value = type(value) == "number" and ("%.9g"):format(E.f32(value)) or value
		E.bl_setting_set(engine, group, field, #field, value, #value)
	end
	local spread = np.spread or { x = 250, y = 250, z = 250 }
	if type(spread) == "number" then spread = { x = spread, y = spread, z = spread } end
	local flags = { defaults = true }
	if type(np.flags) == "string" then
		flags = read_flags(np.flags, NOISE_FLAGS, {})
	elseif type(np.flags) == "table" then
		flags = {}
		for flag in NOISE_FLAGS:gmatch("%S+") do flags[flag] = np.flags[flag] and true or nil end
	end
	local list = {}
	for flag in NOISE_FLAGS:gmatch("%S+") do if flags[flag] then list[#list + 1] = flag end end
	put("offset", tonumber(np.offset) or 0)
	put("scale", tonumber(np.scale) or 1)
	put("spread", pos_text(spread.x, spread.y, spread.z))
	local value = ("%d"):format(tonumber(np.seed or np.seeddiff) or 12345)
	E.bl_setting_set(engine, group, "seed", 4, value, #value)
	put("octaves", tonumber(np.octaves) or 3)
	put("persistence", tonumber(np.persistence or np.persist) or 0.6)
	put("lacunarity", tonumber(np.lacunarity) or 2)
	put("flags", table.concat(list, ", "))
	local ok = E.bl_setting_put(engine, id, name, #name, group) == 1
	E.bl_setting_close(engine, group)
	return ok
end

function methods.get_np_group(o, name) return E.noise_setting(self_of(o), text(name, 1)) end
function methods.set_np_group(o, name, np)
	self_of(o)
	name = text(name, 1)
	if writable(o, name) then E.set_noise_setting(o._id, name, np) end
end
core.settings = setmetatable({ _id = 0 }, meta)

-- Closes the engine's copy once Lua has dropped the object.
local closer = ffi.metatype("struct { int32_t id; }", { __gc = function(c) E.bl_setting_close(engine, c.id) end })

function E.globals_settings(path)
	path = text(path, 1)
	local rights = E.bl_allowed(engine, path, #path)
	if rights == 0 then E.check_path(path, false) end
	local real = E.answer(0)
	local id = E.bl_setting_open(engine, real, #real)
	if id == 0 then error("cannot read " .. path, 2) end
	return setmetatable({ _id = id, _path = path, _read_only = rights < 2, _closer = closer(id) }, meta)
end
