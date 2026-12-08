"""Orquestador central del Lobby multijugador y puente de partida LAN.

Enruta los mensajes del Protocolo v1 entre la tubería WebSocket, las sesiones
de jugador, el gestor de salas y la proyección de vistas filtradas.
"""

from __future__ import annotations

import asyncio
import copy
from typing import TYPE_CHECKING, Any

from fastapi import WebSocket

from rommy.app import player_session
from rommy.app.game_room import STATUS_IN_GAME
from rommy.app.player_session import PlayerSession
from rommy.app.room_manager import RoomManager
from rommy.app.view_factory import ViewFactory
from rommy.config import PROTOCOL_VERSION, SESSION_CLEANUP_INTERVAL_SECONDS
from rommy.net.errors import (
    INVALID_PAYLOAD,
    INVALID_PHASE,
    NOT_AUTHENTICATED,
    NOT_HOST,
    NOT_IN_ROOM,
    ROOM_NOT_FOUND,
    SESSION_EXPIRED,
    VERSION_MISMATCH,
    AuthError,
    ProtocolError,
    RoomError,
    build_command_rejected_envelope,
    build_envelope,
    build_error_envelope,
)
from rommy.net.protocol import Envelope

if TYPE_CHECKING:
    from rommy.net.ws_server import ConnectionPipeline


class MatchService:
    """Enruta todos los comandos del protocolo v1 entre player_session y RoomManager."""

    def __init__(
        self,
        *,
        pipeline: ConnectionPipeline | None = None,
        room_manager: RoomManager | None = None,
    ) -> None:
        self.pipeline = pipeline
        self.room_manager = room_manager or RoomManager()

    async def _send(self, websocket: WebSocket, message: dict[str, Any]) -> None:
        if self.pipeline is not None:
            await self.pipeline.send_json(websocket, message)
        else:
            await websocket.send_json(message)

    def _resolve_player_name(self, payload: dict[str, Any], fallback: str = "Jugador") -> str:
        raw = payload.get("player_name") or payload.get("username")
        if raw is None or raw == "":
            return fallback
        return self.room_manager._limpieza_nombre(raw)

    def _ensure_session(
        self,
        websocket: WebSocket,
        payload: dict[str, Any],
    ) -> PlayerSession:
        session = player_session.get_session_by_websocket(websocket)
        if session is not None:
            if payload.get("player_name"):
                session.player_name = self._resolve_player_name(payload, fallback=session.player_name)
            return session

        player_name = self._resolve_player_name(payload)
        session, _ = player_session.create_session(
            player_name=player_name,
            websocket=websocket,
        )
        return session

    async def handle_envelope(self, websocket: WebSocket, envelope: Envelope) -> None:
        msg_type = envelope.type
        payload = envelope.payload

        if msg_type == "HELLO":
            await self._handle_hello(websocket, envelope)
            return

        if msg_type == "AUTH":
            await self._handle_auth(websocket, envelope)
            return

        if msg_type == "LIST_ROOMS":
            await self._handle_list_rooms(websocket, envelope)
            return

        if msg_type == "CREATE_ROOM":
            session = self._ensure_session(websocket, payload)
            await self._run_idempotent(
                websocket,
                session,
                envelope,
                lambda: self._exec_create_room(session, envelope),
            )
            return

        if msg_type == "JOIN_ROOM":
            session = self._ensure_session(websocket, payload)
            await self._run_idempotent(
                websocket,
                session,
                envelope,
                lambda: self._exec_join_room(session, envelope),
            )
            return

        if msg_type == "LEAVE_ROOM":
            session = player_session.get_session_by_websocket(websocket)
            if session is None:
                raise AuthError(NOT_AUTHENTICATED, "No existe una sesión activa.")
            await self._run_idempotent(
                websocket,
                session,
                envelope,
                lambda: self._exec_leave_room(session, envelope),
            )
            return

        if msg_type == "SET_READY":
            session = player_session.get_session_by_websocket(websocket)
            if session is None:
                raise AuthError(NOT_AUTHENTICATED, "Debe iniciar sesión antes de marcar 'ready'.")
            await self._run_idempotent(
                websocket,
                session,
                envelope,
                lambda: self._exec_set_ready(session, envelope),
            )
            return

        if msg_type == "START_MATCH":
            session = player_session.get_session_by_websocket(websocket)
            if session is None:
                raise AuthError(NOT_AUTHENTICATED, "Debe iniciar sesión antes de iniciar partida.")
            await self._run_idempotent(
                websocket,
                session,
                envelope,
                lambda: self._exec_start_match(session, envelope),
            )
            return

        if msg_type == "REQUEST_SNAPSHOT":
            await self._handle_request_snapshot(websocket, envelope)
            return

        if msg_type == "HOST_PUSH_STATE":
            await self._handle_host_push_state(websocket, envelope)
            return

        if msg_type.startswith("CMD_"):
            session = player_session.get_session_by_websocket(websocket)
            if session is None:
                raise AuthError(NOT_AUTHENTICATED, "Debe iniciar sesión antes de enviar jugadas.")
            await self._run_idempotent(
                websocket,
                session,
                envelope,
                lambda: self._exec_game_command(session, envelope),
            )
            return

        await self._send(
            websocket,
            build_error_envelope(
                INVALID_PAYLOAD,
                f"Comando no manejado: {msg_type}",
                room=envelope.room,
                seq=envelope.seq,
                msg_id=envelope.id,
            ),
        )

    async def _run_idempotent(
        self,
        websocket: WebSocket,
        session: PlayerSession,
        envelope: Envelope,
        action,
    ) -> None:
        response = await player_session.handle_command_async(
            session.player_id,
            envelope.seq,
            action,
            room=envelope.room,
            msg_id=envelope.id,
        )
        await self._send(websocket, response)

    async def _handle_hello(self, websocket: WebSocket, envelope: Envelope) -> None:
        payload = envelope.payload
        if "version" in payload:
            ver = payload["version"]
            if isinstance(ver, bool) or not isinstance(ver, int) or ver != PROTOCOL_VERSION:
                raise ProtocolError(
                    VERSION_MISMATCH,
                    f"Versión incompatible en HELLO: {ver!r} != {PROTOCOL_VERSION}.",
                )

        player_name = self._resolve_player_name(payload)
        existing = player_session.get_session_by_websocket(websocket)
        if existing is not None:
            existing.player_name = player_name
            welcome = player_session._build_welcome(
                existing, seq=envelope.seq, msg_id=envelope.id
            )
            await self._send(websocket, welcome)
            return

        _session, welcome = player_session.create_session(
            player_name=player_name,
            websocket=websocket,
            seq=envelope.seq,
            msg_id=envelope.id,
        )
        await self._send(websocket, welcome)

    async def _handle_auth(self, websocket: WebSocket, envelope: Envelope) -> None:
        payload = envelope.payload
        token = payload.get("token") or payload.get("session_token")
        room_code = payload.get("room_code") or (envelope.room or None)

        if token is not None:
            auth_data = dict(payload)
            if room_code and "room_code" not in auth_data:
                auth_data["room_code"] = room_code
            session, welcome = player_session.try_reconnect(
                auth_data,
                websocket=websocket,
                seq=envelope.seq,
                msg_id=envelope.id,
            )
            await self._send(websocket, welcome)

            if session.room_id:
                room = self.room_manager.obtener_sala(session.room_id)
                if room is not None:
                    if room.status == STATUS_IN_GAME and room.match_state is not None:
                        if session.player_id in room.player_views:
                            snapshot = build_envelope(
                                "STATE_SNAPSHOT",
                                {
                                    "view": copy.deepcopy(room.player_views[session.player_id]),
                                    "seq": session.last_seq,
                                },
                                room=room.code,
                                seq=session.last_seq,
                            )
                        else:
                            snapshot = ViewFactory.build_state_snapshot(
                                room.match_state,
                                session.player_id,
                                seq=session.last_seq,
                                room=room.code,
                            )
                        await self._send(websocket, snapshot)
                        await room.broadcast(
                            build_envelope("ROOM_STATE", room.to_state_payload(), room=room.code),
                            exclude_player_id=session.player_id,
                        )
                    else:
                        state_msg = build_envelope(
                            "ROOM_STATE",
                            room.to_state_payload(),
                            room=room.code,
                            seq=envelope.seq,
                        )
                        await self._send(websocket, state_msg)
                        await room.broadcast(state_msg, exclude_player_id=session.player_id)
            return

        if room_code:
            session = self._ensure_session(websocket, payload)
            join_payload = {
                "room_code": room_code,
                "password": payload.get("password"),
            }
            response = await self._exec_join_room(
                session,
                Envelope(
                    v=envelope.v,
                    type="JOIN_ROOM",
                    id=envelope.id,
                    seq=envelope.seq,
                    room=room_code,
                    payload=join_payload,
                ),
            )
            await self._send(websocket, response)
            return

        raise AuthError(
            SESSION_EXPIRED,
            "AUTH requiere 'token'/'session_token' o 'room_code' con 'password'.",
        )

    async def _handle_list_rooms(self, websocket: WebSocket, envelope: Envelope) -> None:
        page = envelope.payload.get("page", 1)
        rooms = await self.room_manager.listar_salas(page=page)
        await self._send(
            websocket,
            build_envelope(
                "ROOM_LIST",
                {"rooms": rooms, "page": page if isinstance(page, int) else 1},
                room="",
                seq=envelope.seq,
                msg_id=envelope.id,
            ),
        )

    async def _exec_create_room(
        self,
        session: PlayerSession,
        envelope: Envelope,
    ) -> dict[str, Any]:
        room = await self.room_manager.crear_sala(session, envelope.payload)
        return build_envelope(
            "ROOM_STATE",
            room.to_state_payload(),
            room=room.code,
            seq=envelope.seq,
            msg_id=envelope.id,
        )

    async def _exec_join_room(
        self,
        session: PlayerSession,
        envelope: Envelope,
    ) -> dict[str, Any]:
        join_payload = dict(envelope.payload)
        if "room_code" not in join_payload and envelope.room:
            join_payload["room_code"] = envelope.room

        room = await self.room_manager.unirse_sala(session, join_payload)
        state_envelope = build_envelope(
            "ROOM_STATE",
            room.to_state_payload(),
            room=room.code,
            seq=envelope.seq,
            msg_id=envelope.id,
        )
        joined_notice = build_envelope(
            "PLAYER_JOINED",
            {"player": room.player_info(session.player_id)},
            room=room.code,
        )
        await room.broadcast(joined_notice, exclude_player_id=session.player_id)
        await room.broadcast(
            build_envelope("ROOM_STATE", room.to_state_payload(), room=room.code),
            exclude_player_id=session.player_id,
        )
        return state_envelope

    async def _exec_leave_room(
        self,
        session: PlayerSession,
        envelope: Envelope,
    ) -> dict[str, Any]:
        if not session.room_id:
            raise RoomError(NOT_IN_ROOM, "El jugador no está en ninguna sala.")

        room_code = session.room_id
        leaving_player = {
            "player_id": session.player_id,
            "name": session.player_name,
            "seat": session.seat,
        }
        room, deleted = await self.room_manager.salir_sala(session)

        left_envelope = build_envelope(
            "PLAYER_LEFT",
            {"player": leaving_player, "room_closed": deleted},
            room=room_code,
            seq=envelope.seq,
            msg_id=envelope.id,
        )
        if room is not None and not deleted:
            await room.broadcast(
                build_envelope("PLAYER_LEFT", {"player": leaving_player}, room=room.code)
            )
            await room.broadcast(
                build_envelope("ROOM_STATE", room.to_state_payload(), room=room.code)
            )
        return left_envelope

    async def _exec_set_ready(
        self,
        session: PlayerSession,
        envelope: Envelope,
    ) -> dict[str, Any]:
        ready = envelope.payload.get("ready")
        if not isinstance(ready, bool):
            raise ProtocolError(INVALID_PAYLOAD, "SET_READY requiere 'ready' booleano.")

        room = await self.room_manager.marcar_listo(session, ready)
        state_envelope = build_envelope(
            "ROOM_STATE",
            room.to_state_payload(),
            room=room.code,
            seq=envelope.seq,
            msg_id=envelope.id,
        )
        await room.broadcast(
            build_envelope("ROOM_STATE", room.to_state_payload(), room=room.code),
            exclude_player_id=session.player_id,
        )
        return state_envelope

    async def _exec_start_match(
        self,
        session: PlayerSession,
        envelope: Envelope,
    ) -> dict[str, Any]:
        room, match_state = await self.room_manager.iniciar_partida(session)

        host_response: dict[str, Any] | None = None
        for pid in list(room.seat_order):
            projected_view = ViewFactory.project(match_state, pid)
            msg = build_envelope(
                "MATCH_STARTED",
                {
                    "match_id": room.match_id,
                    "seed": room.seed,
                    "host": room.host_id,
                    "seat_id": room.seat_id_for(pid),
                    "seat_map": list(room.seat_map),
                    "view": projected_view,
                },
                room=room.code,
                seq=envelope.seq if pid == session.player_id else 0,
                msg_id=envelope.id if pid == session.player_id else None,
            )
            if pid == session.player_id:
                host_response = msg
            else:
                await room.send_private(pid, msg)

        assert host_response is not None
        return host_response

    async def _handle_request_snapshot(
        self,
        websocket: WebSocket,
        envelope: Envelope,
    ) -> None:
        session = player_session.get_session_by_websocket(websocket)
        if session is None:
            raise AuthError(NOT_AUTHENTICATED, "Debe iniciar sesión antes de pedir un snapshot.")
        if not session.room_id:
            raise RoomError(ROOM_NOT_FOUND, "El jugador no pertenece a ninguna sala.")
        room = self.room_manager.obtener_sala(session.room_id)
        if room is None:
            raise RoomError(ROOM_NOT_FOUND, "La sala no existe.")

        if room.match_state is not None:
            if session.player_id in room.player_views:
                snapshot = build_envelope(
                    "STATE_SNAPSHOT",
                    {
                        "view": copy.deepcopy(room.player_views[session.player_id]),
                        "seq": session.last_seq,
                    },
                    room=room.code,
                    seq=session.last_seq,
                    msg_id=envelope.id,
                )
            else:
                snapshot = ViewFactory.build_state_snapshot(
                    room.match_state,
                    session.player_id,
                    seq=session.last_seq,
                    room=room.code,
                    msg_id=envelope.id,
                )
            await self._send(websocket, snapshot)
        else:
            await self._send(
                websocket,
                build_envelope(
                    "ROOM_STATE",
                    room.to_state_payload(),
                    room=room.code,
                    seq=envelope.seq,
                    msg_id=envelope.id,
                ),
            )

    async def _handle_host_push_state(
        self,
        websocket: WebSocket,
        envelope: Envelope,
    ) -> None:
        """Recibe vistas censuradas por jugador desde el Host y las reparte en privado."""
        session = player_session.get_session_by_websocket(websocket)
        if session is None:
            raise AuthError(NOT_AUTHENTICATED, "Debe iniciar sesión antes de publicar estado.")
        if not session.room_id:
            raise RoomError(NOT_IN_ROOM, "El jugador no pertenece a ninguna sala.")
        room = self.room_manager.obtener_sala(session.room_id)
        if room is None:
            raise RoomError(ROOM_NOT_FOUND, "La sala no existe.")
        if session.player_id != room.host_id:
            raise RoomError(NOT_HOST, "Solo el anfitrión puede publicar el estado de partida.")
        if room.status != STATUS_IN_GAME:
            raise RoomError(INVALID_PHASE, "La sala no está en partida.")

        payload = envelope.payload
        rejected = payload.get("rejected")
        if isinstance(rejected, dict) and rejected:
            target_id = str(rejected.get("target_player_id", ""))
            code = str(rejected.get("code", INVALID_PHASE))
            message = str(rejected.get("message", "Acción no permitida."))
            rej_ack = rejected.get("ack", 0)
            ack_int = rej_ack if isinstance(rej_ack, int) and not isinstance(rej_ack, bool) else 0
            if target_id and room.has_player(target_id):
                await room.send_private(
                    target_id,
                    build_command_rejected_envelope(
                        code,
                        message,
                        ack=ack_int,
                        room=room.code,
                    ),
                )

        views = payload.get("views")
        if views is None:
            return
        if not isinstance(views, dict):
            raise ProtocolError(INVALID_PAYLOAD, "HOST_PUSH_STATE requiere 'views' como diccionario.")

        raw_events = payload.get("events", [])
        events = raw_events if isinstance(raw_events, list) else []
        raw_ack = payload.get("ack", 0)
        ack = raw_ack if isinstance(raw_ack, int) and not isinstance(raw_ack, bool) else 0

        for pid, view in views.items():
            pid_str = str(pid)
            if not room.has_player(pid_str) or not isinstance(view, dict):
                continue
            room.player_views[pid_str] = copy.deepcopy(view)
            patch_msg = build_envelope(
                "STATE_PATCH",
                {
                    "events": events,
                    "view": view,
                    "ack": ack,
                },
                room=room.code,
                seq=ack,
            )
            await room.send_private(pid_str, patch_msg)

    async def _exec_game_command(
        self,
        session: PlayerSession,
        envelope: Envelope,
    ) -> dict[str, Any]:
        """Reenvía comandos de partida CMD_* al Host autoritativo de la sala."""
        if not session.room_id:
            return build_command_rejected_envelope(
                NOT_IN_ROOM,
                "El jugador no pertenece a ninguna sala activa.",
                ack=envelope.seq,
                room=envelope.room,
                msg_id=envelope.id,
            )
        room = self.room_manager.obtener_sala(session.room_id)
        if room is None:
            return build_command_rejected_envelope(
                ROOM_NOT_FOUND,
                "La sala no existe.",
                ack=envelope.seq,
                room=session.room_id,
                msg_id=envelope.id,
            )
        if room.status != STATUS_IN_GAME:
            return build_command_rejected_envelope(
                INVALID_PHASE,
                "La partida todavía no ha comenzado.",
                ack=envelope.seq,
                room=room.code,
                msg_id=envelope.id,
            )
        host_session = room.players.get(room.host_id)
        if host_session is None or not host_session.connected:
            return build_command_rejected_envelope(
                INVALID_PHASE,
                "El anfitrión de la sala está desconectado.",
                ack=envelope.seq,
                room=room.code,
                msg_id=envelope.id,
            )

        seat_id = room.seat_id_for(session.player_id)
        forward_msg = build_envelope(
            "CMD_FORWARD",
            {
                "command": envelope.type,
                "sender_id": session.player_id,
                "seat_id": seat_id,
                "ack": envelope.seq,
                "data": envelope.payload,
            },
            room=room.code,
            seq=0,
        )
        await room.send_private(room.host_id, forward_msg)
        return build_envelope(
            "COMMAND_ACK",
            {
                "command": envelope.type,
                "ack": envelope.seq,
            },
            room=room.code,
            seq=envelope.seq,
            msg_id=envelope.id,
        )

    async def handle_disconnect(self, websocket: WebSocket) -> None:
        session = player_session.mark_disconnected(websocket=websocket)
        if session is None or not session.room_id:
            return

        room = self.room_manager.obtener_sala(session.room_id)
        if room is None:
            return

        await room.broadcast(
            build_envelope("ROOM_STATE", room.to_state_payload(), room=room.code)
        )

    async def cleanup_expired_once(self, now: float | None = None) -> int:
        expired = player_session.cleanup_expired_sessions(now=now)
        for session in expired:
            if not session.room_id:
                continue
            room_code = session.room_id
            leaving_player = {
                "player_id": session.player_id,
                "name": session.player_name,
                "seat": session.seat,
            }
            room, deleted = await self.room_manager.salir_sala(session)
            if room is not None and not deleted:
                await room.broadcast(
                    build_envelope("PLAYER_LEFT", {"player": leaving_player}, room=room_code)
                )
                await room.broadcast(
                    build_envelope("ROOM_STATE", room.to_state_payload(), room=room_code)
                )
        return len(expired)

    async def run_cleanup_loop(
        self, interval_seconds: float = SESSION_CLEANUP_INTERVAL_SECONDS
    ) -> None:
        try:
            while True:
                await asyncio.sleep(interval_seconds)
                await self.cleanup_expired_once()
        except asyncio.CancelledError:
            return
