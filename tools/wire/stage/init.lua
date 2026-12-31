-- Everything a server can tell its clients, in acts that a chat command starts. It runs in the real Luanti and in
-- bluanti, so nothing here may depend on chance or on how long steps take.
local acts = {}
local singer, dancer -- players, as in the script
local kept = {}

-- The same text for the same table, whatever order `pairs` has.
local function plain(t)
	local out = {}
	for k, v in pairs(t) do out[#out + 1] = k .. "=" .. tostring(v) end
	table.sort(out)
	return table.concat(out, " ")
end

core.register_entity("stage:thing", {
	initial_properties = { visual = "cube", visual_size = { x = 0.5, y = 0.5 }, textures = { "a.png", "b.png", "c.png", "d.png", "e.png", "f.png" },
		hp_max = 30, physical = false, pointable = true, collisionbox = { -0.3, -0.3, -0.3, 0.3, 0.3, 0.3 }, static_save = false,
		nametag = "thing", nametag_color = "#ff8800", infotext = "a thing", glow = 3 },
	on_punch = function(self, puncher, time, caps, dir, damage)
		core.chat_send_all(("thing punched by %s: %d, %s"):format(puncher and puncher:get_player_name() or "nobody", damage, plain(caps.damage_groups)))
	end,
	on_death = function(self, killer) core.chat_send_all("thing killed by " .. (killer and killer:get_player_name() or "nobody")) end,
	on_rightclick = function(self, clicker) core.chat_send_all("thing clicked by " .. clicker:get_player_name()) end,
	on_attach_child = function(self, child) core.chat_send_all("thing carries " .. (child:is_player() and child:get_player_name() or "something")) end,
	on_detach_child = function(self, child) core.chat_send_all("thing lets go of " .. (child and child:is_player() and child:get_player_name() or "something")) end,
	on_detach = function(self) core.chat_send_all("thing is let go of") end,
})
core.register_entity("stage:still", { initial_properties = { visual = "sprite", textures = { "still.png" }, physical = false, static_save = false,
	spritediv = { x = 4, y = 4 }, initial_sprite_basepos = { x = 0, y = 1 }, is_visible = true, makes_footstep_sound = true } })
core.register_tool("stage:sword", { description = "Sword", inventory_image = "sword.png", range = 6,
	tool_capabilities = { full_punch_interval = 0.5, max_drop_level = 1, damage_groups = { fleshy = 4, icy = 2 }, punch_attack_uses = 10 } })
-- For blows that come too fast: how much they hurt and wear depends on the time, so this one always takes the same.
core.register_tool("stage:club", { description = "Club", inventory_image = "club.png",
	tool_capabilities = { full_punch_interval = 1000, damage_groups = { fleshy = 100 } } })
core.register_craftitem("stage:pointer", { description = "Pointer", inventory_image = "pointer.png",
	on_use = function(stack, user, pointed) core.chat_send_all("used on " .. pointed.type) return stack end,
	on_secondary_use = function(stack, user, pointed) core.chat_send_all("second use on " .. pointed.type) end })

core.register_on_punchplayer(function(player, hitter, time, caps, dir, damage)
	core.chat_send_all(("%s hit by %s: %d, %.2f %.2f %.2f"):format(player:get_player_name(), hitter:get_player_name(), damage, dir.x, dir.y, dir.z))
end)
core.register_on_player_hpchange(function(player, change, reason)
	core.chat_send_all(("%s hp %d by %s from %s"):format(player:get_player_name(), change, reason.type, reason.from))
	return change
end, false)
core.register_on_dieplayer(function(player, reason) core.chat_send_all(player:get_player_name() .. " died: " .. reason.type) end)
core.register_on_modchannel_message(function(channel, sender, line) core.chat_send_all(("channel %s, %s: %s"):format(channel, sender, line)) end)
core.register_on_player_receive_fields(function(player, form, fields)
	if form:sub(1, 6) == "stage:" then core.chat_send_all(player:get_player_name() .. " answers " .. form .. " " .. plain(fields)) end
end)

function acts.places()
	singer, dancer = core.get_player_by_name("singer"), core.get_player_by_name("dancer")
	singer:set_pos({ x = 0, y = 16, z = 64 })
	dancer:set_pos({ x = 0, y = 16, z = 67 })
	dancer:set_look_horizontal(math.pi)
	dancer:set_look_vertical(0.25)
	for _, p in ipairs({ singer, dancer }) do
		p:get_inventory():set_list("main", { "stage:sword", "stage:pointer", "default:cobble 9", "stage:club" })
		p:set_armor_groups({ fleshy = 100, icy = 50 })
	end
end

function acts.particles()
	core.add_particle({ pos = { x = 1, y = 17, z = 65 }, velocity = { x = 0, y = 1.5, z = 0 }, acceleration = { x = 0, y = -9.81, z = 0.1 }, expirationtime = 2.5,
		size = 3, collisiondetection = true, collision_removal = true, object_collision = true, vertical = true, texture = "dot.png", glow = 9,
		animation = { type = "vertical_frames", aspect_w = 16, aspect_h = 16, length = 2 }, drag = { x = 1, y = 0, z = 1 },
		jitter = { min = -1, max = 1, bias = 0.5 }, bounce = { min = 0.2, max = 0.8 } })
	core.add_particle({ pos = { x = 2, y = 17, z = 65 }, texture = { name = "dot.png", alpha = 0.5, alpha_tween = { 1, 0, style = "pulse", reps = 3 }, scale = 2, blend = "screen" }, playername = "dancer" })
	core.add_particle({ pos = { x = 3, y = 17, z = 65 }, node = { name = "default:dirt", param2 = 3 }, node_tile = 2 })
	core.add_particle({ pos = { x = 9000, y = 17, z = 65 }, texture = "far.png" })
	core.add_particle({ x = 0, y = 18, z = 64 }, { x = 1, y = 0, z = 0 }, { x = 0, y = 0, z = 1 }, 4, 2, true, "old.png", "singer")
end
function acts.spawners()
	kept.spawner = core.add_particlespawner({ amount = 20, time = 0, minpos = { x = -1, y = 16, z = 63 }, maxpos = { x = 1, y = 18, z = 65 }, minvel = { x = 0, y = 0, z = 0 },
		maxvel = { x = 0, y = 1, z = 0 }, minexptime = 1, maxexptime = 2, minsize = 0.5, maxsize = 1.5, collisiondetection = true, texture = "dot.png" })
	core.add_particlespawner({ amount = 5, time = 3, pos = { min = vector.new(-1, 16, 63), max = vector.new(1, 18, 65), bias = 2 }, vel = { min = 1, max = 2 }, acc = vector.new(0, -1, 0),
		pos_tween = { { min = vector.new(0, 0, 0), max = vector.new(1, 1, 1) }, vector.new(3, 3, 3), style = "rev", reps = 2, start = 0.25 },
		exptime = { min = 1, max = 3 }, size = 4, radius = { min = 0.5, max = 1, bias = 1 }, drag = 0.5, jitter = { min = -0.5, max = 0.5 }, bounce = 0.4,
		attract = { kind = "line", strength = { min = 1, max = 2 }, origin = vector.new(1, 2, 3), direction = vector.new(0, 1, 0), origin_attached = singer, direction_attached = dancer, die_on_contact = false },
		texpool = { "one.png", { name = "two.png", alpha_tween = { 0, 1, style = "fwd" }, blend = "add" }, { name = "three.png", scale_tween = { 1, { x = 2, y = 3 } }, animation = { type = "sheet_2d", frames_w = 4, frames_h = 2, frame_length = 0.5 } } },
		texture = { name = "dot.png", blend = "sub" }, attached = dancer, exclude_player = "singer", glow = 14, vertical = true })
	core.add_particlespawner({ amount = 1, time = 0.5, pos = vector.new(9000, 0, 0), texture = "far.png" })
	core.add_particlespawner({ amount = 3, time = 1, pos = vector.new(1, 16, 64), attract = { kind = "point", strength = 1, origin = vector.new(1, 2, 3) }, texture = "dot.png", playername = "dancer" })
	-- The deprecated form with many arguments cannot be compared: Luanti never sets the kind of its attractor.
end
function acts.no_spawners()
	core.delete_particlespawner(kept.spawner, "dancer")
	core.delete_particlespawner(kept.spawner)
	core.delete_particlespawner(4000)
	core.delete_particlespawner(kept.spawner, "nobody")
end

function acts.sounds()
	kept.loop = core.sound_play({ name = "hum", gain = 0.5, pitch = 1.25, fade = 0.5 }, { pos = vector.new(0, 16, 64), loop = true, gain = 0.5, max_hear_distance = 20, start_time = 1.5 })
	kept.short = core.sound_play("knock", { object = dancer, max_hear_distance = 50, exclude_player = "dancer" })
	core.sound_play("whisper", { to_player = "dancer", gain = 2 }, true)
	core.sound_play("far", { pos = vector.new(500, 16, 64) })
	core.sound_play("everywhere", {}, true)
end
function acts.quiet()
	core.sound_fade(kept.loop, 0.5, 0.1)
	core.sound_stop(kept.short)
	core.sound_fade(kept.loop, -1, 0)
	core.sound_stop(kept.loop)
	core.sound_stop(1234)
end

function acts.sky()
	singer:set_sky({ base_color = "#102030", type = "skybox", textures = { "1.png", "2.png", "3.png", "4.png", "5.png", "6.png" }, clouds = false, body_orbit_tilt = 20, fog = { fog_distance = 100, fog_start = 0.3, fog_color = "#123456" } })
	dancer:set_sky({ type = "regular", sky_color = { day_sky = "#ff0000", dawn_horizon = "#00ff00", fog_sun_tint = "#0000ff", fog_tint_type = "custom" } })
	singer:set_sun({ visible = true, texture = "sun.png", tonemap = "tone.png", sunrise = "rise.png", sunrise_visible = false, scale = 2 })
	singer:set_moon({ visible = false, texture = "moon.png", tonemap = "", scale = 0.5 })
	singer:set_stars({ visible = true, count = 77, star_color = "#ffffff80", scale = 1.5, day_opacity = 0.2 })
	singer:set_clouds({ density = 0.6, color = "#aabbccdd", ambient = "#010203", shadow = "#998877", height = 50, thickness = 8, speed = { x = 1, z = -3 } })
	singer:override_day_night_ratio(0.4)
	singer:set_lighting({ saturation = 1.5, shadows = { intensity = 0.4, tint = "#112233" }, volumetric_light = { strength = 0.3 }, bloom = { intensity = 0.1 }, exposure = { luminance_min = -3 } })
end
function acts.old_sky()
	singer:override_day_night_ratio(nil)
	singer:set_sky()
	singer:set_sun()
	singer:set_moon()
	singer:set_stars()
	singer:set_clouds()
	singer:set_lighting()
	dancer:set_sky({ r = 1, g = 2, b = 3 }, "plain", {}, true)
end

function acts.camera()
	singer:set_fov(1.5, true, 0.5)
	singer:set_fov(0)
	singer:set_eye_offset({ x = 1, y = 2, z = 3 }, { x = 4, y = 5, z = -6 }, { x = 0, y = 1, z = -20 })
	singer:set_camera({ mode = "third" })
	singer:set_minimap_modes({ { type = "off" }, { type = "surface", size = 300 }, { type = "texture", texture = "map.png", label = "Map", size = 10, scale = 2 } }, 1)
	singer:hud_set_flags({ minimap = true, crosshair = false, basic_debug = false })
	singer:hud_set_hotbar_itemcount(5)
	singer:hud_set_hotbar_image("bar.png")
	singer:hud_set_hotbar_selected_image("chosen.png")
end
function acts.hud()
	kept.text = singer:hud_add({ type = "text", position = { x = 0.5, y = 0.5 }, name = "words", scale = { x = 100, y = 100 }, text = "Hello", number = 0xff00ff, item = 2, direction = 1,
		alignment = { x = -1, y = 1 }, offset = { x = 3, y = 4 }, size = { x = 2, y = 0 }, z_index = -5, style = 5 })
	kept.point = singer:hud_add({ type = "waypoint", name = "There", text = "m", precision = 10, number = 0x00ff00, world_pos = { x = 1, y = 2, z = 3 } })
	kept.compass = singer:hud_add({ type = "compass", text = "c.png", size = { x = 10, y = 20 }, direction = 2, scale = { x = 1, y = 1 } })
	singer:hud_change(kept.text, "text", "Goodbye")
	singer:hud_change(kept.text, "position", { x = 0.25, y = 0.75 })
	singer:hud_change(kept.text, "number", 7)
	singer:hud_change(kept.point, "world_pos", { x = 4, y = 5, z = 6 })
	singer:hud_change(kept.text, "z_index", 12)
	singer:hud_remove(kept.compass)
	singer:hud_remove(99)
end

function acts.moves()
	dancer:add_velocity({ x = 1, y = 2.5, z = -3 })
	dancer:add_pos({ x = 0, y = 0.5, z = 0 })
	dancer:set_physics_override({ speed = 1.5, jump = 0.5, gravity = 0.25, sneak = false, sneak_glitch = true, new_move = false, speed_climb = 2, liquid_sink = 0.5, acceleration_air = 3 })
	dancer:set_animation({ x = 1, y = 40 }, 25, 0.5, false)
	dancer:set_animation_frame_speed(12)
	dancer:set_local_animation({ x = 0, y = 79 }, { x = 168, y = 187 }, { x = 189, y = 198 }, { x = 200, y = 219 }, 42)
	dancer:set_bone_override("Head", { position = { vec = { x = 0, y = 6, z = 0 }, interpolation = 0.2, absolute = true }, rotation = { vec = { x = 0.1, y = 0.2, z = 0.3 } }, scale = { vec = { x = 2, y = 2, z = 2 } } })
	dancer:set_bone_position("Arm", { x = 1, y = 2, z = 3 }, { x = 10, y = 20, z = 30 })
	dancer:set_nametag_attributes({ text = "The dancer", color = "#00ff0080", bgcolor = "#000000" })
	dancer:set_properties({ eye_height = 1.2, textures = { "dancer.png" }, zoom_fov = 15, stepheight = 1.1, hp_max = 25, breath_max = 15 })
	dancer:set_texture_mod("^[brighten")
	dancer:set_breath(15)
end

function acts.things()
	kept.thing = core.add_entity({ x = 2, y = 16, z = 65 }, "stage:thing")
	kept.still = core.add_entity({ x = 2, y = 16, z = 66 }, "stage:still")
end
function acts.dress()
	local t, s = kept.thing, kept.still
	t:set_armor_groups({ fleshy = 80, immortal = 0, icy = 100 })
	t:set_texture_mod("^[colorize:#ff0000:100")
	t:set_animation({ x = 5, y = 10 }, 30, 1, true)
	t:set_animation_frame_speed(5)
	t:set_bone_override("Lid", { rotation = { vec = { x = 1, y = 0, z = 0 }, absolute = false, interpolation = 1 } })
	s:set_sprite({ x = 1, y = 2 }, 3, 0.25, true)
	s:set_properties({ infotext = "still", visual_size = { x = 2, y = 2, z = 2 }, colors = { "#ff0000", "#00ff00" }, use_texture_alpha = true, shaded = false, show_on_minimap = true })
	s:set_observers({ singer = true })
end
function acts.attach()
	kept.still:set_observers(nil)
	kept.still:set_attach(kept.thing, "Top", { x = 0, y = 5, z = 0 }, { x = 0, y = 90, z = 0 }, true)
	kept.thing:set_attach(dancer, "", { x = 0, y = 10, z = 0 }, { x = 0, y = 0, z = 45 })
	core.chat_send_all("children: " .. #dancer:get_children() .. " " .. #kept.thing:get_children())
end
function acts.ride()
	kept.thing:set_detach()
	kept.thing:set_pos({ x = 2, y = 16, z = 65 })
	singer:set_attach(kept.thing, "", { x = 0, y = 3, z = 0 }, { x = 0, y = 0, z = 0 })
end
function acts.alight()
	singer:set_detach()
	kept.still:set_detach()
	singer:set_pos({ x = 0, y = 16, z = 64 })
	kept.still:remove()
end
function acts.hurt()
	kept.thing:punch(dancer, 1.0, { full_punch_interval = 1, damage_groups = { icy = 5 } })
	kept.thing:right_click(singer)
	kept.thing:set_hp(6)
end
function acts.hide()
	singer:set_observers({ singer = true })
end
function acts.show()
	singer:set_observers(nil)
end
function acts.heal()
	singer:set_hp(20)
	dancer:set_hp(3, { type = "set_hp", from_mod = "stage" })
	dancer:set_hp(25)
end

function acts.media()
	core.dynamic_add_media({ filename = "stage_all.png", filedata = "not really a picture" }, function(name) kept[#kept + 1] = name .. " has the picture" end)
	core.dynamic_add_media({ filename = "stage_one.ogg", filedata = "not really a sound", to_player = "dancer", ephemeral = true }, function(name) kept[#kept + 1] = name .. " has the sound" end)
end
-- Which client answers first is chance.
function acts.who_has_media()
	table.sort(kept)
	core.chat_send_all(table.concat(kept, ", "))
end
function acts.channel()
	kept.channel = core.mod_channel_join("stage")
	core.chat_send_all("writable " .. tostring(kept.channel:is_writeable()))
end
function acts.speak() kept.channel:send_all("to everybody") end
function acts.no_channel() kept.channel:leave() end

-- Two messages: the item in the hand at once, and the other one with the step.
function acts.hand()
	singer:set_wielded_item("default:stick 3", true)
	singer:get_inventory():set_stack("main", 9, "default:stick 4")
	dancer:set_wielded_item("default:stick 5")
end
function acts.forms()
	core.show_formspec("singer", "stage:form", "size[4,4]field[1,1;2,1;name;Name;x]button_exit[1,2;2,1;ok;OK]")
	core.show_formspec("dancer", "stage:form", "size[1,1]")
	core.close_formspec("dancer", "stage:form")
	singer:set_formspec_prepend("background[0,0;1,1;back.png]")
	singer:set_inventory_formspec("size[8,8]list[current_player;main;0,0;8,4;]")
	kept.bag = core.create_detached_inventory("stage_bag", { on_put = function(inv, list, i, stack, player) core.chat_send_all(player:get_player_name() .. " puts " .. stack:to_string()) end }, "dancer")
	kept.bag:set_size("main", 4)
	kept.bag:add_item("main", "default:stick 7")
end
function acts.no_bag()
	core.remove_detached_inventory("stage_bag")
end
function acts.time()
	core.set_timeofday(0.75)
	core.chat_send_player("dancer", core.colorize("#ff0000", "only for the dancer"))
	core.set_player_privs("dancer", { interact = true, shout = true, fly = true })
end
-- What a player keeps, changed in every way there is.
function acts.keep()
	local meta, inv = singer:get_meta(), singer:get_inventory()
	meta:set_string("stage:one", "1")
	meta:set_string("stage:two", "second\nline")
	meta:set_string("stage:three", "")
	inv:set_size("stage", 3)
	inv:set_stack("stage", 2, "default:dirt 5")
end
function acts.keep_slots()
	local meta, inv = singer:get_meta(), singer:get_inventory()
	meta:set_string("stage:one", "")
	meta:set_string("stage:two", "'other'; text")
	meta:set_int("stage:three", 3)
	inv:set_stack("stage", 2, "")
	inv:set_stack("stage", 3, "stage:sword 1 500")
	inv:set_stack("main", 32, "default:cobble 99")
end
function acts.keep_shape()
	local inv = singer:get_inventory()
	inv:set_size("stage", 5)
	inv:set_width("stage", 2)
	inv:set_stack("stage", 5, "default:dirt")
end
function acts.keep_less()
	local inv = singer:get_inventory()
	inv:set_size("stage", 0)
	inv:set_size("other", 2)
	inv:set_stack("main", 32, "default:cobble 98")
	inv:set_stack("other", 1, "default:dirt 3")
	singer:get_meta():from_table({ fields = { only = "this", also = "that" } })
end
-- Small changes come last, because a change of the shape has everything written anew.
function acts.keep_last()
	local meta, inv = singer:get_meta(), singer:get_inventory()
	meta:set_string("only", "")
	meta:set_string("also", "changed")
	meta:set_string("new", "added")
	inv:set_stack("other", 1, "")
	inv:set_stack("other", 2, "default:stone 7")
end
function acts.label() core.get_meta({ x = 5, y = 15, z = 70 }):set_string("infotext", "written later") end
function acts.kick() core.kick_player("dancer", "The show is over") end

core.register_chatcommand("stage", { func = function(name, act)
	if not acts[act] then return false, "no such act: " .. act end
	acts[act]()
	return true, act .. " is over"
end })
