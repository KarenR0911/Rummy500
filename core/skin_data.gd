class_name SkinData
extends Resource

@export var id: StringName
@export var theme: Theme
@export var logo: Texture2D
@export var bg_menu: Texture2D
@export var bg_table: Texture2D
@export var card_back: Texture2D
@export var accent: Color = Color(0.85, 0.69, 0.13)
@export var music_menu: AudioStream
@export var music_lobby: AudioStream
@export var sfx_click: AudioStream

@export_group("Botones del menú")
@export var btn_play: Texture2D
@export var btn_rules: Texture2D
@export var btn_exit: Texture2D
@export var btn_play_label: String = ""
@export var btn_rules_label: String = ""
@export var btn_exit_label: String = ""

@export_group("Botones del lobby")
@export var btn_create_room: Texture2D
@export var btn_join_room: Texture2D
@export var btn_back: Texture2D
@export var btn_create_room_label: String = ""
@export var btn_join_room_label: String = ""
@export var btn_back_label: String = ""
@export var btn_local_label: String = "PARTIDA LOCAL"
@export var btn_start_label: String = "COMENZAR PARTIDA"
