extends Node
## autoload/network_manager.gd
## Cliente WebSocket del Protocolo v1 del servidor `server/` (LAN ws:// o WSS).
## Solo gestiona conexión, sesión y mensajes de lobby. La mesa LAN seguirá siendo
## responsabilidad del host cuando se acople el motor de partida.

signal connection_state_changed(socket_state: int)
signal connected
signal disconnected(close_code: int, reason: String)
signal welcome_received(payload: Dictionary)
signal room_state_received(payload: Dictionary)
signal room_list_received(rooms: Array)
signal match_started(payload: Dictionary)
signal server_error(code: String, message: String)
signal message_received(type: String, payload: Dictionary, room: String)

const PROTOCOL_VERSION := 1
const DEFAULT_URL := "ws://127.0.0.1:8765/ws"
const DEFAULT_PORT := 8765
const HEARTBEAT_SECONDS := 20.0

var socket: WebSocketPeer = null
var connection_state: int = WebSocketPeer.STATE_CLOSED
var url: String = DEFAULT_URL
var player_name: String = "Jugador"
var session_token: String = ""
var player_id: String = ""
var room_code: String = ""

var _seq: int = 0
var _last_state: int = -1
var _hello_sent: bool = false
var _heartbeat_elapsed: float = 0.0


func _ready() -> void:
	set_process(true)


func _process(delta: float) -> void:
	if socket == null:
		return

	socket.poll()
	var state := socket.get_ready_state()
	if state != _last_state:
		_last_state = state
		connection_state = state
		connection_state_changed.emit(state)
		if state == WebSocketPeer.STATE_OPEN:
			connected.emit()
		elif state == WebSocketPeer.STATE_CLOSED:
			disconnected.emit(socket.get_close_code(), socket.get_close_reason())
			set_process(false)
			return

	if state != WebSocketPeer.STATE_OPEN:
		return

	if not _hello_sent:
		_hello_sent = true
		send_message("HELLO", {"version": PROTOCOL_VERSION, "player_name": player_name})

	_heartbeat_elapsed += delta
	if _heartbeat_elapsed >= HEARTBEAT_SECONDS:
		_heartbeat_elapsed = 0.0
		_send_envelope("PING", {"t": Time.get_unix_time_from_system()}, "", 0)

	while socket.get_available_packet_count() > 0:
		var packet := socket.get_packet()
		var text := packet.get_string_from_utf8()
		_handle_raw_message(text)


func connect_to_server(p_url: String = DEFAULT_URL, p_player_name: String = "Jugador") -> Error:
	close()
	url = _normalize_url(p_url)
	player_name = p_player_name.strip_edges()
	if player_name.is_empty():
		player_name = "Jugador"
	session_token = ""
	player_id = ""
	room_code = ""
	_seq = 0
	_hello_sent = false
	_last_state = -1
	_heartbeat_elapsed = 0.0

	socket = WebSocketPeer.new()
	var error := socket.connect_to_url(url)
	if error != OK:
		server_error.emit("CONNECT_FAILED", "No se pudo abrir %s (error %d)." % [url, error])
		socket = null
		set_process(false)
		return error

	_last_state = socket.get_ready_state()
	connection_state = _last_state
	connection_state_changed.emit(_last_state)
	set_process(true)
	return OK


func close() -> void:
	if socket != null:
		socket.close()
		socket = null
	_hello_sent = false
	_last_state = -1
	connection_state = WebSocketPeer.STATE_CLOSED
	connection_state_changed.emit(connection_state)


func is_open() -> bool:
	return socket != null and socket.get_ready_state() == WebSocketPeer.STATE_OPEN


func create_room(room_name: String, max_players: int, skin: String = "wheel", password: String = "") -> void:
	var payload := {
		"name": room_name,
		"max_players": clampi(max_players, 2, 11),
		"skin": skin,
	}
	if not password.is_empty():
		payload["password"] = password
	send_message("CREATE_ROOM", payload)


func join_room(code: String, password: String = "") -> void:
	var payload := {"room_code": code.strip_edges().to_upper()}
	if not password.is_empty():
		payload["password"] = password
	send_message("JOIN_ROOM", payload)


func leave_room() -> void:
	send_message("LEAVE_ROOM", {})


func set_ready(ready: bool) -> void:
	send_message("SET_READY", {"ready": ready})


func start_match() -> void:
	send_message("START_MATCH", {})


func list_rooms(page: int = 1) -> void:
	send_message("LIST_ROOMS", {"page": page})


func request_snapshot() -> void:
	send_message("REQUEST_SNAPSHOT", {})


func send_message(type: String, payload: Dictionary = {}) -> void:
	_seq += 1
	_send_envelope(type, payload, room_code, _seq)


func _send_envelope(type: String, payload: Dictionary, room: String, seq: int) -> void:
	if socket == null or socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	var envelope := {
		"v": PROTOCOL_VERSION,
		"type": type,
		"id": _new_message_id(),
		"seq": seq,
		"room": room,
		"payload": payload,
	}
	socket.send_text(JSON.stringify(envelope))


func _handle_raw_message(text: String) -> void:
	var parsed = JSON.parse_string(text)
	if not (parsed is Dictionary):
		server_error.emit("INVALID_FORMAT", "El servidor envió un mensaje que no es JSON.")
		return

	var message: Dictionary = parsed
	var type := str(message.get("type", ""))
	var payload: Dictionary = message.get("payload", {}) if message.get("payload", {}) is Dictionary else {}
	var room := str(message.get("room", ""))

	match type:
		"WELCOME":
			session_token = str(payload.get("session_token", ""))
			player_id = str(payload.get("player_id", ""))
			if payload.has("player_name"):
				player_name = str(payload.get("player_name"))
			welcome_received.emit(payload)
		"ROOM_STATE":
			room_code = str(payload.get("code", room))
			room_state_received.emit(payload)
		"ROOM_LIST":
			room_list_received.emit(payload.get("rooms", []))
		"MATCH_STARTED":
			match_started.emit(payload)
		"ERROR":
			server_error.emit(str(payload.get("code", "ERROR")), str(payload.get("message", "Error del servidor.")))
		"COMMAND_REJECTED":
			server_error.emit(str(payload.get("code", "COMMAND_REJECTED")), str(payload.get("message", "Jugada rechazada.")))
		"PING":
			_send_envelope("PONG", {"t": payload.get("t", Time.get_unix_time_from_system())}, room, 0)

	message_received.emit(type, payload, room)


func _new_message_id() -> String:
	return "%d-%d-%d" % [Time.get_ticks_usec(), randi(), _seq]


func _normalize_url(raw: String) -> String:
	var value := raw.strip_edges()
	if value.is_empty():
		value = DEFAULT_URL
	if value.begins_with("http://"):
		value = "ws://" + value.substr(7)
	elif value.begins_with("https://"):
		value = "wss://" + value.substr(8)
	elif not value.begins_with("ws://") and not value.begins_with("wss://"):
		value = "ws://" + value

	# Si el usuario escribe solo la IP (ej. 192.168.0.140), agregar el puerto
	# por defecto del servidor. Sin esto Godot intentaría el puerto 80 y la
	# conexión fallaría en cualquier dispositivo de la LAN.
	var authority_start := value.find("://") + 3
	var path_start := value.find("/", authority_start)
	var authority := value.substr(authority_start) if path_start == -1 else value.substr(authority_start, path_start - authority_start)
	var suffix := "" if path_start == -1 else value.substr(path_start)
	if authority.is_empty():
		return DEFAULT_URL
	if not _authority_has_port(authority):
		authority += ":%d" % DEFAULT_PORT
	value = value.substr(0, authority_start) + authority + suffix

	value = value.rstrip("/")
	if not value.contains("/ws"):
		value += "/ws"
	return value


func _authority_has_port(authority: String) -> bool:
	if authority.begins_with("["):
		# IPv6 entre corchetes: [::1]:8765
		return authority.contains("]:")
	return authority.contains(":")
