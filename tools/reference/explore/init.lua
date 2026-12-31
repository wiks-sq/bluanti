-- Generates a square of chunks around the start and tells how long that took.
local side = tonumber(core.settings:get("explore_side")) or 10
core.after(0, function()
	local size = 80
	local from = vector.new(-32 - size * math.floor(side / 2), -32, -32 - size * math.floor(side / 2))
	local to = vector.add(from, vector.new(side * size - 1, size - 1, side * size - 1))
	local start, made = core.get_us_time(), 0
	-- The longest that the server stood still.
	local last, longest = start, 0
	core.register_globalstep(function()
		local now = core.get_us_time()
		longest, last = math.max(longest, now - last), now
	end)
	core.emerge_area(from, to, function(_, action, left)
		if action == core.EMERGE_GENERATED then made = made + 1 end
		if left > 0 then return end
		local ms = (core.get_us_time() - start) / 1000
		-- Exactly one block of each chunk is said to have been generated.
		assert(made == side * side, made .. " answers for " .. side * side .. " chunks")
		core.safe_file_write(core.get_worldpath() .. "/explore.txt", ("%d chunks in %d ms, %.2f ms per chunk, longest step %d ms\n"):format(side * side, ms, ms / side / side, longest / 1000))
		core.request_shutdown()
	end)
end)
