-- Item definitions and item stacks.
local E, core = ...
local ffi, text = E.ffi, E.text
local type, tostring, tonumber, floor, pairs, next = type, tostring, tonumber, math.floor, pairs, next

-- Definitions as the engine needs them ------------------------------------------------------------------------------

-- Every item name seen has a number. `defs` holds what the engine uses of the definition; unknown items have none.
local ids, names, defs, aliases = { [""] = 0 }, { [0] = "" }, {}, {}
E.item_ids, E.item_names, E.item_defs, E.aliases = ids, names, defs, aliases

local function id_of(name)
	local id = ids[name]
	if not id then
		id = #names + 1
		ids[name], names[id] = id, name
	end
	return id
end

local MAX_NODES = 65535 - 6553
local AIR, IGNORE = 126, 127
-- Node ids: the engine's own nodes come first, others get the lowest free number in the order they are registered.
local node_ids, node_names = { unknown = 125, air = AIR, ignore = IGNORE }, { [125] = "unknown", [AIR] = "air", [IGNORE] = "ignore" }
local next_node = 0
E.node_ids, E.node_names = node_ids, node_names

function core.register_item_raw(def)
	if type(def) ~= "table" then error("bad argument #1 to 'register_item_raw' (table expected)", 2) end
	local name = text(def.name, 1)
	E.definitions_changed = true
	local stack_max = tonumber(def.stack_max) or 99
	defs[id_of(name)] = { tool = def.type == "tool", node = def.type == "node", stack_max = stack_max == 0 and 1 or stack_max, def = def,
		caps = type(def.tool_capabilities) == "table" and E.read_caps(def.tool_capabilities) or nil,
		wear_bar = def.wear_color ~= nil and E.read_wear_bar(def.wear_color) or nil }
	if def.type == "node" and name ~= "ignore" then
		if name == "" then error("Cannot register node with empty name", 2) end
		if not node_ids[name] then
			while node_names[next_node] do next_node = next_node + 1 end
			if next_node >= MAX_NODES then
				error("Number of registerable nodes (about " .. MAX_NODES .. ") exceeded: " .. name, 2)
			end
			node_ids[name], node_names[next_node] = next_node, name
		end
	end
end
function core.unregister_item_raw(name)
	defs[id_of(text(name, 1))] = nil
	E.definitions_changed = true
end
function core.register_alias_raw(name, to)
	name, to = text(name, 1), text(to, 2)
	if not defs[ids[name] or -1] then aliases[name] = to end
end
function core.get_content_id(name)
	name = text(name, 1)
	local real = aliases[name] or name
	local id = node_ids[real]
	if not id then
		error("Unknown node: " .. real .. (real ~= name and " (from alias " .. name .. ")" or ""), 2)
	end
	return id
end
function core.get_name_from_content_id(id) return node_names[E.number(id, 1)] or "unknown" end

-- Metadata that belongs to no node -----------------------------------------------------------------------------------

-- Fields of a stack that has any. Text and numbers only.
local fields_of = setmetatable({}, { __mode = "k" })

local function same_fields(a, b)
	if a == b then return true end
	for k, v in pairs(a or {}) do if not b or b[k] ~= v then return false end end
	for k in pairs(b or {}) do if not a or a[k] == nil then return false end end
	return true
end
E.same_fields = same_fields

-- Stacks -------------------------------------------------------------------------------------------------------------

-- Plain numbers only: mods can write to these fields, and nothing trusts them without a lookup.
ffi.cdef("typedef struct { int32_t _item; uint16_t _count, _wear; bool _fields; } bl_stack;")
local Stack = ffi.typeof("bl_stack")
local methods = {}
E.stack_methods = methods

local istype = ffi.istype
local function check(s)
	if not istype(Stack, s) then error("bad argument #1 (ItemStack expected)", 3) end
end
-- Items nobody defines behave like the item "unknown", which builtin defines.
local function def_of(s) return defs[s._item] or defs[ids.unknown] end
E.stack_def, E.check_stack = def_of, check
local function stack_max(s)
	local def = def_of(s)
	return def and def.stack_max or 99
end
local function fields(s) return s._fields and fields_of[s] or nil end
local function set_fields(s, f)
	if f and next(f) ~= nil then
		fields_of[s], s._fields = f, true
	elseif s._fields then
		fields_of[s], s._fields = nil, false
	end
end
E.stack_fields, E.set_stack_fields = fields, set_fields

local function clear(s)
	s._item, s._count, s._wear = 0, 0, 0
	if s._fields then set_fields(s, nil) end
end
local function copy_fields(f)
	if not f then return nil end
	local out = {}
	for k, v in pairs(f) do out[k] = v end
	return out
end
local function copy(s)
	local new = Stack(s._item, s._count, s._wear, false)
	if s._fields then set_fields(new, copy_fields(fields_of[s])) end
	return new
end
local function assign(s, from)
	s._item, s._count, s._wear = from._item, from._count, from._wear
	set_fields(s, copy_fields(fields(from)))
end
E.copy_stack = copy

local SPECIAL = { ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
-- Quotes text the way item strings need it, when they do.
local function quoted(s)
	if not s:find('[%z\1-\32"\127-\255]') then return s end
	return '"' .. s:gsub('[%z\1-\31"\\\127]', function(c) return SPECIAL[c] or ("\\u%04x"):format(c:byte()) end) .. '"'
end
local PLAIN = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
-- Reads a word or quoted text at `at`. Returns it with the place after it, or nothing when the quotes never end.
local function unquoted(s, at)
	if s:byte(at) ~= 34 then
		local stop = s:find(" ", at, true) or #s + 1
		return s:sub(at, stop - 1), stop
	end
	local out = {}
	at = at + 1
	while true do
		local stop = s:find('["\\]', at)
		if not stop then return nil end
		out[#out + 1] = s:sub(at, stop - 1)
		at = stop + 1
		if s:byte(stop) == 34 then return table.concat(out), at end
		local c = s:sub(at, at)
		if c == "" then return nil end
		at = at + 1
		if c == "u" then
			local code = tonumber(s:match("^%x%x%x%x", at) or "", 16)
			if not code then return nil end
			out[#out + 1] = string.char(code % 256)
			at = at + 4
		else
			out[#out + 1] = PLAIN[c] or c
		end
	end
end

local function write_fields(f)
	local keys, out = {}, { "\1" }
	for k in pairs(f) do keys[#keys + 1] = k end
	table.sort(keys)
	for _, k in ipairs(keys) do
		if k ~= "" or f[k] ~= "" then out[#out + 1] = k .. "\2" .. f[k] .. "\3" end
	end
	return quoted(table.concat(out))
end
local function read_fields(s)
	if s == "" then return nil end
	if s:byte(1) ~= 1 then return { [""] = s } end
	local out = {}
	for name, value in s:sub(2):gmatch("([^\2]*)\2([^\3]*)\3?") do out[name] = value end
	return out
end

local function to_string(s)
	if s._count == 0 then return "" end
	local name, f = quoted(names[s._item] or "unknown"), fields(s)
	if f then return name .. " " .. s._count .. " " .. s._wear .. " " .. write_fields(f) end
	if s._wear ~= 0 then return name .. " " .. s._count .. " " .. s._wear end
	if s._count ~= 1 then return name .. " " .. s._count end
	return name
end
E.stack_string = to_string

local function make(name, count, wear, f)
	name = aliases[name] or name
	count = count % 65536
	if name == "" or count == 0 then return Stack() end
	local id = id_of(name)
	local def = defs[id]
	local s = Stack(id, def and def.tool and 1 or count, wear % 65536, false)
	if f then set_fields(s, f) end
	return s
end

local function whole(s) return tonumber((s:match("^%s*([+-]?%d+)"))) end

-- Reads an item string: name, count, wear and metadata, each optional after the one before.
local function parse(s)
	local name, at = unquoted(s, 1)
	if not name or (at <= #s and s:sub(at, at) ~= " ") then
		E.log(2, "unable to create item from itemstring: " .. s)
		return Stack()
	end
	at = at + 1
	local stop = s:find(" ", at, true) or #s + 1
	local word = s:sub(at, stop - 1)
	if word == "" then return make(name, 1, 0) end
	local count = tonumber(word:match("^%s*([+-]?%d+)$"))
	if not count then
		E.log(2, "Failed to parse stack size '" .. word .. "' (name='" .. name .. "'). In a future engine version, this will result in an error.")
		count = 1
	elseif count ~= count % 65536 then
		E.log(2, "Out-of bounds stack count '" .. word .. "' (name='" .. name .. "').")
	end
	at = stop + 1
	stop = s:find(" ", at, true) or #s + 1
	word = s:sub(at, stop - 1)
	if word == "" then return make(name, count, 0) end
	local meta = stop < #s and unquoted(s, stop + 1) or ""
	return make(name, count, whole(word) or 0, read_fields(meta))
end

local function clean(s) return (tostring(s):gsub("[\1-\3]", "")) end

-- Turns whatever Lua code may pass for an item into a new stack.
local function read(value)
	if value == nil then return Stack() end
	if istype(Stack, value) then return copy(value) end
	if type(value) == "string" or type(value) == "number" then return parse(tostring(value)) end
	if type(value) ~= "table" then error("Expecting itemstack, itemstring, table or nil", 3) end
	local name = value.name
	if type(name) ~= "string" then
		E.deprecated("ItemStack({ ... }) constructed without a 'name' field. In a future engine version, this will result in an error.")
		name = ""
	elseif name:find(" ", 1, true) then
		E.deprecated("ItemStack({ ... }) constructed with 'name' containing space characters. In a future engine version, this will result in an error.")
	end
	local f
	if type(value.metadata) == "string" and value.metadata ~= "" then f = { [""] = clean(value.metadata) } end
	if type(value.meta) == "table" then
		f = f or {}
		for k, v in pairs(value.meta) do
			v = clean(v)
			f[clean(k)] = v ~= "" and v or nil
		end
	end
	return make(name, floor(tonumber(value.count) or 1), floor(tonumber(value.wear) or 0), f)
end
E.read_stack = read

function methods.is_empty(s) check(s) return s._count == 0 end
function methods.get_name(s) check(s) return names[s._item] or "" end
function methods.set_name(s, name)
	check(s)
	name = text(name, 1)
	if name == "" or s._count == 0 then clear(s) return false end
	s._item = id_of(name)
	return true
end
function methods.get_count(s) check(s) return s._count end
function methods.set_count(s, count)
	check(s)
	count = floor(E.number(count, 1))
	if count > 0 and count <= 65535 then s._count = count return true end
	clear(s)
	return false
end
function methods.get_wear(s) check(s) return s._wear end
function methods.set_wear(s, wear)
	check(s)
	wear = floor(E.number(wear, 1))
	if wear <= 65535 then s._wear = wear % 65536 return true end
	clear(s)
	return false
end
function methods.clear(s) check(s) clear(s) return true end
function methods.replace(s, item) check(s) assign(s, read(item)) return true end
function methods.to_string(s) check(s) return to_string(s) end
function methods.to_table(s)
	check(s)
	if s._count == 0 then return nil end
	local f, meta = fields(s) or {}, {}
	for k, v in pairs(f) do if k ~= "" then meta[k] = v end end
	return { name = names[s._item], count = s._count, wear = s._wear, metadata = f[""] or "", meta = meta }
end
function methods.get_stack_max(s) check(s) return stack_max(s) end
function methods.get_free_space(s)
	check(s)
	local max = stack_max(s)
	return s._count >= max and 0 or max - s._count
end
function methods.is_known(s) check(s) return defs[s._item] ~= nil end
function methods.get_definition(s)
	check(s)
	local items = core.registered_items
	return items[names[s._item] or ""] or items.unknown
end

-- The value of a metadata field. One in the form ${other} stands for the value of another field.
local function resolve(f, key)
	local value = f and f[key]
	for _ = 1, 2 do
		local other = value and value:match("^%${(.*)}$")
		if not other then break end
		value = f[other] or ""
	end
	return value
end

local function description(s)
	local own = resolve(fields(s), "description") or ""
	if own ~= "" then return own end
	local def = def_of(s)
	local d = def and def.def.description or ""
	return d ~= "" and d or names[s._item] or ""
end
function methods.get_description(s) check(s) return description(s) end
function methods.get_short_description(s)
	check(s)
	local own = resolve(fields(s), "short_description") or ""
	if own ~= "" then return own end
	local def = def_of(s)
	local short = def and def.def.short_description or ""
	if short ~= "" then return short end
	return (description(s):match("^[^\n]*"))
end

local function add_wear(s, amount)
	local def = def_of(s)
	if not (def and def.tool) then return false end
	if amount > 65535 - s._wear then clear(s) elseif amount < -s._wear then s._wear = 0 else s._wear = s._wear + amount end
	return true
end
function methods.add_wear(s, amount) check(s) return add_wear(s, floor(tonumber(amount) or 0)) end

-- Wear to add so that an item breaks after exactly `uses` uses. 65536 rarely divides evenly, so the last uses take one
-- point more than the first.
function E.wear_per_use(uses, wear)
	if uses <= 0 then return 0 end
	local each, longer = floor(65536 / uses), 65536 % uses % 65536
	if longer > 0 and wear >= (uses - longer) * each % 65536 then return each + 1 end
	return each
end
function methods.add_wear_by_uses(s, uses)
	check(s)
	return add_wear(s, E.wear_per_use(floor(E.number(uses, 1)), s._wear))
end

-- Puts as much of `new` into `s` as fits and takes it out of `new`.
local function merge(s, new)
	if new._count == 0 then return end
	if s._count == 0 then
		assign(s, new)
		clear(new)
	elseif s._item == new._item and same_fields(fields(s), fields(new)) then
		local max = stack_max(s)
		local room = s._count >= max and 0 or max - s._count
		local n = new._count < room and new._count or room
		s._count = s._count + n
		new._count = new._count - n
		if new._count == 0 then clear(new) end
	end
end
E.merge_stacks = merge
function methods.add_item(s, item)
	check(s)
	local new = read(item)
	merge(s, new)
	return new
end
function methods.item_fits(s, item)
	check(s)
	local new = read(item)
	merge(copy(s), new)
	return new._count == 0, new
end
local function amount(n) return n == nil and 1 or floor(E.number(n, 1, 3)) % 4294967296 end
function methods.take_item(s, n)
	check(s)
	n = amount(n)
	if n == 0 or s._count == 0 then return Stack() end
	local out = copy(s)
	if n >= s._count then clear(s) else out._count = n; s._count = s._count - n end
	return out
end
function methods.peek_item(s, n)
	check(s)
	n = amount(n)
	if n == 0 or s._count == 0 then return Stack() end
	local out = copy(s)
	if n < s._count then out._count = n end
	return out
end

local function equal(a, b)
	if not istype(Stack, a) or not istype(Stack, b) then return false end
	return a._item == b._item and a._count == b._count and a._wear == b._wear and same_fields(fields(a), fields(b))
end
methods.equals = equal

function methods.get_metadata(s)
	check(s)
	E.deprecated("ItemStack:get_metadata is deprecated")
	return (fields(s) or {})[""] or ""
end
function methods.set_metadata(s, value)
	check(s)
	E.deprecated("ItemStack:set_metadata is deprecated")
	s:get_meta():set_string("", text(value, 1))
	return true
end

-- Metadata objects ---------------------------------------------------------------------------------------------------

-- Makes the class of a metadata object. `load(o, create)` returns its table of fields, `changed(o, name)` is told about
-- changes, `clean` prepares names and values.
local field_readers = {}
function E.metadata_class(name, load, changed, clean)
	local m = {}
	local meta = E.class(name, m, { __eq = function(a, b) return m.equals(a, b) end })
	local function own(o)
		if type(o) ~= "table" or type(o._ref) == "nil" then error("bad argument #1 (" .. name .. " expected)", 3) end
		return o
	end
	local function put(o, key, value)
		if clean then key, value = clean(key), clean(value) end
		local f = load(own(o), value ~= "")
		if not f then return end
		local old = f[key]
		if value == "" then value = nil end
		if old == value then return end
		f[key] = value
		changed(o, key)
	end
	local function look(o, key) return resolve(load(own(o), false), key) end
	function m.contains(o, key)
		local f = load(own(o), false)
		return f ~= nil and f[text(key, 1)] ~= nil
	end
	function m.get(o, key) return look(o, text(key, 1)) end
	function m.get_string(o, key) return look(o, text(key, 1)) or "" end
	function m.set_string(o, key, value)
		if value == nil then E.deprecated("Value passed to set_string is nil. This behaviour is undocumented and will result in an error in the future.") end
		put(o, text(key, 1), value == nil and "" or text(value, 2))
	end
	function m.get_int(o, key) return whole(look(o, text(key, 1)) or "") or 0 end
	function m.set_int(o, key, value)
		value = E.number(value, 2)
		value = value < 0 and math.ceil(value) or floor(value)
		put(o, text(key, 1), ("%d"):format(value))
	end
	function m.get_float(o, key) return tonumber(look(o, text(key, 1)) or "") or 0 end
	function m.set_float(o, key, value)
		value = E.number(value, 2)
		put(o, text(key, 1), value ~= value and "nan" or value == math.huge and "inf" or value == -math.huge and "-inf" or ("%.17g"):format(value))
	end
	function m.get_keys(o)
		local out = {}
		for k in pairs(load(own(o), false) or {}) do out[#out + 1] = k end
		return out
	end
	function m.to_table(o)
		local f = load(own(o), true)
		if not f then return nil end
		return { fields = copy_fields(f) }
	end
	function m.from_table(o, t)
		local f = load(own(o), true)
		if not f then return false end
		for k in pairs(f) do f[k] = nil end
		if type(t) == "table" and type(t.fields) == "table" then
			for k, v in pairs(t.fields) do
				k, v = text(k, 1), text(v, 1)
				if clean then k, v = clean(k), clean(v) end
				if v ~= "" then f[k] = v end
			end
		end
		changed(o, nil)
		return true
	end
	-- Any two kinds can be compared. Only nodes can have no metadata at all, which is not the same as having none in it.
	field_readers[m] = function(o) return load(own(o), false) or name ~= "NodeMetaRef" and {} or nil end
	function m.equals(a, b)
		local other = type(b) == "table" and field_readers[getmetatable(b)]
		if not other then error("bad argument #1 to 'equals' (MetaDataRef expected)", 2) end
		local x, y = field_readers[m](a), other(b)
		if x == nil or y == nil then return x == y end
		return same_fields(x, y)
	end
	return meta, m
end

local stack_meta, stack_meta_methods = E.metadata_class("ItemStackMetaRef", function(o, create)
	local s = o._ref
	local f = fields(s)
	if not f and create then
		f = {}
		fields_of[s], s._fields = f, true
	end
	return f
end, function(o)
	local s = o._ref
	if next(fields_of[s] or {}) == nil then set_fields(s, nil) end
end, clean)

E.stack_meta_methods = stack_meta_methods

function methods.get_meta(s) check(s) return setmetatable({ _ref = s }, stack_meta) end

ffi.metatype(Stack, {
	__index = methods,
	__eq = equal,
	-- Shows how many fields the metadata has, not what they say.
	__tostring = function(s)
		local f, n = fields(s), 0
		for _ in pairs(f or {}) do n = n + 1 end
		return 'ItemStack("' .. (n > 0 and s._count > 0 and quoted(names[s._item]) .. " " .. s._count .. " " .. s._wear
			.. " <metadata size=" .. n .. ">" or to_string(s)) .. '")'
	end,
})
E.Stack = Stack
E.struct_methods[Stack] = methods
function E.globals_item_stack(...)
	if select("#", ...) == 0 then return Stack() end
	return read((...))
end

-- For other Lua states ------------------------------------------------------------------------------------------------

E.packable("i", Stack, function(s)
	return (E.pack({ names[s._item], s._count, s._wear, fields(s) }))
end, function(data)
	local t = E.unpack(data)
	local s = Stack(id_of(t[1]), t[2], t[3], false)
	set_fields(s, t[4])
	return s
end)

E.add_part("items", function()
	local entries = {}
	for id, d in pairs(defs) do entries[id] = { tool = d.tool, node = d.node, stack_max = d.stack_max, caps = d.caps, wear_bar = d.wear_bar } end
	return { names = names, entries = entries, aliases = aliases, node_ids = node_ids }
end, function(t, luggage)
	for id, name in pairs(t.names) do ids[name], names[id] = id, name end
	for name, to in pairs(t.aliases) do aliases[name] = to end
	for name, id in pairs(t.node_ids) do node_ids[name], node_names[id] = id, name end
	for id, d in pairs(t.entries) do
		d.def = luggage.globals.registered_items[names[id]] or {}
		defs[id] = d
	end
end)
