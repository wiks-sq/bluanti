-- Several things that change in one step, near the players and far from them. It runs in the real Luanti and in bluanti.
-- Four or more changes make a server send whole blocks to players who are more than 5 nodes away, and what counts as a
-- change is up to Luanti. So most acts do something that may count, and then change one node 13 nodes from the dancer,
-- who hears of the node or gets its block.
--
-- What players are told between the start of one act and the next is compared message by message. A scene prepares
-- something: only what players know after it is compared.
local S, D = 64, 152 -- where singer and dancer stand along z, looking at each other
local singer, dancer
local acts, scenes, kinds = {}, {}, {}
local count = 0

local function at(z, x, y) return { x = x or 0, y = 56 + (y or 0), z = z } end
-- Never the same twice in a row.
local function node()
	count = count + 1
	return { name = count % 2 == 0 and "default:stone" or "default:cobble", param2 = count % 24 }
end
local function word()
	count = count + 1
	return "word " .. count
end
local function change(z, x, y) core.set_node(at(z, x, y), node()) end
local function probe() change(D - 13) end

-- Things that may count, done `n` times by `/burst KIND N` --------------------------------------------------------------

function kinds.node(i) change(S + 2, i) end
function kinds.node_far(i) change(S + 30, i) end
function kinds.swap(i) core.swap_node(at(S + 2, i), node()) end
function kinds.remove(i) core.remove_node(at(S + 2, i)) end
function kinds.again() change(S + 3, 1) end
function kinds.again_there() probe() end
function kinds.ignore(i) core.set_node(at(S + 2, i), { name = "ignore" }) end
function kinds.lamp(i) core.set_node(at(S + 4, i), { name = i % 2 == 0 and "default:meselamp" or "air" }) end
function kinds.level() core.add_node_level(at(S + 3, 1), 1) end
function kinds.meta() core.get_meta(at(S + 2, 5)):set_string("infotext", word()) end
function kinds.meta_there() core.get_meta(at(D - 14)):set_string("infotext", word()) end
function kinds.private() core.get_meta(at(S + 2, 5)):set_string("secret", word()) end
function kinds.mark() core.get_meta(at(S + 2, 5)):mark_as_private(word()) end
function kinds.table() core.get_meta(at(S + 2, 6)):from_table({ fields = { a = word() }, inventory = { main = { "default:dirt " .. count % 9 + 1, "" } } }) end
function kinds.slot(i) core.get_meta(at(S + 2, 7)):get_inventory():set_stack("main", i, "default:dirt " .. count % 9 + 1) end
function kinds.size(i) core.get_meta(at(S + 2, 7)):get_inventory():set_size("list" .. i, i) end
function kinds.timer() core.get_node_timer(at(S + 2, 7)):start(1000) end

local function manip(z)
	local vm = core.get_voxel_manip()
	local lo, hi = vm:read_from_map(at(z), at(z))
	local data = vm:get_data()
	count = count + 1
	data[VoxelArea:new({ MinEdge = lo, MaxEdge = hi }):indexp(at(z, 3, 2))] = core.get_content_id(count % 2 == 0 and "default:stone" or "default:cobble")
	vm:set_data(data)
	return vm
end
function kinds.manip() manip(S + 2):write_to_map() end
function kinds.manip_unlit() manip(S + 2):write_to_map(false) end
function kinds.manip_empty() core.get_voxel_manip():write_to_map() end
function kinds.light() core.fix_light(at(S), at(S)) end
function kinds.schematic()
	core.place_schematic(at(S + 2, 8), { size = { x = 1, y = 2, z = 1 }, data = { { name = "default:stone" }, { name = "default:cobble" } } }, "0", nil, true)
end
function kinds.tree()
	core.spawn_tree(at(S + 4, 10), { axiom = "FF", trunk = "default:tree", leaves = "default:leaves", angle = 30, iterations = 0, trunk_type = "single", seed = 3 })
end
-- Places that are not in memory.
function kinds.nowhere(i) core.set_node({ x = 3000 + i, y = 0, z = 0 }, node()) end
function kinds.swap_nowhere(i) core.swap_node({ x = 3000 + i, y = 0, z = 0 }, node()) end
function kinds.remove_nowhere(i) core.remove_node({ x = 3000 + i, y = 0, z = 0 }) end
function kinds.meta_nowhere(i) core.get_meta({ x = 3000 + i, y = 0, z = 0 }):set_string("a", "b") end
function kinds.light_nowhere(i) core.fix_light({ x = 3000 + i, y = 0, z = 0 }, { x = 3000 + i, y = 0, z = 0 }) end
function kinds.delete_nowhere(i) core.delete_area({ x = 3000 + 16 * i, y = 0, z = 0 }, { x = 3100 + 16 * i, y = 0, z = 0 }) end
-- What changes nothing.
function kinds.meta_same() core.get_meta(at(S + 2, 6)):set_string("same", "same") end
function kinds.meta_none() core.get_meta(at(S + 2, 9)):set_string("same", "") end
function kinds.table_none() core.get_meta(at(S + 2, 6)):from_table(nil) end
function kinds.slot_none() core.get_meta(at(S + 2, 7)):get_inventory():set_stack("main", 99, "default:dirt") end
function kinds.item_none() core.get_meta(at(S + 2, 7)):get_inventory():remove_item("main", "default:gold_lump") end
-- All in one call.
function acts.bulk(n)
	local list = {}
	for i = 1, n do list[i] = at(D - 13, i) end
	core.bulk_set_node(list, node())
end

-- Distances ------------------------------------------------------------------------------------------------------------

-- 30 nodes from the dancer, and a little more.
function acts.thirty() change(D - 30) change(D - 30, 1) end
function acts.five()
	change(D - 5)
	change(D - 5, 1)
	change(D - 5, 0, 1)
	core.remove_node(at(D - 6))
	core.swap_node(at(D - 3, 4), node())
	core.swap_node(at(D - 4, 3), node())
end
-- 100.12 and 101 nodes from the singer.
function acts.hundred() core.get_meta(at(S + 100, 0, 5)):set_string("infotext", word()) end
function acts.hundred_and_one() core.get_meta(at(S + 101)):set_string("infotext", word()) end
-- Somebody moves in the same step: what counts is where they are at its end.
function acts.come()
	core.after(0, function()
		dancer:set_pos(at(D - 6))
		change(D - 35)
	end)
end
function acts.go()
	core.after(0, function()
		change(D - 35)
		dancer:set_pos(at(D))
	end)
end
function acts.many(n)
	for i = 1, n do
		local z = D - 2 - i % 40
		if i % 3 == 0 then core.remove_node(at(z, i % 7)) else change(z, i % 7) end
		if i % 5 == 0 then core.get_meta(at(z, i % 7)):set_int("n", count) end
	end
end

-- Metadata -------------------------------------------------------------------------------------------------------------

-- Luanti puts the nodes in order, by x, y and z.
function acts.order()
	for _, p in ipairs({ at(S + 9, 2), at(S + 5, -3), at(S + 7, 2, 1), at(S + 6, 2, 1), at(S + 9, -3), at(S + 1, 14), at(S + 7, 2) }) do
		core.get_meta(p):set_string("infotext", word())
	end
end
function acts.lost()
	local meta = core.get_meta(at(S + 6, 4))
	meta:set_string("infotext", word())
	change(S + 6, 4)
end
function acts.kept()
	core.get_meta(at(S + 6, 4)):set_string("infotext", word())
	core.swap_node(at(S + 6, 4), node())
end
function acts.cleared()
	core.get_meta(at(S + 6, 4)):set_string("infotext", "")
end
function acts.lists() core.get_meta(at(S + 6, 5)):get_inventory():set_size("main", 2) end
-- The last list goes, and the client is told that there is nothing left.
function acts.no_lists()
	core.get_meta(at(S + 6, 5)):get_inventory():set_size("main", 0)
	core.chat_send_all("nodes with metadata: " .. #core.find_nodes_with_meta(at(S + 6, 5), at(S + 6, 5)))
end
-- A block that changes is not lacking before the step ends, so there is nothing to send.
function acts.ask()
	manip(S + 2):write_to_map()
	core.chat_send_all("sent " .. tostring(singer:send_mapblock({ x = 0, y = 3, z = 4 })) .. " " .. tostring(singer:send_mapblock({ x = 0, y = 3, z = 90 })))
	change(S + 2, 1)
end

-- Loading and generating. What mods change inside a new chunk right away counts for nothing ----------------------------

-- Blocks that somebody asks for count one by one, also when they were in memory. These are too far away to be seen.
function acts.emerged(n)
	local lo, hi = { x = 112, y = 112, z = 48 }, { x = 112, y = 112, z = 32 + 16 * n }
	core.load_area(lo, hi)
	core.after(0.2, function()
		core.emerge_area(lo, hi, function(_, _, left)
			if left == 0 then probe() end
		end)
	end)
end
local wish
local chunks = 0
core.register_on_generated(function(lo, hi)
	if not wish or lo.x < 1500 then return end
	for i = 1, wish.inside do
		core.set_node({ x = lo.x + i, y = lo.y, z = lo.z }, node())
		core.get_meta({ x = lo.x + i, y = lo.y, z = lo.z }):set_string("a", word())
		core.fix_light({ x = lo.x + 40, y = lo.y + 40, z = lo.z + 40 }, { x = lo.x + 40, y = lo.y + 40, z = lo.z + 40 })
	end
	for i = 1, wish.outside do change(S + 2, i) end
	probe()
	wish = nil
	core.chat_send_all("generated " .. core.pos_to_string(lo))
end)
local function generate(inside, outside)
	wish = { inside = inside, outside = outside }
	chunks = chunks + 1
	local place = { x = 2000 + 160 * chunks, y = 2000, z = 0 }
	core.emerge_area(place, place)
end
function acts.generate_inside(n) generate(n, 0) end
function acts.generate_outside(n) generate(0, n) end

-- Players who do it themselves -----------------------------------------------------------------------------------------

local function told() probe() end
core.register_node("burst:box", { description = "Box", tiles = { "box.png" }, groups = { oddly_breakable_by_hand = 3 },
	on_construct = function(pos) core.get_meta(pos):get_inventory():set_size("main", 4) end,
	on_metadata_inventory_move = told, on_metadata_inventory_put = told, on_metadata_inventory_take = told })
-- Only names an act that the script does.
function acts.by_hand() end

-- Liquids ---------------------------------------------------------------------------------------------------------------

-- Not the water of the game, because another mod plays sounds for that whenever it likes.
for _, kind in ipairs({ "source", "flowing" }) do
	core.register_node("burst:sap_" .. kind, { description = "Sap", tiles = { "sap.png" }, special_tiles = { "sap.png", "sap.png" },
		drawtype = kind == "source" and "liquid" or "flowingliquid", paramtype = "light",
		paramtype2 = kind == "flowing" and "flowingliquid" or "none", walkable = false, buildable_to = true,
		liquidtype = kind, liquid_alternative_source = "burst:sap_source", liquid_alternative_flowing = "burst:sap_flowing",
		liquid_viscosity = 1, liquid_range = 3, liquid_renewable = false })
end
-- Falls when the sap under it goes.
core.register_node("burst:boat", { description = "Boat", tiles = { "boat.png" }, groups = { falling_node = 1, float = 1 } })
-- The two servers do not begin their rounds at the same moment. So each round is an act of its own, and what is done in
-- this scene happens between two rounds. Water that flowed before the basin was there does not matter.
local basin, next_act = false, nil
core.register_on_liquid_transformed(function(places)
	if basin and #places > 0 then core.chat_send_all("act round, " .. #places .. " nodes") end
	if next_act then core.after(0.3, next_act) end
	next_act = nil
end)
local function between_rounds(name, f)
	scenes[name] = function()
		next_act = function()
			core.chat_send_all("act " .. name)
			f()
		end
	end
end
between_rounds("sap", function() core.set_node(at(D - 8, 8, 1), { name = "burst:sap_source" }) end)
between_rounds("boat", function() core.set_node(at(D - 7, 9, 2), { name = "burst:boat" }) end)
between_rounds("dry", function() core.remove_node(at(D - 8, 8, 1)) end)

-- Scenes ---------------------------------------------------------------------------------------------------------------

-- A client may say where it was right after a server has moved it, and gets the blocks that are seen from there. So
-- players turn, go to their places and see something change one after the other: then they have all of those already.
function scenes.turn()
	singer, dancer = core.get_player_by_name("singer"), core.get_player_by_name("dancer")
	singer:set_look_horizontal(0)
	singer:set_look_vertical(0)
	dancer:set_look_horizontal(math.pi)
	dancer:set_look_vertical(0)
end
function scenes.stand()
	singer:set_pos(at(S))
	dancer:set_pos(at(D))
end
function scenes.build()
	-- Which blocks happen to be in memory is not the same in both servers.
	core.load_area(at(S, -16, -16), at(S + 110, 16, 16))
	-- Clients do not get blocks of air that are far away, so there is something everywhere.
	for z = S, S + 110, 2 do
		for _, x in ipairs({ -3, 9 }) do core.set_node(at(z, x, -1), { name = "default:stone" }) end
	end
	core.set_node(at(S + 3, 1), { name = "default:snow" })
	-- Metadata with nothing in it would go at once, together with what is private.
	local meta = core.get_meta(at(S + 2, 5))
	meta:set_string("secret", "no")
	meta:mark_as_private("secret")
	core.get_meta(at(S + 2, 6)):set_string("same", "same")
	core.get_meta(at(S + 2, 7)):get_inventory():set_size("main", 5)
	for _, p in ipairs({ singer, dancer }) do
		p:get_inventory():set_list("main", { "default:chest 9", "default:chest_locked 9", "default:dirt 90", "default:furnace 9" })
	end
end
-- The singer comes to 15 nodes from the dancer and looks the same way as before. Fog hides the end of the world: trees
-- behind it would look different in every world that Luanti makes.
function scenes.closer()
	singer:set_sky({ fog = { fog_distance = 48 } })
	singer:set_pos(at(D - 15))
end
-- Whoever joins later sees the world without the fog.
function scenes.home() singer:set_pos(at(S)) end
function scenes.basin()
	basin = true
	for x = 5, 11 do for z = D - 11, D - 5 do
		core.set_node(at(z, x), { name = "default:stone" })
		local wall = x == 5 or x == 11 or z == D - 11 or z == D - 5
		core.set_node(at(z, x, 1), { name = wall and "default:stone" or "air" })
		core.remove_node(at(z, x, 2))
	end end
	-- These have to come after the act that changes nodes everywhere.
	core.set_node(at(D - 3, 2), { name = "burst:box" })
	core.set_node(at(D - 3, 3), { name = "burst:box" })
end

core.register_chatcommand("burst", { func = function(name, param)
	local what, n = param:match("^(%S+) ?(%d*)$")
	n = tonumber(n) or 1
	if scenes[what] then
		core.chat_send_all("scene " .. param)
		scenes[what]()
		return
	end
	core.chat_send_all("act " .. param)
	if acts[what] then return acts[what](n) end
	if not kinds[what] then return false, "no such act: " .. what end
	for i = 1, n do kinds[what](i) end
	probe()
end })
