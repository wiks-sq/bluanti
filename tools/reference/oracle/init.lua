-- Runs in the real Luanti. Writes to the world folder:
--   defs.json   nodes, biomes, ores and decorations as the engine sees them
--   order.txt   minimum corner of every generated mapchunk, in order
--   timing.txt  microseconds spent generating the region
--   spawn.txt   where players could start in 625 columns: x, z, height, or 31007 where they should not
local world = core.get_worldpath()
local function pos_setting(name, default)
	return core.string_to_pos(core.settings:get(name) or default)
end
local from = pos_setting("oracle_min", "(-112,-112,-112)")
local to = pos_setting("oracle_max", "(127,127,127)")

local function write(name, text)
	local f = assert(io.open(world .. "/" .. name, "wb"))
	f:write(text)
	f:close()
end

-- Keeps what JSON can hold and drops functions, userdata and cycles.
local function plain(value, depth)
	local kind = type(value)
	if kind == "table" then
		if depth > 6 then return nil end
		local out = {}
		for k, v in pairs(value) do
			if type(k) == "string" or type(k) == "number" then
				out[tostring(k)] = plain(v, depth + 1)
			end
		end
		return out
	elseif kind == "number" and (value ~= value or value == math.huge or value == -math.huge) then
		return tostring(value)
	elseif kind == "string" or kind == "number" or kind == "boolean" then
		return value
	end
end

-- The engine seeds each ore and decoration by its place in the list, which its handle holds (ObjDefManager::createHandle).
local function position(handle)
	assert(type(handle) == "number", "an ore with a name hides its place in the list")
	return bit.band(bit.bxor(handle, 0x00585e6f), 0x3ffff) + 1
end

local function dump_defs()
	local defs = { nodes = {}, biomes = {}, ores = {}, decorations = {}, aliases = core.registered_aliases }
	for name, def in pairs(core.registered_nodes) do
		local node = plain(def, 0)
		node.id = core.get_content_id(name)
		defs.nodes[name] = node
	end
	for name, def in pairs(core.registered_biomes) do
		local biome = plain(def, 0)
		biome.id = core.get_biome_id(name)
		defs.biomes[name] = biome
	end
	for key, def in pairs(core.registered_ores) do
		defs.ores[position(key)] = plain(def, 0)
	end
	for key, def in pairs(core.registered_decorations) do
		local deco = plain(def, 0)
		if def.schematic then
			deco.schematic = plain(core.read_schematic(def.schematic, {}), 0)
		end
		defs.decorations[type(key) == "string" and core.get_decoration_id(key) + 1 or position(key)] = deco
	end
	write("defs.json", assert(core.write_json(defs)))
end

local function dump_spawns()
	local lines = {}
	for x = -2400, 2400, 200 do
		for z = -2400, 2400, 200 do lines[#lines + 1] = ("(%d,%d,%d)"):format(x, z, core.get_spawn_level(x, z) or 31007) end
	end
	write("spawn.txt", table.concat(lines, "\n") .. "\n")
end

local order = {}
core.register_on_generated(function(minp) order[#order + 1] = core.pos_to_string(minp) end)

core.after(0, function()
	dump_defs()
	if core.settings:get_bool("oracle_defs_only") then
		core.request_shutdown()
		return
	end
	dump_spawns()
	local start = core.get_us_time()
	core.emerge_area(from, to, function(_, _, remaining)
		if remaining > 0 then return end
		local spent = core.get_us_time() - start
		write("order.txt", table.concat(order, "\n") .. "\n")
		write("timing.txt", ("%d us for %d chunks\n"):format(spent, #order))
		core.log("action", ("[oracle] %d us for %d chunks"):format(spent, #order))
		core.request_shutdown()
	end)
end)
