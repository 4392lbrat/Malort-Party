extends "res://minigames/intermission_new/components/intermission_briefing_screen.gd"
## Script extension of the game's briefing screen (installed by malort.gd with take_over_path).
##
## 1. Adds a DRINKING page after the game's own pages (CONTROLS, BRIEFING), drawn by the game's own
##    pager, so the house rules sit on the CRT with everything else instead of over it.
## 2. Fixes a base-game soft-lock: players_ready is filled when the briefing opens, keyed by network
##    id, and nothing removes a player who disconnects while it's up. Their false entry then stops
##    check_all_ready() for good, even after they reconnect (with a new id). The game calls
##    update_player_data_rpc on every disconnect and mid-session (re)join, so resync there.
## 3. Fixes the right arrow turning two pages: the game connects its pressed signal to
##    page_right_pressed directly and through its ButtonClass (which relays pressed as is_pressed).
##    With the game's two pages that was hidden; with DRINKING a click skipped to the last page.
## 4. Scrolls a page whose text runs past its box: it rolls down a line at a time after a pause and
##    goes back to the top, and up/down scroll it by hand. The page number shows "MORE v" meanwhile.
##    Each screen scrolls on its own (nothing is sent over the network).

const DRINKING_HEADER := "DRINKING"
const SCROLL_FIRST_S := 5.0  # a long page sits at the top this long before it starts rolling
const SCROLL_STEP_S := 1.0  # then one line every this often
const SCROLL_HOLD_S := 4.0  # at the bottom, and after a scroll by hand

var _malort_minigame: int = -1  # the minigame being briefed (-1 = none yet)
var _box_h: float = 0.0  # the text box's height, before any text stretched it
var _scroll: int = 0  # lines scrolled off the top
var _scroll_max: int = 0  # 0 = the page fits
var _scroll_wait: float = 0.0
var _scroll_text: String = ""  # the page the scroll belongs to
var _page_text: String = ""  # the game's page number text


func _ready() -> void:
	super()
	_box_h = label_brief_content.size.y
	if button_page_right.pressed.is_connected(page_right_pressed):
		button_page_right.pressed.disconnect(page_right_pressed)


func set_briefing_screen_info(minigame_identifier: Globals.MinigameIdentifier):
	_malort_minigame = minigame_identifier
	await super(minigame_identifier)
	add_drinking_page()


## (Re)builds the DRINKING page from the director. Called after the game fills its pages, and again
## by the director when the host's house rules arrive (a client can get them after the first briefing).
func add_drinking_page() -> void:
	var malort := get_node_or_null("/root/Malort")
	if malort == null or _malort_minigame < 0 or active_pages_headers.is_empty():
		return
	var at := active_pages_headers.find(DRINKING_HEADER)
	if at >= 0:
		active_pages_headers.remove_at(at)
		active_pages_content.remove_at(at)
	var text: String = malort.drinking.briefing_text(_malort_minigame)
	if text != "":
		active_pages_headers.append(DRINKING_HEADER)
		active_pages_content.append(text)
	active_num_of_total_pages = active_pages_content.size()
	active_page_index = clampi(active_page_index, 0, active_num_of_total_pages - 1)
	update_page_number_visuals()
	update_page_content()


func has_drinking_page() -> bool:
	return active_pages_headers.has(DRINKING_HEADER)


@rpc("any_peer", "call_local", "reliable")
func update_player_data_rpc(player_scores: Dictionary):
	super(player_scores)
	if not multiplayer.is_server() or players_ready.is_empty():
		return  # empty: no briefing in progress (it's rebuilt when the next one opens)
	var present := PlayerManager.player_presences
	for id in players_ready.keys():
		if not present.has(id):
			players_ready.erase(id)
	for id in present:
		if not players_ready.has(id):
			players_ready[id] = false
	# Someone left and everyone still here is ready: start, as the game would have.
	if present.size() >= 2 or Globals.allow_singleplayer:
		check_all_ready()


# --- Scrolling long pages ------------------------------------------------------

func update_page_content():
	super()
	var text := label_brief_content.text if label_brief_content.visible else ""
	if text != _scroll_text:
		_scroll_text = text
		_scroll = 0
		_scroll_wait = SCROLL_FIRST_S
	_fit_page()


func update_page_number_visuals():
	super()
	_page_text = label_page_number.text
	_show_more()


## Shows as many lines as the box holds, from _scroll on.
func _fit_page() -> void:
	var l: Label = label_brief_content
	l.max_lines_visible = -1
	l.lines_skipped = 0
	_scroll_max = 0
	if l.visible and _box_h > 0.0:
		var line_h: float = l.get_line_height() + l.get_theme_constant("line_spacing")
		var fit := maxi(1, int(_box_h / line_h))
		_scroll_max = maxi(0, l.get_line_count() - fit)
		if _scroll_max > 0:
			l.max_lines_visible = fit
	scroll_to(_scroll)


func scroll_to(line: int) -> void:
	_scroll = clampi(line, 0, _scroll_max)
	label_brief_content.lines_skipped = _scroll
	_show_more()


func can_scroll() -> bool:
	return _scroll_max > 0


func _show_more() -> void:
	if _scroll_max == 0 or _page_text == "":
		label_page_number.text = _page_text
	else:
		label_page_number.text = _page_text + ("  MORE v" if _scroll < _scroll_max else "  ^")


func _process(delta: float) -> void:
	if not active or _scroll_max == 0 or not GameManager.game_focused or PauseMenu.active:
		return
	var step := _scroll_input()
	if step != 0:
		scroll_to(_scroll + step)
		_scroll_wait = SCROLL_HOLD_S
		return
	_scroll_wait -= delta
	if _scroll_wait > 0.0:
		return
	if _scroll >= _scroll_max:
		scroll_to(0)
		_scroll_wait = SCROLL_FIRST_S
	else:
		scroll_to(_scroll + 1)
		_scroll_wait = SCROLL_HOLD_S if _scroll >= _scroll_max else SCROLL_STEP_S


## -1 up, 1 down, 0 none. Local play: any connected pad or keyboard.
func _scroll_input() -> int:
	var step := 0
	if GameManager.local_game:
		for presence in PlayerManager.player_presences.values():
			if not presence.local_controller_connected:
				continue
			if MultiplayerInput.is_action_just_pressed(presence.device_id, "up"):
				step = -1
			elif MultiplayerInput.is_action_just_pressed(presence.device_id, "down"):
				step = 1
	elif Input.is_action_just_pressed("up"):
		step = -1
	elif Input.is_action_just_pressed("down"):
		step = 1
	return step
