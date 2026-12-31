local out, try = assert(loadfile(core.get_modpath("probe") .. "/in_state.lua"))()
local function v(x, y, z) return vector.new(x, y, z) end

try("no chunk", function() return core.vmanip, core.get_node(v(0, 0, 0)), core.get_node_or_nil(v(0, 0, 0)), core.get_mapgen_object("voxelmanip") end)
try("no chunk to change", function() return core.set_node(v(0, 0, 0), { name = "probe:solid" }) end)
try("no chunk to search", function() return core.find_nodes_in_area(v(0, 0, 0), v(3, 3, 3), "air"), core.find_node_near(v(0, 0, 0), 2, "air") end)
try("mapgen", function() return core.get_mapgen_params(), core.get_mapgen_setting("mg_name"), core.get_mapgen_edges() end)
try("seed", function() return core.get_seed(), core.get_seed(5), core.get_seed(-7) end)
try("noise of settings", function() return core.get_noiseparams("probe_np"), core.get_mapgen_setting_noiseparams("mgv7_np_terrain_base") end)
try("biomes", function() return core.get_biome_name(core.get_biome_id("probe:biome")), core.get_heat(v(5, 6, 7)), core.get_humidity(v(5, 6, 7)), core.get_biome_data(v(5, 6, 7)) end)
try("notify", core.get_gen_notify)

local loaded = 0
core.register_on_mods_loaded(function() loaded = loaded + 1 end)

local function digest(vm)
	return core.sha1(table.concat(vm:get_data(), ",")), core.sha1(table.concat(vm:get_light_data(), ",")), core.sha1(table.concat(vm:get_param2_data(), ","))
end
local function count(list)
	local parts = {}
	for i, p in ipairs(list) do parts[i] = p.x .. "," .. p.y .. "," .. p.z end
	return #list, core.sha1(table.concat(parts, ";"))
end

core.register_on_generated(function(vm, lo, hi, seed)
	-- Only one place, so that the rest of the probe sees the world it knows.
	if not (lo.x <= 2000 and hi.x >= 2000 and lo.y <= 8 and hi.y >= 8 and lo.z <= 2000 and hi.z >= 2000) then return end
	local at = v(2000, 8, 2000)
	try("loaded", function() return loaded end)
	try("chunk", function() return lo, hi, seed, vm == core.vmanip end)
	try("area", function() return vm:get_emerged_area() end)
	try("same manip", function() local other, a, b = core.get_mapgen_object("voxelmanip") return other ~= nil, a, b end)
	try("before", digest, vm)
	try("no map", function() return vm:read_from_map(lo, hi) end)
	try("no writing", function() return vm:write_to_map() end)
	for i = 0, 40 do
		local p = v(1990 + i % 9, 3 + i % 5, 1990 + i % 7)
		try("set " .. i, core.set_node, p, { name = ({ "probe:solid", "probe:glass", "probe:snow", "probe:old_glass", "probe:nobody" })[i % 5 + 1], param2 = i })
		try("get " .. i, core.get_node, p)
	end
	try("bulk", function() return core.bulk_set_node({ v(2010, 3, 2010), v(2011, 3, 2010), v(9999, 3, 2010) }, { name = "probe:lamp" }), core.get_node(v(2011, 3, 2010)) end)
	try("swap", function() return core.swap_node(at, { name = "probe:snow", param2 = 7 }), core.get_node(at) end)
	try("remove", function() return core.remove_node(v(2010, 3, 2010)), core.get_node(v(2010, 3, 2010)) end)
	try("level", function() return core.get_node_level(at), core.get_node_max_level(at), core.set_node_level(at, 20), core.add_node_level(at, 3) end)
	try("after level", core.get_node, at)
	try("outside", function() return core.get_node(v(9999, 0, 0)), core.get_node_or_nil(v(9999, 0, 0)), core.set_node(v(9999, 0, 0), { name = "probe:solid" }) end)
	try("on the edge", function() return core.get_node_or_nil(v(lo.x - 16, lo.y - 16, lo.z - 16)), core.get_node_or_nil(v(lo.x - 17, lo.y, lo.z)) end)
	try("near", function() return core.find_node_near(at, 9, { "probe:solid" }), core.find_node_near(at, 3, "probe:snow", true), core.find_node_near(at, 2, "probe:gem") end)
	for _, names in ipairs({ "probe:solid", { "probe:glass", "group:hard" }, { "probe:glass", "probe:glass", "probe:snow" }, {}, "probe:nobody" }) do
		try("found", function() return count((core.find_nodes_in_area(v(1980, 0, 1980), v(2020, 20, 2020), names))) end)
		try("counts", function() return select(2, core.find_nodes_in_area(v(1980, 0, 1980), v(2020, 20, 2020), names)) end)
		try("grouped", function() return core.find_nodes_in_area(v(1980, 0, 1980), v(2020, 20, 2020), names, true) end)
		try("under air", function() return count(core.find_nodes_in_area_under_air(v(1980, 0, 1980), v(2020, 20, 2020), names)) end)
	end
	try("found outside", function() return count((core.find_nodes_in_area(v(lo.x - 40, 0, 1980), v(lo.x + 2, 3, 1981), "air"))) end)
	try("tree", function()
		return core.spawn_tree(v(2030, 4, 2030), { axiom = "FFF[+F][-F]", trunk = "probe:trunk", leaves = "probe:needles", angle = 30, iterations = 2, random_level = 0,
			trunk_type = "single", thin_branches = true, seed = 5 })
	end)
	try("tree on manip", function()
		return core.spawn_tree_on_vmanip(vm, v(2020, 4, 2030), { axiom = "FFFF", trunk = "probe:trunk", leaves = "probe:needles", angle = 30, iterations = 2, random_level = 0,
			trunk_type = "single", thin_branches = true, seed = 5 })
	end)
	try("schematic", function()
		return core.place_schematic_on_vmanip(vm, v(2025, 6, 2005), { size = v(2, 1, 2), data = { { name = "probe:solid" }, { name = "probe:glass", param2 = 3 }, { name = "air", prob = 0 },
			{ name = "probe:lamp" } } }, "90", nil, true)
	end)
	-- In a small part: for a whole chunk the ores of finding.lua take the real Luanti a minute.
	try("ores", core.generate_ores, vm, v(2000, 0, 2000), v(2015, 15, 2015))
	try("light", function() return vm:set_lighting({ day = 3, night = 1 }, v(2000, 0, 2000), v(2005, 5, 2005)), vm:calc_lighting(), vm:update_liquids() end)
	try("maps", function() return core.get_mapgen_object("heightmap"), core.get_mapgen_object("biomemap"), core.get_mapgen_object("gennotify") end)
	try("notes", function() return core.save_gen_notify("probe:note", { a = 1, 2, "three" }), core.save_gen_notify("probe:unasked", 1), core.save_gen_notify("probe:note", "newer") end)
	try("a copy of the manip", function() core.ipc_set("probe:manip", vm) end)
	try("after", digest, vm)
	core.ipc_set("probe:chunk", table.concat(out, "\n"))
end)
core.ipc_set("probe:started", INIT)
core.register_on_shutdown(function() core.safe_file_write(core.get_worldpath() .. "/mapgen_end.txt", "ended") end)
