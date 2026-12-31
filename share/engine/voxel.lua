-- VoxelManip: a box of nodes copied out of the map, changed in bulk and written back.
local E, core = ...
local ffi, bit = E.ffi, bit
local band, bor, lshift, arshift = bit.band, bit.bor, bit.lshift, bit.arshift
local type, tonumber, setmetatable, floor, ceil = type, tonumber, setmetatable, math.floor, math.ceil
local IGNORE = 127

-- What each object holds. Mods get an empty table and cannot reach the arrays, because writing through those is not
-- checked: x1, y1, z1 the first node, nx, ny, nz the size, n how many nodes, `gone` 1 where nothing is known.
local boxes = setmetatable({}, { __mode = "k" })
local methods = {}
local meta = E.class("VoxelManip", methods)

local ids_type, bytes_type = ffi.typeof("uint16_t[?]"), ffi.typeof("uint8_t[?]")
-- More would not fit into the memory of a usual server.
local MAX_NODES = 268435456

local function box_of(o)
	local b = boxes[o]
	if not b then error("bad argument #1 (VoxelManip expected)", 3) end
	return b
end

local function empty(b)
	b.x1, b.y1, b.z1, b.nx, b.ny, b.nz, b.n = 0, 0, 0, 0, 0, 0, 0
	b.ids, b.light, b.param2, b.gone = nil, nil, nil, nil
end

-- Room for the box between two nodes, with nothing known yet.
local function allocate(b, x1, y1, z1, x2, y2, z2)
	local nx, ny, nz = x2 - x1 + 1, y2 - y1 + 1, z2 - z1 + 1
	local n = nx * ny * nz
	if n > MAX_NODES then error("VoxelManip: the area is too large", 3) end
	local ids, light, param2, gone = ids_type(n), bytes_type(n), bytes_type(n), bytes_type(n)
	ffi.fill(gone, n, 1)
	for i = 0, n - 1 do ids[i] = IGNORE end
	b.x1, b.y1, b.z1, b.nx, b.ny, b.nz, b.n = x1, y1, z1, nx, ny, nz, n
	b.ids, b.light, b.param2, b.gone = ids, light, param2, gone
end

-- Makes the box large enough for another one as well and keeps what is there.
local function extend(b, x1, y1, z1, x2, y2, z2)
	if b.n == 0 then return allocate(b, x1, y1, z1, x2, y2, z2) end
	local ox, oy, oz, nx, ny, nz = b.x1, b.y1, b.z1, b.nx, b.ny, b.nz
	if x1 >= ox and y1 >= oy and z1 >= oz and x2 < ox + nx and y2 < oy + ny and z2 < oz + nz then return end
	local ids, light, param2, gone = b.ids, b.light, b.param2, b.gone
	allocate(b, math.min(x1, ox), math.min(y1, oy), math.min(z1, oz), math.max(x2, ox + nx - 1), math.max(y2, oy + ny - 1), math.max(z2, oz + nz - 1))
	for z = 0, nz - 1 do for y = 0, ny - 1 do
		local from = (z * ny + y) * nx
		local to = ((oz + z - b.z1) * b.ny + oy + y - b.y1) * b.nx + ox - b.x1
		ffi.copy(b.ids + to, ids + from, nx * 2)
		ffi.copy(b.light + to, light + from, nx)
		ffi.copy(b.param2 + to, param2 + from, nx)
		ffi.copy(b.gone + to, gone + from, nx)
	end end
end

local function corners(b)
	if b.n == 0 then return E.push_vector(1, 1, 1), E.push_vector(0, 0, 0) end
	return E.push_vector(b.x1, b.y1, b.z1), E.push_vector(b.x1 + b.nx - 1, b.y1 + b.ny - 1, b.z1 + b.nz - 1)
end

-- First and last node of the blocks around two positions.
local function whole_blocks(pos1, pos2)
	local x1, y1, z1 = E.strict_pos(pos1)
	local x2, y2, z2 = E.strict_pos(pos2)
	x1, y1, z1, x2, y2, z2 = E.sorted(arshift(x1, 4), arshift(y1, 4), arshift(z1, 4), arshift(x2, 4), arshift(y2, 4), arshift(z2, 4))
	return x1 * 16, y1 * 16, z1 * 16, x2 * 16 + 15, y2 * 16 + 15, z2 * 16 + 15
end

-- Scripts of the map generator have a chunk to work on, but no map.
local function need_map(name)
	if E.env == "emerge" then error("VoxelManip:" .. name .. " called in mapgen environment", 3) end
end
function methods.read_from_map(o, pos1, pos2)
	local b = box_of(o)
	need_map("read_from_map")
	if not E.world_handle then return end
	local x1, y1, z1, x2, y2, z2 = whole_blocks(pos1, pos2)
	extend(b, x1, y1, z1, x2, y2, z2)
	E.bl_copy_out(E.world_handle, b.x1, b.y1, b.z1, b.nx, b.ny, b.nz, x1, y1, z1, x2, y2, z2, b.ids, b.n, b.light, b.n, b.param2, b.n, b.gone, b.n)
	return corners(b)
end
function methods.initialize(o, pos1, pos2, node)
	local b = box_of(o)
	if b.made then error("Cannot modify mapgen VoxelManip object", 2) end
	local x1, y1, z1, x2, y2, z2 = whole_blocks(pos1, pos2)
	empty(b)
	allocate(b, x1, y1, z1, x2, y2, z2)
	if type(node) == "table" then
		local id, param1, param2 = E.node_of(node)
		for i = 0, b.n - 1 do b.ids[i] = id end
		ffi.fill(b.light, b.n, param1)
		ffi.fill(b.param2, b.n, param2)
		ffi.fill(b.gone, b.n, 0)
	end
	return corners(b)
end
function methods.write_to_map(o, light)
	local b = box_of(o)
	need_map("write_to_map")
	if not E.world_handle then return end
	-- Luanti counts this as a change.
	if b.n == 0 then return E.bl_count_blocks(E.world_handle) end
	local relight = not b.made and light ~= false
	E.bl_copy_in(E.world_handle, b.x1 / 16, b.y1 / 16, b.z1 / 16, (b.x1 + b.nx) / 16 - 1, (b.y1 + b.ny) / 16 - 1, (b.z1 + b.nz) / 16 - 1, b.ids, b.n, b.light, b.n, b.param2, b.n, b.gone, b.n, relight and 1 or 0)
end

local function reader(field, otherwise)
	return function(o, buffer)
		local b = box_of(o)
		local n, from, gone = b.n, b[field], b.gone
		local out = type(buffer) == "table" and buffer or E.new_array(n)
		if n == 0 then return out end
		for i = 0, n - 1 do
			local v = from[i]
			if gone[i] ~= 0 then v = otherwise end
			out[i + 1] = v
		end
		return out
	end
end
methods.get_data = reader("ids", IGNORE)
methods.get_light_data = reader("light", 0)
methods.get_param2_data = reader("param2", 0)

-- Numbers as C reads them from Lua: anything else is 0.
local function writer(field, mask, name)
	return function(o, data)
		local b = box_of(o)
		if type(data) ~= "table" then error("VoxelManip:" .. name .. " called with missing parameter", 2) end
		local to = b[field]
		for i = 0, b.n - 1 do
			local v = data[i + 1]
			if type(v) ~= "number" then v = tonumber(v) or 0 end
			to[i] = band(v < 0 and ceil(v) or floor(v), mask)
		end
		if field == "ids" and b.n > 0 then ffi.fill(b.gone, b.n, 0) end
	end
end
methods.set_data = writer("ids", 65535, "set_data")
methods.set_light_data = writer("light", 255, "set_light_data")
methods.set_param2_data = writer("param2", 255, "set_param2_data")

local function index(b, x, y, z)
	x, y, z = x - b.x1, y - b.y1, z - b.z1
	if x < 0 or y < 0 or z < 0 or x >= b.nx or y >= b.ny or z >= b.nz then return end
	return (z * b.ny + y) * b.nx + x
end
function methods.get_node_at(o, pos)
	local b = box_of(o)
	local i = index(b, E.strict_pos(pos))
	if not i or b.gone[i] ~= 0 then return E.push_node(IGNORE, 0, 0) end
	return E.push_node(b.ids[i], b.light[i], b.param2[i])
end
function methods.set_node_at(o, pos, node)
	local b = box_of(o)
	local i = index(b, E.strict_pos(pos))
	local id, param1, param2 = E.node_of(node)
	if not i then return false end
	b.ids[i], b.light[i], b.param2[i], b.gone[i] = id, param1, param2, 0
	return true
end

function methods.update_map() end
function methods.was_modified(o)
	if not box_of(o).made then E.deprecated("was_modified called for a non-mapgen VoxelManip object") end
	return false
end
function methods.get_emerged_area(o) return corners(box_of(o)) end
function methods.close(o)
	local b = box_of(o)
	if b.made then error("Cannot dispose of mapgen VoxelManip object", 2) end
	empty(b)
end

-- Light and liquids for the objects of the map generator.
local function lit_area(b, pos1, pos2)
	local x1, y1, z1, x2, y2, z2 = b.x1, b.y1 + 16, b.z1, b.x1 + b.nx - 1, b.y1 + b.ny - 17, b.z1 + b.nz - 1
	if type(pos1) == "table" then x1, y1, z1 = E.strict_pos(pos1) end
	if type(pos2) == "table" then x2, y2, z2 = E.strict_pos(pos2) end
	x1, y1, z1, x2, y2, z2 = E.sorted(x1, y1, z1, x2, y2, z2)
	if not index(b, x1, y1, z1) or not index(b, x2, y2, z2) then error("Specified voxel area out of VoxelManipulator bounds", 3) end
	return x1, y1, z1, x2, y2, z2
end
function methods.calc_lighting(o, pos1, pos2, shadow)
	local b = box_of(o)
	if not b.made then return E.deprecated("calc_lighting called for a non-mapgen VoxelManip object") end
	local x1, y1, z1, x2, y2, z2 = lit_area(b, pos1, pos2)
	E.bl_light_box(E.world_handle, b.x1, b.y1, b.z1, b.nx, b.ny, b.nz, x1, y1, z1, x2, y2, z2, shadow ~= false and 1 or 0, b.ids, b.n, b.light, b.n)
end
function methods.set_lighting(o, light, pos1, pos2)
	local b = box_of(o)
	if not b.made then return E.deprecated("set_lighting called for a non-mapgen VoxelManip object") end
	if type(light) ~= "table" then error("bad argument #1 to 'set_lighting' (table expected)", 2) end
	local value = bor(band(tonumber(light.day) or 0, 15), lshift(band(tonumber(light.night) or 0, 15), 4))
	local x1, y1, z1, x2, y2, z2 = lit_area(b, pos1, pos2)
	for z = z1, z2 do for y = y1, y2 do ffi.fill(b.light + index(b, x1, y, z), x2 - x1 + 1, value) end end
end
function methods.update_liquids(o)
	local b = box_of(o)
	if b.n == 0 or not E.world_handle then return end
	E.bl_flow_box(E.world_handle, b.x1, b.y1, b.z1, b.nx, b.ny, b.nz, b.ids, b.n)
end

local function new() 
	local o = setmetatable({}, meta)
	local b = {}
	empty(b)
	boxes[o] = b
	return o, b
end
function core.get_voxel_manip(pos1, pos2)
	if not E.world_handle or E.env ~= "game" then return end
	local o = new()
	if type(pos1) == "table" and type(pos2) == "table" then methods.read_from_map(o, pos1, pos2) end
	return o
end
E.globals_VoxelManip = core.get_voxel_manip
E.new_voxel_manip, E.voxel_box = new, box_of

E.packable("v", meta, function(o)
	local b = boxes[o]
	if b.made then error("nope", 0) end
	local head = ("%d %d %d %d %d %d "):format(b.x1, b.y1, b.z1, b.nx, b.ny, b.nz)
	if b.n == 0 then return head end
	return head .. ffi.string(b.ids, b.n * 2) .. ffi.string(b.light, b.n) .. ffi.string(b.param2, b.n) .. ffi.string(b.gone, b.n)
end, function(data)
	local x, y, z, nx, ny, nz, at = data:match("^(%S+) (%S+) (%S+) (%S+) (%S+) (%S+) ()")
	x, y, z, nx, ny, nz = tonumber(x), tonumber(y), tonumber(z), tonumber(nx), tonumber(ny), tonumber(nz)
	local o, b = new()
	if nx * ny * nz == 0 then return o end
	allocate(b, x, y, z, x + nx - 1, y + ny - 1, z + nz - 1)
	local from, n = ffi.cast("const uint8_t *", data) + at - 1, b.n
	ffi.copy(b.ids, from, n * 2)
	ffi.copy(b.light, from + n * 2, n)
	ffi.copy(b.param2, from + n * 3, n)
	ffi.copy(b.gone, from + n * 4, n)
	return o
end)

-- What the generator made --------------------------------------------------------------------------------------------

local view = ffi.cast([[struct {
	void *pages, *keys, *slots;
	uint32_t mask, version;
	void *bodies;
	uint16_t *ids;
	uint8_t *light, *param2;
} *]], E.view)

-- The chunk that mods are being told about: its first and last node, and the objects that show its nodes.
local made
local ints, words = ffi.typeof("const int32_t *"), ffi.typeof("const uint32_t *")
-- Nothing in a chunk is unknown.
local none_gone, none_size = nil, 0

-- An object for the chunk with its surroundings. It works on the generator's own memory, which stays where it is until all
-- mods were told.
local function made_box()
	if E.bl_made_show(E.world_handle) == 0 then error("the generated chunk is gone", 3) end
	local o, b = new()
	b.x1, b.y1, b.z1 = made.x1 - 16, made.y1 - 16, made.z1 - 16
	b.nx, b.ny, b.nz = made.x2 - made.x1 + 33, made.y2 - made.y1 + 33, made.z2 - made.z1 + 33
	b.n = b.nx * b.ny * b.nz
	if b.n > none_size then none_gone, none_size = bytes_type(b.n), b.n end
	b.ids, b.light, b.param2, b.gone, b.made = view.ids, view.light, view.param2, none_gone, true
	made.boxes[#made.boxes + 1] = b
	return o, b
end
local function tell(...)
	core.run_callbacks(core.registered_on_generateds, 0, ...)
end
function E.chunk_made()
	local data = E.answer(E.bl_made_chunk(E.world_handle))
	local n = ffi.cast(ints, data)
	local x1, y1, z1, x2, y2, z2, seed = n[0], n[1], n[2], n[3], n[4], n[5], ffi.cast(words, data)[6]
	made = { x1 = x1, y1 = y1, z1 = z1, x2 = x2, y2 = y2, z2 = z2, boxes = {} }
	E.making = made
	if E.env == "emerge" then
		local o, b = made_box()
		core.vmanip = o
		E.work_in(b)
		tell(o, E.push_vector(x1, y1, z1), E.push_vector(x2, y2, z2), seed)
		E.work_in(nil)
		core.vmanip = nil
	else
		E.bl_hush(E.world_handle, 1)
		tell(E.push_vector(x1, y1, z1), E.push_vector(x2, y2, z2), seed)
		E.bl_hush(E.world_handle, 0)
	end
	-- Objects that mods kept stop working, like in Luanti.
	for _, b in ipairs(made.boxes) do empty(b) end
	made, E.making = nil, nil
end

local KINDS = { [0] = "dungeon", "temple", "cave_begin", "cave_end", "large_cave_begin", "large_cave_end" }
local function gen_notify_events()
	local out, data = {}, E.answer(E.bl_made_notes(E.world_handle))
	local n = ffi.cast(ints, data)
	for i = 0, #data / 4 - 1, 4 do
		local name = KINDS[n[i]] or "decoration#" .. n[i] - 8
		if E.gen_notify.flags[KINDS[n[i]] or "decoration"] then
			out[name] = out[name] or {}
			table.insert(out[name], E.push_vector(n[i + 1], n[i + 2], n[i + 3]))
		end
	end
	out.custom = {}
	local customs = E.unpack(E.answer(E.bl_made_custom(E.world_handle, "", 0, "", 0)))
	for name, value in pairs(customs) do out.custom[name] = core.deserialize(value, true) end
	return out
end
-- Lets scripts of the generator leave a value for the mods in the main state.
function core.save_gen_notify(name, value)
	name = E.text(name, 1)
	value = core.serialize(value)
	if not E.gen_notify.flags.custom or not E.gen_notify.custom[name] then return false end
	if made then E.answer(E.bl_made_custom(E.world_handle, name, #name, value, #value)) end
	return true
end

local columns = { heightmap = 0, biomemap = 1, heatmap = 2, humiditymap = 3 }
function core.get_mapgen_object(name)
	name = tostring(name)
	if name ~= "voxelmanip" and name ~= "gennotify" and not columns[name] then return end
	if not made then error("Must only be called in a mapgen thread!", 2) end
	if name == "voxelmanip" then
		local o, b = made_box()
		return o, corners(b)
	elseif name == "gennotify" then
		return gen_notify_events()
	end
	local n = (made.x2 - made.x1 + 1) * (made.z2 - made.z1 + 1)
	local from, out = ffi.new("float[?]", n), {}
	if E.bl_made_columns(E.world_handle, columns[name], from, n) == 0 then return end
	for i = 0, n - 1 do out[i + 1] = from[i] end
	return out
end
