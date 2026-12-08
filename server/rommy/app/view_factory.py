"""Proyección (censura) del estado global del juego por jugador.

Clona el estado de partida y oculta el mazo, las cartas cubiertas del descarte
y las manos de los rivales antes de empaquetar STATE_PATCH y STATE_SNAPSHOT.
"""

import copy
from typing import Any

from rommy.net.errors import build_envelope


class ViewFactory:
    """Clase estática que genera vistas censuradas del estado del juego.

    Todos los métodos son estáticos: no se necesita instanciar la clase.
    """

    @staticmethod
    def project(state: dict, player_id: int | str) -> dict:
        """Genera una vista segura del estado global para un jugador específico."""

        # PASO 1 · Clon seguro de los datos
        view: dict = copy.deepcopy(state)

        # PASO 2 · Limpiar Mazo (draw_pile)
        draw_pile = view.get("draw_pile", [])
        view["draw_pile"] = {"count": len(draw_pile)} if isinstance(draw_pile, list) else draw_pile

        # PASO 3 · Limpiar Descarte (discard_pile)
        discard_pile = view.get("discard_pile", [])
        if isinstance(discard_pile, list):
            if discard_pile:
                top_card = discard_pile[-1]
                hidden_count = len(discard_pile) - 1
                view["discard_pile"] = {
                    "top": top_card,
                    "count": hidden_count,
                }
            else:
                view["discard_pile"] = {
                    "top": None,
                    "count": 0,
                }

        # PASO 4 · Limpiar Rivales
        players = view.get("players", {})
        target_id = str(player_id)

        if isinstance(players, dict):
            for pid, player_data in players.items():
                if pid == player_id or str(pid) == target_id:
                    continue
                hand = player_data.get("hand", [])
                player_data["hand"] = {"count": len(hand)}
        elif isinstance(players, list):
            for player_data in players:
                pid = player_data.get("id", player_data.get("player_id"))
                if pid == player_id or str(pid) == target_id:
                    continue
                hand = player_data.get("hand", [])
                player_data["hand"] = {"count": len(hand)}

        return view

    @staticmethod
    def build_state_patch(
        state: dict,
        player_id: int | str,
        *,
        events: list[dict[str, Any]] | None = None,
        ack: int = 0,
        room: str = "",
        msg_id: str | None = None,
    ) -> dict:
        """Empaqueta la vista proyectada en el evento oficial STATE_PATCH (Envelope v1)."""
        return build_envelope(
            "STATE_PATCH",
            {
                "events": events if events is not None else [],
                "view": ViewFactory.project(state, player_id),
                "ack": ack,
            },
            room=room,
            seq=ack,
            msg_id=msg_id,
        )

    @staticmethod
    def build_state_snapshot(
        state: dict,
        player_id: int | str,
        *,
        seq: int = 0,
        room: str = "",
        msg_id: str | None = None,
    ) -> dict:
        """Empaqueta la vista proyectada en el evento oficial STATE_SNAPSHOT (Envelope v1)."""
        return build_envelope(
            "STATE_SNAPSHOT",
            {
                "view": ViewFactory.project(state, player_id),
                "seq": seq,
            },
            room=room,
            seq=seq,
            msg_id=msg_id,
        )
