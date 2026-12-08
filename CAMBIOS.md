# Rommy 500 · Cambios para alinear el código con el PDF de reglas

Los archivos de este zip van en la misma ruta dentro del proyecto (res://core/..., res://ui/..., etc.) y reemplazan a los existentes.
IMPORTANTE: estos cambios no se pudieron ejecutar en Godot (no estaba disponible). Corre primero:
  godot --headless -s tests/rules_tests.gd
  godot --headless -s tests/local_players_smoke.gd
  godot --headless -s tests/table_smoke.gd

## Reglas cambiadas (según el PDF)
1. Tamaños mínimos: trío ≥ 3 cartas (sin tope), seguidilla ≥ 4 (tope 14, el camino A..A).
   Rondas: R1 mín. 7; R2 entre 8 y 14; R3 mín. 9; R4 mín. 10. Esto también arregla "pegar cartas",
   que antes siempre se rechazaba porque el trío/seguidilla ya estaba en su tamaño exacto.
   (core/rules/rules_config.gd, meld_validator.gd)
2. Mazos: 3 jugadores → 3 mazos, 4–6 → 4, 7–9 → 5, 10–11 → 6 (2 jugadores, solo duelo final → 3).
   (core/rules/rules_config.gd)
3. Se quitó la exigencia de tríos con valores distintos en la ronda 3, que el PDF no tiene.
   (core/rules/round_requirements.gd)
4. Ronda 4 / duelo final (Rommy 500): se baja TODA la mano de una vez, sin descarte final.
   Los turnos que no cierran roban y descartan normalmente (antes no se podía descartar y el turno
   solo podía cederse). Bandera RulesConfig.all_at_once_allows_discard = false vuelve al comportamiento anterior.
   (core/rules/rules_config.gd, rules_engine.gd, commands/command_pass_turn.gd)
5. Roles Mano y Porra: sorteo inicial (cada jugador saca una carta; gana la de más puntos, los empates repiten),
   el Mano juega primero, el Porra está a su izquierda (juega justo antes) y reparte. En cada ronda
   el rol pasa al siguiente jugador en competencia en sentido antihorario (el orden de turnos).
   Se guardan en MatchState (mano_id, porra_id, role_draw) y la mesa muestra [Mano]/[Porra].
   (core/match/match_state.gd, match_factory.gd, ui/screens/table/table_controller.gd)
6. Si la primera carta del descarte es un joker, se la queda el jugador con el primer turno: empieza en fase
   ACTION con 11 cartas y no puede descartar ese mismo joker. (core/match/match_factory.gd)
7. Servidor y lobby: hasta 11 jugadores por sala (server/rommy/config.py, room_manager.py, README,
   ui/screens/network_lobby/network_lobby.gd, autoload/network_manager.gd).

## Tests
- tests/rules_tests.gd reescrito para el nuevo reglamento (tamaños, mazos, patrones de ronda, pegar cartas,
  Rommy 500, roles, joker inicial, compra del descarte).
- local_players_smoke.gd y table_smoke.gd ya no asumen que el primer turno empieza en DRAW con 10 cartas.

## Interpretaciones que conviene confirmar con el equipo
- Ronda 4: el PDF dice "bajar todo de una vez, sin descarte final" y "la carta que se roba debe completar las 10 cartas".
  Se implementó como: tras robar se bajan TODAS las cartas de la mano (mínimo 10), sin descartar.
- Sentido antihorario: se tomó el orden de turnos (el que descarta antes es el jugador a tu izquierda).
- Mano y Porra: el Mano queda a la derecha del repartidor (Porra) y juega primero.
- Seguidilla A..A completa de 14 cartas sigue rechazada (el As no puede ser bajo y alto a la vez).

## Pendiente / no incluido
- Mesa local (hotseat) sigue limitada a 6 jugadores (local_setup.tscn tiene 6 campos de nombre).
- El servidor Python aún no tiene lógica de juego (RulesEngine); solo salas y protocolo.
- min_players sigue en 2 (necesario para el duelo final y las pruebas).

## Multijugador LAN entre dispositivos (diciembre 2026)
- `autoload/network_manager.gd`: si el usuario escribe solo la IP, se agrega
  automáticamente el puerto 8765 y la ruta `/ws`. Antes se intentaba el puerto 80
  y la conexión fallaba desde cualquier otro dispositivo. También se normalizan
  `http/https`, barras finales e IPv6.
- `ui/screens/network_lobby/network_lobby.gd`: en Android ya no se precarga
  `127.0.0.1`; se muestra un placeholder con la IP LAN. Se guardan la última URL
  y el nombre en `user://network_lobby.cfg` para no reescribirlos en cada prueba.
- `ui/screens/lobby/lobby_screen.gd` + `autoload/game_config.gd`: los botones
  Crear sala y Unirse a sala indican el modo y el lobby enfoca la sección correcta.
- `iniciar_servidor.ps1`: crea el entorno virtual, instala dependencias, abre el
  firewall y muestra la URL LAN real.
- `tests/network_url_tests.gd`: prueba la normalización de URLs.
- `tests/network_smoke.gd`: acepta `ROMMY_WS_URL` para probar la ruta LAN real.
- `PRESENTACION_LAN.md`: guía de crear/unirse entre PC y Android.
- `export_presets.cfg` + `project.godot`: preset Android, icono y ETC2/ASTC.
