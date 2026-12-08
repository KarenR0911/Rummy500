extends Node
## autoload/network_manager.gd
## Cliente WebSocket del Protocolo v1 del servidor `server/` (LAN ws:// o WSS).
## Gestiona auto-arranque del servidor LAN en PC, sesión, reconexión AUTH,
## lobby y transporte de comandos/vistas de partida.

signal connection_state_changed(socket_state: int)
signal connected
signal disconnected(close_code: int, reason: String)
signal welcome_received(payload: Dictionary)
signal room_state_received(payload: Dictionary)
signal room_list_received(rooms: Array)
signal player_joined(payload: Dictionary)
signal player_left(payload: Dictionary)
signal match_started(payload: Dictionary)
signal state_patch_received(payload: Dictionary)
signal state_snapshot_received(payload: Dictionary)
signal command_forwarded(payload: Dictionary)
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

# Estado de partida LAN activa (consumido por table_controller.gd)
var is_network_match: bool = false
var is_host: bool = false
var local_seat_id: int = -1
var seat_map: Array = []
var match_id: String = ""
var match_seed: int = 0
var latest_view: Dictionary = {}
var latest_events: Array = []

var _seq: int = 0
var _last_state: int = -1
var _hello_sent: bool = false
var _had_opened: bool = false
var _use_reconnect_auth: bool = false
var _heartbeat_elapsed: float = 0.0
var _server_pid: int = -1


func _ready() -> void:
	set_process(true)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		stop_local_server()


func _exit_tree() -> void:
	close()
	stop_local_server()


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
			_had_opened = true
			connected.emit()
		elif state == WebSocketPeer.STATE_CLOSED:
			var close_code := socket.get_close_code()
			var reason := socket.get_close_reason()
			if not _had_opened:
				server_error.emit(
					"CONNECT_FAILED",
					"No se pudo conectar a %s. Revisa la IP, el Firewall y que el Host esté activo." % url
				)
			disconnected.emit(close_code, reason)
			set_process(false)
			return

	if state != WebSocketPeer.STATE_OPEN:
		return

	if not _hello_sent:
		_hello_sent = true
		if _use_reconnect_auth and not session_token.is_empty():
			_use_reconnect_auth = false
			var auth_payload := {
				"token": session_token,
				"last_seq": _seq,
			}
			if not room_code.is_empty():
				auth_payload["room_code"] = room_code
			send_message("AUTH", auth_payload)
		else:
			send_message("HELLO", {"version": PROTOCOL_VERSION, "player_name": player_name})

	_heartbeat_elapsed += delta
	if _heartbeat_elapsed >= HEARTBEAT_SECONDS:
		_heartbeat_elapsed = 0.0
		_send_envelope("PING", {"t": Time.get_unix_time_from_system()}, "", 0)

	while socket.get_available_packet_count() > 0:
		var packet := socket.get_packet()
		var text := packet.get_string_from_utf8()
		_handle_raw_message(text)


# ============================================================================
# AUTO-ARRANQUE DEL SERVIDOR LAN EN PC (Windows / Linux, sin PowerShell)
# ============================================================================

func is_local_port_open(port: int = DEFAULT_PORT) -> bool:
	var peer := StreamPeerTCP.new()
	if peer.connect_to_host("127.0.0.1", port) != OK:
		return false
	var start_ms := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start_ms < 150:
		peer.poll()
		var st := peer.get_status()
		if st == StreamPeerTCP.STATUS_CONNECTED:
			peer.disconnect_from_host()
			return true
		if st == StreamPeerTCP.STATUS_ERROR or st == StreamPeerTCP.STATUS_NONE:
			return false
		OS.delay_msec(10)
	peer.disconnect_from_host()
	return false


func ensure_local_server_running(port: int = DEFAULT_PORT) -> Dictionary:
	if OS.has_feature("mobile"):
		return {
			"ok": false,
			"already_running": false,
			"message": "En Android no se puede alojar el servidor; conéctate a la IP de una PC Host.",
		}

	if is_local_port_open(port):
		return {
			"ok": true,
			"already_running": true,
			"message": "Servidor LAN ya activo en puerto %d." % port,
		}

	var launch := _resolve_server_launch(port)
	if not bool(launch.get("ok", false)):
		return {
			"ok": false,
			"already_running": false,
			"message": str(launch.get("message", "No se encontró el servidor Python.")),
		}

	var executable: String = str(launch["executable"])
	var args: PackedStringArray = launch["args"]
	var pid := OS.create_process(executable, args, false)
	if pid <= 0:
		return {
			"ok": false,
			"already_running": false,
			"message": "No se pudo lanzar el servidor (%s). Verifica Python 3.12+ y server/requirements.txt." % executable,
		}

	_server_pid = pid
	var elapsed := 0.0
	while elapsed < 6.0:
		if is_local_port_open(port):
			return {
				"ok": true,
				"already_running": false,
				"message": "Servidor LAN iniciado automáticamente.",
			}
		if not OS.is_process_running(_server_pid):
			_server_pid = -1
			return {
				"ok": false,
				"already_running": false,
				"message": "El servidor se cerró al arrancar. Verifica que las dependencias de server/requirements.txt estén instaladas.",
			}
		await get_tree().create_timer(0.15).timeout
		elapsed += 0.15

	return {
		"ok": false,
		"already_running": false,
		"message": "El servidor tardó demasiado en responder en el puerto %d." % port,
	}


func stop_local_server() -> void:
	if _server_pid > 0:
		if OS.is_process_running(_server_pid):
			OS.kill(_server_pid)
		_server_pid = -1


func get_lan_ip() -> String:
	var fallback_172 := ""
	var fallback_any := ""
	for addr in IP.get_local_addresses():
		var ip := str(addr).strip_edges()
		if ip.contains(":") or ip.begins_with("127.") or ip.begins_with("169.254.") or ip == "0.0.0.0":
			continue
		if ip.begins_with("192.168.") or ip.begins_with("10."):
			return ip
		if ip.begins_with("172.") and fallback_172.is_empty():
			fallback_172 = ip
		elif fallback_any.is_empty():
			fallback_any = ip
	if not fallback_172.is_empty():
		return fallback_172
	if not fallback_any.is_empty():
		return fallback_any
	return "127.0.0.1"


func _resolve_server_launch(port: int) -> Dictionary:
	var is_win := OS.get_name() == "Windows"
	var exe_dir := OS.get_executable_path().get_base_dir()
	var project_root := ProjectSettings.globalize_path("res://")

	# 1. Binario autocontenido opcional (PyInstaller) junto al juego exportado
	var bundled_names: Array[String] = []
	bundled_names.append("rummy_server.exe" if is_win else "rummy_server")
	var bundled_dirs: Array[String] = [
		exe_dir,
		exe_dir.path_join("server"),
		project_root.path_join("server/dist"),
	]
	for bdir in bundled_dirs:
		for bname in bundled_names:
			var candidate := bdir.path_join(bname)
			if FileAccess.file_exists(candidate):
				return {
					"ok": true,
					"executable": candidate,
					"args": PackedStringArray(["--port", str(port)]),
				}

	# 2. Script Python server/scripts/run_dev.py
	var script_candidates: Array[String] = [
		project_root.path_join("server/scripts/run_dev.py"),
		exe_dir.path_join("server/scripts/run_dev.py"),
	]
	var run_dev_path := ""
	var server_dir := ""
	for sc in script_candidates:
		if FileAccess.file_exists(sc):
			run_dev_path = sc
			server_dir = sc.get_base_dir().get_base_dir()
			break

	if run_dev_path.is_empty():
		return {
			"ok": false,
			"message": "No se encontró server/scripts/run_dev.py junto al proyecto.",
		}

	var py_candidates: Array[String] = []
	if is_win:
		py_candidates.append(server_dir.path_join(".venv/Scripts/python.exe"))
		py_candidates.append(project_root.path_join("../temp/venv/Scripts/python.exe"))
	else:
		py_candidates.append(server_dir.path_join(".venv/bin/python3"))
		py_candidates.append(server_dir.path_join(".venv/bin/python"))

	for py in py_candidates:
		if FileAccess.file_exists(py):
			return {
				"ok": true,
				"executable": py,
				"args": PackedStringArray([run_dev_path, "--port", str(port)]),
			}

	var fallback_py := "python" if is_win else "python3"
	return {
		"ok": true,
		"executable": fallback_py,
		"args": PackedStringArray([run_dev_path, "--port", str(port)]),
	}


# ============================================================================
# CONEXIÓN, RECONEXIÓN Y MENSAJES DE LOBBY / PARTIDA
# ============================================================================

func connect_to_server(p_url: String = DEFAULT_URL, p_player_name: String = "Jugador") -> Error:
	close()
	url = _normalize_url(p_url)
	player_name = p_player_name.strip_edges()
	if player_name.is_empty():
		player_name = "Jugador"
	session_token = ""
	player_id = ""
	room_code = ""
	reset_match_state()
	_seq = 0
	_hello_sent = false
	_had_opened = false
	_use_reconnect_auth = false
	_last_state = -1
	_heartbeat_elapsed = 0.0

	return _open_socket()


func reconnect_session() -> Error:
	if session_token.is_empty():
		return connect_to_server(url, player_name)
	close()
	_hello_sent = false
	_had_opened = false
	_use_reconnect_auth = true
	_last_state = -1
	_heartbeat_elapsed = 0.0
	return _open_socket()


func _open_socket() -> Error:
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
	_had_opened = false
	_last_state = -1
	connection_state = WebSocketPeer.STATE_CLOSED
	connection_state_changed.emit(connection_state)


func reset_match_state() -> void:
	is_network_match = false
	is_host = false
	local_seat_id = -1
	seat_map = []
	match_id = ""
	match_seed = 0
	latest_view = {}
	latest_events = []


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
	if is_open() and not room_code.is_empty():
		send_message("LEAVE_ROOM", {})
	room_code = ""
	reset_match_state()


func set_ready(ready: bool) -> void:
	send_message("SET_READY", {"ready": ready})


func start_match() -> void:
	send_message("START_MATCH", {})


func list_rooms(page: int = 1) -> void:
	send_message("LIST_ROOMS", {"page": page})


func request_snapshot() -> void:
	send_message("REQUEST_SNAPSHOT", {})


func send_game_command(cmd_type: String, data: Dictionary = {}) -> void:
	send_message(cmd_type, data)


func send_host_state(
	views_by_player_id: Dictionary,
	events: Array = [],
	ack: int = 0,
	rejected: Dictionary = {}
) -> void:
	var payload: Dictionary = {
		"events": events,
		"ack": ack,
	}
	if not views_by_player_id.is_empty():
		payload["views"] = views_by_player_id
	if not rejected.is_empty():
		payload["rejected"] = rejected
	send_message("HOST_PUSH_STATE", payload)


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
			if payload.has("host"):
				is_host = str(payload.get("host", "")) == player_id
			room_state_received.emit(payload)
		"ROOM_LIST":
			room_list_received.emit(payload.get("rooms", []))
		"PLAYER_JOINED":
			player_joined.emit(payload)
		"PLAYER_LEFT":
			var leaving: Dictionary = payload.get("player", {}) if payload.get("player", {}) is Dictionary else {}
			if str(leaving.get("player_id", "")) == player_id:
				room_code = ""
				reset_match_state()
			player_left.emit(payload)
		"MATCH_STARTED":
			match_id = str(payload.get("match_id", ""))
			match_seed = int(payload.get("seed", 0))
			seat_map = payload.get("seat_map", []) if payload.get("seat_map", []) is Array else []
			is_host = str(payload.get("host", "")) == player_id
			local_seat_id = int(payload.get("seat_id", -1))
			if local_seat_id <= 0:
				local_seat_id = _resolve_seat_id(player_id)
			is_network_match = true
			latest_view = {}
			latest_events = []
			match_started.emit(payload)
		"STATE_PATCH":
			var patch_view = payload.get("view", {})
			if patch_view is Dictionary and not patch_view.is_empty():
				latest_view = patch_view
			var ev = payload.get("events", [])
			latest_events = ev if ev is Array else []
			state_patch_received.emit(payload)
		"STATE_SNAPSHOT":
			var snap_view = payload.get("view", {})
			if snap_view is Dictionary and not snap_view.is_empty():
				latest_view = snap_view
			state_snapshot_received.emit(payload)
		"CMD_FORWARD":
			command_forwarded.emit(payload)
		"ERROR":
			server_error.emit(str(payload.get("code", "ERROR")), str(payload.get("message", "Error del servidor.")))
		"COMMAND_REJECTED":
			server_error.emit(str(payload.get("code", "COMMAND_REJECTED")), str(payload.get("message", "Jugada rechazada.")))
		"PING":
			_send_envelope("PONG", {"t": payload.get("t", Time.get_unix_time_from_system())}, room, 0)

	message_received.emit(type, payload, room)


func _resolve_seat_id(pid: String) -> int:
	for entry in seat_map:
		if entry is Dictionary and str(entry.get("player_id", "")) == pid:
			return int(entry.get("seat_id", -1))
	return -1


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
