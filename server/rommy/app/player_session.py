"""Gestión de sesiones temporales de jugadores, reconexión (120 s) e idempotencia.

Administra los tokens de sesión, la ventana de gracia ante desconexiones y la
caché de respuestas por secuencia (last_seq) para evitar comandos duplicados.
"""

from __future__ import annotations

import secrets
import threading
import time
from dataclasses import dataclass
from typing import Any, Awaitable, Callable, Dict, List, Optional, Tuple

from rommy.net.errors import (
    ROOM_NOT_FOUND,
    SESSION_EXPIRED,
    AuthError,
    RoomError,
    build_envelope,
    build_error_envelope,
)

GRACE_SECONDS = 120
MAX_CACHED_RESPONSES_PER_PLAYER = 100


@dataclass
class PlayerSession:
    player_id: str
    session_token: str
    room_id: Optional[str] = None
    seat: Optional[int] = None
    connected: bool = True
    disconnected_at: Optional[float] = None
    last_seq: int = 0
    player_name: str = "Jugador"
    ready: bool = False
    websocket: Optional[Any] = None

    async def send(self, message: Dict[str, Any]) -> bool:
        if not self.connected or self.websocket is None:
            return False
        try:
            await self.websocket.send_json(message)
            return True
        except Exception:
            return False


sessions: Dict[str, PlayerSession] = {}
last_seq: Dict[str, int] = {}
response_cache: Dict[Tuple[str, int], Any] = {}
_ws_to_token: Dict[int, str] = {}

_lock = threading.RLock()


def _now_monotonic() -> float:
    return time.monotonic()


def _make_session_token() -> str:
    return secrets.token_urlsafe(18)


def _trim_response_cache(player_id: str) -> None:
    keys: List[Tuple[int, Tuple[str, int]]] = []

    for key in response_cache.keys():
        pid, seq = key
        if pid == player_id:
            keys.append((seq, key))

    if len(keys) <= MAX_CACHED_RESPONSES_PER_PLAYER:
        return

    keys.sort(key=lambda item: item[0])

    excess = len(keys) - MAX_CACHED_RESPONSES_PER_PLAYER
    for _, key in keys[:excess]:
        response_cache.pop(key, None)


def _build_welcome(
    session: PlayerSession,
    missed_responses: Optional[List[Any]] = None,
    *,
    seq: int = 0,
    msg_id: Optional[str] = None,
) -> Dict[str, Any]:
    current_seq = last_seq.get(session.player_id, session.last_seq)
    payload: Dict[str, Any] = {
        "session_token": session.session_token,
        "server_time": time.time(),
        "player_id": session.player_id,
        "player_name": session.player_name,
        "last_seq": current_seq,
    }
    if missed_responses:
        payload["missed_responses"] = missed_responses

    return build_envelope(
        "WELCOME",
        payload,
        room=session.room_id or "",
        seq=seq,
        msg_id=msg_id,
    )


def create_session(
    player_id: Optional[str] = None,
    room_id: Optional[str] = None,
    seat: Optional[int] = None,
    *,
    player_name: str = "Jugador",
    websocket: Optional[Any] = None,
    seq: int = 0,
    msg_id: Optional[str] = None,
) -> Tuple[PlayerSession, Dict[str, Any]]:
    with _lock:
        pid = player_id or f"p_{secrets.token_hex(6)}"
        old_tokens = [
            token
            for token, session in sessions.items()
            if session.player_id == pid
        ]
        for token in old_tokens:
            old = sessions.pop(token, None)
            if old and old.websocket is not None:
                _ws_to_token.pop(id(old.websocket), None)

        current_seq = last_seq.setdefault(pid, 0)
        token = _make_session_token()
        session = PlayerSession(
            player_id=pid,
            session_token=token,
            room_id=room_id,
            seat=seat,
            connected=True,
            disconnected_at=None,
            last_seq=current_seq,
            player_name=player_name,
            ready=False,
            websocket=websocket,
        )

        sessions[token] = session
        if websocket is not None:
            _ws_to_token[id(websocket)] = token

        welcome = _build_welcome(session, seq=seq, msg_id=msg_id)
        return session, welcome


def get_session_by_websocket(websocket: Any) -> Optional[PlayerSession]:
    with _lock:
        token = _ws_to_token.get(id(websocket))
        if not token:
            return None
        return sessions.get(token)


def mark_disconnected(
    session_token: Optional[str] = None,
    *,
    websocket: Optional[Any] = None,
) -> Optional[PlayerSession]:
    with _lock:
        token = session_token
        if token is None and websocket is not None:
            token = _ws_to_token.pop(id(websocket), None)
        if not token:
            return None

        session = sessions.get(token)
        if session is None:
            return None

        if session.websocket is not None:
            _ws_to_token.pop(id(session.websocket), None)
            session.websocket = None

        if not session.connected:
            return session

        session.connected = False
        session.disconnected_at = _now_monotonic()

        return session


def is_expired(
    session: PlayerSession,
    now: Optional[float] = None,
) -> bool:
    if session.connected:
        return False

    if session.disconnected_at is None:
        return False

    current = _now_monotonic() if now is None else now
    return (current - session.disconnected_at) > GRACE_SECONDS


def try_reconnect(
    auth_message: Dict[str, Any],
    *,
    websocket: Optional[Any] = None,
    seq: int = 0,
    msg_id: Optional[str] = None,
) -> Tuple[PlayerSession, Dict[str, Any]]:
    with _lock:
        token = auth_message.get("session_token") or auth_message.get("token")
        room = (
            auth_message.get("room")
            or auth_message.get("room_code")
            or auth_message.get("room_id")
        )
        client_seq = auth_message.get("last_seq", 0)

        try:
            client_seq = int(client_seq)
        except (TypeError, ValueError):
            client_seq = 0

        if not token or not isinstance(token, str):
            raise AuthError(SESSION_EXPIRED, "Token de sesión inválido o ausente.")

        session = sessions.get(token)
        if session is None:
            raise AuthError(SESSION_EXPIRED, "La sesión no existe o ha expirado.")

        if (
            room is not None
            and room != ""
            and session.room_id is not None
            and room != session.room_id
        ):
            raise RoomError(ROOM_NOT_FOUND, "La sesión no corresponde a la sala indicada.")

        if is_expired(session):
            remove_session(token)
            raise AuthError(SESSION_EXPIRED, "El periodo de gracia de 120 s ha vencido.")

        if session.websocket is not None:
            _ws_to_token.pop(id(session.websocket), None)

        session.connected = True
        session.disconnected_at = None
        session.websocket = websocket
        if websocket is not None:
            _ws_to_token[id(websocket)] = token

        missed = _collect_missed_responses(session.player_id, client_seq)
        return session, _build_welcome(session, missed, seq=seq, msg_id=msg_id)


def _collect_missed_responses(
    player_id: str,
    client_seq: int,
) -> List[Any]:
    items: List[Tuple[int, Any]] = []

    for (pid, seq), value in response_cache.items():
        if pid == player_id and seq > client_seq:
            items.append((seq, value))

    items.sort(key=lambda item: item[0])
    return [value for _, value in items]


def handle_command(
    player_id: str,
    seq: int,
    execute: Callable[[], Any],
    *,
    room: Optional[str] = "",
    msg_id: Optional[str] = None,
) -> Any:
    with _lock:
        if seq <= 0:
            return execute()

        current = last_seq.get(player_id, 0)

        if seq <= current:
            cached = response_cache.get((player_id, seq))
            if cached is not None:
                return cached
            return build_error_envelope(
                "OUTDATED_SEQ",
                f"Secuencia atrasada o duplicada (seq={seq}, last_seq={current}).",
                room=room,
                seq=seq,
                msg_id=msg_id,
            )

        result = execute()

        response_cache[(player_id, seq)] = result
        last_seq[player_id] = seq

        for session in sessions.values():
            if session.player_id == player_id:
                session.last_seq = seq
                break

        _trim_response_cache(player_id)
        return result


async def handle_command_async(
    player_id: str,
    seq: int,
    execute: Callable[[], Awaitable[Dict[str, Any]]],
    *,
    room: Optional[str] = "",
    msg_id: Optional[str] = None,
) -> Dict[str, Any]:
    """Versión asíncrona de handle_command con idempotencia por (player_id, seq)."""
    if seq <= 0:
        return await execute()

    with _lock:
        current = last_seq.get(player_id, 0)
        if seq <= current:
            cached = response_cache.get((player_id, seq))
            if cached is not None:
                return cached
            return build_error_envelope(
                "OUTDATED_SEQ",
                f"Secuencia atrasada o duplicada (seq={seq}, last_seq={current}).",
                room=room,
                seq=seq,
                msg_id=msg_id,
            )

    result = await execute()

    with _lock:
        response_cache[(player_id, seq)] = result
        last_seq[player_id] = seq
        for session in sessions.values():
            if session.player_id == player_id:
                session.last_seq = seq
                break
        _trim_response_cache(player_id)

    return result


def cleanup_expired_sessions(
    now: Optional[float] = None,
) -> List[PlayerSession]:
    with _lock:
        current = _now_monotonic() if now is None else now

        expired_sessions = [
            session
            for session in list(sessions.values())
            if is_expired(session, now=current)
        ]

        for session in expired_sessions:
            remove_session(session.session_token)

        return expired_sessions


def remove_session(session_token: str) -> None:
    with _lock:
        session = sessions.pop(session_token, None)
        if session is None:
            return

        if session.websocket is not None:
            _ws_to_token.pop(id(session.websocket), None)

        player_id = session.player_id

        still_exists = any(
            other.player_id == player_id
            for other in sessions.values()
        )

        if not still_exists:
            last_seq.pop(player_id, None)

            keys_to_delete = [
                key
                for key in response_cache.keys()
                if key[0] == player_id
            ]
            for key in keys_to_delete:
                response_cache.pop(key, None)


def reset_all() -> None:
    with _lock:
        sessions.clear()
        last_seq.clear()
        response_cache.clear()
        _ws_to_token.clear()


__all__ = [
    "GRACE_SECONDS",
    "MAX_CACHED_RESPONSES_PER_PLAYER",
    "PlayerSession",
    "sessions",
    "last_seq",
    "response_cache",
    "create_session",
    "get_session_by_websocket",
    "mark_disconnected",
    "is_expired",
    "try_reconnect",
    "handle_command",
    "handle_command_async",
    "cleanup_expired_sessions",
    "remove_session",
    "reset_all",
]
