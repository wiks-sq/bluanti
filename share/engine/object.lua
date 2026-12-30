-- Players and entities as mods hold them. An object that is gone keeps its reference, and all methods return nothing.
local E, core = ...

local all = "remove is_valid get_guid get_pos getpos set_pos setpos add_pos move_to moveto punch right_click set_hp "
	.. "get_hp get_inventory get_wield_list get_wield_index get_wielded_item set_wielded_item set_armor_groups "
	.. "get_armor_groups set_animation get_animation set_animation_frame_speed play_animation update_animation "
	.. "stop_animation get_animations set_bone_position get_bone_position set_bone_override get_bone_override "
	.. "get_bone_overrides set_attach get_attach get_children set_detach set_properties get_properties "
	.. "set_nametag_attributes get_nametag_attributes set_observers get_observers get_effective_observers "
	.. "set_velocity setvelocity add_velocity add_player_velocity get_velocity getvelocity get_player_velocity "
	.. "set_acceleration setacceleration get_acceleration getacceleration set_yaw setyaw get_yaw getyaw set_rotation "
	.. "get_rotation set_texture_mod settexturemod get_texture_mod set_sprite setsprite get_entity_name "
	.. "get_luaentity is_player get_player_name get_look_dir get_look_pitch get_look_yaw get_look_vertical "
	.. "get_look_horizontal set_look_horizontal set_look_vertical set_look_yaw set_look_pitch get_fov set_fov "
	.. "get_breath set_breath get_attribute set_attribute get_meta set_inventory_formspec get_inventory_formspec "
	.. "set_formspec_prepend get_formspec_prepend get_player_control get_player_control_bits set_physics_override "
	.. "get_physics_override hud_add hud_remove hud_change hud_get hud_get_all hud_set_flags hud_get_flags "
	.. "hud_set_hotbar_itemcount hud_get_hotbar_itemcount hud_set_hotbar_image hud_get_hotbar_image "
	.. "hud_set_hotbar_selected_image hud_get_hotbar_selected_image set_sky get_sky get_sky_color set_sun get_sun "
	.. "set_moon get_moon set_stars get_stars set_clouds get_clouds override_day_night_ratio get_day_night_ratio "
	.. "set_local_animation get_local_animation set_eye_offset get_eye_offset send_mapblock set_minimap_modes "
	.. "set_lighting get_lighting respawn set_flags get_flags set_camera get_camera"

local methods = {}
E.object_methods = methods
local meta = E.class("ObjectRef", methods)

-- Whether the object behind a reference still exists.
local function exists(o) return o._id ~= 0 and E.objects[o._id] ~= nil end
E.objects = {}

for name in all:gmatch("%S+") do
	methods[name] = function(o)
		if not E.is(o, methods) then error("bad argument #1 to '" .. name .. "' (ObjectRef expected)", 2) end
		if exists(o) then error("ObjectRef:" .. name .. " is not supported by bluanti yet", 2) end
	end
end
function methods.is_valid(o) return exists(o) end

local addresses = 0
function meta.__tostring(o)
	return ("ObjectRef (invalid): 0x%x"):format(o._address)
end

-- A reference to nobody, which callbacks get where no player is involved.
function E.no_object()
	addresses = addresses + 1
	return setmetatable({ _id = 0, _address = addresses }, meta)
end
