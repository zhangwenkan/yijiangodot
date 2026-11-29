extends SceneTree
## Verify default production bindings through Wuming -> Youxian -> Wuming reload.
## Calls actual house.set_inside; no doorway walk, adapter install, or uniform writes.
const COLORS := ["coral_mask","foam_1","foam_2","foam_3","foam_4","distortion_1","distortion_2","water_1","water_2","water_3","water_4"]
const NORMALS := {"waves_2_normal":"Waves_2_Normal","waves_1_normal":"Waves_1_Normal","water_4_normal":"Water_4_Normal","water_3_normal":"Water_3_Normal","water_2_normal":"Water_2_Normal","water_1_normal":"Water_1_Normal"}
const HOUSE_UNIFORMS := ["source_sh9_enabled","source_hf_sun_scale","source_vatm_atmo_sun_color","source_lf_sun_enabled"]
const SOURCES := ["res://project.godot","res://sky_capture_candidate/capture_source_sky.gd","res://source_reflection_candidate/wuming-source-scene-capture.res","res://source_reflection_candidate/youxian-source-scene-capture.res","res://sh9_candidate/wuming-source-sh9.json","res://sh9_candidate/youxian-source-sh9.json","res://scripts/worlds.gd","res://scripts/original_environment.gd","res://scripts/original_house.gd","res://scripts/original_source_renderer.gd","res://shaders/original_water_approx.gdshader","res://source_water_distortion_candidate/source_water_binding.gd","res://source_vertex_atmosphere_candidate/source_vertex_atmosphere_adapter.gd"]
var out := ""
var manifest_path := ""
var manifest: Dictionary={}
var scene: Node3D
var input_hashes: Dictionary={}
var normal_files: Dictionary={}
var report := {"schema":"water_samplers_installed_v1","checks":[],"failures":[],"scope":"Default production renderer and actual house.set_inside outdoor/indoor/outdoor signals. Not a doorway walk, image A/B, or art acceptance. Checks 17 declared aniso hints and effective project/main viewport cap enum3. Checker never sets shader parameters or installs owners; effective GPU sampler descriptors remain unproven."}

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--installed-samplers-out="): out=arg.trim_prefix("--installed-samplers-out=")
		if arg.begins_with("--installed-samplers-manifest="): manifest_path=arg.trim_prefix("--installed-samplers-manifest=")
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	if not ok: report.failures.append(message)

func digest(bytes: PackedByteArray) -> String:
	var hash := HashingContext.new();hash.start(HashingContext.HASH_SHA256);hash.update(bytes)
	return hash.finish().hex_encode()

func save_report(name: String) -> bool:
	var file := FileAccess.open(out.path_join(name),FileAccess.WRITE)
	if file==null:
		check(false,"Cannot open installed sampler report: "+name)
		report["passed"]=false;push_error(str(report.failures.back()));return false
	file.store_string(JSON.stringify(report,"\t"));file.flush()
	var error := file.get_error()
	file.close()
	if error!=OK:
		check(false,"Cannot write installed sampler report: "+name+" error="+str(error))
		report["passed"]=false;push_error(str(report.failures.back()));return false
	return true

func source_hashes() -> Dictionary:
	var result: Dictionary={}
	for path in SOURCES: result[path]=FileAccess.get_sha256(path)
	result[get_script().resource_path]=FileAccess.get_sha256(get_script().resource_path)
	result[manifest_path]=FileAccess.get_sha256(manifest_path)
	return result

func parameters(material: ShaderMaterial) -> Dictionary:
	var result: Dictionary={}
	for item in material.shader.get_shader_uniform_list(): result[str(item.name)]=material.get_shader_parameter(item.name)
	return result

func describe(values: Dictionary) -> Dictionary:
	var result: Dictionary={}
	for key in values:
		var value: Variant=values[key]
		result[key]={"type":type_string(typeof(value)),"value":var_to_str(value)}
		if value is Resource: result[key].merge({"id":value.get_instance_id(),"path":value.resource_path})
	return result


func sampler_policy(material: ShaderMaterial, label: String) -> Dictionary:
	var result := {"source_shader_sha256":FileAccess.get_sha256("res://shaders/original_water_approx.gdshader"),
		"assembled_shader_sha256":material.shader.code.sha256_text(),"declarations":[],
		"project_cap":ProjectSettings.get_setting_with_override("rendering/textures/default_filters/anisotropic_filtering_level"),
		"viewport_cap":root.anisotropic_filtering_level,"cap_8_enum":Viewport.ANISOTROPY_8X,
		"gpu_descriptor_validated":false}
	check(result.cap_8_enum==3,label+": expected Godot 8x enum 3")
	check(result.project_cap==3,label+": production global aniso cap must be enum3")
	check(result.viewport_cap==Viewport.ANISOTROPY_8X,label+": actual main viewport cap must be 8x")
	var source_code := FileAccess.get_file_as_string("res://shaders/original_water_approx.gdshader")
	var keys: Array=[]
	keys.append_array(COLORS);keys.append_array(NORMALS.keys())
	for key in keys:
		var hint := "hint_normal" if key in NORMALS else "source_color"
		var expected: String="uniform sampler2D "+str(key)+" : "+hint+", repeat_enable, filter_linear_mipmap_anisotropic;"
		var source_count := source_code.count(expected)
		var assembled_count := material.shader.code.count(expected)
		check(source_count==1,label+": production sampler declaration "+str(key))
		check(assembled_count==1,label+": assembled sampler declaration "+str(key))
		result.declarations.append({"parameter":key,"expected":expected,"source_count":source_count,"assembled_count":assembled_count})
	check(result.declarations.size()==17,label+": expected 17 Water asset declarations")
	var target: Dictionary=scene.source_renderer._vertex_atmosphere_targets(scene.world,scene.slug)
	check(not target.has("error"),label+": production Water/Ocean source SHA guard rejects deployed shader")
	result["source_guard"]={"error":target.get("error",""),"counts":target.get("counts",{})}
	return result

func bindings(material: ShaderMaterial, label: String) -> Dictionary:
	var rows: Array=[]
	for item: Dictionary in manifest.textures:
		var key: String=item.parameter
		var expected_path := "res://"+str(item.candidate_relative_path)
		var texture: Texture2D=material.get_shader_parameter(key) as Texture2D
		if texture==null: check(false,label+": missing "+key);continue
		var path: String=texture.resource_path
		check(path==expected_path,label+": native resource path differs "+key)
		var actual_sha := FileAccess.get_sha256(expected_path)
		check(actual_sha==str(item.sha256),label+": installed DDS SHA differs "+key)
		var payload := FileAccess.get_file_as_bytes(expected_path)
		var image: Image=texture.get_image()
		var row := {"parameter":key,"id":texture.get_instance_id(),"path":path,"file_sha256":actual_sha,"expected_sha256":item.sha256,"texture_class":texture.get_class()}
		if image==null or image.is_empty(): check(false,label+": no runtime image "+key);rows.append(row);continue
		row.merge({"format":image.get_format(),"compressed":image.is_compressed(),"dimensions":[image.get_width(),image.get_height()],"mip_count_including_base":image.get_mipmap_count()+1,"payload_sha256":digest(image.get_data()),"payload_exact":image.get_data()==payload.slice(128)})
		check(image.get_format()==Image.FORMAT_DXT1 and image.is_compressed(),label+": BC1 format differs "+key)
		check(image.has_mipmaps() and image.get_mipmap_count()==10,label+": 11 native mips absent "+key)
		check(image.get_width()==int(item.width) and image.get_height()==int(item.height),label+": dimensions differ "+key)
		check(row.payload_exact,label+": original compressed mip payload differs "+key)
		rows.append(row)
	check(rows.size()==11,label+": expected 11 color bindings")
	var normals: Dictionary={}
	for key in NORMALS:
		var texture: Texture2D=material.get_shader_parameter(key) as Texture2D
		if texture==null: check(false,label+": missing normal "+key);continue
		var path := "res://assets/environment/textures/"+str(NORMALS[key])+"_native.dds"
		check(texture.resource_path==path,label+": original normal path differs "+key)
		var hash := FileAccess.get_sha256(path)
		if not normal_files.has(path): normal_files[path]=hash
		check(not hash.is_empty() and hash==normal_files[path],label+": normal source changed "+key)
		var normal_image: Image=texture.get_image()
		var normal_payload := FileAccess.get_file_as_bytes(path)
		var payload_offset := 148 if normal_payload.slice(84,88).get_string_from_ascii()=="DX10" else 128
		var normal_record := {"id":texture.get_instance_id(),"path":texture.resource_path,"sha256":hash,
			"provenance_scope":"Runtime payload equals currently installed DDS and its SHA is unchanged during this run. Original-game payload provenance relies on the separate audited source hash chain; this checker does not independently re-extract original assets."}
		if normal_image==null or normal_image.is_empty(): check(false,label+": normal runtime image absent "+key)
		else:
			normal_record.merge({"format":normal_image.get_format(),"compressed":normal_image.is_compressed(),"mip_levels":normal_image.get_mipmap_count()+1,
				"payload_sha256":digest(normal_image.get_data()),"payload_exact":normal_image.get_data()==normal_payload.slice(payload_offset)})
			check(normal_image.get_format()==Image.FORMAT_RGTC_RG and normal_image.is_compressed(),label+": BC5 normal format differs "+key)
			check(normal_image.has_mipmaps() and normal_record.payload_exact,label+": BC5 normal full original payload differs "+key)
		normals[key]=normal_record
	return {"colors":rows,"normals":normals,"sampler_policy":sampler_policy(material,label)}

func settle() -> void:
	for i in 20: await process_frame
	await RenderingServer.frame_post_draw

func shutdown_errors(value: Variant, label: String) -> void:
	if value is Dictionary:
		for key in value:
			if key=="errors" and value[key] is Array: check(value[key].is_empty(),label+": teardown errors "+str(value[key]))
			elif key=="error": check(str(value[key]).is_empty(),label+": teardown error "+str(value[key]))
			else: shutdown_errors(value[key],label+"/"+str(key))
	elif value is Array:
		for child in value: shutdown_errors(child,label)

func run() -> void:
	if out.is_empty() or not out.is_absolute_path() or DirAccess.dir_exists_absolute(out) or manifest_path.is_empty():
		push_error("Requires --installed-samplers-manifest and fresh absolute --installed-samplers-out");quit(2);return
	if DirAccess.make_dir_recursive_absolute(out)!=OK: push_error("Cannot create installed mip output directory");quit(2);return
	var value: Variant=JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
	if not value is Dictionary or not value.get("textures") is Array:
		check(false,"Invalid installed mip manifest");save_report("installed-samplers-report.json");quit(2);return
	manifest=value
	check(manifest.textures.size()==11,"Manifest must contain 11 textures")
	var seen: Dictionary={}
	for candidate: Variant in manifest.textures:
		if not candidate is Dictionary: check(false,"Manifest texture not an object");continue
		for key in ["parameter","candidate_relative_path","sha256"]: check(candidate.get(key) is String,"Missing manifest field "+key)
		var key: String=str(candidate.get("parameter",""))
		check(key in COLORS and not seen.has(key),"Manifest unexpected/duplicate color "+key);seen[key]=true
		check(str(candidate.get("candidate_relative_path","")).begins_with("assets/environment/textures/") and str(candidate.get("candidate_relative_path","")).ends_with("_native.dds") and not str(candidate.get("candidate_relative_path","")).contains(".."),"Unexpected installed DDS relative path")
		for dimension in ["width","height"]: check(candidate.get(dimension) is int or candidate.get(dimension) is float,"Missing manifest dimension "+dimension)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--map="): check(arg=="--map=wuming","Checker requires default Wuming startup")
		check(not arg.begins_with("--tour="),"Tour unsupported in installed binding check")
	input_hashes=source_hashes();report["sources_before"]=input_hashes
	for path in input_hashes: check(not str(input_hashes[path]).is_empty(),"Missing production source "+path)
	if not report.failures.is_empty(): save_report("installed-samplers-report.json");quit(2);return
	report["engine"]=Engine.get_version_info()
	report["backend"]={"driver":RenderingServer.get_current_rendering_driver_name(),"method":RenderingServer.get_current_rendering_method()}
	report["default_production_backend"]=report.backend.driver=="vulkan" and report.backend.method=="forward_plus"
	root.size=Vector2i(1280,720)
	scene=load("res://worlds.tscn").instantiate();root.add_child(scene)
	var ready := false
	for i in 3600:
		await process_frame
		if is_instance_valid(scene.source_renderer) and not scene.loading: ready=true;break
	if not ready:
		check(false,"Production startup timed out");save_report("installed-samplers-report.json");scene.queue_free();await process_frame;quit(2);return
	for case in [{"map":"wuming","name":"01-wuming"},{"map":"youxian","name":"02-youxian"},{"map":"wuming","name":"03-wuming-reloaded"}]:
		if scene.slug!=case.map: await scene._load_world(case.map)
		scene.tour_finished=true;scene.house_driver.reset_outdoors();await settle()
		var renderer: Node=scene.source_renderer
		check(scene.slug==case.map,str(case.name)+": actual loaded map differs")
		check(renderer.report.get("status","")=="installed",str(case.name)+": production renderer not installed")
		var binding: Node=renderer.water_binding
		var entry := {"map":case.map,"name":case.name,"phases":[],"renderer_id":renderer.get_instance_id()}
		if binding==null or binding.report.bound!=1 or binding.material==null:
			check(false,str(case.name)+": production Water binding absent")
			entry["shutdown"]=renderer.shutdown();report.checks.append(entry);continue
		var material: ShaderMaterial=binding.material
		var shader: Shader=material.shader
		var original := parameters(material)
		entry["original_uniforms"]=describe(original);entry["shader_sha256"]=shader.code.sha256_text()
		var owner: Node=renderer.vertex_atmosphere
		check(is_instance_valid(owner),str(case.name)+": existing vertex owner absent")
		var old_mode: int=scene.process_mode
		var old_time: float=Engine.time_scale
		scene.process_mode=Node.PROCESS_MODE_DISABLED;Engine.time_scale=0.0
		for phase in [{"name":"outdoor-initial","inside":false},{"name":"indoor","inside":true},{"name":"outdoor-return","inside":false}]:
			scene.house_driver.set_inside(phase.inside);await settle()
			var label: String=str(case.name)+"-"+str(phase.name)
			check(scene.house_driver.is_in_house==phase.inside,label+": actual house state differs")
			check(material.shader==shader,label+": production assembled shader replaced")
			var current := parameters(material)
			check(current.size()==original.size(),label+": uniform schema changed")
			var delta: Dictionary={}
			for key in original:
				if current.get(key)!=original[key]: delta[key]={"before":var_to_str(original[key]),"now":var_to_str(current.get(key))}
				check(current.get(key)==original[key] or (phase.inside and key in HOUSE_UNIFORMS),label+": unexpected uniform/reference change "+str(key))
			var row := {"name":phase.name,"inside":phase.inside,"bindings":bindings(material,label),"uniform_changes_from_outdoor":delta,"png":label+".png"}
			if is_instance_valid(owner):
				row["owner"]={"id":owner.get_instance_id(),"errors":owner._owner_errors(),"state":owner.state_snapshot()}
				check(owner._owner_errors().is_empty(),label+": vertex owner mismatch")
			var image: Image=root.get_texture().get_image()
			if image==null or image.is_empty():
				check(false,label+": viewport image absent")
				row["png_saved"]=false
			else:
				row["png_saved"]=image.save_png(out.path_join(row.png))==OK
				check(row.png_saved,label+": PNG save failed")
				row["png_pixels_sha256"]=digest(image.get_data())
			entry.phases.append(row)
		scene.house_driver.set_inside(true);await settle()
		check(scene.house_driver.is_in_house,str(case.name)+": shutdown starts inside")
		entry["shutdown_from_inside"]=true
		entry["shutdown"]=renderer.shutdown()
		check(entry.shutdown.get("status","")=="restored",str(case.name)+": shutdown did not restore")
		shutdown_errors(entry.shutdown,str(case.name))
		check(not scene.house_driver.is_in_house and scene.environment_driver._house_lighting_cache.is_empty(),str(case.name)+": house cache/state survived shutdown")
		entry["bindings_after_shutdown"]=bindings(material,str(case.name)+" shutdown")
		for key in COLORS: check(material.get_shader_parameter(key)==original[key],str(case.name)+": color reference changed during shutdown "+key)
		for key in NORMALS: check(material.get_shader_parameter(key)==original[key],str(case.name)+": normal reference changed during shutdown "+key)
		scene.process_mode=old_mode;Engine.time_scale=old_time
		report.checks.append(entry);save_report("installed-samplers-report.partial.json")
	report["sources_after"]=source_hashes();report["normal_files"]=normal_files
	check(report.sources_after==input_hashes,"Production input files changed during check")
	for path in normal_files: check(FileAccess.get_sha256(path)==normal_files[path],"Normal texture file changed during check")
	check(report.checks.size()==3,"Expected both maps and Wuming reload")
	report["passed"]=report.failures.is_empty()
	if not save_report("installed-samplers-report.json"): report["passed"]=false
	print("INSTALLED_SAMPLERS_RESULT ",JSON.stringify({"passed":report.passed,"failures":report.failures}))
	scene.queue_free();await settle();quit(0 if report.passed else 1)
