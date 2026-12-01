extends SceneTree
const Sim=preload("res://scripts/simulation.gd")
const Map=preload("res://scripts/world_data.gd")
var checks:=0
var failures:=0
func _init()->void:call_deferred("run")
func check(ok:bool,label:String)->void:
 checks+=1
 if not ok:
  failures+=1
  printerr("FAIL: ",label)
func rich(layout:int=Map.AUTHORED_REVISION):
 var s=Sim.new(17,layout)
 s.resources={"wood":1e14,"stone":1e14,"gold":1e14}
 s.enemies.clear()
 s.spawn_remaining=0
 return s
func roundtrip(s):return Sim.restore(JSON.parse_string(JSON.stringify(s.snapshot(),"",true,true)))
func quiet_step(s,seconds:float)->void:
 s.spawn_remaining=0
 s.wave=int((s.elapsed+seconds)/s.WAVE_SECONDS)+1
 # Use short intervals when suppressing spawn fixtures across wave boundaries.
 s.step(seconds)
 s.enemies.clear()
 s.spawn_remaining=0
func check_workyard_update(layout:int)->void:
 var old=Sim.new(77,layout)
 old.step(0.05)
 var resumed=roundtrip(old)
 check(resumed!=null and resumed.terrain_revision==Map.ALIGNED_WORKYARD_REVISION,
   "An untouched two-yard opening receives the new founding sites on Continue")
 if resumed==null: return
 var stone:Vector2=resumed.resource_nodes[1].pos
 check(stone.x>Map.HALL.x and resumed.navigation.solid(Map.cell_of(stone)) and resumed.placement_error(stone,"stone")=="",
   "The adopted quarry can be built on its new foundation and blocks enemy navigation")
 check(old.resources==resumed.resources and is_equal_approx(old.elapsed,resumed.elapsed) and
   old.enemies[0].pos.is_equal_approx(resumed.enemies[0].pos) and old.rng.state==resumed.rng.state,
   "Adopting new sites preserves stock, live enemies, clock and random state")
 var fresh_again=roundtrip(resumed)
 check(fresh_again!=null and fresh_again.resource_nodes[1].pos==stone,"The adopted layout survives a second save")
 var east_edge:=stone+Vector2(70,50)
 check(old.navigation.passable(east_edge) and not resumed.navigation.passable(east_edge),"The new eastern edge was walkable in layout %d"%layout)
 old.enemies[0].pos=east_edge
 var in_battle=roundtrip(old)
 check(in_battle!=null and in_battle.terrain_revision==layout and in_battle.enemies[0].pos==east_edge,
   "A live enemy at the proposed rear foundation keeps its original terrain and position")
 old.enemies.clear()
 var old_stone:Vector2=old.resource_nodes[1].pos
 check(old.build_at(old_stone,"stone")=="","The original quarry is available in the previous layout")
 var established=roundtrip(old)
 check(established!=null and established.terrain_revision==layout and
   established.buildings[1].pos==old_stone and established.resource_nodes[1].pos==old_stone,
   "The update keeps an established quarry on its paid foundation")
func run()->void:
 for layout in [Map.WORKYARD_REVISION,Map.REAR_WORKYARD_REVISION]: check_workyard_update(layout)
 var s=Sim.new(7)
 check(s.resources=={"wood":450.0,"stone":320.0,"gold":360.0},"New settlements receive the doubled gold grant")
 var spent:Dictionary=s.snapshot()
 spent.resources.gold=17.0
 var spent_settlement=Sim.restore(spent)
 check(spent_settlement!=null and spent_settlement.resources.gold==17.0,"Continuing a settlement preserves its earned gold")
 check(s.terrain_revision==Map.ALIGNED_WORKYARD_REVISION and s.resource_nodes.size()==2,"New mission has a single timber site and rear quarry")
 check(s.buildings.size()==1 and s.enemies.size()==1 and s.enemies[0].progress==0,"Only the hall is prebuilt; enemies start at the western entrance")
 var resource_kinds:Array=[]
 for node in s.resource_nodes:resource_kinds.append(node.kind)
 resource_kinds.sort()
 check(resource_kinds==["stone","wood"],"One site supplies each producer type")
 check(not s.collect(0),"Resource sites remain noninteractive scenery")
 var gold:float=s.resources.gold
 s.enemies[0].hp=0
 s.step(0.05)
 check(s.kills==1 and s.resources.gold>=gold+2,"Enemy kills award gold")
 s=rich()
 for node in s.resource_nodes:
  check(s.build_at(node.pos,node.kind)=="","Every resource site accepts its producer: "+str(node.pos))
  var paid:Dictionary=s.resources.duplicate()
  check(s.build_at(node.pos,node.kind)!="" and s.resources==paid,"Each resource site permits one producer without double spending")
 check(s.buildings.size()==3,"The Hall and both producers coexist")
 check(s.build_at(Vector2(6100,2800),"stone")!="","Quarries cannot be placed on empty ground")
 check(s.build_at(s.buildings[2].pos,"wood")!="","Producers require the matching resource")
 s=rich()
 check(s.build_at(Vector2(6101,2802),"arrow")=="" and s.buildings[1].pos==Vector2(6120,2800),"Foundations snap to the visible grid")
 var stock:Dictionary=s.resources.duplicate()
 check(s.build_at(Vector2(6120,2800),"wall")!="" and s.resources==stock,"Overlapping foundations spend nothing")
 for point in [Vector2(10,10),Map.LAKE_CENTER,Map.CLIFFS[0]]:
  check(s.build_at(point,"arrow")!="","Boundary, water and rock reject foundations")
 var hidden:=0
 for pocket in Map.forest_pockets:
  var point:Vector2=pocket.pos.snapped(Vector2.ONE*40)
  if Map.cell_terrain(Map.cell_of(point),4) in [6,7]:
   hidden+=1
   check(s.build_at(point,"arrow")!="" and not s.navigation.passable(point),"Former forest hole blocks both construction and enemies")
 check(hidden>=8,"Former inaccessible resource hollows are closed")
 var safe:=true
 for i in Map.terrain_field(s.terrain_revision).size():
  if Map.terrain_field(s.terrain_revision)[i]==0 and not is_finite(s.navigation.costs[i]):safe=false
 check(safe,"Every open cell belongs to the connected attackable landscape")
 s=rich()
 var stroke:Array=s.wall_line(Vector2(6100,2800),Vector2(6340,2960))
 check(stroke.size()>1 and s.build_wall(stroke)=="","A confirmed wall stroke builds connected sections")
 var count:int=s.active_building_count()
 check(s.build_wall(stroke)!="" and s.active_building_count()==count,"Existing wall endpoints are reused")
 var corner:int=s.wall_at(stroke[2])
 check(s.wall_neighbors(corner).size()>=1,"Wall geometry receives shared neighboring pieces")
 var broke=rich()
 broke.resources={"wood":0.0,"stone":0.0,"gold":0.0}
 var before:Dictionary=broke.snapshot()
 check(broke.build_wall(stroke)!="" and broke.snapshot()==before,"Unaffordable strokes remain atomic")
 # A stroke through mountains uses just the available opening, filling its width.
 s=rich()
 var crossing:Array=s.wall_line(Vector2(4160,2400),Vector2(4160,3200))
 var preview:Dictionary=s.wall_preview(crossing)
 check(preview.error=="" and preview.count==12 and preview.skipped.size()>0,"Wall drag ignores red mountain cells and fits twelve single-cell sections across the pass")
 var charged:Dictionary=s.resources.duplicate()
 check(s.build_wall(crossing)=="" and s.active_building_count()==13,"Valid wall sections build despite skipped red endpoints")
 for i in 3:check(s.resources[Sim.RESOURCE_NAMES[i]]==charged[Sim.RESOURCE_NAMES[i]]-preview.cost[i],"Only eligible wall sections are charged")
 var edges:=0
 var Wall=load("res://scripts/wall_art.gd")
 s=rich()
 for y in range(2800,2881,40):
  for x in range(6000,6081,40):s.build_at(Vector2(x,y),"wall")
 for i in range(1,10):edges+=Wall.exposed_sides(s.wall_neighbors(i)).size()
 check(edges==12 and Wall.exposed_sides(s.wall_neighbors(5)).is_empty(),"A 3x3 wall mass has only twelve perimeter rails and no internal parapets")
 # Instant global upgrades spend once, preserve damage and affect future builds.
 s=rich()
 check(s.research_track("arrow_damage")!="","Upgrades require an operational Workshop")
 check(s.build_at(Vector2(5200,2800),"workshop")=="","Workshop footprint is buildable")
 check(s.research_track("arrow_damage")!="","Workshop construction must finish before upgrading")
 quiet_step(s,7)
 check(s.build_at(Vector2(6100,2800),"arrow")=="" and s.build_at(Vector2(6300,2800),"arrow")=="","Two standing towers share upgrades")
 var first:Dictionary=s.buildings[2]
 var second:Dictionary=s.buildings[3]
 first.hp=s.stat(first,"hp")*0.5
 var cost:Array=s.track_cost("arrow_damage")
 var damage_before:float=s.stat(first,"damage")
 var wood:float=s.resources.wood
 check(s.research_track("arrow_damage")=="" and s.resources.wood==wood-cost[0],"A global upgrade spends its displayed price once")
 check(s.stat(first,"damage")>damage_before and s.stat(first,"damage")==s.stat(second,"damage") and s.track_level("arrow_damage")==2,"All existing towers upgrade immediately without a timer")
 check(is_equal_approx(first.hp/s.stat(first,"hp"),0.5),"Instant upgrades preserve damage instead of granting free healing")
 check(s.start_research("wall")=="" and s.research_levels.wall==2,"Another type can upgrade immediately without a queue")
 check(s.build_at(Vector2(6500,2800),"arrow")=="" and s.stat(s.buildings[-1],"damage")==s.stat(first,"damage"),"Future towers inherit completed global upgrades")
 check(s.upgrade_at(2)!="","Defense upgrades stay in the Workshop")
 var saved=roundtrip(s)
 check(saved!=null and saved.tower_tracks==s.tower_tracks and saved.research_levels==s.research_levels,"Instant global levels survive JSON saves")
 var destroyer:Dictionary=s.spawn_enemy()
 destroyer.damage=1e9
 destroyer.cooldown=0
 s.attack_building(destroyer,1)
 check(s.research_track("arrow_damage")!="" and s.track_level("arrow_damage")==2,"Destroyed Workshop stops new purchases without losing completed upgrades")
 # Global defenses and independently upgraded buildings both retain the level cap.
 var progression=rich()
 progression.build_at(Vector2(5200,2800),"workshop")
 progression.buildings[1].age=10
 for kind in Sim.DEFINITIONS:
  if kind in ["arrow","cannon"]:continue # Specialization rank caps are tested separately.
  var local:bool=kind in Sim.LOCAL_UPGRADES
  var index:int=progression.buildings.size()
  if local:
   var building:Dictionary=progression.make_building(kind,Vector2(6200,2800))
   building.age=10
   progression.buildings.append(building)
  for level in range(2,101):
   var error:String=progression.upgrade_at(index) if local else progression.start_research(kind)
   check(error=="",kind+" purchases level "+str(level))
   var exemplar:Dictionary=progression.buildings[index] if local else progression.make_building(kind,Vector2(6000,2800))
   check(exemplar.level==level and is_finite(progression.stat(exemplar,"hp")) and progression.stat(exemplar,"hp")>0,kind+" level is finite")
  var error:String=progression.upgrade_at(index) if local else progression.start_research(kind)
  check(error!="",kind+" remains capped at 100")
  if local:check(progression.make_building(kind).level==1,kind+" replacement starts at level one")
 # Producer purchases affect one building, preserve damage, and survive mixed-level saves.
 s=rich()
 s.build_at(s.resource_nodes[1].pos,"stone")
 s.build_at(s.resource_nodes[0].pos,"wood")
 quiet_step(s,3)
 first=s.buildings[1]
 second=s.buildings[2]
 first.hp=s.stat(first,"hp")*0.5
 var local_cost:Array=s.upgrade_cost(first)
 wood=s.resources.wood
 check(s.upgrade_at(1)=="" and first.level==2 and second.level==1,"Quarry upgrades are local and require no Workshop")
 check(is_equal_approx(first.hp/s.stat(first,"hp"),0.5) and s.resources.wood==wood-local_cost[0],"Local upgrade pays its quote once and preserves damage")
 check(s.start_research("stone")!="","Workshop cannot buy producer levels")
 saved=roundtrip(s)
 check(saved!=null and saved.buildings[1].level==2 and saved.buildings[2].level==1,"Different local levels survive save/load")
 var hammer:Dictionary=s.spawn_enemy()
 hammer.damage=1e9
 hammer.cooldown=0
 s.attack_building(hammer,1)
 s.rebuild_building_grid()
 check(s.build_at(s.resource_nodes[1].pos,"stone")=="" and s.buildings[1].level==1,"A destroyed quarry is rebuilt on its site at level one")
 s=rich()
 s.build_at(s.resource_nodes[0].pos,"wood")
 s.apply_global_level("wood",4)
 var v09:Dictionary=s.snapshot()
 v09.version=8
 v09.trade_clock=7.0
 saved=Sim.restore(v09)
 check(saved!=null and saved.buildings[1].level==4 and saved.make_building("wood").level==1,"v0.9 producer levels are retained, with local replacement levels")
 check(saved!=null and not saved.snapshot().has("trade_clock"),"Removed Marketplace cooldown is cleared on old saves")
 # Marketplace restores the old passive output and exposes income upgrades.
 s=rich()
 s.build_at(Vector2(5200,2800),"market")
 check(is_equal_approx(s.income_rates().gold,0.1),"Marketplace construction does not produce gold")
 var before_orders:Dictionary=s.resources.duplicate()
 check(s.buy_supplies(1,"wood")!="" and s.resources==before_orders,"Unfinished Marketplace cannot issue supplies")
 s.buildings[1].age=10
 check(is_equal_approx(s.income_rates().gold,2.1),"Completed Marketplace restores 2 gold per second plus the Hall income")
 check(s.upgrade_at(1)=="" and is_equal_approx(s.income_rates().gold,2.0*1.08+0.1),"Marketplace local upgrade increases passive gold income")
 s.resources.gold=1000.0
 gold=s.resources.gold
 quiet_step(s,10)
 check(is_equal_approx(s.resources.gold-gold,(2.0*1.08+0.1)*10),"Passive upgraded gold is actually credited over time")
 s.resources={"wood":11.0,"stone":8.0,"gold":180.0}
 before_orders=s.resources.duplicate()
 check(s.buy_supplies(0,"wood")!="" and s.buy_supplies(1,"gold")!="" and s.resources==before_orders,
   "Only the selected Marketplace can sell permitted goods")
 check(s.buy_supplies(1,"wood")=="" and s.resources=={"wood":71.0,"stone":8.0,"gold":90.0},
   "The first order exchanges exactly 90 gold for 60 wood")
 check(s.buy_supplies(1,"stone")=="" and s.resources=={"wood":71.0,"stone":68.0,"gold":0.0},
   "A second immediate order can spend the final 90 gold on stone")
 s.resources.gold=89.999
 before_orders=s.resources.duplicate()
 check(s.buy_supplies(1,"wood")!="" and s.resources==before_orders,"An underfunded order leaves every stockpile intact")
 var market_reload=roundtrip(s)
 check(market_reload!=null and market_reload.resources==before_orders,"Delivered goods and gold debit survive save and reload")
 s.resources.gold=180.0
 s.defeated=true
 before_orders=s.resources.duplicate()
 check(s.buy_supplies(1,"wood")!="" and s.resources==before_orders,"A defeated settlement cannot purchase supplies")
 s.defeated=false
 s.clear_at(1)
 before_orders=s.resources.duplicate()
 check(s.buy_supplies(1,"stone")!="" and s.resources==before_orders,"The removed Marketplace cannot accept a stale order")
 # Regeneration is a permanent global upgrade; no manual repair or resurrection.
 s=rich()
 check(s.upgrade_regeneration()!="","Regeneration is unlocked at an operational Workshop")
 s.build_at(Vector2(5200,2800),"workshop")
 s.buildings[1].age=10
 s.build_at(Vector2(6100,2800),"arrow")
 var tower:Dictionary=s.buildings[2]
 tower.age=10
 tower.hp=100
 cost=s.regeneration_cost()
 wood=s.resources.wood
 check(s.upgrade_regeneration()=="" and s.resources.wood==wood-cost[0] and tower.hp==100,"Unlocking regeneration spends once and does not heal instantly")
 var hp:float=tower.hp
 quiet_step(s,10)
 check(is_equal_approx(tower.hp,hp+s.stat(tower,"hp")*s.regeneration_rate()*10),"Standing buildings heal automatically at the global rate")
 saved=roundtrip(s)
 check(saved!=null and saved.regeneration_level==1,"Regeneration survives save/reload")
 destroyer=s.spawn_enemy()
 destroyer.damage=1e9
 destroyer.cooldown=0
 s.attack_building(destroyer,1)
 hp=tower.hp
 quiet_step(s,1)
 check(tower.hp>hp,"Completed regeneration persists after Workshop destruction")
 check(s.upgrade_regeneration()!="","Further regeneration upgrades need a replacement Workshop")
 destroyer.cooldown=0
 s.attack_building(destroyer,2)
 quiet_step(s,1)
 check(s.buildings[2]==null,"Regeneration cannot revive destroyed structures")
 check(s.build_at(Vector2(6100,2800),"arrow")=="" and not s.buildings[1].has("repair_left"),"Destroyed foundations are reusable without manual repair state")
 progression=rich()
 progression.build_at(Vector2(5200,2800),"workshop")
 progression.buildings[1].age=10
 for level in range(1,101):
  check(progression.upgrade_regeneration()=="" and progression.regeneration_level==level,"Regeneration purchases global level "+str(level))
 check(progression.upgrade_regeneration()!="" and is_equal_approx(progression.regeneration_rate(),0.2),"Regeneration is capped at 100 and reaches 20 percent HP per second")
 check(is_equal_approx(progression.regeneration_rate(1),0.003) and progression.regeneration_rate(5)>0.01 and progression.regeneration_rate(50)>0.1,"Regeneration preserves its starting rate and grows materially faster")
 # Existing v0.8 paid work completes exactly once, preserving positions and HP.
 var legacy:Dictionary=saved.snapshot()
 legacy.version=7
 legacy.trade_clock=0.0
 legacy.erase("regeneration_level")
 legacy.erase("boss_intervals")
 legacy.research_job={"kind":"arrow","level":2,"duration":35.0,"remaining":20.0}
 legacy.buildings[2].hp=100
 legacy.buildings[2].repair_left=4.0
 legacy.buildings[2].repair_rate=10.0
 var migrated=Sim.restore(legacy)
 check(migrated!=null and migrated.research_levels.arrow==2,"An already-paid old research order finishes on migration without another charge")
 check(migrated!=null and is_equal_approx(migrated.buildings[2].hp,140*1.085),"Paid local repair remainder finishes once before upgrades preserve its damage fraction")
 check(migrated!=null and not migrated.snapshot().has("research_job") and not migrated.buildings[2].has("repair_left"),"New saves contain no research queue or manual repair jobs")
 # Real movement retaliates against the defense that fired, with walls respected.
 s=rich()
 s.build_at(Vector2(6520,3000),"arrow")
 s.buildings[1].age=10
 var enemy:Dictionary=s.spawn_enemy()
 enemy.pos=Vector2(6280,2800)
 enemy.hp=1e7
 enemy.max_hp=1e7
 var x_before:float=enemy.pos.x
 s.step(2)
 check(enemy.get("anger",-1)==1 and enemy.pos.x>x_before,"An attacked raider turns away from the Hall toward the firing tower")
 check(s.navigation.passable(enemy.pos),"Retaliation remains on passable terrain")
 s=rich()
 s.build_at(Vector2(6520,3000),"arrow")
 s.buildings[1].age=10
 s.build_wall(s.wall_line(Vector2(6400,2800),Vector2(6400,3040)))
 enemy=s.spawn_enemy()
 enemy.pos=Vector2(6280,2800)
 enemy.hp=1e7
 enemy.max_hp=1e7
 enemy.damage=0.01
 for tick in 100: s.step(0.05)
 check(enemy.pos.x<6400 and enemy.target>=2 and s.buildings[enemy.target].hp<s.stat(s.buildings[enemy.target],"hp"),
   "Retaliating enemies damage a blocking wall before reaching the tower")
 # Producers in legacy outposts remain vulnerable beside their resource cores.
 s=rich(5)
 s.build_at(s.resource_nodes[2].pos,"wood")
 enemy=s.spawn_enemy()
 enemy.pos=s.buildings[1].pos+Vector2(-110,0)
 enemy.damage=100
 enemy.cooldown=0
 hp=s.buildings[1].hp
 s.step(0.1)
 check(s.buildings[1].hp<hp,"Raiders attack exposed producers instead of ignoring their blocked deposit cells")
 # All four exposed sites attract enemies from a distance and remain reachable.
 for node in Map.resource_nodes(5):
  if node.zone!="outpost": continue
  s=rich(5)
  s.build_at(node.pos,node.kind)
  var producer:Dictionary=s.buildings[1]
  enemy=s.spawn_enemy()
  enemy.pos=s.navigation.nearest_open(node.pos+Vector2(-720,0))
  enemy.hp=1e8
  enemy.max_hp=1e8
  var initial_hp:float=producer.hp
  var passable:=true
  for tick in 1200:
   s.step(0.05)
   passable=passable and s.navigation.passable(enemy.pos)
   s.enemies=[enemy]
   s.spawn_remaining=0
   if producer.hp<initial_hp:break
  check(producer.hp<initial_hp,"Long-range aggro reaches exposed "+node.kind+" at "+str(node.pos))
  check(passable,"Producer approach never crosses blocked terrain")
 s=rich(5)
 s.build_at(s.resource_nodes[2].pos,"wood")
 s.build_at(s.resource_nodes[6].pos,"stone")
 enemy=s.spawn_enemy()
 enemy.pos=s.navigation.nearest_open(Vector2(3200,2920))
 s.step(0.05)
 var victim:int=enemy.get("anger",-1)
 check(victim in [1,2],"Nearby exposed producers are acquired proactively")
 enemy.damage=1e9
 enemy.cooldown=0
 s.attack_building(enemy,victim)
 enemy.producer_scan=0
 s.step(0.05)
 check(enemy.get("anger",-1)==(2 if victim==1 else 1),"After one outpost falls, enemies acquire the other producer")
 s.build_at(Vector2(4000,2800),"arrow")
 var defense:int=s.buildings.size()-1
 s.provoke(enemy,defense)
 check(enemy.anger==defense and enemy.anger_source=="defense","A firing defense can interrupt producer aggro")
 # Elites use ordinary damage; their health and attack alone make them stronger.
 s=rich()
 s.wave=5
 s.spawn_remaining=s.wave_size(5)
 var elite:Dictionary=s.spawn_enemy()
 check(elite.kind=="elite" and elite.hp>Sim.DEFINITIONS.cannon.damage*3,"First great horde contains an elite with enough health for several cannon hits")
 var elite_damage:float=elite.damage
 var elite_hp:float=elite.hp
 s.wave=1
 var normal:Dictionary=s.spawn_enemy()
 check(elite_damage>normal.damage and elite_hp>normal.hp*5,"Elites have greater health and attack than ordinary raiders")
 s=rich()
 s.build_at(Vector2(6200,2800),"cannon")
 s.buildings[1].age=10
 s.wave=5
 s.elapsed=120
 s.spawn_remaining=s.wave_size(5)
 elite=s.spawn_enemy()
 elite.pos=Vector2(5900,2800)
 hp=elite.hp
 s.spawn_remaining=0
 s.step(0.2)
 check(elite.hp>0 and is_equal_approx(hp-elite.hp,s.stat(s.buildings[1],"damage")),"Cannon damage is unmodified and a fresh elite survives its first shell")
 # Boss intervals escalate and only killing the unique final boss can win.
 var schedule=rich()
 schedule.elapsed=299.95
 schedule.wave=10
 schedule.step(0.05)
 var first_boss:Dictionary={}
 for e in schedule.enemies:
  if e.kind=="boss":first_boss=e
 check(not first_boss.is_empty() and first_boss.boss_rank==1 and schedule.boss_intervals==1,"First miniboss enters at five minutes")
 var resumed=roundtrip(schedule)
 check(resumed!=null,"Miniboss state survives JSON restoration")
 resumed.step(0.05)
 var bosses:=0
 for e in resumed.enemies:
  if e.kind=="boss":bosses+=1
 check(bosses==1,"Reloading a miniboss boundary never duplicates its spawn")
 schedule=rich()
 schedule.elapsed=599.95
 schedule.wave=20
 schedule.boss_intervals=1
 schedule.step(0.05)
 var second_boss:Dictionary={}
 for e in schedule.enemies:
  if e.kind=="boss":second_boss=e
 check(second_boss.hp>first_boss.hp*2 and second_boss.damage>first_boss.damage*1.5,"Ten-minute miniboss has stronger health and attack")
 schedule=rich()
 schedule.elapsed=899.95
 schedule.wave=30
 schedule.boss_intervals=2
 schedule.step(0.05)
 var final_enemy:Dictionary={}
 for e in schedule.enemies:
  if e.get("mission_boss",false):final_enemy=e
 check(not final_enemy.is_empty() and schedule.final_boss_id==final_enemy.id and schedule.boss_intervals==3,"Final Warlord enters at fifteen minutes with a unique saved identity")
 check(final_enemy.hp>second_boss.hp*4 and final_enemy.damage>second_boss.damage*3,"Final Warlord is substantially stronger than the second miniboss")
 check(not schedule.victory,"Reaching fifteen minutes never awards victory")
 schedule.step(2)
 check(schedule.elapsed>900 and not schedule.victory,"The battle continues beyond the final-boss arrival")
 resumed=roundtrip(schedule)
 check(resumed!=null and not resumed.victory and resumed.final_boss_id==schedule.final_boss_id,"Reloading after fifteen minutes preserves an unfinished boss fight")
 resumed.step(0.05)
 bosses=0
 for e in resumed.enemies:
  if e.get("mission_boss",false):
   bosses+=1
   final_enemy=e
 check(bosses==1,"Reloading the final encounter cannot spawn a second final boss")
 var earlier:Dictionary=resumed.spawn_enemy(0.0,"boss",1)
 earlier.hp=0
 resumed.step(0.05)
 check(not resumed.victory,"Killing an earlier miniboss cannot complete the mission")
 resumed.build_at(Vector2(6100,2800),"arrow")
 var finisher:Dictionary=resumed.buildings[-1]
 finisher.age=10
 finisher.cooldown=0
 final_enemy.pos=Vector2(6300,2800)
 final_enemy.hp=1
 resumed.step(0.05)
 check(resumed.victory and resumed.final_boss_defeated and resumed.buildings[0].hp>0,"Actual tower damage kills the final boss and awards victory with the Hall alive")
 var completed=roundtrip(resumed)
 check(completed!=null and completed.victory and completed.final_boss_defeated,"Boss-kill victory survives a disk-style round trip")
 completed.victory_seen=true
 completed.step(0.1)
 check(completed.elapsed>900 and completed.victory,"Endless survival continues after the boss-kill victory")
 schedule=rich()
 schedule.elapsed=1199.95
 schedule.wave=40
 schedule.boss_intervals=3
 schedule.legacy_completion=true
 schedule.victory=true
 schedule.victory_seen=true
 schedule.step(0.05)
 var endless_boss:Dictionary={}
 for e in schedule.enemies:
  if e.kind=="boss":endless_boss=e
 check(endless_boss.boss_rank==4 and not endless_boss.mission_boss and endless_boss.hp>second_boss.hp,"Twenty-minute endless miniboss continues escalating")
 # A full population cannot make the final encounter disappear or time-win.
 schedule=rich()
 schedule.elapsed=900
 schedule.wave=31
 schedule.boss_intervals=2
 var crowd:Dictionary=schedule.spawn_enemy()
 schedule.enemies.resize(Sim.MAX_ENEMIES)
 schedule.enemies.fill(crowd)
 schedule.spawn_due_boss()
 check(schedule.final_boss_id==0 and not schedule.victory,"A full population queues the final boss without granting victory")
 schedule.enemies.pop_back()
 schedule.spawn_due_boss()
 check(schedule.enemies[-1].mission_boss and schedule.final_boss_id>0,"The final boss takes the first available population slot")
 # Simultaneous Hall loss takes priority over a final-boss death.
 schedule=rich()
 schedule.elapsed=899.95
 schedule.wave=30
 schedule.boss_intervals=2
 schedule.step(0.05)
 for e in schedule.enemies:
  if e.mission_boss:e.hp=0
 var killer:Dictionary=schedule.spawn_enemy()
 killer.pos=schedule.buildings[0].pos+Vector2(150,0)
 killer.cooldown=0
 killer.damage=1e9
 schedule.step(0.05)
 check(schedule.defeated and schedule.final_boss_defeated and not schedule.victory,"Hall destruction and boss death in one step remain defeat")
 var lost=roundtrip(schedule)
 check(lost!=null and lost.defeated and not lost.victory,"Reload cannot turn a simultaneous defeat into victory")
 # Old saves keep real prior completion; an unfinished late save gets one final boss.
 schedule=rich()
 var old_save:Dictionary=schedule.snapshot()
 old_save.version=9
 old_save.elapsed=920.0
 old_save.wave=31
 old_save.boss_intervals=3
 old_save.victory_seen=false
 var late=Sim.restore(old_save)
 check(late!=null and not late.victory and not late.legacy_completion,"Old unfinished post-fifteen-minute save does not win from time")
 late.step(0.05)
 check(late.final_boss_id>0 and not late.victory,"An unfinished late legacy save receives a final encounter")
 old_save.victory_seen=true
 var old_endless=Sim.restore(old_save)
 check(old_endless!=null and old_endless.victory and old_endless.legacy_completion,"Previously completed legacy endless saves keep their earned victory")
 old_endless.step(0.05)
 check(old_endless.final_boss_id==0,"Legacy completion never forces a new final encounter")
 # Facing follows actual movement and attacks retain original damage cadence.
 schedule=rich()
 var walker:Dictionary=schedule.spawn_enemy()
 walker.pos=Vector2(6200,2800)
 var previous_x:float=walker.pos.x
 schedule.step(0.05)
 check(walker.pos.x<previous_x and walker.facing_left,"An enemy walking left actually mirrors left")
 walker.pos=Vector2(1000,2700)
 previous_x=walker.pos.x
 schedule.step(0.05)
 check(walker.pos.x>previous_x and not walker.facing_left,"An enemy walking right switches back")
 walker.pos=Vector2(6200,2800)
 schedule.step(0.05)
 walker.hp=0
 schedule.step(0.05)
 var death_facing:=false
 for event in schedule.events:
  if event.type=="kill":death_facing=event.get("facing_left",false)
 check(death_facing,"Death effects retain the last left-facing direction")
 for kind in ["raider","runner","brute","siege","elite","boss"]:
  schedule=rich()
  schedule.build_at(Vector2(6100,2800),"wall")
  var actor:Dictionary=schedule.spawn_enemy(0.0,kind)
  actor.pos=Vector2(6165,2800)
  actor.cooldown=0
  if kind=="boss":actor.smash_clock=3.0 # Inspect ordinary melee between special attacks.
  var initial_wall_hp:float=schedule.buildings[1].hp
  schedule.attack_building(actor,1)
  check(actor.attacking and actor.facing_left and is_equal_approx(actor.attack_left,0.66),kind+" starts an anchored, target-facing attack animation")
  check(is_equal_approx(initial_wall_hp-schedule.buildings[1].hp,actor.damage) and is_equal_approx(actor.cooldown,1.15),kind+" keeps its original hit damage and cadence")
  var after_hit:float=schedule.buildings[1].hp
  schedule.attack_building(actor,1)
  check(schedule.buildings[1].hp==after_hit,kind+" animation never applies an extra hit")
  var posed=roundtrip(schedule)
  check(posed!=null and posed.enemies[0].facing_left and posed.enemies[0].attacking and is_equal_approx(posed.enemies[0].attack_left,0.66),kind+" facing and attack pose survive save/load")
 # Save validation, actual legacy fixture, and exact fifteen-minute/endless rules.
 saved=roundtrip(s)
 check(saved!=null and saved.enemies[0].kind=="elite","Elite state survives a save round trip")
 var bad:Dictionary=s.snapshot()
 bad.research_levels.arrow=101
 check(Sim.restore(bad)==null,"Corrupt global research levels are rejected")
 bad=s.snapshot()
 bad.regeneration_level=101
 check(Sim.restore(bad)==null,"Corrupt regeneration levels are rejected")
 bad=s.snapshot()
 bad.elapsed=920.0
 bad.wave=31
 bad.boss_intervals=3
 bad.victory=true
 check(Sim.restore(bad)==null,"A post-deadline victory without a final kill is rejected")
 bad=completed.snapshot()
 bad.final_boss_defeated=false
 check(Sim.restore(bad)==null,"Missing living final boss cannot silently complete the mission")
 bad=late.snapshot()
 bad.enemies.append(bad.enemies[-1].duplicate(true))
 check(Sim.restore(bad)==null,"Duplicate final-boss identities are rejected")
 bad=s.snapshot()
 bad.enemies[0].facing_left="left"
 check(Sim.restore(bad)==null,"Malformed facing state is rejected")
 bad=s.snapshot()
 bad.enemies[0].attack_left=20.0
 check(Sim.restore(bad)==null,"Malformed attack animation clocks are rejected")
 var old=Sim.restore(JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/frontier-preview.json")))
 check(old!=null and old.buildings[1].pos==Vector2(4544,3264),"Legacy free-position settlements retain their foundations")
 check(Sim.restore({"version":1})==null,"Malformed prototype saves do not corrupt the frontier")
 print("RESULT: %d checks, %d failures"%[checks,failures])
 quit(1 if failures else 0)
