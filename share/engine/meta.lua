-- Text, inventories and timers that belong to nodes. Lua keeps the metadata of the blocks that mods looked at and hands
-- it back to the engine before anything is saved or sent.
local E, core = ...
local ffi, bit, text = E.ffi, bit, E.text
local band, rshift, arshift = bit.band, bit.rshift, bit.arshift
local type, pairs, ipairs, next, setmetatable = type, pairs, ipairs, next, setmetatable
local node_pos = E.node_pos

-- One number for a block position.
local function key_of(x, y, z) return (x + 32768) + (y + 32768) * 65536 + (z + 32768) * 4294967296 end
local function place_of(key)
	return key % 65536 - 32768, math.floor(key / 65536) % 65536 - 32768, math.floor(key / 4294967296) - 32768
end
local function index_in(x, y, z) return band(z, 15) * 256 + band(y, 15) * 16 + band(x, 15) end

-- For each block a table from the index of a node to { fields, private, inventory or its text }. Changed blocks are
-- also in `dirty`.
local blocks, dirty = {}, {}

local u32 = ffi.typeof("const struct { uint8_t a, b, c, d; } *")
local function parse(data)
	local out, at = {}, 0
	local p = ffi.cast("const char *", data)
	local function take()
		local n = ffi.cast(u32, p + at)
		at = at + 4
		return n.a + n.b * 256 + n.c * 65536 + n.d * 16777216
	end
	local function string()
		local n = take()
		at = at + n
		return ffi.string(p + at - n, n)
	end
	while at < #data do
		local index = take()
		local m = { fields = {}, private = {} }
		for _ = 1, take() do
			local name = string()
			m.fields[name] = string()
			if take() ~= 0 then m.private[name] = true end
		end
		m.text = string()
		out[index] = m
	end
	return out
end

-- The metadata of a block, from disk if need be; nil when there is no such block.
local function block_metas(x, y, z)
	local key = key_of(x, y, z)
	local metas = blocks[key]
	if metas then return metas, key end
	if not E.world_handle then return end
	local data = E.answer(E.bl_meta_get(E.world_handle, x, y, z))
	if not data then return end
	metas = parse(data)
	blocks[key] = metas
	return metas, key
end

local function find(x, y, z, create)
	local metas, key = block_metas(arshift(x, 4), arshift(y, 4), arshift(z, 4))
	if not metas then return end
	local index = index_in(x, y, z)
	local m = metas[index]
	if not m and create then
		m = { fields = {}, private = {}, inventory = {} }
		metas[index] = m
	end
	return m, metas, key, index
end

local function inventory(m)
	if not m.inventory then
		m.inventory = m.text == "" and {} or E.read_inventory(m.text)
		m.text = nil
	end
	return m.inventory
end

local function number(n) return string.char(band(n, 255), band(rshift(n, 8), 255), band(rshift(n, 16), 255), rshift(n, 24)) end
local function pack(metas)
	local out, n = {}, 0
	local function add(s)
		n = n + 1
		out[n] = s
	end
	local order = {}
	for index in pairs(metas) do order[#order + 1] = index end
	table.sort(order)
	for _, index in ipairs(order) do
		local m = metas[index]
		local inv = m.text or (#m.inventory > 0 or next(m.fields)) and E.write_inventory(m.inventory) or ""
		if next(m.fields) or #inventory(m) > 0 then
			local names = {}
			for name in pairs(m.fields) do names[#names + 1] = name end
			table.sort(names)
			add(number(index))
			add(number(#names))
			for _, name in ipairs(names) do
				local value = m.fields[name]
				add(number(#name)) add(name)
				add(number(#value)) add(value)
				add(number(m.private[name] and 1 or 0))
			end
			add(number(#inv)) add(inv)
		end
	end
	return table.concat(out)
end

-- Gives everything that changed to the engine.
function E.flush_metadata()
	for key in pairs(dirty) do
		local data = pack(blocks[key])
		local x, y, z = place_of(key)
		if E.bl_meta_set(E.world_handle, x, y, z, data, #data) == 0 then
			E.log(1, ("Metadata of the block (%d,%d,%d) could not be kept"):format(x, y, z))
		end
	end
	if next(dirty) then dirty = {} end
end

function E.forget_meta(x, y, z)
	local m, metas, key, index = find(x, y, z, false)
	if m then
		metas[index] = nil
		dirty[key] = true
	end
end
function E.forget_block(x, y, z)
	local key = key_of(x, y, z)
	blocks[key], dirty[key] = nil, nil
end

-- What `core.get_meta` returns ---------------------------------------------------------------------------------------

local function changed(o, name)
	local m, metas, key, index = find(o._x, o._y, o._z, false)
	if not m then return end
	E.note_meta(o._x, o._y, o._z, name and m.private[name])
	if next(m.fields) == nil and #inventory(m) == 0 then metas[index] = nil end
	dirty[key] = true
end
local ref_meta, methods = E.metadata_class("NodeMetaRef", function(o, create)
	local m = find(o._x, o._y, o._z, create)
	return m and m.fields
end, changed)

local function own(o)
	if not E.is(o, methods) then error("bad argument #1 (NodeMetaRef expected)", 3) end
	return o
end
function methods.get_inventory(o)
	own(o)
	find(o._x, o._y, o._z, true)
	return E.inventory_ref("node", nil, o._x, o._y, o._z)
end
function methods.mark_as_private(o, names)
	local m = find(own(o)._x, o._y, o._z, true)
	if not m then return end
	local any = false
	local function mark(name)
		if not m.private[name] then m.private[name], any = true, true end
	end
	if type(names) == "table" then
		for _, name in ipairs(names) do
			if type(name) ~= "string" then error("bad argument #2 to 'mark_as_private' (string expected, got " .. type(name) .. ")", 2) end
			mark(name)
		end
	elseif type(names) == "string" or type(names) == "number" then
		mark(tostring(names))
	end
	if any then changed(o) end
end
function methods.to_table(o)
	local m = find(own(o)._x, o._y, o._z, true)
	if not m then return nil end
	local out = { fields = {}, inventory = {} }
	for k, v in pairs(m.fields) do out.fields[k] = v end
	for _, list in ipairs(inventory(m)) do out.inventory[list.name] = E.copy_items(list) end
	return out
end
function methods.from_table(o, t)
	E.forget_meta(own(o)._x, o._y, o._z)
	if type(t) ~= "table" then return true end
	local m = find(o._x, o._y, o._z, true)
	if not m then return false end
	if type(t.fields) == "table" then
		for k, v in pairs(t.fields) do
			k = text(k, 1)
			if type(v) == "number" then
				E.deprecated("Passing `fields` with number values is deprecated and may result in loss of precision.")
			end
			v = text(v, 1)
			m.fields[k] = v ~= "" and v or nil
		end
	end
	if type(t.inventory) == "table" then
		for name, list in pairs(t.inventory) do E.set_list(m.inventory, text(name, 1), list) end
	end
	changed(o)
	return true
end

function core.get_meta(pos)
	if not E.world_handle then return end
	local x, y, z = node_pos(pos)
	return setmetatable({ _ref = true, _x = x, _y = y, _z = z }, ref_meta)
end

function E.inventory_finders.node(ref)
	local m = find(ref._x, ref._y, ref._z, false)
	return m and inventory(m)
end
local before = E.inventory_changed
function E.inventory_changed(ref)
	if ref._kind ~= "node" then return before(ref) end
	E.note_meta(ref._x, ref._y, ref._z)
	-- Metadata stays when its last list goes, unlike when its last field does.
	local m, _, key = find(ref._x, ref._y, ref._z, false)
	if m then dirty[key] = true end
end
-- Whether a node has metadata with nothing in it. The engine does not know about that.
function E.has_blank_meta(x, y, z)
	local m = find(x, y, z, false)
	return m ~= nil and next(m.fields) == nil and #inventory(m) == 0
end

function core.find_nodes_with_meta(pos1, pos2)
	if not E.world_handle then return end
	local x1, y1, z1 = E.strict_pos(pos1)
	local x2, y2, z2 = E.strict_pos(pos2)
	x1, y1, z1, x2, y2, z2 = E.sorted(x1, y1, z1, x2, y2, z2)
	local out = {}
	for bz = arshift(z1, 4), arshift(z2, 4) do for by = arshift(y1, 4), arshift(y2, 4) do for bx = arshift(x1, 4), arshift(x2, 4) do
		local hits = {}
		for index in pairs(block_metas(bx, by, bz) or {}) do
			local x, y, z = bx * 16 + band(index, 15), by * 16 + band(rshift(index, 4), 15), bz * 16 + rshift(index, 8)
			if x >= x1 and x <= x2 and y >= y1 and y <= y2 and z >= z1 and z <= z2 then
				-- By x, then y, then z.
				hits[#hits + 1] = band(index, 15) * 256 + band(index, 0xf0) + rshift(index, 8)
			end
		end
		table.sort(hits)
		for _, h in ipairs(hits) do
			out[#out + 1] = E.push_vector(bx * 16 + rshift(h, 8), by * 16 + band(rshift(h, 4), 15), bz * 16 + band(h, 15))
		end
	end end end
	return out
end

-- Timers -------------------------------------------------------------------------------------------------------------

local timer_methods = {}
local timer_meta = E.class("NodeTimerRef", timer_methods)
local function single(value, n)
	value = E.number(value, n, 3)
	if value ~= value or value == math.huge or value == -math.huge then error("Invalid number value (NaN or infinity)", 3) end
	local f = E.f32(value)
	if f == math.huge or f == -math.huge then error("Number value is out-of-range for float", 3) end
	return f
end
local function timer(o, what, timeout, elapsed)
	if not E.is(o, timer_methods) then error("bad argument #1 (NodeTimerRef expected)", 3) end
	return E.bl_timer(E.world_handle, o._x, o._y, o._z, what, timeout or 0, elapsed or 0)
end
function timer_methods.set(o, timeout, elapsed) timer(o, 2, single(timeout, 1), single(elapsed, 2)) end
function timer_methods.start(o, timeout) timer(o, 2, single(timeout, 1), 0) end
function timer_methods.stop(o) timer(o, 3) end
function timer_methods.is_started(o) return timer(o, 0) ~= 0 end
function timer_methods.get_timeout(o) return timer(o, 0) end
function timer_methods.get_elapsed(o) return timer(o, 1) end
function core.get_node_timer(pos)
	if not E.world_handle then return end
	local x, y, z = node_pos(pos)
	return setmetatable({ _x = x, _y = y, _z = z }, timer_meta)
end
