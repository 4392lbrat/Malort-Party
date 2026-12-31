extends RefCounted
## Malort minigames' briefing-screen data. The ids, scene paths, names, taglines and whitelist
## entries live in overrides/autoloads/globals.gd (they are const tables there); this adds the
## matching Intermission_IconResource entries (icon, briefing text, controls) to the intermission
## manager when it enters the tree, because those are wired into the game's intermission scene.
##
## Text is plain English: tr() returns unknown keys unchanged.
## Control icons are InputIconMapping.InputAction values: 0 = mouse left, 17 = controller south.

const MINIGAMES: Dictionary = {
	"SteadyPour": {
		"icon": "res://malort/minigames/steady_pour/icon.png",
		"brief": "Hold to pour, let go to stop. One pour per round.\n\nFill your glass closest to the percentage shown, without spilling. There is no line, and the foam doesn't count.\nThe tap speeds up the longer you hold, and keeps dripping for a moment after you let go.",
		"controls": [["POUR (HOLD)", 0, 17]],
	},
	"SlideTheGlass": {
		"icon": "res://malort/minigames/slide_the_glass/icon.png",
		"brief": "Hold to wind up, let go to slide your glass down the bar.\n\nThe further the arm goes back, the harder the throw. Shaking means nearly full. Hold too long and you let go anyway.\nGet it as far as you can without going over the edge. Shortest slide gets shot by the barkeep, and a smashed glass counts as no slide at all.\nEveryone left slides again until one bartender is standing. Wet bars slide farther, sticky bars stop short.",
		"controls": [["WIND UP (HOLD), RELEASE TO SLIDE", 0, 17]],
	},
	"Firewater": {
		"icon": "res://malort/minigames/firewater/icon.png",
		"brief": "Vodka and matches fall from the sky: mind the shadows. Run over one to grab it, then throw it. Empty-handed, push: they drop what they carry. Last one standing.\n\nA bottle soaks the floor and anyone it hits. A match lights anything wet.\nFire singes you if you're dry, and burns you if you're wet.",
		"controls": [["MOVE", 6, 13], ["THROW / PUSH", 0, 17]],
	},
	"ShotRoulette": {
		"icon": "res://malort/minigames/shot_roulette/icon.png",
		"brief": "Watch the barkeep pour the Malort into one shot. He covers them all and shuffles them.\n\nPick a shot and lock it in before time runs out. Several players can pick the same shot.\nPick the Malort and you have to drink it. Nobody picks it? The barkeep drinks it himself.\nThe shuffle gets faster every round.",
		"controls": [["PICK A SHOT", 6, 13], ["LOCK IN", 0, 17]],
	},
	"Bootlegging": {
		"icon": "res://malort/minigames/bootlegging/icon.png",
		"brief": "Run the whiskey up the alley to the getaway truck before dawn.\n\nWhile the fed on the tower has his back turned, sneak, and walk over bottles to grab them. Every bottle slows you down.\nWhen his searchlight comes on, FREEZE. Move and he shoots you dead.\nShove someone while the light is on and their death is yours. Watch for a shove coming and BRACE: it bounces off and the shover goes flying instead.\nEvery bottle you get onto the truck is a point. First there gets one more.",
		"controls": [["SNEAK", 6, 13], ["SHOVE", 0, 17], ["BRACE", 1, 16]],
	},
	"MashTun": {
		"icon": "res://malort/minigames/mash_tun/icon.png",
		"brief": "Down in the fermenting vat. The crew stands on casks, crates and rafts floating on the mash, and the foreman keeps opening the valves.\n\nHop from float to float and shove the others into the mash. Three on one float and it goes under.\nEvery surge the mash rises and a few floats sink for good.\nYou have three lives, and going into the mash costs one. Hop next to anything floating to climb out: take more than three seconds and that's another life gone.\nLose your last one and you drown, and it's a kill for whoever shoved you. Last one standing wins.",
		"controls": [["MOVE", 6, 13], ["SHOVE", 0, 17], ["HOP / CLIMB OUT", 1, 16]],
	},
}


static func install_briefings(manager: Node) -> void:
	var resources: Array = manager.minigame_icon_resource_array
	for key in MINIGAMES:
		var id: int = Globals.MinigameIdentifier[key]
		if resources.any(func(r) -> bool: return r.identifier == id):
			continue  # the array can be shared between instances of the intermission scene
		var info: Dictionary = MINIGAMES[key]
		var res := Intermission_IconResource.new()
		res.identifier = id
		res.icon_texture = load(info.icon)
		res.brief_instructions_content_pages.append(info.brief)
		res.brief_instructions_header_pages.append("LOC_IM_BRIEFING")
		for control in info.controls:
			var data := IntermissionControlInputLabelData.new()
			data.control_text = control[0]
			data.keyboard_icons.append(control[1])
			data.controller_icons.append(control[2])
			res.controls_data.append(data)
		resources.append(res)
