-- Without the setting `tally_make` this only listens. It writes the length of every step in microseconds to steps.txt.
local steps, last = {}, nil
core.register_globalstep(function()
	local now = core.get_us_time()
	if last then steps[#steps + 1] = now - last end
	last = now
end)
core.register_on_shutdown(function()
	core.safe_file_write(core.get_worldpath() .. "/steps.txt", table.concat(steps, "\n") .. "\n")
end)
-- The crowd marks the time that counts by chatting.
core.register_on_chat_message(function(_, text)
	if text == "tally" then
		steps, last = {}, nil
		return true
	elseif text == "tallied" then
		core.safe_file_write(core.get_worldpath() .. "/window.txt", table.concat(steps, "\n") .. "\n")
		return true
	end
end)

if core.settings:get_bool("tally_make") then
	core.after(0, function()
		core.emerge_area(vector.new(-432, -112, -432), vector.new(447, 127, 447), function(_, _, left)
			if left == 0 then core.request_shutdown() end
		end)
	end)
end
