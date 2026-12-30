-- Files that clients download: textures, sounds, models, translations.
local E, core = ...
local text = E.text

-- Files that mods add while the server starts or runs, by name: { path = ... } or { data = ... }.
E.dynamic_media = {}

local function is_file(path)
	local file = E.raw.open(path, "rb")
	if not file then return false end
	-- Folders open too, but reading them is an error.
	local _, problem = file:read(1)
	file:close()
	return problem == nil
end

local KINDS = {}
for ending in ("png jpg tga ogg x b3d obj gltf glb tr po mo ttf woff"):gmatch("%S+") do KINDS[ending] = true end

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
	if not name:match("^[%w_.%-]+$") or not KINDS[(name:match("%.([^.]*)$") or ""):lower()] then
		E.log(1, 'Server: file "' .. name .. '" has a name or a kind that clients do not accept')
		return false
	end
	if path and not is_file(path) then
		E.log(1, "Server: cannot read " .. path)
		return false
	end
	if E.dynamic_media[name] and not options.ephemeral then
		E.log(2, 'Server: file "' .. name .. '" is replaced')
	end
	E.dynamic_media[name] = { path = path, data = data, to = options.to_player, ephemeral = options.ephemeral and true or false }
	return true
end
