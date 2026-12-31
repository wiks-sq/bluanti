-- Players: coming into the world and leaving it, their health, breath, inventory and movement, and how all that is saved.
-- A player is an object whose state (see object.lua) also has `player`, the client, and the fields that `new_player` sets.
local E, core = ...
local text, f32, W, R = E.text, E.f32, E.write, E.read
local message, send = E.message, E.send
local pairs, ipairs, tonumber, floor, abs, max, min, sqrt = pairs, ipairs, tonumber, math.floor, math.abs, math.max, math.min, math.sqrt
local bit = bit

local by_name = {}
E.players = by_name
function core.get_connected_players()
	local out = {}
	for _, player in pairs(by_name) do out[#out + 1] = player end
	return out
end
function core.get_player_by_name(name) return by_name[text(name, 1)] end

local function setting_number(name) return tonumber(core.settings:get(name)) or 0 end
local function on(name) return core.settings:get_bool(name) end
local function event(s, what) core.run_callbacks(core.registered_playerevents, 0, s.ref, what) end
local function cheat(s, what) core.run_callbacks(core.registered_on_cheats, 0, s.ref, { type = what }) end
E.player_cheats = cheat

-- Time that a client may be ahead of the server, to allow for a slow connection.
local function new_pool() return { used = 15, most = 15 } end
local function limit_pool(pool, most) pool.most, pool.used = most, min(pool.used, most) end
local function grab(pool, time)
	if time <= 0 then return true end
	if pool.used + time > pool.most then return false end
	pool.used = pool.used + time
	return true
end
E.grab_time = grab
local function longest_lag() return max(5, (core.get_server_max_lag() or 0) * 2) end

-- What is saved ------------------------------------------------------------------------------------------------------

local function sql(...) return E.sql("players", ...) end
local function load_player(s, name)
	local row = sql("SELECT `pitch`, `yaw`, `posX`, `posY`, `posZ`, `hp`, `breath` FROM `player` WHERE `name` = ?", name)
	if #row == 0 then return nil end
	s.pitch, s.yaw, s.at = f32(row[1]), f32(row[2]), { f32(row[3]), f32(row[4]), f32(row[5]) }
	s.hp, s.breath = max(0, min(row[6], 65535)), max(0, min(row[7], 65535))
	local lists = sql("SELECT `inv_id`, `inv_width`, `inv_name`, `inv_size` FROM `player_inventories` WHERE `player` = ? ORDER BY inv_id", name)
	for i = 1, #lists, 4 do
		local list = E.add_list(s.inventory, lists[i + 2], lists[i + 3])
		if list then
			list.width = lists[i + 1]
			local items = sql("SELECT `slot_id`, `item` FROM `player_inventory_items` WHERE `player` = ? AND `inv_id` = ?", name, lists[i])
			for j = 1, #items, 2 do
				if items[j + 1] ~= "" and items[j] < list.size then list[items[j] + 1] = E.read_stack(items[j + 1]) end
			end
		end
	end
	local fields = sql("SELECT `metadata`, `value` FROM `player_metadata` WHERE `player` = ?", name)
	for i = 1, #fields, 2 do s.fields[fields[i]] = fields[i + 1] end
	return true
end
-- Writes everything a player carries.
local function write_inventory(s, now)
	local name = s.name
	sql("DELETE FROM `player_inventories` WHERE `player` = ?", name)
	sql("DELETE FROM `player_inventory_items` WHERE `player` = ?", name)
	for i, list in ipairs(now) do
		sql("INSERT INTO `player_inventories` (`player`, `inv_id`, `inv_width`, `inv_name`, `inv_size`) VALUES (?, ?, ?, ?, ?)",
			name, i - 1, list.width, list.name, list.size)
		for j = 1, list.size do
			sql("INSERT INTO `player_inventory_items` (`player`, `inv_id`, `slot_id`, `item`) VALUES (?, ?, ?, ?)", name, i - 1, j - 1, list[j])
		end
	end
end
-- Writes the slots that are not as they were in `old`. Returns false when that is not enough.
local function write_slots(s, old, now)
	if not old or #old ~= #now then return false end
	for i, list in ipairs(now) do
		local before = old[i]
		if before.name ~= list.name or before.width ~= list.width or before.size ~= list.size then return false end
	end
	for i, list in ipairs(now) do
		for j = 1, list.size do
			if old[i][j] ~= list[j] and sql("UPDATE `player_inventory_items` SET `item` = ? WHERE `player` = ? AND `inv_id` = ? AND `slot_id` = ?",
					list[j], s.name, i - 1, j - 1)[1] ~= 1 then
				return false
			end
		end
	end
	return true
end
-- Most players only moved since the last time. `s.on_disk` is what the file has of the rest, once this wrote all of it.
local function save_player(s)
	local body, name = E.body_of(s), s.name
	if sql("UPDATE `player` SET `pitch` = ?, `yaw` = ?, `posX` = ?, `posY` = ?, `posZ` = ?, `hp` = ?, `breath` = ?, "
			.. "`modification_date` = CURRENT_TIMESTAMP WHERE `name` = ?",
			s.pitch, body.turned[1], body.pos[0], body.pos[1], body.pos[2], s.hp, s.breath, name)[1] == 0 then
		sql("INSERT INTO `player`(`name`, `pitch`, `yaw`, `posX`, `posY`, `posZ`, `hp`, `breath`) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
			name, s.pitch, body.turned[1], body.pos[0], body.pos[1], body.pos[2], s.hp, s.breath)
	end
	local saved, now = s.on_disk, { fields = {} }
	for i, list in ipairs(s.inventory) do
		local copy = { name = list.name, width = list.width, size = list.size }
		for j = 1, list.size do copy[j] = E.stack_string(list[j]) end
		now[i] = copy
	end
	if not write_slots(s, saved, now) then write_inventory(s, now) end
	if not saved then sql("DELETE FROM `player_metadata` WHERE `player` = ?", name) end
	local fields = saved and saved.fields or {}
	for key in pairs(fields) do
		if s.fields[key] == nil then sql("DELETE FROM `player_metadata` WHERE `player` = ? AND `metadata` = ?", name, key) end
	end
	for key, value in pairs(s.fields) do
		if fields[key] ~= value then sql("INSERT OR REPLACE INTO `player_metadata` (`player`, `metadata`, `value`) VALUES (?, ?, ?)", name, key, value) end
		now.fields[key] = value
	end
	return now
end
-- All of them or none. Only then do they count as saved.
local function save_all(list)
	if #list == 0 then return end
	local wrote = {}
	local ok, problem = pcall(E.sql_together, "players", function() for i, s in ipairs(list) do wrote[i] = save_player(s) end end)
	for i, s in ipairs(list) do
		s.on_disk = ok and wrote[i] or nil
		if ok then s.dirty = false end
	end
	if not ok then error(problem, 0) end
end
function E.save_players()
	local list = {}
	for _, ref in pairs(by_name) do
		local s = E.object_state(ref)
		if s.dirty then list[#list + 1] = s end
	end
	save_all(list)
end
function core.remove_player(name)
	name = text(name, 1)
	if E.loading then error("Can't remove player before server has started up", 2) end
	if by_name[name] then return 2 end
	if #sql("SELECT `name` FROM `player` WHERE `name` = ?", name) == 0 then return 1 end
	E.sql_together("players", function()
		for _, from in ipairs({ "player_metadata", "player_inventory_items", "player_inventories" }) do
			sql("DELETE FROM `" .. from .. "` WHERE `player` = ?", name)
		end
		sql("DELETE FROM `player` WHERE `name` = ?", name)
	end)
	return 0
end

-- Where new players appear, in tenths of a node.
local AIRLIKE = {}
local function is_airlike(id)
	if AIRLIKE[id] == nil then
		local item = E.item_defs[E.item_ids[core.get_name_from_content_id(id)] or -1]
		AIRLIKE[id] = id == 127 or item ~= nil and item.def.drawtype == "airlike"
	end
	return AIRLIKE[id]
end
local function find_spawn()
	local fixed = core.settings:get_pos("static_spawnpoint")
	if fixed then return f32(fixed.x * 10), f32(fixed.y * 10), f32(fixed.z * 10) end
	local low, high = core.get_mapgen_edges()
	local widest = min(-max(low.x, low.z), min(high.x, high.z))
	for i = 1, 4000 do
		local range = min(i, widest)
		local x, z = math.random(-range, range), math.random(-range, range)
		local y = core.get_spawn_level(x, z)
		if y then
			local free = 0
			for _ = 1, 8 do
				core.load_area(E.push_vector(x, y, z))
				free = is_airlike((E.node_at(x, y, z))) and free + 1 or 0
				if free == 2 then
					if abs(x) > 31007 or abs(z) > 31007 or abs(y - 1) > 31007 then break end
					return x * 10, (y - 1) * 10, z * 10
				end
				y = y + 1
			end
		end
	end
	return 0, 0, 0
end

-- Coming and going ---------------------------------------------------------------------------------------------------

local FORMSPEC = "size[8,7.5]list[current_player;main;0,3.5;8,4;]list[current_player;craft;3,0;3,3;]listring[]"
	.. "list[current_player;craftpreview;7,1;1,1;]"
function E.new_physics()
	local p = { speed = 1, jump = 1, gravity = 1, sneak = true, sneak_glitch = false, new_move = true }
	for _, name in ipairs(E.physics_order) do p[name] = 1 end
	return p
end
local function look_of_player(p)
	p.hp_max, p.breath_max, p.physical = 20, 10, false
	p.collisionbox = { f32(-0.3), 0, f32(-0.3), f32(0.3), f32(1.77), f32(0.3) }
	p.selectionbox = { f32(-0.3), 0, f32(-0.3), f32(0.3), f32(1.77), f32(0.3) }
	p.visual, p.size_x, p.size_y, p.size_z = "upright_sprite", 1, 2, 1
	p.textures = { "player.png", "player_back.png" }
	p.backface_culling, p.makes_footstep_sound, p.stepheight, p.show_on_minimap = false, true, f32(f32(0.6) * 10), true
	p.zoom_fov = on("creative_mode") and 15 or 0
end
local function new_player(c)
	local s = { hp = 20, breath = 10, pitch = 0, yaw = 0, fields = {}, inventory = {} }
	for _, list in ipairs({ { "main", 32, 0 }, { "craft", 9, 3 }, { "craftpreview", 1, 0 }, { "craftresult", 1, 0 } }) do
		E.add_list(s.inventory, list[1], list[2]).width = list[3]
	end
	local known = load_player(s, c.name)
	local at = s.at
	if not known or abs(at[1]) > 310075 or abs(at[2]) > 310075 or abs(at[3]) > 310075 then at = { find_spawn() } end
	local o = E.new_object(at[1], at[2], at[3], c.name)
	if not o then return nil end
	o.player, o.hp, o.pitch, o.fields, o.inventory, o.dirty = c, s.hp, s.pitch, s.fields, s.inventory, not known
	look_of_player(o.props)
	-- A mod may have allowed more before, but its properties do not come back with the player.
	o.breath = min(s.breath, o.props.breath_max)
	E.apply_properties(E.body_of(o), o.props)
	E.mark_player(o)
	E.body_of(o).turned[1] = s.yaw
	if not on("enable_damage") then o.armor.immortal = 1 end
	o.physics, o.wielded, o.wanted_range, o.fov, o.keys, o.walk_speed, o.walk_way = E.new_physics(), 0, 0, 0, 0, 0, 0
	o.formspec, o.prepend, o.hud, o.hud_flags, o.hotbar = FORMSPEC, "", {}, 511, 8
	o.dig_pool, o.move_pool, o.since_teleport, o.since_punch, o.dig_time = new_pool(), new_pool(), 0, 1000, 0
	o.drowning, o.breathing, o.hurting, o.drown_time, o.breath_time, o.hurt_time = true, true, true, 0, 0, 0
	o.push, o.push_time, o.good = { 0, 0, 0 }, 0, { at[1], at[2], at[3] }
	o.sent_lists = {}
	return o, not known
end

local function send_hp(s, effect)
	message(0x33)
	W.u16(s.hp)
	W.flag(effect)
	send(s.player.peer)
end
local function send_breath(s)
	event(s, "breath_changed")
	message(0x4e)
	W.u16(s.breath)
	send(s.player.peer)
end
function E.send_formspec(s)
	message(0x42)
	W.long(s.formspec)
	send(s.player.peer)
end
local function send_place(s)
	local body = E.body_of(s)
	E.tell_detached(s)
	message(0x34)
	W.vec(body.pos[0], body.pos[1], body.pos[2])
	W.f32(s.pitch)
	W.f32(body.turned[1])
	send(s.player.peer)
end
E.send_place = send_place

-- Makes the player of a client that is ready. Nil when that does not work.
function E.join_player(c)
	local s, is_new = new_player(c)
	if not s then return nil end
	c.player, c.known, c.things, c.privs = s.ref, {}, {}, E.privs_of(c.name)
	by_name[c.name] = s.ref
	E.hurry_blocks()
	if is_new then core.run_callbacks(core.registered_on_newplayers, 0, s.ref) end
	send_place(s)
	E.send_privs(c)
	E.send_formspec(s)
	E.send_inventory(s, true)
	E.send_detached_to(c)
	send_hp(s, false)
	send_breath(s)
	return s.ref
end
function E.leave_player(c)
	local s = E.object_state(c.player)
	by_name[c.name], c.player = nil, nil
	E.unwatch(c)
	if not s then return end
	E.mark_object(s, true)
	save_all({ s })
	E.forget_object(s)
end

-- Inventories --------------------------------------------------------------------------------------------------------

function E.inventory_finders.player(ref)
	local s = by_name[ref._name] and E.object_state(by_name[ref._name])
	return s and s.inventory
end
function E.player_inventory(s) return E.inventory_ref("player", s.name) end
local function hotbar_size(s)
	local main = E.find_list(s.inventory, "main")
	return main and min(main.size, s.hotbar) or 0
end
E.hotbar_size = hotbar_size
function E.wield_index(s) return min(s.wielded, hotbar_size(s)) + 1 end
function E.player_wields(s)
	local main = E.find_list(s.inventory, "main")
	return main and s.wielded < main.size and E.copy_stack(main[s.wielded + 1]) or E.Stack()
end
local function hand_of(s)
	local hand = E.find_list(s.inventory, "hand")
	return hand and hand.size > 0 and E.copy_stack(hand[1]) or E.Stack()
end
E.hand_of = hand_of
-- What an object hits with: what it holds, or its hand.
function E.tool_in_hand(s)
	if not s.player then return E.Stack() end
	local item = E.player_wields(s)
	return item:is_empty() and hand_of(s) or item
end
function E.set_player_wields(s, item)
	local main = E.find_list(s.inventory, "main")
	if not main then return false end
	if s.wielded < main.size then main[s.wielded + 1] = item end
	s.inventory_changed = true
	return true
end

local function list_text(list)
	local out = { "Width " .. list.width .. "\n" }
	for i = 1, list.size do
		local item = E.stack_string(list[i])
		out[i + 1] = item == "" and "Empty\n" or "Item " .. item .. "\n"
	end
	out[list.size + 2] = "EndInventoryList\n"
	return "List " .. list.name .. " " .. list.size .. "\n" .. table.concat(out)
end
-- Shows what the grid would make.
local function predict_craft(s)
	local grid = E.find_list(s.inventory, "craft")
	if not grid or grid.size == 0 then return end
	local now = list_text(grid)
	if now == s.sent_lists.craft then return end
	local output = E.craft("normal", grid.width > 0 and grid.width or 3, E.copy_items(grid)) or E.Stack()
	local better = core.craft_predict(E.copy_stack(output), s.ref, E.copy_items(grid), E.player_inventory(s))
	if better ~= nil then output = E.read_stack(better) end
	local preview = E.find_list(s.inventory, "craftpreview")
	if preview and preview.size >= 1 then preview[1] = output end
end
-- Sends the lists that differ from what the client has, or with `all` every one.
function E.send_inventory(s, all, still)
	if all then s.sent_lists = {} end
	predict_craft(s)
	local out, sent = {}, {}
	for i, list in ipairs(s.inventory) do
		local now = list_text(list)
		out[i] = now == s.sent_lists[list.name] and "KeepList " .. list.name .. "\n" or now
		sent[list.name] = now
	end
	s.sent_lists, s.inventory_changed, s.dirty = sent, false, true
	message(0x27)
	W.long(table.concat(out) .. "EndInventory\n")
	W.flag(still)
	send(s.player.peer)
end

-- A client may have changed this list on its own, so it gets the list again even when nothing changed here.
function E.inventory_mispredicted(player, list)
	local s = E.object_state(player)
	if s then s.sent_lists[list], s.inventory_changed = nil, true end
end
local before = E.inventory_changed
function E.inventory_changed(ref)
	if ref._kind == "player" then
		local s = by_name[ref._name] and E.object_state(by_name[ref._name])
		if s then s.inventory_changed, s.dirty = true, true end
	elseif ref._kind == "detached" then
		local d = E.detached[ref._name]
		if d then d.changed, E.any_detached_changed = true, true end
	else
		before(ref)
	end
end
local function write_detached(name, d)
	message(0x43)
	W.text(name)
	W.flag(d)
	if d then
		local all = E.write_inventory(d.inventory)
		W.u16(#all % 65536)
		W.raw(all)
	end
end
-- Sends a detached inventory to those who may know it, or that it is gone when `d` is nil.
local function send_detached(name, d, owner)
	write_detached(name, d)
	if owner == "" then return E.send_all(3) end
	for _, c in pairs(E.clients) do if c.player and c.name == owner then send(c.peer) end end
end
function E.detached_made(name)
	if E.loading then return end
	local d = E.detached[name]
	d.changed = false
	send_detached(name, d, d.owner)
end
function E.detached_gone(name, owner) send_detached(name, nil, owner) end
function E.send_detached_to(c)
	for name, d in pairs(E.detached) do
		if d.owner == "" or d.owner == c.name then
			write_detached(name, d)
			send(c.peer)
		end
	end
end
function E.send_inventories()
	for _, ref in pairs(by_name) do
		local s = E.object_state(ref)
		if s and s.inventory_changed then E.send_inventory(s) end
	end
	if not E.any_detached_changed then return end
	E.any_detached_changed = false
	for name, d in pairs(E.detached) do
		if d.changed then
			d.changed = false
			send_detached(name, d, d.owner)
		end
	end
end

-- Health and breath --------------------------------------------------------------------------------------------------

-- `kind` says why, `t` is a mod's table about it. `more` has the object or the node that did it.
local KINDS = { set_hp = true, punch = true, fall = true, node_damage = true, drown = true, respawn = true }
local function reason_of(kind, t, more)
	local reason = t or {}
	if type(reason.type) ~= "string" and type(reason.type) ~= "number" then
		reason.type = kind == "set_hp_max" and "set_hp" or kind
	elseif not KINDS[reason.type] then
		E.log(1, "Bad type given!")
	end
	reason.from = t and "mod" or "engine"
	for key, value in pairs(more or {}) do reason[key] = value end
	return reason
end
function E.set_player_hp(s, hp, kind, t, more, from_client)
	if hp == s.hp or s.hp == 0 and hp < 0 then return end
	local reason = reason_of(kind, t, more)
	local change = tonumber(core.registered_on_player_hpchange(s.ref, max(hp - s.hp, -2147483648), reason)) or 0
	change = min(change < 0 and math.ceil(change) or floor(change), 65535)
	hp = min(max(0, min(s.hp + change, 65535)), s.props.hp_max)
	if hp < s.hp and (s.armor.immortal or 0) ~= 0 then hp = s.hp end
	if (hp == 0) ~= (s.hp == 0) then s.changed.properties, s.looks_new = true, true end
	if hp == s.hp then
		if from_client then send_hp(s, true) end
		return
	end
	s.hp, s.dirty = hp, true
	event(s, "health_changed")
	if s.gone then return end
	send_hp(s, kind ~= "set_hp_max")
	E.tell_punched(s)
	if s.hp == 0 then
		E.detach_object(s)
		core.run_callbacks(core.registered_on_dieplayers, 0, s.ref, reason)
	end
end
function E.set_player_breath(s, breath)
	s.breath, s.dirty = max(0, min(breath, s.props.breath_max)), true
	send_breath(s)
end
local function respawn(s)
	E.set_player_hp(s, s.props.hp_max, "respawn")
	E.set_player_breath(s, s.props.breath_max)
	if not core.run_callbacks(core.registered_on_respawnplayers, 4, s.ref) and not s.gone then E.teleport(s, find_spawn()) end
end
E.respawn_player = respawn

function E.punch_player(s, by, time, caps, x, y, z)
	if (s.armor.immortal or 0) ~= 0 or not on("enable_pvp") then
		if by and by.player then
			E.tell_punched(s)
			return 0
		end
	end
	local item = by and E.tool_in_hand(by)
	local damage, wear = E.hit_params(s.armor, caps, time, item and item:get_wear() or 0)
	local old = s.hp
	local handled = core.run_callbacks(core.registered_on_punchplayers, 4, s.ref, by and by.ref or nil, time, E.copy_table(caps),
		E.push_vector(x, y, z), damage)
	if not handled then
		E.set_player_hp(s, s.hp - damage, "punch", nil, { object = by and by.ref or nil })
	elseif by and by.player then
		E.tell_punched(s)
	end
	E.log(3, ("%s punched player %s (id=%d, hp=%d), damage=%d%s"):format(by and (by.player and "player " or "LuaEntity ") .. by.name or "(none)",
		s.name, s.id, s.hp, old - s.hp, handled and " (handled by Lua)" or ""))
	return wear
end

-- What nodes do to those inside them.
local HARM = {}
local function harm_of(id)
	local h = HARM[id]
	if not h then
		local name = core.get_name_from_content_id(id)
		local item = E.item_defs[E.item_ids[name] or -1]
		local def = item and item.def or {}
		h = { name = name, drowning = tonumber(def.drowning) or 0, damage = tonumber(def.damage_per_second) or 0 }
		HARM[id] = h
	end
	return h
end
-- The node that a place in tenths of a node is in, rounded as Luanti does.
local function node_of(v)
	v = f32(f32(v + (v > 0 and 5 or -5)) / 10)
	return v < 0 and math.ceil(v) or floor(v)
end
local function harm_at(x, y, z)
	x, y, z = node_of(x), node_of(y), node_of(z)
	local id = E.node_at(x, y, z)
	return harm_of(id), id, x, y, z
end
local function due(s, timer, dtime, wanted)
	s[timer] = f32(s[timer] + dtime)
	if s[timer] < wanted then return false end
	s[timer] = f32(s[timer] - wanted)
	return true
end
local function eyes(s)
	local pos = E.body_of(s).pos
	return pos[0], f32(pos[1] + f32(10 * s.props.eye_height)), pos[2]
end
E.eyes_of = eyes

local function suffer(s, dtime)
	if s.drowning and due(s, "drown_time", dtime, 2) then
		local h, _, x, y, z = harm_at(eyes(s))
		if h.drowning > 0 and s.hp > 0 then
			if s.breath > 0 then E.set_player_breath(s, s.breath - 1) end
			if s.breath == 0 then
				E.set_player_hp(s, s.hp - h.drowning, "drown", nil, { node = h.name, node_pos = E.push_vector(x, y, z) })
			end
		end
	end
	if s.gone then return end
	if s.breathing and due(s, "breath_time", dtime, 0.5) then
		local h, id = harm_at(eyes(s))
		if s.breath < s.props.breath_max and h.drowning == 0 and id ~= 127 and s.hp > 0 then E.set_player_breath(s, s.breath + 1) end
	end
	if s.gone or not s.hurting or not due(s, "hurt_time", dtime, 1) then return end
	local pos = E.body_of(s).pos
	local top, worst, name, place = f32(s.props.collisionbox[5] - f32(0.1)), 0, nil, nil
	local function check(height)
		local h, _, x, y, z = harm_at(pos[0], f32(pos[1] + f32(height * 10)), pos[2])
		if h.damage > worst then worst, name, place = h.damage, h.name, E.push_vector(x, y, z) end
	end
	local height = f32(0.1)
	while height < top do
		check(height)
		height = f32(height + 1)
	end
	check(top)
	if worst ~= 0 and s.hp > 0 then E.set_player_hp(s, s.hp - worst, "node_damage", nil, { node = name, node_pos = place }) end
end

function E.step_player(s, dtime)
	if (s.armor.immortal or 0) == 0 then suffer(s, dtime) end
	if s.gone then return end
	if s.looks_new then
		s.looks_new = false
		event(s, "properties_changed")
	end
	local most = longest_lag()
	for _, pool in ipairs({ s.dig_pool, s.move_pool }) do
		limit_pool(pool, most)
		pool.used = max(0, pool.used - dtime)
	end
	s.since_teleport, s.since_punch, s.dig_time = s.since_teleport + dtime, s.since_punch + dtime, s.dig_time + dtime
	s.push_time = max(s.push_time - dtime, 0)
	if s.parent then
		local to, body = E.body_of(s.parent).pos, E.body_of(s)
		for i = 0, 2 do s.good[i + 1], body.pos[i], body.speed[i] = to[i], to[i], 0 end
		E.bl_body_moved(E.world_handle, s.id)
		s.changed.position = true
	end
end

-- Movement -----------------------------------------------------------------------------------------------------------

local function put_player(s, x, y, z)
	local body = E.body_of(s)
	if body.pos[0] ~= f32(x) or body.pos[1] ~= f32(y) or body.pos[2] ~= f32(z) then s.dirty = true end
	body.pos[0], body.pos[1], body.pos[2] = x, y, z
	E.bl_body_moved(E.world_handle, s.id)
	s.changed.position = true
end
-- Movement that the server decides is always fine.
local function moved_by_server(s)
	local pos = E.body_of(s).pos
	s.good = { pos[0], pos[1], pos[2] }
	s.move_pool.used, s.since_teleport = s.move_pool.most, 0
end
function E.teleport(s, x, y, z, without_block)
	if s.parent then return end
	if not without_block then E.send_block(s.player, bit.arshift(node_of(x), 4), bit.arshift(node_of(y), 4), bit.arshift(node_of(z), 4)) end
	put_player(s, x, y, z)
	moved_by_server(s)
	send_place(s)
end
-- Moves a player relative to where their own client has them.
function E.shift_player(s, x, y, z)
	if s.parent then return end
	local pos = E.body_of(s).pos
	put_player(s, pos[0] + x, pos[1] + y, pos[2] + z)
	moved_by_server(s)
	message(0x5d)
	W.vec(x, y, z)
	send(s.player.peer)
end
function E.push_player(s, x, y, z)
	x, y, z = f32(x * 10), f32(y * 10), f32(z * 10)
	if s.push_time == 0 then s.push = { x, y, z } else s.push = { f32(s.push[1] + x), f32(s.push[2] + y), f32(s.push[3] + z) } end
	local p = s.push
	local pull = min(setting_number("movement_acceleration_default"), setting_number("movement_acceleration_air")) * 10
	s.push_time = f32(sqrt(p[1] * p[1] + p[2] * p[2] + p[3] * p[3]) / pull / 10)
	message(0x2b)
	W.vec(x, y, z)
	send(s.player.peer)
end

-- Whether the player got from the last good place to where they are faster than they can.
local function moved_too_fast(s)
	local pos, good = E.body_of(s).pos, s.good
	if s.parent or not (core.settings:get("anticheat_flags") or ""):find("movement", 1, true) then
		s.good = { pos[0], pos[1], pos[2] }
		return false
	end
	local p = s.physics
	local function speed(name) return setting_number("movement_speed_" .. name) * 10 * p["speed_" .. name] * p.speed end
	local walk = max(speed("crouch"), speed("walk"))
	if s.player.privs.fast then walk = max(walk, speed("fast")) end
	local jump = max(setting_number("movement_speed_jump") * 10 * p.jump * 2, speed("climb"))
	if s.push_time > 0 then walk, jump = max(walk, abs(s.push[1]), abs(s.push[3])), max(jump, abs(s.push[2])) end
	walk, jump = max(walk, 0.0001), max(jump, 0.0001)
	local x, y, z = pos[0] - good[1], pos[1] - good[2], pos[2] - good[3]
	local along = sqrt(x * x + z * z)
	local time = along / walk
	if y > 0 then time = max(time, y / max(jump, walk)) end
	if grab(s.move_pool, time / max(setting_number("anticheat_movement_tolerance"), 1)) then
		s.good = { pos[0], pos[1], pos[2] }
		return false
	end
	local cheated = s.since_teleport > longest_lag()
	if cheated then
		E.log(3, ("Server: %s moved too fast: V=%g, H=%g; resetting position."):format(s.name, y, along))
	end
	put_player(s, good[1], good[2], good[3])
	return cheated
end

-- Reads where a client says its player is.
function E.read_movement(s)
	local x, y, z = f32(f32(R.s32()) / 100), f32(f32(R.s32()) / 100), f32(f32(R.s32()) / 100)
	local vx, vy, vz = f32(f32(R.s32()) / 100), f32(f32(R.s32()) / 100), f32(f32(R.s32()) / 100)
	local pitch, yaw = f32(f32(R.s32()) / 100), f32(f32(R.s32()) / 100)
	local keys, fov, range = R.u32(), f32(R.u8() / 80), R.u8()
	local inverted, speed, way = false, nil, 0
	if R.left() > 0 then inverted = R.u8() % 2 == 1 end
	if R.left() > 0 then
		speed, way = R.f32(), R.f32()
		speed = speed ~= speed and 0 or max(0, min(speed, 1))
		if way ~= way or abs(way) == math.huge then way = 0 end
	else
		local function key(n) return bit.band(bit.rshift(keys, n), 1) end
		local right, up = key(3) - key(2), key(0) - key(1)
		speed = min(1, sqrt(right * right + up * up))
		way = speed > 0 and math.atan2(right, up) or 0
	end
	s.keys, s.walk_speed, s.walk_way = keys, speed, way
	local body = E.body_of(s)
	if not s.parent then
		put_player(s, x, y, z)
		body.speed[0], body.speed[1], body.speed[2] = vx, vy, vz
	end
	pitch, yaw = math.fmod(pitch, 360), math.fmod(yaw, 360)
	if yaw < 0 then yaw = f32(yaw + 360) end
	if pitch ~= s.pitch or yaw ~= body.turned[1] then s.dirty = true end
	s.pitch, body.turned[1] = pitch, yaw
	s.fov, s.wanted_range, s.camera_inverted = fov, range, inverted
	if moved_too_fast(s) then
		cheat(s, "moved_too_fast")
		if not s.gone then send_place(s) end
	end
end
E.on_message(0x23, function(c)
	local s = E.object_state(c.player)
	if s and s.hp > 0 then E.read_movement(s) end
end)
-- PLAYERITEM: which slot of the hotbar the player holds.
function E.select_slot(s, slot)
	local size = hotbar_size(s)
	if size == 0 then return false end
	if slot >= size then
		E.log(3, ("Player %s tried to access item=%d out of hotbar_itemcount=%d; ignoring."):format(s.name, slot, size))
		return false
	end
	s.wielded = slot
	return true
end
E.on_message(0x37, function(c)
	local s = E.object_state(c.player)
	if s then E.select_slot(s, R.u16()) end
end)
-- DAMAGE: the client says its player fell.
E.on_message(0x35, function(c)
	local s, damage = E.object_state(c.player), R.u16()
	if not s or (s.armor.immortal or 0) ~= 0 or s.hp == 0 then return end
	local pos = E.body_of(s).pos
	E.log(3, ("%s damaged by %d hp at (%g,%g,%g)"):format(s.name, damage, pos[0] / 10, pos[1] / 10, pos[2] / 10))
	E.set_player_hp(s, s.hp - damage, "fall", nil, nil, true)
end)
