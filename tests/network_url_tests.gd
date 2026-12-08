extends SceneTree
## tests/network_url_tests.gd
## Verifica la normalización de la URL del servidor LAN sin abrir sockets.

var _failures: int = 0


func _initialize() -> void:
	var manager = load("res://autoload/network_manager.gd").new()

	_expect(manager.call("_normalize_url", "192.168.0.140") == "ws://192.168.0.140:8765/ws", "IP sola agrega puerto 8765 y /ws")
	_expect(manager.call("_normalize_url", "192.168.0.140:9000") == "ws://192.168.0.140:9000/ws", "IP con puerto personalizado conserva el puerto")
	_expect(manager.call("_normalize_url", "ws://192.168.0.140:8765/ws") == "ws://192.168.0.140:8765/ws", "URL completa no cambia")
	_expect(manager.call("_normalize_url", "ws://192.168.0.140:8765/") == "ws://192.168.0.140:8765/ws", "barra final se normaliza a /ws")
	_expect(manager.call("_normalize_url", "http://192.168.0.140:8765") == "ws://192.168.0.140:8765/ws", "http se convierte a ws")
	_expect(manager.call("_normalize_url", "https://192.168.0.140") == "wss://192.168.0.140:8765/ws", "https se convierte a wss")
	_expect(manager.call("_normalize_url", "ws://[::1]/ws") == "ws://[::1]:8765/ws", "IPv6 sin puerto agrega 8765")
	_expect(manager.call("_normalize_url", "") == manager.DEFAULT_URL, "URL vacía usa el valor por defecto")

	manager.free()
	if _failures == 0:
		print("OK: pruebas de URL de red pasadas.")
		quit(0)
	else:
		push_error("FALLARON %d pruebas de URL de red." % _failures)
		quit(1)


func _expect(condition: bool, label: String) -> void:
	if condition:
		print("OK: " + label)
	else:
		_failures += 1
		push_error("FALLO: " + label)
