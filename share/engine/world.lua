-- The map as mods see it: nodes, light, levels, searches and the time of day. Blocks in memory are read directly from
-- the engine's memory; every change goes through the engine.
local E, core = ...
local ffi, bit, engine = E.ffi, bit, E.engine
local band, bxor, lshift, rshift, arshift, floor, ceil = bit.band, bit.bxor, bit.lshift, bit.rshift, bit.arshift, math.floor, math.ceil
local type, tonumber, error, pairs, ipairs = type, tonumber, error, pairs, ipairs
local AIR, IGNORE = 126, 127
-- Handle of the running world. While mods load there is none, and functions that need it do nothing, as in Luanti.
local world

-- Positions ----------------------------------------------------------------------------------------------------------

-- Rounds to a node position the way Luanti's C++ code does, with 16 bits.
local function whole(v)
	v = v > 0 and floor(v + 0.5) or ceil(v - 0.5)
	if not (v > -2147483649 and v < 2147483648) then return 0 end
	return arshift(lshift(v, 16), 16)
end

local function loose(v, axis)
	if type(v) == "number" then return v end
	if v == nil then error("Invalid vector coordinate " .. axis .. " (value is nil).", 4) end
	return tonumber(v) or 0
end
-- Three whole numbers from a position that a mod gave.
local function node_pos(pos)
	local x, y, z = E.read_vector(pos)
	return whole(loose(x, "x")), whole(loose(y, "y")), whole(loose(z, "z"))
end
E.node_pos, E.whole = node_pos, whole

local function strict(v, axis, single)
	if type(v) ~= "number" then error(("Invalid vector coordinate %s (expected number got %s)."):format(axis, type(v)), 4) end
	if single then v = E.f32(v) end
	if v ~= v or v == math.huge or v == -math.huge then
		error(("Invalid %s value for '%s' (NaN or infinity)"):format(single and "float" or "double", axis), 4)
	end
	return v
end
-- The same for functions that insist on proper numbers.
local function strict_pos(pos)
	local x, y, z = E.read_vector(pos)
	return whole(strict(x, "x")), whole(strict(y, "y")), whole(strict(z, "z"))
end
local function exact_pos(pos)
	local x, y, z = E.read_vector(pos)
	return strict(x, "x", true), strict(y, "y", true), strict(z, "z", true)
end
E.strict_pos, E.exact_pos = strict_pos, exact_pos
function E.exact_pair(v)
	local x, y = E.read_vector2(v)
	return strict(x, "x", true), strict(y, "y", true)
end
function E.loose_pos(pos)
	local x, y, z = E.read_vector(pos)
	return loose(x, "x"), loose(y, "y"), loose(z, "z")
end

-- Two corners in order.
local function sorted(x1, y1, z1, x2, y2, z2)
	if x1 > x2 then x1, x2 = x2, x1 end
	if y1 > y2 then y1, y2 = y2, y1 end
	if z1 > z2 then z1, z2 = z2, z1 end
	return x1, y1, z1, x2, y2, z2
end
E.sorted = sorted

-- Reading nodes ------------------------------------------------------------------------------------------------------

local view = ffi.cast([[struct {
	struct { const uint16_t *ids; const uint8_t *light; const uint8_t *param2; } *pages;
	const struct { int16_t x, y, z; uint16_t used; } *keys;
	const uint32_t *slots;
	uint32_t mask, version;
} *]], E.view)

-- The slot of the block last asked for, because the next node is usually in the same one.
local last_x, last_y, last_z, last_version, last_slot = 0, 0, 0, -1, -1

-- The slot of a block, or -1 when it is not in memory. Searches the table that map.blood keeps.
local function find_slot(x, y, z)
	local version = view.version
	if x == last_x and y == last_y and z == last_z and version == last_version then return last_slot end
	local h = bxor(x * 73856093, y * 19349663, z * 83492791)
	local mask, keys = view.mask, view.keys
	local i = band(bxor(h, rshift(h, 15)), mask)
	local slot = -1
	while keys[i].used ~= 0 do
		if keys[i].x == x and keys[i].y == y and keys[i].z == z then
			slot = view.slots[i]
			break
		end
		i = band(i + 1, mask)
	end
	last_x, last_y, last_z, last_version, last_slot = x, y, z, version, slot
	return slot
end

local function index_in(x, y, z) return band(z, 15) * 256 + band(y, 15) * 16 + band(x, 15) end

-- Scripts of the map generator work on the nodes of one chunk, a box as in voxel.lua, instead of the map.
local in_box = E.env == "emerge"
local box
function E.work_in(b) box, world = b, b and E.world_handle end
local function box_index(x, y, z)
	x, y, z = x - box.x1, y - box.y1, z - box.z1
	if x < 0 or y < 0 or z < 0 or x >= box.nx or y >= box.ny or z >= box.nz then return end
	return (z * box.ny + y) * box.nx + x
end
local function box_node_at(x, y, z)
	local i = box_index(x, y, z)
	if not i then return IGNORE, 0, 0, false end
	return box.ids[i], box.light[i], box.param2[i], true
end

-- Node, light, param2 and whether the place is in memory.
local function map_node_at(x, y, z)
	if not world then return IGNORE, 0, 0, false end
	local slot = find_slot(arshift(x, 4), arshift(y, 4), arshift(z, 4))
	if slot < 0 then return IGNORE, 0, 0, false end
	local i = index_in(x, y, z)
	return view.pages[slot].ids[i], view.pages[slot].light[i], view.pages[slot].param2[i], true
end
local node_at = in_box and box_node_at or map_node_at
E.node_at, E.find_slot = node_at, find_slot

function core.get_node_raw(x, y, z)
	if not world then return end
	if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
		if x == nil then error("X position is nil", 2) end
		if y == nil then error("Y position is nil", 2) end
		if z == nil then error("Z position is nil", 2) end
		x, y, z = tonumber(x) or 0, tonumber(y) or 0, tonumber(z) or 0
	end
	return node_at(whole(x), whole(y), whole(z))
end

-- Nodes that no loaded mod defines keep the name they have on disk.
local known_name = core.get_name_from_content_id
function core.get_name_from_content_id(id)
	local name = known_name(id)
	if name == "unknown" and world and id ~= 125 then name = E.answer(E.bl_node_name(world, whole(id))) or name end
	return name
end

-- What the engine needs of the definitions, by node id ----------------------------------------------------------------

local ON_DESTRUCT, AFTER_DESTRUCT, ON_CONSTRUCT = 1, 2, 4
-- Which callbacks a node has.
local hooks = ffi.new("uint8_t[65536]")
-- Light a node gives off, and 32 when it stores light.
local optics = ffi.new("uint8_t[65536]")
-- How a node stores its level: 1 liquid source, 2 flowing liquid, 4 leveled.
local level_kind = ffi.new("uint8_t[65536]")
local leveled, leveled_max = ffi.new("uint8_t[65536]"), ffi.new("uint8_t[65536]")
local source_of, flowing_of = {}, {}
E.optics = optics

local function read_definitions()
	for name, id in pairs(E.node_ids) do
		local item = E.item_defs[E.item_ids[name] or -1]
		if item then
			local def = item.def
			hooks[id] = (def.on_destruct ~= nil and ON_DESTRUCT or 0) + (def.after_destruct ~= nil and AFTER_DESTRUCT or 0)
				+ (def.on_construct ~= nil and ON_CONSTRUCT or 0)
			local glow = math.max(0, math.min(14, tonumber(def.light_source) or 0))
			optics[id] = glow + (def.paramtype == "light" and 32 or 0)
			level_kind[id] = (def.liquidtype == "source" and 1 or 0)
				+ ((def.liquidtype == "flowing" or def.paramtype2 == "flowingliquid") and 2 or 0) + (def.paramtype2 == "leveled" and 4 or 0)
			leveled[id] = tonumber(def.leveled) or 0
			leveled_max[id] = math.min(tonumber(def.leveled_max) or 127, 127)
			source_of[id] = E.node_ids[E.aliases[def.liquid_alternative_source] or def.liquid_alternative_source or ""] or IGNORE
			flowing_of[id] = E.node_ids[E.aliases[def.liquid_alternative_flowing] or def.liquid_alternative_flowing or ""] or IGNORE
		end
	end
	-- These two are the engine's own.
	optics[AIR] = 32
end

-- The node at a place, for scripts of the map generator. In the main state builtin has its own.
if in_box then
	function core.get_node_or_nil(pos)
		if not world then return end
		local id, param1, param2, there = node_at(node_pos(pos))
		if there then return E.push_node(id, param1, param2) end
		return nil
	end
end

-- Changing nodes -----------------------------------------------------------------------------------------------------

-- The callback of an item, looked up when it is needed because mods may replace it.
local function item_callback(name, what)
	local def = core.registered_items[name]
	if type(def) ~= "table" then
		E.log(1, 'Item "' .. name .. '" not defined')
		def = core.nodedef_default
	end
	local f = def[what]
	if type(f) == "function" then return f end
	if f ~= nil then E.log(1, ('Item "%s" callback "%s" is not a function'):format(name, what)) end
end
E.item_callback = item_callback
local function callback(id, what) return item_callback(core.get_name_from_content_id(id), what) end
E.node_callback = callback

-- What clients hear about a changed node. See viewers.blood.
local ADDED, SWAPPED, REMOVED = 0, 1, 2
local function set_node(x, y, z, id, param1, param2, kind)
	local old, old1, old2 = node_at(x, y, z)
	local has = hooks[old]
	if has ~= 0 and band(has, ON_DESTRUCT) ~= 0 then
		local f = callback(old, "on_destruct")
		if f then f(E.push_vector(x, y, z)) end
	end
	if E.bl_set_node(world, x, y, z, id, param1, param2, kind or ADDED) == 0 then return false end
	E.forget_meta(x, y, z)
	if has ~= 0 and band(has, AFTER_DESTRUCT) ~= 0 then
		local f = callback(old, "after_destruct")
		if f then f(E.push_vector(x, y, z), E.push_node(old, old1, old2)) end
	end
	if band(hooks[id], ON_CONSTRUCT) ~= 0 then
		local f = callback(id, "on_construct")
		if f then f(E.push_vector(x, y, z)) end
	end
	return true
end
E.set_node = set_node

-- Id, param1 and param2 of a node that a mod gave.
local function byte(v)
	v = tonumber(v) or 0
	return band(v < 0 and ceil(v) or floor(v), 255)
end
local function read_node(node)
	local id, param1, param2 = E.read_node(node)
	return band(tonumber(id) or 0, 65535), byte(param1), byte(param2)
end
E.node_of = read_node

function core.set_node(pos, node)
	if not world then return end
	local x, y, z = node_pos(pos)
	return set_node(x, y, z, read_node(node))
end
core.add_node = core.set_node

function core.bulk_set_node(list, node)
	if not world or type(list) ~= "table" then return end
	if #list == 0 then return true end
	local id, param1, param2 = read_node(node)
	local ok = true
	for i = 1, #list do
		local x, y, z = node_pos(list[i])
		if not set_node(x, y, z, id, param1, param2) then ok = false end
	end
	return ok
end

function core.remove_node(pos)
	if not world then return end
	local x, y, z = node_pos(pos)
	-- Air has no constructor, whatever a mod may say.
	local has = hooks[AIR]
	hooks[AIR] = band(has, 3)
	local ok, result = pcall(set_node, x, y, z, AIR, 0, 0, REMOVED)
	hooks[AIR] = has
	if not ok then error(result, 0) end
	return result
end

local function swap_node(x, y, z, id, param1, param2) return E.bl_set_node(world, x, y, z, id, param1, param2, SWAPPED) ~= 0 end
E.swap_node = swap_node
function core.swap_node(pos, node)
	if not world then return end
	local x, y, z = node_pos(pos)
	return swap_node(x, y, z, read_node(node))
end
function core.bulk_swap_node(list, node)
	if not world then return end
	if type(list) ~= "table" then error("bad argument #1 to 'bulk_swap_node' (table expected)", 2) end
	local id, param1, param2 = read_node(node)
	local ok = true
	for i = 1, #list do
		local x, y, z = node_pos(list[i])
		if not swap_node(x, y, z, id, param1, param2) then ok = false end
	end
	return ok
end

-- Acting like a player -----------------------------------------------------------------------------------------------

function core.place_node(pos, node, placer)
	if not world then return end
	local x, y, z = node_pos(pos)
	local id = read_node(node)
	if node_at(x, y, z) == IGNORE then return false end
	local f = callback(id, "on_place")
	if not f then return false end
	local pointed = { type = "node", under = E.push_vector(x, whole(y - 1), z), above = E.push_vector(x, y, z) }
	f(E.globals_item_stack(core.get_name_from_content_id(id)), placer, pointed)
	return true
end
function core.dig_node(pos, digger)
	if not world then return end
	local x, y, z = node_pos(pos)
	local id, param1, param2 = node_at(x, y, z)
	if id == IGNORE then return false end
	local f = callback(id, "on_dig")
	if not f then return false end
	local result = f(E.push_vector(x, y, z), E.push_node(id, param1, param2), digger or E.no_object())
	return result == nil or result ~= false
end
function core.punch_node(pos, puncher)
	if not world then return end
	local x, y, z = node_pos(pos)
	local id, param1, param2 = node_at(x, y, z)
	if id == IGNORE then return false end
	local f = callback(id, "on_punch")
	if not f then return false end
	f(E.push_vector(x, y, z), E.push_node(id, param1, param2), puncher or E.no_object(), { type = "nothing" })
	return true
end

-- Levels -------------------------------------------------------------------------------------------------------------

function core.get_node_max_level(pos)
	if not world then return end
	local id = node_at(node_pos(pos))
	if band(level_kind[id], 2) ~= 0 then return 7 end
	return (leveled[id] ~= 0 or band(level_kind[id], 4) ~= 0) and leveled_max[id] or 0
end
local function level_of(id, param2)
	local kind = level_kind[id]
	if band(kind, 1) ~= 0 then return 8 end
	if band(kind, 2) ~= 0 then return band(param2, 7) end
	if band(kind, 4) ~= 0 and band(param2, 127) ~= 0 then return band(param2, 127) end
	return math.min(leveled[id], leveled_max[id])
end
function core.get_node_level(pos)
	if not world then return end
	local id, _, param2 = node_at(node_pos(pos))
	return level_of(id, param2)
end
-- Changes the level of a node and returns what did not fit, with 8 bits.
local function set_level(x, y, z, level)
	local id, param1, param2 = node_at(x, y, z)
	level = arshift(lshift(level, 16), 16)
	local kind, rest = level_kind[id], 0
	if band(kind, 3) ~= 0 then
		if level <= 0 then
			id = AIR
		elseif level >= 8 then
			rest, id, param2 = level - 8, source_of[id], 0
		else
			id, param2 = flowing_of[id], band(level, 7) + band(param2, 0xf8)
		end
	elseif band(kind, 4) ~= 0 then
		if level < 0 then
			rest, level = level, 0
		elseif level > leveled_max[id] then
			rest, level = level - leveled_max[id], leveled_max[id]
		end
		param2 = band(level, 127) + band(param2, 128)
	end
	if in_box then
		local i = box_index(x, y, z)
		if i then box.ids[i], box.light[i], box.param2[i] = id, param1, param2 end
	else
		swap_node(x, y, z, id, param1, param2)
	end
	return arshift(lshift(rest, 24), 24)
end
local function truncated(v) return v < 0 and ceil(v) or floor(v) end
function core.set_node_level(pos, level)
	if not world then return end
	local x, y, z = node_pos(pos)
	return set_level(x, y, z, tonumber(level) and band(truncated(tonumber(level)), 255) or 1)
end
function core.add_node_level(pos, level)
	if not world then return end
	local x, y, z = node_pos(pos)
	local id, _, param2 = node_at(x, y, z)
	return set_level(x, y, z, level_of(id, param2) + (tonumber(level) and truncated(tonumber(level)) or 1))
end

-- Time and light -----------------------------------------------------------------------------------------------------

local f32 = E.f32
-- `time` counts from 0 to 23999, `fraction` is the same from 0 to 1 but moves on smoothly.
local clock = { time = 0, fraction = 0, skew = 0, days = 0, game = 0, game_part = 0 }
E.clock = clock

local RATIOS = { { 4375, 175 }, { 4625, 175 }, { 4875, 250 }, { 5125, 350 }, { 5375, 500 }, { 5625, 675 }, { 5875, 875 }, { 6125, 1000 }, { 6375, 1000 } }
-- How strong daylight is, from 175 at night to 1000.
local function day_ratio(time)
	local t = f32(time)
	if t < 0 then t = f32(t + floor(-t / 24000) * 24000) end
	if t >= 24000 then t = f32(t - floor(t / 24000) * 24000) end
	if t > 12000 then t = f32(24000 - t) end
	if t <= 4625 then return 175 end
	if t >= 6125 then return 1000 end
	for i = 2, #RATIOS do
		local a, b = RATIOS[i - 1], RATIOS[i]
		if b[1] > t then
			local f = f32(f32(t - a[1]) / f32(b[1] - a[1]))
			return floor(f32(f32(f * b[2]) + f32(f32(1 - f) * a[2])))
		end
	end
	return 1000
end
function core.time_to_day_night_ratio(time) return f32(day_ratio((tonumber(time) or 0) * 24000) / f32(1000)) end

local function time_or_now(time)
	time = tonumber(time)
	return time and truncated(24000 * time) % 24000 or clock.time
end
function core.get_node_light(pos, time)
	if not world then return end
	local x, y, z = node_pos(pos)
	local id, light, _, known = node_at(x, y, z)
	if not known then return nil end
	local o, ratio = optics[id], day_ratio(time_or_now(time))
	local day, night = 0, 0
	if o >= 32 then day, night = band(light, 15), rshift(light, 4) end
	local glow = band(o, 15)
	if day < glow then day = glow end
	if night < glow then night = glow end
	return math.min(floor((ratio * day + (1000 - ratio) * night) / 1000), 15)
end
function core.get_natural_light(pos, time)
	if not world then return end
	local x, y, z = node_pos(pos)
	local _, light, _, known = node_at(x, y, z)
	if not known then return end
	local day = band(light, 15)
	if day == 0 then return 0 end
	local ratio = day_ratio(time_or_now(time))
	if day == rshift(light, 4) then day = E.bl_sunlight(world, x, y, z) end
	return floor(ratio * day / 1000)
end

function E.set_time(time)
	if clock.time > time then clock.days = clock.days + 1 end
	clock.time, clock.fraction = time, f32(time / 24000)
	-- Clients hear of it at once.
	E.time_due = 0
end
function core.set_timeofday(fraction)
	if not world then return end
	fraction = f32(E.number(fraction, 1))
	if not (fraction >= 0 and fraction <= 1) then error("bad argument #1 to 'set_timeofday' (value must be between 0 and 1)", 2) end
	E.set_time(floor(f32(fraction * 24000)))
end
function core.get_timeofday() if world then return clock.fraction end end
function core.get_day_count() if world then return clock.days end end
function core.get_gametime() if world then return clock.game end end

function E.step_clock(dtime)
	dtime = f32(dtime)
	local time_speed = f32(tonumber(core.settings:get("time_speed")) or 72)
	local speed = f32(time_speed * 24000 / (24 * 3600))
	clock.skew = f32(clock.skew + dtime)
	local units, wrapped = floor(f32(clock.skew * speed)), false
	if units > 0 then
		if clock.time + units >= 24000 then wrapped, clock.days = true, clock.days + 1 end
		clock.time = (clock.time + units) % 24000
		if wrapped then clock.fraction = f32(clock.time / 24000) end
	end
	if speed > 0 then clock.skew = f32(clock.skew - f32(units / speed)) end
	if not wrapped then
		local f = f32(clock.fraction + f32(f32(f32(time_speed / 24) / 3600) * dtime))
		if f > 1 then f = f32(f - 1) end
		if f < 0 then f = f32(f + 1) end
		clock.fraction = f
	end
	clock.game_part = f32(clock.game_part + dtime)
	local seconds = floor(clock.game_part)
	clock.game, clock.game_part = clock.game + seconds, f32(clock.game_part - seconds)
end

-- Searching ----------------------------------------------------------------------------------------------------------

-- Ids of the nodes that a name, `group:name` or a list of those stands for, as numbers from 0 on for the engine.
local groups
local function ids_of(what, list, seen)
	if type(what) ~= "string" then return end
	local function add(id)
		list[#list + 1] = id
	end
	if what:sub(1, 6) ~= "group:" then
		local id = E.node_ids[E.aliases[what] or what]
		if id then add(id) end
		return
	end
	local group = what:sub(7)
	if not groups[group] then
		local members = {}
		for name, id in pairs(E.node_ids) do
			local item = E.item_defs[E.item_ids[name] or -1]
			local value = item and type(item.def.groups) == "table" and tonumber(item.def.groups[group])
			if value and value ~= 0 then members[#members + 1] = id end
		end
		table.sort(members)
		groups[group] = members
	end
	for _, id in ipairs(groups[group]) do add(id) end
end
-- The list, and the same for the engine.
local function filter_of(names)
	local list = {}
	if type(names) == "table" then
		for _, name in ipairs(names) do
			if type(name) ~= "string" then error("bad argument (string expected, got " .. type(name) .. ")", 3) end
			ids_of(name, list)
		end
	elseif type(names) == "string" or type(names) == "number" then
		ids_of(tostring(names), list)
	end
	local array = ffi.new("uint16_t[?]", #list + 1)
	for i, id in ipairs(list) do array[i - 1] = id end
	return list, array
end
E.filter_of = filter_of

-- Offsets at distance `d`, in the order Luanti looks at them.
local shells = { [0] = { 0, 0, 0 }, { 0, 1, 0, 0, 0, 1, -1, 0, 0, 1, 0, 0, 0, 0, -1, 0, -1, 0, -1, 0, 1, 1, 0, 1, -1, 0, -1, 1, 0, -1, -1, -1, 0, 1, -1, 0,
	0, -1, 1, 0, -1, -1, -1, 1, 0, 1, 1, 0, 0, 1, 1, 0, 1, -1, -1, 1, 1, 1, 1, 1, -1, 1, -1, 1, 1, -1, -1, -1, 1, 1, -1, 1, -1, -1, -1, 1, -1, -1 } }
local function shell(d)
	if shells[d] then return shells[d] end
	local out, n = {}, 0
	local function add(x, y, z)
		out[n + 1], out[n + 2], out[n + 3] = x, y, z
		n = n + 3
	end
	for y = 0, d - 1 do
		for z = -d, d do
			add(d, y, z)
			add(-d, y, z)
			if y ~= 0 then
				add(d, -y, z)
				add(-d, -y, z)
			end
		end
		for x = -d + 1, d - 1 do
			add(x, y, d)
			add(x, y, -d)
			if y ~= 0 then
				add(x, -y, d)
				add(x, -y, -d)
			end
		end
	end
	for x = -d, d do for z = -d, d do
		add(x, -d, z)
		add(x, d, z)
	end end
	-- Large ones are rare and take much memory.
	if d <= 16 then shells[d] = out end
	return out
end

local wanted = ffi.new("uint8_t[65536]")
function core.find_node_near(pos, radius, names, search_center)
	if not world then return end
	local x, y, z = node_pos(pos)
	radius = truncated(E.number(radius, 2))
	local list, array = filter_of(names)
	if #list == 0 then return nil end
	local found
	for _, id in ipairs(list) do wanted[id] = 1 end
	for d = search_center == true and 0 or 1, radius do
		-- Beyond the nearest nodes, ask the engine first whether there is anything at all.
		if (d == 2 or d == 5 or d == 12) and not in_box and x - radius > -32768 and x + radius < 32767 and y - radius > -32768 and y + radius < 32767
			and z - radius > -32768 and z + radius < 32767
			and E.bl_any_node(world, x - radius, y - radius, z - radius, x + radius, y + radius, z + radius, array, #list) == 0 then
			break
		end
		local s = shell(d)
		for i = 1, #s, 3 do
			local px, py, pz = whole(x + s[i]), whole(y + s[i + 1]), whole(z + s[i + 2])
			if wanted[(node_at(px, py, pz))] ~= 0 then
				found = E.push_vector(px, py, pz)
				break
			end
		end
		if found then break end
	end
	for _, id in ipairs(list) do wanted[id] = 0 end
	return found
end

local LIMIT, MAX_VOLUME = 31007, 150000000
local function clamp(v) return math.max(-LIMIT, math.min(LIMIT, v)) end
local function area_of(a, b, level)
	local x1, y1, z1 = node_pos(a)
	local x2, y2, z2 = node_pos(b)
	x1, y1, z1, x2, y2, z2 = sorted(x1, y1, z1, x2, y2, z2)
	if (x2 - x1 + 1) * (y2 - y1 + 1) * (z2 - z1 + 1) > MAX_VOLUME then
		error("Area volume exceeds allowed value of " .. MAX_VOLUME, 3)
	end
	return clamp(x1), clamp(y1), clamp(z1), clamp(x2), clamp(y2), clamp(z2)
end
E.area_of = area_of

ffi.cdef("typedef struct { int16_t x, y, z; uint16_t which; } bl_hit;")
local found_mail, found_list = ffi.typeof("const bl_hit *"), ffi.typeof("bl_hit[?]")
local which_of = ffi.new("uint16_t[65536]")
-- Finds nodes in the box: how many, and where.
local function search_box(x1, y1, z1, x2, y2, z2, list)
	x1, y1, z1 = math.max(x1, box.x1), math.max(y1, box.y1), math.max(z1, box.z1)
	x2, y2, z2 = math.min(x2, box.x1 + box.nx - 1), math.min(y2, box.y1 + box.ny - 1), math.min(z2, box.z1 + box.nz - 1)
	for i = #list, 1, -1 do which_of[list[i]] = i end
	local n, size, hits = 0, 256, found_list(256)
	for z = z1, z2 do for y = y1, y2 do
		local row = ((z - box.z1) * box.ny + y - box.y1) * box.nx - box.x1
		for x = x1, x2 do
			local which = which_of[box.ids[row + x]]
			if which ~= 0 then
				if n == size then
					local more = found_list(size * 4)
					ffi.copy(more, hits, size * 8)
					size, hits = size * 4, more
				end
				hits[n].x, hits[n].y, hits[n].z, hits[n].which = x, y, z, which - 1
				n = n + 1
			end
		end
	end end
	for _, id in ipairs(list) do which_of[id] = 0 end
	return n, hits
end
function core.find_nodes_in_area(pos1, pos2, names, grouped)
	if not world then return end
	local x1, y1, z1, x2, y2, z2 = area_of(pos1, pos2)
	local list, array = filter_of(names)
	local n, hits = 0, nil
	if #list > 0 and in_box then
		n, hits = search_box(x1, y1, z1, x2, y2, z2, list)
	elseif #list > 0 then
		n = tonumber(E.bl_find_nodes(world, x1, y1, z1, x2, y2, z2, array, #list)) / 8
		hits = ffi.cast(found_mail, E.mail.p)
	end
	-- Making positions runs builtin's code, which cannot reach the mailbox.
	local push = E.push_vector
	if grouped == true then
		local out, by_kind = {}, {}
		for i = 0, n - 1 do
			local which = hits[i].which + 1
			local t = by_kind[which]
			if not t then
				t = {}
				by_kind[which] = t
			end
			t[#t + 1] = push(hits[i].x, hits[i].y, hits[i].z)
		end
		for which = #list, 1, -1 do
			if by_kind[which] then out[core.get_name_from_content_id(list[which])] = by_kind[which] end
		end
		return out
	end
	local out, counts, by_name = {}, {}, {}
	for i = 1, #list do counts[i] = 0 end
	for i = 0, n - 1 do
		local which = hits[i].which + 1
		out[i + 1] = push(hits[i].x, hits[i].y, hits[i].z)
		counts[which] = counts[which] + 1
	end
	for i = 1, #list do by_name[core.get_name_from_content_id(list[i])] = counts[i] end
	return out, by_name
end

function core.find_nodes_in_area_under_air(pos1, pos2, names)
	if not world then return end
	local x1, y1, z1, x2, y2, z2 = area_of(pos1, pos2)
	local list = filter_of(names)
	local out, n, push = {}, 0, E.push_vector
	for _, id in ipairs(list) do wanted[id] = 1 end
	for x = x1, x2 do for z = z1, z2 do
		local id = node_at(x, y1, z)
		for y = y1, y2 do
			local above = node_at(x, y + 1, z)
			if above == AIR and id ~= AIR and wanted[id] ~= 0 then
				n = n + 1
				out[n] = push(x, y, z)
			end
			id = above
		end
	end end
	for _, id in ipairs(list) do wanted[id] = 0 end
	return out
end

function core.line_of_sight(pos1, pos2)
	if not world then return end
	local x, y, z = exact_pos(pos1)
	local tx, ty, tz = exact_pos(pos2)
	-- Luanti works in tenths of a node here, in single precision.
	x, y, z = f32(f32(x * 10) / 10), f32(f32(y * 10) / 10), f32(f32(z * 10) / 10)
	local blocked
	E.walk_line(x, y, z, f32(f32(f32(tx * 10) - f32(x * 10)) / 10), f32(f32(f32(ty * 10) - f32(y * 10)) / 10), f32(f32(f32(tz * 10) - f32(z * 10)) / 10), function(nx, ny, nz)
		if node_at(nx, ny, nz) ~= AIR then
			blocked = E.push_vector(nx, ny, nz)
			return true
		end
	end)
	if blocked then return false, blocked end
	return true
end

-- Calls `visit` with every node that a line passes, in order, until it returns true.
function E.walk_line(x, y, z, dx, dy, dz, visit)
	local px, py, pz = whole(x), whole(y), whole(z)
	local steps = math.abs(whole(f32(x + dx)) - px) + math.abs(whole(f32(y + dy)) - py) + math.abs(whole(f32(z + dz)) - pz)
	local function axis(from, node, d)
		if d > 0 then return f32(f32(f32(node + 0.5) - from) / d), f32(1 / d), 1 end
		if d < 0 then return f32(f32(f32(node - 0.5) - from) / d), f32(-1 / d), -1 end
		return 10000, 10000, 1
	end
	local nx, ix, sx = axis(x, px, dx)
	local ny, iy, sy = axis(y, py, dy)
	local nz, iz, sz = axis(z, pz, dz)
	for _ = 0, steps do
		if visit(px, py, pz) then return end
		if nx < ny and nx < nz then
			nx, px = f32(nx + ix), px + sx
		elseif ny < nz then
			ny, py = f32(ny + iy), py + sy
		else
			nz, pz = f32(nz + iz), pz + sz
		end
	end
end

-- Blocks -------------------------------------------------------------------------------------------------------------

local function block(v) return arshift(v, 4) end
function core.load_area(pos1, pos2)
	if not world then return end
	local x1, y1, z1 = strict_pos(pos1)
	local x2, y2, z2 = x1, y1, z1
	if type(pos2) == "table" then
		x2, y2, z2 = strict_pos(pos2)
		x1, y1, z1, x2, y2, z2 = sorted(x1, y1, z1, x2, y2, z2)
	end
	E.bl_fetch(world, block(x1), block(y1), block(z1), block(x2), block(y2), block(z2))
end
-- Makes a block ready that was saved before.
local load_area = core.load_area
function E.emerge_block(x, y, z) load_area(E.push_vector(x, y, z)) end

function core.fix_light(pos1, pos2)
	if not world then return end
	local x1, y1, z1 = node_pos(pos1)
	local x2, y2, z2 = node_pos(pos2)
	return E.bl_repair_light(world, block(x1), block(y1), block(z1), block(x2), block(y2), block(z2)) == 1
end

local requests, next_ticket = {}, 1
function core.emerge_area(pos1, pos2, f, param)
	if not world then return end
	local x1, y1, z1 = node_pos(pos1)
	local x2, y2, z2 = node_pos(pos2)
	x1, y1, z1, x2, y2, z2 = sorted(block(x1), block(y1), block(z1), block(x2), block(y2), block(z2))
	local ticket = 0
	if type(f) == "function" then
		ticket, next_ticket = next_ticket, next_ticket + 1
		requests[ticket] = { f = f, param = param, mod = core.get_last_run_mod(), left = (x2 - x1 + 1) * (y2 - y1 + 1) * (z2 - z1 + 1) }
	end
	for z = z1, z2 do for y = y1, y2 do for x = x1, x2 do E.bl_emerge(world, x, y, z, ticket) end end end
end
function E.emerged(ticket, how, x, y, z)
	local request = requests[ticket]
	if not request then return end
	request.left = request.left - 1
	if request.left == 0 then requests[ticket] = nil end
	core.set_last_run_mod(request.mod)
	request.f(E.push_vector(x, y, z), how, request.left, request.param)
end

function core.delete_area(pos1, pos2)
	if not world then return end
	local x1, y1, z1 = node_pos(pos1)
	local x2, y2, z2 = node_pos(pos2)
	x1, y1, z1, x2, y2, z2 = sorted(block(x1), block(y1), block(z1), block(x2), block(y2), block(z2))
	local ok = true
	for z = z1, z2 do for y = y1, y2 do for x = x1, x2 do
		if E.bl_delete_block(world, x, y, z) == 0 then ok = false end
		E.forget_block(x, y, z)
	end end end
	E.bl_count_blocks(world)
	return ok
end

local triples = ffi.typeof("const struct { int16_t x, y, z; } *")
local function blocks(which)
	if not world then return end
	local out = {}
	local n = tonumber(E.bl_blocks(world, which)) / 6
	local list = ffi.cast(triples, E.mail.p)
	for i = 0, n - 1 do out[i + 1] = E.push_vector(list[i].x, list[i].y, list[i].z) end
	return out
end
-- Blocks that nobody has needed for a while leave memory once they are saved.
local patience
function E.unload_blocks(dtime)
	patience = patience or math.max(tonumber(core.settings:get("server_unload_unused_data_timeout")) or 29, 0)
	E.flush_metadata()
	local n = tonumber(E.bl_unload(world, dtime, patience))
	if n == 0 then return end
	local list = ffi.cast(triples, E.mail.p)
	for i = 0, n - 1 do E.forget_block(list[i].x, list[i].y, list[i].z) end
end
function core.get_loaded_blocks() return blocks(0) end
function core.get_loadable_blocks() return blocks(1) end

function core.transforming_liquid_add(pos)
	if not world then return end
	E.bl_flow(world, node_pos(pos))
	return pos
end

-- What the world remembers besides its blocks. Values this server does not use are kept.
local state, state_order = {}, {}
E.env_state = state
local function load_state()
	E.set_time(tonumber(core.settings:get("world_start_time")) or 6125)
	clock.days = 0
	local file = E.raw.open(E.world .. "/env_meta.txt", "rb")
	if not file then return end
	local text, ended = file:read("*a"), false
	file:close()
	for line in text:gmatch("[^\n]+") do
		if line == "EnvArgsEnd" then
			ended = true
			break
		end
		local name, value = line:match("^%s*([^=%s]+)%s*=%s*(.-)%s*$")
		if name then
			state[name] = value
			state_order[#state_order + 1] = name
		end
	end
	if not ended then error("env_meta.txt of the world is damaged: EnvArgsEnd not found!", 0) end
	clock.game = tonumber(state.game_time) or error("env_meta.txt of the world has no game_time", 0)
	E.set_time((tonumber(state.time_of_day) or 5250) % 24000)
	clock.days = tonumber(state.day_count) or 0
end

-- Writes a file so that it is either the old or the new one, never half of it.
function E.write_whole(path, text)
	local file, problem = E.raw.open(path .. ".new", "wb")
	if not file then return nil, problem end
	local ok
	ok, problem = file:write(text)
	if ok then ok, problem = file:close() else file:close() end
	if ok then ok, problem = E.raw.os.rename(path .. ".new", path) end
	return ok, problem
end

-- Hands everything Lua knows to the engine and has it saved.
function E.save_world(all)
	E.flush_metadata()
	E.save_storage()
	E.save_players()
	local function put(name, value)
		if state[name] == nil then state_order[#state_order + 1] = name end
		state[name] = value
	end
	put("game_time", ("%d"):format(clock.game))
	put("time_of_day", ("%d"):format(clock.time))
	put("day_count", ("%d"):format(clock.days))
	put("last_clear_objects_time", state.last_clear_objects_time or "0")
	put("lbm_introduction_times_version", state.lbm_introduction_times_version or "1")
	put("lbm_introduction_times", state.lbm_introduction_times or "")
	local lines = {}
	for _, name in ipairs(state_order) do lines[#lines + 1] = name .. " = " .. state[name] .. "\n" end
	lines[#lines + 1] = "EnvArgsEnd\n"
	local ok, problem = E.write_whole(E.world .. "/env_meta.txt", table.concat(lines))
	if not ok then error("Couldn't save env meta: " .. tostring(problem), 0) end
	return E.bl_save(world, all and 1 or 0) == 1
end

-- For Lua states on other threads. Those that work for the map generator have the definitions of the world, but no map.
function E.enter_world(handle)
	groups = {}
	read_definitions()
	if handle == 0 then return end
	E.world_handle, E.seed_number = handle, E.bl_world_seed(handle)
end

function E.open_world()
	-- Nodes can be added until now.
	groups = {}
	read_definitions()
	world = E.bl_world_open(engine, #E.scripts.emerge > 0 and 1 or 0)
	if world == 0 then
		world = nil
		error(E.answer(0) or "the world cannot be opened", 0)
	end
	E.world_handle = world
	-- The generator uses the low 32 bits.
	E.seed_number = E.bl_world_seed(world)
	E.apply_gen_notify()
	load_state()
	E.open_objects(world)
	E.open_environment(world)
	E.open_nature(world)
	E.open_viewers(world)
end
