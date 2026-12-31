-- Crafting: grid recipes, cooking, fuel and tool repair.
local E, core = ...
local floor, text, Stack, read = math.floor, E.text, E.Stack, E.read_stack

-- Which recipe wins when several match.
local REPAIR, LOOSE_GROUPS, LOOSE, SHAPED_GROUPS, SHAPED = 1, 2, 3, 4, 5
-- Recipes before the game starts are looked through one by one. After that they are found by the names they need, or,
-- when they accept groups, by how many items they need.
local waiting, by_names, by_count = {}, nil, nil
local by_output = {}

local function item_name(s) return read(s):get_name() end
local function is_group(name) return name:sub(1, 6) == "group:" end
local function has_group(names)
	for _, name in ipairs(names) do if is_group(name) then return true end end
	return false
end
local function names_of(items)
	local out = {}
	for i, item in ipairs(items) do out[i] = item_name(item) end
	return out
end
local function filled(names)
	local out = {}
	for _, name in ipairs(names) do if name ~= "" then out[#out + 1] = name end end
	return out
end

local function matches(name, wanted)
	if name == wanted then return true end
	local def = is_group(wanted) and E.item_defs[E.item_ids[name] or -1]
	if not def then return false end
	local groups = def.def.groups or {}
	for group in (wanted:sub(7) .. ","):gmatch("([^,]*),") do
		if (groups[group] or 0) == 0 then return false end
	end
	return true
end

-- The smallest box around the filled places: left, right, top, bottom.
local function bounds(names, width)
	local x0, x1, y0, y1
	for i, name in ipairs(names) do
		if name ~= "" then
			local x, y = (i - 1) % width, floor((i - 1) / width)
			x0, x1 = x0 and math.min(x0, x) or x, x1 and math.max(x1, x) or x
			y0, y1 = y0 or y, y
		end
	end
	return x0, x1, y0, y1
end

local function repaired(input, extra)
	local a, b
	for _, item in ipairs(input.items) do
		if item._count > 0 then
			if not a then a = item elseif not b then b = item else return nil end
		end
	end
	if not b or a._count ~= 1 or b._count ~= 1 or a._item ~= b._item then return nil end
	local def = E.item_defs[a._item]
	if not (def and def.tool) or (def.def.groups or {}).disable_repair == 1 then return nil end
	local wear = a._wear + b._wear - 65536 + floor(extra * 65536 + 0.5)
	if wear >= 65536 then return nil end
	local out = E.copy_stack(a)
	out._wear = wear < 0 and 0 or wear
	return out
end

local function one_item(recipe, input)
	local names = filled(input.names)
	return #names == 1 and matches(names[1], recipe.names[1])
end

local check = {}
function check.shaped(recipe, input)
	if input.width == 0 then return false end
	local x0, x1, y0, y1 = bounds(input.names, input.width)
	local rx0, rx1, ry0, ry1 = bounds(recipe.names, recipe.width)
	if not x0 or not rx0 or x1 - x0 ~= rx1 - rx0 or y1 - y0 ~= ry1 - ry0 then return false end
	for y = 0, y1 - y0 do
		for x = 0, x1 - x0 do
			local have = input.names[(y0 + y) * input.width + x0 + x + 1] or ""
			if not matches(have, recipe.names[(ry0 + y) * recipe.width + rx0 + x + 1] or "") then return false end
		end
	end
	return true
end
function check.shapeless(recipe, input)
	local have = filled(input.names)
	if #have ~= #recipe.names then return false end
	-- Named items first. What is left has to pair up with the groups.
	local groups, count = {}, {}
	for _, name in ipairs(have) do count[name] = (count[name] or 0) + 1 end
	for _, name in ipairs(recipe.names) do
		if is_group(name) then
			groups[#groups + 1] = name
		else
			if (count[name] or 0) == 0 then return false end
			count[name] = count[name] - 1
		end
	end
	local rest, taken_by = {}, {}
	for name, n in pairs(count) do for _ = 1, n do rest[#rest + 1] = name end end
	local function place(i, tried)
		for g, group in ipairs(groups) do
			if not tried[g] and matches(rest[i], group) then
				tried[g] = true
				if not taken_by[g] or place(taken_by[g], tried) then
					taken_by[g] = i
					return true
				end
			end
		end
		return false
	end
	for i = 1, #rest do if not place(i, {}) then return false end end
	return true
end
check.cooking, check.fuel = one_item, one_item
function check.toolrepair(recipe, input) return repaired(input, recipe.extra) ~= nil end

local METHOD = { shaped = "normal", shapeless = "normal", toolrepair = "normal", cooking = "cooking", fuel = "fuel" }
local function fits(recipe, input) return METHOD[recipe.type] == input.method and check[recipe.type](recipe, input) end

-- Reading recipes ----------------------------------------------------------------------------------------------------

local function is_text(v) return type(v) == "string" or type(v) == "number" end
local function shaped_items(t)
	if type(t) ~= "table" then return nil end
	local width, items = 0, {}
	for i, row in ipairs(t) do
		if type(row) ~= "table" then return nil end
		for _, item in ipairs(row) do
			if not is_text(item) then return nil end
			items[#items + 1] = tostring(item)
		end
		if i == 1 then width = #row elseif #row ~= width then return nil end
	end
	return width > 0 and items or nil, width
end
local function loose_items(t)
	if type(t) ~= "table" then return nil end
	local items = {}
	for i, item in ipairs(t) do
		if not is_text(item) then return nil end
		items[i] = tostring(item)
	end
	return items
end
local function replacements(def, what)
	local out = {}
	if def.replacements == nil then return out end
	if type(def.replacements) == "table" then
		for _, pair in pairs(def.replacements) do
			if type(pair) ~= "table" or not is_text(pair[1]) or not is_text(pair[2]) then out = nil break end
			out[#out + 1] = { tostring(pair[1]), tostring(pair[2]) }
		end
		if out then return out end
	end
	error("Invalid replacements (" .. what .. ")", 3)
end
local function single(t, kind, field)
	local s = t[field]
	if not is_text(s) or s == "" then
		error(("Crafting definition%s is missing %s"):format(kind == "shaped" and "" or " (" .. kind .. ")",
			field == "output" and "an output" or "a recipe"), 3)
	end
	return tostring(s)
end
local function real(v) return tonumber(E.ffi.cast("float", v)) end

function core.register_craft(def)
	if type(def) ~= "table" then error("bad argument #1 to 'register_craft' (table expected)", 2) end
	local kind = def.type == nil and "shaped" or tostring(def.type)
	if not METHOD[kind] then error('Unknown crafting definition type: "' .. kind .. '"', 2) end
	local r = { type = kind, output = "", width = 0, items = {}, replacements = {} }
	if kind == "toolrepair" then
		r.extra, r.priority = real(tonumber(def.additional_wear) or 0), REPAIR
	elseif kind == "cooking" or kind == "fuel" then
		if kind == "cooking" then r.output = single(def, kind, "output") end
		r.items = { single(def, kind, "recipe") }
		r.time = real(tonumber(kind == "cooking" and def.cooktime or kind == "fuel" and def.burntime or nil) or kind == "cooking" and 3 or 1)
		r.replacements = replacements(def, kind .. ' recipe="' .. r.items[1] .. '"')
		-- Luanti looks at the wrong field for fuel, so its groups never lose to a plain name.
		r.priority = kind == "cooking" and is_group(r.items[1]) and LOOSE_GROUPS or LOOSE
	else
		r.output = single(def, kind, "output")
		if def.recipe == nil then
			error(('Crafting definition%s is missing a recipe (output="%s")'):format(kind == "shaped" and "" or " (shapeless)", r.output), 2)
		end
		if kind == "shaped" then r.items, r.width = shaped_items(def.recipe) else r.items = loose_items(def.recipe) end
		if not r.items then error('Invalid crafting recipe (output="' .. r.output .. '")', 2) end
		r.replacements = replacements(def, 'output="' .. r.output .. '"')
		local groups = has_group(r.items)
		r.priority = kind == "shaped" and (groups and SHAPED_GROUPS or SHAPED) or groups and LOOSE_GROUPS or LOOSE
	end
	r.names = names_of(r.items)
	waiting[#waiting + 1] = r
	local name = item_name(r.output)
	by_output[name] = by_output[name] or {}
	table.insert(by_output[name], r)
end

local function names_key(names)
	local list = filled(names)
	table.sort(list)
	return table.concat(list, "\n"), #list
end
local function push(index, key, recipe)
	index[key] = index[key] or {}
	table.insert(index[key], recipe)
end

-- Sorts the recipes for finding them fast. Aliases are complete by now, so names are read again.
function E.index_crafts()
	by_names, by_count = {}, {}
	for _, r in ipairs(waiting) do
		r.names = names_of(r.items)
		local key, count = names_key(r.names)
		if r.type == "toolrepair" then push(by_count, 2, r)
		elseif has_group(r.names) then push(by_count, count, r)
		else push(by_names, key, r) end
	end
	waiting = {}
end

-- Using recipes ------------------------------------------------------------------------------------------------------

local function output_of(recipe, input)
	if recipe.type == "toolrepair" then return repaired(input, recipe.extra) end
	return read(recipe.output)
end

local function find(input)
	local best, output
	local key, count = names_key(input.names)
	if count == 0 then return nil end
	for _, list in ipairs({ by_names and by_names[key] or {}, by_count and by_count[count] or {}, waiting }) do
		for i = #list, 1, -1 do
			local r = list[i]
			if (not best or r.priority > best.priority) and fits(r, input) then
				local out = output_of(r, input)
				if out:is_known() then
					best, output = r, out
				else
					E.log(2, 'Trying to craft non-existent "' .. r.output .. '", ignoring recipe')
				end
			end
		end
	end
	return best, output
end

-- Takes one of each item, and puts back what the recipe says: an empty bucket for a full one.
local function use_up(recipe, items)
	local left, extra = {}, {}
	for i, pair in ipairs(recipe.replacements) do left[i] = pair end
	for i, item in ipairs(items) do
		local replaced
		for j, pair in ipairs(left) do
			if matches(item:get_name(), pair[1]) then
				replaced = read(pair[2])
				table.remove(left, j)
				break
			end
		end
		if replaced and item._count == 1 then
			items[i] = replaced
		else
			if replaced then extra[#extra + 1] = replaced end
			if item._count > 0 then item:take_item(1) end
		end
	end
	return extra
end

-- Crafts once from `items`, which it changes. Returns the output, what else came out, and the time it takes.
function E.craft(method, width, items)
	local input = { method = method, width = width, items = items, names = {} }
	for i, item in ipairs(items) do input.names[i] = item:get_name() end
	local recipe, output = find(input)
	if not recipe then return nil end
	return output, use_up(recipe, items), recipe.time or 0
end

function core.get_craft_result(input)
	if type(input) ~= "table" then error("bad argument #1 to 'get_craft_result' (table expected)", 2) end
	local method = (input.method == "cooking" or input.method == "fuel") and input.method or "normal"
	local width = floor(tonumber(input.width) or 1)
	local items, highest = E.read_items(input.items)
	for i = 1, highest do items[i] = items[i] or Stack() end
	local output, extra, time = E.craft(method, width, items)
	return { item = output or Stack(), time = floor(time or 0), replacements = extra or {} },
		{ method = method, width = width, items = items }
end

local function describe(r)
	local out = { output = r.output, method = METHOD[r.type], type = METHOD[r.type], width = r.width, items = {} }
	for i, item in ipairs(r.items) do
		local name = E.aliases[item] or item
		if name ~= "" then out.items[i] = name end
	end
	if r.time then out.time = floor(r.time) end
	if #r.replacements > 0 then out.replacements = E.copy_table(r.replacements) end
	return out
end
function core.get_craft_recipe(item)
	local list = by_output[text(item, 1)]
	if not list or #list == 0 then return { width = 0 } end
	return describe(list[#list])
end
function core.get_all_craft_recipes(item)
	local list = by_output[text(item, 1)]
	if not list or #list == 0 then return nil end
	local out = {}
	for i = #list, 1, -1 do out[#out + 1] = describe(list[i]) end
	return out
end

local function forget(gone)
	local function keep(list)
		local out = {}
		for _, r in ipairs(list) do if not gone[r] then out[#out + 1] = r end end
		return out
	end
	waiting = keep(waiting)
	for name, list in pairs(by_output) do by_output[name] = keep(list) end
end
function core.clear_craft(def)
	if type(def) ~= "table" then error("bad argument #1 to 'clear_craft' (table expected)", 2) end
	if by_names then error("Tried to modify craft recipes after they were indexed", 2) end
	local gone = {}
	if def.output ~= nil and def.output ~= "" then
		local list = by_output[text(def.output, 1)]
		if not list then
			E.log(2, "No craft recipe known for output '" .. def.output .. "'")
			return false
		end
		for _, r in ipairs(list) do gone[r] = true end
		forget(gone)
		by_output[def.output] = nil
		return true
	end
	local kind = def.type == nil and "shaped" or tostring(def.type)
	if not METHOD[kind] or kind == "toolrepair" then error('Unknown crafting definition type: "' .. kind .. '"', 2) end
	local names, width = nil, 0
	if kind == "cooking" or kind == "fuel" then
		names = { single(def, kind, "recipe") }
	else
		if def.recipe == nil then error("Either output or recipe has to be defined", 2) end
		if kind == "shaped" then names, width = shaped_items(def.recipe) else names = loose_items(def.recipe) end
		if not names then error("Invalid crafting recipe", 2) end
	end
	local input = { method = METHOD[kind], width = width, items = {}, names = {} }
	for i, name in ipairs(names) do
		-- Taken as a plain name, unlike when registering.
		input.names[i] = E.aliases[name] or name
		input.items[i] = read({ name = name })
	end
	if #filled(input.names) > 0 then
		for _, r in ipairs(waiting) do if fits(r, input) then gone[r] = true end end
	end
	if next(gone) == nil then
		E.log(2, "No craft recipe matches input (type: " .. kind .. ", items: ['" .. table.concat(names, "', '") .. "'])")
		return false
	end
	forget(gone)
	return true
end

E.add_part("crafts", function()
	return { names = by_names, count = by_count, output = by_output }
end, function(t) by_names, by_count, by_output = t.names, t.count, t.output end)
