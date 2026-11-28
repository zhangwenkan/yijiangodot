extends SceneTree
## Rebuild captures from the current full renderer; no geometry changes.
## Repeat frozen raw faces and verify exact material/process restoration.
## An additional live-scene capture verifies an actual time_scale 1 -> 0 -> 1.
var out := ""
var selected_maps: Array[String]=["wuming","youxian"]
var skip_live := false
var scene: Node3D
var report := {"maps":[],"failures":[]}

func _initialize() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--capture-refresh-out="): out=argument.trim_prefix("--capture-refresh-out=")
		if argument.begins_with("--capture-refresh-map="): selected_maps=[argument.trim_prefix("--capture-refresh-map=")]
		if argument=="--capture-refresh-skip-live": skip_live=true
	call_deferred("run")

func settle(count: int=16) -> void:
	for i in count: await process_frame
	await RenderingServer.frame_post_draw

func pixel_difference(a: Image,b: Image) -> Dictionary:
	if a.get_size()!=b.get_size(): return {"error":"Image size changed"}
	var av:=a.get_data()
	var bv:=b.get_data()
	var changed:=0
	var maximum:=0
	for i in av.size():
		var d:=absi(int(av[i])-int(bv[i]))
		if d>0: changed+=1
		maximum=maxi(maximum,d)
	return {"changed_channels":changed,"max_channel_delta":maximum}

func save() -> void:
	report["source_after_sha256"]=source_hashes()
	if report.source_before_sha256!=report.source_after_sha256 and not report.failures.has("Production sources/cache changed during capture"): report.failures.append("Production sources/cache changed during capture")
	report["passed"]=report.failures.is_empty()
	FileAccess.open(out.path_join("capture-refresh-validation.json"),FileAccess.WRITE).store_string(JSON.stringify(report,"\t"))

func check_capture(slug: String, result: Dictionary, expected_time: float, context: String) -> void:
	var label := slug+" "+context
	var capture_report: Dictionary = result.get("report",{})
	if not str(result.get("error","Missing capture result")).is_empty(): report.failures.append(label+": capture failed "+str(result.get("error","Missing capture result")))
	if not capture_report.get("restored_scene_state",false): report.failures.append(label+": material/property/process restoration failed")
	if not capture_report.get("time_scale_restored",false): report.failures.append(label+": time state restoration failed")
	if float(capture_report.get("time_scale_before_capture",-1.0))!=expected_time or float(capture_report.get("time_scale_during_capture",-1.0))!=0.0 or float(capture_report.get("time_scale_before_restore",-1.0))!=0.0 or float(capture_report.get("time_scale_after_capture",-1.0))!=expected_time or Engine.time_scale!=expected_time:
		report.failures.append(label+": time scale did not follow expected pause/restore sequence")
	if int(capture_report.get("sky_feedback_overrides",0))<1: report.failures.append(label+": no sky feedback overrides")
	var sh9_overrides := int(capture_report.get("sh9_feedback_overrides",0))
	var sh9_emission_overrides := int(capture_report.get("sh9_emission_feedback_overrides",0))
	if sh9_overrides<1: report.failures.append(label+": no SH feedback producer disabled")
	if sh9_emission_overrides!=(1 if slug=="youxian" else 0): report.failures.append(label+": unexpected leaf SH emission override count")
	if not capture_report.get("sh9_feedback_disable_errors",[]).is_empty(): report.failures.append(label+": SH feedback disable failed")
	if int(capture_report.get("restored_sh9_feedback_overrides",-1))!=sh9_overrides: report.failures.append(label+": SH feedback switch restoration incomplete")
	if int(capture_report.get("restored_sh9_emission_feedback_overrides",-1))!=sh9_emission_overrides: report.failures.append(label+": leaf SH emission switch restoration incomplete")
	if not capture_report.get("roughness_unhandled",[]).is_empty(): report.failures.append(label+": unhandled capture material")
	var policy: Dictionary=capture_report.get("sky_height_fog_policy",{})
	var atmosphere: Dictionary=capture_report.get("atmosphere",{})
	if policy.get("status","")!="applied" or policy.get("sky_input_has_height_fog",true)!=false or int(policy.get("background_mode",-1))!=Environment.BG_COLOR:
		report.failures.append(label+": actual duplicated capture environment did not resolve clear sky false")
	if atmosphere.get("sky_input_has_height_fog",true)!=false or atmosphere.get("sky_input_policy",{})!=policy or not atmosphere.get("reflection_capture",false):
		report.failures.append(label+": production capture did not pass actual false policy into atmosphere")
	if atmosphere.get("status","")!="ready" or int(atmosphere.get("frames",0))<1: report.failures.append(label+": production capture atmosphere did not render")
	var main_environment: Environment=scene.source_renderer._environment
	if main_environment.background_mode!=Environment.BG_COLOR or main_environment.background_color!=Color.BLACK:
		report.failures.append(label+": main production background is not black BG_COLOR")
	if scene.source_renderer.atmosphere.effect.get("_sky_input_has_height_fog")!=false: report.failures.append(label+": main atmosphere flag is not false")
	var faces: Array=capture_report.get("captures",[])
	var expected: Array[String]=["px","nx","py","ny","pz","nz"]
	if capture_report.get("face_order",[])!=expected or faces.size()!=6: report.failures.append(label+": capture did not complete all six oriented faces")
	var hashes := {}
	for face: Dictionary in faces:
		var name: String=str(face.get("face",""))
		var raw_path: String=str(face.get("file","")).get_base_dir().path_join("face_"+name+"_raw.rgba16f")
		var data := FileAccess.get_file_as_bytes(raw_path)
		var digest := FileAccess.get_sha256(raw_path)
		if name not in expected or hashes.has(name): report.failures.append(label+": invalid/duplicate face name "+name)
		if data.size()!=128*128*8 or int(face.get("raw_bytes",-1))!=128*128*8 or digest.length()!=64: report.failures.append(label+": raw face size/hash mismatch "+name)
		if int(face.get("invalid_pixels",-1))!=0: report.failures.append(label+": invalid HDR face pixels "+name)
		hashes[name]=digest
	capture_report["verified_raw_face_sha256"]=hashes
	var cube: Cubemap=result.get("cube")
	if cube==null or cube.get_width()!=128 or cube.get_height()!=128 or cube.get_layers()!=6 or cube.get_format()!=Image.FORMAT_RGBAH:
		report.failures.append(label+": output cube shape/format mismatch")


func run() -> void:
	if out.is_empty() or DirAccess.dir_exists_absolute(out) or selected_maps.is_empty(): push_error("Requires fresh --capture-refresh-out"); quit(2); return
	for slug: String in selected_maps:
		if slug not in ["wuming","youxian"]: push_error("Invalid --capture-refresh-map"); quit(2); return
	report["schema"]="production_sky_capture_policy_v1"
	report["selected_maps"]=selected_maps
	report["skip_live"]=skip_live
	report["source_before_sha256"]=source_hashes()
	if not report.failures.is_empty(): quit(2); return
	root.size=Vector2i(1280,720)
	DirAccess.make_dir_recursive_absolute(out)
	scene=load("res://worlds.tscn").instantiate()
	root.add_child(scene)
	while not is_instance_valid(scene.house_driver) or scene.loading: await process_frame
	for slug: String in selected_maps:
		if scene.slug!=slug: await scene._load_world(slug)
		scene.tour_finished=true
		scene.player.set_review_motion(Vector2.ZERO)
		scene.house_driver.reset_outdoors()
		await settle(40)
		var old_time:=Engine.time_scale
		var old_process: int=scene.process_mode
		scene.process_mode=Node.PROCESS_MODE_DISABLED
		Engine.time_scale=0.0
		await settle(48)
		var before:=root.get_texture().get_image()
		before.save_png(out.path_join(slug+"-before.png"))
		await settle()
		var baseline_repeat:=root.get_texture().get_image()
		var entry: Dictionary={"map":slug,"captures":[],"baseline_repeat":pixel_difference(before,baseline_repeat),
			"controller_time_scale_before_freeze":old_time,"controller_time_scale_during_freeze":Engine.time_scale,
			"controller_process_mode_before_freeze":old_process}
		for repeat in 2:
			var capture: Node=load("res://sky_capture_candidate/capture_source_sky.gd").new()
			capture.source_atmosphere_slug=slug
			root.add_child(capture)
			var folder:=out.path_join(slug).path_join("capture-"+str(repeat))
			var result: Dictionary=await capture.capture(scene,scene.world,scene.source_renderer._environment,folder,128,Vector3.ZERO)
			entry.captures.append(result.get("report",{}))
			check_capture(slug,result,0.0,"frozen-"+str(repeat))
			capture.queue_free()
			await settle(32)
		entry["raw_repeat"]={}
		for face: String in ["px","nx","py","ny","pz","nz"]:
			var basename: String="face_"+face+"_raw.rgba16f"
			var a: String=FileAccess.get_sha256(out.path_join(slug).path_join("capture-0").path_join(basename))
			var b: String=FileAccess.get_sha256(out.path_join(slug).path_join("capture-1").path_join(basename))
			entry.raw_repeat[face]={"first_sha256":a,"second_sha256":b,"same":a==b and not a.is_empty()}
			if a!=b or a.is_empty(): report.failures.append(slug+": frozen raw face differs "+face)
		var after:=root.get_texture().get_image()
		after.save_png(out.path_join(slug+"-after.png"))
		entry["before_after"]=pixel_difference(before,after)
		if entry.baseline_repeat.get("changed_channels",-1)!=0: report.failures.append(slug+": baseline image unstable")
		if entry.before_after.get("changed_channels",-1)!=0: report.failures.append(slug+": capture changed frozen main image")
		scene.process_mode=old_process
		Engine.time_scale=old_time
		entry["controller_time_scale_after_restore"]=Engine.time_scale
		entry["controller_process_mode_after_restore"]=scene.process_mode
		entry["controller_state_restored"]=Engine.time_scale==old_time and scene.process_mode==old_process
		if not entry.controller_state_restored: report.failures.append(slug+": verifier outer freeze did not restore")
		if slug=="wuming" and not skip_live:
			# The exact image/raw comparisons above finish before normal time resumes.
			# This third capture exercises production pause/restore with scene processing active.
			var live_old_time := Engine.time_scale
			Engine.time_scale=1.0
			await settle(16)
			var live_processing_before := {"can_process":scene.can_process(),"process":scene.is_processing(),"physics_process":scene.is_physics_processing()}
			if not live_processing_before.can_process: report.failures.append(slug+": live capture started while scene processing was disabled")
			var live_capture: Node=load("res://sky_capture_candidate/capture_source_sky.gd").new()
			live_capture.source_atmosphere_slug=slug
			root.add_child(live_capture)
			var live_folder:=out.path_join(slug).path_join("capture-live-time")
			var live_result: Dictionary=await live_capture.capture(scene,scene.world,scene.source_renderer._environment,live_folder,128,Vector3.ZERO)
			entry["live_time_capture"]=live_result.get("report",{})
			entry["live_time_test"]={"outer_time_scale_before":live_old_time,"requested_time_scale":1.0,
				"observed_time_scale_after_capture":Engine.time_scale,"process_mode_after_capture":scene.process_mode,
				"image_equality_asserted":false,"process_mode_restored":scene.process_mode==old_process,
				"scene_processing_before":live_processing_before,
				"scene_processing_after":{"can_process":scene.can_process(),"process":scene.is_processing(),"physics_process":scene.is_physics_processing()}}
			check_capture(slug,live_result,1.0,"live-time")
			if not entry.live_time_test.process_mode_restored: report.failures.append(slug+": live capture changed scene process mode")
			if entry.live_time_test.scene_processing_after!=live_processing_before: report.failures.append(slug+": live capture changed scene processing flags")
			live_capture.queue_free()
			Engine.time_scale=live_old_time
			entry.live_time_test["outer_time_scale_after_restore"]=Engine.time_scale
			entry.live_time_test["outer_time_scale_restored"]=Engine.time_scale==live_old_time
			if not entry.live_time_test.outer_time_scale_restored: report.failures.append(slug+": live test outer time scale restoration failed")
			await settle(8)
		report.maps.append(entry)
		save()
		print("SOURCE_CAPTURE_REFRESH_MAP ",slug," ",report.failures)
	report["shutdown"]=scene.source_renderer.shutdown()
	check_shutdown(report.shutdown)
	if report.shutdown.get("status","")!="restored": report.failures.append("Renderer shutdown did not return restored")
	scene.queue_free()
	await settle(8)
	save()
	quit(0 if report.failures.is_empty() else 1)

func source_hashes() -> Dictionary:
	var paths: Array[String]=[get_script().resource_path,"res://scripts/verify_source_capture_refresh.gd","res://scripts/original_environment.gd","res://scripts/original_source_renderer.gd","res://sky_capture_candidate/capture_source_sky.gd","res://sky_capture_candidate/source_sky_hdr_readback.gd","res://source_atmosphere_candidate/source_sky_height_fog_policy.gd","res://source_atmosphere_candidate/source_atmosphere_effect.gd","res://source_atmosphere_candidate/source_atmosphere_compute.glsl.txt"]
	for slug: String in selected_maps:
		paths.append("res://source_reflection_candidate/"+slug+"-source-scene-capture.res")
		paths.append("res://sh9_candidate/"+slug+"-source-sh9.json")
		paths.append("res://source_atmosphere_candidate/"+slug+"-atmosphere.json")
		paths.append("res://source_lighting_candidate/"+slug+"-height-fog.json")
	var result := {}
	for path: String in paths:
		var digest := FileAccess.get_sha256(path)
		if digest.length()!=64: report.failures.append("Missing source hash "+path)
		result[path]=digest
	return result

func check_shutdown(value: Variant,context: String="shutdown") -> void:
	if value is Dictionary:
		if value.has("errors") and not value.errors.is_empty(): report.failures.append(context+": "+str(value.errors))
		if str(value.get("status","")) in ["failed","error","conflict","deferred"]: report.failures.append(context+": "+str(value.status))
		for key in value: check_shutdown(value[key],context+"/"+str(key))
	elif value is Array:
		for item in value: check_shutdown(item,context)
