class_name ValidationResult
extends RefCounted
## core/melds/validation_result.gd
## RESUMEN: Resultado de validar una jugada o un comando: si es válido y, si no, un
## código estable (para que la UI lo traduzca) y un mensaje legible. Si es válido
## también trae el tipo de jugada, la posición de los jokers y cómo se usó el As.
## Dato puro: no depende de nada.

## Códigos de error estables.
const EMPTY := &"EMPTY"
const WRONG_SIZE := &"WRONG_SIZE"
const MIXED_RANK := &"MIXED_RANK"
const MIXED_SUIT := &"MIXED_SUIT"
const NOT_CONSECUTIVE := &"NOT_CONSECUTIVE"
const TOO_MANY_JOKERS := &"TOO_MANY_JOKERS"
const NOT_ENOUGH_NATURALS := &"NOT_ENOUGH_NATURALS"
const JOKER_NOT_INTERIOR := &"JOKER_NOT_INTERIOR"
const INVALID_CARD := &"INVALID_CARD"
const NOT_A_MELD := &"NOT_A_MELD"
const UNKNOWN_KIND := &"UNKNOWN_KIND"
const DUPLICATE_CARD := &"DUPLICATE_CARD"
const CARD_NOT_IN_HAND := &"CARD_NOT_IN_HAND"
const NOT_YOUR_TURN := &"NOT_YOUR_TURN"
const WRONG_PHASE := &"WRONG_PHASE"
const MATCH_OVER := &"MATCH_OVER"
const NO_ROUND := &"NO_ROUND"
const NO_COMMAND := &"NO_COMMAND"
const PLAYER_NOT_FOUND := &"PLAYER_NOT_FOUND"
const MELD_NOT_FOUND := &"MELD_NOT_FOUND"
const MELD_NOT_EXTENDABLE := &"MELD_NOT_EXTENDABLE"
const MUST_BE_DOWN := &"MUST_BE_DOWN"
const ALREADY_DOWN := &"ALREADY_DOWN"
const REQUIREMENT_NOT_MET := &"REQUIREMENT_NOT_MET"
const DUPLICATE_TRIO_VALUE := &"DUPLICATE_TRIO_VALUE"
const DISCARD_TAKEN_CARD := &"DISCARD_TAKEN_CARD"
const MUST_CLOSE_HAND := &"MUST_CLOSE_HAND"
const PURCHASE_NOT_ALLOWED := &"PURCHASE_NOT_ALLOWED"
const DECK_EMPTY := &"DECK_EMPTY"
const NOTHING_TO_TAKE := &"NOTHING_TO_TAKE"
const JOKER_NOT_DISCARDABLE := &"JOKER_NOT_DISCARDABLE"

var ok: bool = false
## Código estable del error (&"" si es válido).
var code: StringName = &""
## Texto legible del error.
var message: String = ""
## Tipo de jugada reconocida: &"TRIO", &"RUN" o &"NONE".
var kind: StringName = &"NONE"
## Posiciones (índices en la lista de cartas) ocupadas por jokers.
var joker_slots: Array[int] = []
## Cómo se usó el As en una seguidilla: &"NONE", &"LOW" o &"HIGH".
var ace_mode: StringName = &"NONE"


static func success(
	p_kind: StringName = &"NONE",
	p_joker_slots: Array[int] = [],
	p_ace_mode: StringName = &"NONE"
) -> ValidationResult:
	var result := ValidationResult.new()
	result.ok = true
	result.kind = p_kind
	result.joker_slots = p_joker_slots.duplicate()
	result.ace_mode = p_ace_mode
	return result


static func fail(p_code: StringName, p_message: String) -> ValidationResult:
	var result := ValidationResult.new()
	result.ok = false
	result.code = p_code
	result.message = p_message
	return result


func to_dict() -> Dictionary:
	return {
		"ok": ok,
		"code": String(code),
		"message": message,
		"kind": String(kind),
		"joker_slots": joker_slots.duplicate(),
		"ace_mode": String(ace_mode),
	}
