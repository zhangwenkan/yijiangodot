extends SceneTree
## Run serially in the main project. Uses the production renderer and the real world/house pipeline.
## Never writes production files. Output folder must be new. GPU rendering is intentional.
var out := ""
var selected := "both"
var refresh_capture := false
var scene: Node3D
var report := {"schema":"vertex_atmosphere_production_v1","maps":[],"failures":[]}
var adapter_script: Script
var renderer_script: Script

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--vatm-production-out="): out=arg.trim_prefix("--vatm-production-out=")
		if arg.begins_with("--vatm-production-map="): selected=arg.trim_prefix("--vatm-production-map=")
		if arg=="--vatm-production-capture": refresh_capture=true
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	if not ok: report.failures.append((scene.slug+": " if is_instance_valid(scene) else "")+message)

func save_report(name := "report.partial.json") -> void:
	var file := FileAccess.open(out.path_join(name),FileAccess.WRITE)
	if file==null: push_error("Cannot write report");return
	file.store_string(JSON.stringify(report,"\t"));file.close()

func snapshot(materials: Array) -> Array:
	var rows: Array=[]
	for material: ShaderMaterial in materials:
		var parameters: Dictionary={}
		for item in material.shader.get_shader_uniform_list(): parameters[item.name]=material.get_shader_parameter(item.name)
		rows.append({"material":material,"shader":material.shader,"parameters":parameters})
	return rows

func check_snapshot(rows: Array, label: String) -> void:
	for row: Dictionary in rows:
		check(row.material.shader==row.shader,label+" shader identity")
		for key in row.parameters:
			check(row.material.get_shader_parameter(key)==row.parameters[key],label+" uniform "+str(key))

func current_lower_state(owner: Node) -> Array:
	var rows: Array=[]
	for state: Dictionary in owner._states:
		var parameters: Dictionary={}
		for key in state.parameters: parameters[key]=state.material.get_shader_parameter(key)
		rows.append({"material":state.material,"shader":state.shader,"parameters":parameters})
	return rows

func verify_state(owner: Node, expected_scale: float, enabled: bool, label: String) -> Dictionary:
	var rows: Array=[]
	check(owner._states.size()>0,label+" has target materials")
	for state: Dictionary in owner._states:
		var material: ShaderMaterial=state.material
		var sun: Variant=material.get_shader_parameter("source_vatm_atmo_sun_color")
		check(material.shader==state.installed,label+" shader owner")
		check(sun is Vector4 and is_equal_approx(sun.w,expected_scale),label+" sun scale")
		check(material.get_shader_parameter("source_vatm_enabled")==enabled,label+" enabled")
		check(material.get_shader_parameter("source_vatm_emissive_normalization")==1.0,label+" CPU E")
		check(material.shader.code.contains("source_height_fog_to_godot(source_hf_result,false)"),label+" HeightFog fallback retained")
		rows.append({"family":state.family,"id":material.get_instance_id(),"shader_owner":material.shader==state.installed,"sun":var_to_str(sun),"enabled":material.get_shader_parameter("source_vatm_enabled"),"E":material.get_shader_parameter("source_vatm_emissive_normalization")})
	return {"label":label,"inside":scene.house_driver.is_in_house,"materials":rows,"policy":owner.report.get("exposure_policy",{}).duplicate(true)}

func capture_state(label: String) -> Dictionary:
	# Independent GPU comparison with the CPU E policy, same audited UBO layout.
	var reader: CompositorEffect=load("res://scripts/verification/diagnostics/stage_readback.gd").new()
	reader.effect_callback_type=CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	var compositor: Compositor=scene.camera.compositor
	var old_effects: Array[CompositorEffect]=[];old_effects.assign(compositor.compositor_effects)
	var effects: Array[CompositorEffect]=[reader];effects.append_array(old_effects)
	compositor.compositor_effects=effects
	for i in 8: await process_frame
	reader.request(1)
	var data: Dictionary={}
	for i in 120:
		await process_frame
		data=reader.take()
		if not data.is_empty(): break
	check(not data.is_empty(),label+" readback")
	var result := {"label":label,"readback":not data.is_empty()}
	if not data.is_empty():
		var ubo: PackedByteArray=data.scene_ubo
		check(ubo.size()==5696,label+" audited scene UBO length")
		if ubo.size()==5696:
			result["gpu_emissive_normalization"]=ubo.decode_float(2832)
			check(result.gpu_emissive_normalization==1.0,label+" CPU/GPU E agree")
		var file := FileAccess.open(out.path_join(scene.slug+"-"+label+".ubo"),FileAccess.WRITE)
		if file!=null: file.store_buffer(ubo);file.close()
	await RenderingServer.frame_post_draw
	check(root.get_texture().get_image().save_png(out.path_join(scene.slug+"-"+label+".png"))==OK,label+" screenshot")
	compositor.compositor_effects=old_effects
	return result

func verify_capture(owner: Node, materials: Array) -> Dictionary:
	var result := {"captures":[],"raw_repeat":{}}
	var prior_time := Engine.time_scale
	Engine.time_scale=0.0
	for i in 24: await process_frame
	var baseline := snapshot(materials)
	var process_before: bool=owner.is_processing()
	for repeat in 2:
		var capture_path: String="res://sky_capture_candidate/capture_source_sky.gd"
		var capture: Node=load(capture_path).new()
		capture.source_atmosphere_slug=scene.slug
		root.add_child(capture)
		var folder := out.path_join(scene.slug+"-capture-"+str(repeat))
		var captured: Dictionary=await capture.capture(scene,scene.world,scene.source_renderer._environment,folder,128,Vector3.ZERO)
		var detail: Dictionary=captured.get("report",{})
		check(str(captured.get("error","missing")).is_empty(),"sky capture completes")
		check(detail.get("restored_scene_state",false),"sky capture restores scene")
		check(detail.get("time_scale_restored",false),"sky capture restores time")
		check(detail.get("vertex_atmosphere_capture_errors",["missing"]).is_empty(),"sky capture E/settings policy")
		check(detail.get("vertex_atmosphere_capture_overrides",0)==owner._states.size(),"sky capture disables vertex sun disk for all water materials")
		check(owner.is_processing()==process_before,"capture restores owner processing flag")
		check_snapshot(baseline,"sky capture material restore")
		check(owner._owner_errors().is_empty(),"capture restores owner shader identity")
		result.captures.append(detail)
		capture.queue_free()
		for i in 12: await process_frame
	for face in ["px","nx","py","ny","pz","nz"]:
		var filename: String="face_"+face+"_raw.rgba16f"
		var first := FileAccess.get_sha256(out.path_join(scene.slug+"-capture-0").path_join(filename))
		var second := FileAccess.get_sha256(out.path_join(scene.slug+"-capture-1").path_join(filename))
		result.raw_repeat[face]={"first":first,"second":second,"same":first==second and not first.is_empty()}
		check(result.raw_repeat[face].same,"frozen cube repeat "+face)
	Engine.time_scale=prior_time
	return result

func run_map(slug: String) -> void:
	scene=load("res://worlds.tscn").instantiate()
	scene.slug=slug;scene.source_rendering=false;scene.hide_ui=true
	root.add_child(scene)
	while not is_instance_valid(scene.house_driver) or scene.loading: await process_frame
	check(scene.source_renderer==null,"test must start without automatic production renderer")
	scene.tour_finished=true
	scene.house_driver.reset_outdoors()
	# Freeze autonomous triggers but call the real set_inside API below.
	scene.process_mode=Node.PROCESS_MODE_DISABLED
	var renderer: Node=renderer_script.new();scene.add_child(renderer);scene.source_renderer=renderer
	var targets: Dictionary=renderer._vertex_atmosphere_targets(scene.world,slug)
	check(not targets.has("error"),"audited source target inventory")
	if targets.has("error"):
		report.maps.append({"map":slug,"error":targets});scene.queue_free();await process_frame;return
	var original := snapshot(targets.materials)
	var entry := {"map":slug,"states":[],"captures":[],"inventory":targets.counts}
	entry["install"]=renderer.setup(scene,true,true)
	check(renderer.report.get("status","")=="installed","renderer installed")
	check(not renderer.report.get("vertex_atmosphere",{}).has("error"),"vertex atmosphere installed")
	var owner: Node=renderer.vertex_atmosphere
	if owner._states.is_empty():
		report.maps.append(entry);renderer.shutdown();scene.queue_free();await process_frame;return
	entry.states.append(verify_state(owner,1.0,true,"outdoor"))
	entry.captures.append(await capture_state("outdoor"))
	scene.house_driver.set_inside(true)
	entry.states.append(verify_state(owner,0.1,true,"indoor"))
	entry.captures.append(await capture_state("indoor"))
	# Removing only this owner preserves the lower owners' current indoor uniforms.
	var indoor_lower := current_lower_state(owner)
	entry["indoor_restore"]=owner.restore()
	check(entry.indoor_restore.errors.is_empty(),"indoor independent restore")
	check_snapshot(indoor_lower,"indoor lower-owner preservation")
	entry["reinstall_inside"]=owner.install(targets.materials,"res://source_atmosphere_candidate/"+slug+"-atmosphere.json",{"camera":scene.camera,"source_map":slug,"native_evidence":"youxian-frame1987-v4-water-ocean"})
	check(not entry.reinstall_inside.has("error"),"reinstall while already inside")
	owner.set_enabled(true,true)
	renderer._on_house_state(scene.house_driver.is_in_house)
	entry.states.append(verify_state(owner,0.1,true,"initially-inside"))
	scene.house_driver.set_inside(false)
	entry.states.append(verify_state(owner,1.0,true,"exit"))
	entry.captures.append(await capture_state("exit"))
	if refresh_capture: entry["capture_refresh"]=await verify_capture(owner,targets.materials)
	var disabled: Dictionary=owner.set_enabled(false,false)
	check(disabled.errors.is_empty(),"disable accepts current owner")
	entry.states.append(verify_state(owner,1.0,false,"explicit-height-fog-fallback"))
	owner.set_enabled(true,true)
	# Actual camera property mutation must disable unsupported shared E without guessing.
	var attrs: CameraAttributesPractical=scene.camera.attributes
	attrs.exposure_multiplier=2.0
	entry["unsupported_exposure"]=owner.refresh_exposure_policy()
	check(entry.unsupported_exposure.has("policy") and entry.unsupported_exposure.policy.has("error"),"unsupported E rejected")
	entry.states.append(verify_state(owner,1.0,false,"unsupported-E-fallback"))
	attrs.exposure_multiplier=1.0
	owner.refresh_exposure_policy()
	entry.states.append(verify_state(owner,1.0,true,"supported-E-restored"))
	# Simulate a later owner. Restore must reject before touching any material.
	var installed_before := snapshot(targets.materials)
	var changed: ShaderMaterial=targets.materials[0]
	var installed_shader: Shader=changed.shader
	changed.shader=installed_shader.duplicate()
	entry["later_owner_restore"]=owner.restore()
	check(not entry.later_owner_restore.errors.is_empty() and entry.later_owner_restore.restored==0,"owner conflict is atomic")
	var connected_before: bool=scene.house_driver.house_state_changed.is_connected(renderer._on_house_state)
	var inside_before: bool=scene.house_driver.is_in_house
	entry["renderer_later_owner_shutdown"]=renderer.shutdown()
	check(entry.renderer_later_owner_shutdown.get("status","")=="restore_blocked","renderer blocks before owner conflict")
	check(scene.house_driver.house_state_changed.is_connected(renderer._on_house_state)==connected_before,"failed shutdown retains house connection")
	check(scene.house_driver.is_in_house==inside_before,"failed shutdown retains house state")
	changed.shader=installed_shader
	check_snapshot(installed_before,"later owner unwind")
	entry["shutdown"]=renderer.shutdown()
	check(entry.shutdown.get("status","")=="restored","full renderer shutdown")
	check(entry.shutdown.get("vertex_atmosphere",{}).get("errors",["missing"]).is_empty(),"vertex owner restored first")
	check_snapshot(original,"full pre-renderer state")
	report.maps.append(entry);save_report()
	scene.queue_free()
	for i in 8: await process_frame
	scene=null

func run() -> void:
	if out.is_empty() or DirAccess.dir_exists_absolute(out) or selected not in ["both","wuming","youxian"]:
		push_error("Requires fresh --vatm-production-out and optional --vatm-production-map");quit(2);return
	DirAccess.make_dir_recursive_absolute(out)
	var engine := Engine.get_version_info()
	if engine.get("major",0)!=4 or engine.get("minor",0)!=7 or engine.get("patch",0)!=2 or not str(engine.get("hash","")).begins_with("ed1daf0bf"):
		check(false,"Unsupported engine for UBO readback");save_report("report.json");quit(2);return
	check(RenderingServer.get_current_rendering_method()=="forward_plus","Forward+ required")
	if not report.failures.is_empty(): save_report("report.json");quit(2);return
	var base: String="res://"
	renderer_script=load(base.path_join("scripts/original_source_renderer.gd"))
	adapter_script=load(base.path_join("source_vertex_atmosphere_candidate/source_vertex_atmosphere_adapter.gd"))
	report["sources"]={"renderer":FileAccess.get_sha256(renderer_script.resource_path),"adapter":FileAccess.get_sha256(adapter_script.resource_path),"verifier":FileAccess.get_sha256(get_script().resource_path)}
	report["engine"]=engine
	root.size=Vector2i(1280,720)
	for slug: String in (["wuming","youxian"] if selected=="both" else [selected]): await run_map(slug)
	report["passed"]=report.failures.is_empty()
	save_report("report.json")
	print("VERTEX_ATMOSPHERE_PRODUCTION_RESULT ",JSON.stringify({"passed":report.passed,"failures":report.failures,"maps":report.maps.size()}))
	quit(0 if report.passed else 1)
