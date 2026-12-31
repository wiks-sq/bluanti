-- What clients hear about objects: which ones are near them, how these look, and where they go.
local E, core = ...
local ffi, bit, f32 = E.ffi, bit, E.f32
local W = E.write
local u8, u16, u32, float, text, long, flag, vec = W.u8, W.u16, W.u32, W.f32, W.text, W.long, W.flag, W.vec
local message, send, aside = E.message, E.send, W.aside
local pairs, ipairs, type, tonumber, abs, sqrt, min, max = pairs, ipairs, type, tonumber, math.abs, math.sqrt, math.min, math.max
local sin, cos, asin, atan2, pi = math.sin, math.cos, math.asin, math.atan2, math.pi
local objects, clients = E.objects, E.clients

-- Kinds of messages about objects. See ActiveObjectCommand in Luanti.
local PROPERTIES, POSITION, TEXTURE_MOD, SPRITE, PUNCHED, ARMOR, ANIMATION, BONE, ATTACH, PHYSICS = 0, 1, 2, 3, 4, 5, 6, 7, 8, 9
local INFANT, ANIMATION_SPEED, ANIMATION_STOP = 11, 12, 13
local GENERIC = 101
local VISUALS_STEP = { legacy = 0, floaty = 1, rigid = 2 }
local DEG = f32(f32(180) / f32(math.pi))

-- Writing ------------------------------------------------------------------------------------------------------------

local function write_properties(s)
	local p = s.props
	u8(PROPERTIES)
	u8(4)
	u16(p.hp_max)
	flag(p.physical)
	float(0)
	for i = 1, 6 do float(p.collisionbox[i]) end
	for i = 1, 6 do float(p.selectionbox[i]) end
	u8(p.pointable == "blocking" and 2 or p.pointable and 1 or 0)
	text(p.visual)
	vec(p.size_x, p.size_y, p.size_z)
	u16(#p.textures)
	for _, name in ipairs(p.textures) do text(name) end
	u16(p.div_x)
	u16(p.div_y)
	u16(p.base_x)
	u16(p.base_y)
	flag(p.is_visible or s.player)
	flag(p.makes_footstep_sound)
	float(p.automatic_rotate)
	text(p.mesh)
	u16(#p.colors)
	for _, c in ipairs(p.colors) do W.argb(c) end
	flag(p.collide_with_objects)
	float(p.stepheight)
	flag(p.face_dir)
	float(p.face_offset)
	flag(p.backface_culling)
	text(p.nametag)
	W.argb(p.nametag_color)
	float(p.face_speed)
	text(p.infotext)
	text(p.wield_item)
	u8(p.glow)
	u16(p.breath_max)
	float(p.eye_height)
	float(p.zoom_fov)
	flag(p.use_texture_alpha)
	text(p.damage_texture_modifier)
	flag(p.shaded)
	flag(p.show_on_minimap)
	-- One color stands for "none", another for everything that cannot be seen.
	local back = p.nametag_bgcolor
	if not back then u32(0x00010101) elseif back.a == 0 then u32(0) else W.argb(back) end
	flag(p.rotate)
	u16(p.node)
	u8(p.node_param1)
	u8(p.node_param2)
	u32(p.nametag_fontsize or 0xffffffff)
	flag(p.nametag_scale_z)
	u8(VISUALS_STEP[p.step_up_mode])
end
local function write_armor(s)
	local names = {}
	for name in pairs(s.armor) do names[#names + 1] = name end
	table.sort(names)
	u8(ARMOR)
	u16(#names)
	for _, name in ipairs(names) do
		text(name)
		u16(s.armor[name])
	end
end
local function write_track(track)
	if type(track) == "string" then
		u16(0)
		text(track)
	else
		u16(track)
	end
end
local function write_animation(track, t)
	u8(ANIMATION)
	float(t.min_frame)
	float(t.max_frame)
	float(t.speed)
	float(t.blend)
	flag(not t.loop)
	write_track(track)
	u32(t.priority)
	float(t.start_frame)
end
-- Angles go through a quaternion in Luanti, so the client gets the same turn in the form that has the smallest angles.
-- Each step is rounded where C++ rounds.
local function straighten(x, y, z)
	local sr, cr, sp, cp, sy, cy = sin(x * 0.5), cos(x * 0.5), sin(y * 0.5), cos(y * 0.5), sin(z * 0.5), cos(z * 0.5)
	local cpcy, spcy, cpsy, spsy = cp * cy, sp * cy, cp * sy, sp * sy
	local X, Y, Z, W = f32(sr * cpcy - cr * spsy), f32(cr * spcy + sr * cpsy), f32(cr * cpsy - sr * spcy), f32(cr * cpcy + sr * spsy)
	local scale = f32(1 / sqrt(f32(f32(f32(f32(X * X) + f32(Y * Y)) + f32(Z * Z)) + f32(W * W))))
	X, Y, Z, W = f32(X * scale), f32(Y * scale), f32(Z * scale), f32(W * scale)
	local test = 2 * f32(f32(Y * W) - f32(X * Z))
	if abs(test - 1) <= 0.000001 then return 0, f32(pi / 2), f32(-2 * atan2(X, W)) end
	if abs(test + 1) <= 0.000001 then return 0, f32(-pi / 2), f32(2 * atan2(X, W)) end
	local xx, yy, zz, ww = f32(X * X), f32(Y * Y), f32(Z * Z), f32(W * W)
	return f32(atan2(2 * f32(f32(Y * Z) + f32(X * W)), -xx - yy + zz + ww)), f32(asin(max(-1, min(1, test)))),
		f32(atan2(2 * f32(f32(X * Y) + f32(Z * W)), xx - yy - zz + ww))
end
local function write_bone(name, b)
	u8(BONE)
	text(name)
	vec(b.position.vec[1], b.position.vec[2], b.position.vec[3])
	local x, y, z = straighten(b.rotation.vec[1], b.rotation.vec[2], b.rotation.vec[3])
	vec(x * DEG, y * DEG, z * DEG)
	vec(b.scale.vec[1], b.scale.vec[2], b.scale.vec[3])
	float(b.position.interpolation)
	float(b.rotation.interpolation)
	float(b.scale.interpolation)
	u8((b.position.absolute and 1 or 0) + (b.rotation.absolute and 2 or 0) + (b.scale.absolute and 4 or 0))
end
local ZERO = { 0, 0, 0 }
local function write_attachment(s)
	local p, r = s.parent and s.attach_pos or ZERO, s.parent and s.attach_rot or ZERO
	u8(ATTACH)
	u16(s.parent and s.parent.id or 0)
	text(s.parent and s.bone or "")
	vec(p[1], p[2], p[3])
	vec(r[1], r[2], r[3])
	flag(s.parent and s.force_visible)
end
local PHYSICS_ORDER = { "speed_climb", "speed_crouch", "liquid_fluidity", "liquid_fluidity_smooth", "liquid_sink",
	"acceleration_default", "acceleration_air", "speed_fast", "acceleration_fast", "speed_walk" }
E.physics_order = PHYSICS_ORDER
local function write_physics(s)
	local p = s.physics
	u8(PHYSICS)
	float(p.speed)
	float(p.jump)
	float(p.gravity)
	flag(not p.sneak)
	flag(not p.sneak_glitch)
	flag(not p.new_move)
	for _, name in ipairs(PHYSICS_ORDER) do float(p[name]) end
end
local function write_texture_mod(s)
	u8(TEXTURE_MOD)
	text(s.texture_mod)
end
local function write_position(s, body, smooth, last)
	u8(POSITION)
	vec(body.pos[0], body.pos[1], body.pos[2])
	if s.player then
		for _ = 1, 6 do u32(0) end
	else
		vec(body.speed[0], body.speed[1], body.speed[2])
		vec(body.pull[0], body.pull[1], body.pull[2])
	end
	vec(body.turned[0], body.turned[1], body.turned[2])
	flag(smooth)
	flag(last)
	float(E.server_step())
	flag(not s.jump_turn)
end

-- Everything about an object, for a client that has not heard of it.
local count
local function part(f, ...)
	count = count + 1
	long(aside(f, ...))
end
local function write_parts(s)
	count = 0
	part(write_properties, s)
	part(write_armor, s)
	for track, t in pairs(s.tracks) do part(write_animation, track, t) end
	for name, b in pairs(s.bones) do part(write_bone, name, b) end
	part(write_attachment, s)
	if s.player then part(write_physics, s) end
	for _, child in ipairs(s.children) do
		part(function()
			u8(INFANT)
			u16(child.id)
			u8(GENERIC)
		end)
	end
	if not s.player then part(write_texture_mod, s) end
end
local function write_whole(s)
	local body = E.body_of(s)
	u8(1)
	text(s.name)
	flag(s.player)
	u16(s.id)
	vec(body.pos[0], body.pos[1], body.pos[2])
	vec(body.turned[0], body.turned[1], body.turned[2])
	u16(s.hp)
	local parts = aside(write_parts, s)
	u8(count)
	W.raw(parts)
end

-- Changes ------------------------------------------------------------------------------------------------------------

-- Objects with something to say in this step. Each has `news`, texts that must arrive, and `where`, its last position.
local talking = {}
local function speak(s)
	if not s.talking then
		s.talking, s.news = true, s.news or {}
		talking[#talking + 1] = s
	end
end
local function framed(s, f, ...)
	u16(s.id)
	text(aside(f, ...))
end
local function tell(s, f, ...)
	speak(s)
	s.news[#s.news + 1] = aside(framed, s, f, ...)
end
local function write_punched(s)
	u8(PUNCHED)
	u16(s.hp)
end
-- Clients that see the object flash it and learn its hit points.
function E.tell_punched(s)
	if s.watchers then tell(s, write_punched, s) end
end
function E.tell_sprite(s, sprite)
	if not s.watchers then return end
	tell(s, function()
		u8(SPRITE)
		u16(sprite.x)
		u16(sprite.y)
		u16(sprite.frames)
		float(sprite.length)
		flag(sprite.by_view)
	end)
end
local function tell_rest(s, changed)
	if changed.armor then tell(s, write_armor, s) end
	if changed.tracks then
		for track, how in pairs(changed.tracks) do
			local t = s.tracks[track]
			if not t then
				tell(s, function()
					u8(ANIMATION_STOP)
					write_track(track)
				end)
			elseif how == "speed" then
				tell(s, function()
					u8(ANIMATION_SPEED)
					float(t.speed)
					write_track(track)
				end)
			else
				tell(s, write_animation, track, t)
			end
		end
	end
	if changed.bones then for name, b in pairs(s.bones) do tell(s, write_bone, name, b) end end
	if changed.attachment then tell(s, write_attachment, s) end
end
local function put_position(s, body, smooth, last)
	speak(s)
	s.where = aside(framed, s, write_position, s, body, smooth, last)
	s.jump_turn = nil
end

local function distance(a, b)
	local x, y, z = a[0] - b[0], a[1] - b[1], a[2] - b[2]
	return sqrt(x * x + y * y + z * z)
end
local Sent = ffi.typeof("struct { float pos[3], speed[3], turned[3]; }")
local function note_sent(s, body)
	local sent = s.sent or Sent()
	s.sent = sent
	ffi.copy(sent.pos, body.pos, 12)
	ffi.copy(sent.speed, body.speed, 12)
	ffi.copy(sent.turned, body.turned, 12)
end
local function tell_movement(s, body, dtime)
	s.since_sent = (s.since_sent or 0) + dtime
	if s.parent then return end
	if not s.sent then note_sent(s, body) end
	local sent, smooth, last = s.sent, true, false
	if s.changed.position then
		smooth, last = s.changed.position == "smooth", true
	else
		-- Small movements wait until they add up or some time has passed.
		local least = s.since_sent > 1 and 0.1 or s.since_sent > 0.2 and 0.5 or 2
		if distance(body.pos, sent.pos) + (s.precision or 0) <= least and distance(body.speed, sent.speed) <= least
			and abs(body.turned[0] - sent.turned[0]) <= 1 and abs(body.turned[1] - sent.turned[1]) <= 1
			and abs(body.turned[2] - sent.turned[2]) <= 1 then return end
	end
	s.precision, s.since_sent = distance(body.pos, sent.pos), 0
	note_sent(s, body)
	put_position(s, body, smooth, last)
end
-- When somebody sees an object for the first time. They have just heard everything about it except how it moves.
local function first_seen(s)
	s.changed = {}
	if s.player then return end
	local body = E.body_of(s)
	note_sent(s, body)
	ffi.fill(s.sent.speed, 12)
	s.since_sent, s.precision = 0, 0
	tell_movement(s, body, 0)
end
-- After the step of an object that somebody sees: what they should hear about it.
function E.tell_object(s, dtime)
	local changed, body = s.changed, E.body_of(s)
	if next(changed) then
		if changed.properties then tell(s, write_properties, s) end
		if changed.texture_mod then tell(s, write_texture_mod, s) end
		if changed.physics then tell(s, write_physics, s) end
		tell_rest(s, changed)
	end
	if s.player then
		if changed.position then put_position(s, body, true, false) end
	else
		tell_movement(s, body, dtime)
	end
	if next(changed) then s.changed = {} end
end

-- Who sees what ------------------------------------------------------------------------------------------------------

local function may_see(s, name)
	while s do
		if s.observers and not s.observers[name] then return false end
		s = s.parent
	end
	return true
end
-- Counts one client less that sees an object.
local function lose(s) if s.watchers then s.watchers = s.watchers > 1 and s.watchers - 1 or nil end end
-- A client knows objects by their number. `things` has those of `known` that are not players.
function E.unwatch(c)
	for id, s in pairs(c.known or {}) do if objects[id] == s then lose(s) end end
	c.known, c.things, c.company = {}, {}, nil
end

local function setting_number(name) return tonumber(core.settings:get(name)) or 0 end
-- Objects that nobody saw until this step.
local fresh = {}
-- A client gets to know an object, unless it does already or must not. Adds it to the list `came`, which may not exist yet.
local function meet(c, name, s, came)
	if s.gone or c.known[s.id] or not may_see(s, name) then return came end
	came = came or {}
	came[#came + 1] = s
	c.known[s.id] = s
	if not s.watchers then fresh[#fresh + 1] = s end
	s.watchers = (s.watchers or 0) + 1
	return came
end
-- The opposite. Adds the number to the list `gone`.
local function leave(c, id, s, gone)
	gone = gone or {}
	gone[#gone + 1] = id
	c.known[id], c.things[id] = nil, nil
	lose(s)
	return gone
end
-- Tells a client which objects have come near it and which have gone. It sees things as far as `radius`, or less when it
-- does not want that much, and players as far as `far`, where 0 means everywhere.
local function look_around(c, me, radius, far)
	local known, things, name, place = c.known, c.things, me.name, E.body_of(me).pos
	local own = math.min(radius, (me.wanted_range or 0) * 16)
	local near = (own > 0 and own or radius) * 10
	-- Without a limit, a client knows the same players until something happens to one of them.
	local again = far ~= 0 or c.company ~= E.company
	if again and not may_see(me, name) then error("Player does not observe itself", 0) end
	local gone, came = nil, nil
	for id, s in pairs(things) do
		if s.gone or objects[id] ~= s or distance(E.body_of(s).pos, place) > near or not may_see(s, name) then gone = leave(c, id, s, gone) end
	end
	if again then
		for id, s in pairs(known) do
			if s.player and (s.gone or objects[id] ~= s or far ~= 0 and distance(E.body_of(s).pos, place) > far or not may_see(s, name)) then gone = leave(c, id, s, gone) end
		end
	end
	local n, list = E.things_near(place, near)
	for i = 0, n - 1 do
		local s = objects[list[i]]
		came = meet(c, name, s, came)
		if known[s.id] == s then things[s.id] = s end
	end
	if again then
		c.everybody = true
		for _, ref in pairs(E.players) do
			local s = E.object_state(ref)
			if s then
				if far == 0 or distance(E.body_of(s).pos, place) <= far then came = meet(c, name, s, came) end
				if known[s.id] ~= s then c.everybody = false end
			end
		end
		c.company = far == 0 and E.company or nil
	end
	if not gone and not came then return end
	gone, came = gone or {}, came or {}
	message(0x31)
	u16(#gone)
	for _, id in ipairs(gone) do u16(id) end
	u16(#came)
	for _, s in ipairs(came) do
		u16(s.id)
		u8(GENERIC)
		long(aside(write_whole, s))
	end
	send(c.peer)
end

-- Sends everything about objects that this step brought.
function E.send_objects()
	local radius, far = setting_number("active_object_send_range_blocks") * 16, setting_number("player_transfer_distance") * 16
	local limited = core.settings:has("unlimited_player_transfer_distance") and not core.settings:get_bool("unlimited_player_transfer_distance")
	if far == 0 and limited then far = radius end
	for _, c in pairs(clients) do
		if c.player and not c.denied then
			local me = E.object_state(c.player)
			if me then look_around(c, me, radius, far * 10) end
		end
	end
	for i, s in ipairs(fresh) do
		first_seen(s)
		fresh[i] = nil
	end
	if #talking == 0 then return end
	-- Positions of players are the same for all who know everybody, except that nobody hears of themselves. So they are
	-- written once, and `from` and `to` say where each one is.
	local sayers, movers, others = {}, {}, {}
	message(0x32)
	for _, s in ipairs(talking) do
		if s.news[1] then
			sayers[#sayers + 1], s.said = s, table.concat(s.news)
			for i = #s.news, 1, -1 do s.news[i] = nil end
		end
		if s.where and s.player and not s.parent and not s.gone then
			movers[#movers + 1], s.from = s, W.length()
			W.raw(s.where)
			s.to = W.length()
		elseif s.where then others[#others + 1] = s end
	end
	local all = W.stash()
	for _, c in pairs(clients) do
		if c.player and not c.denied then
			local known, me = c.known, E.object_state(c.player)
			if sayers[1] then
				message(0x32)
				for _, s in ipairs(sayers) do if known[s.id] == s then W.raw(s.said) end end
				if W.length() > 2 then send(c.peer) end
			end
			message(0x32)
			if me and c.everybody then
				W.from_stash(2, me.from or all)
				W.from_stash(me.to or all, all)
			else
				for _, s in ipairs(movers) do if known[s.id] == s and s.ref ~= c.player then W.raw(s.where) end end
			end
			for _, s in ipairs(others) do
				if known[s.id] == s and s.ref ~= c.player and not (s.parent and known[s.parent.id]) then W.raw(s.where) end
			end
			if W.length() > 2 then E.send_loose(c.peer, 1) end
		end
	end
	for i, s in ipairs(talking) do talking[i], s.talking, s.said, s.where, s.from, s.to = nil, nil, nil, nil, nil, nil end
end

-- Right before a player is moved, their client must know that they are not attached any more.
function E.tell_detached(s)
	if not s.changed.attachment or s.parent then return end
	message(0x32)
	framed(s, write_attachment, s)
	send(s.player.peer)
end
