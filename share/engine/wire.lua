-- Messages between the server and clients: writing, sending and reading them. All numbers are big-endian.
local E, core = ...
local ffi, bit = E.ffi, bit
local band, rshift, lshift, bor, bswap, floor, char = bit.band, bit.rshift, bit.lshift, bit.bor, bit.bswap, math.floor, string.char
local copy, tonumber, error, type = ffi.copy, tonumber, error, type

-- Writing ------------------------------------------------------------------------------------------------------------

-- One message is written at a time, into memory that is used again for the next one. Mods must not run in between.
local room = 65536
local buffer, size = ffi.new("uint8_t[?]", room), 0
local W = {}
E.write = W

local function grow(n)
	while size + n > room do room = room * 2 end
	local bigger = ffi.new("uint8_t[?]", room)
	copy(bigger, buffer, size)
	buffer = bigger
end

local single = ffi.new("union { float f; int32_t i; uint8_t b[4]; }")
local function u8(v)
	if size == room then grow(1) end
	buffer[size] = band(v, 255)
	size = size + 1
end
local function u16(v)
	if size + 2 > room then grow(2) end
	buffer[size], buffer[size + 1] = band(rshift(v, 8), 255), band(v, 255)
	size = size + 2
end
-- Also for signed numbers. Anything that fits 32 bits.
local function u32(v)
	if size + 4 > room then grow(4) end
	v = bit.tobit(v)
	buffer[size], buffer[size + 1], buffer[size + 2], buffer[size + 3] = rshift(v, 24), band(rshift(v, 16), 255), band(rshift(v, 8), 255), band(v, 255)
	size = size + 4
end
local function f32(v)
	single.f = v
	u32(single.i)
end
local function raw(s)
	local n = #s
	if size + n > room then grow(n) end
	copy(buffer + size, s, n)
	size = size + n
end
-- Bytes from `from` until before `to` of what `W.stash` took.
local stash, stash_room = nil, 0
local function from_stash(from, to)
	local n = to - from
	if size + n > room then grow(n) end
	copy(buffer + size, stash + from, n)
	size = size + n
end
W.from_stash = from_stash
function W.length() return size end
-- Puts the message away as bytes that many messages have in common. They stay until the next time.
function W.stash()
	if size > stash_room then stash, stash_room = ffi.new("uint8_t[?]", room), room end
	copy(stash, buffer, size)
	return size
end
-- Text with a length of 16 or 32 bits.
local function text(s)
	local n = #s
	if n > 65535 then error("text is too long for a message: " .. n .. " bytes", 0) end
	u16(n)
	raw(s)
end
local function long(s)
	u32(#s)
	raw(s)
end
local function flag(v) u8(v and 1 or 0) end
W.u8, W.u16, W.u32, W.f32, W.raw, W.text, W.long, W.flag = u8, u16, u32, f32, raw, text, long, flag
function W.vec(x, y, z)
	f32(x)
	f32(y)
	f32(z)
end
function W.place(x, y, z)
	u16(x)
	u16(y)
	u16(z)
end
function W.argb(c)
	u8(c.a)
	u8(c.r)
	u8(c.g)
	u8(c.b)
end
function W.u64(v)
	u32(floor(v / 4294967296))
	u32(v % 4294967296)
end
-- Text as chat has it: 16 bits per letter, and two of them for letters that need more.
function W.wide(s)
	local start = size
	u16(0)
	local at, count, n = 1, 0, #s
	while at <= n do
		local a = s:byte(at)
		local more = a < 0x80 and 0 or a >= 0xc2 and a < 0xe0 and 1 or a >= 0xe0 and a < 0xf0 and 2 or a >= 0xf0 and a < 0xf5 and 3 or -1
		local code = more == 0 and a or more == 1 and band(a, 31) or more == 2 and band(a, 15) or band(a, 7)
		for i = 1, more do
			local b = s:byte(at + i)
			if not b or b < 0x80 or b > 0xbf then
				more = -1
				break
			end
			code = code * 64 + b - 128
		end
		if more < 0 then code, more = 0xfffd, 0 end
		at = at + 1 + more
		if count >= 65534 then break end
		if code > 0xffff then
			code = code - 0x10000
			u16(0xd800 + rshift(code, 10))
			u16(0xdc00 + band(code, 1023))
			count = count + 2
		else
			u16(code)
			count = count + 1
		end
	end
	buffer[start], buffer[start + 1] = rshift(count, 8), band(count, 255)
end

-- What `f` writes, as text of its own.
function W.aside(f, ...)
	local start = size
	f(...)
	local s = ffi.string(buffer + start, size - start)
	size = start
	return s
end
function W.compressed(s) long(core.compress(s, "zstd")) end

-- Messages that go another way than in order on lane 0. See clientCommandFactoryTable in Luanti.
local LANES = { [0x20] = 2, [0x38] = 2, [0x49] = 1, [0x4a] = 1, [0x4b] = 1, [0x4c] = 1, [0x4d] = 1 }
local one = ffi.new("uint16_t[1]")
local many = ffi.new("uint16_t[?]", 65536)

function E.message(command)
	size = 0
	u16(command)
end
local function lane_of() return LANES[buffer[1]] or 0 end
-- Sends the message to one client.
function E.send(peer)
	one[0] = peer
	E.bl_send(E.engine, one, 1, lane_of(), 1, buffer, size)
end
-- Sends it to all numbers in a list.
function E.send_to(peers)
	local n = #peers
	if n == 0 then return end
	for i = 1, n do many[i - 1] = peers[i] end
	E.bl_send(E.engine, many, n, lane_of(), 1, buffer, size)
end
-- Sends it without making sure that it arrives.
function E.send_loose(peer, lane)
	one[0] = peer
	E.bl_send(E.engine, one, 1, lane, 0, buffer, size)
end

-- Reading ------------------------------------------------------------------------------------------------------------

-- What reading beyond the end of a message raises. Whoever handles messages drops the message then.
local BAD = {}
E.BAD_MESSAGE = BAD
local p, at, last, held
local R = {}
E.read = R

function R.begin(s, from)
	held, p, at, last = s, ffi.cast("const uint8_t *", s), from or 0, #s
end
local function take(n)
	if n > last - at then error(BAD, 0) end
	at = at + n
	return at - n
end
function R.left() return last - at end
function R.u8() return p[take(1)] end
local function get16()
	local i = take(2)
	return p[i] * 256 + p[i + 1]
end
local function get32()
	local i = take(4)
	return p[i] * 16777216 + p[i + 1] * 65536 + p[i + 2] * 256 + p[i + 3]
end
R.u16, R.u32 = get16, get32
function R.s16()
	local v = get16()
	return v >= 32768 and v - 65536 or v
end
function R.s32()
	local v = get32()
	return v >= 2147483648 and v - 4294967296 or v
end
function R.f32()
	single.i = bit.tobit(get32())
	return tonumber(single.f)
end
local function bytes(n) return ffi.string(p + take(n), n) end
R.bytes = bytes
function R.text() return bytes(get16()) end
function R.long() return bytes(get32()) end
function R.rest() return bytes(last - at) end
function R.wide()
	local out, n = {}, get16()
	if n * 2 > last - at then error(BAD, 0) end
	local i = 0
	while i < n do
		local c = get16()
		i = i + 1
		if c >= 0xd800 and c < 0xdc00 and i < n then
			local d = get16()
			i = i + 1
			c = d >= 0xdc00 and d < 0xe000 and 0x10000 + (c - 0xd800) * 1024 + d - 0xdc00 or 0xfffd
		elseif c >= 0xd800 and c < 0xe000 then
			c = 0xfffd
		end
		if c < 0x80 then out[#out + 1] = char(c)
		elseif c < 0x800 then out[#out + 1] = char(192 + rshift(c, 6), 128 + band(c, 63))
		elseif c < 0x10000 then out[#out + 1] = char(224 + rshift(c, 12), 128 + band(rshift(c, 6), 63), 128 + band(c, 63))
		else out[#out + 1] = char(240 + rshift(c, 18), 128 + band(rshift(c, 12), 63), 128 + band(rshift(c, 6), 63), 128 + band(c, 63)) end
	end
	return table.concat(out)
end
