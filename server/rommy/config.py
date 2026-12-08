"""Configuración centralizada del servidor Rommy 500 (LAN y producción WSS).

Ubicación: server/rommy/config.py
Fuente de verdad: Rommy500_Arquitectura.html (Protocolo v1).
"""

from __future__ import annotations

import os
import socket
from dataclasses import dataclass
from pathlib import Path
from typing import Final

# ============================================================================
# CONSTANTES DEL PROTOCOLO v1 (Congeladas según Rommy500_Arquitectura.html)
# ============================================================================

PROTOCOL_VERSION: Final[int] = 1
RULES_VERSION: Final[int] = 1
WS_ENDPOINT: Final[str] = "/ws"

MAX_PAYLOAD_BYTES: Final[int] = 64 * 1024  # 65,536 bytes (64 KB)
HEARTBEAT_INTERVAL_SECONDS: Final[int] = 20
RECONNECT_GRACE_SECONDS: Final[int] = 120
MAX_COMMANDS_PER_SECOND: Final[int] = 10
RATE_LIMIT_WINDOW_SECONDS: Final[float] = 1.0

ROOM_CODE_LENGTH: Final[int] = 6
MIN_PLAYERS_PER_ROOM: Final[int] = 2
MAX_PLAYERS_PER_ROOM: Final[int] = 6
MAX_NAME_LENGTH: Final[int] = 20
VALID_SKINS: Final[frozenset[str]] = frozenset({"wheel", "domain"})

MAX_CACHED_RESPONSES_PER_PLAYER: Final[int] = 100
SESSION_CLEANUP_INTERVAL_SECONDS: Final[float] = 10.0


@dataclass(slots=True)
class ServerConfig:
    """Configuración ejecutable del servidor para LAN (ws://) o TLS (wss://)."""

    host: str = "0.0.0.0"
    port: int = 8765
    use_tls: bool = False
    certfile: str | Path | None = None
    keyfile: str | Path | None = None
    heartbeat_interval: int = HEARTBEAT_INTERVAL_SECONDS
    reconnect_grace_seconds: int = RECONNECT_GRACE_SECONDS
    max_commands_per_second: int = MAX_COMMANDS_PER_SECOND
    max_payload_bytes: int = MAX_PAYLOAD_BYTES
    session_cleanup_interval: float = SESSION_CLEANUP_INTERVAL_SECONDS

    @classmethod
    def from_env(cls) -> ServerConfig:
        """Construye la configuración desde variables de entorno (LAN por defecto)."""
        host = os.getenv("ROMMY_HOST", "0.0.0.0")
        port = int(os.getenv("ROMMY_PORT", "8765"))
        certfile = os.getenv("ROMMY_SSL_CERTFILE") or None
        keyfile = os.getenv("ROMMY_SSL_KEYFILE") or None
        use_tls = os.getenv("ROMMY_USE_TLS", "0").lower() in {"1", "true", "yes"} or bool(
            certfile and keyfile
        )
        return cls(
            host=host,
            port=port,
            use_tls=use_tls,
            certfile=certfile,
            keyfile=keyfile,
        )


def detect_lan_ip() -> str:
    """Detecta la IP LAN local del equipo para facilitar conexiones en red local.

    No realiza broadcast UDP; únicamente consulta al SO qué interfaz saldría a red.
    """
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.connect(("192.0.2.1", 80))
        ip = sock.getsockname()[0]
        if ip and not ip.startswith("127."):
            return ip
    except OSError:
        pass
    finally:
        sock.close()

    try:
        hostname_ip = socket.gethostbyname(socket.gethostname())
        if hostname_ip:
            return hostname_ip
    except OSError:
        pass
    return "127.0.0.1"
