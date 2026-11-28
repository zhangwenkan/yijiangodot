extends SceneTree
## One map per invocation. Parent controls the GPU driver and watchdog.
var scene: Node3D
var out := ""
var slug := "wuming"
const CANDIDATE_FILES := ["source_water_brdf_adapter.gd","source_water_brdf.gdshaderinc","water_brdf_tail.gdshaderinc","verify_water_brdf.gd"]
const MODE_CAPTURES := {"mode0":"01-installed-mode0","mode1":"02-raw-godot-dfg","mode2":"03-raw-native-brdf","mode3":"04-no-env-specular"}
var report := {"schema":"water_brdf_gpu_v2","scope":"Water reflection BRDF isolation; not complete original fidelity", "failures":[],"captures":[]}
var mode_images: Dictionary={}
var candidate_directory := ""
var roi_policy: Dictionary={}

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--water-brdf-out="): out=arg.trim_prefix("--water-brdf-out=")
		if arg.begins_with("--water-brdf-map="): slug=arg.trim_prefix("--water-brdf-map=")
	call_deferred("run")

func check(value: bool, message: String) -> void:
	if not value: report.failures.append(message)

func candidate_hashes() -> Dictionary:
	var hashes: Dictionary={}
	for name in CANDIDATE_FILES:
		var digest := FileAccess.get_sha256(candidate_directory.path_join(name))
		check(digest.length()==64,"Missing or unreadable candidate: "+name)
		hashes[name]=digest
	return hashes

func capture(label: String) -> String:
	for i in 10: await process_frame
	await RenderingServer.frame_post_draw
	var captured: Image=root.get_texture().get_image()
	var path := out.path_join(label+".png")
	check(captured.save_png(path)==OK,"PNG save: "+label)
	var hashing := HashingContext.new()
	hashing.start(HashingContext.HASH_SHA256)
	hashing.update(captured.get_data())
	var digest := hashing.finish().hex_encode()
	report.captures.append({"label":label,"png":path,"pixels_sha256":digest,"width":captured.get_width(),"height":captured.get_height()})
	if label in MODE_CAPTURES.values():
		captured.convert(Image.FORMAT_RGB8)
		mode_images[label]=captured
	return digest

func validate_visible_controls() -> void:
	var controls: Dictionary={}
	var off: Image=mode_images.get(MODE_CAPTURES.mode3)
	if off==null:
		check(false,"Missing environment-off image for visible controls.")
		return
	var reference: Array=roi_policy.get("reference_size",[])
	if reference.size()!=2 or off.get_width()!=int(reference[0]) or off.get_height()!=int(reference[1]):
		check(false,"Water ROI policy requires its original reference resolution.")
		return
	var rois: Dictionary=roi_policy.get("maps",{}).get(slug,{}).get("rois",{})
	if rois.is_empty():
		check(false,"No fixed water ROIs for this map.")
		return
	var width := off.get_width()
	var height := off.get_height()
	var off_pixels := off.get_data()
	for mode in ["mode0","mode1","mode2"]:
		var on: Image=mode_images.get(MODE_CAPTURES[mode])
		if on==null or on.get_size()!=off.get_size():
			check(false,"Missing/mismatched visible-control image: "+mode)
			continue
		var on_pixels := on.get_data()
		var union_mask := PackedByteArray()
		union_mask.resize(width*height)
		union_mask.fill(0)
		var union_changed := 0
		var summed_changed := 0
		var per_roi: Dictionary={}
		for name in rois:
			var box: Array=rois[name]
			if box.size()!=4 or int(box[0])<0 or int(box[1])<0 or int(box[2])>width or int(box[3])>height or int(box[0])>=int(box[2]) or int(box[1])>=int(box[3]):
				check(false,"Invalid fixed water ROI: "+str(name))
				continue
			var changed := 0
			for y in range(int(box[1]),int(box[3])):
				for x in range(int(box[0]),int(box[2])):
					var pixel := y*width+x
					var offset := pixel*3
					if on_pixels[offset]!=off_pixels[offset] or on_pixels[offset+1]!=off_pixels[offset+1] or on_pixels[offset+2]!=off_pixels[offset+2]:
						changed+=1
						if union_mask[pixel]==0:
							union_mask[pixel]=1
							union_changed+=1
			per_roi[name]=changed
			summed_changed+=changed
		controls[mode]={"water_roi_changed_pixels_union":union_changed,"water_roi_changed_pixels_sum":summed_changed,"per_roi":per_roi}
		check(union_changed>0,mode+": environment on/off produced no RGB change in fixed visible-water ROIs.")
	report["visible_reflection_controls"]=controls
	report["visible_control_limit"]="Fixed visual screen ROIs, not a GPU material ID mask. Nonzero effect does not establish source UE equivalence; mode1 vs mode2 need not differ."

func run() -> void:
	if out.is_empty() or slug not in ["wuming","youxian"]:
		push_error("Requires --water-brdf-out and --water-brdf-map=wuming|youxian.")
		quit(2);return
	if FileAccess.file_exists(out.path_join("water-brdf-report.json")) or FileAccess.file_exists(out.path_join("00-production.png")):
		push_error("Refusing to overwrite an existing diagnostic run: "+out)
		quit(2);return
	if DirAccess.make_dir_recursive_absolute(out)!=OK:
		push_error("Cannot create diagnostic output: "+out)
		quit(2);return
	candidate_directory=get_script().resource_path.get_base_dir()
	report["candidate"]={"directory":candidate_directory,"before_sha256":candidate_hashes()}
	var policy_path := candidate_directory.path_join("roi-policy.json")
	var policy: Variant=JSON.parse_string(FileAccess.get_file_as_string(policy_path))
	if policy is Dictionary: roi_policy=policy
	check(not roi_policy.is_empty(),"Missing/invalid fixed water ROI policy.")
	report["roi_policy"]={"path":policy_path,"sha256":FileAccess.get_sha256(policy_path),"policy":roi_policy}
	report["map"]=slug
	report["driver"]=RenderingServer.get_current_rendering_driver_name()
	report["method"]=RenderingServer.get_current_rendering_method()
	check(report.method=="forward_plus","Requires Forward+; headless is parse-only.")
	root.size=Vector2i(1280,720)
	scene=load("res://worlds.tscn").instantiate()
	root.add_child(scene)
	while not is_instance_valid(scene.source_renderer) or scene.loading: await process_frame
	if scene.slug!=slug: await scene._load_world(slug)
	scene.tour_finished=true
	scene.house_driver.reset_outdoors()
	for i in 24: await process_frame
	var previous_scale := Engine.time_scale
	var previous_process: int=scene.process_mode
	scene.process_mode=Node.PROCESS_MODE_DISABLED
	Engine.time_scale=0.0
	var baseline := await capture("00-production")
	var baseline_repeat := await capture("00-production-repeat")
	check(baseline==baseline_repeat,"Frozen production repeat is not exact; do not attribute all A/B changes to BRDF.")
	var candidate_path: String=candidate_directory.path_join("source_water_brdf_adapter.gd")
	var adapter: Node=load(candidate_path).new()
	root.add_child(adapter)
	report["install"]=adapter.install(scene,{"mode":0})
	if report.install.has("error"):
		check(false,str(report.install.error))
	else:
		report["shader_evidence"]=adapter.save_evidence(out.path_join("shader-evidence"))
		check(not report.shader_evidence.has("error"),"Shader/uniform evidence failed: "+str(report.shader_evidence.get("error","")))
		var installed_baseline := await capture("01-installed-mode0")
		check(baseline==installed_baseline,"Installing disabled diagnostic changed the picture.")
		for entry in [{"mode":1,"name":"02-raw-godot-dfg"},{"mode":2,"name":"03-raw-native-brdf"},{"mode":3,"name":"04-no-env-specular"}]:
			adapter.set_mode(entry.mode)
			var first := await capture(entry.name)
			var second := await capture(entry.name+"-repeat")
			check(first==second,entry.name+": repeat is not exact.")
		validate_visible_controls()
		adapter._on_house_state(true)
		check(not bool(adapter.report.get("enabled",true)),"Indoor suppression flag missing.")
		adapter._on_house_state(false)
		check(bool(adapter.report.get("enabled",false)),"Outdoor suppression flag failed to restore.")
		report["indoor_scope"]="Only adapter state toggle checked; no claim of actual house route coverage."
		report["restore"]=adapter.restore()
		check(report.restore.errors.is_empty(),"Material/shader restoration failed.")
		check(int(report.restore.get("restored",0))==1,"Expected exactly one restored Water material.")
		var restored := await capture("05-restored-production")
		check(baseline==restored,"Restored production picture is not exact.")
	scene.process_mode=previous_process
	Engine.time_scale=previous_scale
	report["controller_restored"]=scene.process_mode==previous_process and Engine.time_scale==previous_scale
	check(report.controller_restored,"Controller restoration failed.")
	adapter.queue_free()
	report.candidate["after_sha256"]=candidate_hashes()
	check(report.candidate.before_sha256==report.candidate.after_sha256,"Candidate source changed during the run.")
	check(FileAccess.get_sha256(policy_path)==report.roi_policy.sha256,"Fixed ROI policy changed during the run.")
	report["passed"]=report.failures.is_empty()
	var handle := FileAccess.open(out.path_join("water-brdf-report.json"),FileAccess.WRITE)
	if handle==null:
		push_error("Cannot write water-brdf-report.json.")
		quit(2);return
	handle.store_string(JSON.stringify(report,"\t"))
	handle.close()
	print("WATER_BRDF_DIAGNOSTIC ",JSON.stringify({"map":slug,"passed":report.passed,"failures":report.failures}))
	scene.queue_free()
	for i in 6: await process_frame
	quit(0 if report.passed else 1)
