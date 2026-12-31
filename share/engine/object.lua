-- Players and entities as mods hold them. A reference stays when its object is gone, and then most methods return nothing.
-- Where an object is and how it moves is in the engine's memory (bodies.blood); the rest is here.
local E, core = ...
local ffi, bit = E.ffi, bit
local band, bor, bnot, floor, sqrt = bit.band, bit.bor, bit.bnot, math.floor, math.sqrt
local type, error, pairs, ipairs, tostring, tonumber, f32, wrap = type, error, pairs, ipairs, tostring, tonumber, E.f32, E.wrap
local exact_pos, number, text = nil, E.number, E.text

local Body = ffi.typeof([[struct {
	float pos[3], speed[3], pull[3], turned[3], box_lo[3], box_hi[3];
	float step_height, face_offset, face_speed, spin, spun;
	uint32_t flags, parent, next, before, place;
	int32_t home[3];
}]])
local view = ffi.cast(ffi.typeof("struct { const void *pages, *keys, *slots; uint32_t mask, version; $ *bodies; } *", Body), E.view)
local GONE, HOME, PLAYER = 2, 128, 512
local ENTITY = 7
local world

local DEG, RAD = f32(f32(180) / f32(math.pi)), f32(f32(math.pi) / f32(180))

-- Objects by number, by reference, and in the order they are stepped in.
local objects, state_of, order = {}, {}, {}
local ordered, passes, last_id = true, 0, 0
E.objects = objects

local methods = {}
E.object_methods = methods
local meta = E.class("ObjectRef", methods)

-- The object behind a reference, or nil when it is gone.
local function get(o, name)
	local s = state_of[o]
	if s then
		if not s.gone then return s end
	elseif not E.is(o, methods) then
		error(("bad argument #1 to '%s' (ObjectRef expected, got %s)"):format(name or "?", o == nil and "no value" or type(o)), 3)
	end
end
E.object_state = get
function E.body_of(s) return view.bodies[s.id] end

-- Callbacks of entities ----------------------------------------------------------------------------------------------

local function call(s, name, ...)
	local entity = core.luaentities[s.id]
	local f = entity and entity[name]
	if f == nil then return end
	if type(f) ~= "function" then error(("bad argument #-1 to '%s' (function expected, got %s)"):format(name, type(f)), 0) end
	core.set_last_run_mod(entity.mod_origin or "??")
	return f(entity, ...)
end

-- Changes whenever some client might see other players than before. An object without children cannot hide a player.
E.company = 0
local function mixed() E.company = E.company + 1 end
function E.mark_player(s)
	local body = view.bodies[s.id]
	body.flags = bor(body.flags, PLAYER)
	mixed()
end

-- Being attached -----------------------------------------------------------------------------------------------------

-- Children are listed in the order that Luanti's std::unordered_set has, because their callbacks run in it: newest first,
-- but next to others in the same bucket.
local BUCKETS = { 13, 29, 59, 127, 257, 541, 1109, 2357, 5087, 10273, 20753, 42043, 85229 }
local function insert_child(list, buckets, child)
	local at = 1
	for i, other in ipairs(list) do
		if other.id % buckets == child.id % buckets then
			at = i
			break
		end
	end
	table.insert(list, at, child)
end
local function add_child(parent, child)
	local list = parent.children
	if #list + 1 > BUCKETS[list.size] then
		local new = { size = list.size + 1 }
		for _, other in ipairs(list) do insert_child(new, BUCKETS[new.size], other) end
		parent.children, list = new, new
	end
	insert_child(list, BUCKETS[list.size], child)
end

local function detached(s, parent)
	for i, child in ipairs(parent.children) do
		if child == s then
			table.remove(parent.children, i)
			break
		end
	end
	if not s.player then call(s, "on_detach", parent.ref) end
	if parent.gone then return end
	if not parent.player then call(parent, "on_detach_child", s.ref) end
end

-- Attaches an object, or detaches it when `parent` is nil.
local function set_parent(s, parent, bone, position, rotation, visible)
	local count = s.attach_count + 1
	s.attach_count = count
	local above = parent
	while above do
		above = above.parent
		if above == s then
			E.log(2, ("Mod bug: Attempted to attach object %d to parent %d but former is an (in)direct parent of latter."):format(s.id, parent.id))
			return
		end
	end
	local old = s.parent
	if s.player or s.children[1] then mixed() end
	s.parent, view.bodies[s.id].parent = nil, 0
	s.changed.attachment = true
	if old and old ~= parent then detached(s, old) end
	-- A callback may have attached it to something else, or removed it.
	if s.attach_count ~= count or s.gone then return end
	if s.player or s.children[1] then mixed() end
	s.parent, s.bone, s.attach_pos, s.attach_rot, s.force_visible = parent, bone, position, rotation, visible
	view.bodies[s.id].parent = parent and parent.id or 0
	if parent and old ~= parent then
		add_child(parent, s)
		if not parent.gone and not parent.player then call(parent, "on_attach_child", s.ref) end
	end
end
local ZERO = { 0, 0, 0 }
local function clear_parent(s) set_parent(s, nil, "", ZERO, ZERO, false) end
E.detach_object = clear_parent

-- Appearing and disappearing -------------------------------------------------------------------------------------------

-- Marks an object as gone. It is taken away at the end of a step.
local function mark(s, removal)
	if s[removal and "removed" or "asleep"] then return end
	clear_parent(s)
	while s.children[1] do clear_parent(s.children[1]) end
	if s.registered and not s.gone then call(s, "on_deactivate", removal) end
	s[removal and "removed" or "asleep"] = true
	s.gone = true
	if s.player then mixed() end
	local body = view.bodies[s.id]
	body.flags = bor(body.flags, GONE)
end
E.mark_object = mark

local function forget(s)
	local id = s.id
	s.gone = true
	core.object_refs[id], core.objects_by_guid[s.guid] = nil, nil
	objects[id], state_of[s.ref] = nil, nil
	s.finished = true
	E.bl_body_remove(world, id)
	if s.registered then core.luaentities[id] = nil end
end
E.forget_object = forget

-- All objects by number, for a pass over them. Objects that appear during the pass are not part of it.
local function begin_pass()
	if passes == 0 then
		local n, lowest = 0, 0
		for i = 1, #order do
			local s = order[i]
			order[i] = nil
			if not s.finished then
				n = n + 1
				order[n] = s
				if s.id < lowest then ordered = false end
				lowest = s.id
			end
		end
		if not ordered then
			table.sort(order, function(a, b) return a.id < b.id end)
			ordered = true
		end
	end
	passes = passes + 1
	return #order
end
local function end_pass() passes = passes - 1 end

local function free_id()
	local start = last_id
	repeat
		last_id = (last_id + 1) % 65536
		if last_id == start then return end
	until last_id ~= 0 and not objects[last_id]
	return last_id
end

local LIMIT = (31007 + 0.5) * 10

-- Makes an object at a position in tenths of a node.
local new_object
function E.new_object(...) return new_object(...) end
function E.object_by_id(id) return objects[id] end
function new_object(x, y, z, name, guid)
	E.objects_added = true
	local id = free_id()
	if not id then return E.log(1, "no free id available for an object") end
	if not (x >= -LIMIT and x <= LIMIT and y >= -LIMIT and y <= LIMIT and z >= -LIMIT and z <= LIMIT) then
		return E.log(2, ("object position (%g,%g,%g) outside maximum range"):format(x, y, z))
	end
	local ref = setmetatable({}, meta)
	local s = { id = id, ref = ref, name = name, guid = guid or "@" .. core.encode_base64(E.answer(E.bl_random_bytes(E.engine, 16))),
		hp = 1, armor = { fleshy = 100 }, props = E.new_properties(), attach_count = 0, children = { size = 1 }, tracks = {}, bones = {},
		texture_mod = "", gone = false, changed = {} }
	objects[id], state_of[ref] = s, s
	order[#order + 1] = s
	E.bl_body_add(world, id, x, y, z)
	core.object_refs[id], core.objects_by_guid[s.guid] = ref, ref
	return s
end

-- What is saved about an entity.
local bytes = ffi.new("uint8_t[43]")
local function put32(at, v)
	bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3] = bit.rshift(v, 24), band(bit.rshift(v, 16), 255), band(bit.rshift(v, 8), 255), band(v, 255)
end
local function fixed(v) return wrap(f32((v > 2147483 and 2147483 or v < -2147483 and -2147483 or v) * 1000), 32, true) end
local function be16(n) return string.char(floor(n / 256) % 256, n % 256) end
local function be32(n) return be16(floor(n / 65536)) .. be16(n % 65536) end
local function saved_form(s)
	local state = s.saved
	if s.registered then
		state = call(s, "get_staticdata")
		state = state == nil and "" or text(state, 1)
	end
	local body = view.bodies[s.id]
	bytes[0], bytes[1] = floor(s.hp / 256), s.hp % 256
	for i = 0, 2 do put32(2 + 4 * i, fixed(body.speed[i])) end
	put32(14, fixed(body.turned[1]))
	bytes[18] = 2
	put32(19, fixed(body.turned[0]))
	put32(23, fixed(body.turned[2]))
	ffi.copy(bytes + 27, core.decode_base64(s.guid:sub(2)), 16)
	return "\1" .. be16(#s.name) .. s.name .. be32(#state) .. state .. ffi.string(bytes, 43)
end

-- Brings an entity to life. `from` is the block and the text it was saved with.
local function start_entity(s, seconds, from)
	local id, body = s.id, view.bodies[s.id]
	if from then
		body.home[0], body.home[1], body.home[2] = from[1], from[2], from[3]
		body.flags = bor(body.flags, HOME)
		E.bl_body_keep(world, id, ENTITY, 1, from[4], #from[4])
	end
	local class = core.registered_entities[s.name]
	local p = s.props
	if type(class) == "table" then
		s.registered = true
		local entity = setmetatable({}, class)
		entity.object = s.ref
		core.luaentities[id] = entity
		p.hp_max = 10
		if E.has_old_properties(s.name, entity) then E.read_properties(s, p, entity, true) end
		E.read_properties(s, p, entity.initial_properties)
		E.apply_properties(view.bodies[id], p)
		s.hp = p.hp_max
		call(s, "on_activate", s.saved, seconds)
	else
		E.log(1, ('LuaEntity name "%s" not defined'):format(s.name))
		p.infotext, p.textures = s.name, { "unknown_object.png" }
		E.apply_properties(view.bodies[id], p)
	end
	if not from and p.static_save then
		local form = saved_form(s)
		if E.bl_body_keep(world, id, ENTITY, 0, form, #form) == 0 then
			E.log(1, ("could not emerge the block for storing id=%d statically"):format(id))
			mark(s, true)
			forget(s)
		end
	end
end
local function add_entity(s, seconds, from)
	local ok, problem = pcall(start_entity, s, seconds, from)
	if ok then return end
	E.log(1, "object could not be added due to a Lua error")
	mark(s, true)
	error(problem, 0)
end

function core.add_entity(pos, name, state)
	if not world or E.stopping then return end
	local x, y, z = exact_pos(pos)
	name = text(name, 2):match("^%Z*")
	state = state == nil and "" or text(state, 3)
	local s = new_object(f32(x * 10), f32(y * 10), f32(z * 10), name)
	if not s then return end
	s.saved = state
	add_entity(s, 0)
	if not s.gone then return s.ref end
end

function core.add_item(pos, item)
	if not world then return end
	local stack = E.globals_item_stack(item)
	if stack:is_empty() or not stack:is_known() then return end
	return core.spawn_item(pos, stack:to_string())
end

-- Wakes an object that was saved in a block. False when nobody knows what it is.
function E.wake_object(bx, by, bz, kind, x, y, z, data, seconds)
	if kind ~= ENTITY then return false end
	local at = 1
	local function take(n)
		at = at + n
		return data:byte(at - n, at - 1)
	end
	local function int(n)
		local v = 0
		for _, b in ipairs({ take(n) }) do v = v * 256 + b end
		return v
	end
	local function float() return f32(wrap(int(4), 32, true) / 1000) end
	local function rest(n)
		at = at + n
		return data:sub(at - n, at - 1)
	end
	local name, state, hp, speed, turned, guid = "", "", 1, { 0, 0, 0 }, { 0, 0, 0 }, nil
	if data ~= "" then
		if #data < 7 then return false end
		local version = int(1)
		name = rest(int(2))
		state = rest(int(4))
		if version >= 1 then
			hp = int(2)
			speed = { float(), float(), float() }
			turned[2] = float()
			local more = at <= #data and int(1) or 0
			if more >= 1 then turned[1], turned[3] = float(), float() end
			if more >= 2 then guid = rest(16) end
		end
	end
	local s = new_object(x, y, z, name, guid and #guid == 16 and "@" .. core.encode_base64(guid) or nil)
	if not s then return true end
	s.saved, s.hp = state, hp
	local body = view.bodies[s.id]
	for i = 0, 2 do body.speed[i], body.turned[i] = speed[i + 1], turned[i + 1] end
	add_entity(s, seconds, { bx, by, bz, data })
	return true
end

-- What the server does with all objects -------------------------------------------------------------------------------

local moved = ffi.typeof("const struct { uint32_t axis, is_object; int32_t x, y, z; float pos[3], old[3], new[3]; } *")
local AXES = { [0] = "x", "y", "z" }
local function vector(v) return E.push_vector(f32(v[0] / 10), f32(v[1] / 10), f32(v[2] / 10)) end

-- What `on_step` hears about collisions. `result` is what bl_body_step returned.
local function move_result(result)
	local list, n = ffi.cast(moved, E.mail.p), bit.rshift(result, 2)
	local ground, on_object = band(result, 1) ~= 0, band(result, 2) ~= 0
	if n == 1 and list[0].is_object == 0 then
		local c = list[0]
		return E.push_moveresult(ground, true, on_object, c.axis, c.x, c.y, c.z,
			f32(c.pos[0] / 10), f32(c.pos[1] / 10), f32(c.pos[2] / 10), f32(c.old[0] / 10), f32(c.old[1] / 10), f32(c.old[2] / 10),
			f32(c.new[0] / 10), f32(c.new[1] / 10), f32(c.new[2] / 10))
	end
	local collisions = {}
	for i = 1, n do
		local c = list[i - 1]
		local hit = { type = c.is_object ~= 0 and "object" or "node", axis = AXES[c.axis], new_pos = vector(c.pos),
			old_velocity = vector(c.old), new_velocity = vector(c.new) }
		if c.is_object ~= 0 then hit.object = objects[c.x] and objects[c.x].ref else hit.node_pos = E.push_vector(c.x, c.y, c.z) end
		collisions[i] = hit
	end
	return { touching_ground = ground, collides = n > 0, standing_on_object = on_object, collisions = collisions }
end

-- `tell` says that clients should hear about it.
function E.step_objects(dtime, tell)
	local n = begin_pass()
	for i = 1, n do
		local s = order[i]
		if s.player then
			if not s.gone then
				E.step_player(s, dtime)
				if tell and s.watchers then E.tell_object(s, dtime) end
			end
		elseif not s.gone then
			local id = s.id
			local result = E.bl_body_step(world, id, dtime)
			if s.registered then
				local entity = core.luaentities[id]
				local f = entity and entity.on_step
				if f ~= nil then
					if type(f) ~= "function" then error("bad argument #-1 to 'on_step' (function expected, got " .. type(f) .. ")", 0) end
					core.set_last_run_mod(entity.mod_origin or "??")
					f(entity, dtime, result >= 0 and move_result(result) or nil)
				end
			end
			if tell and s.watchers and not s.gone then E.tell_object(s, dtime) end
		end
	end
	end_pass()
end

-- Takes away the objects that are gone.
function E.sweep_objects()
	local n = begin_pass()
	for i = 1, n do
		local s = order[i]
		if s.gone and not s.finished then
			if s.removed then E.bl_body_strike(world, s.id, 1) end
			forget(s)
		end
	end
	end_pass()
end

-- Puts objects to sleep that are in no awake block, or with `all` every one.
function E.rest_objects(all)
	local n = begin_pass()
	for i = 1, n do
		local s = order[i]
		if not s.finished and not s.player and (all or not s.gone) then
			local id = s.id
			local fate = all and 2 or E.bl_body_stray(world, id)
			if s.gone then
				if s.removed then E.bl_body_strike(world, id, 1) end
				forget(s)
			elseif fate == 1 then
				E.bl_body_strike(world, id, 1)
				local form = saved_form(s)
				E.bl_body_keep(world, id, ENTITY, 0, form, #form)
			elseif fate == 2 then
				if s.props.static_save then
					local form = saved_form(s)
					if E.bl_body_sleep(world, id, ENTITY, form, #form) == 0 then
						E.log(2, ("the block of the object id=%d cannot hold more objects"):format(id))
					end
				else
					E.bl_body_strike(world, id, 1)
				end
				mark(s, false)
				forget(s)
			end
		end
	end
	end_pass()
end

function core.clear_objects(options)
	if not world then return end
	local everywhere = type(options) == "table" and options.mode == "full"
	local n = begin_pass()
	for i = 1, n do
		local s = order[i]
		if not s.finished and not s.player then
			E.bl_body_strike(world, s.id, 0)
			mark(s, true)
		end
	end
	end_pass()
	E.bl_clear_objects(world, everywhere and 1 or 0)
	E.env_state.last_clear_objects_time = ("%d"):format(E.clock.game)
end

-- How many objects except players are at most `radius` away, in tenths of a node, and their numbers. These stay valid until
-- the engine answers something else.
function E.things_near(pos, radius)
	local n = tonumber(E.bl_things_near(world, pos[0], pos[1], pos[2], radius)) / 4
	return n, ffi.cast("const uint32_t *", E.mail.p)
end
-- The states of the objects between two corners, in tenths of a node.
function E.objects_between(x1, y1, z1, x2, y2, z2)
	local n = E.bl_bodies_in(world, x1, y1, z1, x2, y2, z2, -1)
	local list, out = ffi.cast("const uint32_t *", E.mail.p), {}
	for i = 1, tonumber(n) / 4 do out[i] = objects[list[i - 1]] end
	return out
end
local function found(n)
	local list, out = ffi.cast("const uint32_t *", E.mail.p), {}
	for i = 1, tonumber(n) / 4 do out[i] = objects[list[i - 1]].ref end
	return out
end
function core.get_objects_inside_radius(pos, radius)
	if not world then return end
	local x, y, z = exact_pos(pos)
	x, y, z, radius = f32(x * 10), f32(y * 10), f32(z * 10), f32(E.float(radius, 2) * 10)
	if radius < 0 then return {} end
	return found(E.bl_bodies_in(world, x, y, z, 0, 0, 0, radius))
end
function core.get_objects_in_area(low, high)
	if not world then return end
	local x1, y1, z1 = E.loose_pos(low)
	local x2, y2, z2 = E.loose_pos(high)
	x1, y1, z1, x2, y2, z2 = E.sorted(f32(f32(x1) * 10), f32(f32(y1) * 10), f32(f32(z1) * 10), f32(f32(x2) * 10), f32(f32(y2) * 10), f32(f32(z2) * 10))
	return found(E.bl_bodies_in(world, x1, y1, z1, x2, y2, z2, -1))
end

-- Methods ------------------------------------------------------------------------------------------------------------

-- Numbers that Luanti insists are finite.
function E.float(v, n, level)
	v = number(v, n, (level or 2) + 1)
	if v ~= v or v == math.huge or v == -math.huge then error("Invalid number value (NaN or infinity)", 0) end
	v = f32(v)
	if v == math.huge or v == -math.huge then error("Number value is out-of-range for float", 0) end
	return v
end
local float = E.float

local function three(field, scale)
	return function(s)
		local v = view.bodies[s.id][field]
		return E.push_vector(f32(v[0] / scale), f32(v[1] / scale), f32(v[2] / scale))
	end
end
local position, velocity, acceleration = three("pos", 10), three("speed", 10), three("pull", 10)

local function put(s, field, x, y, z)
	local v = view.bodies[s.id][field]
	v[0], v[1], v[2] = x, y, z
end
local function go(s, x, y, z)
	put(s, "pos", x, y, z)
	E.bl_body_moved(world, s.id)
end

function methods.is_valid(o) return get(o, "is_valid") ~= nil end
function methods.remove(o)
	local s = get(o, "remove")
	if s and not s.player then mark(s, true) end
end
function methods.get_guid(o)
	local s = get(o, "get_guid")
	if s then return s.guid end
end
function methods.get_pos(o)
	local s = get(o, "get_pos")
	if s then return position(s) end
end
function methods.set_pos(o, pos)
	local s = get(o, "set_pos")
	if not s then return end
	local x, y, z = exact_pos(pos)
	if s.parent then return end
	if s.player then return E.teleport(s, x * 10, y * 10, z * 10) end
	go(s, x * 10, y * 10, z * 10)
	s.changed.position = true
end
function methods.add_pos(o, pos)
	local s = get(o, "add_pos")
	if not s then return end
	local x, y, z = exact_pos(pos)
	if s.parent then return end
	local p = view.bodies[s.id].pos
	if s.player then return E.shift_player(s, f32(x * 10), f32(y * 10), f32(z * 10)) end
	go(s, p[0] + f32(x * 10), p[1] + f32(y * 10), p[2] + f32(z * 10))
end
function methods.move_to(o, pos, continuous)
	local s = get(o, "move_to")
	if not s then return end
	local x, y, z = exact_pos(pos)
	if s.parent then return end
	if s.player then return E.teleport(s, x * 10, y * 10, z * 10, true) end
	go(s, x * 10, y * 10, z * 10)
	if not continuous then s.changed.position = "smooth" end
end

-- Gives an entity new hit points. At 0 it dies.
function E.set_object_hp(s, hp, killer)
	if s.player then return E.set_player_hp(s, hp, "set_hp_max") end
	s.hp = hp < 0 and 0 or hp > 65535 and 65535 or hp
	E.tell_punched(s)
	if s.hp == 0 and not s.gone then
		if s.registered then call(s, "on_death", killer) end
		mark(s, true)
	end
end
function methods.set_hp(o, hp, reason)
	local s = get(o, "set_hp")
	if not s then return end
	hp = wrap(float(hp, 2), 32, true)
	if s.player then return E.set_player_hp(s, hp, "set_hp", type(reason) == "table" and reason or {}) end
	E.set_object_hp(s, hp)
end
function methods.get_hp(o)
	local s = get(o, "get_hp")
	return s and s.hp or 1
end

-- What an object is called in the log.
function E.describe_object(s)
	if s.player then return "player " .. s.name end
	local pos = view.bodies[s.id].pos
	local function node(v) return floor(v / 10 + 0.5) end
	return ('LuaEntitySAO "%s" at (%d,%d,%d)'):format(s.name, node(pos[0]), node(pos[1]), node(pos[2]))
end
-- Has the state of an object take a punch from another, or from nobody. Returns the wear on the tool.
function E.punch_object(s, by, time, caps, x, y, z)
	if s.player then return E.punch_player(s, by, time, caps, x, y, z) end
	if not s.registered then
		mark(s, true)
		return 0
	end
	local item = by and (by.player and E.tool_in_hand(by) or E.wielded_item(by))
	local hit = not (s.armor.immortal or by and s.armor.punch_operable and item:get_name() == "")
	local damage, wear = 0, 0
	if hit then damage, wear = E.hit_params(s.armor, caps, time, item and item:get_wear() or 0) end
	local killer, old = by and by.ref or nil, s.hp
	local handled = call(s, "on_punch", killer, time, E.copy_table(caps), E.push_vector(x, y, z), damage)
	if not handled and hit then E.set_object_hp(s, s.hp - damage, killer) end
	if by and by.player then
		E.log(3, ("%s (id=%d, hp=%d) punched %s (id=%d, hp=%d), damage=%d%s"):format(E.describe_object(by), by.id, by.hp,
			E.describe_object(s), s.id, s.hp, old - s.hp, handled and " (handled by Lua)" or ""))
	end
	return wear
end
function E.right_click(s, by)
	if s.player then return core.run_callbacks(core.registered_on_rightclickplayers, 0, s.ref, by.ref) end
	if s.registered then call(s, "on_rightclick", by.ref) end
end

function methods.punch(o, puncher, time, caps, dir)
	local s = get(o, "punch")
	local by = puncher ~= nil and get(puncher, "punch") or nil
	if not s then return end
	time = time == nil and 1000000 or float(time, 3)
	if type(caps) ~= "table" then error(("bad argument #4 to 'punch' (table expected, got %s)"):format(caps == nil and "no value" or type(caps)), 2) end
	caps = E.read_caps(caps)
	local x, y, z = 0, 0, 0
	if dir ~= nil then
		x, y, z = exact_pos(dir)
	elseif by then
		local a, b = view.bodies[s.id].pos, view.bodies[by.id].pos
		x, y, z = f32(a[0] - b[0]), f32(a[1] - b[1]), f32(a[2] - b[2])
	end
	if by then
		local square = f32(f32(f32(x * x) + f32(y * y)) + f32(z * z))
		if square ~= 0 then
			local scale = 1 / sqrt(square)
			x, y, z = f32(x * scale), f32(y * scale), f32(z * scale)
		end
	end
	return E.punch_object(s, by, time, caps, x, y, z)
end
function methods.right_click(o, clicker)
	local s, by = get(o, "right_click"), get(clicker, "right_click")
	if s and by then E.right_click(s, by) end
end

function E.wielded_item(s) return s.player and E.player_wields(s) or E.globals_item_stack() end
function methods.get_inventory(o)
	local s = get(o, "get_inventory")
	if s then return s.player and E.player_inventory(s) or nil end
end
function methods.get_wield_list(o)
	local s = get(o, "get_wield_list")
	if s then return s.player and "main" or "" end
end
function methods.get_wield_index(o)
	local s = get(o, "get_wield_index")
	if s then return s.player and E.wield_index(s) or 1 end
end
function methods.get_wielded_item(o)
	local s = get(o, "get_wielded_item")
	return s and E.wielded_item(s) or E.globals_item_stack()
end
function methods.set_wielded_item(o, item, still)
	local s = get(o, "set_wielded_item")
	if not s then return end
	item = E.globals_item_stack(item)
	if not s.player or not E.set_player_wields(s, item) then return false end
	-- Clients hear of it at once, `still` being whether the hand keeps still, and of what else changes with the step.
	E.send_inventory(s, false, still)
	return true
end

function methods.set_armor_groups(o, groups)
	local s = get(o, "set_armor_groups")
	if not s then return end
	groups = E.read_groups(groups)
	if s.player and not core.settings:get_bool("enable_damage") and not groups.immortal then
		E.log(2, "Mod tried to enable damage for a player, but it's disabled globally. Ignoring.")
		groups.immortal = 1
	end
	s.armor, s.changed.armor = groups, true
end
function methods.get_armor_groups(o)
	local s = get(o, "get_armor_groups")
	if s then return E.copy_table(s.armor) end
end

-- Animations. Tracks are numbered from 1, or have names.
local function track_of(v)
	if type(v) == "string" then return v end
	v = wrap(number(v, 2, 3), 32, true)
	if v < 1 or v > 65536 then error("Track number out of range (1 to 65536)", 0) end
	return v
end
-- Clients are told of the tracks that changed.
local function animated(s, track, how)
	local changed = s.changed.tracks or {}
	s.changed.tracks = changed
	if how ~= "speed" or not changed[track] then changed[track] = how or "all" end
end
function methods.set_animation(o, frames, speed, blend, loop)
	local s = get(o, "set_animation")
	if not s then return end
	local a, b = 1, 1
	if frames ~= nil then a, b = E.exact_pair(frames) end
	s.tracks[1] = { min_frame = math.max(0, math.min(a, b)), max_frame = math.max(0, math.max(a, b)), start_frame = 0,
		speed = speed == nil and 15 or float(speed, 3), blend = blend == nil and 0 or float(blend, 4),
		loop = loop == nil or loop and true or false, priority = 0 }
	animated(s, 1)
end
function methods.get_animation(o)
	local s = get(o, "get_animation")
	if not s then return end
	local t = s.tracks[1]
	if not t then return E.push_vector2(1, 1), 15, 0, true end
	return E.push_vector2(t.min_frame, t.max_frame), t.speed, t.blend, t.loop
end
function methods.set_animation_frame_speed(o, speed)
	local s = get(o, "set_animation_frame_speed")
	if not s then return end
	if speed == nil then return false end
	speed = float(speed, 2)
	if s.tracks[1] then
		s.tracks[1].speed = speed
		animated(s, 1, "speed")
	end
	return true
end
local function must_get(o, name) return get(o, name) or error("Invalid ObjectRef", 0) end
function methods.play_animation(o, track, spec)
	local s = must_get(o, "play_animation")
	track = track_of(track)
	local t = { min_frame = 0, max_frame = math.huge, start_frame = 0, speed = 1, blend = 0, loop = true, priority = 0 }
	if spec ~= nil then
		if type(spec) ~= "table" then error("bad argument #3 to 'play_animation' (table expected, got " .. type(spec) .. ")", 2) end
		for _, name in ipairs({ "min_frame", "max_frame", "speed", "blend" }) do t[name] = f32(E.get_number(spec, name) or t[name]) end
		if t.min_frame > t.max_frame then error("expected min_frame <= max_frame", 0) end
		t.start_frame = f32(E.get_number(spec, "start_frame") or t.speed >= 0 and t.min_frame or t.max_frame)
		local loop = E.get_flag(spec, "loop")
		if loop ~= nil then t.loop = loop end
		t.priority = wrap(E.get_number(spec, "priority") or 0, 32, true)
	end
	s.tracks[track] = t
	animated(s, track)
end
function methods.update_animation(o, track, spec)
	local s = must_get(o, "update_animation")
	track = track_of(track)
	if spec == nil then return end
	local speed = E.get_number(spec, "speed")
	if speed and s.tracks[track] then
		s.tracks[track].speed = f32(speed)
		animated(s, track, "speed")
	end
end
function methods.stop_animation(o, track)
	local s = must_get(o, "stop_animation")
	if track ~= nil then track = track_of(track) end
	for name in pairs(s.tracks) do
		if track == nil or name == track then
			animated(s, name)
			s.tracks[name] = nil
		end
	end
end
function methods.get_animations(o) return E.copy_table(must_get(o, "get_animations").tracks) end

-- Bones
local function zero() return { 0, 0, 0 } end
local function new_bone()
	return { position = { vec = zero(), interpolation = 0, absolute = false }, rotation = { vec = zero(), interpolation = 0, absolute = false },
		scale = { vec = { 1, 1, 1 }, interpolation = 0, absolute = false } }
end
function methods.set_bone_position(o, bone, pos, turned)
	E.deprecated("Deprecated call to set_bone_position, use set_bone_override instead", 2)
	local s = get(o, "set_bone_position")
	if not s then return end
	bone = bone == nil and "" or text(bone, 2)
	local b = new_bone()
	if pos ~= nil then b.position.vec = { exact_pos(pos) } end
	if turned ~= nil then
		local x, y, z = exact_pos(turned)
		b.rotation.vec = { f32(x * RAD), f32(y * RAD), f32(z * RAD) }
	end
	b.position.absolute, b.rotation.absolute = true, true
	s.bones[bone], s.changed.bones = b, true
end
local function vec(v) return E.push_vector(v[1], v[2], v[3]) end
function methods.get_bone_position(o, bone)
	E.deprecated("Deprecated call to get_bone_position, use get_bone_override instead", 2)
	local s = get(o, "get_bone_position")
	if not s then return end
	local b = s.bones[bone == nil and "" or text(bone, 2)] or new_bone()
	local r = b.rotation.vec
	return vec(b.position.vec), E.push_vector(f32(r[1] * DEG), f32(r[2] * DEG), f32(r[3] * DEG))
end
function methods.set_bone_override(o, bone, override)
	local s = get(o, "set_bone_override")
	if not s then return end
	bone = text(bone, 2)
	local b = new_bone()
	if override ~= nil then
		for _, name in ipairs({ "position", "rotation", "scale" }) do
			local from = override[name]
			if from ~= nil then
				if from.vec ~= nil then b[name].vec = { exact_pos(from.vec) } end
				b[name].absolute = from.absolute and true or false
				if tonumber(from.interpolation) then b[name].interpolation = f32(tonumber(from.interpolation)) end
			end
		end
	end
	s.bones[bone], s.changed.bones = b, true
end
local function push_bone(b)
	local out = {}
	for name, v in pairs(b) do out[name] = { vec = vec(v.vec), interpolation = v.interpolation, absolute = v.absolute } end
	return out
end
function methods.get_bone_override(o, bone)
	local s = get(o, "get_bone_override")
	if s then return push_bone(s.bones[text(bone, 2)] or new_bone()) end
end
function methods.get_bone_overrides(o)
	local s = get(o, "get_bone_overrides")
	if not s then return end
	local out = {}
	for name, b in pairs(s.bones) do out[name] = push_bone(b) end
	return out
end

function methods.set_attach(o, to, bone, pos, turned, visible)
	local s, parent = get(o, "set_attach"), get(to, "set_attach")
	if not s or not parent then return end
	if s == parent then error("ObjectRef::set_attach: attaching object to itself is not allowed.", 0) end
	set_parent(s, parent, bone == nil and "" or text(bone, 3), pos == nil and ZERO or { exact_pos(pos) },
		turned == nil and ZERO or { exact_pos(turned) }, visible and true or false)
end
function methods.get_attach(o)
	local s = get(o, "get_attach")
	if s and s.parent then return s.parent.ref, s.bone, vec(s.attach_pos), vec(s.attach_rot), s.force_visible end
end
function methods.get_children(o)
	local s = get(o, "get_children")
	if not s then return end
	local out = {}
	for i, child in ipairs(s.children) do out[i] = child.ref end
	return out
end
function methods.set_detach(o)
	local s = get(o, "set_detach")
	if s then clear_parent(s) end
end

function methods.set_properties(o, t)
	local s = get(o, "set_properties")
	if not s then return end
	E.read_properties(s, s.props, t)
	E.apply_properties(view.bodies[s.id], s.props)
	s.changed.properties, s.looks_new = true, true
end
function methods.get_properties(o)
	local s = get(o, "get_properties")
	if s then return E.push_properties(s.props) end
end
function methods.set_nametag_attributes(o, t)
	local s = get(o, "set_nametag_attributes")
	if not s then return end
	local p = s.props
	if t.color ~= nil then
		local r, g, b, a = E.color(t.color)
		if r then p.nametag_color = { a = a, r = r, g = g, b = b } end
	end
	if t.bgcolor then
		local r, g, b, a = E.color(t.bgcolor)
		if r then p.nametag_bgcolor = { a = a, r = r, g = g, b = b } end
	elseif t.bgcolor == false then
		p.nametag_bgcolor = false
	end
	p.nametag = E.get_text(t, "text") or p.nametag
	E.check_property_lengths(p)
	s.changed.properties, s.looks_new = true, true
end
function methods.get_nametag_attributes(o)
	local s = get(o, "get_nametag_attributes")
	if not s then return end
	local p = E.push_properties(s.props)
	return { color = p.nametag_color, bgcolor = p.nametag_bgcolor, text = p.nametag }
end

-- Who may see an object.
function methods.set_observers(o, names)
	local s = must_get(o, "set_observers")
	mixed()
	if names == nil then
		s.observers = nil
		return
	end
	if type(names) ~= "table" then error("bad argument #2 to 'set_observers' (table expected, got " .. type(names) .. ")", 2) end
	local out = {}
	for name, value in pairs(names) do
		name = E.text_key(name)
		if not core.is_valid_player_name(name) then error("Observer name is not a valid player name", 0) end
		if not value then error("Values in the `observers` table need to be true", 0) end
		out[name] = true
	end
	if s.player then out[s.name] = true end
	s.observers = out
end
local function observed(o, name) return get(o, name) or error("invalid ObjectRef", 0) end
function methods.get_observers(o)
	local s = observed(o, "get_observers")
	return s.observers and E.copy_table(s.observers) or nil
end
function methods.get_effective_observers(o)
	local s = observed(o, "get_effective_observers")
	local names
	while s do
		if s.observers then
			if not names then names = E.copy_table(s.observers) else
				for name in pairs(names) do if not s.observers[name] then names[name] = nil end end
			end
		end
		s = s.parent
	end
	return names
end

-- Movement. Players move by themselves, so most of this is for entities.
local function entity(o, name)
	local s = get(o, name)
	if s and not s.player then return s end
end
function methods.set_velocity(o, v)
	local s = entity(o, "set_velocity")
	if not s then return end
	local x, y, z = exact_pos(v)
	put(s, "speed", x * 10, y * 10, z * 10)
end
function methods.add_velocity(o, v)
	local s = get(o, "add_velocity")
	if not s then return end
	local x, y, z = exact_pos(v)
	if s.player then return E.push_player(s, x, y, z) end
	local old = view.bodies[s.id].speed
	put(s, "speed", old[0] + f32(x * 10), old[1] + f32(y * 10), old[2] + f32(z * 10))
end
function methods.get_velocity(o)
	local s = get(o, "get_velocity")
	if s then return velocity(s) end
end
function methods.set_acceleration(o, v)
	local s = entity(o, "set_acceleration")
	if not s then return end
	local x, y, z = exact_pos(v)
	put(s, "pull", x * 10, y * 10, z * 10)
end
function methods.get_acceleration(o)
	local s = entity(o, "get_acceleration")
	if s then return acceleration(s) end
end
function methods.set_rotation(o, v, smooth)
	local s = entity(o, "set_rotation")
	if not s then return end
	local x, y, z = exact_pos(v)
	put(s, "turned", x * DEG, y * DEG, z * DEG)
	s.jump_turn = smooth == false
end
function methods.get_rotation(o)
	local s = entity(o, "get_rotation")
	if not s then return end
	local v = view.bodies[s.id].turned
	return E.push_vector(f32(v[0] * RAD), f32(v[1] * RAD), f32(v[2] * RAD))
end
function methods.set_yaw(o, yaw)
	local s = entity(o, "set_yaw")
	if s then put(s, "turned", 0, float(yaw, 2) * DEG, 0) end
end
function methods.get_yaw(o)
	local s = entity(o, "get_yaw")
	if s then return f32(view.bodies[s.id].turned[1] * RAD) end
end

function methods.set_texture_mod(o, mod)
	local s = entity(o, "set_texture_mod")
	if s then s.texture_mod, s.changed.texture_mod = text(mod, 2), true end
end
function methods.get_texture_mod(o)
	local s = entity(o, "get_texture_mod")
	if s then return s.texture_mod:match("^%Z*") end
end
function methods.set_sprite(o, start, frames, length, by_view)
	local s = entity(o, "set_sprite")
	if not s then return end
	local x, y = 0, 0
	if start ~= nil then x, y = E.read_pair(start) end
	E.tell_sprite(s, { x = wrap(x, 16, true), y = wrap(y, 16, true), frames = frames == nil and 1 or wrap(number(frames, 3), 32, true),
		length = length == nil and f32(0.2) or float(length, 4), by_view = by_view and true or false })
end
function methods.get_entity_name(o)
	local s = entity(o, "get_entity_name")
	E.deprecated('Deprecated call to "get_entity_name"', 2)
	if s then return s.name end
end
function methods.get_luaentity(o)
	local s = entity(o, "get_luaentity")
	if s then return core.luaentities[s.id] end
end
function methods.is_player(o)
	local s = get(o, "is_player")
	return s ~= nil and s.player ~= nil
end
function methods.get_player_name(o)
	local s = get(o, "get_player_name")
	return s and s.player and s.name or ""
end

for old, new in pairs({ getpos = "get_pos", setpos = "set_pos", moveto = "move_to", setvelocity = "set_velocity",
	add_player_velocity = "add_velocity", getvelocity = "get_velocity", get_player_velocity = "get_velocity",
	setacceleration = "set_acceleration", getacceleration = "get_acceleration", setyaw = "set_yaw", getyaw = "get_yaw",
	settexturemod = "set_texture_mod", setsprite = "set_sprite" }) do methods[old] = methods[new] end

local addresses, address_of = 0, setmetatable({}, { __mode = "k" })
function meta.__tostring(o)
	local s = get(o, "tostring")
	if s and s.player then return "ObjectRef (player): " .. s.name end
	if s then return ("ObjectRef (entity): %s (id: %d)"):format(s.name, s.id) end
	if not address_of[o] then
		addresses = addresses + 1
		address_of[o] = addresses
	end
	return ("ObjectRef (invalid): 0x%x"):format(address_of[o])
end

-- A reference to nobody, which callbacks get where no player is involved.
function E.no_object() return setmetatable({}, meta) end

function E.open_objects(handle)
	world, exact_pos = handle, E.exact_pos
end
