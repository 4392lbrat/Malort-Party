extends "res://minigames/intermission_new/components/intermission_game_picker.gd"
## Script extension of the game's minigame picker (installed by malort.gd with take_over_path,
## so the game's intermission scene instantiates this instead; no game code is copied).
##
## The picker grid shows only the first 15 entries of a shuffled list of every whitelisted
## minigame. With our minigames added there are more than 15, so the next game, the last game
## or another playlist game could fall off the grid. Swap those into the shown range instead.

const SHOWN_ICONS: int = 15


@rpc("authority", "call_local", "reliable")
func setup_icons_from_data_rpc(
	minigame_picker_data: Array[Dictionary],
	_last_minigame_identifier: Globals.MinigameIdentifier,
	_next_minigame_identifier: Globals.MinigameIdentifier,
	random_active_index_icon_index: int
):
	var data := minigame_picker_data
	if data.size() > SHOWN_ICONS:
		var active_entry: Dictionary = data[random_active_index_icon_index] if random_active_index_icon_index < data.size() else {}
		var priority := func(d: Dictionary) -> int:
			if d._minigame_identifier == _next_minigame_identifier:
				return 2
			if d._minigame_identifier == _last_minigame_identifier or d._is_in_playlist:
				return 1
			return 0
		# Every peer gets the same data, so this deterministic swap gives everyone the same grid.
		for i in range(SHOWN_ICONS, data.size()):
			var p: int = priority.call(data[i])
			if p == 0:
				continue
			var weakest := -1
			for j in SHOWN_ICONS:
				if priority.call(data[j]) < p and (weakest < 0 or priority.call(data[j]) < priority.call(data[weakest])):
					weakest = j
			if weakest >= 0:
				var swap: Dictionary = data[weakest]
				data[weakest] = data[i]
				data[i] = swap
		if not active_entry.is_empty():
			random_active_index_icon_index = data.find(active_entry)
		if random_active_index_icon_index < 0 or random_active_index_icon_index >= SHOWN_ICONS:
			random_active_index_icon_index = 0
	super(data, _last_minigame_identifier, _next_minigame_identifier, random_active_index_icon_index)
