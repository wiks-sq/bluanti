-- What the server keeps in SQLite besides the map: accounts, players and the storage of mods, in Luanti's own layout.
local E, core = ...
local ffi, text = E.ffi, E.text
local char, floor = string.char, math.floor

local stores = {}
local FILES = {
	auth = { setting = "auth_backend", old = "auth.txt", schema = [[
CREATE TABLE IF NOT EXISTS `auth` (`id` INTEGER PRIMARY KEY AUTOINCREMENT,`name` TEXT UNIQUE NOT NULL,`password` TEXT NOT NULL,`last_login` INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS `user_privileges` (`id` INTEGER,`privilege` TEXT,PRIMARY KEY (id, privilege), CONSTRAINT fk_id FOREIGN KEY (id) REFERENCES auth (id) ON DELETE CASCADE);
PRAGMA foreign_keys = on;]] },
	players = { setting = "player_backend", old = "players", schema = [[
CREATE TABLE IF NOT EXISTS `player` (`name` TEXT NOT NULL,`pitch` NUMERIC NOT NULL,`yaw` NUMERIC NOT NULL,`posX` NUMERIC NOT NULL,`posY` NUMERIC NOT NULL,`posZ` NUMERIC NOT NULL,`hp` INT NOT NULL,`breath` INT NOT NULL,`creation_date` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,`modification_date` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,PRIMARY KEY (`name`));
CREATE TABLE IF NOT EXISTS `player_metadata` (`player` TEXT NOT NULL,`metadata` TEXT NOT NULL,`value` TEXT NOT NULL,PRIMARY KEY(`player`, `metadata`),FOREIGN KEY (`player`) REFERENCES player (`name`) ON DELETE CASCADE );
CREATE TABLE IF NOT EXISTS `player_inventories` (`player` TEXT NOT NULL,`inv_id` INT NOT NULL,`inv_width` INT NOT NULL,`inv_name` TEXT NOT NULL DEFAULT '',`inv_size` INT NOT NULL,PRIMARY KEY(player, inv_id),FOREIGN KEY (`player`) REFERENCES player (`name`) ON DELETE CASCADE );
CREATE TABLE IF NOT EXISTS `player_inventory_items` (`player` TEXT NOT NULL,`inv_id` INT NOT NULL,`slot_id` INT NOT NULL,`item` TEXT NOT NULL DEFAULT '',PRIMARY KEY(player, inv_id, slot_id),FOREIGN KEY (`player`) REFERENCES player (`name`) ON DELETE CASCADE );
PRAGMA foreign_keys = on;]] },
	mod_storage = { setting = "mod_storage_backend", old = "mod_storage", schema = [[
CREATE TABLE IF NOT EXISTS `entries` (`modname` TEXT NOT NULL,`key` BLOB NOT NULL,`value` BLOB NOT NULL,PRIMARY KEY (`modname`, `key`));]] },
}

local function exists(path)
	local file = E.raw.open(path, "r")
	if file then file:close() end
	return file ~= nil
end

-- Worlds that keep these things elsewhere are refused rather than opened without them.
local function open(name)
	local about = FILES[name]
	local conf = E.world .. "/world.mt"
	local world = E.globals_settings(conf)
	local kind = world:get(about.setting) or "files"
	if kind ~= "sqlite3" then
		if kind ~= "files" or exists(E.world .. "/" .. about.old) then
			error(("%s: %s = %s is not supported. Convert the world with Luanti's --migrate-%s sqlite3 first."):format(
				conf, about.setting, kind, name:gsub("_", "-")), 0)
		end
		world:set(about.setting, "sqlite3")
		if not world:write() then error("cannot write " .. conf, 0) end
	end
	local path = E.world .. "/" .. name .. ".sqlite"
	local store = E.bl_sql_open(E.engine, path, #path, about.schema, #about.schema)
	if store == 0 then error(E.answer(0), 0) end
	stores[name] = store
	return store
end

local function u32(n) return char(n % 256, floor(n / 256) % 256, floor(n / 65536) % 256, floor(n / 16777216)) end
-- Marks text that SQL is to keep as a blob.
local function blob(s) return { s } end
local parts = {}
-- Runs a statement. SELECT returns all values of all rows in one list, others the number of rows they changed.
local function sql(name, statement, ...)
	local n = select("#", ...)
	for i = 1, n do
		local v = select(i, ...)
		local kind = "t"
		if type(v) == "table" then
			kind, v = "b", v[1]
		elseif type(v) == "number" then
			if v == floor(v) and v > -9e15 and v < 9e15 then kind, v = "i", ("%d"):format(v) else kind, v = "f", ("%.17g"):format(v) end
		end
		parts[3 * i - 2], parts[3 * i - 1], parts[3 * i] = kind, u32(#v), v
	end
	local args = table.concat(parts, "", 1, 3 * n)
	local got = E.bl_sql(E.engine, stores[name] or open(name), statement, #statement, args, #args)
	local data = E.answer(0)
	if got < 0 then error(data, 0) end
	local out, at, count = {}, 1, 0
	while at <= #data do
		local kind, a, b, c, d = data:byte(at, at + 4)
		local size = a + b * 256 + c * 65536 + d * 16777216
		local v = data:sub(at + 5, at + 4 + size)
		if kind == 105 or kind == 102 then v = tonumber(v) elseif kind == 110 then v = false end
		count = count + 1
		out[count] = v
		at = at + 5 + size
	end
	return out
end
E.sql, E.sql_blob = sql, blob

-- All or nothing.
local function together(name, f)
	sql(name, "BEGIN IMMEDIATE")
	local ok, problem = pcall(f)
	sql(name, ok and "COMMIT" or "ROLLBACK")
	if not ok then error(problem, 0) end
end
E.sql_together = together

-- Accounts -----------------------------------------------------------------------------------------------------------

-- Builtin takes this table away from mods.
local auth = {}
core.auth = auth
function auth.read(name)
	name = text(name, 1)
	local row = sql("auth", "SELECT id, name, password, last_login FROM auth WHERE name = ?", name)
	if #row == 0 then return nil end
	local privileges = {}
	for _, p in ipairs(sql("auth", "SELECT privilege FROM user_privileges WHERE id = ?", row[1])) do privileges[p] = true end
	return { id = row[1], name = row[2], password = row[3], privileges = privileges, last_login = row[4] }
end
local function write_privileges(id, privileges)
	sql("auth", "DELETE FROM user_privileges WHERE id = ?", id)
	for name in pairs(privileges) do
		sql("auth", "INSERT OR IGNORE INTO user_privileges (id, privilege) VALUES (?, ?)", id, text(name, 1))
	end
end
local function entry_of(t, with_id)
	if type(t) ~= "table" then error("bad argument #1 (table expected, got " .. type(t) .. ")", 3) end
	local whole = type(t.name) == "string" and type(t.password) == "string" and type(t.privileges) == "table"
		and type(t.last_login) == "number" and (not with_id or type(t.id) == "number")
	return whole
end
function auth.save(t)
	if not entry_of(t, true) then return false end
	together("auth", function()
		sql("auth", "UPDATE auth set name = ?, password = ?, last_login = ? WHERE id = ?", t.name, t.password, t.last_login, t.id)
		write_privileges(t.id, t.privileges)
	end)
	return true
end
function auth.create(t)
	if not entry_of(t) then return false end
	together("auth", function()
		sql("auth", "INSERT INTO auth (name, password, last_login) VALUES (?, ?, ?)", t.name, t.password, t.last_login)
		write_privileges(sql("auth", "SELECT id FROM auth WHERE name = ?", t.name)[1], t.privileges)
	end)
	return auth.read(t.name)
end
function auth.delete(name)
	name = text(name, 1)
	local id = sql("auth", "SELECT id FROM auth WHERE name = ?", name)[1]
	if not id then return false end
	together("auth", function()
		sql("auth", "DELETE FROM user_privileges WHERE id = ?", id)
		sql("auth", "DELETE FROM auth WHERE id = ?", id)
	end)
	return true
end
function auth.list_names() return sql("auth", "SELECT name FROM auth ORDER BY name DESC") end
function auth.reload() end

-- Text that a mod keeps between runs ---------------------------------------------------------------------------------

local storage, saved = {}, {}
E.storage = storage
local changed = {}
local storage_meta = E.metadata_class("StorageRef", function(o) return storage[o._ref] end, function(o) changed[o._ref] = true end)
function core.get_mod_storage(name)
	if not E.loading then error("get_mod_storage can only be called at load time", 2) end
	if not storage[name] then
		local rows, fields, old = sql("mod_storage", "SELECT `key`, `value` FROM `entries` WHERE `modname` = ?", name), {}, {}
		for i = 1, #rows, 2 do fields[rows[i]], old[rows[i]] = rows[i + 1], rows[i + 1] end
		storage[name], saved[name] = fields, old
	end
	return setmetatable({ _ref = name }, storage_meta)
end
function E.save_storage()
	if not next(changed) then return end
	together("mod_storage", function()
		for name in pairs(changed) do
			local new, old = storage[name], saved[name]
			for key, value in pairs(new) do
				if old[key] ~= value then
					sql("mod_storage", "REPLACE INTO `entries` (`modname`, `key`, `value`) VALUES (?, ?, ?)", name, blob(key), blob(value))
				end
			end
			for key in pairs(old) do
				if new[key] == nil then sql("mod_storage", "DELETE FROM `entries` WHERE `modname` = ? AND `key` = ?", name, blob(key)) end
			end
		end
	end)
	for name in pairs(changed) do
		saved[name] = {}
		for key, value in pairs(storage[name]) do saved[name][key] = value end
	end
	changed = {}
end
