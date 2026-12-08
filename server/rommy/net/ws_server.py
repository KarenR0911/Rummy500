"""Servidor asíncrono WebSocket (LAN ws:// y TLS wss://) con FastAPI y Uvicorn.

Expone el endpoint /ws, gestiona latidos PING/PONG cada 20 segundos, valida
mensajes con protocol.py, aplica rate limiting y despacha eventos al Lobby.
"""

from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager
import logging
import time
from pathlib import Path
from typing import Any, Awaitable, Callable, Set

import uvicorn
from fastapi import FastAPI, WebSocket, WebSocketDisconnect

from rommy.net.errors import (
    INVALID_TRANSPORT,
    RommyError,
    build_envelope,
    build_error_envelope,
)
from rommy.net.protocol import Envelope, intercept_message
from rommy.net.rate_limit import WebSocketRateLimiter

# Constantes de endpoint y latidos WebSocket:
WS_ENDPOINT: str = "/ws"
PING: str = "PING"
PONG: str = "PONG"
HEARTBEAT_KEY: str = "t"
HEARTBEAT_INTERVAL: int = 20

ModuleHandler = Callable[[WebSocket, Envelope], Awaitable[None]]
DisconnectHandler = Callable[[WebSocket], Awaitable[None]]


def _build_heartbeat(
    msg_type: str,
    t_value: float | int | None = None,
    *,
    room: str | None = "",
    seq: int = 0,
    msg_id: str | None = None,
) -> dict[str, Any]:
    """Construye un mensaje PING o PONG en Envelope v1 cuyo payload contiene únicamente 't'."""
    return build_envelope(
        msg_type,
        {HEARTBEAT_KEY: time.time() if t_value is None else t_value},
        room=room,
        seq=seq,
        msg_id=msg_id,
    )


class ConnectionPipeline:
    """Tubería autónoma WebSocket que mantiene viva la conexión y permite acoplar otros módulos."""

    def __init__(self, rate_limiter: WebSocketRateLimiter | None = None) -> None:
        self.heartbeat_interval = HEARTBEAT_INTERVAL
        self.rate_limiter = rate_limiter or WebSocketRateLimiter()
        self.active_connections: Set[WebSocket] = set()
        self._modules: list[ModuleHandler] = []
        self._disconnect_handlers: list[DisconnectHandler] = []
        self._awaiting_pong: dict[WebSocket, bool] = {}

    def connect_module(self, handler: ModuleHandler) -> ModuleHandler:
        """Permite a otros módulos suscribirse de inmediato a los mensajes entrantes."""
        self._modules.append(handler)
        return handler

    def on_disconnect(self, handler: DisconnectHandler) -> DisconnectHandler:
        """Permite notificar a los módulos cuando un cliente pierde la conexión."""
        self._disconnect_handlers.append(handler)
        return handler

    async def send_json(self, websocket: WebSocket, data: dict[str, Any]) -> bool:
        """Envía un diccionario JSON a un cliente conectado."""
        if websocket not in self.active_connections:
            return False
        try:
            await websocket.send_json(data)
            return True
        except Exception:
            await self.disconnect(websocket)
            return False

    async def handle_client(self, websocket: WebSocket) -> None:
        """Gestiona el ciclo de vida de la conexión en /ws y su latido autónomo."""
        await websocket.accept()
        self.active_connections.add(websocket)
        self._awaiting_pong[websocket] = False
        host = websocket.client.host if websocket.client else "unknown"
        conn_key = f"ws:{host}:{id(websocket)}"

        heartbeat_task = asyncio.create_task(self._heartbeat_loop(websocket))
        try:
            while websocket in self.active_connections:
                raw_event = await websocket.receive()
                if raw_event.get("type") == "websocket.disconnect":
                    break

                if raw_event.get("text") is not None:
                    raw_data: bytes | str = raw_event["text"]
                elif raw_event.get("bytes") is not None:
                    raw_data = raw_event["bytes"]
                else:
                    await self.send_json(
                        websocket,
                        build_error_envelope(INVALID_TRANSPORT, "Frame WebSocket no soportado."),
                    )
                    continue

                # 1. Validación estricta (64 KB, UTF-8, anti-pickle, 6 llaves, VERSION_MISMATCH)
                try:
                    envelope = intercept_message(raw_data)
                except RommyError as exc:
                    await self.send_json(
                        websocket,
                        build_error_envelope(exc.code, exc.message),
                    )
                    continue

                # 2. Rate limiting sobre frames WebSocket (PONG no consume cuota)
                if envelope.type != PONG:
                    try:
                        await self.rate_limiter.enforce_ws(conn_key, envelope.room or None)
                    except RommyError as exc:
                        await self.send_json(
                            websocket,
                            build_error_envelope(
                                exc.code,
                                exc.message,
                                room=envelope.room,
                                seq=envelope.seq,
                                msg_id=envelope.id,
                            ),
                        )
                        continue

                # 3. Latidos PING / PONG
                if envelope.type == PING:
                    t_val = envelope.payload[HEARTBEAT_KEY]
                    await self.send_json(
                        websocket,
                        _build_heartbeat(
                            PONG,
                            t_val,
                            room=envelope.room,
                            seq=envelope.seq,
                            msg_id=envelope.id,
                        ),
                    )
                    continue

                if envelope.type == PONG:
                    self._awaiting_pong[websocket] = False
                    continue

                # 4. Despacho a módulos conectados (Lobby / MatchService)
                for module_handler in self._modules:
                    try:
                        await module_handler(websocket, envelope)
                    except RommyError as exc:
                        await self.send_json(
                            websocket,
                            build_error_envelope(
                                exc.code,
                                exc.message,
                                room=envelope.room,
                                seq=envelope.seq,
                                msg_id=envelope.id,
                            ),
                        )
                        break

        except (WebSocketDisconnect, RuntimeError):
            pass
        finally:
            heartbeat_task.cancel()
            await self.rate_limiter.clear_session(conn_key)
            await self.disconnect(websocket)

    async def _heartbeat_loop(self, websocket: WebSocket) -> None:
        """Envía PING cada 20 segundos y cierra la conexión si no se recibió PONG."""
        loop = asyncio.get_running_loop()
        next_tick = loop.time() + self.heartbeat_interval

        try:
            while websocket in self.active_connections:
                await asyncio.sleep(max(0.0, next_tick - loop.time()))
                if websocket not in self.active_connections:
                    break

                if self._awaiting_pong.get(websocket, False):
                    await self.disconnect(websocket)
                    break

                self._awaiting_pong[websocket] = True
                if not await self.send_json(websocket, _build_heartbeat(PING)):
                    break

                next_tick += self.heartbeat_interval
        except asyncio.CancelledError:
            return

    async def disconnect(self, websocket: WebSocket) -> None:
        """Elimina la conexión activa, avisa a los módulos y cierra el socket."""
        if websocket not in self.active_connections:
            return
        self.active_connections.discard(websocket)
        self._awaiting_pong.pop(websocket, None)
        for handler in self._disconnect_handlers:
            try:
                await handler(websocket)
            except Exception:
                logging.exception("Error en on_disconnect")
        try:
            await websocket.close()
        except Exception:
            pass


def create_app() -> tuple[FastAPI, ConnectionPipeline]:
    """Instancia la aplicación FastAPI con el endpoint exacto /ws conectado al Lobby."""
    from rommy.app.match_service import MatchService

    ws_pipeline = ConnectionPipeline()
    match_service = MatchService(pipeline=ws_pipeline)
    ws_pipeline.connect_module(match_service.handle_envelope)
    ws_pipeline.on_disconnect(match_service.handle_disconnect)

    @asynccontextmanager
    async def lifespan(_app: FastAPI):
        cleanup_task = asyncio.create_task(match_service.run_cleanup_loop())
        try:
            yield
        finally:
            cleanup_task.cancel()
            try:
                await cleanup_task
            except asyncio.CancelledError:
                pass

    fastapi_app = FastAPI(lifespan=lifespan)

    @fastapi_app.websocket(WS_ENDPOINT)
    async def websocket_endpoint(websocket: WebSocket) -> None:
        await ws_pipeline.handle_client(websocket)

    fastapi_app.state.pipeline = ws_pipeline
    fastapi_app.state.match_service = match_service
    return fastapi_app, ws_pipeline


app, pipeline = create_app()


def build_uvicorn_config(
    host: str = "0.0.0.0",
    port: int = 8765,
    certfile: str | Path | None = None,
    keyfile: str | Path | None = None,
    fastapi_app: FastAPI = app,
) -> uvicorn.Config:
    """Configura Uvicorn para LAN (ws://) o con TLS (wss://) cuando se pasan certificados."""
    ssl_kwargs: dict[str, Any] = {}
    if certfile is not None or keyfile is not None:
        if not certfile or not keyfile:
            raise FileNotFoundError("Se requieren 'certfile' y 'keyfile' válidos para TLS/WSS.")
        cert_path, key_path = Path(certfile), Path(keyfile)
        if not cert_path.is_file() or not key_path.is_file():
            raise FileNotFoundError("Se requieren 'certfile' y 'keyfile' válidos para TLS/WSS.")
        ssl_kwargs["ssl_certfile"] = str(cert_path)
        ssl_kwargs["ssl_keyfile"] = str(key_path)

    return uvicorn.Config(
        app=fastapi_app,
        host=host,
        port=port,
        ws="websockets-sansio",
        ws_max_size=256 * 1024,
        ws_ping_interval=None,
        ws_ping_timeout=None,
        **ssl_kwargs,
    )


def run_wss_server(
    host: str = "0.0.0.0",
    port: int = 8765,
    certfile: str | Path | None = None,
    keyfile: str | Path | None = None,
) -> None:
    """Inicia el servidor asíncrono WebSocket (LAN por defecto, WSS si se indican certificados)."""
    config = build_uvicorn_config(
        host=host,
        port=port,
        certfile=certfile,
        keyfile=keyfile,
        fastapi_app=app,
    )
    uvicorn.Server(config).run()


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO)
    run_wss_server()
