class_name CommandDiscardCard
extends Command
##
## Descarta 1 carta de la mano al pozo de descarte durante `PHASE_ACTION` para
## cerrar el turno. Si el jugador se queda sin cartas, gana la ronda.
##
## Al ejecutarse:
## - Verifica turno activo, fase `PHASE_ACTION` y `RulesEngine.can_discard_card`
##   (la carta está en la mano, no es la tomada del descarte en este turno y, en
##   Rommy 500 / duelo final, el descarte debe dejar la mano vacía).
## - Quita la carta de `PlayerState.hand` y la deja arriba del descarte
##   (`DeckState.place_discard`).
## - Cierra el turno con `RulesEngine.close_turn`: si la mano quedó vacía termina la
##   ronda (puntos, eliminados y fin de partida); si no, pasa el turno.
##
## Trabaja sobre `MatchState`, `RoundState`, `PlayerState`, `DeckState` y `CardInstance`.

var card_id: StringName = &""
var is_round_close: bool = false


func _init(p_player_id: int = -1, p_card_id: StringName = &"") -> void:
	super._init(p_player_id)
	card_id = p_card_id


# --- Validación ---

func can_execute(state: MatchState) -> bool:
	if state == null or state.current_round == null or state.status != MatchState.STATUS_PLAYING:
		result_message = "No hay una ronda activa en la partida."
		return false

	if not state.can_act(player_id):
		result_message = "No es tu turno para descartar."
		return false

	var round_state := state.current_round
	if round_state.phase != RoundState.PHASE_ACTION:
		result_message = "Debes robar una carta antes de descartar."
		return false

	if round_state.deck == null:
		result_message = "No hay mazo activo en la ronda."
		return false

	if card_id == &"":
		result_message = "Selecciona la carta que deseas descartar."
		return false

	# Reglas: carta en la mano, no la tomada del descarte y, en Rommy 500, cerrar la mano
	var rules_check := rules().can_discard_card(state, player_id, card_id)
	if not rules_check.ok:
		result_message = rules_check.message
		return false

	return true


# --- Ejecución ---

func execute(state: MatchState) -> bool:
	generated_events.clear()
	if not can_execute(state):
		return false

	var round_state := state.current_round
	var player := state.player_by_id(player_id)

	var discarded_card := player.remove_card(card_id)
	round_state.deck.place_discard(discarded_card)

	var card_view := discarded_card.to_view()
	var card_label: String = card_view.get("short_label", String(card_id))

	is_round_close = player.hand.is_empty()
	# Descarte extra del joker recuperado de una seguidilla: no cierra el turno (si aún le quedan
	# cartas, debe descartar otra encima). Solo se permite un descarte de joker por turno.
	var is_joker_discard := discarded_card.is_joker()
	var turn_continues := is_joker_discard and not is_round_close
	if is_joker_discard:
		round_state.stolen_joker_ids.clear()
	executed = true
	result_data = {
		"card": discarded_card,
		"instance_id": card_id,
		"card_view": card_view,
		"is_round_close": is_round_close,
		"is_joker": is_joker_discard,
		"turn_continues": turn_continues,
	}
	if is_round_close:
		result_message = "¡%s descartó %s y CERRÓ LA RONDA!" % [player.name, card_label]
	elif turn_continues:
		result_message = "%s descartó el JOKER; ahora debe descartar otra carta encima." % player.name
	else:
		result_message = "%s descartó %s." % [player.name, card_label]

	generated_events.append(Events.create(Events.CARD_DISCARDED, {
		"player_id": player_id,
		"card": card_view,
		"hand_size": player.hand.size(),
		"discard_count": round_state.deck.discard_count(),
		"is_joker": is_joker_discard,
		"turn_continues": turn_continues,
	}))

	# Descarte de joker con cartas en mano: el turno sigue (falta el descarte normal encima)
	if turn_continues:
		return true

	# close_turn: ronda terminada (con puntos) si la mano quedó vacía; si no, siguiente turno
	generated_events.append_array(rules().close_turn(state, player_id))
	return true
