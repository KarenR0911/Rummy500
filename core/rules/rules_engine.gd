class_name RulesEngine
extends RefCounted
## core/rules/rules_engine.gd
## RESUMEN: Punto de entrada de las reglas. apply() le entrega el motor a un Command, deja que
## se valide (can_execute) y lo ejecuta devolviendo los eventos ocurridos. Además reúne las reglas que
## comparten los comandos (descartar, bajarse, pegar, comprar el descarte) y el cierre
## del turno y de la ronda (puntajes, eliminados, fin de partida).
## No conoce botones, red, animaciones ni temporizadores.

## Cartas de castigo que se roban al comprar el descarte (tras el robo del mazo del jugador en turno).
const PURCHASE_PENALTY_DRAWS := 1

var config: RulesConfig = null
var validator: MeldValidator = null
var requirements: RoundRequirements = null
var scoring: Scoring = null


func _init(p_config: RulesConfig = null) -> void:
	config = p_config if p_config != null else RulesConfig.new()
	validator = MeldValidator.new(config)
	requirements = RoundRequirements.new(config, validator)
	scoring = Scoring.new(config)


# ----------------------------------------------------------------------------
# Aplicar comandos
# ----------------------------------------------------------------------------

# Aplica un comando: comprueba que haya partida y ronda, deja que el comando se valide
# (`can_execute`) y lo ejecuta. Devuelve sus eventos o, si no es válido, solo COMMAND_REJECTED
# (el estado no cambia; el servicio decide a quién se le avisa).
# `command` no lleva tipo a propósito: así RulesEngine no depende de Command y se evita
# una dependencia circular (Command guarda un RulesEngine) que Godot no logra resolver.
func apply(state: MatchState, command) -> Array[Dictionary]:
	if command == null:
		return _rejected(-1, ValidationResult.NO_COMMAND, "No hay comando.")
	command.engine = self
	command.executed = false
	command.generated_events.clear()
	if state == null or state.current_round == null:
		return _rejected(command.player_id, ValidationResult.NO_ROUND, "No hay una ronda en curso.")
	if state.is_over():
		return _rejected(command.player_id, ValidationResult.MATCH_OVER, "La partida terminó.")
	if not command.can_execute(state) or not command.execute(state):
		var message : String = command.result_message if not command.result_message.is_empty() else "Acción no permitida."
		return _rejected(command.player_id, &"", message)
	var events: Array[Dictionary] = []
	events.assign(command.generated_events)
	return events


func _rejected(player_id: int, code: StringName, message: String) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	events.append(Events.create(Events.COMMAND_REJECTED, {
		"player_id": player_id,
		"code": String(code),
		"message": message,
	}))
	return events


# ----------------------------------------------------------------------------
# Consultas de la ronda
# ----------------------------------------------------------------------------

# Duelo final: quedan exactamente 2 jugadores en competencia (se juega como Rommy 500)
func is_final_duel(state: MatchState) -> bool:
	# Una partida creada con 2 jugadores debe jugar las rondas normales 1 a 4.
	# El modo duelo solo comienza cuando una partida con más jugadores queda reducida a 2.
	return state.players.size() > 2 and state.active_players().size() == 2


# True si en esta ronda todo se baja de una vez (ronda 4 o duelo final)
func is_all_at_once(state: MatchState) -> bool:
	if state.current_round == null:
		return false
	return config.is_all_at_once(state.current_round.number, is_final_duel(state))


# True si el mazo no tiene cartas y el descarte no alcanza para reciclarse
func is_deck_exhausted(state: MatchState) -> bool:
	if state.current_round == null or state.current_round.deck == null:
		return true
	var deck: DeckState = state.current_round.deck
	return deck.is_empty() and deck.discard_count() <= 1


# True si el jugador ganó la ronda al quedarse sin cartas
func check_round_win(player: PlayerState) -> bool:
	return player.hand.is_empty()


# ----------------------------------------------------------------------------
# Reglas de las acciones (las usan los comandos en validate())
# ----------------------------------------------------------------------------

# Descartar `card_id`: debe estar en la mano y no puede ser la carta tomada del descarte en
# este turno. En Rommy 500 / duelo final el descarte normal está permitido (el que cierra
# no descarta: baja toda la mano); solo se prohíbe si config.all_at_once_allows_discard es false.
func can_discard_card(state: MatchState, player_id: int, card_id: StringName) -> ValidationResult:
	var player := state.player_by_id(player_id)
	if player == null or state.current_round == null:
		return ValidationResult.fail(ValidationResult.PLAYER_NOT_FOUND, "Jugador o ronda no encontrados.")
	if not player.has_card(card_id):
		return ValidationResult.fail(ValidationResult.CARD_NOT_IN_HAND, "No tienes esa carta en la mano.")
	if state.current_round.taken_discard_id == card_id:
		return ValidationResult.fail(ValidationResult.DISCARD_TAKEN_CARD, "No puedes descartar en este mismo turno la carta que acabas de tomar del descarte.")
	var card := player.card_by_id(card_id)
	if card != null and card.is_joker() and not _may_discard_joker(state, player, card_id):
		return ValidationResult.fail(ValidationResult.JOKER_NOT_DISCARDABLE, "Los jokers no se pueden descartar (solo el que acabas de recuperar de una seguidilla).")
	if is_all_at_once(state) and not config.all_at_once_allows_discard and player.hand.size() > 1:
		return ValidationResult.fail(ValidationResult.MUST_CLOSE_HAND, "En Rommy 500 no se permite descartar si no se cierra la mano de golpe.")
	return ValidationResult.success()

# Un joker solo se puede descartar si es uno de los que este jugador recuperó de una seguidilla.
# Salvaguarda: si en la mano solo quedan jokers, también se permite (si no, el
# jugador no podría terminar su turno nunca).
func _may_discard_joker(state: MatchState, player: PlayerState, card_id: StringName) -> bool:
	if state.current_round.stolen_joker_ids.has(card_id):
		return true
	for held in player.hand:
		if not held.is_joker():
			return false
	return true

# Compra del descarte (regla opcional). Solo existe cuando el jugador en turno robó del MAZO
# (fase PURCHASE): se pregunta a los demás uno por uno, en orden de turno, y `permission_granted`
# es true solo para a quien se le está preguntando ahora (ver `has_purchase_permission`).
# Además tiene que haber carta en el descarte y cartas para la de castigo.
func can_buy_discard(state: MatchState, player_id: int, permission_granted: bool) -> ValidationResult:
	if not config.allow_discard_purchase:
		return ValidationResult.fail(ValidationResult.PURCHASE_NOT_ALLOWED, "La compra del descarte está desactivada en este reglamento.")
	if state.current_round == null:
		return ValidationResult.fail(ValidationResult.NO_ROUND, "No hay una ronda en curso.")
	if state.current_round.current_player_id() == player_id:
		return ValidationResult.fail(ValidationResult.PURCHASE_NOT_ALLOWED, "En tu propio turno tomas normalmente, no necesitas comprar.")
	if state.current_round.phase != RoundState.PHASE_PURCHASE:
		return ValidationResult.fail(ValidationResult.PURCHASE_NOT_ALLOWED, "La compra solo se ofrece cuando el jugador en turno roba del mazo.")
	var deck := state.current_round.deck
	if deck.peek_discard() == null:
		return ValidationResult.fail(ValidationResult.NOTHING_TO_TAKE, "No hay carta en el descarte.")
	if not permission_granted:
		return ValidationResult.fail(ValidationResult.PURCHASE_NOT_ALLOWED, "Todavía no te toca decidir: se pregunta a los jugadores uno por uno, en orden de turno.")
	if penalty_cards_available(deck) <= 0:
		return ValidationResult.fail(ValidationResult.DECK_EMPTY, "No hay cartas suficientes en el mazo para la carta de castigo.")
	return ValidationResult.success()


# Cartas que quedan para el castigo una vez que se retira la carta visible del descarte:
# las del mazo de robo más las que se podrían reciclar del descarte (el reciclaje deja la
# carta superior, así que hacen falta al menos 2 cartas restantes en el descarte).
func penalty_cards_available(deck: DeckState) -> int:
	if deck == null:
		return 0
	return deck.draw_count() + maxi(0, deck.discard_count() - 2)


# True si, tras robar del mazo el jugador en turno, se puede abrir la ventana de compra:
# la compra está activada, hay carta visible en el descarte, alcanza para el castigo y hay
# al menos otro jugador que pueda decidir.
func can_open_purchase_window(state: MatchState) -> bool:
	if not config.allow_discard_purchase or state.current_round == null:
		return false
	var deck := state.current_round.deck
	if deck == null or deck.peek_discard() == null:
		return false
	if penalty_cards_available(deck) <= 0:
		return false
	return not state.current_round.players_after_current(state.playable_ids()).is_empty()


# Bajar jugadas. `groups` es una lista de grupos de CardInstance (ya sacados de la mano).
# - Primera bajada: deben cumplir el patrón de la ronda (RoundRequirements).
# - Ya bajado (jugadas sueltas): cada grupo debe ser válido; en Rommy 500 / duelo final
#   no se permite bajarse por partes.
func can_meld(state: MatchState, player_id: int, groups: Array) -> ValidationResult:
	var player := state.player_by_id(player_id)
	if player == null or state.current_round == null:
		return ValidationResult.fail(ValidationResult.PLAYER_NOT_FOUND, "Jugador o ronda no encontrados.")
	if groups.is_empty():
		return ValidationResult.fail(ValidationResult.EMPTY, "No hay jugadas para bajar.")

	var in_hand := _cards_in_hand(player, groups)
	if not in_hand.ok:
		return in_hand

	# Rommy 500 / duelo final: se baja TODA la mano de una vez, sin descarte final.
	if is_all_at_once(state) and not player.is_down:
		var total_cards := 0
		for group in groups:
			total_cards += group.size()
		if total_cards != player.hand.size():
			return ValidationResult.fail(
				ValidationResult.MUST_CLOSE_HAND,
				"En Rommy 500 debes bajar todas las cartas de tu mano de una sola vez, sin descarte final."
			)

	if player.is_down:
		if is_all_at_once(state):
			return ValidationResult.fail(ValidationResult.ALREADY_DOWN, "En Rommy 500 no se permite bajarse por partes.")
		for group in groups:
			var typed_group: Array[CardInstance] = []
			typed_group.assign(group)
			var result := validator.validate(typed_group)
			if not result.ok:
				return result
		return ValidationResult.success()

	return requirements.check_initial_meld(state.current_round.number, groups, is_final_duel(state))


# Pegar cartas a una jugada de la mesa: el jugador ya debe haberse bajado y el grupo
# resultante debe seguir siendo válido. Si es válido, quien ejecuta aplica
# `meld.replace_cards(validator.combined_cards(...), result.ace_mode)` y mueve las cartas.
func can_extend(
	state: MatchState,
	player_id: int,
	meld_id: StringName,
	extra_cards: Array[CardInstance],
	append_to_end: bool = true
) -> ValidationResult:
	var player := state.player_by_id(player_id)
	if player == null or state.current_round == null:
		return ValidationResult.fail(ValidationResult.PLAYER_NOT_FOUND, "Jugador o ronda no encontrados.")
	if not player.is_down:
		return ValidationResult.fail(ValidationResult.MUST_BE_DOWN, "Antes de bajarte no puedes pegar cartas a la mesa.")
	var meld := state.current_round.meld_by_id(meld_id)
	if meld == null:
		return ValidationResult.fail(ValidationResult.MELD_NOT_FOUND, "Esa jugada no existe en la mesa.")
	var in_hand := _cards_in_hand(player, [extra_cards])
	if not in_hand.ok:
		return in_hand
	return validator.can_extend(meld, extra_cards, append_to_end)


# Comprueba que todas las cartas de los grupos estén en la mano y no se repitan
func _cards_in_hand(player: PlayerState, groups: Array) -> ValidationResult:
	var seen: Dictionary = {}
	for group in groups:
		if not (group is Array):
			return ValidationResult.fail(ValidationResult.NOT_A_MELD, "Formato de jugada inválido.")
		for card in group:
			if not (card is CardInstance) or not player.has_card(card.instance_id):
				return ValidationResult.fail(ValidationResult.CARD_NOT_IN_HAND, "Una de las cartas no está en tu mano.")
			if seen.has(card.instance_id):
				return ValidationResult.fail(ValidationResult.DUPLICATE_CARD, "La misma carta aparece dos veces.")
			seen[card.instance_id] = true
	return ValidationResult.success()


# Opciones para bajar `cards` (selección sin agrupar): cada una reparte TODAS las cartas en
# jugadas válidas ya ordenadas y cumple `can_meld` (patrón de la ronda). Cada opción:
# {"melds": [{"kind", "cards", "ace_mode"}]}. Vacío si no hay ninguna.
func meld_options(state: MatchState, player_id: int, cards: Array[CardInstance]) -> Array[Dictionary]:
	var options: Array[Dictionary] = []
	for grouping in validator.groupings(cards):
		var groups: Array = []
		for meld_spec in grouping:
			groups.append(meld_spec["cards"])
		if can_meld(state, player_id, groups).ok:
			options.append({"melds": grouping})
	return options


# True si a `buyer_id` es a quien se le está preguntando ahora si compra el descarte (cabeza
# de `RoundState.purchase_queue`). Los anteriores en el orden de turno ya rechazaron con
# CommandPassTurn; los posteriores todavía esperan su aviso.
func has_purchase_permission(state: MatchState, buyer_id: int) -> bool:
	var current_round := state.current_round
	if current_round == null:
		return false
	return current_round.purchase_current_id() == buyer_id


# ----------------------------------------------------------------------------
# Ventana de compra (la abre CommandDrawCard; la avanzan CommandPassTurn y CommandBuyDiscard)
# ----------------------------------------------------------------------------

# Se llama justo después de que el jugador en turno roba del MAZO. Si se puede comprar, deja la
# ronda en PHASE_PURCHASE y avisa (PURCHASE_OFFERED) al primer jugador en orden de turno; si no,
# el jugador en turno sigue directamente en PHASE_ACTION.
func open_purchase_window(state: MatchState) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	var current_round := state.current_round
	if current_round == null:
		return events
	if not can_open_purchase_window(state):
		current_round.phase = RoundState.PHASE_ACTION
		return events
	current_round.begin_purchase(current_round.players_after_current(state.playable_ids()))
	events.append(_purchase_offered_event(state))
	return events


# Se llama cuando el jugador al que se le preguntaba rechazó: avisa al siguiente en orden de
# turno o, si ya no queda nadie, cierra la ventana sin compra.
func advance_purchase(state: MatchState) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	var current_round := state.current_round
	if current_round == null:
		return events
	current_round.skip_purchase_candidate()
	if current_round.purchase_queue.is_empty():
		return close_purchase_window(state, -1)
	events.append(_purchase_offered_event(state))
	return events


# Cierra la ventana de compra (el jugador en turno pasa a PHASE_ACTION). `buyer_id` = quien
# compró, o -1 si todos rechazaron.
func close_purchase_window(state: MatchState, buyer_id: int) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	var current_round := state.current_round
	if current_round == null:
		return events
	current_round.close_purchase()
	events.append(Events.create(Events.PURCHASE_CLOSED, {
		"turn_player_id": current_round.current_player_id(),
		"bought": buyer_id != -1,
		"buyer_id": buyer_id,
	}))
	return events


# Aviso para el jugador al que le toca decidir: la carta que se ofrece es la superior del descarte.
func _purchase_offered_event(state: MatchState) -> Dictionary:
	var current_round := state.current_round
	var offered: CardInstance = current_round.deck.peek_discard()
	return Events.create(Events.PURCHASE_OFFERED, {
		"player_id": current_round.purchase_current_id(),
		"turn_player_id": current_round.current_player_id(),
		"card": offered.to_view() if offered != null else {},
		"queue": current_round.purchase_queue.duplicate(),
	})


# ----------------------------------------------------------------------------
# Cierre de turno y de ronda (los llaman los comandos al terminar execute())
# ----------------------------------------------------------------------------

# Cierra el turno: si el jugador se quedó sin cartas gana la ronda; si no, pasa al siguiente
func close_turn(state: MatchState, player_id: int) -> Array[Dictionary]:
	var player := state.player_by_id(player_id)
	if player != null and check_round_win(player):
		return end_round(state, player_id)
	return end_turn(state)


# Pasa el turno al siguiente jugador que pueda jugar. Si nadie puede, la ronda termina.
func end_turn(state: MatchState) -> Array[Dictionary]:
	var current_round := state.current_round
	var next_id := current_round.next_turn(state.playable_ids())
	if next_id == -1:
		return end_round(state, -1)
	var events: Array[Dictionary] = []
	events.append(Events.create(Events.TURN_CHANGED, {
		"player_id": next_id,
		"phase": String(current_round.phase),
	}))
	return events


# Termina la ronda: suma puntos, elimina a quienes llegan a 500 y, si queda un solo jugador
# (o ninguno), termina la partida. winner_id = -1 si nadie cerró (ej. se agotó el mazo).
func end_round(state: MatchState, winner_id: int) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	var current_round := state.current_round
	if current_round == null:
		return events

	current_round.phase = RoundState.PHASE_ROUND_END
	var results := scoring.apply_round_end(state, winner_id)
	var status := scoring.evaluate_match_status(state)

	events.append(Events.create(Events.ROUND_ENDED, {
		"round": current_round.number,
		"winner_id": winner_id,
		"results": results,
		"eliminated_ids": status["eliminated_ids"],
		"is_final_duel": status["is_final_duel"],
	}))

	if status["match_finished"]:
		state.finish(int(status["winner_id"]))
		events.append(Events.create(Events.MATCH_ENDED, {"winner_id": state.winner_id}))
	return events


# Empieza la ronda siguiente (la ronda actual debe haber terminado y la partida seguir).
# Devuelve ROUND_STARTED y TURN_CHANGED, o una lista vacía si no se puede empezar.
func start_next_round(state: MatchState, factory: MatchFactory) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	if state.is_over() or state.current_round == null or not state.current_round.is_over():
		return events
	var next_round := factory.start_round(state, state.current_round.number + 1)
	if next_round == null:
		return events
	events.append(Events.create(Events.ROUND_STARTED, {"round": next_round.to_view()}))
	events.append(Events.create(Events.TURN_CHANGED, {
		"player_id": next_round.current_player_id(),
		"phase": String(next_round.phase),
	}))
	return events
