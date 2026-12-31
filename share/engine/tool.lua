-- What tools can do: how fast they dig, how much they hurt, how their wear is shown.
local E, core = ...
local floor, text, number = math.floor, E.text, E.number
local fields, set_fields, methods = E.stack_fields, E.set_stack_fields, E.stack_methods
local f32_box = E.ffi.new("float[1]")

-- The engine keeps many numbers as floats, and mods see the rounding.
local function f32(v)
	f32_box[0] = v
	return tonumber(f32_box[0])
end
E.f32 = f32
local function whole(v) return v < 0 and math.ceil(v) or floor(v) end
local function int_field(t, name, default)
	return type(t[name]) == "number" and whole(t[name]) or default
end

-- Reads capabilities from a mod's table into a complete one.
local function read_caps(t)
	local caps = { full_punch_interval = f32(type(t.full_punch_interval) == "number" and t.full_punch_interval or 1.4),
		max_drop_level = int_field(t, "max_drop_level", 1), punch_attack_uses = int_field(t, "punch_attack_uses", 0),
		groupcaps = {}, damage_groups = {} }
	for group, cap in pairs(type(t.groupcaps) == "table" and t.groupcaps or {}) do
		if type(cap) == "table" then
			local own = { maxlevel = int_field(cap, "maxlevel", 1), uses = int_field(cap, "uses", 20), times = {} }
			if type(cap.maxwear) == "number" then
				own.uses = cap.maxwear ~= 0 and whole(1 / f32(cap.maxwear)) or 0
				E.log(2, 'Field "maxwear" is deprecated; replace with uses=1/maxwear')
			end
			for rating, time in pairs(type(cap.times) == "table" and cap.times or {}) do
				own.times[whole(number(rating, 1))] = f32(number(time, 1))
			end
			caps.groupcaps[E.text_key(group)] = own
		end
	end
	for group, damage in pairs(type(t.damage_groups) == "table" and t.damage_groups or {}) do
		caps.damage_groups[E.text_key(group)] = whole(number(damage, 1)) % 65536
	end
	return caps
end
E.read_caps = read_caps

-- How many hit points a punch takes and how much it wears the tool down.
function E.hit_params(armor, caps, time, wear)
	local part = f32(time / caps.full_punch_interval)
	part = part < 0 and 0 or part > 1 and 1 or part
	local damage, used = 0, 0
	for group, strength in pairs(caps.damage_groups) do
		if strength >= 32768 then strength = strength - 65536 end
		damage = whole(damage + f32(f32(strength * part) * E.wrap(armor[group] or 0, 16, true)) / 100) + 0
	end
	if caps.punch_attack_uses > 0 then used = floor(f32(E.wear_per_use(caps.punch_attack_uses, wear) * part)) end
	return damage < -65535 and -65535 or damage > 65535 and 65535 or damage, used
end
function E.read_groups(t)
	local groups = {}
	if t == nil then return groups end
	if type(t) ~= "table" then error("bad argument #1 (table expected, got " .. type(t) .. ")", 3) end
	for name, rating in pairs(t) do
		rating = E.wrap(number(rating, 1, 3), 32, true)
		name = E.text_key(name)
		if rating ~= 0 then groups[name] = rating end
	end
	return groups
end
function core.get_hit_params(groups, caps, time, wear)
	groups = E.read_groups(groups)
	if type(caps) ~= "table" then error("bad argument #2 to 'get_hit_params' (table expected, got " .. (caps == nil and "no value" or type(caps)) .. ")", 2) end
	caps = read_caps(caps)
	local hp, used = E.hit_params(groups, caps, time == nil and 1000000 or f32(number(time, 3)), wear == nil and 0 or E.wrap(number(wear, 4), 16))
	return { hp = hp, wear = used }
end

-- How long a tool needs for a node with these groups, and how much that wears it down.
function core.get_dig_params(groups, caps, wear)
	groups = E.read_groups(groups)
	if type(caps) ~= "table" then error("bad argument #2 to 'get_dig_params' (table expected, got " .. (caps == nil and "no value" or type(caps)) .. ")", 2) end
	caps, wear = read_caps(caps), wear == nil and 0 or E.wrap(number(wear, 3), 16)
	if not caps.groupcaps.dig_immediate then
		if groups.dig_immediate == 2 then return { diggable = true, time = 0.5, wear = 0 } end
		if groups.dig_immediate == 3 then return { diggable = true, time = 0, wear = 0 } end
	end
	local best = { diggable = false, time = 0, wear = 0 }
	for group, cap in pairs(caps.groupcaps) do
		local over, time = cap.maxlevel - (groups.level or 0), cap.times[groups[group] or 0]
		if over >= 0 and time then
			if over > 1 then time = f32(time / over) end
			if not best.diggable or time < best.time then
				best = { diggable = true, time = time, wear = floor(E.wear_per_use(floor(math.min(cap.uses * 3 ^ over, 65535)), wear)) }
			end
		end
	end
	return best
end

function core.get_tool_wear_after_use(uses, wear)
	uses, wear = E.wrap(number(uses, 1), 32), wear == nil and 0 or E.wrap(number(wear, 2), 16)
	return E.wear_per_use(uses, wear)
end

-- Capabilities kept in a stack's metadata are JSON, where `times` is a list from level 0 up.
local function caps_from_json(s)
	local t = core.parse_json(s)
	local caps = read_caps({})
	if type(t) ~= "table" then return caps end
	local function int(v) return type(v) == "number" and v == floor(v) and v or nil end
	caps.full_punch_interval = type(t.full_punch_interval) == "number" and f32(t.full_punch_interval) or caps.full_punch_interval
	caps.max_drop_level = int(t.max_drop_level) or caps.max_drop_level
	caps.punch_attack_uses = int(t.punch_attack_uses) or caps.punch_attack_uses
	for group, cap in pairs(type(t.groupcaps) == "table" and t.groupcaps or {}) do
		cap = type(cap) == "table" and cap or {}
		local own = { maxlevel = int(cap.maxlevel) or 1, uses = int(cap.uses) or 20, times = {} }
		for i, time in pairs(type(cap.times) == "table" and cap.times or {}) do
			if type(i) == "number" and type(time) == "number" then own.times[i - 1] = f32(time) end
		end
		caps.groupcaps[tostring(group)] = own
	end
	for group, damage in pairs(type(t.damage_groups) == "table" and t.damage_groups or {}) do
		if int(damage) then caps.damage_groups[tostring(group)] = damage end
	end
	return caps
end
local function caps_to_json(caps)
	local groups = {}
	for group, cap in pairs(caps.groupcaps) do
		local highest = -1
		for rating in pairs(cap.times) do if rating > highest then highest = rating end end
		local times = {}
		for rating = 0, highest do times[rating + 1] = cap.times[rating] or E.null end
		groups[group] = { maxlevel = cap.maxlevel, uses = cap.uses, times = highest >= 0 and times or E.null }
	end
	return E.write_json({ full_punch_interval = caps.full_punch_interval, max_drop_level = caps.max_drop_level,
		punch_attack_uses = caps.punch_attack_uses, groupcaps = next(groups) and groups or E.null,
		damage_groups = next(caps.damage_groups) and caps.damage_groups or E.null })
end

-- What a stack can do: its metadata decides, then its definition, then the bare hand.
function E.tool_capabilities(s, hand)
	local f = fields(s)
	if f and f.tool_capabilities then return caps_from_json(f.tool_capabilities) end
	local def = E.stack_def(s)
	if def and def.caps then return def.caps end
	if hand then return E.tool_capabilities(hand) end
	local bare = E.item_defs[0]
	return bare and bare.caps or read_caps({})
end
function methods.get_tool_capabilities(s)
	E.check_stack(s)
	return E.copy_table(E.tool_capabilities(s))
end

-- Wear bars: { blend = "constant" or "linear", color_stops = { [0..1] = colour } }
function E.read_wear_bar(v)
	if type(v) == "string" or type(v) == "number" then v = { color_stops = { [0] = v } } end
	if type(v) ~= "table" then error("Expected wear bar color table or colorstring", 3) end
	if type(v.color_stops) ~= "table" then error("color_stops must be a table", 3) end
	local out = { blend = v.blend == nil and "constant" or v.blend, color_stops = {} }
	if out.blend ~= "constant" and out.blend ~= "linear" then error("Invalid wear bar color blend mode", 3) end
	for point, colour in pairs(v.color_stops) do
		point = f32(number(point, 1))
		if point < 0 or point > 1 then error("Wear bar color stop key out of range", 3) end
		local r, g, b, a = E.color(colour)
		out.color_stops[point] = { r = r or 0, g = g or 0, b = b or 0, a = a or 0 }
	end
	return out
end
local function wear_bar_from_json(s)
	local t = core.parse_json(s)
	if type(t) ~= "table" or type(t.color_stops) ~= "table" or (t.blend ~= "constant" and t.blend ~= "linear") then return nil end
	local out = { blend = t.blend, color_stops = {} }
	for point, colour in pairs(t.color_stops) do
		point = tonumber(point)
		if not point or point < 0 or point > 1 then return nil end
		local r, g, b, a = E.color(tostring(colour))
		out.color_stops[f32(point)] = { r = r or 0, g = g or 0, b = b or 0, a = a or 0 }
	end
	return next(out.color_stops) and out or nil
end
function E.wear_bar(s)
	local f = fields(s)
	local own = f and f.wear_color and wear_bar_from_json(f.wear_color)
	if own then return own end
	local def = E.stack_def(s)
	return def and def.wear_bar
end
function methods.get_wear_bar_params(s)
	E.check_stack(s)
	local bar = E.wear_bar(s)
	return bar and E.copy_table(bar) or nil
end

local m = E.stack_meta_methods
function m.set_tool_capabilities(o, caps)
	if caps ~= nil and type(caps) ~= "table" then error("bad argument #1 to 'set_tool_capabilities' (table or nil expected)", 2) end
	o:set_string("tool_capabilities", caps and caps_to_json(read_caps(caps)) or "")
end
function m.set_wear_bar_params(o, params)
	if params == nil then return o:set_string("wear_color", "") end
	local bar, stops = E.read_wear_bar(params), {}
	for point, c in pairs(bar.color_stops) do stops[("%.9g"):format(point)] = core.colorspec_to_colorstring(c):lower() end
	o:set_string("wear_color", E.write_json({ blend = bar.blend, color_stops = stops }))
end
