-- The part of the probe about players and entities: properties, attachments, punches, movement, searches, dropped items.
local try, random, pick = ...

local events = {}
local names = setmetatable({}, { __mode = "k" })
local function name_of(o) return o == nil and "nil" or names[o] or o:is_valid() and o:get_luaentity() and o:get_luaentity().label or "?" end
local function note(...)
	local parts = { ... }
	for i = 1, select("#", ...) do parts[i] = tostring(parts[i]) end
	events[#events + 1] = table.concat(parts, " ")
end
local function take_events()
	local all = events
	events = {}
	return all
end
local function v(x, y, z) return { x = x, y = y, z = z } end
local function exact(p) return p and ("%.9g,%.9g,%.9g"):format(p.x, p.y, p.z) or "nil" end

-- Shapes to bump into ------------------------------------------------------------------------------------------------

local STEP = { type = "fixed", fixed = { { -0.5, -0.5, -0.5, 0.5, 0, 0.5 }, { -0.5, 0, 0, 0.5, 0.5, 0.5 } } }
core.register_node("probe:slab", { drawtype = "nodebox", paramtype = "light", node_box = { type = "fixed", fixed = { -0.5, -0.5, -0.5, 0.5, 0, 0.5 } } })
core.register_node("probe:stair", { drawtype = "nodebox", paramtype = "light", paramtype2 = "facedir", node_box = STEP })
core.register_node("probe:stair4", { drawtype = "nodebox", paramtype = "light", paramtype2 = "4dir", node_box = STEP })
core.register_node("probe:stair6", { drawtype = "nodebox", paramtype = "light", paramtype2 = "wallmounted", node_box = STEP })
core.register_node("probe:sign", { drawtype = "nodebox", paramtype = "light", paramtype2 = "wallmounted", node_box = { type = "wallmounted",
	wall_top = { -0.4, 0.4, -0.3, 0.4, 0.5, 0.3 }, wall_bottom = { -0.4, -0.5, -0.3, 0.4, -0.4, 0.3 }, wall_side = { -0.5, -0.3, -0.4, -0.4, 0.3, 0.4 } } })
core.register_node("probe:plate", { drawtype = "signlike", paramtype = "light", paramtype2 = "wallmounted", collision_box = { type = "wallmounted" } })
core.register_node("probe:pole", { drawtype = "torchlike", paramtype = "light", collision_box = { type = "wallmounted", fixed = { 0, 0, 0, 1, 1, 1 } } })
core.register_node("probe:fence", { drawtype = "nodebox", paramtype = "light", connects_to = { "group:joins", "probe:fence", "probe:solid" }, connect_sides = { "front", "left", "right", "back" },
	node_box = { type = "connected", fixed = { -0.1, -0.5, -0.1, 0.1, 0.5, 0.1 }, connect_front = { -0.05, 0, -0.5, 0.05, 0.2, -0.1 },
		connect_left = { { -0.5, 0, -0.05, -0.1, 0.2, 0.05 }, { -0.5, -0.3, -0.05, -0.1, -0.1, 0.05 } }, connect_back = { -0.05, 0, 0.1, 0.05, 0.2, 0.5 },
		connect_right = { 0.1, 0, -0.05, 0.5, 0.2, 0.05 }, connect_top = { -0.2, 0.4, -0.2, 0.2, 0.5, 0.2 }, disconnected = { -0.3, -0.5, -0.3, 0.3, -0.4, 0.3 },
		disconnected_sides = { -0.2, 0.3, -0.2, 0.2, 0.5, 0.2 }, disconnected_bottom = { -0.25, -0.5, -0.25, 0.25, -0.45, 0.25 } } })
core.register_node("probe:gate", { drawtype = "nodebox", paramtype = "light", paramtype2 = "facedir", groups = { joins = 1 }, connect_sides = { "left", "front", "top" }, node_box = STEP })
core.register_node("probe:jelly", { groups = { bouncy = 70 } })
core.register_node("probe:trampoline", { groups = { bouncy = -90 }, drawtype = "nodebox", node_box = { type = "fixed", fixed = { -0.5, -0.5, -0.5, 0.5, 0.3, 0.5 } } })
core.register_node("probe:tall", { drawtype = "nodebox", paramtype = "light", node_box = STEP, collision_box = { type = "fixed", fixed = { -0.2, -0.5, -0.2, 0.2, 1, 0.2 } } })
core.register_node("probe:mist", { walkable = false, drawtype = "nodebox", node_box = STEP })
core.register_node("probe:ore", { drop = "probe:lump 3", groups = { oddly = 1 } })
core.register_node("probe:sand", { groups = { falling_node = 1 }, drop = { max_items = 1, items = { { items = { "probe:sand", "probe:ingot 2" } } } } })

local SHAPES = { "probe:solid", "probe:slab", "probe:stair", "probe:stair", "probe:stair4", "probe:stair6", "probe:sign", "probe:plate", "probe:pole", "probe:fence",
	"probe:fence", "probe:fence", "probe:gate", "probe:jelly", "probe:trampoline", "probe:tall", "probe:mist", "probe:snow", "probe:water", "probe:glass" }

-- Entities -----------------------------------------------------------------------------------------------------------

local function noted(name) return function(self, ...)
	local parts = { self.label, name }
	for i = 1, select("#", ...) do
		local x = select(i, ...)
		parts[#parts + 1] = type(x) == "userdata" and name_of(x) or type(x) == "table" and (x.x and exact(x) or "table") or tostring(x)
	end
	note(unpack(parts))
end end
core.register_entity("probe:thing", {
	initial_properties = { hp_max = 20, physical = true, collisionbox = { -0.3, -0.3, -0.3, 0.3, 0.3, 0.3 }, stepheight = 0.6, textures = { "a.png", "b.png" } },
	on_activate = function(self, state, seconds)
		self.label = state
		names[self.object] = state
		note(state, "activate", type(seconds), self.object:get_hp(), self.object:is_valid(), core.luaentities[tonumber(tostring(self.object):match("id: (%d+)"))] == self)
	end,
	on_deactivate = noted("deactivate"), on_punch = noted("punch"), on_death = noted("death"), on_rightclick = noted("rightclick"),
	on_attach_child = noted("attach_child"), on_detach_child = noted("detach_child"), on_detach = noted("detach"),
	get_staticdata = function(self)
		note(self.label, "save")
		return self.label .. "+"
	end,
})
core.register_entity("probe:tough", { initial_properties = { static_save = false }, on_punch = function() return true end })
core.register_entity("probe:plain", { hp_max = 3, visual = "cube", collisionbox = { 1, 2, 3, -1, -2, -3 }, node = 5, initial_properties = { glow = 300 } })
core.register_entity("probe:broken", { on_activate = function() error("no") end })
core.register_entity("probe:shy", { on_activate = function(self) self.object:remove() end })
core.register_entity("probe:zero", { initial_properties = { hp_max = 0 } })

local MID = v(200, 10, 200)
local function spawn(kind, label, at) return core.add_entity(at or MID, kind or "probe:thing", label) end

local PROPS = {
	hp_max = { 5, 1, 0, -3, 70000, "8", "x", 2.7 }, breath_max = { 4, -1, 65537 }, physical = { true, false, 1 }, collide_with_objects = { true, false, "no" },
	collisionbox = { { -1, -1, -1, 1, 1, 1 }, { 1, 2, 3, -1, -2, -3 }, {}, { 0.1, 0.2 }, 5, { "1", "x", 3, 4, 5, 6 } },
	selectionbox = { { -1, -1, -1, 1, 1, 1, rotate = true }, { 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, rotate = false }, { rotate = 3 }, false },
	pointable = { true, false, "blocking" }, visual = { "cube", "mesh", "nonsense", "node", 5 }, mesh = { "a.b3d", 7 },
	visual_size = { v(1, 2, 3), { x = 2, y = 3 }, { x = 0.1, y = 0.2, z = "0.3" }, 4 }, textures = { {}, { "x" }, { "x", 5, "z" }, "x" }, colors = { { "red", "#12345678", { r = 1, g = 2, b = 3 } }, {} },
	node = { { name = "probe:stair", param2 = 3 }, { name = "air" }, 6 }, spritediv = { { x = 2, y = 3.9 }, { x = -70000, y = 1 } }, initial_sprite_basepos = { { x = 1, y = -1 } },
	is_visible = { false, true, 0 }, makes_footstep_sound = { true }, stepheight = { 0.1, 1.3, -1, "0.7" }, eye_height = { 0.7 }, automatic_rotate = { 1.1, 0 },
	automatic_face_movement_dir = { true, false, 90, "45.5", {} }, automatic_face_movement_max_rotation_per_sec = { 0.3, -5 }, backface_culling = { false }, glow = { 5, 200, -300, 3.9 },
	nametag = { "name", "", 5 }, nametag_color = { "blue", "nope", { a = 1, r = 2, g = 3, b = 4 }, 4278190335 }, nametag_bgcolor = { "red", false, "#fff8", "nope" },
	nametag_fontsize = { 12, false, 3.9, -1, "x" }, nametag_scale_z = { true }, infotext = { "info\0rest", "" }, static_save = { false, true }, wield_item = { "probe:lump 3", ItemStack("probe:pick 1 5"), "", "no:such" },
	zoom_fov = { 15.5 }, use_texture_alpha = { true }, shaded = { false }, show_on_minimap = { true }, step_up_mode = { "legacy", "floaty", "rigid", "nonsense" }, damage_texture_modifier = { "^[x", "" },
}
local PROP_NAMES = {}
for name in pairs(PROPS) do PROP_NAMES[#PROP_NAMES + 1] = name end
table.sort(PROP_NAMES)

local function properties()
	for _, kind in ipairs({ "probe:thing", "probe:tough", "probe:plain", "probe:nobody", "__builtin:item", "__builtin:falling_node" }) do
		try("new " .. kind, function()
			local o = spawn(kind, kind == "__builtin:item" and "probe:lump 3" or "p")
			if kind == "__builtin:item" then o:set_properties({ automatic_rotate = 1, visual_size = v(1, 1, 1) }) end
			local out = { o:get_properties(), o:get_hp(), o:get_luaentity() and o:get_luaentity().name or "none", o:get_armor_groups() }
			o:remove()
			return out, o:get_properties()
		end)
	end
	for _, name in ipairs(PROP_NAMES) do
		for i, value in ipairs(PROPS[name]) do
			try("property " .. name .. " " .. i, function()
				local o = spawn(nil, "p")
				local ok = pcall(o.set_properties, o, { [name] = value })
				local got, hp = o:get_properties(), o:get_hp()
				o:remove()
				return ok, got, hp
			end)
		end
	end
	for i = 1, 60 do
		local set = {}
		for _ = 1, random(6) do
			local name = pick(PROP_NAMES)
			set[name] = pick(PROPS[name])
		end
		try("properties " .. i, function()
			local o = spawn(pick({ "probe:thing", "probe:plain" }), "p")
			local ok = pcall(o.set_properties, o, set)
			local got = o:get_properties()
			o:remove()
			return ok, got
		end)
	end
	take_events()
	try("wrong properties", function() local o = spawn(nil, "p") o:set_properties(5) end)
	try("no properties", function() local o = spawn(nil, "p") return o:set_properties(nil), o:get_hp() end)
end

local ODD = { v(1.5, -2.25, 1e-3), v(0, 0, 0), v(1e9, 0, 0), v(0 / 0, 0, 0), v(1 / 0, 0, 0), v("3", 4, 5), v(1, 2), {}, 5, "here", v(31007.4, 0, 0), v(31008, 0, 0), v(0, -31007.6, 0), v(1e300, 0, 0), v(123.456789, 0.1, -0.3) }
local ARGS = {
	set_pos = ODD, add_pos = ODD, move_to = ODD, set_velocity = ODD, add_velocity = ODD, set_acceleration = ODD, set_rotation = ODD,
	set_yaw = { 0, 1, -7.5, "2", "x", {}, 0 / 0, 1e39, 100 }, set_hp = { 5, 0, -1, 70000, 2.9, "3", "x", 0 / 0 }, set_texture_mod = { "^x", "", 5, {} },
	set_armor_groups = { {}, { fleshy = 100 }, { fleshy = 0, immortal = 1 }, { fleshy = 2.7 }, { fleshy = "5" }, { fleshy = "x" }, 5, { [3] = 4 } },
	set_animation = { { x = 5, y = 9 }, { x = 9, y = 5 }, { x = -3, y = 4 }, {}, 5 }, set_animation_frame_speed = { 3, "4", "x", 0.1 },
	play_animation = { 1, "walk", 0, 65536, 65537, 2.9, {} }, update_animation = { 1, "walk", 0 }, stop_animation = { 1, "walk", 0, {} },
	set_bone_override = { "head", "", 5, {} }, get_bone_override = { "head", "x", {} }, set_bone_position = { "arm", 6, {} }, get_bone_position = { "arm", "x" },
	set_nametag_attributes = { { text = "t" }, { color = "red" }, { bgcolor = "#1234" }, { bgcolor = false, text = "" }, {}, 5 }, set_sprite = { { x = 1, y = 2 }, {}, 5 },
	set_observers = { {}, { a = true }, { ["not ok!"] = true }, { a = false }, { [5] = true }, 5 }, set_wielded_item = { "probe:lump", {}, 5 },
}
local GETTERS = { "is_valid", "get_pos", "get_velocity", "get_acceleration", "get_rotation", "get_yaw", "get_hp", "get_armor_groups", "get_animation", "get_animations", "get_attach",
	"get_children", "get_nametag_attributes", "get_observers", "get_effective_observers", "get_texture_mod", "get_inventory", "get_wield_list", "get_wield_index", "get_wielded_item",
	"is_player", "get_player_name", "get_bone_overrides", "get_properties", "get_entity_name", "get_look_dir", "get_player_control", "get_breath", "get_fov", "get_meta", "get_sky", "get_look_horizontal",
	"get_eye_offset", "get_day_night_ratio", "hud_get_flags", "get_physics_override", "getpos", "getvelocity", "getacceleration", "getyaw", "get_player_velocity" }

local function methods()
	local order = {}
	for name in pairs(ARGS) do order[#order + 1] = name end
	table.sort(order)
	for _, name in ipairs(order) do
		for i = 1, 20 do
			local arg = ARGS[name][i]
			if arg == nil and i > #ARGS[name] + 1 then break end
			local o = spawn(nil, "m")
			o:set_animation({ x = 1, y = 2 }, 3, 4, false)
			o:play_animation("walk", { speed = 2, max_frame = 7, start_frame = 3, priority = 2.9, loop = false })
			try(name .. " " .. i, function() return o[name](o, arg) end)
			for _, getter in ipairs({ "get_pos", "get_velocity", "get_acceleration", "get_rotation", "get_yaw", "get_hp", "get_armor_groups", "get_animation", "get_animations",
				"get_bone_overrides", "get_nametag_attributes", "get_observers", "get_texture_mod" }) do try("  " .. getter, o[getter], o) end
			o:remove()
			try("  events", take_events)
		end
	end
	local o = spawn(nil, "m")
	for _, spec in ipairs({ { min_frame = 5, max_frame = 2 }, { speed = -1, max_frame = 9 }, { min_frame = "3" }, { loop = 5, blend = 0.1 }, { priority = -5 } }) do
		try("play", function() o:play_animation(2, spec) return o:get_animations() end)
	end
	try("animation values", function() o:set_animation({ x = 1, y = 5 }, 7, 0.3, nil) return o:get_animation() end)
	try("animation speed", function() o:update_animation(2, { speed = 0.7 }) o:update_animation("nobody", { speed = 1 }) return o:get_animations() end)
	try("animation stop", function() o:stop_animation() return o:get_animations(), o:get_animation() end)
	for i, b in ipairs({ { position = { vec = v(1, 2, 3) } }, { rotation = { vec = v(1, 2, 3), absolute = true, interpolation = 0.3 } }, { scale = { interpolation = 2 } }, { scale = { vec = v(2, 0, 1) }, position = {} }, {} }) do
		try("bone " .. i, function() o:set_bone_override("b" .. i, b) return o:get_bone_override("b" .. i), o:get_bone_position("b" .. i) end)
	end
	try("old bone", function() o:set_bone_position("c", v(1, 2, 3), v(90, -45, 720)) return o:get_bone_override("c"), o:get_bone_position("c") end)
	try("bones", function() o:set_bone_override("b1", nil) return o:get_bone_overrides() end)
	for _, getter in ipairs(GETTERS) do try("live " .. getter, function() return o[getter](o) end) end
	try("text", function() return (tostring(o):gsub("%d+", "N")), type(o), o == core.object_refs[tonumber(tostring(o):match("id: (%d+)"))] end)
	try("guid", function() return #o:get_guid(), o:get_guid():sub(1, 1), core.objects_by_guid[o:get_guid()] == o end)
	o:remove()
	try("after", take_events)
	for _, getter in ipairs(GETTERS) do try("gone " .. getter, function() return o[getter](o) end) end
	for _, name in ipairs(order) do try("gone " .. name, function() return o[name](o, ARGS[name][1]) end) end
	try("gone text", function() return (tostring(o):gsub("0x%x+", "N")) end)
	for _, wrong in ipairs({ 5, "x", {}, ItemStack("") }) do try("wrong self", o.get_pos, wrong) try("wrong self hp", o.set_hp, wrong, 5) end
	try("no self", o.get_pos)
	for i, p in ipairs(ODD) do
		try("add_entity " .. i, function()
			local new = core.add_entity(p, "probe:thing", "odd")
			local at = new and new:get_pos()
			if new then new:remove() end
			return at
		end)
	end
	try("add nothing", core.add_entity, MID)
	try("add wrong", core.add_entity, MID, {})
	try("add shy", core.add_entity, MID, "probe:shy")
	try("add broken", core.add_entity, MID, "probe:broken")
	try("add zero", core.add_entity, MID, "probe:zero")
	try("add item", function() local item = core.add_item(MID, "probe:lump 5") item:set_properties({ automatic_rotate = 1, visual_size = v(1, 1, 1) }) return item:get_luaentity().itemstring, item:get_properties() end)
	try("add no item", core.add_item, MID, "")
	try("add unknown item", core.add_item, MID, "no:such")
	try("add item nowhere", core.add_item, 5, "probe:lump")
	take_events()
end

local function family()
	local all = {}
	for i = 1, 8 do all[i] = spawn(nil, "f" .. i) end
	take_events()
	try("attach to itself", function() all[1]:set_attach(all[1]) end)
	try("attach to nothing", function() all[1]:set_attach() end)
	for i = 1, 150 do
		local a, b, what = random(8), random(8), random(10)
		if not all[a]:is_valid() then
			all[a] = spawn(nil, "f" .. a .. "/" .. i)
		end
		if what <= 6 and a ~= b then
			try("attach " .. a .. " to " .. b, function() return all[a]:set_attach(all[b], pick({ "", "bone" }), pick({ v(0, 0, 0), v(1, 2.5, 3) }), v(0, i, 0), i % 2 == 0) end)
		elseif what <= 8 then
			try("detach " .. a, function() return all[a]:set_detach() end)
		elseif what == 9 then
			try("remove " .. a, function() return all[a]:remove() end)
		else
			try("moving " .. a, function() all[a]:set_pos(v(200 + i, 5, 5)) return all[a]:get_pos() end)
		end
		try("  events", take_events)
		try("  tree", function()
			local list = {}
			for k = 1, 8 do
				if all[k]:is_valid() then
					local parent, bone, pos, turned, visible = all[k]:get_attach()
					local children = {}
					for n, child in ipairs(all[k]:get_children()) do children[n] = name_of(child) end
					list[k] = { name_of(parent), bone, pos, turned, visible, table.concat(children, " ") }
				end
			end
			return list
		end)
	end
	for i, o in ipairs(all) do
		if o:is_valid() then o:set_observers(({ nil, { a = true, b = true }, { b = true }, {} })[i % 4 + 1]) end
	end
	try("observers", function()
		local list = {}
		for i, o in ipairs(all) do list[i] = o:is_valid() and { o:get_observers() or "all", o:get_effective_observers() or "all" } or "gone" end
		return list
	end)
	for _, o in ipairs(all) do o:remove() end
	try("  events", take_events)
end

local function fights()
	local CAPS = { {}, { damage_groups = { fleshy = 5 } }, { full_punch_interval = 2, damage_groups = { fleshy = 3, choppy = 2 }, punch_attack_uses = 10 }, { damage_groups = { fleshy = -4 } }, { damage_groups = { fleshy = 40000 } } }
	local ARMOR = { {}, { fleshy = 100 }, { fleshy = 33, choppy = 150 }, { fleshy = 100, immortal = 1 }, { fleshy = 100, punch_operable = 1 }, { fleshy = -50 } }
	for i = 1, 80 do
		local armor, caps, time = pick(ARMOR), pick(CAPS), pick({ 0.3, 1, 1.4, 5, -1, "2" })
		try("punch " .. i, function()
			local o, by = spawn(nil, "victim"), spawn(nil, "puncher", v(random(9) + 195, 10, 200))
			take_events()
			o:set_armor_groups(armor)
			local wear = o:punch(pick({ by, by, false }) or nil, pick({ time, time, false }) or nil, caps, pick({ v(1, 2, 3), false, false }) or nil)
			local hp, valid = o:get_hp(), o:is_valid()
			o:remove()
			by:remove()
			return wear, hp, valid, take_events()
		end)
		try("hit params " .. i, core.get_hit_params, armor, caps, time, i * 300)
		try("dig params " .. i, core.get_dig_params, { cracky = random(4), level = random(3) - 1, dig_immediate = random(20) }, { groupcaps = { cracky = { times = { [1] = 3, [2] = 2, [3] = 1.1 }, uses = 10 * random(5), maxlevel = random(3) } } }, i * 300)
	end
	for _, kind in ipairs({ "probe:tough", "probe:plain", "probe:nobody" }) do
		try("punch " .. kind, function()
			local o = spawn(kind, "k")
			o:set_armor_groups({ fleshy = 100 })
			local a = o:punch(nil, nil, CAPS[2])
			return a, o:get_hp(), o:is_valid(), o:punch(nil, nil, CAPS[5])
		end)
	end
	try("punch without tool", function() return spawn(nil, "k"):punch(nil, 1) end)
	try("click", function()
		local o, by = spawn(nil, "clicked"), spawn(nil, "clicker")
		take_events()
		o:right_click(by)
		o:set_hp(0, { type = "fall" })
		by:right_click(o)
		by:remove()
		return take_events()
	end)
	try("click by nobody", function() return spawn(nil, "k"):right_click() end)
	take_events()
end

local function searches()
	local all = {}
	for i = 1, 120 do all[i] = spawn(nil, "s" .. i, v(200 + random(4000) / 100, random(3000) / 100, 200 + random(4000) / 100)) end
	take_events()
	local function labels(list)
		local out = {}
		for i, o in ipairs(list) do out[i] = name_of(o) end
		table.sort(out)
		return #out, table.concat(out, " ")
	end
	for i = 1, 120 do
		local p, r = v(200 + random(5000) / 100, random(3000) / 100, 200 + random(4000) / 100), random(2500) / 100
		try("near " .. i, function() return labels(core.get_objects_inside_radius(p, r)) end)
		local q = v(p.x + random(1000) / 50 - 10, p.y - random(200) / 10, p.z + r)
		try("in area " .. i, function() return labels(core.get_objects_in_area(p, q)) end)
		if i % 10 == 0 then
			for k = 1, 10 do all[i - k + 1]:set_pos(all[random(120)]:get_pos() or p) end
			all[random(120)]:remove()
			take_events()
		end
	end
	for i, p in ipairs(ODD) do
		try("near odd " .. i, function() return labels(core.get_objects_inside_radius(p, 5)) end)
		try("area odd " .. i, function() return labels(core.get_objects_in_area(p, MID)) end)
	end
	for _, r in ipairs({ 0, -1, 1e9, 0 / 0, "5", "x" }) do try("radius " .. tostring(r), function() return labels(core.get_objects_inside_radius(MID, r)) end) end
	for _, o in ipairs(all) do o:remove() end
	take_events()
end

-- Movement -----------------------------------------------------------------------------------------------------------

local LOW, HIGH = v(192, 0, 192), v(239, 31, 239)
local function build()
	for x = LOW.x, HIGH.x do for z = LOW.z, HIGH.z do
		core.swap_node(v(x, 1, z), { name = random(9) == 1 and pick({ "probe:jelly", "probe:trampoline" }) or "probe:solid" })
		if x == LOW.x or z == LOW.z or x == HIGH.x or z == HIGH.z then
			for y = 2, 12 do core.swap_node(v(x, y, z), { name = "probe:solid" }) end
		elseif random(4) == 1 then
			for y = 2, 1 + random(4) do core.swap_node(v(x, y, z), { name = pick(SHAPES), param2 = random(24) - 1 }) end
		elseif random(6) == 1 then
			core.swap_node(v(x, 3 + random(5), z), { name = pick(SHAPES), param2 = random(64) - 1 })
		end
	end end
end

local runners, items, trail = {}, {}, {}
local steps, running = {}, false
local STEPS = 45
local boxes = {}
-- The object that was hit. When another one nearby has its side at the same place, both are hit at the same moment, and which
-- one Luanti names depends on nothing but the order in its search tree.
local function name_of_hit(c)
	local o, axis = c.object, c.axis
	local box = o ~= nil and o:is_valid() and boxes[o]
	if not box then return name_of(o) end
	local k, p = axis == "x" and 1 or axis == "y" and 2 or 3, o:get_pos()
	for other, b in pairs(boxes) do
		if other ~= o and other:is_valid() then
			local q = other:get_pos()
			if vector.distance(p, q) < 4 and (math.abs(p[axis] + box[k] - q[axis] - b[k]) < 1e-3 or math.abs(p[axis] + box[k + 3] - q[axis] - b[k + 3]) < 1e-3) then return "one of several" end
		end
	end
	return name_of(o)
end
core.register_entity("probe:runner", {
	initial_properties = { static_save = false },
	on_activate = function(self, state) self.label, self.log = state, {} end,
	on_step = function(self, dtime, moved)
		if not running then return end
		local o = self.object
		local parts = { exact(o:get_pos()), exact(o:get_velocity()), exact(o:get_rotation()), exact(o:get_acceleration()) }
		if moved then
			parts[#parts + 1] = tostring(moved.touching_ground) .. "/" .. tostring(moved.collides) .. "/" .. tostring(moved.standing_on_object)
			for _, c in ipairs(moved.collisions) do
				parts[#parts + 1] = table.concat({ c.type, c.axis, c.node_pos and core.pos_to_string(c.node_pos) or name_of_hit(c), exact(c.new_pos), exact(c.old_velocity), exact(c.new_velocity) }, " ")
			end
		end
		self.log[#self.log + 1] = table.concat(parts, " | ")
		-- Keeps things moving.
		if #self.log % 15 == 0 then o:add_velocity(self.kick) end
	end,
})
local function launch()
	for i = 1, 260 do
		local size = random(12) / 10
		local at = v(LOW.x + 1 + random(4500) / 100, 2 + random(900) / 100, LOW.z + 1 + random(4500) / 100)
		local o = core.add_entity(at, "probe:runner", "r" .. i)
		o:set_properties({ physical = random(10) > 1, collide_with_objects = random(3) > 1, collisionbox = { -size / 2, -random(5) / 10, -size / 2, size / 2, size, size / 2 },
			stepheight = pick({ 0, 0, 0.55, 1.1 }), step_up_mode = pick({ "legacy", "floaty", "rigid" }), automatic_face_movement_dir = pick({ false, 0, 90, -45.5 }),
			automatic_face_movement_max_rotation_per_sec = pick({ -1, 90, 360 }), automatic_rotate = pick({ 0, 0, 2 }) })
		o:set_velocity(v(random(1200) / 100 - 6, random(1200) / 100 - 6, random(1200) / 100 - 6))
		o:set_acceleration(pick({ v(0, -9.81, 0), v(0, -9.81, 0), v(0, 0, 0), v(1, -5, -2), v(-3, 4, 0) }))
		o:get_luaentity().kick = v(random(1200) / 100 - 6, random(800) / 100, random(1200) / 100 - 6)
		if i % 13 == 0 then o:set_attach(runners[i - random(12)], "", v(0, 1, 0)) end
		names[o], boxes[o] = "r" .. i, o:get_properties().collisionbox
		runners[i] = o
	end
	for i = 1, 40 do
		local at = v(LOW.x + 3 + random(4000) / 100, 5 + random(400) / 100, LOW.z + 3 + random(4000) / 100)
		items[i] = core.add_item(at, pick({ "probe:lump", "probe:ingot 2", "probe:lump 40" }))
		items[i]:set_velocity(v(random(400) / 100 - 2, 2, random(400) / 100 - 2))
	end
	for i = 41, 50 do
		local at = v(LOW.x + 3 + random(40), 14, LOW.z + 3 + random(40))
		core.set_node(at, { name = "probe:sand", param2 = i })
		local ok, o = core.spawn_falling_node(at)
		items[i] = ok and o or nil
	end
end
local function report()
	for i, o in ipairs(runners) do
		local log = o:is_valid() and o:get_luaentity().log or {}
		for k = 1, STEPS do try("runner " .. i .. " step " .. k, function() return log[k] end) end
		o:remove()
	end
	for k, line in ipairs(trail) do try("items step " .. k, function() return line end) end
	for i = 1, 50 do if items[i] then items[i]:remove() end end
end

-- Everything that takes time, one part after the other ------------------------------------------------------------------

local CORNERS = {}
for x = 12, 14 do for y = 0, 1 do for z = 12, 14 do CORNERS[#CORNERS + 1] = v(x * 16, y * 16, z * 16) end end end
local function wait_for(test, f)
	local tries = 0
	local function look()
		tries = tries + 1
		if test() or tries > 400 then f(tries <= 400) else core.after(0, look) end
	end
	look()
end
local function awake(status) return function()
	for _, p in ipairs(CORNERS) do if core.compare_block_status(p, "active") ~= status then return false end end
	return true
end end

-- Sorted and without repetitions, because how often a timer rings in real time is up to chance.
local function once(list)
	local seen, out = {}, {}
	for _, line in ipairs(list) do
		if not seen[line] then out[#out + 1] = line end
		seen[line] = true
	end
	table.sort(out)
	return out
end

local on_step
core.register_globalstep(function(dtime) if on_step then on_step(dtime) end end)

local function sleeping(done)
	for i = 1, 12 do
		local o = spawn(nil, "sleeper" .. i, v(200 + i * 2.5, 20, 200 + i))
		o:set_properties({ physical = false, hp_max = 10 + i })
		o:set_velocity(v(i / 1000, 0, 0))
		o:set_rotation(v(i, i / 2, 0.1))
		if i % 4 == 0 then o:set_properties({ static_save = false }) end
	end
	local timer = core.get_node_timer(v(200, 25, 200))
	core.set_node(v(200, 25, 200), { name = "probe:ticker" })
	timer:set(5, 0)
	try("asleep events before", take_events)
	try("status", function() return core.compare_block_status(MID, "unknown"), core.compare_block_status(MID, "loaded"), core.compare_block_status(MID, "nonsense"), #core.get_active_blocks() end)
	for _, p in ipairs(CORNERS) do core.forceload_free_block(p, true) end
	wait_for(awake(false), function(ok)
		local all = once(take_events())
		try("asleep", function() return ok, all, #core.get_active_blocks() end)
		for _, p in ipairs(CORNERS) do core.forceload_block(p, true, -1) end
		wait_for(awake(true), function(ok_again)
			all = once(take_events())
			local found = {}
			for _, o in ipairs(core.get_objects_in_area(v(195, 15, 195), v(245, 25, 245))) do
				found[#found + 1] = table.concat({ name_of(o), o:get_hp(), exact(o:get_rotation()), exact(o:get_velocity()), math.floor(o:get_pos().x * 10) }, " ")
			end
			table.sort(found)
			try("awake", function() return ok_again, all, found end)
			core.clear_objects()
			all = take_events()
			table.sort(all)
			try("cleared", function() return all, #core.get_objects_in_area(LOW, HIGH) end)
			done()
		end)
	end)
end

core.register_node("probe:ticker", { on_timer = function(p, elapsed, node, timeout)
	note("timer", core.pos_to_string(p), node.name, timeout, elapsed >= timeout)
	return timeout < 0.35
end })
local function ticking(done)
	for i = 1, 6 do
		local p = v(200 + i, 24, 205)
		core.set_node(p, { name = "probe:ticker" })
		core.get_node_timer(p):start(i / 10)
	end
	local count = 0
	on_step = function(dtime)
		count = count + dtime
		if count < 1.3 then return end
		on_step = nil
		try("timers", function() return once(take_events()) end)
		for i = 1, 6 do try("timer " .. i, function() return core.get_node_timer(v(200 + i, 24, 205)):is_started() end) end
		done()
	end
end

local function digging()
	for i, name in ipairs({ "probe:ore", "probe:sand", "probe:solid", "probe:stone", "probe:glass", "probe:water" }) do
		local p = v(210, 20, 200 + 3 * i)
		try("dig " .. name, function()
			core.set_node(p, { name = name })
			local ok = core.dig_node(p)
			local dropped = {}
			for _, o in ipairs(core.get_objects_inside_radius(p, 1)) do
				local e = o:get_luaentity()
				dropped[#dropped + 1] = (e.itemstring or e.name) .. " " .. exact(vector.round(o:get_pos()))
				o:remove()
			end
			table.sort(dropped)
			return ok, dropped
		end)
	end
end

return function(done)
	core.emerge_area(LOW, v(239, 31, 239), function(_, _, left)
		if left > 0 then return end
		for _, p in ipairs(CORNERS) do core.forceload_block(p, true, -1) end
		wait_for(awake(true), function(ok)
			try("awake blocks", function() return ok end)
			for _, part in ipairs({ properties, methods, family, fights, searches, digging }) do part() end
			ticking(function() sleeping(function()
				core.after(1.5, function()
					build()
					-- bluanti repeats the steps that the real Luanti took, from the next one on.
					core.settings:set("replay_steps", core.get_worldpath() .. "/steps.txt")
					core.after(0, function()
					launch()
					running = true
					on_step = function(dtime)
						steps[#steps + 1] = ("%.9g"):format(dtime)
						local line = {}
						for i = 1, 50 do
							local o = items[i]
							line[i] = o and (o:is_valid() and exact(o:get_pos()) .. " " .. (o:get_luaentity().itemstring or "") or "gone") or "none"
						end
						trail[#trail + 1] = table.concat(line, " | ")
						if #steps <= STEPS then return end
						running, on_step = false, nil
						core.settings:set("replay_steps", "")
						core.safe_file_write(core.get_worldpath() .. "/steps.txt", table.concat(steps, "\n") .. "\n")
						report()
						done()
					end
					end)
				end)
			end) end)
		end)
	end)
end
