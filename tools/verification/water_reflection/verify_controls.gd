extends SceneTree
var out := ""
var scene: Node
var report := {"schema":"water_reflection_controls_v1","failures":[],"scope":"Real engine input dispatch, UI visibility and short live movement; not complete route or visual-fidelity acceptance."}

func _initialize() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--water-controls-out="): out=argument.trim_prefix("--water-controls-out=")
	call_deferred("run")

func check(value: bool, message: String) -> void:
	if not value: report.failures.append(message)

func frames(count := 8) -> void:
	for i in count: await process_frame
	await RenderingServer.frame_post_draw

func send_key(key: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode=key;event.physical_keycode=key;event.pressed=pressed;event.echo=false
	Input.parse_input_event(event)
	await frames(2)

func tap(key: Key) -> void:
	await send_key(key,true)
	await send_key(key,false)

func snapshot(label: String) -> void:
	await frames()
	check(root.get_texture().get_image().save_png(out.path_join(label+".png"))==OK,"Screenshot failed: "+label)

func run() -> void:
	if out.is_empty() or not out.is_absolute_path() or DirAccess.dir_exists_absolute(out): quit(2);return
	if DirAccess.make_dir_recursive_absolute(out)!=OK: quit(2);return
	root.size=Vector2i(1280,720)
	scene=load("res://worlds.tscn").instantiate();root.add_child(scene)
	var ready := false
	for i in 3600:
		await process_frame
		if is_instance_valid(scene.source_renderer) and not scene.loading: ready=true;break
	if not ready: report.failures.append("Startup timeout");await finish();return
	await frames(24)
	var adapter: Node=scene.source_renderer.get("water_brdf")
	if not is_instance_valid(adapter): report.failures.append("Candidate missing");await finish();return
	report["map"]=scene.slug
	check(adapter.report.get("effective_mode",-1)==2,"Candidate did not start in mode2")
	var controls: Control=scene.get_node(scene.get_meta("controls_path"))
	check(controls.visible and adapter._comparison_label.visible,"Initial comparison prompt is hidden")
	var saved_time := Engine.time_scale
	Engine.time_scale=0.0
	await snapshot("01-candidate-visible")
	await tap(KEY_F8)
	check(adapter._mode==0 and adapter.report.get("effective_mode",-1)==0,"F8 did not switch to baseline")
	await snapshot("02-baseline-visible")
	await tap(KEY_TAB)
	check(not controls.visible and not adapter._comparison_label.visible,"Tab did not hide both interfaces")
	await tap(KEY_F8)
	check(adapter._mode==2 and adapter.report.get("effective_mode",-1)==2,"F8 did not restore candidate while UI hidden")
	await snapshot("03-candidate-hidden")
	await tap(KEY_TAB)
	check(controls.visible and adapter._comparison_label.visible,"Tab did not restore comparison prompt")
	Engine.time_scale=saved_time
	check(saved_time==1.0,"Expected normal-speed runtime")
	var before: Vector3=scene.player.global_position
	await send_key(KEY_D,true)
	await create_timer(1.6).timeout
	await send_key(KEY_D,false)
	await create_timer(0.8).timeout
	var outward: Vector3=scene.player.global_position
	await send_key(KEY_A,true)
	await create_timer(1.6).timeout
	await send_key(KEY_A,false)
	await create_timer(0.8).timeout
	var returned: Vector3=scene.player.global_position
	report["movement"]={"start":var_to_str(before),"outward":var_to_str(outward),"returned":var_to_str(returned),"outward_m":before.distance_to(outward),"return_m":outward.distance_to(returned),"time_scale":Engine.time_scale}
	check(before.distance_to(outward)>0.1 and outward.distance_to(returned)>0.1,"Live movement did not advance in both directions")
	check(scene.source_renderer.vertex_atmosphere._owner_errors().is_empty(),"Movement or input broke atmosphere owner")
	check(adapter.report.get("effective_mode",-1)==2,"Candidate lost mode2 during normal-speed movement")
	await snapshot("04-returned-visible")
	report["candidate"]=adapter.report.duplicate(true)
	await finish()

func finish() -> void:
	for key: Key in [KEY_D,KEY_A,KEY_F8,KEY_TAB]:
		var event := InputEventKey.new()
		event.keycode=key;event.physical_keycode=key;event.pressed=false
		Input.parse_input_event(event)
	if is_instance_valid(scene) and is_instance_valid(scene.source_renderer): report["shutdown"]=scene.source_renderer.shutdown()
	FileAccess.open(out.path_join("controls-report.json"),FileAccess.WRITE).store_string(JSON.stringify(report,"\t"))
	if is_instance_valid(scene): scene.queue_free()
	await frames(4)
	quit(0 if report.failures.is_empty() else 1)
