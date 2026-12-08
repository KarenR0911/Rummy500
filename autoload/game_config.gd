extends Node
const SKIN := "wheel"   # Se realiza la selección de skin por juego

# Datos elegidos en la pantalla de configuración local.
var local_player_count: int = 2
var local_player_names: Array[String] = []

# Modo elegido en lobby.tscn: "create" o "join". network_lobby lo usa para
# enfocar la sección correcta y mostrar un estado inicial coherente.
var network_mode: String = ""
