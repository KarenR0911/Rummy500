extends SceneTree
## tests/table_smoke.gd
## Carga la mesa real, roba, selecciona una carta, descarta y comprueba el cambio de turno.
##   godot --headless -s tests/table_smoke.gd

var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var game_config := root.get_node_or_null("GameConfig")
	if game_config != null:
		game_config.local_player_count = 4
	var packed: PackedScene = load("res://ui/screens/table/table.tscn")
	var table = packed.instantiate()
	root.add_child(table)
	await process_frame

	var service: LocalMatchService = table.service
	_expect(service != null and service.state != null, "la mesa crea la partida")
	if service == null or service.state == null:
		_finish()
		return

	var piles: CenterPilesView = table.center_piles_view
	var scroll: ScrollContainer = table.table_scroll
	_expect(piles != null and piles.visible, "los mazos centrales (mazo y descarte) están presentes y visibles")
	if piles != null and scroll != null:
		await process_frame
		_expect(
			not piles.get_global_rect().intersects(scroll.get_global_rect()),
			"los mazos centrales no se superponen con el área de jugadas bajadas"
		)

	var first_player := service.current_player_id()
	# Si el descarte inicial era un joker, el primer jugador ya lo tiene y arranca en ACTION
	if service.phase() == RoundState.PHASE_DRAW:
		piles.draw_pile_clicked.emit()
		await process_frame
		# Robar del mazo abre la compra: se avisa a los demás uno por uno y todos rechazan
		_expect(service.phase() == RoundState.PHASE_PURCHASE, "robar del mazo abre la ventana de compra")
		_expect(table._purchase_modal.visible, "se muestra el aviso de compra")
		var asked: Array[int] = []
		while service.phase() == RoundState.PHASE_PURCHASE and asked.size() < 10:
			asked.append(service.purchase_player_id())
			table.call("_on_pass_purchase")
			await process_frame
		_expect(asked.size() == 3 and not asked.has(first_player), "se avisa uno por uno a los 3 jugadores restantes")
		_expect(not table._purchase_modal.visible, "el aviso se oculta al cerrar la compra")
	_expect(service.phase() == RoundState.PHASE_ACTION, "tras la compra el jugador en turno sigue en ACTION")
	_expect(service.state.player_by_id(first_player).hand.size() == 11, "robar agrega una carta a la mano")

	var card_id: StringName = &""
	for candidate in service.state.player_by_id(first_player).hand:
		if candidate.instance_id != service.state.current_round.taken_discard_id:
			card_id = candidate.instance_id
			break
	table.hand_view.call("_on_card_clicked", card_id)
	table.call("_on_discard_card")
	await process_frame
	_expect(service.current_player_id() != first_player, "descartar pasa el turno")
	_expect(service.phase() == RoundState.PHASE_DRAW, "el siguiente turno empieza en DRAW")

	# Turno 2: verificar que el descarte muestra la carta recién descartada y que tocarla la toma vía RulesEngine
	var second_player := service.current_player_id()
	_expect(piles.discard_card_view.card_id == card_id, "el descarte visual muestra la carta superior recién descartada")
	piles.discard_pile_clicked.emit()
	await process_frame
	_expect(service.phase() == RoundState.PHASE_ACTION, "tocar el descarte en DRAW pasa a ACTION")
	_expect(service.state.current_round.taken_discard_id == card_id, "RulesEngine registra taken_discard_id al tomar del descarte")
	_expect(service.state.player_by_id(second_player).hand.size() == 11, "tomar el descarte visual agrega la carta a la mano")
	_expect(piles.discard_card_view.card_id != card_id, "la carta tomada no queda atrapada en el nodo visual del descarte")

	# Tocar el descarte fuera de fase de robo debe ser rechazado por RulesEngine sin mutar la mano
	piles.discard_pile_clicked.emit()
	await process_frame
	_expect(service.state.player_by_id(second_player).hand.size() == 11, "tocar el descarte en ACTION es rechazado por el motor de reglas")

	table.queue_free()
	await process_frame
	_finish()


func _finish() -> void:
	if _failures == 0:
		print("OK: smoke test de mesa pasado.")
		quit(0)
	else:
		push_error("FALLARON %d comprobaciones de mesa." % _failures)
		quit(1)


func _expect(condition: bool, label: String) -> void:
	if condition:
		print("OK: " + label)
	else:
		_failures += 1
		push_error("FALLO: " + label)
