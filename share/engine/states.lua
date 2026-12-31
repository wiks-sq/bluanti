-- Other Lua states: jobs for them, values that all of them share, and what is different inside them. Each runs on a thread
-- of its own. `E.env` tells which kind this is: "game" is the main one, "async_game" does jobs, "emerge" runs scripts of
-- the map generator.
local E, core = ...
local engine, text = E.engine, E.text

-- Values that all states share ----------------------------------------------------------------------------------------

local function shared_bytes(key)
	local data = E.answer(E.bl_shared_get(engine, key, #key))
	return data
end
-- Nothing at all stands for nil.
local function to_share(...)
	if select("#", ...) == 0 then error("bad argument (value expected)", 3) end
	local value = ...
	if value == nil then return "" end
	local ok, data, special = pcall(E.pack, value)
	if not ok then error(data, 3) end
	if special then error("Userdata not allowed", 3) end
	return data
end
function core.ipc_get(key)
	local data = shared_bytes(text(key, 1))
	if data then return E.unpack(data) end
	return nil
end
function core.ipc_set(key, ...)
	key = text(key, 1)
	local data = to_share(...)
	E.bl_shared_put(engine, key, #key, data, #data, 0, "", 0)
end
function core.ipc_cas(key, old, ...)
	key = text(key, 1)
	local new = to_share(...)
	while true do
		local data = shared_bytes(key)
		local now
		if data then now = E.unpack(data) end
		if not (old == now) then return false end
		-- Another state may have been faster.
		data = data or ""
		if E.bl_shared_put(engine, key, #key, new, #new, 1, data, #data) == 1 then return true end
	end
end
function core.ipc_poll(key, timeout)
	key = text(key, 1)
	return E.bl_shared_wait(engine, key, #key, math.max(0, E.number(timeout, 2))) == 1
end

-- Scripts that mods want to run in other states -----------------------------------------------------------------------

E.scripts = { async_game = {}, emerge = {} }
local function script_for(kind)
	return function(path)
		path = E.check_path(text(path, 1), false)
		if not E.current_mod then error("cannot determine mod name", 2) end
		table.insert(E.scripts[kind], { mod = E.current_mod, path = path })
		return true
	end
end
core.register_async_dofile, core.register_mapgen_script = script_for("async_game"), script_for("emerge")

function E.pack_luggage()
	local luggage = { globals = core.get_globals_to_transfer(), scripts = E.scripts }
	for name, part in pairs(E.parts) do luggage[name] = part.give() end
	luggage = E.pack(luggage)
	E.bl_luggage(engine, luggage, #luggage)
end

if E.env == "game" then core.save_gen_notify = nil end

-- Jobs ----------------------------------------------------------------------------------------------------------------

local origins = {}
local function check_trouble()
	local why = E.info(8)
	if why then error(why, 0) end
end
function core.do_async_callback(f, args, mod)
	if type(f) ~= "function" then error("bad argument #1 to 'do_async_callback' (function expected)", 2) end
	local ok, data = pcall(E.pack, { f, args, mod })
	if not ok then error(data, 2) end
	local id = E.bl_job_add(engine, data, #data)
	if id == 0 then check_trouble() end
	origins[id] = mod
	return id
end
function core.cancel_async_callback(id)
	id = E.number(id, 1)
	if E.bl_job_cancel(engine, id) == 0 then return false end
	origins[id] = nil
	return true
end
function core.get_async_threading_capacity() return E.bl_job_threads(engine) end

-- Tells mods about jobs that are done.
function E.finish_jobs()
	while true do
		local data = E.answer(E.bl_job_next(engine))
		if not data then break end
		local id = E.ffi.cast("const int32_t *", data)[0]
		core.set_last_run_mod(origins[id])
		origins[id] = nil
		core.async_event_handler(id, E.unpack(data:sub(5)))
	end
	check_trouble()
end
-- Luanti has one thread waiting from the start, so scripts that cannot run stop the server right away.
function E.prepare_jobs()
	if #E.scripts.async_game > 0 and E.bl_job_ready(engine) == 0 then check_trouble() end
end

-- Inside another state --------------------------------------------------------------------------------------------------

-- What of `core` each of them has. The rest needs the map, which belongs to the main state.
local common = "settings log print get_us_time parse_json write_json is_yes path_exists get_builtin_path get_user_path compress "
	.. "decompress mkdir rmdir cpdir mvdir get_dir_list safe_file_write encode_base64 decode_base64 get_version sha1 sha256 "
	.. "colorspec_to_colorstring colorspec_to_bytes colorspec_to_table time_to_day_night_ratio encode_png get_last_run_mod "
	.. "set_last_run_mod urlencode strip_escapes get_content_id get_name_from_content_id get_all_craft_recipes "
	.. "get_craft_recipe get_craft_result get_worldpath is_singleplayer get_current_modname get_modpath get_modnames "
	.. "get_game_info ipc_get ipc_set ipc_cas ipc_poll set_read_vector set_push_vector set_read_vector2 set_push_vector2 "
	.. "set_read_node set_push_node transferred_globals"
local allowed = { async_game = common, emerge = common .. " get_node_or_nil get_node_max_level get_node_level set_node_level "
	.. "add_node_level find_node_near find_nodes_in_area find_nodes_in_area_under_air spawn_tree get_biome_id get_biome_name "
	.. "get_heat get_humidity get_biome_data get_mapgen_object get_seed get_mapgen_params get_mapgen_edges "
	.. "get_mapgen_chunksize get_mapgen_setting get_mapgen_setting_noiseparams get_noiseparams get_gen_notify "
	.. "get_decoration_id save_gen_notify generate_ores generate_decorations place_schematic_on_vmanip spawn_tree_on_vmanip "
	.. "serialize_schematic read_schematic" }

local events = { async_game = {}, emerge = {} }
events.async_game[1] = function(_, _, data)
	local job = E.unpack(data)
	core.set_last_run_mod(job[3])
	local result = E.pack(core.job_processor(job[1], job[2]))
	E.bl_job_done(engine, result, #result)
	return 0
end
events.emerge[2] = function()
	core.run_callbacks(core.registered_on_shutdown, 0)
	return 0
end
events.emerge[3] = function()
	E.chunk_made()
	return 0
end

-- Sets this state up like Luanti does. `run` runs a file for a mod.
function E.begin_state(run)
	local luggage = E.unpack(E.info(7))
	for name, part in pairs(E.parts) do part.take(luggage[name], luggage) end
	core.transferred_globals = luggage.globals
	local keep = {}
	for name in allowed[E.env]:gmatch("%S+") do keep[name] = true end
	for name in pairs(core) do if not keep[name] then core[name] = nil end end
	E.sandbox.Raycast = nil
	if E.env == "emerge" then
		core.get_seed = function(add) return bit.tobit(E.seed_number + (tonumber(add) or 0)) end
	end
	run(E.share .. "/builtin/init.lua", "*builtin*")
	E.enter_world(E.bl_live(engine))
	for _, script in ipairs(luggage.scripts[E.env]) do run(script.path, script.mod) end
	if E.env == "emerge" then core.run_callbacks(core.registered_on_mods_loaded, 0) end
	E.loading = false
	E.set_dispatch(function(kind, a, b, data) return events[E.env][kind](a, b, data) end)
end
