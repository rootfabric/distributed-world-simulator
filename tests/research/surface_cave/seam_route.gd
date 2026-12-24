extends "res://scripts/research/surface_cave/stream_lab.gd"
## Reuse the real flight path. Hold the camera for matched MCP captures
## while the streamer, physics and lighting continue to run normally.
const STOPS := [14.9,16.0,22.0,24.0,26.0,27.99]
var stage := 0
var stopped := -1


func _ready() -> void:
	up = Grid.location(SITES[2])
	super()
	panel.visible = false


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode==KEY_SPACE and stopped==stage:
			stage += 1
			return
		if event.keycode==KEY_B:
			stage = 0
			stopped = -1
	super(event)


func _route(dt: float) -> void:
	if stage>=STOPS.size():
		_stop()
		return
	var limit: float = STOPS[stage]
	super(minf(dt,limit-journey))
	if journey>=limit:
		stopped = stage
