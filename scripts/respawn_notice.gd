extends Label
## Cuenta regresiva de reaparición, para el jugador que está esperando.
##
## [b]Solo la ve el muerto.[/b] No hace falta filtrar nada por red para eso: se
## lee del personaje propio y de nadie más, así que un rival esperando su turno
## no le pone un cartel en la pantalla al que está vivo. Es el mismo criterio que
## la mira y el HUD del arma.
##
## La cuenta sale del tick en que vuelve, no de un temporizador local. El reloj de
## simulación es común a todas las máquinas, así que el número que se ve acá es
## el mismo que está usando el servidor para decidir cuándo revivirlo: no pueden
## desfasarse, y no hay que ir mandando los segundos que faltan por red.

const TEXTO: String = "REAPARECIENDO EN %d..."

var _player: Player = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	hide()


func _process(_delta: float) -> void:
	var player := _local_player()
	if player == null or not player.dead:
		hide()
		return

	# ceil y no round: mientras quede una fracción de segundo hay que seguir
	# mostrando 1, o el cartel diría 0 un rato antes de que el personaje vuelva.
	text = TEXTO % maxi(1, ceili(player.respawn_seconds_left()))
	show()


## El personaje propio, o null si todavía no hay. Se re-busca cada vez que se
## perdió: al morir se reusa el mismo nodo, pero al reconectar es otro.
func _local_player() -> Player:
	if _player != null and is_instance_valid(_player) and not _player.is_queued_for_deletion():
		return _player

	var players := get_tree().current_scene.get_node_or_null("Players")
	if players == null:
		return null

	_player = players.get_node_or_null(NodePath(str(multiplayer.get_unique_id()))) as Player
	return _player
