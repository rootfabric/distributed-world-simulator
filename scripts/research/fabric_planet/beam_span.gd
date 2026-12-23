extends RefCounted
## Side elevation. Material coordinate x runs from left to right. Positive sag is down.
const Spec = preload("crash_material.gd")
const Catalog = preload("sheet_catalog.gd")
const N := 48
const DX := 0.1
const LENGTH := N*DX
const SIDE := 0.2
const MODULUS_GPA := {"stone":35.0, "iron":190.0, "steel":210.0}
const INERTIA := SIDE*SIDE*SIDE*SIDE/12.0
const CONTACT := 0.4
var settings: Dictionary
var profile: Spec
var brittle: bool
var rigidity: float
var kg: float
var wear := PackedFloat64Array()
var plastic := PackedFloat64Array()
var elastic := PackedFloat64Array()
var speed := PackedFloat64Array()
var dent := PackedFloat64Array()
var live := PackedByteArray()
var hits := 0
var removed := 0
var moving := false
var dirty := true
var peak := 0.0
var last_rebound := 0.0
var last_x := -1.0
var scraps := []


func _init(id: String) -> void:
	settings = Catalog.get_profile(id)
	profile = Spec.new(settings.name, settings.dent, settings.bend, settings.tear,
		0, 0, settings.travel_mm/1000.0, settings.flex)
	brittle = settings.response == "stone"
	rigidity = MODULUS_GPA[id]*1e9*INERTIA
	kg = settings.density*SIDE*SIDE*DX
	wear.resize(N)
	live.resize(N)
	live.fill(1)
	plastic.resize(N+1)
	elastic.resize(N+1)
	speed.resize(N+1)
	dent.resize(N+1)


func top(x: float) -> float:
	if not is_finite(x):
		return -INF
	var i := floori(x/DX)
	if i < 0 or i >= N or not live[i]:
		return -INF
	return SIDE*0.5-lerpf(sag(i)+dent[i], sag(i+1)+dent[i+1], x/DX-i)


func sag(i: int) -> float:
	return plastic[i]+elastic[i]


# Normalized point-load deflection for two fixed ends, or one fixed end
# after a cut. On either side of the force the unloaded curve is cubic.
static func shape(x: float, a: float, cantilever: bool) -> float:
	if cantilever:
		if x >= a:
			return (3.0*x-a)/(2.0*a)
		return x*x*(3.0*a-x)/(2.0*a*a*a)
	if x > a:
		x = 1.0-x
		a = 1.0-a
	return x*x*(3.0*a-(1.0+2.0*a)*x)/(2.0*a*a*a*(1.0-a))


func impact(x: float, joules: float) -> bool:
	if not is_finite(x) or not is_finite(joules) or joules <= 0 or x < DX or x >= LENGTH-DX:
		return false
	var k := floori(x/DX)
	if not live[k]:
		return false
	hits += 1
	last_x = x
	dirty = true
	var lo := k
	var hi := k+1
	while lo > 0 and live[lo-1]:
		lo -= 1
	while hi < N and live[hi]:
		hi += 1
	var length := (hi-lo)*DX
	var cantilever := lo != 0 or hi != N
	var a := (x-lo*DX)/length
	if lo != 0:
		a = 1.0-a
	var lever := 4.0*a if cantilever else 4.0*a*(1.0-a)
	lever *= length/LENGTH
	# Local contact work per kg, with linear falloff over the footprint.
	var specific := joules/(kg*2.0*CONTACT/DX)
	var cut := -1
	var end := -1
	for i in range(maxi(lo,1),mini(hi,N-1)):
		var weight := maxf(0, 1.0-absf((i+0.5)*DX-x)/CONTACT)
		var load := specific*weight
		if load > profile.dent:
			wear[i] += load-profile.dent
		if wear[i] >= profile.tear-profile.dent:
			if cut == -1:
				cut = i
			end = i+1
	# Compliance at the load point, based on Euler-Bernoulli bending.
	var compliance := pow(length*a,3)/(3.0*rigidity) if cantilever else pow(length*a*(1-a),3)/(3.0*rigidity)
	var rebound := sqrt(2.0*minf(joules,profile.bend*kg*2*CONTACT/DX)*compliance)
	var yield_ratio := clampf((specific*lever-profile.bend)/(profile.tear-profile.bend),0,1)
	last_rebound = 0.0
	# Convert the normalized shape back to span displacement. The response
	# is normalized at the impact point, which need not be the maximum.
	var stroke := profile.crush*profile.flex*pow(minf(1.0,lever),1.5)
	var inc := 0.0 if brittle else stroke*sqrt(yield_ratio)
	for i in range(lo,hi+1):
		var u := float(i-lo)/(hi-lo)
		var response := shape(1.0-u if lo != 0 else u,a,cantilever)
		var limit := 0.52
		if lo == 0:
			limit = minf(limit,0.62*DX*i)
		if hi == N:
			limit = minf(limit,0.62*DX*(N-i))
		plastic[i] = minf(limit,plastic[i]+inc*response)
		elastic[i] = minf(0.09,elastic[i]+rebound*response)
		peak = maxf(peak,sag(i))
		last_rebound = maxf(last_rebound,elastic[i])
		if i == 0 or i == N:
			continue
		var local := specific*maxf(0,1.0-absf(i*DX-x)/CONTACT)
		var depth := clampf((local-profile.dent)/(profile.tear-profile.dent),0,1)
		dent[i] = minf(SIDE*0.65,dent[i]+depth*SIDE*(0.25 if brittle else 0.6))
	moving = true
	if cut >= 0:
		# If one end is already free, the entire unsupported length goes with the plug.
		if lo != 0:
			cut = lo
		if hi != N:
			end = hi
		for i in range(cut,end):
			live[i] = 0
		removed += end-cut
		scraps.append(Vector2i(cut,end))
	return true


func advance(dt: float) -> void:
	if not moving:
		return
	dirty = true
	moving = false
	# Analytic damped vibration, stable also when the physics tick changes.
	var w := 31.0
	var loss := 9.0
	var decay := exp(-loss*dt)
	var c := cos(w*dt)
	var s := sin(w*dt)
	for i in range(1,N):
		var y := elastic[i]
		var b := (speed[i]+loss*y)/w
		elastic[i] = decay*(y*c+b*s)
		speed[i] = decay*w*(b*c-y*s)-loss*elastic[i]
		if absf(elastic[i])+absf(speed[i])/w < 0.00005:
			elastic[i] = 0
			speed[i] = 0
		else:
			moving = true


func residual() -> float:
	var value := 0.0
	for i in N:
		if live[i]:
			value = maxf(value,maxf(plastic[i],plastic[i+1]))
	return value


func max_dent() -> float:
	var value := 0.0
	for i in N:
		if live[i]:
			value = maxf(value,maxf(dent[i],dent[i+1]))
	return value


func state() -> String:
	if removed:
		return "Излом" if brittle else "Разрыв"
	if max_dent() > 0 or residual() > 0:
		if brittle:
			return "Трещины"
		return "Изгиб" if residual() > 0 else "Вмятина"
	return "Упругость" if hits else "Целая"
