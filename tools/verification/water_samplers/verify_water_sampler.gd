extends SceneTree
## Staged diagnostic only. Run one map per process with the production --path.
## No production file writes or owner installation. The root owns GPU scheduling.
## Per view: original cap x2 -> original shader/8x x2 -> candidate/8x x2
## -> restored original shader/8x x2 -> restored original cap x2.
const COLORS := ["coral_mask","foam_1","foam_2","foam_3","foam_4","distortion_1","distortion_2","water_1","water_2","water_3","water_4"]
const NORMALS := ["waves_2_normal","waves_1_normal","water_4_normal","water_3_normal","water_2_normal","water_1_normal"]
const SOURCE_PATHS := ["res://project.godot","res://scripts/worlds.gd","res://scripts/original_environment.gd","res://scripts/original_source_renderer.gd","res://shaders/original_water_approx.gdshader","res://source_water_distortion_candidate/source_water_binding.gd","res://source_vertex_atmosphere_candidate/source_vertex_atmosphere_adapter.gd","res://source_vertex_atmosphere_candidate/source_vertex_atmosphere.gdshaderinc","res://scripts/verification/diagnostics/stage_readback.gd","res://assets/environment/original-environment-config.json"]
const PROJECT_FILTER_KEYS := ["rendering/textures/default_filters/anisotropic_filtering_level","rendering/textures/default_filters/use_nearest_mipmap_filter"]
const VIEWPORT_FILTER_KEYS := ["anisotropic_filtering_level","texture_mipmap_bias","msaa_3d","screen_space_aa","use_taa","scaling_3d_mode","scaling_3d_scale","scaling_3d_fsr_sharpness","mesh_lod_threshold"]
var out := ""
var slug := ""
var scene: Node3D
var water: ShaderMaterial
var water_draw: MeshInstance3D
var owner: Node
var view: Viewport
var original_water: Shader
var candidate_water: Shader
var water_parameters: Dictionary={}
var saved_materials: Array[Dictionary]=[]
var seen_materials: Dictionary={}
var source_hashes: Dictionary={}
var saved_owner: Dictionary={}
var paused_owner: Dictionary={}
var saved_owner_states: Array=[]
var saved_viewport: Dictionary={}
var saved_project_filters: Dictionary={}
var saved_camera: Transform3D
var saved_camera_settings: Dictionary={}
var saved_scene_mode := 0
var saved_time := 1.0
var saved_binding_active := false
var compositor: Compositor
var original_effects: Array[CompositorEffect]=[]
var diagnostic_effects: Array[CompositorEffect]=[]
var reader: CompositorEffect
var frozen := false
var temporary_override := false
var serial := 0
var view_ubo := ""
var view_depth_by_cap: Dictionary={}
var frozen_clock: Variant=null
var frozen_previous_clock: Variant=null
var expected_camera: Transform3D
var report := {"schema":"water_sampler_isolated_v1","status":"preparing","failures":[],"captures":[],"views":[],"sampler_edits":[],"textures":[],"no_owner_install":true,"scope":"Existing assembled Water shader and this viewport only. Cap-only and Water-hint comparisons are separate. No original image parity or art acceptance is implied.","planned_views_per_map":2,"planned_captures_per_map":20}

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--water-sampler-out="): out=arg.trim_prefix("--water-sampler-out=")
		if arg.begins_with("--water-sampler-map="): slug=arg.trim_prefix("--water-sampler-map=")
	call_deferred("run")

func check(ok: bool, message: String) -> bool:
	if not ok: report.failures.append(message)
	return ok

func digest(bytes: PackedByteArray) -> String:
	var hash := HashingContext.new();hash.start(HashingContext.HASH_SHA256);hash.update(bytes)
	return hash.finish().hex_encode()

func write_json(name: String, value: Variant) -> bool:
	var file := FileAccess.open(out.path_join(name),FileAccess.WRITE)
	if not check(file!=null,"Cannot write "+name): return false
	var content := JSON.stringify(value,"\t")
	file.store_string(content)
	var write_error := file.get_error();file.close()
	return check(write_error==OK and FileAccess.get_sha256(out.path_join(name))==content.sha256_text(),"JSON persistence failed "+name)

func write_bytes(name: String, bytes: PackedByteArray) -> String:
	var file := FileAccess.open(out.path_join(name),FileAccess.WRITE)
	if not check(file!=null,"Cannot write "+name): return ""
	file.store_buffer(bytes)
	var write_error := file.get_error();file.close()
	var actual := FileAccess.get_sha256(out.path_join(name))
	if not check(write_error==OK and actual==digest(bytes),"Binary persistence failed "+name): return ""
	return actual

func remember_hash(path: String) -> void:
	if path.is_empty() or source_hashes.has(path): return
	var actual := FileAccess.get_sha256(path)
	check(not actual.is_empty(),"Missing input source "+path)
	source_hashes[path]=actual

func parameters(material: ShaderMaterial) -> Dictionary:
	var values: Dictionary={}
	for item: Dictionary in material.shader.get_shader_uniform_list():
		values[str(item.name)]=material.get_shader_parameter(item.name)
	return values

func describe_value(value: Variant) -> Dictionary:
	var row := {"type":type_string(typeof(value)),"value":var_to_str(value)}
	if value is Resource:
		row["instance_id"]=value.get_instance_id();row["path"]=value.resource_path
		if value is Texture2D: row["size"]=[value.get_width(),value.get_height()]
	return row

func describe_material(material: ShaderMaterial) -> Dictionary:
	var uniforms: Dictionary={}
	for item: Dictionary in material.shader.get_shader_uniform_list():
		var key: String=str(item.name)
		uniforms[key]={"actual":describe_value(material.get_shader_parameter(key)),"default":describe_value(RenderingServer.shader_get_parameter_default(material.shader.get_rid(),key))}
	return {"material_id":material.get_instance_id(),"path":material.resource_path,"shader_id":material.shader.get_instance_id(),"shader_sha256":material.shader.code.sha256_text(),"priority":material.render_priority,"next_pass_id":material.next_pass.get_instance_id() if material.next_pass!=null else 0,"uniforms":uniforms}

func save_all_materials(name: String) -> void:
	var rows: Array=[]
	for state: Dictionary in saved_materials:
		var material: Material=state.material
		if material is ShaderMaterial: rows.append(describe_material(material))
		else: rows.append({"material_id":material.get_instance_id(),"path":material.resource_path,"class":material.get_class(),"properties":describe_values(storage_properties(material))})
	write_json(name,{"materials":rows,"count":saved_materials.size()})

func describe_values(values: Dictionary) -> Dictionary:
	var result: Dictionary={}
	for key in values: result[key]=describe_value(values[key])
	return result

func storage_properties(object: Object) -> Dictionary:
	var values: Dictionary={}
	for item: Dictionary in object.get_property_list():
		if (int(item.usage)&PROPERTY_USAGE_STORAGE)!=0 and str(item.name) not in ["resource_path","resource_name","resource_local_to_scene"]:
			values[str(item.name)]=object.get(item.name)
	return values

func remember_material(material: Material) -> void:
	if material==null or seen_materials.has(material.get_instance_id()): return
	seen_materials[material.get_instance_id()]=true
	var state: Dictionary={"material":material,"priority":material.render_priority,"next_pass":material.next_pass}
	if material is ShaderMaterial:
		if not check(material.shader!=null,"ShaderMaterial without shader"): return
		state["shader"]=material.shader;state["shader_code"]=material.shader.code;state["parameters"]=parameters(material)
		remember_hash(material.shader.resource_path)
	else: state["properties"]=storage_properties(material)
	saved_materials.append(state)
	remember_material(material.next_pass)

func visit_materials(node: Node) -> void:
	if node is GeometryInstance3D:
		remember_material(node.material_override);remember_material(node.material_overlay)
	if node is MeshInstance3D and node.mesh!=null:
		for surface in node.mesh.get_surface_count():
			remember_material(node.get_surface_override_material(surface));remember_material(node.mesh.surface_get_material(surface))
	if node is MultiMeshInstance3D and node.multimesh!=null and node.multimesh.mesh!=null:
		for surface in node.multimesh.mesh.get_surface_count():
			remember_material(node.multimesh.mesh.surface_get_material(surface))
	for child in node.get_children(): visit_materials(child)

func viewport_filters() -> Dictionary:
	var values: Dictionary={}
	for key in VIEWPORT_FILTER_KEYS: values[key]=view.get(key)
	return values

func project_filters() -> Dictionary:
	var values: Dictionary={}
	for key in PROJECT_FILTER_KEYS: values[key]=ProjectSettings.get_setting_with_override(key)
	return values

func camera_settings() -> Dictionary:
	return {"id":scene.camera.get_instance_id(),"projection":scene.camera.projection,"fov":scene.camera.fov,"size":scene.camera.size,"near":scene.camera.near,"far":scene.camera.far,"keep_aspect":scene.camera.keep_aspect,"h_offset":scene.camera.h_offset,"v_offset":scene.camera.v_offset,"cull_mask":scene.camera.cull_mask,"attributes":scene.camera.attributes,"attribute_properties":storage_properties(scene.camera.attributes),"environment":scene.camera.environment,"compositor":scene.camera.compositor}

func owner_control() -> Dictionary:
	return {"id":owner.get_instance_id(),"path":str(owner.get_path()),"script":owner.get_script().resource_path,"process_mode":owner.process_mode,"is_processing":owner.is_processing(),"can_process":owner.can_process(),"restore_on_exit_tree":owner.restore_on_exit_tree,"requested_enabled":owner._requested_enabled.duplicate(true),"exposure_state":owner._exposure_state.duplicate(true),"sun_scale":owner._sun_scale,"emissive_normalization":owner._emissive_normalization,"report":owner.report.duplicate(true)}

func owner_observation() -> Dictionary:
	return {"control":owner_control(),"temporary_water_shader_override":temporary_override,"owner_errors":owner._owner_errors(),"state_snapshot":owner.state_snapshot(),"note":"During candidate only, the existing owner correctly reports a later shader override. No owner metadata is rewritten. Zero owner errors are required after restoration."}

func identify() -> void:
	var binding: Node=scene.source_renderer.water_binding
	if not check(binding!=null and int(binding.report.get("bound",0))==1,"Expected one existing Water binding"): return
	water=binding.material;water_draw=binding.draw
	if not check(water!=null and water.shader!=null and water_draw!=null,"Existing Water target absent"): return
	check(water_draw.visible and water_draw.is_visible_in_tree(),"Water must already be visible")
	original_water=water.shader;water_parameters=parameters(water)
	owner=scene.source_renderer.vertex_atmosphere
	if not check(is_instance_valid(owner),"Existing vertex atmosphere owner required"): return
	check(owner.report.get("status","")=="installed" and owner._owner_errors().is_empty(),"Existing vertex owner not healthy")
	var water_states := 0
	for state: Dictionary in owner._states:
		if state.material==water: water_states+=1
		remember_material(state.material)
	check(water_states==1,"Expected exactly one Water material in existing owner")
	visit_materials(scene);remember_material(water)
	view=scene.camera.get_viewport()
	check(view==root,"Expected camera to render into the main viewport")
	check(scene.camera.attributes!=null,"Expected existing camera attributes")
	compositor=scene.camera.compositor
	check(compositor!=null,"Expected existing camera compositor")
	report["inventory"]={"water_path":str(water_draw.get_path()),"source_name":str(water_draw.get_meta("source_name","")),"source_component":str(water_draw.get_meta("source_component","")),"mesh":water_draw.mesh.resource_path,"transform":var_to_str(water_draw.global_transform),"material_count":saved_materials.size(),"owner_id":owner.get_instance_id(),"viewport_id":view.get_instance_id()}
	for key in COLORS+NORMALS:
		var texture: Texture2D=water_parameters.get(key) as Texture2D
		if not check(texture!=null,"Missing asset sampler "+key): continue
		remember_hash(texture.resource_path)
		check(texture.resource_path.ends_with("_native.dds"),"Expected deployed native DDS "+key)
		var image: Image=texture.get_image()
		if not check(image!=null and not image.is_empty(),"Cannot inspect deployed texture "+key): continue
		var expected_format: int=Image.FORMAT_DXT1 if key in COLORS else Image.FORMAT_RGTC_RG
		check(image.is_compressed() and image.get_format()==expected_format,"Unexpected BC1/BC5 format "+key)
		check(image.has_mipmaps(),"Native mip chain absent "+key)
		if key in COLORS: check(image.get_mipmap_count()==10,"Expected 11 native color mip levels "+key)
		report.textures.append({"parameter":key,"texture":describe_value(texture),"file_sha256":source_hashes.get(texture.resource_path,""),"format":image.get_format(),"mip_count_including_base":image.get_mipmap_count()+1,"payload_sha256":digest(image.get_data())})

func prepare_candidate() -> void:
	var code: String=original_water.code
	var reverse_edits: Array=[]
	for key in NORMALS+COLORS:
		var hint := "hint_normal" if key in NORMALS else "source_color"
		var before: String="uniform sampler2D "+key+" : "+hint+", repeat_enable;"
		var after: String="uniform sampler2D "+key+" : "+hint+", repeat_enable, filter_linear_mipmap_anisotropic;"
		if not check(code.count(before)==1,"Expected exact single unfiltered asset declaration "+key): continue
		code=code.replace(before,after)
		reverse_edits.append([before,after]);report.sampler_edits.append({"parameter":key,"before":before,"after":after})
	check(reverse_edits.size()==17,"All and only 17 asset declarations must change")
	var recovered := code
	for pair: Array in reverse_edits: recovered=recovered.replace(pair[1],pair[0])
	check(recovered==original_water.code,"Candidate edits do not round-trip to original assembled shader")
	if not report.failures.is_empty(): return
	candidate_water=Shader.new();candidate_water.code=code
	var old_schema: Array=[];var new_schema: Array=[]
	for item: Dictionary in original_water.get_shader_uniform_list(): old_schema.append(item)
	for item: Dictionary in candidate_water.get_shader_uniform_list(): new_schema.append(item)
	check(old_schema==new_schema,"Candidate uniform schema differs")
	write_bytes("original-assembled-water.gdshader",original_water.code.to_utf8_buffer())
	write_bytes("candidate-assembled-water.gdshader",candidate_water.code.to_utf8_buffer())
	report["shader_edit"]={"original_sha256":original_water.code.sha256_text(),"candidate_sha256":code.sha256_text(),"reversible_exactly":recovered==original_water.code,"declarations_changed":reverse_edits.size(),"other_source_code_unchanged":true}

func verify_state(candidate: bool, expected_cap: int, label: String) -> void:
	for state: Dictionary in saved_materials:
		var material: Material=state.material
		check(material.render_priority==state.priority and material.next_pass==state.next_pass,label+": material priority/pass changed")
		if material is ShaderMaterial:
			var expected: Shader=candidate_water if candidate and material==water else state.shader
			check(material.shader==expected,label+": unexpected Shader reference "+str(material.get_instance_id()))
			if material!=water: check(material.shader.code==state.shader_code,label+": nonWater Shader content changed")
			check(parameters(material)==state.parameters,label+": uniform value/reference changed "+str(material.get_instance_id()))
		else: check(storage_properties(material)==state.properties,label+": nonShader material properties changed")
	check(original_water.code.sha256_text()==str(report.shader_edit.original_sha256),label+": original assembled shader mutated")
	check(candidate_water.code.sha256_text()==str(report.shader_edit.candidate_sha256),label+": candidate shader mutated")
	check(scene.source_renderer.vertex_atmosphere==owner,label+": existing owner replaced")
	check(owner_control()==paused_owner and owner._states==saved_owner_states,label+": owner state changed while paused")
	var errors: Array=owner._owner_errors()
	if candidate:
		check(temporary_override and errors.size()==1 and str(errors[0])=="later shader owner must restore first",label+": unexpected temporary ownership state")
	else: check(not temporary_override and errors.is_empty(),label+": original owner not restored")
	var expected_filters: Dictionary=saved_viewport.duplicate(true)
	expected_filters.anisotropic_filtering_level=expected_cap
	check(viewport_filters()==expected_filters,label+": viewport filter state differs")
	check(project_filters()==saved_project_filters,label+": global project filtering changed")
	check(camera_settings()==saved_camera_settings,label+": camera settings/resources changed")
	check(scene.camera.global_transform==expected_camera,label+": camera transform changed")
	check(scene.process_mode==Node.PROCESS_MODE_DISABLED and Engine.time_scale==0.0,label+": scene is not frozen")
	check(scene.source_renderer.water_binding._active==saved_binding_active,label+": distortion binding state changed")
	check(compositor.compositor_effects==diagnostic_effects,label+": compositor stack changed")

func set_stage(candidate: bool, cap: int) -> void:
	# Never alter owner._states/installed pointers; this is a temporary later override.
	water.shader=candidate_water if candidate else original_water
	for key in water_parameters: water.set_shader_parameter(key,water_parameters[key])
	temporary_override=candidate
	view.anisotropic_filtering_level=cap

func snapshot(label: String) -> Dictionary:
	var value := {"label":label,"water":describe_material(water),"owner":owner_observation(),"camera_transform":var_to_str(scene.camera.global_transform),"camera":describe_values(camera_settings()),"viewport_filters":viewport_filters(),"project_filters":project_filters(),"scene_process_mode":scene.process_mode,"engine_time_scale":Engine.time_scale,"water_binding_active":scene.source_renderer.water_binding._active,"material_count_checked":saved_materials.size(),"temporary_water_shader_override":temporary_override}
	write_json(label+"-state.json",value)
	return {"file":label+"-state.json","sha256":FileAccess.get_sha256(out.path_join(label+"-state.json"))}

func capture(label: String, candidate: bool, cap: int) -> Dictionary:
	for i in 10: await process_frame
	verify_state(candidate,cap,label+" before readback")
	serial+=1;reader.request(serial)
	var result: Dictionary={}
	for i in 120:
		await process_frame;result=reader.take()
		if not result.is_empty(): break
	if not check(not result.is_empty() and not result.has("error"),"HDR readback failed "+label+": "+str(result.get("error","timeout"))): return {}
	for key in ["rgba16f","scene_ubo","depth_f32"]:
		if not check(result.get(key) is PackedByteArray,"Readback payload absent "+label+"/"+key): return {}
	check(int(result.get("token",-1))==serial,"Readback token differs "+label)
	var width: int=int(result.get("width",0));var height: int=int(result.get("height",0))
	var hdr: PackedByteArray=result.rgba16f;var ubo: PackedByteArray=result.scene_ubo;var depth: PackedByteArray=result.depth_f32
	check(width==1280 and height==720,"Unexpected render target extent "+label)
	check(hdr.size()==width*height*8 and depth.size()==width*height*4,"Readback byte size differs "+label)
	var row := {"label":label,"width":width,"height":height,"temporary_water_shader_override":candidate,"viewport_anisotropy_enum":cap,"viewport_anisotropy_max":1<<cap,"callback_serial":result.get("callback_serial"),"drawn_frame":result.get("drawn_frame"),"hdr_file":label+".rgba16f","ubo_file":label+".ubo","depth_file":label+".depth-f32","png_file":label+".png"}
	row["hdr_sha256"]=write_bytes(row.hdr_file,hdr);row["ubo_sha256"]=write_bytes(row.ubo_file,ubo);row["depth_sha256"]=write_bytes(row.depth_file,depth)
	if view_ubo.is_empty(): view_ubo=row.ubo_sha256
	if not view_depth_by_cap.has(cap): view_depth_by_cap[cap]=row.depth_sha256
	check(row.ubo_sha256==view_ubo,"Full Scene UBO differs within frozen view "+label)
	# A changed viewport cap can legitimately change alpha-tested nonWater depth.
	# Hold depth exact within each cap, including candidate8/restored8 and final cap.
	check(row.depth_sha256==view_depth_by_cap[cap],"Full depth differs within frozen view/cap "+label)
	row["depth_reference_cap_enum"]=cap
	check(ubo.size()==5696,"Expected audited 5696-byte Scene UBO "+label)
	if ubo.size()==5696:
		var clock_value: float=ubo.decode_float(2816);var previous_value: float=ubo.decode_float(5664)
		if frozen_clock==null: frozen_clock=clock_value;frozen_previous_clock=previous_value
		check(clock_value==frozen_clock and previous_value==frozen_previous_clock,"Shader clocks differ "+label)
		row["clock"]={"time":clock_value,"previous_time":previous_value,"taa_frame":ubo.decode_float(2820),"taa_jitter":[ubo.decode_float(2824),ubo.decode_float(2828)],"emissive_normalization":ubo.decode_float(2832)}
	await RenderingServer.frame_post_draw
	var image: Image=view.get_texture().get_image()
	if check(image!=null and not image.is_empty(),"Display image absent "+label):
		check(image.save_png(out.path_join(row.png_file))==OK,"PNG save failed "+label)
		row["png_pixels_sha256"]=digest(image.get_data());row["png_file_sha256"]=FileAccess.get_sha256(out.path_join(row.png_file))
	verify_state(candidate,cap,label+" after readback")
	row["state"]=snapshot(label);report.captures.append(row)
	write_json("water-sampler-report.partial.json",report)
	return row

func exact_pair(a: Dictionary, b: Dictionary, label: String) -> Dictionary:
	var value: Dictionary={}
	for key in ["hdr_sha256","depth_sha256","ubo_sha256","png_pixels_sha256"]:
		value[key]=not a.is_empty() and not b.is_empty() and a.has(key) and b.has(key) and not str(a[key]).is_empty() and a[key]==b[key]
		check(value[key],label+": full-frame "+key+" mismatch")
	return value

func review_views(start: Transform3D) -> Array:
	var route_start := Vector3(-89.4105,2.4281967,10.5387297) if slug=="wuming" else Vector3(-61.8535805,2.8035347,28.8191891)
	var route_next := Vector3(-81.9000015,2.7879803,38.2664299) if slug=="wuming" else Vector3(-59.2799988,2.7655909,29.6399994)
	var delta := route_next-route_start;delta.y=0.0
	var nearby := start;nearby.origin+=delta.normalized()*minf(4.0,delta.length())
	return [{"name":"harbor-default","transform":start},{"name":"harbor-route-nearby","transform":nearby}]

func restore_frozen_state() -> void:
	if not frozen: return
	# Restore the later diagnostic shader before any existing owner refresh or shutdown.
	set_stage(false,int(saved_viewport.anisotropic_filtering_level))
	verify_state(false,int(saved_viewport.anisotropic_filtering_level),"final cleanup before unfreeze")
	check(owner._owner_errors().is_empty(),"Owner still blocked after original shader restore")
	check(parameters(water)==water_parameters,"Final Water uniform references were not restored")
	compositor.compositor_effects=original_effects
	check(compositor.compositor_effects==original_effects,"Compositor effects did not restore")
	diagnostic_effects.clear();reader=null
	scene.camera.global_transform=saved_camera
	check(camera_settings()==saved_camera_settings,"Camera resources/settings did not restore")
	check(viewport_filters()==saved_viewport and project_filters()==saved_project_filters,"Viewport/project filtering did not restore")
	owner.process_mode=int(saved_owner.process_mode);owner.set_process(bool(saved_owner.is_processing))
	scene.process_mode=saved_scene_mode;Engine.time_scale=saved_time
	check(owner_control()==saved_owner and owner._states==saved_owner_states,"Complete owner state did not restore")
	check(scene.camera.global_transform==saved_camera and scene.process_mode==saved_scene_mode and Engine.time_scale==saved_time,"Scene/camera clock controls did not restore")
	save_all_materials("all-materials-after-restore.json")
	report["owner_after_restore"]=owner_observation();report["viewport_after_restore"]=viewport_filters();report["camera_after_restore"]=describe_values(camera_settings())
	frozen=false

func shutdown_errors(value: Variant, label: String) -> void:
	if value is Dictionary:
		for key in value:
			if key=="errors" and value[key] is Array: check(value[key].is_empty(),label+": "+str(value[key]))
			elif key=="error": check(str(value[key]).is_empty(),label+": "+str(value[key]))
			else: shutdown_errors(value[key],label+"/"+str(key))
	elif value is Array:
		for child in value: shutdown_errors(child,label)

func finish(collected: bool) -> void:
	restore_frozen_state()
	var after: Dictionary={}
	for path in source_hashes: after[path]=FileAccess.get_sha256(path)
	report["source_hashes_after"]=after
	check(after==source_hashes,"Input source hashes changed")
	if is_instance_valid(scene) and is_instance_valid(scene.source_renderer):
		report["shutdown"]=scene.source_renderer.shutdown()
		check(report.shutdown.get("status","")=="restored","Renderer shutdown did not restore")
		shutdown_errors(report.shutdown,"renderer shutdown")
	report["status"]="evidence_collected" if collected else "failed"
	report["strict_validation_passed"]=collected and report.failures.is_empty()
	if not write_json("water-sampler-report.json",report):
		report["strict_validation_passed"]=false
		report["status"]="failed"
	print("WATER_SAMPLER_RESULT ",JSON.stringify({"map":slug,"status":report.status,"strict_validation_passed":report.strict_validation_passed,"failures":report.failures}))
	if is_instance_valid(scene): scene.queue_free()
	for i in 6: await process_frame
	quit(0 if report.strict_validation_passed else 1)

func run() -> void:
	if out.is_empty() or not out.is_absolute_path() or DirAccess.dir_exists_absolute(out) or slug not in ["wuming","youxian"]:
		push_error("Requires fresh absolute --water-sampler-out and --water-sampler-map=wuming|youxian");quit(2);return
	if DirAccess.make_dir_recursive_absolute(out)!=OK: push_error("Cannot create Water sampler output");quit(2);return
	check(("--map="+slug) in OS.get_cmdline_user_args(),"Matching direct-start --map required")
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--map="): check(arg=="--map="+slug,"Conflicting startup map")
		check(not arg.begins_with("--tour="),"Tours are outside isolated sampler comparison")
	for path in SOURCE_PATHS: remember_hash(path)
	remember_hash(get_script().resource_path)
	report["engine"]=Engine.get_version_info();report["driver"]=RenderingServer.get_current_rendering_driver_name();report["method"]=RenderingServer.get_current_rendering_method();report["map"]=slug
	check(report.engine.get("major")==4 and report.engine.get("minor")==7 and report.engine.get("patch")==2 and str(report.engine.get("hash","")).begins_with("ed1daf0bf"),"Unsupported engine for audited Scene UBO layout")
	check(report.method=="forward_plus","Forward+ is required")
	check(ClassDB.class_get_integer_constant("Viewport","ANISOTROPY_8X")==3,"Viewport 8x API changed")
	if not report.failures.is_empty(): await finish(false);return
	root.size=Vector2i(1280,720)
	scene=load("res://worlds.tscn").instantiate();root.add_child(scene)
	var ready := false
	for i in 3600:
		await process_frame
		if is_instance_valid(scene.source_renderer) and not scene.loading: ready=true;break
	if not check(ready,"Scene startup timed out"): await finish(false);return
	check(scene.slug==slug,"Startup map differs")
	scene.tour_finished=true;scene.house_driver.reset_outdoors()
	for i in 30: await process_frame
	identify()
	if not report.failures.is_empty(): await finish(false);return
	prepare_candidate()
	if not report.failures.is_empty(): await finish(false);return
	saved_owner=owner_control();saved_owner_states=owner._states.duplicate(true)
	saved_viewport=viewport_filters();saved_project_filters=project_filters();saved_camera=scene.camera.global_transform;saved_camera_settings=camera_settings()
	saved_scene_mode=scene.process_mode;saved_time=Engine.time_scale;saved_binding_active=scene.source_renderer.water_binding._active
	original_effects.assign(compositor.compositor_effects)
	report["owner_before_pause"]=owner_observation();report["viewport_before"]=saved_viewport;report["project_filters_before"]=saved_project_filters;report["camera_before"]=describe_values(saved_camera_settings)
	report["source_hashes_before"]=source_hashes.duplicate(true)
	report["scene_ubo_layout"]={"bytes":5696,"time":2816,"previous_time":5664,"taa_frame":2820,"taa_jitter":[2824,2828],"emissive_normalization":2832}
	owner.set_process(false);owner.process_mode=Node.PROCESS_MODE_DISABLED
	scene.process_mode=Node.PROCESS_MODE_DISABLED;Engine.time_scale=0.0;frozen=true
	paused_owner=owner_control()
	for i in 40: await process_frame
	save_all_materials("all-materials-before.json")
	reader=load("res://scripts/verification/diagnostics/stage_readback.gd").new()
	reader.effect_callback_type=CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	diagnostic_effects.append(reader);diagnostic_effects.append_array(original_effects);compositor.compositor_effects=diagnostic_effects
	report["readback_boundary"]="First POST_TRANSPARENT before source DOF/Bloom/Film. PNG after full frame; full UBO exact within each view, full depth exact within each view/cap; cap-only depth changes retained separately."
	var original_cap: int=int(saved_viewport.anisotropic_filtering_level)
	for view_case: Dictionary in review_views(saved_camera):
		expected_camera=view_case.transform;scene.camera.global_transform=expected_camera;view_ubo="";view_depth_by_cap.clear()
		var entry := {"name":view_case.name,"camera":var_to_str(expected_camera),"original_cap_enum":original_cap,"stages":{},"strict_pairs":{}}
		for stage: Dictionary in [{"name":"00-original-cap","candidate":false,"cap":original_cap},{"name":"01-baseline-8x","candidate":false,"cap":Viewport.ANISOTROPY_8X},{"name":"02-candidate-8x","candidate":true,"cap":Viewport.ANISOTROPY_8X},{"name":"03-restored-8x","candidate":false,"cap":Viewport.ANISOTROPY_8X},{"name":"04-final-original-cap","candidate":false,"cap":original_cap}]:
			set_stage(stage.candidate,int(stage.cap))
			var label: String=str(view_case.name)+"-"+str(stage.name)
			print("WATER_SAMPLER_STAGE ",slug," ",label)
			var first: Dictionary=await capture(label,stage.candidate,int(stage.cap))
			var repeat: Dictionary=await capture(label+"-repeat",stage.candidate,int(stage.cap))
			entry.stages[stage.name]={"first":first,"repeat":repeat}
			entry.strict_pairs[stage.name+"-repeat"]=exact_pair(first,repeat,label+" repeat")
		entry.strict_pairs["restored8_equals_baseline8"]=exact_pair(entry.stages["01-baseline-8x"].first,entry.stages["03-restored-8x"].first,str(view_case.name)+" restored8 vs baseline8")
		entry.strict_pairs["restored8_repeat_equals_baseline8"]=exact_pair(entry.stages["01-baseline-8x"].first,entry.stages["03-restored-8x"].repeat,str(view_case.name)+" restored8 repeat vs baseline8")
		entry.strict_pairs["final_original_cap_equals_original"]=exact_pair(entry.stages["00-original-cap"].first,entry.stages["04-final-original-cap"].first,str(view_case.name)+" final cap restore")
		entry.strict_pairs["final_original_cap_repeat_equals_original"]=exact_pair(entry.stages["00-original-cap"].first,entry.stages["04-final-original-cap"].repeat,str(view_case.name)+" final cap restore repeat")
		entry["effect_pairs"]={"viewport_cap_only":[str(view_case.name)+"-00-original-cap",str(view_case.name)+"-01-baseline-8x"],"water17_hint_only_at8x":[str(view_case.name)+"-01-baseline-8x",str(view_case.name)+"-02-candidate-8x"],"note":"These pairs quantify separate effects; candidate equality to baseline is not an acceptance requirement. All repeat/restore controls remain exact."}
		report.views.append(entry);write_json("water-sampler-report.partial.json",report)
	check(report.views.size()==2 and report.captures.size()==20,"Incomplete map/view/stage evidence")
	await finish(true)
