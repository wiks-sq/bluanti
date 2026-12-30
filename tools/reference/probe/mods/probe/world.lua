-- The part of the probe that needs a map: nodes, light, searches, metadata, timers, VoxelManip, noise and random numbers.
local try, random, pick = ...

local log = {}
local function noted(name) return function(...)
	local parts = { name }
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		parts[#parts + 1] = type(v) == "table" and (v.name and v.name .. "/" .. v.param1 .. "/" .. v.param2 or v.x and core.pos_to_string(v) or v.type) or tostring(v)
	end
	log[#log + 1] = table.concat(parts, " ")
end end
local function take_log()
	local all = table.concat(log, "; ")
	log = {}
	return all
end

-- Drops nothing, because dropped items are entities, which bluanti does not have yet.
core.register_node("probe:solid", { drop = "", groups = { hard = 1, both = 2 } })
core.register_node("probe:glass", { paramtype = "light", sunlight_propagates = true, groups = { clear = 1, both = 1 } })
core.register_node("probe:leaves", { paramtype = "light", groups = { clear = 1 } })
core.register_node("probe:lamp", { paramtype = "light", light_source = 14 })
core.register_node("probe:torch", { paramtype = "light", light_source = 9, sunlight_propagates = true })
core.register_node("probe:ember", { light_source = 5 })
core.register_node("probe:water", { paramtype = "light", drawtype = "liquid", liquidtype = "source", liquid_alternative_flowing = "probe:flowing", liquid_alternative_source = "probe:water" })
core.register_node("probe:flowing", { paramtype = "light", drawtype = "flowingliquid", liquidtype = "flowing", paramtype2 = "flowingliquid",
	liquid_alternative_flowing = "probe:flowing", liquid_alternative_source = "probe:water" })
core.register_node("probe:snow", { paramtype2 = "leveled", leveled = 5, leveled_max = 64, drawtype = "nodebox", node_box = { type = "leveled", fixed = { 0, 0, 0, 1, 1, 1 } } })
core.register_node("probe:hooked", { on_construct = noted("construct"), on_destruct = noted("destruct"), after_destruct = noted("after"),
	on_punch = noted("punch"), on_dig = function(...) noted("dig")(...) return false end, on_place = noted("place") })
core.register_node("probe:quiet", { drop = "", on_dig = noted("dig") })
core.register_alias("probe:old_glass", "probe:glass")

local NAMES = { "air", "air", "air", "probe:solid", "probe:solid", "probe:glass", "probe:leaves", "probe:lamp", "probe:torch", "probe:ember", "probe:water",
	"probe:snow", "probe:old_glass", "probe:hooked" }

local made = {}
core.register_on_generated(function(lo, hi, seed)
	local vm, a, b = core.get_mapgen_object("voxelmanip")
	made[core.pos_to_string(lo)] = { hi, seed, a, b, core.sha1(table.concat(vm:get_data(), ",")), core.sha1(table.concat(vm:get_light_data(), ",")),
		core.get_mapgen_object("heightmap") == nil, core.get_mapgen_object("gennotify"), core.get_mapgen_object("nope") }
end)

local function v(x, y, z) return { x = x, y = y, z = z } end
-- One number each for the nodes, light and rotations of a region.
local function digest(lo, hi)
	local vm = core.get_voxel_manip(lo, hi)
	return core.sha1(table.concat(vm:get_data(), ",")):sub(1, 12), core.sha1(table.concat(vm:get_light_data(), ",")):sub(1, 12),
		core.sha1(table.concat(vm:get_param2_data(), ",")):sub(1, 12)
end

-- One number for a list of positions, with their order.
local function places(list)
	local parts = {}
	for i, p in ipairs(list) do parts[i] = p.x .. "," .. p.y .. "," .. p.z end
	return core.sha1(table.concat(parts, ";"))
end

local ODD = { v(0.5, -0.5, 1.49999), v(-1.5, 2.5, -2.5), v(1e9, 0, 0), v(70000, -70000, 32768), v("3", "4", "5"), v(3, 4), {}, 5, "here", v(0 / 0, 0, 0), v(1 / 0, 0, 0) }

local function positions()
	for i, p in ipairs(ODD) do
		try("get_node " .. i, function() return core.get_node(p), core.get_node_or_nil(p) end)
		try("get_node_light " .. i, core.get_node_light, p, 0.5)
		try("set_node " .. i, function() return core.set_node(p, { name = "probe:glass", param2 = 3 }), core.get_node(p) end)
		try("find near " .. i, core.find_node_near, p, 2, "probe:glass")
		try("find in area " .. i, core.find_nodes_in_area, p, p, "air")
		try("load_area " .. i, core.load_area, p, p)
		try("vm " .. i, function()
			local vm = core.get_voxel_manip()
			return vm:read_from_map(p, p)
		end)
		try("get_node_at " .. i, function() return core.get_voxel_manip(v(0, 0, 0), v(1, 1, 1)):get_node_at(p) end)
		try("line " .. i, core.line_of_sight, p, v(1, 2, 3))
		try("meta " .. i, function() return core.get_meta(p):get_string("x") end)
		try("timer " .. i, function() return core.get_node_timer(p):is_started() end)
		core.set_node(v(0, 0, 0), { name = "air" })
	end
	try("raw", function() return core.get_node_raw(0, 0, 0) end)
	try("raw far", function() return core.get_node_raw(20000, 0, 0) end)
	try("raw nil", function() return core.get_node_raw(0, 0, nil) end)
	for i, node in ipairs({ { name = "probe:nope" }, { name = 5 }, {}, 5, { name = "probe:glass", param1 = 300, param2 = -1 }, { name = "probe:solid", param1 = 77, param2 = 2.7 },
		{ name = "ignore" }, { name = "unknown" }, { name = "probe:old_glass" } }) do
		try("odd node " .. i, function() return core.set_node(v(5, 5, 5), node), core.get_node(v(5, 5, 5)) end)
		try("odd node swapped " .. i, function() return core.swap_node(v(5, 5, 5), node), core.get_node(v(5, 5, 5)) end)
	end
	core.set_node(v(5, 5, 5), { name = "air" })
end

local LO, HI = v(-20, -20, -20), v(27, 27, 27)
local function place() return v(random(40) - 18, random(40) - 18, random(40) - 18) end

local function changes()
	for round = 1, 60 do
		for _ = 1, 25 do
			local p, node = place(), { name = pick(NAMES), param1 = random(256) - 1, param2 = random(256) - 1 }
			local act = random(6)
			if act == 1 then core.swap_node(p, node) elseif act == 2 then core.remove_node(p) else core.set_node(p, node) end
		end
		try("after changes " .. round, digest, LO, HI)
		try("hooks " .. round, take_log)
	end
	-- A closed room, opened again: all light has to go and come back.
	local shell = {}
	for x = -8, 8 do for y = -8, 8 do for z = -8, 8 do
		if math.max(math.abs(x), math.abs(y), math.abs(z)) == 8 then shell[#shell + 1] = v(x, y, z) end
	end end end
	try("shell", core.bulk_set_node, shell, { name = "probe:solid" })
	try("in shell", digest, LO, HI)
	try("opened", function() core.remove_node(v(0, 8, 0)) return digest(LO, HI) end)
	try("closed with glass", function() core.set_node(v(0, 8, 0), { name = "probe:glass" }) return digest(LO, HI) end)
	try("closed with leaves", function() core.set_node(v(0, 8, 0), { name = "probe:leaves" }) return digest(LO, HI) end)
	try("shell gone", function() core.bulk_swap_node(shell, { name = "air" }) return digest(LO, HI) end)
	try("bulk nothing", core.bulk_set_node, {}, { name = "air" })
	take_log()
end

local function lights()
	for i = 1, 60 do
		local p = place()
		try("light " .. i, function()
			return core.get_node_light(p, 0.5), core.get_node_light(p, 0), core.get_node_light(p, i / 60), core.get_natural_light(p, 0.5)
		end)
		try("natural " .. i, core.get_natural_light, p, i / 60)
	end
	for _, t in ipairs({ 0, 0.1, 0.18, 0.19, 0.2, 0.21, 0.22, 0.23, 0.24, 0.25, 0.26, 0.5, 0.75, 0.77, 0.79, 0.8, 0.81, 1, 1.3, -0.3, 7 }) do
		try("day ratio " .. t, core.time_to_day_night_ratio, t)
	end
	try("fix_light", function() return core.fix_light(LO, HI), digest(LO, HI) end)
	try("fix_light away", core.fix_light, v(3000, 0, 0), v(3010, 0, 0))
end

local function searches()
	local wanted = { "probe:solid", { "probe:lamp", "group:both" }, "group:clear", { "ignore" }, "nope", {}, { "probe:old_glass", "probe:glass", "air" }, "group:nope", { "air", "ignore" } }
	for i = 1, 70 do
		local p, what = place(), pick(wanted)
		try("near " .. i, core.find_node_near, p, random(9) - 1, what, random(2) == 1)
	end
	try("near far away", core.find_node_near, v(3000, 0, 0), 3, "air")
	for i, what in ipairs(wanted) do
		local a, b = place(), place()
		try("area " .. i, function()
			local list, counts = core.find_nodes_in_area(a, b, what)
			return #list, places(list), counts
		end)
		try("area by name " .. i, function()
			local lists = core.find_nodes_in_area(a, b, what, true)
			local sums = {}
			for name, list in pairs(lists) do sums[name] = #list .. places(list) end
			return sums
		end)
		try("under air " .. i, function()
			local list = core.find_nodes_in_area_under_air(a, b, what)
			return #list, places(list)
		end)
		try("outside " .. i, function()
			local list, counts = core.find_nodes_in_area(v(900, 0, 0), v(903, 2, 1), what)
			return #list, counts
		end)
	end
	try("area too large", core.find_nodes_in_area, v(-1000, -1000, -1000), v(1000, 1000, 1000), "air")
	try("area too large", core.find_nodes_in_area_under_air, v(-1000, -1000, -1000), v(1000, 1000, 1000), "air")
	for i = 1, 60 do
		local a, b = place(), place()
		a.x, b.y = a.x + random(100) / 100, b.y - random(100) / 100
		try("sight " .. i, core.line_of_sight, a, b)
	end
	try("sight along", core.line_of_sight, v(30, 40, 30), v(30, 40, 39))
end

local function levels()
	local p = v(2, 30, 2)
	for _, name in ipairs({ "probe:water", "probe:flowing", "probe:snow", "probe:solid", "air" }) do
		for _, level in ipairs({ 0, 1, 3, 7, 8, 12, 64, 70, 130, -4, 300, 2.9 }) do
			core.swap_node(p, { name = name, param2 = level == 12 and 200 or 4 })
			try("level " .. name .. level, function() return core.get_node_level(p), core.get_node_max_level(p), core.set_node_level(p, level), core.get_node(p) end)
			try("add level " .. name .. level, function() return core.add_node_level(p, level), core.get_node(p), core.get_node_level(p) end)
		end
		try("level given nothing", function() return core.set_node_level(p), core.add_node_level(p), core.get_node(p) end)
	end
	core.remove_node(p)
end

local function actions()
	local p = v(4, 33, 4)
	for _, name in ipairs({ "probe:hooked", "probe:solid", "probe:quiet", "air" }) do
		core.set_node(p, { name = name, param2 = 7 })
		try("dig " .. name, function() return core.dig_node(p), core.get_node(p), take_log() end)
		core.set_node(p, { name = name })
		try("punch " .. name, function() return core.punch_node(p), take_log() end)
		core.remove_node(p)
		try("place " .. name, function() return core.place_node(p, { name = name, param2 = 9 }), core.get_node(p), take_log() end)
		core.remove_node(p)
	end
	try("dig nowhere", core.dig_node, v(3000, 0, 0))
	try("place nowhere", core.place_node, v(3000, 0, 0), { name = "probe:solid" })
	take_log()
end

local function metadata()
	local p, q = v(1, 35, 1), v(17, 35, 1)
	local meta = core.get_meta(p)
	try("meta empty", function() return meta:to_table(), core.find_nodes_with_meta(p, q) end)
	try("meta set", function()
		meta:set_string("a", "text")
		meta:set_int("n", 7)
		meta:set_float("f", 0.1)
		meta:set_string("gone", "")
		meta:mark_as_private("a")
		meta:mark_as_private({ "n", "later" })
		return meta:to_table(), meta:get_int("n"), meta:get_float("f"), meta:contains("gone")
	end)
	try("meta again", function() return core.get_meta(p):to_table(), core.get_meta(p) == meta, core.get_meta(p):equals(core.get_meta(q)) end)
	try("meta private odd", function() return meta:mark_as_private({ 5 }) end)
	try("meta inventory", function()
		local inv = meta:get_inventory()
		inv:set_size("main", 4)
		inv:set_size("fuel", 1)
		inv:add_item("main", "probe:ingot 9")
		return inv:get_lists(), inv:get_location(), meta:to_table()
	end)
	try("meta copied", function()
		local other = core.get_meta(q)
		return other:from_table(meta:to_table()), other:to_table(), other:equals(meta), core.find_nodes_with_meta(p, q)
	end)
	try("meta odd tables", function()
		local other = core.get_meta(q)
		return other:from_table({ fields = { x = 5, y = "" }, inventory = { main = { "probe:ingot 3", "", "probe:lump" } } }), other:to_table(), other:from_table(nil), other:to_table()
	end)
	try("meta bad table", function() return core.get_meta(q):from_table({ fields = { x = {} } }) end)
	try("meta kept on swap", function() core.swap_node(p, { name = "probe:glass" }) return core.get_meta(p):to_table() end)
	try("meta gone on set", function() core.set_node(p, { name = "probe:glass" }) return core.get_meta(p):to_table(), core.find_nodes_with_meta(p, q) end)
	try("meta nowhere", function()
		local m = core.get_meta(v(3000, 0, 0))
		m:set_string("a", "b")
		return m:to_table(), m:get_string("a"), m:from_table({ fields = {} }), m:get_inventory():get_size("main")
	end)
	try("inventory by place", function()
		core.get_meta(p):get_inventory():set_size("main", 2)
		local inv = core.get_inventory({ type = "node", pos = p })
		return inv:get_size("main"), core.get_inventory({ type = "node", pos = v(9, 50, 9) }) == nil
	end)
	for i, at in ipairs({ v(31, 35, 3), v(3, 41, 30), v(3, 35, 31), v(5, 35, 2), v(4, 60, 4) }) do core.get_meta(at):set_int("i", i) end
	try("with meta", core.find_nodes_with_meta, v(0, 30, 0), v(40, 70, 40))
end

local function timers()
	local p = v(3, 36, 3)
	local t = core.get_node_timer(p)
	try("timer none", function() return t:is_started(), t:get_timeout(), t:get_elapsed() end)
	try("timer start", function() t:start(2.7) return t:is_started(), t:get_timeout(), t:get_elapsed() end)
	try("timer set", function() t:set(5.1, 1.3) return t:is_started(), t:get_timeout(), t:get_elapsed() end)
	try("timer stays", function() core.set_node(p, { name = "probe:solid" }) return core.get_node_timer(p):get_timeout() end)
	try("timer stop", function() t:stop() return t:is_started(), t:get_timeout(), t:get_elapsed() end)
	try("timer zero", function() t:start(0) return t:is_started(), t:get_timeout() end)
	try("timer nan", function() t:start(0 / 0) end)
	try("timer nil", function() t:start() end)
	try("timer text", function() t:start("3") return t:get_timeout() end)
	t:stop()
end

local function boxes()
	local vm = core.get_voxel_manip()
	try("vm empty", function() return #vm:get_data(), vm:get_emerged_area() end)
	try("vm read", function() return vm:read_from_map(v(5, 5, 5), v(-3, 20, 7)) end)
	try("vm larger", function() return vm:read_from_map(v(40, 0, 0), v(41, 1, 1)), #vm:get_data(), vm:get_node_at(v(5, 5, 5)), vm:get_node_at(v(100, 0, 0)) end)
	try("vm data", function()
		return core.sha1(table.concat(vm:get_data(), ",")), core.sha1(table.concat(vm:get_light_data(), ",")), core.sha1(table.concat(vm:get_param2_data(), ","))
	end)
	try("vm set node", function() return vm:set_node_at(v(5, 5, 5), { name = "probe:ember", param2 = 4 }), vm:get_node_at(v(5, 5, 5)), vm:set_node_at(v(99, 0, 0), { name = "air" }) end)
	try("vm not written", core.get_node, v(5, 5, 5))
	try("vm written", function() vm:write_to_map() return core.get_node(v(5, 5, 5)), digest(LO, HI) end)
	try("vm buffer", function()
		local buffer = { "x", [200000] = 5 }
		return vm:get_data(buffer) == buffer, type(buffer[1]), buffer[200000]
	end)
	for round = 1, 12 do
		local a, b = place(), place()
		local box = core.get_voxel_manip(a, b)
		local ids, turns = box:get_data(), box:get_param2_data()
		for _ = 1, 60 + random(600) do
			local i, n = random(#ids), random(40)
			local id = core.get_content_id(core.registered_aliases[NAMES[1]] or pick(NAMES))
			for k = i, math.min(i + n, #ids) do ids[k], turns[k] = id, n end
		end
		box:set_data(ids)
		box:set_param2_data(turns)
		if round % 4 == 0 then
			local light = box:get_light_data()
			for k = 1, #light, 7 do light[k] = random(256) - 1 end
			box:set_light_data(light)
		end
		try("vm round " .. round, function() box:write_to_map(round % 3 ~= 0) return digest(LO, HI) end)
		if round % 3 == 0 then try("vm repaired " .. round, function() return core.fix_light(a, b), digest(LO, HI) end) end
	end
	try("vm odd data", function()
		local box = core.get_voxel_manip(v(0, 0, 0), v(0, 0, 0))
		box:set_data({ "5", {}, false, 3.7, -1, 65541 })
		local d = box:get_data()
		return d[1] .. " " .. d[2] .. " " .. d[3] .. " " .. d[4] .. " " .. d[5] .. " " .. d[6] .. " " .. d[7]
	end)
	try("vm no data", function() vm:set_data() end)
	try("vm initialize", function()
		local box = core.get_voxel_manip()
		local a, b = box:initialize(v(0, 0, 0), v(20, 3, 3))
		return a, b, box:get_node_at(v(1, 1, 1)), box:get_data()[1]
	end)
	try("vm filled", function()
		local box = core.get_voxel_manip()
		box:initialize(v(60, 0, 0), v(70, 3, 3), { name = "probe:solid", param1 = 3, param2 = 9 })
		box:write_to_map(false)
		return box:get_node_at(v(61, 1, 1)), core.get_node(v(61, 1, 1)), core.get_node(v(80, 1, 1))
	end)
	try("vm new land", function()
		core.get_voxel_manip(v(500, 0, 0), v(501, 0, 0))
		return core.get_node(v(500, 0, 0)), core.get_node_or_nil(v(500, 0, 0)), core.get_node_or_nil(v(520, 0, 0))
	end)
	try("vm closed", function() vm:close() return #vm:get_data(), vm:get_emerged_area() end)
	try("vm others", function() return vm:update_map(), vm:was_modified(), vm:calc_lighting(), vm:set_lighting({ day = 1 }), vm:update_liquids() end)
end

local function chance()
	for _, seed in ipairs({ 0, 1, 42, -7, 2147483647, 123456.7, "12" }) do
		local r = PseudoRandom(seed)
		try("pseudo " .. seed, function()
			local list = {}
			for i = 1, 20 do list[i] = r:next() end
			for i = 21, 40 do list[i] = r:next(1, 1 + i * 7) end
			list[41], list[42], list[43] = r:next(-5, 5), r:next(3, 3), r:next(10, 32777)
			return list, r:get_state()
		end)
		try("pseudo wrong range", function() return r:next(5, 1) end)
		try("pseudo wide range", function() return r:next(0, 20000) end)
	end
	for _, seed in ipairs({ 0, 1, 42, 2 ^ 40, 2 ^ 53, 123.9 }) do
		local r = PcgRandom(seed)
		try("pcg " .. seed, function()
			local list = {}
			for i = 1, 20 do list[i] = r:next() end
			for i = 21, 40 do list[i] = r:next(-i * 1000, i * 77777) end
			list[41], list[42] = r:next(0, 2147483647), r:next(9, 9)
			for i = 43, 60 do list[i] = r:rand_normal_dist(-i, i * 3, i - 40) end
			list[61], list[62] = r:rand_normal_dist(1, 1000), r:rand_normal_dist()
			return list, r:get_state()
		end)
		try("pcg order " .. seed, function() return PcgRandom(seed, 5):next(), PcgRandom(seed, -5):next(), PcgRandom(seed, 2 ^ 33):next() end)
		try("pcg state " .. seed, function()
			local copy = PcgRandom(9)
			local state = r:get_state()
			if #state == 32 then copy:set_state(state) end
			return copy:next(), #state == 32 and r:next()
		end)
		try("pcg wrong range", function() return r:next(5, 1) end)
	end
	try("pcg wrong state", function() PcgRandom(1):set_state("abc") end)
	try("secure", function() return #SecureRandom():next_bytes(), #SecureRandom():next_bytes(100), #SecureRandom():next_bytes(5000), #SecureRandom():next_bytes(0) end)

	local plain = { offset = 0.5, scale = 3, spread = v(20, 30, 40), seed = 77, octaves = 4, persist = 0.6, lacunarity = 2 }
	local kinds = { plain, { offset = 0, scale = 1, spread = v(50, 50, 50), seed = 5, octaves = 3, persistence = 0.5, lacunarity = 1.7, flags = "eased" },
		{ offset = -2, scale = 10, spread = v(9, 9, 9), seed = -5, octaves = 2, persist = 0.7, flags = "absvalue" },
		{ offset = 1, scale = 1, spread = v(100, 100, 100), seed = 1, octaves = 1, persist = 0.7, flags = { eased = false, absvalue = true } } }
	for i, np in ipairs(kinds) do
		local n, world_noise = ValueNoise(np), core.get_value_noise(np)
		for k = 1, 12 do
			local p = v(random(2000) / 7 - 130, random(2000) / 9 - 90, random(3000) / 11 - 100)
			try("noise " .. i .. "/" .. k, function() return n:get_2d(p), n:get_3d(p), world_noise:get_2d(p), world_noise:get_3d(p) end)
		end
		local map, world_map = ValueNoiseMap(np, v(17, 9, 5)), core.get_value_noise_map(np, v(12, 30, 1))
		try("noise map " .. i, function()
			local buffer = {}
			return map:get_3d_map({ x = 5.5, y = -3, z = 9 }), core.sha1(table.concat(map:get_2d_map_flat({ x = 100, y = 7 }, buffer), " ")), map:get_2d_map({ x = -20, y = 3 }),
				core.sha1(table.concat(world_map:get_2d_map_flat({ x = 1000, y = -70 }), " "))
		end)
		try("noise map flat " .. i, function() return map:get_3d_map_flat({ x = -900, y = 33, z = 1 }), world_map:get_3d_map_flat({ x = 1, y = 1, z = 1 }) end)
		try("noise slice " .. i, function()
			map:calc_3d_map({ x = 4, y = 5, z = 6 })
			return map:get_map_slice({ x = 1, y = 2, z = 3 }, { x = 3, y = 2, z = 1 }), map:get_map_slice({ y = 4 }, { y = 1 }), #map:get_map_slice({ x = 16 }, { x = 10 })
		end)
	end
	try("noise from numbers", function() return ValueNoise(5, 3, 0.5, 20):get_2d({ x = 3, y = 4 }) end)
	try("noise bad", function() return ValueNoise("x") end)
	try("noise bad place", function() return ValueNoise(plain):get_2d({ x = 1 }) end)
	try("noise nan", function() return ValueNoise(plain):get_2d({ x = 0 / 0, y = 1 }) end)
	try("noise too fine", function() return ValueNoiseMap({ offset = 0, scale = 1, spread = v(5, 5, 5), seed = 1, octaves = 12, persist = 0.5 }, v(5, 5, 5)) end)
	try("noise map without", function() return ValueNoiseMap(nil, v(5, 5, 5)) end)
	try("seeds", function() return core.get_seed(), core.get_seed(5), core.get_mapgen_setting("seed"), core.get_mapgen_setting("mg_name") end)
end

local function clock()
	try("time", function()
		local days = core.get_day_count()
		core.set_timeofday(0.3)
		local a = core.get_timeofday()
		core.set_timeofday(0.2)
		return a, core.get_timeofday(), core.get_day_count() - days
	end)
	for _, t in ipairs({ -0.1, 1.1, 1, 0, "0.4", 0.123456, "x", {} }) do try("time " .. tostring(type(t) == "table" or t), function() core.set_timeofday(t) return core.get_timeofday() end) end
	try("mapgen settings", function()
		return core.get_mapgen_setting("water_level"), core.get_mapgen_setting("nope"), core.get_mapgen_setting("chunksize"), core.get_mapgen_setting_noiseparams("mgv7_np_ridge")
	end)
	try("mapgen setting too late", function()
		core.set_mapgen_setting("water_level", "5", true)
		return core.get_mapgen_setting("water_level"), core.get_mapgen_edges(), core.get_mapgen_edges(1000), core.get_mapgen_edges(500, 3)
	end)
end

local function blocks()
	try("delete", function() return core.delete_area(v(60, 0, 0), v(70, 3, 3)), core.get_node_or_nil(v(61, 1, 1)) end)
	try("delete nothing", core.delete_area, v(6000, 0, 0), v(6000, 0, 0))
	try("loaded", function()
		local names = {}
		for _, p in ipairs(core.get_loaded_blocks()) do names[core.pos_to_string(p)] = true end
		return names["(0,0,0)"], names["(-2,-2,-2)"], names["(3,0,0)"], names["(99,0,0)"]
	end)
	try("generated", function() return made end)
end

return function(done)
	local seen = {}
	core.emerge_area(LO, v(45, 70, 45), function(p, action, left)
		seen[#seen + 1] = core.pos_to_string(p) .. action .. "/" .. left
		if left > 0 then return end
		try("emerged", function() return core.sha1(table.concat(seen)), seen[1], seen[2], seen[#seen] end)
		for _, part in ipairs({ clock, positions, changes, lights, searches, levels, actions, metadata, timers, boxes, chance, blocks }) do part() end
		done()
	end)
end
