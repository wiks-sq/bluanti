-- The globals mods see: the same whitelist as Luanti's mod security, and file access checked by the engine.
local E, core = ...
local ffi, raw, engine = E.ffi, E.raw, E.engine
local type, getmetatable, tostring, error, select = type, getmetatable, tostring, error, select
local loadstring, open, getinfo = loadstring, io.open, debug.getinfo
-- Mods can replace the methods of strings, so checks that matter call the originals.
local byte, gsub, find = string.byte, string.gsub, string.find

-- Method tables of the engine's objects. Luanti makes them userdata, and mods check for that.
local classes = {}

-- Makes a class of engine objects. Objects are plain tables here; `getmetatable` shows mods only the methods.
function E.class(name, methods, extra)
	local meta = { __index = methods, __metatable = methods, __tostring = function() return name end }
	for k, v in pairs(extra or {}) do meta[k] = v end
	classes[methods] = name
	return meta
end

function E.is(value, methods) return type(value) == "table" and getmetatable(value) == methods end

local function sandbox_type(...)
	if select("#", ...) == 0 then error("bad argument #1 to 'type' (value expected)", 2) end
	local value = ...
	local kind = type(value)
	if kind == "table" then
		local meta = getmetatable(value)
		if meta ~= nil and classes[meta] then return "userdata" end
	elseif kind == "cdata" then
		return "userdata"
	end
	return kind
end

-- Engine objects that are structs: their type and their methods.
E.struct_methods = {}
local function sandbox_getmetatable(value)
	if type(value) == "cdata" then
		for ctype, methods in pairs(E.struct_methods) do if ffi.istype(ctype, value) then return methods end end
		return nil
	end
	return getmetatable(value)
end

local function copy(from, names)
	local out = {}
	for name in names:gmatch("%S+") do out[name] = from[name] end
	return out
end

local function safe_loadstring(code, name)
	if type(code) == "function" then
		local parts = {}
		while true do
			local part = code()
			if part == nil or part == "" then break end
			if type(part) ~= "string" then return nil, "reader function must return a string" end
			parts[#parts + 1] = part
		end
		code = table.concat(parts)
	elseif type(code) ~= "string" then
		error("bad argument #1 to 'loadstring' (string expected, got " .. type(code) .. ")", 2)
	end
	if byte(code, 1) == 27 then return nil, "Bytecode prohibited when mod security is enabled." end
	return loadstring(code, name or code, "t")
end

-- Loads a script the engine chose itself, or one that has passed the check.
function E.load_file(path)
	local file, problem = open(path, "rb")
	if not file then return nil, problem end
	local code = file:read("*a")
	file:close()
	if not code then return nil, "cannot read " .. path end
	if byte(code, 1) == 35 then code = gsub(code, "^[^\n]*", "", 1) end
	return safe_loadstring(code, "@" .. path)
end

-- The real path when a mod may use it that way. Fails like Luanti does otherwise.
function E.check_path(path, write)
	if type(path) ~= "string" then error("bad argument #1 (string expected, got " .. type(path) .. ")", 3) end
	-- The system reads a path up to its first zero byte, so the check must too.
	path = path:match("^%Z*")
	local rights = E.bl_allowed(engine, path, #path)
	if rights < (write and 2 or 1) then
		error(("Mod security: Blocked attempted %s %s"):format(write and "write to" or "read from", path), 3)
	end
	return E.answer(0)
end

local function safe_loadfile(path)
	if path == nil then error("loadfile without a file is not supported", 2) end
	E.check_path(path, false)
	return E.load_file(path)
end

local MODES = { r = false, rb = false, w = true, wb = true, a = true, ab = true, ["r+"] = true, ["r+b"] = true,
	["rb+"] = true, ["w+"] = true, ["w+b"] = true, ["wb+"] = true, ["a+"] = true, ["a+b"] = true, ["ab+"] = true }

local function safe_open(path, mode)
	mode = mode or "r"
	local write = MODES[mode]
	if write == nil then error("Invalid mode", 2) end
	return open(E.check_path(path, write), mode)
end

local function build()
	local G = copy(_G, "assert collectgarbage error getfenv ipairs next pairs pcall rawequal rawget rawset select setfenv "
		.. "setmetatable tonumber tostring unpack _VERSION xpcall")
	G._G, G.core, G.type, G.getmetatable = G, core, sandbox_type, sandbox_getmetatable
	G.DIR_DELIM, G.PLATFORM, G.INIT = "/", "Linux", E.env
	for _, lib in ipairs({ "coroutine", "string", "table", "math", "bit" }) do
		local new = {}
		for k, v in pairs(_G[lib]) do new[k] = v end
		G[lib] = new
	end
	-- Mods must not reach the trusted environment or change it for others.
	local getfenv, setfenv, dump, trusted = getfenv, setfenv, string.dump, _G
	local function guarded(level)
		if type(level) == "number" and level > 0 then level = level + 1 end
		return level == nil and 2 or level
	end
	function G.getfenv(f)
		local env = getfenv(guarded(f))
		return env == trusted and G or env
	end
	function G.string.dump(f, strip)
		if type(f) ~= "function" or getfenv(f) == trusted then error("unable to dump given function", 2) end
		return dump(f, strip)
	end
	function G.setfenv(f, env)
		f = guarded(f)
		if getfenv(f) == trusted then error("'setfenv' cannot change environment of given object", 2) end
		return setfenv(f, env)
	end

	G.loadstring = safe_loadstring
	G.load = safe_loadstring
	G.loadfile = safe_loadfile
	function G.dofile(path)
		if path == nil then error("dofile without a file is not supported", 2) end
		E.check_path(path, false)
		local chunk, problem = E.load_file(path)
		if not chunk then error(problem, 0) end
		return chunk()
	end
	function G.require() error("require() is disabled when mod security is on.", 2) end

	local io, os, debug = io, os, debug
	G.io = copy(io, "close flush read type write")
	G.io.open = safe_open
	function G.io.input(file)
		if type(file) == "string" then file = assert(safe_open(file, "r")) end
		return io.input(file)
	end
	function G.io.output(file)
		if type(file) == "string" then file = assert(safe_open(file, "w")) end
		return io.output(file)
	end
	function G.io.lines(path, ...)
		if path == nil then return io.lines() end
		return io.lines(E.check_path(path, false), ...)
	end

	G.os = copy(os, "clock date difftime getenv time")
	function G.os.remove(path) return os.remove(E.check_path(path, true)) end
	function G.os.rename(from, to)
		from = E.check_path(from, true)
		return os.rename(from, E.check_path(to, true))
	end
	function G.os.setlocale(locale, category)
		if locale ~= nil then return nil end
		return os.setlocale(nil, category)
	end

	G.debug = copy(debug, "gethook traceback upvalueid sethook debug")
	-- Shows no functions of the call stack, only one that the mod has anyway.
	function G.debug.getinfo(thread, f, what)
		if type(thread) ~= "thread" then thread, f, what = nil, thread, f end
		if type(f) == "number" and not thread and f > 0 then f = f + 1 end
		if what and find(what, "[^>SlnufL]") then error("bad argument to 'getinfo' (invalid option)", 2) end
		if type(f) ~= "function" then what = gsub(what or "Slnu", "f", "") end
		-- Not a tail call: the level counted this function in.
		local info
		if thread then info = getinfo(thread, f, what or "Slnuf") else info = getinfo(f, what or "Slnuf") end
		return info
	end
	G.package = copy(package, "config cpath path")
	G.jit = copy(jit, "arch flush off on opt os status version version_num")
	for name, make in pairs(E.classes) do G[name] = make end
	return G
end

-- From here on every new chunk runs with the restricted globals.
function E.close_sandbox()
	local G = build()
	getmetatable("").__index = G.string
	E.sandbox = G
	setfenv(0, G)
end
