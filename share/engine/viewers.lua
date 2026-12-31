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
	E.bl_viewer(world, c.peer, 1)
	note_look(c, E.object_state(c.player))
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

-- Places with changed metadata, three numbers each.
local places, seen = {}, {}
function E.note_meta(x, y, z)
	local key = (x + 32768) + (y + 32768) * 65536 + (z + 32768) * 4294967296
	if seen[key] then return end
	seen[key] = true
	local n = #places
	places[n + 1], places[n + 2], places[n + 3] = x, y, z
end
-- Tells clients about nodes that changed since the last time.
function E.tell_edits()
	local n = #places
	if n > 0 then E.flush_metadata() end
	E.bl_tell_edits(engine, world, ffi.new("int32_t[?]", n + 1, places), n)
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
