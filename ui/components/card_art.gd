class_name CardArt
extends RefCounted
## ui/components/card_art.gd
## Resuelve la textura del frente y del reverso de una carta para la piel activa.
## La UI nunca arma rutas de arte a mano: pregunta acá por un `CardInstance.to_view()`.

const WHEEL_CARDS := "res://skins/wheel/art/Cartas/"
const DOMAIN_ART := "res://skins/domain/art/"


static func front_texture(card_view: Dictionary) -> Texture2D:
	var definition_id := str(card_view.get("definition_id", ""))
	var rank := str(card_view.get("rank", ""))
	var suit := str(card_view.get("suit", ""))
	var skin_id := _skin_id()

	var path := ""
	if skin_id == "domain":
		if bool(card_view.get("is_joker", false)) or definition_id == "JOKER":
			path = DOMAIN_ART + "JokerV1.png"
		else:
			path = DOMAIN_ART + "%s%s.png" % [rank, suit]
	else:
		if bool(card_view.get("is_joker", false)) or definition_id == "JOKER":
			path = WHEEL_CARDS + "JOKER.png"
		else:
			path = WHEEL_CARDS + "%s_%s.png" % [suit, rank]

	return _load_texture(path)


static func back_texture() -> Texture2D:
	var skin := _skin()
	if skin != null and skin.card_back != null:
		return skin.card_back
	return _load_texture(WHEEL_CARDS + "REVERSO.png")


static func deck_texture() -> Texture2D:
	if _skin_id() == "domain":
		var stacked := _load_texture(DOMAIN_ART + "pilascartas.png")
		if stacked != null:
			return stacked
	return back_texture()


static func empty_texture() -> Texture2D:
	return _load_texture(WHEEL_CARDS + "VACIO.png")


static func _skin_id() -> String:
	var skin := _skin()
	return String(skin.id) if skin != null else "wheel"


static func _skin() -> SkinData:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	var manager := tree.root.get_node_or_null("SkinManager")
	if manager == null:
		return null
	return manager.get("skin") as SkinData


static func _load_texture(path: String) -> Texture2D:
	if path.is_empty() or not ResourceLoader.exists(path):
		return null
	return load(path) as Texture2D
