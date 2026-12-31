-- Values on their way to another Lua state: tables with everything in them, functions without what they capture, and the
-- engine objects that Luanti lets through. The bytes come from here only, never from a mod, so reading them back is safe.
local E, core = ...
local ffi, raw = E.ffi, E.raw
local type, pairs, error, setmetatable, rawset = type, pairs, error, setmetatable, rawset
local dump, loadstring, getfenv, setfenv, trusted = string.dump, loadstring, getfenv, setfenv, _G
local byte, sub, char, concat = string.byte, string.sub, string.char, table.concat
local raw_meta = raw.debug_getmetatable

local number_box, count_box = ffi.new("double[1]"), ffi.new("uint32_t[1]")
local function number_bytes(v)
	number_box[0] = v
	return ffi.string(number_box, 8)
end
local function count_bytes(n)
	count_box[0] = n
	return ffi.string(count_box, 4)
end

-- How engine objects travel, by the letter that stands for them: a function that gives the bytes of one, and one that
-- makes it anew. `E.packers` finds the letter by metatable, or by type for structs.
local packers, makers = {}, {}
E.packers = packers
function E.packable(letter, key, write, read) packers[key], makers[letter] = { letter = letter, write = write }, read end
local function packer_of(v, kind)
	if kind == "table" then return packers[raw_meta(v)] end
	for ctype in pairs(E.struct_methods) do if ffi.istype(ctype, v) then return packers[ctype] end end
end

-- The bytes of a value, and whether there are engine objects in it. An error names what cannot travel.
function E.pack(value)
	local out, n, seen, objects, special = {}, 0, {}, 0, false
	local known = core.known_metatables or {}
	local function put(s)
		n = n + 1
		out[n] = s
	end
	local function text(s)
		put(count_bytes(#s))
		put(s)
	end
	local function write(v)
		local kind = type(v)
		if v == nil then return put("0") end
		if kind == "boolean" then return put(v and "1" or "2") end
		if kind == "number" then
			put("n")
			return put(number_bytes(v))
		elseif kind == "string" then
			put("s")
			return text(v)
		end
		if seen[v] then
			put("r")
			return put(count_bytes(seen[v]))
		end
		local packer = (kind == "table" or kind == "cdata") and packer_of(v, kind)
		if packer then
			special = true
			put(packer.letter)
			text(packer.write(v))
		elseif kind == "function" then
			local ok, code = pcall(dump, v)
			-- Functions of the engine are written in C in Luanti. A few of LuaJIT's own can be packed there too.
			if not ok or getfenv(v) == trusted and not raw.getinfo(v, "S").short_src:find("^%[builtin:") then error("Unable to dump function", 0) end
			put("f")
			text(code)
		elseif kind == "cdata" or kind == "table" and E.is_object(v) then
			error("Cannot serialize unsupported userdata", 0)
		elseif kind ~= "table" then
			error("Cannot serialize type " .. kind, 0)
		end
		objects = objects + 1
		seen[v] = objects
		if kind ~= "table" or packer then return end
		put("t")
		for k, item in next, v do
			write(k)
			write(item)
		end
		local meta = raw_meta(v)
		local name = meta and known[meta]
		if type(name) == "string" then
			put("m")
			text(name)
		else
			put("e")
		end
	end
	write(value)
	return concat(out), special
end

function E.unpack(s)
	local at, objects, count = 1, {}, 0
	local known = core.known_metatables or {}
	local bytes = ffi.cast("const uint8_t *", s)
	local function number(n)
		ffi.copy(n == 8 and number_box or count_box, bytes + at - 1, n)
		at = at + n
		return n == 8 and number_box[0] or count_box[0]
	end
	local function text()
		local n = number(4)
		at = at + n
		return sub(s, at - n, at - 1)
	end
	local function keep(v)
		count = count + 1
		objects[count] = v
		return v
	end
	local function read()
		local kind = byte(s, at)
		at = at + 1
		if kind == 110 then return number(8)
		elseif kind == 115 then return text()
		elseif kind == 49 then return true
		elseif kind == 50 then return false
		elseif kind == 48 then return nil
		elseif kind == 114 then return objects[number(4)]
		elseif kind == 102 then
			local f = loadstring(text())
			return keep(setfenv(f, E.sandbox))
		elseif kind == 116 then
			local t = keep({})
			while true do
				local next_kind = byte(s, at)
				if next_kind == 101 or next_kind == 109 then break end
				local k = read()
				rawset(t, k, read())
			end
			at = at + 1
			if byte(s, at - 1) == 109 then
				local meta = known[text()]
				if type(meta) == "table" then setmetatable(t, meta) end
			end
			return t
		end
		return keep(makers[char(kind)](text()))
	end
	return read()
end

function core.serialize_roundtrip(...)
	if select("#", ...) == 0 then return nil end
	local ok, data = pcall(E.pack, (...))
	if not ok then error(data, 2) end
	return E.unpack(data)
end

-- What other Lua states need to know of the game: each part of the engine gives something that can travel and takes it on
-- the other side.
E.parts = {}
function E.add_part(name, give, take) E.parts[name] = { give = give, take = take } end
