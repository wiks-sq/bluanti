-- Schematics: reading .mts files and Lua tables, and turning them back into tables.
local E, core = ...
local floor, text, ffi = math.floor, E.text, E.ffi
local NEVER, ALWAYS_OLD, PROBABILITY, FORCE = 0, 255, 0x7f, 0x80

-- A schematic here is { size, slices = {probability...}, names = {...}, ids, chance, param2 }, all from index 1.

local function parse(s)
	local at = 1
	local function number(bytes)
		local n = 0
		for i = at, at + bytes - 1 do n = n * 256 + (s:byte(i) or error("the file ends too early", 0)) end
		at = at + bytes
		return n
	end
	if number(4) ~= 0x4d54534d then error("invalid schematic file", 0) end
	local version = number(2)
	if version > 4 then error("unsupported schematic file version", 0) end
	local out = { size = { x = number(2), y = number(2), z = number(2) }, slices = {}, names = {}, ids = {}, chance = {}, param2 = {} }
	for y = 1, out.size.y do out.slices[y] = version >= 3 and number(1) or ALWAYS_OLD end
	local ignore
	for i = 1, number(2) do
		local length = number(2)
		local name = s:sub(at, at + length - 1)
		at = at + length
		if name == "ignore" then name, ignore = "air", i - 1 end
		out.names[i] = name
	end
	local count = out.size.x * out.size.y * out.size.z
	s = core.decompress(s:sub(at))
	if #s < count * 4 then error("the node data is too short", 0) end
	for i = 1, count do
		local high, low = s:byte(i * 2 - 1, i * 2)
		local id, chance = high * 256 + low, s:byte(count * 2 + i)
		if version < 2 then
			if chance == 0 then chance = ALWAYS_OLD end
			if id == ignore then chance = NEVER end
		end
		out.ids[i], out.chance[i], out.param2[i] = id, version < 4 and floor(chance / 2) or chance, s:byte(count * 3 + i)
	end
	if version < 4 then for y = 1, out.size.y do out.slices[y] = floor(out.slices[y] / 2) end end
	return out
end

-- A field that holds a number, cut to 8 bits.
local function get_byte(t, name)
	local v = E.get_number(t, name)
	return v and E.wrap(v, 8)
end
local function from_table(def)
	local x, y, z = E.strict_pos(def.size)
	if x < 0 or y < 0 or z < 0 then error("Schematic has invalid size", 0) end
	if type(def.data) ~= "table" then error("bad argument #-1 to '?' (table expected, got " .. type(def.data) .. ")", 0) end
	local out = { size = { x = x, y = y, z = z }, slices = {}, names = {}, ids = {}, chance = {}, param2 = {} }
	local count, seen, got = x * y * z, {}, 0
	for _, node in ipairs(def.data) do
		if got >= count then break end
		local name = E.get_text(node, "name")
		if not name then error("Schematic data definition with missing name field", 0) end
		if not seen[name] then
			out.names[#out.names + 1] = name
			seen[name] = #out.names - 1
		end
		got = got + 1
		out.ids[got] = seen[name]
		out.chance[got] = floor((get_byte(node, "param1") or get_byte(node, "prob") or 255) / 2) + (E.get_flag(node, "force_place") and FORCE or 0)
		out.param2[got] = get_byte(node, "param2") or 0
	end
	if got ~= count then
		E.log(1, ("read_schematic_def: incorrect number of nodes provided in raw schematic data (got %d, expected %d)."):format(got, count))
		return nil
	end
	for i = 1, y do out.slices[i] = PROBABILITY end
	for _, slice in ipairs(type(def.yslice_prob) == "table" and def.yslice_prob or {}) do
		local at = E.get_number(slice, "ypos")
		at = at and E.wrap(at, 16)
		local chance = at and at < y and get_byte(slice, "prob")
		if chance then out.slices[at + 1] = floor(chance / 2) end
	end
	return out
end

-- Schematics that were registered or placed, in order, and those from files by their path in lower case. As in Luanti a
-- file is read once, and what replaced its nodes the first time stays.
local registered, by_path = {}, {}

-- Which names to replace by which others, from { old = new } or a list of { old, new } pairs.
local function read_replacements(t)
	local map = {}
	local function name(v, what)
		if type(v) ~= "string" and type(v) ~= "number" then error("schematics: " .. what .. " field is not a string", 0) end
		return tostring(v)
	end
	for k, v in pairs(t) do
		if type(v) == "table" then k, v = v[1], v[2] end
		k, v = name(k, "replace_from"), name(v, "replace_to")
		map[k] = map[k] or v
	end
	return map
end

-- One that Luanti already knows, by handle or path.
local function known(what)
	if type(what) == "number" then
		local index = E.handle_index(what, "schematic")
		return index and registered[index + 1]
	end
	return type(what) == "string" and by_path[what:lower()] or nil
end

-- Loads a schematic from a table or a file.
local function load(what, replace)
	replace = type(replace) == "table" and read_replacements(replace) or {}
	local out
	if type(what) == "table" then
		out = from_table(what)
	elseif type(what) == "string" then
		local path = what
		if path:sub(1, 1) ~= "/" then path = (core.get_modpath(E.current_mod or "") or "") .. "/" .. path end
		local file = E.raw.open(E.check_path(path, false), "rb")
		if not file then
			E.log(1, "Schematic: unable to open file '" .. path .. "'")
			return nil
		end
		local data = file:read("*a")
		file:close()
		local ok, result = pcall(parse, data)
		if not ok then
			E.log(1, "Schematic: '" .. path .. "': " .. tostring(result))
			return nil
		end
		out = result
		out.path = path
	end
	if out then for i, name in ipairs(out.names) do out.names[i] = replace[name] or name end end
	return out
end

local function keep(s)
	registered[#registered + 1] = s
	s.kept = true
	if s.path then by_path[s.path:lower()] = s end
	return s
end
-- The schematic for a handle, a path or a table, which is known from then on.
function E.get_schematic(what, replace)
	local s = known(what)
	if s then return s end
	s = load(what, replace)
	return s and keep(s)
end

-- The nodes of a schematic by their numbers. Names that nobody knows become air.
local function resolve(s)
	if s.nodes then return s.nodes end
	local ids = {}
	for i, name in ipairs(s.names) do ids[i] = name == "ignore" and 127 or E.node_ids[E.aliases[name] or name] or 126 end
	local n = #s.ids
	local kinds, chance, param2, slices = ffi.new("uint16_t[?]", n), ffi.new("uint8_t[?]", n), ffi.new("uint8_t[?]", n), ffi.new("uint8_t[?]", s.size.y)
	for i = 1, n do kinds[i - 1], chance[i - 1], param2[i - 1] = ids[s.ids[i] + 1] or ids[1], s.chance[i], s.param2[i] end
	for y = 1, s.size.y do slices[y - 1] = s.slices[y] end
	s.nodes = { n = n, kinds = kinds, chance = chance, param2 = param2, slices = slices }
	return s.nodes
end

-- Once Luanti knows the nodes of a schematic, it forgets the names it had and lists only those that appear, in that order.
local function named(s)
	if E.loading or not s.kept then return s end
	local nodes, out, seen = resolve(s), { size = s.size, slices = s.slices, names = {}, ids = {}, chance = s.chance, param2 = s.param2 }, {}
	for i = 1, nodes.n do
		local id = nodes.kinds[i - 1]
		if not seen[id] then
			out.names[#out.names + 1] = core.get_name_from_content_id(id)
			seen[id] = #out.names - 1
		end
		out.ids[i] = seen[id]
	end
	return out
end

function E.schematic_table(s, slices)
	local out = { size = E.push_vector(s.size.x, s.size.y, s.size.z), data = {} }
	if slices ~= "none" then
		out.yslice_prob = {}
		for y = 1, s.size.y do
			local chance = s.slices[y] % 128
			if chance < PROBABILITY or slices ~= "low" then out.yslice_prob[y] = { ypos = y - 1, prob = chance * 2 } end
		end
	end
	for i, id in ipairs(s.ids) do
		local chance = s.chance[i]
		out.data[i] = { name = s.names[id + 1], prob = chance % 128 * 2, param2 = s.param2[i], force_place = chance >= FORCE or nil }
	end
	return out
end

function core.read_schematic(what, options)
	local s = known(what) or load(what)
	if not s then
		E.log(1, "read_schematic: failed to get schematic")
		return nil
	end
	return E.schematic_table(named(s), type(options) == "table" and options.write_yslice_prob or "all")
end

local function to_mts(s)
	local function be16(n) return string.char(floor(n / 256) % 256, n % 256) end
	local out = { "MTSM\0\4", be16(s.size.x), be16(s.size.y), be16(s.size.z), string.char(unpack(s.slices)), be16(#s.names) }
	for _, name in ipairs(s.names) do out[#out + 1] = be16(#name) .. name end
	local ids, chance, param2 = {}, {}, {}
	for i, id in ipairs(s.ids) do ids[i], chance[i], param2[i] = be16(id), string.char(s.chance[i]), string.char(s.param2[i]) end
	out[#out + 1] = core.compress(table.concat(ids) .. table.concat(chance) .. table.concat(param2))
	return table.concat(out)
end
local function to_lua(s, comments, spaces)
	local tab = spaces > 0 and (" "):rep(spaces) or "\t"
	local out = { "schematic = {", ("%ssize = {x=%d, y=%d, z=%d},"):format(tab, s.size.x, s.size.y, s.size.z), tab .. "yslice_prob = {" }
	for y, chance in ipairs(s.slices) do out[#out + 1] = ("%s{ypos=%d, prob=%d},"):format(tab .. tab, y - 1, chance % 128 * 2) end
	out[#out + 1] = tab .. "},"
	out[#out + 1] = tab .. "data = {"
	for i, id in ipairs(s.ids) do
		if comments and (i - 1) % s.size.x == 0 then
			local row = (i - 1) / s.size.x
			out[#out + 1] = ("\n%s-- z=%d, y=%d"):format(tab .. tab, floor(row / s.size.y), row % s.size.y)
		end
		out[#out + 1] = ('%s{name="%s", prob=%d, param2=%d%s},'):format(tab .. tab, s.names[id + 1], s.chance[i] % 128 * 2, s.param2[i],
			s.chance[i] >= FORCE and ", force_place=true" or "")
	end
	out[#out + 1] = tab .. "},\n}\n"
	return table.concat(out, "\n")
end
function core.serialize_schematic(what, format, options)
	local s = known(what) or load(what)
	if not s then
		E.log(1, "serialize_schematic: failed to get schematic")
		return nil
	end
	s = named(s)
	options = type(options) == "table" and options or {}
	if format == "lua" then return to_lua(s, options.lua_use_comments, floor(tonumber(options.lua_num_indent_spaces) or 0)) end
	return to_mts(s)
end

function core.register_schematic(what, replace)
	-- The real Luanti stops with a fatal error here.
	if not E.loading then error("schematics can only be registered while mods load", 2) end
	local s = load(what, replace)
	if not s then return nil end
	keep(s)
	return E.handle("schematic", #registered - 1)
end
function core.clear_registered_schematics() registered, by_path = {}, {} end

-- Placing ------------------------------------------------------------------------------------------------------------

local TURNS = { ["0"] = 0, ["90"] = 1, ["180"] = 2, ["270"] = 3, random = 4 }
-- Which flags are set, from text such as "place_center_x, place_center_z" or a table. In a text "no" before a flag does
-- not take back what came before it.
local function read_flags(flags)
	local out = {}
	if type(flags) == "string" or type(flags) == "number" then
		for flag in tostring(flags):gmatch("[^,]+") do out[flag:match("^[ \t]*(.*)$"):lower()] = true end
	elseif type(flags) == "table" then
		for _, flag in ipairs({ "place_center_x", "place_center_y", "place_center_z" }) do out[flag] = flags[flag] == true or nil end
	end
	return out
end

-- Works out where a schematic goes. Returns nil when it cannot be loaded.
local function prepare(x, y, z, what, rotation, replace, flags)
	rotation = rotation ~= nil and TURNS[text(rotation, 3, 4)] or 0
	if type(replace) == "table" then read_replacements(replace) end
	local s = E.get_schematic(what, replace)
	if not s then
		E.log(1, "place_schematic: failed to get schematic")
		return nil
	end
	flags = read_flags(flags)
	if rotation == 4 then rotation = E.bl_roll(E.world_handle, 4) end
	local nx, ny, nz = s.size.x, s.size.y, s.size.z
	if rotation % 2 == 1 then nx, nz = nz, nx end
	local function middle(n) return n > 0 and floor((n - 1) / 2) or 0 end
	if flags.place_center_x then x = x - middle(nx) end
	if flags.place_center_y then y = y - middle(ny) end
	if flags.place_center_z then z = z - middle(nz) end
	return { s = s, x = x, y = y, z = z, nx = nx, ny = ny, nz = nz, turn = rotation }
end
local function stamp(b, p, force)
	local n, size = resolve(p.s), p.s.size
	if b.n > 0 and n.n > 0 then
		E.bl_stamp(E.world_handle, b.x1, b.y1, b.z1, b.nx, b.ny, b.nz, b.ids, b.n, b.light, b.n, b.param2, b.n, p.x, p.y, p.z, p.turn, force ~= false and 1 or 0,
			size.x, size.y, size.z, n.kinds, n.n, n.chance, n.n, n.param2, n.n, n.slices, size.y)
	end
end

function core.place_schematic(pos, what, rotation, replace, force, flags)
	if not E.world_handle then return end
	local x, y, z = E.strict_pos(pos)
	local p = prepare(x, y, z, what, rotation, replace, flags)
	if not p then return nil end
	local o, b = E.new_voxel_manip()
	o:read_from_map(E.push_vector(p.x, p.y, p.z), E.push_vector(p.x + p.nx - 1, p.y + p.ny - 1, p.z + p.nz - 1))
	stamp(b, p, force)
	o:write_to_map()
	return true
end
function core.place_schematic_on_vmanip(vm, pos, what, rotation, replace, force, flags)
	local b = E.voxel_box(vm)
	local x, y, z = E.strict_pos(pos)
	local p = prepare(x, y, z, what, rotation, replace, flags)
	if not p then return nil end
	stamp(b, p, force)
	return p.x >= b.x1 and p.y >= b.y1 and p.z >= b.z1 and p.x + p.nx <= b.x1 + b.nx and p.y + p.ny <= b.y1 + b.ny and p.z + p.nz <= b.z1 + b.nz
end

function core.create_schematic(pos1, pos2, probabilities, path, slices)
	if not E.world_handle then return end
	path = E.check_path(text(path, 4), true)
	local x1, y1, z1 = E.strict_pos(pos1)
	local x2, y2, z2 = E.strict_pos(pos2)
	x1, y1, z1, x2, y2, z2 = E.sorted(x1, y1, z1, x2, y2, z2)
	local s = { kept = true, size = { x = x2 - x1 + 1, y = y2 - y1 + 1, z = z2 - z1 + 1 }, slices = {}, chance = {}, param2 = {} }
	local size = s.size
	local changes, layers = {}, {}
	for _, e in ipairs(type(probabilities) == "table" and probabilities or {}) do
		if type(e) == "table" then
			local x, y, z = E.strict_pos(e.pos)
			changes[#changes + 1] = { x - x1, y - y1, z - z1, E.wrap(E.get_number(e, "prob") or PROBABILITY, 8) }
		end
	end
	for _, e in ipairs(type(slices) == "table" and slices or {}) do
		if type(e) == "table" then layers[#layers + 1] = { E.wrap(E.get_number(e, "ypos") or 0, 16, true), E.wrap(E.get_number(e, "prob") or PROBABILITY, 8) } end
	end
	if size.x > 32767 or size.y > 32767 or size.z > 32767 then
		E.log(1, "create_schematic: failed to get schematic from map")
		return nil
	end
	local o, b = E.new_voxel_manip()
	o:read_from_map(pos1, pos2)
	local n = size.x * size.y * size.z
	local kinds = ffi.new("uint16_t[?]", n)
	local i = 0
	for z = z1, z2 do for y = y1, y2 do
		local at = ((z - b.z1) * b.ny + y - b.y1) * b.nx + x1 - b.x1
		for k = at, at + size.x - 1 do
			kinds[i] = b.gone[k] ~= 0 and 127 or b.ids[k]
			i = i + 1
			s.chance[i], s.param2[i] = PROBABILITY, b.param2[k]
		end
	end end
	for y = 1, size.y do s.slices[y] = PROBABILITY end
	for _, c in ipairs(changes) do
		local k = (c[3] * size.y + c[2]) * size.x + c[1]
		if k >= 0 and k < n then
			s.chance[k + 1] = c[4]
			if c[4] == NEVER then kinds[k] = 126 end
		end
	end
	for _, l in ipairs(layers) do if l[1] >= 0 and l[1] < size.y then s.slices[l[1] + 1] = l[2] end end
	s.nodes = { n = n, kinds = kinds }
	E.write_whole(path, to_mts(named(s)))
	E.log(3, "create_schematic: saved schematic file '" .. path .. "'.")
	return true
end

-- Trees that grow by rules --------------------------------------------------------------------------------------------

-- What the engine needs to know of a tree, as JSON.
local function tree_text(def)
	local out = {}
	for _, name in ipairs({ "axiom", "rules_a", "rules_b", "rules_c", "rules_d", "trunk", "leaves", "leaves2", "trunk_type", "fruit" }) do out[name] = E.get_text(def, name) end
	for _, name in ipairs({ "leaves2_chance", "angle", "iterations", "random_level", "fruit_chance", "seed" }) do
		local v = E.get_number(def, name)
		out[name] = v and E.wrap(v, 32, true)
	end
	out.thin_branches = E.get_flag(def, "thin_branches")
	-- Luanti's generator refuses ranges that are too large for it.
	if (out.random_level or 0) > 6553 then error("Range too large", 3) end
	return E.write_json(out)
end
local function grow(b, x, y, z, def)
	def = tree_text(def)
	if b.n > 0 and E.bl_grow_tree(E.world_handle, b.x1, b.y1, b.z1, b.nx, b.ny, b.nz, b.ids, b.n, b.light, b.n, b.param2, b.n, x, y, z, def, #def) == 0 then
		error("spawn_tree(): closing ']' has no matching opening bracket", 3)
	end
	return true
end
function core.spawn_tree(pos, def)
	if not E.world_handle then return end
	local x, y, z = E.node_pos(pos)
	if type(def) ~= "table" then return nil end
	if E.env == "emerge" then return core.vmanip and grow(E.voxel_box(core.vmanip), x, y, z, def) end
	local o, b = E.new_voxel_manip()
	o:read_from_map(E.push_vector(x - 16, y - 16, z - 16), E.push_vector(x + 16, y + 48, z + 16))
	grow(b, x, y, z, def)
	o:write_to_map()
	return true
end
function core.spawn_tree_on_vmanip(vm, pos, def)
	local b = E.voxel_box(vm)
	local x, y, z = E.node_pos(pos)
	if type(def) ~= "table" then return nil end
	return grow(b, x, y, z, def)
end

-- Ores and decorations -----------------------------------------------------------------------------------------------

local function strew(vm, pos1, pos2, what, name)
	local b = E.voxel_box(vm)
	local x1, y1, z1, x2, y2, z2 = b.x1 + 16, b.y1 + 16, b.z1 + 16, b.x1 + b.nx - 17, b.y1 + b.ny - 17, b.z1 + b.nz - 17
	if type(pos1) == "table" then x1, y1, z1 = E.strict_pos(pos1) end
	if type(pos2) == "table" then x2, y2, z2 = E.strict_pos(pos2) end
	x1, y1, z1, x2, y2, z2 = E.sorted(x1, y1, z1, x2, y2, z2)
	if what ~= 2 and (x1 < b.x1 or y1 < b.y1 or z1 < b.z1 or x2 >= b.x1 + b.nx or y2 >= b.y1 + b.ny or z2 >= b.z1 + b.nz) then
		error("Specified voxel area out of VoxelManipulator bounds", 3)
	end
	if what > 0 and x2 - x1 ~= z2 - z1 then error("Decoration::placeDeco requires a square area (XZ)", 3) end
	if E.bl_strew(E.world_handle, what, b.x1, b.y1, b.z1, b.nx, b.ny, b.nz, x1, y1, z1, x2, y2, z2, b.ids, b.n, b.light, b.n, b.param2, b.n) == 0 then
		error("use_mapgen_biomes requires extents matching chunk area", 3)
	end
end
function core.generate_ores(vm, pos1, pos2)
	if E.world_handle then strew(vm, pos1, pos2, 0) end
end
function core.generate_decorations(vm, pos1, pos2, use_biomes)
	if not E.world_handle then return end
	if use_biomes == true and not E.making then error("use_mapgen_biomes specified outside a map generation context", 2) end
	strew(vm, pos1, pos2, use_biomes == true and 2 or 1)
end

-- Climate ------------------------------------------------------------------------------------------------------------

local climate = ffi.new("float[2]")
local function climate_at(pos)
	local x, y, z = E.node_pos(pos)
	return E.bl_climate(E.world_handle, x, y, z, climate, 2)
end
function core.get_heat(pos)
	if not E.world_handle then return end
	climate_at(pos)
	return climate[0]
end
function core.get_humidity(pos)
	if not E.world_handle then return end
	climate_at(pos)
	return climate[1]
end
function core.get_biome_data(pos)
	if not E.world_handle then return end
	local biome = climate_at(pos)
	return { biome = biome, heat = climate[0], humidity = climate[1] }
end
function core.get_spawn_level(x, z)
	if not E.world_handle then return end
	local level = E.bl_spawn_level(E.world_handle, E.wrap(E.number(x, 1), 16, true), E.wrap(E.number(z, 2), 16, true))
	if level ~= 31007 then return level + 1 end
end

E.add_part("schematics", function()
	local list = {}
	for i, s in ipairs(registered) do
		list[i] = { kept = true, path = s.path, size = s.size, slices = s.slices, names = s.names, ids = s.ids, chance = s.chance, param2 = s.param2 }
	end
	return list
end, function(list)
	registered = list
	for _, s in ipairs(list) do if s.path then by_path[s.path:lower()] = s end end
end)
