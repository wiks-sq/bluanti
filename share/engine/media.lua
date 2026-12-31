-- Files that clients download: textures, sounds, models, translations.
local E, core = ...
local text = E.text

-- Files that mods add while the server starts or runs, by name: { path or data, to = the only player who gets it or "",
-- ephemeral = it is not kept, cached = clients may keep it, silent = clients that join later do not hear about it }.
E.dynamic_media = {}

local function is_file(path)
	local file = E.raw.open(path, "rb")
	if not file then return false end
	-- Folders open too, but reading them is an error.
	local _, problem = file:read(1)
	file:close()
	return problem == nil
end

-- Files that come with the game and its mods, by name, once somebody asks. What is found first stays, so the order says
-- which file wins: the engine's own, the user's, the game's, and then those of mods that load later before earlier ones.
local collected
local KINDS = {}
for ending in ("png jpg tga ogg x b3d obj gltf glb tr po mo ttf woff"):gmatch("%S+") do KINDS[ending] = true end

local function accepted(name) return name:match("^[%w_.%-]+$") and KINDS[(name:match("%.([^.]*)$") or ""):lower()] end
local LARGEST = 16700000
local function collect()
	collected = {}
	local function add_folder(dir, deep)
		local inside = E.answer(E.bl_list(E.engine, dir, #dir))
		if not inside then return end
		local folders = {}
		for kind, name in inside:gmatch("([df])(%Z+)%z") do
			local path = dir .. "/" .. name
			if kind == "d" then
				if deep and not name:match("^[_.]") then folders[#folders + 1] = path end
			elseif accepted(name) and not collected[name] then
				local file = E.raw.open(path, "rb")
				local size = file and file:seek("end") or 0
				if file then file:close() end
				if size > 0 and size <= LARGEST then collected[name] = path end
			end
		end
		for _, path in ipairs(folders) do add_folder(path, true) end
	end
	add_folder(E.share .. "/builtin/locale")
	if E.file(6, E.user .. "/textures/server") then add_folder(E.user .. "/textures/server", true) end
	if E.file(6, E.game_path .. "/textures") then add_folder(E.game_path .. "/textures", true) end
	for i = #E.mods, 1, -1 do
		for _, kind in ipairs({ "textures", "sounds", "media", "models", "locale", "fonts" }) do
			local dir = E.mod_paths[E.mods[i]] .. "/" .. kind
			if E.file(6, dir) then add_folder(dir, true) end
		end
	end
end
-- The names of all files that match a pattern, in order.
function E.media_named(pattern)
	if not collected and not E.loading then collect() end
	local out = {}
	for name in pairs(collected or {}) do if name:match(pattern) and not E.dynamic_media[name] then out[#out + 1] = name end end
	for name in pairs(E.dynamic_media) do if name:match(pattern) then out[#out + 1] = name end end
	table.sort(out)
	return out
end
function E.has_media(name)
	if not collected and not E.loading then collect() end
	return E.dynamic_media[name] ~= nil or collected ~= nil and collected[name] ~= nil
end
-- What clients compare with the files they already have, and files as they are sent. Both are kept.
local digests, packed = {}, {}
function E.media_digest(name)
	digests[name] = digests[name] or core.sha1(E.media_data(name), true)
	return digests[name]
end
function E.packed_media(name)
	packed[name] = packed[name] or core.compress(E.media_data(name), "zstd", 1)
	return packed[name]
end
-- What is in a file.
function E.media_data(name)
	local added = E.dynamic_media[name]
	if added and added.data then return added.data end
	local file = E.raw.open(added and added.path or collected[name], "rb")
	local data = file and file:read("*a")
	if file then file:close() end
	if not data then
		E.log(1, "Server: cannot read the file " .. name)
		return ""
	end
	return data
end

function core.dynamic_add_media(options, callback)
	if type(options) ~= "table" then
		options = { filepath = text(options, 1) }
		E.deprecated("Deprecated call to core.dynamic_add_media() with string argument")
	end
	if E.loading then
		if callback ~= nil then error("must be called without callback at load-time", 2) end
	elseif type(callback) ~= "function" then
		error("bad argument #2 to 'dynamic_add_media' (function expected)", 2)
	end
	local path, data, name = options.filepath, options.filedata, options.filename
	if path ~= nil then
		if text(path, 1) == "" then error("filepath must be non-empty", 2) end
		if data ~= nil then error("cannot provide both filepath and filedata", 2) end
		path = E.check_path(path, false)
	elseif data == nil then
		error("either filepath or filedata must be provided", 2)
	elseif name == nil or name == "" then
		error("filename required", 2)
	else
		data = text(data, 1)
	end
	name = name and text(name, 1) or path:match("[^/]*$")
	if not accepted(name) then
		E.log(1, 'Server: file "' .. name .. '" has a name or a kind that clients do not accept')
		return false
	end
	if path and not is_file(path) then
		E.log(1, "Server: cannot read " .. path)
		return false
	end
	local ephemeral, to = E.get_flag(options, "ephemeral") or false, E.get_text(options, "to_player") or ""
	if E.loading and (to ~= "" or ephemeral) then
		E.log(1, "Server: adding ephemeral or player-specific media at startup is nonsense")
		return false
	end
	local old = E.dynamic_media[name]
	if E.has_media(name) and (ephemeral or old and old.ephemeral or data or (old and old.path or collected[name]) ~= path) then
		E.log(1, ('Server::dynamicAddMedia(): file "%s" already exists in media list'):format(name))
		return false
	end
	if ephemeral and path then
		-- The mod need not keep the file.
		local file = E.raw.open(path, "rb")
		data = file and file:read("*a")
		if file then file:close() end
	end
	if data and (data == "" or #data > LARGEST) then
		E.log(1, 'Server: file "' .. name .. '" is empty or too big')
		return false
	end
	digests[name], packed[name] = nil, nil
	local cached = E.get_flag(options, "client_cache")
	if cached == nil then cached = not ephemeral end
	local media = { path = path, data = data, to = to, ephemeral = ephemeral, cached = cached, silent = ephemeral or to ~= "" }
	E.dynamic_media[name] = media
	if name:match("%.[tpm][ro]$") then E.forget_translations() end
	if not E.loading then E.push_media(name, media, callback) end
	return true
end
-- A file that was only for those who played at the time.
function E.forget_media(name) E.dynamic_media[name], digests[name], packed[name] = nil, nil, nil end
