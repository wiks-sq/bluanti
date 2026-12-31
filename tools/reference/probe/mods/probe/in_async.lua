dofile(core.get_modpath("probe") .. "/fancy.lua")
local out = assert(loadfile(core.get_modpath("probe") .. "/in_state.lua"))()
local runs = 0
function probe_async(what)
	if what == "report" then return table.concat(out, "\n") end
	runs = runs + 1
	return core.get_current_modname(), core.get_last_run_mod()
end
