-- What happens to nodes by themselves: liquids flow, and mods change some kinds of nodes now and then (active block
-- modifiers) or when their block wakes up (loading block modifiers). The searching is done in flow.blood and
-- modifiers.blood.
local E, core = ...
local ffi, f32, tonumber, type = E.ffi, E.f32, tonumber, type
local floor = math.floor
local world
local IGNORE = 127

local function toward_zero(v) return v < 0 and math.ceil(v) or floor(v) end
local function number_in(def, name, default)
	local v = def[name]
	return (type(v) == "number" or type(v) == "string") and tonumber(v) or default
end
local function int_in(def, name, default) return toward_zero(number_in(def, name, default)) end
local function short_in(def, name, default) return E.wrap(int_in(def, name, default), 16, true) end

-- Node numbers -------------------------------------------------------------------------------------------------------

-- The number of a node, also when no mod defines it. With `make` it gets one then.
local function node_id(name, make)
	local id = E.node_ids[E.aliases[name] or name]
	if id then return id end
	id = E.bl_node_id(world, name, #name, make and 1 or 0)
	return id ~= IGNORE and id or nil
end
local known_id = core.get_content_id
function core.get_content_id(name)
	if world and type(name) == "string" and not E.node_ids[E.aliases[name] or name] then
		local id = node_id(name)
		if id then return id end
	end
	return known_id(name)
end

-- The nodes that a field of a modifier names: one text or a list. `missing` is called for names nobody knows.
local function named_nodes(names, missing)
	local out, seen = {}, {}
	if type(names) == "number" then names = tostring(names) end
	if type(names) == "string" then names = { names } end
	for _, name in ipairs(type(names) == "table" and names or {}) do
		if type(name) ~= "string" then error("bad argument (string expected, got " .. type(name) .. ")", 0) end
		local ids = E.filter_of(name)
		if #ids == 0 and name:sub(1, 6) ~= "group:" then ids = { node_id(name) or missing and missing(name) } end
		for _, id in ipairs(ids) do
			if not seen[id] then seen[id], out[#out + 1] = true, id end
		end
	end
	return out
end

-- Liquids ------------------------------------------------------------------------------------------------------------

ffi.cdef("typedef struct { uint8_t kind, range, viscosity, traits; uint16_t flowing, source; } bl_fluid;")
local FLUIDS = { flowing = 1, source = 2 }
local function read_fluids()
	local rules = ffi.new("bl_fluid[65536]")
	for i = 0, 65535 do rules[i].range, rules[i].traits, rules[i].flowing, rules[i].source = 8, 1, IGNORE, IGNORE end
	for name, id in pairs(E.node_ids) do
		local item = E.item_defs[E.item_ids[name] or -1]
		if item then
			local def, r = item.def, rules[id]
			r.kind = FLUIDS[def.liquidtype] or 0
			r.range = E.wrap(int_in(def, "liquid_range", 8), 8)
			r.viscosity = E.wrap(int_in(def, "liquid_viscosity", 0), 8)
			r.traits = (def.liquid_renewable ~= false and 1 or 0) + (core.get_item_group(name, "float") ~= 0 and 2 or 0)
			if r.kind ~= 0 or def.drawtype == "liquid" or def.drawtype == "flowingliquid" then
				r.flowing = E.node_ids[E.aliases[def.liquid_alternative_flowing] or def.liquid_alternative_flowing or ""] or IGNORE
				r.source = E.node_ids[E.aliases[def.liquid_alternative_source] or def.liquid_alternative_source or ""] or IGNORE
			end
		end
	end
	E.bl_fluids(world, ffi.cast("const uint8_t *", rules), ffi.sizeof(rules))
end

local numbers = ffi.typeof("const int32_t *")
-- One round: `begin` 1 for all that waits, 2 for the chunk that was just generated.
local function flow(begin)
	local most = E.wrap(toward_zero(tonumber(core.settings:get("liquid_loop_max")) or 100000), 32)
	local stays = 0
	while E.bl_flow_on(world, begin, most, stays) == 1 do
		-- A liquid wants the place of a node that is not air.
		local n = ffi.cast(numbers, E.mail.p)
		local x, y, z, id, p1, p2, new, new1, new2 = n[0], n[1], n[2], n[3], n[4], n[5], n[6], n[7], n[8]
		local f = E.node_callback(id, "on_flood")
		stays = f and f(E.push_vector(x, y, z), E.push_node(id, p1, p2), E.push_node(new, new1, new2)) and 1 or 0
		begin = 0
	end
	local wanted = #core.registered_on_liquid_transformed > 0
	local data = E.answer(E.bl_flow_result(world, wanted and 1 or 0))
	local n = ffi.cast(numbers, data)
	local falling, at = {}, 1
	for i = 1, n[0] do falling[i], at = E.push_vector(n[at], n[at + 1], n[at + 2]), at + 3 end
	for _, pos in ipairs(falling) do core.check_for_falling(pos) end
	if wanted then
		local places, nodes = {}, {}
		while at < #data / 4 do
			places[#places + 1] = E.push_vector(n[at], n[at + 1], n[at + 2])
			nodes[#nodes + 1] = E.push_node(n[at + 3], n[at + 4], n[at + 5])
			at = at + 6
		end
		core.run_callbacks(core.registered_on_liquid_transformed, 0, places, nodes)
	end
end

local flow_time, flow_every = 0, 1
function E.step_liquids(dtime)
	flow_time = f32(flow_time + dtime)
	if flow_time < flow_every then return end
	flow_time = f32(flow_time - flow_every)
	flow(1)
	E.bl_flow_tell(world)
	local patience = tonumber(core.settings:get("liquid_queue_purge_time")) or 0
	if patience > 0 then E.bl_flow_purge(world, patience, tonumber(core.settings:get("liquid_loop_max")) or 100000) end
end
-- Right after a chunk was generated, before mods hear about it.
function E.flow_chunk() flow(2) end

-- Active block modifiers ---------------------------------------------------------------------------------------------

local modifiers = {}
local round_timer = E.every("abm_interval", 1, 0.1, 30)
local function read_modifiers()
	for number, def in pairs(core.registered_abms) do
		local kinds, near, not_near = named_nodes(def.nodenames), named_nodes(def.neighbors), named_nodes(def.without_neighbors)
		if type(def.action) ~= "function" then error("bad field 'action' of an ABM (function expected, got " .. type(def.action) .. ")", 0) end
		local interval = math.max(f32(0.001), f32(number_in(def, "interval", 10)))
		local function array(list) return ffi.new("uint16_t[?]", #list + 1, list), #list end
		local k, kn = array(kinds)
		local a, an = array(near)
		local b, bn = array(not_near)
		E.bl_modifier(world, E.wrap(int_in(def, "chance", 50), 32), short_in(def, "min_y", -32768), short_in(def, "max_y", 32767), k, kn, a, an, b, bn)
		-- Not all at the same time.
		local spread = toward_zero(math.min(0.51 * interval, 60))
		modifiers[#modifiers + 1] = { number = number, interval = interval, timer = E.bl_dice(world, -spread, spread) }
	end
end

local act_type = ffi.typeof("const struct { int32_t x, y, z, id, light, param2, first; } *")
local counts = ffi.typeof("const uint32_t *")
local function run_modifiers(interval)
	local due, n = ffi.new("uint32_t[?]", #modifiers + 1), 0
	for i, m in ipairs(modifiers) do
		m.timer = f32(m.timer + interval)
		if m.timer >= m.interval then
			m.timer = f32(m.timer - m.interval)
			due[n] = i - 1
			n = n + 1
		end
	end
	if n == 0 then return end
	E.bl_modifiers_begin(world, due, n)
	local began = E.bl_nanoseconds()
	local budget = floor(interval * 1000 * f32(tonumber(core.settings:get("abm_time_budget")) or 0.2)) * 1e6
	local here, around = 0, 0
	while true do
		local which = E.bl_modifiers_next(world, E.clock.game, began + budget)
		if which < 0 then
			if which == -2 then
				local done = ffi.cast(counts, E.mail.p)
				E.log(2, ("active block modifiers took %dms (processed %d of %d active blocks)"):format((E.bl_nanoseconds() - began) / 1e6, done[0], done[1]))
			end
			return
		end
		local a = ffi.cast(act_type, E.mail.p)
		local x, y, z, id, light, param2, first = a.x, a.y, a.z, a.id, a.light, a.param2, a.first
		if first == 1 or E.objects_added then
			E.bl_count_objects(world, bit.arshift(x, 4), bit.arshift(y, 4), bit.arshift(z, 4))
			local c = ffi.cast(counts, E.mail.p)
			here, around = c[0], c[1]
			E.objects_added = false
		end
		local def = core.registered_abms[modifiers[which + 1].number]
		core.set_last_run_mod(def.mod_origin or "??")
		def.action(E.push_vector(x, y, z), E.push_node(id, light, param2), here, around)
	end
end
function E.step_modifiers(dtime)
	local interval = round_timer.wanted()
	round_timer.left = f32(round_timer.left + dtime)
	if round_timer.left < interval then return end
	round_timer.left = f32(round_timer.left - interval)
	run_modifiers(interval)
end

-- Loading block modifiers --------------------------------------------------------------------------------------------

-- Those that came to this world at the same time, oldest first. Blocks that were last awake before that need them.
local eras = {}
local ALWAYS = 4294967295
local function era_of(time)
	for i, era in ipairs(eras) do
		if era.time == time then return era end
		if era.time > time then
			table.insert(eras, i, { time = time, list = {}, of = {} })
			return eras[i]
		end
	end
	eras[#eras + 1] = { time = time, list = {}, of = {} }
	return eras[#eras]
end

local function read_waking()
	local now, times = E.clock.game, {}
	local text = E.env_state.lbm_introduction_times
	local version = tonumber(E.env_state.lbm_introduction_times_version)
	if version and version ~= 1 then
		E.log(2, "ServerEnvironment::loadMeta(): Unsupported introduction time version " .. version)
		text = nil
	end
	for entry in (text or ""):gmatch("([^;]*);") do
		local name, time = entry:match("^([^~]*)~([^~]*)$")
		if not name then error(('Introduction times entry "%s" requires exactly one \'~\'!'):format(entry), 0) end
		if name == "" then error("LBM name is empty", 0) end
		times[name:gsub("^:", "")] = tonumber(time) or 0
	end
	-- A later one replaces an earlier one of the same name.
	local named, order = {}, {}
	for number, def in ipairs(core.registered_lbms) do
		local name = (type(def.name) == "string" and def.name or ""):gsub("^:", "")
		if name == "" or name:find("[^a-z0-9_:]") then
			error('Error adding LBM "' .. name .. '": Does not follow naming conventions: Only characters [a-z0-9_:] are allowed.', 0)
		end
		if not named[name] then order[#order + 1] = name end
		named[name] = { number = number, def = def, always = def.run_at_every_load and true or false }
	end
	for _, name in ipairs(order) do
		local m = named[name]
		local time = times[name]
		if time and time > now then
			E.log(2, "LBMManager: LBM " .. name .. " was introduced in the future. Pretending it's new.")
			time = nil
		end
		local era = era_of(m.always and ALWAYS or time or now)
		m.name = name
		era.list[#era.list + 1] = m
		for _, id in ipairs(named_nodes(m.def.nodenames, function(node)
			local id = node_id(node, true)
			if not id then E.log(2, ('Could not internalize node name "%s" while loading LBM "%s".'):format(node, name)) end
			return id
		end)) do
			era.of[id] = era.of[id] or {}
			table.insert(era.of[id], m)
			E.bl_note_waking(world, id, era.time)
		end
	end
	local out = {}
	for _, era in ipairs(eras) do
		for _, m in ipairs(era.list) do if not m.always then out[#out + 1] = ("%s~%d;"):format(m.name, era.time) end end
	end
	E.env_state.lbm_introduction_times_version, E.env_state.lbm_introduction_times = "1", table.concat(out)
end

-- Runs what waits for the kinds of nodes `kinds` in a block that was last awake at `stamp`.
function E.run_waking(bx, by, bz, stamp, away, kinds)
	local x0, y0, z0 = bx * 16, by * 16, bz * 16
	local places = {}
	for _, id in ipairs(kinds) do
		local n = tonumber(E.bl_places_of(world, bx, by, bz, id)) / 2
		local from, list = ffi.cast("const uint16_t *", E.mail.p), {}
		for i = 0, n - 1 do list[i + 1] = from[i] end
		places[id] = list
	end
	local first = true
	for _, id in ipairs(kinds) do
		local todo, seen = {}, {}
		for _, era in ipairs(eras) do
			for _, m in ipairs(era.time >= stamp and era.of[id] or {}) do
				if not seen[m] then seen[m], todo[#todo + 1] = true, m end
			end
		end
		local list = places[id]
		for _, m in ipairs(todo) do
			local at, left = {}, {}
			for _, i in ipairs(list) do
				local x, y, z = x0 + i % 16, y0 + floor(i / 16) % 16, z0 + floor(i / 256)
				-- The one before may have changed the node, or removed the whole block.
				if first or E.node_at(x, y, z) == id then left[#left + 1], at[#at + 1] = i, E.push_vector(x, y, z) end
			end
			first, list = false, left
			if #at == 0 then break end
			core.run_lbm(m.number, at, away)
			if E.find_slot(bx, by, bz) < 0 then return end
		end
	end
end

function E.open_nature(handle)
	world = handle
	flow_every = f32(tonumber(core.settings:get("liquid_update")) or 1)
	read_fluids()
	read_modifiers()
	read_waking()
end
