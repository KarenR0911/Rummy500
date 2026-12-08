"""Administración concurrente de salas en memoria RAM (Lobby multijugador).

Gestiona la creación, búsqueda, ingreso, salida, estado listo, inicio de partida
y listado paginado de salas, con saneamiento de nombres y verificación Argon2id.
"""

from __future__ import annotations

import asyncio
import random
import re
import string
from typing import Any, Dict, List

from rommy.app.game_room import GameRoom, STATUS_WAITING
from rommy.app.player_session import PlayerSession
from rommy.config import VALID_SKINS
from rommy.net.auth import hash_password_async, verify_password_async
from rommy.net.errors import (
    INVALID_PAYLOAD,
    ROOM_ALREADY_STARTED,
    ROOM_FULL,
    ROOM_NOT_FOUND,
    WRONG_PASSWORD,
    AuthError,
    RoomError,
)

LONGITUD_NOMBRE = 20
LONGITUD_CODIGO_SALA = 6
JUGADORES_MINIMOS = 2
JUGADORES_MAXIMOS = 11


class RoomManager:

    def __init__(self) -> None:
        self.salas: Dict[str, GameRoom] = {}
        self._bloqueo = asyncio.Lock()

    def _generar_codigo(self) -> str:
        caracteres = string.ascii_uppercase + string.digits
        codigo = "".join(random.choices(caracteres, k=LONGITUD_CODIGO_SALA))
        while codigo in self.salas:
            codigo = "".join(random.choices(caracteres, k=LONGITUD_CODIGO_SALA))
        return codigo

    def _limpieza_nombre(self, nombre: Any) -> str:
        if not isinstance(nombre, str):
            raise RoomError(INVALID_PAYLOAD, "El nombre debe ser texto.")
        no_tags = re.sub(r"<[^>]*>", "", nombre)
        limpio = no_tags.replace("<", " ").replace(">", " ").strip()
        limpio = limpio[:LONGITUD_NOMBRE].strip()
        if not limpio:
            raise RoomError(INVALID_PAYLOAD, "El nombre no puede estar vacío tras sanear HTML.")
        return limpio

    def obtener_sala(self, codigo: str) -> GameRoom | None:
        return self.salas.get(codigo)

    async def crear_sala(self, host_session: PlayerSession, payload: dict) -> GameRoom:
        if "name" not in payload or "max_players" not in payload or "skin" not in payload:
            raise RoomError(INVALID_PAYLOAD, "CREATE_ROOM requiere 'name', 'max_players' y 'skin'.")

        nombre = payload["name"]
        maximo = payload["max_players"]
        clave = payload.get("password")
        skin = payload["skin"]

        nombre_limpio = self._limpieza_nombre(nombre)

        if type(maximo) is not int or not (JUGADORES_MINIMOS <= maximo <= JUGADORES_MAXIMOS):
            raise RoomError(
                INVALID_PAYLOAD,
                f"'max_players' debe estar entre {JUGADORES_MINIMOS} y {JUGADORES_MAXIMOS}.",
            )

        if not isinstance(skin, str) or skin not in VALID_SKINS:
            raise RoomError(INVALID_PAYLOAD, f"'skin' inválida: {skin!r}.")

        password_hash: str | None = None
        if clave is not None and clave != "":
            if not isinstance(clave, str):
                raise RoomError(INVALID_PAYLOAD, "El campo 'password' debe ser texto.")
            password_hash = await hash_password_async(clave)

        async with self._bloqueo:
            if host_session.room_id and host_session.room_id in self.salas:
                anterior = self.salas[host_session.room_id]
                anterior.remove_player(host_session.player_id)
                if anterior.is_empty():
                    del self.salas[anterior.code]

            codigo = self._generar_codigo()
            sala = GameRoom(
                code=codigo,
                name=nombre_limpio,
                max_players=maximo,
                skin=skin,
                host_id=host_session.player_id,
                password_hash=password_hash,
            )
            sala.add_player(host_session)
            self.salas[codigo] = sala
            return sala

    async def unirse_sala(self, session: PlayerSession, payload: dict) -> GameRoom:
        codigo = payload.get("room_code")
        clave = payload.get("password")

        if not isinstance(codigo, str) or not codigo.strip():
            raise RoomError(ROOM_NOT_FOUND, "Código de sala inexistente o vacío.")

        codigo = codigo.strip().upper()

        async with self._bloqueo:
            if codigo not in self.salas:
                raise RoomError(ROOM_NOT_FOUND, f"La sala '{codigo}' no existe.")
            sala = self.salas[codigo]
            if sala.has_player(session.player_id):
                return sala
            if sala.status != STATUS_WAITING:
                raise RoomError(ROOM_ALREADY_STARTED, "La partida de esta sala ya comenzó.")
            if sala.is_full():
                raise RoomError(ROOM_FULL, f"La sala '{codigo}' está llena.")
            password_hash = sala.password_hash

        if password_hash is not None:
            valida = await verify_password_async(clave, password_hash)
            if not valida:
                raise AuthError(WRONG_PASSWORD, "Contraseña de sala incorrecta.")

        async with self._bloqueo:
            if codigo not in self.salas:
                raise RoomError(ROOM_NOT_FOUND, f"La sala '{codigo}' ya no existe.")
            sala = self.salas[codigo]
            if sala.has_player(session.player_id):
                return sala
            if sala.status != STATUS_WAITING:
                raise RoomError(ROOM_ALREADY_STARTED, "La partida de esta sala ya comenzó.")
            if sala.is_full():
                raise RoomError(ROOM_FULL, f"La sala '{codigo}' está llena.")

            if session.room_id and session.room_id != codigo and session.room_id in self.salas:
                anterior = self.salas[session.room_id]
                anterior.remove_player(session.player_id)
                if anterior.is_empty():
                    del self.salas[anterior.code]

            sala.add_player(session)
            return sala

    async def salir_sala(self, session: PlayerSession) -> tuple[GameRoom | None, bool]:
        async with self._bloqueo:
            if not session.room_id or session.room_id not in self.salas:
                session.room_id = None
                session.seat = None
                session.ready = False
                return None, False

            sala = self.salas[session.room_id]
            sala.remove_player(session.player_id)
            eliminada = False
            if sala.is_empty():
                del self.salas[sala.code]
                eliminada = True
            return sala, eliminada

    async def marcar_listo(self, session: PlayerSession, ready: bool) -> GameRoom:
        async with self._bloqueo:
            if not session.room_id or session.room_id not in self.salas:
                raise RoomError(ROOM_NOT_FOUND, "El jugador no se encuentra en ninguna sala.")
            sala = self.salas[session.room_id]
            sala.set_ready(session.player_id, ready)
            return sala

    async def iniciar_partida(self, session: PlayerSession) -> tuple[GameRoom, dict[str, Any]]:
        async with self._bloqueo:
            if not session.room_id or session.room_id not in self.salas:
                raise RoomError(ROOM_NOT_FOUND, "El jugador no se encuentra en ninguna sala.")
            sala = self.salas[session.room_id]
            match_state = sala.start_match(session.player_id)
            return sala, match_state

    async def listar_salas(self, page: int = 1, page_size: int = 20) -> List[Dict[str, Any]]:
        safe_page = max(1, page) if isinstance(page, int) and not isinstance(page, bool) else 1
        async with self._bloqueo:
            abiertas = [
                sala.to_summary()
                for sala in self.salas.values()
                if sala.status == STATUS_WAITING and not sala.is_full()
            ]
        inicio = (safe_page - 1) * page_size
        return abiertas[inicio : inicio + page_size]
