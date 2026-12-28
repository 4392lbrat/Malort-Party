extends "res://modules/state_machine/State.gd"
## Finish state for Malort minigames: black out and report the round as finished
## (the session controller then loads the next round or ends the minigame).


func enter(_msg: Dictionary = {}) -> void:
	state_time = 0.0
	owner.minigame_overlay.set_screens_visibility(false)
	owner.minigame_overlay.set_background(true, Color.BLACK)
	owner.minigame_finished.emit(multiplayer.get_unique_id())
