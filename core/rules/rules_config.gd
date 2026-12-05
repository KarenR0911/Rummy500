class_name RulesConfig
extends RefCounted
## core/rules/rules_config.gd
## RESUMEN: Reúne todos los números del reglamento (jugadores, mazos, mano inicial,
## puntos por carta, eliminación a 500, patrón de cada ronda y límites de tríos y
## seguidillas). Ninguna otra clase debe tener un número de regla escrito a mano:
## MeldValidator, RoundRequirements, Scoring, DeckFactory y MatchFactory lo leen de aquí.
## Dato puro. Los valores por defecto son los del equipo; cambiar una regla es
## cambiar una línea de este archivo.

## Tipos de jugada (iguales a Meld.KIND_* y a ValidationResult.kind).
const KIND_TRIO := &"TRIO"
const KIND_RUN := &"RUN"

# --- Partida -----------------------------------------------------------------
var version: StringName = &"v1"
var min_players: int = 2
var max_players: int = 11
var hand_size: int = 10
## Al llegar a este puntaje el jugador queda eliminado (pasa a espectador).
var elimination_points: int = 500
## Cantidad de rondas del ciclo (1 a 4); luego el ciclo se repite.
var cycle_rounds: int = 4
## Compra del descarte fuera de turno (la piden quienes juegan después del jugador en turno).
var allow_discard_purchase: bool = true

# --- Tríos y seguidillas -------------------------------------------------------
## Reglamento (PDF): un trío tiene MÍNIMO 3 cartas y una seguidilla MÍNIMO 4. No hay
## tope para el trío (0 = sin tope; lo limita la cantidad de cartas del juego) y la
## seguidilla llega como máximo a 14 cartas (el camino A,2,...,K,A).
var trio_min_cards: int = 3
var trio_max_cards: int = 0
var run_min_cards: int = 4
var run_max_cards: int = 14
## Mínimo de cartas naturales (no joker) en cualquier jugada.
var min_naturals: int = 2
var max_jokers_trio: int = 1
## Máximo de jokers en una seguidilla (-1 = sin límite; igual no pueden ir
## en los extremos ni pegados a otro joker).
var max_jokers_run: int = -1
## True: el joker no puede ir en los extremos ni pegado a otro joker.
var joker_must_be_interior: bool = true
## Orden de rangos de una seguidilla. El As aparece al inicio (bajo) y al final (alto).
var sequence_ranks: Array[StringName] = [
	&"A", &"2", &"3", &"4", &"5", &"6", &"7", &"8", &"9", &"10", &"J", &"Q", &"K", &"A"
]

# --- Puntos por rango (si la carta se queda en la mano) ----------------------------
var points: Dictionary = {
	"2": 5, "3": 5, "4": 5, "5": 5, "6": 5, "7": 5, "8": 5, "9": 5,
	"10": 10, "J": 10, "Q": 10, "K": 10,
	"A": 15,
	"JOKER": 25,
}

## Cantidad de mazos según jugadores (reglamento): 3 mazos para 3 jugadores, 4 para
## 4 a 6, 5 para 7 a 9 y 6 para 10 u 11. Se usa la primera fila cuyo max_players alcance
## (con 2 jugadores, que solo ocurre en el duelo final, se usan los mismos 3 mazos).
var deck_counts: Array[Dictionary] = [
	{"max_players": 3, "decks": 3},
	{"max_players": 6, "decks": 4},
	{"max_players": 9, "decks": 5},
	{"max_players": 11, "decks": 6},
]

## En Rommy 500 / duelo final no se puede bajar por partes ni hacer el descarte final:
## quien cierra baja TODA su mano de una vez. Los turnos que no cierran siguen
## robando y descartando una carta como en cualquier ronda. Si se pone en false, en esa
## ronda no se descarta nunca: o se cierra o se cede el turno (CommandPassTurn).
var all_at_once_allows_discard: bool = true

## Patrón de cada ronda del ciclo. `pattern`: jugadas exigidas; `min_cards` y
## `max_cards` (0 = sin tope): cartas totales a bajar; `exact`: cantidad exacta de
## jugadas y, además, todo se baja de una vez (sin bajarse por partes ni descarte
## final: se baja la mano completa). Toda jugada cuyo tipo no esté en `pattern` se rechaza.
var rounds: Dictionary = {
	1: {"pattern": [KIND_TRIO, KIND_RUN], "min_cards": 7, "max_cards": 0, "exact": false},
	2: {"pattern": [KIND_RUN, KIND_RUN], "min_cards": 8, "max_cards": 0, "exact": false},
	3: {"pattern": [KIND_TRIO, KIND_TRIO, KIND_TRIO], "min_cards": 9, "max_cards": 0, "exact": false},
	4: {"pattern": [KIND_TRIO, KIND_TRIO, KIND_RUN], "min_cards": 10, "max_cards": 0, "exact": true},
}


## Rango: puntos del rango ("A" → 15, "JOKER" → 25); 0 si no existe.
func points_for_rank(rank: StringName) -> int:
	return int(points.get(String(rank).strip_edges().to_upper(), 0))


func is_valid_player_count(player_count: int) -> bool:
	return player_count >= min_players and player_count <= max_players


## Mazos a usar según la cantidad de jugadores.
func deck_count_for(player_count: int) -> int:
	for row in deck_counts:
		if player_count <= int(row["max_players"]):
			return int(row["decks"])
	return int(deck_counts[deck_counts.size() - 1]["decks"])


## Ronda efectiva (1 a cycle_rounds): el ciclo se repite y el duelo final
## (solo 2 jugadores en competencia) se juega siempre como la última ronda.
func effective_round(round_number: int, is_final_duel: bool = false) -> int:
	if is_final_duel:
		return cycle_rounds
	return ((maxi(round_number, 1) - 1) % cycle_rounds) + 1


## Regla completa de esa ronda: {"pattern", "min_cards", "max_cards", "exact"}.
func round_rule(round_number: int, is_final_duel: bool = false) -> Dictionary:
	return rounds[effective_round(round_number, is_final_duel)]


## Jugadas que exige la ronda, ej. [TRIO, RUN].
func requirement_for_round(round_number: int, is_final_duel: bool = false) -> Array[StringName]:
	var result: Array[StringName] = []
	result.assign(round_rule(round_number, is_final_duel)["pattern"])
	return result


## True si en esa ronda todo se baja de una vez (Rommy 500 / duelo final).
func is_all_at_once(round_number: int, is_final_duel: bool = false) -> bool:
	return bool(round_rule(round_number, is_final_duel)["exact"])
