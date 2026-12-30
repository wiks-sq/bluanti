-- Registration of biomes, ores and decorations, and the settings of the map generator.
local E, core = ...
local bit, floor, text = bit, math.floor, E.text
local TYPES = { biome = 1, ore = 2, decoration = 3, schematic = 4 }
local SALT = 0x00585e6f

local function parity(v)
	local n = 0
	while v ~= 0 do
		n = 1 - n
		v = bit.band(v, v - 1)
	end
	return n
end

-- Handles look like Luanti's, because mods take them apart: place in the list, kind, and a parity bit, scrambled.
function E.handle(kind, index)
	local v = bit.bor(index, bit.lshift(TYPES[kind], 18))
	return bit.bxor(bit.bor(v, bit.lshift(parity(v), 31)), SALT) % 4294967296
end
function E.handle_index(handle, kind)
	local v = bit.bxor(bit.tobit(handle), SALT)
	local plain = bit.band(v, 0x7fffffff)
	if bit.rshift(v, 31) ~= parity(plain) or bit.band(bit.rshift(plain, 18), 63) ~= TYPES[kind] then return nil end
	return bit.band(plain, 0x3ffff)
end

-- Definitions in the order they were registered, as the engine receives them.
local lists = { biome = {}, ore = {}, decoration = {} }
local by_name = { biome = {}, ore = {}, decoration = {} }
E.mapgen_defs = lists

-- A copy with functions and userdata left out. Reads through metatables of the definition itself.
local function plain(value, depth)
	local kind = E.sandbox.type(value)
	if kind == "table" then
		if depth > 8 then return nil end
		local out = {}
		for k, v in pairs(value) do
			if type(k) == "string" or type(k) == "number" then out[k] = plain(v, depth + 1) end
		end
		return out
	elseif kind == "string" or kind == "number" or kind == "boolean" then
		return value
	end
end
E.plain = plain

local function register(kind, def, first)
	local list, name = lists[kind], type(def.name) == "string" and def.name or ""
	if name ~= "" and by_name[kind][name:lower()] then return nil end
	list[#list + 1] = def
	local index = #list - 1 + first
	if name ~= "" then by_name[kind][name:lower()] = index end
	return E.handle(kind, index)
end

local function need_table(def, what)
	if type(def) ~= "table" then error("bad argument #1 to '" .. what .. "' (table expected)", 3) end
end

-- Biome 0 is the engine's own, for places no biome claims.
function core.register_biome(def)
	need_table(def, "register_biome")
	return register("biome", plain(def, 0), 1)
end

local ORES = { scatter = true, sheet = true, puff = true, blob = true, vein = true, stratum = true }
function core.register_ore(def)
	need_table(def, "register_ore")
	if not ORES[def.ore_type] then error('register_ore: unknown oretype "' .. tostring(def.ore_type or "nil") .. '"', 2) end
	if (tonumber(def.clust_scarcity) or 1) <= 0 or (tonumber(def.clust_num_ores) or 1) <= 0 then
		E.log(1, "register_ore: clust_scarcity and clust_num_ores must be greater than 0")
		return nil
	end
	return register("ore", plain(def, 0), 0)
end

function core.register_decoration(def)
	need_table(def, "register_decoration")
	if (tonumber(def.sidelen) or 8) <= 0 then
		E.log(1, "register_decoration: sidelen must be greater than 0")
		return nil
	end
	local offset = tonumber(def.check_offset) or -1
	if offset < -1 or offset > 1 then error("register_decoration: check_offset out of range!  Allowed values: [-1, 0, 1]", 2) end
	local copy = plain(def, 0)
	if def.deco_type == "schematic" then
		local schematic = E.load_schematic(def.schematic, def.replacements)
		if not schematic then return nil end
		copy.schematic = E.schematic_table(schematic, "all")
	elseif def.deco_type == "simple" then
		if copy.decoration == nil or type(copy.decoration) == "table" and #copy.decoration == 0 then
			E.log(1, "register_decoration: no decoration nodes defined")
			return nil
		end
	elseif def.deco_type ~= "lsystem" then
		E.log(1, "register_decoration: decoration placement type not implemented")
		return nil
	end
	return register("decoration", copy, 0)
end

local function clear(kind)
	return function() lists[kind], by_name[kind] = {}, {} end
end
core.clear_registered_biomes = clear("biome")
core.clear_registered_ores = clear("ore")
core.clear_registered_decorations = clear("decoration")

function core.get_biome_id(name) return by_name.biome[text(name, 1):lower()] end
function core.get_biome_name(id)
	id = E.number(id, 1)
	if id == 0 then return "default" end
	local def = lists.biome[id]
	return def and def.name
end
function core.get_decoration_id(name) return by_name.decoration[text(name, 1):lower()] end

-- Which events of the generator mods want to hear about.
local notify = { flags = {}, decorations = {}, custom = {} }
E.gen_notify = notify
function core.set_gen_notify(flags, decorations, custom)
	if type(flags) == "string" then
		for flag in flags:gmatch("[^%s,]+") do
			if flag:sub(1, 2) == "no" then notify.flags[flag:sub(3)] = nil else notify.flags[flag] = true end
		end
	elseif type(flags) == "table" then
		for flag, on in pairs(flags) do notify.flags[flag] = on or nil end
	end
	for _, id in ipairs(type(decorations) == "table" and decorations or {}) do notify.decorations[id] = true end
	for _, id in ipairs(type(custom) == "table" and custom or {}) do notify.custom[id] = true end
	if not notify.flags.decoration then notify.decorations = {} end
	if not notify.flags.custom then notify.custom = {} end
end
function core.get_gen_notify()
	local flags, ids, custom = {}, {}, {}
	for flag in pairs(notify.flags) do flags[#flags + 1] = flag end
	table.sort(flags)
	for id in pairs(notify.decorations) do ids[#ids + 1] = id end
	for id in pairs(notify.custom) do custom[#custom + 1] = id end
	return table.concat(flags, ", "), ids, custom
end

-- Settings of the generator: those of the world win over those of the server.
local own = {}
function core.get_mapgen_setting(name)
	name = text(name, 1)
	if name == "seed" then return E.seed end
	return own[name] or core.settings:get(name)
end
function core.set_mapgen_setting(name, value, override)
	name, value = text(name, 1), text(value, 2)
	if own[name] and not override then return end
	own[name] = value
end
function core.get_mapgen_setting_noiseparams(name) return E.noise_setting(0, text(name, 1)) end
function core.set_mapgen_setting_noiseparams(name, np, override)
	name = text(name, 1)
	if E.noise_setting(0, name) and not override then return end
	E.set_noise_setting(0, name, np)
end
function core.set_noiseparams(name, np, default)
	name = text(name, 1)
	if default ~= false and E.noise_setting(0, name) then return end
	E.set_noise_setting(0, name, np)
end
core.get_noiseparams = core.get_mapgen_setting_noiseparams
function core.get_mapgen_params()
	E.deprecated("get_mapgen_params is deprecated; use get_mapgen_setting instead")
	local get = core.get_mapgen_setting
	return { mgname = get("mg_name"), seed = tonumber(get("seed")), water_level = tonumber(get("water_level")),
		chunksize = tonumber(get("chunksize")), flags = get("mg_flags") }
end
function core.get_mapgen_chunksize()
	local n = tonumber(core.get_mapgen_setting("chunksize")) or 5
	return E.push_vector(n, n, n)
end
