class_name Meld
extends RefCounted
## ============================================================================
## CLASE: Meld (Equivalente en HTML: core/melds/meld.gd)
## CAPA: Datos puros
## ORIGEN MIGRADO:
##   - `The Wheel: GrupoJugada` y `Jugada` (`logica_juego/jugadas.py`)
##   - `Domain of Fire: Player.py` y `validaciones_jugada.py` (trío y seguidilla)
##  Responsabilidad:
##   Representa una combinación (trío o seguidilla) ya bajada sobre la mesa.
##   No valida si es legal: eso lo decide `MeldValidator`.
## CONEXIONES:
##   - Contenida por `RoundState.table` (única fuente de las jugadas bajadas;
##     el dueño se identifica con `owner_id`, por eso `PlayerState` no las guarda).
##   - Posee `CardInstance[]` y se reconstruye con `CardCatalog`.
##   - Creada y modificada solo por `RulesEngine.apply()`.
##   - Proyectada por `to_view()` para que `TableController` la pinte.
## ============================================================================


# ----------------------------------------------------------------------------
# CONSTANTES DE TIPO (KIND) DE JUGADA Y MODO DEL AS
# Se usa StringName (&"...") igual que en `MatchState` y `RoundState`.
# Estos valores deben coincidir con los patrones de ronda de `rules_v1.json`
# y con lo que devuelve `MeldValidator`.
# ----------------------------------------------------------------------------

const KIND_TRIO := &"TRIO" # Trío: cartas del mismo valor.
const KIND_RUN := &"RUN" # Seguidilla: cartas consecutivas del mismo palo.

const ACE_NONE := &"NONE" # No aplica (tríos y seguidillas sin As).
const ACE_LOW := &"LOW" # El As cuenta como 1 (A-2-3-4).
const ACE_HIGH := &"HIGH" # El As cuenta como 14 (J-Q-K-A).
const ACE_BOTH := &"BOTH" # Seguidilla de 14 cartas: As bajo al inicio y As alto al final.


var id: StringName = &"" ## Identificador único de la jugada en la mesa (ej. "r1-m01").
var owner_id: int = 0 ## ID del jugador que la bajó.
var kind: StringName = KIND_TRIO ## Tipo de jugada (`KIND_TRIO` o `KIND_RUN`), igual que `ValidationResult.kind`.
var cards: Array[CardInstance] = [] ## Cartas de la jugada, en el orden en que se muestran en la mesa.
var ace_mode: StringName = ACE_NONE ## Cómo se interpretó el As (`ACE_LOW`, `ACE_HIGH` o `ACE_NONE`); lo calcula `MeldValidator` (ver `ValidationResult.ace_mode`).


func _init(
	p_id: StringName = &"",
	p_owner_id: int = 0,
	p_kind: StringName = KIND_TRIO,
	p_cards: Array[CardInstance] = [],
	p_ace_mode: StringName = ACE_NONE
) -> void:
	id = p_id
	owner_id = p_owner_id
	kind = p_kind
	cards = p_cards.duplicate()
	ace_mode = p_ace_mode


# ----------------------------------------------------------------------------
# Metodos de consulta y modificación
# ----------------------------------------------------------------------------

# Retorna los índices donde hay un joker (se calcula al pedirlo: nunca queda desactualizado)
func joker_slots() -> Array[int]:
	var positions: Array[int] = []
	for i in range(cards.size()):
		if cards[i].is_joker():
			positions.append(i)
	return positions


# Reemplaza de forma atómica las cartas y el modo del As con una versión ya validada y reordenada
func replace_cards(ordered_cards: Array, new_ace_mode: StringName) -> void:
	cards.assign(ordered_cards)
	ace_mode = new_ace_mode


# Valor de referencia del trío (el de su primera carta natural), o "" si no hay
func trio_value() -> String:
	for card in cards:
		if not card.is_joker():
			return String(card.definition.rank)
	return ""


# Palo de la seguidilla (el de su primera carta natural), o "" si no hay
func straight_suit() -> String:
	for card in cards:
		if not card.is_joker():
			return String(card.definition.suit)
	return ""


#----------------------------------------------------------------------------
#Metodos para proyectar y serializar la jugada (para UI/red)
#----------------------------------------------------------------------------

# Proyecta la jugada para la UI/red (todas las jugadas de la mesa son públicas)
func to_view() -> Dictionary:
	var cards_view: Array[Dictionary] = []
	for card in cards:
		cards_view.append(card.to_view())
	return {
		"id": id,
		"owner_id": owner_id,
		"kind": kind,
		"ace_mode": ace_mode,
		"base_value": trio_value() if kind == KIND_TRIO else "",
		"suit": straight_suit() if kind == KIND_RUN else "",
		"cards": cards_view,
	}


# Serializa la jugada a Dictionary (compatible con JSON)
func to_dict() -> Dictionary:
	var cards_serialized: Array[Dictionary] = []
	for card in cards:
		cards_serialized.append(card.to_dict())
	return {
		"id": String(id),
		"owner_id": owner_id,
		"kind": String(kind),
		"ace_mode": String(ace_mode),
		"cards": cards_serialized,
	}


# Reconstruye una jugada desde un Dictionary guardado (las cartas se recrean con `catalog`)
static func from_dict(data: Dictionary, catalog: CardCatalog) -> Meld:
	var cards_restored: Array[CardInstance] = []
	for card_data in data.get("cards", []):
		if card_data is Dictionary:
			cards_restored.append(CardInstance.from_dict(card_data, catalog))

	return Meld.new(
		StringName(data.get("id", "")),
		int(data.get("owner_id", 0)),
		StringName(data.get("kind", KIND_TRIO)),
		cards_restored,
		StringName(data.get("ace_mode", ACE_NONE))
	)
