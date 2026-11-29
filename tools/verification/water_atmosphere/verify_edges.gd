extends SceneTree
## Supplemental real-scene ownership checks only. No screenshot/cubemap capture.
## Writes only to a fresh --vatm-edge-out folder. Default renderer is production.
## Optional --vatm-edge-renderer accepts the staged renderer absolute path.
var output_dir := ""
var renderer_path := "res://scripts/original_source_renderer.gd"
var selected := "both"
var scene: Node3D
var context := ""
var report := {"schema":"vertex_atmosphere_edges_v1","cases":[],"failures":[]}

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--vatm-edge-out="): output_dir=arg.trim_prefix("--vatm-edge-out=")
		if arg.begins_with("--vatm-edge-renderer="): renderer_path=arg.trim_prefix("--vatm-edge-renderer=")
		if arg.begins_with("--vatm-edge-map="): selected=arg.trim_prefix("--vatm-edge-map=")
		if arg.begins_with("--map") or arg.begins_with("--source-rendering"):
			report.failures.append("Do not pass worlds.gd automatic map/rendering flags to this verifier")
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	if not ok: report.failures.append(context+": "+message)

func snapshot(materials: Array) -> Array:
	var rows: Array=[]
	for material: ShaderMaterial in materials:
		var parameters: Dictionary={}
		for item in material.shader.get_shader_uniform_list():
			parameters[item.name]=material.get_shader_parameter(item.name)
		rows.append({"material":material,"shader":material.shader,"parameters":parameters})
	return rows

func check_snapshot(rows: Array, label: String) -> void:
	for row: Dictionary in rows:
		check(row.material.shader==row.shader,label+" shader identity")
		for key in row.parameters:
			check(row.material.get_shader_parameter(key)==row.parameters[key],label+" uniform "+str(key))

func save_report() -> void:
	var file := FileAccess.open(output_dir.path_join("report.json"),FileAccess.WRITE)
	if file==null: push_error("Cannot write supplemental report");return
	file.store_string(JSON.stringify(report,"\t"));file.close()

func finish_scene() -> void:
	if is_instance_valid(scene): scene.queue_free()
	for i in 8: await process_frame
	scene=null

func run_case(slug: String, enable_atmosphere: bool, renderer_script: Script) -> void:
	context=slug+("/indoor-owner-conflict" if enable_atmosphere else "/atmosphere-disabled")
	var entry := {"label":context,"map":slug,"enable_atmosphere":enable_atmosphere}
	var before_failures: int=report.failures.size()
	scene=load("res://worlds.tscn").instantiate()
	scene.slug=slug;scene.source_rendering=false;scene.hide_ui=true
	root.add_child(scene)
	var deadline := Time.get_ticks_msec()+180000
	while not is_instance_valid(scene.house_driver) or scene.loading:
		if Time.get_ticks_msec()>deadline:
			check(false,"world load timed out")
			report.cases.append(entry);save_report();await finish_scene();return
		await process_frame
	check(scene.source_renderer==null,"must start without automatic renderer")
	if scene.source_renderer!=null:
		report.cases.append(entry);save_report();await finish_scene();return
	scene.tour_finished=true
	scene.house_driver.reset_outdoors()
	scene.process_mode=Node.PROCESS_MODE_DISABLED
	var renderer: Node=renderer_script.new()
	scene.add_child(renderer);scene.source_renderer=renderer
	var targets: Dictionary=renderer._vertex_atmosphere_targets(scene.world,slug)
	check(not targets.has("error"),"audited water draw inventory")
	if targets.has("error"):
		entry["inventory_error"]=targets
		report.cases.append(entry);save_report();await finish_scene();return
	entry["inventory"]=targets.counts
	var baseline := snapshot(targets.materials)
	var installed: Dictionary=renderer.setup(scene,true,enable_atmosphere)
	entry["setup_status"]=installed.get("status","missing")
	check(entry.setup_status=="installed","renderer setup")
	if not enable_atmosphere:
		check(renderer.vertex_atmosphere==null,"vertex owner absent when disabled")
		check(renderer.atmosphere==null,"full-screen atmosphere owner absent when disabled")
		check(not installed.has("vertex_atmosphere"),"no vertex atmosphere installation report")
		for material: ShaderMaterial in targets.materials:
			check(not material.shader.code.contains("source_vatm_"),"disabled setup leaves shader without vertex atmosphere")
			check(material.shader.code.contains("source_height_fog_to_godot"),"disabled setup retains HeightFog")
		scene.house_driver.set_inside(true)
		check(scene.house_driver.is_in_house,"disabled renderer still enters house")
	else:
		var owner: Node=renderer.vertex_atmosphere
		if not is_instance_valid(owner) or owner._states.is_empty():
			check(false,"vertex atmosphere must be installed")
			entry["shutdown"]=renderer.shutdown()
			report.cases.append(entry);save_report();await finish_scene();return
		scene.house_driver.set_inside(true)
		check(scene.house_driver.is_in_house,"house starts inside before conflict")
		for state: Dictionary in owner._states:
			var sun: Variant=state.material.get_shader_parameter("source_vatm_atmo_sun_color")
			check(sun is Vector4 and is_equal_approx(sun.w,0.1),"indoor vertex atmosphere uses source sun scale")
		var installed_before := snapshot(targets.materials)
		var changed: ShaderMaterial=targets.materials[0]
		var installed_shader: Shader=changed.shader
		changed.shader=installed_shader.duplicate()
		var conflict_before := snapshot(targets.materials)
		var signal_connected: bool=scene.house_driver.house_state_changed.is_connected(renderer._on_house_state)
		var sun_energy: float=renderer._sun.light_energy
		entry["adapter_conflict_restore"]=owner.restore()
		check(not entry.adapter_conflict_restore.errors.is_empty(),"adapter rejects later owner")
		check(entry.adapter_conflict_restore.restored==0,"adapter conflict restores no partial material")
		check_snapshot(conflict_before,"adapter conflict leaves all materials unchanged")
		entry["renderer_conflict_shutdown"]=renderer.shutdown()
		check(entry.renderer_conflict_shutdown.get("status","")=="restore_blocked","renderer blocks conflicting shutdown")
		check(scene.house_driver.is_in_house,"blocked shutdown preserves actual indoor state")
		check(scene.house_driver.house_state_changed.is_connected(renderer._on_house_state)==signal_connected,"blocked shutdown preserves house callback")
		check(renderer._sun.light_energy==sun_energy,"blocked shutdown preserves indoor light")
		check_snapshot(conflict_before,"blocked shutdown leaves all materials unchanged")
		changed.shader=installed_shader
		check_snapshot(installed_before,"later owner unwind restores installed state")
		# Complete shutdown while still indoors: normal cleanup must now reset outdoors.
		check(scene.house_driver.is_in_house,"remains inside until successful shutdown")
	entry["shutdown"]=renderer.shutdown()
	check(entry.shutdown.get("status","")=="restored","successful renderer shutdown")
	check(not scene.house_driver.is_in_house,"successful shutdown resets outdoors")
	check_snapshot(baseline,"restored original pre-renderer material")
	entry["passed"]=report.failures.size()==before_failures
	report.cases.append(entry);save_report()
	await finish_scene()

func run() -> void:
	if output_dir.is_empty() or DirAccess.dir_exists_absolute(output_dir) or selected not in ["both","wuming","youxian"]:
		push_error("Requires fresh --vatm-edge-out and optional --vatm-edge-map");quit(2);return
	if DirAccess.make_dir_recursive_absolute(output_dir)!=OK:
		push_error("Cannot create supplemental output directory");quit(2);return
	if not report.failures.is_empty(): save_report();quit(2);return
	var renderer_script: Script=load(renderer_path)
	if renderer_script==null:
		check(false,"Cannot load requested renderer");save_report();quit(2);return
	report["sources"]={"renderer":renderer_path,"renderer_sha256":FileAccess.get_sha256(renderer_path),"verifier_sha256":FileAccess.get_sha256(get_script().resource_path)}
	root.size=Vector2i(1280,720)
	for slug: String in (["wuming","youxian"] if selected=="both" else [selected]):
		await run_case(slug,false,renderer_script)
		await run_case(slug,true,renderer_script)
	report["passed"]=report.failures.is_empty()
	save_report()
	print("VERTEX_ATMOSPHERE_EDGES_RESULT ",JSON.stringify({"passed":report.passed,"failures":report.failures,"cases":report.cases.size()}))
	quit(0 if report.passed else 1)
