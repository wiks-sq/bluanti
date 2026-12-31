-- AreaStore: boxes with a number and some text each, for asking quickly which of them a place lies in.
local E, core = ...
local ffi, text, number = E.ffi, E.text, E.number
local type, setmetatable, error, floor = type, setmetatable, error, math.floor
local NONE = 4294967295

-- What each object holds. Areas have places from 0 to n - 1 in `boxes` (six numbers each); `ids` and `data` say what is
-- there, and `place` finds an area by its id. `near` remembers which areas touch a cube of nodes until something changes.
local stores = setmetatable({}, { __mode = "k" })
local methods = {}
local meta = E.class("AreaStore", methods)
local boxes_type = ffi.typeof("int16_t[?]")

local function store_of(o, name)
	local s = stores[o]
	if not s then error(("bad argument #1 to '%s' (AreaStore expected)"):format(name), 3) end
	return s
end
local function changed(s) s.near, s.cubes = {}, 0 end

local function insert(s, id, x1, y1, z1, x2, y2, z2, data)
	if id == NONE then
		-- The lowest number that is free.
		id = s.lowest
		while s.place[id] do id = id + 1 end
		s.lowest = id
	elseif s.place[id] then
		return nil
	end
	if s.n == s.room then
		local more = boxes_type(s.room * 12)
		ffi.copy(more, s.boxes, s.n * 12)
		s.boxes, s.room = more, s.room * 2
	end
	x1, y1, z1, x2, y2, z2 = E.sorted(x1, y1, z1, x2, y2, z2)
	local b, at = s.boxes, s.n * 6
	b[at], b[at + 1], b[at + 2], b[at + 3], b[at + 4], b[at + 5] = x1, y1, z1, x2, y2, z2
	s.ids[s.n], s.data[s.n], s.place[id] = id, data, s.n
	s.n = s.n + 1
	changed(s)
	return id
end

local function push_area(s, i, corners, data)
	if not corners and not data then return true end
	local out, b, at = {}, s.boxes, i * 6
	if corners then out.min, out.max = E.push_vector(b[at], b[at + 1], b[at + 2]), E.push_vector(b[at + 3], b[at + 4], b[at + 5]) end
	if data then out.data = s.data[i] end
	return out
end
local function read_flags(corners, data)
	if type(corners) ~= "boolean" then return true, false end
	return corners, data == true
end

function methods.get_area(o, id, corners, data)
	local s = store_of(o, "get_area")
	local i = s.place[E.wrap(number(id, 2), 32)]
	if i then return push_area(s, i, read_flags(corners, data)) end
end

-- Places of the areas that share a node with a box.
local function touching(s, x1, y1, z1, x2, y2, z2)
	local out, n, b = {}, 0, s.boxes
	for i = 0, s.n - 1 do
		local at = i * 6
		if x1 <= b[at + 3] and x2 >= b[at] and y1 <= b[at + 4] and y2 >= b[at + 1] and z1 <= b[at + 5] and z2 >= b[at + 2] then
			n = n + 1
			out[n] = i
		end
	end
	return out
end

function methods.get_areas_for_pos(o, pos, corners, data)
	local s = store_of(o, "get_areas_for_pos")
	local x, y, z = E.strict_pos(pos)
	corners, data = read_flags(corners, data)
	local cx, cy, cz = floor(x / 64), floor(y / 64), floor(z / 64)
	local key = (cx + 512) + (cy + 512) * 1024 + (cz + 512) * 1048576
	local near = s.near[key]
	if not near then
		if s.cubes >= 4096 then changed(s) end
		near = touching(s, cx * 64, cy * 64, cz * 64, cx * 64 + 63, cy * 64 + 63, cz * 64 + 63)
		s.near[key], s.cubes = near, s.cubes + 1
	end
	local out, b = {}, s.boxes
	for k = 1, #near do
		local i = near[k]
		local at = i * 6
		if x >= b[at] and x <= b[at + 3] and y >= b[at + 1] and y <= b[at + 4] and z >= b[at + 2] and z <= b[at + 5] then
			out[s.ids[i]] = push_area(s, i, corners, data)
		end
	end
	return out
end

function methods.get_areas_in_area(o, pos1, pos2, overlap, corners, data)
	local s = store_of(o, "get_areas_in_area")
	local x1, y1, z1 = E.strict_pos(pos1)
	local x2, y2, z2 = E.strict_pos(pos2)
	x1, y1, z1, x2, y2, z2 = E.sorted(x1, y1, z1, x2, y2, z2)
	if type(overlap) == "boolean" then corners, data = read_flags(corners, data) else overlap, corners, data = false, true, false end
	local out, b = {}, s.boxes
	for _, i in ipairs(touching(s, x1, y1, z1, x2, y2, z2)) do
		local at = i * 6
		if overlap or b[at] >= x1 and b[at + 3] <= x2 and b[at + 1] >= y1 and b[at + 4] <= y2 and b[at + 2] >= z1 and b[at + 5] <= z2 then
			out[s.ids[i]] = push_area(s, i, corners, data)
		end
	end
	return out
end

function methods.insert_area(o, pos1, pos2, data, id)
	local s = store_of(o, "insert_area")
	local x1, y1, z1 = E.strict_pos(pos1)
	local x2, y2, z2 = E.strict_pos(pos2)
	data = text(data, 4)
	return insert(s, tonumber(id) and E.wrap(tonumber(id), 32) or NONE, x1, y1, z1, x2, y2, z2, data)
end

function methods.remove_area(o, id)
	local s = store_of(o, "remove_area")
	id = E.wrap(number(id, 2), 32)
	local i = s.place[id]
	if not i then return false end
	-- The last one moves into the gap.
	local last = s.n - 1
	ffi.copy(s.boxes + i * 6, s.boxes + last * 6, 12)
	s.ids[i], s.data[i] = s.ids[last], s.data[last]
	s.place[s.ids[i]] = i
	s.ids[last], s.data[last], s.place[id] = nil, nil, nil
	s.n, s.lowest = last, math.min(s.lowest, id)
	changed(s)
	return true
end

function methods.reserve(o, count)
	store_of(o, "reserve")
	number(count, 2)
end
function methods.set_cache_params(o, params)
	store_of(o, "set_cache_params")
	if type(params) ~= "table" then error("bad argument #1 to 'set_cache_params' (table expected, got " .. type(params) .. ")", 2) end
end

local function be16(v) return string.char(bit.band(bit.rshift(v, 8), 255), bit.band(v, 255)) end
function methods.to_string(o)
	local s = store_of(o, "to_string")
	local ids = {}
	for i = 0, s.n - 1 do ids[i + 1] = s.ids[i] end
	table.sort(ids)
	local out = { "\0", be16(#ids) }
	for _, id in ipairs(ids) do
		local i = s.place[id]
		for k = i * 6, i * 6 + 5 do out[#out + 1] = be16(s.boxes[k]) end
		out[#out + 1] = be16(#s.data[i])
		out[#out + 1] = s.data[i]:sub(1, #s.data[i] % 65536)
	end
	for _, id in ipairs(ids) do out[#out + 1] = be16(floor(id / 65536)) .. be16(id % 65536) end
	return table.concat(out)
end

local function read(s, data)
	local at = 1
	local function u16()
		local a, b = data:byte(at, at + 1)
		if not b then error("EOF", 0) end
		at = at + 2
		return a * 256 + b
	end
	local function s16()
		local v = u16()
		return v >= 32768 and v - 65536 or v
	end
	local version = data:byte(1)
	if not version then error("EOF", 0) end
	if version >= 5 then error("Unknown AreaStore serialization version!", 0) end
	at = 2
	local list = {}
	for i = 1, u16() do
		local a = { s16(), s16(), s16(), s16(), s16(), s16() }
		local length = u16()
		a[7] = data:sub(at, at + length - 1)
		a[7] = a[7] .. ("\0"):rep(length - #a[7])
		at = at + length
		list[i] = a
	end
	-- Old ones have no numbers.
	local numbered = at <= #data
	for _, a in ipairs(list) do
		local id = numbered and u16() * 65536 + u16() or NONE
		insert(s, id, unpack(a, 1, 7))
	end
end
function methods.from_string(o, data)
	local s = store_of(o, "from_string")
	local ok, problem = pcall(read, s, text(data, 2))
	if ok then return true end
	return false, problem
end
function methods.to_file(o, path)
	store_of(o, "to_file")
	return (E.write_whole(E.check_path(text(path, 2), true), methods.to_string(o))) and true or false
end
function methods.from_file(o, path)
	store_of(o, "from_file")
	local file = E.raw.open(E.check_path(text(path, 2), false), "rb")
	-- A file that cannot be opened counts as one without areas.
	if not file then return true end
	local data = file:read("*a")
	file:close()
	return methods.from_string(o, data or "")
end

function E.globals_AreaStore()
	local o = setmetatable({}, meta)
	stores[o] = { n = 0, room = 16, boxes = boxes_type(96), ids = {}, data = {}, place = {}, lowest = 0, near = {}, cubes = 0 }
	return o
end
