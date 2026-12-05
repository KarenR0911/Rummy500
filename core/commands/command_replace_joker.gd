class_name CommandReplaceJoker
extends Command
##
## Recupera un comodín (`JOKER`) de una jugada bajada en la mesa (`RoundState.table`)
## poniendo en su lugar la carta natural que el comodín representaba
## (ej. 6♦ en 4♦-5♦-JOKER-7♦). El comodín pasa a la mano del jugador.
##
## Al ejecutarse:
## - Verifica turno activo, `PHASE_ACTION`, jugador ya bajado (`PlayerState.is_down`)
##   y que la carta de reemplazo sea natural y esté en su mano.
## - Localiza el `Meld` por `meld_id` y comprueba con
##   `MeldValidator.joker_replacement` que la carta encaje en el puesto de un joker.
## - Pasa la carta natural a `CardInstance.ZONE_MELD` y el comodín a la mano
##   (`PlayerState.add_card`), y reordena el `Meld` con `Meld.replace_cards()`.
## - Reporta `Events.JOKER_REPLACED`.
##
## Trabaja sobre `MatchState`, `RoundState`, `PlayerState`, `CardInstance`, `Meld` y `MeldValidator`.

var meld_id: StringName = &""
var replacement_card_id: StringName = &""


func _init(
	p_player_id: int = -1,
	p_meld_id: StringName = &"",
	p_replacement_card_id: StringName = &""
) -> void:
	super._init(p_player_id)
	meld_id = p_meld_id
	replacement_card_id = p_replacement_card_id


# --- Validación ---

func can_execute(state: MatchState) -> bool:
	if state == null or state.current_round == null or state.status != MatchState.STATUS_PLAYING:
		result_message = "No hay una ronda activa en la partida."
		return false

	if not state.can_act(player_id):
		result_message = "Solo puedes robar un Joker en tu turno después de robar carta."
		return false

	var round_state := state.current_round
	if round_state.phase != RoundState.PHASE_ACTION:
		result_message = "Solo puedes robar un Joker durante la fase de acción."
		return false

	var player := state.player_by_id(player_id)
	if player == null or not player.is_down:
		result_message = "Primero debes bajar tu jugada completa antes de robar un Joker."
		return false

	var replacement_card := player.card_by_id(replacement_card_id)
	if replacement_card == null or replacement_card.is_joker():
		result_message = "Selecciona la carta natural de tu mano que sustituye al Joker."
		return false

	var meld := round_state.meld_by_id(meld_id)
	if meld == null:
		result_message = "Jugada inválida o inexistente en la mesa."
		return false

	if meld.kind != Meld.KIND_RUN:
		result_message = "Solo se puede reemplazar un Joker en una seguidilla; en los tríos no."
		return false

	if meld.joker_slots().is_empty():
		result_message = "Esta jugada no tiene ningún Joker para reemplazar."
		return false

	var replacement: Dictionary = rules().validator.joker_replacement(meld, replacement_card)
	if replacement.is_empty():
		var card_label: String = replacement_card.to_view().get("short_label", String(replacement_card_id))
		result_message = "La carta %s no sustituye al Joker." % card_label
		return false

	result_data["stolen_joker"] = replacement["joker"]
	result_data["ordered_cards"] = replacement["cards"]
	result_data["new_ace_mode"] = replacement["ace_mode"]
	return true


# --- Ejecución ---

func execute(state: MatchState) -> bool:
	generated_events.clear()
	if not can_execute(state):
		return false

	var round_state := state.current_round
	var player := state.player_by_id(player_id)
	var meld := round_state.meld_by_id(meld_id)

	var stolen_joker: CardInstance = result_data["stolen_joker"]
	var ordered_cards: Array = result_data["ordered_cards"]
	var new_ace_mode: StringName = result_data["new_ace_mode"]

	# La carta natural sale de la mano y entra en la mesa
	var used_card := player.remove_card(replacement_card_id)
	used_card.move_to(CardInstance.ZONE_MELD, meld.owner_id)

	# El comodín liberado pasa de la mesa a la mano del jugador
	player.add_card(stolen_joker)

	# Puedes descartarlo (junto con otra carta encima); ver `RulesEngine.can_discard_card`
	round_state.stolen_joker_ids.append(stolen_joker.instance_id)

	# Actualiza de forma atómica el orden de cartas y el modo del As en el Meld
	meld.replace_cards(ordered_cards, new_ace_mode)

	var used_view := used_card.to_view()
	var joker_view := stolen_joker.to_view()
	var meld_view := meld.to_view()
	var card_label: String = used_view.get("short_label", String(replacement_card_id))

	executed = true
	result_data["used_card_view"] = used_view
	result_data["joker_view"] = joker_view
	result_data["meld_view"] = meld_view
	result_message = "¡%s robó el JOKER usando %s!" % [player.name, card_label]

	generated_events.append(Events.create(Events.JOKER_REPLACED, {
		"player_id": player_id,
		"meld_id": meld_id,
		"meld_owner_id": meld.owner_id,
		"used_card": used_view,
		"stolen_joker": joker_view,
		"meld": meld_view,
	}))
	return true
