-- Players who are in the game.
local E, core = ...
local text = E.text

local by_name = {}
E.players = by_name

function core.get_connected_players()
	local out = {}
	for _, player in pairs(by_name) do out[#out + 1] = player end
	return out
end
function core.get_player_by_name(name) return by_name[text(name, 1)] end
