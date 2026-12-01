extends SceneTree
var out := ""
var scene: Node3D
var report: Dictionary={"failures":[],"maps":[],"scope":"Production default, F9 switch/restore, actual house state and short walk/stop/return, map switching. No performance or full navigation acceptance."}

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):out=arg.trim_prefix("--out=")
	call_deferred("run")

func check(ok: bool,message: String) -> bool:
	if not ok:report.failures.append(message)
	return ok

func frames(n: int) -> void:
	for i in n:await process_frame

func state() -> Dictionary:
	return scene.source_renderer.film.get_diagnostic_state()

func press_f9() -> void:
	var event:=InputEventKey.new();event.keycode=KEY_F9;event.pressed=true
	scene._unhandled_input(event)
	await frames(8)

func walk(motion: Vector2,seconds: float) -> Dictionary:
	scene.player.set_review_motion(motion)
	var start: Vector3=scene.player.global_position
	var begun:=Time.get_ticks_msec();var draws:=Engine.get_frames_drawn()
	await create_timer(seconds).timeout
	var finish: Vector3=scene.player.global_position
	return {"motion":str(motion),"position_before":var_to_str(start),"position_after":var_to_str(finish),"distance":start.distance_to(finish),"wall_seconds":(Time.get_ticks_msec()-begun)/1000.0,"draws":Engine.get_frames_drawn()-draws,"time_scale":Engine.time_scale}

func inspect_map() -> void:
	for i in 3600:
		await process_frame
		if not scene.loading and is_instance_valid(scene.source_renderer):break
	await frames(12)
	var slug: String=scene.slug
	var row: Dictionary={"map":slug,"initial":state()}
	check(row.initial.status=="ready" and row.initial.effective_mode==1,slug+": default LUT not ready")
	check(scene.source_renderer.water_brdf==null,slug+": BRDF must not be loaded")
	var old_process: int=scene.process_mode
	scene.process_mode=Node.PROCESS_MODE_DISABLED;Engine.time_scale=0
	await frames(10)
	var base_image: Image=root.get_texture().get_image();base_image.save_png(out.path_join(slug+"-lut.png"))
	await press_f9();row["after_f9"]=state()
	check(row.after_f9.requested_mode==0 and row.after_f9.effective_mode==0,slug+": F9 analytic failed")
	root.get_texture().get_image().save_png(out.path_join(slug+"-analytic.png"))
	await press_f9();row["after_f9_restore"]=state()
	check(row.after_f9_restore.effective_mode==1,slug+": F9 LUT restore failed")
	var restored: Image=root.get_texture().get_image();restored.save_png(out.path_join(slug+"-lut-restored.png"))
	row["f9_pixels_exact"]=base_image.get_data()==restored.get_data()
	check(row.f9_pixels_exact,slug+": F9 image restoration differs")
	scene.house_driver.set_inside(true);await frames(8);row["inside"]=state()
	check(row.inside.inside and row.inside.effective_table=="generated_indoor",slug+": house uses wrong Film")
	scene.house_driver.reset_outdoors();await frames(8);row["outside"]=state()
	check(not row.outside.inside and row.outside.effective_table=="generated_outdoor",slug+": outside LUT failed")
	scene.process_mode=old_process;Engine.time_scale=1.0
	row["movement"]=[]
	row.movement.append(await walk(Vector2(1,0),1.5))
	row.movement.append(await walk(Vector2.ZERO,1.0))
	row.movement.append(await walk(Vector2(-1,0),1.5))
	scene.player.set_review_motion(Vector2.ZERO)
	check(row.movement[0].distance>0.05 and row.movement[2].distance>0.05,slug+": walk did not move")
	for motion in row.movement:check(motion.draws>0 and motion.time_scale==1.0,slug+": live movement frames absent")
	await frames(3);root.get_texture().get_image().save_png(out.path_join(slug+"-live.png"))
	report.maps.append(row)
	print("FILM_PRODUCTION_MAP ",slug)

func run() -> void:
	if out.is_empty() or DirAccess.dir_exists_absolute(out):quit(2);return
	DirAccess.make_dir_recursive_absolute(out);root.size=Vector2i(1280,720)
	report["driver"]=RenderingServer.get_current_rendering_driver_name();report["method"]=RenderingServer.get_current_rendering_method()
	scene=load("res://worlds.tscn").instantiate();root.add_child(scene)
	await inspect_map()
	await scene._load_world("youxian")
	await inspect_map()
	await scene._load_world("wuming")
	await frames(12)
	report["reload"]=state();check(state().effective_mode==1 and state().status=="ready","Reload default LUT failed")
	report["shutdown"]=scene.source_renderer.shutdown();check(report.shutdown.status=="restored","Production shutdown failed")
	scene.queue_free();await frames(8)
	report["passed"]=report.failures.is_empty()
	var f:=FileAccess.open(out.path_join("production-report.json"),FileAccess.WRITE);f.store_string(JSON.stringify(report,"\t"));f.close()
	print("FILM_PRODUCTION_RESULT ",JSON.stringify({"passed":report.passed,"failures":report.failures}))
	quit(0 if report.passed else 1)
