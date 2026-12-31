-- Finding things: lines through the world, the boxes of nodes, and ways to walk.
local E, core = ...
local ffi, f32, text = E.ffi, E.f32, E.text
local type, pairs, ipairs, setmetatable, error = type, pairs, ipairs, setmetatable, error

-- Lines ---------------------------------------------------------------------------------------------------------------

local THROUGH, POINTABLE, BLOCKING = 0, 1, 2
local function point_kind(v) return v == "blocking" and BLOCKING or v and POINTABLE or THROUGH end

-- What a mod says about pointing at things: by name, and by group.
local function read_rules(t)
	local out = {}
	for _, kind in ipairs({ "nodes", "objects" }) do
		local names, groups = {}, {}
		for name, v in pairs(type(t[kind]) == "table" and t[kind] or {}) do
			name = E.text_key(name)
			if name:sub(1, 6) == "group:" then groups[name:sub(7)] = point_kind(E.read_pointable(v)) else names[name] = point_kind(E.read_pointable(v)) end
		end
		out[kind] = { names = names, groups = groups }
	end
	return out
end
-- What the rules say about something with this name and these groups, or nil.
local function match(rules, name, groups)
	if rules.names[name] then return rules.names[name] end
	local found
	for group, kind in pairs(rules.groups) do
		if (groups[group] or 0) > 0 then
			if kind == POINTABLE then return kind end
			found = found == THROUGH and found or kind
		end
	end
	return found
end
-- The rules for all nodes, by id: 0 for nothing special, or one more than the kind.
local function node_rules(rules)
	if not next(rules.names) and not next(rules.groups) then return nil, 0 end
	local last = 127
	for _, id in pairs(E.node_ids) do if id > last then last = id end end
	local out = ffi.new("uint8_t[?]", last + 1)
	for name, id in pairs(E.node_ids) do
		local item = E.item_defs[E.item_ids[name] or -1]
		local kind = match(rules, name, item and type(item.def.groups) == "table" and item.def.groups or {})
		if kind then out[id] = kind + 1 end
	end
	return out, last + 1
end

local rays = setmetatable({}, { __mode = "k" })
local handle = ffi.typeof("struct { int32_t ray; }")
local function forget(h) E.bl_ray_free(E.world_handle or 0, h.ray) end

-- Starts following a line: hands it to the engine with the objects near it.
local function start(r)
	local a, b = r.from, r.to
	local rules, n = nil, 0
	if r.rules then rules, n = node_rules(r.rules.nodes) end
	r.handle = ffi.gc(handle(E.bl_ray_new(E.world_handle, a[1], a[2], a[3], b[1], b[2], b[3], r.liquids and 1 or 0, rules, n)), forget)
	if not r.objects then return end
	local x1, y1, z1, x2, y2, z2 = E.sorted(a[1], a[2], a[3], b[1], b[2], b[3])
	for _, s in ipairs(E.objects_between(f32(x1 - 50), f32(y1 - 50), f32(z1 - 50), f32(x2 + 50), f32(y2 + 50), f32(z2 + 50))) do
		local p = s.props
		if p.is_visible then
			local kind = r.rules and match(r.rules.objects, s.name or "", s.armor) or point_kind(p.pointable)
			local c = p.selectionbox
			if kind ~= THROUGH then
				E.bl_ray_meet(E.world_handle, r.handle.ray, s.id, f32(c[1] * 10), f32(c[2] * 10), f32(c[3] * 10), f32(c[4] * 10), f32(c[5] * 10), f32(c[6] * 10),
					p.rotate and 1 or 0, kind == BLOCKING and 1 or 0)
			end
		end
	end
end

local hit_type = ffi.typeof("const struct { uint32_t object; int32_t under[3], above[3]; uint32_t box; float point[3], normal[3]; } *")
local function vector_of(v, by) return E.push_vector(f32(v[0] / by), f32(v[1] / by), f32(v[2] / by)) end

local methods = {}
function methods.next(o)
	local r = rays[o]
	if not r then error("bad argument #1 to 'next' (Raycast expected)", 2) end
	if not E.world_handle or r.done then return nil end
	if not r.handle then start(r) end
	while true do
		local found = E.bl_ray_next(E.world_handle, r.handle.ray)
		if found < 0 then return nil end
		if found == 0 then
			ffi.gc(r.handle, nil)
			forget(r.handle)
			r.done = true
			return nil
		end
		local h = ffi.cast(hit_type, E.mail.p)
		local out = { intersection_point = vector_of(h.point, 10), intersection_normal = vector_of(h.normal, 1), box_id = h.box + 1 }
		if h.object == 0 then
			out.type, out.under, out.above = "node", E.push_vector(h.under[0], h.under[1], h.under[2]), E.push_vector(h.above[0], h.above[1], h.above[2])
			return out
		end
		-- Objects can disappear while a mod follows the line.
		local s = E.objects[h.object]
		if s and not s.gone then
			out.type, out.ref = "object", s.ref
			return out
		end
	end
end
local meta = E.class("Raycast", methods)
meta.__call = methods.next

function core.raycast(pos1, pos2, objects, liquids, pointabilities)
	local x1, y1, z1 = E.exact_pos(pos1)
	local x2, y2, z2 = E.exact_pos(pos2)
	local o = setmetatable({}, meta)
	rays[o] = { from = { f32(x1 * 10), f32(y1 * 10), f32(z1 * 10) }, to = { f32(x2 * 10), f32(y2 * 10), f32(z2 * 10) },
		objects = objects ~= false, liquids = liquids == true, rules = type(pointabilities) == "table" and read_rules(pointabilities) or nil }
	return o
end
E.globals_Raycast = core.raycast

-- Boxes of nodes ------------------------------------------------------------------------------------------------------

local BOXES = { node_box = 0, collision_box = 1, selection_box = 2 }
function core.get_node_boxes(kind, pos, node)
	if not E.world_handle then return end
	kind = text(kind, 1)
	local x, y, z = E.node_pos(pos)
	local id, _, param2
	if type(node) == "table" then id, _, param2 = E.node_of(node) else id, _, param2 = E.node_at(x, y, z) end
	if not BOXES[kind] then error('get_node_boxes: box_type is invalid. Allowed values: "node_box", "collision_box", "selection_box"', 2) end
	local n = tonumber(E.bl_node_boxes(E.world_handle, BOXES[kind], x, y, z, id, param2)) / 24
	local from, out = ffi.cast("const float *", E.mail.p), {}
	for i = 0, n - 1 do
		local box = {}
		for k = 0, 5 do box[k + 1] = f32(from[i * 6 + k] / 10) end
		out[i + 1] = box
	end
	return out
end

-- Ways to walk --------------------------------------------------------------------------------------------------------

function core.find_path(pos1, pos2, around, jump, drop, algorithm)
	if not E.world_handle then return end
	local x1, y1, z1 = E.node_pos(pos1)
	local x2, y2, z2 = E.node_pos(pos2)
	around, jump, drop = E.wrap(E.number(around, 3), 32), E.wrap(E.number(jump, 4), 32, true), E.wrap(E.number(drop, 5), 32, true)
	local dijkstra = algorithm ~= nil and text(algorithm, 6) == "Dijkstra"
	local n = tonumber(E.bl_find_path(E.world_handle, x1, y1, z1, x2, y2, z2, around, jump, drop, dijkstra and 1 or 0)) / 6
	if n == 0 then return nil end
	local from, out = ffi.cast("const int16_t *", E.mail.p), {}
	for i = 0, n - 1 do out[i + 1] = E.push_vector(from[i * 3], from[i * 3 + 1], from[i * 3 + 2]) end
	return out
end
