extends SceneTree
## tests/rules_tests.gd
## Runner mínimo sin dependencias externas:
##   godot --headless -s tests/rules_tests.gd
## Cubre el reglamento del PDF: tamaños mínimos de tríos y seguidillas, jokers, As,
## cantidad de mazos, patrones de ronda, pegar cartas, Rommy 500 (se baja toda la mano),
## roles Mano/Porra, joker inicial en el descarte y compra del descarte.

var _failures: int = 0
var _config: RulesConfig
var _catalog: CardCatalog
var _validator: MeldValidator
var _requirements: RoundRequirements
var _serial: int = 0


func _initialize() -> void:
	_config = RulesConfig.new()
	_catalog = CardCatalog.build(_config)
	_validator = MeldValidator.new(_config)
	_requirements = RoundRequirements.new(_config, _validator)

	_test_deck_counts()
	_test_trio_sizes()
	_test_run_sizes()
	_test_jokers()
	_test_aces()
	_test_run_of_14()
	_test_trio_jokers_on_table()
	_test_joker_swap_and_discard()
	_test_round_requirements()
	_test_extend_melds()
	_test_rommy_500_closes_whole_hand()
	_test_roles()
	_test_initial_joker()
	_test_purchase()

	if _failures == 0:
		print("OK: todas las pruebas de reglas pasaron.")
		quit(0)
	else:
		push_error("FALLARON %d pruebas de reglas." % _failures)
		quit(1)


func _test_deck_counts() -> void:
	_expect(_config.deck_count_for(2) == 3, "2 jugadores (duelo final) usan 3 mazos")
	_expect(_config.deck_count_for(3) == 3, "3 jugadores usan 3 mazos")
	_expect(_config.deck_count_for(4) == 4, "4 jugadores usan 4 mazos")
	_expect(_config.deck_count_for(6) == 4, "6 jugadores usan 4 mazos")
	_expect(_config.deck_count_for(7) == 5, "7 jugadores usan 5 mazos")
	_expect(_config.deck_count_for(9) == 5, "9 jugadores usan 5 mazos")
	_expect(_config.deck_count_for(10) == 6, "10 jugadores usan 6 mazos")
	_expect(_config.deck_count_for(11) == 6, "11 jugadores usan 6 mazos")


func _test_trio_sizes() -> void:
	_expect(_validator.validate_trio(_cards(["C_7", "D_7", "P_7"])).ok, "trío de 3 es válido")
	_expect(_validator.validate_trio(_cards(["C_7", "D_7", "P_7", "T_7"])).ok, "trío de 4 es válido (el mínimo es 3)")
	_expect(_validator.validate_trio(_cards(["C_7", "D_7", "P_7", "T_7", "C_7"])).ok, "trío de 5 es válido")
	_expect(_validator.validate_trio(_cards(["C_7", "D_7"])).code == ValidationResult.WRONG_SIZE, "trío de 2 es inválido")
	_expect(_validator.validate_trio(_cards(["C_7", "D_8", "P_7"])).code == ValidationResult.MIXED_RANK, "trío con valores distintos es inválido")
	_expect(_validator.validate_trio(_cards(["C_7", "JOKER", "D_7"])).ok, "trío 2 naturales + joker intercalado es válido")
	_expect(_validator.validate_trio(_cards(["C_7", "JOKER", "D_7", "P_7"])).ok, "trío de 4 con un joker intercalado es válido")
	_expect(_validator.validate_trio(_cards(["C_7", "JOKER", "JOKER"])).code == ValidationResult.TOO_MANY_JOKERS, "trío con 2 jokers es inválido")
	_expect(_validator.validate_trio(_cards(["C_7", "JOKER", "JOKER", "D_7"])).code == ValidationResult.TOO_MANY_JOKERS, "trío de 4 con 2 jokers es inválido")
	_expect(_validator.validate_trio(_cards(["JOKER", "JOKER", "JOKER"])).code == ValidationResult.TOO_MANY_JOKERS, "trío de puros jokers es inválido")
	_expect(_validator.validate_trio(_cards(["JOKER", "C_7", "D_7"])).ok, "trío con el joker al inicio es válido")
	_expect(_validator.validate_trio(_cards(["C_7", "D_7", "JOKER"])).ok, "trío con el joker al final es válido")
	_expect(_validator.validate_trio(_cards(["C_7", "D_7", "P_7", "JOKER"])).ok, "trío de 4 con el joker al final es válido")
	_expect(_validator.validate(_cards(["D_K", "JOKER", "C_K"])).kind == Meld.KIND_TRIO, "validate reconoce un trío con joker sin pedir el tipo")
	_expect(_validator.validate_trio(_cards(["C_7", "D_8", "JOKER"])).code == ValidationResult.MIXED_RANK, "trío con joker y valores distintos es inválido")

func _test_run_sizes() -> void:
	_expect(_validator.validate_run(_cards(["P_9", "P_10", "P_J", "P_Q"])).ok, "seguidilla de 4 es válida")
	_expect(_validator.validate_run(_cards(["P_9", "P_10", "P_J"])).code == ValidationResult.WRONG_SIZE, "seguidilla de 3 es inválida")
	_expect(_validator.validate_run(_cards(["P_9", "P_10", "P_J", "P_Q", "P_K"])).ok, "seguidilla de 5 es válida (el mínimo es 4)")
	_expect(_validator.validate_run(_cards(["P_9", "P_10", "P_J", "P_Q", "P_K", "P_A"])).ok, "seguidilla de 6 terminando en As es válida")
	_expect(_validator.validate_run(_cards(["P_9", "P_10", "JOKER", "P_Q"])).ok, "seguidilla con joker intercalado es válida")
	_expect(_validator.validate_run(_cards(["P_9", "JOKER", "P_J", "P_Q", "P_K"])).ok, "seguidilla de 5 con joker intercalado es válida")
	_expect(_validator.validate_run(_cards(["P_4", "JOKER", "P_6", "JOKER", "P_8"])).ok, "seguidilla con dos jokers intercalados es válida")
	_expect(_validator.validate_run(_cards(["P_9", "P_10", "T_J", "P_Q"])).code == ValidationResult.MIXED_SUIT, "seguidilla con palo mixto es inválida")
	var too_long := _cards(["P_A", "P_2", "P_3", "P_4", "P_5", "P_6", "P_7", "P_8", "P_9", "P_10", "P_J", "P_Q", "P_K", "P_A", "P_2"])
	_expect(_validator.validate_run(too_long).code == ValidationResult.WRONG_SIZE, "seguidilla de más de 14 cartas es inválida")


func _test_jokers() -> void:
	_expect(_validator.validate_run(_cards(["JOKER", "P_10", "P_J", "P_Q"])).code == ValidationResult.JOKER_NOT_INTERIOR, "joker en extremo es inválido")
	_expect(_validator.validate_run(_cards(["P_9", "JOKER", "JOKER", "P_Q"])).code == ValidationResult.TOO_MANY_JOKERS or _validator.validate_run(_cards(["P_9", "JOKER", "JOKER", "P_Q"])).code == ValidationResult.JOKER_NOT_INTERIOR, "dos jokers seguidos son inválidos")
	_expect(not _validator.validate_run(_cards(["P_J", "P_Q", "P_K", "P_A", "JOKER"])).ok, "joker después del As es inválido")
	_expect(not _validator.validate_run(_cards(["JOKER", "P_A", "P_2", "P_3"])).ok, "joker antes del As es inválido")


func _test_aces() -> void:
	_expect(_validator.validate_run(_cards(["C_A", "C_2", "C_3", "C_4"])).ok, "As bajo es válido")
	_expect(_validator.validate_run(_cards(["C_J", "C_Q", "C_K", "C_A"])).ok, "As alto es válido")
	_expect(not _validator.validate_run(_cards(["C_Q", "C_K", "C_A", "C_2"])).ok, "Q-K-A-2 no da la vuelta")

# Ids de una seguidilla completa A,2,...,K,A de un palo (14 cartas)
func _full_run_ids(suit: String) -> Array:
	var ids: Array = []
	for rank in ["A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K", "A"]:
		ids.append("%s_%s" % [suit, rank])
	return ids


func _test_run_of_14() -> void:
	var full := _validator.validate_run(_cards(_full_run_ids("P")))
	_expect(full.ok, "seguidilla de 14 cartas (A-2-...-K-A) es válida")
	_expect(full.ace_mode == &"BOTH", "la seguidilla de 14 usa el As bajo y el alto (ace_mode BOTH)")
	_expect(_validator.validate(_cards(_full_run_ids("C"))).kind == Meld.KIND_RUN, "validate reconoce la seguidilla de 14 sin pedir el tipo")

	var thirteen_low := _full_run_ids("P")
	thirteen_low.pop_back()
	_expect(_validator.validate_run(_cards(thirteen_low)).ace_mode == Meld.ACE_LOW, "A-2-...-K (13) usa solo el As bajo")
	var thirteen_high := _full_run_ids("P")
	thirteen_high.pop_front()
	_expect(_validator.validate_run(_cards(thirteen_high)).ace_mode == Meld.ACE_HIGH, "2-...-K-A (13) usa solo el As alto")

	var with_jokers := _full_run_ids("P")
	with_jokers[4] = "JOKER"
	with_jokers[9] = "JOKER"
	_expect(_validator.validate_run(_cards(with_jokers)).ok, "seguidilla de 14 con jokers intercalados es válida")
	var joker_edge := _full_run_ids("P")
	joker_edge[13] = "JOKER"
	_expect(not _validator.validate_run(_cards(joker_edge)).ok, "seguidilla de 14 con joker en el extremo es inválida")
	var other_suit := _full_run_ids("P")
	other_suit[6] = "C_7"
	_expect(not _validator.validate_run(_cards(other_suit)).ok, "seguidilla de 14 con una carta de otro palo es inválida")

	# Bajada: las 14 cartas llegan sin ordenar y el motor las acomoda solo
	var shuffled := _cards(_full_run_ids("T"))
	shuffled.reverse()
	var found := false
	for grouping in _validator.groupings(shuffled):
		if grouping.size() == 1 and grouping[0]["kind"] == Meld.KIND_RUN and grouping[0]["ace_mode"] == &"BOTH" and grouping[0]["cards"].size() == 14:
			found = true
			break
	_expect(found, "las 14 cartas sueltas se reparten en una sola seguidilla A-2-...-K-A")

	# Pegar: llegar a 14 cartas con el As que falta, y no poder pasarse
	var low_run := Meld.new(&"r1", 1, Meld.KIND_RUN, _cards(thirteen_low), Meld.ACE_LOW)
	var add_high := _validator.extension_variants(low_run, _cards(["P_A"]))
	_expect(not add_high.is_empty() and add_high[0]["ace_mode"] == &"BOTH", "A-2-...-K + As alto llega a 14 cartas")
	var high_run := Meld.new(&"r2", 1, Meld.KIND_RUN, _cards(thirteen_high), Meld.ACE_HIGH)
	var add_low := _validator.extension_variants(high_run, _cards(["P_A"]))
	_expect(not add_low.is_empty() and add_low[0]["append_to_end"] == false, "2-...-K-A + As bajo al inicio llega a 14 cartas")
	var full_run := Meld.new(&"r3", 1, Meld.KIND_RUN, _cards(_full_run_ids("P")), &"BOTH")
	_expect(not _validator.can_extend(full_run, _cards(["P_2"])).ok, "a una seguidilla de 14 cartas no se le puede pegar nada")
	_expect(not _validator.can_extend(low_run, _cards(["P_A", "P_A"])).ok, "no se pegan dos Ases a A-2-...-K")


# Jokers en los tríos de la mesa (se pueden pegar, pero NO se reemplazan) y reemplazo en seguidillas
func _test_trio_jokers_on_table() -> void:
	var plain := Meld.new(&"t1", 1, Meld.KIND_TRIO, _cards(["C_7", "D_7", "P_7"]), Meld.ACE_NONE)
	_expect(_validator.can_extend(plain, _cards(["JOKER"])).ok, "se puede pegar un joker a un trío de 7")
	var with_joker := Meld.new(&"t2", 1, Meld.KIND_TRIO, _cards(["C_7", "JOKER", "P_7"]), Meld.ACE_NONE)
	_expect(_validator.can_extend(with_joker, _cards(["T_7"])).ok, "se puede pegar un 7 a un trío que ya tiene joker")
	_expect(not _validator.can_extend(with_joker, _cards(["JOKER"])).ok, "no se pega un segundo joker a un trío (máximo uno)")
	var joker_last := Meld.new(&"t3", 1, Meld.KIND_TRIO, _cards(["C_7", "D_7", "JOKER"]), Meld.ACE_NONE)
	_expect(_validator.can_extend(joker_last, _cards(["P_7"])).ok, "se puede pegar un 7 a un trío cuyo joker quedó al final")
	_expect(_validator.joker_replacement(joker_last, _cards(["P_7"])[0]).is_empty(), "el joker de un trío NO se puede reemplazar")

	var run_with_joker := Meld.new(&"s1", 1, Meld.KIND_RUN, _cards(["P_4", "P_5", "JOKER", "P_7"]), Meld.ACE_NONE)
	_expect(not _validator.joker_replacement(run_with_joker, _cards(["P_6"])[0]).is_empty(), "el 6 del mismo palo reemplaza al joker de 4-5-JK-7")
	_expect(_validator.joker_replacement(run_with_joker, _cards(["D_6"])[0]).is_empty(), "un 6 de otro palo no reemplaza al joker")
	_expect(_validator.joker_replacement(run_with_joker, _cards(["P_8"])[0]).is_empty(), "el 8 no reemplaza al joker de 4-5-JK-7")

	# Bajar: el orden en que se eligen las cartas no importa
	var found := false
	for grouping in _validator.groupings(_cards(["C_7", "D_7", "JOKER"])):
		if grouping.size() == 1 and grouping[0]["kind"] == Meld.KIND_TRIO:
			found = true
			break
	_expect(found, "un trío con joker se reconoce al bajarlo, en cualquier orden")
	var r1_joker: Array = [_cards(["C_7", "D_7", "JOKER"]), _cards(["P_9", "P_10", "P_J", "P_Q"])]
	_expect(_requirements.check_initial_meld(1, r1_joker).ok, "R1: trío con joker al final + seguidilla es válida")


# Recuperar un joker de una seguidilla y la regla de descartes de joker
func _test_joker_swap_and_discard() -> void:
	var service := _service_in_draw_phase(3)
	if service == null:
		_expect(false, "joker: se crea la partida de prueba")
		return
	var state := service.state
	var round_state := state.current_round
	var first: int = round_state.current_player_id()
	var player := state.player_by_id(first)
	var order: Array[int] = round_state.turn_order
	var other: int = order[(order.find(first) + 1) % order.size()]

	# Escena armada a mano: el jugador ya se bajó, está en ACTION y en la mesa hay una seguidilla y un trío con joker
	player.is_down = true
	round_state.phase = RoundState.PHASE_ACTION
	var run_meld := Meld.new(&"t-run", other, Meld.KIND_RUN, _cards(["P_4", "P_5", "JOKER", "P_7"]), Meld.ACE_NONE)
	var trio_meld := Meld.new(&"t-trio", other, Meld.KIND_TRIO, _cards(["C_9", "JOKER", "D_9"]), Meld.ACE_NONE)
	round_state.table.append(run_meld)
	round_state.table.append(trio_meld)
	var six := _cards(["P_6"])[0]
	var nine := _cards(["P_9"])[0]
	var own_joker := _cards(["JOKER"])[0]
	var filler := _cards(["T_3"])[0]
	for extra_card in [six, nine, own_joker, filler]:
		player.add_card(extra_card)

	_expect(_is_rejected(service.discard(first, own_joker.instance_id)), "un joker de la mano (no recuperado) no se puede descartar")
	_expect(_is_rejected(service.replace_joker(first, &"t-trio", nine.instance_id)), "el joker de un trío no se reemplaza")
	_expect(_is_rejected(service.replace_joker(first, &"t-run", nine.instance_id)), "una carta que no encaja no reemplaza al joker")
	_expect(service.would_replace_joker(first, &"t-run", six.instance_id), "would_replace_joker detecta el 6 de la seguidilla")
	_expect(not service.would_replace_joker(first, &"t-trio", nine.instance_id), "would_replace_joker no aplica a tríos")

	var swap_events := service.replace_joker(first, &"t-run", six.instance_id)
	_expect(_has_event(swap_events, Events.JOKER_REPLACED), "el 6 reemplaza al joker (JOKER_REPLACED)")
	_expect(run_meld.joker_slots().is_empty() and run_meld.cards.size() == 4, "la seguidilla queda completa, sin joker")
	var stolen_id := StringName(str(_event_data(swap_events, Events.JOKER_REPLACED).get("stolen_joker", {}).get("instance_id", "")))
	_expect(player.has_card(stolen_id), "el joker recuperado pasa a la mano de quien hizo la jugada")
	_expect(round_state.stolen_joker_ids.has(stolen_id), "el joker recuperado queda anotado para este turno")

	# Primer descarte: el joker recuperado. No cierra el turno.
	var hand_before := player.hand.size()
	var joker_events := service.discard(first, stolen_id)
	_expect(not _is_rejected(joker_events), "el joker recuperado se puede descartar")
	_expect(service.current_player_id() == first and service.phase() == RoundState.PHASE_ACTION, "descartar el joker no cierra el turno")
	_expect(player.hand.size() == hand_before - 1, "el joker salió de la mano")
	_expect(round_state.deck.peek_discard().instance_id == stolen_id, "el joker queda arriba del descarte")
	_expect(_is_rejected(service.discard(first, own_joker.instance_id)), "solo hay un descarte de joker por turno")

	# Segundo descarte: una carta normal encima del joker. Ahora sí se cierra el turno.
	var close_events := service.discard(first, filler.instance_id)
	_expect(not _is_rejected(close_events), "el descarte normal encima del joker es válido")
	_expect(service.current_player_id() == other and service.phase() == RoundState.PHASE_DRAW, "el turno pasa al siguiente jugador")
	_expect(round_state.deck.peek_discard().instance_id == filler.instance_id, "la carta normal queda encima del joker")
	_expect(round_state.stolen_joker_ids.is_empty(), "al cambiar de turno se limpia la lista de jokers recuperados")

	# Salvaguarda: si en la mano solo quedan jokers, se pueden descartar
	var lone := _cards(["JOKER"])[0]
	var other_player := state.player_by_id(other)
	other_player.hand.clear()
	other_player.add_card(lone)
	_expect(service.engine.can_discard_card(state, other, lone.instance_id).ok, "si solo queda un joker en la mano se puede descartar")


func _test_round_requirements() -> void:
	# Ronda 1: un trío y una seguidilla, mínimo 7 cartas (sin tope).
	var r1_ok: Array = [_cards(["C_7", "D_7", "P_7"]), _cards(["P_9", "P_10", "P_J", "P_Q"])]
	_expect(_requirements.check_initial_meld(1, r1_ok).ok, "R1: trío de 3 + seguidilla de 4 (7 cartas) es válida")
	var r1_long: Array = [_cards(["C_7", "D_7", "P_7", "T_7"]), _cards(["P_9", "P_10", "P_J", "P_Q", "P_K"])]
	_expect(_requirements.check_initial_meld(1, r1_long).ok, "R1: trío de 4 + seguidilla de 5 (9 cartas) es válida")
	var r1_two_trios: Array = [_cards(["C_7", "D_7", "P_7"]), _cards(["C_9", "D_9", "P_9"])]
	_expect(_requirements.check_initial_meld(1, r1_two_trios).code == ValidationResult.REQUIREMENT_NOT_MET, "R1: dos tríos no cumplen el patrón")

	# Ronda 2: dos seguidillas, entre 8 y 14 cartas.
	var r2_ok: Array = [_cards(["P_9", "P_10", "P_J", "P_Q", "P_K"]), _cards(["C_2", "C_3", "C_4", "C_5"])]
	_expect(_requirements.check_initial_meld(2, r2_ok).ok, "R2: seguidillas de 5 y 4 (9 cartas) son válidas")
	var r2_max: Array = [
		_cards(["P_A", "P_2", "P_3", "P_4", "P_5", "P_6", "P_7"]),
		_cards(["C_2", "C_3", "C_4", "C_5", "C_6", "C_7", "C_8"]),
	]
	_expect(_requirements.check_initial_meld(2, r2_max).ok, "R2: 14 cartas es válido")
	var r2_over: Array = [
		_cards(["P_A", "P_2", "P_3", "P_4", "P_5", "P_6", "P_7", "P_8"]),
		_cards(["C_2", "C_3", "C_4", "C_5", "C_6", "C_7", "C_8"]),
	]
	# La ronda 2 no tiene tope superior para permitir una seguidilla completa de 14 cartas.
	_expect(_requirements.check_initial_meld(2, r2_over).ok, "R2: sin tope superior, 15 cartas también es válido")

	# Ronda 3: tres tríos (mínimo 9 cartas). El reglamento NO exige valores distintos.
	var r3_distinct: Array = [_cards(["C_7", "D_7", "P_7"]), _cards(["C_8", "D_8", "P_8"]), _cards(["C_9", "D_9", "P_9"])]
	_expect(_requirements.check_initial_meld(3, r3_distinct).ok, "R3: tres tríos distintos son válidos")
	var r3_repeated: Array = [_cards(["C_7", "D_7", "P_7"]), _cards(["C_7", "D_7", "T_7"]), _cards(["C_9", "D_9", "P_9"])]
	_expect(_requirements.check_initial_meld(3, r3_repeated).ok, "R3: se permiten tríos del mismo valor")
	var r3_long: Array = [_cards(["C_7", "D_7", "P_7", "T_7"]), _cards(["C_8", "D_8", "P_8"]), _cards(["C_9", "D_9", "P_9"])]
	_expect(_requirements.check_initial_meld(3, r3_long).ok, "R3: un trío de 4 cartas es válido (10 cartas)")

	# Ronda 4 (Rommy 500): dos tríos y una seguidilla, mínimo 10 cartas.
	var r4_ok: Array = [_cards(["C_7", "D_7", "P_7"]), _cards(["C_9", "D_9", "P_9"]), _cards(["T_3", "T_4", "T_5", "T_6"])]
	_expect(_requirements.check_initial_meld(4, r4_ok).ok, "R4: dos tríos + seguidilla (10 cartas) es válida")
	var r4_short: Array = [_cards(["C_7", "D_7", "P_7"]), _cards(["C_9", "D_9", "P_9"]), _cards(["T_3", "T_4", "T_5"])]
	_expect(not _requirements.check_initial_meld(4, r4_short).ok, "R4: con 9 cartas no se puede cerrar")

func _test_extend_melds() -> void:
	var trio := Meld.new(&"m1", 1, Meld.KIND_TRIO, _cards(["C_7", "D_7", "P_7"]), Meld.ACE_NONE)
	_expect(_validator.can_extend(trio, _cards(["T_7"])).ok, "se puede pegar un 7 a un trío de 7")
	_expect(not _validator.can_extend(trio, _cards(["T_8"])).ok, "no se puede pegar un 8 a un trío de 7")
	_expect(not _validator.extension_variants(trio, _cards(["T_7"])).is_empty(), "hay una forma de pegar el 7 al trío")

	var run := Meld.new(&"m2", 1, Meld.KIND_RUN, _cards(["P_9", "P_10", "P_J", "P_Q"]), Meld.ACE_NONE)
	_expect(_validator.can_extend(run, _cards(["P_K"])).ok, "se puede alargar una seguidilla por el final")
	_expect(_validator.can_extend(run, _cards(["P_8"]), false).ok, "se puede alargar una seguidilla por el inicio")
	_expect(not _validator.can_extend(run, _cards(["T_K"])).ok, "no se pega una carta de otro palo a la seguidilla")

	var high := Meld.new(&"m3", 1, Meld.KIND_RUN, _cards(["P_10", "P_J", "P_Q", "P_K"]), Meld.ACE_NONE)
	_expect(_validator.can_extend(high, _cards(["P_A"])).ok, "se puede cerrar una seguidilla con el As alto")
	var with_ace := Meld.new(&"m4", 1, Meld.KIND_RUN, _cards(["P_10", "P_J", "P_Q", "P_K", "P_A"]), Meld.ACE_HIGH)
	_expect(not _validator.can_extend(with_ace, _cards(["P_2"])).ok, "no se pega el 2 después del As (K-A-2 no enlaza)")


func _test_rommy_500_closes_whole_hand() -> void:
	var service := LocalMatchService.new(_config)
	var state := service.new_match(2, ["Uno", "Dos"], 777)
	_expect(state != null, "se crea una partida de 2 jugadores para probar Rommy 500")
	if state == null:
		return
	var engine := service.engine
	_expect(state.current_round.number == 1, "una partida de 2 jugadores empieza en la ronda 1")
	_expect(
		engine.requirements.describe(state.current_round.number, engine.is_final_duel(state)) == "trío + seguidilla",
		"R1 en partida de 2 jugadores exige trío + seguidilla"
	)
	state.current_round.number = 4
	_expect(not engine.is_final_duel(state), "una partida creada con 2 jugadores no empieza como duelo final")
	_expect(engine.is_all_at_once(state), "en la ronda 4 se juega como Rommy 500")

	var player := state.player_by_id(service.current_player_id())
	player.hand.clear()
	var hand := _cards(["C_7", "D_7", "P_7", "C_9", "D_9", "P_9", "T_3", "T_4", "T_5", "T_6", "T_7"])
	for card in hand:
		player.add_card(card)

	var trio_a: Array = [hand[0], hand[1], hand[2]]
	var trio_b: Array = [hand[3], hand[4], hand[5]]
	var run_short: Array = [hand[6], hand[7], hand[8], hand[9]]
	var run_full: Array = [hand[6], hand[7], hand[8], hand[9], hand[10]]

	var partial := engine.can_meld(state, player.id, [trio_a, trio_b, run_short])
	_expect(not partial.ok and partial.code == ValidationResult.MUST_CLOSE_HAND, "Rommy 500: no se puede bajar solo una parte de la mano")
	var full := engine.can_meld(state, player.id, [trio_a, trio_b, run_full])
	_expect(full.ok, "Rommy 500: bajar toda la mano (11 cartas) cumple el patrón")
	_expect(engine.can_discard_card(state, player.id, hand[10].instance_id).ok, "Rommy 500: en un turno normal se puede descartar")

	state.current_round.phase = RoundState.PHASE_ACTION
	var ids: Array[StringName] = []
	for card in hand:
		ids.append(card.instance_id)
	var events := service.play_melds(player.id, ids)
	var round_closed := false
	for event in events:
		if StringName(str(event.get("type", ""))) == Events.ROUND_ENDED:
			round_closed = true
	_expect(player.hand.is_empty() and round_closed, "Rommy 500: bajar toda la mano cierra la ronda sin descarte final")


func _test_roles() -> void:
	var names: Array = ["A", "B", "C", "D"]
	var service := LocalMatchService.new(_config)
	var state := service.new_match(4, names, 4242)
	_expect(state != null, "se crea una partida de 4 jugadores para probar los roles")
	if state == null:
		return
	var order: Array[int] = state.current_round.turn_order
	_expect(state.mano_id != -1 and state.porra_id != -1, "el sorteo define Mano y Porra")
	_expect(state.mano_id != state.porra_id, "Mano y Porra son jugadores distintos")
	_expect(state.role_draw.size() == 4, "cada jugador sacó una carta en el sorteo")
	_expect(order[0] == state.mano_id, "el Mano juega primero")
	_expect(order[order.size() - 1] == state.porra_id, "el Porra queda a la izquierda del Mano (juega justo antes)")

	var other := LocalMatchService.new(_config)
	var same := other.new_match(4, names, 4242)
	_expect(same != null and same.mano_id == state.mano_id, "la misma semilla da el mismo Mano")

	var previous_mano := state.mano_id
	var previous_index := _seat_index(state, previous_mano)
	state.current_round.phase = RoundState.PHASE_ROUND_END
	service.start_next_round()
	var expected_mano := state.players[(previous_index + 1) % state.players.size()].id
	_expect(state.mano_id == expected_mano, "al cambiar de ronda el Mano pasa al siguiente jugador (antihorario)")
	_expect(state.current_round.turn_order[0] == state.mano_id, "en la ronda siguiente el nuevo Mano juega primero")
	_expect(state.porra_id == previous_mano, "el Porra de la ronda siguiente es el Mano anterior")


func _test_initial_joker() -> void:
	for test_seed in range(1, 400):
		var service := LocalMatchService.new(_config)
		var state := service.new_match(3, ["A", "B", "C"], test_seed)
		if state == null or state.current_round.phase != RoundState.PHASE_ACTION:
			continue
		var first := state.player_by_id(state.current_round.current_player_id())
		var held := first.card_by_id(state.current_round.taken_discard_id)
		_expect(held != null and held.is_joker(), "si el descarte inicial es joker, se lo queda el primer jugador")
		_expect(first.id == state.mano_id and first.hand.size() == 11, "el primer jugador (Mano) tiene 11 cartas con el joker")
		_expect(state.current_round.deck.discard_count() == 0, "el descarte queda vacío al llevarse el joker")
		_expect(not service.engine.can_discard_card(state, first.id, held.instance_id).ok, "no puede descartar de inmediato ese joker")
		return
	print("AVISO: ninguna de las semillas probadas abre con joker; prueba del joker inicial omitida.")


func _test_purchase() -> void:
	_test_purchase_one_by_one()
	_test_purchase_all_pass()
	_test_no_purchase_when_taking_discard()
	_test_purchase_two_players()
	_test_purchase_disabled()


# Compra del descarte: solo existe cuando el jugador en turno roba del MAZO; se avisa a los
# demás uno por uno en orden de turno; el primero que acepta compra (descarte + 1 de castigo)
# y el jugador en turno sigue su turno.
func _test_purchase_one_by_one() -> void:
	var service := _service_in_draw_phase(3)
	_expect(service != null, "compra: se crea una partida de 3 jugadores lista para robar")
	if service == null:
		return
	var state := service.state
	var order: Array[int] = state.current_round.turn_order
	var first: int = state.current_round.current_player_id()
	var first_index := order.find(first)
	var second: int = order[(first_index + 1) % order.size()]
	var third: int = order[(first_index + 2) % order.size()]
	var offered_card_id: StringName = state.current_round.deck.peek_discard().instance_id

	_expect(_is_rejected(service.buy_discard(second)), "compra: antes de que el jugador en turno robe nadie puede comprar")
	_expect(_is_rejected(service.reject_discard(second)), "compra: tampoco se puede rechazar antes del robo")

	var draw_events := service.draw(first)
	_expect(service.phase() == RoundState.PHASE_PURCHASE, "compra: robar del mazo abre la ventana de compra")
	_expect(service.purchase_player_id() == second, "compra: el aviso va primero al jugador que sigue en orden de turno")
	_expect(int(_event_data(draw_events, Events.PURCHASE_OFFERED).get("player_id", -1)) == second, "compra: PURCHASE_OFFERED avisa a quien le toca")
	_expect(state.player_by_id(first).hand.size() == 11, "compra: el jugador en turno ya tiene la carta del mazo")

	var first_card_id: StringName = &""
	for held in state.player_by_id(first).hand: # una carta que no sea joker (los jokers no se descartan)
		if not held.is_joker():
			first_card_id = held.instance_id
			break
	_expect(_is_rejected(service.discard(first, first_card_id)), "compra: el jugador en turno no puede descartar mientras se decide la compra")
	_expect(_is_rejected(service.take_discard(first)), "compra: el jugador en turno ya no puede tomar el descarte")
	_expect(_is_rejected(service.buy_discard(third)), "compra: el tercero no puede comprar antes de que le toque")
	_expect(_is_rejected(service.reject_discard(third)), "compra: el tercero no puede rechazar antes de que le toque")

	var pass_events := service.reject_discard(second)
	_expect(_has_event(pass_events, Events.DISCARD_PASSED), "compra: el segundo rechaza (DISCARD_PASSED)")
	_expect(int(_event_data(pass_events, Events.PURCHASE_OFFERED).get("player_id", -1)) == third, "compra: tras rechazar, se le avisa al siguiente en orden")
	_expect(service.phase() == RoundState.PHASE_PURCHASE and service.purchase_player_id() == third, "compra: la ventana sigue abierta para el tercero")
	_expect(_is_rejected(service.buy_discard(second)), "compra: quien ya rechazó no puede comprar después")

	var hand_before := state.player_by_id(third).hand.size()
	var draw_before := state.current_round.deck.draw_count()
	var discard_before := state.current_round.deck.discard_count()
	var buy_events := service.buy_discard(third)
	_expect(_has_event(buy_events, Events.CARD_PURCHASED), "compra: el tercero compra (CARD_PURCHASED)")
	_expect(state.player_by_id(third).hand.size() == hand_before + 2, "compra: el comprador recibe el descarte + 1 de castigo")
	_expect(state.player_by_id(third).has_card(offered_card_id), "compra: la carta comprada es la que estaba visible en el descarte")
	_expect(state.current_round.deck.discard_count() == discard_before - 1, "compra: se retira la carta visible del descarte")
	_expect(state.current_round.deck.draw_count() == draw_before - 1, "compra: la carta de castigo sale del mazo")
	var closed := _event_data(buy_events, Events.PURCHASE_CLOSED)
	_expect(bool(closed.get("bought", false)) and int(closed.get("buyer_id", -1)) == third, "compra: PURCHASE_CLOSED indica quién compró")
	_expect(service.phase() == RoundState.PHASE_ACTION and service.current_player_id() == first, "compra: el jugador en turno continúa su turno")
	_expect(service.purchase_player_id() == -1, "compra: ya no hay nadie por decidir")
	_expect(_is_rejected(service.buy_discard(second)), "compra: solo se compra una vez por turno")

	var finish_events := service.discard(first, first_card_id)
	_expect(not _is_rejected(finish_events), "compra: el jugador en turno puede descartar y terminar su turno")
	_expect(service.current_player_id() == second and service.phase() == RoundState.PHASE_DRAW, "compra: el turno pasa al siguiente jugador")


# Si todos rechazan, nadie compra y el jugador en turno sigue su turno.
func _test_purchase_all_pass() -> void:
	var service := _service_in_draw_phase(3)
	if service == null:
		_expect(false, "compra (todos rechazan): se crea la partida")
		return
	var state := service.state
	var order: Array[int] = state.current_round.turn_order
	var first: int = state.current_round.current_player_id()
	var first_index := order.find(first)
	var second: int = order[(first_index + 1) % order.size()]
	var third: int = order[(first_index + 2) % order.size()]
	var discard_before := state.current_round.deck.discard_count()
	var second_hand := state.player_by_id(second).hand.size()
	var third_hand := state.player_by_id(third).hand.size()

	service.draw(first)
	service.reject_discard(second)
	var last_events := service.reject_discard(third)
	var closed := _event_data(last_events, Events.PURCHASE_CLOSED)
	_expect(_has_event(last_events, Events.PURCHASE_CLOSED) and not bool(closed.get("bought", true)), "compra (todos rechazan): se cierra la ventana sin compra")
	_expect(service.phase() == RoundState.PHASE_ACTION and service.current_player_id() == first, "compra (todos rechazan): el jugador en turno sigue su turno")
	_expect(state.current_round.deck.discard_count() == discard_before, "compra (todos rechazan): el descarte no cambia")
	_expect(state.player_by_id(second).hand.size() == second_hand and state.player_by_id(third).hand.size() == third_hand, "compra (todos rechazan): las manos no cambian")
	_expect(_is_rejected(service.buy_discard(second)), "compra (todos rechazan): la ventana ya cerró")


# Si el jugador en turno toma el descarte (no el mazo), nadie puede comprar.
func _test_no_purchase_when_taking_discard() -> void:
	var service := _service_in_draw_phase(3)
	if service == null:
		_expect(false, "compra (tomar descarte): se crea la partida")
		return
	var state := service.state
	var order: Array[int] = state.current_round.turn_order
	var first: int = state.current_round.current_player_id()
	var second: int = order[(order.find(first) + 1) % order.size()]
	var events := service.take_discard(first)
	_expect(not _has_event(events, Events.PURCHASE_OFFERED), "compra (tomar descarte): no se ofrece compra")
	_expect(service.phase() == RoundState.PHASE_ACTION and service.purchase_player_id() == -1, "compra (tomar descarte): pasa directo a ACTION")
	_expect(_is_rejected(service.buy_discard(second)), "compra (tomar descarte): nadie puede comprar")


func _test_purchase_two_players() -> void:
	var service := _service_in_draw_phase(2)
	if service == null:
		_expect(false, "compra (2 jugadores): se crea la partida")
		return
	var state := service.state
	var order: Array[int] = state.current_round.turn_order
	var first: int = state.current_round.current_player_id()
	var second: int = order[(order.find(first) + 1) % order.size()]
	var before_hand := state.player_by_id(second).hand.size()
	service.draw(first)
	_expect(service.purchase_player_id() == second, "compra (2 jugadores): se le avisa al otro jugador")
	var events := service.buy_discard(second)
	_expect(_has_event(events, Events.CARD_PURCHASED), "compra (2 jugadores): la compra se ejecuta")
	_expect(state.player_by_id(second).hand.size() == before_hand + 2, "compra (2 jugadores): entrega descarte + castigo")
	_expect(service.phase() == RoundState.PHASE_ACTION and service.current_player_id() == first, "compra (2 jugadores): el que robó sigue su turno")


func _test_purchase_disabled() -> void:
	var config := RulesConfig.new()
	config.allow_discard_purchase = false
	var service := _service_in_draw_phase(3, config)
	if service == null:
		_expect(false, "compra desactivada: se crea la partida")
		return
	var events := service.draw(service.current_player_id())
	_expect(not _has_event(events, Events.PURCHASE_OFFERED) and service.phase() == RoundState.PHASE_ACTION, "compra desactivada: robar del mazo pasa directo a ACTION")


# Partida lista para que el primer jugador robe (el descarte inicial no es joker).
func _service_in_draw_phase(player_count: int, config: RulesConfig = null) -> LocalMatchService:
	var names: Array = []
	for i in range(player_count):
		names.append("J%d" % (i + 1))
	for test_seed in range(12345, 12445):
		var service := LocalMatchService.new(config if config != null else _config)
		var state := service.new_match(player_count, names, test_seed)
		if state != null and state.current_round.phase == RoundState.PHASE_DRAW and state.current_round.deck.peek_discard() != null:
			return service
	return null


func _has_event(events: Array, event_type: StringName) -> bool:
	for event in events:
		if StringName(str(event.get("type", ""))) == event_type:
			return true
	return false


func _is_rejected(events: Array) -> bool:
	return _has_event(events, Events.COMMAND_REJECTED)


func _event_data(events: Array, event_type: StringName) -> Dictionary:
	for event in events:
		if StringName(str(event.get("type", ""))) == event_type:
			var data: Variant = event.get("data", {})
			return data if data is Dictionary else {}
	return {}


func _seat_index(state: MatchState, player_id: int) -> int:
	for i in range(state.players.size()):
		if state.players[i].id == player_id:
			return i
	return -1


func _cards(ids: Array) -> Array[CardInstance]:
	var result: Array[CardInstance] = []
	for raw_id in ids:
		_serial += 1
		var definition_id := StringName(str(raw_id))
		result.append(CardInstance.new(
			StringName("test_%d_%s" % [_serial, String(definition_id)]),
			_catalog.get_definition(definition_id)
		))
	return result


func _expect(condition: bool, label: String) -> void:
	if not condition:
		_failures += 1
		push_error("FALLO: " + label)
	else:
		print("OK: " + label)
