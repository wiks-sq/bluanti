-- What happens in the world by itself, in the order Luanti does it: blocks waking up, timers, steps of mods and objects.
local E, core = ...
local ffi, f32, tonumber = E.ffi, E.f32, tonumber
local arshift = bit.arshift
local world

-- Seconds between two rounds of something, like Luanti's IntervalLimiter. Read once, and kept between `least` and `most`.
local function every(name, default, least, most)
	local seconds
	return { left = 0, wanted = function()
		seconds = seconds or f32(math.max(least or -math.huge, math.min(tonumber(core.settings:get(name)) or default, most or math.huge)))
		return seconds
	end }
end
E.every = every
local function due(timer, dtime, divider)
	timer.left = f32(timer.left + dtime)
	local wanted = f32(timer.wanted() / (divider or 1))
	if timer.left < wanted then return false end
	timer.left = f32(timer.left - wanted)
	return true
end
local blocks_timer, node_timer = every("active_block_mgmt_interval", 2), every("nodetimer_interval", 0.2, 0.1, 1)
local sweep_timer = { left = 0, wanted = function() return 0.5 end }
-- Right after the start and when somebody joins, blocks are looked at more often, so that players do not wait.
local haste = 10
function E.hurry_blocks() haste = 10 end
function E.server_step() return f32(tonumber(core.settings:get("dedicated_server_step")) or 0.09) end
local tell_timer = { left = 0, wanted = E.server_step }

-- Calls `on_timer` for the timers in the mailbox and starts those anew that want it.
local rung_type = ffi.typeof("const struct { int32_t x, y, z; float timeout, elapsed; } *")
local function ring(count)
	local list = {}
	local from = ffi.cast(rung_type, E.mail.p)
	for i = 0, count - 1 do list[i + 1] = { from[i].x, from[i].y, from[i].z, from[i].timeout, from[i].elapsed } end
	for _, t in ipairs(list) do
		local x, y, z, timeout, elapsed = unpack(t)
		local id, param1, param2, there = E.node_at(x, y, z)
		-- A callback removed the block.
		if not there then return end
		local f = E.node_callback(id, "on_timer")
		if f and f(E.push_vector(x, y, z), elapsed, E.push_node(id, param1, param2), timeout) then
			E.bl_timer(world, x, y, z, 2, timeout, 0)
		end
	end
end

local head_type = ffi.typeof("const struct { int32_t x, y, z; uint32_t stamp, away, count, kinds; } *")
local item_type = ffi.typeof("const struct { uint32_t kind; float x, y, z; uint32_t length; uint8_t data[1]; } *")
local function wake_blocks()
	while true do
		local n = tonumber(E.bl_wake_next(world, E.clock.game, tonumber(E.env_state.last_clear_objects_time) or 0))
		if n < 0 then return end
		local head = ffi.cast(head_type, E.mail.p)
		local x, y, z, stamp, away = head.x, head.y, head.z, head.stamp, head.away
		local sleepers, kinds = {}, {}
		local at = E.mail.p + 28
		for i = 1, head.count do
			local s = ffi.cast(item_type, at)
			sleepers[i] = { s.kind, s.x, s.y, s.z, ffi.string(s.data, s.length) }
			at = at + 20 + s.length
		end
		for i = 1, head.kinds do kinds[i] = ffi.cast("const uint16_t *", at)[i - 1] end
		for _, s in ipairs(sleepers) do
			if not E.wake_object(x, y, z, s[1], s[2], s[3], s[4], s[5], away) then
				E.log(1, ("failed to create active object from static object in block (%d,%d,%d) type=%d"):format(x, y, z, s[1]))
				E.bl_sleeper_back(world, x, y, z, s[1], s[2], s[3], s[4], s[5], #s[5])
			end
		end
		if #kinds > 0 then E.run_waking(x, y, z, stamp, away, kinds) end
		ring(E.bl_run_timers(world, 0, x, y, z, E.clock.game, away))
	end
end

local function update_blocks()
	local at, n = {}, 0
	local far = tonumber(core.settings:get("active_object_send_range_blocks")) or 8
	for _, player in pairs(E.players) do
		local s = E.object_state(player)
		local p = player:get_pos()
		at[n + 1], at[n + 2], at[n + 3] = arshift(E.whole(p.x), 4), arshift(E.whole(p.y), 4), arshift(E.whole(p.z), 4)
		-- Objects further away are awake as well where the player looks.
		at[n + 4] = math.min(far, s.wanted_range)
		at[n + 5], at[n + 6], at[n + 7] = E.eyes_of(s)
		at[n + 8], at[n + 9], at[n + 10] = E.look_of(s)
		at[n + 11] = s.fov
		n = n + 11
	end
	E.bl_update_active(world, ffi.new("float[?]", n + 1, at), n, tonumber(core.settings:get("active_block_range")) or 4)
	E.rest_objects(false)
	wake_blocks()
	if haste > 1 then haste = haste - 1 end
end

-- For comparisons with the real Luanti: steps take as long as a file says, one line each, starting when the setting
-- `replay_steps` appears.
local replayed, replay_path
local function replay(dtime)
	local path = core.settings:get("replay_steps") or ""
	if path == "" then
		replayed = nil
		return dtime
	end
	if path ~= replay_path or not replayed then
		replay_path, replayed = path, {}
		local file = E.raw.open(E.check_path(path, false), "r")
		if file then
			for line in file:lines() do replayed[#replayed + 1] = tonumber(line) end
			file:close()
		end
		replayed.at = 0
	end
	replayed.at = replayed.at + 1
	return replayed[replayed.at] or dtime
end

-- One step of the world. `run` calls the mods' global steps.
function E.step_world(dtime, run)
	dtime = f32(replay(dtime))
	E.step_clock(dtime)
	if due(blocks_timer, dtime, haste) then update_blocks() end
	if due(node_timer, dtime) then
		local seconds, first = node_timer.wanted(), 1
		while true do
			local n = E.bl_run_timers(world, first, 0, 0, 0, E.clock.game, seconds)
			if n == 0 then break end
			ring(n)
			first = 2
		end
	end
	E.step_modifiers(dtime)
	run(dtime)
	E.step_objects(dtime, due(tell_timer, dtime))
	if due(sweep_timer, dtime) then E.sweep_objects() end
	E.send_inventories()
end

function core.forceload_block(pos)
	if world then
		local x, y, z = E.node_pos(pos)
		E.bl_force(world, x, y, z, 1)
	end
end
function core.forceload_free_block(pos)
	if world then
		local x, y, z = E.node_pos(pos)
		E.bl_force(world, x, y, z, 0)
	end
end
function core.get_active_blocks()
	if not world then return end
	local out = {}
	local n = tonumber(E.bl_active_blocks(world)) / 6
	local list = ffi.cast("const int16_t *", E.mail.p)
	for i = 0, n - 1 do out[i + 1] = E.push_vector(list[3 * i], list[3 * i + 1], list[3 * i + 2]) end
	return out
end
local STATUS = { unknown = 0, emerging = 1, loaded = 2, active = 3 }
function core.compare_block_status(pos, condition)
	if not world then return end
	local x, y, z = E.strict_pos(pos)
	condition = STATUS[E.text(condition, 2)]
	if condition then return E.bl_block_status(world, arshift(x, 4), arshift(y, 4), arshift(z, 4)) >= condition end
end

function E.open_environment(handle) world = handle end
-- Puts everything to sleep before the last save.
function E.close_environment()
	E.stopping = true
	E.rest_objects(true)
end
