-- What clients see of the map: where they look, which blocks they get, and changes to what they have.
local E, core = ...
local ffi, bit = E.ffi, bit
local R = E.read
local f32, tonumber, pairs, rad, sin, cos = E.f32, tonumber, pairs, math.rad, math.sin, math.cos
local world, engine

-- Settings in the order of `Manners` in viewers.blood.
local MANNERS = { "max_simultaneous_block_sends_per_client", "full_block_send_enable_min_time_from_building", "max_block_send_distance",
	"block_send_optimize_distance", "block_cull_optimize_distance", "max_block_generate_distance", "server_side_occlusion_culling",
	"server_unload_unused_data_timeout", "emergequeue_limit_total", "emergequeue_limit_diskonly", "emergequeue_limit_generate", "max_users" }
function E.open_viewers(handle)
	world, engine = handle, E.engine
	local values = {}
	for i, name in ipairs(MANNERS) do
		local value = core.settings:get(name)
		values[i] = tonumber(value) or core.settings:get_bool(name) and 1 or 0
	end
	E.bl_manners(world, ffi.new("double[?]", #values, values), #values)
end

-- The direction a player looks in.
function E.look_of(s)
	local pitch, yaw = rad(s.pitch), rad(E.body_of(s).turned[1])
	local up, ahead = f32(-sin(pitch)), f32(cos(pitch))
	local sign = s.camera_inverted and -1 or 1
	return -ahead * sin(yaw) * sign, up * sign, ahead * cos(yaw) * sign
end

local at = ffi.new("float[15]")
-- Tells the engine where a player is and looks.
local function note_look(c, s)
	local body = E.body_of(s)
	local pos, speed = body.pos, body.speed
	at[0], at[1], at[2] = pos[0], pos[1], pos[2]
	at[3], at[4], at[5] = E.eyes_of(s)
	at[6], at[7], at[8] = E.look_of(s)
	-- Whoever sits on something moves with it.
	local top = s
	while top.parent do top = top.parent end
	if top ~= s and not top.player then speed = E.body_of(top).speed end
	at[9], at[10], at[11] = speed[0], speed[1], speed[2]
	at[12] = s.fov
	at[13] = s.props.zoom_fov < 0.001 and 0 or rad(s.props.zoom_fov)
	local range = s.wanted_range + 1
	local fog = s.sky and s.sky.fog_distance or -1
	if fog >= 0 then range = math.min(range, math.ceil(fog / 16)) end
	at[14] = range
	E.bl_viewer_look(world, c.peer, at, 15)
end

function E.add_viewer(c)
	local s = E.object_state(c.player)
	E.bl_viewer(world, c.peer, s.id)
	note_look(c, s)
end
function E.remove_viewer(c) if world then E.bl_viewer(world, c.peer, 0) end end

-- Sends blocks to everybody who needs some.
function E.send_blocks(dtime)
	local any = false
	for _, c in pairs(E.clients) do
		local s = c.viewing and E.object_state(c.player)
		if s then
			note_look(c, s)
			any = true
		end
	end
	if not any then return end
	E.flush_metadata()
	E.bl_send_blocks(engine, world, dtime)
end

-- Sends one block at once. False when that is not possible or not needed.
function E.send_block(c, x, y, z)
	if not c.viewing then return false end
	E.flush_metadata()
	return E.bl_send_block(engine, world, c.peer, x, y, z) == 1
end

-- Places with changed metadata, four numbers each: the last is 1 when there is metadata with nothing in it. And how many
-- things changed that the engine has not counted. Like Luanti this counts every change, also of hidden fields and of a node
-- that changed before, because clients far away get whole blocks when there are many.
local places, seen, news = {}, {}, 0
function E.note_meta(x, y, z, hidden)
	local m = E.making
	if m and x >= m.x1 and y >= m.y1 and z >= m.z1 and x <= m.x2 and y <= m.y2 and z <= m.z2 then return end
	news = news + 1
	if hidden then return end
	local key = (x + 32768) + (y + 32768) * 65536 + (z + 32768) * 4294967296
	if seen[key] then return end
	seen[key] = true
	local n = #places
	places[n + 1], places[n + 2], places[n + 3], places[n + 4] = x, y, z, 0
end
-- Tells clients what changed since the last time.
local none = ffi.new("int32_t[1]")
function E.tell_changes()
	local n, list = #places, none
	if n > 0 then
		E.flush_metadata()
		for i = 1, n, 4 do places[i + 3] = E.has_blank_meta(places[i], places[i + 1], places[i + 2]) and 1 or 0 end
		list = ffi.new("int32_t[?]", n, places)
	end
	E.bl_tell_changes(engine, world, list, n, news)
	news = 0
	if n > 0 then places, seen = {}, {} end
end

-- What a client thinks happened to a node may be wrong, so it gets the block again.
function E.correct_block(c, x, y, z, only_flying)
	E.bl_viewer_lacks(world, c.peer, bit.arshift(x, 4), bit.arshift(y, 4), bit.arshift(z, 4), only_flying and 1 or 0)
end
function E.note_building(c) E.bl_viewer_built(world, c.peer) end

local function said(what)
	return function(c)
		local data = R.rest()
		if E.bl_viewer_said(world, c.peer, what, data, #data) == 0 then error(E.BAD_MESSAGE, 0) end
	end
end
-- GOTBLOCKS and DELETEDBLOCKS.
E.on_message(0x24, said(0))
E.on_message(0x25, said(1))
