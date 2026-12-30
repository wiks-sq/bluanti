-- Schematics: reading .mts files and Lua tables, and turning them back into tables.
local E, core = ...
local floor, text = math.floor, E.text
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

local function probability(value, default)
	value = floor(tonumber(value) or default)
	return floor((value < 0 and 0 or value > 255 and 255 or value) / 2)
end

local function from_table(def)
	local size = def.size
	if type(size) ~= "table" or type(def.data) ~= "table" then return nil end
	local out = { size = { x = size.x, y = size.y, z = size.z }, slices = {}, names = {}, ids = {}, chance = {}, param2 = {} }
	local count, seen = size.x * size.y * size.z, {}
	if #def.data ~= count then
		E.log(1, ("read_schematic_def: incorrect number of nodes provided in raw schematic data (got %d, expected %d)."):format(#def.data, count))
		return nil
	end
	for i = 1, count do
		local node = def.data[i]
		local name = node.name
		if not seen[name] then
			out.names[#out.names + 1] = name
			seen[name] = #out.names - 1
		end
		out.ids[i] = seen[name]
		out.chance[i] = probability(node.prob or node.param1, 255) + (node.force_place and FORCE or 0)
		out.param2[i] = floor(tonumber(node.param2) or 0) % 256
	end
	for y = 1, size.y do out.slices[y] = PROBABILITY end
	for _, slice in ipairs(def.yslice_prob or {}) do
		local y = slice.ypos
		if y and y >= 0 and y < size.y then out.slices[y + 1] = probability(slice.prob, 255) end
	end
	return out
end

local registered = {}

-- Loads a schematic from what Lua code may pass for one: a handle, a name, a table or a file.
function E.load_schematic(what, replace)
	if type(what) == "number" then
		local index = E.handle_index(what, "schematic")
		return index and registered[index + 1]
	end
	local out
	if type(what) == "table" then
		out = from_table(what)
	elseif type(what) == "string" then
		if registered[what] then return registered[what] end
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
	end
	if out and type(replace) == "table" then
		-- Either { old = new } or a list of { old, new } pairs.
		local map = {}
		for k, v in pairs(replace) do
			if type(v) == "table" then map[v[1]] = v[2] else map[k] = v end
		end
		for i, name in ipairs(out.names) do out.names[i] = map[name] or name end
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
	local s = E.load_schematic(what)
	if not s then
		E.log(1, "read_schematic: failed to get schematic")
		return nil
	end
	return E.schematic_table(s, type(options) == "table" and options.write_yslice_prob or "all")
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
	local s = E.load_schematic(what)
	if not s then
		E.log(1, "serialize_schematic: failed to get schematic")
		return nil
	end
	options = type(options) == "table" and options or {}
	if format == "lua" then return to_lua(s, options.lua_use_comments, floor(tonumber(options.lua_num_indent_spaces) or 0)) end
	return to_mts(s)
end

function core.register_schematic(what, replace)
	if type(what) == "number" then return nil end
	local s = E.load_schematic(what, replace)
	if not s then return nil end
	registered[#registered + 1] = s
	if type(what) == "table" and type(what.name) == "string" and what.name ~= "" then registered[what.name] = s end
	return E.handle("schematic", #registered - 1)
end
function core.clear_registered_schematics() registered = {} end
