extends Control
## ui/screens/network_lobby/network_lobby.gd
## Lobby LAN/WSS que habla el Protocolo v1 de `server/` mediante NetworkManager.
## Permite conectar, crear/unir sala, marcar listo y arrancar; la mesa autoritativa
## sigue siendo la siguiente fase de integración (el servidor hoy responde WAITING_ENGINE).

@onready var bg: TextureRect = %Bg
@onready var logo: TextureRect = %Logo
@onready var status_label: Label = %StatusLabel
@onready var server_url: LineEdit = %ServerUrl
@onready var player_name: LineEdit = %PlayerName
@onready var connect_button: Button = %ConnectButton
@onready var room_name: LineEdit = %RoomName
@onready var max_players: OptionButton = %MaxPlayers
@onready var room_password: LineEdit = %RoomPassword
@onready var create_button: Button = %CreateButton
@onready var join_code: LineEdit = %JoinCode
@onready var join_password: LineEdit = %JoinPassword
@onready var join_button: Button = %JoinButton
@onready var room_list: ItemList = %RoomList
@onready var refresh_button: Button = %RefreshButton
@onready var room_info: Label = %RoomInfo
@onready var players_box: VBoxContainer = %PlayersBox
@onready var ready_button: Button = %ReadyButton
@onready var start_button: Button = %StartButton
@onready var leave_button: Button = %LeaveButton
@onready var back_button: Button = %BackButton
@onready var hint_label: Label = get_node_or_null("Margin/Layout/Body/Right/Hint")

const PREFS_PATH := "user://network_lobby.cfg"

var _self_ready: bool = false
var _in_room: bool = false
var _is_host: bool = false
var _auto_starting: bool = false


func _ready() -> void:
	theme = SkinManager.skin.theme
	bg.texture = SkinManager.skin.bg_menu
	logo.texture = SkinManager.skin.logo
	_load_preferences()

	for count in range(2, 12):
		max_players.add_item("%d jugadores" % count, count)
	max_players.select(0)

	connect_button.pressed.connect(_on_connect)
	create_button.pressed.connect(_on_create_room)
	join_button.pressed.connect(_on_join_room)
	refresh_button.pressed.connect(_on_refresh_rooms)
	ready_button.pressed.connect(_on_ready)
	start_button.pressed.connect(_on_start)
	leave_button.pressed.connect(_on_leave)
	back_button.pressed.connect(_on_back)
	room_list.item_activated.connect(_on_room_activated)

	NetworkManager.connection_state_changed.connect(_on_connection_state_changed)
	NetworkManager.welcome_received.connect(_on_welcome)
	NetworkManager.room_state_received.connect(_on_room_state)
	NetworkManager.room_list_received.connect(_on_room_list)
	NetworkManager.match_started.connect(_on_match_started)
	NetworkManager.server_error.connect(_on_server_error)
	NetworkManager.disconnected.connect(_on_disconnected)

	_set_lobby_controls(false)
	_show_room(false)
	_apply_mode_help()
	if hint_label != null:
		hint_label.text = "El host inicia cuando todos estén listos. Al pulsar INICIAR, todos los dispositivos entran automáticamente a la mesa."
	if GameConfig.network_mode == "create" and not OS.has_feature("mobile"):
		call_deferred("_auto_host_connect")


func _on_connection_state_changed(socket_state: int) -> void:
	match socket_state:
		WebSocketPeer.STATE_CONNECTING:
			status_label.text = "Conectando a %s..." % NetworkManager.url
		WebSocketPeer.STATE_OPEN:
			status_label.text = "Conectado; esperando identificación..."
		WebSocketPeer.STATE_CLOSING:
			status_label.text = "Cerrando conexión..."
		WebSocketPeer.STATE_CLOSED:
			_set_lobby_controls(false)
			status_label.text = "Sin conexión."


func _auto_host_connect() -> void:
	if _auto_starting or NetworkManager.is_open():
		return
	_auto_starting = true
	connect_button.disabled = true
	server_url.text = NetworkManager.DEFAULT_URL
	status_label.text = "Iniciando servidor LAN automáticamente..."
	var result: Dictionary = await NetworkManager.ensure_local_server_running(NetworkManager.DEFAULT_PORT)
	_auto_starting = false
	connect_button.disabled = false
	if not is_inside_tree():
		return
	if not bool(result.get("ok", false)):
		status_label.text = str(result.get("message", "No se pudo iniciar el servidor local."))
		return
	_save_preferences()
	var err := NetworkManager.connect_to_server(server_url.text, player_name.text)
	if err != OK:
		status_label.text = "No se pudo conectar al servidor local."


func _on_connect() -> void:
	var raw_url := server_url.text.strip_edges()
	if raw_url.is_empty():
		status_label.text = "Escribe la IP LAN de la PC que ejecuta el servidor (ej. 192.168.0.102)."
		return
	_save_preferences()
	var normalized := NetworkManager._normalize_url(raw_url)
	var is_local_target := normalized.contains("127.0.0.1") or normalized.contains("localhost") or normalized.contains(NetworkManager.get_lan_ip())
	if is_local_target and not OS.has_feature("mobile") and not NetworkManager.is_local_port_open(NetworkManager.DEFAULT_PORT):
		connect_button.disabled = true
		status_label.text = "Iniciando servidor LAN automáticamente..."
		var result: Dictionary = await NetworkManager.ensure_local_server_running(NetworkManager.DEFAULT_PORT)
		connect_button.disabled = false
		if not is_inside_tree():
			return
		if not bool(result.get("ok", false)):
			status_label.text = str(result.get("message", "No se pudo iniciar el servidor local."))
			return
	var error := NetworkManager.connect_to_server(raw_url, player_name.text)
	if error != OK:
		status_label.text = "No se pudo conectar. Revisa la IP y que el servidor esté encendido."


func _on_welcome(payload: Dictionary) -> void:
	_set_lobby_controls(true)
	var lan_hint := ""
	if not OS.has_feature("mobile"):
		lan_hint = " · IP LAN: %s" % NetworkManager.get_lan_ip()
	status_label.text = "Conectado como %s%s." % [
		str(payload.get("player_name", "Jugador")),
		lan_hint,
	]
	NetworkManager.list_rooms()


func _on_create_room() -> void:
	if not NetworkManager.is_open():
		status_label.text = "Primero conéctate al servidor."
		return
	var name := room_name.text.strip_edges()
	if name.is_empty():
		name = "Sala de %s" % NetworkManager.player_name
	var count := clampi(int(max_players.get_selected_id()), 2, 11)
	NetworkManager.create_room(name, count, GameConfig.SKIN, room_password.text)
	status_label.text = "Creando sala..."


func _on_join_room() -> void:
	if not NetworkManager.is_open():
		status_label.text = "Primero conéctate al servidor."
		return
	var code := join_code.text.strip_edges().to_upper()
	if code.is_empty():
		status_label.text = "Escribe el código de 6 caracteres."
		return
	NetworkManager.join_room(code, join_password.text)
	status_label.text = "Entrando a la sala %s..." % code


func _on_refresh_rooms() -> void:
	if NetworkManager.is_open():
		NetworkManager.list_rooms()


func _on_room_activated(index: int) -> void:
	var code := str(room_list.get_item_metadata(index))
	join_code.text = code


func _on_room_list(rooms: Array) -> void:
	room_list.clear()
	for raw_room in rooms:
		if not (raw_room is Dictionary):
			continue
		var room: Dictionary = raw_room
		var index := room_list.add_item("%s · %s (%d/%d)" % [
			str(room.get("code", "?")),
			str(room.get("name", "Sala")),
			int(room.get("players_count", 0)),
			int(room.get("max_players", 0)),
		])
		room_list.set_item_metadata(index, str(room.get("code", "")))


func _on_room_state(payload: Dictionary) -> void:
	_in_room = true
	_show_room(true)
	var code := str(payload.get("code", ""))
	var host := str(payload.get("host", ""))
	_is_host = host == NetworkManager.player_id
	var ip_suffix := (" · IP: %s" % NetworkManager.get_lan_ip()) if (_is_host and not OS.has_feature("mobile")) else ""
	room_info.text = "SALA %s · %s · %s%s" % [
		code,
		str(payload.get("name", "")),
		str(payload.get("status", "")),
		ip_suffix,
	]

	for child in players_box.get_children():
		child.queue_free()
	_self_ready = false
	for raw_player in payload.get("players", []):
		if not (raw_player is Dictionary):
			continue
		var player: Dictionary = raw_player
		var label := Label.new()
		var player_id := str(player.get("player_id", ""))
		var tags: Array[String] = []
		if bool(player.get("is_host", false)):
			tags.append("host")
		if bool(player.get("ready", false)):
			tags.append("listo")
		if not bool(player.get("connected", true)):
			tags.append("desconectado")
		label.text = "%s%s" % [
			str(player.get("name", "Jugador")),
			(" · " + ", ".join(tags)) if not tags.is_empty() else "",
		]
		if player_id == NetworkManager.player_id:
			label.add_theme_color_override("font_color", SkinManager.skin.accent)
			_self_ready = bool(player.get("ready", false))
		players_box.add_child(label)

	ready_button.text = "NO LISTO" if _self_ready else "LISTO"
	start_button.visible = _is_host
	var players: Array = payload.get("players", [])
	start_button.disabled = not _all_players_ready(players)
	leave_button.visible = true
	status_label.text = "Sala %s. Jugadores: %d/%d." % [
		code,
		payload.get("players", []).size(),
		int(payload.get("max_players", 0)),
	]


func _all_players_ready(players: Array) -> bool:
	if players.size() < 2:
		return false
	for raw_player in players:
		if not (raw_player is Dictionary):
			return false
		if not bool(raw_player.get("connected", true)) or not bool(raw_player.get("ready", false)):
			return false
	return true


func _on_ready() -> void:
	if _in_room:
		NetworkManager.set_ready(not _self_ready)


func _on_start() -> void:
	if _in_room and _is_host:
		NetworkManager.start_match()


func _on_leave() -> void:
	if _in_room:
		NetworkManager.leave_room()
	_in_room = false
	_is_host = false
	_self_ready = false
	_show_room(false)
	room_info.text = ""
	status_label.text = "Has salido de la sala."


func _on_match_started(_payload: Dictionary) -> void:
	status_label.text = "Partida iniciada. Abriendo mesa de juego..."
	get_tree().change_scene_to_file("res://ui/screens/table/table.tscn")


func _on_server_error(code: String, message: String) -> void:
	status_label.text = "Error %s: %s" % [code, message]


func _on_disconnected(_close_code: int, reason: String) -> void:
	_set_lobby_controls(false)
	_show_room(false)
	_in_room = false
	status_label.text = "Desconectado.%s" % ("" if reason.is_empty() else " " + reason)


func _on_back() -> void:
	NetworkManager.close()
	get_tree().change_scene_to_file("res://ui/screens/menu/menu.tscn")


func _load_preferences() -> void:
	var config := ConfigFile.new()
	var saved_url := ""
	var saved_name := ""
	if config.load(PREFS_PATH) == OK:
		saved_url = str(config.get_value("network", "server_url", ""))
		saved_name = str(config.get_value("network", "player_name", ""))

	if not saved_name.is_empty():
		player_name.text = saved_name

	if OS.has_feature("mobile"):
		# En Android 127.0.0.1 apunta al propio teléfono, no a la PC.
		if saved_url.contains("127.0.0.1") or saved_url.contains("localhost"):
			saved_url = ""
		server_url.text = saved_url
		server_url.placeholder_text = "ws://IP_DE_LA_PC:8765/ws"
	else:
		server_url.text = saved_url if not saved_url.is_empty() else NetworkManager.DEFAULT_URL


func _save_preferences() -> void:
	var config := ConfigFile.new()
	config.set_value("network", "server_url", server_url.text.strip_edges())
	config.set_value("network", "player_name", player_name.text.strip_edges())
	config.save(PREFS_PATH)


func _apply_mode_help() -> void:
	if OS.has_feature("mobile"):
		status_label.text = "Conéctate a la IP LAN de la PC; 127.0.0.1 no funciona desde Android."
	else:
		status_label.text = "Escribe la IP del host y conéctate."

	match GameConfig.network_mode:
		"create":
			status_label.text = "Conéctate y crea la sala; comparte el código de 6 caracteres."
			if not OS.has_feature("mobile"):
				room_name.grab_focus()
		"join":
			status_label.text = "Conéctate y escribe el código de 6 caracteres del host."
			if not OS.has_feature("mobile"):
				join_code.grab_focus()


func _set_lobby_controls(enabled: bool) -> void:
	create_button.disabled = not enabled
	join_button.disabled = not enabled
	refresh_button.disabled = not enabled
	ready_button.disabled = not enabled
	start_button.disabled = not enabled
	leave_button.disabled = not enabled
	if not enabled:
		_show_room(false)


func _show_room(visible_room: bool) -> void:
	room_info.visible = visible_room
	players_box.visible = visible_room
	ready_button.visible = visible_room
	leave_button.visible = visible_room
	if not visible_room:
		start_button.visible = false
