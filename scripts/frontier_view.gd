extends Node2D
## Raster scenery, animated sprite units, depth ordering, and culled world rendering.
const Map=preload("res://scripts/world_data.gd")
const Art=preload("res://scripts/frontier_art.gd")
const MOUNTAINS=preload("res://assets/frontier/mountains.png")
const Ramparts=preload("res://scripts/wall_art.gd")
const AUTHORED_FLOOR=preload("res://assets/world/ground.png")
const RESOURCE_ATLASES=[preload("res://assets/woodland/sites.png")]
const WORKYARD_ART = preload("res://assets/world/workyards.webp")
const LANDMARKS=preload("res://assets/world/landmarks.png")
const CLIFF_ART=preload("res://assets/world/cliffs.png")
const UNIQUE_RIDGES={"north_crown":preload("res://assets/world/north_crown.png"),"north_gate":preload("res://assets/world/north_gate.png"),"south_gate":preload("res://assets/world/south_gate.png"),"south_buttress":preload("res://assets/world/south_buttress.png")}
const Body=preload("res://assets/fonts/Body.ttf")
const UNIT_ROWS={"raider":0,"runner":1,"brute":2,"siege":3,"elite":5,"boss":6}
var game
var scenery:Array=[]
var ground_view:SubViewport
var ground_sprite:Sprite2D
var water:Sprite2D
var shadow:GradientTexture2D
var cloud:GradientTexture2D
var visible_world:=Rect2()
var drawn_entities:=0
var last_draw_us:=0
var ground_mountains:=true
var mountain_sprites:Array=[]
var terrain_overlays:Dictionary={}
var preview_range:=0.0
var blocked_view:Sprite2D
var ground_revision:=-1
var legacy_ridges:Array=[]
var landmarks:Array=[]
var water_masks:Dictionary={}
var surface_mask:ImageTexture
var floor_source:Sprite2D
var overview:Texture2D
var legacy_overview:Texture2D
var legacy_stronghold_overview:Texture2D
var environment_layer:Node2D
var woodland_surface:ImageTexture
var workyard_overview:Texture2D
var aligned_workyard_detail:Texture2D
var back_workyard_overview:Texture2D

func _ready()->void:
 scenery=Map.scenery()
 mountain_sprites=Map.mountain_sprites()
 legacy_ridges=Map.legacy_mountain_sprites()
 landmarks=Map.authored_landmarks()
 if ResourceLoader.exists("res://assets/world/aligned-workyards-detail.webp"):
  aligned_workyard_detail=load("res://assets/world/aligned-workyards-detail.webp")
 if ResourceLoader.exists("res://assets/world/back-workyards-overview.webp"):
  back_workyard_overview=load("res://assets/world/back-workyards-overview.webp")
 if ResourceLoader.exists("res://assets/world/workyards-overview.webp"):
  workyard_overview=load("res://assets/world/workyards-overview.webp")
 if ResourceLoader.exists("res://assets/world/overview.png"): overview=load("res://assets/world/overview.png")
 if ResourceLoader.exists("res://assets/world/overview-v08.png"): legacy_stronghold_overview=load("res://assets/world/overview-v08.png")
 if ResourceLoader.exists("res://assets/world/overview-v07.png"): legacy_overview=load("res://assets/world/overview-v07.png")
 texture_repeat=CanvasItem.TEXTURE_REPEAT_ENABLED
 texture_filter=CanvasItem.TEXTURE_FILTER_LINEAR
 for prop in scenery:
  prop.protected=prop.art==4 or Map.protected_resource_scenery(prop.pos)
 ground_view=SubViewport.new()
 ground_view.size=Vector2i(4096,2560)
 ground_view.disable_3d=true
 ground_view.render_target_update_mode=SubViewport.UPDATE_ONCE
 ground_view.world_2d=World2D.new()
 var source:=Sprite2D.new()
 floor_source=source
 source.texture=preload("res://assets/frontier/terrain.png")
 source.centered=false
 source.scale=Vector2(ground_view.size)/source.texture.get_size()
 var material:=ShaderMaterial.new()
 material.shader=preload("res://scripts/frontier_ground.gdshader")
 material.set_shader_parameter("terrain_materials",source.texture)
 material.set_shader_parameter("water_materials",preload("res://assets/frontier/water.png"))
 material.set_shader_parameter("groves",PackedVector2Array(Map.GROVES))
 material.set_shader_parameter("cliffs",PackedVector2Array(Map.CLIFFS))
 material.set_shader_parameter("road",PackedVector2Array(Map.ROAD))
 var ridge_data:=PackedVector4Array()
 for rect in Map.MOUNTAIN_RECTS: ridge_data.append(Vector4(rect.position.x,rect.position.y,rect.size.x,rect.size.y))
 material.set_shader_parameter("ridge_rects",ridge_data)
 source.material=material
 ground_view.add_child(source)
 add_child(ground_view)
 ground_sprite=Sprite2D.new()
 ground_sprite.texture=ground_view.get_texture()
 ground_sprite.centered=false
 ground_sprite.scale=Map.SIZE/Vector2(ground_view.size)
 ground_sprite.z_index=-10
 add_child(ground_sprite)
 water=Sprite2D.new()
 water.texture=preload("res://assets/frontier/water.png")
 water.centered=false
 water.position=Vector2(5450,980)
 water.scale=Vector2(2100,1240)/water.texture.get_size()
 water.z_index=-9
 var water_material:=ShaderMaterial.new()
 water_material.shader=preload("res://scripts/frontier_water.gdshader")
 water_material.set_shader_parameter("motion_rate",0.0 if game.reduced_motion else 1.0)
 water.material=water_material
 add_child(water)
 blocked_view=Sprite2D.new()
 blocked_view.centered=false
 blocked_view.scale=Vector2.ONE*Map.CELL
 blocked_view.texture_filter=CanvasItem.TEXTURE_FILTER_NEAREST
 blocked_view.z_index=-5
 blocked_view.visible=false
 add_child(blocked_view)
 environment_layer=Node2D.new()
 environment_layer.z_index=-8
 add_child(environment_layer)
 shadow=soft_texture(Color(0.035,0.045,0.025,0.5))
 cloud=soft_texture(Color(0.42,0.39,0.33,0.55))

func soft_texture(color:Color)->GradientTexture2D:
 var texture:=GradientTexture2D.new()
 texture.width=64
 texture.height=64
 texture.fill=GradientTexture2D.FILL_RADIAL
 texture.fill_from=Vector2(0.5,0.5)
 texture.fill_to=Vector2(1,0.5)
 var gradient:=Gradient.new()
 gradient.set_color(0,color)
 gradient.set_color(1,Color(color,0))
 texture.gradient=gradient
 return texture

func _draw()->void:
 if game==null or game.sim==null: return
 var draw_started:=Time.get_ticks_usec()
 var sim=game.sim
 visible_world=Rect2(game.camera_center-game.VIEW.size/(game.zoom*2),game.VIEW.size/game.zoom).grow(300)
 var entities:Array=[]
 if ground_revision!=sim.terrain_revision: configure_ground(sim.terrain_revision)
 blocked_view.visible=game.build_kind!=""
 if game.build_kind!="": draw_grid()
 if sim.terrain_revision==2:
  for mountain in mountain_sprites:
   if visible_world.intersects(mountain.rect): entities.append({"y":mountain.pos.y,"unique_mountain":mountain})
  for landmark in landmarks:
   if visible_world.grow(250).has_point(landmark.pos): entities.append({"y":landmark.pos.y,"landmark":landmark})
 elif sim.terrain_revision<2 and sim.mountains_enabled:
  for mountain in legacy_ridges:
   if visible_world.grow(300).has_point(mountain.pos): entities.append({"y":mountain.pos.y,"mountain":mountain})
 for i in Map.CLIFFS.size():
  var center:Vector2=Map.CLIFFS[i]
  if sim.terrain_revision<3 and visible_world.grow(400).has_point(center):entities.append({"y":center.y,"cliff":i,"pos":center})
 for prop in scenery:
  if not scenery_visible(prop): continue
  if visible_world.has_point(prop.pos): entities.append({"y":prop.pos.y,"prop":prop})
 for i in sim.resource_nodes.size():
  var d:Dictionary=sim.resource_nodes[i]
  if sim.terrain_revision >= 3 and sim.terrain_revision < Map.WORKYARD_REVISION and d.kind == "wood": continue
  # An occupied deposit is drawn with its producer, below the building sprite.
  if sim.deposit_owner(i)>=0: continue
  if visible_world.has_point(d.pos): entities.append({"y":d.pos.y,"deposit":i})
 for i in sim.buildings.size():
  var b=sim.buildings[i]
  if b!=null and visible_world.has_point(b.pos): entities.append({"y":b.pos.y,"building":i})
 for e in sim.enemies:
  var p:Vector2=sim.enemy_position(e)
  if visible_world.has_point(p): entities.append({"y":p.y,"enemy":e,"pos":p})
 for i in entities.size(): entities[i].order=i
 entities.sort_custom(func(a,b):return a.y<b.y if a.y!=b.y else a.order<b.order)
 drawn_entities=entities.size()
 for b in sim.buildings:
  if b==null or not visible_world.has_point(b.pos): continue
  if sim.terrain_revision >= Map.WORKYARD_REVISION and b.kind in ["wood", "stone"]: continue
  var dirt:Rect2=sim.building_foundation(b).grow(8) if b.kind=="wall" else Art.dirt_rect(sim.DEFINITIONS[b.kind].art,b.pos)
  draw_texture_rect(preload("res://assets/frontier/earth.png"),dirt,false,Color(0.83,0.85,0.75,0.85))
 # Keep ground shadows together so a horde does not switch textures per soldier.
 for entity in entities:
  if entity.has("enemy"):
   draw_texture_rect(shadow,Rect2(entity.pos-Vector2(28,9),Vector2(56,25)),false)
  elif entity.has("building"):
   var b:Dictionary=sim.buildings[entity.building]
   var radius:float=sim.footprint(b.kind)
   draw_texture_rect(shadow,Rect2(b.pos-Vector2(radius+35,27),Vector2(radius*2+70,70)),false)
 draw_boss_telegraphs()
 draw_rain_circles()
 if game.selected>=0 and game.selected<sim.buildings.size() and sim.buildings[game.selected]!=null:
  var b:Dictionary=sim.buildings[game.selected]
  if sim.DEFINITIONS[b.kind].has("range") and b.hp>0:
   draw_arc(b.pos,sim.stat(b,"range"),0,TAU,96,Color(0.93,0.77,0.38,0.24),1.3/game.zoom,true)
 for entity in entities:
  if entity.has("unique_mountain"):
   var item:Dictionary=entity.unique_mountain
   draw_texture_rect(UNIQUE_RIDGES[item.id],item.rect,false)
  elif entity.has("landmark"):
   var item:Dictionary=entity.landmark
   atlas_object(LANDMARKS,item.frame,Vector2i(3,2),item.pos,item.size,Vector2(0.5,0.87))
  elif entity.has("cliff"):
   atlas_object(CLIFF_ART,entity.cliff,Vector2i(3,1),entity.pos,Vector2(790,465),Vector2(0.5,0.72))
  elif entity.has("mountain"):
   var mountain:Dictionary=entity.mountain
   draw_texture_rect(MOUNTAINS,Rect2(mountain.pos-mountain.size*Vector2(0.5,0.86),mountain.size),false)
  elif entity.has("prop"):
   var item:Dictionary=entity.prop
   Art.prop(self,item.art,item.pos,item.scale,item.flip)
  elif entity.has("building"):
   var b:Dictionary=sim.buildings[entity.building]
   var deposit:int=sim.producer_deposit(b)
   if deposit >= 0 and (b.kind == "stone" or sim.terrain_revision < 3 or sim.terrain_revision >= Map.WORKYARD_REVISION): draw_deposit(deposit)
   draw_building(entity.building)
  elif entity.has("deposit"): draw_deposit(entity.deposit)
  else: draw_enemy(entity.enemy,entity.pos)
 draw_effects()
 draw_arrow_barrages()
 preview_range=0.0
 if game.build_kind!="" and game.placement_ready and sim.DEFINITIONS[game.build_kind].has("range"):
  preview_range=sim.stat(sim.make_building(game.build_kind,game.ghost),"range")
  draw_circle(game.ghost,preview_range,Color(0.85,0.73,0.35,0.07))
  draw_arc(game.ghost,preview_range,0,TAU,128,Color(0.96,0.82,0.4,0.85),2/game.zoom,true)
  draw_string(Body,game.ghost+Vector2(14,preview_range-12),"Range %d"%preview_range,HORIZONTAL_ALIGNMENT_LEFT,-1,13,Color("f3e6c2"))
 if game.build_kind=="wall" and not game.wall_points.is_empty():
  var preview:Dictionary=sim.wall_preview(game.wall_points)
  var tint:=Color(0.8,1,0.73,0.7) if preview.error=="" else Color(1,0.38,0.26,0.7)
  for p in preview.points:
   draw_rect(sim.foundation_rect(p,"wall"),Color(tint,0.16))
   draw_rect(sim.foundation_rect(p,"wall"),tint,false,1.5/game.zoom)
  Ramparts.preview(self,sim,preview.points,tint)
  for p in preview.skipped:
   draw_rect(sim.foundation_rect(p,"wall"),Color(0.9,0.25,0.16,0.12))
 elif game.build_kind!="" and game.placement_ready and visible_world.has_point(game.ghost):
  var error:String=sim.placement_error(game.ghost,game.build_kind)
  var tint:=Color(0.8,1,0.73,0.6) if error=="" and sim.can_afford(sim.DEFINITIONS[game.build_kind].cost) else Color(1,0.38,0.26,0.6)
  var foundation:Rect2=sim.foundation_rect(game.ghost,game.build_kind)
  draw_rect(foundation,Color(tint,0.17))
  draw_rect(foundation,tint,false,2/game.zoom)
  Art.building(self,sim.DEFINITIONS[game.build_kind].art,game.ghost,1,tint,sim.settlement_age)
 last_draw_us=Time.get_ticks_usec()-draw_started

func scenery_visible(prop:Dictionary)->bool:
 if not game.sim.vegetation_cleared(prop.pos): return true
 if not prop.protected: return false
 if prop.art==4: return true
 for i in game.sim.nearby_buildings(prop.pos,160):
  if game.sim.buildings[i].kind=="wood" and game.sim.foundation_rect(game.sim.buildings[i].pos,"wood").has_point(prop.pos): return false
 return true

func draw_grid()->void:
 var grid:float=game.sim.GRID_SIZE
 var layout:int=game.sim.terrain_revision
 if not terrain_overlays.has(layout):
  var field:=Map.terrain_field(layout)
  var pixels:=PackedByteArray()
  pixels.resize(field.size()*4)
  for i in field.size():
   pixels[i*4]=215
   pixels[i*4+1]=50
   pixels[i*4+2]=35
   pixels[i*4+3]=55 if field[i]>0 else 0
  var image:=Image.create_from_data(Map.GRID_WIDTH,Map.GRID_HEIGHT,false,Image.FORMAT_RGBA8,pixels)
  terrain_overlays[layout]=ImageTexture.create_from_image(image)
 blocked_view.texture=terrain_overlays[layout]
 for b in game.sim.buildings:
  if b==null or not visible_world.has_point(b.pos): continue
  var color:=Color(0.91,0.2,0.14,0.26) if b.hp>0 else Color(0.7,0.47,0.2,0.2)
  draw_rect(game.sim.building_foundation(b),color)
  draw_rect(game.sim.building_foundation(b),Color(color,0.85),false,1.2/game.zoom)
 var area:=Rect2(game.camera_center-game.VIEW.size/(game.zoom*2),game.VIEW.size/game.zoom)
 for x in range(maxi(0,floori(area.position.x/grid)),mini(int(Map.SIZE.x/grid),ceili(area.end.x/grid))+1):
  draw_line(Vector2(x*grid,maxf(0,area.position.y)),Vector2(x*grid,minf(Map.SIZE.y,area.end.y)),Color(0.91,0.86,0.65,0.16 if x%2 else 0.28),1/game.zoom)
 for y in range(maxi(0,floori(area.position.y/grid)),mini(int(Map.SIZE.y/grid),ceili(area.end.y/grid))+1):
  draw_line(Vector2(maxf(0,area.position.x),y*grid),Vector2(minf(Map.SIZE.x,area.end.x),y*grid),Color(0.91,0.86,0.65,0.16 if y%2 else 0.28),1/game.zoom)
 if game.build_kind in ["wood","stone"]:
  for i in game.sim.resource_nodes.size():
   var node:Dictionary=game.sim.resource_nodes[i]
   if node.kind!=game.build_kind or not area.grow(180).has_point(node.pos): continue
   var site:Rect2=game.sim.foundation_rect(game.sim.snap_position(node.pos,game.build_kind),game.build_kind)
   var allowed:bool=game.sim.placement_error(site.get_center(),game.build_kind)==""
   var color:=Color("78e698") if allowed else Color("d17152")
   for y in range(int(site.position.y),int(site.end.y),int(grid)):
    for x in range(int(site.position.x),int(site.end.x),int(grid)):
     var tile:=Rect2(x,y,grid,grid)
     draw_rect(tile,Color(color,0.34 if allowed else 0.15))
     draw_rect(tile,Color(color,0.85),false,1.2/game.zoom)
   draw_rect(site,color,false,2.5/game.zoom)

func draw_building(index:int)->void:
 var sim=game.sim
 var b:Dictionary=sim.buildings[index]
 if b.hp<=0: return
 var p:Vector2=b.pos
 var radius:float=sim.footprint(b.kind)
 if b.hp>0:
  var tint:=Color(0.94,0.96,0.89)
  if b.age<sim.build_time(b.kind): tint=Color(0.75,0.7,0.56,0.55+b.age/sim.build_time(b.kind)*0.45)
  var reveal:float=game.age_reveal_progress(b)
  if b.kind=="wall": draw_joined_wall(index,tint,reveal)
  elif reveal<1.0: Art.reveal_building(self,sim.DEFINITIONS[b.kind].art,p,tint,sim.settlement_age,game.previous_architecture,reveal)
  else: Art.building(self,sim.DEFINITIONS[b.kind].art,p,1,tint,sim.settlement_age)
  if not game.reduced_motion:
   var yard:bool=sim.terrain_revision>=Map.WORKYARD_REVISION and b.kind in ["wood","stone"]
   if not yard and b.kind in ["hall","wood","stone","market","workshop"]:
    var painted: Rect2 = Art.building_rect(sim.DEFINITIONS[b.kind].art,p,1,sim.settlement_age)
    smoke(painted.position + painted.size * Vector2(0.44,0.22),0.5)
   if b.kind in ["wood","stone","market"] and b.age >= sim.build_time(b.kind):
    var phase:float=game.animation_clock*0.55+index
    var worker:Vector2=p+Vector2(sin(phase)*65,24+cos(phase)*22)
    var facing_left := cos(phase) < 0
    var frame:=int(game.animation_clock*5+index)%4
    if yard:
     var stock := Vector2(109,14) if b.kind=="wood" else Vector2(-106,5)
     if sim.terrain_revision>=Map.REAR_WORKYARD_REVISION:
      stock=Vector2(60,5) if b.kind=="wood" else Vector2(73,-10)
     if sim.terrain_revision>=Map.ALIGNED_WORKYARD_REVISION:
      stock=Vector2(37,2) if b.kind=="wood" else Vector2(57,-24)
     var doorway := Vector2(-18,30) if b.kind=="wood" else Vector2(20,28)
     var progress:=sin(phase)
     worker = p + doorway.lerp(stock,smoothstep(-0.86,0.86,progress))
     facing_left = (stock.x-doorway.x)*cos(phase)<0
     if absf(progress)>=0.86: frame=0
    Art.unit(self,4,frame,worker,0.8,facing_left)
  if b.hp<sim.stat(b,"hp")*0.4 and not game.reduced_motion: smoke(p-Vector2(0,55),1.2)
 var selected:bool=index==game.selected
 if selected:
  ground_ring(p,radius+7,Color("d9bc71"))
 if selected or b.hp<sim.stat(b,"hp")*0.95:
  var bar_width:float=sim.building_foundation(b).size.x-8 if b.kind=="wall" else 84.0
  var top:Vector2=Vector2(p.x-42,Art.building_rect(sim.DEFINITIONS[b.kind].art,p,1,sim.settlement_age).position.y-13)
  if b.kind=="wall":
   top=Vector2(p.x-bar_width*0.5,Ramparts.visual_bounds(sim.building_foundation(b),sim.settlement_age).position.y-10)
  if b.hp<=0: top=p-Vector2(42,105)
  draw_rect(Rect2(top,Vector2(bar_width,6)),Color("242b20"))
  draw_rect(Rect2(top,Vector2(bar_width*clampf(b.hp/sim.stat(b,"hp"),0,1),6)),Color("9bac68") if b.hp>0 else Color("a45839"))
  if selected:
   var caption:String=sim.DEFINITIONS[b.kind].name
   if b.kind in ["arrow","cannon","hall"]: caption+=" · "+sim.AGE_NAMES[sim.settlement_age-1]
   else: caption+=" · %d"%b.level
   draw_string(Body,top-Vector2(0,7),caption,HORIZONTAL_ALIGNMENT_LEFT,-1,13,Color("f3e6c2"))

func draw_enemy(e:Dictionary,p:Vector2)->void:
 if bool(e.get("rallied",false)):
  ground_ring(p,24,Color(0.95,0.47,0.23,0.65))
 var row:int=UNIT_ROWS[e.kind]
 var frame:int=int(game.animation_clock*(10 if e.kind=="runner" else 6)+e.phase)%4
 if game.reduced_motion: frame=0
 var attack:int=Art.attack_frame(e,game.reduced_motion)
 if attack>=0:frame=attack
 Art.unit(self,row,frame,p,1.0,bool(e.get("facing_left",false)),Color.WHITE,attack>=0)
 if e.kind=="boss":
  var top:Vector2=p-Vector2(50,158)
  draw_string(Body,top-Vector2(0,7),"FINAL WARLORD" if bool(e.get("mission_boss",false)) else "WARLORD",HORIZONTAL_ALIGNMENT_LEFT,-1,14,Color("e8c477"))
  draw_rect(Rect2(top,Vector2(100,7)),Color("2b2520"))
  draw_rect(Rect2(top,Vector2(100*e.hp/e.max_hp,7)),Color("c26c4e"))
 elif e.hp<e.max_hp*0.97:
  draw_rect(Rect2(p-Vector2(17,102 if row in [2,5] else 83),Vector2(34,4)),Color("2b2520"))
  draw_rect(Rect2(p-Vector2(17,102 if row in [2,5] else 83),Vector2(34*e.hp/e.max_hp,4)),Color("ad6f4c"))

func atlas_object(texture:Texture2D,index:int,grid:Vector2i,position:Vector2,size:Vector2,pivot:Vector2=Vector2(0.5,0.84))->void:
 var cell:=Vector2(texture.get_size())/Vector2(grid)
 var region:=Rect2(Vector2(index%grid.x,index/grid.x)*cell,cell)
 draw_texture_rect_region(texture,Rect2(position-size*pivot,size),region)

func draw_deposit(index:int)->void:
 var node:Dictionary=game.sim.resource_nodes[index]
 if game.sim.terrain_revision>=Map.REAR_WORKYARD_REVISION:
  if node.kind=="wood":
   var stack:=Vector2(21,-23) if game.sim.terrain_revision>=Map.ALIGNED_WORKYARD_REVISION else Vector2(44,-8)
   atlas_object(WORKYARD_ART,0,Vector2i(2,1),node.pos+stack,Vector2(104,70),Vector2(0.5,1.0))
  else:
   var previous:Array=Map.back_workyards.nodes[index].pos
   var face:=Vector2(previous[0],previous[1])+Vector2(-100,-120)+Map.limestone_shift(game.sim.terrain_revision)
   draw_texture_rect(preload("res://assets/world/rear-limestone.webp"),Rect2(face,Vector2(264,94)),false)
  return
 if game.sim.terrain_revision >= Map.WORKYARD_REVISION:
  var wood:bool=node.kind=="wood"
  var stock:Vector2=node.pos+(Vector2(101,-15) if wood else Vector2(-108,-6))
  var size:=Vector2(99,66) if wood else Vector2(147,98)
  atlas_object(WORKYARD_ART,0 if wood else 1,Vector2i(2,1),stock,size,Vector2(0.5,1.0))
  return
 var art:Dictionary=Map.unique_resource(index,game.sim.terrain_revision)
 atlas_object(RESOURCE_ATLASES[int(art.atlas)],int(art.frame),Vector2i(3,2) if int(art.atlas)==4 else Vector2i(2,3),node.pos,art.size)

func draw_joined_wall(index:int,tint:Color,reveal:float=1.0)->void:
 var b:Dictionary=game.sim.buildings[index]
 var age:int=game.sim.settlement_age
 var height:float=Ramparts.AGE_HEIGHTS[age-1]
 if reveal<1.0:
  height=lerpf(Ramparts.AGE_HEIGHTS[age-2],height,smoothstep(0.0,1.0,reveal))
  if reveal<0.42: age-=1
 for point in game.sim.wall_tiles(b):
  Ramparts.piece(self,point,game.sim.wall_tile_neighbors(point),tint,age,height)

func draw_boss_telegraphs()->void:
 var abilities=game.sim.Abilities
 for enemy in game.sim.enemies:
  if enemy.kind!="boss" or enemy.hp<=0:continue
  var radius:float=abilities.WARCRY_RADIUS
  if not visible_world.grow(radius).has_point(enemy.pos):continue
  var glow:float=0.23 if game.reduced_motion else 0.18+0.06*sin(game.animation_clock*2.5)
  draw_circle(enemy.pos,radius,Color(0.82,0.34,0.12,0.025))
  draw_arc(enemy.pos,radius,0,TAU,96,Color(0.93,0.48,0.20,glow),1.4/game.zoom,true)
  if enemy.smash_left>0:
   var center:Vector2=enemy.smash_center
   var progress:float=1.0-float(enemy.smash_left)/abilities.SMASH_WINDUP
   draw_circle(center,abilities.SMASH_RADIUS,Color(0.95,0.23,0.10,0.12))
   draw_circle(center,abilities.SMASH_RADIUS*progress,Color(1.0,0.41,0.15,0.12))
   draw_arc(center,abilities.SMASH_RADIUS,0,TAU,72,Color(1.0,0.47,0.21,0.95),2.5/game.zoom,true)

func draw_rain_circles()->void:
 var radius:float=game.sim.Abilities.RAIN_RADIUS
 for rain in game.sim.arrow_rains:
  draw_circle(rain.pos,radius,Color(0.83,0.77,0.43,0.07))
  draw_arc(rain.pos,radius,0,TAU,96,Color(0.92,0.84,0.52,0.4),1.4/game.zoom,true)
 if game.ability_mode and game.ability_placed:
  var valid:bool=game.sim.rain_target_error(game.ability_target)==""
  var color:=Color("8bc5ce") if valid else Color("e39367")
  draw_circle(game.ability_target,radius,Color(color,0.09))
  draw_arc(game.ability_target,radius,0,TAU,96,Color(color,0.95),2/game.zoom,true)
  draw_circle(game.ability_target,4,Color(color,0.9))

func draw_arrow_barrages()->void:
 var radius:float=game.sim.Abilities.RAIN_RADIUS
 for rain in game.sim.arrow_rains:
  var age:float=game.sim.Abilities.RAIN_DURATION-rain.left
  var per_wave:int=12 if game.reduced_motion else 24
  for i in per_wave*6:
   var emitted:float=(i/per_wave)*0.45+(i%per_wave)*(0.024 if game.reduced_motion else 0.012)
   var flight:float=(age-emitted)/0.38
   if flight<0 or flight>1.55:continue
   var angle:float=i*2.39996322
   var landing:Vector2=rain.pos+Vector2.from_angle(angle)*sqrt(fposmod(i*0.618033+0.21,1.0))*radius*0.97
   var direction:=Vector2(110,430).normalized()
   if flight<=1:
    var tip:Vector2=landing-Vector2(110,430)*(1-flight)
    draw_line(tip,tip-direction*30,Color(0.21,0.17,0.1,0.8),3,true)
    draw_line(tip,tip-direction*29,Color("d7cba7"),1.2,true)
    draw_line(tip-direction*28,tip-direction*24+Vector2(-3,0),Color("c7b390"),1.4,true)
    draw_line(tip,tip-direction*6+Vector2(3,-1),Color("eee4c4"),2,true)
   else:
    var alpha:float=clampf((1.55-flight)/0.55,0,1)
    draw_line(landing,landing-direction*13,Color(0.74,0.67,0.43,alpha),1.3,true)
    draw_texture_rect(cloud,Rect2(landing-Vector2(12,8),Vector2(24,16)),false,Color(0.69,0.6,0.4,alpha*0.4))

func mask_texture(revision:int)->ImageTexture:
 if water_masks.has(revision): return water_masks[revision]
 var field:=Map.terrain_field(revision)
 var bytes:=PackedByteArray()
 bytes.resize(field.size())
 for i in field.size():bytes[i]=255 if field[i]==2 else 0
 var texture:=ImageTexture.create_from_image(Image.create_from_data(Map.GRID_WIDTH,Map.GRID_HEIGHT,false,Image.FORMAT_L8,bytes))
 water_masks[revision]=texture
 return texture

func configure_ground(revision:int)->void:
 ground_revision=revision
 var material:=ShaderMaterial.new()
 configure_environment(revision)
 if revision>=2:
  floor_source.texture=AUTHORED_FLOOR
  material.shader=preload("res://scripts/woodland_ground.gdshader") if revision>=3 else preload("res://scripts/authored_ground.gdshader")
  material.set_shader_parameter("micro_materials",preload("res://assets/frontier/terrain.png"))
  material.set_shader_parameter("water_mask",mask_texture(revision))
  if surface_mask==null:
   var bytes:PackedByteArray=Marshalls.base64_to_raw(Map.authored.get("surface_pixels",""))
   if bytes.size()==Map.GRID_WIDTH*Map.GRID_HEIGHT*4:
    surface_mask=ImageTexture.create_from_image(Image.create_from_data(Map.GRID_WIDTH,Map.GRID_HEIGHT,false,Image.FORMAT_RGBA8,bytes))
  if revision>=3 and woodland_surface==null:
   var bytes:PackedByteArray=Marshalls.base64_to_raw(Map.woodland.get("surface_pixels",""))
   if bytes.size()==Map.GRID_WIDTH*Map.GRID_HEIGHT*4:
    woodland_surface=ImageTexture.create_from_image(Image.create_from_data(Map.GRID_WIDTH,Map.GRID_HEIGHT,false,Image.FORMAT_RGBA8,bytes))
  material.set_shader_parameter("surface_mask",woodland_surface if revision>=3 else surface_mask)
  if revision>=Map.WORKYARD_REVISION:
   var rear:=revision>=Map.REAR_WORKYARD_REVISION
   var yard_data:Dictionary=Map.back_workyards if rear else Map.workyards
   var wear:Texture2D=preload("res://assets/world/back-workyard-wear.png") if rear else preload("res://assets/world/workyard-wear.png")
   if revision>=Map.ALIGNED_WORKYARD_REVISION:
    yard_data=Map.aligned_workyards
    wear=preload("res://assets/world/aligned-workyard-wear.png")
   var area:Array=yard_data.wear_bounds
   material.set_shader_parameter("workyard_area",Vector4(area[0],area[1],area[2],area[3]))
   material.set_shader_parameter("workyard_wear",wear)
   if rear:
    material.set_shader_parameter("use_rear_roads",true)
    material.set_shader_parameter("rear_roads",preload("res://assets/world/back-road.png"))
  water.texture=AUTHORED_FLOOR
  var bounds:Array=Map.authored.water_bounds
  var region:=Rect2(bounds[0],bounds[1],bounds[2],bounds[3])
  water.region_enabled=true
  water.region_rect=Rect2(region.position/Map.SIZE*Vector2(AUTHORED_FLOOR.get_size()),region.size/Map.SIZE*Vector2(AUTHORED_FLOOR.get_size()))
  water.position=region.position
  water.scale=Map.SIZE/Vector2(AUTHORED_FLOOR.get_size())
  var liquid:=ShaderMaterial.new()
  liquid.shader=preload("res://scripts/authored_water.gdshader")
  liquid.set_shader_parameter("water_mask",mask_texture(revision))
  liquid.set_shader_parameter("motion_rate",0.0 if game.reduced_motion else 1.0)
  water.material=liquid
 else:
  floor_source.texture=preload("res://assets/frontier/terrain.png")
  material.shader=preload("res://scripts/frontier_ground.gdshader")
  material.set_shader_parameter("terrain_materials",floor_source.texture)
  material.set_shader_parameter("water_materials",preload("res://assets/frontier/water.png"))
  material.set_shader_parameter("groves",PackedVector2Array(Map.GROVES))
  material.set_shader_parameter("cliffs",PackedVector2Array(Map.CLIFFS))
  material.set_shader_parameter("road",PackedVector2Array(Map.ROAD))
  material.set_shader_parameter("mountains_on",revision==1)
  var ridge_data:=PackedVector4Array()
  for rect in Map.MOUNTAIN_RECTS:ridge_data.append(Vector4(rect.position.x,rect.position.y,rect.size.x,rect.size.y))
  material.set_shader_parameter("ridge_rects",ridge_data)
  water.region_enabled=false
  water.texture=preload("res://assets/frontier/water.png")
  water.position=Vector2(5450,980)
  water.scale=Vector2(2100,1240)/Vector2(water.texture.get_size())
  var liquid:=ShaderMaterial.new()
  liquid.shader=preload("res://scripts/frontier_water.gdshader")
  liquid.set_shader_parameter("motion_rate",0.0 if game.reduced_motion else 1.0)
  water.material=liquid
 floor_source.scale=Vector2(ground_view.size)/Vector2(floor_source.texture.get_size())
 floor_source.material=material
 ground_view.render_target_update_mode=SubViewport.UPDATE_ONCE

func configure_environment(revision:int)->void:
 for node in environment_layer.get_children():
  environment_layer.remove_child(node)
  node.queue_free()
 if revision<3: return
 for region in Map.forest_regions(revision):
  var sprite:=Sprite2D.new()
  sprite.texture=load(region.texture)
  sprite.texture_repeat=CanvasItem.TEXTURE_REPEAT_DISABLED
  sprite.centered=false
  sprite.position=region.rect.position
  var source_size:Vector2=sprite.texture.get_size()
  if region.region.has_area():
   sprite.region_enabled=true
   sprite.region_rect=region.region
   source_size=region.region.size
  sprite.scale=region.rect.size/source_size
  environment_layer.add_child(sprite)
 if revision>=4:
  for item in Map.forest_infills():
   var sprite:=Sprite2D.new()
   sprite.texture=preload("res://assets/woodland/canopy-infill.png")
   sprite.texture_repeat=CanvasItem.TEXTURE_REPEAT_DISABLED
   sprite.position=item.pos
   sprite.scale=item.size/Vector2(sprite.texture.get_size())
   environment_layer.add_child(sprite)
 # All escarpments use the same grey limestone as the exposed resource outcrops.
 for ridge in Map.mountain_sprites():
  var sprite:=Sprite2D.new()
  sprite.texture=load("res://assets/woodland/%s.png"%ridge.id)
  sprite.texture_repeat=CanvasItem.TEXTURE_REPEAT_DISABLED
  sprite.centered=false
  sprite.position=ridge.rect.position
  sprite.scale=ridge.rect.size/Vector2(sprite.texture.get_size())
  environment_layer.add_child(sprite)
 for i in Map.CLIFFS.size():
  var sprite:=Sprite2D.new()
  var atlas:=AtlasTexture.new()
  atlas.atlas=RESOURCE_ATLASES[0]
  var cell_size:=Vector2(atlas.atlas.get_size())/Vector2(2,3)
  var frame:=3+i%3
  atlas.region=Rect2(Vector2(frame%2,frame/2)*cell_size,cell_size)
  sprite.texture=atlas
  sprite.texture_repeat=CanvasItem.TEXTURE_REPEAT_DISABLED
  sprite.centered=false
  sprite.position=Map.CLIFFS[i]-Vector2(395,335)
  sprite.scale=Vector2(790,465)/cell_size
  environment_layer.add_child(sprite)

func smoke(p:Vector2,scale_value:float)->void:
 for i in 3:
  var t:float=fmod(game.clock*0.23+i/3.0,1.0)
  var size:float=(18+t*38)*scale_value
  var at:Vector2=p+Vector2(t*25,-t*75)*scale_value
  draw_texture_rect(cloud,Rect2(at-Vector2.ONE*size/2,Vector2.ONE*size),false,Color(1,1,1,(1-t)*0.65))

func ground_ring(p:Vector2,radius:float,color:Color)->void:
 draw_set_transform(p,0,Vector2(1,0.45))
 draw_arc(Vector2.ZERO,radius,0,TAU,48,color,2/game.zoom,true)
 draw_set_transform(Vector2.ZERO)

func draw_effects()->void:
 for e in game.fx:
  var t:float=1-e.time/e.duration
  if e.type=="shot":
   var at:Vector2=e.from.lerp(e.pos,t)-Vector2(0,sin(t*PI)*(90 if e.cannon else 24))
   if e.cannon:
    draw_texture_rect(cloud,Rect2(at-Vector2(10,10),Vector2(20,20)),false,Color("12120e"))
   else: draw_line(at,at-(e.pos-e.from).normalized()*19,Color("dbc59a"),2,true)
  elif e.type=="kill":
   var elapsed:float=e.duration-e.time
   var fall:float=clampf((elapsed-0.24)/0.56,0,1)
   if elapsed<0.8:
    draw_set_transform(e.pos+Vector2(fall*14,0),fall*1.25,Vector2.ONE)
    Art.unit(self,UNIT_ROWS.get(e.get("kind","raider"),0),int(e.get("phase",0))%4,Vector2.ZERO,1,bool(e.get("facing_left",false)),Color(0.92-fall*0.3,0.89-fall*0.3,0.8-fall*0.3,1-fall))
    draw_set_transform(Vector2.ZERO)
   if e.has("gold"):
    var at:Vector2=e.pos+Vector2(-23,-110-t*30)
    Art.icon(self,2,Rect2(at,Vector2(20,20)),Color(1,1,1,1-t))
    draw_string(Body,at+Vector2(24,17),"+%d"%int(e.gold),HORIZONTAL_ALIGNMENT_LEFT,-1,18,Color(0.99,0.85,0.43,1-t))
   if elapsed>0.24:
    var size:float=25+fall*55
    draw_texture_rect(cloud,Rect2(e.pos-Vector2.ONE*size/2,Vector2.ONE*size),false,Color(0.7,0.56,0.37,1-fall))
  elif e.type=="ruin":
   var collapse:float=clampf((e.duration-e.time)/0.4,0,1)
   if collapse<1 and e.has("kind"):
    draw_set_transform(e.pos+Vector2(sin(game.clock*55)*2,0),0,Vector2(1,1-collapse*0.4))
    Art.building(self,game.sim.DEFINITIONS[e.kind].art,Vector2.ZERO,1,Color(0.9,0.85,0.72,1-collapse),game.sim.settlement_age)
    draw_set_transform(Vector2.ZERO)
   var size:float=60+t*200
   draw_texture_rect(cloud,Rect2(e.pos-Vector2.ONE*size/2-Vector2(0,t*30),Vector2.ONE*size),false,Color(0.7,0.6,0.45,1-t))
  elif e.type=="hit":
   var size:float=(30+t*100)*(2 if e.type=="ruin" else 0.5)
   draw_texture_rect(cloud,Rect2(e.pos-Vector2.ONE*size/2-Vector2(0,t*30),Vector2.ONE*size),false,Color(0.7,0.6,0.45,1-t))
  elif e.type=="smash":
   var radius:float=float(e.radius)*(0.3+t*0.85)
   draw_arc(e.pos,radius,0,TAU,72,Color(0.91,0.68,0.38,(1-t)*0.72),4*(1-t)+1,true)
   for i in 9:
    var at:Vector2=e.pos+Vector2.from_angle(i*TAU/9.0)*radius*0.7
    var size:float=42+85*t
    draw_texture_rect(cloud,Rect2(at-Vector2.ONE*size/2,Vector2.ONE*size),false,Color(0.72,0.56,0.36,(1-t)*0.6))
  elif e.type in ["gather","build"]:
   draw_string(Body,e.pos-Vector2(30,70+t*30),e.text,HORIZONTAL_ALIGNMENT_LEFT,-1,18,Color(0.95,0.86,0.6,1-t))
