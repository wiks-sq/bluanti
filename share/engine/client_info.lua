-- What mods can learn about clients, files they get while they play, and the channels that mods on both sides use.
local E, core = ...
local W, R = E.write, E.read
local message, send, text = E.message, E.send, E.text
local pairs, ipairs, type, tonumber = pairs, ipairs, type, tonumber

local function client_of(name)
	local ref = E.players[text(name, 1, 3)]
	local s = ref and E.object_state(ref)
	return s and s.player
end
function core.get_player_ip(name)
	local c = client_of(name)
	return c and c.address or nil
end
function core.get_player_information(name)
	local c = client_of(name)
	if not c then return nil end
	local out = { address = c.address, ip_version = c.address:find(":", 1, true) and 6 or 4, connection_uptime = os.time() - c.since,
		protocol_version = 54, formspec_version = c.formspec_version, lang_code = c.language, version_string = c.version_text }
	local n = c.net
	if n then
		out.min_rtt, out.max_rtt, out.avg_rtt = n.min_rtt, n.max_rtt, n.rtt
		out.min_jitter, out.max_jitter, out.avg_jitter = n.min_jitter, n.max_jitter, n.jitter
	end
	return out
end
-- UPDATE_CLIENT_INFO: the size of the window and the like.
E.on_message(0x53, function(c)
	c.window = { R.u32(), R.u32(), R.f32(), R.f32(), R.f32(), R.f32(), R.left() > 0 and R.u8() ~= 0 }
end, true)
function core.get_player_window_information(name)
	local c = client_of(name)
	local w = c and c.window
	if not w or w[1] == 0 and w[2] == 0 then return end
	return { size = E.push_vector2(w[1], w[2]), max_formspec_size = E.push_vector2(w[5], w[6]), real_gui_scaling = w[3], real_hud_scaling = w[4],
		touch_controls = w[7] }
end

-- Files --------------------------------------------------------------------------------------------------------------

-- Files that clients were told to fetch, by number: { waiting = peers that do not have it yet, left = seconds, name }.
local pushed, last_token = {}, 0
function E.push_media(name, media, callback)
	repeat last_token = last_token % 4294967295 + 1 until core.dynamic_media_callbacks[last_token] == nil
	local token, peers, waiting = last_token, {}, {}
	core.dynamic_media_callbacks[token] = callback
	for peer, c in pairs(E.clients) do
		if c.player and (media.to == "" or media.to == c.name) then peers[#peers + 1], waiting[peer] = peer, true end
	end
	message(0x2C)
	W.text(E.media_digest(name))
	W.text(name)
	W.flag(media.cached)
	W.u32(token)
	E.send_to(peers)
	pushed[token] = { waiting = waiting, left = 60, name = media.ephemeral and name or nil }
end
function E.step_media(dtime)
	for token, p in pairs(pushed) do
		p.left = p.left - dtime
		if next(p.waiting) == nil or p.left < 0 then
			pushed[token], core.dynamic_media_callbacks[token] = nil, nil
			if p.name then E.forget_media(p.name) end
		end
	end
end
-- HAVE_MEDIA: files that arrived.
E.on_message(0x41, function(c)
	local tokens = {}
	for i = 1, R.u8() do tokens[i] = R.u32() end
	for _, token in ipairs(tokens) do
		local p = pushed[token]
		if p and p.waiting[c.peer] then
			p.waiting[c.peer] = nil
			core.dynamic_media_callbacks[token](c.name)
		end
	end
end)

-- Channels -----------------------------------------------------------------------------------------------------------

-- By name { peers, server = whether mods of the server joined }. A channel is gone when nobody is left in it.
local channels = {}
local JOINED, NOT_JOINED, LEFT, NOT_LEFT, NOT_REGISTERED = 0, 1, 2, 3, 4
local MOST_CHANNELS = 128

local function join(name)
	channels[name] = channels[name] or { peers = {} }
	return channels[name]
end
local function drop_empty(name)
	local channel = channels[name]
	if channel and not channel.server and next(channel.peers) == nil then channels[name] = nil end
end
local function broadcast(name, sender, from, line)
	if #line > 65535 then return E.log(2, "ModChannel message too long, dropping before sending (channel: " .. name .. ")") end
	local peers = {}
	for peer in pairs(channels[name].peers) do if peer ~= from then peers[#peers + 1] = peer end end
	message(0x57)
	W.text(name)
	W.text(sender)
	W.text(line)
	E.send_to(peers)
end

local methods = {}
local meta = E.class("ModChannelRef", methods)
local function channel_of(ref)
	if not E.is(ref, methods) then error("bad argument #1 (ModChannelRef expected)", 3) end
	return channels[ref._name]
end
function core.mod_channel_join(name)
	name = text(name, 1)
	if name == "" then return end
	-- Only what the server's mods joined can be written to, also by clients that came first.
	local channel = join(name)
	channel.server, channel.writable = true, true
	return setmetatable({ _name = name }, meta)
end
function methods.leave(ref)
	local channel = channel_of(ref)
	if not channel then return end
	channel.server = false
	drop_empty(ref._name)
end
function methods.is_writeable(ref)
	local channel = channel_of(ref)
	if channel then return channel.writable == true end
end
function methods.send_all(ref, line)
	local channel = channel_of(ref)
	if not channel or not channel.writable then return end
	broadcast(ref._name, "", nil, text(line, 2))
end

local function enabled() return core.settings:get_bool("enable_mod_channels") end
local function signal(c, what, name)
	message(0x58)
	W.u8(what)
	W.text(name)
	send(c.peer)
end
E.on_message(0x17, function(c)
	local name = R.text()
	c.channels = c.channels or 0
	local fine = enabled() and c.channels < MOST_CHANNELS and not (channels[name] and channels[name].peers[c.peer])
	if fine then
		join(name).peers[c.peer] = true
		c.channels = c.channels + 1
	end
	signal(c, fine and JOINED or NOT_JOINED, name)
end)
E.on_message(0x18, function(c)
	local name = R.text()
	local channel = enabled() and channels[name]
	local fine = channel and channel.peers[c.peer]
	if fine then
		channel.peers[c.peer], c.channels = nil, c.channels - 1
		drop_empty(name)
	end
	signal(c, fine and LEFT or NOT_LEFT, name)
end)
E.on_message(0x19, function(c)
	local name, line = R.text(), R.text()
	if not enabled() then return end
	if not channels[name] then return signal(c, NOT_REGISTERED, name) end
	broadcast(name, c.name, c.peer, line)
	core.run_callbacks(core.registered_on_modchannel_message, 2, name, c.name, line)
end)
-- A client is gone.
function E.forget_client(c)
	for name, channel in pairs(channels) do
		channel.peers[c.peer] = nil
		drop_empty(name)
	end
	for _, p in pairs(pushed) do p.waiting[c.peer] = nil end
	E.forget_sounds(c.peer)
end

-- Undoing what players did is not recorded, as in Luanti without `enable_rollback_recording`.
function core.rollback_get_node_actions(pos) E.strict_pos(pos) end
function core.rollback_revert_actions_by(actor)
	text(actor, 1)
	return false, {}
end
