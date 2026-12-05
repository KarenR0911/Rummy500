class_name LocalMatchService
extends RefCounted
## core/services/local_match_service.gd
## Fachada de dominio para una partida local (hotseat):
## arma catálogo, mazo, partida y motor; la UI solo manda comandos y lee snapshots.
## No conoce escenas, botones ni red. El host LAN puede reutilizarla.

var config: RulesConfig = null
var catalog: CardCatalog = null
var deck_factory: DeckFactory = null
var factory: MatchFactory = null
var engine: RulesEngine = null
var state: MatchState = null


func _init(p_config: RulesConfig = null) -> void:
	config = p_config if p_config != null else RulesConfig.new()
	catalog = CardCatalog.build(config)
	deck_factory = DeckFactory.new(catalog)
	factory = MatchFactory.new(config, deck_factory)
	engine = RulesEngine.new(config)


func new_match(player_count: int = 2, names: Array = [], master_seed: int = 0) -> MatchState:
	if not config.is_valid_player_count(player_count):
		return null
	var entries: Array[Dictionary] = []
	for i in range(player_count):
		var player_name := str(names[i]) if i < names.size() and not str(names[i]).is_empty() else "Jugador %d" % (i + 1)
		entries.append({"id": i + 1, "name": player_name})
	state = factory.create_match(entries, master_seed)
	return state


func view(for_player_id: int = -1) -> Dictionary:
	if state == null:
		return {}
	if for_player_id < 0 and state.current_round != null:
		for_player_id = state.current_round.current_player_id()
	return state.to_view(for_player_id)


func current_player_id() -> int:
	return state.current_round.current_player_id() if state != null and state.current_round != null else -1


func current_player_name() -> String:
	var player := state.player_by_id(current_player_id()) if state != null else null
	return player.name if player != null else ""


func phase() -> StringName:
	return state.current_round.phase if state != null and state.current_round != null else &""


## Jugador al que se le está preguntando si compra el descarte (-1 si no hay ventana de compra).
func purchase_player_id() -> int:
	return state.current_round.purchase_current_id() if state != null and state.current_round != null else -1


func purchase_player_name() -> String:
	var player := state.player_by_id(purchase_player_id()) if state != null else null
	return player.name if player != null else ""


## True si el jugador en turno robó del mazo y se está ofreciendo el descarte a los demás.
func purchase_pending() -> bool:
	return purchase_player_id() != -1


func round_over() -> bool:
	return state != null and state.current_round != null and state.current_round.is_over()


func match_over() -> bool:
	return state != null and state.is_over()


func apply(command) -> Array[Dictionary]:
	if state == null:
		return []
	return engine.apply(state, command)


func draw(player_id: int) -> Array[Dictionary]:
	return apply(CommandDrawCard.new(player_id))


func take_discard(player_id: int) -> Array[Dictionary]:
	return apply(CommandTakeDiscard.new(player_id))


func play_melds(player_id: int, card_ids: Array[StringName], variant_index: int = 0) -> Array[Dictionary]:
	return apply(CommandPlayMelds.new(player_id, card_ids, variant_index))


func extend_meld(player_id: int, meld_id: StringName, card_ids: Array[StringName], variant_index: int = 0) -> Array[Dictionary]:
	return apply(CommandExtendMeld.new(player_id, meld_id, card_ids, variant_index))


func discard(player_id: int, card_id: StringName) -> Array[Dictionary]:
	return apply(CommandDiscardCard.new(player_id, card_id))

## Cambia un joker de una seguidilla de la mesa por la carta natural de la mano que representa;
## el joker pasa a la mano de quien hace la jugada.
func replace_joker(player_id: int, meld_id: StringName, card_id: StringName) -> Array[Dictionary]:
	return apply(CommandReplaceJoker.new(player_id, meld_id, card_id))


## True si esa carta de la mano ocupa el lugar de un joker de esa seguidilla (la UI la usa para
## decidir entre "pegar" y "reemplazar el joker").
func would_replace_joker(player_id: int, meld_id: StringName, card_id: StringName) -> bool:
	if state == null or state.current_round == null:
		return false
	var player := state.player_by_id(player_id)
	var meld := state.current_round.meld_by_id(meld_id)
	if player == null or meld == null:
		return false
	var card := player.card_by_id(card_id)
	return card != null and not engine.validator.joker_replacement(meld, card).is_empty()

func buy_discard(player_id: int) -> Array[Dictionary]:
	return apply(CommandBuyDiscard.new(player_id))


func reject_discard(player_id: int) -> Array[Dictionary]:
	return apply(CommandPassTurn.new(player_id, CommandPassTurn.REASON_DISCARD_REJECTED))


func yield_turn(player_id: int) -> Array[Dictionary]:
	return apply(CommandPassTurn.new(player_id, CommandPassTurn.REASON_YIELD_TURN))


func start_next_round() -> Array[Dictionary]:
	if state == null:
		return []
	return engine.start_next_round(state, factory)


func can_buy(player_id: int) -> bool:
	if state == null or state.current_round == null:
		return false
	return engine.can_buy_discard(state, player_id, engine.has_purchase_permission(state, player_id)).ok


func next_player_id() -> int:
	if state == null or state.current_round == null:
		return -1
	var playable := state.playable_ids()
	var current := current_player_id()
	var idx := playable.find(current)
	if idx == -1 or playable.is_empty():
		return -1
	return playable[(idx + 1) % playable.size()]
