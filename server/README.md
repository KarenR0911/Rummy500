# Rommy 500 — Servidor Multijugador (Lobby LAN / WSS)

Servidor autoritativo en Python (FastAPI + WebSockets + asyncio) implementado bajo el estándar **Protocolo v1** para partidas multijugador en red local (LAN) y WSS.

## Estructura del entregable
- `rommy/config.py`: Puertos, límites del protocolo v1 y detección de IP LAN.
- `rommy/net/errors.py`: Constantes estables de error y constructores de Envelope v1.
- `rommy/net/protocol.py`: Validación estricta de Envelope (6 llaves, ≤ 64 KB, anti-`pickle`, `VERSION_MISMATCH`).
- `rommy/net/auth.py`: Hash criptográfico Argon2id sobre la llave `"password"` (`asyncio.to_thread`).
- `rommy/net/rate_limit.py`: Ventana deslizante de 10 comandos/segundo por sesión y por sala sobre frames WebSocket (`RATE_LIMITED`).
- `rommy/net/ws_server.py`: Endpoint `/ws`, latidos `PING`/`PONG` cada 20 s (`{"t": ...}`), modo LAN (`ws://`) y soporte opcional TLS (`wss://`).
- `rommy/app/player_session.py`: `session_token`, `WELCOME`, reconexión `AUTH` (gracia 120 s) e idempotencia por `last_seq`.
- `rommy/app/game_room.py`: Sala aislada en RAM, asientos, `host`, `ready`, broadcasts y punto de acople para `RulesEngine`.
- `rommy/app/room_manager.py`: Creación (código de 6 caracteres), saneamiento HTML (≤ 20 caracteres), capacidad 2–11 jugadores, unión, listado y limpieza de salas vacías.
- `rommy/app/match_service.py`: Orquestador completo del Lobby (`HELLO`, `AUTH`, `LIST_ROOMS`, `CREATE_ROOM`, `JOIN_ROOM`, `LEAVE_ROOM`, `SET_READY`, `START_MATCH`, `REQUEST_SNAPSHOT`).
- `rommy/app/view_factory.py`: Proyección anti-cheat `ViewFactory.project(state, player_id)` + `STATE_PATCH` / `STATE_SNAPSHOT`.
- `rommy/persistence/repository.py`: Repositorio en memoria para salas activas.
- `scripts/run_dev.py`: Lanzador rápido para LAN (imprime `ws://<IP_LAN>:8765/ws`).

## Instalación de dependencias
Desde `server/`:
```powershell
python -m venv .venv
.venv\Scripts\python.exe -m pip install -r requirements.txt
```

## Arrancar el servidor en LAN
Desde `server/`:
```powershell
.venv\Scripts\python.exe scripts/run_dev.py
```
El servidor escuchará en `0.0.0.0:8765` e imprimirá la URL LAN exacta (`ws://<TU_IP_LAN>:8765/ws`) para conectar los clientes Godot (`WebSocketPeer`) de la misma red Wi-Fi.
