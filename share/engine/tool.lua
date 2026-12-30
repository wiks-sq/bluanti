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
			caps.groupcaps[text(group, 1)] = own
		end
	end
	for group, damage in pairs(type(t.damage_groups) == "table" and t.damage_groups or {}) do
		caps.damage_groups[text(group, 1)] = whole(number(damage, 1)) % 65536
	end
	return caps
end
E.read_caps = read_caps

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
