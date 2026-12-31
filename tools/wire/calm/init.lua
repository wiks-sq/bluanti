core.register_on_mods_loaded(function()
	for i in pairs(core.registered_abms) do core.registered_abms[i] = nil end
end)
