-- What happens around the mods: hooks that builtin fills in, crafts, storage, and the events the engine sends.
local E, core = ...
local text = E.text

core.object_refs, core.objects_by_guid, core.luaentities = {}, {}, {}

-- Builtin hands these functions over once and then removes the hooks from `core`.
for _, name in ipairs({ "vector", "vector2", "node" }) do
	core["set_read_" .. name] = function(f) E["read_" .. name] = f end
	core["set_push_" .. name] = function(f) E["push_" .. name] = f end
end
core.set_push_moveresult1 = function(f) E.push_moveresult = f end

function core.is_singleplayer() return false end
function core.get_server_uptime() return E.uptime or 0 end
-- The longest step lately. It fades by half each minute.
local lag, until_fade = 0, 0.5
local function note_lag(dtime)
	until_fade = until_fade - dtime
	if until_fade <= 0 then
		until_fade = math.max(until_fade + 0.5, 0)
		lag = lag * 0.99425
	end
	lag = math.max(lag, dtime)
end
function core.get_server_max_lag()
	if E.world_handle then return lag end
end
local function duration(seconds)
	local minutes, out = math.floor(seconds / 60), {}
	for _, part in ipairs({ { math.floor(minutes / 1440), "d" }, { math.floor(minutes / 60) % 24, "h" }, { minutes % 60, "min" }, { seconds % 60, "s" } }) do
		if part[1] > 0 or part[2] == "s" and #out == 0 then out[#out + 1] = part[1] .. part[2] end
	end
	return table.concat(out, " ")
end
function core.get_server_status()
	local names = {}
	for name in pairs(E.players) do names[#names + 1] = name end
	table.sort(names)
	local status = ("# Server: version: %s | game: %s | uptime: %s | max lag: %.3gs | clients: %s"):format(
		core.get_version().string, E.game_title or E.game_id, duration(math.floor(E.uptime or 0)), lag, table.concat(names, ", "))
	local motd = core.settings:get("motd") or ""
	return motd == "" and status or status .. "\n# Server: " .. motd
end

-- Stopping, at once or after some time.
local stop = { left = 0, message = "", reconnect = false, now = false }
local function stop_text(seconds) return "*** Server shutting down in " .. duration(math.floor(seconds + 0.5)) .. "." end
function E.stop_message() return stop.left > 0 and stop_text(stop.left) or nil end
function core.request_shutdown(message, reconnect, delay)
	message, delay = message ~= nil and text(message, 1) or "", delay ~= nil and E.f32(E.number(delay, 3)) or 0
	if delay == 0 then
		stop.now = true
	elseif delay < 0 and stop.left > 0 then
		stop.left, stop.message, stop.reconnect, stop.now = 0, "", false, false
		E.tell_all("*** Server shutdown canceled.")
		return
	elseif delay > 0 then
		E.tell_all(stop_text(delay))
	end
	stop.left, stop.message, stop.reconnect = delay, message, reconnect and true or false
end
local REMINDERS = { 1, 2, 3, 4, 5, 10, 20, 40, 60, 120, 180, 300, 600, 1200, 1800, 3600 }
local function count_down(dtime)
	if stop.left <= 0 then return end
	for _, t in ipairs(REMINDERS) do
		if stop.left > t and stop.left - dtime < t then
			E.tell_all(stop_text(stop.left))
			break
		end
	end
	stop.left = stop.left - dtime
	if stop.left < 0 then stop.left, stop.now = 0, true end
end

-- Mods cannot reach the network, so nothing uses the helpers that builtin offers for it.
function core.set_http_api_lua() end

-- Channels between mods here and on clients. Nobody has joined one while no client mods can connect.
-- Definitions as JSON. Tables may mix names and numbers here, so all keys become text.
local function keyed(value)
	if type(value) == "table" then
		local out = {}
		for k, v in pairs(value) do out[tostring(k)] = keyed(v) end
		return out
	elseif type(value) == "number" and (value ~= value or value == math.huge or value == -math.huge) then
		return tostring(value)
	end
	return value
end

function E.finish_loading()
	-- Mods may still change definitions and recipes here.
	core.run_callbacks(core.registered_on_mods_loaded, 0)
	E.index_crafts()
	local nodes, biomes = {}, {}
	for name, id in pairs(E.node_ids) do
		local item = E.item_defs[E.item_ids[name] or -1]
		if item then
			nodes[name] = E.plain(item.def, 0)
			nodes[name].id = id
		end
	end
	for i, def in ipairs(E.mapgen_defs.biome) do
		def.id = i
		biomes[def.name or "#" .. i] = def
	end
	local json = assert(core.write_json(keyed({ nodes = nodes, biomes = biomes, ores = E.mapgen_defs.ore,
		decorations = E.mapgen_defs.decoration, aliases = E.aliases })))
	if E.bl_define(E.engine, json, #json) == 0 then error("the engine cannot read the game's definitions", 0) end
	E.pack_luggage()
end

-- Events from the engine. The numbers are those in host.blood.
local events = {}
E.events = events
local function step_mods(dtime)
	core.run_callbacks(core.registered_globalsteps, 0, dtime)
	E.finish_jobs()
end
events[1] = function(dtime)
	E.uptime = (E.uptime or 0) + dtime
	note_lag(dtime)
	E.send_blocks(dtime)
	E.tell_time(dtime)
	E.step_world(dtime, step_mods)
	E.unload_blocks(dtime)
	E.step_liquids(dtime)
	E.send_objects()
	E.send_particles()
	E.tell_changes()
	E.step_media(dtime)
	count_down(dtime)
	return stop.now and 1 or 0
end
events[2] = function()
	E.close_clients(stop.message, stop.reconnect)
	core.run_callbacks(core.registered_on_shutdown, 0)
	E.close_environment()
	return E.save_world(true) and 0 or 1
end
events[3] = function()
	E.flow_chunk()
	E.chunk_made()
	return 0
end
events[4] = function(_, _, data)
	local n = E.ffi.cast("const int32_t *", data)
	for i = 0, #data / 4 - 1, 5 do E.emerged(n[i], n[i + 1], n[i + 2], n[i + 3], n[i + 4]) end
	return 0
end
events[5] = function() return E.save_world() and 0 or 1 end
E.set_dispatch(function(kind, a, b, data) return events[kind](a, b, data) end)
