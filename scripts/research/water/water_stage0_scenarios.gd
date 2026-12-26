extends RefCounted
## Canonical builders and demo actions for the 6 Stage 0 scenarios.
## Shared by the interactive 3D lab, headless acceptance tests and screenshot capture,
## so what is tested and measured is exactly what the owner sees.

const SdfField = preload("res://scripts/research/water/water_sdf_field.gd")
const IntervalGrid = preload("res://scripts/research/water/water_interval_grid.gd")
const Hydraulics = preload("res://scripts/research/water/water_hydraulics.gd")
const CAReference = preload("res://scripts/research/water/water_ca_reference.gd")
const Floaters = preload("res://scripts/research/water/water_floaters.gd")

static func scenario_count() -> int:
	return 6

static func scenario_titles() -> PackedStringArray:
	return PackedStringArray([
		"1. Частичный налив и пороги",
		"2. Сообщающиеся сосуды + сравнение с CA",
		"3. Многоярусная пещера: 40% и изоляция ярусов",
		"4. Плотина: шлюз, прорыв и перелив",
		"5. Река с течением, FlowZone и насос",
		"6. Большой масштаб, сон и баланс объёма",
	])

# Standard helper: bake SDF grid, build interval topology and attach a WaterHydraulics solver.
static func build_solver_on_field(field, grid_cfg: Dictionary, sim_cfg: Dictionary, mesh_step := 0.5):
	field.bake_grid(mesh_step)
	var grid = IntervalGrid.new()
	grid.build(field, grid_cfg)
	var sim = Hydraulics.new()
	sim.setup(field, grid, sim_cfg)
	return sim

static func _add_outer_visual_walls(field, xmin: float, xmax: float, zmin: float, zmax: float, floor_y: float, top_y: float) -> void:
	# Floor slab below floor_y and perimeter rock walls outside [xmin, xmax] x [zmin, zmax].
	field.add_box(Vector3((xmin + xmax) * 0.5, floor_y - 1.0, (zmin + zmax) * 0.5), Vector3(xmax - xmin + 4.0, 2.0, zmax - zmin + 4.0), false, "Основание")
	field.add_box(Vector3(xmin - 1.0, (floor_y + top_y) * 0.5, (zmin + zmax) * 0.5), Vector3(2.0, top_y - floor_y, zmax - zmin + 4.0), false, "Стена W")
	field.add_box(Vector3(xmax + 1.0, (floor_y + top_y) * 0.5, (zmin + zmax) * 0.5), Vector3(2.0, top_y - floor_y, zmax - zmin + 4.0), false, "Стена E")
	field.add_box(Vector3((xmin + xmax) * 0.5, (floor_y + top_y) * 0.5, zmin - 1.0), Vector3(xmax - xmin, top_y - floor_y, 2.0), false, "Стена N")
	field.add_box(Vector3((xmin + xmax) * 0.5, (floor_y + top_y) * 0.5, zmax + 1.0), Vector3(xmax - xmin, top_y - floor_y, 2.0), false, "Стена S")

static func rebuild_context_geometry(ctx: Dictionary, preserve_water := true) -> void:
	var field = ctx["field"]
	field.bake_grid(float(ctx.get("mesh_step", 0.5)))
	var new_grid = IntervalGrid.new()
	new_grid.build(field, ctx["grid_cfg"])
	var sim = ctx["sim"]
	if preserve_water:
		sim.rebuild_geometry(field, new_grid)
	else:
		sim.setup(field, new_grid, ctx["sim_cfg"])
	ctx["grid"] = sim.grid
	# Update floaters water pointer (same sim object, unchanged) and refresh SDF reference.

static func create_scenario(index: int) -> Dictionary:
	match index:
		0:
			return _build_s0_partial_fill()
		1:
			return _build_s1_u_tube_and_ca()
		2:
			return _build_s2_multilevel_cave()
		3:
			return _build_s3_dam_breach()
		4:
			return _build_s4_river_current()
		5:
			return _build_s5_large_scale()
	return {}

static func _base_ctx(index: int, field, grid_cfg: Dictionary, sim_cfg: Dictionary, mesh_step := 0.5) -> Dictionary:
	field.domain_min = Vector3(grid_cfg["origin_x"], grid_cfg.get("y_min", 0.0), grid_cfg["origin_z"])
	field.domain_max = Vector3(float(grid_cfg["origin_x"]) + float(grid_cfg["nx"]) * float(grid_cfg["dx"]),
		float(grid_cfg.get("y_max", 14.0)), float(grid_cfg["origin_z"]) + float(grid_cfg["nz"]) * float(grid_cfg["dx"]))
	# Allow scenarios with extra CA domain to specify explicit domain bounds afterwards.
	var sim = build_solver_on_field(field, grid_cfg, sim_cfg, mesh_step)
	var fl = Floaters.new()
	fl.setup(sim)
	return {
		"id": index,
		"title": scenario_titles()[index],
		"field": field,
		"grid": sim.grid,
		"sim": sim,
		"floaters": fl,
		"ca": null,
		"ca_mesh_dirty": true,
		"grid_cfg": grid_cfg,
		"sim_cfg": sim_cfg,
		"mesh_step": mesh_step,
		"description": "",
		"controls_hint": "",
		"camera_pos": Vector3(0, 25, 35),
		"camera_target": Vector3(0, 2, 0),
		"meta": {},
	}

# --- Scenario 1: Partial fill, exact volume/level, threshold overflow ---

static func _build_s0_partial_fill() -> Dictionary:
	var field = SdfField.new()
	field.base_solid = false
	_add_outer_visual_walls(field, -12.0, 12.0, -8.0, 8.0, 0.0, 9.5)
	# Central divider wall: x in [-1, 1] (2 columns thick), crest at y = 4.0 m.
	field.add_box(Vector3(0.0, 2.0, 0.0), Vector3(2.0, 4.0, 16.0), false, "Перемычка (гребень 4 м)")
	# Rocky mound and rounded boulders on West floor to test hypsometry on uneven bottom.
	field.add_box(Vector3(-8.0, 0.75, 0.0), Vector3(4.0, 1.5, 8.0), false, "Скальная плита дна")
	field.add_sphere(Vector3(-5.0, 0.0, -3.0), 1.8, false, "Валун")
	field.add_sphere(Vector3(-3.0, -0.4, 3.5), 2.1, false, "Каменная гряда")

	var grid_cfg := {"dx": 1.0, "origin_x": -12.0, "origin_z": -8.0, "nx": 24, "nz": 16, "y_min": 0.0, "y_max": 13.0}
	var ctx := _base_ctx(0, field, grid_cfg, {"tick_dt": 0.1}, 0.5)
	var sim = ctx["sim"]
	# Initial partial fill of West basin to level 2.0 m.
	var west_box := AABB(Vector3(-12.0, 0.0, -8.0), Vector3(11.0, 13.0, 16.0))
	var east_box := AABB(Vector3(1.0, 0.0, -8.0), Vector3(11.0, 13.0, 16.0))
	sim.set_level_in_box(west_box, 2.0)
	sim.reset_ledger_baseline()

	var fl = ctx["floaters"]
	fl.add_body(Vector3(-9.0, 3.0, -4.0), Vector3(0.5, 0.4, 0.5), 450.0, "Ящик А", Color(0.93, 0.62, 0.24))
	fl.add_body(Vector3(-6.5, 3.0, 3.5), Vector3(0.45, 0.35, 0.45), 550.0, "Ящик Б", Color(0.85, 0.48, 0.18))
	fl.add_body(Vector3(-3.5, 3.0, -1.0), Vector3(0.7, 0.3, 0.35), 380.0, "Брус", Color(0.72, 0.52, 0.3))
	fl.add_body(Vector3(-4.5, 3.0, 5.0), Vector3(0.4, 0.4, 0.4), 1750.0, "Камень (тонет)", Color(0.42, 0.44, 0.48))
	fl.add_body(Vector3(-2.5, 0.5, -2.0), Vector3(0.5, 0.4, 0.5), 480.0, "Ящик В (в котловане)", Color(0.92, 0.72, 0.22))

	ctx["description"] = "Чаша слева частично заполнена до 2.0 м при гребне перемычки 4.0 м. Налейте точный объём или задайте уровень (гипсометрия V(η)), включите источник с автостопом выше гребня (5.5 м) — вода перельёт перемычку и поднимет правый сухой бассейн, сохраняя общий объём. Тяжёлый камень лежит на дне, лёгкие ящики плавают."
	ctx["controls_hint"] = "Кнопки: уровень 3 м / 5.5 м (перелив), +20 м³, источник 3 м³/с с автостопом 6 м, слив. Синий источник виден как струя сверху."
	ctx["camera_pos"] = Vector3(0.0, 33.0, 24.0)
	ctx["camera_target"] = Vector3(-0.5, 1.5, 0.0)
	ctx["meta"] = {
		"west_box": west_box,
		"east_box": east_box,
		"probe_left": Vector3(-4.0, 1.0, 0.0),
		"probe_right": Vector3(5.0, 0.5, 0.0),
		"source_pos": Vector3(-7.0, 10.0, 0.0),
		"active_stream_pos": Vector3(-7.0, 8.0, 0.0),
	}
	return ctx

# --- Scenario 2: U-tube communicating vessels + side-by-side CA reference ---

static func _add_u_tube_rock(field, center_x: float, label_prefix: String) -> void:
	# True U-trough (no bypass around the arch): shafts L and R separated by full-Z rock bridge
	# above bottom tunnel Y in [0, 2.0]. Outer curbs at domain X/Z edges hold water physically.
	field.add_box(Vector3(center_x - 14.5, 3.75, 0.0), Vector3(3.0, 7.5, 20.0), false, label_prefix + " внешняя стена W")
	field.add_box(Vector3(center_x + 14.5, 3.75, 0.0), Vector3(3.0, 7.5, 20.0), false, label_prefix + " внешняя стена E")
	field.add_box(Vector3(center_x, 2.75, -9.0), Vector3(26.0, 5.5, 2.0), false, label_prefix + " борт Z-")
	field.add_box(Vector3(center_x, 2.75, 9.0), Vector3(26.0, 5.5, 2.0), false, label_prefix + " борт Z+")
	field.add_box(Vector3(center_x, 4.6, 0.0), Vector3(14.0, 5.2, 16.0), false, label_prefix + " перемычка (2.0..7.2 м)")


static func _build_s1_u_tube_and_ca() -> Dictionary:
	var field = SdfField.new()
	field.base_solid = false
	field.domain_min = Vector3(-16.0, 0.0, -8.0)
	field.domain_max = Vector3(52.0, 14.0, 8.0)
	field.add_box(Vector3(18.0, -1.0, 0.0), Vector3(76.0, 2.0, 22.0), false, "Основание")
	_add_u_tube_rock(field, 0.0, "Интервал")
	field.add_box(Vector3(18.0, 3.75, 0.0), Vector3(4.0, 7.5, 20.0), false, "Перегородка между стендами")
	_add_u_tube_rock(field, 36.0, "CA")
	field.add_box(Vector3(0.0, 5.6, 0.0), Vector3(14.2, 1.6, 2.0), true, "Верхняя галерея трубы")
	var plug_id: int = field.add_box(Vector3(0.0, 5.6, 0.0), Vector3(2.0, 1.6, 2.0), false, "Пробка верхней трубы")

	var grid_cfg := {"dx": 1.0, "origin_x": -16.0, "origin_z": -8.0, "nx": 32, "nz": 16, "y_min": 0.0, "y_max": 14.0}
	var ctx := _base_ctx(1, field, grid_cfg, {"tick_dt": 0.1, "tau_flow_s": 0.05}, 0.5)
	field.domain_min = Vector3(-16.0, 0.0, -8.0)
	field.domain_max = Vector3(52.0, 14.0, 8.0)
	field.bake_grid(0.5)
	var grid = IntervalGrid.new()
	grid.build(field, grid_cfg)
	var sim = ctx["sim"]
	sim.grid = grid
	sim.field = field
	sim._init_arrays()
	ctx["grid"] = grid

	var ca = CAReference.new()
	ca.setup(field, Vector3(20.0, 0.0, -8.0), Vector3(32.0, 14.0, 16.0), 1.0)
	ctx["ca"] = ca

	var left_shaft_box := AABB(Vector3(-13.0, 0.0, -8.0), Vector3(6.0, 14.0, 16.0))
	sim.set_level_in_box(left_shaft_box, 4.0)
	sim.reset_ledger_baseline()
	var v_init_m3: float = sim.total_volume_ml() * 1e-6
	ca.add_volume_in_box(AABB(Vector3(23.0, 0.0, -8.0), Vector3(6.0, 14.0, 16.0)), v_init_m3)
	ctx["meta"] = {
		"left_point": Vector3(-10.0, 0.5, 0.0),
		"right_point": Vector3(10.0, 0.5, 0.0),
		"ca_left_point": Vector3(26.0, 0.5, 0.0),
		"ca_right_point": Vector3(46.0, 0.5, 0.0),
		"left_shaft_box": left_shaft_box,
		"ca_left_box": AABB(Vector3(23.0, 0.0, -8.0), Vector3(6.0, 14.0, 16.0)),
		"plug_prim": plug_id,
		"plug_open": false,
		"ca_initial_volume_m3": ca.total_volume_m3(),
		"interval_initial_volume_m3": v_init_m3,
	}
	ctx["description"] = "Два одинаковых U-лотка рядом: СЛЕВА (синяя вода) наш интервальный гидравлический солвер, СПРАВА (янтарная вода) эталонный 3D клеточный автомат (Вариант 1) на вокселях 1 м. Изначально в левом лотке вода 4.0 м, правый сухой. Вода сообщается через нижний тоннель под перемычкой. Кнопка «Верхняя труба» открывает/закрывает дополнительную галерею на высоте 4.8–6.4 м внутри арки."
	ctx["controls_hint"] = "Налить +30 м³ в левый лоток (обеим моделям), +80 м³, открыть/закрыть верхнюю трубу, сбросить оба до исходного."
	ctx["camera_pos"] = Vector3(18.0, 50.0, 38.0)
	ctx["camera_target"] = Vector3(18.0, 2.0, 0.0)
	return ctx

# --- Scenario 3: Multi-level cave (40% fill, dry air above, separate water body above slab, dry adit) ---

static func _build_s2_multilevel_cave() -> Dictionary:
	var field = SdfField.new()
	field.base_solid = false
	_add_outer_visual_walls(field, -12.0, 12.0, -8.0, 8.0, 0.0, 14.0)
	# Rock ceiling slab (ledge plateau) over left half X in [-11, 0], Z [-7, 7]: y in [5.0, 7.0] (2 m thick).
	# Leave front opening Z in [5.0, 8.0] uncovered so camera sees into the cave mouth clearly.
	field.add_box(Vector3(-5.5, 6.0, -1.0), Vector3(11.0, 2.0, 12.0), false, "Свод-перекрытие (5..7 м)")
	# Support pillar on left.
	field.add_box(Vector3(-9.5, 2.5, -4.0), Vector3(2.0, 5.0, 2.0), false, "Колонна пещеры")

	# Upper pool rim on top of slab (complete perimeter!) so upper water sits in y in [7, 10] enclosed by rock.
	# Slab spans X [-11, 0], Z [-7, 5]; interior open water rectangle X [-10, -1], Z [-6, 4].
	field.add_box(Vector3(-10.5, 8.5, -1.0), Vector3(1.0, 3.0, 12.0), false, "Борт верхнего озера W")
	field.add_box(Vector3(-0.5, 8.5, -1.0), Vector3(1.0, 3.0, 12.0), false, "Борт верхнего озера E")
	field.add_box(Vector3(-5.5, 8.5, -6.5), Vector3(11.0, 3.0, 1.0), false, "Борт верхнего озера N")
	field.add_box(Vector3(-5.5, 8.5, 4.5), Vector3(11.0, 3.0, 1.0), false, "Борт верхнего озера S")

	# Pluggable vertical drain hole in slab (plug rock box enabled by default) at (-5, 6, 0) radius 1.1 m:
	# Use a vertical square plug filling a pre-carved shaft? Simpler: slab is solid box; subtract cylinder hole (initially disabled),
	# plus plug box (enabled) filling hole. Removing plug (disable) and enabling subtract cylinder opens hole.
	var hole_cut_id: int = field.add_cyl_y(Vector3(-5.0, 6.0, 0.0), 1.1, 4.0, true, "Скважина дренажа", false, true)
	# Plug solid cylinder matching hole (enabled initially -> blocks hole).
	var plug_id: int = field.add_cyl_y(Vector3(-5.0, 6.0, 0.0), 1.12, 4.0, false, "Пробка скважины", true)

	var grid_cfg := {"dx": 1.0, "origin_x": -12.0, "origin_z": -8.0, "nx": 24, "nz": 16, "y_min": 0.0, "y_max": 13.5, "min_hole_area": 0.05}
	var ctx := _base_ctx(2, field, grid_cfg, {"tick_dt": 0.1}, 0.4)
	var sim = ctx["sim"]

	# Lower cave: filled to 2.0 m (40% of its 5.0 m ceiling height under overhang, also 33% of 6 m local space — report precise fraction relative to 5 m ceiling).
	# Fill ONLY the lower free intervals (those with bot < 4.5) across whole domain to level 2.0 m so lower cave fills and any other low pocket gets water.
	var lower_box := AABB(Vector3(-12.0, 0.0, -8.0), Vector3(24.0, 4.8, 16.0))
	sim.set_level_in_box(lower_box, 2.0)
	# Upper pool on plateau: box X [-10, -1], Z [-6, 4], Y [7, 11]; fill to level 9.0 m (independent higher water body!).
	var upper_box := AABB(Vector3(-10.0, 7.0, -6.0), Vector3(9.0, 4.0, 10.0))
	sim.set_level_in_box(upper_box, 9.0)
	sim.reset_ledger_baseline()

	var fl = ctx["floaters"]
	fl.add_body(Vector3(-6.0, 2.5, 1.5), Vector3(0.45, 0.3, 0.45), 420.0, "Бочка нижнего зала", Color(0.2, 0.65, 0.95))
	fl.add_body(Vector3(-7.0, 9.5, -1.5), Vector3(0.45, 0.3, 0.45), 420.0, "Бочка верхнего озера", Color(0.98, 0.42, 0.22))
	# Dry cave floor marker body (on dry ledge in lower cave at y=3.6? Put on dry rock floor above water at x=2..8 outside cave — leave on shore).
	fl.add_body(Vector3(5.0, 2.5, 2.0), Vector3(0.4, 0.3, 0.4), 600.0, "Поплавок открытой части", Color(0.35, 0.85, 0.4))

	ctx["description"] = "Нижняя пещера под каменным сводом (5 м) заполнена на 40% (зеркало 2.0 м): над водой сухой воздух до 5.0 м. Над тем же сводом на плите стоит независимое верхнее озеро (уровень 9.0 м). Проверка главной ошибки IWS: точка в сухом воздухе нижней пещеры (например y=3.8 м) НЕ считается водой от верхнего озера. «Открыть скважину» вынимает пробку в своде — верхнее озеро сливается через отверстие в нижнее."
	ctx["controls_hint"] = "Кнопка «Открыть/закрыть скважину»; налить в верхнее озеро +20 м³; слить нижний зал до 1.2 м."
	ctx["camera_pos"] = Vector3(13.0, 34.0, 23.0)
	ctx["camera_target"] = Vector3(-2.5, 4.8, -0.5)
	ctx["meta"] = {
		"lower_box": lower_box,
		"upper_box": upper_box,
		"dry_air_point_lower_cave": Vector3(-5.0, 3.8, 1.6), # inside dry air of lower interval under slab, NOT at plug hole XZ
		"lower_water_point": Vector3(-5.0, 1.0, 1.6),
		"upper_water_point": Vector3(-7.5, 8.0, -2.5),
		"hole_cut_prim": hole_cut_id,
		"plug_prim": plug_id,
		"drain_open": false,
	}
	return ctx

# --- Scenario 4: Dam with sluice gate, breach and weir overflow ---

static func _build_s3_dam_breach() -> Dictionary:
	var field = SdfField.new()
	field.base_solid = false
	_add_outer_visual_walls(field, -16.0, 16.0, -8.0, 8.0, 0.0, 11.0)
	# Dam along X in [-1, 1] (2 m thick), Z [-8, -3] and [3, 8], crest y = 9.0 m.
	field.add_box(Vector3(0.0, 4.5, -5.5), Vector3(2.0, 9.0, 5.0), false, "Плотина N")
	field.add_box(Vector3(0.0, 4.5, 5.5), Vector3(2.0, 9.0, 5.0), false, "Плотина S")
	# Sill in gate opening: y [0, 1.0], Z [-3, 3].
	field.add_box(Vector3(0.0, 0.5, 0.0), Vector3(2.0, 1.0, 6.0), false, "Порог шлюза (1 м)")
	# Liftable gate plate (initially closed: from y=1 to y=9).
	var gate_plate_id: int = field.add_box(Vector3(0.0, 5.0, 0.0), Vector3(2.0, 8.0, 6.0), false, "Щит шлюза")
	# Breach charge (subtract sphere, initially disabled) at base of dam side gate edge.
	var breach_id: int = field.add_box(Vector3(0.0, 5.1, -5.0), Vector3(4.0, 10.2, 3.6), true, "Прорыв крыла плотины (SDF)", false, false)

	var grid_cfg := {"dx": 1.0, "origin_x": -16.0, "origin_z": -8.0, "nx": 32, "nz": 16, "y_min": 0.0, "y_max": 11.0}
	var ctx := _base_ctx(3, field, grid_cfg, {"tick_dt": 0.1}, 0.5)
	var sim = ctx["sim"]
	var up_box := AABB(Vector3(-16.0, 0.0, -8.0), Vector3(15.0, 11.0, 16.0))
	var dn_box := AABB(Vector3(1.0, 0.0, -8.0), Vector3(15.0, 11.0, 16.0))
	sim.set_level_in_box(up_box, 7.0)
	sim.reset_ledger_baseline()

	var fl = ctx["floaters"]
	for i in 6:
		var z := -4.5 + float(i) * 1.8
		fl.add_body(Vector3(-7.5 - float(i % 2) * 2.0, 7.5, z), Vector3(0.9, 0.22, 0.28), 380.0, "Бревно %d" % (i + 1), Color(0.82, 0.58, 0.3))

	ctx["description"] = "Верхнее водохранилище (уровень 7.0 м) отделено от сухого нижнего бассейна плотиной с гребнем 9.0 м и шлюзом (порог 1.0 м). Открытие щита увеличивает площадь сечения A_open и расход по закону Торричелли: верхний уровень падает, нижний наполняется, брёвна сносит потоком. «Прорыв плотины» взрывает отверстие в теле плотины (изменение SDF с сохранением всего объёма воды до миллилитра!). Налив выше 9 м вызывает перелив через гребень."
	ctx["controls_hint"] = "Шлюз 0 / 25 / 50 / 100% или ползунок; «Прорыв плотины»; налить выше гребня (9.6 м); слив нижнего."
	ctx["camera_pos"] = Vector3(-3.0, 35.0, 29.0)
	ctx["camera_target"] = Vector3(0.0, 1.5, 0.0)
	ctx["meta"] = {
		"up_box": up_box,
		"dn_box": dn_box,
		"probe_up": Vector3(-10.0, 1.0, -4.0),
		"probe_dn": Vector3(10.0, 0.5, -4.0),
		"gate_plate_prim": gate_plate_id,
		"breach_prim": breach_id,
		"gate_open_frac": 0.0,
		"breached": false,
		"sill_y": 1.0,
		"gate_top_y": 9.0,
	}
	return ctx

# --- Scenario 5: River with slope, current, FlowZone and PumpLink ---

static func _build_s4_river_current() -> Dictionary:
	var field = SdfField.new()
	field.base_solid = false
	# Channel floor strips descending in X: 10 strips of 8 m from x=-40 to +40.
	# floor_y(i) = 6.0 - i (from 6 m at x=-40 to -3 m at x=40).
	for i in 10:
		var x0 := -40.0 + float(i) * 8.0
		var fy := 6.0 - float(i)
		field.add_box(Vector3(x0 + 4.0, (fy - 6.0) * 0.5, 0.0), Vector3(8.0, fy + 6.0, 20.0), false, "Ложе реки %d" % i)
		# Banks Z [-10,-6] and [6,10] rising above local bed.
		field.add_box(Vector3(x0 + 4.0, fy + 1.5, -8.0), Vector3(8.0, 6.0, 4.0), false, "Берег N %d" % i)
		field.add_box(Vector3(x0 + 4.0, fy + 1.5, 8.0), Vector3(8.0, 6.0, 4.0), false, "Берег S %d" % i)
	# Narrow gorge walls at x in [-6, 6]: reduce channel width from 12 m to 6 m (Z [-3, 3]).
	field.add_box(Vector3(0.0, 4.0, -4.5), Vector3(10.0, 5.0, 3.0), false, "Стеснение N")
	field.add_box(Vector3(0.0, 4.0, 4.5), Vector3(10.0, 5.0, 3.0), false, "Стеснение S")
	# Rock island upstream around which river splits.
	field.add_sphere(Vector3(-16.0, 4.6, 0.0), 2.2, false, "Остров-риф")
	# Small weir with low crest at x in [20, 22] to create a drop / waterfall step.
	field.add_box(Vector3(21.0, 0.3, 0.0), Vector3(2.0, 5.4, 12.0), false, "Порог-водослив") # spans y up to 3.0 at x=21 where bed is 6-8 = -2 -> crest 3.0!

	# Outer visual bounding walls beyond domain X [-40, 40].
	field.add_box(Vector3(-41.0, 5.0, 0.0), Vector3(2.0, 20.0, 22.0), false, "Стена W")
	field.add_box(Vector3(41.0, 5.0, 0.0), Vector3(2.0, 20.0, 22.0), false, "Стена E")

	var grid_cfg := {"dx": 1.0, "origin_x": -40.0, "origin_z": -10.0, "nx": 80, "nz": 20, "y_min": -4.0, "y_max": 14.0}
	var ctx := _base_ctx(4, field, grid_cfg, {"tick_dt": 0.1}, 0.75)
	var sim = ctx["sim"]

	# Initial water in channel along slope: fill each of 10 strips to local bed + 2.0 m.
	for i in 10:
		var x0 := -40.0 + float(i) * 8.0
		var fy := 6.0 - float(i)
		# Only channel interior Z [-6, 6] (or Z [-3, 3] at gorge): fill up to bed + 2.2 m.
		var strip_box := AABB(Vector3(x0, -4.0, -6.0), Vector3(8.0, 14.0 + 4.0, 12.0))
		sim.set_level_in_box(strip_box, fy + 2.2)
	sim.reset_ledger_baseline()

	# Inflow source at upstream and outflow sink downstream with target level.
	sim.add_source(Vector3(-36.5, 9.0, 0.0), 2.5, -1e9, 5.0, "Родник в верховье (2.5 м³/с)")
	sim.add_sink(Vector3(37.5, -2.0, 0.0), 5.0, -1.8, "Сток вниз по течению")

	# Flow zone off by default; toggled by button.
	var zone_id: int = int(sim.add_flow_zone(AABB(Vector3(-30.0, -2.0, -6.0), Vector3(20.0, 12.0, 12.0)), Vector3(1.6, 0.0, 0.0), true, "Ускорение течения"))
	sim.flow_zones[zone_id]["enabled"] = false

	# Pump off by default: pumps downstream water back up to upstream reservoir.
	var pump_id: int = int(sim.add_pump(Vector3(32.0, -2.5, 0.0), Vector3(-33.0, 7.5, 0.0), 1.5, "Насосная перекачка вверх"))
	sim.pumps[pump_id]["enabled"] = false

	var fl = ctx["floaters"]
	for i in 8:
		var x: float = -28.0 + float(i) * 4.5
		var bed_y: float = 6.0 - floor((x + 40.0) / 8.0)
		fl.add_body(Vector3(x, bed_y + 2.0, -2.5 + float(i % 3) * 2.5), Vector3(0.55, 0.22, 0.25), 360.0, "Плотик %d" % (i + 1), Color(0.95, 0.65 + 0.03 * i, 0.2))

	ctx["description"] = "Уклонное русло реки (уклон ~1 м на 8 м пути) с порогом-водосливом и стеснением русла. Верховье подпитывается источником 2.5 м³/с, вода бежит вниз по уклону, образуя течение и несёт плотики. Включайте зоны направленного потока (FlowZone), боковой сгон и насосную перекачку воды из низа обратно вверх (с сохранением суммарного объёма)."
	ctx["controls_hint"] = "Течение FlowZone (ускорение), боковой снос FlowZone, насос в верховье, пауза источника, добавить плотики."
	ctx["camera_pos"] = Vector3(-2.0, 56.0, 50.0)
	ctx["camera_target"] = Vector3(0.0, 1.0, 0.0)
	ctx["meta"] = {
		"pump_id": pump_id,
		"flow_zone_id": zone_id,
		"side_zone_created": false,
		"side_zone_id": -1,
		"probe_upstream": Vector3(-32.0, 7.0, 0.0),
		"probe_mid": Vector3(0.0, 3.0, 0.0),
		"probe_down": Vector3(32.0, -2.0, 0.0),
	}
	return ctx

# --- Scenario 6: Large scale volume, sleep and balance benchmark ---

static func _build_s5_large_scale() -> Dictionary:
	var field = SdfField.new()
	field.base_solid = false
	# Large reservoir 160 m x 120 m, dx = 1.0 m -> 160 x 120 = 19,200 columns!
	_add_outer_visual_walls(field, -100.0, 100.0, -60.0, 60.0, 0.0, 20.0)
	# Winding causeway ridges dividing lake into lobes with gaps and rock mounds.
	# Ridge 1 along Z at x in [-22, -20], with 3 culvert gaps left open between rock blocks:
	# Segments in Z: [-60,-40], [-34,-8], [-2, 26], [32, 60] (gaps 6 m wide between them).
	var z_segs := [[-60.0, -40.0], [-34.0, 60.0]]
	for i in z_segs.size():
		var zs: float = z_segs[i][0]
		var ze: float = z_segs[i][1]
		field.add_box(Vector3(-21.0, 4.5, (zs + ze) * 0.5), Vector3(2.0, 9.0, ze - zs), false, "Коса-1 сегмент %d" % i)
	# Ridge 2 along X at z in [-2, 0] on eastern side x [20, 80] with 2 gaps:
	var x_segs := [[20.0, 36.0], [44.0, 58.0], [66.0, 80.0]]
	for i in x_segs.size():
		var xs: float = x_segs[i][0]
		var xe: float = x_segs[i][1]
		field.add_box(Vector3((xs + xe) * 0.5, 4.0, -1.0), Vector3(xe - xs, 8.0, 2.0), false, "Коса-2 сегмент %d" % i)
	# Rock pillars / boulders in basin for geometry variety.
	for p in [Vector3(-45, 3, -25), Vector3(-50, 2.5, 22), Vector3(10, 2, 30), Vector3(48, 4, -30), Vector3(35, 2, 38)]:
		field.add_sphere(p, 4.5, false, "Гряда")

	# Add controlled gate plug into causeway gap BEFORE first topology build (build topology once!).
	var gate_id: int = field.add_box(Vector3(-21.0, 4.5, -37.0), Vector3(2.0, 9.0, 6.0), false, "Шлюзовой затвор большой косы")

	var grid_cfg := {"dx": 1.0, "origin_x": -100.0, "origin_z": -60.0, "nx": 200, "nz": 120, "y_min": 0.0, "y_max": 18.0,
		"probe_step": 0.5, "k_area": 2, "max_band_h": 0.6, "min_bands": 6, "max_bands": 20}
	var ctx := _base_ctx(5, field, grid_cfg, {"tick_dt": 0.1, "sleep_ticks": 15}, 2.0)
	var sim = ctx["sim"]

	var west_lobe := AABB(Vector3(-100.0, 0.0, -60.0), Vector3(77.0, 8.0, 120.0))
	sim.set_level_in_box(west_lobe, 4.2)
	sim.reset_ledger_baseline()

	var fl = ctx["floaters"]
	for i in 6:
		fl.add_body(Vector3(-60.0 + float(i) * 5.0, 5.5, -20.0 + float(i % 3) * 12.0), Vector3(0.8, 0.35, 0.8), 500.0, "Платформа %d" % (i + 1), Color(0.9, 0.72, 0.25))

	ctx["description"] = "Крупный бассейн 200×120 м (24 000 колонок на сетке 1 м, каменные косы и валуны) — западное водохранилище объёмом около 38 000 м³ (~38 млн литров) отделено косой с затвором, восточная часть сухая. В покое все мокрые слоты засыпают (сон): шаг стремится к долям миллисекунды. Мгновенный налив объёма через гипсометрию выставляет точный уровень без перебора вокселей. Открытие затвора перестраивает геометрию с сохранением объёма до 1 мл."
	ctx["controls_hint"] = "Налить +5 000 м³ мгновенно, задать уровень 5.5 м, открыть/закрыть шлюз косы, прогон 300 тиков с замером (мс/тик), режим сна."
	ctx["camera_pos"] = Vector3(-18.0, 195.0, 130.0)
	ctx["camera_target"] = Vector3(-12.0, 0.0, 0.0)
	ctx["meta"] = {
		"west_lobe": west_lobe,
		"gate_prim": gate_id,
		"gate_open": false,
		"last_bench": {},
		"last_fill_ms": 0.0,
	}
	return ctx

# --- Unified interactive/test actions by name ---

static func apply_action(ctx: Dictionary, action: String) -> String:
	var sim = ctx["sim"]
	var meta: Dictionary = ctx["meta"]
	match action:
		"reset":
			return "RESET"
		# --- Scenario 0 ---
		"level_3m":
			return str(sim.set_level_in_box(meta["west_box"], 3.0))
		"level_overflow_5_5m":
			var r: Dictionary = sim.set_level_in_box(meta["west_box"], 5.5)
			return "Задан уровень 5.5 м (выше перемычки 4 м): идёт перелив в правый бассейн"
		"pour_20m3":
			sim.pour_volume_in_box(meta["west_box"], 20.0)
			return "Долито 20 м³ в левый бассейн"
		"pour_80m3":
			sim.pour_volume_in_box(meta["west_box"], 80.0)
			return "Долито 80 м³ в левый бассейн"
		"drain_20m3":
			sim.drain_volume_in_box(meta["west_box"], 20.0)
			return "Слито 20 м³ из левого бассейна"
		"source_toggle_s0":
			# Toggle automatic source with target level 5.5 m.
			if sim.sources.is_empty():
				sim.add_source(meta["source_pos"], 3.0, 5.5, 4.0, "Источник 3 м³/с (автостоп 5.5 м)")
				return "Источник включён: 3 м³/с, автостоп на 5.5 м (выше гребня 4 м)"
			else:
				var s: Dictionary = sim.sources[0]
				s["enabled"] = not bool(s["enabled"])
				return "Источник: " + ("включён" if s["enabled"] else "выключен")
		"drain_east_toggle":
			# Sink in East basin up to 0.3 m drain.
			sim.add_sink(Vector3(6.0, 1.0, 0.0), 4.0, 0.0, "Насос откачки правого бассейна")
			return "Включён слив правого бассейна (4 м³/с)"
		# --- Scenario 1 (U-tube + CA) ---
		"pour_u_30":
			# Pour equal volume into left shaft of interval model AND CA left shaft.
			sim.pour_volume_in_box(meta["left_shaft_box"], 30.0)
			ctx["ca"].add_volume_in_box(meta["ca_left_box"], 30.0)
			return "В левый лоток ОБЕИХ моделей добавлено 30 м³ (сравнивайте скорость выравнивания правого лотка!)"
		"pour_u_80":
			sim.pour_volume_in_box(meta["left_shaft_box"], 80.0)
			ctx["ca"].add_volume_in_box(meta["ca_left_box"], 80.0)
			return "В левый лоток обеих моделей добавлено 80 м³"
		"pipe_plug_toggle":
			var open_now: bool = not bool(meta["plug_open"])
			meta["plug_open"] = open_now
			field_set_enabled(ctx, int(meta["plug_prim"]), not open_now)
			rebuild_context_geometry(ctx, true)
			return "Верхняя труба в арке (4.8–6.4 м): " + ("ОТКРЫТА" if open_now else "ЗАКРЫТА")
		"ca_reset_equal":
			var lvl: float = 4.0
			sim.clear_controllers()
			for s in sim.slot_count():
				sim.vol_ml[s] = 0
			sim.set_level_in_box(meta["left_shaft_box"], lvl)
			sim.reset_ledger_baseline()
			var ca = ctx["ca"]
			for i in ca.vol_m3.size():
				ca.vol_m3[i] = 0.0
			ca.fill_box_m3(AABB(Vector3(27.0, 0.0, -8.0), Vector3(6.0, 4.0, 16.0)), sim.total_volume_ml() * 1e-6)
			return "Оба стенда сброшены: левая чаша на 4.0 м, равный объём"
		# --- Scenario 2 (multi-level cave) ---
		"drain_plug_toggle":
			var open_d: bool = not bool(meta["drain_open"])
			meta["drain_open"] = open_d
			field_set_enabled(ctx, int(meta["plug_prim"]), not open_d)
			field_set_enabled(ctx, int(meta["hole_cut_prim"]), open_d)
			rebuild_context_geometry(ctx, true)
			return "Скважина в своде: " + ("ОТКРЫТА — верхнее озеро сливается в нижний зал" if open_d else "ЗАКРЫТА пробкой — ярусы изолированы")
		"pour_upper_20":
			sim.pour_volume_in_box(meta["upper_box"], 20.0)
			return "Долито 20 м³ в ВЕРХНЕЕ озеро (нижний зал не меняется при закрытой скважине)"
		"lower_level_1_2":
			sim.set_level_in_box(meta["lower_box"], 1.2)
			return "Нижний зал откачан до уровня 1.2 м"
		# --- Scenario 3 (dam) ---
		"gate_0", "gate_25", "gate_50", "gate_100":
			var frac := 0.0
			if action == "gate_25": frac = 0.25
			elif action == "gate_50": frac = 0.5
			elif action == "gate_100": frac = 1.0
			set_dam_gate_fraction(ctx, frac)
			return "Шлюз открыт на %.0f%% (высота проёма %.2f м)" % [frac * 100.0, frac * 8.0]
		"breach_dam":
			if not bool(meta["breached"]):
				meta["breached"] = true
				field_set_enabled(ctx, int(meta["breach_prim"]), true)
				rebuild_context_geometry(ctx, true)
				return "ПЛОТИНА ПРОРВАНА! Брешь в SDF вскрыта; объём воды перераспределён с сохранением массы."
			return "Плотина уже прорвана"
		"pour_above_crest":
			sim.set_level_in_box(meta["up_box"], 9.6)
			return "Верхний бьеф поднят до 9.6 м (выше гребня 9 м) — идёт перелив через гребень плотины"
		"drain_lower":
			sim.set_level_in_box(meta["dn_box"], 0.0)
			return "Нижний бассейн откачан до сухого"
		# --- Scenario 4 (river) ---
		"boost_flow_toggle":
			var z: Dictionary = sim.flow_zones[int(meta["flow_zone_id"])]
			z["enabled"] = not bool(z["enabled"])
			return "Зона ускорения течения (FlowZone): " + ("ВКЛЮЧЕНА" if z["enabled"] else "выключена")
		"side_flow_toggle":
			if not bool(meta["side_zone_created"]):
				var idz: int = sim.add_flow_zone(AABB(Vector3(8.0, -3.0, -6.0), Vector3(18.0, 12.0, 12.0)), Vector3(0.6, 0.0, 2.2), true, "Боковой сгон течения")
				sim.flow_zones[idz]["enabled"] = false
				meta["side_zone_id"] = idz
				meta["side_zone_created"] = true
			var sz: Dictionary = sim.flow_zones[int(meta["side_zone_id"])]
			sz["enabled"] = not bool(sz["enabled"])
			return "Боковой сгон потока к берегу Z+: " + ("ВКЛЮЧЁН (сносит плотики вбок)" if sz["enabled"] else "выключен")
		"pump_river_toggle":
			var p: Dictionary = sim.pumps[int(meta["pump_id"])]
			p["enabled"] = not bool(p["enabled"])
			return "Насос перекачки из низовьев в верховье: " + ("ВКЛЮЧЁН" if p["enabled"] else "выключен")
		"source_river_toggle":
			if not sim.sources.is_empty():
				var rs: Dictionary = sim.sources[0]
				rs["enabled"] = not bool(rs["enabled"])
				return "Источник в верховье: " + ("включён" if rs["enabled"] else "пауза")
		"add_floaters_river":
			var fl = ctx["floaters"]
			for i in 4:
				var x := -34.0 + float(i) * 3.0
				fl.add_body(Vector3(x, 9.0, -2.0 + float(i) * 1.5), Vector3(0.5, 0.22, 0.24), 380.0, "Новый плотик", Color(0.4, 0.85, 0.95))
			return "Добавлено 4 плотика в верховье"
		# --- Scenario 5 (large scale) ---
		"large_add_5000":
			var tf := Time.get_ticks_usec()
			sim.pour_volume_in_box(meta["west_lobe"], 5000.0)
			meta["last_fill_ms"] = float(Time.get_ticks_usec() - tf) * 0.001
			return "Мгновенно налито +5 000 м³ через гипсометрию за %.1f мс" % float(meta["last_fill_ms"])
		"large_level_5_5":
			var tf2 := Time.get_ticks_usec()
			sim.set_level_in_box(meta["west_lobe"], 5.5)
			meta["last_fill_ms"] = float(Time.get_ticks_usec() - tf2) * 0.001
			return "Уровень западного лепестка задан 5.5 м за %.1f мс" % float(meta["last_fill_ms"])
		"large_gate_toggle":
			var go: bool = not bool(meta["gate_open"])
			meta["gate_open"] = go
			field_set_enabled(ctx, int(meta["gate_prim"]), not go)
			rebuild_context_geometry(ctx, true)
			return "Шлюзовой затвор на большой косе: " + ("ОТКРЫТ — вода перетекает в соседний лепесток" if go else "ЗАКРЫТ")
		"large_bench_300":
			meta["last_bench"] = run_benchmark(sim, 300)
			var b: Dictionary = meta["last_bench"]
			return "Прогон 300 тиков: среднее %.2f мс/тик, макс %.2f мс, активных сейчас %d, спящих мокрых %d, ошибка объёма %d мл" % [
				b["mean_ms"], b["max_ms"], sim.active_list.size(), sim.count_sleeping_wet(), sim.balance_error_ml()]
	return "Неизвестное действие: " + action

static func field_set_enabled(ctx: Dictionary, prim_id: int, enabled: bool) -> void:
	ctx["field"].set_enabled(prim_id, enabled)

static func set_dam_gate_fraction(ctx: Dictionary, frac: float) -> void:
	var meta: Dictionary = ctx["meta"]
	var f := clampf(frac, 0.0, 1.0)
	meta["gate_open_frac"] = f
	var sill: float = float(meta["sill_y"])
	var top: float = float(meta["gate_top_y"])
	# Opening spans from sill up to opening_top = sill + f*(top - sill); gate plate covers [opening_top, top] (or disabled at 100%).
	var opening_top := sill + f * (top - sill)
	var plate_h := top - opening_top
	var prim: int = int(meta["gate_plate_prim"])
	if plate_h <= 0.01:
		field_set_enabled(ctx, prim, false)
	else:
		field_set_enabled(ctx, prim, true)
		ctx["field"].update_box(prim, Vector3(0.0, (opening_top + top) * 0.5, 0.0), Vector3(2.0, plate_h, 6.0))
	rebuild_context_geometry(ctx, true)

static func run_benchmark(sim, ticks: int) -> Dictionary:
	var times := PackedFloat64Array()
	times.resize(ticks)
	var total_m0: int = sim.total_volume_ml()
	var mean := 0.0
	var mx := 0.0
	for i in ticks:
		sim.step()
		var ms := float(sim.last_tick_ms)
		times[i] = ms
		mean += ms
		mx = maxf(mx, ms)
	mean /= float(maxi(1, ticks))
	var sorted := times.duplicate()
	sorted.sort()
	var p95 := sorted[clampi(int(float(ticks) * 0.95), 0, ticks - 1)]
	return {
		"ticks": ticks,
		"mean_ms": mean,
		"max_ms": mx,
		"p95_ms": p95,
		"slots": sim.slot_count(),
		"edges": sim.edge_count(),
		"active_slots_end": sim.active_list.size(),
		"wet_slots_end": sim.count_wet_slots(),
		"sleeping_wet_end": sim.count_sleeping_wet(),
		"volume_m3_start": float(total_m0) * 1e-6,
		"volume_m3_end": sim.ledger_total_m3(),
		"balance_error_ml": sim.balance_error_ml(),
	}

# HUD text lines specific to scenario.
static func scenario_status_lines(ctx: Dictionary) -> PackedStringArray:
	var sim = ctx["sim"]
	var lines := PackedStringArray()
	match int(ctx["id"]):
		0:
			var wl: float = sim.surface_level_in_column(ctx["meta"]["probe_left"])
			var wr: float = sim.surface_level_in_column(ctx["meta"]["probe_right"])
			lines.append("Уровень слева: %.3f м · справа: %.3f м (гребень 4.00 м)" % [wl, wr])
			lines.append("Доля заполнения чаши слева: ~%.1f%% от глубины до гребня" % (clampf(wl / 4.0, 0.0, 2.0) * 100.0))
		1:
			var wl: float = sim.surface_level_in_column(ctx["meta"]["left_point"])
			var wr: float = sim.surface_level_in_column(ctx["meta"]["right_point"])
			lines.append("НАШ СОЛВЕР (слева в кадре): лев. %.3f м | прав. %.3f м | Δ = %.3f м" % [wl, wr, absf(wl - wr)])
			var ca = ctx["ca"]
			var cl: float = ca.column_fill_depth_m(26.0, 0.0) # depth from trough bottom y=0
			var cr: float = ca.column_fill_depth_m(46.0, 0.0)
			lines.append("3D КЛЕТОЧНЫЙ АВТОМАТ (справа): лев. %.3f м | прав. %.3f м | Δ = %.3f м" % [cl, cr, absf(cl - cr)])
			lines.append("Объём наш %.2f м³ (баланс %d мл) · объём CA %.2f м³ · активные ячейки CA %d" % [
				sim.ledger_total_m3(), sim.balance_error_ml(), ca.total_volume_m3(), ca.active_idx.size()])
			lines.append("Верхняя труба: " + ("открыта" if ctx["meta"]["plug_open"] else "закрыта пробкой"))
		2:
			var ll: float = sim.surface_level_in_column(Vector3(-4.0, 1.0, 1.8))
			var ul: float = sim.surface_level_in_column(Vector3(-8.0, 8.0, -2.0))
			var dryp: Vector3 = ctx["meta"]["dry_air_point_lower_cave"]
			var sw: Dictionary = sim.sample_water(dryp)
			lines.append("Нижний зал: зеркало %.3f м (доля от 5 м свода: %.1f%%) · сухой воздух над водой: %.2f м" % [ll, ll / 5.0 * 100.0, 5.0 - ll])
			lines.append("Верхнее озеро на плите: уровень %.3f м (независимый ярус)" % ul)
			lines.append("Точка в сухом воздухе нижней пещеры (y=%.1f под верхним озером): in_water=%s (проверка бага IWS!)" % [dryp.y, str(sw["in_water"])])
			lines.append("Скважина в своде: " + ("открыта" if ctx["meta"]["drain_open"] else "закрыта пробкой"))
		3:
			var u: float = sim.surface_level_in_column(ctx["meta"]["probe_up"])
			var d: float = sim.surface_level_in_column(ctx["meta"]["probe_dn"])
			lines.append("Верхний бьеф: %.3f м · нижний бассейн: %.3f м" % [u, d])
			lines.append("Шлюз открыт: %.0f%% · прорыв плотины: %s" % [float(ctx["meta"]["gate_open_frac"]) * 100.0, "ДА (брешь в SDF)" if ctx["meta"]["breached"] else "нет"])
			if not sim.pumps.is_empty():
				pass
		4:
			lines.append("Уровни: верховье %.2f м · середина %.2f м · низовье %.2f м" % [
				sim.surface_level_in_column(ctx["meta"]["probe_upstream"]),
				sim.surface_level_in_column(ctx["meta"]["probe_mid"]),
				sim.surface_level_in_column(ctx["meta"]["probe_down"])])
			lines.append("Перекачано насосом суммарно: %.2f м³ (поток %.2f м³/с)" % [
				float(sim.pumps[int(ctx["meta"]["pump_id"])]["moved_ml"]) * 1e-6,
				float(sim.pumps[int(ctx["meta"]["pump_id"])]["last_q_m3s"])])
		5:
			var meta: Dictionary = ctx["meta"]
			lines.append("Сетка: %d колонок, %d слотов-интервалов, %d рёбер связей" % [sim.grid.nx * sim.grid.nz, sim.slot_count(), sim.edge_count()])
			lines.append("Общий объём воды: %.1f м³ (%.1f млн литров)" % [sim.ledger_total_m3(), sim.ledger_total_m3() * 0.001])
			if not meta["last_bench"].is_empty():
				var b: Dictionary = meta["last_bench"]
				lines.append("Бенчмарк 300 тиков: среднее %.3f мс/тик, p95 %.3f мс, макс %.3f мс" % [b["mean_ms"], b["p95_ms"], b["max_ms"]])
			lines.append("Затвор косы: " + ("открыт" if meta["gate_open"] else "закрыт"))
	return lines


# Button/action catalog per scenario (used by lab UI buttons and screenshot capture).
static func scenario_actions(index: int) -> Array:
	match index:
		0:
			return [
				{"id": "level_3m", "label": "Задать уровень слева 3.0 м"},
				{"id": "pour_20m3", "label": "Долить +20 м³ (точный объём)"},
				{"id": "pour_80m3", "label": "Долить +80 м³"},
				{"id": "level_overflow_5_5m", "label": "Уровень 5.5 м → перелив через порог!"},
				{"id": "source_toggle_s0", "label": "Вкл/выкл источник 3 м³/с (автостоп 5.5 м)"},
				{"id": "drain_20m3", "label": "Слить 20 м³ слева"},
				{"id": "drain_east_toggle", "label": "Откачать правый бассейн (насос)"},
			]
		1:
			return [
				{"id": "pour_u_30", "label": "Налить +30 м³ в левый лоток ОБОИХ моделей"},
				{"id": "pour_u_80", "label": "Налить +80 м³ в левый лоток ОБОИХ моделей"},
				{"id": "pipe_plug_toggle", "label": "Верхняя труба в арке: открыть/закрыть пробку"},
				{"id": "ca_reset_equal", "label": "Сбросить оба стенда (4 м слева)"},
			]
		2:
			return [
				{"id": "drain_plug_toggle", "label": "Скважина в своде: открыть/закрыть дренаж"},
				{"id": "pour_upper_20", "label": "Долить +20 м³ в ВЕРХНЕЕ озеро"},
				{"id": "lower_level_1_2", "label": "Откачать нижний зал до уровня 1.2 м"},
			]
		3:
			return [
				{"id": "gate_0", "label": "Шлюз закрыт (0%)"},
				{"id": "gate_25", "label": "Шлюз 25%"},
				{"id": "gate_50", "label": "Шлюз 50%"},
				{"id": "gate_100", "label": "Шлюз 100% (полный ход)"},
				{"id": "breach_dam", "label": "💥 ПРОРЫВ ПЛОТИНЫ (изменение SDF)"},
				{"id": "pour_above_crest", "label": "Верхний уровень 9.6 м → перелив гребня"},
				{"id": "drain_lower", "label": "Откачать нижний бассейн"},
			]
		4:
			return [
				{"id": "boost_flow_toggle", "label": "Зона ускорения течения FlowZone"},
				{"id": "side_flow_toggle", "label": "Боковой сгон потока FlowZone"},
				{"id": "pump_river_toggle", "label": "Насос: перекачка из низа вверх"},
				{"id": "source_river_toggle", "label": "Пауза / пуск источника в верховье"},
				{"id": "add_floaters_river", "label": "Добавить 4 плотика в верховье"},
			]
		5:
			return [
				{"id": "large_add_5000", "label": "Мгновенно налить +5 000 м³ (гипсометрия)"},
				{"id": "large_level_5_5", "label": "Задать уровень западной чаши 5.5 м"},
				{"id": "large_gate_toggle", "label": "Затвор на косе: открыть / закрыть"},
				{"id": "large_bench_300", "label": "Бенчмарк 300 тиков с замером"},
			]
	return []


static func demo_actions(index: int) -> Array:
	match index:
		0:
			return ["pour_20m3", "level_overflow_5_5m", "source_toggle_s0", "drain_20m3"]
		1:
			return ["pour_u_30", "pipe_plug_toggle", "pour_u_80", "ca_reset_equal"]
		2:
			return ["pour_upper_20", "drain_plug_toggle"]
		3:
			return ["gate_25", "gate_50", "pour_above_crest", "breach_dam"]
		4:
			return ["boost_flow_toggle", "side_flow_toggle", "pump_river_toggle", "add_floaters_river"]
		5:
			return ["large_gate_toggle", "large_add_5000", "large_level_5_5"]
	return []
