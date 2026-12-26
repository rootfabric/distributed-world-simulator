extends Node3D
## One rendered vehicle. The predicted state is never overwritten by an old
## echo. A passenger elsewhere on the network uses a separate delayed timeline.
const Rig = preload("earth_kart.gd")
const BUFFER_MS := 100
const NOTES := {"park":"Остановите багги и проверьте наличие кресла","owner":"Управляет другой игрок","taken":"Кресло занято",
	"blocked":"Нет места для выхода","unavailable":"Багги недоступен",
	"far":"Подойдите к багги","stale":"Управление уже передано"}
var pool
var impact_id := 0
var impact_wall_us := 0
var replay_us := 0
var collision_us := 0
var prior := {}
var app
var net
var rig := Rig.new()
var camera := Camera3D.new()
var hud := Label.new()
var serial := 0
var m3_epoch := 0
var epoch := 0
var ack := 0
var seq := 0
var driver := ""
var passenger := ""
var deck_local := {}
var _sample_frame := -1
var _deck_sample_ms := 0
var riding := false
var companion
var companion_saved := Transform3D.IDENTITY
var seat_error := -1.0
var seat_peak_error := -1.0
var seat_frames := 0
var mine := false
var held := {}
var history := []
var frames := []
var clock_offset := 0
var shown := Rig.START.duplicate()
var confirmed := {}
var previous_camera := false
var cabin := false
var rider
var saved := Transform3D.IDENTITY
var retry := 0
var inbox := []
var outbox := []
var notice := ""
var until := 0
var delay := OS.get_environment("DWS_KART_DELAY").to_int()
var loss := OS.get_environment("DWS_KART_DROP").to_int()
var sent := 0
var dropped := 0
var rebases := 0
var key_time := -1
var first_local := -1
var first_ack := -1
var first_visual := -1
var max_step := 0.0
var last_frame_time := 0
var max_gap := 0
var inputs_at_start := 0


func _enter_tree() -> void:
	Rig.Movement.earth_vehicles[self] = true


func _exit_tree() -> void:
	if RenderingServer.frame_pre_draw.is_connected(_measure_seat):
		RenderingServer.frame_pre_draw.disconnect(_measure_seat)
	_clear_rider()
	_clear_companion()
	Rig.Movement.earth_vehicles.erase(self)


func append_walking_boxes(query: AABB, boxes: Array[AABB], actor: String) -> int:
	if serial and (actor.is_empty() or actor not in [driver,passenger]):
		return rig.append_walking_boxes(shown, query, boxes, true)
	return boxes.size()


func start(world,client) -> void:
	app = world
	net = client
	add_child(rig)
	add_child(camera)
	camera.near = .05
	camera.far = 4500
	camera.current = false
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	process_priority = 50
	set_notify_transform(true)
	RenderingServer.frame_pre_draw.connect(_measure_seat)
	var ui := CanvasLayer.new()
	ui.layer = 95
	add_child(ui)
	ui.add_child(hud)
	hud.position = Vector2(22,139)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_theme_font_size_override("font_size",18)
	hud.add_theme_color_override("font_color",Color("95ffdf"))
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color("0e202eeb")
	bg.set_corner_radius_all(8)
	bg.set_content_margin_all(10)
	hud.add_theme_stylebox_override("normal",bg)
	bind(client)


func bind(client) -> void:
	if net!=client:
		if is_instance_valid(net) and net.vehicle_packet.is_connected(_receive):
			net.vehicle_packet.disconnect(_receive)
		_change("",0)
		serial = 0
		deck_local.clear()
		inbox.clear()
	net = client
	if not net.vehicle_packet.is_connected(_receive):
		net.vehicle_packet.connect(_receive)
	net.send_vehicle("KART_SYNC",{"vehicle":rig.vehicle})


func has_driver(id: String) -> bool:
	return not id.is_empty() and id in [driver,passenger]


func _near() -> bool:
	var p: Dictionary = net.get_local_player_record().get("position",{})
	return rig.can_board(p,shown,false) or rig.can_board(p,shown,true)


func _aims_at_passenger() -> bool:
	if not rig.has_passenger_seat() or not is_inside_tree():
		return false
	var eye := get_viewport().get_camera_3d()
	if eye == null:
		return false
	var ray := (global_transform * Rig.pose(shown)).affine_inverse() * eye.global_transform
	var end := ray.origin - ray.basis.z * 12.0
	for part in rig.mounts.values():
		if part.kind == "seat":
			return AABB(part.at-part.size*.5,part.size).intersects_segment(ray.origin,end) != null
	return false


func _preferred_passenger() -> bool:
	var pos: Dictionary = net.get_local_player_record().get("position",{})
	return driver != "" or (rig.can_board(pos,shown,true) and (
		not rig.can_board(pos,shown,false) or _aims_at_passenger()))


func _enter_ready(extra: bool) -> bool:
	if extra and not rig.has_passenger_seat():
		_tell(NOTES.taken if driver != "" else "Установите пассажирское кресло")
	elif (passenger if extra else driver) != "":
		_tell(NOTES.taken)
	elif not rig.can_board(net.get_local_player_record().get("position",{}),shown,extra):
		_tell("Подойдите ближе к креслу")
	elif extra and (absf(shown.s) > .25 or absf(shown.side) > .25):
		_tell(NOTES.park)
	else:
		return true
	return false


func _request_enter(extra: bool) -> void:
	if _enter_ready(extra):
		net.send_vehicle("KART_ENTER",{"epoch":epoch,"vehicle":rig.vehicle,
			"seat":"passenger" if extra else "driver"})


func _tell(text: String) -> void:
	notice = text
	until = Time.get_ticks_msec()+1400


func key(event: InputEvent) -> bool:
	if not event is InputEventKey:
		return false
	var code: int = event.physical_keycode if event.physical_keycode else event.keycode
	if not event.pressed:
		held.erase(code)
		return false
	if code==KEY_E and (mine or _near()):
		if not event.echo:
			if mine:
				net.send_vehicle("KART_LEAVE",{"epoch":epoch,"vehicle":rig.vehicle})
			else:
				_request_enter(event.shift_pressed or _preferred_passenger())
		return true
	if not mine:
		return false
	if code in [KEY_C,KEY_V]:
		if not event.echo:
			cabin = not cabin
			app.char1_avatar_presentation.set_first_person_mode(cabin)
		return true
	if not riding and code in [KEY_W,KEY_S,KEY_A,KEY_D,KEY_SPACE]:
		if code in [KEY_W,KEY_S] and key_time<0:
			key_time = Time.get_ticks_usec()
			inputs_at_start = seq
		held[code] = true
	return code not in [KEY_ESCAPE,KEY_F1,KEY_QUOTELEFT]


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED and is_inside_tree():
		# The planet can rebase the range after _process, while the two
		# avatar hosts are top-level. Follow that same transform change.
		_anchor_occupants()
	if what==NOTIFICATION_APPLICATION_FOCUS_OUT:
		held.clear()


func _receive(p: Dictionary) -> void:
	if p.has("m3_epoch"):
		if p.m3_epoch < m3_epoch:
			return
		if p.m3_epoch > m3_epoch:
			m3_epoch = p.m3_epoch
			serial = 0
			inbox.clear()
	if p.has("fleet"):
		if p.fleet.size()!=2:
			return
		if p.type=="KART_FRAME":
			var x: Array = p.fleet[0 if rig.vehicle==Rig.ID else 1]
			if x.size() not in [13,14,15]:
				return
			var loose := []
			for part in x[10]:
				loose.append([part[0],[part[1]*.001,part[2]*.001,part[3]*.001],
					[part[4]*.001,part[5]*.001,part[6]*.001]])
			_receive({"type":p.type,"vehicle":rig.vehicle,"serial":x[0],"tick":x[1],"epoch":x[2],
				"seq":x[3],"driver":x[4],"region":x[5],"crossings":x[6],"motion":Rig.decode_motion(x[7]),
				"damage":x[8],"impact":x[9],"loose":loose,"rejects":x[11],"landed":x[12],"passenger":x[13] if x.size()>13 else "","deck":x[14] if x.size()>14 else {}})
			return
		var row = JSON.parse_string(p.fleet[0 if rig.vehicle==Rig.ID else 1])
		if row is Dictionary and row.get("vehicle")==rig.vehicle:
			row["type"] = p.type
			row["contact_us"] = p.contact_us
			_receive(row)
		return
	if p.get("vehicle")!=rig.vehicle:
		return
	if p.type=="KART_BASE" and p.damage>0:
		print("[kart] damage received ",p.serial," ",p.damage)
	if p.type=="KART_NOTE":
		_tell(NOTES.get(p.reason,p.reason))
	else:
		inbox.append([Time.get_ticks_msec()+delay,p])


func _clear_rider() -> void:
	if is_instance_valid(rider):
		rider.vehicle_pose = {}
		rider.top_level = false
		rider.transform = saved
	rider = null


func _clear_companion() -> void:
	if is_instance_valid(companion):
		companion.vehicle_pose = {}
		companion.top_level = false
		companion.transform = companion_saved
	companion = null


func _change(who: String,generation: int,guest := "") -> void:
	_clear_rider()
	_clear_companion()
	if mine:
		camera.current = false
		app.set_char1_camera_third_person(previous_camera)
	driver = who
	if passenger != guest:
		seat_peak_error = -1.0
		seat_frames = 0
	passenger = guest
	riding = guest != "" and guest == net.get_local_player_id()
	mine = riding or (who!="" and who==net.get_local_player_id())
	epoch = generation
	cabin = false
	held.clear()
	outbox.clear()
	history.clear()
	frames.clear()
	seq = 0
	ack = 0
	max_step = 0
	max_gap = 0
	last_frame_time = 0
	if mine:
		key_time = -1
		first_local = -1
		first_ack = -1
		first_visual = -1
		previous_camera = app._char1_third_person
		app._automation_movement_enabled = false
		app._submit_mvp_neutral_input()
		app.char1_avatar_presentation.set_first_person_mode(false)
		camera.current = true


func _apply(p: Dictionary,now: int) -> void:
	if p.serial<=serial or p.epoch<epoch or p.vehicle!=rig.vehicle:
		return
	# SNAPSHOT and RESYNC have independent delivery order. A frame
	# omitting a newly parked part cannot supersede its landing pose.
	var missed_landing: bool = p.has("impact") and p.landed>confirmed.get("landed",0)
	if (missed_landing or p.damage>rig.impacts.size() or p.get("impact",0)>impact_id) and not p.has("journal"):
		if now>retry:
			net.send_vehicle("KART_SYNC",{"vehicle":rig.vehicle})
			retry = now+600
		return
	if p.has("impact"):
		p["crash"] = confirmed.get("crash",{})
	var begin := Time.get_ticks_usec()
	var incoming := int(p.crash.get("id",0))
	var collision := incoming>impact_id
	var damaged: bool = p.damage>rig.impacts.size()
	while rig.impacts.size()<p.damage:
		var h: Dictionary = p.journal[rig.impacts.size()].duplicate()
		h.i = int(h.i)
		rig.fracture(h)
	rig.show_loose(p.loose)
	serial = int(p.serial)
	var change: bool = p.epoch!=epoch or p.driver!=driver
	var guest: String = p.get("passenger","")
	# A passenger change must never reset the driver's prediction or input sequence.
	if change or (guest != passenger and (riding or guest == net.get_local_player_id())):
		_change(p.driver,int(p.epoch),guest)
		rig.state = p.motion.duplicate()
		shown = p.motion.duplicate()
		seq = int(p.seq)
	elif guest != passenger:
		seat_peak_error = -1.0
		seat_frames = 0
		_clear_companion()
		passenger = guest
	ack = int(p.seq)
	confirmed = p
	deck_local.clear()
	for actor in p.get("deck",{}):
		var xyz: Array = p.deck[actor]
		if xyz.size() == 3 and not has_driver(actor):
			deck_local[actor] = Vector3(xyz[0],xyz[1],xyz[2])
	_deck_sample_ms = now
	if collision or damaged:
		frames.clear()
		impact_id = incoming
		collision_us = int(p.get("contact_us",0))
		shown = p.motion.duplicate()
		rig.state = p.motion.duplicate()
		if mine and not riding:
			while history and history.front().seq<=ack:
				history.pop_front()
			for item in history:
				rig.step(item.code)
				item.motion = rig.state.duplicate()
				item.rev = p.damage
			rebases += 1
		if collision:
			impact_wall_us = roundi(Time.get_unix_time_from_system()*1e6)
			_tell("Удар   %.1f кДж   •   %.1f м/с"%[p.crash.energy*.001,p.crash.closing])
		replay_us = Time.get_ticks_usec()-begin
	if mine and not riding:
		if key_time>=0 and first_ack<0 and ack>inputs_at_start and absf(p.motion.s)>.001:
			first_ack = Time.get_ticks_usec()-key_time
		while history and history.front().seq<=ack:
			var old: Dictionary = history.pop_front()
			if old.seq==ack and (absf(old.motion.x-p.motion.x)+absf(old.motion.z-p.motion.z)>0.0002 or absf(old.motion.s-p.motion.s)>.0002 or absf(old.motion.q-p.motion.q)>.01 or _ground_differs(old.motion,p.motion) or old.rev!=p.damage):
				rig.state = p.motion.duplicate()
				for item in history:
					rig.step(item.code)
					item.motion = rig.state.duplicate()
					item.rev = p.damage
				rebases += 1
	else:
		# Space poses by simulated driver time. A recovered six-tick gap
		# must not look like an instantaneous jump on the next packet.
		if frames and frames.back().seq==ack and frames.back().s==p.motion:
			return
		var stamp := roundi((ack if driver!="" else int(p.tick))*Rig.DT*1000.0)
		if not frames:
			clock_offset = now-stamp
		else:
			clock_offset += clampi(now-stamp-clock_offset,-3,3)
		frames.append({"time":stamp,"seq":ack,"s":p.motion})
		if frames.size()>15:
			frames.pop_front()


func _physics_process(_dt: float) -> void:
	var now := Time.get_ticks_msec()
	while inbox and inbox[0][0]<=now:
		_apply(inbox.pop_front()[1],now)
	if not mine:
		return
	if not net.get_local_player_record().get("connected",false):
		_change("",epoch)
		return
	if riding:
		return
	if not app.local_input_enabled or app._mvp_inventory_visible or app._mvp_spectator_enabled or (app.get("developer_console")!=null and app.developer_console.is_open()):
		held.clear()
	if not rig.grid_enabled:
		for key in [KEY_W,KEY_S,KEY_A,KEY_D]:
			held.erase(key)
	var gas := int(held.has(KEY_W))-int(held.has(KEY_S))
	var turn := int(held.has(KEY_A))-int(held.has(KEY_D))
	var code := Rig.STOP if held.has(KEY_SPACE) else gas+1+(turn+1)*3
	if history.size()<48:
		rig.step(code)
		seq += 1
		history.append({"seq":seq,"code":code,"motion":rig.state.duplicate(),"rev":rig.impacts.size()})
		if key_time>=0 and first_local<0 and absf(rig.state.s)>.001:
			first_local = Time.get_ticks_usec()-key_time
	if seq%3==0 or history.size()==48:
		sent += 1
		if loss>1 and sent%loss==0:
			dropped += 1
		else:
			var s := rig.state
			var codes := []
			for item in history:
				codes.append(item.code)
			outbox.append([now+delay,{"vehicle":rig.vehicle,"epoch":epoch,"seq":seq,"keys":codes,"pose":Rig.encode_motion(s,4)}])
	while outbox and outbox[0][0]<=now:
		net.send_vehicle("KART_DRIVE",outbox.pop_front()[1])


func _ground_differs(a: Dictionary,b: Dictionary) -> bool:
	for field in ["lift","pitch","bank","fall"]:
		if absf(a.get(field,0.0)-b.get(field,0.0))>.002:
			return true
	return false


# Render an unseated walker on the same timeline as the visible car.
# Do not overwrite movement history, view angles or the server's pose.
func deck_point(actor: String) -> Variant:
	if not deck_local.has(actor) or Time.get_ticks_msec()-_deck_sample_ms > 900:
		return null
	_sample(Time.get_ticks_msec())
	return Rig.pose(shown) * deck_local[actor]


func _sample(now: int) -> void:
	if _sample_frame == Engine.get_process_frames():
		return
	_sample_frame = Engine.get_process_frames()
	if mine and not riding:
		shown = rig.state.duplicate()
		return
	if not frames:
		return
	var t := now-BUFFER_MS-clock_offset
	while frames.size()>1 and frames[1].time<=t:
		frames.pop_front()
	var a: Dictionary = frames[0]
	shown = a.s.duplicate()
	if frames.size()>1:
		var b: Dictionary = frames[1]
		var weight := clampf(float(t-a.time)/maxi(1,b.time-a.time),0,1)
		Rig.Road.interpolate(shown,a.s,b.s,weight)
		for field in ["s","r","side","lift","pitch","bank","fall"]:
			shown[field] = lerpf(a.s.get(field,0.0),b.s.get(field,0.0),weight)
		for field in ["spin","h"]:
			shown[field] = lerp_angle(a.s[field],b.s[field],weight)
	elif driver!="":
		Rig.Road.move(shown,Rig.velocity(shown)*clampi(t-a.time,0,80)*.001)


func _anchor_occupants() -> void:
	if is_instance_valid(rider):
		var seat := Rig.pose(shown).translated_local(Rig.SEAT-Vector3.UP*.91)
		rider.global_transform = global_transform * seat.rotated_local(Vector3.UP,PI/2)
	if is_instance_valid(companion) and is_instance_valid(rig.mounted_view):
		var anchor := rig.passenger_seat().translated_local(Vector3.DOWN*.91)
		companion.global_transform = rig.mounted_view.global_transform * anchor.rotated_local(Vector3.UP,PI/2)


func _process(_dt: float) -> void:
	if not serial or not app._m3_attached:
		return
	var now := Time.get_ticks_msec()
	_sample(now)
	if mine and not riding and pool!=null:
		pool.limit_view(self,now)
	var at := Rig.pose(shown)
	if last_frame_time>0 and driver!="":
		max_step = maxf(max_step,Rig.Road.distance(shown,prior))
		max_gap = maxi(max_gap,now-last_frame_time)
	last_frame_time = now
	prior = shown.duplicate()
	var map = net.earth_soil.map
	transform = Rig.Road.surface(map,shown).translated_local(-Vector3(shown.x,0,shown.z))
	rig.show_state(shown)
	if rig.bodies.size()>1:
		rig.locate_loose(map,transform)
	if mine and key_time>=0 and first_visual<0 and absf(shown.s)>.001:
		first_visual = Time.get_ticks_usec()-key_time
	if driver!="":
		var presenter = app.char1_avatar_presentation if mine and not riding else app._m3_remote_presenters.get(driver)
		if is_instance_valid(presenter):
			var avatar = presenter._host if mine and not riding else presenter._avatar_host
			if is_instance_valid(avatar):
				if avatar!=rider:
					_clear_rider()
					rider = avatar
					saved = rider.transform
					# The standing presenter continues to receive independent locomotion snapshots.
					rider.top_level = true
				rider.vehicle_pose = {"kart":true,"grips":rig.grips}
	var cushion: Transform3D = rig.passenger_seat() if passenger != "" else Transform3D.IDENTITY
	if passenger != "" and rig.has_passenger_seat():
		var guest_view = app.char1_avatar_presentation if riding else app._m3_remote_presenters.get(passenger)
		if is_instance_valid(guest_view):
			var body = guest_view._host if riding else guest_view._avatar_host
			if is_instance_valid(body):
				if companion != body:
					_clear_companion()
					companion = body
					companion_saved = body.transform
					body.top_level = true
				companion.vehicle_pose = {"kart":true,"grips":[null,null]}
	_anchor_occupants()
	for actor in deck_local:
		var remote = app._m3_remote_presenters.get(actor)
		if not is_instance_valid(remote) or not is_instance_valid(remote._avatar_host):
			continue
		var feet = deck_point(actor)
		if feet != null:
			remote.global_position = global_transform * feet - remote.global_basis * remote._avatar_host.position
	if mine:
		var eye := Vector3(-.07,1.46,0) if cabin else Vector3(-5.2,2.65,0)
		if riding and rig.has_passenger_seat():
			var seat_view := at * cushion
			camera.transform = seat_view.translated_local(Vector3(.12,.7,0) if cabin else Vector3(-4,2.15,0))
			camera.look_at(to_global(seat_view*Vector3(1.5,.58,0)),global_basis.y)
		else:
			camera.transform = at.translated_local(eye)
			camera.look_at(to_global(at*Vector3(1.5,1,0)),global_basis.y)
		camera.fov = 82 if cabin else 64
		camera.current = true
	var who := "Водитель "+driver.to_upper() if driver!="" else "E   Сесть за руль"
	if not rig.driver_seat():
		who = "Нет водительского кресла"
	elif not rig.usable():
		who += "   •   Привод недоступен"
	if mine:
		who = "Электропривод    %.1f кВт"%[shown.w/1000.0]
	if not rig.grid_enabled:
		who = "Питание отключено   •   Tab   Терминал" if mine else who+"   •   Питание отключено"
	if riding:
		who = "Пассажир   •   E   Выйти   •   V   Камера"
	elif not mine and rig.has_passenger_seat() and passenger == "":
		if _near() and _preferred_passenger():
			who = "E   Сесть пассажиром"
		else:
			who += "   •   Shift+E   Пассажир"
	hud.visible = mine or _near() or now<until
	if not hud.visible and not app._mvp_spectator_enabled:
		var eye := get_viewport().get_camera_3d()
		if eye!=null:
			var local := eye.to_local(to_global(at.origin))
			if local.length()<40:
				var angle := rad_to_deg(atan2(local.x,-local.z))
				var side := "впереди" if absf(angle)<25 else ("слева" if angle<0 else "справа")
				who = "%.1f м   •   %s"%[local.length(),"позади" if absf(angle)>135 else side]
				hud.visible = true
	hud.visible = hud.visible and is_visible_in_tree() and not app._mvp_inventory_visible and (pool==null or pool.selected()==self)
	var title := ("ОХРА" if rig.vehicle==Rig.ID else "ЛАЗУРЬ") if pool!=null else "БАГГИ"
	if rig.grid_name:
		title = rig.grid_name
	hud.text = title+"   •   %d км/ч   •   %.1f %%   •   %d кол.\n%s"%[roundi(absf(shown.s)*3.6),shown.q/14400.0,rig.model.wheels_live.size(),notice if now<until else who]


# Earth karts are kinematic, so the native debug layer skips their pinned bodies.
func append_debug(points: PackedVector3Array, bounds: AABB) -> void:
	if not serial or not is_visible_in_tree():
		return
	for form: CollisionShape3D in rig.forms.values():
		if form.disabled or not form.is_inside_tree() or form.shape == null:
			continue
		var pose: Transform3D = app._range.global_transform.affine_inverse() * form.global_transform
		var debug := form.shape.get_debug_mesh()
		if debug == null or not bounds.intersects(pose * debug.get_aabb()):
			continue
		for surface in debug.get_surface_count():
			var arrays := debug.surface_get_arrays(surface)
			var vertices: PackedVector3Array = pose * arrays[Mesh.ARRAY_VERTEX]
			if arrays[Mesh.ARRAY_INDEX] == null:
				points.append_array(vertices)
			else:
				for index in arrays[Mesh.ARRAY_INDEX]:
					points.append(vertices[index])


# Compare the two transforms at the time they are drawn. LIVE.2 requests can
# run between the world-origin update and the car's interpolation step.
func _measure_seat() -> void:
	seat_error = -1.0
	if is_instance_valid(companion) and rig.has_passenger_seat():
		var expected: Transform3D = global_transform * Rig.pose(shown) * rig.passenger_seat()
		seat_error = companion.global_position.distance_to(expected * (Vector3.DOWN * .91))
		seat_peak_error = maxf(seat_peak_error,seat_error)
		seat_frames += 1


func report() -> Dictionary:
	var details := {"deck":confirmed.get("deck",{}),"grid_name":rig.grid_name,"grid_enabled":rig.grid_enabled,"stops":rig.stops,"last_obstacle":rig.last_obstacle,
		"vehicle":rig.vehicle,"mass_kg":rig.driving_mass(),"grid_revision":rig.grid_revision,"grid_owner":rig.grid_owner,"sockets":rig.mounts.keys(),"crash":confirmed.get("crash",{}),"replay_us":replay_us,
		"travel_m":Rig.Road.distance(Rig.Road.spawn(0 if rig.vehicle==Rig.ID else 1),shown),
		"landed":confirmed.get("landed",0),"impact_wall_us":impact_wall_us,"contact_us":collision_us,"groups":rig.model.owner.values(),"driver":driver,"passenger":passenger,"riding":riding,"passenger_visible":is_instance_valid(companion),"seat_error_m":seat_error,"seat_peak_m":seat_peak_error,"seat_frames":seat_frames,"mine":mine,"epoch":epoch,"seq":seq,"ack":ack,"serial":serial,
		"shown":shown,"server":confirmed.get("motion",{}),"region":confirmed.get("region",""),
		"crossings":confirmed.get("crossings",0),"damage":rig.impacts.size(),"bodies":rig.bodies.size(),
		"wheels":rig.model.wheels_live.size(),"broken":rig.model.graph.broken,"usable":rig.usable(),
		"builds":rig.rebuilds,"steps":rig.steps,"rider":is_instance_valid(rider),"cabin":cabin,
		"dropped":dropped,"delay":delay,"rebases":rebases,"max_step":max_step,"max_gap":max_gap,
		"visual_us":first_visual,"local_us":first_local,"ack_us":first_ack,"note":notice,"rejects":confirmed.get("rejects",0)}
	return {"success":true,"output":JSON.stringify(details),"details":details}
