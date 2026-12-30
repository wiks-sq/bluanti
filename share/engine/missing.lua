-- Functions of Luanti that bluanti does not have yet. Calling one is an error that names it.
local E, core = ...
local all = "add_entity add_item add_node add_node_level add_particle add_particlespawner ban_player bulk_set_node "
	.. "bulk_swap_node chat_send_all chat_send_player check_password_entry clear_craft clear_objects clear_registered_biomes "
	.. "clear_registered_decorations clear_registered_ores clear_registered_schematics colorspec_to_bytes "
	.. "colorspec_to_colorstring colorspec_to_table compare_block_status compress cpdir create_detached_inventory_raw "
	.. "create_schematic decode_base64 decompress delete_area delete_particlespawner dig_node disconnect_player "
	.. "dynamic_add_media emerge_area encode_base64 encode_png find_node_near find_nodes_in_area "
	.. "find_nodes_in_area_under_air find_nodes_with_meta find_path fix_light forceload_block forceload_free_block "
	.. "generate_decorations generate_ores get_active_blocks get_all_craft_recipes get_ban_description get_ban_list "
	.. "get_biome_data get_biome_id get_biome_name get_builtin_path get_connected_players get_content_id get_craft_recipe "
	.. "get_craft_result get_current_modname get_day_count get_decoration_id get_dig_params get_dir_list get_game_info "
	.. "get_gametime get_gen_notify get_heat get_hit_params get_humidity get_inventory get_last_run_mod get_loadable_blocks "
	.. "get_loaded_blocks get_mapgen_chunksize get_mapgen_edges get_mapgen_object get_mapgen_params get_mapgen_setting "
	.. "get_mapgen_setting_noiseparams get_meta get_mod_data_path get_mod_storage get_modnames get_modpath "
	.. "get_name_from_content_id get_natural_light get_node_boxes get_node_level get_node_light get_node_max_level "
	.. "get_node_or_nil get_node_raw get_node_timer get_noiseparams get_objects_in_area get_objects_inside_radius "
	.. "get_password_hash get_player_by_name get_player_information get_player_ip get_player_privs "
	.. "get_player_window_information get_seed get_server_max_lag get_server_status get_server_uptime get_spawn_level "
	.. "get_timeofday get_tool_wear_after_use get_translated_string get_us_time get_user_path get_value_noise "
	.. "get_value_noise_map get_version get_voxel_manip get_worldpath ipc_cas ipc_get ipc_poll ipc_set is_singleplayer "
	.. "is_valid_player_name is_yes line_of_sight load_area log mkdir mod_channel_join mvdir notify_authentication_modified "
	.. "parse_json path_exists place_node place_schematic place_schematic_on_vmanip print punch_node raycast read_schematic "
	.. "register_alias_raw register_async_dofile register_biome register_craft register_decoration register_item_raw "
	.. "register_mapgen_script register_ore register_schematic remove_detached_inventory_raw remove_node remove_player "
	.. "request_http_api request_insecure_environment request_shutdown rmdir rollback_get_node_actions "
	.. "rollback_revert_actions_by safe_file_write save_gen_notify serialize_roundtrip serialize_schematic set_gen_notify "
	.. "set_last_run_mod set_mapgen_params set_mapgen_setting set_mapgen_setting_noiseparams set_node set_node_level "
	.. "set_noiseparams set_timeofday sha1 sha256 show_formspec sound_fade sound_play sound_stop spawn_tree "
	.. "spawn_tree_on_vmanip strip_escapes swap_node time_to_day_night_ratio transforming_liquid_add unban_player_or_ip "
	.. "unregister_item_raw urlencode write_json"

for name in all:gmatch("%S+") do
	if core[name] == nil then
		core[name] = function() error("core." .. name .. " is not supported by bluanti yet", 2) end
	end
end

local G = {}
E.classes = G
for name in ("AreaStore PcgRandom PseudoRandom Raycast SecureRandom ValueNoise ValueNoiseMap VoxelManip"):gmatch("%S+") do
	G[name] = E["globals_" .. name] or function() error(name .. " is not supported by bluanti yet", 2) end
end
G.ItemStack, G.Settings = E.globals_item_stack, E.globals_settings
