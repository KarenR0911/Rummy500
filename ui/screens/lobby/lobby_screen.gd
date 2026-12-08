extends Control

@onready var bg: TextureRect = %Bg
@onready var logo: TextureRect = %Logo
@onready var btn_crear: GameButton = %BtnCrear
@onready var btn_local: GameButton = %BtnLocal
@onready var btn_unirse: GameButton = %BtnUnirse
@onready var btn_volver: GameButton = %BtnVolver

func _ready() -> void:
	theme = SkinManager.skin.theme
	bg.texture = SkinManager.skin.bg_menu
	logo.texture = SkinManager.skin.logo
	btn_crear.setup(SkinManager.skin.btn_create_room, SkinManager.skin.btn_create_room_label, SkinManager.skin.accent, SkinManager.skin.sfx_click)
	btn_local.setup(SkinManager.skin.btn_play, SkinManager.skin.btn_local_label, SkinManager.skin.accent, SkinManager.skin.sfx_click)
	btn_unirse.setup(SkinManager.skin.btn_join_room, SkinManager.skin.btn_join_room_label, SkinManager.skin.accent, SkinManager.skin.sfx_click)
	btn_volver.setup(SkinManager.skin.btn_back, SkinManager.skin.btn_back_label, SkinManager.skin.accent, SkinManager.skin.sfx_click)
	AudioManager.play(SkinManager.skin.music_lobby)

	btn_crear.pressed.connect(_crear_sala)
	btn_local.pressed.connect(_partida_local)
	btn_unirse.pressed.connect(_unirse_sala)
	btn_volver.pressed.connect(_volver_menu)

func _crear_sala() -> void:
	GameConfig.network_mode = "create"
	get_tree().change_scene_to_file("res://ui/screens/network_lobby/network_lobby.tscn")

func _partida_local() -> void:
	GameConfig.network_mode = ""
	get_tree().change_scene_to_file("res://ui/screens/local_setup/local_setup.tscn")

func _unirse_sala() -> void:
	GameConfig.network_mode = "join"
	get_tree().change_scene_to_file("res://ui/screens/network_lobby/network_lobby.tscn")

func _volver_menu() -> void:
	get_tree().change_scene_to_file("res://ui/screens/menu/menu.tscn")
