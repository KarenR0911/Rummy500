class_name CenterPilesView
extends HBoxContainer
## ui/components/center_piles_view.gd
## Componente puramente visual para el centro de la mesa:
## muestra el mazo de robo (izquierda) y la carta superior del descarte (derecha).
## No valida reglas ni guarda estado de partida: solo pinta el snapshot recibido
## y emite señales de intención para que TableController delegue en RulesEngine.

signal draw_pile_clicked
signal discard_pile_clicked

const ACTIVE_MODULATE := Color(1.0, 1.0, 1.0, 1.0)
const HOVER_MODULATE := Color(1.12, 1.12, 1.06, 1.0)
const INACTIVE_MODULATE := Color(0.80, 0.80, 0.80, 0.94)

@onready var deck_card_view: CardView = %DeckCardView
@onready var deck_empty_label: Label = %DeckEmptyLabel
@onready var deck_caption: Label = %DeckCaption
@onready var discard_card_view: CardView = %DiscardCardView
@onready var discard_empty_label: Label = %DiscardEmptyLabel
@onready var discard_fallback_label: Label = %DiscardFallbackLabel
@onready var discard_caption: Label = %DiscardCaption

var _can_draw_deck: bool = false
var _can_take_discard: bool = false
var _deck_hovered: bool = false
var _discard_hovered: bool = false
var _pending_render: Dictionary = {}


func _ready() -> void:
	deck_card_view.clicked.connect(_on_deck_clicked)
	discard_card_view.clicked.connect(_on_discard_clicked)

	deck_card_view.mouse_entered.connect(_on_deck_mouse_entered)
	deck_card_view.mouse_exited.connect(_on_deck_mouse_exited)
	discard_card_view.mouse_entered.connect(_on_discard_mouse_entered)
	discard_card_view.mouse_exited.connect(_on_discard_mouse_exited)

	if not _pending_render.is_empty():
		var data := _pending_render
		_pending_render = {}
		render(
			int(data["draw_count"]),
			int(data["discard_count"]),
			data["top_discard"],
			bool(data["can_draw_deck"]),
			bool(data["can_take_discard"])
		)


## Pinta ambos montones a partir del snapshot de la ronda.
## `can_draw_deck` y `can_take_discard` solo controlan ayudas visuales (cursor y brillo);
## los clics siempre se reenvían para que la validación viva en RulesEngine.
func render(
	draw_count: int,
	discard_count: int,
	top_discard: Dictionary,
	can_draw_deck: bool,
	can_take_discard: bool
) -> void:
	if not is_node_ready():
		_pending_render = {
			"draw_count": draw_count,
			"discard_count": discard_count,
			"top_discard": top_discard.duplicate(true),
			"can_draw_deck": can_draw_deck,
			"can_take_discard": can_take_discard,
		}
		return

	_can_draw_deck = can_draw_deck
	_can_take_discard = can_take_discard

	_render_deck(draw_count, discard_count)
	_render_discard(discard_count, top_discard)
	_update_visual_hints()


func _render_deck(draw_count: int, discard_count: int) -> void:
	if draw_count > 0:
		deck_card_view.setup(&"DRAW_PILE", CardArt.deck_texture(), false)
		deck_empty_label.visible = false
		deck_card_view.tooltip_text = "Mazo (%d cartas). Haz clic para robar." % draw_count
	else:
		deck_card_view.setup(&"DRAW_PILE", null, false)
		deck_empty_label.text = "RECICLAR" if discard_count > 1 else "VACÍO"
		deck_empty_label.visible = true
		deck_card_view.tooltip_text = (
			"Mazo vacío: al robar se recicla el descarte."
			if discard_count > 1
			else "No quedan cartas en el mazo."
		)
	deck_caption.text = "MAZO (%d)" % draw_count


func _render_discard(discard_count: int, top_discard: Dictionary) -> void:
	if not top_discard.is_empty():
		var card_id := StringName(str(top_discard.get("instance_id", "")))
		var short_label := str(top_discard.get("short_label", "?"))
		var front_tex := CardArt.front_texture(top_discard)
		discard_card_view.setup(card_id, front_tex, true)
		discard_empty_label.visible = false
		discard_fallback_label.text = short_label
		discard_fallback_label.visible = front_tex == null
		discard_card_view.tooltip_text = "Descarte: %s (%d en pozo). Haz clic para tomar." % [
			short_label,
			discard_count,
		]
	else:
		discard_card_view.setup(&"", null, true)
		discard_empty_label.visible = true
		discard_fallback_label.visible = false
		discard_card_view.tooltip_text = "Pozo de descarte vacío."
	discard_caption.text = "DESCARTE (%d)" % discard_count


func _update_visual_hints() -> void:
	deck_card_view.mouse_default_cursor_shape = (
		Control.CURSOR_POINTING_HAND if _can_draw_deck else Control.CURSOR_ARROW
	)
	discard_card_view.mouse_default_cursor_shape = (
		Control.CURSOR_POINTING_HAND if _can_take_discard else Control.CURSOR_ARROW
	)

	if _can_draw_deck:
		deck_card_view.modulate = HOVER_MODULATE if _deck_hovered else ACTIVE_MODULATE
	else:
		deck_card_view.modulate = INACTIVE_MODULATE

	if _can_take_discard:
		discard_card_view.modulate = HOVER_MODULATE if _discard_hovered else ACTIVE_MODULATE
	else:
		discard_card_view.modulate = INACTIVE_MODULATE


func _on_deck_clicked(_card_id: StringName) -> void:
	draw_pile_clicked.emit()


func _on_discard_clicked(_card_id: StringName) -> void:
	discard_pile_clicked.emit()


func _on_deck_mouse_entered() -> void:
	_deck_hovered = true
	_update_visual_hints()


func _on_deck_mouse_exited() -> void:
	_deck_hovered = false
	_update_visual_hints()


func _on_discard_mouse_entered() -> void:
	_discard_hovered = true
	_update_visual_hints()


func _on_discard_mouse_exited() -> void:
	_discard_hovered = false
	_update_visual_hints()
