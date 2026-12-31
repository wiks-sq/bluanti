-- Moving, dropping and crafting items, as players do in forms. Ported from inventorymanager.cpp.
local E, core = ...
local R = E.read
local copy, merge, read, Stack = E.copy_stack, E.merge_stacks, E.read_stack, E.Stack
local find_list, ref_of = E.find_list, E.inventory_ref
local type, tonumber, tostring, ipairs, floor, ceil, min, max = type, tonumber, tostring, ipairs, math.floor, math.ceil, math.min, math.max

-- Where an inventory is: { kind, name or x, y, z, ref, key }. Nil for what makes no sense.
local function number_in(s) return tonumber(((s or ""):match("^%s*([+-]?%d+)"))) or 0 end
local function short(v) return (v + 32768) % 65536 - 32768 end
local function read_place(s, own)
	local kind, rest = s:match("^([^:]*):?(.*)$")
	if kind == "current_player" then kind, rest = "player", own end
	if kind == "player" or kind == "detached" then
		return { kind = kind, name = rest, key = kind .. ":" .. rest, ref = ref_of(kind, rest) }
	elseif kind == "nodemeta" then
		local x, y, z = rest:match("^([^,]*),?([^,]*),?([^,]*)")
		x, y, z = short(number_in(x)), short(number_in(y)), short(number_in(z))
		return { kind = "node", x = x, y = y, z = z, key = ("nodemeta:%d,%d,%d"):format(x, y, z), ref = ref_of("node", nil, x, y, z) }
	end
	error(E.BAD_MESSAGE, 0)
end
local function inventory_at(place) return E.inventory_finders[place.kind](place.ref) end
local function list_at(place, name)
	local inv = inventory_at(place)
	return inv and find_list(inv, name)
end
local function item_at(list, i) return list[i + 1] or Stack() end

-- Lists may not change their size while they are used here.
local function with_locked(a, b, f, ...)
	a.locked, b.locked = (a.locked or 0) + 1, (b.locked or 0) + 1
	local function done(...)
		a.locked, b.locked = a.locked - 1, b.locked - 1
		return ...
	end
	return done(f(...))
end

-- Asking and telling mods --------------------------------------------------------------------------------------------

local function integer(v, what, name)
	if type(v) ~= "number" and not (type(v) == "string" and tonumber(v)) then
		error(("%s should return a number. %s"):format(what, name), 0)
	end
	v = tonumber(v)
	return v < 0 and ceil(v) or floor(v)
end
local function detached_callback(name, what)
	local def = core.detached_inventories[name]
	if type(def) ~= "table" then
		E.log(1, ('Detached inventory "%s" not defined'):format(name))
		return nil
	end
	local f = def[what]
	if type(f) == "function" then return f end
	if f ~= nil then E.log(1, ('Detached inventory "%s" callback "%s" is not a function'):format(name, what)) end
end
-- The callback of the node at a place. False without a node.
local function node_callback(place, what)
	local id = E.node_at(place.x, place.y, place.z)
	if id == 127 then return false end
	return E.node_callback(id, what), core.get_name_from_content_id(id)
end

-- `a` is an action with from, from_list, from_i, to, to_list, to_i; `o` is the player's object.
local function allow_move(a, count, o)
	local place = a.from
	if place.kind == "detached" then
		local f = detached_callback(place.name, "allow_move")
		if not f then return count end
		return integer(f(place.ref, a.from_list, a.from_i + 1, a.to_list, a.to_i + 1, count, o), "allow_move", "name=" .. place.name)
	elseif place.kind == "node" then
		local f, name = node_callback(a.to, "allow_metadata_inventory_move")
		if not f then return f == false and 0 or count end
		return integer(f(E.push_vector(a.to.x, a.to.y, a.to.z), a.from_list, a.from_i + 1, a.to_list, a.to_i + 1, count, o),
			"allow_metadata_inventory_move", "node=" .. name)
	end
	local answer = core.run_callbacks(core.registered_allow_player_inventory_actions, 5, o, "move", place.ref,
		{ from_list = a.from_list, to_list = a.to_list, from_index = a.from_i + 1, to_index = a.to_i + 1, count = count })
	return type(answer) == "number" and floor(answer) or count
end
-- `what` is "put" or "take".
local function allow(what, place, list, i, item, o)
	if place.kind == "detached" then
		local f = detached_callback(place.name, "allow_" .. what)
		if not f then return item._count end
		return integer(f(place.ref, list, i + 1, copy(item), o), "allow_" .. what, "name=" .. place.name)
	elseif place.kind == "node" then
		local f, name = node_callback(place, "allow_metadata_inventory_" .. what)
		if not f then return f == false and 0 or item._count end
		return integer(f(E.push_vector(place.x, place.y, place.z), list, i + 1, copy(item), o),
			"allow_metadata_inventory_" .. what, "node=" .. name)
	end
	local answer = core.run_callbacks(core.registered_allow_player_inventory_actions, 5, o, what, place.ref,
		{ listname = list, index = i + 1, stack = copy(item) })
	return type(answer) == "number" and floor(answer) or item._count
end
local function moved(a, count, o)
	local place = a.from
	if place.kind == "detached" then
		local f = detached_callback(place.name, "on_move")
		if f then f(place.ref, a.from_list, a.from_i + 1, a.to_list, a.to_i + 1, count, o) end
	elseif place.kind == "node" then
		local f = node_callback(a.from, "on_metadata_inventory_move")
		if f then f(E.push_vector(place.x, place.y, place.z), a.from_list, a.from_i + 1, a.to_list, a.to_i + 1, count, o) end
	else
		core.run_callbacks(core.registered_on_player_inventory_actions, 0, o, "move", place.ref,
			{ from_list = a.from_list, to_list = a.to_list, from_index = a.from_i + 1, to_index = a.to_i + 1, count = count })
	end
end
local function report(what, place, list, i, item, o)
	if place.kind == "detached" then
		local f = detached_callback(place.name, "on_" .. what)
		if f then f(place.ref, list, i + 1, copy(item), o) end
	elseif place.kind == "node" then
		local f = node_callback(place, "on_metadata_inventory_" .. what)
		if f then f(E.push_vector(place.x, place.y, place.z), list, i + 1, copy(item), o) end
	else
		core.run_callbacks(core.registered_on_player_inventory_actions, 0, o, what, place.ref,
			{ listname = list, index = i + 1, stack = copy(item) })
	end
end

-- Moving -------------------------------------------------------------------------------------------------------------

local function swapped(a)
	return { from = a.to, from_list = a.to_list, from_i = a.to_i, to = a.from, to_list = a.from_list, to_i = a.from_i }
end
local function take(list, i, count)
	local item = list[i + 1]
	if count == 0 or item._count == 0 then return Stack() end
	return item:take_item(count)
end
local function whole_stack(item, count)
	item = copy(item)
	if count == 0 then return Stack() end
	item._count = count
	return item
end
-- Moves items between two slots. Returns what was moved, and whether the slots were swapped.
local function move_item(from, i, to, j, count, swap)
	if from == to and i == j then return Stack(), false end
	local items = take(from, i, count)
	local left = copy(items)
	merge(to[j + 1], left)
	if left._count == 0 then return items, false end
	local rest = left._count
	items = whole_stack(items, items._count - rest)
	-- Stacks larger than allowed stay possible.
	left._count = rest + from[i + 1]._count
	from[i + 1] = left
	if items._count > 0 or not swap then return items, false end
	items = from[i + 1]
	from[i + 1], to[j + 1] = to[j + 1], items
	return copy(items), true
end
local function enough(allowed, wanted) return allowed == -1 or allowed >= wanted end

-- One move from slot to slot. Returns how many items it moved.
local function move(a, o, somewhere)
	local from, to = list_at(a.from, a.from_list), list_at(a.to, a.to_list)
	if not from or not to then return 0 end
	if a.from_i < 0 or a.from_i >= from.size or a.to_i < 0 or a.to_i >= to.size then return 0 end
	if from == to and a.from_i == a.to_i then return 0 end
	local same = a.from.key == a.to.key
	local count, can_take, can_put, was_from, was_to, items, did_swap
	with_locked(from, to, function()
		local item = copy(item_at(from, a.from_i))
		if a.count > 0 and a.count < item._count then item._count = a.count end
		if item._count == 0 then
			count = 0
			return
		end
		local rest = copy(item)
		merge(copy(item_at(to, a.to_i)), rest)
		local swap = rest._count > 0 and rest._count == item._count and not somewhere
		count = item._count - rest._count
		if somewhere and count == 0 then return end
		if swap then
			item = copy(item_at(from, a.from_i))
			count = item._count
		end
		item._count = count
		local expected = swap
		if same then
			can_take = allow_move(a, count, o)
			swap = swap and enough(can_take, count)
			if swap then
				local back = item_at(to, a.to_i)._count
				can_put = allow_move(swapped(a), back, o)
				swap = enough(can_put, back)
			else
				can_put = can_take
			end
		else
			can_put = allow("put", a.to, a.to_list, a.to_i, item, o)
			can_take = allow("take", a.from, a.from_list, a.from_i, item, o)
			swap = swap and enough(can_take, count) and enough(can_put, count)
			if swap then
				-- What comes back has to be allowed too.
				local other = copy(item_at(to, a.to_i))
				local back_put = allow("put", a.from, a.from_list, a.from_i, other, o)
				local back_take = allow("take", a.to, a.to_list, a.to_i, other, o)
				swap = enough(back_put, other._count) and enough(back_take, other._count)
			end
		end
		if swap ~= expected then can_take, can_put = 0, 0 end
		if can_take ~= -1 then count = min(can_take, count) end
		if can_put ~= -1 then count = min(can_put, count) end
		count = max(0, min(count, item_at(from, a.from_i)._count))
		if count == 0 then
			-- The client may have moved it already.
			if a.from.kind == "player" then E.inventory_mispredicted(o, a.from_list) end
			if a.to.kind == "player" then E.inventory_mispredicted(o, a.to_list) end
			return
		end
		was_from, was_to = copy(item_at(from, a.from_i)), copy(item_at(to, a.to_i))
		items, did_swap = move_item(from, a.from_i, to, a.to_i, count, swap)
		count = items._count
		-- -1 means that a source never runs out, or that a destination swallows what it gets.
		if can_take == -1 then
			if not somewhere and was_from._item ~= was_to._item then
				for i = 1, to.size do
					if to[i]._count == 0 then
						to[i] = copy(was_to)
						break
					end
				end
			end
			if count > 0 or did_swap then from[a.from_i + 1] = copy(was_from) end
		end
		if can_put == -1 then
			to[a.to_i + 1] = copy(was_to)
			if did_swap then
				from[a.from_i + 1] = copy(was_from)
				take(from, a.from_i, count)
			end
		end
	end)
	if not items or somewhere and count == 0 then return 0 end

	local back = swapped(a)
	local function other_item()
		local list = did_swap and list_at(a.from, a.from_list)
		return list and copy(item_at(list, a.from_i)) or nil
	end
	if same then
		moved(a, count, o)
		local other = other_item()
		if other then moved(back, other._count, o) end
	else
		local other = other_item()
		if other and other._count == 0 then other = nil end
		report("take", a.from, a.from_list, a.from_i, items, o)
		if other and list_at(a.to, a.to_list) then report("take", a.to, a.to_list, a.to_i, other, o) end
		if list_at(a.to, a.to_list) then report("put", a.to, a.to_list, a.to_i, items, o) end
		if other and list_at(a.to, a.to_list) then report("put", a.from, a.from_list, a.from_i, other, o) end
		E.inventory_changed(a.to.ref)
	end
	E.inventory_changed(a.from.ref)
	return count
end
-- Moves items to wherever they fit in the other list: first to slots with something in them.
local function move_somewhere(a, o)
	if not list_at(a.from, a.from_list) then return end
	for pass = 1, 2 do
		local i = 0
		while a.count > 0 do
			local to = list_at(a.to, a.to_list)
			if not to or i >= to.size then break end
			if (to[i + 1]._count == 0) == (pass == 2) then
				a.to_i = i
				a.count = a.count - move(a, o, true)
			end
			i = i + 1
		end
	end
end

-- Dropping and crafting ----------------------------------------------------------------------------------------------

-- Has the item's `on_drop` run. Returns how many items are left.
local function drop_item(item, o)
	local f = E.item_callback(item:get_name(), "on_drop")
	if not f then return item._count end
	local pos = E.body_of(E.object_state(o)).pos
	local left = f(copy(item), o, E.push_vector(pos[0] / 10, pos[1] / 10, pos[2] / 10))
	return left == nil and item._count or read(left)._count
end
local function drop(a, o)
	local list = list_at(a.from, a.from_list)
	if not list then return end
	if a.from_i < 0 or a.from_i >= list.size then
		return E.log(2, ('IDropAction::apply(): FAIL: index %d out of bounds (list "%s", size %d)'):format(a.from_i, a.from_list, list.size))
	end
	local item = copy(item_at(list, a.from_i))
	if item._count == 0 then return end
	local dropped = 0
	with_locked(list, list, function()
		local count = item._count
		if a.count ~= 0 and a.count < count then count = a.count end
		item._count = count
		local can_take = allow("take", a.from, a.from_list, a.from_i, item, o)
		item = copy(item_at(list, a.from_i))
		if can_take ~= -1 and can_take < count then count = max(0, can_take) end
		if count > 0 and item._count > 0 then
			item._count = count
			dropped = max(0, count - drop_item(item, o))
		end
		if dropped == 0 then
			if a.from.kind == "player" then E.inventory_mispredicted(o, a.from_list) end
			return
		end
		if can_take ~= -1 and take(list, a.from_i, dropped)._count ~= dropped then
			E.log(1, "Could not take dropped count of items")
		end
		E.inventory_changed(a.from.ref)
	end)
	if dropped == 0 then return end
	item._count = dropped
	report("take", a.from, a.from_list, a.from_i, item, o)
end

local function result_of(grid) return E.craft("normal", grid.width > 0 and grid.width or 3, E.copy_items(grid)) or Stack() end
local function asked(item, answer) return answer == nil and item or read(answer) end
local function craft(a, o)
	local inv = inventory_at(a.from)
	if not inv then return end
	local grid, result, main = find_list(inv, "craft"), find_list(inv, "craftresult"), find_list(inv, "main")
	if not grid or not result or result.size < 1 then return end
	local replacements, left = {}, a.count
	local function predict(item) return asked(item, core.craft_predict(copy(item), o, E.copy_items(grid), a.from.ref)) end
	local function fits(item)
		local rest = copy(item)
		merge(copy(result[1]), rest)
		return rest._count == 0
	end
	-- What recipes leave behind goes to the player, or to the ground when they have no room.
	local function give(item)
		if main then item = E.list_add(main, item) end
		while item._count > 0 do
			local rest = drop_item(item, o)
			if rest >= item._count then
				return E.log(1, "Couldn't drop replacement stack " .. E.stack_string(item) .. " because drop loop didn't decrease count.")
			end
			item._count = rest
		end
	end
	with_locked(grid, result, function()
		with_locked(main or grid, main or grid, function()
			local crafted = predict(result_of(grid))
			while crafted._count > 0 and fits(crafted) do
				local before, items = E.copy_items(grid), E.copy_items(grid)
				local output, extra = E.craft("normal", grid.width > 0 and grid.width or 3, items)
				if output then
					crafted = output
					for i = 1, grid.size do grid[i] = items[i] end
				else
					crafted = Stack()
				end
				crafted = asked(crafted, core.on_craft(copy(crafted), o, before, a.from.ref))
				merge(result[1], copy(crafted))
				E.inventory_changed(a.from.ref)
				for _, item in ipairs(extra or {}) do
					item = copy(item)
					for _, known in ipairs(replacements) do if item._count > 0 and known._item == item._item then merge(known, item) end end
					replacements[#replacements + 1] = item
				end
				E.log(3, ("%s crafts %s"):format(E.describe_object(E.object_state(o)), E.stack_string(crafted)))
				if left == 1 then break end
				if left > 1 then left = left - 1 end
				crafted = predict(result_of(grid))
			end
			for _, item in ipairs(replacements) do if item._count > 0 then give(item) end end
		end)
	end)
end

-- INVENTORY_ACTION: a line of text that says what the player did.
E.on_message(0x31, function(c)
	local s = E.object_state(c.player)
	if not s then return end
	local words = {}
	for word in (R.rest() .. " "):gmatch("([^ ]*) ") do words[#words + 1] = word end
	local kind = words[1]
	if kind ~= "Move" and kind ~= "MoveSomewhere" and kind ~= "Drop" and kind ~= "Craft" then return end
	local a = { count = number_in(words[2]) % 65536, from = read_place(words[3] or "", s.name) }
	local moving = kind == "Move" or kind == "MoveSomewhere"
	if kind ~= "Craft" then a.from_list, a.from_i = words[4] or "", short(number_in(words[5])) end
	if moving then a.to, a.to_list, a.to_i = read_place(words[6] or "", s.name), words[7] or "", short(number_in(words[8])) end

	-- Whatever happens, the client gets the lists again, because it may have guessed wrong. Not those of detached
	-- inventories, which it does not guess about.
	local function touch(place, list)
		if place.kind == "detached" then return end
		if place.kind ~= "player" or place.name == s.name then E.inventory_changed(place.ref) end
		if place.kind == "player" and place.name == s.name and list then E.inventory_mispredicted(c.player, list) end
	end
	touch(a.from, a.from_list)
	-- The other inventory. Of a player each list is noted, because clients get those one by one.
	if moving and (a.to.key ~= a.from.key or a.to.kind == "player") then touch(a.to, a.to_list) end

	local interacts = c.privs.interact
	local function may_use(place)
		if place.kind == "player" then return place.name == s.name end
		if not interacts then return false end
		if place.kind == "node" then return E.within_reach(s, place.x * 10, place.y * 10, place.z * 10, "inventory") end
		local d = E.detached[place.name]
		return d ~= nil and (d.owner == "" or d.owner == s.name)
	end
	if moving then
		if not may_use(a.from) or not may_use(a.to) then return end
		if a.from_list == "craftpreview" or a.to_list == "craftpreview" or a.to_list == "craftresult" then return end
		if kind == "Move" then move(a, c.player, false) else move_somewhere(a, c.player) end
	elseif kind == "Drop" then
		if a.from_list == "craftpreview" or not interacts or not may_use(a.from) or s.hp == 0 then return end
		drop(a, c.player)
	else
		if not interacts or not may_use(a.from) then return end
		craft(a, c.player)
	end
end)
