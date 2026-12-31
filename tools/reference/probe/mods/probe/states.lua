-- The part of the probe about other Lua states: values that travel, values that are shared, jobs, and scripts of the map
-- generator. What those states find out about themselves is in in_state.lua and in_mapgen.lua.
local try, random, pick = ...

core.register_async_dofile(core.get_modpath("probe") .. "/in_async.lua")
core.register_mapgen_script(core.get_modpath("probe") .. "/in_mapgen.lua")
core.set_gen_notify("custom", nil, { "probe:note" })
core.ipc_set("probe:value", { 1, two = { 3 }, v = vector.new(1, 2, 3) })
try("mapgen script not started", function() return core.ipc_get("probe:started") end)

dofile(core.get_modpath("probe") .. "/fancy.lua")
local Fancy = core.known_metatables["probe:fancy"]

local function travel()
	local same = {}
	local loop = { 1 }
	loop.me = loop
	local plain = { 1, -1, 0.1, 1 / 3, 2 ^ 31, -2 ^ 31, 2 ^ 53, 1e300, 255, 256, -129, 65536, "", "text\0more", ("long"):rep(500), true, false, { a = { b = { c = 1 } } },
		{ [1] = 1, [3] = 3 }, { [0.5] = 1, [-1] = 2, [true] = 3 }, { same, same } }
	for i, value in ipairs(plain) do try("travel " .. i, core.serialize_roundtrip, value) end
	try("travel nil", core.serialize_roundtrip, nil)
	try("travel nothing", core.serialize_roundtrip)
	try("travel infinite", function() return core.serialize_roundtrip(1 / 0), core.serialize_roundtrip(-1 / 0), core.serialize_roundtrip(0 / 0) ~= core.serialize_roundtrip(0 / 0) end)
	try("travel same", function() local t = core.serialize_roundtrip({ same, same }) return t[1] == t[2] end)
	try("travel loop", function() local t = core.serialize_roundtrip(loop) return t.me == t, t[1] end)
	try("travel table as key", function() local t = core.serialize_roundtrip({ [{ 1 }] = 2 }) return (next(t)) end)
	try("travel vector", function() return vector.check(core.serialize_roundtrip(vector.new(1, 2, 3))) end)
	try("travel fancy", function() return core.serialize_roundtrip(setmetatable({ name = "you" }, Fancy)):hello() end)
	try("travel unknown metatable", function() return getmetatable(core.serialize_roundtrip(setmetatable({ 1 }, { __index = {} }))) end)
	try("travel function", function() return core.serialize_roundtrip(function(a) return a + 1 end)(4) end)
	try("travel function with values", function() local f = core.serialize_roundtrip(function() return same end) return f() end)
	try("travel engine function", core.serialize_roundtrip, string.len)
	try("travel thread", core.serialize_roundtrip, coroutine.create(function() end))
	try("travel stack", function()
		local s = ItemStack("probe:pick 1 77")
		s:get_meta():set_string("a", "b")
		local t = core.serialize_roundtrip(s)
		return t, t == s, t:get_meta():to_table()
	end)
	try("travel noise", function()
		local params = { offset = 1, scale = 2, spread = vector.new(5, 6, 7), seed = 9, octaves = 3, persist = 0.6, lacunarity = 2.2, flags = "eased" }
		local a, b = ValueNoise(params), ValueNoiseMap(params, vector.new(3, 4, 5))
		return a:get_2d({ x = 1, y = 2 }) == core.serialize_roundtrip(a):get_2d({ x = 1, y = 2 }), core.sha1(table.concat(core.serialize_roundtrip(b):get_3d_map_flat(vector.new(1, 2, 3)), ","))
	end)
	try("travel manip", function()
		local vm = VoxelManip(vector.new(0, 0, 0), vector.new(3, 3, 3))
		vm:set_node_at(vector.new(1, 1, 1), { name = "probe:snow", param2 = 9 })
		local t = core.serialize_roundtrip(vm)
		return t:get_node_at(vector.new(1, 1, 1)), select(1, t:get_emerged_area()), core.sha1(table.concat(t:get_data(), ",")) == core.sha1(table.concat(vm:get_data(), ","))
	end)
	try("travel settings", core.serialize_roundtrip, Settings(core.get_worldpath() .. "/x.conf"))
	try("travel random", core.serialize_roundtrip, PcgRandom(1))
	try("travel area store", core.serialize_roundtrip, AreaStore())
end

local function shared()
	try("share", function() core.ipc_set("probe:a", { 1, { 2 } }) return core.ipc_get("probe:a") end)
	try("share again", function() local a = core.ipc_get("probe:a") a[1] = 5 return core.ipc_get("probe:a") end)
	try("share nil", function() core.ipc_set("probe:a", nil) return core.ipc_get("probe:a") end)
	try("share nothing", core.ipc_set, "probe:a")
	try("share false", function() core.ipc_set("probe:a", false) return core.ipc_get("probe:a"), core.ipc_poll("probe:a", 0) end)
	try("share a stack", core.ipc_set, "probe:a", ItemStack("probe:pick"))
	try("share a stack inside", core.ipc_set, "probe:a", { { ItemStack("probe:pick") } })
	try("share a function", function() core.ipc_set("probe:a", function() return 5 end) return core.ipc_get("probe:a")() end)
	try("share under a number", function() core.ipc_set(5, 6) return core.ipc_get(5), core.ipc_get("5") end)
	try("share under a table", core.ipc_set, {}, 6)
	core.ipc_set("probe:b", nil)
	try("swap from nil", function() return core.ipc_cas("probe:b", nil, 1), core.ipc_get("probe:b") end)
	try("swap wrong", function() return core.ipc_cas("probe:b", 2, 3), core.ipc_get("probe:b") end)
	try("swap right", function() return core.ipc_cas("probe:b", 1, "text"), core.ipc_get("probe:b") end)
	try("swap table", function() core.ipc_set("probe:b", { 1 }) return core.ipc_cas("probe:b", { 1 }, 2), core.ipc_get("probe:b") end)
	try("swap vector", function() core.ipc_set("probe:b", vector.new(1, 2, 3)) return core.ipc_cas("probe:b", vector.new(1, 2, 3), 2), core.ipc_get("probe:b") end)
	try("swap to nil", function() core.ipc_set("probe:b", 4) return core.ipc_cas("probe:b", 4, nil), core.ipc_get("probe:b") end)
	try("swap without a value", core.ipc_cas, "probe:b", 4)
	try("wait in vain", core.ipc_poll, "probe:b", 5)
	try("wait for what is there", core.ipc_poll, "probe:value", 5)
	try("wait below zero", core.ipc_poll, "probe:b", -5)
end

local function lines(what, text)
	try(what .. " wrote", function() return type(text) end)
	for line in (text or ""):gmatch("[^\n]+") do try(what .. ": " .. line, function() end) end
end

-- Jobs end in any order, so each notes its answer in its own place.
local function jobs(done)
	local answers, left = {}, 1
	local function ask(what, f, ...)
		left = left + 1
		local ok, job = pcall(core.handle_async, f, function(...)
			answers[#answers + 1] = { what, select("#", ...), ... }
			left = left - 1
			if left == 0 then
				table.sort(answers, function(a, b) return a[1] < b[1] end)
				for _, a in ipairs(answers) do
					if a[1] == "report" then lines("async", a[3]) else try("job " .. a[1], function() return unpack(a, 2, 5) end) end
				end
				done()
			end
		end, ...)
		if not ok then
			left = left - 1
			try("refused job " .. what, function() end)
		end
	end
	ask("report", function() return probe_async("report") end)
	ask("mod", function() return probe_async() end)
	ask("sum", function(a, b) return a + b, nil, "x" end, 4, 5)
	ask("holes", function(...) return select("#", ...), ... end, nil, 2, nil)
	ask("nothing", function() end)
	ask("stack", function(s) s:set_count(3) return s, s:get_name() end, ItemStack("probe:lump 9"))
	ask("fancy", function(o) return o:hello() end, setmetatable({ name = "there" }, Fancy))
	ask("vector", function(p) return vector.check(p), p * 2 end, vector.new(1, 2, 3))
	ask("global", function() leaked = (leaked or 0) + 1 return type(leaked) end)
	ask("manip", function(vm)
		local data = vm:get_data()
		for i = 1, #data, 3 do data[i] = core.get_content_id("probe:lamp") end
		vm:set_data(data)
		return core.sha1(table.concat(vm:get_data(), ","))
	end, VoxelManip(vector.new(0, 0, 0), vector.new(3, 3, 3)))
	ask("thread", function() end, coroutine.create(function() end))
	ask("settings", function() end, Settings(core.get_worldpath() .. "/x.conf"))
	ask("engine function", function(f) return f end, string.len)
	try("cancelled job", function()
		local job = core.handle_async(function() end, function() end)
		return type(job.cancel)
	end)
	left = left - 1
end

return function(done)
	travel()
	shared()
	try("mapgen script started", core.ipc_poll, "probe:started", 5000)
	try("where", core.ipc_get, "probe:started")
	local notes
	core.register_on_generated(function(lo)
		if lo.x <= 2000 and lo.x + 79 >= 2000 and lo.z <= 2000 and lo.z + 79 >= 2000 and lo.y <= 8 and lo.y + 79 >= 8 then notes = core.get_mapgen_object("gennotify") end
	end)
	core.emerge_area(vector.new(2000, 8, 2000), vector.new(2000, 8, 2000), function(_, _, left)
		if left > 0 then return end
		lines("mapgen", core.ipc_get("probe:chunk"))
		try("notes for mods", function() return notes end)
		try("after mapgen", function()
			local vm = core.get_voxel_manip(vector.new(1984, 0, 1984), vector.new(2047, 31, 2047))
			return core.sha1(table.concat(vm:get_data(), ",")), core.sha1(table.concat(vm:get_light_data(), ",")), core.sha1(table.concat(vm:get_param2_data(), ","))
		end)
		jobs(done)
	end)
end
