extends SceneTree
## tests/network_smoke.gd
## Prueba de integración opcional contra `server/scripts/run_dev.py` encendido:
##   godot --headless -s tests/network_smoke.gd

var _failures: int = 0
var _room_state_host: Dictionary = {}
var _room_state_guest: Dictionary = {}
var _guest_match: Dictionary = {}
var _server_url: String = "ws://127.0.0.1:8765/ws"


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var env_url := OS.get_environment("ROMMY_WS_URL").strip_edges()
	if not env_url.is_empty():
		_server_url = env_url
	print("Servidor de prueba: " + _server_url)

	await create_timer(1.0).timeout
	var host := root.get_node_or_null("NetworkManager")
	_expect(host != null, "NetworkManager está registrado como autoload")
	if host == null:
		_finish()
		return

	host.connect("room_state_received", _on_host_room_state)
	host.call("connect_to_server", _server_url, "GodotHost")
	var host_connected := await _wait_until(func(): return str(host.get("player_id")) != "", 8.0)
	_expect(host_connected, "el servidor responde WELCOME al host")
	if not host_connected:
		_finish()
		return

	host.call("create_room", "Sala Smoke", 4, "wheel")
	var created := await _wait_until(func(): return str(host.get("room_code")) != "", 5.0)
	_expect(created, "CREATE_ROOM devuelve ROOM_STATE con código")
	if not created:
		_finish()
		return
	var code := str(host.get("room_code"))
	_expect(code.length() == 6, "el código de sala tiene 6 caracteres")

	var guest = load("res://autoload/network_manager.gd").new()
	root.add_child(guest)
	guest.connect("room_state_received", _on_guest_room_state)
	guest.connect("match_started", _on_guest_match)
	guest.call("connect_to_server", _server_url, "GodotGuest")
	var guest_connected := await _wait_until(func(): return str(guest.get("player_id")) != "", 8.0)
	_expect(guest_connected, "el servidor responde WELCOME al segundo cliente")

	if guest_connected:
		guest.call("join_room", code)
		var joined := await _wait_until(func(): return str(_room_state_guest.get("code", "")) == code, 5.0)
		_expect(joined, "el segundo cliente se une a la sala")
		if joined:
			host.call("set_ready", true)
			guest.call("set_ready", true)
			var all_ready := await _wait_until(func(): return _all_ready(_room_state_host, 2), 5.0)
			_expect(all_ready, "ambos jugadores aparecen listos")

			if all_ready:
				host.call("start_match")
				var started := await _wait_until(func(): return not _guest_match.is_empty(), 8.0)
				_expect(started, "START_MATCH llega al segundo cliente")
				if started:
					var view: Dictionary = _guest_match.get("view", {})
					_expect(str(view.get("phase", "")) == "WAITING_ENGINE", "el servidor informa fase WAITING_ENGINE")
				guest.call("leave_room")
				await create_timer(0.2).timeout
		guest.call("close")
		guest.queue_free()

	host.call("list_rooms")
	await create_timer(0.3).timeout
	host.call("leave_room")
	await create_timer(0.3).timeout
	host.call("close")
	_finish()


func _on_host_room_state(payload: Dictionary) -> void:
	_room_state_host = payload


func _on_guest_room_state(payload: Dictionary) -> void:
	_room_state_guest = payload


func _on_guest_match(payload: Dictionary) -> void:
	_guest_match = payload


func _all_ready(state: Dictionary, expected_players: int) -> bool:
	var players: Array = state.get("players", [])
	if players.size() < expected_players:
		return false
	for raw_player in players:
		if raw_player is Dictionary and not bool(raw_player.get("ready", false)):
			return false
	return true


func _wait_until(predicate: Callable, timeout: float) -> bool:
	var elapsed := 0.0
	while elapsed < timeout:
		if predicate.call():
			return true
		await create_timer(0.1).timeout
		elapsed += 0.1
	return false


func _finish() -> void:
	if _failures == 0:
		print("OK: smoke test de red pasado.")
		quit(0)
	else:
		push_error("FALLARON %d comprobaciones de red." % _failures)
		quit(1)


func _expect(condition: bool, label: String) -> void:
	if condition:
		print("OK: " + label)
	else:
		_failures += 1
		push_error("FALLO: " + label)
