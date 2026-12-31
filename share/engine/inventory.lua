-- Inventories: lists of item stacks that belong to a player, a node, or to a mod ("detached").
local E, core = ...
local text, number, floor = E.text, E.number, math.floor
local Stack, read, copy, merge, fields = E.Stack, E.read_stack, E.copy_stack, E.merge_stacks, E.stack_fields
local MAX_SLOTS = 65535

-- An inventory is an array of lists; each list is { name, size, width, [1..size] = stack }.
local function find_list(inv, name)
	for i, list in ipairs(inv) do if list.name == name then return list, i end end
end
E.find_list = find_list

-- Lists that are in use, because a player moves something in them, stay as they are. See inventory_actions.lua.
local function check_unlocked(list)
	if (list.locked or 0) > 0 then
		error(("InventoryList '%s' is currently in use and cannot be deleted or resized."):format(list.name), 4)
	end
end
local function resize(list, size)
	if size ~= list.size then check_unlocked(list) end
	for i = list.size + 1, size do list[i] = Stack() end
	for i = size + 1, list.size do list[i] = nil end
	list.size = size
end
local function add_list(inv, name, size)
	if size > MAX_SLOTS then error("inventory list: too many slots", 3) end
	local list = find_list(inv, name)
	if list then
		resize(list, size)
		for i = 1, size do list[i] = Stack() end
		return list
	end
	if name:find(" ", 1, true) then return nil end
	list = { name = name, size = 0, width = 0 }
	resize(list, size)
	inv[#inv + 1] = list
	return list
end
local function delete_list(inv, name)
	local list, i = find_list(inv, name)
	if not i then return end
	check_unlocked(list)
	table.remove(inv, i)
end
E.add_list = add_list

-- Adds to stacks that already hold the item, then to empty slots. Returns what is left.
local function add_item(list, item)
	local left = copy(item)
	for pass = 1, 2 do
		for i = 1, list.size do
			if left._count == 0 then return left end
			if (list[i]._count == 0) == (pass == 2) then merge(list[i], left) end
		end
	end
	return left
end
E.list_add = add_item

local function same_item(a, b, match_meta)
	return a._item == b._item and (not match_meta or E.same_fields(fields(a), fields(b)))
end
local function contains(list, item, match_meta)
	local count = item._count
	for i = list.size, 1, -1 do
		if count <= 0 then return true end
		if same_item(list[i], item, match_meta) then count = count - list[i]._count end
	end
	return count <= 0
end
local function remove(list, item, match_meta)
	local removed = Stack()
	for i = list.size, 1, -1 do
		if same_item(list[i], item, match_meta) and list[i]._count > 0 then
			local taken = list[i]:take_item(item._count - removed._count)
			merge(removed, taken)
			-- Stacks larger than allowed stay possible.
			removed._count = removed._count + taken._count
			if removed._count == item._count then break end
		end
	end
	return removed
end

-- Reads a table of items. Slots may be left out.
local function read_items(t)
	if type(t) ~= "table" then error("bad argument (table expected, got " .. type(t) .. ")", 3) end
	local items, highest = {}, 0
	for key, value in pairs(t) do
		key = floor(number(key, 1))
		if key < 1 or key > MAX_SLOTS then error("Invalid inventory list index", 3) end
		items[key] = read(value)
		if key > highest then highest = key end
	end
	return items, highest
end
E.read_items = read_items
local function set_list(inv, name, t, size)
	if t == nil then return delete_list(inv, name) end
	local items, highest = read_items(t)
	local list = add_list(inv, name, size or highest)
	if not list then error("inventory list: cannot create list named '" .. name .. "'", 3) end
	for i = 1, list.size do list[i] = items[i] or list[i] end
end
local function copy_items(list)
	local out = {}
	for i = 1, list.size do out[i] = copy(list[i]) end
	return out
end

E.set_list, E.copy_items = set_list, copy_items

-- As text, the way worlds and the network keep it.
function E.write_inventory(inv)
	local out = {}
	for _, list in ipairs(inv) do
		out[#out + 1] = "List " .. list.name .. " " .. list.size .. "\nWidth " .. list.width .. "\n"
		for i = 1, list.size do
			local item = E.stack_string(list[i])
			out[#out + 1] = item == "" and "Empty\n" or "Item " .. item .. "\n"
		end
		out[#out + 1] = "EndInventoryList\n"
	end
	out[#out + 1] = "EndInventory\n"
	return table.concat(out)
end
function E.read_inventory(s)
	local inv, list, slot = {}, nil, 0
	for line in s:gmatch("([^\n]*)\n") do
		local word, rest = line:match("^(%S*) ?(.*)$")
		if list then
			if word == "EndInventoryList" or word == "end" then
				list = nil
			elseif word == "Width" then
				list.width = tonumber(rest) or error("incorrect width property", 0)
			elseif word == "Item" or word == "Empty" then
				slot = slot + 1
				if slot > list.size then error("too many items", 0) end
				list[slot] = word == "Item" and read(rest) or Stack()
			elseif word == "Keep" then
				slot = slot + 1
			end
		elseif word == "EndInventory" or word == "end" then
			return inv
		elseif word == "List" then
			local name, size = rest:match("^(%S*) (%d+)")
			if not name then error("damaged inventory list", 0) end
			list, slot = add_list(inv, name, tonumber(size)), 0
		end
	end
	error("Malformatted inventory (damaged?). " .. #inv .. " lists read.", 0)
end

-- References ---------------------------------------------------------------------------------------------------------

local detached = {}
E.detached = detached
-- Finds the inventory a reference stands for: nil once it is gone. Players and nodes add themselves here.
local finders = { detached = function(ref) return detached[ref._name] and detached[ref._name].inventory end }
E.inventory_finders = finders
-- Told about each change, so that viewers can be sent the new contents.
E.inventory_changed = function() end

local m = {}
local meta = E.class("InvRef", m)
local function inventory_of(ref)
	if not E.is(ref, m) then error("bad argument #1 (InvRef expected)", 3) end
	return finders[ref._kind](ref)
end
local function list_of(ref, name)
	local inv = inventory_of(ref)
	return inv and find_list(inv, text(name, 1, 3))
end
local function changed(ref) E.inventory_changed(ref) end

function m.is_empty(ref, name)
	local list = list_of(ref, name)
	for i = 1, list and list.size or 0 do if list[i]._count > 0 then return false end end
	return true
end
function m.get_size(ref, name)
	local list = list_of(ref, name)
	return list and list.size or 0
end
function m.get_width(ref, name)
	local list = list_of(ref, name)
	return list and list.width or 0
end
function m.set_size(ref, name, size)
	local inv = inventory_of(ref)
	name, size = text(name, 1), floor(number(size, 2))
	if size < 0 or not inv then return false end
	if size == 0 then
		delete_list(inv, name)
	else
		local list = find_list(inv, name)
		if size > MAX_SLOTS then error("inventory list: too many slots", 2) end
		if list then resize(list, size) elseif not add_list(inv, name, size) then return false end
	end
	changed(ref)
	return true
end
function m.set_width(ref, name, width)
	local list = list_of(ref, name)
	width = floor(number(width, 2))
	if width < 0 or not list then return false end
	list.width = width
	changed(ref)
	return true
end
local function slot(list, i)
	i = floor(number(i, 2, 3))
	return list and i >= 1 and i <= list.size and i or nil
end
function m.get_stack(ref, name, i)
	local list = list_of(ref, name)
	i = slot(list, i)
	return i and copy(list[i]) or Stack()
end
function m.set_stack(ref, name, i, item)
	local list = list_of(ref, name)
	i = slot(list, i)
	item = read(item)
	if not i then return false end
	list[i] = item
	changed(ref)
	return true
end
function m.get_list(ref, name)
	local list = list_of(ref, name)
	return list and copy_items(list) or nil
end
function m.set_list(ref, name, items)
	local inv = inventory_of(ref)
	if not inv then return end
	name = text(name, 1)
	local list = find_list(inv, name)
	set_list(inv, name, items, list and list.size)
	changed(ref)
end
function m.get_lists(ref)
	local inv = inventory_of(ref)
	if not inv then return end
	local out = {}
	for _, list in ipairs(inv) do out[list.name] = copy_items(list) end
	return out
end
function m.set_lists(ref, lists)
	local inv = inventory_of(ref)
	if not inv then return end
	if type(lists) ~= "table" then error("bad argument #1 to 'set_lists' (table expected)", 2) end
	-- Built aside, so that nothing changes when an item cannot be read.
	local new = {}
	for name, items in pairs(lists) do set_list(new, text(name, 1), items) end
	for _, list in ipairs(inv) do check_unlocked(list) end
	for i = math.max(#inv, #new), 1, -1 do inv[i] = new[i] end
	changed(ref)
end
function m.add_item(ref, name, item)
	local list = list_of(ref, name)
	item = read(item)
	if not list then return item end
	local left = add_item(list, item)
	if left._count ~= item._count then changed(ref) end
	return left
end
function m.room_for_item(ref, name, item)
	local list = list_of(ref, name)
	local left = read(item)
	for i = 1, list and list.size or 0 do
		merge(copy(list[i]), left)
		if left._count == 0 then return true end
	end
	return false
end
function m.contains_item(ref, name, item, match_meta)
	local list = list_of(ref, name)
	item = read(item)
	return list ~= nil and contains(list, item, match_meta)
end
function m.remove_item(ref, name, item, match_meta)
	local list = list_of(ref, name)
	item = read(item)
	if not list then return Stack() end
	local removed = remove(list, item, match_meta)
	if removed._count > 0 then changed(ref) end
	return removed
end
function m.get_location(ref)
	inventory_of(ref)
	if ref._kind == "node" then return { type = "node", pos = E.push_vector(ref._x, ref._y, ref._z) } end
	return { type = ref._kind, name = ref._name }
end

function E.inventory_ref(kind, name, x, y, z)
	return setmetatable({ _kind = kind, _name = name, _x = x, _y = y, _z = z }, meta)
end

function core.create_detached_inventory_raw(name, player)
	name = text(name, 1)
	local old = detached[name]
	detached[name] = { inventory = {}, owner = player ~= nil and text(player, 2) or old and old.owner or "" }
	local ref = E.inventory_ref("detached", name)
	changed(ref)
	-- Clients hear of it while it is still empty, and of what is put in with the step.
	if E.detached_made then E.detached_made(name) end
	return ref
end
function core.remove_detached_inventory_raw(name)
	name = text(name, 1)
	if not detached[name] then return false end
	local ref = E.inventory_ref("detached", name)
	changed(ref)
	local owner = detached[name].owner
	detached[name] = nil
	if E.detached_gone then E.detached_gone(name, owner) end
	return true
end
function core.get_inventory(where)
	if type(where) ~= "table" then error("bad argument #1 to 'get_inventory' (table expected)", 2) end
	local ref
	if where.type == "node" then
		local x, y, z = E.read_vector(where.pos)
		ref = E.inventory_ref("node", nil, floor(x + 0.5), floor(y + 0.5), floor(z + 0.5))
	else
		ref = E.inventory_ref(text(where.type, 1), where.name ~= nil and text(where.name, 1) or "")
	end
	return finders[ref._kind] and finders[ref._kind](ref) and ref or nil
end
