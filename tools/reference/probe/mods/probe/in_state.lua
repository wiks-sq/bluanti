-- Runs inside another Lua state, for jobs or for the map generator, and writes down what it finds there.
local out = {}

local function show(v, depth)
	local kind = type(v)
	depth = depth or 0
	if kind == "string" then return ("%q"):format(v):gsub("\n", "n"):gsub("%z", "\\0") .. "" end
	if kind == "number" then return ("%.14g"):format(v) end
	if kind == "userdata" and v.to_string then return "stack(" .. show(v:to_string()) .. ")" end
	if kind ~= "table" then return kind == "boolean" and tostring(v) or kind end
	if depth > 4 then return "..." end
	local keys, parts = {}, {}
	for k in pairs(v) do keys[#keys + 1] = k end
	table.sort(keys, function(a, b)
		if type(a) == type(b) and type(a) ~= "table" then return a < b end
		return type(a) < type(b)
	end)
	for _, k in ipairs(keys) do parts[#parts + 1] = show(k) .. "=" .. show(v[k], depth + 1) end
	return "{" .. table.concat(parts, ",") .. "}"
end
local function try(what, f, ...)
	local results, parts = { pcall(f, ...) }, {}
	if results[1] then
		for i = 2, 5 do parts[#parts + 1] = show(results[i]) end
	else
		parts[1] = "error"
	end
	out[#out + 1] = what .. " -> " .. table.concat(parts, " ")
end
local function names_in(t, kind)
	local names = {}
	for name, v in pairs(t) do if type(name) == "string" and type(v) == kind then names[#names + 1] = name end end
	table.sort(names)
	return table.concat(names, " ")
end

try("init", function() return INIT, core.get_current_modname(), core.get_last_run_mod() end)
try("functions", names_in, core, "function")
try("tables", names_in, core, "table")
try("global functions", names_in, _G, "function")
try("global tables", names_in, _G, "table")
try("items", function()
	local n = 0
	for _ in pairs(core.registered_items) do n = n + 1 end
	return n, core.registered_items["probe:pick"].description, core.registered_nodes["probe:solid"].groups, core.registered_aliases["probe:old_glass"]
end)
try("defaults", function() return core.registered_nodes["probe:solid"].stack_max, core.registered_nodes["probe:solid"].drawtype, core.registered_items["probe:nope"] end)
try("callbacks of items", function() return type(core.registered_nodes["probe:hooked"].on_construct), type(core.registered_items["probe:pick"].on_use) end)
try("content ids", function()
	local id = core.get_content_id("probe:old_glass")
	return core.get_name_from_content_id(id), core.get_content_id("air"), core.get_content_id("ignore")
end)
try("unknown content id", core.get_content_id, "probe:nobody")
for _, name in ipairs({ "probe:pick 1 300", "probe:lump 70", "probe:old_glass 3", "probe:nobody 5", "" }) do
	try("stack " .. name, function()
		local s = ItemStack(name)
		return s:to_string(), s:get_stack_max(), s:is_known(), s:get_description()
	end)
	try("tool " .. name, function() return ItemStack(name):get_tool_capabilities() end)
	try("definition " .. name, function() local d = ItemStack(name):get_definition() return d and d.name, d and d.type end)
	try("recipe " .. name, core.get_craft_recipe, name)
end
try("cooking", core.get_craft_result, { method = "cooking", width = 1, items = { "probe:lump" } })
try("paths", function() return core.get_modpath("nope"), core.get_modpath("probe") ~= nil, core.get_modnames(), core.is_singleplayer() end)
try("setting", function() return core.settings:get("mg_name"), core.settings:get_bool("nope", true) end)
try("write a setting", function() core.settings:set("probe_from_state", "1") return core.settings:get("probe_from_state") end)
try("random", function() local r = PcgRandom(5) return r:next(), r:next(1, 6), PseudoRandom(5):next() end)
try("noise", function() return ValueNoise({ offset = 0, scale = 1, spread = vector.new(5, 6, 7), seed = 3, octaves = 2, persist = 0.5 }):get_3d(vector.new(1, 2, 3)) end)
try("area store", function() local a = AreaStore() a:insert_area(vector.new(1, 1, 1), vector.new(3, 3, 3), "x") return a:get_areas_for_pos(vector.new(2, 2, 2), true, true) end)
try("empty manip", function() local vm = VoxelManip() return vm:get_data(), vm:get_emerged_area() end)
try("reading manip", function() return VoxelManip(vector.new(0, 0, 0), vector.new(5, 5, 5)) ~= nil end)
try("raycast", function() return Raycast(vector.new(), vector.new(1, 1, 1)) end)
try("digest", function() return core.sha1("a"), core.encode_base64("abc"), core.colorspec_to_colorstring("red"), core.urlencode("a b") end)
try("serialized", function() return core.deserialize(core.serialize({ 1, { a = 2 } })) end)
try("vectors", function() return vector.check(vector.new(1, 2, 3)), vector.new(1, 2, 3) + 1 end)
try("shared", function() return core.ipc_get("probe:value"), core.ipc_get("probe:nothing") end)
try("set shared", core.ipc_set, "probe:function", function() end)
try("time", function() return core.time_to_day_night_ratio(0.3) end)

return out, try
