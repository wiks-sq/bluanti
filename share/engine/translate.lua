-- Translations of mods: .tr, .po and .mo files, and putting them into texts that carry translation marks.
-- Everything works on UTF-8 as it is, because all marks are single bytes.
local E, core = ...
local ffi, text = E.ffi, E.text
local type, ipairs, error, tonumber, tostring, concat = type, ipairs, error, tonumber, tostring, table.concat
local byte, sub, find, match, char = string.byte, string.sub, string.find, string.match, string.char

local function trim(s) return match(s, "^%s*(.-)%s*$") end
local function starts(s, with) return sub(s, 1, #with) == with end
local function complain(what) E.log(1, "Translations: " .. what) end

-- Which plural to use ------------------------------------------------------------------------------------------------

-- The rules are small C expressions over `n`, as gettext has them. Numbers are unsigned with 64 bits.
local u64 = ffi.typeof("uint64_t")
local ONE, ZERO = u64(1), u64(0)
local function truth(v) return v and ONE or ZERO end
local OPERATORS = {
	["*"] = function(a, b) return a * b end,
	["/"] = function(a, b) return b == ZERO and ZERO or a / b end,
	["%"] = function(a, b) return b == ZERO and ZERO or a % b end,
	["+"] = function(a, b) return a + b end,
	["-"] = function(a, b) return a - b end,
	["<="] = function(a, b) return truth(a <= b) end,
	[">="] = function(a, b) return truth(a >= b) end,
	["<"] = function(a, b) return truth(a < b) end,
	[">"] = function(a, b) return truth(a > b) end,
	["=="] = function(a, b) return truth(a == b) end,
	["!="] = function(a, b) return truth(a ~= b) end,
	["&&"] = function(a, b) return truth(a ~= ZERO and b ~= ZERO) end,
	["||"] = function(a, b) return truth(a ~= ZERO or b ~= ZERO) end,
}
-- What binds tightest comes first.
local LEVELS = { { "*", "/", "%" }, { "+", "-" }, { "<=", ">=", "<", ">" }, { "==", "!=" }, { "&&" }, { "||" } }

-- Each reader returns a function of n, or nil, and what is left of the text.
local read_choice
local function read_number(s)
	if s == "" then return nil, s end
	if sub(s, 1, 1) == "n" then return function(n) return n end, trim(sub(s, 2)) end
	local sign, digits = match(s, "^%s*([+-]?)(%d+)")
	if not digits then return function() return ZERO end, trim(s) end
	local v = ZERO
	for d in digits:gmatch("%d") do
		-- Numbers that are too large become the largest one.
		if v > (u64(-1) - u64(tonumber(d))) / 10 then
			v = u64(-1)
			break
		end
		v = v * 10 + tonumber(d)
	end
	if sign == "-" and v ~= u64(-1) then v = ZERO - v end
	return function() return v end, trim(sub(s, #match(s, "^%s*[+-]?%d+") + 1))
end
local function read_group(s)
	if sub(s, 1, 1) ~= "(" then return read_number(s) end
	local f, rest = read_choice(trim(sub(s, 2)))
	if not f then return nil, rest end
	if sub(rest, 1, 1) ~= ")" then return nil, rest end
	return f, trim(sub(rest, 2))
end
local function read_not(s)
	if sub(s, 1, 1) ~= "!" then return read_group(s) end
	local f, rest = read_not(trim(sub(s, 2)))
	return f and function(n) return truth(f(n) == ZERO) end, rest
end
local function read_level(s, level)
	if level == 0 then return read_not(s) end
	local f, rest = read_level(s, level - 1)
	if not f then return nil, rest end
	rest = trim(rest)
	while rest ~= "" do
		local g, after, apply
		for _, operator in ipairs(LEVELS[level]) do
			if starts(rest, operator) then
				g, after = read_level(trim(sub(rest, #operator + 1)), level - 1)
				apply = OPERATORS[operator]
				-- When that fails without reading anything, the next operator is tried.
				if g or after ~= rest then break end
			end
		end
		if not g then return f, rest end
		local a = f
		f, rest = function(n) return apply(a(n), g(n)) end, trim(after)
	end
	return f, rest
end
function read_choice(s)
	local condition, rest = read_level(s, #LEVELS)
	if sub(rest, 1, 1) ~= "?" then return condition, rest end
	local yes, no
	yes, rest = read_choice(trim(sub(rest, 2)))
	if sub(rest, 1, 1) ~= ":" then return nil, rest end
	no, rest = read_choice(trim(sub(rest, 2)))
	if not (condition and yes and no) then return nil, rest end
	return function(n) if condition(n) ~= ZERO then return yes(n) end return no(n) end, rest
end

-- Reads a line such as "Plural-Forms: nplurals=2; plural=n != 1;".
local function read_plural(line)
	local count = starts(line, "Plural-Forms: nplurals=") and sub(line, -1) == ";" and tonumber(match(line, "^%s*%+?(%d+)", 24)) or 0
	local _, at = find(line, "plural=", 1, true)
	if count > 0 and at then
		local f, rest = read_choice(trim(sub(line, at + 1, -2)))
		if f and rest == "" then return { count = count, choose = f } end
	end
	complain("invalid Plural-Forms line: " .. line)
end

-- Reading files ------------------------------------------------------------------------------------------------------

-- `t` holds { language, single = {}, plural = {} } by "domain|text". English files only fill gaps.
local function add(t, domain, original, translated, fallback)
	local key = domain .. "|" .. original
	if translated ~= "" and not (fallback and t.single[key]) then t.single[key] = translated end
end
local function add_plural(t, domain, plural, original, translated, fallback)
	if not plural then return end
	if #translated ~= plural.count then
		return complain(("incorrect number of plural translations (expected %d, got %d)"):format(plural.count, #translated))
	end
	local key = domain .. "|" .. original
	if not (fallback and t.plural[key]) then t.plural[key] = { plural, translated } end
end
-- Whether a file is written in the language that is wanted, so that the English one must not be used as a translation.
local function is_source(t, language, fallback) return fallback and language ~= "" and language == t.language end

-- All lines, the last one also when it is empty.
local function split(s, by)
	local out, at = {}, 1
	while true do
		local from = find(s, by, at, true)
		out[#out + 1] = sub(s, at, (from or 0) - 1)
		if not from then return out end
		at = from + #by
	end
end

local function read_tr(t, data, fallback)
	local lines, k, domain = split(data, "\n"), 0, ""
	-- Reads up to `stop`, or to the end of the line. An @ at the end of a line joins it with the next one.
	local function word(line, i, stop)
		local out = {}
		while i <= #line and byte(line, i) ~= stop do
			local c = sub(line, i, i)
			if c ~= "@" then
				out[#out + 1] = c
				i = i + 1
			elseif i < #line then
				c = sub(line, i + 1, i + 1)
				out[#out + 1] = c == "=" and "=" or c == "n" and "\n" or "@" .. c
				i = i + 2
			else
				out[#out + 1] = "\n"
				if k >= #lines then break end
				k = k + 1
				line, i = lines[k], 1
			end
		end
		return concat(out), line, i
	end
	while k < #lines do
		k = k + 1
		local line = lines[k]:gsub("\r$", "")
		if starts(line, "# textdomain:") then
			domain = trim(split(line, ":")[2])
		elseif starts(line, "# X-Source-Language:") and is_source(t, trim(split(line, ":")[2]), fallback) then
			return
		end
		if line ~= "" and byte(line) ~= 35 then
			local original, translated, i
			original, line, i = word(line, 1, 61)
			if i > #line then
				complain('malformed line "' .. line .. '" in text domain ' .. domain)
			else
				translated = word(line, i + 1)
				add(t, domain, original, translated, fallback)
			end
		end
	end
end

local function utf8(c)
	if c >= 0xd800 and c <= 0xdfff or c > 0x10ffff then c = 0xfffd end
	if c < 0x80 then return char(c) end
	if c < 0x800 then return char(192 + math.floor(c / 64), 128 + c % 64) end
	if c < 0x10000 then return char(224 + math.floor(c / 4096), 128 + math.floor(c / 64) % 64, 128 + c % 64) end
	return char(240 + math.floor(c / 262144), 128 + math.floor(c / 4096) % 64, 128 + math.floor(c / 64) % 64, 128 + c % 64)
end
local ESCAPES = { a = "\a", b = "\b", e = "\27", f = "\f", n = "\n", r = "\r", t = "\t", v = "\v", ["\\"] = "\\", ["'"] = "'", ['"'] = '"', ["?"] = "?" }
local function unescape(s)
	local out, i = {}, 1
	while i <= #s do
		local from = find(s, "\\", i, true)
		out[#out + 1] = sub(s, i, (from or 0) - 1)
		if not from or from == #s then break end
		local c = sub(s, from + 1, from + 1)
		i = from + 2
		if match(c, "[0-7]") then
			local digits = match(s, "^[0-7][0-7]?[0-7]?", from + 1)
			if tonumber(digits, 8) <= 255 then out[#out + 1] = utf8(tonumber(digits, 8)) end
			i = from + 1 + #digits
		elseif c == "x" then
			local digits = match(s, "^%x*", i)
			local v = tonumber(sub(digits, -8), 16)
			if v and (v < 0xd800 or v >= 0xe000 and v <= 0xffff) then out[#out + 1] = utf8(v) end
			i = i + #digits
		elseif c == "u" or c == "U" then
			local n = c == "u" and 4 or 8
			local digits = sub(s, i, i + n - 1)
			if #digits == n and not find(digits, "%X") then
				out[#out + 1] = utf8(tonumber(digits, 16))
			else
				complain('invalid unicode escape sequence "\\' .. c .. digits .. '"')
			end
			i = i + n
		elseif ESCAPES[c] then
			out[#out + 1] = ESCAPES[c]
		else
			complain('unknown escape sequence "\\' .. c .. '"')
		end
	end
	return concat(out)
end

-- The word before the first quote and the text in quotes, or nil when the line is not valid.
local function read_po_line(line)
	if line == "" then return nil end
	if byte(line) == 35 then return "#", sub(line, 2) end
	local at = find(line, '"', 1, true)
	if not at then return complain("unable to parse po file line: " .. line) end
	local prefix, out = trim(sub(line, 1, at - 1)), {}
	while at <= #line do
		local from = find(line, '"', at, true)
		if trim(sub(line, at, (from or 0) - 1)) ~= "" then return complain("excessive content in po file line: " .. line) end
		if not from then break end
		local to = from + 1
		while to <= #line and byte(line, to) ~= 34 do to = to + (byte(line, to) == 92 and 2 or 1) end
		if to > #line then return complain("string extends beyond po file line: " .. line) end
		out[#out + 1] = unescape(sub(line, from + 1, to - 1))
		at = to + 1
	end
	return prefix, concat(out)
end

-- Reads the header of a .po or .mo file. Returns the plural rule, and whether to ignore the rest of the file.
local function read_header(t, header, fallback)
	local plural
	for _, line in ipairs(split(header, "\n")) do
		if starts(line, "Plural-Forms:") then
			plural = read_plural(line)
		elseif starts(line, "X-Source-Language:") and is_source(t, trim(sub(line, 19)), fallback) then
			return plural, true
		end
	end
	return plural, false
end

local function read_po(t, name, data, fallback)
	local entry, last, plural, skip, skip_last = {}, "", nil, false, false
	local function finish()
		local domain, original = entry.msgctxt or name, entry.msgid
		if not entry.msgid_plural then
			if entry.msgstr then return add(t, domain, original, entry.msgstr, fallback) end
			return complain('entry for msgid "' .. original .. '" does not contain a msgstr field')
		end
		local list = {}
		while entry["msgstr[" .. #list .. "]"] do list[#list + 1] = entry["msgstr[" .. #list .. "]"] end
		add_plural(t, domain, plural, original, list, fallback)
		add_plural(t, domain, plural, entry.msgid_plural, list, fallback)
	end
	for _, line in ipairs(split(data, "\n")) do
		local prefix, s = read_po_line((line:gsub("\r$", "")))
		if prefix == "#" then
			-- Translations marked as fuzzy are guesses, and are left out.
			if starts(s, ",") and find(s .. " ", " fuzzy ", 1, true) then
				if next(entry) then skip = true else skip_last = true end
			end
		elseif prefix == "" then
			if last == "" then complain("continuation of a line that does not exist in a po file") else entry[last] = (entry[last] or "") .. s end
		elseif prefix then
			if prefix == "msgctxt" or prefix == "msgid" and entry.msgid then
				if entry.msgid then
					if not skip_last then
						if entry.msgid ~= "" then
							finish()
						elseif entry.msgstr and not plural then
							local stop
							plural, stop = read_header(t, entry.msgstr, fallback)
							if stop then return end
						end
					end
					entry, skip_last = {}, skip
				elseif next(entry) then
					complain('previous entry of a po file has no "msgid" field')
					entry, skip_last = {}, skip
				end
			else
				skip = false
			end
			if entry[prefix] then
				complain('key "' .. prefix .. '" appears twice in an entry of a po file')
			else
				last, entry[prefix] = prefix, s
			end
		end
	end
	if entry.msgid and not skip_last and entry.msgid ~= "" then finish() end
end

local function read_mo(t, name, data, fallback)
	if #data < 20 then return complain("ignoring too short mo file") end
	local swapped = sub(data, 1, 4) == "\149\4\18\222"
	if not swapped and sub(data, 1, 4) ~= "\222\18\4\149" then return complain("bad magic number for mo file") end
	local function u32(at)
		local a, b, c, d = byte(data, at + 1, at + 4)
		if not d then return 0 end
		if swapped then a, b, c, d = d, c, b, a end
		return a + b * 256 + c * 65536 + d * 16777216
	end
	if u32(4) ~= 0 then return complain("unknown revision for mo file") end
	local n, originals, translations = u32(8), u32(12), u32(16)
	if #data < originals + 8 * n or #data < translations + 8 * n then return complain("ignoring truncated mo file") end
	local plural
	for i = 0, n - 1 do
		local n1, at1, n2, at2 = u32(originals + 8 * i), u32(originals + 8 * i + 4), u32(translations + 8 * i), u32(translations + 8 * i + 4)
		if #data < at1 + n1 or #data < at2 + n2 then
			complain("ignoring translation out of mo file")
		elseif byte(data, at1 + n1 + 1) ~= 0 or byte(data, at2 + n2 + 1) ~= 0 then
			complain("string in mo entry does not have a trailing NUL")
		else
			local original, translated, domain = sub(data, at1 + 1, at1 + n1), sub(data, at2 + 1, at2 + n2), name
			if original == "" then
				local stop
				if not plural then plural, stop = read_header(t, translated, fallback) end
				if stop then return end
			else
				local at = find(original, "\4", 1, true)
				if at then domain, original = sub(original, 1, at - 1), sub(original, at + 1) end
				at = find(original, "%z")
				if at then
					local list = split(translated, "\0")
					add_plural(t, domain, plural, sub(original, 1, at - 1), list, fallback)
					add_plural(t, domain, plural, sub(original, at + 1), list, fallback)
				else
					add(t, domain, original, translated, fallback)
				end
			end
		end
	end
end

-- Weblate names some languages differently.
local ALIASES = { nb_NO = "nb", zh_Hant = "zh_TW", zh_Hans = "zh_CN" }
local READERS = { tr = function(t, _, ...) read_tr(t, ...) end, po = read_po, mo = read_mo }

local known = {}
function E.forget_translations() known = {} end
-- All translations into a language, with English for what is missing.
local function language(code)
	if known[code] then return known[code] end
	local t = { language = code, single = {}, plural = {} }
	for _, file in ipairs(E.media_named("%.[tpm][ro]$")) do
		local lang, kind = match(file, "%.([^.]*)%.(%a%a)$")
		lang = ALIASES[lang] or lang
		if READERS[kind] and (lang == code or lang == "en") then
			READERS[kind](t, match(file, "^[^.]*"), E.media_data(file), lang == "en")
		end
	end
	known[code] = t
	return t
end

-- Translating a text --------------------------------------------------------------------------------------------------

-- The parts of an escape sequence. A backslash stays, and keeps the character after it from ending a part.
local function parts_of(s)
	local out, current, i = {}, {}, 1
	while i <= #s do
		local c = sub(s, i, i)
		if c == "@" then
			out[#out + 1], current = concat(current), {}
		else
			if c == "\\" then
				i = i + 1
				c = i <= #s and "\\" .. sub(s, i, i) or ""
			end
			current[#current + 1] = c
		end
		i = i + 1
	end
	out[#out + 1] = concat(current)
	return out
end
-- Reads the escape sequence at `i`, just after the escape character. Returns its text and where it ends.
local function sequence(s, i)
	if byte(s, i) ~= 40 then
		local one = match(s, "^[%z\1-\255][\128-\191]*", i) or ""
		return one, i + #one
	end
	local from = i + 1
	i = from
	while i <= #s and byte(s, i) ~= 41 do i = i + (byte(s, i) == 92 and 2 or 1) end
	return sub(s, from, i - 1), math.min(i + 1, #s + 1)
end

local translate_all
local function translate_one(s, i, t, domain, number)
	local args, out, named = {}, {}, 0
	while i <= #s do
		local stop = find(s, "[\27@]", i) or #s + 1
		out[#out + 1] = sub(s, i, stop - 1)
		i = stop
		if byte(s, i) == 64 then
			out[#out + 1] = "@@"
			i = i + 1
		elseif i <= #s then
			local what
			what, i = sequence(s, i + 1)
			what = parts_of(what)[1]
			if what == "E" then break end
			if what == "F" then
				if named < 9 then
					named = named + 1
					out[#out + 1] = "@" .. named
				else
					complain("ignoring too many arguments to translation")
				end
				args[#args + 1], i = translate_all(s, i, t)
			else
				complain("ignoring an escape sequence in a translation")
			end
		end
	end
	local result = concat(out)
	if t then
		local key = domain .. "|" .. result
		if number then
			local found = t.plural[key]
			local form = found and found[1].choose(u64(number))
			local chosen = found and form < u64(#found[2]) and found[2][tonumber(form) + 1]
			if chosen and chosen ~= "" then result = chosen end
		else
			result = t.single[key] or result
		end
	end
	-- Puts the arguments back.
	return (result:gsub("@([%z\1-\127\192-\255][\128-\191]*)", function(c)
		if c == "@" then return "@" end
		local index = #c == 1 and byte(c) - 48 or 0
		if args[index] then return args[index] end
		complain("ignoring an argument that a translation does not have")
		return ""
	end)), i
end
function translate_all(s, i, t)
	local out = {}
	while i <= #s do
		local stop = find(s, "\27", i, true) or #s + 1
		out[#out + 1] = sub(s, i, stop - 1)
		i = stop
		if i <= #s then
			local what
			what, i = sequence(s, i + 1)
			local parts = parts_of(what)
			if parts[1] == "E" then break end
			if parts[1] == "T" then
				local number
				if parts[3] and parts[3] ~= "" and not find(parts[3], "%D") then
					-- Large numbers keep their last six digits, as gettext advises.
					number = 0
					for d in parts[3]:gmatch("%d") do
						number = number * 10 + tonumber(d)
						if number >= 2000000 then number = number % 1000000 + 1000000 end
					end
				end
				out[#out + 1], i = translate_one(s, i, t, parts[2] or "", number)
			else
				-- Others, such as colors, stay.
				out[#out + 1] = sub(s, stop, i - 1)
			end
		end
	end
	return concat(out), i
end

function core.get_translated_string(code, s)
	code, s = text(code, 1), text(s, 2)
	code, s = match(code, "^%Z*"), match(s, "^%Z*")
	return match(translate_all(s, 1, code ~= "" and language(code) or nil), "^%Z*")
end
