extends Control
## Full-screen RTS presentation. World coordinates remain independent of the HUD.
const Sim=preload("res://scripts/simulation.gd")
const Map=preload("res://scripts/world_data.gd")
const Art=preload("res://scripts/frontier_art.gd")
const Ramparts=preload("res://scripts/wall_art.gd")
const Body=preload("res://assets/fonts/Body.ttf")
const Title=preload("res://assets/fonts/Title.ttf")
const MENU=preload("res://assets/frontier/menu.png")
const IVORY=Color("eee3c9")
const GOLD=Color("d5b775")
const MUTED=Color("b2af9a")
const GREEN=Color("aabd7c")
const RED=Color("df9573")
const VIEW=Rect2(0,84,1104,726)
const MINIMAP=Rect2(22,648,226,140)
const ORDER=["wood","stone","arrow","wall","cannon","market","workshop"]
const RESEARCH_ORDER=["arrow","cannon","wall","regeneration"]
const PROJECT_STATS={"damage":"Damage","range":"Range","period":"Shot interval","splash":"Blast radius"}
const RESOURCE_BUILDINGS=["wood","stone","market"]
const SAVE_PATH="user://frontier-settlement.json"
const SETTINGS_PATH="user://settings.json"
var sim
var screen:="menu"
var return_screen:="menu"
var selected:=-1
var research_kind:="arrow"
var workshop_tab:="research"
var hall_tab:="age"
var hall_preview_index:=0
var tower_project={"arrow":"arrow_damage","cannon":"cannon_damage"}
var last_upgraded_project:=""
var project_glow_until:=0.0
var build_kind:=""
var ability_mode:=false
var ability_placed:=false
var ability_target:=Vector2.ZERO
var placement_ready:=false
var wall_points:Array=[]
var wall_anchor:=Vector2.ZERO
var wall_drawing:=false
var ghost:=Map.HALL-Vector2(220,0)
var camera_center:=Map.HALL-Vector2(110,0)
var zoom:=0.85
var world_container:Control
var world:Node2D
var buttons:Array=[]
var mouse:=Vector2(-100,-100)
var clock:=0.0
var accumulator:=0.0
const SPEEDS:=[1,2,5,10]
var speed:=1
var autosave:=0.0
var fx:Array=[]
var toast:=""
var toast_left:=0.0
var sound_on:=true
var music_on:=true
var reduced_motion:=false
var save_available:=false
var best:=0.0
var victory_count:=0
var sfx_player:AudioStreamPlayer
var music_player:AudioStreamPlayer
var sounds:Dictionary={}
var license_label:RichTextLabel
var pointer_down:=false
var pointer_start:=Vector2.ZERO
var dragged:=false
var touches:Dictionary={}
var control_finger:=-1
var pressed_control:Dictionary={}
var pinch_distance:=0.0
var confirm_index:=-1
var hover_time:=0.0
var last_simulation_us:=0
var animation_clock:=0.0
const AGE_REVEAL_SECONDS:=0.85
var age_reveal_left:=0.0
var age_reveal_at:=0.0
var previous_architecture:Dictionary={}

func _ready()->void:
 get_tree().auto_accept_quit=false
 get_tree().quit_on_go_back=false
 load_settings()
 load_saved_game()
 world_container=Control.new()
 world_container.position=VIEW.position
 world_container.size=VIEW.size
 world_container.clip_contents=true
 world_container.mouse_filter=Control.MOUSE_FILTER_IGNORE
 world_container.z_index=-1
 add_child(world_container)
 world=Node2D.new()
 world.set_script(preload("res://scripts/frontier_view.gd"))
 world.game=self
 world_container.add_child(world)
 sfx_player=AudioStreamPlayer.new()
 sfx_player.volume_db=-12
 add_child(sfx_player)
 for key in ["click","build","gather","cannon","victory","defeat"]:
  sounds[key]=load("res://assets/audio/%s.wav"%key)
 music_player=AudioStreamPlayer.new()
 music_player.volume_db=-22
 add_child(music_player)
 var music:AudioStreamOggVorbis=load("res://assets/audio/hearth.ogg")
 music.loop=true
 music_player.stream=music
 if music_on: music_player.play()
 license_label=RichTextLabel.new()
 license_label.position=Vector2(363,291)
 license_label.size=Vector2(714,271)
 license_label.mouse_filter=Control.MOUSE_FILTER_STOP
 license_label.add_theme_font_override("normal_font",Body)
 license_label.add_theme_font_size_override("normal_font_size",13)
 license_label.add_theme_color_override("default_color",MUTED)
 license_label.text="GODOT ENGINE — MIT LICENSE\n\n"+Engine.get_license_text()+"\n\nTHIRD-PARTY NOTICES\n\n"+str(Engine.get_license_info())+"\n\nNOTO FONTS — SIL OPEN FONT LICENSE\n\n"+FileAccess.get_file_as_string("res://assets/fonts/OFL.txt")
 license_label.visible=false
 add_child(license_label)
 if "--mission" in OS.get_cmdline_user_args(): start_mission()
 apply_camera()

func _process(delta:float)->void:
 clock+=delta
 hover_time+=delta
 toast_left=maxf(0,toast_left-delta)
 license_label.visible=screen=="credits"
 world_container.visible=screen not in ["menu","briefing","confirm"] and not (screen in ["settings","credits","guide"] and return_screen=="menu")
 last_simulation_us=0
 if screen=="mission" and sim!=null:
  var pan:=Vector2.ZERO
  if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT): pan.x-=1
  if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT): pan.x+=1
  if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP): pan.y-=1
  if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN): pan.y+=1
  if pan!=Vector2.ZERO:
   camera_center+=pan.normalized()*delta*850/zoom
   apply_camera()
  accumulator+=minf(delta,0.15)*speed
  var simulation_started:=Time.get_ticks_usec()
  while accumulator>=0.05:
   sim.step(0.05)
   accumulator-=0.05
   consume_events()
   if sim.defeated or (sim.victory and not sim.victory_seen): break
  last_simulation_us=Time.get_ticks_usec()-simulation_started
  autosave+=delta
  if autosave>=10:
   save_game()
   autosave=0
  if sim.defeated:
   screen="defeat"
   save_game()
   play_sound("defeat")
  elif sim.victory and not sim.victory_seen:
   screen="victory"
   sim.victory_seen=true
   victory_count+=1
   save_game()
   play_sound("victory")
 if sim!=null: animation_clock=sim.elapsed
 if age_reveal_left>0:
  if reduced_motion: clear_age_reveal()
  elif screen=="mission":
   age_reveal_left=maxf(0.0,age_reveal_left-delta)
   if is_zero_approx(age_reveal_left): clear_age_reveal()
 var effect_delta:float=delta if screen in ["mission","victory","defeat"] else 0.0
 for i in range(fx.size()-1,-1,-1):
  fx[i].time-=effect_delta*(speed if fx[i].type=="smash" and screen=="mission" else 1)
  if fx[i].time<=0: fx.remove_at(i)
 mouse_default_cursor_shape=Control.CURSOR_ARROW
 for b in buttons:
  if b.rect.has_point(mouse) and b.enabled: mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND
 if world_container.visible: world.queue_redraw()
 queue_redraw()

func _notification(what:int)->void:
 if what==NOTIFICATION_APPLICATION_PAUSED or what==NOTIFICATION_APPLICATION_FOCUS_OUT:
  if screen=="mission": screen="pause"
  pointer_down=false
  touches.clear()
  clear_pressed_control()
  pinch_distance=0
  wall_drawing=false
  if is_node_ready(): save_game()
 if what==NOTIFICATION_APPLICATION_RESUMED and world!=null:
  world.ground_view.render_target_update_mode=SubViewport.UPDATE_ONCE
 if what==NOTIFICATION_WM_CLOSE_REQUEST:
  save_game()
  get_tree().quit()
 if what==NOTIFICATION_WM_GO_BACK_REQUEST: go_back()

func _exit_tree()->void:
 # These reusable styles belong to the current presentation, not the engine lifetime.
 Art.style_cache.clear()

func _input(event:InputEvent)->void:
 if event is InputEventMouseMotion:
  mouse=event.position
  hover_time=0
  if pointer_down:
   if mouse.distance_to(pointer_start)>8: dragged=true
   if dragged:
    if wall_drawing: update_wall(event.position)
    else:
     camera_center-=event.relative/zoom
     apply_camera()
  elif screen=="mission" and VIEW.has_point(mouse): ghost=sim.snap_position(screen_to_world(mouse),build_kind) if not placement_ready else ghost
 if event is InputEventMouseButton:
  mouse=event.position
  if event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN] and screen=="mission" and VIEW.has_point(mouse):
   zoom_at(mouse,zoom*(1.13 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1/1.13))
  if event.pressed and event.button_index==MOUSE_BUTTON_RIGHT:
   build_kind=""
   ability_mode=false
   ability_placed=false
  if event.button_index==MOUSE_BUTTON_LEFT:
   if event.pressed:
    if click_ui(mouse): return
    if screen=="mission" and VIEW.has_point(mouse):
     pointer_down=true
     dragged=false
     pointer_start=mouse
     if build_kind=="wall": begin_wall(mouse)
   elif pointer_down:
    pointer_down=false
    if wall_drawing: finish_wall(mouse)
    elif not dragged and VIEW.has_point(mouse): click_world(mouse)
 if event is InputEventScreenTouch:
  if event.index==control_finger and not event.pressed:
   var control:=pressed_control
   clear_pressed_control()
   var current:=control_at(event.position)
   if event.canceled or control.is_empty() or current.is_empty(): return
   if control.enabled and current.enabled and control.action==current.action and control.rect==current.rect:
    play_sound("click")
    act(control.action)
   return
  if event.pressed:
   if control_finger>=0:
    pressed_control={}
    return
   var control:=control_at(event.position)
   if not control.is_empty():
    if touches.is_empty():
     pressed_control=control
     control_finger=event.index
    return
   if screen!="mission" or not VIEW.has_point(event.position): return
   if MINIMAP.has_point(event.position):
    if touches.is_empty(): click_ui(event.position)
    return
   touches[event.index]=event.position
   if touches.size()==1:
    pointer_down=true
    pointer_start=event.position
    dragged=false
    if pointer_down and build_kind=="wall": begin_wall(event.position)
   elif touches.size()==2:
    if wall_drawing:
     wall_drawing=false
     wall_points.clear()
     placement_ready=false
    dragged=true
    var points:Array=touches.values()
    pinch_distance=points[0].distance_to(points[1])
  else:
   if not touches.has(event.index): return
   touches.erase(event.index)
   if touches.is_empty():
    if event.canceled:
     if wall_drawing:
      wall_drawing=false
      wall_points.clear()
      placement_ready=false
    elif wall_drawing: finish_wall(event.position)
    elif pointer_down and not dragged and VIEW.has_point(event.position): click_world(event.position)
    pointer_down=false
    pinch_distance=0
 if event is InputEventScreenDrag and event.index==control_finger:
  if not pressed_control.is_empty() and not pressed_control.rect.has_point(event.position):
   pressed_control={}
  return
 if event is InputEventScreenDrag and touches.has(event.index):
  var old_points:Array=touches.values()
  var old_center:Vector2=Vector2.ZERO
  for point in old_points: old_center+=point
  old_center/=old_points.size()
  touches[event.index]=event.position
  if not pointer_down or screen!="mission": return
  if touches.size()>=2:
   var points:Array=touches.values()
   var center:Vector2=(points[0]+points[1])/2
   var distance:float=points[0].distance_to(points[1])
   camera_center-=(center-old_center)/zoom
   if pinch_distance>0: zoom_at(center,zoom*distance/pinch_distance)
   pinch_distance=distance
   dragged=true
  else:
   if event.position.distance_to(pointer_start)>8: dragged=true
   if wall_drawing: update_wall(event.position)
   elif dragged:
    camera_center-=event.relative/zoom
    apply_camera()
 if event is InputEventKey and event.pressed and not event.echo:
  if event.keycode==KEY_ESCAPE: go_back()
  elif event.keycode==KEY_SPACE and screen in ["mission","pause"]: act("pause" if screen=="mission" else "resume")
  elif screen=="mission":
   if event.keycode>=KEY_1 and event.keycode<=KEY_7: act("build:"+ORDER[event.keycode-KEY_1])
   if event.keycode==KEY_U: act("upgrade")
   if event.keycode==KEY_R: act("regeneration")
   if event.keycode==KEY_F: act("hall")

func screen_to_world(point:Vector2)->Vector2:
 return (point-VIEW.position-VIEW.size/2)/zoom+camera_center

func world_to_screen(point:Vector2)->Vector2:
 return (point-camera_center)*zoom+VIEW.position+VIEW.size/2

func apply_camera()->void:
 var half:=VIEW.size/(zoom*2)
 camera_center=Vector2(clampf(camera_center.x,half.x,Map.SIZE.x-half.x),clampf(camera_center.y,half.y,Map.SIZE.y-half.y))
 if world!=null:
  world.scale=Vector2.ONE*zoom
  world.position=VIEW.size/2-camera_center*zoom

func zoom_at(point:Vector2,value:float)->void:
 var before:=screen_to_world(point)
 zoom=clampf(value,0.28,1.6)
 camera_center+=before-screen_to_world(point)
 apply_camera()

func clear_pressed_control()->void:
 control_finger=-1
 pressed_control={}

func control_at(point:Vector2)->Dictionary:
 for i in range(buttons.size()-1,-1,-1):
  var b:Dictionary=buttons[i]
  if b.rect.has_point(point): return b
 return {}

func click_ui(point:Vector2)->bool:
 var control:=control_at(point)
 if not control.is_empty():
  if control.enabled:
   play_sound("click")
   act(control.action)
  return true
 if screen=="mission" and MINIMAP.has_point(point):
  camera_center=(point-MINIMAP.position)/MINIMAP.size*Map.SIZE
  apply_camera()
  return true
 return false

func click_world(point:Vector2)->void:
 if screen!="mission" or sim==null: return
 var at:=screen_to_world(point)
 if ability_mode:
  ability_target=at
  ability_placed=true
  return
 if build_kind!="":
  if build_kind=="wall":
   wall_points=sim.wall_line(at,at)
   ghost=wall_points[0]
  else: ghost=sim.snap_position(at,build_kind)
  placement_ready=true
  return
 var candidates:Array=[]
 for i in sim.buildings.size():
  var b=sim.buildings[i]
  if b==null: continue
  var size:Vector2=Art.BUILD_SIZES[Sim.DEFINITIONS[b.kind].art]
  if b.hp<=0: size=Vector2(140,100)
  var rect:Rect2=Art.building_rect(Sim.DEFINITIONS[b.kind].art,b.pos,1.0,sim.settlement_age).grow(8)
  if b.kind=="wall":
   var foundation:Rect2=sim.building_foundation(b)
   rect=Ramparts.visual_bounds(foundation,sim.settlement_age).grow(3)
  if b.hp<=0: rect=Rect2(b.pos-Vector2(size.x/2,size.y),size+Vector2(0,20))
  if rect.has_point(at): candidates.append(i)
 if not candidates.is_empty():
  candidates.sort_custom(func(a,b):return sim.buildings[a].pos.y>sim.buildings[b].pos.y)
  selected=candidates[0]
  hall_tab="age"
  hall_preview_index=0
  workshop_tab="research"
  return
 selected=-1

func begin_wall(point:Vector2)->void:
 wall_drawing=true
 wall_anchor=screen_to_world(point)
 wall_points=sim.wall_line(wall_anchor,wall_anchor)
 ghost=wall_points[-1]
 placement_ready=false

func update_wall(point:Vector2)->void:
 if not wall_drawing: return
 var clamped:=point.clamp(VIEW.position,VIEW.end-Vector2.ONE)
 wall_points=sim.wall_line(wall_anchor,screen_to_world(clamped))
 ghost=wall_points[-1]

func finish_wall(point:Vector2)->void:
 update_wall(point)
 wall_drawing=false
 placement_ready=true

func confirm_placement()->void:
 if not placement_ready or build_kind=="": return
 if build_kind!="wall" and not VIEW.has_point(world_to_screen(ghost)):
  notify("Bring the building preview back into view before confirming.")
  return
 var error:String=sim.build_wall(wall_points) if build_kind=="wall" else sim.build_at(ghost,build_kind)
 if error!="":
  notify(error)
  return
 selected=-1
 if build_kind in RESOURCE_BUILDINGS: build_kind=""
 placement_ready=false
 wall_points.clear()
 play_sound("build")
 consume_events()

func act(action:String)->void:
 if action.begins_with("buy:"):
  if screen!="mission" or sim==null: return
  var error:String=sim.buy_supplies(selected,action.trim_prefix("buy:"))
  if error!="": notify(error)
  else: play_sound("gather")
  return
 if action.begins_with("research:"):
  var kind:=action.trim_prefix("research:")
  if kind in RESEARCH_ORDER:
   research_kind=kind
  return
 if action.begins_with("track:"):
  var id:=action.trim_prefix("track:")
  if Sim.TRACKS.has(id) and Sim.TRACKS[id].kind==research_kind:
   tower_project[research_kind]=id
  return
 if action.begins_with("select:"):
  if screen!="mission" or sim==null: return
  var kind:=action.trim_prefix("select:")
  var index:int=sim.singleton_index(kind)
  if index>=0:
   act("construction")
   selected=index
   camera_center=sim.buildings[index].pos
   apply_camera()
  return
 if action.begins_with("build:"):
  if screen!="mission" or sim==null: return
  var kind:String=action.trim_prefix("build:")
  if kind not in ORDER: return
  if kind in RESOURCE_BUILDINGS and sim.singleton_index(kind)>=0:
   act("select:"+kind)
   return
  ability_mode=false
  ability_placed=false
  build_kind="" if build_kind==kind else kind
  placement_ready=false
  wall_points.clear()
  wall_drawing=false
  ghost=sim.snap_position(camera_center,kind)
  return
 match action:
  "rain":
   if screen!="mission":return
   ability_mode=not ability_mode
   ability_placed=false
   build_kind=""
   placement_ready=false
   wall_drawing=false
   wall_points.clear()
   selected=-1
  "cancel_rain":
   ability_mode=false
   ability_placed=false
  "confirm_rain":
   if screen!="mission" or not ability_mode or not ability_placed:return
   if not VIEW.has_point(world_to_screen(ability_target)):
    notify("Bring the target circle into view.")
    return
   var error:String=sim.cast_rain(ability_target)
   if error!="":notify(error)
   else:
    ability_mode=false
    ability_placed=false
    save_game()
  "confirm_build": confirm_placement()
  "new": screen="confirm" if save_available else "briefing"
  "confirm_new": screen="briefing"
  "start": start_mission()
  "continue":
   if sim!=null and not sim.defeated:
    screen="mission"
    accumulator=0
  "pause":
   screen="pause"
   build_kind=""
   save_game()
  "resume": screen="mission"
  "menu":
   save_game()
   build_kind=""
   ability_mode=false
   ability_placed=false
   screen="menu"
  "menu_back": screen="menu"
  "settings","guide","credits":
   return_screen=screen
   screen=action
  "back": screen=return_screen
  "construction":
   ability_mode=false
   ability_placed=false
   selected=-1
   build_kind=""
   placement_ready=false
   wall_points.clear()
   wall_drawing=false
  "upgrade_local":
   var error:String=sim.upgrade_at(selected)
   if error!="": notify(error)
   else:
    consume_events()
    play_sound("build")
  "workshop","upgrade":
   if selected>=0 and selected<sim.buildings.size() and sim.buildings[selected]!=null and sim.buildings[selected].kind in RESEARCH_ORDER:
    act("research:"+sim.buildings[selected].kind)
   act("construction")
   var found:=-1
   for i in sim.buildings.size():
    if sim.buildings[i]!=null and sim.buildings[i].kind=="workshop": found=i
   if found<0: act("build:workshop")
   else:
    selected=found
    build_kind=""
    workshop_tab="research"
  "workshop_research": workshop_tab="research"
  "workshop_building": workshop_tab="building"
  "workshop_regeneration":
   workshop_tab="research"
   research_kind="regeneration"
  "regeneration":
   act("workshop")
   research_kind="regeneration"
   workshop_tab="research"
  "upgrade_regeneration":
   var error:String=sim.upgrade_regeneration()
   if error!="": notify(error)
   else:
    consume_events()
    play_sound("build")
  "start_research":
   var error:String=sim.research_track(tower_project[research_kind]) if tower_project.has(research_kind) else sim.start_research(research_kind)
   if error!="": notify(error)
   else:
    if tower_project.has(research_kind):
     last_upgraded_project=tower_project[research_kind]
     project_glow_until=clock+0.55
    consume_events()
    play_sound("build")
  "clear":
   confirm_index=selected
   screen="dismantle"
  "confirm_clear":
   var error:String=sim.clear_at(confirm_index)
   if error!="": notify(error)
   else:
    selected=-1
    consume_events()
   screen="mission"
  "cancel_clear": screen="mission"
  "speed": speed=SPEEDS[(SPEEDS.find(speed)+1)%SPEEDS.size()]
  "cancel":
   build_kind=""
   wall_points.clear()
   wall_drawing=false
   placement_ready=false
  "endless":
   screen="mission"
  "hall_age": hall_tab="age"
  "hall_building": hall_tab="building"
  "previous_age_painting","next_age_painting":
   if screen=="mission" and selected==0 and hall_tab=="age":
    var direction:=1 if action=="next_age_painting" else -1
    hall_preview_index=posmod(hall_preview_index+direction,Art.BUILDING_NAMES.size())
  "advance_age":
   if screen!="mission" or selected!=0: return
   var error:String=sim.advance_age()
   if error!="": notify(error)
   else:
    # The next age has a different quote. Accept its tap once that quote is drawn.
    buttons.clear()
    queue_redraw()
    consume_events()
    play_sound("build")
    save_game()
  "hall":
   act("construction")
   hall_tab="age"
   hall_preview_index=0
   camera_center=Map.HALL
   selected=0
   apply_camera()
  "zoom_in": zoom_at(VIEW.get_center(),zoom*1.2)
  "zoom_out": zoom_at(VIEW.get_center(),zoom/1.2)
  "sound":
   sound_on=not sound_on
   save_settings()
  "music":
   music_on=not music_on
   if music_on: music_player.play()
   else: music_player.stop()
   save_settings()
  "motion":
   reduced_motion=not reduced_motion
   world.water.material.set_shader_parameter("motion_rate",0.0 if reduced_motion else 1.0)
   save_settings()

func go_back()->void:
 match screen:
  "menu":
   save_game()
   get_tree().quit()
  "mission":
   if ability_mode:
    ability_mode=false
    ability_placed=false
   elif build_kind!="": build_kind=""
   else: act("pause")
  "pause": act("resume")
  "settings","guide","credits": act("back")
  "briefing","confirm": screen="menu"
  "dismantle": screen="mission"
  "victory": act("endless")
  "defeat": act("menu")

func start_mission()->void:
 clear_age_reveal()
 hall_preview_index=0
 sim=Sim.new(int(Time.get_unix_time_from_system())%100000)
 screen="mission"
 selected=-1
 speed=1
 build_kind=""
 ability_mode=false
 ability_placed=false
 camera_center=Map.HALL+Vector2(40,0)
 zoom=0.72
 apply_camera()
 fx.clear()
 accumulator=0
 autosave=0
 save_available=true
 save_game()

func clear_age_reveal()->void:
 age_reveal_left=0.0
 previous_architecture={}

func age_reveal_progress(building:Dictionary)->float:
 if age_reveal_left<=0.0 or reduced_motion: return 1.0
 var age_when_purchased:float=building.age-(sim.elapsed-age_reveal_at)
 if age_when_purchased+0.0001<sim.build_time(building.kind): return 1.0
 return 1.0-age_reveal_left/AGE_REVEAL_SECONDS

func consume_events()->void:
 for e in sim.events:
  if e.type=="age":
   clear_age_reveal()
   if not reduced_motion:
    var previous_age:int=e.age-1
    Art.load_age(previous_age)
    # The Hall comparison may evict the previous sheet when it previews the next.
    previous_architecture=Art.loaded_ages[previous_age]
    age_reveal_at=sim.elapsed
    age_reveal_left=AGE_REVEAL_SECONDS
   continue
  if e.type in ["shot","hit","kill","build","gather","ruin","smash"]:
   e.time=0.35 if e.type=="shot" else (0.75 if e.type=="smash" else 1.2)
   e.duration=e.time
   if fx.size()<180: fx.append(e)
  if e.type=="boss":
   notify(e.text+" enters from the western approach.")
   play_sound("cannon")
  if e.type=="ruin":
   play_sound("cannon")
  if e.type=="smash" and clock-float(get_meta("last_boom",-10.0))>0.35:
   play_sound("cannon")
   set_meta("last_boom",clock)
  if e.type=="shot" and e.cannon and clock-float(get_meta("last_boom",-10.0))>0.35:
   play_sound("cannon")
   set_meta("last_boom",clock)
 sim.events.clear()

func notify(message:String)->void:
 toast=message
 toast_left=4

func play_sound(key:String)->void:
 if sound_on and sounds.has(key):
  sfx_player.stream=sounds[key]
  sfx_player.play()

func save_game()->void:
 if sim==null: return
 best=maxf(best,sim.elapsed)
 var file:=FileAccess.open(SAVE_PATH+".tmp",FileAccess.WRITE)
 if file==null:
  notify("Could not save. Check available device storage.")
  return
 var data:Dictionary=sim.snapshot()
 data.camera=[camera_center.x,camera_center.y,zoom]
 file.store_string(JSON.stringify(data,"",true,true))
 file.close()
 if DirAccess.rename_absolute(SAVE_PATH+".tmp",SAVE_PATH)!=OK: notify("Could not finish saving. Check device storage.")
 save_available=not sim.defeated
 save_settings()

func load_saved_game()->void:
 clear_age_reveal()
 if not FileAccess.file_exists(SAVE_PATH): return
 var data=JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
 if not data is Dictionary: return
 sim=Sim.restore(data)
 if sim==null: return
 save_available=not sim.defeated
 var camera=data.get("camera",[])
 if camera is Array and camera.size()==3:
  if Sim._number(camera[0],0,Map.SIZE.x) and Sim._number(camera[1],0,Map.SIZE.y) and Sim._number(camera[2],0.28,1.6):
   camera_center=Vector2(camera[0],camera[1])
   zoom=camera[2]

func load_settings()->void:
 if not FileAccess.file_exists(SETTINGS_PATH): return
 var data=JSON.parse_string(FileAccess.get_file_as_string(SETTINGS_PATH))
 if not data is Dictionary: return
 sound_on=bool(data.get("sound",true))
 music_on=bool(data.get("music",true))
 reduced_motion=bool(data.get("motion",false))
 best=float(data.get("best",0))
 victory_count=int(data.get("victories",0))

func save_settings()->void:
 var file:=FileAccess.open(SETTINGS_PATH,FileAccess.WRITE)
 if file!=null: file.store_string(JSON.stringify({"sound":sound_on,"music":music_on,"motion":reduced_motion,"best":best,"victories":victory_count}))

func label(value:String,pos:Vector2,size_px:int=18,color:Color=IVORY,heading:bool=false)->void:
 draw_string(Title if heading else Body,pos,value,HORIZONTAL_ALIGNMENT_LEFT,-1,size_px,color)

func centered(value:String,rect:Rect2,size_px:int=18,color:Color=IVORY,heading:bool=false)->void:
 var font:Font=Title if heading else Body
 var width:float=font.get_string_size(value,HORIZONTAL_ALIGNMENT_LEFT,-1,size_px).x
 label(value,Vector2(rect.position.x+(rect.size.x-width)/2,rect.position.y+rect.size.y/2+size_px*0.34),size_px,color,heading)

func wrapped(value:String,pos:Vector2,width:float,size_px:int=17,color:Color=MUTED,line_height:int=27)->void:
 var line=""
 var y=pos.y
 for word in value.split(" "):
  if Body.get_string_size(line+word,HORIZONTAL_ALIGNMENT_LEFT,-1,size_px).x>width and line!="":
   label(line.strip_edges(),Vector2(pos.x,y),size_px,color)
   y+=line_height
   line=""
  line+=word+" "
 label(line.strip_edges(),Vector2(pos.x,y),size_px,color)

func button(rect:Rect2,value:String,action:String,primary:bool=false,enabled:bool=true,size_px:int=18)->void:
 var tint:=Color(1.17,1.13,0.98) if primary else Color(0.88,0.92,0.88)
 if rect.has_point(mouse) and enabled: tint*=1.2
 if not enabled: tint=Color(0.64,0.65,0.6,0.92)
 Art.skin(self,rect,tint,10)
 centered(value,rect,size_px,GOLD if primary else (IVORY if enabled else MUTED))
 buttons.append({"rect":rect,"action":action,"enabled":enabled,"caption":value})

func pretty(value:float)->String:
 if value>=1e9: return "%.1fB"%(value/1e9)
 if value>=1e6: return "%.1fM"%(value/1e6)
 if value>=10000: return "%.1fk"%(value/1000)
 return str(int(value))

func time_label(seconds:float)->String:
 return "%02d:%02d"%[int(seconds)/60,int(seconds)%60]

func cost_row(cost:Array,pos:Vector2,size_px:int=13)->void:
 for i in 3:
  if cost[i]<=0: continue
  var color:=IVORY if sim==null or sim.resources[Sim.RESOURCE_NAMES[i]]>=cost[i] else RED
  var slot:=pos+Vector2(i*101,0)
  var amount:=str(int(cost[i]))
  var font_size:=size_px
  while font_size>11 and Body.get_string_size(amount,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x>76:
   font_size-=1
  Art.icon(self,i,Rect2(slot-Vector2(0,17),Vector2(20,20)))
  label(amount,slot+Vector2(23,0),font_size,color)

func _draw()->void:
 buttons.clear()
 var menu_base:bool=screen in ["menu","briefing","confirm"] or (screen in ["settings","guide","credits"] and return_screen=="menu")
 if menu_base: draw_menu()
 elif sim!=null: draw_hud()
 if screen=="briefing": draw_briefing()
 elif screen=="confirm":
  overlay(Rect2(410,215,620,370),"NEW SETTLEMENT","Leave the old frontier?","This replaces the current frontier save. Your best time and settings remain.")
  button(Rect2(450,484,250,56),"Keep settlement","menu_back")
  button(Rect2(720,484,270,56),"Start a new mission","confirm_new",true)
 elif screen in ["pause","victory","defeat"]: draw_end()
 elif screen=="settings": draw_settings()
 elif screen=="guide": draw_guide()
 elif screen=="credits": draw_credits()
 elif screen=="dismantle":
  overlay(Rect2(410,215,620,370),"DISMANTLE STRUCTURE","Clear these foundations?","Returns 25% of the building cost.")
  button(Rect2(450,495,250,55),"Keep building","cancel_clear")
  button(Rect2(720,495,270,55),"Clear the ground","confirm_clear",true)
 if toast_left>0 and screen=="mission":
  var w:float=minf(1040,Body.get_string_size(toast,HORIZONTAL_ALIGNMENT_LEFT,-1,16).x+48)
  var rect:=Rect2((VIEW.size.x-w)/2,96,w,40)
  Art.skin(self,rect,Color(0.8,0.85,0.78),8)
  centered(toast,rect,16,IVORY)
 if not pressed_control.is_empty() and pressed_control.enabled:
  draw_rect(pressed_control.rect.grow(-3),Color(0.93,0.78,0.48,0.11))

func draw_menu()->void:
 draw_texture_rect(MENU,Rect2(0,0,1440,810),false)
 Art.icon(self,4,Rect2(79,47,42,42))
 label("F R O N T I E R   C O M M A N D",Vector2(133,74),15,GOLD)
 label("TABARA",Vector2(77,239),87,IVORY,true)
 label("L A S T   H E A R T H",Vector2(84,282),24,GOLD)
 wrapped("Build beyond the walls.\nHold against the tide.".replace("\n"," "),Vector2(86,337),370,22,IVORY,32)
 button(Rect2(80,431,390,62),"Continue settlement" if save_available else "Establish a settlement","continue" if save_available else "new",true,true,21)
 if save_available: button(Rect2(80,506,390,52),"New frontier","new",false,true,18)
 button(Rect2(80,580,390,50),"Settings","settings",false,true,17)
 button(Rect2(80,646,185,46),"Credits","credits",false,true,16)
 Art.skin(self,Rect2(971,620,414,142),Color(0.87,0.9,0.83))
 label("MISSION 01",Vector2(997,650),13,GOLD)
 label("The Hearthvale Basin",Vector2(996,685),26,IVORY,true)
 wrapped("A vast valley. One approach. Defeat the final Warlord arriving at 15:00.",Vector2(997,716),360,15,MUTED,23)
 if best>0:
  Art.skin(self,Rect2(1170,27,230,43),Color(0.86,0.9,0.83),9)
  centered("BEST HOLD  "+time_label(best),Rect2(1170,27,230,43),14,IVORY)

func draw_hud()->void:
 Art.skin(self,Rect2(-4,-5,1448,94),Color(0.82,0.87,0.8),14)
 var rates:Dictionary=sim.income_rates()
 for i in 3:
  var x:float=28+i*220
  Art.icon(self,i,Rect2(x,17,43,43))
  label(pretty(sim.resources[Sim.RESOURCE_NAMES[i]]),Vector2(x+52,38),25,IVORY)
  label("+%.1f / sec"%rates[Sim.RESOURCE_NAMES[i]],Vector2(x+52,61),12,GREEN)
 Art.icon(self,5,Rect2(730,20,35,35))
 label(time_label(sim.elapsed)+( " +" if sim.victory else (" · BOSS" if sim.elapsed>=Sim.FINAL_BOSS_TIME else " / 15:00")),Vector2(776,39),22,IVORY)
 label("WAVE %02d   ·   %d DEFEATED"%[sim.wave,sim.kills],Vector2(776,62),11,GOLD)
 button(Rect2(1066,15,69,55),"%d×"%speed,"speed",false,true,18)
 button(Rect2(1145,15,101,55),"Hall","hall",false,true,16)
 button(Rect2(1257,15,162,55),"Ⅱ  Pause","pause",false,true,18)
 Art.skin(self,Rect2(1102,82,342,732),Color(0.83,0.89,0.82),14)
 if ability_mode:draw_rain_panel()
 elif build_kind!="" or (selected>=0 and selected<sim.buildings.size() and sim.buildings[selected]!=null): draw_inspector()
 else: draw_construction()
 draw_minimap()
 var rain_caption:="Rain of Arrows" if sim.rain_cooldown<=0 else "Rain of Arrows · %ds"%ceili(sim.rain_cooldown)
 button(Rect2(268,724,246,64),rain_caption,"rain",ability_mode,true,16)
 if screen!="mission": buttons.clear()

func draw_rain_panel()->void:
 label("RAIN OF ARROWS",Vector2(1121,124),21,GOLD,true)
 var stats:=[["Total damage",pretty(sim.rain_damage())],["Radius","%d"%Sim.Abilities.RAIN_RADIUS],["Barrage","%.0f s"%Sim.Abilities.RAIN_DURATION],["Recharge","%d s"%maxf(0,Sim.Abilities.rain_recharge_seconds)]]
 for i in stats.size():
  var y:float=211+i*60
  label(stats[i][0],Vector2(1124,y),17,MUTED)
  label(stats[i][1],Vector2(1320,y),21,IVORY)
 var error:String=sim.rain_target_error(ability_target) if ability_placed else ""
 if sim.rain_cooldown>0:error="Recharging · %d s"%ceili(sim.rain_cooldown)
 if ability_placed and not VIEW.has_point(world_to_screen(ability_target)):error="Bring the target circle into view."
 if error!="":wrapped(error,Vector2(1124,495),285,17,RED,24)
 button(Rect2(1120,654,306,64),"Release arrows","confirm_rain",true,ability_placed and error=="" and sim.rain_ready(),20)
 button(Rect2(1120,736,306,54),"Cancel","cancel_rain",false,true,18)

func draw_construction()->void:
 label("BUILD STRUCTURES",Vector2(1121,124),21,GOLD,true)
 for i in ORDER.size():
  var kind:String=ORDER[i]
  var d:Dictionary=Sim.DEFINITIONS[kind]
  var wide:bool=kind=="workshop"
  var rect:=Rect2(1120+(i%2)*158,145+(i/2)*158,148,146)
  if wide: rect.size.x=306
  Art.skin(self,rect,Color(0.82,0.88,0.82),9)
  Art.building_icon(self,d.art,Rect2(rect.get_center().x-45,rect.position.y+5,90,69),sim.settlement_age)
  centered(d.name,Rect2(rect.position.x,rect.position.y+78,rect.size.x,25),17,IVORY)
  var producer:int=sim.singleton_index(kind) if kind in RESOURCE_BUILDINGS else -1
  if producer>=0:
   var b:Dictionary=sim.buildings[producer]
   var rate:float=sim.stat(b,"income")*sim.production_bonus(b) if b.age>=sim.build_time(kind) else 0.0
   centered("Lv %d · %.1f/sec"%[b.level,rate],Rect2(rect.position+Vector2(2,105),Vector2(rect.size.x-4,31)),14,GREEN)
   buttons.append({"rect":rect,"action":"select:"+kind,"enabled":true,"caption":d.name})
   continue
  var left:float=rect.get_center().x-66
  for r in 3:
   Art.icon(self,r,Rect2(left+r*46,rect.position.y+115,16,16))
   label(pretty(d.cost[r]),Vector2(left+17+r*46,rect.position.y+130),13,IVORY if sim.resources[Sim.RESOURCE_NAMES[r]]>=d.cost[r] else RED)
  buttons.append({"rect":rect,"action":"build:"+kind,"enabled":true})

func draw_inspector()->void:
 if build_kind!="":
  var d:Dictionary=Sim.DEFINITIONS[build_kind]
  label("PLACE STRUCTURE",Vector2(1120,121),14,GOLD)
  wrapped(d.name,Vector2(1120,164),306,25,IVORY,30)
  var example:Dictionary=sim.make_building(build_kind,ghost)
  var rows:Array=current_stat_rows(example)
  for i in rows.size(): label(rows[i],Vector2(1120,224+i*29),17,IVORY)
  var wall:Dictionary=sim.wall_preview(wall_points) if build_kind=="wall" else {}
  var error:String=wall.error if build_kind=="wall" else sim.placement_error(ghost,build_kind)
  var cost:Array=wall.cost if build_kind=="wall" else d.cost
  var ready:bool=placement_ready and error=="" and sim.can_afford(cost) and (build_kind=="wall" or VIEW.has_point(world_to_screen(ghost)))
  var status:=""
  if placement_ready:
   status=error if error!="" else ("Ready to build." if sim.can_afford(cost) else "Not enough supplies.")
   if build_kind!="wall" and not VIEW.has_point(world_to_screen(ghost)): status="Bring the preview into view."
   if build_kind=="wall" and error=="": status="%d new sections · %d blocked skipped"%[wall.count,wall.skipped.size()]
  wrapped(status,Vector2(1120,477),304,18,GREEN if ready else GOLD,27)
  label("CONSTRUCTION COST",Vector2(1120,583),13,GOLD)
  cost_row(cost,Vector2(1122,618),15)
  button(Rect2(1120,652,306,66),"Build · Confirm","confirm_build",true,ready,21)
  button(Rect2(1120,734,306,58),"Done building","cancel",false,true,20)
  return
 if selected<0 or selected>=sim.buildings.size() or sim.buildings[selected]==null: return
 var b:Dictionary=sim.buildings[selected]
 var d:Dictionary=Sim.DEFINITIONS[b.kind]
 if b.kind=="workshop" and workshop_tab=="research":
  draw_research_panel(b)
  return
 if b.kind=="hall" and hall_tab=="age":
  draw_age_panel()
  return
 if b.kind in RESOURCE_BUILDINGS:
  draw_producer_inspector(b)
  return
 label(d.name,Vector2(1120,133),25,IVORY,true)
 if b.kind=="workshop": draw_workshop_tabs()
 elif b.kind=="hall": draw_hall_tabs()
 var tab_offset:=65 if b.kind in ["workshop","hall"] else 0
 var local:bool=b.kind in Sim.LOCAL_UPGRADES
 if b.kind in ["arrow","cannon"]:
  label(Sim.AGE_NAMES[sim.settlement_age-1]+" age",Vector2(1120,166),16,GOLD)
 else:
  label("Level %d / 100"%b.level,Vector2(1120,166+tab_offset),16,GOLD)
 label("%s / %s HP"%[pretty(b.hp),pretty(sim.stat(b,"hp"))],Vector2(1120,199+tab_offset),20,IVORY)
 draw_rect(Rect2(1120,211+tab_offset,306,8),Color("252a20"))
 draw_rect(Rect2(1120,211+tab_offset,306*clampf(b.hp/sim.stat(b,"hp"),0,1),8),GREEN)
 var rows:Array=current_stat_rows(b)
 for i in rows.size(): label(rows[i],Vector2(1120,249+tab_offset+i*23),16,IVORY)
 if b.age<sim.build_time(b.kind): label("Construction · %.1fs"%(sim.build_time(b.kind)-b.age),Vector2(1120,379),16,GOLD)
 if local and b.level<Sim.MAX_LEVEL:
  var effects:Array=upgrade_effect_rows(b)
  for i in effects.size(): label(effects[i],Vector2(1120,408+i*24),15,GOLD)
  cost_row(sim.upgrade_cost(b),Vector2(1122,538),15)
 var caption:="Workshop"
 var available:=true
 if local:
  caption="Upgrade" if b.level<Sim.MAX_LEVEL else "Maximum level"
  available=b.level<Sim.MAX_LEVEL and b.age>=sim.build_time(b.kind) and sim.can_afford(sim.upgrade_cost(b))
 button(Rect2(1120,554,306,60),caption,"upgrade_local" if local else "workshop",true,available,20)
 if selected>0: button(Rect2(1120,643,306,58),"Dismantle","clear",false,true,19)
 button(Rect2(1120,734,306,58),"Build structures","construction",false,true,20)

func draw_hall_tabs()->void:
 button(Rect2(1120,149,148,48),"Age","hall_age",hall_tab=="age",true,17)
 button(Rect2(1278,149,148,48),"Building","hall_building",hall_tab=="building",true,17)

func draw_age_panel()->void:
 var age:int=sim.settlement_age
 var final_age:=age==Sim.AGE_NAMES.size()
 label("Main hall",Vector2(1120,133),25,IVORY,true)
 draw_hall_tabs()
 button(Rect2(1120,211,52,50),"‹","previous_age_painting",false,true,28)
 button(Rect2(1374,211,52,50),"›","next_age_painting",false,true,28)
 var kind:String=Art.BUILDING_NAMES[hall_preview_index]
 var building:=age_preview_building(kind)
 centered(Sim.DEFINITIONS[kind].name,Rect2(1175,211,196,50),20,IVORY,true)
 if final_age:
  draw_age_portrait(hall_preview_index,age,Rect2(1146,294,254,222))
  centered(Sim.AGE_NAMES[age-1]+" age",Rect2(1120,531,306,44),28,GOLD,true)
  draw_age_stats(building,age,601)
  draw_age_stat_line("Research rank limit",str(sim.track_limit()),674)
 else:
  var next_age:=age+1
  var unlocks:Array=[]
  for id in Sim.TRACKS:
   if Sim.TRACKS[id].unlock_age==next_age: unlocks.append(id)
  var floor_y:=396.0 if not unlocks.is_empty() else 434.0
  var height:=floor_y-274.0
  draw_age_portrait(hall_preview_index,age,Rect2(1121,274,131,height))
  draw_age_portrait(hall_preview_index,next_age,Rect2(1294,274,131,height))
  centered("→",Rect2(1252,274,42,height),22,GOLD)
  centered(Sim.AGE_NAMES[age-1],Rect2(1120,floor_y+6,133,34),19,MUTED,true)
  centered(Sim.AGE_NAMES[next_age-1],Rect2(1293,floor_y+6,133,34),19,GOLD,true)
  draw_age_stats(building,next_age,floor_y+62)
  draw_age_stat_line("Research rank limit","%d → %d"%[sim.track_limit(age),sim.track_limit(next_age)],floor_y+116)
  if not unlocks.is_empty():
   label("New research",Vector2(1120,538),15,GOLD)
   for i in unlocks.size():
    var x:=1120+i*155
    var id:String=unlocks[i]
    Art.research_icon(self,id,Rect2(x,545,45,45),next_age)
    label(Sim.TRACKS[id].name,Vector2(x+47,573),15,IVORY)
  cost_row(sim.age_cost(),Vector2(1122,619),17)
  button(Rect2(1120,646,306,64),"Advance to "+Sim.AGE_NAMES[next_age-1],"advance_age",true,sim.age_error()=="",20)
 button(Rect2(1120,734,306,58),"Build structures","construction",false,true,20)

func age_preview_building(kind:String)->Dictionary:
 var index:int=sim.singleton_index(kind)
 if index>=0: return sim.buildings[index]
 for node in sim.resource_nodes:
  if node.kind==kind: return sim.make_building(kind,node.pos)
 return sim.make_building(kind)

func age_stat_quote(building:Dictionary,key:String,next_age:int)->String:
 var site:float=sim.production_bonus(building) if key=="income" else 1.0
 var precision:=3 if key=="income" else (1 if key=="damage" else 0)
 var current:float=sim.stat(building,key)*site
 var next:float=sim.stat(building,key,next_age)*site
 return project_values(current,next,precision,next_age==sim.settlement_age)

func draw_age_stats(building:Dictionary,next_age:int,y:float)->void:
 draw_age_stat_line("Max HP",age_stat_quote(building,"hp",next_age),y)
 var definition:Dictionary=Sim.DEFINITIONS[building.kind]
 if definition.has("income"):
  draw_age_stat_line(definition.resource.capitalize()+" / sec",age_stat_quote(building,"income",next_age),y+25)
 elif definition.has("damage"):
  draw_age_stat_line("Shot damage",age_stat_quote(building,"damage",next_age),y+25)

func draw_age_stat_line(title:String,values:String,y:float)->void:
 label(title,Vector2(1120,y),16,MUTED)
 var width:=300.0-Body.get_string_size(title,HORIZONTAL_ALIGNMENT_LEFT,-1,16).x
 var size_px:=19
 while size_px>14 and Body.get_string_size(values,HORIZONTAL_ALIGNMENT_LEFT,-1,size_px).x>width:
  size_px-=1
 draw_string(Body,Vector2(1426-width,y),values,HORIZONTAL_ALIGNMENT_RIGHT,width,size_px,IVORY)

func draw_age_portrait(index:int,age:int,box:Rect2)->void:
 Art.load_age(age)
 var pixels:Vector2=Art.age_regions[index].size
 if not pixels.x or not pixels.y:
  Art.building_icon(self,index,box,age)
  return
 var size:=pixels*minf(box.size.x/pixels.x,box.size.y/pixels.y)
 var foot:=Vector2(box.get_center().x-size.x/2,box.end.y-size.y)
 Art.building_icon(self,index,Rect2(foot,size),age)

func draw_producer_inspector(b:Dictionary)->void:
 var d:Dictionary=Sim.DEFINITIONS[b.kind]
 var remaining:float=maxf(0.0,sim.build_time(b.kind)-b.age)
 var maxed:bool=b.level>=Sim.MAX_LEVEL
 var can_preview:bool=remaining>0 or not maxed
 var next:Dictionary=b.duplicate()
 if remaining<=0 and not maxed: next.level+=1
 var site_bonus:float=sim.production_bonus(b)
 var income:float=sim.stat(b,"income")*site_bonus if remaining<=0 else 0.0
 var max_hp:float=sim.stat(b,"hp")

 label(d.name,Vector2(1120,133),25,IVORY,true)
 if b.kind=="market":
  Art.building_icon(self,d.art,Rect2(1120,156,132,133),sim.settlement_age)
  for i in Sim.MARKET_GOODS.size():
   draw_supply_order(Sim.MARKET_GOODS[i],Rect2(1260,149+i*74,166,68))
 else:
  Art.building_icon(self,d.art,Rect2(1150,148,246,145),sim.settlement_age)
 var current_column:=Rect2(1238,311,78,28) if can_preview else Rect2(1322,311,101,28)
 centered("Now" if remaining>0 else "Level %d"%b.level,current_column,17,MUTED)
 var next_income:=""
 var next_hp:=""
 if can_preview:
  centered("When built" if remaining>0 else "Level %d"%next.level,Rect2(1334,311,89,28),17,GOLD)
  next_income="%.2f"%(sim.stat(next,"income")*site_bonus)
  if remaining<=0: next_hp=str(int(sim.stat(next,"hp")))
 draw_line(Vector2(1122,345),Vector2(1422,345),Color("716249"),1.0)
 draw_producer_stat(352,Sim.RESOURCE_NAMES.find(d.resource),d.resource.capitalize()+" / sec",current_column,"%.2f"%income,next_income)
 draw_producer_stat(392,4,"Max HP",current_column,str(int(max_hp)),next_hp)

 if remaining>0:
  label("Construction · %.1f s"%remaining,Vector2(1122,461),18,GOLD)
 else:
  if b.hp<max_hp-0.01:
   label("%d / %d HP"%[int(b.hp),int(max_hp)],Vector2(1122,444),17,IVORY)
   draw_rect(Rect2(1122,452,300,5),Color("38392b"))
   draw_rect(Rect2(1122,452,300*clampf(b.hp/max_hp,0,1),5),GREEN)
  if sim.regeneration_level>0:
   label("+%.1f HP/s"%(max_hp*sim.regeneration_rate()),Vector2(1122,480),16,GREEN)
 if not maxed:
  label("Upgrade cost",Vector2(1122,505),17,MUTED)
  cost_row(sim.upgrade_cost(b),Vector2(1122,538),18)
 var available:bool=remaining<=0 and not maxed and sim.can_afford(sim.upgrade_cost(b))
 button(Rect2(1120,548,306,72),"Maximum level" if maxed else "Upgrade","upgrade_local",true,available,21)
 button(Rect2(1120,638,306,68),"Dismantle","clear",false,true,19)
 button(Rect2(1120,729,306,68),"Build structures","construction",false,true,20)

func draw_supply_order(kind:String,rect:Rect2)->void:
 var enabled:bool=sim.market_order_error(selected,kind)==""
 var tint:=Color(0.94,0.96,0.88) if enabled else Color(0.64,0.65,0.6,0.92)
 if enabled and rect.has_point(mouse): tint*=1.2
 Art.skin(self,rect,tint,10)
 var at:=rect.position
 var title:="Buy %d %s"%[Sim.MARKET_BUNDLE,kind]
 var price:="%d gold"%Sim.MARKET_GOLD_PRICE
 Art.icon(self,Sim.RESOURCE_NAMES.find(kind),Rect2(at+Vector2(8,7),Vector2(29,29)))
 label(title,at+Vector2(42,27),17,IVORY if enabled else MUTED)
 Art.icon(self,2,Rect2(at+Vector2(13,40),Vector2(19,19)))
 label(price,at+Vector2(42,54),16,RED if sim.resources.gold<Sim.MARKET_GOLD_PRICE else GOLD)
 buttons.append({"rect":rect,"action":"buy:"+kind,"enabled":enabled,"caption":title+" · "+price})

func draw_producer_stat(y:float,icon:int,title:String,column:Rect2,current:String,next:String)->void:
 column.position.y=y
 Art.icon(self,icon,Rect2(1120,y-1,30,30))
 label(title,Vector2(1154,y+22),16,IVORY)
 var size:=20
 if Body.get_string_size(current,HORIZONTAL_ALIGNMENT_LEFT,-1,size).x>column.size.x: size=17
 centered(current,column,size,IVORY)
 if next!="":
  centered("→",Rect2(1316,y,18,28),15,MUTED)
  centered(next,Rect2(1334,y,89,28),size,GREEN)

func current_stat_rows(b:Dictionary)->Array:
 var rows:Array=[]
 var d:Dictionary=Sim.DEFINITIONS[b.kind]
 if d.has("income"): rows.append("%.2f %s / sec"%[sim.stat(b,"income")*sim.production_bonus(b),d.resource])
 if d.has("damage"):
  rows.append("%.1f damage · %.2fs"%[sim.stat(b,"damage"),sim.stat(b,"period")])
  rows.append("Range %.1f"%sim.stat(b,"range"))
  if d.has("splash"): rows.append("Blast radius %.1f"%sim.stat(b,"splash"))
 if sim.regeneration_level>0 and b.age>=sim.build_time(b.kind): rows.append("+%.1f HP / sec"%(sim.stat(b,"hp")*sim.regeneration_rate()))
 return rows

func upgrade_effect_rows(b:Dictionary)->Array:
 var next:Dictionary=b.duplicate()
 next.level=mini(100,b.level+1)
 var rows:Array=["HP  %s → %s"%[pretty(sim.stat(b,"hp")),pretty(sim.stat(next,"hp"))]]
 var d:Dictionary=Sim.DEFINITIONS[b.kind]
 if d.has("income"):
  rows.append("%s/sec  %.2f → %.2f"%[d.resource.capitalize(),sim.stat(b,"income")*sim.production_bonus(b),sim.stat(next,"income")*sim.production_bonus(next)])
 if d.has("damage"):
  rows.append("Damage  %.1f → %.1f"%[sim.stat(b,"damage"),sim.stat(next,"damage")])
  rows.append("Range  %.1f → %.1f"%[sim.stat(b,"range"),sim.stat(next,"range")])
  rows.append("Shot interval  %.3fs → %.3fs"%[sim.stat(b,"period"),sim.stat(next,"period")])
 return rows

func draw_research_panel(_b:Dictionary)->void:
 label("Workshop",Vector2(1120,133),25,IVORY,true)
 centered(Sim.AGE_NAMES[sim.settlement_age-1]+" age",Rect2(1280,102,145,40),16,GOLD)
 draw_workshop_tabs()
 for i in RESEARCH_ORDER.size():
  var subject:String=RESEARCH_ORDER[i]
  var rect:=Rect2(1120+(i%2)*158,213+(i/2)*73,148,65)
  var active:bool=research_kind==subject
  var title:String="Regeneration" if subject=="regeneration" else Sim.DEFINITIONS[subject].name
  Art.skin(self,rect,Color(1.52,1.32,0.92) if active else Color(0.81,0.86,0.8),8)
  if active: draw_rect(rect.grow(-5),Color("d6a95118"))
  var icon_rect:=Rect2(rect.position+Vector2(7,10),Vector2(39,43))
  if subject=="regeneration": Art.icon(self,3,icon_rect)
  else: Art.building_icon(self,Sim.DEFINITIONS[subject].art,icon_rect,sim.settlement_age)
  var short_title:String="Cannon" if subject=="cannon" else ("Archery" if subject=="arrow" else title)
  centered(short_title,Rect2(rect.position+Vector2(47,1),Vector2(96,62)),15,GOLD if active else IVORY)
  buttons.append({"rect":rect,"action":"research:"+subject,"enabled":true,"caption":title})
 if research_kind in ["arrow","cannon"]:
  draw_tower_projects()
 else:
  draw_settlement_research()
 button(Rect2(1120,734,306,58),"Build structures","construction",false,true,20)

func project_values(current:float,next:float,precision:int,complete:bool)->String:
 var value:=String.num(current,precision).trim_suffix(".0")
 if not complete: value+=" → "+String.num(next,precision).trim_suffix(".0")
 return value

func project_stat_line(text:String,baseline:Vector2,font_size:int,color:Color)->void:
 while font_size>14 and Body.get_string_size(text,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x>229:
  font_size-=1
 label(text,baseline,font_size,color)

func draw_tower_projects()->void:
 var age:int=sim.settlement_age
 var chosen:String=tower_project[research_kind]
 Art.skin(self,Rect2(1120,357,306,235),Color(0.69,0.76,0.70),8)
 var row_y:=359
 for id in Sim.TRACKS:
  var track:Dictionary=Sim.TRACKS[id]
  if track.kind!=research_kind: continue
  var rect:=Rect2(1120,row_y,306,76)
  var active:bool=id==chosen
  var required:int=sim.required_track_age(id)
  var complete:bool=sim.track_level(id)>=Sim.MAX_LEVEL
  if active:
   Art.skin(self,rect.grow(-2),Color(1.66,1.42,0.98),8)
   var glow:=clampf((project_glow_until-clock)/0.55,0,1) if id==last_upgraded_project and not reduced_motion else 0.0
   draw_rect(rect.grow(-6),Color("e3b7601c").lerp(Color("bed19a49"),glow))
  Art.research_icon(self,id,Rect2(1126,row_y+9,57,57),age,Color("c1b9aa") if required>0 else Color.WHITE)
  var rank:String="Rank %d"%sim.track_level(id)
  if required>0: rank=Sim.AGE_NAMES[required-1]+" age"
  var rank_width:float=Body.get_string_size(rank,HORIZONTAL_ALIGNMENT_LEFT,-1,14).x
  var title_y:int=row_y+24 if id=="arrow_damage" else row_y+29
  label(track.name,Vector2(1188,title_y),18,IVORY if required==0 or active else MUTED)
  label(rank,Vector2(1417-rank_width,title_y),14,GOLD if active or required>0 else MUTED)
  var precision:=3 if track.stat=="period" else 1
  var value:=project_values(sim.track_value(id),sim.track_value(id,true),precision,complete)
  if track.stat=="period": value+=" s"
  var text_color:=IVORY if active else MUTED
  project_stat_line(PROJECT_STATS[track.stat]+"  "+value,Vector2(1188,row_y+46 if id=="arrow_damage" else row_y+56),17,text_color)
  if id=="arrow_damage":
   var barrage:=project_values(sim.rain_damage(),sim.rain_damage(true),1,complete)
   project_stat_line("Rain  "+barrage,Vector2(1188,row_y+66),15,text_color)
  buttons.append({"rect":rect,"action":"track:"+id,"enabled":true,"caption":track.name})
  row_y+=78
 var level:int=sim.track_level(chosen)
 var required_age:int=sim.required_track_age(chosen)
 if level<Sim.MAX_LEVEL: cost_row(sim.track_cost(chosen),Vector2(1122,627),17)
 var caption:="Upgrade"
 if required_age>0: caption=Sim.AGE_NAMES[required_age-1]+" age required"
 elif level>=Sim.MAX_LEVEL: caption="Maximum rank"
 var available:bool=sim.track_error(chosen)==""
 button(Rect2(1120,646,306,64),caption,"start_research",available,available,20)

func draw_settlement_research()->void:
 var regen:bool=research_kind=="regeneration"
 var level:int=sim.regeneration_level if regen else sim.research_levels.wall
 var cap:int=Sim.MAX_LEVEL
 var next_level:=mini(level+1,cap)
 Art.skin(self,Rect2(1120,357,306,235),Color(0.75,0.80,0.74),8)
 var icon_rect:=Rect2(1218,368,110,99)
 if regen: Art.icon(self,3,icon_rect)
 else: Art.building_icon(self,Sim.DEFINITIONS.wall.art,icon_rect,sim.settlement_age)
 var name_label:="Max HP restored / sec" if regen else "Wall health"
 centered(name_label,Rect2(1120,470,306,32),18,IVORY)
 var value:String
 if regen:
  value="%.2f%%"%(sim.regeneration_rate(level)*100)
  if level<cap: value+=" → %.2f%%"%(sim.regeneration_rate(next_level)*100)
 else:
  value=pretty(sim.stat({"kind":"wall","level":level},"hp"))
  if level<cap: value+=" → "+pretty(sim.stat({"kind":"wall","level":next_level},"hp"))
 centered(value,Rect2(1120,499,306,42),24,GOLD)
 centered("Level %d / %d"%[level,cap],Rect2(1120,544,306,30),16,MUTED)
 var cost:Array=sim.regeneration_cost() if regen else sim.research_cost("wall")
 if level<cap: cost_row(cost,Vector2(1122,627),17)
 var available:bool=sim.workshop_index()>=0 and level<cap and sim.can_afford(cost)
 button(Rect2(1120,646,306,64),"Upgrade" if level<cap else "Maximum level","upgrade_regeneration" if regen else "start_research",available,available,20)

func draw_workshop_tabs()->void:
 button(Rect2(1120,149,148,48),"Upgrades","workshop_research",workshop_tab=="research",true,17)
 button(Rect2(1278,149,148,48),"Building","workshop_building",workshop_tab=="building",true,17)

func draw_minimap()->void:
 Art.skin(self,Rect2(10,635,251,165),Color(0.9,0.93,0.86),10)
 var map_image:Texture2D=world.legacy_overview if sim.terrain_revision==3 else (world.legacy_stronghold_overview if sim.terrain_revision==4 else world.overview)
 if sim.terrain_revision>=Map.REAR_WORKYARD_REVISION: map_image=world.back_workyard_overview
 elif sim.terrain_revision==Map.WORKYARD_REVISION: map_image=world.workyard_overview
 if sim.terrain_revision>=3 and map_image!=null: draw_texture_rect(map_image,MINIMAP,false,Color(0.9,0.94,0.88))
 elif world.ground_view!=null: draw_texture_rect(world.ground_view.get_texture(),MINIMAP,false,Color(0.79,0.88,0.75))
 if sim.terrain_revision>=Map.ALIGNED_WORKYARD_REVISION and world.aligned_workyard_detail!=null and map_image!=null:
  var crop:=Rect2(Map.YARD_OVERVIEW_CROP)
  var scale_to_map:Vector2=MINIMAP.size/map_image.get_size()
  var rect:=Rect2(MINIMAP.position+crop.position*scale_to_map,crop.size*scale_to_map)
  draw_texture_rect(world.aligned_workyard_detail,rect,false,Color(0.9,0.94,0.88))
 for b in sim.buildings:
  if b!=null: draw_rect(Rect2(MINIMAP.position+b.pos/Map.SIZE*MINIMAP.size-Vector2(1.5,1.5),Vector2(3,3)),GOLD if b.hp>0 else RED)
 for e in sim.enemies:
  var p:Vector2=MINIMAP.position+sim.enemy_position(e)/Map.SIZE*MINIMAP.size
  draw_rect(Rect2(p,Vector2(1.5,1.5)),Color("cd755a"))
 var half:Vector2=VIEW.size/(zoom*2)
 var rect:=Rect2(MINIMAP.position+(camera_center-half)/Map.SIZE*MINIMAP.size,half*2/Map.SIZE*MINIMAP.size)
 draw_rect(rect,Color("f0dfad"),false,1.2)

func overlay(rect:Rect2,tag:String,title:String,description:String="")->void:
 buttons.clear()
 draw_rect(Rect2(0,0,1440,810),Color(0.035,0.045,0.035,0.78))
 Art.skin(self,rect,Color(0.98,1,0.93),19)
 label(tag,rect.position+Vector2(38,44),13,GOLD)
 label(title,rect.position+Vector2(36,94),34,IVORY,true)
 if description!="": wrapped(description,rect.position+Vector2(38,137),rect.size.x-76,17,MUTED,28)

func draw_briefing()->void:
 overlay(Rect2(355,105,730,600),"MISSION 01  /  THE HEARTHVALE BASIN","Carve a foothold in the valley.","Defend the Main hall and defeat the final Warlord that arrives at 15:00. Victory unlocks endless survival.")
 var rows:=[["01","Secure limited supplies","Build one woodcutter at the timber clearing and one quarry at the rock face. Upgrade each to increase its output."],["02","Build a defensive line","Drag joined walls and cover them with arrow towers and cannons. Great hordes bring stronger elite raiders. Enemies retaliate against firing defenses."],["03","Advance the Hall","Each age raises the Workshop research limit. Choose arrow or cannon projects to strengthen your defenses."]]
 for i in 3:
  var y:float=343+i*88
  label(rows[i][0],Vector2(395,y),27,GOLD,true)
  label(rows[i][1],Vector2(452,y-2),20,IVORY)
  wrapped(rows[i][2],Vector2(452,y+24),578,14,MUTED,22)
 button(Rect2(394,625,152,51),"Back","menu_back")
 button(Rect2(562,625,483,51),"Establish a settlement","start",true)

func draw_end()->void:
 var title="The frontier is still."
 var tag="SETTLEMENT PAUSED"
 var description="Your settlement is saved. Resume when you are ready."
 if screen=="victory":
  title="The foothold is secured."
  tag="MISSION COMPLETE  /  FINAL WARLORD DEFEATED"
  description=""
 elif screen=="defeat":
  title="The last hearth has fallen."
  tag="SETTLEMENT LOST"
  description="Your defenses leave ruins across the frontier. Return with a new plan and establish another settlement."
 overlay(Rect2(385,159,670,500),tag,title,description)
 for i in 3:
  var x:float=426+i*202
  label(["TIME HELD","RAIDERS DEFEATED","WAVE REACHED"][i],Vector2(x,398),11,MUTED)
  label([time_label(sim.elapsed),str(sim.kills),str(sim.wave)][i],Vector2(x,437),32,IVORY,true)
 button(Rect2(424,477,592,56),"Resume the settlement" if screen=="pause" else ("Continue endless survival" if screen=="victory" else "Establish a new settlement"),"resume" if screen=="pause" else ("endless" if screen=="victory" else "start"),true)
 if screen=="pause":
  button(Rect2(424,555,286,52),"Settings","settings",false,true,17)
  button(Rect2(730,555,286,52),"Save & menu","menu",false,true,16)
 else: button(Rect2(424,555,592,52),"Return to camp","menu",false,true,17)

func draw_settings()->void:
 overlay(Rect2(418,136,604,538),"SETTLEMENT OPTIONS","Settings")
 var rows:=[["Sound effects","Construction, resources and combat","sound",sound_on],["Music","The sounds of the frontier","music",music_on],["Reduce motion","Calmer smoke and sprite animations","motion",reduced_motion]]
 for i in 3:
  var y:float=288+i*95
  label(rows[i][0],Vector2(458,y),21,IVORY)
  label(rows[i][1],Vector2(458,y+28),13,MUTED)
  button(Rect2(871,y-25,110,49),"On" if rows[i][3] else "Off",rows[i][2],rows[i][3])
 button(Rect2(457,584,526,52),"Return","back",true)

func draw_guide()->void:
 overlay(Rect2(235,65,970,680),"FIELD MANUAL","Build a settlement worth defending.")
 var entries:=[["Explore the frontier","Drag the landscape to pan. While drawing walls, use two fingers to pan. Pinch to zoom. Tap the minimap to travel; Hall returns to your main building."],["Place buildings freely","Choose a right-hand card, tap a grid location to preview, then confirm Build. Place the woodcutter and stonemason on their marked sites."],["Gather and produce","Resource sites are scenery. Build a woodcutter on a marked timber site or a stonemason on a quarry for automatic supplies. Defeated raiders award gold."],["Hold the western approach","Raiders take a direct land route to the main hall and destroy buildings blocking them. Drag connected wall lines to defend the approach."],["Upgrade, repair or clear","Upgrade walls, towers and Regeneration at the Workshop. Upgrade other buildings individually."],["Secure the foothold","Defeat the final Warlord arriving at 15:00 to win, then continue endlessly. Stronger minibosses enter every five minutes."]]
 for i in entries.size():
  var p:=Vector2(274+(i%2)*462,245+(i/2)*141)
  label("0%d  %s"%[i+1,entries[i][0]],p,19,IVORY,true)
  wrapped(entries[i][1],p+Vector2(0,30),414,14,MUTED,24)
 label("DESKTOP   WASD / drag: pan   ·   Wheel: zoom   ·   1–7: build   ·   U: Workshop   ·   R: regeneration   ·   F: hall",Vector2(274,692),11,MUTED)
 button(Rect2(994,675,171,46),"Understood","back",true,true,16)

func draw_credits()->void:
 overlay(Rect2(325,94,790,600),"ART, AUDIO & ENGINE","Tabara: Last Hearth")
 label("Original image-generated scenery, unit sprites and interface art.",Vector2(363,241),17,IVORY)
 label("Godot 4.6.3  ·  Noto fonts  ·  Original synthesized audio",Vector2(363,270),15,MUTED)
 button(Rect2(363,600,714,52),"Return","back",true)
