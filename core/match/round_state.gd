class_name RoundState
extends RefCounted
## ============================================================================
## CLASE: RoundState (Equivalente en HTML: core/match/round_state.gd)
## CAPA: Datos puros
## ORIGEN MIGRADO:
##   - `Domain of Fire: Round.py` y `Turn.py`
##   - `The Wheel: RondasMixin`, `TurnosMixin` y `Mesa`
##  Responsabilidad:
##   Almacena el estado de una ronda en curso: número de ronda, fase actual del
##   turno, orden de turnos, patrón requerido para bajar, mazo activo y
##   jugadas bajadas en la mesa.
## CONEXIONES:
##   - Contenida por `MatchState.current_round`.
##   - Mutada exclusivamente por `RulesEngine.apply()` (no valida jugadas ni
##     resta cartas por su cuenta: solo guarda y proyecta lo que el motor muta).
##   - Posee `DeckState` y `Meld[]`; los jugadores NO se guardan aquí: solo sus
##     ids en `turn_order` (los objetos viven una única vez en `MatchState.players`).
##   - Usa para reconstrucción: `CardCatalog` (a través de DeckState y Meld).
##   - Proyectada por `to_view()` (toda la información de la ronda es pública).
## ============================================================================


# ----------------------------------------------------------------------------
# CONSTANTES DE FASE DEL TURNO
# Se usa StringName (&"...") en lugar de String normal porque en Godot 4 las
# comparaciones de StringName se resuelven por referencia interna (más rápido).
# Descartar NO es una fase: es un comando válido durante `PHASE_ACTION` que
# además cierra el turno. Una pausa por desconexión la decide el servidor.
# ----------------------------------------------------------------------------

const PHASE_DRAW := &"DRAW" # El jugador en turno debe robar (mazo o descarte).
const PHASE_PURCHASE := &"PURCHASE" # El jugador en turno robó del MAZO: se ofrece la carta del descarte a los demás, uno por uno y en orden de turno. Nadie actúa salvo a quien se le pregunta.
const PHASE_ACTION := &"ACTION" # El jugador en turno puede bajar, extender, mover comodines o descartar (cierra el turno).
const PHASE_ROUND_END := &"ROUND_END" # La ronda ha terminado (alguien se quedó sin cartas o se agotó el mazo).


var number: int = 1 ## Número de ronda (empieza en 1).
var phase: StringName = PHASE_DRAW ## Fase actual dentro del turno del jugador activo.
var turn_order: Array[int] = [] ## Ids de los jugadores de esta ronda, en orden de turno.
var turn_index: int = 0 ## Posición actual dentro de `turn_order`.
var requirement: Array[StringName] = [] ## Patrón exigido para bajarse en esta ronda (ej. [TRIO, STRAIGHT]).
var deck: DeckState = null ## Mazo de robo, descarte y quema de esta ronda.
var table: Array[Meld] = [] ## Todas las combinaciones bajadas sobre la mesa por cualquier jugador.
var taken_discard_id: StringName = &"" ## Id de la carta que el jugador en turno tomó del descarte ("" si no tomó); impide descartarla en el mismo turno (`CANNOT_DISCARD_TAKEN`).
var discard_passed_ids: Array[int] = [] ## Ids de quienes ya rechazaron comprar el descarte en esta ventana de compra (solo informativo; se limpia al cerrarla).
var purchase_queue: Array[int] = [] ## Ventana de compra: ids de quienes aún deben decidir, en orden de turno. El primero es a quien se le pregunta ahora; vacía fuera de `PHASE_PURCHASE`.
var meld_sequence: int = 0 ## Contador incremental para asignar ids limpios a cada `Meld`.
var stolen_joker_ids: Array[StringName] = [] ## Jokers que el jugador en turno recuperó de una seguidilla en este turno (`CommandReplaceJoker`). Son los únicos jokers que se pueden descartar (ver `RulesEngine.can_discard_card`). 


func _init(
	p_number: int = 1,
	p_requirement: Array[StringName] = [],
	p_turn_order: Array[int] = [],
	p_deck: DeckState = null
) -> void:
	number = p_number
	requirement = p_requirement.duplicate()
	turn_order = p_turn_order.duplicate()
	deck = p_deck
	phase = PHASE_DRAW
	turn_index = 0


# ----------------------------------------------------------------------------
# Metodos de turno
# ----------------------------------------------------------------------------

# Retorna el id del jugador que tiene el turno, o -1 si no hay turnos
func current_player_id() -> int:
	if turn_order.is_empty():
		return -1
	return turn_order[posmod(turn_index, turn_order.size())]


# Verifica si el jugador consultado tiene el turno y la ronda sigue en juego.
# Nota de conexión: si está eliminado o desconectado lo valida `MatchState.can_act()`.
func can_act(player_id: int) -> bool:
	return phase != PHASE_ROUND_END and current_player_id() == player_id


# Avanza al siguiente jugador que pueda jugar (`playable_ids` los entrega
# `MatchState.playable_ids()`) y devuelve su id. Si ninguno puede, la ronda termina y devuelve -1.
func next_turn(playable_ids: Array[int]) -> int:
	taken_discard_id = &""
	discard_passed_ids.clear()
	purchase_queue.clear()
	var total := turn_order.size()
	for _step in range(total):
		turn_index = (turn_index + 1) % total # El módulo vuelve al inicio al llegar al final de `turn_order`.
		if turn_order[turn_index] in playable_ids:
			phase = PHASE_DRAW # Reinicia la fase al inicio del turno del siguiente jugador.
			return turn_order[turn_index]
	phase = PHASE_ROUND_END
	return -1


# Ids de los jugadores (que pueden jugar) que están entre el jugador en turno y `player_id`,
# en orden de turno y sin incluir a ninguno de los dos: son quienes tienen prioridad para
# comprar el descarte antes que `player_id`.
func players_between_current_and(player_id: int, playable_ids: Array[int]) -> Array[int]:
	var between: Array[int] = []
	var total := turn_order.size()
	for step in range(1, total):
		var candidate_id: int = turn_order[posmod(turn_index + step, total)]
		if candidate_id == player_id:
			return between
		if candidate_id in playable_ids:
			between.append(candidate_id)
	return between


# Ids de los jugadores (que pueden jugar) que van DESPUÉS del jugador en turno, en orden de
# turno y sin incluirlo: es el orden en que se les ofrece comprar el descarte cuando el
# jugador en turno roba del mazo.
func players_after_current(playable_ids: Array[int]) -> Array[int]:
	var after: Array[int] = []
	var total := turn_order.size()
	for step in range(1, total):
		var candidate_id: int = turn_order[posmod(turn_index + step, total)]
		if candidate_id in playable_ids:
			after.append(candidate_id)
	return after


# ----------------------------------------------------------------------------
# Metodos de la ventana de compra (solo mutan datos; las reglas las decide RulesEngine)
# ----------------------------------------------------------------------------

# Jugador a quien se le está preguntando si compra el descarte (-1 si no hay ventana abierta)
func purchase_current_id() -> int:
	if phase != PHASE_PURCHASE or purchase_queue.is_empty():
		return -1
	return purchase_queue[0]


# True si hay una ventana de compra abierta con alguien por decidir
func is_purchase_open() -> bool:
	return phase == PHASE_PURCHASE and not purchase_queue.is_empty()


# Abre la ventana de compra: `candidates` en orden de turno (el primero decide primero)
func begin_purchase(candidates: Array[int]) -> void:
	purchase_queue.assign(candidates)
	discard_passed_ids.clear()
	phase = PHASE_PURCHASE


# El jugador al que se le preguntaba rechazó: se le quita de la cola (pasa el siguiente)
func skip_purchase_candidate() -> void:
	if not purchase_queue.is_empty():
		purchase_queue.pop_front()


# Cierra la ventana (alguien compró o todos rechazaron) y el jugador en turno sigue en `PHASE_ACTION`
func close_purchase() -> void:
	purchase_queue.clear()
	discard_passed_ids.clear()
	if phase == PHASE_PURCHASE:
		phase = PHASE_ACTION


# Retorna true si la ronda terminó (el motor pone `PHASE_ROUND_END` al cerrar la ronda)
func is_over() -> bool:
	return phase == PHASE_ROUND_END


# ----------------------------------------------------------------------------
# Metodos de la mesa
# ----------------------------------------------------------------------------

# Genera un id único para cada jugada bajada: ronda + contador incremental (ej. "r1-m02")
func next_meld_id() -> StringName:
	meld_sequence += 1
	return StringName("r%d-m%02d" % [number, meld_sequence])


# Busca una jugada de la mesa por su id (null si no existe)
func meld_by_id(meld_id: StringName) -> Meld:
	for m in table:
		if m.id == meld_id:
			return m
	return null


#----------------------------------------------------------------------------
#Metodos para proyectar el estado de la ronda (para UI/red)
#----------------------------------------------------------------------------

# Proyecta la ronda para la UI/red. No recibe `for_player_id` porque nada de la
# ronda es privado: del mazo solo se muestran los conteos y la carta visible
# del descarte; las manos las proyecta `PlayerState.to_view()`.
func to_view() -> Dictionary:
	var table_view: Array[Dictionary] = []
	for m in table:
		table_view.append(m.to_view())

	var draw_count := 0
	var discard_count := 0
	var top_discard: Dictionary = {}
	if deck != null:
		draw_count = deck.draw_pile.size()
		discard_count = deck.discard_pile.size()
		var top_card: CardInstance = deck.peek_discard()
		if top_card != null:
			top_discard = top_card.to_view()

	return {
		"number": number,
		"phase": phase,
		"current_player_id": current_player_id(),
		"requirement": requirement.duplicate(),
		"taken_discard_id": taken_discard_id,
		"stolen_joker_ids": stolen_joker_ids.duplicate(),
		"purchase_player_id": purchase_current_id(),
		"purchase_queue": purchase_queue.duplicate(),
		"draw_count": draw_count,
		"discard_count": discard_count,
		"top_discard": top_discard,
		"table": table_view,
	}


#----------------------------------------------------------------------------
#Metodos para serializar y reconstruir la ronda (guardado/replay)
#----------------------------------------------------------------------------

# Serializa el estado completo de la ronda (incluyendo datos ocultos como el
# orden del mazo) a un Dictionary compatible con JSON (StringName -> String).
func to_dict() -> Dictionary:
	var requirement_serialized: Array[String] = []
	for r in requirement:
		requirement_serialized.append(String(r))

	var table_serialized: Array[Dictionary] = []
	for m in table:
		table_serialized.append(m.to_dict())

	return {
		"number": number,
		"phase": String(phase),
		"turn_order": turn_order.duplicate(),
		"turn_index": turn_index,
		"requirement": requirement_serialized,
		"deck": deck.to_dict() if deck != null else {},
		"table": table_serialized,
		"taken_discard_id": String(taken_discard_id),
		"meld_sequence": meld_sequence,
		"discard_passed_ids": discard_passed_ids.duplicate(),
		"purchase_queue": purchase_queue.duplicate(),
		"stolen_joker_ids": stolen_joker_ids.map(func(id): return String(id)),
	}


# Reconstruye una ronda desde un Dictionary guardado (delega en DeckState y Meld)
static func from_dict(data: Dictionary, catalog: CardCatalog) -> RoundState:
	var requirement_restored: Array[StringName] = []
	for r in data.get("requirement", []):
		requirement_restored.append(StringName(r))

	var turn_order_restored: Array[int] = []
	for player_id in data.get("turn_order", []):
		turn_order_restored.append(int(player_id))

	var deck_data: Dictionary = data.get("deck", {})
	var deck_restored: DeckState = null
	if not deck_data.is_empty():
		deck_restored = DeckState.from_dict(deck_data, catalog)

	var restored := RoundState.new(
		int(data.get("number", 1)),
		requirement_restored,
		turn_order_restored,
		deck_restored
	)
	restored.phase = StringName(data.get("phase", PHASE_DRAW))
	restored.turn_index = int(data.get("turn_index", 0))
	restored.taken_discard_id = StringName(data.get("taken_discard_id", ""))
	restored.meld_sequence = int(data.get("meld_sequence", 0))
	for passed_id in data.get("discard_passed_ids", []):
		restored.discard_passed_ids.append(int(passed_id))
	for queued_id in data.get("purchase_queue", []):
		restored.purchase_queue.append(int(queued_id))
	for stolen_id in data.get("stolen_joker_ids", []):
		restored.stolen_joker_ids.append(StringName(stolen_id))

	for meld_data in data.get("table", []):
		if meld_data is Dictionary:
			restored.table.append(Meld.from_dict(meld_data, catalog))

	return restored