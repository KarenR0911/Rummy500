extends Control
## ui/screens/table/table_controller.gd
## Mesa local hotseat para 2 a 6 jugadores. Muestra la mano del jugador en turno,
## la mesa, los marcadores y ejecuta comandos contra LocalMatchService.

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


func _ready() -> void:
	theme = SkinManager.skin.theme
	bg.texture = SkinManager.skin.bg_table
	AudioManager.play(SkinManager.skin.music_lobby)

	service = LocalMatchService.new()
	var player_count := clampi(GameConfig.local_player_count, 2, 6)
	if service.new_match(player_count, GameConfig.local_player_names) == null:
		message_label.text = "No se pudo crear la partida local."
		return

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

	refresh()


func refresh() -> void:
	if service == null or service.state == null:
		return

	# Durante la ventana de compra mira (y decide) el jugador al que se le pregunta; si no, el jugador en turno
	var viewer_id := service.purchase_player_id() if service.purchase_pending() else service.current_player_id()
	var view := service.view(viewer_id)
	var round_data: Dictionary = view.get("round", {})
	var current_id := int(round_data.get("current_player_id", -1))
	var phase := StringName(str(round_data.get("phase", "")))
	var current_player := _player_by_id(view, current_id)
	var current_name := str(current_player.get("name", "?"))
	var round_number := int(round_data.get("number", 1))

	var draw_count := int(round_data.get("draw_count", 0))
	var discard_count := int(round_data.get("discard_count", 0))
	var top_discard: Dictionary = round_data.get("top_discard", {})
	var can_draw_phase := phase == RoundState.PHASE_DRAW and not service.round_over() and not service.match_over()
	var can_draw_deck := can_draw_phase and (draw_count > 0 or discard_count > 1)
	var can_take_discard := can_draw_phase and not top_discard.is_empty()

	round_label.text = "RONDA %d" % round_number
	turn_label.text = "TURNO: %s" % current_name
	if service.purchase_pending():
		turn_label.text += " · COMPRA: %s" % service.purchase_player_name()
	deck_label.text = "MAZO: %d" % draw_count
	discard_button.text = "DESCARTE: %s" % (str(top_discard.get("short_label", "—")) if not top_discard.is_empty() else "—")

	center_piles_view.render(draw_count, discard_count, top_discard, can_draw_deck, can_take_discard)
	_refresh_seats(view, current_id)
	_refresh_table(view, current_id)
	_refresh_hand(view, viewer_id)
	_refresh_buttons()
	_refresh_purchase_prompt(top_discard)
	_refresh_message()



func _refresh_seats(view: Dictionary, current_id: int) -> void:
	for child in seats_bar.get_children():
		child.queue_free()

	for raw_player in view.get("players", []):
		if not (raw_player is Dictionary):
			continue

		var player: Dictionary = raw_player
		var label := Label.new()
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

		var marker := "▶ " if int(player.get("id", -1)) == current_id else ""
		var state_text := " (eliminado)" if bool(player.get("eliminated", false)) else ""
		var role_text := ""

		if int(player.get("id", -1)) == int(view.get("mano_id", -1)):
			role_text = " [Mano]"
		elif int(player.get("id", -1)) == int(view.get("porra_id", -1)):
			role_text = " [Porra]"

		label.text = "%s%s%s\n%d cartas · %d pts%s" % [
			marker,
			str(player.get("name", "?")),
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

		if int(player.get("id", -1)) == current_id:
			label.add_theme_color_override("font_color", SkinManager.skin.accent)

		seats_bar.add_child(label)


func _refresh_table(view: Dictionary, current_id: int) -> void:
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
	if service == null or service.state == null or service.state.current_round == null:
		return
	var phase := service.phase()
	var round_over := service.round_over()
	var match_over := service.match_over()
	var can_draw := phase == RoundState.PHASE_DRAW and not round_over and not match_over
	var can_action := phase == RoundState.PHASE_ACTION and not round_over and not match_over
	var selected := hand_view.selected_ids()

	draw_button.disabled = not can_draw
	take_button.disabled = not can_draw
	discard_button.disabled = not can_draw
	play_button.disabled = not can_action or selected.is_empty()
	extend_button.disabled = not can_action or selected.is_empty() or _selected_meld_id == &""
	discard_card_button.disabled = not can_action or selected.size() != 1
	clear_button.disabled = selected.is_empty()
	next_round_button.visible = round_over or match_over
	next_round_button.text = "VOLVER AL LOBBY" if match_over else "SIGUIENTE RONDA"


func _refresh_message() -> void:
	if not _last_message.is_empty():
		message_label.text = _last_message
		return
	if service.match_over():
		var winner := _player_by_id(service.view(), service.state.winner_id)
		message_label.text = "Partida terminada. Ganador: %s" % str(winner.get("name", "?"))
	elif service.round_over():
		message_label.text = "Ronda terminada. Pulsa SIGUIENTE RONDA."
	elif service.purchase_pending():
		message_label.text = "%s robó del mazo. Esperando si %s compra el descarte." % [service.current_player_name(), service.purchase_player_name()]
	else:
		message_label.text = "Selecciona cartas y usa los botones. Los tríos son de 3 y las seguidillas de 4."


func _on_draw() -> void:
	_play_click_sfx()
	_apply_and_refresh(service.draw(service.current_player_id()))


func _on_take_discard() -> void:
	_play_click_sfx()
	_apply_and_refresh(service.take_discard(service.current_player_id()))


func _play_click_sfx() -> void:
	if AudioManager != null and SkinManager != null and SkinManager.skin != null:
		AudioManager.play_sfx(SkinManager.skin.sfx_click)


## Muestra el aviso de compra al jugador al que le toca decidir (una sola vez por jugador).
func _refresh_purchase_prompt(top_discard: Dictionary) -> void:
	if _purchase_modal == null:
		return
	var asked_id := service.purchase_player_id()
	if asked_id == -1:
		_purchase_prompt_for = -1
		_purchase_modal.hide()
		return
	if asked_id == _purchase_prompt_for and _purchase_modal.visible:
		return
	_purchase_prompt_for = asked_id
	var card_label := str(top_discard.get("short_label", "la carta del descarte"))
	_purchase_modal.open_modal(
		"¿Comprar el descarte?",
		"%s, %s robó del mazo.\n¿Quieres comprar %s del descarte?\nSi la compras también recibes 1 carta de castigo del mazo." % [
			service.purchase_player_name(), service.current_player_name(), card_label],
		"COMPRAR",
		"NO COMPRAR"
	)


## Responde "COMPRAR" al aviso: compra el jugador al que se le preguntaba.
func _on_buy_discard() -> void:
	var buyer_id := service.purchase_player_id()
	if buyer_id == -1:
		_last_message = "No hay una compra del descarte abierta."
		_refresh_message()
		return
	_apply_and_refresh(service.buy_discard(buyer_id))


## Responde "NO COMPRAR" al aviso: se le pregunta al siguiente jugador en orden de turno.
func _on_pass_purchase() -> void:
	var asked_id := service.purchase_player_id()
	if asked_id == -1:
		return
	_apply_and_refresh(service.reject_discard(asked_id))


func _on_play_melds() -> void:
	var selected := hand_view.selected_ids()
	if selected.is_empty():
		_last_message = "Selecciona las cartas que forman tus jugadas."
		_refresh_message()
		return
	_apply_and_refresh(service.play_melds(service.current_player_id(), selected))


func _on_extend_meld() -> void:
	if _selected_meld_id == &"":
		_last_message = "Primero haz clic en una jugada de la mesa."
		_refresh_message()
		return
	var selected := hand_view.selected_ids()
	var player_id := service.current_player_id()
	# Una sola carta que ocupa el lugar de un joker de la seguidilla: se cambia por el joker
	if selected.size() == 1 and service.would_replace_joker(player_id, _selected_meld_id, selected[0]):
		_apply_and_refresh(service.replace_joker(player_id, _selected_meld_id, selected[0]))
		return
	_apply_and_refresh(service.extend_meld(service.current_player_id(), _selected_meld_id, selected))


func _on_discard_card() -> void:
	var selected := hand_view.selected_ids()
	if selected.size() != 1:
		_last_message = "Selecciona exactamente una carta para descartar."
		_refresh_message()
		return
	_apply_and_refresh(service.discard(service.current_player_id(), selected[0]))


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
	if service.match_over():
		_on_back_to_menu()
		return
	var events := service.start_next_round()
	_handle_events(events)


func _on_back_to_menu() -> void:
	get_tree().change_scene_to_file("res://ui/screens/menu/menu.tscn")


func _apply_and_refresh(events: Array) -> void:
	_handle_events(events)


func _handle_events(events: Array) -> void:
	_last_message = ""
	for event in events:
		if not (event is Dictionary):
			continue
		var event_type := StringName(str(event.get("type", "")))
		var data: Dictionary = event.get("data", {})
		if event_type == Events.COMMAND_REJECTED:
			_last_message = str(data.get("message", "Acción no permitida."))
			break
		if event_type == Events.CARD_PURCHASED:
			var buyer := _player_by_id(service.view(), int(data.get("player_id", -1)))
			_last_message = "%s compró el descarte (+1 carta de castigo). Sigue el turno de %s." % [
				str(buyer.get("name", "?")), service.current_player_name()]
		elif event_type == Events.PURCHASE_CLOSED and not bool(data.get("bought", false)):
			_last_message = "Nadie compró el descarte. Sigue el turno de %s." % service.current_player_name()
		elif event_type == Events.JOKER_REPLACED:
			var thief := _player_by_id(service.view(), int(data.get("player_id", -1)))
			_last_message = "%s recuperó el joker de la seguidilla. Puede usarlo en una jugada o descartarlo con otra carta encima." % str(thief.get("name", "?"))
		elif event_type == Events.CARD_DISCARDED and bool(data.get("turn_continues", false)):
			_last_message = "Joker descartado: ahora descarta otra carta encima para terminar el turno."
		elif event_type == Events.ROUND_ENDED:
			_last_message = "Ronda terminada."
		elif event_type == Events.MATCH_ENDED:
			_last_message = "Partida terminada."
	refresh()


func _player_by_id(view: Dictionary, player_id: int) -> Dictionary:
	for raw_player in view.get("players", []):
		if raw_player is Dictionary and int(raw_player.get("id", -1)) == player_id:
			return raw_player
	return {}
