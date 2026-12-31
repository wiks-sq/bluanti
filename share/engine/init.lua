-- Starts the Lua side of bluanti: gives Lua the engine's functions, closes the sandbox, then runs Luanti's builtin and
-- the mods. Files in this folder are trusted and may use LuaJIT's ffi; nothing they hand to mods may lead back to it.
local bridge = bridge
_G.bridge = nil

local ffi = require("ffi")
local E = {
	ffi = ffi,
	-- Loading mods still, so registering things is allowed.
	loading = true,
	raw = {
		type = type, getmetatable = getmetatable, debug_getmetatable = debug.getmetatable, loadstring = loadstring,
		io = io, os = os, open = io.open, getinfo = debug.getinfo,
	},
}

local engine = ffi.new("uint64_t[1]")
ffi.copy(engine, bridge.engine, 8)
engine = engine[0]
for name, f in pairs(bridge.calls) do
	E[name] = ffi.cast(f[2], f[1])
end
E.engine = engine
E.set_dispatch = bridge.set_dispatch

-- An empty table with room for `n` values.
local new_table = require("table.new")
function E.new_array(n) return new_table(n, 0) end

local mail = ffi.cast("struct { const uint8_t *p; size_t n; } *", bridge.mail)
E.mail, E.view = mail, bridge.view
-- Text that a Blood function left in the mailbox. `n` is what the function returned.
function E.answer(n)
	if n < 0 then return nil end
	return ffi.string(mail.p, mail.n)
end
function E.info(what) return E.answer(E.bl_info(engine, what)) end

E.share, E.user, E.world, E.game_path, E.game_id = E.info(0), E.info(1), E.info(2), E.info(3), E.info(4)
E.mods, E.mod_paths = {}, {}
for name, path in E.info(5):gmatch("(%Z+)%z(%Z+)%z") do
	E.mods[#E.mods + 1] = name
	E.mod_paths[name] = path
end

local core = {}
E.core = core
-- Which kind of Lua state this is. See states.lua.
E.env = E.info(6)
for _, file in ipairs({ "sandbox", "pack", "util", "color", "settings", "item", "tool", "inventory", "craft", "schematic", "mapgen", "media", "translate", "server", "database", "properties", "object", "world", "environment", "nature", "meta", "voxel", "seek", "area", "random", "wire", "wire_defs", "clients", "objects_wire", "players", "player_calls", "viewers", "interact", "inventory_actions", "effects", "client_info", "states", "missing" }) do
	assert(loadfile(E.share .. "/engine/" .. file .. ".lua"))(E, core)
end
E.close_sandbox()

local function run(path, mod)
	local before = E.current_mod
	E.current_mod = mod
	local chunk, problem = E.load_file(path)
	if not chunk then error("Failed to load and run script from " .. path .. ":\n" .. problem, 0) end
	chunk()
	E.current_mod = before
end

local about = E.globals_settings(E.game_path .. "/game.conf")
E.game_title, E.game_author = about:get("title") or about:get("name"), about:get("author")

if E.env ~= "game" then return E.begin_state(run) end

run(E.share .. "/builtin/init.lua", "*builtin*")
for _, name in ipairs(E.mods) do
	run(E.mod_paths[name] .. "/init.lua", name)
end
E.finish_loading()
E.loading = false
E.open_world()
E.prepare_jobs()
-- Work that the first client would otherwise wait for, and with it everybody who is there. Luanti does it now as well.
E.definitions()
for _, name in ipairs(E.media_named("")) do E.media_digest(name) end
