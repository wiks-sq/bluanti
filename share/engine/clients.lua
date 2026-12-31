-- Who is connected: logging in, what clients get before they play, chat, and leaving.
local E, core = ...
local W, R = E.write, E.read
local u8, u16, u32, f32, text, long, flag = W.u8, W.u16, W.u32, W.f32, W.text, W.long, W.flag
local message, send = E.message, E.send
local type, pairs, ipairs, tonumber, floor = type, pairs, ipairs, tonumber, math.floor

local PROTOCOL, FORMAT = 54, 29
-- How far a client is. Messages are only taken when it is far enough for them.
local NEW, GREETED, ACCEPTED, STARTED, DEFINED, ACTIVE, SUDO = 1, 2, 3, 4, 5, 6, 7
E.ACTIVE_CLIENT = ACTIVE
-- By peer number: { peer, address, state, name, ... }
local clients = {}
E.clients = clients

-- Numbers of all clients that are at least this far.
local function peers(state)
	local out = {}
	for peer, c in pairs(clients) do if c.state >= state then out[#out + 1] = peer end end
	return out
end
function E.send_all(state) E.send_to(peers(state or ACTIVE)) end

local function setting(name) return core.settings:get(name) or "" end
local function setting_number(name) return tonumber(core.settings:get(name)) or 0 end

local REASONS = { wrong_password = 0, unexpected_data = 1, singleplayer = 2, wrong_version = 3, wrong_chars_in_name = 4, wrong_name = 5,
	too_many_users = 6, empty_password = 7, already_connected = 8, server_fail = 9, custom = 10, shutdown = 11, crash = 12 }
local function deny(c, reason, own, reconnect)
	message(0x0A)
	u8(REASONS[reason])
	text((own or ""):sub(1, 65535))
	flag(reconnect)
	send(c.peer)
	c.state, c.denied = 0, true
	E.bl_drop(E.engine, c.peer)
end
E.deny_client = deny
local function unexpected(c, why)
	E.log(3, ("Server: client from %s: %s"):format(c.address, why))
	deny(c, "unexpected_data")
end

-- Accounts -----------------------------------------------------------------------------------------------------------

local function account(name)
	local handler = core.registered_auth_handler or core.builtin_auth_handler
	core.set_last_run_mod(handler.mod_origin or "*builtin*")
	local entry = handler.get_auth(name)
	if entry == nil then return nil end
	if type(entry) ~= "table" or type(entry.password) ~= "string" or type(entry.privileges) ~= "table" then
		error("Authentication handler didn't return a password and privileges", 0)
	end
	return entry
end
local function effective_privs(name)
	local out, entry = {}, account(name)
	for priv, has in pairs(entry and entry.privileges or {}) do if has then out[priv] = true end end
	return out
end
E.privs_of = effective_privs
function core.get_player_privs(name) return effective_privs(E.text(name, 1)) end
function E.create_account(name, password)
	local handler = core.registered_auth_handler or core.builtin_auth_handler
	if type(handler.create_auth) ~= "function" then error("Authentication handler has no create_auth", 0) end
	handler.create_auth(name, password)
end

local BASE64 = "^[%w+/]*=*$"
local function is_base64(s) return s:match(BASE64) ~= nil and #s:match("=*$") <= 2 end
-- Salt and verifier from "#1#salt#verifier".
local function split_secret(s)
	local salt, verifier = s:match("^#1#([^#]*)#([^#]*)$")
	if not salt or not is_base64(salt) or not is_base64(verifier) then return nil end
	return core.decode_base64(salt), core.decode_base64(verifier)
end
local function join_secret(salt, verifier) return "#1#" .. core.encode_base64(salt) .. "#" .. core.encode_base64(verifier) end
local function make_secret(name, password)
	local salt = E.answer(E.bl_random_bytes(E.engine, 16))
	return join_secret(salt, E.answer(E.bl_srp_verifier(E.engine, name, #name, password, #password, salt, #salt)))
end
E.make_secret = make_secret
function core.get_password_hash(name, password)
	name, password = E.text(name, 1), E.text(password, 2)
	return password == "" and "" or core.encode_base64(core.sha1(name .. password, true))
end
function core.check_password_entry(name, entry, password)
	name, entry, password = E.text(name, 1), E.text(entry, 2), E.text(password, 3)
	if is_base64(entry) then return entry == core.get_password_hash(name, password) end
	local salt, verifier = split_secret(entry)
	if not salt then return false end
	return E.answer(E.bl_srp_verifier(E.engine, name, #name, password, #password, salt, #salt)) == verifier
end
function core.notify_authentication_modified(name)
	name = name ~= nil and E.text(name, 1) or ""
	for _, c in pairs(clients) do
		if c.player and (name == "" or c.name == name) then E.send_privs(c) end
	end
end
function E.send_privs(c)
	c.privs = effective_privs(c.name)
	local names = {}
	for priv in pairs(c.privs) do names[#names + 1] = priv end
	table.sort(names)
	message(0x41)
	u16(#names)
	for _, priv in ipairs(names) do text(priv) end
	send(c.peer)
end

-- Bans ---------------------------------------------------------------------------------------------------------------

local bans, ban_path = nil, E.world .. "/ipban.txt"
local function load_bans()
	if bans then return bans end
	bans = {}
	local file = E.raw.open(ban_path, "r")
	if file then
		for line in file:lines() do
			local ip, name = line:match("^([^|]*)|(.*)$")
			if ip and ip ~= "" then bans[ip] = name end
		end
		file:close()
	end
	return bans
end
local function save_bans()
	local lines = {}
	for ip, name in pairs(bans) do lines[#lines + 1] = ip .. "|" .. name .. "\n" end
	table.sort(lines)
	local ok, problem = E.write_whole(ban_path, table.concat(lines))
	if not ok then E.log(1, "BanManager: failed saving to " .. ban_path .. ": " .. tostring(problem)) end
end
function core.get_ban_list() return core.get_ban_description("") end
function core.get_ban_description(what)
	what = E.text(what, 1)
	local out = {}
	for ip, name in pairs(load_bans()) do if what == "" or ip == what or name == what then out[#out + 1] = ip .. "|" .. name end end
	table.sort(out)
	return table.concat(out, ", ")
end
function core.ban_player(name)
	name = E.text(name, 1)
	if E.loading then return false end
	for _, c in pairs(clients) do
		if c.player and c.name == name then
			load_bans()[c.address] = name
			save_bans()
			return true
		end
	end
	return false
end
function core.unban_player_or_ip(what)
	what = E.text(what, 1)
	if E.loading then return false end
	for ip, name in pairs(load_bans()) do if ip == what or name == what then bans[ip] = nil end end
	save_bans()
	return true
end

-- Logging in ---------------------------------------------------------------------------------------------------------

local function full(c)
	local n = 0
	for _, other in pairs(clients) do if other.state >= ACTIVE then n = n + 1 end end
	if n < setting_number("max_users") or c.name == core.settings:get("name") then return false end
	return not core.run_callbacks(core.registered_can_bypass_userlimit, 4, c.name, c.address)
end

local handlers = {}
-- INIT: who wants in, and with which versions.
handlers[0x02] = { 0, function(c)
	if c.state > NEW then return end
	if load_bans()[c.address] then
		return deny(c, "custom", "Your IP is banned. Banned name was " .. bans[c.address])
	end
	local format, _, low, high, name = R.u8(), R.u16(), R.u16(), R.u16(), R.text()
	if format < FORMAT or high < PROTOCOL or low > PROTOCOL then
		E.log(3, ("Server: A mismatched client tried to connect from %s proto_max=%d"):format(c.address, high))
		return deny(c, "wrong_version")
	end
	if name == "" or #name > 20 then return deny(c, "wrong_name") end
	if not core.is_valid_player_name(name) then return deny(c, "wrong_chars_in_name") end
	if name:lower() == "singleplayer" then return deny(c, "wrong_name") end
	if E.players[name] then
		E.log(3, ('Server: Player with name "%s" tried to connect, but player with same name is already connected'):format(name))
		return deny(c, "already_connected")
	end
	c.name = name
	local reason = core.run_callbacks(core.registered_on_prejoinplayers, 4, name, c.address)
	if type(reason) == "string" then
		E.log(3, ('Server: Player with the name "%s" tried to connect from %s but was disallowed for the following reason: %s'):format(name, c.address, reason))
		return deny(c, "custom", reason)
	end
	if full(c) then
		E.log(3, ("Server: %s tried to join from %s, but the user limit was reached."):format(name, c.address))
		return deny(c, "too_many_users")
	end
	local entry = account(name)
	if entry then
		c.secret = entry.password
		if c.secret:sub(1, 3) == "#1#" and split_secret(c.secret) then
			c.ways = 2
		elseif is_base64(c.secret) then
			c.ways = 1
		else
			E.log(1, "User " .. name .. " tried to log in, but password field was invalid.")
			return deny(c, "server_fail")
		end
	elseif setting("default_password") == "" then
		c.ways = 4
	else
		c.secret, c.ways, c.new = make_secret(name, setting("default_password")), 2, true
	end
	c.state = GREETED
	message(0x02)
	u8(FORMAT)
	u16(0)
	u16(PROTOCOL)
	u32(c.ways)
	text("")
	send(c.peer)
end }

local function accept(c)
	message(0x03)
	W.vec(0, 0, 0)
	-- The seed has 64 bits and is known as text.
	local seed = 0ULL
	for digit in core.get_mapgen_setting("seed"):gmatch("%d") do seed = seed * 10 + tonumber(digit) end
	u32(tonumber(seed / 4294967296ULL))
	u32(tonumber(seed % 4294967296ULL))
	f32(setting_number("dedicated_server_step"))
	u32(c.ways)
	send(c.peer)
	c.state = ACCEPTED
end
local function deny_sudo(c)
	message(0x05)
	send(c.peer)
	c.proof = nil
end
local function auth_result(c, ok) core.run_callbacks(core.registered_on_authplayers, 0, c.name, c.address, ok) end

-- FIRST_SRP: a password for a new account, or a changed one.
handlers[0x50] = { 0, function(c)
	local salt, verifier, empty = R.text(), R.text(), R.u8() == 1
	local forbidden = empty and core.settings:get_bool("disallow_empty_password")
	if c.state == GREETED then
		if c.ways ~= 4 then return unexpected(c, "tried to set a password without being authenticated") end
		if forbidden then return deny(c, "empty_password") end
		if account(c.name) then return deny(c, "already_connected") end
		c.secret, c.ways = join_secret(salt, verifier), 2
		E.create_account(c.name, c.secret)
		auth_result(c, true)
		return accept(c)
	end
	if c.state ~= SUDO then return end
	c.state = ACTIVE
	if forbidden then return E.tell(c.peer, "Changing to an empty password is not allowed.", 3) end
	local secret = join_secret(salt, verifier)
	if core.set_player_password(c.name, secret) then
		E.log(3, c.name .. " changes password")
		c.secret = secret
		E.tell(c.peer, "Password change successful.", 3)
	else
		E.log(3, c.name .. " tries to change password but it fails")
		E.tell(c.peer, "Password change failed or unavailable.", 3)
	end
end }

-- SRP_BYTES_A: the client's half of the proof that it knows the password.
handlers[0x51] = { 0, function(c)
	if c.state ~= GREETED and c.state ~= ACTIVE then return end
	local sudo = c.state == ACTIVE
	if c.proof then
		if sudo then return deny_sudo(c) end
		return unexpected(c, "started to log in twice")
	end
	local half, based = R.text(), R.u8()
	local way = based == 0 and 1 or 2
	if c.ways ~= way then
		if sudo then return deny_sudo(c) end
		return unexpected(c, "tried to log in in a way that is not allowed")
	end
	local secret = way == 1 and make_secret(c.name, c.secret) or c.secret
	local salt, verifier = split_secret(secret)
	local data = E.answer(E.bl_srp_begin(E.engine, c.name, #c.name, salt, #salt, verifier, #verifier, half, #half))
	if not data then
		if sudo then return deny_sudo(c) end
		return unexpected(c, "tried to log in without a password")
	end
	local n = #data - 68
	c.proof = data:sub(5 + n, 36 + n)
	message(0x60)
	text(salt)
	text(data:sub(5, 4 + n))
	send(c.peer)
end }

-- SRP_BYTES_M: the proof itself.
handlers[0x52] = { 0, function(c)
	if c.state ~= GREETED and c.state ~= ACTIVE then return end
	local sudo = c.state == ACTIVE
	if not c.proof then
		if sudo then return deny_sudo(c) end
		return unexpected(c, "tried to finish a login that did not start")
	end
	local proof = R.text()
	if #proof ~= 32 then return unexpected(c, "sent a proof of the wrong length") end
	local difference = 0
	for i = 1, 32 do difference = bit.bor(difference, bit.bxor(proof:byte(i), c.proof:byte(i))) end
	c.proof = nil
	if difference ~= 0 then
		E.log(3, ("Server: User %s at %s supplied wrong password"):format(c.name, c.address))
		if sudo then return deny_sudo(c) end
		auth_result(c, false)
		return deny(c, "wrong_password")
	end
	if c.new then
		E.create_account(c.name, c.secret)
		c.new = nil
		if not account(c.name) then return deny(c, "server_fail") end
	end
	auth_result(c, true)
	if not sudo then return accept(c) end
	c.state = SUDO
	message(0x04)
	u32(4)
	send(c.peer)
end }

-- What a client gets before it plays ---------------------------------------------------------------------------------

local function send_movement(peer)
	message(0x45)
	for _, name in ipairs({ "acceleration_default", "acceleration_air", "acceleration_fast", "speed_walk", "speed_crouch", "speed_fast",
		"speed_climb", "speed_jump", "liquid_fluidity", "liquid_fluidity_smooth", "liquid_sink", "gravity" }) do
		f32(setting_number("movement_" .. name))
	end
	send(peer)
end
function E.write_time()
	message(0x29)
	u16(math.floor(E.clock.time) % 24000)
	f32(setting_number("time_speed"))
end

-- Names that some translation tools use, and what Luanti calls these languages.
local LANGUAGES = { nb_NO = "nb", zh_Hant = "zh_TW", zh_Hans = "zh_CN" }
-- Files that the client with this language is told about.
local function announce(c)
	local names, digests = {}, {}
	for _, name in ipairs(E.media_named("")) do
		local added = E.dynamic_media[name]
		local language = name:match("%.([^.]+)%.[tpm][ro]$")
		language = LANGUAGES[language] or language
		local translation = name:match("%.[tpm][ro]$") ~= nil
		if not (added and added.silent) and (not translation or language and (language == c.language or language == "en")) then
			names[#names + 1], digests[#digests + 1] = name, E.media_digest(name)
		end
	end
	message(0x3c)
	W.compressed(W.aside(function()
		u32(#names)
		for _, name in ipairs(names) do u16(#name) end
		for _, name in ipairs(names) do W.raw(name) end
	end))
	for _, digest in ipairs(digests) do W.raw(digest) end
	text(setting("remote_media"))
	send(c.peer)
end

-- INIT2: the client is ready for definitions.
handlers[0x11] = { 0, function(c)
	if c.state ~= ACCEPTED then return end
	c.state, c.language = STARTED, R.left() > 0 and R.text() or ""
	local definitions = E.definitions()
	message(0x3d)
	long(definitions.items)
	send(c.peer)
	message(0x3a)
	long(definitions.nodes)
	send(c.peer)
	c.state = DEFINED
	announce(c)
	send_movement(c.peer)
	E.write_time()
	send(c.peer)
	message(0x2a)
	W.u64(setting_number("csm_restriction_flags"))
	u32(setting_number("csm_restriction_noderange"))
	send(c.peer)
end }

-- REQUEST_MEDIA: files the client does not have yet, sent in bunches of about 5000 bytes.
handlers[0x40] = { STARTED, function(c)
	local names, seen = {}, {}
	for i = 1, R.u16() do
		local name = R.text()
		if not seen[name] then names[#names + 1], seen[name] = name, true end
	end
	c.has_media = c.has_media or {}
	local bunches, bytes = { {} }, 0
	for _, name in ipairs(names) do
		if not E.has_media(name) then
			E.log(2, ('Server: Client asked for unknown file "%s"'):format(name:sub(1, 100)))
		elseif not c.has_media[name] or E.dynamic_media[name] and E.dynamic_media[name].ephemeral then
			c.has_media[name] = true
			local data = E.packed_media(name)
			table.insert(bunches[#bunches], { name, data })
			bytes = bytes + #data
			if bytes >= 5000 then
				bunches[#bunches + 1], bytes = {}, 0
			end
		end
	end
	for i, bunch in ipairs(bunches) do
		message(0x38)
		u16(#bunches)
		u16(i - 1)
		u32(#bunch)
		for _, file in ipairs(bunch) do
			text(file[1])
			long(file[2])
		end
		send(c.peer)
	end
end }

local function names_in_game()
	local names = {}
	for name in pairs(E.players) do names[#names + 1] = name end
	table.sort(names)
	return names
end
-- CLIENT_READY: the player appears in the world.
handlers[0x43] = { STARTED, function(c)
	if c.state ~= DEFINED then return end
	c.version = { R.u8(), R.u8(), R.u8() }
	R.u8()
	c.version_text = R.text()
	c.formspec_version = R.left() >= 2 and R.u16() or 1
	if full(c) then return deny(c, "too_many_users") end
	if E.players[c.name] then return deny(c, "already_connected") end
	-- Until the player is there nobody may see this client as playing.
	local player = E.join_player(c)
	if not player then return deny(c, "server_fail") end
	message(0x56)
	u8(1)
	u16(1)
	text(c.name)
	E.send_all()
	E.log(3, ("%s [%s] joins game. List of players: %s"):format(c.name, c.address, table.concat(names_in_game(), " ")))
	c.state, c.viewing = ACTIVE, true
	-- How many chat messages it may send now, and when it last sent one.
	c.chat_left, c.last_chat = 5, os.time()
	E.add_viewer(c)
	local names = names_in_game()
	message(0x56)
	u8(0)
	u16(#names)
	for _, name in ipairs(names) do text(name) end
	send(c.peer)
	local entry = account(c.name)
	local last = entry and entry.last_login
	core.run_callbacks(core.registered_on_joinplayers, 0, player, last ~= -1 and last or nil)
	local stopping = E.stop_message()
	if stopping then E.tell(c.peer, stopping, 0) end
end }

-- Chat ---------------------------------------------------------------------------------------------------------------

local function write_chat(kind, sender, line)
	message(0x2f)
	u8(1)
	u8(kind)
	W.wide(sender)
	W.wide(line)
	W.u64(os.time())
end
-- Kinds of chat messages: 0 raw, 1 normal, 2 announcement, 3 from the system.
function E.tell(peer, line, kind)
	write_chat(kind, "", line)
	send(peer)
end
function E.tell_all(line)
	write_chat(0, "", line)
	E.send_all(STARTED)
end
function core.chat_send_all(line)
	line = E.text(line, 1)
	if not E.loading then E.tell_all(line) end
end
function core.chat_send_player(name, line)
	name, line = E.text(name, 1), E.text(line, 2)
	for _, c in pairs(clients) do if c.player and c.name == name then E.tell(c.peer, line, 0) end end
end

local function may_chat(c)
	local limit = setting_number("chat_message_limit_per_10sec")
	local now = os.time()
	local passed = now - c.last_chat
	c.last_chat = now
	if limit <= 0 then return true end
	c.chat_left = math.min(c.chat_left + passed * limit / 8, limit)
	if c.chat_left < 1 then
		c.chat_over = (c.chat_over or 0) + 1
		return false, c.chat_over > setting_number("chat_message_limit_trigger_kick")
	end
	c.chat_over, c.chat_left = 0, c.chat_left - 1
	return true
end
-- Handles a line that somebody typed. Returns what only they should read.
local function chat(c, line)
	if core.settings:get_bool("strip_color_codes") then line = core.strip_escapes(line) end
	line = line:match("^%s*(.-)%s*$")
	local fine, kick = may_chat(c)
	if kick then
		deny(c, "custom", "You have been kicked due to message flooding.")
		return
	elseif not fine then
		return ("You cannot send more messages. You are limited to %g messages per 10 seconds."):format(setting_number("chat_message_limit_per_10sec"))
	end
	local longest = setting_number("chat_message_max_size")
	if longest > 0 and #line:gsub("[\128-\191]", "") > longest then
		return "Your message exceed the maximum chat message limit set on the server. It was refused. Send a shorter message"
	end
	if line == "" then return end
	if line:find("[\r\n]") then return "Newlines are not permitted in chat messages" end
	if core.run_callbacks(core.registered_on_chat_messages, 5, c.name, line) then return end
	if not effective_privs(c.name).shout then return "-!- You don't have permission to shout." end
	line = core.format_chat_message(c.name, line)
	E.log(3, "CHAT: " .. core.strip_escapes(line))
	E.tell_all(line)
end
handlers[0x32] = { ACTIVE, function(c)
	local answer = chat(c, R.wide())
	if answer and not c.denied then E.tell(c.peer, answer, 1) end
end }

-- Coming and going ---------------------------------------------------------------------------------------------------

-- What other files handle: a function for each number of a message, for clients that are playing, or with `early` also for
-- those that are about to.
function E.on_message(command, f, early) handlers[command] = { early and STARTED or ACTIVE, f } end

local function connected(peer, address) clients[peer] = { peer = peer, address = address, state = NEW, since = os.time() } end

local function heard(peer, data)
	local c = clients[peer]
	if not c or c.denied or #data < 2 then return end
	R.begin(data)
	local command = R.u16()
	local handler = handlers[command]
	if not handler or c.state < handler[1] then
		if handler and command ~= 0x23 then E.log(4, ("Server: ignoring message 0x%02x from %s, which is not ready for it"):format(command, c.address)) end
		return
	end
	local ok, problem = xpcall(handler[2], function(problem)
		return problem == E.BAD_MESSAGE and problem or debug.traceback(tostring(problem), 2)
	end, c)
	if ok then return end
	if problem ~= E.BAD_MESSAGE then error(problem, 0) end
	E.log(3, ("Server: message 0x%02x from %s is damaged"):format(command, c.address))
end

local function gone(peer, silent)
	local c = clients[peer]
	if not c then return end
	if c.player then
		message(0x56)
		u8(2)
		u16(1)
		text(c.name)
		E.send_all()
		core.run_callbacks(core.registered_on_leaveplayers, 0, c.player, silent)
		E.leave_player(c)
		E.remove_viewer(c)
		E.forget_client(c)
		c.viewing = nil
		if not c.denied then
			E.log(3, ("%s %s List of players: %s"):format(c.name, silent and "times out." or "leaves game.", table.concat(names_in_game(), " ")))
		end
	end
	clients[peer] = nil
end

function core.disconnect_player(name, reason, reconnect)
	name = E.text(name, 1)
	if E.loading then error("can't kick player before server has started up", 2) end
	reason = reason ~= nil and E.text(reason, 2) or "Disconnected."
	for _, c in pairs(clients) do
		if c.player and c.name == name then
			if not c.denied then deny(c, "custom", reason, reconnect and true or false) end
			return true
		end
	end
	return false
end

-- Tells everybody that the server stops, and has their players leave.
function E.close_clients(why, reconnect)
	write_chat(2, "", "*** Server shutting down")
	E.send_all(STARTED)
	if why == "" then why = setting("kick_msg_shutdown") end
	local all = {}
	for peer, c in pairs(clients) do
		if c.state > 0 then deny(c, "shutdown", why, reconnect) end
		all[#all + 1] = peer
	end
	for _, peer in ipairs(all) do gone(peer, false) end
end
-- Tells the time to everybody every five seconds, and at once when a mod changed it.
E.time_due = 0
function E.tell_time(dtime)
	E.time_due = E.time_due - dtime
	if E.time_due >= 0 then return end
	E.time_due = 5
	E.write_time()
	E.send_all()
end

local single = E.ffi.new("union { uint8_t b[4]; float f; }")
E.events[6] = function(peer, _, address)
	connected(peer, address)
	return 0
end
E.events[7] = function(peer, _, data)
	heard(peer, data)
	return 0
end
E.events[8] = function(peer, silent)
	gone(peer, silent == 1)
	return 0
end
E.events[9] = function(peer, round_trip, data)
	local c = clients[peer]
	if not c then return 0 end
	E.ffi.copy(single, data, 4)
	local jitter = tonumber(single.f)
	c.net = c.net or { min_rtt = round_trip, max_rtt = round_trip, min_jitter = jitter, max_jitter = jitter, since = E.uptime }
	local n = c.net
	n.rtt, n.jitter = round_trip, jitter
	n.min_rtt, n.max_rtt = math.min(n.min_rtt, round_trip), math.max(n.max_rtt, round_trip)
	n.min_jitter, n.max_jitter = math.min(n.min_jitter, jitter), math.max(n.max_jitter, jitter)
	return 0
end
