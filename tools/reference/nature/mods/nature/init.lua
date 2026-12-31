-- What nodes do by themselves, in the real Luanti and in bluanti: liquids, falling nodes, active and loading block
-- modifiers. Everything is written to probe.txt in the world folder; ./dev api compares the two.
local out = {}
local function note(what, ...)
	local parts = {}
	for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
	out[#out + 1] = what .. " -> " .. table.concat(parts, " ")
end

-- The same numbers everywhere.
local state = 7
local function random(n)
	state = (state * 1103515245 + 12345) % 2147483648
	return math.floor(state / 65536) % n + 1
end
local function pick(list) return list[random(#list)] end
local function v(x, y, z) return { x = x, y = y, z = z } end
local function at(p) return p.x .. "," .. p.y .. "," .. p.z end
local function node(n) return n.name .. "/" .. n.param1 .. "/" .. n.param2 end

-- Nodes --------------------------------------------------------------------------------------------------------------

local function liquid(name, def)
	local source, flowing = "nature:" .. name, "nature:" .. name .. "_flowing"
	for _, kind in ipairs({ "source", "flowing" }) do
		local d = table.copy(def)
		d.drawtype, d.liquidtype = kind == "source" and "liquid" or "flowingliquid", kind
		d.paramtype, d.paramtype2 = "light", kind == "flowing" and "flowingliquid" or nil
		d.liquid_alternative_source, d.liquid_alternative_flowing = source, flowing
		d.walkable, d.buildable_to = false, true
		core.register_node(kind == "source" and source or flowing, d)
	end
end
liquid("water", { liquid_viscosity = 1, sunlight_propagates = true })
liquid("river", { liquid_viscosity = 1, liquid_renewable = false, liquid_range = 2 })
liquid("lava", { liquid_viscosity = 7, liquid_renewable = false, light_source = 13 })
liquid("honey", { liquid_viscosity = 3, liquid_range = 5 })
liquid("still", { liquid_range = 0 })
liquid("odd", { liquid_viscosity = 250, liquid_range = 12 })
core.register_node("nature:stone", {})
core.register_node("nature:glass", { paramtype = "light", sunlight_propagates = true })
core.register_node("nature:plant", { paramtype = "light", floodable = true, walkable = false })
local floods = {}
for _, kind in ipairs({ { "yields", false }, { "stays", true }, { "silent", "nothing" } }) do
	local answer = kind[2]
	core.register_node("nature:" .. kind[1], { paramtype = "light", floodable = true, paramtype2 = "facedir", on_flood = function(pos, old, new)
		floods[#floods + 1] = at(pos) .. " " .. node(old) .. " " .. node(new)
		if answer ~= "nothing" then return answer end
	end })
end
core.register_node("nature:digs", { floodable = true, on_flood = function(pos) core.remove_node(vector.offset(pos, 0, -1, 0)) end })
core.register_node("nature:sand", { groups = { falling_node = 1 } })
core.register_node("nature:floats", { groups = { falling_node = 1, float = 1 } })
core.register_node("nature:raft", { groups = { float = 1 } })

-- Steps --------------------------------------------------------------------------------------------------------------

local on_step
local steps = {}
core.register_globalstep(function(dtime)
	steps[#steps + 1] = ("%.9g"):format(dtime)
	if on_step then on_step(dtime) end
end)
local moved = 0
-- How many steps it takes until blocks wake up is not the same every time, so rounds in which nothing moves do not count then.
local waiting = false
core.register_on_liquid_transformed(function(places, nodes)
	if waiting and #places == 0 then return end
	local parts = {}
	for i, p in ipairs(places) do parts[i] = at(p) .. " " .. node(nodes[i]) end
	moved = #places
	note("round", #places, #nodes, core.sha1(table.concat(parts, ";")), parts[1], parts[#parts])
	-- For looking into differences.
	if core.settings:get_bool("nature_in_full") and #out < 3000 then note("all", table.concat(parts, "; ")) end
end)

local function region(lo, hi)
	local vm = core.get_voxel_manip(lo, hi)
	-- Names, because numbers depend on the order in which a hash table hands out definitions.
	local kinds, nodes = {}, vm:get_data()
	for i, id in ipairs(nodes) do
		local name = core.get_name_from_content_id(id)
		kinds[name] = (kinds[name] or 0) + 1
		nodes[i] = name
	end
	local list = {}
	for name, n in pairs(kinds) do list[#list + 1] = name .. " " .. n end
	table.sort(list)
	return core.sha1(table.concat(nodes, ",")), core.sha1(table.concat(vm:get_light_data(), ",")),
		core.sha1(table.concat(vm:get_param2_data(), ",")), table.concat(list, ", ")
end
-- Goes on when no liquid has moved for some steps.
local function rest(what, lo, hi, done, patience)
	local quiet, taken = 0, 0
	on_step = function()
		taken = taken + 1
		if moved == 0 then quiet = quiet + 1 else quiet, moved = 0, 0 end
		if #floods > 0 then
			note("floods", #floods, core.sha1(table.concat(floods, ";")), floods[1])
			floods = {}
		end
		if quiet < (patience or 6) and taken < 900 then return end
		on_step = nil
		note(what, taken, region(lo, hi))
		done()
	end
end

-- One after the other, each called with a function for going on.
local function in_order(list, done)
	local i = 0
	local function go()
		i = i + 1
		if list[i] then list[i](go) else done() end
	end
	go()
end

-- Liquids ------------------------------------------------------------------------------------------------------------

local LIQUIDS = { "water", "river", "lava", "honey", "still", "odd" }
local IN_THE_WAY = { "nature:stone", "nature:stone", "nature:stone", "nature:glass", "nature:plant", "nature:yields", "nature:stays", "nature:silent", "nature:digs" }
local lists = {}
-- A box of random nodes with liquids in it. It crosses the borders of blocks.
local function landscape(number)
	local base = v(20 + 40 * number, 20, 20)
	local lo, hi = vector.offset(base, 0, 0, 0), vector.offset(base, 23, 22, 23)
	local kinds = number <= #LIQUIDS and { LIQUIDS[number] } or { pick(LIQUIDS), pick(LIQUIDS) }
	local density = 1 + number % 4
	local sources = {}
	lists[#lists + 1] = function(done)
		note("landscape", number, table.concat(kinds, " "))
		for x = lo.x, hi.x do for z = lo.z, hi.z do for y = lo.y, hi.y do
			local edge = x == lo.x or x == hi.x or z == lo.z or z == hi.z or y == lo.y
			if edge then core.swap_node(v(x, y, z), { name = "nature:stone" })
			elseif random(10) <= density then core.swap_node(v(x, y, z), { name = pick(IN_THE_WAY), param2 = random(4) - 1 }) end
		end end end
		for i = 1, 4 do
			local p = v(lo.x + random(22), lo.y + 8 + random(12), lo.z + random(22))
			sources[i] = p
			core.set_node(p, { name = "nature:" .. pick(kinds) })
		end
		rest("poured", lo, hi, done)
	end
	lists[#lists + 1] = function(done)
		-- Holes and walls while it stands.
		for _ = 1, 60 do
			local p = v(lo.x + random(22), lo.y + random(20), lo.z + random(22))
			if random(3) == 1 then core.set_node(p, { name = "nature:stone" }) else core.remove_node(p) end
		end
		rest("changed", lo, hi, done)
	end
	lists[#lists + 1] = function(done)
		for i = 1, 3 do core.remove_node(sources[i]) end
		rest("drained", lo, hi, done)
	end
	lists[#lists + 1] = function(done)
		-- Through a VoxelManip nothing flows until it is asked to.
		local vm = core.get_voxel_manip(lo, hi)
		local a, b = vm:get_emerged_area()
		local area, data = VoxelArea(a, b), vm:get_data()
		for _ = 1, 30 do data[area:index(lo.x + random(22), lo.y + random(20), lo.z + random(22))] = core.get_content_id("nature:" .. pick(kinds)) end
		vm:set_data(data)
		vm:write_to_map()
		vm:update_liquids()
		rest("written", lo, hi, done)
	end
	lists[#lists + 1] = function(done)
		-- Few nodes a round.
		core.settings:set("liquid_loop_max", "37")
		for _ = 1, 5 do core.set_node(v(lo.x + random(22), hi.y - 1, lo.z + random(22)), { name = "nature:" .. pick(kinds) }) end
		core.transforming_liquid_add(v(lo.x + 5, lo.y + 5, lo.z + 5))
		rest("little by little", lo, hi, function()
			core.settings:set("liquid_loop_max", "100000")
			rest("the rest", lo, hi, done)
		end, 80)
	end
end
for number = 1, 12 do landscape(number) end

-- Falling ------------------------------------------------------------------------------------------------------------

local function falling(done)
	local lo, hi = v(20, 60, 20), v(43, 82, 43)
	for x = lo.x, hi.x do for z = lo.z, hi.z do
		core.swap_node(v(x, lo.y, z), { name = "nature:stone" })
		if x == lo.x or x == hi.x or z == lo.z or z == hi.z then for y = lo.y + 1, lo.y + 6 do core.swap_node(v(x, y, z), { name = "nature:stone" }) end end
	end end
	core.set_node(v(30, 63, 30), { name = "nature:water" })
	for i = 1, 25 do
		local x, z = lo.x + random(22), lo.z + random(22)
		for y = 1, random(3) do core.swap_node(v(x, lo.y + 8 + y + i % 4, z), { name = pick({ "nature:sand", "nature:floats" }) }) end
		core.check_for_falling(v(x, lo.y + 9 + i % 4, z))
	end
	local taken = 0
	on_step = function()
		taken = taken + 1
		if taken % 20 == 0 then
			local found = {}
			for _, o in ipairs(core.get_objects_in_area(lo, hi)) do
				local p, e = o:get_pos(), o:get_luaentity()
				found[#found + 1] = ("%s %s %.9g %.9g %.9g"):format(e.name, e.node and e.node.name or e.itemstring or "", p.x, p.y, p.z)
			end
			table.sort(found)
			note("falling", #found, table.concat(found, "; "))
		end
		if taken < 3000 and (taken < 100 or #core.get_objects_in_area(lo, hi) > 0) then return end
		on_step, moved = nil, 0
		note("fallen", taken, region(lo, hi))
		done()
	end
end

-- Modifiers ----------------------------------------------------------------------------------------------------------

-- Which modifiers with a chance of 1 acted on which nodes, and how often each acted.
local calls, tallies = {}, {}
local function abm(name, def)
	def.label, def.interval, def.chance = name, def.interval or 0.1, def.chance or 1
	def.action = function(pos, n, here, around)
		tallies[name] = (tallies[name] or 0) + 1
		if def.chance == 1 then calls[name .. " " .. at(pos) .. " " .. node(n) .. " " .. here .. " " .. around] = true end
		if def.becomes then core.swap_node(pos, { name = def.becomes }) end
	end
	core.register_abm(def)
end
core.register_node("nature:seed", { paramtype2 = "facedir", groups = { grows = 1 } })
core.register_node("nature:sprout", { groups = { grows = 1 } })
core.register_node("nature:rock", {})
core.register_node("nature:moss", {})
core.register_node("nature:dust", {})
core.register_node("nature:grain", {})
core.register_alias("nature:old_seed", "nature:seed")
abm("near", { nodenames = { "nature:seed" }, neighbors = { "nature:moss" }, becomes = "nature:sprout" })
abm("alone", { nodenames = "nature:rock", without_neighbors = { "nature:moss", "group:grows" } })
abm("both", { nodenames = { "group:grows", "nature:rock" }, neighbors = { "nature:rock" }, without_neighbors = { "nature:sprout" } })
abm("alias", { nodenames = { "nature:old_seed", "no:such" } })
abm("low", { nodenames = { "nature:rock", "nature:seed" }, min_y = 105, max_y = 113 })
abm("nothing near", { nodenames = { "nature:rock" }, neighbors = { "no:such" } })
abm("rare", { nodenames = { "nature:dust" }, chance = 50 })
abm("rarer", { nodenames = { "nature:dust", "nature:grain" }, chance = 900 })
abm("half", { nodenames = { "nature:grain" }, chance = 2 })
abm("slow", { nodenames = { "nature:grain" }, chance = 7, interval = 0.5 })
core.register_entity("nature:thing", { initial_properties = { physical = false, static_save = true } })

local function modifiers(done)
	local lo, hi = v(0, 96, 0), v(47, 127, 47)
	local vm = core.get_voxel_manip(lo, hi)
	local a, b = vm:get_emerged_area()
	local area, data = VoxelArea(a, b), vm:get_data()
	local id = core.get_content_id
	local kinds = { id("nature:seed"), id("nature:rock"), id("nature:rock"), id("nature:moss"), id("nature:stone") }
	local dust, grain = id("nature:dust"), id("nature:grain")
	for i in area:iterp(lo, hi) do
		local p = area:position(i)
		if p.x < 24 then if random(6) == 1 then data[i] = pick(kinds) end
		elseif p.x >= 32 then data[i] = p.y < 112 and dust or grain end
	end
	vm:set_data(data)
	vm:write_to_map()
	for i = 1, 7 do core.add_entity(v(3 * i, 100 + i, 5 + 4 * i), "nature:thing") end
	note("before modifiers", region(lo, hi))
	local seconds, began = 0, false
	-- The first round can start any time.
	on_step = function(dtime)
		seconds = seconds + dtime
		if not began then
			if seconds < 1 then return end
			-- Which modifier comes first is up to dice. By now those that change nodes are done.
			began, seconds, tallies, calls = true, 0, {}, {}
			return
		end
		if seconds < 8 then return end
		on_step = nil
		local list = {}
		for call in pairs(calls) do list[#list + 1] = call end
		table.sort(list)
		note("modifiers", #list, core.sha1(table.concat(list, ";")), region(lo, hi))
		for i = 1, #list, core.settings:get_bool("nature_in_full") and 1 or 40 do note("call", list[i]) end
		-- Expected calls: nodes, times rounds, by the chance. Rounds come at most every 0.1 s, or once a step when steps are longer.
		local nodes, rounds = 16 * 16 * 48, 8 / 0.1
		for _, t in ipairs({ { "rare", nodes / 50 }, { "rarer", 2 * nodes / 900 }, { "half", nodes / 2 }, { "slow", nodes / 7 / 5 } }) do
			local rate = (tallies[t[1]] or 0) / rounds / t[2]
			note("rate of " .. t[1], rate > 0.9 and rate < 1.1 and "as it should be" or rate)
		end
		done()
	end
end

-- Loading block modifiers.
local woken = {}
local function lbm(name, def)
	def.name = name
	if def.bulk then
		def.bulk = nil
		def.bulk_action = function(list, away)
			local parts = {}
			for i, p in ipairs(list) do parts[i] = at(p) end
			-- They come in the order of a C++ hash table.
			table.sort(parts)
			woken[#woken + 1] = name .. " " .. #list .. " " .. core.sha1(table.concat(parts, ";")) .. " " .. tostring(away and away >= 0)
		end
	else
		def.action = function(pos, n, away)
			woken[#woken + 1] = name .. " " .. at(pos) .. " " .. node(n) .. " " .. tostring(away and away >= 0)
			if def.becomes and pos.x <= 4 then core.swap_node(pos, { name = def.becomes }) end
		end
	end
	core.register_lbm(def)
end
core.register_node("nature:clock", {})
core.register_node("nature:bell", {})
core.register_node("nature:rung", {})
lbm("nature:always", { nodenames = { "nature:clock" }, run_at_every_load = true })
lbm(":nature:many", { nodenames = { "nature:clock", "nature:bell" }, run_at_every_load = true, bulk = true })
lbm("nature:once", { nodenames = { "nature:clock" } })
-- New ones run before those that always run. Within both groups the order is that of a C++ hash table.
lbm("nature:rings", { nodenames = { "nature:bell" }, becomes = "nature:rung" })
lbm("nature:after", { nodenames = { "nature:bell", "nature:rung" }, run_at_every_load = true })
lbm("nature:unknown", { nodenames = { "nature:gone" }, run_at_every_load = true })

local FAR = v(8, 200, 8)
local function wait_for(status, done)
	local tries = 0
	on_step = function()
		tries = tries + 1
		if core.compare_block_status(FAR, "active") ~= status and tries < 500 then return end
		on_step = nil
		done()
	end
end
local function waking(done)
	waiting = true
	core.emerge_area(FAR, FAR, function(_, _, left)
		if left > 0 then return end
		for i = 1, 6 do core.swap_node(v(i, 194 + i, 3), { name = "nature:clock" }) end
		for i = 1, 5 do core.swap_node(v(2 * i, 199, 7), { name = "nature:bell" }) end
		local round = 0
		local function again()
			round = round + 1
			if round > 3 then return done() end
			core.forceload_block(FAR, true, -1)
			wait_for(true, function()
				-- The kinds of nodes come in the order of a hash table.
				table.sort(woken)
				for _, line in ipairs(woken) do note("woken " .. round, line) end
				woken = {}
				core.forceload_free_block(FAR, true)
				wait_for(false, again)
			end)
		end
		again()
	end)
end

-- All ----------------------------------------------------------------------------------------------------------------

core.after(0, function()
	local LOW, HIGH = v(-16, 0, -16), v(560, 143, 63)
	core.emerge_area(LOW, HIGH, function(_, _, left)
		if left > 0 then return end
		for x = 0, 2 do for y = 3, 7 do for z = 0, 2 do core.forceload_block(v(x * 16, y * 16, z * 16), true, -1) end end end
		local tries = 0
		on_step = function()
			tries = tries + 1
			if (not core.compare_block_status(v(40, 120, 40), "active") or not core.compare_block_status(v(5, 50, 5), "active")) and tries < 500 then return end
			on_step = nil
			-- bluanti repeats the steps that the real Luanti took, from the next one on.
			core.settings:set("replay_steps", core.get_worldpath() .. "/steps.txt")
			core.after(0, function()
				steps, out = {}, {}
				lists[#lists + 1], lists[#lists + 2], lists[#lists + 3] = falling, modifiers, waking
				in_order(lists, function()
					core.settings:set("replay_steps", "")
					core.safe_file_write(core.get_worldpath() .. "/steps.txt", table.concat(steps, "\n") .. "\n")
					core.safe_file_write(core.get_worldpath() .. "/problems.txt", "\n")
					assert(core.safe_file_write(core.get_worldpath() .. "/probe.txt", table.concat(out, "\n") .. "\n"))
					core.request_shutdown()
				end)
			end)
		end
	end)
end)
