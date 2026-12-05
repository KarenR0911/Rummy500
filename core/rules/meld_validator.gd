class_name MeldValidator
extends RefCounted
## core/melds/meld_validator.gd
## RESUMEN: Decide si un grupo de cartas forma un trío o una seguidilla válida
## (jokers intercalados, As bajo o alto) y si se pueden pegar cartas a una jugada ya
## bajada. Es la única clase que decide si una combinación es legal. No muta estado.
## Las cartas se validan EN EL ORDEN en que llegan (así se ven en la mesa).
## Todos los límites salen de RulesConfig.

var config: RulesConfig = null


func _init(p_config: RulesConfig = null) -> void:
	config = p_config if p_config != null else RulesConfig.new()


## Valida el grupo. Con expected_kind (&"TRIO" o &"RUN") exige ese tipo; sin él
## (&"" o &"NONE") reconoce el que corresponda. En el resultado vienen el tipo,
## la posición de los jokers y el modo del As.
func validate(cards: Array[CardInstance], expected_kind: StringName = &"") -> ValidationResult:
	if cards.is_empty():
		return ValidationResult.fail(ValidationResult.EMPTY, "No hay cartas para validar.")
	var base := _check_cards(cards)
	if not base.ok:
		return base

	if expected_kind == RulesConfig.KIND_TRIO:
		return validate_trio(cards)
	if expected_kind == RulesConfig.KIND_RUN:
		return validate_run(cards)
	if expected_kind != &"" and expected_kind != &"NONE":
		return ValidationResult.fail(ValidationResult.UNKNOWN_KIND, "Tipo de jugada desconocido.")

	var trio_result := validate_trio(cards)
	if trio_result.ok:
		return trio_result
	var run_result := validate_run(cards)
	if run_result.ok:
		return run_result
	return ValidationResult.fail(ValidationResult.NOT_A_MELD, "El grupo de cartas no forma ni un trío ni una seguidilla válida.")


## Trío: mínimo trio_min_cards cartas del mismo valor (el palo no importa; sin tope si
## trio_max_cards es 0), con hasta max_jokers_trio joker y al menos min_naturals
## naturales.
func validate_trio(cards: Array[CardInstance]) -> ValidationResult:
	var base := _check_cards(cards)
	if not base.ok:
		return base
	if cards.size() < config.trio_min_cards or (config.trio_max_cards > 0 and cards.size() > config.trio_max_cards):
		return ValidationResult.fail(
			ValidationResult.WRONG_SIZE,
			_size_message("Un trío", config.trio_min_cards, config.trio_max_cards)
		)

	var jokers := _joker_slots(cards)
	if jokers.size() > config.max_jokers_trio:
		return ValidationResult.fail(ValidationResult.TOO_MANY_JOKERS, "Solo se permite como máximo %d mono (Joker) por trío." % config.max_jokers_trio)
	if cards.size() - jokers.size() < config.min_naturals:
		return ValidationResult.fail(ValidationResult.NOT_ENOUGH_NATURALS, "Debe haber al menos %d cartas naturales del mismo valor." % config.min_naturals)

	var rank: StringName = &""
	for card in cards:
		if card.is_joker():
			continue
		if rank == &"":
			rank = card.definition.rank
		elif card.definition.rank != rank:
			return ValidationResult.fail(ValidationResult.MIXED_RANK, "Todas las cartas naturales del trío deben tener el mismo valor.")

	
	return ValidationResult.success(RulesConfig.KIND_TRIO, jokers, &"NONE")


## Seguidilla: mínimo run_min_cards (y máximo run_max_cards) cartas consecutivas del
## mismo palo siguiendo config.sequence_ranks. El As solo puede ir al inicio
## (bajo) o al final (alto), nunca en medio, dando la vuelta (Q-K-A-2). Los jokers ocupan el lugar de una carta faltante y, si
## joker_must_be_interior, van entre naturales y sin quedar pegados entre sí.
## El resultado trae ace_mode: LOW, HIGH o NONE.
func validate_run(cards: Array[CardInstance]) -> ValidationResult:
	var base := _check_cards(cards)
	if not base.ok:
		return base
	if cards.size() < config.run_min_cards or (config.run_max_cards > 0 and cards.size() > config.run_max_cards):
		return ValidationResult.fail(
			ValidationResult.WRONG_SIZE,
			_size_message("Una seguidilla", config.run_min_cards, config.run_max_cards)
		)

	var jokers := _joker_slots(cards)
	if cards.size() - jokers.size() < config.min_naturals:
		return ValidationResult.fail(ValidationResult.NOT_ENOUGH_NATURALS, "Se requieren al menos %d cartas naturales en la seguidilla." % config.min_naturals)
	if config.max_jokers_run >= 0 and jokers.size() > config.max_jokers_run:
		return ValidationResult.fail(ValidationResult.TOO_MANY_JOKERS, "Solo se permiten %d monos como máximo en la seguidilla." % config.max_jokers_run)
	if config.joker_must_be_interior and _has_edge_or_adjacent_joker(cards, jokers):
		return ValidationResult.fail(ValidationResult.JOKER_NOT_INTERIOR, "Los monos deben ir intercalados con cartas naturales, nunca en los extremos.")

	var suit: StringName = &""
	for card in cards:
		if card.is_joker():
			continue
		if suit == &"":
			suit = card.definition.suit
		elif card.definition.suit != suit:
			return ValidationResult.fail(ValidationResult.MIXED_SUIT, "Todas las cartas de la seguidilla deben ser del mismo palo.")

	# Se busca en qué posición del camino A,2,...,K,A empieza la seguidilla de modo que
	# cada carta natural caiga en su lugar. El As cae en 0 (bajo) o en el final (alto).
	var path := config.sequence_ranks
	var start := _find_run_start(cards, path)
	if start == -1:
		return ValidationResult.fail(ValidationResult.NOT_CONSECUTIVE, "La secuencia no es consecutiva, da la vuelta (ej. Q, K, A, 2) o excede los límites de la escalera.")

	var low_ace := not cards[0].is_joker() and cards[0].definition.rank == &"A" and start == 0
	var high_ace := not cards[cards.size() - 1].is_joker() and cards[cards.size() - 1].definition.rank == &"A" and start + cards.size() - 1 == path.size() - 1

	var ace_mode := &"NONE"
	if low_ace and high_ace:
		ace_mode = &"BOTH"
	elif low_ace:
		ace_mode = &"LOW"
	elif high_ace:
		ace_mode = &"HIGH"

	return ValidationResult.success(RulesConfig.KIND_RUN, jokers, ace_mode)
## Valor natural del trío (el de su primera carta no joker), o &"" si no hay.
func trio_rank(cards: Array[CardInstance]) -> StringName:
	for card in cards:
		if card != null and not card.is_joker():
			return card.definition.rank
	return &""


## ¿Se pueden pegar `extra_cards` a la jugada? Se arma el grupo completo (al final o
## al inicio) y se valida con el tipo de la jugada. Si es válido, quien llama aplica
## `meld.replace_cards(<grupo completo>, result.ace_mode)`.
func can_extend(meld: Meld, extra_cards: Array[CardInstance], append_to_end: bool = true) -> ValidationResult:
	if meld == null:
		return ValidationResult.fail(ValidationResult.MELD_NOT_FOUND, "La jugada no existe.")
	if extra_cards.is_empty():
		return ValidationResult.fail(ValidationResult.EMPTY, "No hay cartas para pegar.")
	var combined := combined_cards(meld, extra_cards, append_to_end)
	var result := validate(combined, meld.kind)
	if not result.ok:
		return ValidationResult.fail(ValidationResult.MELD_NOT_EXTENDABLE, result.message)
	return result


## Cartas de la jugada con las nuevas agregadas al final o al inicio.
func combined_cards(meld: Meld, extra_cards: Array[CardInstance], append_to_end: bool = true) -> Array[CardInstance]:
	var combined: Array[CardInstance] = []
	if append_to_end:
		combined.append_array(meld.cards)
		combined.append_array(extra_cards)
	else:
		combined.append_array(extra_cards)
		combined.append_array(meld.cards)
	return combined


## Formas de pegar `extra_cards` a la jugada: al final o al inicio, con las cartas en el
## orden recibido o invertido. Cada variante: {"cards", "ace_mode", "append_to_end"}.
## La lista queda vacía si ninguna forma es válida.
func extension_variants(meld: Meld, extra_cards: Array[CardInstance]) -> Array[Dictionary]:
	var variants: Array[Dictionary] = []
	var seen: Dictionary = {}
	var orders: Array = [extra_cards]
	if extra_cards.size() > 1:
		var reversed_cards: Array[CardInstance] = []
		reversed_cards.assign(extra_cards)
		reversed_cards.reverse()
		orders.append(reversed_cards)
	for append_to_end in [true, false]:
		for order in orders:
			var typed_order: Array[CardInstance] = []
			typed_order.assign(order)
			var result := can_extend(meld, typed_order, append_to_end)
			if not result.ok:
				continue
			var combined := combined_cards(meld, typed_order, append_to_end)
			var key := _ids_key(combined)
			if seen.has(key):
				continue
			seen[key] = true
			variants.append({
				"cards": combined,
				"ace_mode": result.ace_mode,
				"append_to_end": append_to_end,
			})
	return variants


## Cambiar un joker de la jugada por una carta natural de la mano: se prueba la carta en
## el puesto de cada joker y se valida el resultado. Devuelve {} si no encaja, o
## {"joker": CardInstance, "cards": Array[CardInstance], "ace_mode": StringName}.
func joker_replacement(meld: Meld, replacement: CardInstance) -> Dictionary:
	if meld == null or replacement == null or replacement.is_joker():
		return {}
	# Solo en seguidillas: en un trío el joker no representa una carta concreta, así que no se reemplaza
	if meld.kind != Meld.KIND_RUN:
		return {}
	for slot in meld.joker_slots():
		var arranged: Array[CardInstance] = []
		arranged.assign(meld.cards)
		var joker: CardInstance = arranged[slot]
		arranged[slot] = replacement
		var result := validate(arranged, meld.kind)
		if result.ok:
			return {"joker": joker, "cards": arranged, "ace_mode": result.ace_mode}
	return {}


## Todas las formas de repartir `cards` (selección sin agrupar) en jugadas válidas, cada una
## con sus cartas ya ordenadas. Cada resultado es una lista de {"kind", "cards", "ace_mode"}
## que usa TODAS las cartas. `max_results` limita la búsqueda.
func groupings(cards: Array[CardInstance], max_results: int = 60) -> Array:
	var results: Array = []
	_split(cards, [], results, max_results)
	return results


## Formas válidas de ordenar `block` como una sola jugada (trío o seguidilla).
## Puede haber varias si hay un As (bajo o alto). Cada una: {"kind", "cards", "ace_mode"}.
func arrangements_for(block: Array[CardInstance]) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	var seen: Dictionary = {}
	var candidates: Array = [_trio_candidate(block)]
	candidates.append_array(_run_candidates(block))
	for candidate in candidates:
		var ordered: Array[CardInstance] = []
		ordered.assign(candidate)
		if ordered.is_empty():
			continue
		var result := validate(ordered)
		if not result.ok:
			continue
		var key := _ids_key(ordered)
		if seen.has(key):
			continue
		seen[key] = true
		found.append({"kind": result.kind, "cards": ordered, "ace_mode": result.ace_mode})
	return found


# ----------------------------------------------------------------------------
# Metodos internos
# ----------------------------------------------------------------------------

# Comprueba que no haya cartas nulas, sin definición, inválidas o repetidas
func _check_cards(cards: Array[CardInstance]) -> ValidationResult:
	var seen: Dictionary = {}
	for card in cards:
		if card == null or card.definition == null or not card.definition.is_valid():
			return ValidationResult.fail(ValidationResult.INVALID_CARD, "Hay una carta sin rango o palo válido.")
		if seen.has(card.instance_id):
			return ValidationResult.fail(ValidationResult.DUPLICATE_CARD, "La misma carta aparece dos veces en la jugada.")
		seen[card.instance_id] = true
	return ValidationResult.success()


# Texto del error de tamaño: "Un trío debe tener al menos 3 cartas." / "entre 4 y 14 cartas."
func _size_message(label: String, min_cards: int, max_cards: int) -> String:
	if max_cards > 0 and min_cards == max_cards:
		return "%s debe tener exactamente %d cartas." % [label, min_cards]
	if max_cards > 0:
		return "%s debe tener entre %d y %d cartas." % [label, min_cards, max_cards]
	return "%s debe tener al menos %d cartas." % [label, min_cards]


# Descarta rápido los bloques que nunca podrían ser jugada: las naturales deben repetir
# valor (trío) o palo (seguidilla). Evita validar miles de combinaciones al bajar muchas cartas.
func _block_plausible(block: Array[CardInstance]) -> bool:
	var rank: StringName = &""
	var suit: StringName = &""
	var same_rank := true
	var same_suit := true
	for card in block:
		if card.is_joker():
			continue
		if rank == &"":
			rank = card.definition.rank
			suit = card.definition.suit
			continue
		if card.definition.rank != rank:
			same_rank = false
		if card.definition.suit != suit:
			same_suit = false
	return same_rank or same_suit


# Índices donde hay un joker
func _joker_slots(cards: Array[CardInstance]) -> Array[int]:
	var slots: Array[int] = []
	for i in range(cards.size()):
		if cards[i].is_joker():
			slots.append(i)
	return slots


# True si algún joker está en un extremo o junto a otro joker
func _has_edge_or_adjacent_joker(cards: Array[CardInstance], jokers: Array[int]) -> bool:
	for i in jokers:
		if i == 0 or i == cards.size() - 1:
			return true
		if cards[i - 1].is_joker() or cards[i + 1].is_joker():
			return true
	return false


# Posición del camino donde empieza la seguidilla, o -1 si no hay ninguna que encaje
func _find_run_start(cards: Array[CardInstance], path: Array[StringName]) -> int:
	for start in range(0, path.size() - cards.size() + 1):
		var fits := true
		for i in range(cards.size()):
			if cards[i].is_joker():
				continue
			if path[start + i] != cards[i].definition.rank:
				fits = false
				break
		if fits:
			return start
	return -1


# Reparte `remaining` en bloques de 3 o más cartas; cada bloque debe poder ordenarse como jugada válida
func _split(remaining: Array[CardInstance], chosen: Array, results: Array, max_results: int) -> void:
	if results.size() >= max_results:
		return
	if remaining.is_empty():
		results.append(chosen.duplicate())
		return
	var first: CardInstance = remaining[0]
	var rest: Array[CardInstance] = []
	rest.assign(remaining.slice(1))
	var rest_size := rest.size()
	for mask in range(1, 1 << rest_size):
		if _bit_count(mask) < 2:
			continue
		var block: Array[CardInstance] = [first]
		var others: Array[CardInstance] = []
		for i in range(rest_size):
			if (mask & (1 << i)) != 0:
				block.append(rest[i])
			else:
				others.append(rest[i])
		if not _block_plausible(block):
			continue
		for arrangement in arrangements_for(block):
			var next_chosen := chosen.duplicate()
			next_chosen.append(arrangement)
			_split(others, next_chosen, results, max_results)
			if results.size() >= max_results:
				return


func _bit_count(value: int) -> int:
	var count := 0
	var remaining_bits := value
	while remaining_bits > 0:
		count += remaining_bits & 1
		remaining_bits = remaining_bits >> 1
	return count


# Orden de trío: naturales con el joker (si hay) en la segunda posición
func _trio_candidate(block: Array[CardInstance]) -> Array[CardInstance]:
	var naturals: Array[CardInstance] = []
	var jokers: Array[CardInstance] = []
	for card in block:
		if card.is_joker():
			jokers.append(card)
		else:
			naturals.append(card)
	var ordered: Array[CardInstance] = []
	if naturals.is_empty():
		return ordered
	ordered.append(naturals[0])
	ordered.append_array(jokers)
	for i in range(1, naturals.size()):
		ordered.append(naturals[i])
	return ordered


# Órdenes posibles de seguidilla: cada natural va en su lugar del camino A,2..K,A (cada As
# puede ir bajo o alto) y los jokers rellenan los huecos. Luego `validate` decide.
func _run_candidates(block: Array[CardInstance]) -> Array:
	var candidates: Array = []
	var path := config.sequence_ranks
	var last_index := path.size() - 1
	var naturals: Array[CardInstance] = []
	var jokers: Array[CardInstance] = []
	var aces: Array[CardInstance] = []
	for card in block:
		if card.is_joker():
			jokers.append(card)
			continue
		naturals.append(card)
		if card.definition.rank == &"A":
			aces.append(card)
	if naturals.size() < config.min_naturals:
		return candidates

	for ace_mask in range(1 << aces.size()):
		var positions: Dictionary = {}
		var fits := true
		for card in naturals:
			var pos := 0
			if card.definition.rank == &"A":
				var ace_index := aces.find(card)
				pos = last_index if ((ace_mask >> ace_index) & 1) == 1 else 0
			else:
				pos = path.find(card.definition.rank)
			if pos == -1 or positions.has(pos):
				fits = false
				break
			positions[pos] = card
		if not fits:
			continue

		var keys := positions.keys()
		keys.sort()
		var start_pos: int = keys[0]
		var end_pos: int = keys[keys.size() - 1]
		var needed_jokers := (end_pos - start_pos + 1) - naturals.size()
		if needed_jokers > jokers.size():
			continue
		var spare := jokers.size() - needed_jokers
		if spare > 0:
			if config.joker_must_be_interior:
				continue
			var at_end := mini(spare, last_index - end_pos)
			end_pos += at_end
			if start_pos - (spare - at_end) < 0:
				continue
			start_pos -= spare - at_end

		var ordered: Array[CardInstance] = []
		var joker_index := 0
		for pos in range(start_pos, end_pos + 1):
			if positions.has(pos):
				ordered.append(positions[pos])
			else:
				ordered.append(jokers[joker_index])
				joker_index += 1
		candidates.append(ordered)
	return candidates


# Clave de texto con los instance_id en orden (para descartar variantes repetidas)
func _ids_key(cards: Array[CardInstance]) -> String:
	var parts: PackedStringArray = []
	for card in cards:
		parts.append(String(card.instance_id))
	return ",".join(parts)
