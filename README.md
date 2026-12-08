# Rommy 500

Cliente Godot 4.7 de **The Wheel** y **Domain of Fire** con una sola lógica de juego y dos pieles visuales. La entrega actual incluye una partida local completa para 2 a 6 jugadores y un lobby LAN que habla el Protocolo v1 del servidor Python de `server/`.

## Estado actual

Fecha de integración: **1 de diciembre de 2026**.

### Funciona

- [x] Proyecto Godot 4.7 con renderer **Compatibility (GL)**, ventana redimensionable y modo `canvas_items` / `expand`.
- [x] Dos pieles cargables: `wheel` y `domain`, con menú, lobby, música, botones y arte de cartas.
- [x] Autoloads `GameConfig`, `SkinManager`, `AudioManager` y `NetworkManager`.
- [x] Menú principal, modal de reglas, lobby y navegación entre pantallas.
- [x] Partida local hotseat de **2 a 6 jugadores** con nombres configurables.
- [x] Mesa con mano, mesa, asientos, robo del mazo, toma del descarte, bajada, extensión, compra y siguiente ronda.
- [x] Motor de reglas centralizado en `core/`: mazos, tríos, seguidillas, jokers, As, rondas, puntaje y cierre de partida.
- [x] Compra del descarte activa, con carta de castigo y sin alterar el turno activo.
- [x] Lobby LAN: conexión WebSocket, crear sala, unirse, listar, marcar listo, iniciar y salir.
- [x] Pruebas headless de reglas, mesa local, configuración de 2/4/6 jugadores y red.

### Frontera de la entrega

- La **partida LAN** todavía no está acoplada al motor. El servidor acepta el lobby y responde `MATCH_STARTED` con fase `WAITING_ENGINE`.
- El **host autoritativo LAN en GDScript** es la siguiente fase; el relay Python queda para después.
- No hay CI ni suite de pruebas en el remoto; los scripts de `tests/` se ejecutan localmente.
- Extender una jugada existente no produce una combinación válida porque los tamaños son exactos: trío de 3 y seguidilla de 4.
- La skin se cambia en `autoload/game_config.gd`; todavía no hay selector dentro del juego.

## Reglas v1

| Tema | Decisión |
|---|---|
| Jugadores | 2 a 6 |
| Mazos | 2 mazos para 2–3 jugadores; 3 mazos para 4–6 |
| Composición | 52 cartas + 2 jokers por mazo |
| Mano inicial | 10 cartas |
| Trío | Exactamente 3 cartas del mismo valor |
| Seguidilla | Exactamente 4 cartas consecutivas del mismo palo |
| As | Bajo o alto, nunca ambos a la vez |
| Jokers | Permitidos; no van en los extremos ni pegados a otro joker |
| Ronda 1 | 1 trío + 1 seguidilla |
| Ronda 2 | 2 seguidillas |
| Ronda 3 | 3 tríos de valores distintos |
| Ronda 4 | 2 tríos + 1 seguidilla |
| Rommy 500 | 2 jugadores en competencia; no se descarta si la mano no queda vacía |
| Compra del descarte | Activada, fuera de turno, con una carta de castigo |
| Puntaje | 2–9 = 5; 10/J/Q/K = 10; As = 15; joker = 25 |
| Eliminación | Al llegar a 500 puntos |

Los valores están en `core/rules/rules_config.gd`. Ninguna pantalla ni comando debe repetir estos números.

## Cómo ejecutar

1. Abrir el proyecto con **Godot 4.7.x**.
2. Verificar que el renderer sea **Compatibility**.
3. Ejecutar la escena principal con **F5**.
4. En el lobby, usar **PARTIDA LOCAL** para configurar de 2 a 6 jugadores, o **Crear sala** / **Unirse a sala** para el lobby LAN.
5. Para cambiar de piel, editar `autoload/game_config.gd` y poner `"domain"` o `"wheel"`.

Para el multijugador en varios dispositivos, arrancar el servidor con
`iniciar_servidor.ps1` y usar la URL LAN que imprime. La guía completa está en
[`PRESENTACION_LAN.md`](PRESENTACION_LAN.md).

## Pruebas

Con Godot 4.7.2 en el `PATH` o con la ruta al ejecutable:

```powershell
godot --headless --path . -s res://tests/rules_tests.gd
godot --headless --path . -s res://tests/table_smoke.gd
godot --headless --path . -s res://tests/local_players_smoke.gd
godot --headless --path . -s res://tests/network_url_tests.gd
```

La prueba de red necesita el servidor encendido:

```powershell
cd server
python -m pip install -r requirements.txt
python scripts/run_dev.py --port 8765
```

En otra terminal:

```powershell
godot --headless --path . -s res://tests/network_smoke.gd
```

La prueba de red usa dos clientes: el host crea una sala, el segundo se une, ambos se marcan listos y el host inicia. El segundo cliente debe recibir `MATCH_STARTED` con fase `WAITING_ENGINE`. Las cuatro pruebas pasaron con Godot 4.7.2-stable y Python 3.15.

Para probar la ruta LAN real en lugar de loopback:

```powershell
$env:ROMMY_WS_URL="ws://192.168.0.140:8765/ws"
godot --headless --path . -s res://tests/network_smoke.gd
```

## Red LAN

- `server/` es el servidor FastAPI + WebSocket del Protocolo v1.
- `autoload/network_manager.gd` es el cliente: Envelope de 6 llaves, `HELLO`, `WELCOME`, salas, `SET_READY`, `START_MATCH`, `PING`/`PONG` y errores.
- `ui/screens/network_lobby/` es la pantalla de conexión y sala.
- El servidor escucha por defecto en `0.0.0.0:8765` y el endpoint es `/ws`.
- En LAN, los clientes usan algo como `ws://192.168.1.10:8765/ws`.
- `server/` responde hoy `INVALID_PHASE` a los comandos `CMD_*`; la mesa LAN necesita un host autoritativo que aplique comandos y proyecte snapshots por jugador.

## Ramas

- `main`: versión estable.
- `integration`: integración de backend, frontend y red para esta entrega.
- `development`: integración del equipo cuando la entrega esté verificada.
- Ramas de trabajo: `<departamento>/<tipo>/<descripcion-corta>`.

Departamentos: `red`, `diseno`, `backend`, `testing`.

No se hace commit directo a `main` ni a `development`. Antes de abrir un PR, ejecutar las pruebas y describir qué se probó.

## Equipo

- **Red**: protocolo, WebSocket, lobby, reconexión y sincronización.
- **Diseño**: UI, pieles, arte, animaciones y experiencia visual.
- **Backend**: reglas, comandos, estado, puntaje y servidor autoritativo.
- **Testing**: pruebas manuales, scripts headless, casos borde y reportes.

## Documentos

- `Rommy500_Arquitectura.html`: arquitectura, reglas y estado de integración.
- `Rommy500_Guia_Equipo.html`: recorrido por clases, escenas y archivos.
- `Informe Técnico de Red - Proyecto Rommy.docx`: auditoría de red y estado del protocolo.
- `Rommy500_Blueprint_Clases.html`: blueprint de clases y contratos.
