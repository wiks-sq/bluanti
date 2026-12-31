-- Random numbers and noise for mods, the same numbers as in Luanti.
local E, core = ...
local ffi, bit = E.ffi, bit
local band, bor, tobit, rshift, lshift = bit.band, bit.bor, bit.tobit, bit.rshift, bit.lshift
local type, tonumber, floor, ceil = type, tonumber, math.floor, math.ceil
local f32 = E.f32
local function truncated(v) return v < 0 and ceil(v) or floor(v) end
-- A number as C reads an int from Lua.
local function int(v, n) return tobit(truncated(E.number(v, n, 3))) end

-- PseudoRandom: 15 bits at a time ------------------------------------------------------------------------------------

ffi.cdef("typedef struct { int32_t _state; } bl_lcg; typedef struct { uint64_t _state, _step; } bl_pcg;")
local Lcg, Pcg = ffi.typeof("bl_lcg"), ffi.typeof("bl_pcg")
local lcg, pcg = {}, {}
local function check(ctype, o, name) if not ffi.istype(ctype, o) then error("bad argument #1 (" .. name .. " expected)", 3) end end

local function lcg_next(o)
	-- In two halves, because the product has more digits than a number of Lua.
	local s = band(o._state, 0xffffffff)
	local low, high = band(s, 0xffff), rshift(s, 16)
	s = tobit((low * 1103515245 + band(high * 1103515245, 0xffff) * 65536 + 12345) % 4294967296)
	o._state = s
	-- C rounds towards zero, and the result keeps the sign until the second step.
	return truncated(s / 65536) % 32768
end
function lcg.next(o, min, max)
	check(Lcg, o, "PseudoRandom")
	min = tonumber(min) and int(min, 1) or 0
	max = tonumber(max) and int(max, 2) or 32767
	if tobit(max - min) == 32767 then return tobit(lcg_next(o) + min) end
	if max < min then error("Invalid range (max < min)", 2) end
	if max - min > 6553 then error("Range too large", 2) end
	return lcg_next(o) % (max - min + 1) + min
end
function lcg.get_state(o)
	check(Lcg, o, "PseudoRandom")
	return o._state
end
ffi.metatype(Lcg, { __index = lcg })
function E.globals_PseudoRandom(seed) return Lcg(int(seed, 1)) end

-- PcgRandom ----------------------------------------------------------------------------------------------------------

local function pcg_next(o)
	local old = o._state
	o._state = old * 6364136223846793005ULL + o._step
	local mixed = tobit(rshift(bit.bxor(rshift(old, 18), old), 27))
	local turn = tonumber(rshift(old, 59))
	return bit.ror(mixed, turn) % 4294967296
end
local function pcg_range(o, min, max)
	if max < min then error("Invalid range (max < min)", 3) end
	local bound = max - min + 1
	if bound == 1 then return min end
	if bound == 4294967296 then return tobit(pcg_next(o) + min) end
	local least = 4294967296 % bound
	local r = pcg_next(o)
	while r < least do r = pcg_next(o) end
	return r % bound + min
end
local function limits(min, max)
	return tonumber(min) and int(min, 1) or -2147483648, tonumber(max) and int(max, 2) or 2147483647
end
function pcg.next(o, min, max)
	check(Pcg, o, "PcgRandom")
	return pcg_range(o, limits(min, max))
end
function pcg.rand_normal_dist(o, min, max, trials)
	check(Pcg, o, "PcgRandom")
	min, max = limits(min, max)
	trials = tonumber(trials) and int(trials, 3) or 6
	if trials < 1 then error("bad argument #3 to 'rand_normal_dist' (at least one trial expected)", 2) end
	local sum = 0
	for _ = 1, trials do sum = tobit(sum + pcg_range(o, min, max)) end
	local mean = f32(f32(sum) / trials)
	return tobit(truncated(mean < 0 and f32(mean - 0.5) or f32(mean + 0.5)))
end
local function hex(v) return bit.tohex(v, 16) end
function pcg.get_state(o)
	check(Pcg, o, "PcgRandom")
	-- Luanti pads only the first number.
	local step = hex(o._step):gsub("^0+", "")
	return hex(o._state) .. (step == "" and "0" or step)
end
local function from_hex(s)
	local v = 0ULL
	for i = 1, #s do
		local digit = tonumber(s:sub(i, i), 16)
		if not digit then break end
		v = v * 16 + digit
	end
	return v
end
function pcg.set_state(o, s)
	check(Pcg, o, "PcgRandom")
	s = E.text(s, 1)
	if #s ~= 32 then error("PcgRandom:set_state: Expected hex string of 32 characters", 2) end
	o._state, o._step = from_hex(s:sub(1, 16)), from_hex(s:sub(17))
end
ffi.metatype(Pcg, { __index = pcg })
function E.globals_PcgRandom(seed, sequence)
	seed = truncated(E.number(seed, 1))
	sequence = tonumber(sequence)
	local o = Pcg(0, bor(lshift(sequence and ffi.cast("uint64_t", ffi.cast("int64_t", sequence)) or 0xda3e39cb94b95bdbULL, 1), 1ULL))
	pcg_next(o)
	o._state = o._state + ffi.cast("uint64_t", seed)
	pcg_next(o)
	return o
end

E.struct_methods[Lcg], E.struct_methods[Pcg] = lcg, pcg

-- SecureRandom: numbers from the operating system ---------------------------------------------------------------------

local secure = {}
local secure_meta = E.class("SecureRandom", secure)
function secure.next_bytes(o, count)
	if not E.is(o, secure) then error("bad argument #1 (SecureRandom expected)", 2) end
	count = tonumber(count) and truncated(tonumber(count)) or 1
	-- Negative counts are large ones in C.
	if not (count >= 0 and count <= 2048) then count = 2048 end
	return E.answer(E.bl_random_bytes(E.engine, count)) or error("SecureRandom: Failed to find secure random device on system", 2)
end
function E.globals_SecureRandom() return setmetatable({}, secure_meta) end

-- Noise --------------------------------------------------------------------------------------------------------------

-- What noise objects compute with; mods cannot change it.
local params = setmetatable({}, { __mode = "k" })
ffi.cdef("typedef struct { float offset, scale, sx, sy, sz, persist, lacunarity; int32_t seed; uint32_t octaves, flags; } bl_noise;")
local Params = ffi.typeof("bl_noise")
local floats = ffi.typeof("const float *")
local FLAGS = { defaults = 1, eased = 2, absvalue = 4 }

local function finite(v, axis)
	if type(v) ~= "number" then error(("Invalid vector coordinate %s (expected number got %s)."):format(axis, type(v)), 4) end
	v = f32(v)
	if v ~= v or v == math.huge or v == -math.huge then error("Invalid float value for '" .. axis .. "' (NaN or infinity)", 4) end
	return v
end
local function single(v, n)
	v = f32(E.number(v, n, 3))
	if v ~= v or v == math.huge or v == -math.huge then error("Invalid number value (NaN or infinity)", 3) end
	return v
end

local function read_params(t)
	local p = Params(0, 1, 250, 250, 250, 0.6, 2, 12345, 3, 1)
	p.offset, p.scale = tonumber(t.offset) or 0, tonumber(t.scale) or 1
	p.persist = tonumber(t.persistence) or tonumber(t.persist) or 0.6
	p.lacunarity = tonumber(t.lacunarity) or 2
	p.seed = tobit(truncated(tonumber(t.seed) or 12345))
	p.octaves = band(truncated(tonumber(t.octaves) or 3), 65535)
	if type(t.flags) == "string" or type(t.flags) == "table" then
		local on = {}
		if type(t.flags) == "string" then
			for word in t.flags:gmatch("[^,]+") do
				word = word:match("^%s*(.-)%s*$"):lower()
				if word:sub(1, 2) == "no" then on[word:sub(3)] = false else on[word] = true end
			end
		else
			on = t.flags
		end
		p.flags = 0
		for name, value in pairs(FLAGS) do if on[name] then p.flags = p.flags + value end end
	end
	local spread = t.spread
	if type(spread) == "table" then
		p.sx, p.sy, p.sz = tonumber(spread.x) or 0, tonumber(spread.y) or 0, tonumber(spread.z) or 0
	elseif tonumber(spread) then
		p.sx, p.sy, p.sz = spread, spread, spread
	else
		p.sx, p.sy, p.sz = 0, 0, 0
	end
	return p
end
E.read_noise = read_params

local function params_of(first, octaves, persist, spread)
	if type(first) == "table" then return read_params(first) end
	local p = Params(0, 1, 250, 250, 250, 0.6, 2, 12345, 3, 1)
	p.seed, p.octaves = int(first, 1), band(int(octaves, 2), 65535)
	p.persist, p.sx = single(persist, 3), single(spread, 4)
	p.sy, p.sz = p.sx, p.sx
	return p
end

local noise = {}
local noise_meta = E.class("ValueNoise", noise)
local function noise_of(o, name)
	return params[o] or error("bad argument #1 (" .. name .. " expected)", 3)
end
local function table_of(pos) if type(pos) ~= "table" then error("Invalid vector (expected table got " .. type(pos) .. ").", 3) end end
local function point(p, dims, x, y, z) return E.bl_noise_at(ffi.cast(floats, p), 7, p.seed, p.octaves, p.flags, dims, x, y, z) end
function noise.get_2d(o, pos)
	local p = noise_of(o, "ValueNoise")
	table_of(pos)
	return point(p, 2, finite(pos.x, "x"), finite(pos.y, "y"), 0)
end
function noise.get_3d(o, pos)
	local p = noise_of(o, "ValueNoise")
	table_of(pos)
	return point(p, 3, finite(pos.x, "x"), finite(pos.y, "y"), finite(pos.z, "z"))
end
noise.get2d, noise.get3d = noise.get_2d, noise.get_3d
local function noise_with(p)
	local o = setmetatable({}, noise_meta)
	params[o] = p
	return o
end
function E.globals_ValueNoise(...) return noise_with(params_of(...)) end
function core.get_value_noise(...)
	if not E.world_handle then return end
	local p = params_of(...)
	p.seed = tobit(p.seed + E.seed_number)
	return noise_with(p)
end

local map = {}
local map_meta = E.class("ValueNoiseMap", map)
local function new_map(np, size, add)
	if type(np) ~= "table" then return end
	local p = read_params(np)
	local x, y, z = E.node_pos(size)
	-- Sizes count without a sign, and nothing is smaller than one.
	x, y, z = math.max(1, x), math.max(1, y), math.max(1, z)
	if x * y * z > 134217728 then error("Invalid noise params", 2) end
	local problem = E.bl_noise_check(ffi.cast(floats, p), 7, p.octaves, x, y, z)
	if problem == 1 then error("Invalid noise params", 2) end
	if problem == 2 then error("A noise parameter has too many octaves", 2) end
	p.seed = tobit(p.seed + add)
	local o = setmetatable({}, map_meta)
	params[o] = { p = p, nx = x, ny = y, nz = z, n = x * y * z, out = ffi.new("float[?]", x * y * z) }
	return o
end
function E.globals_ValueNoiseMap(np, size) return new_map(np, size, 0) end
function core.get_value_noise_map(np, size)
	if not E.world_handle then return end
	return new_map(np, size, E.seed_number)
end

local function fill(m, dims, x, y, z, nz, n)
	local p = m.p
	if E.bl_noise_map(ffi.cast(floats, p), 7, p.seed, p.octaves, p.flags, dims, x, y, z, m.nx, m.ny, nz, m.out, n) == 0 then error("Invalid noise params", 4) end
end
local function flat(m, pos)
	table_of(pos)
	fill(m, 2, finite(pos.x, "x"), finite(pos.y, "y"), 0, 1, m.nx * m.ny)
end
local function deep(m, pos)
	table_of(pos)
	local x, y, z = finite(pos.x, "x"), finite(pos.y, "y"), finite(pos.z, "z")
	if m.nz <= 1 then return false end
	fill(m, 3, x, y, z, m.nz, m.n)
	return true
end
local function list(m, n, buffer)
	local out, from = type(buffer) == "table" and buffer or E.new_array(n), m.out
	for i = 1, n do out[i] = from[i - 1] end
	return out
end
local function rows(m, at)
	local out, from = {}, m.out
	for y = 1, m.ny do
		local row = E.new_array(m.nx)
		for x = 1, m.nx do row[x] = from[at + x - 1] end
		out[y], at = row, at + m.nx
	end
	return out
end
function map.get_2d_map(o, pos)
	local m = noise_of(o, "ValueNoiseMap")
	flat(m, pos)
	return rows(m, 0)
end
function map.get_2d_map_flat(o, pos, buffer)
	local m = noise_of(o, "ValueNoiseMap")
	flat(m, pos)
	return list(m, m.nx * m.ny, buffer)
end
function map.get_3d_map(o, pos)
	local m = noise_of(o, "ValueNoiseMap")
	if not deep(m, pos) then return end
	local out = {}
	for z = 1, m.nz do out[z] = rows(m, (z - 1) * m.nx * m.ny) end
	return out
end
function map.get_3d_map_flat(o, pos, buffer)
	local m = noise_of(o, "ValueNoiseMap")
	if not deep(m, pos) then return end
	return list(m, m.n, buffer)
end
function map.calc_2d_map(o, pos) flat(noise_of(o, "ValueNoiseMap"), pos) end
function map.calc_3d_map(o, pos) deep(noise_of(o, "ValueNoiseMap"), pos) end
function map.get_map_slice(o, offset, size, buffer)
	local m = noise_of(o, "ValueNoiseMap")
	local ox, oy, oz = E.node_pos(offset)
	local sx, sy, sz = E.node_pos(size)
	local function span(from, count, all)
		from, count = band(from, 65535), band(count, 65535)
		if from == 0 then return 0, all end
		return math.min(from - 1, all), math.min(from - 1 + count, all)
	end
	local x1, x2 = span(ox, sx, m.nx)
	local y1, y2 = span(oy, sy, m.ny)
	local z1, z2 = span(oz, sz, m.nz)
	local out, n = type(buffer) == "table" and buffer or {}, 0
	for z = z1, z2 - 1 do for y = y1, y2 - 1 do for x = x1, x2 - 1 do
		n = n + 1
		out[n] = m.out[(z * m.ny + y) * m.nx + x]
	end end end
	return out
end
for new, old in pairs({ get_2d_map = "get2dMap", get_2d_map_flat = "get2dMap_flat", get_3d_map = "get3dMap", get_3d_map_flat = "get3dMap_flat",
	calc_2d_map = "calc2dMap", calc_3d_map = "calc3dMap", get_map_slice = "getMapSlice" }) do map[old] = map[new] end

local noise_size = ffi.sizeof(Params)
E.packable("p", noise_meta, function(o) return ffi.string(params[o], noise_size) end, function(data)
	local p = Params()
	ffi.copy(p, data, noise_size)
	return noise_with(p)
end)
E.packable("q", map_meta, function(o)
	local m = params[o]
	return ffi.string(m.p, noise_size) .. ("%d %d %d"):format(m.nx, m.ny, m.nz)
end, function(data)
	local p, x, y, z = Params(), data:sub(noise_size + 1):match("(%d+) (%d+) (%d+)")
	ffi.copy(p, data, noise_size)
	x, y, z = tonumber(x), tonumber(y), tonumber(z)
	local o = setmetatable({}, map_meta)
	params[o] = { p = p, nx = x, ny = y, nz = z, n = x * y * z, out = ffi.new("float[?]", x * y * z) }
	return o
end)
