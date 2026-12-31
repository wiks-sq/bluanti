-- The part of the probe about finding and building: raycasts, node boxes, ways to walk, schematics, trees, ores and
-- decorations on a VoxelManip, AreaStore, climate and translations.
local try, random, pick = ...

local function v(x, y, z) return { x = x, y = y, z = z } end
local function exact(p) return p and ("%.9g,%.9g,%.9g"):format(p.x, p.y, p.z) or "nil" end
local LOW, HIGH = v(400, 0, 400), v(431, 15, 431)

core.register_node("probe:trunk", { paramtype2 = "facedir", groups = { tree = 1 } })
core.register_node("probe:needles", { paramtype = "light", drawtype = "allfaces_optional", groups = { leaves = 1 } })
core.register_node("probe:pale", { paramtype = "light", groups = { leaves = 1 } })
core.register_node("probe:apple", { paramtype = "light", drawtype = "plantlike", walkable = false, selection_box = { type = "fixed", fixed = { -0.2, -0.3, -0.2, 0.2, 0.1, 0.2 } } })
core.register_node("probe:gem", { groups = { cracky = 1 } })
core.register_node("probe:moss", { paramtype = "light", walkable = false, drawtype = "plantlike" })
core.register_node("probe:wall", { pointable = "blocking" })
core.register_node("probe:ghost", { pointable = false })
core.register_node("probe:ladder", { drawtype = "signlike", paramtype = "light", paramtype2 = "wallmounted", walkable = false, climbable = true, selection_box = { type = "wallmounted" } })

local COURSE = { "probe:solid", "probe:slab", "probe:stair", "probe:stair4", "probe:stair6", "probe:sign", "probe:plate", "probe:pole", "probe:fence", "probe:fence",
	"probe:gate", "probe:jelly", "probe:tall", "probe:mist", "probe:snow", "probe:water", "probe:flowing", "probe:glass", "probe:apple", "probe:moss", "probe:wall",
	"probe:ghost", "probe:ladder" }

local function build()
	for z = LOW.z, HIGH.z do for y = LOW.y, HIGH.y do for x = LOW.x, HIGH.x do
		local p = v(x, y, z)
		if y == 0 then
			core.swap_node(p, { name = "probe:solid" })
		elseif random(5) == 1 then
			core.swap_node(p, { name = pick(COURSE), param2 = random(256) - 1 })
		else
			core.swap_node(p, { name = "air" })
		end
	end end end
end

-- Raycasts -----------------------------------------------------------------------------------------------------------

local labels = {}
core.register_entity("probe:target", { initial_properties = { physical = false }, on_activate = function(self, label) labels[self.object] = label end })
local function targets()
	local all = {}
	for i = 1, 60 do
		local o = core.add_entity(v(400 + random(320) / 10, random(150) / 10, 400 + random(320) / 10), "probe:target", "t" .. i)
		local a, b, c = random(12) / 10, random(12) / 10, random(12) / 10
		o:set_properties({ selectionbox = { -a, -b, -c, c / 2, a, b, rotate = random(3) ~= 1 }, is_visible = random(8) ~= 1,
			pointable = pick({ true, true, true, false, "blocking" }) })
		o:set_armor_groups({ [pick({ "fleshy", "soft", "hard" })] = random(3) - 1 })
		if random(4) ~= 1 then o:set_rotation(v(random(700) / 100, random(700) / 100, random(700) / 100)) end
		all[i] = o
	end
	return all
end
local function hits(ray)
	local parts = {}
	for hit in ray do
		parts[#parts + 1] = table.concat({ hit.type, hit.ref and labels[hit.ref] or exact(hit.under) .. ">" .. exact(hit.above), exact(hit.intersection_point),
			exact(hit.intersection_normal), hit.box_id }, " ")
		if #parts > 60 then break end
	end
	return parts
end
local RULES = {
	{}, { nodes = { ["probe:ghost"] = true, ["probe:solid"] = false, ["group:clear"] = "blocking" } }, { nodes = { ["group:both"] = false, ["group:hard"] = true, air = true } },
	{ objects = { ["probe:target"] = "blocking" } }, { objects = { ["group:fleshy"] = false, ["group:soft"] = "blocking", ["group:hard"] = true } },
	{ nodes = { ["probe:water"] = true, ["probe:flowing"] = "blocking" }, objects = { ["probe:target"] = false } }, { nodes = 5 },
}
local function rays()
	local function spot()
		local kind = random(4)
		if kind == 1 then return v(399 + random(32), random(16) - 1, 399 + random(32)) end
		if kind == 2 then return v(399.5 + random(32), random(16) - 0.5, 399.5 + random(32)) end
		return v(396 + random(4000) / 100, random(2200) / 100 - 3, 396 + random(4000) / 100)
	end
	local all = targets()
	for i = 1, 900 do
		local a, b = spot(), spot()
		if random(4) == 1 then b.x = a.x end
		if random(4) == 1 then b.y = a.y end
		if random(4) == 1 then b.z = a.z end
		local objects, liquids, rules = random(3) ~= 1, random(2) == 1, random(3) == 1 and pick(RULES) or nil
		try("ray " .. i, function() return hits(core.raycast(a, b, objects, liquids, rules)) end)
	end
	try("ray defaults", function() return hits(core.raycast(v(400, 8, 400), v(431, 9, 430))) end)
	try("ray next", function()
		local ray = Raycast(v(400, 8, 400), v(431, 9, 430), false, false)
		local a, b = ray:next(), ray()
		return a and exact(a.under), b and exact(b.under), type(ray), tostring(ray):match("^%a+")
	end)
	try("ray and gone", function()
		local ray = core.raycast(v(400, 5, 400), v(431, 12, 430), true, false)
		local first = ray:next()
		for _, o in ipairs(all) do o:remove() end
		return first and first.type, hits(ray)
	end)
	for i, p in ipairs({ v(1), v("1", 2, 3), v(0 / 0, 0, 0), 5, v(1e30, 0, 0) }) do
		try("ray from odd " .. i, function() return #hits(core.raycast(p, v(400, 5, 400))) end)
	end
	try("ray bad rule", function() return hits(core.raycast(v(400, 5, 400), v(405, 5, 400), true, true, { nodes = { air = 7 } })) end)
	try("ray long", function() return #hits(core.raycast(v(-200, 5, 410.3), v(900, 6, 420.1), true, true)) end)
end

local function boxes()
	for _, kind in ipairs({ "node_box", "collision_box", "selection_box" }) do
		for _, name in ipairs(COURSE) do
			for _, param2 in ipairs({ 0, 1, 5, 13, 23, 77, 255 }) do
				try("boxes " .. kind .. " " .. name .. " " .. param2, core.get_node_boxes, kind, v(410, 5, 410), { name = name, param2 = param2 })
			end
		end
		for i = 1, 60 do
			local p = v(399 + random(32), random(16) - 1, 399 + random(32))
			try("boxes at " .. i, core.get_node_boxes, kind, p)
		end
	end
	try("boxes of what", core.get_node_boxes, "box", v(410, 5, 410))
	try("boxes nowhere", core.get_node_boxes, "node_box", v(20000, 5, 410))
end

-- Ways to walk --------------------------------------------------------------------------------------------------------

local function ways()
	-- A place with floors, steps and gaps.
	for z = 400, 431 do for x = 400, 431 do
		local top = random(4) == 1 and random(4) or random(3) == 1 and 2 or 1
		for y = 0, 15 do core.swap_node(v(x, y, z), { name = y <= top and "probe:solid" or random(30) == 1 and "probe:solid" or "air" }) end
		if random(14) == 1 then for y = 1, 9 do core.swap_node(v(x, y, z), { name = "probe:solid" }) end end
		if random(20) == 1 then for y = 0, 9 do core.swap_node(v(x, y, z), { name = "air" }) end end
	end end
	for i = 1, 400 do
		local reach = pick({ 3, 6, 12, 12, 30 })
		local a = v(399 + random(32), 1 + random(6), 399 + random(32))
		local b = v(a.x + random(2 * reach + 1) - reach - 1, 1 + random(6), a.z + random(2 * reach + 1) - reach - 1)
		local around, jump, drop, how = pick({ 0, 1, 4, 10, 16 }), random(4) - 1, random(5) - 1, pick({ "A*", "A*_noprefetch", "Dijkstra", "Dijkstra", "nonsense" })
		try("way " .. i, function()
			local way = core.find_path(a, b, around, jump, drop, how)
			local parts = {}
			for k, p in ipairs(way or {}) do parts[k] = exact(p) end
			return way and #way, table.concat(parts, " ")
		end)
	end
	try("way default", function() return core.find_path(v(402, 5, 402), v(406, 5, 407), 5, 1, 1) end)
	try("way far", function() return core.find_path(v(402, 5, 402), v(420, 5, 1407), 1, 1, 1) end)
	try("way to itself", function() return core.find_path(v(402, 5, 402), v(402, 5, 402), 5, 1, 1) end)
	try("way without", function() return core.find_path(v(402, 5, 402), v(402, 5, 402)) end)
end

-- Building ------------------------------------------------------------------------------------------------------------

local function digest(lo, hi)
	local vm = core.get_voxel_manip(lo, hi)
	return core.sha1(table.concat(vm:get_data(), ",")):sub(1, 12), core.sha1(table.concat(vm:get_light_data(), ",")):sub(1, 12),
		core.sha1(table.concat(vm:get_param2_data(), ",")):sub(1, 12)
end
local function clear(name)
	local vm = core.get_voxel_manip(v(400, 0, 400), v(447, 31, 447))
	local data, param2, id, floor = vm:get_data(), vm:get_param2_data(), core.get_content_id("air"), core.get_content_id(name or "probe:solid")
	local area = VoxelArea(vm:get_emerged_area())
	for i in area:iterp(area.MinEdge, area.MaxEdge) do data[i], param2[i] = area:position(i).y <= 2 and floor or id, 0 end
	vm:set_data(data)
	vm:set_param2_data(param2)
	vm:write_to_map(true)
end

local PARTS = { "probe:solid", "probe:stair", "probe:gate", "probe:sign", "probe:lamp", "air", "ignore", "probe:stair4", "probe:nobody", "probe:old_glass" }
local function make_plan(nx, ny, nz)
	local plan = { size = v(nx, ny, nz), data = {}, yslice_prob = {} }
	for i = 1, nx * ny * nz do
		-- Luanti reads past the end of a table when it turns the wall directions 6 and 7.
		local name, param2 = pick(PARTS), random(256) - 1
		if (name == "probe:sign" or name == "probe:stair6") and param2 % 8 > 5 then param2 = param2 - 2 end
		plan.data[i] = { name = name, param2 = param2, prob = pick({ 0, 255, 254, 255, 255 }), force_place = random(3) == 1 or nil }
	end
	if random(2) == 1 then plan.yslice_prob = { { ypos = random(ny) - 1, prob = 0 }, { ypos = 99, prob = 1 }, { ypos = 0 } } end
	return plan
end
local handle = core.register_schematic({ size = v(2, 1, 1), data = { { name = "probe:gem" }, { name = "probe:lamp" } } }, { ["probe:lamp"] = "probe:trunk" })
local FLAGS = { "", "place_center_x", "place_center_x, place_center_y,place_center_z", "place_center_z noplace_center_z", { place_center_x = true, place_center_z = false }, "PLACE_CENTER_Y", "nonsense", 7 }
local function plans()
	for i = 1, 60 do
		local plan = make_plan(random(6), random(7), random(5))
		local turn, flags = pick({ "0", "90", "180", "270" }), pick(FLAGS)
		local replace = pick({ {}, { ["probe:solid"] = "probe:trunk", ["probe:nobody"] = "probe:gem" }, { { "probe:gate", "air" }, { "probe:lamp", "probe:torch" } } })
		local force, p = random(2) == 1, v(408 + random(20), 1 + random(8), 408 + random(20))
		clear()
		local how = (" %dx%dx%d turn %s flags %s force %s layers %d"):format(plan.size.x, plan.size.y, plan.size.z, turn, type(flags) == "table" and "table" or flags, tostring(force), #plan.yslice_prob)
		try("plan " .. i .. how, function() return core.place_schematic(p, plan, turn, replace, force, flags), digest(LOW, v(431, 31, 431)) end)
		try("plan on manip " .. i, function()
			local vm = VoxelManip(v(410, 0, 410), v(425, 15, 425))
			local whole = core.place_schematic_on_vmanip(vm, v(p.x + random(12) - 6, p.y - 4, p.z), plan, turn, replace, force, flags)
			return whole, core.sha1(table.concat(vm:get_data(), ",")), core.sha1(table.concat(vm:get_param2_data(), ","))
		end)
	end
	local file = core.get_worldpath() .. "/plan.mts"
	for i, p in ipairs({ { v(410, 2, 410), v(414, 6, 413) }, { v(415, 9, 415), v(410, 1, 411) }, { v(410, 3, 410), v(410, 3, 410) } }) do
		try("make plan " .. i, function()
			local chances = { { pos = v(411, 3, 411), prob = 0 }, { pos = v(412, 3, 411), prob = 200 }, { pos = v(410, 2, 412), prob = 127 }, { pos = v(0, 0, 0), prob = 5 }, { pos = v(410, 3, 410) } }
			local ok = core.create_schematic(p[1], p[2], chances, file:gsub("plan", "plan" .. i), { { ypos = 1, prob = 100 }, { ypos = 50, prob = 3 }, { prob = 20 } })
			return ok, core.read_schematic(file:gsub("plan", "plan" .. i), {})
		end)
	end
	try("make plan simply", function() return core.create_schematic(v(410, 2, 410), v(412, 3, 412), nil, file, nil), core.read_schematic(file, {}) end)
	try("make plan outside", core.create_schematic, v(0, 0, 0), v(1, 1, 1), nil, "/nope.mts", nil)
	try("place file", function() return core.place_schematic(v(420, 6, 420), file, "90", nil, true), digest(LOW, HIGH) end)
	try("place random", function() return core.place_schematic(v(420, 6, 420), file, "random") end)
	try("place nothing", function() return core.place_schematic(v(420, 6, 420), "nope.mts") end)
	try("place number", function() return core.place_schematic(v(420, 6, 420), 9999) end)
	try("place wrong", function() return core.place_schematic(v(420, 6, 420), { size = v(1, 1, 1), data = {} }) end)
	for i, plan in ipairs({
		{ size = v(2, 1, 1), data = { { name = "probe:gem", param1 = 255, prob = 0 }, { name = "probe:gem", prob = 511 }, { name = "extra" } } },
		{ size = v(1, 1, 1), data = { { name = "probe:gem", prob = "254", param2 = -1 } } }, { size = v(1, 1, 1), data = { { name = "probe:gem", prob = "x", param2 = 300 } } },
		{ size = v(-1, 1, 1), data = {} }, { size = v(0, 1, 1), data = {} }, { size = v(1.6, 1, 1), data = { { name = "probe:gem" }, { name = "air" } } }, { size = 5, data = {} }, { data = {} }, { size = v(1, 1, 1) },
		{ size = v(1, 1, 1), data = { 5 } }, { size = v(1, 1, 1), data = { { name = 5 } } }, { size = v(1, 1, 1), data = { { name = "probe:gem", force_place = 1 } }, yslice_prob = 5 },
		{ size = v(1, 2, 1), data = { { name = "probe:gem" }, { name = "probe:gem" } }, yslice_prob = { { ypos = 0, prob = "0" }, { ypos = "1", prob = 256 } } },
		{ size = v(1, 1, 1), data = { { name = "probe:gem" } }, yslice_prob = { { ypos = -1, prob = 0 }, { prob = 0 } } },
	}) do
		try("place odd " .. i, function() clear() return core.place_schematic(v(420, 6, 420), plan), core.get_node(v(420, 6, 420)), core.get_node(v(421, 6, 420)), core.get_node(v(420, 7, 420)) end)
	end
	try("place unnamed", function() return core.place_schematic(v(420, 6, 420), { size = v(1, 1, 1), data = { {} } }) end)
	try("place turned oddly", function() return core.place_schematic(v(420, 6, 420), file, "45"), digest(LOW, HIGH) end)
	try("place with bad names", function() return core.place_schematic(v(420, 6, 420), { size = v(1, 1, 1), data = { { name = "air" } } }, "0", { { "x" } }) end)
	try("place by handle", function()
		return type(handle), core.place_schematic(v(420, 7, 420), handle), core.get_node(v(421, 7, 420)).name, core.read_schematic(handle, {})
	end)
	try("chances", function()
		local plan = { size = v(10, 10, 10), data = {} }
		for i = 1, 1000 do plan.data[i] = { name = "probe:gem", prob = 128 } end
		clear()
		core.place_schematic(v(405, 5, 405), plan)
		local n = #core.find_nodes_in_area(v(405, 5, 405), v(414, 14, 414), "probe:gem")
		return n > 380 and n < 620
	end)
end

local TREES = {
	{ axiom = "FFFFFAFFBF", rules_a = "[&&&FFFFF&&FFFF][&&&++++FFFFF&&FFFF][&&&----FFFFF&&FFFF]", rules_b = "[&&&++FFFFF&&FFFF][&&&--FFFFF&&FFFF][&&&------FFFFF&&FFFF]",
		angle = 30, iterations = 2, random_level = 0, trunk_type = "single", thin_branches = true, fruit_chance = 10, fruit = "probe:apple" },
	{ axiom = "TTTTTTABD[^FA^^B]C", rules_a = "F&F/A", rules_b = "[+GF][-gf]R", rules_c = "c*a", rules_d = "FFf", angle = 45, iterations = 3, random_level = 2, trunk_type = "double" },
	{ axiom = "FFF[[a]b[c]d]TTFF", rules_a = "/F", rules_b = "TF", rules_c = "+F", rules_d = "&FF", angle = 20, iterations = 1, trunk_type = "crossed", thin_branches = false },
	{ axiom = "F]F", iterations = 0 }, { axiom = "", iterations = 2 }, {}, { axiom = "FFFFFFFFFFFFF", trunk_type = "nonsense", angle = "17.9", iterations = -1 },
	{ axiom = "FFAFF", rules_a = "[+FFFA]", angle = 90, iterations = 5, random_level = 6000 },
}
local function trees()
	for i, base in ipairs(TREES) do
		for k = 1, 6 do
			local def = table.copy(base)
			def.trunk, def.leaves, def.leaves2, def.leaves2_chance = "probe:trunk", "probe:needles", pick({ "probe:pale", false, "probe:nobody" }) or nil, pick({ 0, 30, 100 })
			def.seed = random(10000)
			-- Without these the real Luanti takes whatever was in memory.
			def.angle, def.iterations = def.angle or 25, def.iterations or 2
			if def.thin_branches == nil then def.thin_branches = false end
			if k > 3 then
				def.trunk_type, def.angle, def.thin_branches = pick({ "single", "double", "crossed" }), random(90), random(2) == 1
				def.random_level = def.random_level and random(3) - 1
			end
			if k == 6 then def.trunk = nil end
			clear()
			local p = v(408 + random(16), 3 + random(6), 408 + random(16))
			try("tree " .. i .. " " .. k, function() return core.spawn_tree(p, def), digest(v(400, 0, 400), v(447, 47, 447)) end)
			try("tree on manip " .. i .. " " .. k, function()
				local vm = VoxelManip(v(410, 0, 410), v(420, 15, 420))
				return core.spawn_tree_on_vmanip(vm, p, def), core.sha1(table.concat(vm:get_data(), ",")), core.sha1(table.concat(vm:get_param2_data(), ","))
			end)
		end
	end
	try("tree without seed", function() clear() return core.spawn_tree(v(415, 4, 415), { axiom = "FFFF", trunk = "probe:trunk", leaves = "probe:needles", angle = 0, iterations = 2, thin_branches = true }), core.get_node(v(415, 5, 415)) end)
	try("tree of nothing", core.spawn_tree, v(415, 4, 415))
	try("tree of text", core.spawn_tree, v(415, 4, 415), "FFF")
	try("tree too random", core.spawn_tree, v(415, 4, 415), { axiom = "F", random_level = 7000, trunk = "probe:trunk", leaves = "probe:needles" })
end

-- Ores and decorations. The map generator of this world makes nothing by itself, so these only show up when asked for.
local NOISE = { offset = 0, scale = 1, spread = v(20, 20, 20), seed = 77, octaves = 2, persist = 0.6 }
for i, def in ipairs({
	{ ore_type = "scatter", clust_scarcity = 200, clust_num_ores = 8, clust_size = 3 },
	{ ore_type = "scatter", clust_scarcity = 90, clust_num_ores = 3, clust_size = 2, y_min = 5, noise_params = NOISE, noise_threshold = 0.1, ore_param2 = 7 },
	{ ore_type = "sheet", column_height_min = 1, column_height_max = 4, column_midpoint_factor = 0.4, noise_params = NOISE, noise_threshold = 0.2 },
	{ ore_type = "puff", noise_params = NOISE, noise_threshold = 0.3, np_puff_top = { offset = 2, scale = 1, spread = v(9, 9, 9), seed = 1, octaves = 1, persist = 0.5 }, np_puff_bottom = NOISE },
	{ ore_type = "blob", clust_scarcity = 800, clust_size = 6, noise_params = NOISE, noise_threshold = 0 },
	{ ore_type = "vein", noise_params = NOISE, noise_threshold = 0.6, random_factor = 1 },
	{ ore_type = "stratum", clust_scarcity = 2, stratum_thickness = 2, y_min = 10, y_max = 20 },
	{ ore_type = "stratum", clust_scarcity = 1, noise_params = { offset = 8, scale = 5, spread = v(30, 30, 30), seed = 4, octaves = 2, persist = 0.5 }, np_stratum_thickness = NOISE },
}) do
	def.ore, def.wherein = pick({ "probe:gem", "probe:ember", "probe:lamp" }), i % 2 == 0 and { "probe:solid", "probe:moss" } or "probe:solid"
	core.register_ore(def)
end
for i, def in ipairs({
	{ deco_type = "simple", decoration = "probe:moss", fill_ratio = 0.05 },
	{ deco_type = "simple", decoration = { "probe:apple", "probe:moss" }, sidelen = 8, noise_params = NOISE, height = 2, height_max = 5, param2 = 3, param2_max = 9, y_min = 1 },
	{ deco_type = "simple", decoration = "probe:lamp", fill_ratio = 0.02, flags = "all_ceilings, force_placement", y_max = 40 },
	{ deco_type = "schematic", fill_ratio = 0.004, schematic = { size = v(3, 3, 3), data = {} }, flags = "place_center_x, place_center_z", rotation = "90", place_offset_y = 1 },
	{ deco_type = "lsystem", fill_ratio = 0.003, treedef = { axiom = "FFFFAF", rules_a = "[+FF][-FF]", angle = 40, iterations = 2, trunk = "probe:trunk", leaves = "probe:needles", trunk_type = "single", seed = 5 } },
	{ deco_type = "simple", decoration = "probe:gem", fill_ratio = 0.1, spawn_by = "probe:moss", num_spawn_by = 1, check_offset = 1, place_offset_y = -1, flags = "force_placement" },
}) do
	def.place_on = i % 2 == 0 and { "probe:solid" } or { "probe:solid", "probe:trunk" }
	if def.schematic then for k = 1, 27 do def.schematic.data[k] = { name = k % 3 == 0 and "probe:trunk" or "probe:needles", prob = k % 5 == 0 and 0 or 255, param2 = k } end end
	core.register_decoration(def)
end

local function strewn()
	local function result(vm) return core.sha1(table.concat(vm:get_data(), ",")), core.sha1(table.concat(vm:get_param2_data(), ",")) end
	clear()
	for i, lo in ipairs({ v(400, 0, 400), v(400, 0, 400), v(-512, -48, 704), v(416, 0, 416), v(1008, 0, 1008) }) do
		-- Hills, so that there is something to put things on and under.
		local function hills(size)
			local vm = VoxelManip()
			vm:initialize(lo, v(lo.x + size, lo.y + size, lo.z + size))
			local area = VoxelArea(vm:get_emerged_area())
			local data, solid, air = vm:get_data(), core.get_content_id("probe:solid"), core.get_content_id("air")
			for k in area:iterp(area.MinEdge, area.MaxEdge) do
				local p = area:position(k)
				data[k] = (p.y - lo.y < 14 + 6 * math.sin(p.x / 5) * math.cos(p.z / 7) and (p.x + p.y * 2 + p.z) % 11 > 1) and solid or air
			end
			vm:set_data(data)
			-- A new area is not empty in the real Luanti, but holds whatever was in memory.
			for k = 1, #data do data[k] = 0 end
			vm:set_light_data(data)
			vm:set_param2_data(data)
			return vm
		end
		try("ores " .. i, function() local vm = hills(63) core.generate_ores(vm) return result(vm) end)
		-- Always the same size, because Luanti's ores make room for their noise once and read past its end when an area is larger.
		try("ores part " .. i, function() local vm = hills(47) core.generate_ores(vm, v(lo.x + 5, lo.y + 1, lo.z + 3), v(lo.x + 36, lo.y + 32, lo.z + 34)) return result(vm) end)
		try("decorations " .. i, function() local vm = hills(63) core.generate_decorations(vm) return result(vm) end)
		try("decorations part " .. i, function() local vm = hills(47) core.generate_decorations(vm, v(lo.x + 16, lo.y + 1, lo.z + 16), v(lo.x + 31, lo.y + 40, lo.z + 31)) return result(vm) end)
		try("ores outside " .. i, function() core.generate_ores(hills(31), v(lo.x - 1, lo.y, lo.z), v(lo.x + 9, lo.y + 9, lo.z + 9)) end)
		try("decorations not square " .. i, function() core.generate_decorations(hills(31), v(lo.x, lo.y, lo.z), v(lo.x + 9, lo.y + 9, lo.z + 10)) end)
		try("decorations by biome " .. i, function() core.generate_decorations(hills(31), nil, nil, true) end)
	end
end

local function climate()
	for i = 1, 40 do
		local p = v(random(20000) - 10000, random(400) - 200, random(20000) - 10000)
		try("climate " .. i, function() return ("%.9g"):format(core.get_heat(p)), ("%.9g"):format(core.get_humidity(p)), core.get_biome_data(p) end)
		try("spawn level " .. i, core.get_spawn_level, p.x, p.z)
	end
	try("climate nowhere", core.get_heat, 5)
end

-- AreaStore ------------------------------------------------------------------------------------------------------------

local function areas()
	for round, kind in ipairs({ false, "LibSpatial", "nonsense" }) do
		local store = kind and AreaStore(kind) or AreaStore()
		local function spot() return v(random(200) - 100, random(200) - 100, random(200) - 100) end
		for i = 1, 60 do
			local a, b, id = spot(), spot(), random(4) == 1 and random(80) - 1 or nil
			try("area insert " .. round .. " " .. i, function() return store:insert_area(a, b, "data " .. i, id) end)
			if random(5) == 1 then
				local gone = random(40) - 1
				try("area remove " .. round .. " " .. i, function() return store:remove_area(gone) end)
			end
			local p, q, corners, data, overlap = spot(), spot(), random(2) == 1, random(2) == 1, random(2) == 1
			try("area at " .. round .. " " .. i, function() return store:get_areas_for_pos(p, corners, data), store:get_areas_for_pos(p), store:get_areas_for_pos(p, nil, true) end)
			try("areas in " .. round .. " " .. i, function() return store:get_areas_in_area(p, q, overlap, corners, data), store:get_areas_in_area(p, q) end)
			try("area " .. round .. " " .. i, function() return store:get_area(i), store:get_area(i, false), store:get_area(i, false, true), store:get_area(i, true, true) end)
		end
		if round == 1 then try("area text", function() return core.sha1(store:to_string()), #store:to_string() end) end
		try("area reserve", function() return store:reserve(100), store:set_cache_params({ enabled = true, block_radius = 16, limit = 100 }) end)
		try("area copy", function()
			local other = AreaStore()
			local ok, problem = other:from_string(store:to_string())
			return ok, problem, other:get_area(20, true, true), other:get_area(3, true, true)
		end)
	end
	local store = AreaStore()
	for i, s in ipairs({ "", "\0", "\0\0\1", "\9\0\0", "\0\0\0", "\0\0\1\0\1\0\2\0\3\0\4\0\5\0\6\0\2ab", "\0\0\1\0\1\0\2\0\3\0\4\0\5\0\6\0\2ab\0\0\0\9" }) do
		try("area from " .. i, function() return store:from_string(s) end)
	end
	try("area after", function() return store:get_areas_in_area(v(-10, -10, -10), v(10, 10, 10), true, true, true) end)
	try("area file", function()
		local file = core.get_worldpath() .. "/areas"
		return store:to_file(file), AreaStore():from_file(file)
	end)
	try("area no file", function() return AreaStore():from_file(core.get_worldpath() .. "/nope") end)
	try("area odd", function() return store:insert_area(v(1, 2), v(1, 2, 3), "x") end)
	try("area without text", function() return store:insert_area(v(1, 2, 3), v(1, 2, 3)) end)
	try("area text id", function() return store:insert_area(v(1, 2, 3), v(1, 2, 3), "", "12"), store:get_area("12", true, true), store:get_area({}) end)
end

-- Words ----------------------------------------------------------------------------------------------------------------

local function words()
	local S, PS = core.get_translator("probe")
	local other = core.get_translator("other")
	local lines = { "plain", S("Hello"), S("Hello @1", "you"), S("Hello @1 and @2", S("Hello"), "x@y"), S("Nobody knows @1", "this"), S("Two\nlines"), S("a=b"), S("100@@ sure"),
		other("Hello"), core.colorize("red", S("Hello")), "\27(T@probe)Hello", "\27(T@probe)Hello \27F1\27E and \27F2\27E\27E!", "\27", "\27(", "\27(T@probe", "\27x\27Ey", "\27(T@po)Good day\27E",
		"\27(T@po)Menu\27E", "\27(T@menu)Good day\27E", "\27(T@po)Fuzzy\27E", "\27(T@po)Escaped\27E", "\27(T@probe)@9\27E", S("Swap @1 @2", "a", "b"), S("Only English"), S("Continued") }
	for n = 0, 5 do
		lines[#lines + 1] = "\27(T@po@" .. n .. ")\27F" .. n .. "\27E apple\27E"
		lines[#lines + 1] = "\27(T@po@" .. n .. ")\27F" .. n .. "\27E apples\27E"
	end
	for _, n in ipairs({ "11", "21", "112", "1000002", "99999999999999999999912", "x", "-1", "" }) do lines[#lines + 1] = "\27(T@po@" .. n .. ")\27F" .. n .. "\27E apple\27E" end
	if PS then lines[#lines + 1] = PS("@1 pear", "@1 pears", 3, "3") end
	for _, code in ipairs({ "xx", "yy", "en", "nb", "", "zz" }) do
		for i, line in ipairs(lines) do try("translated " .. code .. " " .. i, core.get_translated_string, code, line) end
	end
	try("translated nothing", core.get_translated_string, "xx")
end

local function server()
	for _, uses in ipairs({ 0, 1, 2, 3, 7, 100, 130, 65535, 65536, 70000, -1, "20", "x" }) do
		for _, wear in ipairs({ 0, 1, 30000, 65000, 65535, 65536 }) do try("wear after " .. uses .. " " .. wear, core.get_tool_wear_after_use, uses, wear) end
		try("wear new " .. uses, core.get_tool_wear_after_use, uses)
	end
	try("status", function() return (core.get_server_status():gsub("uptime: [^|]*|", "uptime |"):gsub("lag: [%d.e-]*s", "lag")) end)
	for _, method in ipairs({ "deflate", "raw_deflate", "zstd", "noodle" }) do
		for i, s in ipairs({ "", "a", ("some text\0 "):rep(900) }) do
			try("pack " .. method .. " " .. i, function() return core.decompress(core.compress(s, method), method) == s end)
		end
		-- The same packed data for both servers.
		local packed = ({ zstd = "KLUv/QRYKQAAaGVsbG+jbZ+I", raw_deflate = "y0jNyclXyFGoKMjJz1EoTi1LLSoCAA==" })[method] or "eJzLSM3JyVfIUagoyMnPUShOLUstKgIATqYHpw=="
		packed = core.decode_base64(packed)
		for cut = 1, #packed do try("unpack part " .. method .. " " .. cut, core.decompress, packed:sub(1, cut), method) end
		try("unpack more " .. method, core.decompress, packed .. "and more", method)
		try("unpack twice " .. method, core.decompress, packed .. packed, method)
		try("unpack nothing " .. method, core.decompress, "", method)
		try("unpack nonsense " .. method, core.decompress, "nonsense", method)
	end
	try("lag", function() return core.get_server_max_lag() > 0 end)
	try("game", function()
		local info = core.get_game_info()
		return info.id, info.title, info.author
	end)
end

return function(done)
	core.emerge_area(LOW, v(447, 47, 447), function(_, _, left)
		if left > 0 then return end
		build()
		for _, part in ipairs({ boxes, rays, ways, plans, trees, strewn, climate, areas, words, server }) do part() end
		clear()
		done()
	end)
end
