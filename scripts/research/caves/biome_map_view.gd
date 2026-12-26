extends Control
## Interactive planet map overlay: real DEM biomes (sample_dem) and predicted cave regimes.
## Click on map picks (lat, lon); double-click or button generates a cave by local biome rules.

signal site_picked(lat_deg: float, lon_deg: float)
signal site_generate_requested

const Catalog = preload("res://scripts/world/planetary/caves/cave_catalog.gd")

# Same biome palette as ProceduralEarthWorld._display_color debug_view == 1.
const BIOME_COLORS := [
	Color(0.06, 0.22, 0.55), # 0 ocean
	Color(0.12, 0.60, 0.88), # 1 river/lake
	Color(0.86, 0.70, 0.32), # 2 desert
	Color(0.62, 0.74, 0.74), # 3 tundra
	Color(0.13, 0.44, 0.18), # 4 forest
	Color(0.50, 0.68, 0.25), # 5 grassland
	Color(0.93, 0.96, 1.00), # 6 alpine_snow
	Color(0.42, 0.38, 0.36), # 7 rock
]

const CAVE_COLORS := {
	"karst_dendritic": Color(0.95, 0.76, 0.36),
	"karst_labyrinth": Color(0.98, 0.58, 0.22),
	"karst_shaft": Color(0.86, 0.32, 0.28),
	"lava_tube": Color(0.92, 0.18, 0.16),
	"sea_cave": Color(0.12, 0.86, 0.86),
	"tectonic_fissure": Color(0.68, 0.38, 0.95),
	"talus_boulder": Color(0.64, 0.48, 0.34),
	"aeolian_alcove": Color(1.0, 0.86, 0.18),
	"glacier_moulin": Color(0.42, 0.82, 1.0),
	"suffosion_pipe": Color(0.62, 0.70, 0.32),
}

const CAVE_SHORT_RU := {
	"karst_dendritic": "Карст древовидный",
	"karst_labyrinth": "Карст-лабиринт",
	"karst_shaft": "Карстовая шахта",
	"lava_tube": "Лавовая трубка",
	"sea_cave": "Морской грот",
	"tectonic_fissure": "Трещинная",
	"talus_boulder": "Валунная",
	"aeolian_alcove": "Эоловая (песчаник)",
	"glacier_moulin": "Ледниковый мулен",
	"suffosion_pipe": "Суффозия (лёсс)",
}

var biome_tex: ImageTexture = null
var regime_tex: ImageTexture = null
var mode_biomes := true
var selected_lat := 46.618
var selected_lon := 8.038
var has_selection := true
var status_text := ""
var map_rect := Rect2()
var _font: Font = null
var _font_bold: Font = null


func _ready() -> void:
	_font = ThemeDB.fallback_font
	_font_bold = ThemeDB.fallback_font


func setup_textures(biome_img: Image, regime_img: Image) -> void:
	biome_tex = ImageTexture.create_from_image(biome_img)
	regime_tex = ImageTexture.create_from_image(regime_img)
	queue_redraw()


func _draw() -> void:
	var vp := size
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.07, 0.09, 0.12, 0.97))
	var title := "КАРТА ПЛАНЕТЫ: БИОМЫ И РЕГИМЫ ПЕЩЕР (реальный DEM Земли + EarthRulePipeline.sample_dem)"
	draw_string(_font_bold, Vector2(22, 30), title, HORIZONTAL_ALIGNMENT_LEFT, vp.x - 40, 18, Color(0.92, 0.97, 1.0))

	var map_w := minf(vp.x - 360.0, (vp.y - 120.0) * 2.0)
	var map_h := map_w * 0.5
	map_rect = Rect2(Vector2(22, 52), Vector2(map_w, map_h))

	# Frame + placeholder while background map builds.
	draw_rect(map_rect.grow(2.0), Color(0.25, 0.32, 0.4), false, 2.0)
	var tex: ImageTexture = biome_tex if mode_biomes else regime_tex
	if tex != null:
		draw_texture_rect(tex, map_rect, false)
	else:
		draw_rect(map_rect, Color(0.13, 0.17, 0.22))
		draw_string(_font, map_rect.get_center() - Vector2(180, 0), "Строится карта биомов и литологических поясов…", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.8, 0.86, 0.95))

	# Latitude grid lines & labels (equator, tropics, polar circles).
	for lat_mark in [-60, -23, 0, 23, 60]:
		var yy := map_rect.position.y + (90.0 - float(lat_mark)) / 180.0 * map_rect.size.y
		draw_line(Vector2(map_rect.position.x, yy), Vector2(map_rect.end.x, yy), Color(1, 1, 1, 0.13), 1.0)
		draw_string(_font, Vector2(map_rect.end.x + 6, yy + 4), "%d°" % lat_mark, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.75, 0.82, 0.9))

	# Crosshair for picked site.
	if has_selection:
		var sx := map_rect.position.x + wrapf(selected_lon + 180.0, 0.0, 360.0) / 360.0 * map_rect.size.x
		var sy := map_rect.position.y + (90.0 - clampf(selected_lat, -89.9, 89.9)) / 180.0 * map_rect.size.y
		draw_line(Vector2(sx - 12, sy), Vector2(sx + 12, sy), Color(1, 0.3, 0.2), 2.0)
		draw_line(Vector2(sx, sy - 12), Vector2(sx, sy + 12), Color(1, 0.3, 0.2), 2.0)
		draw_circle(Vector2(sx, sy), 7.0, Color(1, 0.3, 0.2), false, 2.0)

	# Right legend panel.
	var lx := map_rect.end.x + 32.0
	var ly := 62.0
	if mode_biomes:
		draw_string(_font_bold, Vector2(lx, ly), "Биомы (EarthRulePipeline)", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.95, 0.97, 1.0))
		ly += 22.0
		var names := ["Океан", "Река / озеро", "Пустыня", "Тундра", "Лес", "Луг / степь", "Снежное высокогорье", "Скалы высокогорья"]
		for i in range(names.size()):
			draw_rect(Rect2(Vector2(lx, ly - 10), Vector2(16, 14)), BIOME_COLORS[i])
			draw_string(_font, Vector2(lx + 24, ly + 2), names[i], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.88, 0.92, 0.96))
			ly += 24.0
		ly += 8.0
		draw_string(_font, Vector2(lx, ly), "Светлее/темнее — высота рельефа.", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.7, 0.78, 0.86))
	else:
		draw_string(_font_bold, Vector2(lx, ly), "Тип пещер, которому отдаёт вес биом", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.95, 0.97, 1.0))
		ly += 22.0
		for tid: String in Catalog.IDS:
			var c: Color = CAVE_COLORS.get(tid, Color.WHITE)
			draw_rect(Rect2(Vector2(lx, ly - 10), Vector2(16, 14)), c)
			draw_string(_font, Vector2(lx + 24, ly + 2), String(CAVE_SHORT_RU.get(tid, tid)), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.88, 0.92, 0.96))
			ly += 23.0
		ly += 4.0
		draw_string(_font, Vector2(lx, ly), "Яркость = вероятность пещер на ячейку.", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.75, 0.82, 0.9))

	# Bottom info bar.
	var by := map_rect.end.y + 28.0
	draw_string(_font, Vector2(22, by), "Клик ЛКМ по карте — выбрать место планеты (широта/долгота). Двойной клик — сгенерировать пещеру по правилам биома.", HORIZONTAL_ALIGNMENT_LEFT, vp.x - 44, 13, Color(0.82, 0.9, 0.96))
	draw_string(_font_bold, Vector2(22, by + 22), "Место: %.2f° ш. / %.2f° в.д.   %s" % [selected_lat, selected_lon, status_text], HORIZONTAL_ALIGNMENT_LEFT, vp.x - 44, 14, Color(1.0, 0.88, 0.55))


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed and map_rect.has_point(mb.position):
			selected_lon = (mb.position.x - map_rect.position.x) / map_rect.size.x * 360.0 - 180.0
			selected_lat = 90.0 - (mb.position.y - map_rect.position.y) / map_rect.size.y * 180.0
			selected_lat = clampf(selected_lat, -88.0, 88.0)
			has_selection = true
			queue_redraw()
			site_picked.emit(selected_lat, selected_lon)
			if mb.double_click:
				site_generate_requested.emit()
