-- Helpers that need nothing from the world: logging, JSON, files, encoding.
local E, core = ...
local engine = E.engine
local type, tostring, tonumber, floor, concat = type, tostring, tonumber, math.floor, table.concat
local LEVELS = { none = 0, error = 1, warning = 2, action = 3, info = 4, verbose = 5, trace = 6 }

function E.log(level, text) E.bl_log(engine, level, text, #text) end

-- Like luaL_checkstring: numbers count as text.
function E.text(value, n, level)
	if type(value) == "string" then return value end
	if type(value) == "number" then return tostring(value) end
	error(("bad argument #%d (string expected, got %s)"):format(n, value == nil and "no value" or type(value)), (level or 2) + 1)
end
function E.number(value, n, level)
	local x = tonumber(value)
	if x then return x end
	error(("bad argument #%d (number expected, got %s)"):format(n, value == nil and "no value" or type(value)), (level or 2) + 1)
end
local text = E.text
-- A key that has to be text. Luanti fails for numbers, because reading one as text confuses its walk through the table.
function E.text_key(key)
	if type(key) == "number" then error("invalid key to 'next'", 0) end
	return E.text(key, 1, 3)
end
function E.copy_table(t)
	local out = {}
	for k, v in pairs(t) do out[k] = type(v) == "table" and E.copy_table(v) or v end
	return out
end

local warned = {}
function E.deprecated(message, level)
	local mode = core.settings:get("deprecated_lua_api_handling") or "log"
	if mode == "none" then return end
	local info = E.raw.getinfo((level or 1) + 2, "Sl")
	local place = info and ("%s:%d"):format(info.short_src, info.currentline or 0) or "?"
	if mode == "error" then error(message .. " (at " .. place .. ")", (level or 1) + 2) end
	if warned[message .. place] then return end
	warned[message .. place] = true
	E.log(2, message .. " (at " .. place .. ")")
end

function core.log(level, message, depth)
	if message == nil then return E.log(0, text(level, 1)) end
	level, message = text(level, 1), text(message, 2)
	if level == "deprecated" then return E.deprecated(message, (depth or 2) - 1) end
	if not LEVELS[level] then E.log(2, "Tried to log at unknown level '" .. level .. "'. Defaulting to \"none\".") end
	E.log(LEVELS[level] or 0, message)
end
function core.print(...)
	local parts = { ... }
	for i = 1, select("#", ...) do parts[i] = tostring(parts[i]) end
	E.log(0, concat(parts, "\t"))
end

function core.get_us_time() return floor(E.bl_clock(engine) * 1e6) end
function core.get_builtin_path() return E.share .. "/builtin/" end
function core.get_user_path() return E.user end
function core.get_version()
	return { project = "Luanti", string = "5.18.1", proto_min = 37, proto_max = 54, is_dev = false }
end
function core.is_yes(value)
	if type(value) == "boolean" then return value end
	local s = tostring(value):lower():match("^%s*(.-)%s*$")
	return s == "y" or s == "yes" or s == "true" or (tonumber(s:match("^[+-]?%d+")) or 0) ~= 0
end

-- JSON -------------------------------------------------------------------------------------------------------------

local MAX_DEPTH = 1024
local ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
-- Styled output keeps to ASCII, the short form does not.
local function escape_wide(c)
	local a, b, d, e = c:byte(1, 4)
	local code = #c == 2 and (a % 32) * 64 + b % 64 or #c == 3 and (a % 16) * 4096 + b % 64 * 64 + d % 64
		or (a % 8) * 262144 + b % 64 * 4096 + d % 64 * 64 + e % 64
	if code < 0x10000 then return ("\\u%04x"):format(code) end
	code = code - 0x10000
	return ("\\u%04x\\u%04x"):format(0xd800 + floor(code / 1024), 0xdc00 + code % 1024)
end
local function quote(s, ascii)
	s = s:gsub('[%c"\\]', function(c) return ESCAPES[c] or (c ~= "\127" and ("\\u%04x"):format(c:byte())) or c end)
	if ascii then s = s:gsub("[\194-\244][\128-\191]+", escape_wide) end
	return '"' .. s .. '"'
end

-- `indent` is nil for the short form. `after_name` tells that a name stands on the line already.
local function write_value(value, out, depth, indent, after_name)
	if depth == 0 then error("depth exceeds MAX_JSON_DEPTH", 0) end
	local kind = type(value)
	if value == nil or value == E.null then
		out[#out + 1] = "null"
	elseif kind == "boolean" then
		out[#out + 1] = tostring(value)
	elseif kind == "number" then
		if value ~= value then
			out[#out + 1] = "null"
		elseif value == math.huge or value == -math.huge then
			out[#out + 1] = value > 0 and "1e+9999" or "-1e+9999"
		elseif floor(value) == value and value >= -2 ^ 63 and value < 2 ^ 63 then
			out[#out + 1] = ("%.0f"):format(value == 0 and 0 or value)
		else
			out[#out + 1] = ("%.17g"):format(value)
		end
	elseif kind == "string" then
		out[#out + 1] = quote(value, indent)
	elseif kind == "table" and not E.is_object(value) then
		local list, highest, keys = nil, 0, {}
		for k in pairs(value) do
			local is_number = type(k) == "number"
			if not is_number and type(k) ~= "string" then error("Can't use non-string, non-integer indices in JSON", 0) end
			if list ~= nil and list ~= is_number then error("Can't mix array and object values in JSON", 0) end
			list = is_number
			if is_number then
				if k < 1 then error("Can't use zero-based or negative indexes in JSON", 0) end
				if floor(k) ~= k then error("Can't use indices with a fractional part in JSON", 0) end
				if k > 2 ^ 24 then error("JSON array is too long", 0) end
				if k > highest then highest = k end
			else
				keys[#keys + 1] = k
			end
		end
		if list == nil then
			out[#out + 1] = "null"
			return
		end
		local inner = indent and indent .. "\t"
		local separator = indent and ",\n" .. inner or ","
		out[#out + 1] = (after_name and "\n" .. indent or "") .. (list and "[" or "{") .. (indent and "\n" .. inner or "")
		if list then
			for i = 1, highest do
				if i > 1 then out[#out + 1] = separator end
				write_value(value[i], out, depth - 1, inner)
			end
		else
			table.sort(keys)
			for i, k in ipairs(keys) do
				if i > 1 then out[#out + 1] = separator end
				out[#out + 1] = quote(k, indent) .. (indent and " : " or ":")
				write_value(value[k], out, depth - 1, inner, indent ~= nil)
			end
		end
		out[#out + 1] = (indent and "\n" .. indent or "") .. (list and "]" or "}")
	else
		error("Can only store booleans, numbers, strings, objects, arrays, and null in JSON", 0)
	end
end

function core.write_json(value, styled)
	local out = {}
	local ok, problem = pcall(write_value, value, out, MAX_DEPTH, styled and "" or nil)
	if not ok then return nil, problem end
	return concat(out) .. (styled and "\n" or "")
end

-- For trusted code: E.null stands for null, and problems are errors.
E.null = setmetatable({}, { __tostring = function() return "null" end })
function E.write_json(value)
	local out = {}
	write_value(value, out, MAX_DEPTH, nil)
	return concat(out)
end

local UNESCAPES = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
local function utf8(c)
	if c < 0x80 then return string.char(c) end
	if c < 0x800 then return string.char(0xc0 + floor(c / 64), 0x80 + c % 64) end
	if c < 0x10000 then return string.char(0xe0 + floor(c / 4096), 0x80 + floor(c / 64) % 64, 0x80 + c % 64) end
	return string.char(0xf0 + floor(c / 262144), 0x80 + floor(c / 4096) % 64, 0x80 + floor(c / 64) % 64, 0x80 + c % 64)
end

local function read_json(s, null)
	local at = 1
	local function fail(what) error(("%s at byte %d"):format(what, at), 0) end
	local function skip()
		at = s:find("[^ \t\r\n]", at) or #s + 1
		-- Comments, as in C++.
		local _, stop = s:find("^/%*.-%*/", at)
		if not stop then _, stop = s:find("^//[^\n]*", at) end
		if stop then
			at = stop + 1
			return skip()
		end
	end
	local function read_text()
		local parts = {}
		at = at + 1
		while true do
			local stop = s:find('["\\]', at)
			if not stop then fail("unfinished string") end
			parts[#parts + 1] = s:sub(at, stop - 1)
			at = stop + 1
			if s:byte(stop) == 34 then return concat(parts) end
			local c = s:sub(at, at)
			at = at + 1
			if c == "u" then
				local code = tonumber(s:match("^%x%x%x%x", at), 16) or fail("bad \\u escape")
				at = at + 4
				if code >= 0xd800 and code < 0xdc00 then
					local low = tonumber(s:match("^\\u(%x%x%x%x)", at), 16)
					if not low or low < 0xdc00 or low > 0xdfff then fail("bad surrogate pair") end
					code = 0x10000 + (code - 0xd800) * 1024 + low - 0xdc00
					at = at + 6
				end
				parts[#parts + 1] = utf8(code)
			else
				parts[#parts + 1] = UNESCAPES[c] or fail("bad escape")
			end
		end
	end
	local function read_value(depth)
		if depth == 0 then fail("nesting too deep") end
		skip()
		local c = s:sub(at, at)
		if c == "{" then
			local out = {}
			at = at + 1
			skip()
			if s:sub(at, at) == "}" then at = at + 1 return out end
			while true do
				skip()
				-- A comma after the last value is fine.
				if next(out) ~= nil and s:sub(at, at) == "}" then at = at + 1 return out end
				if s:sub(at, at) ~= '"' then fail("expected a name") end
				local name = read_text()
				skip()
				if s:sub(at, at) ~= ":" then fail("expected ':'") end
				at = at + 1
				out[name] = read_value(depth - 1)
				skip()
				local after = s:sub(at, at)
				at = at + 1
				if after == "}" then return out end
				if after ~= "," then fail("expected ',' or '}'") end
			end
		elseif c == "[" then
			local out, n = {}, 0
			at = at + 1
			skip()
			if s:sub(at, at) == "]" then at = at + 1 return out end
			while true do
				skip()
				-- A comma after the last value is fine.
				if n > 0 and s:sub(at, at) == "]" then at = at + 1 return out end
				n = n + 1
				out[n] = read_value(depth - 1)
				skip()
				local after = s:sub(at, at)
				at = at + 1
				if after == "]" then return out end
				if after ~= "," then fail("expected ',' or ']'") end
			end
		elseif c == '"' then
			return read_text()
		end
		for word, value in pairs({ ["true"] = true, ["false"] = false }) do
			if s:sub(at, at + #word - 1) == word then at = at + #word return value end
		end
		if s:sub(at, at + 3) == "null" then at = at + 4 return null end
		-- A minus alone counts as zero.
		if s:find("^-[^%d.eE+-]", at) or s:sub(at) == "-" then at = at + 1 return 0 end
		local number = s:match("^[+-]?%d+%.?%d*[eE]?[+-]?%d*", at)
		local value = number and tonumber((number:gsub("^%+", "")))
		if not value then fail("unexpected character") end
		at = at + #number
		return value
	end
	-- What follows the first value is ignored.
	return read_value(MAX_DEPTH)
end

function core.parse_json(s, null, return_error)
	s = text(s, 1)
	local ok, value = pcall(read_json, s, null)
	if ok then return value end
	if return_error then return nil, value end
	E.log(1, "Failed to parse json data: " .. tostring(value))
	E.log(1, #s <= 100 and 'data: "' .. s .. '"' or 'data: "' .. s:sub(1, 100) .. '"... (truncated)')
	return nil
end

-- Encoding ---------------------------------------------------------------------------------------------------------

local function convert(what, level, s) return E.answer(E.bl_text(engine, what, level, s, #s)) end
local function hash(what)
	return function(s, raw)
		local out = convert(what, 0, text(s, 1))
		if raw == true then return out end
		return (out:gsub(".", function(c) return ("%02x"):format(c:byte()) end))
	end
end
core.sha1, core.sha256 = hash(0), hash(1)
function core.encode_base64(s) return (convert(2, 0, text(s, 1)):gsub("=", "")) end
function core.decode_base64(s)
	s = text(s, 1)
	-- The padding at the end may be left out.
	if #s % 4 > 1 and not s:find("=", 1, true) then s = s .. ("="):rep(4 - #s % 4) end
	return convert(3, 0, s)
end
local METHODS = { deflate = 0, raw_deflate = 1, zstd = 2 }
local function read_method(name)
	if name == nil then return "deflate" end
	name = text(name, 2, 3)
	if METHODS[name] then return name end
	E.deprecated('Unknown compression method "' .. name .. '", defaulting to "deflate". You should pass a valid value.', 3)
	return "deflate"
end
function core.compress(s, method, level)
	method = read_method(method)
	if method == "deflate" or method == "raw_deflate" then
		return convert(method == "deflate" and 4 or 8, level and level >= 0 and level or 6, text(s, 1))
	end
	return convert(6, level or 3, text(s, 1))
end
function core.decompress(s, method)
	method = read_method(method)
	return convert(method == "deflate" and 5 or method == "zstd" and 7 or 9, 0, text(s, 1)) or error("decompress: the data is damaged or too large", 2)
end
local crc_table = E.ffi.new("uint32_t[256]")
for i = 0, 255 do
	local c = i
	for _ = 1, 8 do c = bit.bxor(bit.rshift(c, 1), bit.band(c, 1) * 0xedb88320) end
	crc_table[i] = c
end
local function crc32(s)
	local p, c = E.ffi.cast("const uint8_t *", s), -1
	for i = 0, #s - 1 do c = bit.bxor(bit.rshift(c, 8), bit.tobit(crc_table[bit.band(bit.bxor(c, p[i]), 255)])) end
	return bit.bnot(c)
end
local function be32(n)
	return string.char(bit.band(bit.rshift(n, 24), 255), bit.band(bit.rshift(n, 16), 255), bit.band(bit.rshift(n, 8), 255), bit.band(n, 255))
end
local function png_chunk(name, data) return be32(#data) .. name .. data .. be32(crc32(name .. data)) end

-- Builtin has checked the size. Pictures without transparency or colour take fewer bytes per pixel.
function core.encode_png(width, height, data, compression)
	local src, n = E.ffi.cast("const uint8_t *", data), width * height
	if #data < n * 4 then error("encode_png: too little data", 2) end
	local opaque, gray = compression == -1 or compression >= 2, true
	for i = 0, n - 1 do
		if src[i * 4 + 3] ~= 255 then opaque = false break end
		if src[i * 4] ~= src[i * 4 + 1] or src[i * 4 + 1] ~= src[i * 4 + 2] then gray = false end
	end
	local each = opaque and (gray and 1 or 3) or 4
	local rows = E.ffi.new("uint8_t[?]", (width * each + 1) * height)
	local at = 0
	for y = 0, height - 1 do
		at = at + 1
		for x = y * width, (y + 1) * width - 1 do
			for c = 0, each - 1 do rows[at + c] = src[x * 4 + c] end
			at = at + each
		end
	end
	local header = be32(width) .. be32(height) .. string.char(8, each == 1 and 0 or each == 3 and 2 or 6, 0, 0, 0)
	return "\137PNG\r\n\26\n" .. png_chunk("IHDR", header)
		.. png_chunk("IDAT", convert(4, compression < 0 and 6 or compression, E.ffi.string(rows, at))) .. png_chunk("IEND", "")
end

function core.urlencode(s)
	return (text(s, 1):gsub("[^%w%-_%.~]", function(c) return ("%%%02X"):format(c:byte()) end))
end
function core.is_valid_player_name(name)
	return type(name) == "string" and #name > 0 and #name <= 20 and not name:find("[^%w_-]")
end
function core.strip_escapes(s)
	s = text(s, 1)
	local out, at = {}, 1
	while true do
		local from = s:find("\27", at, true)
		if not from then break end
		out[#out + 1] = s:sub(at, from - 1)
		if s:sub(from + 1, from + 1) == "(" then
			-- A long sequence ends at the next parenthesis without a backslash before it.
			at = from + 2
			while at <= #s and s:sub(at, at) ~= ")" do at = at + (s:sub(at, at) == "\\" and 2 or 1) end
			at = at + 1
		else
			at = from + 2
		end
	end
	out[#out + 1] = s:sub(at)
	return concat(out)
end

-- Files ------------------------------------------------------------------------------------------------------------

local function file(what, path, more)
	more = more or ""
	return E.bl_file(engine, what, path, #path, more, #more) == 1
end
E.file = file
function core.mkdir(path) return file(0, E.check_path(path, true)) end
function core.rmdir(path, recursive) return file(recursive and 2 or 1, E.check_path(path, true)) end
function core.cpdir(from, to)
	from = E.check_path(from, false)
	return file(3, from, E.check_path(to, true))
end
function core.mvdir(from, to)
	from = E.check_path(from, true)
	return file(4, from, E.check_path(to, true))
end
function core.safe_file_write(path, content) return file(5, E.check_path(path, true), text(content, 2)) end
function core.path_exists(path) return file(6, E.check_path(path, false)) end
function core.get_dir_list(path, dirs)
	path = E.check_path(path, false)
	local out = {}
	for kind, name in (E.answer(E.bl_list(engine, path, #path)) or ""):gmatch("([df])(%Z+)%z") do
		if type(dirs) ~= "boolean" or dirs == (kind == "d") then out[#out + 1] = name end
	end
	return out
end

-- Loading state ----------------------------------------------------------------------------------------------------

function core.get_current_modname() return E.current_mod end
function core.get_last_run_mod() return E.current_mod or E.last_mod or "" end
function core.set_last_run_mod(name) E.last_mod = name end
function core.get_modnames(load_order)
	local out = {}
	for i, name in ipairs(E.mods) do out[i] = name end
	if not load_order then table.sort(out) end
	return out
end
function core.get_modpath(name)
	if name == "*builtin*" then return E.share .. "/builtin" end
	return E.mod_paths[text(name, 1)]
end
function core.get_worldpath() return E.world end
function core.get_mod_data_path()
	if not E.loading then error("get_mod_data_path can only be called at load time", 2) end
	local path = E.user .. "/mod_data/" .. E.current_mod
	file(0, path)
	return path
end
function core.get_game_info()
	return { id = E.game_id, title = E.game_title or E.game_id, author = E.game_author or "", path = E.game_path }
end
-- No mod is trusted with the real environment.
function core.request_insecure_environment() return nil end
function core.request_http_api() return nil end

function E.is_object(value) return E.sandbox.type(value) == "userdata" end
