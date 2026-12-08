"""Entidad de sala individual (Lobby + puente para RulesEngine).

Ubicación: server/rommy/app/game_room.py
Gestiona los jugadores, asientos, anfitrión (host), estado de listo (ready),
broadcast aislado por sala y proyección de estado con ViewFactory.
"""

from __future__ import annotations

import copy
import secrets
from dataclasses import dataclass, field
from typing import Any, Final

from rommy.app.player_session import PlayerSession
from rommy.app.view_factory import ViewFactory
from rommy.config import MIN_PLAYERS_PER_ROOM, RULES_VERSION
from rommy.net.errors import (
    MATCH_NOT_READY,
    NOT_HOST,
    NOT_IN_ROOM,
    ROOM_ALREADY_STARTED,
    ROOM_FULL,
    RoomError,
)

STATUS_WAITING: Final[str] = "WAITING"
STATUS_IN_GAME: Final[str] = "IN_GAME"
STATUS_FINISHED: Final[str] = "FINISHED"


@dataclass(slots=True)
class GameRoom:
    """Representa una sala multijugador aislada en memoria RAM."""

    code: str
    name: str
    max_players: int
    skin: str
    host_id: str
    password_hash: str | None = None
    status: str = STATUS_WAITING
    players: dict[str, PlayerSession] = field(default_factory=dict)
    seat_order: list[str] = field(default_factory=list)
    match_id: str | None = None
    seed: int | None = None
    match_state: dict[str, Any] | None = None
    seat_map: list[dict[str, Any]] = field(default_factory=list)
    player_views: dict[str, dict[str, Any]] = field(default_factory=dict)

    def has_password(self) -> bool:
        return bool(self.password_hash)

    def player_count(self) -> int:
        return len(self.players)

    def is_full(self) -> bool:
        return len(self.players) >= self.max_players

    def is_empty(self) -> bool:
        return len(self.players) == 0

    def has_player(self, player_id: str) -> bool:
        return player_id in self.players

    def add_player(self, session: PlayerSession) -> int:
        """Agrega un jugador asignándole asiento; retorna su índice de asiento."""
        if session.player_id in self.players:
            return session.seat if session.seat is not None else self.seat_order.index(session.player_id)

        if self.status != STATUS_WAITING:
            raise RoomError(ROOM_ALREADY_STARTED, "La partida de esta sala ya comenzó.")

        if self.is_full():
            raise RoomError(ROOM_FULL, f"La sala {self.code} está llena ({self.max_players}/{self.max_players}).")

        used_seats = {p.seat for p in self.players.values() if p.seat is not None}
        seat = 0
        while seat in used_seats:
            seat += 1

        session.room_id = self.code
        session.seat = seat
        session.ready = False
        self.players[session.player_id] = session
        self.seat_order.append(session.player_id)
        return seat

    def remove_player(self, player_id: str) -> PlayerSession | None:
        """Retira a un jugador y transfiere el rol de host si corresponde."""
        session = self.players.pop(player_id, None)
        if session is None:
            return None

        if player_id in self.seat_order:
            self.seat_order.remove(player_id)

        session.room_id = None
        session.seat = None
        session.ready = False

        if self.host_id == player_id and self.seat_order:
            self.host_id = self.seat_order[0]

        return session

    def set_ready(self, player_id: str, ready: bool) -> None:
        session = self.players.get(player_id)
        if session is None:
            raise RoomError(NOT_IN_ROOM, "El jugador no pertenece a esta sala.")
        if self.status != STATUS_WAITING:
            raise RoomError(ROOM_ALREADY_STARTED, "No se puede cambiar 'ready' con la partida iniciada.")
        session.ready = bool(ready)

    def can_start(self) -> bool:
        """Requiere al menos MIN_PLAYERS_PER_ROOM (2) jugadores conectados y listos."""
        if self.status != STATUS_WAITING:
            return False
        if len(self.players) < MIN_PLAYERS_PER_ROOM:
            return False
        return all(p.connected and p.ready for p in self.players.values())

    def build_seat_map(self) -> list[dict[str, Any]]:
        """Mapea cada jugador de la sala a un seat_id 1..N compatible con MatchState."""
        entries: list[dict[str, Any]] = []
        for idx, pid in enumerate(self.seat_order):
            if pid not in self.players:
                continue
            p = self.players[pid]
            entries.append(
                {
                    "player_id": pid,
                    "seat_id": idx + 1,
                    "name": p.player_name,
                    "is_host": pid == self.host_id,
                }
            )
        return entries

    def seat_id_for(self, player_id: str) -> int | None:
        """Retorna el seat_id numérico (1..N) asignado a un player_id en la partida."""
        for entry in self.seat_map:
            if entry.get("player_id") == player_id:
                return int(entry["seat_id"])
        if player_id in self.seat_order:
            return self.seat_order.index(player_id) + 1
        return None

    def start_match(self, requester_id: str) -> dict[str, Any]:
        """Inicia la partida (solo host) y genera estado inicial listo para el motor."""
        if requester_id != self.host_id:
            raise RoomError(NOT_HOST, "Solo el anfitrión de la sala puede iniciar la partida.")
        if self.status != STATUS_WAITING:
            raise RoomError(ROOM_ALREADY_STARTED, "La partida ya fue iniciada.")
        if not self.can_start():
            raise RoomError(
                MATCH_NOT_READY,
                "Se requieren al menos 2 jugadores conectados y todos deben estar listos.",
            )

        self.status = STATUS_IN_GAME
        self.match_id = f"m_{secrets.token_hex(6)}"
        self.seed = secrets.randbelow(2**31 - 1) + 1
        self.seat_map = self.build_seat_map()
        self.player_views.clear()
        self.match_state = {
            "match_id": self.match_id,
            "rules_version": RULES_VERSION,
            "room_code": self.code,
            "skin": self.skin,
            "seed": self.seed,
            "status": STATUS_IN_GAME,
            "round": 1,
            "phase": "WAITING_ENGINE",
            "turn": self.seat_order[0],
            "seat_map": list(self.seat_map),
            "players": {
                pid: {
                    "id": pid,
                    "name": self.players[pid].player_name,
                    "seat": self.players[pid].seat,
                    "hand": [],
                    "melds": [],
                    "score": 0,
                    "is_down": False,
                    "connected": self.players[pid].connected,
                }
                for pid in self.seat_order
            },
            "draw_pile": [],
            "discard_pile": [],
            "table_melds": [],
        }
        return self.match_state

    def player_info(self, player_id: str) -> dict[str, Any]:
        p = self.players[player_id]
        return {
            "player_id": p.player_id,
            "name": p.player_name,
            "seat": p.seat,
            "ready": p.ready,
            "connected": p.connected,
            "is_host": p.player_id == self.host_id,
        }

    def to_summary(self) -> dict[str, Any]:
        """Resumen seguro para ROOM_LIST (jamás expone password_hash)."""
        return {
            "code": self.code,
            "name": self.name,
            "host": self.host_id,
            "players_count": len(self.players),
            "max_players": self.max_players,
            "has_password": self.has_password(),
            "skin": self.skin,
            "status": self.status,
        }

    def to_state_payload(self) -> dict[str, Any]:
        """Payload oficial de ROOM_STATE: code, host, players[], status (+ metadatos)."""
        return {
            "code": self.code,
            "name": self.name,
            "host": self.host_id,
            "skin": self.skin,
            "max_players": self.max_players,
            "has_password": self.has_password(),
            "players": [self.player_info(pid) for pid in self.seat_order if pid in self.players],
            "status": self.status,
        }

    def project_view_for(self, player_id: str) -> dict[str, Any]:
        """Proyecta la vista filtrada de la partida (o del lobby) para un jugador."""
        if player_id in self.player_views:
            return copy.deepcopy(self.player_views[player_id])
        if self.match_state is not None:
            return ViewFactory.project(self.match_state, player_id)
        return self.to_state_payload()

    async def broadcast(
        self,
        message: dict[str, Any],
        *,
        exclude_player_id: str | None = None,
    ) -> None:
        """Envía un Envelope JSON a todos los jugadores conectados de esta sala."""
        for pid, session in list(self.players.items()):
            if exclude_player_id is not None and pid == exclude_player_id:
                continue
            if session.connected:
                await session.send(message)

    async def send_private(self, player_id: str, message: dict[str, Any]) -> bool:
        """Envía un Envelope privado a un único jugador de esta sala."""
        session = self.players.get(player_id)
        if session is None:
            return False
        return await session.send(message)
