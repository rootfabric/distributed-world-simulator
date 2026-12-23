extends Node2D

var frame := {}
var pilot := true
var corner := Vector2i(-1, -1)
const COLORS := {"A": Color("48d9b0"), "B": Color("69b7ff"), "C": Color("ffbd65")}

func label_at(x: float, y: float, text: String, size := 14, color := Color("e1edff")) -> void:
	draw_string(ThemeDB.fallback_font, Vector2(x, y), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)

func _draw() -> void:
	draw_rect(Rect2(0, 0, 750, 480), Color("0b1421"))
	if frame.is_empty():
		return
	var me: Dictionary = frame.players[frame.me]
	label_at(20, 27, "ШАХТА   /   %s   •   %s" % [frame.me, "Авто" if pilot else "Вручную"], 18)
	label_at(340, 26, frame.phase, 15, Color("89e3ca"))
	label_at(648, 26, "Такт %d" % frame.tick)
	for key in frame.cells:
		var cell: Dictionary = frame.cells[key]
		var xy: PackedStringArray = key.split("-")
		var pos := Vector2(20 + 89 * int(xy[0]), 44 + 79 * int(xy[1]))
		var color: Color = COLORS[cell.owner]
		draw_rect(Rect2(pos, Vector2(87, 77)), color.darkened(0.78))
		if Vector2i(int(xy[0]), int(xy[1])) == corner:
			draw_rect(Rect2(pos + Vector2.ONE, Vector2(85, 75)), Color.WHITE, false, 3)
		elif cell.selected:
			draw_rect(Rect2(pos + Vector2.ONE, Vector2(85, 75)), COLORS.C, false, 1.5)
		label_at(pos.x + 6, pos.y + 17, "%s · %d" % [cell.owner, cell.epoch], 12, color)
		label_at(pos.x + 6, pos.y + 69, "%d мкс" % cell.us, 11, Color("a5bacb"))
		if cell.walls > 0:
			draw_rect(Rect2(pos + Vector2(57, 45), Vector2(22, 12)), Color("c69168"))
		if cell.boxes:
			draw_rect(Rect2(pos + Vector2(11, 34), Vector2(11, 11)), Color("ffc461"))
	for actor in frame.players:
		var p: Dictionary = frame.players[actor]
		var pos := Vector2(20 + p.x * 0.89, 44 + p.y * 0.79)
		draw_circle(pos, 9, Color("081020"))
		draw_circle(pos, 6, Color.WHITE if actor == frame.me else Color("6af7f1"))
		label_at(pos.x - 16, pos.y - 13, actor + "/" + p.owner, 13)
		if p.carry:
			draw_rect(Rect2(pos + Vector2(7, 0), Vector2(8, 8)), Color("ffc461"))
	label_at(20, 386, "Сервер %s   •   Руда %d   Комплекты %d   Крафт %d   Постройки %d   Предметы %d" %
		[me.owner, frame.ore, frame.kits, frame.timer, frame.walls, frame.count], 15)
	label_at(20, 418, "WASD  идти     E  добыть     R  крафт     B  строить     Q  ящик     F  автопилот", 14)
	if frame.get("mode") == "baseline":
		label_at(20, 451, "Серверы A и B     •     Автовыделение отключено", 14, COLORS.A)
		return
	if frame.has("placement"):
		var load_info: Dictionary = frame.placement
		var demand := "Руда активна" if frame.hot else "Обычный режим"
		var keys := "P1   H нагрузить   J снизить" if frame.live else "Автовыделение"
		label_at(20, 451, "%s    •    %s    •    A + C  %.0f%%    •    %.1f с" %
			[keys, demand, load_info.get("load_pct", 0), load_info.get("sustained_s", 0)], 14, COLORS.C)
		return
	label_at(20, 451, "P1    ЛКМ  два угла участка на A       Z  выделить       X  вернуть       •       Рамка — выбор", 14, COLORS.C)
