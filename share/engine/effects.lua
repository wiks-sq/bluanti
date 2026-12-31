-- Sounds and particles.
local E, core = ...
local W, R = E.write, E.read
local u8, u16, u32, f32, flag, vec = W.u8, W.u16, W.u32, W.f32, W.flag, W.vec
local message, send, text, number = E.message, E.send, E.text, E.number
local get_number, get_flag, get_text = E.get_number, E.get_flag, E.get_text
local type, tonumber, pairs, ipairs = type, tonumber, pairs, ipairs
local round = E.f32

local function distance(s, x, y, z)
	local pos = E.body_of(s).pos
	x, y, z = pos[0] - x, pos[1] - y, pos[2] - z
	return math.sqrt(x * x + y * y + z * z)
end
-- Clients that play, with their player.
local function each_player(f)
	for peer, c in pairs(E.clients) do
		local s = c.player and E.object_state(c.player)
		if s then f(peer, s) end
	end
end

-- Sounds -------------------------------------------------------------------------------------------------------------

-- Sounds that play until they are stopped or clients say that they are over: by number the set of clients that have it.
local playing, last_sound = {}, 0
local function next_sound()
	repeat
		last_sound = last_sound < 2147483647 and last_sound + 1 or 1
	until not playing[last_sound]
	return last_sound
end

local LOCAL, POSITION, OBJECT = 0, 1, 2
local function read_sound(spec, t)
	local s = { name = "", gain = 1, fade = 0, pitch = 1, start = 0, loop = false, kind = LOCAL, volume = 1, x = 0, y = 0, z = 0, object = 0, far = 320 }
	if type(spec) == "table" then
		s.name, s.gain = get_text(spec, "name") or s.name, get_number(spec, "gain") or s.gain
		s.fade, s.pitch = get_number(spec, "fade") or s.fade, get_number(spec, "pitch") or s.pitch
	elseif type(spec) == "string" or type(spec) == "number" then
		s.name = tostring(spec)
	end
	if type(t) ~= "table" then return s end
	s.fade, s.pitch = get_number(t, "fade") or s.fade, get_number(t, "pitch") or s.pitch
	s.start, s.loop, s.volume = get_number(t, "start_time") or 0, get_flag(t, "loop") or false, get_number(t, "gain") or 1
	s.to, s.except = get_text(t, "to_player") or "", get_text(t, "exclude_player") or ""
	if t.pos ~= nil then
		local x, y, z = E.loose_pos(t.pos)
		s.x, s.y, s.z, s.kind = round(x * 10), round(y * 10), round(z * 10), POSITION
	end
	if t.object ~= nil then
		local object = E.object_state(t.object)
		if object then
			local pos = E.body_of(object).pos
			s.x, s.y, s.z, s.kind, s.object = pos[0], pos[1], pos[2], OBJECT, object.id
		end
	end
	s.far = (get_number(t, "max_hear_distance") or 32) * 10
	return s
end

function core.sound_play(spec, params, ephemeral)
	local s = read_sound(spec, params)
	if E.loading then return not ephemeral and -1 or nil end
	local peers = {}
	if (s.to or "") ~= "" then
		local ref = E.players[s.to]
		if ref then peers[1] = E.object_state(ref).player.peer end
	else
		each_player(function(peer, p)
			if p.name ~= s.except and (s.kind == LOCAL or distance(p, s.x, s.y, s.z) <= s.far) then peers[#peers + 1] = peer end
		end)
	end
	if #peers == 0 then return not ephemeral and -1 or nil end
	local id = ephemeral and -1 or next_sound()
	message(0x3f)
	u32(id)
	W.text(s.name)
	f32(round(s.volume) * round(s.gain))
	u8(s.kind)
	vec(s.x, s.y, s.z)
	u16(s.object)
	flag(s.loop)
	f32(s.fade)
	f32(s.pitch)
	flag(ephemeral)
	f32(s.start)
	if ephemeral then
		for _, peer in ipairs(peers) do E.send_loose(peer, 0) end
		return nil
	end
	local listeners = {}
	for _, peer in ipairs(peers) do listeners[peer] = true end
	playing[id] = listeners
	E.send_to(peers)
	return id
end
local function send_listeners(listeners)
	local peers = {}
	for peer in pairs(listeners) do peers[#peers + 1] = peer end
	E.send_to(peers)
end
local function integer(v, n) return E.wrap(number(v, n, 3), 32, true) end
function core.sound_stop(id)
	id = integer(id, 1)
	local listeners = playing[id]
	if not listeners then return end
	playing[id] = nil
	message(0x40)
	u32(id)
	send_listeners(listeners)
end
function core.sound_fade(id, step, gain)
	id, step, gain = integer(id, 1), tonumber(step) or 0, tonumber(gain) or 0
	local listeners = playing[id]
	if not listeners then return end
	message(0x55)
	u32(id)
	f32(step)
	f32(gain)
	send_listeners(listeners)
	if gain <= 0 then playing[id] = nil end
end
local function forget_sound(id, peer)
	local listeners = playing[id]
	if not listeners then return end
	listeners[peer] = nil
	if next(listeners) == nil then playing[id] = nil end
end
-- REMOVED_SOUNDS: sounds that ended.
E.on_message(0x3a, function(c) for _ = 1, R.u16() do forget_sound(R.s32(), c.peer) end end)
function E.forget_sounds(peer)
	for id in pairs(playing) do forget_sound(id, peer) end
end

-- What particles are made of -----------------------------------------------------------------------------------------

-- Values have one, two or three numbers. A range is { min, max, bias }, a tween goes from one of these to another.
local function read_value(v, old, n)
	if v == nil then return old end
	if n == 1 then return { round(tonumber(v) or 0) } end
	if tonumber(v) then
		local x = round(tonumber(v))
		return { x, x, x }
	end
	if n == 2 then return { E.exact_pair(v) } end
	return { E.exact_pos(v) }
end
local function read_range(v, old, n)
	if v == nil then return old end
	if type(v) == "table" and v.min ~= nil then
		return { read_value(v.min, old[1], n), read_value(v.max, old[2], n), v.bias ~= nil and round(tonumber(v.bias) or 0) or old[3] }
	end
	local both = read_value(v, old[1], n)
	return { both, both, old[3] }
end
local function choice(what, names)
	local out, i = {}, 0
	for name in names:gmatch("%S+") do
		out[name] = i
		i = i + 1
	end
	return function(v, default)
		if v == nil then return default end
		if type(v) ~= "string" then error("bad argument (string expected, got " .. type(v) .. ")", 0) end
		if not out[v] then error(("%s must be one of ('%s')"):format(what, names:gsub(" ", "', '")), 0) end
		return out[v]
	end
end
local STYLE = choice("tween style", "fwd rev pulse flicker")
local ATTRACTOR = choice("attractor kind", "none point line plane")
local BLEND = choice("blend mode", "alpha add sub screen clip")
-- Reads the field `name`, or `name`_tween, or the old way with min`name` and max`name`.
local function read_tween(t, name, first, n, ranged)
	local get = ranged and read_range or read_value
	local tween = t[name .. "_tween"]
	if type(tween) == "table" then
		return { get(tween[1], first, n), get(tween[#tween], first, n), STYLE(tween.style, 0),
			tween.reps ~= nil and E.wrap(tonumber(tween.reps) or 0, 16) or 1, tween.start ~= nil and round(tonumber(tween.start) or 0) or 0 }
	end
	local from = first
	if t[name] ~= nil then
		from = get(t[name], first, n)
	elseif ranged then
		from = { read_value(t["min" .. name], first[1], n), read_value(t["max" .. name], first[2], n), first[3] }
	end
	return { from, from, 0, 1, 0 }
end

local ZERO, ONES = { 0, 0, 0 }, { 1, 1, 1 }
local NO_RANGE, ONE_RANGE = { ZERO, ZERO, 0 }, { ONES, ONES, 0 }
local function write_value(v, n) for i = 1, n do f32(v[i]) end end
local function write_range(r, n)
	write_value(r[1], n)
	write_value(r[2], n)
	f32(r[3])
end
local function write_tween(t, n, ranged)
	local put = ranged and write_range or write_value
	u8(t[3])
	u16(t[4])
	f32(t[5])
	put(t[1], n)
	put(t[2], n)
end

local function read_texture(v)
	local out = { name = "", blend = 0, alpha = { ONES, ONES, 0, 1, 0 }, scale = { ONES, ONES, 0, 1, 0 } }
	if v == nil then return out end
	if type(v) == "string" or type(v) == "number" then
		out.name = tostring(v)
		return out
	end
	if type(v) ~= "table" then error("bad argument (table expected, got " .. type(v) .. ")", 0) end
	out.name = text(v.name, 1)
	out.animation, out.blend = v.animation, BLEND(v.blend, 0)
	out.alpha, out.scale = read_tween(v, "alpha", ONES, 1), read_tween(v, "scale", ONES, 2)
	return out
end
local function write_texture(t, with_name, with_animation)
	u8((t.animation ~= nil and 1 or 0) + t.blend * 2)
	write_tween(t.alpha, 1)
	write_tween(t.scale, 2)
	if with_name then W.long(t.name) end
	if with_animation and t.animation ~= nil then E.write_animation(t.animation) end
end

local function bool(t, name) return get_flag(t, name) or false end
local function int(t, name, default)
	local v = get_number(t, name)
	return v and E.wrap(v, 32, true) or default
end
-- What single particles and spawners have in common.
local function read_common(t)
	local p = { collides = bool(t, "collisiondetection"), dies = bool(t, "collision_removal"), hits_objects = bool(t, "object_collision"),
		vertical = bool(t, "vertical"), animation = t.animation, texture = read_texture(t.texture), glow = int(t, "glow", 0),
		tile = int(t, "node_tile", 0), node = 127, turned = 0 }
	if type(t.node) == "table" then
		local id, _, param2 = E.node_of(t.node)
		p.node, p.turned = id, param2
	end
	return p
end

-- Single particles ---------------------------------------------------------------------------------------------------

-- Particles of this step: { player's name or "", x, y, z, message }.
local waiting = {}
local function strict_field(t, name, old)
	if type(t[name]) == "table" then return { E.exact_pos(t[name]) } end
	return old
end
function core.add_particle(t, vel, acc, time, size, collides, texture, player)
	local p
	if vel ~= nil then
		E.deprecated("Deprecated add_particle call with individual parameters instead of definition")
		p = read_common({ texture = text(texture, 7), collisiondetection = collides and true or false })
		p.pos, p.vel, p.acc = { E.exact_pos(t) }, { E.exact_pos(vel) }, { E.exact_pos(acc) }
		p.time, p.size, p.player = number(time, 4), number(size, 5), player ~= nil and text(player, 8) or ""
		p.drag, p.jitter, p.bounce = ZERO, NO_RANGE, NO_RANGE
	elseif type(t) == "table" then
		p = read_common(t)
		if type(t.vel) == "table" then E.deprecated("The use of vel is deprecated. Use velocity instead") end
		if type(t.acc) == "table" then E.deprecated("The use of acc is deprecated. Use acceleration instead") end
		p.pos = strict_field(t, "pos", ZERO)
		p.vel = strict_field(t, "velocity", strict_field(t, "vel", ZERO))
		p.acc = strict_field(t, "acceleration", strict_field(t, "acc", ZERO))
		p.time, p.size, p.player = get_number(t, "expirationtime") or 1, get_number(t, "size") or 1, get_text(t, "playername") or ""
		p.drag, p.jitter, p.bounce = strict_field(t, "drag", ZERO), read_range(t.jitter, NO_RANGE, 3), read_range(t.bounce, NO_RANGE, 1)
	else
		p = read_common({})
		p.pos, p.vel, p.acc, p.time, p.size, p.player, p.drag, p.jitter, p.bounce = ZERO, ZERO, ZERO, 1, 1, "", ZERO, NO_RANGE, NO_RANGE
	end
	if E.loading then return end
	local data = W.aside(function()
		write_value(p.pos, 3)
		write_value(p.vel, 3)
		write_value(p.acc, 3)
		f32(p.time)
		f32(p.size)
		flag(p.collides)
		W.long(p.texture.name)
		flag(p.vertical)
		flag(p.dies)
		E.write_animation(p.animation)
		u8(p.glow)
		flag(p.hits_objects)
		u16(p.node)
		u8(p.turned)
		u8(p.tile)
		write_value(p.drag, 3)
		write_range(p.jitter, 3)
		write_range(p.bounce, 1)
		write_texture(p.texture, false, false)
	end)
	waiting[#waiting + 1] = { p.player, p.pos[1] * 10, p.pos[2] * 10, p.pos[3] * 10, data }
end
local function farthest() return (tonumber(core.settings:get("max_block_send_distance")) or 0) * 160 end
-- Sends each player the particles near them: one message with those for this player alone, and one with those for all.
function E.send_particles()
	if #waiting == 0 then return end
	local all, far, packed = waiting, farthest(), {}
	waiting = {}
	each_player(function(peer, s)
		for _, whose in ipairs({ s.name, "" }) do
			local mine = {}
			for i, p in ipairs(all) do
				if p[1] == whose and distance(s, p[2], p[3], p[4]) <= far then mine[#mine + 1] = i end
			end
			if #mine > 0 then
				-- Players who are together often see the same.
				local key = table.concat(mine, " ")
				packed[key] = packed[key] or core.compress(W.aside(function() for _, i in ipairs(mine) do W.long(all[i][5]) end end), "zstd")
				message(0x64)
				W.long(packed[key])
				send(peer)
			end
		end
	end)
end

-- Spawners -----------------------------------------------------------------------------------------------------------

local last_spawner = 0
local function next_spawner()
	last_spawner = last_spawner < 4294967294 and last_spawner + 1 or 1
	return last_spawner
end
local function attached_to(v)
	if v == nil then return 0 end
	local s = E.object_state(v)
	return s and s.id or 0
end
local function read_spawner(t)
	local p = read_common(t)
	p.amount, p.time = int(t, "amount", 1), get_number(t, "time") or 1
	for _, name in ipairs({ "pos", "vel", "acc", "drag", "jitter", "radius" }) do p[name] = read_tween(t, name, NO_RANGE, 3, true) end
	p.exptime, p.size, p.bounce = read_tween(t, "exptime", ONE_RANGE, 1, true), read_tween(t, "size", ONE_RANGE, 1, true), read_tween(t, "bounce", NO_RANGE, 1, true)
	local a = t.attract
	p.attractor = 0
	if a ~= nil then
		if type(a) ~= "table" then error("bad argument (table expected, got " .. type(a) .. ")", 0) end
		p.attractor, p.dies_there = ATTRACTOR(a.kind, 0), a.die_on_contact == nil or a.die_on_contact and true or false
		if p.attractor ~= 0 then
			p.strength, p.origin = read_tween(a, "strength", NO_RANGE, 1, true), read_tween(a, "origin", ZERO, 3)
			p.origin_at = attached_to(a.origin_attached)
			if p.attractor ~= 1 then p.direction, p.direction_at = read_tween(a, "direction", ZERO, 3), attached_to(a.direction_attached) end
		end
	end
	p.at = attached_to(t.attached)
	p.pool = {}
	if type(t.texpool) == "table" then for i = 1, #t.texpool do p.pool[i] = read_texture(t.texpool[i]) end end
	p.player, p.except = get_text(t, "playername") or "", get_text(t, "exclude_player") or ""
	return p
end
local function write_spawner(p, id)
	message(0x47)
	u16(p.amount)
	f32(p.time)
	write_tween(p.pos, 3, true)
	write_tween(p.vel, 3, true)
	write_tween(p.acc, 3, true)
	write_tween(p.exptime, 1, true)
	write_tween(p.size, 1, true)
	flag(p.collides)
	W.long(p.texture.name)
	u32(id)
	flag(p.vertical)
	flag(p.dies)
	u16(p.at)
	E.write_animation(p.animation)
	u8(p.glow)
	flag(p.hits_objects)
	u16(p.node)
	u8(p.turned)
	u8(p.tile)
	write_texture(p.texture, false, true)
	write_tween(p.drag, 3, true)
	write_tween(p.jitter, 3, true)
	write_tween(p.bounce, 1, true)
	u8(p.attractor)
	if p.attractor ~= 0 then
		write_tween(p.strength, 1, true)
		write_tween(p.origin, 3)
		u16(p.origin_at)
		flag(p.dies_there)
		if p.attractor ~= 1 then
			write_tween(p.direction, 3)
			u16(p.direction_at)
		end
	end
	write_tween(p.radius, 3, true)
	u16(#p.pool)
	for _, t in ipairs(p.pool) do write_texture(t, true, true) end
end
function core.add_particlespawner(t, time, ...)
	local p
	if time ~= nil then
		E.deprecated("Deprecated add_particlespawner call with individual parameters instead of definition")
		local minpos, maxpos, minvel, maxvel, minacc, maxacc, minexptime, maxexptime, minsize, maxsize, collides, texture, player = ...
		p = read_spawner({ amount = number(t, 1), time = number(time, 2), minpos = minpos, maxpos = maxpos, minvel = minvel, maxvel = maxvel,
			minacc = minacc, maxacc = maxacc, minexptime = number(minexptime, 9), maxexptime = number(maxexptime, 10),
			minsize = number(minsize, 11), maxsize = number(maxsize, 12), collisiondetection = collides and true or false,
			texture = text(texture, 14), playername = player })
	else
		p = read_spawner(type(t) == "table" and t or {})
	end
	if p.time < 0 then error("particle spawner 'time' must be >= 0", 2) end
	if E.loading then return 4294967295 end
	local id = next_spawner()
	-- Players far away need not know about those that are over soon.
	local a, b = p.pos[1], p.pos[2]
	local x, y, z
	if p.at == 0 and p.time <= 1 and p.time ~= 0 then
		x = (a[1][1] + a[2][1] + b[1][1] + b[2][1]) / 4 * 10
		y = (a[1][2] + a[2][2] + b[1][2] + b[2][2]) / 4 * 10
		z = (a[1][3] + a[2][3] + b[1][3] + b[2][3]) / 4 * 10
	end
	local peers, far = {}, farthest()
	each_player(function(peer, s)
		if p.player ~= "" and p.player ~= s.name or p.player == "" and p.except == s.name then return end
		if not x or distance(s, x, y, z) <= far then peers[#peers + 1] = peer end
	end)
	if #peers > 0 then
		write_spawner(p, id)
		E.send_to(peers)
	end
	return id
end
function core.delete_particlespawner(id, player)
	id = number(id, 1)
	player = player ~= nil and text(player, 2) or ""
	if E.loading then error("Can't delete particle spawners during initialisation!", 2) end
	local ref = player ~= "" and E.players[player]
	if player ~= "" and not ref then return end
	message(0x53)
	u32(E.wrap(id, 32, true))
	if ref then send(E.object_state(ref).player.peer) else E.send_all(3) end
end
