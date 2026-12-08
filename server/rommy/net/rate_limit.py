"""Controlador de tráfico (Rate Limiting) de ventana deslizante para WebSockets y HTTP.

Aplica un límite de 10 comandos por segundo por sesión y por sala para prevenir
saturación de mensajes en el servidor.
"""

import asyncio
from collections import deque
import json
import re
import time
from typing import Final

from fastapi import Request, status
from fastapi.responses import JSONResponse, Response
from starlette.middleware.base import BaseHTTPMiddleware, RequestResponseEndpoint
from starlette.types import ASGIApp

from rommy.net.errors import INVALID_PAYLOAD, RATE_LIMITED, RateLimitError

# ============================================================================
# CONSTANTES DE LÍMITE Y RESPUESTAS DE ERROR
# ============================================================================

# Límite estricto de peticiones: 10 comandos por segundo por sala
MAX_COMMANDS_PER_SECOND: Final[int] = 10
RATE_LIMIT_WINDOW_SECONDS: Final[float] = 1.0
MAX_TRACKED_ROOMS_BEFORE_CLEANUP: Final[int] = 1024

# Identificadores soportados para detectar la sala
DEFAULT_ROOM_ID: Final[str] = "default"
ROOM_HEADER_NAMES: Final[tuple[str, ...]] = ("x-room-id", "x-sala-id")
ROOM_QUERY_KEYS: Final[tuple[str, ...]] = ("room_id", "sala_id")
ROOM_BODY_KEYS: Final[tuple[str, ...]] = ("room_id", "sala_id")
ROOM_PATH_PATTERN: Final[re.Pattern[str]] = re.compile(
    r"/(?:rooms|salas)/([^/?#]+)",
    re.IGNORECASE,
)
EXCLUDED_PATHS: Final[frozenset[str]] = frozenset(
    {"/docs", "/redoc", "/openapi.json"}
)

# Constantes de códigos HTTP, cabeceras y mensajes de error
STATUS_BAD_REQUEST: Final[int] = status.HTTP_400_BAD_REQUEST
STATUS_TOO_MANY_REQUESTS: Final[int] = status.HTTP_429_TOO_MANY_REQUESTS

ERROR_DETAIL_KEY: Final[str] = "detail"
ERR_RATE_LIMIT_EXCEEDED: Final[str] = (
    "Límite de peticiones excedido: máximo 10 comandos por segundo permitidos por sala."
)
ERR_MISSING_ROOM_ID: Final[str] = (
    "No se especificó un identificador de sala válido en la petición."
)

HEADER_RETRY_AFTER: Final[str] = "Retry-After"
HEADER_RATELIMIT_LIMIT: Final[str] = "X-RateLimit-Limit"
HEADER_RATELIMIT_REMAINING: Final[str] = "X-RateLimit-Remaining"
HEADER_RATELIMIT_ROOM: Final[str] = "X-RateLimit-Room"
RETRY_AFTER_DEFAULT_VALUE: Final[str] = "1"
ZERO_REMAINING_VALUE: Final[str] = "0"


class RoomRateLimiter:
    """Contador concurrente de ventana deslizante por sala."""

    def __init__(
        self,
        max_requests: int = MAX_COMMANDS_PER_SECOND,
        window_seconds: float = RATE_LIMIT_WINDOW_SECONDS,
    ) -> None:
        self.max_requests = max_requests
        self.window_seconds = window_seconds
        self._requests_by_room: dict[str, deque[float]] = {}
        self._lock = asyncio.Lock()

    def _cleanup_inactive_rooms(self, cutoff: float) -> None:
        """Elimina salas inactivas para evitar crecimiento ilimitado en memoria."""
        stale_rooms = [
            room
            for room, timestamps in self._requests_by_room.items()
            if not timestamps or timestamps[-1] <= cutoff
        ]
        for room in stale_rooms:
            del self._requests_by_room[room]

    async def check_request(self, room_id: str) -> tuple[bool, int, float]:
        """Evalúa si la sala puede ejecutar un comando adicional en el segundo actual.

        Retorna ``(permitido, restantes, segundos_para_reintentar)``.
        """
        now = time.monotonic()
        cutoff = now - self.window_seconds

        async with self._lock:
            if len(self._requests_by_room) >= MAX_TRACKED_ROOMS_BEFORE_CLEANUP:
                self._cleanup_inactive_rooms(cutoff)

            timestamps = self._requests_by_room.get(room_id)
            if timestamps is None:
                timestamps = deque()
                self._requests_by_room[room_id] = timestamps

            while timestamps and timestamps[0] <= cutoff:
                timestamps.popleft()

            if len(timestamps) >= self.max_requests:
                retry_after = max(0.0, self.window_seconds - (now - timestamps[0]))
                return False, 0, retry_after

            timestamps.append(now)
            remaining = self.max_requests - len(timestamps)
            return True, remaining, 0.0

    async def enforce(self, room_id: str) -> int:
        """Verifica el límite para una sala o lanza RateLimitError(RATE_LIMITED)."""
        if not isinstance(room_id, str) or not room_id.strip():
            raise RateLimitError(INVALID_PAYLOAD, ERR_MISSING_ROOM_ID)

        allowed, remaining, _ = await self.check_request(room_id.strip())
        if not allowed:
            raise RateLimitError(RATE_LIMITED, ERR_RATE_LIMIT_EXCEEDED)
        return remaining

    async def reset(self, room_id: str | None = None) -> None:
        """Reinicia el contador de una sala específica o de todas las salas."""
        async with self._lock:
            if room_id is None:
                self._requests_by_room.clear()
            else:
                self._requests_by_room.pop(room_id, None)


class WebSocketRateLimiter:
    """Aplica RoomRateLimiter a frames WebSocket por conexión/sesión y por sala."""

    def __init__(
        self,
        max_requests: int = MAX_COMMANDS_PER_SECOND,
        window_seconds: float = RATE_LIMIT_WINDOW_SECONDS,
    ) -> None:
        self.session_limiter = RoomRateLimiter(
            max_requests=max_requests,
            window_seconds=window_seconds,
        )
        self.room_limiter = RoomRateLimiter(
            max_requests=max_requests,
            window_seconds=window_seconds,
        )

    async def enforce_ws(self, session_key: str, room_id: str | None = None) -> None:
        await self.session_limiter.enforce(session_key)
        if room_id:
            await self.room_limiter.enforce(room_id)

    async def clear_session(self, session_key: str) -> None:
        await self.session_limiter.reset(session_key)


async def extract_room_id(request: Request) -> str | None:
    """Extrae el identificador de la sala desde cabecera, ruta, query o JSON body."""
    for header_name in ROOM_HEADER_NAMES:
        header_val = request.headers.get(header_name)
        if header_val and header_val.strip():
            return header_val.strip()

    path_match = ROOM_PATH_PATTERN.search(request.url.path)
    if path_match:
        matched_room = path_match.group(1).strip()
        if matched_room:
            return matched_room

    for query_key in ROOM_QUERY_KEYS:
        query_val = request.query_params.get(query_key)
        if query_val and query_val.strip():
            return query_val.strip()

    content_type = request.headers.get("content-type", "").lower()
    if request.method in {"POST", "PUT", "PATCH", "DELETE"} and "application/json" in content_type:
        raw_body = await request.body()
        if raw_body:
            try:
                parsed_body = json.loads(raw_body)
            except (json.JSONDecodeError, UnicodeDecodeError):
                parsed_body = None

            if isinstance(parsed_body, dict):
                for body_key in ROOM_BODY_KEYS:
                    value = parsed_body.get(body_key)
                    if isinstance(value, str) and value.strip():
                        return value.strip()
                    if isinstance(value, int) and not isinstance(value, bool):
                        return str(value)

    return None


class RateLimitMiddleware(BaseHTTPMiddleware):
    """Middleware FastAPI que limita cada sala a 10 comandos por segundo (rutas HTTP)."""

    def __init__(
        self,
        app: ASGIApp,
        limiter: RoomRateLimiter | None = None,
        max_requests: int = MAX_COMMANDS_PER_SECOND,
        window_seconds: float = RATE_LIMIT_WINDOW_SECONDS,
        require_room: bool = False,
        excluded_paths: frozenset[str] = EXCLUDED_PATHS,
    ) -> None:
        super().__init__(app)
        self.limiter = limiter or RoomRateLimiter(
            max_requests=max_requests,
            window_seconds=window_seconds,
        )
        self.require_room = require_room
        self.excluded_paths = excluded_paths

    async def dispatch(
        self,
        request: Request,
        call_next: RequestResponseEndpoint,
    ) -> Response:
        if request.url.path in self.excluded_paths:
            return await call_next(request)

        room_id = await extract_room_id(request)
        if room_id is None:
            if self.require_room:
                return JSONResponse(
                    status_code=STATUS_BAD_REQUEST,
                    content={ERROR_DETAIL_KEY: ERR_MISSING_ROOM_ID},
                )
            room_id = DEFAULT_ROOM_ID

        allowed, remaining, _ = await self.limiter.check_request(room_id)
        if not allowed:
            return JSONResponse(
                status_code=STATUS_TOO_MANY_REQUESTS,
                content={"code": RATE_LIMITED, ERROR_DETAIL_KEY: ERR_RATE_LIMIT_EXCEEDED},
                headers={
                    HEADER_RETRY_AFTER: RETRY_AFTER_DEFAULT_VALUE,
                    HEADER_RATELIMIT_LIMIT: str(self.limiter.max_requests),
                    HEADER_RATELIMIT_REMAINING: ZERO_REMAINING_VALUE,
                    HEADER_RATELIMIT_ROOM: room_id,
                },
            )

        response = await call_next(request)
        response.headers[HEADER_RATELIMIT_LIMIT] = str(self.limiter.max_requests)
        response.headers[HEADER_RATELIMIT_REMAINING] = str(remaining)
        response.headers[HEADER_RATELIMIT_ROOM] = room_id
        return response


# Instancia global lista para inyectar o reutilizar en endpoints/WebSockets
default_room_limiter: Final[RoomRateLimiter] = RoomRateLimiter()
