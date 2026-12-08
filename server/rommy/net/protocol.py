"""Validador estricto del Protocolo v1 (Envelope JSON de 6 llaves).

Filtra los mensajes entrantes verificando tamaño máximo (64 KB), codificación
UTF-8, formato JSON válido, versión de protocolo, esquema Pydantic y latidos.
"""

from __future__ import annotations

import json
from typing import Any, Literal
from pydantic import BaseModel, ConfigDict, Field, ValidationError

from rommy.net.errors import RommyError

MAX_PAYLOAD_BYTES = 64 * 1024  # 65,536 bytes (64 KB)

CLIENT_MESSAGE_TYPES = frozenset(
    {
        "HELLO",
        "AUTH",
        "LIST_ROOMS",
        "CREATE_ROOM",
        "JOIN_ROOM",
        "LEAVE_ROOM",
        "SET_READY",
        "START_MATCH",
        "CMD_DRAW",
        "CMD_TAKE_DISCARD",
        "CMD_BUY_DISCARD",
        "CMD_MELD",
        "CMD_EXTEND",
        "CMD_REPLACE_JOKER",
        "CMD_MOVE_JOKER",
        "CMD_DISCARD",
        "CMD_PASS",
        "CMD_NEXT_ROUND",
        "HOST_PUSH_STATE",
        "REQUEST_SNAPSHOT",
        "PING",
        "PONG",
    }
)


class ProtocolError(RommyError):
    """Error devuelto antes de tocar el gestor de salas."""

    def __init__(self, code: str, message: str):
        super().__init__(code, message)


class Envelope(BaseModel):
    model_config = ConfigDict(
        strict=True,      # Rechaza "1" en 'v', bool en 'seq', etc.
        extra="forbid",   # Exige exactamente las 6 llaves declaradas.
    )

    v: Literal[1]
    type: str = Field(min_length=1)
    id: str = Field(min_length=1)
    seq: int = Field(ge=0)
    room: str | None
    payload: dict[str, Any]


def intercept_message(raw_data: bytes | str) -> Envelope:
    """
    Intercepta, filtra y valida todo mensaje entrante antes de enviarlo al room manager.
    """
    # Normalizacion y bloqueo de formatos binarios (como pickle)
    if isinstance(raw_data, str):
        raw_bytes = raw_data.encode("utf-8")
    elif isinstance(raw_data, (bytes, bytearray)):
        raw_bytes = bytes(raw_data)
    else:
        raise ProtocolError("INVALID_TRANSPORT", "El mensaje debe recibirse como bytes o UTF-8.")

    # Control estricto de tamaño (64 KB)
    if len(raw_bytes) > MAX_PAYLOAD_BYTES:
        raise ProtocolError(
            "PAYLOAD_TOO_LARGE",
            f"El mensaje excede el límite máximo de {MAX_PAYLOAD_BYTES} bytes.",
        )

    # Verificacion de formato JSON
    try:
        decoded_text = raw_bytes.decode("utf-8")
    except UnicodeDecodeError as exc:
        # Si hay algun protocolo binario de pickle, falla aqui
        raise ProtocolError("INVALID_ENCODING", "Codificación inválida; solo se admite JSON UTF-8.") from exc

    if not decoded_text.lstrip().startswith("{"):
        # Bloqueo de pickle protocolo 0 (ASCII) y cualquier JSON que no sea un objeto raiz
        raise ProtocolError("INVALID_FORMAT", "Se esperaba un objeto JSON raíz.")

    # Parseo previo para distinguir VERSION_MISMATCH antes de ValidationError genérico
    try:
        parsed = json.loads(decoded_text)
    except json.JSONDecodeError as exc:
        raise ProtocolError("INVALID_FORMAT", f"JSON inválido: {exc.msg}") from exc

    if not isinstance(parsed, dict):
        raise ProtocolError("INVALID_FORMAT", "Se esperaba un objeto JSON raíz.")

    if "v" in parsed:
        version = parsed["v"]
        if isinstance(version, bool) or not isinstance(version, int) or version != 1:
            raise ProtocolError(
                "VERSION_MISMATCH",
                f"Versión de protocolo incompatible: recibido {version!r}, esperado 1.",
            )

    # Validacion estricta del Envelope
    try:
        envelope = Envelope.model_validate(parsed)
    except ValidationError as exc:
        raise ProtocolError("SCHEMA_VIOLATION", f"Envelope inválido: {exc.errors()}") from exc

    if envelope.type not in CLIENT_MESSAGE_TYPES:
        raise ProtocolError("SCHEMA_VIOLATION", f"Tipo de mensaje no soportado: {envelope.type!r}.")

    # Validación de payload exclusivo {"t"} en PING/PONG
    if envelope.type in ("PING", "PONG"):
        if set(envelope.payload.keys()) != {"t"}:
            raise ProtocolError("INVALID_PAYLOAD", "PING/PONG debe contener únicamente la llave 't'.")
        t_val = envelope.payload["t"]
        if isinstance(t_val, bool) or not isinstance(t_val, (int, float)):
            raise ProtocolError("INVALID_PAYLOAD", "El valor de 't' en PING/PONG debe ser numérico.")

    return envelope
