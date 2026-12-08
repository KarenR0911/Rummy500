extends Control
## ui/screens/table/table_controller.gd
## Mesa de juego para modo local (hotseat) y modo multijugador LAN.
## En modo local usa LocalMatchService directamente.
## En modo LAN:
## - El Host ejecuta LocalMatchService, procesa sus jugadas y las reenviadas por el servidor
##   (CMD_FORWARD) y publica las vistas privadas (to_view) vía HOST_PUSH_STATE.
## - Los Invitados envían CMD_* al servidor y renderizan únicamente su vista privada
##   (STATE_PATCH / STATE_SNAPSHOT).

const MELD_VIEW_SCENE := preload("res://ui/components/meld_view.tscn")
const MODAL_SCENE := preload("res://ui/components/modal.tscn")
const DOMAIN_SEATS_THEME: Theme = preload("res://skins/domain/theme_seatsBar.tres")

@onready var bg: TextureRect = %Bg
@onready var round_label: Label = %RoundLabel
@onready var turn_label: Label = %TurnLabel
@onready var deck_label: Label = %DeckLabel
@onready var discard_button: Button = %DiscardButton
@onready var draw_button: Button = %DrawButton
@onready var take_button: Button = %TakeButton
@onready var seats_bar: HBoxContainer = %SeatsBar
@onready var center_piles_view: CenterPilesView = %CenterPilesView
@onready var table_scroll: ScrollContainer = %TableScroll
@onready var table_melds: HBoxContainer = %TableMelds
@onready var message_label: Label = %MessageLabel
@onready var hand_view: HandView = %HandView
@onready var play_button: Button = %PlayButton
@onready var extend_button: Button = %ExtendButton
@onready var discard_card_button: Button = %DiscardCardButton
@onready var clear_button: Button = %ClearButton
@onready var next_round_button: Button = %NextRoundButton
@onready var menu_button: Button = %MenuButton

var service: LocalMatchService = null
var _selected_meld_id: StringName = &""
var _meld_views: Dictionary = {}
var _last_message: String = ""
## Aviso de compra: se le muestra al jugador al que le toca decidir si compra el descarte.
var _purchase_modal = null # Instancia de ui/components/modal.tscn (sin tipo: Modal no declara class_name)
var _purchase_prompt_for: int = -1

# Estado de red LAN
var _is_network: bool = false
var _is_network_host: bool = false
var _local_seat_id: int = -1
var _remote_view: Dictionary = {}


func _ready() -> void:
	theme = SkinManager.skin.theme
	bg.texture = SkinManager.skin.bg_table
	AudioManager.play(SkinManager.skin.music_lobby)

	draw_button.pressed.connect(_on_draw)
	take_button.pressed.connect(_on_take_discard)
	discard_button.pressed.connect(_on_take_discard)
	center_piles_view.draw_pile_clicked.connect(_on_draw)
	center_piles_view.discard_pile_clicked.connect(_on_take_discard)
	play_button.pressed.connect(_on_play_melds)
	extend_button.pressed.connect(_on_extend_meld)
	discard_card_button.pressed.connect(_on_discard_card)
	clear_button.pressed.connect(_on_clear_selection)
	next_round_button.pressed.connect(_on_next_round)
	menu_button.pressed.connect(_on_back_to_menu)
	hand_view.selection_changed.connect(func(_ids): _refresh_buttons())

	# CONNECT_DEFERRED: el Modal se oculta justo después de emitir la señal; así, si al
	# responder se le pregunta al siguiente jugador, su aviso no queda oculto por el anterior.
	_purchase_modal = MODAL_SCENE.instantiate()
	add_child(_purchase_modal)
	_purchase_modal.confirmed.connect(_on_buy_discard, CONNECT_DEFERRED)
	_purchase_modal.cancelled.connect(_on_pass_purchase, CONNECT_DEFERRED)

	_is_network = NetworkManager != null and NetworkManager.is_network_match
	if _is_network:
		_setup_network_match()
	else:
		_setup_local_match()


func _setup_local_match() -> void:
	service = LocalMatchService.new()
	var player_count := clampi(GameConfig.local_player_count, 2, 11)
	if service.new_match(player_count, GameConfig.local_player_names) == null:
		message_label.text = "No se pudo crear la partida local."
		return
	refresh()


func _setup_network_match() -> void:
	_is_network_host = NetworkManager.is_host
	_local_seat_id = NetworkManager.local_seat_id

	NetworkManager.state_patch_received.connect(_on_network_state_patch)
	NetworkManager.state_snapshot_received.connect(_on_network_state_snapshot)
	NetworkManager.server_error.connect(_on_network_error)
	NetworkManager.room_state_received.connect(_on_network_room_state)
	NetworkManager.disconnected.connect(_on_network_disconnected)

	if _is_network_host:
		NetworkManager.command_forwarded.connect(_on_network_command_forwarded)
		service = LocalMatchService.new()
		var ordered_names := _ordered_seat_names(NetworkManager.seat_map)
		var count := ordered_names.size()
		if count < 2 or service.new_match(count, ordered_names, NetworkManager.match_seed) == null:
			message_label.text = "No se pudo inicializar la partida LAN."
			return
		_broadcast_host_state([], 0)
		refresh()
	else:
		service = null
		if not NetworkManager.latest_view.is_empty():
			_remote_view = NetworkManager.latest_view.duplicate(true)
			refresh()
		else:
			message_label.text = "Esperando reparto inicial del anfitrión..."
			_set_all_action_buttons_disabled()
			call_deferred("_request_initial_snapshot_if_empty")


func _request_initial_snapshot_if_empty() -> void:
	await get_tree().create_timer(0.6).timeout
	if is_inside_tree() and _is_network and not _is_network_host and _remote_view.is_empty():
		NetworkManager.request_snapshot()


func _ordered_seat_names(seat_map: Array) -> Array[String]:
	var pairs: Array[Dictionary] = []
	for raw in seat_map:
		if raw is Dictionary:
			pairs.append(raw)
	pairs.sort_custom(func(a, b): return int(a.get("seat_id", 0)) < int(b.get("seat_id", 0)))
	var names: Array[String] = []
	for item in pairs:
		names.append(str(item.get("name", "Jugador")))
	return names


func _current_view() -> Dictionary:
	if _is_network:
		if _is_network_host:
			return service.view(_local_seat_id) if service != null and service.state != null else {}
		return _remote_view
	if service == null or service.state == null:
		return {}
	var viewer_id := service.purchase_player_id() if service.purchase_pending() else service.current_player_id()
	return service.view(viewer_id)


func _viewer_id_from(view: Dictionary) -> int:
	if _is_network:
		return _local_seat_id
	return int(view.get("viewer_id", service.current_player_id() if service != null else -1))


func _phase_from(view: Dictionary) -> StringName:
	var round_data: Dictionary = view.get("round", {})
	return StringName(str(round_data.get("phase", "")))


func _is_round_over(view: Dictionary) -> bool:
	return _phase_from(view) == RoundState.PHASE_ROUND_END


func _is_match_over(view: Dictionary) -> bool:
	return StringName(str(view.get("status", ""))) == MatchState.STATUS_FINISHED or int(view.get("winner_id", -1)) != -1


func _purchase_player_id_from(view: Dictionary) -> int:
	if _phase_from(view) != RoundState.PHASE_PURCHASE:
		return -1
	var round_data: Dictionary = view.get("round", {})
	return int(round_data.get("purchase_player_id", -1))


func _is_local_turn(view: Dictionary) -> bool:
	if not _is_network:
		return true
	var round_data: Dictionary = view.get("round", {})
	return int(round_data.get("current_player_id", -1)) == _local_seat_id


func _player_name_by_id(view: Dictionary, pid: int) -> String:
	var p := _player_by_id(view, pid)
	return str(p.get("name", "?"))


func refresh() -> void:
	var view := _current_view()
	if view.is_empty():
		_set_all_action_buttons_disabled()
		return

	var viewer_id := _viewer_id_from(view)
	var round_data: Dictionary = view.get("round", {})
	var current_id := int(round_data.get("current_player_id", -1))
	var phase := _phase_from(view)
	var current_name := _player_name_by_id(view, current_id)
	var round_number := int(round_data.get("number", 1))
	var purchase_id := _purchase_player_id_from(view)
	var round_over := _is_round_over(view)
	var match_over := _is_match_over(view)
	var is_my_turn := _is_local_turn(view)

	var draw_count := int(round_data.get("draw_count", 0))
	var discard_count := int(round_data.get("discard_count", 0))
	var top_discard: Dictionary = round_data.get("top_discard", {}) if round_data.get("top_discard", {}) is Dictionary else {}
	var can_draw_phase := phase == RoundState.PHASE_DRAW and not round_over and not match_over and is_my_turn
	var can_draw_deck := can_draw_phase and (draw_count > 0 or discard_count > 1)
	var can_take_discard := can_draw_phase and not top_discard.is_empty()

	round_label.text = "RONDA %d" % round_number
	turn_label.text = "TURNO: %s" % current_name
	if _is_network and is_my_turn and not match_over and not round_over:
		turn_label.text += " (TÚ)"
	if purchase_id != -1:
		turn_label.text += " · COMPRA: %s" % _player_name_by_id(view, purchase_id)
	deck_label.text = "MAZO: %d" % draw_count
	discard_button.text = "DESCARTE: %s" % (str(top_discard.get("short_label", "—")) if not top_discard.is_empty() else "—")

	center_piles_view.render(draw_count, discard_count, top_discard, can_draw_deck, can_take_discard)
	_refresh_seats(view, current_id)
	_refresh_table(view, current_id)
	_refresh_hand(view, viewer_id)
	_refresh_buttons()
	_refresh_purchase_prompt(view, top_discard)
	_refresh_message(view)


func _set_all_action_buttons_disabled() -> void:
	draw_button.disabled = true
	take_button.disabled = true
	discard_button.disabled = true
	play_button.disabled = true
	extend_button.disabled = true
	discard_card_button.disabled = true
	clear_button.disabled = true
	next_round_button.visible = false


func _refresh_seats(view: Dictionary, current_id: int) -> void:
	for child in seats_bar.get_children():
		child.queue_free()

	for raw_player in view.get("players", []):
		if not (raw_player is Dictionary):
			continue

		var player: Dictionary = raw_player
		var pid := int(player.get("id", -1))
		var label := Label.new()
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

		var marker := "▶ " if pid == current_id else ""
		var state_text := " (eliminado)" if bool(player.get("eliminated", false)) else ""
		if _is_network and not bool(player.get("connected", true)):
			state_text += " (desc.)"
		var role_text := ""

		if pid == int(view.get("mano_id", -1)):
			role_text = " [Mano]"
		elif pid == int(view.get("porra_id", -1)):
			role_text = " [Porra]"

		var me_tag := " (tú)" if (_is_network and pid == _local_seat_id) else ""
		label.text = "%s%s%s%s\n%d cartas · %d pts%s" % [
			marker,
			str(player.get("name", "?")),
			me_tag,
			role_text,
			int(player.get("hand_size", 0)),
			int(player.get("score", 0)),
			state_text,
		]

		# Fuente exclusiva de Domain of Fire
		if SkinManager.skin.id == &"domain":
			label.add_theme_font_override("font", DOMAIN_SEATS_THEME.default_font)
			label.add_theme_font_size_override("font_size", 8)
			var player_font: Font = null

			if DOMAIN_SEATS_THEME.has_font("font", "Label"):
				player_font = DOMAIN_SEATS_THEME.get_font("font", "Label")
			elif DOMAIN_SEATS_THEME.default_font != null:
				player_font = DOMAIN_SEATS_THEME.default_font

			if player_font != null:
				label.add_theme_font_override("font", player_font)

		if pid == current_id:
			label.add_theme_color_override("font_color", SkinManager.skin.accent)

		seats_bar.add_child(label)


func _refresh_table(view: Dictionary, _current_id: int) -> void:
	for child in table_melds.get_children():
		child.queue_free()
	_meld_views.clear()
	if _selected_meld_id != &"":
		_selected_meld_id = &""

	var round_data: Dictionary = view.get("round", {})
	for raw_meld in round_data.get("table", []):
		if not (raw_meld is Dictionary):
			continue
		var meld_data: Dictionary = raw_meld
		var meld_id := StringName(str(meld_data.get("id", "")))
		var owner := _player_by_id(view, int(meld_data.get("owner_id", -1)))

		var box := VBoxContainer.new()
		box.custom_minimum_size = Vector2(230, 132)
		var title := Label.new()
		title.text = "%s · %s" % [
			str(owner.get("name", "?")),
			"trío" if str(meld_data.get("kind", "")) == "TRIO" else "seguidilla",
		]
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(title)

		var meld_view: MeldView = MELD_VIEW_SCENE.instantiate()
		meld_view.show_meld(meld_data)
		meld_view.meld_clicked.connect(_on_meld_clicked)
		box.add_child(meld_view)
		table_melds.add_child(box)
		_meld_views[meld_id] = meld_view

	if round_data.get("table", []).is_empty():
		var empty := Label.new()
		empty.text = "Todavía no hay jugadas en la mesa."
		empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		table_melds.add_child(empty)


func _refresh_hand(view: Dictionary, viewer_id: int) -> void:
	var current := _player_by_id(view, viewer_id)
	var hand: Array = current.get("hand", [])
	hand_view.show_hand(hand)


func _refresh_buttons() -> void:
	var view := _current_view()
	if view.is_empty():
		_set_all_action_buttons_disabled()
		return
	var phase := _phase_from(view)
	var round_over := _is_round_over(view)
	var match_over := _is_match_over(view)
	var is_my_turn := _is_local_turn(view)
	var can_draw := phase == RoundState.PHASE_DRAW and not round_over and not match_over and is_my_turn
	var can_action := phase == RoundState.PHASE_ACTION and not round_over and not match_over and is_my_turn
	var selected := hand_view.selected_ids()

	draw_button.disabled = not can_draw
	take_button.disabled = not can_draw
	discard_button.disabled = not can_draw
	play_button.disabled = not can_action or selected.is_empty()
	extend_button.disabled = not can_action or selected.is_empty() or _selected_meld_id == &""
	discard_card_button.disabled = not can_action or selected.size() != 1
	clear_button.disabled = selected.is_empty()
	next_round_button.visible = match_over or (round_over and (not _is_network or _is_network_host))
	next_round_button.text = "VOLVER AL LOBBY" if match_over else "SIGUIENTE RONDA"


func _refresh_message(view: Dictionary = {}) -> void:
	if view.is_empty():
		view = _current_view()
	if not _last_message.is_empty():
		message_label.text = _last_message
		return
	if view.is_empty():
		return
	var round_data: Dictionary = view.get("round", {})
	var current_name := _player_name_by_id(view, int(round_data.get("current_player_id", -1)))
	var purchase_id := _purchase_player_id_from(view)
	if _is_match_over(view):
		var winner := _player_by_id(view, int(view.get("winner_id", -1)))
		message_label.text = "Partida terminada. Ganador: %s" % str(winner.get("name", "?"))
	elif _is_round_over(view):
		if _is_network and not _is_network_host:
			message_label.text = "Ronda terminada. Esperando a que el anfitrión inicie la siguiente ronda."
		else:
			message_label.text = "Ronda terminada. Pulsa SIGUIENTE RONDA."
	elif purchase_id != -1:
		message_label.text = "%s robó del mazo. Esperando si %s compra el descarte." % [
			current_name,
			_player_name_by_id(view, purchase_id),
		]
	elif _is_network and not _is_local_turn(view):
		message_label.text = "Esperando jugada de %s..." % current_name
	else:
		message_label.text = "Selecciona cartas y usa los botones. Los tríos son de 3 y las seguidillas de 4."


## Muestra el aviso de compra al jugador al que le toca decidir (una sola vez por jugador).
func _refresh_purchase_prompt(view: Dictionary, top_discard: Dictionary) -> void:
	if _purchase_modal == null:
		return
	var asked_id := _purchase_player_id_from(view)
	if asked_id == -1 or (_is_network and asked_id != _local_seat_id):
		_purchase_prompt_for = -1
		_purchase_modal.hide()
		return
	if asked_id == _purchase_prompt_for and _purchase_modal.visible:
		return
	_purchase_prompt_for = asked_id
	var round_data: Dictionary = view.get("round", {})
	var current_name := _player_name_by_id(view, int(round_data.get("current_player_id", -1)))
	var asked_name := _player_name_by_id(view, asked_id)
	var card_label := str(top_discard.get("short_label", "la carta del descarte"))
	_purchase_modal.open_modal(
		"¿Comprar el descarte?",
		"%s, %s robó del mazo.\n¿Quieres comprar %s del descarte?\nSi la compras también recibes 1 carta de castigo del mazo." % [
			asked_name, current_name, card_label],
		"COMPRAR",
		"NO COMPRAR"
	)


# ============================================================================
# ACCIONES DE BOTONES (LOCAL, HOST LAN E INVITADO LAN)
# ============================================================================

func _actor_id_for_local_or_host() -> int:
	if _is_network:
		return _local_seat_id
	return service.current_player_id()


func _on_draw() -> void:
	_play_click_sfx()
	if _is_network and not _is_network_host:
		NetworkManager.send_game_command("CMD_DRAW", {})
		return
	_apply_host_or_local(service.draw(_actor_id_for_local_or_host()))


func _on_take_discard() -> void:
	_play_click_sfx()
	if _is_network and not _is_network_host:
		NetworkManager.send_game_command("CMD_TAKE_DISCARD", {})
		return
	_apply_host_or_local(service.take_discard(_actor_id_for_local_or_host()))


func _play_click_sfx() -> void:
	if AudioManager != null and SkinManager != null and SkinManager.skin != null:
		AudioManager.play_sfx(SkinManager.skin.sfx_click)


func _on_buy_discard() -> void:
	if _is_network and not _is_network_host:
		NetworkManager.send_game_command("CMD_BUY_DISCARD", {})
		return
	var buyer_id := _local_seat_id if _is_network else service.purchase_player_id()
	if buyer_id == -1:
		_last_message = "No hay una compra del descarte abierta."
		_refresh_message()
		return
	_apply_host_or_local(service.buy_discard(buyer_id))


func _on_pass_purchase() -> void:
	if _is_network and not _is_network_host:
		NetworkManager.send_game_command("CMD_PASS", {"reason": String(CommandPassTurn.REASON_DISCARD_REJECTED)})
		return
	var asked_id := _local_seat_id if _is_network else service.purchase_player_id()
	if asked_id == -1:
		return
	_apply_host_or_local(service.reject_discard(asked_id))


func _on_play_melds() -> void:
	var selected := hand_view.selected_ids()
	if selected.is_empty():
		_last_message = "Selecciona las cartas que forman tus jugadas."
		_refresh_message()
		return
	if _is_network and not _is_network_host:
		NetworkManager.send_game_command("CMD_MELD", {"card_ids": _stringify_ids(selected), "variant_index": 0})
		return
	_apply_host_or_local(service.play_melds(_actor_id_for_local_or_host(), selected))


func _on_extend_meld() -> void:
	if _selected_meld_id == &"":
		_last_message = "Primero haz clic en una jugada de la mesa."
		_refresh_message()
		return
	var selected := hand_view.selected_ids()
	if _is_network and not _is_network_host:
		NetworkManager.send_game_command("CMD_EXTEND", {
			"meld_id": String(_selected_meld_id),
			"card_ids": _stringify_ids(selected),
			"variant_index": 0,
		})
		return
	var player_id := _actor_id_for_local_or_host()
	if selected.size() == 1 and service.would_replace_joker(player_id, _selected_meld_id, selected[0]):
		_apply_host_or_local(service.replace_joker(player_id, _selected_meld_id, selected[0]))
		return
	_apply_host_or_local(service.extend_meld(player_id, _selected_meld_id, selected))


func _on_discard_card() -> void:
	var selected := hand_view.selected_ids()
	if selected.size() != 1:
		_last_message = "Selecciona exactamente una carta para descartar."
		_refresh_message()
		return
	if _is_network and not _is_network_host:
		NetworkManager.send_game_command("CMD_DISCARD", {"card_id": String(selected[0])})
		return
	_apply_host_or_local(service.discard(_actor_id_for_local_or_host(), selected[0]))


func _on_meld_clicked(meld_id: StringName) -> void:
	_selected_meld_id = meld_id
	for id in _meld_views:
		var view: MeldView = _meld_views[id]
		if view != null:
			view.set_selected(id == meld_id)
	_last_message = "Jugada seleccionada para pegar cartas."
	_refresh_buttons()
	_refresh_message()


func _on_clear_selection() -> void:
	hand_view.clear_selection()
	_last_message = ""
	_refresh_message()


func _on_next_round() -> void:
	var view := _current_view()
	if _is_match_over(view):
		_on_back_to_menu()
		return
	if _is_network and not _is_network_host:
		NetworkManager.send_game_command("CMD_NEXT_ROUND", {})
		return
	var events := service.start_next_round()
	_apply_host_or_local(events)


func _on_back_to_menu() -> void:
	if _is_network and NetworkManager != null:
		NetworkManager.leave_room()
		NetworkManager.close()
	get_tree().change_scene_to_file("res://ui/screens/menu/menu.tscn")


func _apply_host_or_local(events: Array) -> void:
	if _is_network and _is_network_host:
		var rejected := _find_rejected_event(events)
		if rejected.is_empty():
			_broadcast_host_state(events, 0)
	_handle_events(events)


# ============================================================================
# SINCRONIZACIÓN DE RED (HOST Y CLIENTES)
# ============================================================================

func _broadcast_host_state(events: Array, ack: int = 0) -> void:
	if service == null or service.state == null or NetworkManager == null:
		return
	var views: Dictionary = {}
	for entry in NetworkManager.seat_map:
		if not (entry is Dictionary):
			continue
		var pid := str(entry.get("player_id", ""))
		var sid := int(entry.get("seat_id", -1))
		if pid.is_empty() or sid <= 0:
			continue
		views[pid] = _json_safe(service.view(sid))
	NetworkManager.send_host_state(views, _json_safe(events), ack)


func _on_network_command_forwarded(payload: Dictionary) -> void:
	if not (_is_network and _is_network_host) or service == null or service.state == null:
		return

	var cmd := str(payload.get("command", ""))
	var sender_id := str(payload.get("sender_id", ""))
	var seat_id := int(payload.get("seat_id", -1))
	var ack := int(payload.get("ack", 0))
	var data: Dictionary = payload.get("data", {}) if payload.get("data", {}) is Dictionary else {}

	var events: Array = []
	match cmd:
		"CMD_DRAW":
			events = service.draw(seat_id)
		"CMD_TAKE_DISCARD":
			events = service.take_discard(seat_id)
		"CMD_BUY_DISCARD":
			events = service.buy_discard(seat_id)
		"CMD_PASS":
			var reason := str(data.get("reason", ""))
			if reason == String(CommandPassTurn.REASON_YIELD_TURN):
				events = service.yield_turn(seat_id)
			else:
				events = service.reject_discard(seat_id)
		"CMD_MELD":
			events = service.play_melds(seat_id, _to_string_names(data.get("card_ids", [])), int(data.get("variant_index", 0)))
		"CMD_EXTEND":
			var meld_id := StringName(str(data.get("meld_id", "")))
			var ids := _to_string_names(data.get("card_ids", []))
			if ids.size() == 1 and service.would_replace_joker(seat_id, meld_id, ids[0]):
				events = service.replace_joker(seat_id, meld_id, ids[0])
			else:
				events = service.extend_meld(seat_id, meld_id, ids, int(data.get("variant_index", 0)))
		"CMD_REPLACE_JOKER":
			events = service.replace_joker(seat_id, StringName(str(data.get("meld_id", ""))), StringName(str(data.get("card_id", ""))))
		"CMD_DISCARD":
			events = service.discard(seat_id, StringName(str(data.get("card_id", ""))))
		"CMD_NEXT_ROUND":
			if service.round_over() and not service.match_over():
				events = service.start_next_round()
		_:
			events = [Events.create(Events.COMMAND_REJECTED, {"code": "INVALID_PAYLOAD", "message": "Comando no soportado: %s" % cmd})]

	var rejected := _find_rejected_event(events)
	if not rejected.is_empty():
		var rdata: Dictionary = rejected.get("data", {}) if rejected.get("data", {}) is Dictionary else {}
		NetworkManager.send_host_state({}, [], ack, {
			"target_player_id": sender_id,
			"code": str(rdata.get("code", "COMMAND_REJECTED")),
			"message": str(rdata.get("message", "Acción no permitida.")),
			"ack": ack,
		})
		return

	_broadcast_host_state(events, ack)
	_handle_events(events)


func _on_network_state_patch(payload: Dictionary) -> void:
	if not _is_network or _is_network_host:
		return
	var view = payload.get("view", {})
	if view is Dictionary and not view.is_empty():
		_remote_view = view
	var events = payload.get("events", [])
	_handle_events(events if events is Array else [])


func _on_network_state_snapshot(payload: Dictionary) -> void:
	if not _is_network or _is_network_host:
		return
	var view = payload.get("view", {})
	if view is Dictionary and not view.is_empty():
		_remote_view = view
		refresh()


func _on_network_room_state(payload: Dictionary) -> void:
	if not (_is_network and _is_network_host) or service == null or service.state == null:
		return
	var changed := false
	var connected_by_pid: Dictionary = {}
	for raw_p in payload.get("players", []):
		if raw_p is Dictionary:
			connected_by_pid[str(raw_p.get("player_id", ""))] = bool(raw_p.get("connected", true))
	for entry in NetworkManager.seat_map:
		if not (entry is Dictionary):
			continue
		var pid := str(entry.get("player_id", ""))
		var sid := int(entry.get("seat_id", -1))
		if connected_by_pid.has(pid):
			var pstate := service.state.player_by_id(sid)
			if pstate != null and pstate.connected != bool(connected_by_pid[pid]):
				pstate.connected = bool(connected_by_pid[pid])
				changed = true
	if changed:
		# Si el desconectado tenía pendiente decidir una compra, saltar automáticamente
		var asked := service.purchase_player_id()
		if asked != -1:
			var asked_player := service.state.player_by_id(asked)
			if asked_player != null and not asked_player.connected:
				var skip_events := service.reject_discard(asked)
				_broadcast_host_state(skip_events, 0)
				_handle_events(skip_events)
				return
		_broadcast_host_state([], 0)
		refresh()


func _on_network_error(code: String, message: String) -> void:
	_last_message = "Error %s: %s" % [code, message]
	_refresh_message()


func _on_network_disconnected(_close_code: int, _reason: String) -> void:
	if not _is_network or _is_network_host:
		return
	_last_message = "Conexión perdida. Intentando reconectar..."
	_refresh_message()
	await get_tree().create_timer(2.0).timeout
	if is_inside_tree() and _is_network and not NetworkManager.is_open():
		NetworkManager.reconnect_session()


# ============================================================================
# EVENTOS Y UTILIDADES
# ============================================================================

func _handle_events(events: Array) -> void:
	_last_message = ""
	var view := _current_view()
	var round_data: Dictionary = view.get("round", {})
	var current_name := _player_name_by_id(view, int(round_data.get("current_player_id", -1)))
	for event in events:
		if not (event is Dictionary):
			continue
		var event_type := StringName(str(event.get("type", "")))
		var data: Dictionary = event.get("data", {}) if event.get("data", {}) is Dictionary else {}
		if event_type == Events.COMMAND_REJECTED:
			_last_message = str(data.get("message", "Acción no permitida."))
			break
		if event_type == Events.CARD_PURCHASED:
			var buyer := _player_by_id(view, int(data.get("player_id", -1)))
			_last_message = "%s compró el descarte (+1 carta de castigo). Sigue el turno de %s." % [
				str(buyer.get("name", "?")), current_name]
		elif event_type == Events.PURCHASE_CLOSED and not bool(data.get("bought", false)):
			_last_message = "Nadie compró el descarte. Sigue el turno de %s." % current_name
		elif event_type == Events.JOKER_REPLACED:
			var thief := _player_by_id(view, int(data.get("player_id", -1)))
			_last_message = "%s recuperó el joker de la seguidilla. Puede usarlo en una jugada o descartarlo con otra carta encima." % str(thief.get("name", "?"))
		elif event_type == Events.CARD_DISCARDED and bool(data.get("turn_continues", false)):
			_last_message = "Joker descartado: ahora descarta otra carta encima para terminar el turno."
		elif event_type == Events.ROUND_ENDED:
			_last_message = "Ronda terminada."
		elif event_type == Events.MATCH_ENDED:
			_last_message = "Partida terminada."
	refresh()


func _find_rejected_event(events: Array) -> Dictionary:
	for event in events:
		if event is Dictionary and StringName(str(event.get("type", ""))) == Events.COMMAND_REJECTED:
			return event
	return {}


func _stringify_ids(ids: Array) -> Array[String]:
	var result: Array[String] = []
	for item in ids:
		result.append(String(item))
	return result


func _to_string_names(raw: Variant) -> Array[StringName]:
	var result: Array[StringName] = []
	if raw is Array:
		for item in raw:
			result.append(StringName(str(item)))
	return result


func _json_safe(value: Variant) -> Variant:
	if value is StringName:
		return String(value)
	if value is Dictionary:
		var out: Dictionary = {}
		for k in value.keys():
			out[str(k)] = _json_safe(value[k])
		return out
	if value is Array:
		var arr: Array = []
		for item in value:
			arr.append(_json_safe(item))
		return arr
	return value


func _player_by_id(view: Dictionary, player_id: int) -> Dictionary:
	for raw_player in view.get("players", []):
		if raw_player is Dictionary and int(raw_player.get("id", -1)) == player_id:
			return raw_player
	return {}
