-- Calls the Lua API in many ways, sensible and not, and writes each result to probe.txt in the world folder. The same
-- file runs in the real Luanti and in bluanti; ./dev api compares the two.
-- What each call returned, and the words of the errors.
local out, problems = {}, {}
local world, here = core.get_worldpath(), core.get_modpath("probe")

local function hide_paths(s)
	-- Folders differ between the two servers.
	for _, dir in ipairs({ world, here, core.get_builtin_path(), core.get_user_path() }) do
		local at = s:find(dir, 1, true)
		while at do
			s = s:sub(1, at - 1) .. "<dir>" .. s:sub(at + #dir)
			at = s:find(dir, 1, true)
		end
	end
	return (s:gsub("0x%x+", "<address>"))
end

-- Item strings list metadata in the order of the server's memory. Sorted, both servers can be compared.
local function sort_fields(s)
	return (s:gsub('"\\u0001(.*)\\u0003"', function(all)
		local fields = {}
		for field in (all .. "\\u0003"):gmatch("(.-)\\u0003") do fields[#fields + 1] = field end
		table.sort(fields)
		return "<" .. table.concat(fields, ";") .. ">"
	end))
end

local function show(v, depth)
	local kind = type(v)
	depth = depth or 0
	if kind == "string" then return ("%q"):format(sort_fields(hide_paths(v))):gsub("\n", "n"):gsub("%z", "\\0") .. "" end
	if kind == "number" then return ("%.14g"):format(v) end
	if kind == "userdata" and v.to_string then return "stack(" .. show(v:to_string()) .. ")" end
	if kind ~= "table" then return kind == "boolean" and tostring(v) or kind end
	if depth > 6 then return "..." end
	local keys, parts = {}, {}
	for k in pairs(v) do keys[#keys + 1] = k end
	table.sort(keys, function(a, b)
		if type(a) == type(b) then return a < b end
		return type(a) < type(b)
	end)
	for _, k in ipairs(keys) do parts[#parts + 1] = show(k) .. "=" .. show(v[k], depth + 1) end
	return "{" .. table.concat(parts, ",") .. "}"
end

-- Runs one call. A failure counts as such; its words may differ, except for errors that Luanti words itself.
local function try(what, f, ...)
	local results = { pcall(f, ...) }
	local n = select("#", unpack(results, 1, 8))
	local parts = {}
	if results[1] then
		for i = 2, 5 do parts[#parts + 1] = show(results[i]) end
	else
		parts[1] = "error"
		problems[#problems + 1] = #out + 1 .. " " .. what .. ": " .. tostring(results[2])
	end
	out[#out + 1] = what .. " -> " .. table.concat(parts, " ", 1, n > 0 and #parts or 0)
end

-- The same numbers everywhere.
local state = 42
local function random(n)
	state = (state * 1103515245 + 12345) % 2147483648
	return math.floor(state / 65536) % n + 1
end
local function pick(list) return list[random(#list)] end

core.register_craftitem("probe:lump", { description = "Lump\nof something", groups = { ore = 1, soft = 2 } })
core.register_craftitem("probe:ingot", { description = "Ingot", short_description = "In", stack_max = 7, groups = { ore = 1 } })
core.register_craftitem("probe:bucket", { stack_max = 1 })
core.register_craftitem("probe:bucket_full", { stack_max = 1, groups = { water = 1 } })
core.register_tool("probe:pick", {
	description = "Pick",
	tool_capabilities = { full_punch_interval = 1.2, max_drop_level = 3, damage_groups = { fleshy = 4 },
		groupcaps = { cracky = { times = { [1] = 4.0, [2] = 1.6, [3] = 0.8 }, uses = 20, maxlevel = 2 } } },
})
core.register_tool("probe:brittle", { groups = { disable_repair = 1 } })
core.register_node("probe:stone", { description = "Stone", groups = { ore = 1, cracky = 3 }, tiles = { "x.png" } })
core.register_alias("probe:old_lump", "probe:lump")
core.register_alias("probe:old_pick", "probe:pick")

-- Item strings and tables ----------------------------------------------------------------------------------------------

local strings = {
	"", " ", "probe:lump", "probe:lump 5", "probe:lump 0", "probe:lump 65535", "probe:lump 65536", "probe:lump -1",
	"probe:lump 99999999999", "probe:lump x", "probe:lump 5 3", "probe:lump 5 70000", "probe:lump 5 -3", "probe:pick 9 100", "probe:pick",
	"probe:old_lump 3", "probe:old_pick 1 9", "no:such 4", "no:such", '"probe:lump" 5', '"probe:lump', '"probe:lu\\u006dp" 2',
	"probe:lump 1 0 text", 'probe:lump 1 0 "\\u0001a\\u0002b\\u0003"', 'probe:lump 2 0 "\\u0001x\\u00021\\u0003y\\u00022\\u0003"',
	'probe:lump 2 0 "a b"', "probe:lump  5", " probe:lump", "probe:lump 5 ", "probe:lump 5  3", "probe:stone 99", "probe:bucket 3",
	"probe:lump\n5", "group:ore", "air", "ignore 4", "unknown", 'probe:lump 1 0 ""', 'probe:lump 1 0 "\\"q\\\\"', "probe:lump 3.7", "probe:lump +4",
	"probe:lump 0x10", "probe:lump 5 9 plain words here",
}
local tables = {
	{}, { name = "probe:lump" }, { name = "probe:lump", count = 3, wear = 4 }, { name = "probe:old_pick", count = 5, wear = 65535 },
	{ name = "probe:lump", metadata = "old" }, { name = "probe:lump", meta = { a = "1", b = "2" } }, { name = "probe:lump", meta = { a = 5 } },
	{ name = "probe:lump", count = -1 }, { name = "probe:lump", count = 0 }, { name = "", count = 3 }, { name = "no:such", count = 2.9 },
	{ name = "probe:lump", metadata = "m", meta = { [""] = "n", c = "" } }, { count = 4 },
}
local every = {}
for _, s in ipairs(strings) do every[#every + 1] = s end
for _, t in ipairs(tables) do every[#every + 1] = t end

local readers = { "is_empty", "get_name", "get_count", "get_wear", "to_string", "to_table", "get_stack_max", "get_free_space", "is_known",
	"get_description", "get_short_description", "get_tool_capabilities" }
for i, item in ipairs(every) do
	try("ItemStack " .. show(item), ItemStack, item)
	for _, name in ipairs(readers) do
		try("  " .. name, function()
			local stack = ItemStack(item)
			return stack[name](stack)
		end)
	end
	try("  definition", function() return ItemStack(item):get_definition().name end)
	try("  tostring", function() return tostring(ItemStack(item)) end)
	local other = every[random(#every)]
	try("  equals " .. show(other), function()
		local a, b = ItemStack(item), ItemStack(other)
		return a == b, a:equals(b), a == ItemStack(a), a ~= b
	end)
end
for _, bad in ipairs({ 5, true, function() end, io.stdout }) do try("ItemStack of " .. type(bad), ItemStack, bad) end

-- One stack through many changes.
local stack = ItemStack("probe:lump 5")
local changes = {
	function() local n = random(120) - 10 return "set_count", n, stack:set_count(n) end,
	function() local n = pick({ 0, 1, 500, 65535, 65536, -1, -70000 }) return "set_wear", n, stack:set_wear(n) end,
	function() local n = pick({ "probe:lump", "probe:pick", "", "no:such", "probe:old_lump" }) return "set_name", n, stack:set_name(n) end,
	function() local n = pick({ 0, 1, 30000, -5, 65535, 70000 }) return "add_wear", n, stack:add_wear(n) end,
	function() local n = pick({ 0, 1, 3, 130, 65535, 65536, 65537 }) return "add_wear_by_uses", n, stack:add_wear_by_uses(n) end,
	function() local i = pick(every) return "add_item " .. show(i), stack:add_item(i) end,
	function() local i = pick(every) return "item_fits " .. show(i), stack:item_fits(i) end,
	function() local n = pick({ 0, 1, 3, 200 }) return "take_item", n, stack:take_item(n) end,
	function() local n = pick({ 0, 1, 3, 200 }) return "peek_item", n, stack:peek_item(n) end,
	function() return "take one", stack:take_item() end,
	function() local i = pick(every) return "replace " .. show(i), stack:replace(i) end,
	function() stack = ItemStack(pick(every)) return "new" end,
	function() return "clear", stack:clear() end,
}
for _ = 1, 3000 do try("change", function() local a, b, c = pick(changes)() return a, b, c, stack end) end
for uses = 1, 700, 7 do
	stack = ItemStack("probe:pick")
	local used = 0
	while not stack:is_empty() and used < 2000 do
		stack:add_wear_by_uses(uses)
		used = used + 1
	end
	try("uses " .. uses, function() return used end)
end

-- Metadata of stacks -----------------------------------------------------------------------------------------------------

stack = ItemStack("probe:lump 2")
local meta = stack:get_meta()
local names = { "a", "b", "", "description", "short_description", "with space", "num" }
local values = { "", "1", "-7", "3.9", "text", "${a}", "${b}", "${missing}", "new\nline", "\1\2\3", "ü", 5, 2.5, "0x10", " 12", "1e3", "nan" }
local uses = {
	function(n) return "get", meta:get(n) end,
	function(n) return "get_string", meta:get_string(n) end,
	function(n) return "get_int", meta:get_int(n) end,
	function(n) return "get_float", meta:get_float(n) end,
	function(n) return "contains", meta:contains(n) end,
	function(n) local v = pick(values) meta:set_string(n, v) return "set_string", v end,
	function(n) local v = pick({ 0, 1, -5, 3.7, 1e6, -2.5 }) meta:set_int(n, v) return "set_int", v, meta:get_string(n) end,
	function(n) local v = pick({ 0, 1, -5, 3.75, 1e6, 0.1, 1e300, 1 / 0, -1 / 0 }) meta:set_float(n, v) return "set_float", v, meta:get_string(n) end,
	function() return "to_table", meta:to_table() end,
	function() local k = meta:get_keys() table.sort(k) return "get_keys", k end,
	function() return "stack", stack, stack:get_description(), stack:get_short_description() end,
	function() return "from_table", meta:from_table(pick({ { fields = { a = "1", c = "2" } }, {}, { fields = { x = 5 } }, { fields = { e = "" } } })) end,
	function() return "equals", meta:equals(ItemStack("probe:lump"):get_meta()), meta == ItemStack("no:such"):get_meta() end,
}
for _ = 1, 2000 do
	local name = pick(names)
	try("meta " .. name, function() return pick(uses)(name) end)
end
try("from_table nil", function() return meta:from_table(nil), meta:to_table() end)
try("caps", function()
	local s = ItemStack("probe:lump")
	s:get_meta():set_tool_capabilities({ full_punch_interval = 2, max_drop_level = 1, groupcaps = { crumbly = { times = { [2] = 5, [3] = 1 }, uses = 9, maxlevel = 1 } },
		damage_groups = { x = 1 } })
	return s:get_tool_capabilities()
end)
try("caps removed", function()
	local s = ItemStack("probe:pick")
	s:get_meta():set_tool_capabilities({ full_punch_interval = 2 })
	s:get_meta():set_tool_capabilities(nil)
	return s:get_tool_capabilities(), s
end)
try("old metadata", function()
	local s = ItemStack("probe:lump")
	s:set_metadata("hello")
	return s, s:get_metadata()
end)

-- Inventories --------------------------------------------------------------------------------------------------------------

local inv = core.create_detached_inventory("probe:box", {})
local lists = { "main", "side", "none", "with space", "" }
local actions = {
	function(l) local n = pick({ 0, 1, 3, 8, -1 }) return "set_size", n, inv:set_size(l, n) end,
	function(l) return "get_size", inv:get_size(l), inv:get_width(l) end,
	function(l) local n = pick({ 0, 2, -1 }) return "set_width", n, inv:set_width(l, n) end,
	function(l) return "is_empty", inv:is_empty(l) end,
	function(l) local n, i = random(10) - 1, pick(every) return "set_stack " .. show(i), n, inv:set_stack(l, n, i) end,
	function(l) local n = random(10) - 1 return "get_stack", n, inv:get_stack(l, n) end,
	function(l) return "get_list", inv:get_list(l) end,
	function(l) inv:set_list(l, pick({ { "probe:lump 3", "", "probe:pick" }, { [3] = "probe:ingot 2" }, {} })) return "set_list" end,
	function(l) local i = pick(every) return "add_item " .. show(i), inv:add_item(l, i) end,
	function(l) local i = pick(every) return "add_item " .. show(i), inv:add_item(l, i) end,
	function(l) local i = pick(every) return "room_for_item " .. show(i), inv:room_for_item(l, i) end,
	function(l) local i, m = pick(every), pick({ true, false }) return "contains_item " .. show(i), m, inv:contains_item(l, i, m) end,
	function(l) local i, m = pick(every), pick({ true, false }) return "remove_item " .. show(i), m, inv:remove_item(l, i, m) end,
}
inv:set_size("main", 8)
for _ = 1, 4000 do
	local list = pick({ "main", "main", "main", "side", pick(lists) })
	try("inv " .. list, function() return pick(actions)(list) end)
end
try("get_lists", function() return inv:get_lists() end)
try("set_lists", function() inv:set_lists({ a = { "probe:lump" }, b = {} }) return inv:get_lists() end)
try("set_list nil", function() inv:set_list("a", nil) return inv:get_lists() end)
try("location", function() return inv:get_location() end)
try("get_inventory", function() return core.get_inventory({ type = "detached", name = "probe:box" }):get_lists() end)
try("get_inventory none", function() return core.get_inventory({ type = "detached", name = "nope" }) end)

-- Crafting -----------------------------------------------------------------------------------------------------------------

local lump, ingot, full = "probe:lump", "probe:ingot", "probe:bucket_full"
core.register_craft({ output = "probe:ingot 2", recipe = { { lump, lump }, { "", lump } } })
core.register_craft({ output = "probe:stone", recipe = { { "group:ore", "group:ore" } } })
core.register_craft({ output = "probe:stone 3", type = "shapeless", recipe = { lump, "group:ore", "group:soft,ore" } })
core.register_craft({ output = "probe:pick", type = "shapeless", recipe = { full, lump }, replacements = { { full, "probe:bucket" } } })
core.register_craft({ output = "probe:old_pick 1 5", recipe = { { ingot }, { "probe:old_lump" } } })
core.register_craft({ output = "no:such", recipe = { { ingot, ingot, ingot } } })
core.register_craft({ type = "cooking", output = ingot, recipe = lump, cooktime = 4.6 })
core.register_craft({ type = "cooking", output = "probe:stone", recipe = "group:ore", replacements = { { "group:ore", "probe:bucket" } } })
core.register_craft({ type = "fuel", recipe = lump, burntime = 11 })
core.register_craft({ type = "fuel", recipe = "group:ore" })
core.register_craft({ type = "toolrepair", additional_wear = -0.02 })
core.register_craft({ output = "probe:bucket", recipe = { { ingot, "", ingot }, { "", ingot, "" } } })
for _, bad in ipairs({ {}, { output = "x" }, { output = "x", recipe = "y" }, { output = "x", recipe = { {} } }, { output = "x", recipe = { { "a" }, { "a", "b" } } },
	{ type = "what" }, { type = "cooking", recipe = "x" }, { type = "fuel" }, { type = "shapeless", output = "x", recipe = { {} } },
	{ output = "x", recipe = { { "a" } }, replacements = { "a" } } }) do
	try("bad craft " .. show(bad), core.register_craft, bad)
end
core.register_craft({ output = "probe:brittle", recipe = { { "probe:stone" } } })
core.register_craft({ output = "probe:brittle", recipe = { { "probe:stone", "probe:stone" } } })
core.register_craft({ output = "probe:bucket_full 2", recipe = { { "probe:bucket", "probe:bucket" } } })
try("clear by output", core.clear_craft, { output = "probe:brittle" })
try("clear by recipe", core.clear_craft, { recipe = { { "probe:bucket", "probe:bucket" } } })
try("clear none", core.clear_craft, { recipe = { { "probe:brittle", "probe:bucket" } } })
try("clear no output", core.clear_craft, { output = "probe:nothing" })
try("clear bad", core.clear_craft, {})

local grid_items = { "", "", "", lump, lump, "probe:lump 3", ingot, "probe:ingot 4", full, "probe:stone", "probe:pick 1 60000", "probe:pick 1 40000", "probe:brittle 1 60000",
	"probe:old_lump", "no:such" }
local function crafting(when)
	for _ = 1, 3000 do
		local width, items = pick({ 1, 2, 3, 3, 3, 0 }), {}
		for i = 1, pick({ 1, 2, 3, 4, 6, 9 }) do items[i] = pick(grid_items) end
		local method = pick({ "normal", "normal", "normal", "cooking", "fuel" })
		try(when .. " " .. method .. " " .. width .. " " .. show(items), core.get_craft_result, { method = method, width = width, items = items })
	end
	for _, name in ipairs({ lump, ingot, "probe:pick", "probe:old_pick", "probe:stone", "probe:brittle", "", "no:such", "probe:bucket", "probe:bucket_full" }) do
		try(when .. " recipe " .. name, core.get_craft_recipe, name)
		try(when .. " recipes " .. name, core.get_all_craft_recipes, name)
	end
end
crafting("loading")

-- Colours, JSON, text --------------------------------------------------------------------------------------------------------

for _, c in ipairs({ "red", "Red", "#f00", "#f008", "#ff0000", "#ff000080", "red#80", "red#8", "#ggg", "", "nocolour", "#12345", "LightGoldenrodYellow", 0xff112233, 0, -1,
	2 ^ 32 + 5, 1.9, { r = 1, g = 2, b = 3 }, { r = 1, g = 2, b = 3, a = 4 }, { r = 300, g = -5, b = 1.9 }, {}, " red", "#F00", "red#", "red#808" }) do
	try("colour " .. show(c), core.colorspec_to_colorstring, c)
	try("  bytes", core.colorspec_to_bytes, c)
	try("  table", core.colorspec_to_table, c)
end
for _, s in ipairs({ "1", "[1,2,3]", '{"a":{"b":[true,false,null]}}', "[1,", '"\\u00e4\\n"', "1e5", "-0.5", "{}", "[]", "nul", "", " 5 ", '{"a":1,"a":2}', "[1] x", "0123",
	'"\\ud83d\\ude00"', "[1,2,]", "{a:1}", "{\"a\":1,}", "[1,,2]", "[", "{\"a\"}", "\"\\x\"", "\"a\nb\"", "tru", "1.", ".5", "+1", "1e", "[1 2]", "'a'", "-", "\"\\ud800\"", "12345678901234567890", "1.5e300", "/* c */ 1" }) do
	try("parse_json " .. show(s), core.parse_json, s)
	try("  with null", core.parse_json, s, "NULL")
	try("  with errors", function() local v, e = core.parse_json(s, nil, true) return v, type(e) end)
end
for _, v in ipairs({ 1, 1.5, "a\"b\\\n\1ü/", true, {}, { 1, 2, 3 }, { a = 1, b = { c = "d" } }, { 1, a = 2 }, { [1] = 1, [3] = 3 }, 1e20, 1e15, 0.1, -0, 1 / 3, 123456789012, 5e-324,
	{ [5] = 1 }, { [1.5] = 1 }, print, { 1, { 2, { 3 } }, { a = {} } }, { a = { 1, 2 }, b = { { c = 1 } } }, { "\240\159\152\128" },
	{ 1, nil, 3 }, 2 ^ 53, 2 ^ 63, 2 ^ 64, -2 ^ 63, 1 / 0, 0 / 0, 1e100, 1.1, "\127", { [""] = 1, ["a b"] = 2 } }) do
	try("write_json " .. show(v), core.write_json, v)
	try("  styled", core.write_json, v, true)
end
for _, s in ipairs({ "", "a", "ab", "abc", "\0\255", ("x"):rep(100) }) do
	try("base64 " .. #s, core.encode_base64, s)
	try("sha1 " .. #s, core.sha1, s)
	try("sha1 raw " .. #s, core.sha1, s, true)
	try("sha256 " .. #s, core.sha256, s)
	try("round trips " .. #s, function()
		return core.decode_base64(core.encode_base64(s)) == s, core.decompress(core.compress(s)) == s, core.decompress(core.compress(s, "zstd"), "zstd") == s
	end)
	try("urlencode " .. #s, core.urlencode, s)
end
for _, s in ipairs({ "YQ==", "YQ", "Y", "!!!!", "YWJj", "YWJj\n", "" }) do try("decode_base64 " .. show(s), core.decode_base64, s) end
for _, v in ipairs({ true, false, "y", "Yes", "true", "TRUE", "1", "0", "5", "-1", "no", "", "on", 1, 0 }) do try("is_yes " .. show(v), core.is_yes, v) end
for _, s in ipairs({ "\27(c@#f00)red\27(c@#fff)", "plain", "\27E", "a\27(T@x)b\27E", "\27" }) do
	try("escapes " .. show(s), core.strip_foreground_colors, s)
	try("  background", core.strip_background_colors, s)
	try("  all", core.strip_colors, s)
end
for _, n in ipairs({ "player", "a b", "", "x_y-z", ("n"):rep(21), "ü" }) do try("player name " .. n, core.is_valid_player_name or type, n) end

-- Settings ---------------------------------------------------------------------------------------------------------------------

local conf = world .. "/probe.conf"
core.safe_file_write(conf, 'a = 1\nb= two words \n# note\ngroup = {\n\tinner = 5\n}\nlong = """\nline 1\nline 2\n"""\nflag = true\npos = (1,2.5,-3)\nflags = one, notwo\nempty =\nbad line\n'
	.. 'np = {\n\toffset = 1\n\tscale = 2\n\tspread = (10, 20, 30)\n\tseed = 5\n\toctaves = 4\n\tpersistence = 0.5\n\tlacunarity = 2.5\n\tflags = eased\n}\nflat = 1, 2, (3, 4, 5), 6, 7, 0.8, 2.2\ncave = {\n\tone = 1\n\tinner = {\n\t\tx = 1\n\t}\n}\n')
local s = Settings(conf)
for _, name in ipairs({ "a", "b", "group", "long", "flag", "pos", "flags", "empty", "np", "flat", "missing", "line 1", "mgv7_spflags" }) do
	for _, how in ipairs({ "get", "get_bool", "has", "get_pos", "get_np_group", "get_flags" }) do
		try("settings " .. how .. " " .. name, function() return s[how](s, name) end)
	end
	try("  default", function() return s:get_bool(name, true), s:get_bool(name, false) end)
end
try("settings names", function() local n = s:get_names() table.sort(n) return n end)
try("settings change", function()
	s:set("a", "2")
	s:set("new", "value\nof two lines")
	s:set_bool("flag", false)
	s:set_pos("pos", { x = 0.1, y = 2, z = 3 })
	s:set_np_group("np", { offset = 0, scale = 1.5, spread = { x = 1, y = 2, z = 3 }, seed = 9, octaves = 2, persistence = 0.7, lacunarity = 2, flags = "noeased, absvalue" })
	return s:remove("b"), s:remove("nope"), s:write()
end)
try("settings unchanged", function() return s:write() end)
try("settings new file", function()
	-- One group only: the real Luanti writes new entries in the order of its hash table.
	local new = Settings(world .. "/probe_new.conf")
	new:set("only", "1")
	return new:write(), io.open(world .. "/probe_new.conf"):read("*a")
end)
try("settings file", function()
	local f = io.open(conf)
	local text = f:read("*a")
	f:close()
	return text
end)
for _, bad in ipairs({ { "a b", "x" }, { "a=b", "x" }, { "", "x" }, { "a", '"""' }, { "a", "x\n\"\"\"" }, { "#a", "x" }, { "a{", "x" }, { 5, 6 } }) do
	try("settings set " .. show(bad), function() s:set(bad[1], bad[2]) return s:get(bad[1]) end)
end
for _, name in ipairs({ "secure.enable_security", "secure.trusted_mods", "serverlist_url", "mg_name", "probe_own" }) do
	try("core.settings set " .. name, function() core.settings:set(name, "singlenode") return core.settings:get(name) end)
end
for _, name in ipairs({ "port", "max_users", "enable_damage", "chunksize", "water_level", "mg_flags", "static_spawnpoint", "movement_gravity", "secure.enable_security",
	"time_speed", "mgv7_np_terrain_base", "mgv7_spflags", "mg_flags", "anticheat_flags" }) do
	try("default " .. name, function() return core.settings:get(name), core.settings:get_flags(name) end)
	try("  bool", function() return core.settings:get_bool(name) end)
end

-- What mods must not reach -----------------------------------------------------------------------------------------------------

for _, name in ipairs({ "require", "ffi", "bridge", "module", "package.loadlib", "package.loaded", "package.preload", "package.loaders", "debug.getregistry", "debug.getupvalue",
	"debug.setupvalue", "debug.getlocal", "debug.setlocal", "debug.getfenv", "debug.setfenv", "debug.setmetatable", "debug.getmetatable", "os.execute", "os.exit", "os.getenv",
	"os.tmpname", "os.setlocale", "io.popen", "io.tmpfile", "jit.util", "jit.opt", "newproxy", "collectgarbage", "getfenv", "setfenv", "string.dump", "coroutine.create", "dofile",
	"load", "loadstring", "loadfile", "rawequal", "gcinfo", "bit", "table.getn", "math.mod", "string.gfind" }) do
	try("global " .. name, function()
		local v = _G
		for part in name:gmatch("[^.]+") do v = rawget(v, part) end
		return type(v)
	end)
end
local hostile = {
	["bytecode"] = function() return (loadstring(string.dump and string.dump(function() end) or "\27LJ")) end,
	["load bytecode"] = function() return (load(function() return nil end)) end,
	["read passwd"] = function() return io.open("/etc/passwd") end,
	["write builtin"] = function() return io.open(core.get_builtin_path() .. "x.lua", "w") end,
	["write mod"] = function() return io.open(here .. "/init.lua", "a") end,
	["climb out"] = function() return io.open(world .. "/../../../../../../etc/passwd") end,
	["dofile outside"] = function() return dofile("/etc/hostname") end,
	["loadfile outside"] = function() return loadfile("/etc/hostname") end,
	["remove outside"] = function() return os.remove("/tmp/bluanti_probe_absent") end,
	["rename outside"] = function() return os.rename(world .. "/probe.conf", "/tmp/bluanti_probe_absent/x") end,
	["lines outside"] = function() return io.lines("/etc/hostname") end,
	["list outside"] = function() return core.get_dir_list("/etc") end,
	["mkdir outside"] = function() return core.mkdir("/tmp/bluanti_probe_absent/x/y") end,
	["rmdir outside"] = function() return core.rmdir("/tmp/bluanti_probe_absent", true) end,
	["settings outside"] = function() return Settings("/etc/hostname") end,
	["safe write outside"] = function() return core.safe_file_write("/tmp/bluanti_probe_absent/x", "x") end,
	["env of core"] = function() return getfenv(core.log) == _G end,
	["env level 0"] = function() return type(rawget(getfenv(0), "require")), type(rawget(getfenv(0), "ffi")) end,
	["stack type"] = function() return type(ItemStack("")), type(core.settings), type(inv), type(meta) end,
	["stack methods"] = function() return type(getmetatable(ItemStack(""))), type(getmetatable(core.settings)) end,
	["insecure"] = function() return core.request_insecure_environment() end,
	["http"] = function() return core.request_http_api and core.request_http_api() end,
	["string methods"] = function() return getmetatable("").__index == string end,
	["wrong self"] = function() return inv.get_size({}, "main") end,
	["wrong self 2"] = function() return ItemStack("").get_name(core.settings) end,
	["wrong self 3"] = function() return core.settings.get(inv, "port") end,
	["nil byte path"] = function() return io.open(world .. "/a\0b", "w") end,
}
local order = {}
for name in pairs(hostile) do order[#order + 1] = name end
table.sort(order)
for _, name in ipairs(order) do try("hostile " .. name, hostile[name]) end

-- Files a mod may use.
try("own files", function()
	core.mkdir(world .. "/probe_dir/inner")
	core.safe_file_write(world .. "/probe_dir/file", "text\0with zero")
	local dirs, files = core.get_dir_list(world .. "/probe_dir", true), core.get_dir_list(world .. "/probe_dir", false)
	local f = io.open(world .. "/probe_dir/file", "rb")
	local text = f:read("*a")
	f:close()
	return dirs, files, text, core.rmdir(world .. "/probe_dir", true)
end)
try("modpaths", function() return core.get_modpath("nope"), core.get_modpath("probe"), core.get_current_modname(), core.get_mod_storage and "storage" end)
try("version", function() local v = core.get_version() return v.project, v.string, v.proto_min, v.proto_max end)
try("functions", function()
	local names = {}
	for name, f in pairs(core) do if type(f) == "function" then names[#names + 1] = name end end
	table.sort(names)
	return table.concat(names, " ")
end)
try("features", function() return core.has_feature("glasslike_framed"), core.has_feature({ "nope", "glasslike_framed" }), core.features end)
try("content ids", function() return core.get_content_id("air"), core.get_content_id("ignore"), core.get_content_id("unknown"), core.get_name_from_content_id(126) end)
try("content id of alias", function() return core.get_content_id("probe:old_lump") end)
try("noise params", function()
	core.set_noiseparams("probe_np", { offset = 1, scale = 2, spread = { x = 5, y = 6, z = 7 }, seed = 8, octaves = 3, persist = 0.4, lacunarity = 2.1, flags = "eased" })
	return core.get_noiseparams("probe_np"), core.get_noiseparams("mgv7_np_terrain_base"), core.get_noiseparams("nope")
end)
local storage = core.get_mod_storage()
try("storage", function()
	storage:set_string("k", "v")
	storage:set_int("n", 5)
	return storage:to_table(), storage:get_int("n"), storage:contains("x"), storage:get_keys()[3]
end)
try("biome ids", function()
	local a = core.register_biome({ name = "probe:Biome", node_top = "probe:stone" })
	-- Not asked with an unknown id: that crashes the real Luanti.
	return type(a), core.get_biome_name(core.get_biome_id("PROBE:biome")), core.get_biome_id("nope")
end)
try("schematic", function()
	local def = { size = { x = 2, y = 2, z = 1 }, yslice_prob = { { ypos = 1, prob = 100 } },
		data = { { name = "probe:stone" }, { name = "air", prob = 0 }, { name = "probe:stone", param2 = 5, prob = 128 }, { name = "probe:stone", force_place = true } } }
	-- Read from a file: given a table, the real Luanti returns the node list of the table instead.
	core.safe_file_write(world .. "/probe.mts", core.serialize_schematic(def, "mts", {}))
	local file = world .. "/probe.mts"
	return core.read_schematic(file, {}), core.read_schematic(file, { write_yslice_prob = "low" }), core.read_schematic(file, { write_yslice_prob = "none" }),
		core.read_schematic("nope.mts", {})
end)
for _, options in ipairs({ {}, { lua_use_comments = true }, { lua_num_indent_spaces = 2 } }) do
	try("schematic as Lua", core.serialize_schematic, world .. "/probe.mts", "lua", options)
end

core.register_on_mods_loaded(function()
	crafting("mods loaded")
	try("late craft", core.get_craft_result, { items = { "probe:stone" } })
end)
local in_world = assert(loadfile(here .. "/world.lua"))(try, random, pick)
local finding = assert(loadfile(here .. "/finding.lua"))(try, random, pick)
local in_states = assert(loadfile(here .. "/states.lua"))(try, random, pick)
local with_objects = assert(loadfile(here .. "/objects.lua"))(try, random, pick)
core.after(0, function()
	crafting("running")
	in_world(function() finding(function() in_states(function() with_objects(function()
		core.safe_file_write(world .. "/problems.txt", table.concat(problems, "\n") .. "\n")
		assert(core.safe_file_write(world .. "/probe.txt", table.concat(out, "\n") .. "\n"))
		core.request_shutdown()
	end) end) end) end)
end)
