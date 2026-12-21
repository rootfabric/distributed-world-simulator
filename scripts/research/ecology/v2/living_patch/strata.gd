extends RefCounted
## M11 landscape LAB. One irregular rooting site can hold a ground layer, a shrub,
## advance regeneration and an overstorey stem simultaneously.
# Dry, mesic and wet guilds, each with a pioneer and a shade specialist.
const OPT := [285,365,500,575,735,820]
const LIFE := [35,55,38,60,40,64]
const TALL := [10,7,9,10,8,9]
const WIDE := [16,22,20,18,24,21]
const AGE_LIMIT := [215,305,195,360,235,325]
var offsets := PackedInt32Array()
# Each woody generation has its own stem centre within the soil catchment.
const SHRUB_WET := [240,315,485,565,760,865]
const SHRUB_LIGHT := [300,55,250,45,225,60]
const SHRUB_SIZE := [29,24,46,32,43,35]
const SHRUB_SPAN := [95,130,90,142,108,135]
static func elevation(x: float,z: float) -> float:
	return 1.25*sin(0.061*x+0.029*z)+0.85*cos(0.079*z)+0.38*sin(0.14*x-0.13*z)

var landing := PackedInt32Array()
const Record = preload("record.gd")
const SIDE := 64
const COUNT := SIDE*SIDE
const VERSION := "eco.strata.v2"
const TILE := 64
enum { X,Z,WET,SOIL,HUMUS,LOG,LOG_AGE,GRASS,BUSH,BUSH_AGE,BUSH_MASS,
	SPECIES,GENE,GENERATION,AGE,MASS,HEIGHT,RADIUS,STRESS,
	YOUNG,TRAIT,DEPTH,SAPLING,SEED,INHERIT,LINE,TTL,BRUSH,SHADOW,
	BIRTHS,DEATHS,BANK,BANK_GENE,BANK_LINE,EXPIRES,
	BASE_X,BASE_Z,LAND_X,LAND_Z,SAP_X,SAP_Z,BANK_X,BANK_Z,
	DRY,MEADOW,TALL_GRASS,FERN,BRANCHES,BRUSH_EXPIRY,WIDTH }

var tick := 0
var seed_value := 0
var data := PackedInt32Array()
var initial := 0
var links := PackedInt32Array()
var drought := false
var storms := true
var dormancy := true
var understory := true

func _init(value := 20260912,edge := true):
	seed_value=value
	data.resize(COUNT*WIDTH)
	# Spatial hash for continuous coordinates. Only the landing lookup is rasterised.
	var bins := []
	for j in 1024:
		bins.append([])
	var rng := RandomNumberGenerator.new()
	rng.seed=value
	for i in COUNT:
		var a := i*WIDTH
		var x := 0
		var z := 0
		var bin_id := 0
		while true:
			x=rng.randi_range(0,25599)
			z=rng.randi_range(0,25599)
			bin_id=(z/800)*32+x/800
			var clear := true
			for b in nearby(bins,x,z):
				if (data[b+X]-x)**2+(data[b+Z]-z)**2<165*165:
					clear=false
					break
			if clear:
				break
		bins[bin_id].append(a)
		data[a+BASE_X]=x
		data[a+X]=x
		data[a+BASE_Z]=z
		data[a+Z]=z
		var h := hash([value,i])
		data[a+WET]=clampi(520-int(44*elevation(x*0.01,z*0.01))+int(242*sin(0.00072*x+z*0.00035)+195*cos(z*0.00078)+85*sin(x*0.0014-z*0.0013))+h%71-35,85,980)
		data[a+GRASS]=35+h%33
		data[a+DRY]=data[a+GRASS]/4
		data[a+MEADOW]=data[a+GRASS]/2
		data[a+TALL_GRASS]=data[a+GRASS]-data[a+DRY]-data[a+MEADOW]
		data[a+SOIL]=220+h%109
		data[a+HUMUS]=30+h%40
		# One pulse on the western margin, then reproduction only.
		if edge and x<800:
			var zone := clampi((data[a+WET]-200)/215,0,2)
			var k := 2*zone+h%2
			data[a+SEED]=1+k
			data[a+INHERIT]=h%81-40
			data[a+LINE]=1
			data[a+TTL]=LIFE[k]
			data[a+BRUSH]=1+zone*2+(z/400)%2
			data[a+BRUSH_EXPIRY]=420
			data[a+LAND_X]=x
			data[a+LAND_Z]=z
	for a in range(0,data.size(),WIDTH):
		offsets.append(links.size())
		var x := data[a+X]
		var z := data[a+Z]
		for b in nearby(bins,x,z):
			var dx := data[b+X]-x
			var dz := data[b+Z]-z
			var dist := dx*dx+dz*dz
			if dist<=760*760:
				links.append(b)
	offsets.append(links.size())
	for i in COUNT:
		var x := i%SIDE*400+200
		var z := i/SIDE*400+200
		var best := -1
		var nearest := 600*600
		for b in nearby(bins,x,z):
			var dx := data[b+X]-x
			var dz := data[b+Z]-z
			if dx*dx+dz*dz<nearest:
				best=b
				nearest=dx*dx+dz*dz
		landing.append(best)
	initial=total()

func nearby(bins: Array,x: int,z: int) -> Array:
	var found := []
	for v in range(maxi(0,z/800-1),mini(32,z/800+2)):
		for u in range(maxi(0,x/800-1),mini(32,x/800+2)):
			found.append_array(bins[v*32+u])
	return found

func total() -> int:
	var amount := 0
	for a in range(0,data.size(),WIDTH):
		amount+=data[a+GRASS]+data[a+BUSH_MASS]+data[a+MASS]+data[a+SAPLING]+data[a+LOG]+data[a+HUMUS]+data[a+SOIL]
	return amount

# A seed is a dispersal opportunity. Construction costs come from local
# mineral stock on germination. No plants are spawned by calendar events.
func disperse(out: PackedInt32Array):
	for i in COUNT:
		var a := i*WIDTH
		var tree := data[a+SPECIES]>0 and data[a+MASS]>=54 and data[a+AGE]>=30 and data[a+STRESS]<4
		var bush := data[a+BUSH_MASS]>=12
		if not tree and not bush:
			continue
		# Shrub dispersal is independent of tree landing and dormancy.
		var brush_roll := hash([seed_value,tick,i,772]) if bush else 1
		if bush and brush_roll%2==0:
			var reach := 17 if brush_roll%10==0 else 7
			var x := data[a+X]/400+(brush_roll/61)%reach-reach/2+1
			var z := data[a+Z]/400+(brush_roll/1701)%reach-reach/2
			if x>=0 and x<SIDE and z>=0 and z<SIDE:
				var b := landing[z*SIDE+x]
				if b>=0:
					var donor := data[a+BUSH]-1
					var delta := absi(data[b+WET]-int(SHRUB_WET[donor]))
					var resident := out[b+BRUSH]-1
					if delta<190 and (resident<0 or delta<=absi(data[b+WET]-int(SHRUB_WET[resident]))+brush_roll%67):
						out[b+BRUSH]=donor+1
						out[b+BRUSH_EXPIRY]=tick+420
		if not tree:
			continue
		var h := hash([seed_value,tick,i,91])
		if h%(3 if data[a+SPECIES]%2==1 else 4)==0:
			var span := 15 if data[a+SPECIES]%2==1 else 11
			var dx := (h/7)%span-span/2+1
			var dz := (h/113)%span-span/2
			var x := data[a+X]/400+dx
			var z := data[a+Z]/400+dz
			if x>=0 and x<SIDE and z>=0 and z<SIDE:
				var b := landing[z*SIDE+x]
				if b<0:
					continue
				# Continuous wind displacement within the landing patch.
				var sx := clampi(data[b+BASE_X]+(h/211)%111-55,0,25599)
				var sz := clampi(data[b+BASE_Z]+(h/23819)%111-55,0,25599)
				# Dormant pioneer seed competes for one local slot.
				if dormancy and data[a+SPECIES]%2 and (out[b+BANK]==0 or hash([seed_value,tick,i,403])%5==0):
					out[b+BANK_X]=sx
					out[b+BANK_Z]=sz
					out[b+BANK]=data[a+SPECIES]
					out[b+BANK_GENE]=clampi(data[a+GENE]+(h/59)%17-8,-90,90)
					out[b+BANK_LINE]=data[a+GENERATION]+1
					out[b+EXPIRES]=tick+300
					continue
				if out[b+SEED]==0 or hash([seed_value,tick,i,2047])%3==0:
					out[b+LAND_X]=sx
					out[b+LAND_Z]=sz
					out[b+SEED]=data[a+SPECIES]
					out[b+INHERIT]=clampi(data[a+GENE]+(h/59)%17-8,-90,90)
					out[b+LINE]=data[a+GENERATION]+1
					out[b+TTL]=LIFE[data[a+SPECIES]-1]

# The previous canopy is read-only. Each tile writes only its own rows.
func grow(tile: int,source: PackedInt32Array,rain: int,parts: Array):
	var base := tile*TILE*WIDTH
	var weather := hash([seed_value,tick,948])
	var out := source.slice(base,base+TILE*WIDTH)
	for i in range(tile*TILE,(tile+1)*TILE):
		var a := i*WIDTH
		var q := a-base
		var h := hash([seed_value,i,tick])
		var wet := clampi(data[a+WET]+rain+mini(90,data[a+HUMUS]/2),0,1000)
		var shade := 0
		var above := 0
		var kin := 0
		var roots := 0
		for k in range(offsets[i],offsets[i+1]):
			var b := links[k]
			if data[b+RADIUS]==0:
				continue
			var dx := data[b+X]-data[a+X]
			var dz := data[b+Z]-data[a+Z]
			var dist := dx*dx+dz*dz
			if dist>600*600:
				continue
			if a!=b and data[b+SPECIES]==out[q+SEED]:
				kin+=1
			if a!=b and dist<120000:
				roots+=data[b+MASS]*(120000-dist)/120000
			var radius := data[b+RADIUS]+145
			var weight := maxi(0,1000-dist*1000/(radius*radius))
			var darkness := weight*mini(750,data[b+RADIUS]*3)/1000
			shade+=darkness
			if data[b+HEIGHT]>data[a+HEIGHT]:
				above+=darkness
		shade=mini(925,shade)
		out[q+SHADOW]=shade
		# Litter and shelter reduce evaporation, competing roots extract water.
		wet=clampi(wet+shade/10-roots/2,0,1000)
		var sunlight := 1000-shade
		var sheltered := clampi(data[a+WET]+shade/9-roots/3,0,1000)
		var food := data[a+SOIL]
		var litter := data[a+HUMUS]
		var dead := data[a+LOG]
		if dead>0:
			out[q+LOG_AGE]+=1
			if wet>230 and (tick+i)%3==0:
				var decay := mini(dead,1+dead/75)
				litter+=decay
				dead-=decay
		if wet>150:
			var mineral := mini(litter,1+litter/14)
			litter-=mineral
			food+=mineral
		var grass := data[a+GRASS]
		var bush := data[a+BUSH_MASS]
		# Persistent herb propagules. Four stocks share the same light and soil.
		var floor_light := maxi(25,sunlight-bush*7)
		if (tick+i)%4==0:
			var dry := clampi((490-sheltered)*floor_light/4400,0,62)
			var meadow := clampi((480-absi(sheltered-515))*floor_light/6500,0,52)
			var tall := clampi((sheltered-540)*floor_light/4700,0,74)
			var fern := clampi((sheltered-275)*(640-floor_light)/8600,0,34) if sheltered>275 else 0
			if not understory:
				fern=0
			for j in range(DRY,FERN+1):
				var target := dry if j==DRY else (meadow if j==MEADOW else (tall if j==TALL_GRASS else fern))
				var change := clampi(target-data[a+j],-9,mini(6,food)) if wet>105 else -mini(5,data[a+j])
				out[q+j]+=change
				grass+=change
				food-=maxi(change,0)
				litter+=maxi(-change,0)
		if tick>=out[q+BRUSH_EXPIRY]:
			out[q+BRUSH]=0
		var incoming := out[q+BRUSH]-1
		if understory and bush==0 and incoming>=0 and food>=3 and wet>100:
			var mismatch := absi(data[a+WET]-int(SHRUB_WET[incoming]))
			if sunlight>=int(SHRUB_LIGHT[incoming]) and mismatch<175 and (incoming%2==0 or sunlight<540 or h%19==0 or tick==0):
				out[q+BUSH]=incoming+1
				out[q+BUSH_AGE]=0
				bush=3
				food-=3
				out[q+BRUSH]=0
		if bush>0:
			out[q+BUSH_AGE]+=1
			var k := out[q+BUSH]-1
			var limit := int(SHRUB_LIGHT[k])
			var adverse := sunlight<limit or absi(sheltered-int(SHRUB_WET[k]))>235 or (k%2==1 and sunlight>740 and h%4==0)
			if out[q+BUSH_AGE]>int(SHRUB_SPAN[k])+h%45 or (adverse and h%9==0) or wet==0:
				litter+=bush
				bush=0
				out[q+BUSH]=0
			elif wet>130 and sunlight>=limit and bush<int(SHRUB_SIZE[k]) and food>0:
				food-=1
				bush+=1
		sunlight=maxi(30,sunlight-bush*3)
		var sap := data[a+SAPLING]
		if out[q+BANK]:
			if tick>=out[q+EXPIRES]:
				out[q+BANK]=0
			elif sunlight>520 and not sap and not data[a+MASS]:
				out[q+LAND_X]=out[q+BANK_X]
				out[q+LAND_Z]=out[q+BANK_Z]
				out[q+SEED]=out[q+BANK]
				out[q+INHERIT]=out[q+BANK_GENE]
				out[q+LINE]=out[q+BANK_LINE]
				out[q+TTL]=12
				out[q+BANK]=0
		if out[q+TTL]>0:
			var kind := out[q+SEED]
			var mismatch := absi(data[a+WET]-OPT[kind-1]-out[q+INHERIT])
			var penalty := mismatch+kin*75+grass
			# Exposed seedlings of shade specialists suffer desiccation.
			if kind%2==0 and sunlight>720:
				penalty+=sunlight-720
			var suitable := mismatch<185 and data[a+WET]>155 and data[a+WET]<935
			if suitable and sap==0 and food>=3 and wet>150 and sunlight>(330 if kind%2==1 else 115) and h%1000<maxi(15,480-penalty):
				out[q+SAP_X]=out[q+LAND_X]
				out[q+SAP_Z]=out[q+LAND_Z]
				out[q+YOUNG]=kind
				out[q+TRAIT]=out[q+INHERIT]
				out[q+DEPTH]=out[q+LINE]
				out[q+TTL]=1
				sap=3
				food-=3
			out[q+TTL]-=1
			if out[q+TTL]==0:
				out[q+SEED]=0
		if sap:
			if (wet<110 or sunlight<(240 if out[q+YOUNG]%2==1 else 85)) and h%9==0:
				litter+=sap
				sap=0
			elif sap<16 and food>0 and wet>130 and sunlight>100:
				sap+=1
				food-=1
		var mass := data[a+MASS]
		if mass:
			var kind := data[a+SPECIES]
			var gene := data[a+GENE]
			var age := data[a+AGE]+1
			var span := int(AGE_LIMIT[kind-1])+gene
			var light := mini(800,maxi(50,1000-above)*(10 if kind%2 else 14)/10)
			var poor := wet<110 or light<160 or roots>255 or food==0
			var stress := maxi(0,data[a+STRESS]+(1 if poor else -1))
			var blown := false
			if storms and data[a+HEIGHT]>800 and tick%3==0:
				var dx := data[a+X]-weather%25600
				var dz := data[a+Z]-(weather/25600)%25600
				blown=dx*dx+dz*dz<1450*1450 and h%100<32+age/8
			if blown or age>=span or stress>14 or (age>span*2/3 and h%320==0):
				dead+=mass
				out[q+LOG_AGE]=0
				out[q+DEATHS]+=1
				out[q+BRANCHES]=0
				mass=0
				for j in range(SPECIES,STRESS+1):
					out[q+j]=0
			else:
				var fit := maxi(120,1000-absi(wet-OPT[kind-1]-gene))
				var gain := mini(food,mini(172-mass,(light*fit+h%190000)/210000))
				if not poor:
					mass+=gain
					food-=gain
				# Persistent eight crown sectors, recruited in light and shed under stress.
				if age%7==0:
					var sector := 1<<((h/93)%8)
					if poor:
						out[q+BRANCHES]&=~sector
					elif light>300-gene:
						out[q+BRANCHES]|=sector
				out[q+HEIGHT]=mass*int(TALL[kind-1])+gene/2
				out[q+RADIUS]=mass*int(WIDE[kind-1])*(1000-gene)/10000
				out[q+STRESS]=stress
				out[q+AGE]=age
		elif sap>=16:
			out[q+X]=out[q+SAP_X]
			out[q+Z]=out[q+SAP_Z]
			out[q+SPECIES]=out[q+YOUNG]
			out[q+GENE]=out[q+TRAIT]
			out[q+GENERATION]=out[q+DEPTH]
			out[q+AGE]=1
			out[q+HEIGHT]=120
			out[q+RADIUS]=32
			out[q+BIRTHS]+=1
			mass=sap
			sap=0
		out[q+SAPLING]=sap
		out[q+MASS]=mass
		out[q+BUSH_MASS]=bush
		out[q+GRASS]=grass
		out[q+SOIL]=food
		out[q+HUMUS]=litter
		out[q+LOG]=dead

	parts[tile]=out

func step(parallel := true):
	var out := data.duplicate()
	disperse(out)
	var rain := -320 if drought else roundi(155*sin(tick*TAU/36.0))
	var parts := []
	parts.resize(COUNT/TILE)
	if parallel:
		var task := WorkerThreadPool.add_group_task(grow.bind(out,rain,parts),COUNT/TILE,6)
		WorkerThreadPool.wait_for_group_task_completion(task)
	else:
		for tile in COUNT/TILE:
			grow(tile,out,rain,parts)
	var merged := PackedInt32Array()
	for part in parts:
		merged.append_array(part)
	data=merged
	tick+=1

func snapshot() -> PackedByteArray:
	return Record.encode({"schema":VERSION,"tick":tick,"seed":seed_value,"initial":initial,"understory":understory,"dormancy":dormancy,"storms":storms,"drought":drought,"data":data})

func restore(bytes: PackedByteArray) -> bool:
	if bytes.size()<33 or bytes.size()>1000000 or Record.checksum(bytes.slice(32))!=bytes.slice(0,32):
		return false
	var s = bytes_to_var(bytes.slice(32))
	if not s is Dictionary or s.get("schema")!=VERSION or not s.get("data") is PackedInt32Array or s.data.size()!=COUNT*WIDTH:
		return false
	if not s.get("tick") is int or s.tick<0 or not s.get("seed") is int or not s.get("drought") is bool or not s.get("understory") is bool or not s.get("dormancy") is bool or not s.get("storms") is bool:
		return false
	var test = get_script().new(s.seed,false)
	if test.initial!=s.get("initial"):
		return false
	for a in range(0,data.size(),WIDTH):
		for j in [BASE_X,BASE_Z,WET]:
			if s.data[a+j]!=test.data[a+j]:
				return false
		if s.data[a+BRANCHES]<0 or s.data[a+BRANCHES]>255:
			return false
		if s.data[a+GRASS]!=s.data[a+DRY]+s.data[a+MEADOW]+s.data[a+TALL_GRASS]+s.data[a+FERN]:
			return false
		for j in [X,LAND_X,SAP_X,BANK_X]:
			if (j==X or s.data[a+j]!=0 or s.data[a+j+1]!=0) and (absi(s.data[a+j]-s.data[a+BASE_X])>55 or absi(s.data[a+j+1]-s.data[a+BASE_Z])>55):
				return false
			if s.data[a+j]<0 or s.data[a+j]>=25600 or s.data[a+j+1]<0 or s.data[a+j+1]>=25600:
				return false
		for j in [SPECIES,BUSH,YOUNG,SEED,BRUSH,BANK]:
			if s.data[a+j]<0 or s.data[a+j]>6:
				return false
		for j in [MASS,SOIL,HUMUS,LOG,BUSH_MASS,SAPLING,GRASS,DRY,MEADOW,TALL_GRASS,FERN]:
			if s.data[a+j]<0 or s.data[a+j]>test.initial:
				return false
		for j in [GENE,INHERIT,TRAIT,BANK_GENE]:
			if absi(s.data[a+j])>90:
				return false
		for j in [AGE,GENERATION,LINE,BANK_LINE,DEPTH,LOG_AGE,BIRTHS,DEATHS,STRESS]:
			if s.data[a+j]<0 or s.data[a+j]>s.tick+1:
				return false
		if (s.data[a+MASS]>0)!=(s.data[a+SPECIES]>0) or (s.data[a+BUSH_MASS]>0)!=(s.data[a+BUSH]>0):
			return false
		if (s.data[a+SAPLING]>0 and s.data[a+YOUNG]==0) or (s.data[a+TTL]>0 and s.data[a+SEED]==0):
			return false
		if s.data[a+RADIUS]<0 or s.data[a+RADIUS]>451 or s.data[a+HEIGHT]<0 or s.data[a+HEIGHT]>1800:
			return false
	test.data=s.data
	if test.total()!=test.initial:
		return false
	data=s.data
	links=test.links
	offsets=test.offsets
	landing=test.landing
	initial=s.initial
	tick=s.tick
	seed_value=s.seed
	drought=s.drought
	storms=s.storms
	understory=s.understory
	dormancy=s.dormancy
	return true

# Crown union on a 1 m raster. Each scan line consists of eight 32-bit words.
func stats() -> Array:
	var mask := PackedInt64Array()
	mask.resize(256*8)
	var counts := [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]
	counts.resize(29)
	for j in range(18,29):
		counts[j]=0
	var d := data
	for a in range(0,d.size(),WIDTH):
		counts[0]+=d[a+GRASS]
		if d[a+BUSH]:
			counts[17+d[a+BUSH]]+=1
		for j in 4:
			counts[24+j]+=d[a+DRY+j]
		if d[a+HEIGHT]>=500 and d[a+BUSH] and d[a+GRASS]>=5:
			counts[28]+=1
		counts[1]+=int(d[a+BUSH]>0)
		counts[2]+=int(d[a+SAPLING]>0)
		if d[a+SPECIES]:
			counts[11+d[a+SPECIES]]+=1
			counts[4-d[a+SPECIES]%2]+=1
			counts[5]=maxi(counts[5],d[a+GENERATION])
			counts[6]+=int(d[a+AGE]>150)
		counts[7]+=d[a+DEATHS]
		counts[8]+=d[a+LOG]
		counts[9]+=d[a+HUMUS]
		if d[a+HEIGHT]<500:
			continue
		var r := d[a+RADIUS]
		var x := d[a+X]
		var z := d[a+Z]
		for j in range(maxi(0,(z-r+49)/100),mini(256,(z+r+50)/100)):
			var dz := j*100+50-z
			var half := int(sqrt(r*r-dz*dz))
			var left := maxi(0,(x-half+49)/100)
			var right := mini(256,(x+half+50)/100)
			if left>=right:
				continue
			var word := j*8+(left>>5)
			var run := ((1<<(right-left))-1)<<(left&31)
			mask[word]|=run&0xffffffff
			if run>>32:
				mask[word+1]|=run>>32
	for i in mask.size():
		var bits := mask[i]
		bits-=(bits>>1)&0x55555555
		bits=(bits&0x33333333)+((bits>>2)&0x33333333)
		bits=(bits+(bits>>4))&0x0f0f0f0f
		var filled := ((bits*0x01010101)>>24)&63
		counts[10]+=filled
		if (i&7)>=6:
			counts[11]+=filled
	return counts
