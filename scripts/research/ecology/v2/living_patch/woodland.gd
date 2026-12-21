extends RefCounted
## M9 landscape LAB. One 4 m soil patch can hold a ground layer, a shrub,
## advance regeneration and an overstorey stem simultaneously.
const Niche = preload("succession.gd")
const Record = preload("record.gd")
const SIDE := 32
const COUNT := SIDE*SIDE
const VERSION := "eco.woodland.v1"
const TILE := 64
enum { X,Z,WET,SOIL,HUMUS,LOG,LOG_AGE,GRASS,BUSH,BUSH_AGE,BUSH_MASS,
	SPECIES,GENE,GENERATION,AGE,MASS,HEIGHT,RADIUS,STRESS,
	YOUNG,TRAIT,DEPTH,SAPLING,SEED,INHERIT,LINE,TTL,BRUSH,SHADOW,
	BIRTHS,DEATHS,WIDTH }

var tick := 0
var seed_value := 0
var data := PackedInt32Array()
var initial := 0
var links := PackedInt32Array()
var drought := false
var storms := true

func _init(value := 20260912,edge := true):
	seed_value=value
	data.resize(COUNT*WIDTH)
	links.resize(COUNT*9)
	links.fill(-1)
	for i in COUNT:
		var a := i*WIDTH
		var x := i%SIDE
		var z := i/SIDE
		var h := hash([value,i])
		data[a+X]=x*400+40+h%320
		data[a+Z]=z*400+40+(h/320)%320
		data[a+WET]=clampi(545+int(200*sin(0.29*x+z*0.14)+151*cos(z*0.31))+h%101-50,140,950)
		data[a+GRASS]=35+h%33
		data[a+SOIL]=220+h%109
		data[a+HUMUS]=30+h%40
		# A single pulse of propagules in the first 4 m of the western edge.
		if edge and x==0:
			data[a+SEED]=1+z%2
			data[a+INHERIT]=h%81-40
			data[a+LINE]=1
			data[a+TTL]=Niche.LIFE[z%2]
			data[a+BRUSH]=1+(z/2)%2
		for k in 9:
			var u := x+k%3-1
			var v := z+k/3-1
			if u>=0 and v>=0 and u<SIDE and v<SIDE:
				links[i*9+k]=(v*SIDE+u)*WIDTH
	initial=total()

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
		var bush := data[a+BUSH_MASS]>=21
		if not tree and not bush:
			continue
		var h := hash([seed_value,tick,i,91])
		if tree and h%(3 if data[a+SPECIES]==1 else 5)==0:
			var span := 15 if data[a+SPECIES]==1 else 9
			var dx := (h/7)%span-span/2+1
			var dz := (h/113)%span-span/2
			var x := i%SIDE+dx
			var z := i/SIDE+dz
			if x>=0 and x<SIDE and z>=0 and z<SIDE:
				var b := (z*SIDE+x)*WIDTH
				if out[b+SEED]==0 or hash([seed_value,tick,i,2047])%3==0:
					out[b+SEED]=data[a+SPECIES]
					out[b+INHERIT]=clampi(data[a+GENE]+(h/59)%17-8,-90,90)
					out[b+LINE]=data[a+GENERATION]+1
					out[b+TTL]=Niche.LIFE[data[a+SPECIES]-1]
		if bush and h%3==0:
			var x := i%SIDE+(h/61)%7-2
			var z := i/SIDE+(h/701)%7-3
			if x>=0 and x<SIDE and z>=0 and z<SIDE:
				out[(z*SIDE+x)*WIDTH+BRUSH]=data[a+BUSH]

# The previous canopy is read-only. Each tile writes only its own rows.
func grow(tile: int,source: PackedInt32Array,rain: int,parts: Array):
	var base := tile*TILE*WIDTH
	var out := source.slice(base,base+TILE*WIDTH)
	for i in range(tile*TILE,(tile+1)*TILE):
		var a := i*WIDTH
		var q := a-base
		var h := hash([seed_value,i,tick])
		var wet := clampi(data[a+WET]+rain+mini(90,data[a+HUMUS]/2),0,1000)
		var shade := 0
		var above := 0
		var kin := 0
		for k in range(i*9,i*9+9):
			var b := links[k]
			if b<0 or data[b+RADIUS]==0:
				continue
			if data[b+SPECIES]==out[q+SEED]:
				kin+=1
			var dx := data[b+X]-data[a+X]
			var dz := data[b+Z]-data[a+Z]
			var radius := data[b+RADIUS]+145
			var weight := maxi(0,1000-(dx*dx+dz*dz)*1000/(radius*radius))
			var darkness := weight*mini(750,data[b+RADIUS]*3)/1000
			shade+=darkness
			if data[b+HEIGHT]>data[a+HEIGHT]:
				above+=darkness
		shade=mini(925,shade)
		out[q+SHADOW]=shade
		var sunlight := 1000-shade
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
		var target := clampi((sunlight-bush*8)*mini(wet+250,900)/11500,3,72)
		var change := clampi(target-grass,-4,mini(3,food))
		grass+=change
		food-=maxi(change,0)
		litter+=maxi(-change,0)
		if bush==0 and out[q+BRUSH] and food>=3 and wet>140 and sunlight>(95 if out[q+BRUSH]==1 else 195):
			out[q+BUSH]=out[q+BRUSH]
			out[q+BUSH_AGE]=0
			bush=3
			food-=3
		out[q+BRUSH]=0
		if bush>0:
			out[q+BUSH_AGE]+=1
			var limit := 80 if out[q+BUSH]==1 else 195
			if out[q+BUSH_AGE]>80+h%70 or (sunlight<limit and h%11==0) or wet==0:
				litter+=bush
				bush=0
				out[q+BUSH]=0
			elif wet>175 and sunlight>limit and bush<37 and food>0:
				food-=1
				bush+=1
		var sap := data[a+SAPLING]
		if out[q+TTL]>0:
			var kind := out[q+SEED]
			var mismatch := absi(data[a+WET]-Niche.WET[kind-1]-out[q+INHERIT])
			var penalty := mismatch+kin*75+grass
			var suitable := mismatch<315 or (kind==1 and sunlight>720)
			if suitable and sap==0 and food>=3 and wet>150 and sunlight>(330 if kind==1 else 115) and h%1000<maxi(15,480-penalty):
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
			if (wet<110 or sunlight<(240 if out[q+YOUNG]==1 else 85)) and h%9==0:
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
			var span := (220 if kind==1 else 340)+gene
			var light := Niche.light(kind-1,maxi(50,1000-above))
			var poor := wet<120 or light<160 or food==0
			var stress := maxi(0,data[a+STRESS]+(1 if poor else -1))
			var blown := false
			if storms and data[a+HEIGHT]>800 and tick%8==0:
				var weather := hash([seed_value,tick,948])
				var dx := data[a+X]-weather%12800
				var dz := data[a+Z]-(weather/12800)%12800
				blown=dx*dx+dz*dz<1100*1100 and h%100<32+age/8
			if blown or age>=span or stress>14 or (age>span*2/3 and h%320==0):
				dead+=mass
				out[q+LOG_AGE]=0
				out[q+DEATHS]+=1
				mass=0
				for j in range(SPECIES,STRESS+1):
					out[q+j]=0
			else:
				var fit := maxi(120,1000-absi(wet-Niche.WET[kind-1]-gene))
				var gain := mini(food,mini(172-mass,(light*fit+h%190000)/210000))
				if not poor:
					mass+=gain
					food-=gain
				out[q+HEIGHT]=mass*(10 if kind==1 else 8)+gene/2
				out[q+RADIUS]=mass*(19 if kind==1 else 24)/10
				out[q+STRESS]=stress
				out[q+AGE]=age
		elif sap>=16:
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
		var task := WorkerThreadPool.add_group_task(grow.bind(out,rain,parts),COUNT/TILE,4)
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
	return Record.encode({"schema":VERSION,"tick":tick,"seed":seed_value,"initial":initial,"storms":storms,"drought":drought,"data":data})

func restore(bytes: PackedByteArray) -> bool:
	if bytes.size()<33 or bytes.size()>1000000 or Record.checksum(bytes.slice(32))!=bytes.slice(0,32):
		return false
	var s = bytes_to_var(bytes.slice(32))
	if not s is Dictionary or s.get("schema")!=VERSION or not s.get("data") is PackedInt32Array or s.data.size()!=COUNT*WIDTH:
		return false
	if not s.get("tick") is int or s.tick<0 or not s.get("seed") is int or not s.get("drought") is bool or not s.get("storms") is bool:
		return false
	var test = get_script().new(s.seed,false)
	if test.initial!=s.get("initial"):
		return false
	for a in range(0,data.size(),WIDTH):
		for j in [X,Z,WET]:
			if s.data[a+j]!=test.data[a+j]:
				return false
		for j in [SPECIES,BUSH,YOUNG,SEED,BRUSH]:
			if s.data[a+j]<0 or s.data[a+j]>2:
				return false
		for j in [MASS,SOIL,HUMUS,LOG,BUSH_MASS,SAPLING,GRASS]:
			if s.data[a+j]<0 or s.data[a+j]>test.initial:
				return false
		for j in [GENE,INHERIT,TRAIT]:
			if absi(s.data[a+j])>90:
				return false
		for j in [AGE,GENERATION,LINE,DEPTH,LOG_AGE,BIRTHS,DEATHS,STRESS]:
			if s.data[a+j]<0 or s.data[a+j]>s.tick+1:
				return false
		if (s.data[a+MASS]>0)!=(s.data[a+SPECIES]>0) or (s.data[a+BUSH_MASS]>0)!=(s.data[a+BUSH]>0):
			return false
		if (s.data[a+SAPLING]>0 and s.data[a+YOUNG]==0) or (s.data[a+TTL]>0 and s.data[a+SEED]==0):
			return false
		if s.data[a+RADIUS]<0 or s.data[a+RADIUS]>420 or s.data[a+HEIGHT]<0 or s.data[a+HEIGHT]>1800:
			return false
	test.data=s.data
	if test.total()!=test.initial:
		return false
	data=s.data
	initial=s.initial
	tick=s.tick
	seed_value=s.seed
	drought=s.drought
	storms=s.storms
	return true

# Circle union above 5 m sampled at one metre. Last column covers the eastern quarter.
func stats() -> Array:
	var mask := PackedByteArray()
	mask.resize(128*128)
	var counts := [0,0,0,0,0,0,0,0,0,0,0,0]
	var d := data
	for a in range(0,d.size(),WIDTH):
		counts[0]+=d[a+GRASS]
		counts[1]+=int(d[a+BUSH]>0)
		counts[2]+=int(d[a+SAPLING]>0)
		if d[a+SPECIES]:
			counts[2+d[a+SPECIES]]+=1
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
		for j in range(maxi(0,(z-r)/100),mini(128,(z+r)/100+1)):
			for i in range(maxi(0,(x-r)/100),mini(128,(x+r)/100+1)):
				var dx := i*100+50-x
				var dz := j*100+50-z
				if dx*dx+dz*dz<=r*r:
					mask[j*128+i]=1
	for i in mask.size():
		counts[10]+=mask[i]
		if i%128>=96:
			counts[11]+=mask[i]
	return counts
