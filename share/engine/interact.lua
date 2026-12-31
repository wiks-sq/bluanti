-- What players do in the world: digging, placing, using items, hitting things, and filling in forms.
local E, core = ...
local W, R = E.write, E.read
local copy, read, Stack = E.copy_stack, E.read_stack, E.Stack
local type, tonumber, tostring, sqrt = type, tonumber, tostring, math.sqrt
local message, send, text = E.message, E.send, E.text
-- Mods may replace the one in `core`.
local dig_params = core.get_dig_params
local IGNORE, AIR = 127, 126

local START, STOP, DUG, PLACE, USE, ACTIVATE = 0, 1, 2, 3, 4, 5
local function forbids(what) return (core.settings:get("anticheat_flags") or ""):find(what, 1, true) ~= nil end
local function cheat(s, what) E.player_cheats(s, what) end

-- How far things may be, in tenths of a node. ------------------------------------------------------------------------

local function range_of(item)
	local f = E.stack_fields(item)
	if f and f.range and f.range ~= "" then return tonumber(f.range) or 0 end
	local def = E.stack_def(item)
	return def and tonumber(def.def.range) or -1
end
local function reach(s)
	local item, hand = E.tool_in_hand(s), E.hand_of(s)
	local far, by_hand = range_of(item), range_of(hand)
	if far < 0 then far = by_hand >= 0 and by_hand or 4 end
	return far * 10
end
-- Whether a player can reach a place. If not, that is logged and mods hear about it.
function E.within_reach(s, x, y, z, what)
	local ex, ey, ez = E.eyes_of(s)
	x, y, z = x - ex, y - ey, z - ez
	local d, most = sqrt(x * x + y * y + z * z), reach(s)
	if d <= most + 26 then return true end
	E.log(3, ("Player %s tried to access %s from too far: d=%g, max_d=%g; ignoring."):format(s.name, what, d, most))
	cheat(s, "interacted_too_far")
	return false
end

-- Pointed things -----------------------------------------------------------------------------------------------------

-- Reads one: { kind, x, y, z, ax, ay, az } for a node and the one before it, or { kind, id }.
local function read_pointed()
	local n, before = R.u32(), R.left()
	if R.u8() ~= 0 then error(E.BAD_MESSAGE, 0) end
	local p = { kind = R.u8() }
	if p.kind == 1 then
		p.x, p.y, p.z, p.ax, p.ay, p.az = R.s16(), R.s16(), R.s16(), R.s16(), R.s16(), R.s16()
	elseif p.kind == 2 then
		p.id = R.u16()
	elseif p.kind ~= 0 then
		error(E.BAD_MESSAGE, 0)
	end
	local rest = n - (before - R.left())
	if rest < 0 then error(E.BAD_MESSAGE, 0) end
	R.bytes(rest)
	return p
end
local function describe(p)
	if p.kind == 0 then return "[nothing]" end
	if p.kind == 2 then return "[object " .. p.id .. "]" end
	return ("[node under=%d,%d,%d above=%d,%d,%d]"):format(p.x, p.y, p.z, p.ax, p.ay, p.az)
end
-- What mods get.
local function push_pointed(p, object)
	if p.kind == 1 then return { type = "node", under = E.push_vector(p.x, p.y, p.z), above = E.push_vector(p.ax, p.ay, p.az) } end
	if p.kind == 2 then return { type = "object", ref = object.ref } end
	return { type = "nothing" }
end
-- Clients show the result of what they do before the server says so. When they may be wrong they get the block again.
local function fix_prediction(c, action, p, right)
	if p.kind ~= 1 or (action ~= PLACE and action ~= DUG) then return end
	E.correct_block(c, p.x, p.y, p.z, right)
	if action == PLACE then E.correct_block(c, p.ax, p.ay, p.az, right) end
end

-- Digging and hitting ------------------------------------------------------------------------------------------------

local function node_there(p)
	local id, param1, param2, there = E.node_at(p.x, p.y, p.z)
	if not there then
		-- Far from everybody. It is there for the next try.
		E.emerge_block(p.ax, p.ay, p.az)
		return IGNORE, 0, 0
	end
	return id, param1, param2
end
local function start(s, p, object)
	if p.kind == 1 then
		local id, param1, param2 = node_there(p)
		local f = id ~= IGNORE and E.node_callback(id, "on_punch")
		if f then f(E.push_vector(p.x, p.y, p.z), E.push_node(id, param1, param2), s.ref, push_pointed(p)) end
		s.dig_at, s.dig_time = { p.x, p.y, p.z }, 0
		return
	end
	if not object or object.gone then return end
	local item, hand = E.tool_in_hand(s), E.hand_of(s)
	local caps = E.tool_capabilities(item, hand)
	local to, ex, ey, ez = E.body_of(object).pos, E.eyes_of(s)
	local x, y, z = to[0] - ex, to[1] - ey, to[2] - ez
	local far = sqrt(x * x + y * y + z * z)
	if far > 0 then x, y, z = x / far, y / far, z / far end
	local time = s.since_punch
	s.since_punch = 0
	local wear = E.punch_object(object, s, time, caps, x, y, z)
	if s.gone or not wear or wear == 0 then return end
	-- Mods may have given another item meanwhile.
	item = E.player_wields(s)
	if item:add_wear(wear) then E.set_player_wields(s, item) end
end

local UNKNOWN_GROUPS = { dig_immediate = 2 }
local function groups_of(id)
	local item = E.item_defs[E.item_ids[core.get_name_from_content_id(id)] or -1]
	return item and item.def.groups or item and {} or UNKNOWN_GROUPS
end
local function dig_was_fair(s, p, id)
	local at, time, fair = s.dig_at, s.dig_time, true
	s.dig_at = nil
	if not at or at[1] ~= p.x or at[2] ~= p.y or at[3] ~= p.z then
		E.log(4, ("Server: %s completed digging %d,%d,%d without starting it; not digging."):format(s.name, p.x, p.y, p.z))
		cheat(s, "finished_unknown_dig")
		fair = false
	end
	local item, hand, groups = E.tool_in_hand(s), E.hand_of(s), groups_of(id)
	local params = dig_params(groups, E.tool_capabilities(item, hand), item:get_wear())
	if not params.diggable then params = dig_params(groups, E.tool_capabilities(hand)) end
	if not params.diggable then
		E.log(4, ("Server: %s completed digging %d,%d,%d, which is not diggable with tool; not digging."):format(s.name, p.x, p.y, p.z))
		cheat(s, "dug_unbreakable")
		return false
	end
	if not fair then return false end
	-- After a long dig the time is taken from what the player saved up, even when that is not enough.
	local saved = E.grab_time(s.dig_pool, params.time)
	if saved or params.time > 2 and time * 1.2 > params.time then return true end
	E.log(4, ("Server: %s completed digging %d,%d,%d too fast; not digging."):format(s.name, p.x, p.y, p.z))
	cheat(s, "dug_too_fast")
	return false
end
local function finish(c, s, p)
	if p.kind ~= 1 then return end
	local id, param1, param2 = node_there(p)
	local fair = not forbids("digging") or dig_was_fair(s, p, id)
	local f = fair and id ~= IGNORE and E.node_callback(id, "on_dig")
	if f then f(E.push_vector(p.x, p.y, p.z), E.push_node(id, param1, param2), s.ref) end
	fix_prediction(c, DUG, p, E.node_at(p.x, p.y, p.z) == AIR)
end

-- Items --------------------------------------------------------------------------------------------------------------

-- Has the item in hand do something. What the mod returns is what the player holds from then on.
local function use_item(s, item, what, pointed)
	local f = E.item_callback(item:get_name(), what)
	if not f then return end
	local result = f(copy(item), s.ref, pointed)
	if result == nil or s.gone then return end
	if E.set_player_wields(s, read(result)) then E.send_inventory(s) end
end
local function predicts_node(item)
	local def = E.stack_def(item)
	if item:is_empty() or not def then return false end
	local node = def.def.node_placement_prediction
	if node == nil then return def.node end
	return node ~= ""
end
local function place(c, s, p, object)
	local item = E.player_wields(s)
	if p.kind == 2 then
		if object.gone then return end
		E.log(3, ("%s right-clicks object %d: %s"):format(s.name, p.id, E.describe_object(object)))
		use_item(s, item, "on_secondary_use", push_pointed(p, object))
		if not object.gone and not s.gone then E.right_click(object, s) end
		return
	end
	local predicted = predicts_node(item)
	use_item(s, item, "on_place", push_pointed(p))
	if p.kind ~= 1 or s.gone then return end
	E.note_building(c)
	fix_prediction(c, PLACE, p, not predicted)
end

-- INTERACT ------------------------------------------------------------------------------------------------------------

E.on_message(0x39, function(c)
	local action, slot, p = R.u8(), R.u16(), read_pointed()
	local s = E.object_state(c.player)
	if not s then return end
	if s.hp == 0 then
		E.log(3, ("Server: %s tried to interact while dead; ignoring."):format(s.name))
		fix_prediction(c, action, p, false)
		return cheat(s, "interacted_while_dead")
	end
	E.read_movement(s)
	if s.gone or not E.select_slot(s, slot) then return end
	local object = p.kind == 2 and E.object_by_id(p.id) or nil
	if p.kind == 2 and not object then return end
	if not c.privs.interact then
		E.log(3, ("%s attempted to interact with %s without 'interact' privilege"):format(s.name, describe(p)))
		return fix_prediction(c, action, p, false)
	end
	if (action == START or action == DUG or action == PLACE or action == USE) and forbids("interaction") then
		local x, y, z
		if p.kind == 1 then
			x, y, z = p.x * 10, p.y * 10, p.z * 10
		else
			if object == s then
				E.log(3, ("Server: %s attempted to interact with themselves"):format(s.name))
				return cheat(s, "interacted_with_self")
			end
			local at = object and E.body_of(object).pos or s.good
			x, y, z = at[object and 0 or 1], at[object and 1 or 2], at[object and 2 or 3]
		end
		if not E.within_reach(s, x, y, z, describe(p)) then return fix_prediction(c, action, p, false) end
	end
	if action == START then
		start(s, p, object)
	elseif action == DUG then
		finish(c, s, p)
	elseif action == PLACE then
		place(c, s, p, object)
	elseif action == USE or action == ACTIVATE then
		local item = E.player_wields(s)
		if action == USE then
			E.log(3, ("%s uses %s, pointing at %s"):format(s.name, item:get_name(), describe(p)))
			use_item(s, item, "on_use", push_pointed(p, object))
		else
			E.log(3, ("%s activates %s"):format(s.name, item:get_name()))
			use_item(s, item, "on_secondary_use", { type = "nothing" })
		end
	elseif action ~= STOP then
		E.log(2, "Server: Invalid action " .. action)
	end
end)

-- Forms --------------------------------------------------------------------------------------------------------------

-- Text from a client without what could confuse others. Escapes of Luanti's own kind may stay.
local function clean(s, keep_escapes)
	s = s:match("^%Z*"):gsub("[\1-\8\13-\26\28-\31]", "")
	if not keep_escapes then return (s:gsub("\27", "")) end
	return (s:gsub("\27(%(?)([^\27]?)", function(long, c)
		if c:match("^%a$") then return nil end
		return long .. c
	end))
end
E.clean_text = clean

local LARGEST = 640 * 1024
local function read_fields()
	local out, size = {}, 0
	for _ = 1, R.u16() do
		local name = clean(R.text())
		local value = clean(R.long(), true)
		size = size + #name + #value
		out[name] = value
	end
	return size < LARGEST and out or nil
end
local function submit(s, name, fields) core.run_callbacks(core.registered_on_player_receive_fields, 5, s.ref, name, fields) end

function core.show_formspec(player, name, spec)
	player, name, spec = text(player, 1), text(name, 2), text(spec, 3)
	local ref = E.players[player]
	if E.loading or not ref then return false end
	local s = E.object_state(ref)
	s.formspec_overridden = name == "" and spec ~= ""
	if spec ~= "" then
		s.shown_form = name
	elseif s.shown_form == name or name == "" then
		s.shown_form = nil
	end
	message(0x44)
	W.long(spec)
	W.text(name)
	send(s.player.peer)
	return true
end
-- INVENTORY_FIELDS: a form that belongs to the player.
E.on_message(0x3c, function(c)
	local s, name, fields = E.object_state(c.player), R.text(), read_fields()
	if not s then return end
	if not fields then
		return E.log(2, ('Too large formspec fields! Ignoring for formname="%s", player=%s'):format(name, s.name))
	end
	if name == "" then return submit(s, name, fields) end
	if s.shown_form == name then
		if fields.quit == "true" then s.shown_form = nil end
		return submit(s, name, fields)
	end
	E.log(3, ("%s submitted formspec ('%s') but %s, possible exploitation attempt"):format(s.name, clean(name), s.shown_form
		and "the name of the formspec doesn't match the expected name ('" .. s.shown_form .. "')" or "server hasn't sent formspec to client"))
end)
-- NODEMETA_FIELDS: a form that belongs to a node.
E.on_message(0x3b, function(c)
	local x, y, z, name = R.s16(), R.s16(), R.s16(), R.text()
	local s, fields = E.object_state(c.player), read_fields()
	if not s then return end
	if not fields then
		return E.log(2, ("Too large formspec fields! Ignoring for pos=(%d,%d,%d), player=%s"):format(x, y, z, s.name))
	end
	if not c.privs.interact then
		return E.log(3, ("%s attempted to interact with node metadata at (%d,%d,%d) without 'interact' privilege"):format(s.name, x, y, z))
	end
	if not E.within_reach(s, x * 10, y * 10, z * 10, "node metadata") then return end
	local id = E.node_at(x, y, z)
	local f = id ~= IGNORE and E.node_callback(id, "on_receive_fields")
	if f then f(E.push_vector(x, y, z), name, fields, s.ref) end
end)
