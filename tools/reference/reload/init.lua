-- Loads a square of chunks that was generated before, changes a node in every block and waits until that is saved.
-- Tells how long each took, and how long the server stood still at most.
local side = tonumber(core.settings:get("explore_side")) or 10
core.after(0, function()
	local size = 80
	local from = vector.new(-32 - size * math.floor(side / 2), -32, -32 - size * math.floor(side / 2))
	local to = vector.add(from, vector.new(side * size - 1, size - 1, side * size - 1))
	local start, blocks, loaded = core.get_us_time(), side * side * 125, 0
	local last, longest = start, 0
	core.register_globalstep(function()
		local now = core.get_us_time()
		longest, last = math.max(longest, now - last), now
	end)
	core.emerge_area(from, to, function(_, action, left)
		if action == core.EMERGE_FROM_DISK then loaded = loaded + 1 end
		if left > 0 then return end
		local loading, standstill = (core.get_us_time() - start) / 1000, longest / 1000
		-- Blocks that nobody needs could have left again, but not that soon.
		assert(loaded == blocks, loaded .. " of " .. blocks .. " blocks came from disk")
		core.after(0, function()
			for x = from.x, to.x, 16 do for y = from.y, to.y, 16 do for z = from.z, to.z, 16 do
				local p = vector.new(x + 5, y + 6, z + 7)
				local name = core.get_node(p).name
				assert(name ~= "ignore")
				core.swap_node(p, { name = name == "default:cobble" and "default:stone" or "default:cobble" })
			end end end
			last, longest = core.get_us_time(), 0
			-- There is a save every second.
			core.after(4, function()
				core.safe_file_write(core.get_worldpath() .. "/reload.txt", ("%d blocks loaded in %d ms, %.1f us each, longest step %d ms; longest step while saving %d ms")
					:format(blocks, loading, loading * 1000 / blocks, standstill, longest / 1000))
				core.request_shutdown()
			end)
		end)
	end)
end)
