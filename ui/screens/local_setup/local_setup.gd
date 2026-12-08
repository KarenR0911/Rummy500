extends Control
## Configuración mínima de una partida local hotseat (2–6 jugadores).

@onready var bg: TextureRect = %Bg
@onready var logo: TextureRect = %Logo
@onready var player_count_option: OptionButton = %PlayerCountOption
@onready var names_box: VBoxContainer = %NamesBox
@onready var start_button: GameButton = %BtnStart
@onready var back_button: GameButton = %BtnBack


func _ready() -> void:
	theme = SkinManager.skin.theme
	bg.texture = SkinManager.skin.bg_menu
	logo.texture = SkinManager.skin.logo
	start_button.setup(SkinManager.skin.btn_play, SkinManager.skin.btn_start_label, SkinManager.skin.accent, SkinManager.skin.sfx_click)
	back_button.setup(SkinManager.skin.btn_back, SkinManager.skin.btn_back_label, SkinManager.skin.accent, SkinManager.skin.sfx_click)

	for count in range(2, 7):
		player_count_option.add_item("%d jugadores" % count, count)
	player_count_option.select(0)
	player_count_option.item_selected.connect(_on_player_count_changed)
	start_button.pressed.connect(_on_start)
	back_button.pressed.connect(_on_back)

	var names := names_box.get_children()
	for i in range(names.size()):
		var edit: LineEdit = names[i]
		edit.text = "Jugador %d" % (i + 1)
	_on_player_count_changed(0)


func _on_player_count_changed(index: int) -> void:
	var count := clampi(int(player_count_option.get_item_id(index)), 2, 6)
	var names := names_box.get_children()
	for i in range(names.size()):
		names[i].visible = i < count


func _on_start() -> void:
	var count := clampi(int(player_count_option.get_selected_id()), 2, 6)
	var names: Array[String] = []
	var edits := names_box.get_children()
	for i in range(count):
		var text := (edits[i] as LineEdit).text.strip_edges()
		names.append(text if not text.is_empty() else "Jugador %d" % (i + 1))
	GameConfig.local_player_count = count
	GameConfig.local_player_names = names
	get_tree().change_scene_to_file("res://ui/screens/table/table.tscn")


func _on_back() -> void:
	get_tree().change_scene_to_file("res://ui/screens/lobby/lobby.tscn")
