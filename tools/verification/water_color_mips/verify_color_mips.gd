extends SceneTree
## Runtime-only A/B of 11 recovered Water color textures. No shader or owner install.
## Run with matching --map and --color-mips-map; caller serializes GPU executions.
const COLOR_PARAMETERS := ["coral_mask","foam_1","foam_2","foam_3","foam_4","distortion_1","distortion_2","water_1","water_2","water_3","water_4"]
const SOURCE_PATHS := ["res://scripts/worlds.gd","res://scripts/original_source_renderer.gd","res://shaders/original_water_approx.gdshader","res://source_water_distortion_candidate/source_water_binding.gd","res://source_vertex_atmosphere_candidate/source_vertex_atmosphere_adapter.gd","res://source_vertex_atmosphere_candidate/source_vertex_atmosphere.gdshaderinc","res://scripts/verification/diagnostics/stage_readback.gd"]
var out := ""
var slug := ""
var manifest_path := ""
var manifest: Dictionary = {}
var scene: Node3D
var water: ShaderMaterial
var water_draw: MeshInstance3D
var owner: Node
var reader: CompositorEffect
var candidate_textures: Dictionary = {}
var saved_materials: Array[Dictionary] = []
var report := {"schema":"water_color_mips_runtime_v1","failures":[],"captures":[],"views":[],"texture_checks":[],"no_shader_replacement":true,"no_owner_install":true,"scope":"Existing Water material only; no files, geometry, normals, light, reflection or gameplay changed"}
var serial := 0
var view_ubo := ""
var view_depth := ""
var frozen_clock: Variant = null
var frozen_previous_clock: Variant = null
var source_hashes: Dictionary = {}

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--color-mips-out="): out=arg.trim_prefix("--color-mips-out=")
		if arg.begins_with("--color-mips-map="): slug=arg.trim_prefix("--color-mips-map=")
		if arg.begins_with("--color-mips-manifest="): manifest_path=arg.trim_prefix("--color-mips-manifest=")
	call_deferred("run")

func check(ok: bool, message: String) -> bool:
	if not ok: report.failures.append(message)
	return ok

func digest(bytes: PackedByteArray) -> String:
	var hasher := HashingContext.new()
	hasher.start(HashingContext.HASH_SHA256)
	hasher.update(bytes)
	return hasher.finish().hex_encode()

func write_json(name: String, value: Variant) -> void:
	var file := FileAccess.open(out.path_join(name),FileAccess.WRITE)
	if check(file!=null,"Cannot write "+name):
		file.store_string(JSON.stringify(value,"\t"));file.close()

func write_bytes(name: String, bytes: PackedByteArray) -> String:
	var file := FileAccess.open(out.path_join(name),FileAccess.WRITE)
	if check(file!=null,"Cannot write "+name):
		file.store_buffer(bytes);file.close()
	return FileAccess.get_sha256(out.path_join(name))

func remember_hash(path: String, expected: String = "") -> void:
	var actual := FileAccess.get_sha256(path)
	check(not actual.is_empty(),"Missing source "+path)
	if not expected.is_empty(): check(actual==expected,"Source SHA mismatch "+path)
	source_hashes[path]=actual

func source_mip_sha(mip: Dictionary) -> String:
	return str(mip.get("source_sha256",mip.get("sha256","")))

func validate_manifest() -> void:
	# Reject malformed input before loading a scene or pausing any existing owner.
	var count_value: Variant=manifest.get("texture_count")
	check((count_value is int or count_value is float) and float(count_value)==11.0,"Manifest texture_count must be 11")
	if not check(manifest.get("textures") is Array,"Manifest textures must be an array"): return
	check(manifest.textures.size()==11,"Manifest must have exactly 11 textures")
	var seen: Dictionary={}
	var hex := RegEx.new();hex.compile("^[0-9a-f]{64}$")
	for value: Variant in manifest.textures:
		if not check(value is Dictionary,"Manifest texture must be an object"): continue
		var item: Dictionary=value
		for key in ["parameter","baseline_resource","baseline_png_sha256","source_json","source_json_sha256","source_ubulk","source_ubulk_sha256","output","sha256"]:
			check(item.get(key) is String and not str(item.get(key,"")).is_empty(),"Manifest missing string "+key)
		var parameter: String=str(item.get("parameter",""))
		check(parameter in COLOR_PARAMETERS and not seen.has(parameter),"Manifest unexpected/duplicate parameter "+parameter)
		seen[parameter]=true
		for key in ["baseline_png_sha256","source_json_sha256","source_ubulk_sha256","sha256"]:
			check(hex.search(str(item.get(key,"")))!=null,"Manifest invalid SHA "+parameter+"/"+key)
		for key in ["bytes","width","height","mip_count"]:
			var number: Variant=item.get(key)
			check((number is int or number is float) and is_finite(float(number)) and float(number)>0.0 and floorf(float(number))==float(number),"Manifest invalid integer "+parameter+"/"+key)
		for key in ["output","source_json","source_ubulk"]:
			check(str(item.get(key,"")).is_absolute_path(),"Manifest path must be absolute "+parameter+"/"+key)
		if not check(item.get("mips") is Array,"Manifest mip entries missing "+parameter): continue
		check(item.mips.size()==11,"Manifest requires 11 mip entries "+parameter)
		var levels: Dictionary={}
		for mip_value: Variant in item.mips:
			if not check(mip_value is Dictionary,"Manifest mip must be an object "+parameter): continue
			var mip: Dictionary=mip_value
			for key in ["level","dds_offset","bytes"]:
				var number: Variant=mip.get(key)
				check((number is int or number is float) and is_finite(float(number)) and float(number)>=0.0 and floorf(float(number))==float(number),"Manifest invalid mip integer "+parameter+"/"+key)
			if mip.get("level") is int or mip.get("level") is float:
				var level: int=int(mip.level)
				check(level>=0 and level<=10 and not levels.has(level),"Manifest duplicate/invalid mip level "+parameter)
				levels[level]=true
			check(hex.search(source_mip_sha(mip))!=null,"Manifest invalid mip SHA "+parameter)
			if mip.has("source_sha256") and mip.has("sha256"):
				check(str(mip.source_sha256)==str(mip.sha256),"Manifest conflicting mip SHA fields "+parameter)

func uniform_values(material: ShaderMaterial) -> Dictionary:
	var values: Dictionary={}
	for item in material.shader.get_shader_uniform_list(): values[str(item.name)]=material.get_shader_parameter(item.name)
	return values

func describe_value(value: Variant) -> Dictionary:
	var row := {"type":type_string(typeof(value)),"value":var_to_str(value)}
	if value is Resource:
		row["instance_id"]=value.get_instance_id()
		row["path"]=value.resource_path
		if not value.resource_path.is_empty(): row["file_sha256"]=FileAccess.get_sha256(value.resource_path)
		if value is Texture2D:
			row["size"]=[value.get_width(),value.get_height()]
	return row

func describe_material(material: ShaderMaterial) -> Dictionary:
	var uniforms: Dictionary={}
	for item in material.shader.get_shader_uniform_list():
		var name: String=str(item.name)
		uniforms[name]={"actual":describe_value(material.get_shader_parameter(name)),"default":describe_value(RenderingServer.shader_get_parameter_default(material.shader.get_rid(),name))}
	return {"material_id":material.get_instance_id(),"shader_id":material.shader.get_instance_id(),"assembled_shader_sha256":material.shader.code.sha256_text(),"render_priority":material.render_priority,"uniforms":uniforms}

func owner_state() -> Dictionary:
	return {"id":owner.get_instance_id(),"path":str(owner.get_path()),"script":owner.get_script().resource_path,
		"process_mode":owner.process_mode,"is_processing":owner.is_processing(),"can_process":owner.can_process(),
		"restore_on_exit_tree":owner.restore_on_exit_tree,"requested_enabled":owner._requested_enabled.duplicate(true),
		"exposure_state":owner._exposure_state.duplicate(true),"sun_scale":owner._sun_scale,
		"emissive_normalization":owner._emissive_normalization,"report":owner.report.duplicate(true),
		"owner_errors":owner._owner_errors(),"materials":owner.state_snapshot()}

func snapshot(label: String) -> Dictionary:
	var rows: Array=[]
	for saved in saved_materials: rows.append(describe_material(saved.material))
	var result := {"label":label,"owner":owner_state(),"materials":rows,"camera":var_to_str(scene.camera.global_transform),"engine_time_scale":Engine.time_scale,"scene_process_mode":scene.process_mode,"water_binding_active":scene.source_renderer.water_binding._active}
	write_json(label+"-state.json",result)
	var code: String=water.shader.code
	write_bytes(label+"-assembled-water.gdshader",code.to_utf8_buffer())
	return {"file":label+"-state.json","sha256":FileAccess.get_sha256(out.path_join(label+"-state.json")),"assembled_water_sha256":code.sha256_text(),"owner_id":owner.get_instance_id()}

func identify() -> void:
	var binding: Node=scene.source_renderer.water_binding
	if not check(binding!=null and binding.report.bound==1,"Expected existing single Water binding"): return
	water=binding.material;water_draw=binding.draw
	if not check(water!=null and water.shader!=null and water_draw!=null,"Missing existing Water target"): return
	check(water_draw.visible and water_draw.is_visible_in_tree(),"Water must already be visible")
	owner=scene.source_renderer.vertex_atmosphere
	if not check(is_instance_valid(owner),"Existing vertex atmosphere owner required; checker never installs one"): return
	check(owner.report.get("status","")=="installed","Existing vertex atmosphere must be installed")
	check(owner._owner_errors().is_empty(),"Existing vertex atmosphere ownership differs")
	var water_seen := false
	for state: Dictionary in owner._states:
		var material: ShaderMaterial=state.material
		if material==water: water_seen=true
		var parameters := uniform_values(material)
		for key in parameters:
			var value: Variant=parameters[key]
			if value is Resource and not value.resource_path.is_empty(): remember_hash(value.resource_path)
		saved_materials.append({"material":material,"shader":material.shader,"priority":material.render_priority,"parameters":parameters})
	check(water_seen,"Water target absent from existing owner")
	check(saved_materials.size()>=2,"Expected existing Water and Ocean owner materials")
	report["inventory"]={"water_path":str(water_draw.get_path()),"source_name":str(water_draw.get_meta("source_name","")),"source_component":str(water_draw.get_meta("source_component","")),"mesh":water_draw.mesh.resource_path,"transform":var_to_str(water_draw.global_transform),"owner_id":owner.get_instance_id(),"owner_material_count":saved_materials.size()}

func prepare_textures() -> void:
	if not check(int(manifest.get("texture_count",0))==11 and manifest.get("textures") is Array,"Manifest must contain 11 color textures"): return
	check(manifest.textures.size()==11,"Unexpected manifest texture list length")
	var seen: Dictionary={}
	var declared: Dictionary={}
	for item in water.shader.get_shader_uniform_list(): declared[str(item.name)]=true
	for item: Dictionary in manifest.textures:
		var parameter: String=str(item.get("parameter",""))
		if not check(parameter in COLOR_PARAMETERS and not seen.has(parameter),"Unexpected/duplicate candidate parameter "+parameter): continue
		seen[parameter]=true
		if not check(declared.has(parameter),"Missing Water uniform "+parameter): continue
		var original: Texture2D=water.get_shader_parameter(parameter) as Texture2D
		if not check(original!=null,"Original color texture missing "+parameter): continue
		check(original.resource_path==str(item.baseline_resource),"Baseline texture path differs "+parameter)
		remember_hash(str(item.baseline_resource),str(item.baseline_png_sha256))
		remember_hash(str(item.source_json),str(item.source_json_sha256))
		remember_hash(str(item.source_ubulk),str(item.source_ubulk_sha256))
		# Manifest path is explicit; do not silently choose a res:// import or regenerate mips.
		var path: String=str(item.output)
		remember_hash(path,str(item.sha256))
		var payload := FileAccess.get_file_as_bytes(path)
		check(payload.size()==int(item.bytes),"DDS length differs "+parameter)
		if not check(payload.size()>=128,"DDS header absent "+parameter): continue
		check(payload.slice(0,4).get_string_from_ascii()=="DDS ","DDS magic differs "+parameter)
		check(payload.decode_u32(28)==11 and int(item.mip_count)==11,"Expected 11 total native mip levels "+parameter)
		check(item.mips.size()==11,"Per-mip source hashes missing "+parameter)
		var mip_checks: Array=[]
		for mip: Dictionary in item.mips:
			var begin: int=int(mip.dds_offset)
			var end: int=begin+int(mip.bytes)
			var actual := digest(payload.slice(begin,end))
			var expected := source_mip_sha(mip)
			check(begin>=128 and end<=payload.size() and actual==expected,"Original compressed mip SHA differs "+parameter+"/"+str(mip.level))
			mip_checks.append({"level":mip.level,"sha256":actual,"expected_sha256":expected,"bytes":int(mip.bytes)})
		var original_image: Image=original.get_image()
		if not check(original_image!=null and not original_image.is_empty(),"Cannot read original texture "+parameter): continue
		check(not original_image.has_mipmaps() and original_image.get_mipmap_count()==0,"Original PNG unexpectedly has runtime mipmaps "+parameter)
		# Godot's ImageFormatLoader does not accept DDS here; its ResourceLoader does.
		# Keep the loaded Texture2D and verify its exposed original compressed bytes.
		var texture: Texture2D=ResourceLoader.load(path,"Texture2D",ResourceLoader.CACHE_MODE_IGNORE) as Texture2D
		if not check(texture!=null,"DDS ResourceLoader failed "+parameter): continue
		var image: Image=texture.get_image()
		if not check(image!=null and not image.is_empty(),"DDS Texture2D.get_image failed "+parameter): continue
		check(image.get_width()==int(item.width) and image.get_height()==int(item.height),"DDS dimensions differ "+parameter)
		check(image.is_compressed() and image.get_format()==Image.FORMAT_DXT1,"Expected original BC1 Image format "+parameter)
		check(image.has_mipmaps() and image.get_mipmap_count()==10,"DDS must retain 10 mip levels after base "+parameter)
		check(image.get_data()==payload.slice(128),"DDS Image compressed payload differs "+parameter)
		candidate_textures[parameter]=texture
		report.texture_checks.append({"parameter":parameter,"original":describe_value(original),"baseline_runtime_mip_count_excluding_base":original_image.get_mipmap_count(),"candidate_path":path,"candidate_sha256":FileAccess.get_sha256(path),"candidate_id":texture.get_instance_id(),"loader":"ResourceLoader Texture2D CACHE_MODE_IGNORE","texture_class":texture.get_class(),"size":[image.get_width(),image.get_height()],"format":image.get_format(),"mip_count_including_base":image.get_mipmap_count()+1,"payload_sha256":digest(image.get_data()),"per_mip":mip_checks})
	check(candidate_textures.size()==11,"Did not prepare all 11 native color textures")

func verify_materials(candidate: bool, label: String) -> void:
	for saved in saved_materials:
		var material: ShaderMaterial=saved.material
		check(material.shader==saved.shader,label+": original assembled shader identity changed")
		check(material.render_priority==saved.priority,label+": material render priority changed")
		var current := uniform_values(material)
		check(current.size()==saved.parameters.size(),label+": uniform list changed")
		for key in saved.parameters:
			var expected: Variant=candidate_textures[key] if candidate and material==water and candidate_textures.has(key) else saved.parameters[key]
			check(current.get(key)==expected,label+": unexpected uniform/reference "+str(key))
	check(scene.source_renderer.vertex_atmosphere==owner,label+": vertex owner identity changed")
	check(owner._owner_errors().is_empty(),label+": vertex owner shader ownership changed")
	check(not owner.is_processing() and owner.process_mode==Node.PROCESS_MODE_DISABLED,label+": vertex owner processing was not explicitly paused")

func set_candidate(enabled: bool) -> void:
	for saved in saved_materials:
		if saved.material!=water: continue
		for key in COLOR_PARAMETERS: water.set_shader_parameter(key,candidate_textures[key] if enabled else saved.parameters[key])

func capture(label: String) -> Dictionary:
	for i in 10: await process_frame
	serial+=1;reader.request(serial)
	var result: Dictionary={}
	for i in 120:
		await process_frame
		result=reader.take()
		if not result.is_empty(): break
	if not check(not result.is_empty(),"HDR readback timed out "+label): return {}
	check(int(result.token)==serial,"Readback token differs "+label)
	var hdr: PackedByteArray=result.rgba16f
	var ubo: PackedByteArray=result.scene_ubo
	var depth: PackedByteArray=result.depth_f32
	check(hdr.size()==int(result.width)*int(result.height)*8,"RGBA16F byte count differs "+label)
	check(depth.size()==int(result.width)*int(result.height)*4,"Depth byte count differs "+label)
	var row := {"label":label,"width":result.width,"height":result.height,"callback_serial":result.callback_serial,"drawn_frame":result.drawn_frame,"hdr_file":label+".rgba16f","ubo_file":label+".ubo","depth_file":label+".depth-f32","png_file":label+".png"}
	row["hdr_sha256"]=write_bytes(row.hdr_file,hdr)
	row["ubo_sha256"]=write_bytes(row.ubo_file,ubo)
	row["depth_sha256"]=write_bytes(row.depth_file,depth)
	if view_ubo.is_empty(): view_ubo=row.ubo_sha256
	if view_depth.is_empty(): view_depth=row.depth_sha256
	row["ubo_equal_to_view_baseline"]=row.ubo_sha256==view_ubo
	row["depth_equal_to_view_baseline"]=row.depth_sha256==view_depth
	check(row.ubo_equal_to_view_baseline,"Entire UBO differs within frozen view "+label)
	check(row.depth_equal_to_view_baseline,"Depth differs within frozen view "+label)
	check(ubo.size()==5696,"Expected audited 5696-byte Scene UBO "+label)
	if ubo.size()==5696:
		var time: float=ubo.decode_float(2816)
		var previous_time: float=ubo.decode_float(5664)
		if frozen_clock==null: frozen_clock=time;frozen_previous_clock=previous_time
		check(time==frozen_clock and previous_time==frozen_previous_clock,"Shader clocks differ between stages/views "+label)
		row["clock"]={"time":time,"previous_time":previous_time,"taa_frame":ubo.decode_float(2820),"taa_jitter":[ubo.decode_float(2824),ubo.decode_float(2828)],"emissive_normalization":ubo.decode_float(2832)}
	await RenderingServer.frame_post_draw
	var image: Image=root.get_texture().get_image()
	check(image.save_png(out.path_join(row.png_file))==OK,"PNG write failed "+label)
	row["png_pixels_sha256"]=digest(image.get_data())
	row["png_file_sha256"]=FileAccess.get_sha256(out.path_join(row.png_file))
	row["state"]=snapshot(label)
	report.captures.append(row)
	write_json("color-mips-report.partial.json",report)
	return row

func exact_pair(a: Dictionary, b: Dictionary, label: String) -> Dictionary:
	var result: Dictionary={}
	for key in ["hdr_sha256","depth_sha256","ubo_sha256","png_pixels_sha256"]:
		result[key]=not a.is_empty() and not b.is_empty() and a.get(key)==b.get(key)
		check(result[key],label+": full-frame "+key+" differs")
	return result

func review_views(start: Transform3D) -> Array:
	var route_start := Vector3(-89.4105,2.4281967,10.5387297) if slug=="wuming" else Vector3(-61.8535805,2.8035347,28.8191891)
	var route_next := Vector3(-81.9000015,2.7879803,38.2664299) if slug=="wuming" else Vector3(-59.2799988,2.7655909,29.6399994)
	var delta := route_next-route_start;delta.y=0.0
	var second := start;second.origin+=delta.normalized()*minf(4.0,delta.length())
	return [{"name":"harbor-default","transform":start},{"name":"harbor-route-nearby","transform":second}]

func finish_unprepared() -> void:
	if is_instance_valid(scene) and is_instance_valid(scene.source_renderer):
		report["shutdown"]=scene.source_renderer.shutdown()
		check(report.shutdown.get("status","")=="restored","Early renderer shutdown failed")
	report["passed"]=false
	write_json("color-mips-report.json",report)
	if is_instance_valid(scene): scene.queue_free()
	await process_frame
	quit(2)

func run() -> void:
	if out.is_empty() or not out.is_absolute_path() or slug not in ["wuming","youxian"] or manifest_path.is_empty() or DirAccess.dir_exists_absolute(out):
		push_error("Requires fresh --color-mips-out, --color-mips-map, --color-mips-manifest and matching --map");quit(2);return
	if DirAccess.make_dir_recursive_absolute(out)!=OK:
		push_error("Cannot create color mip output directory "+out);quit(2);return
	check(("--map="+slug) in OS.get_cmdline_user_args(),"Matching direct-start --map required by worlds.gd")
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--map="): check(arg=="--map="+slug,"Conflicting direct startup map")
		check(not arg.begins_with("--tour="),"Tour changes are outside isolated texture comparison")
	var parsed: Variant=JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
	if check(parsed is Dictionary,"Cannot parse color mip manifest"): manifest=parsed
	validate_manifest()
	for path in SOURCE_PATHS: remember_hash(path)
	remember_hash(get_script().resource_path);remember_hash(manifest_path)
	report["manifest"]={"path":manifest_path,"sha256":FileAccess.get_sha256(manifest_path)}
	report["map"]=slug;report["engine"]=Engine.get_version_info()
	report["driver"]=RenderingServer.get_current_rendering_driver_name();report["method"]=RenderingServer.get_current_rendering_method()
	report["scene_ubo_layout"]={"block_bytes":2848,"buffer_bytes":5696,"time":2816,"taa_frame_count":2820,"taa_jitter":[2824,2828],"emissive_exposure_normalization":2832,"previous_time":5664,"matching_header_sha256":"d9f244301fc6f8df4136e5c18e058ea62338940e58d104aecea44d79e3c50b87","matching_glsl_sha256":"eb2e8a007a813303bfbea52205ef784e894aa13c8a090fb8cda0233e2c5fa064"}
	check(report.engine.get("major",0)==4 and report.engine.get("minor",0)==7 and report.engine.get("patch",0)==2 and str(report.engine.get("hash","")).begins_with("ed1daf0bf"),"Unsupported engine for audited UBO")
	check(report.method=="forward_plus","Forward+ required")
	if not report.failures.is_empty(): await finish_unprepared();return
	root.size=Vector2i(1280,720)
	scene=load("res://worlds.tscn").instantiate();root.add_child(scene)
	var ready := false
	for i in 3600:
		await process_frame
		if is_instance_valid(scene.source_renderer) and not scene.loading: ready=true;break
	check(ready,"Scene startup timed out")
	if not ready: await finish_unprepared();return
	check(scene.slug==slug,"Startup map differs")
	scene.tour_finished=true;scene.house_driver.reset_outdoors()
	for i in 30: await process_frame
	identify()
	if not report.failures.is_empty(): await finish_unprepared();return
	report["owner_before_pause"]=owner_state()
	var saved_owner_mode: int=owner.process_mode
	var saved_owner_processing: bool=owner.is_processing()
	var saved_mode: int=scene.process_mode
	var saved_time: float=Engine.time_scale
	var saved_camera: Transform3D=scene.camera.global_transform
	var saved_binding_active: bool=scene.source_renderer.water_binding._active
	# Retain the installed adapter and enabled state. Explicitly stop refresh writes.
	owner.set_process(false);owner.process_mode=Node.PROCESS_MODE_DISABLED
	scene.process_mode=Node.PROCESS_MODE_DISABLED;Engine.time_scale=0.0
	for i in 40: await process_frame
	prepare_textures()
	report["sources_before"]=source_hashes.duplicate(true)
	report["owner_paused"]=owner_state()
	var compositor: Compositor=scene.camera.compositor
	var original_effects: Array[CompositorEffect]=[]
	var effects: Array[CompositorEffect]=[]
	if check(compositor!=null,"Existing camera compositor required") and report.failures.is_empty():
		original_effects.assign(compositor.compositor_effects)
		reader=load("res://scripts/verification/diagnostics/stage_readback.gd").new()
		reader.effect_callback_type=CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
		effects.append(reader);effects.append_array(original_effects);compositor.compositor_effects=effects
		report["readback_boundary"]="First POST_TRANSPARENT before source DOF/Bloom/Film; display PNG saved after complete frame"
		for view: Dictionary in review_views(saved_camera):
			scene.camera.global_transform=view.transform;view_ubo="";view_depth=""
			var name: String=view.name
			var entry := {"name":name,"camera":var_to_str(view.transform)}
			print("COLOR_MIPS_STAGE ",slug," ",name," baseline")
			verify_materials(false,name+" baseline")
			var baseline := await capture(name+"-00-baseline")
			var baseline_repeat := await capture(name+"-00-baseline-repeat")
			entry["baseline_repeat"]=exact_pair(baseline,baseline_repeat,name+" baseline repeat")
			set_candidate(true);verify_materials(true,name+" candidate")
			print("COLOR_MIPS_STAGE ",slug," ",name," candidate")
			var candidate := await capture(name+"-01-candidate")
			var candidate_repeat := await capture(name+"-01-candidate-repeat")
			entry["candidate_repeat"]=exact_pair(candidate,candidate_repeat,name+" candidate repeat")
			set_candidate(false);verify_materials(false,name+" restored")
			print("COLOR_MIPS_STAGE ",slug," ",name," restored")
			var restored := await capture(name+"-02-restored")
			var restored_repeat := await capture(name+"-02-restored-repeat")
			entry["restored_repeat"]=exact_pair(restored,restored_repeat,name+" restored repeat")
			entry["restored_equals_baseline"]=exact_pair(baseline,restored,name+" restored vs baseline")
			entry["restored_repeat_equals_baseline"]=exact_pair(baseline,restored_repeat,name+" restored repeat vs baseline")
			report.views.append(entry);write_json("color-mips-report.partial.json",report)
		compositor.compositor_effects=original_effects
		check(compositor.compositor_effects==original_effects,"Compositor effects were not restored")
		effects.clear();reader=null
	# Cleanup also covers preparation failure, before any textures were substituted.
	if candidate_textures.size()==11: set_candidate(false)
	verify_materials(false,"final restore")
	scene.camera.global_transform=saved_camera
	check(scene.camera.compositor==compositor,"Camera compositor identity changed")
	check(scene.source_renderer.water_binding._active==saved_binding_active,"Water distortion active state changed")
	owner.process_mode=saved_owner_mode;owner.set_process(saved_owner_processing)
	scene.process_mode=saved_mode;Engine.time_scale=saved_time
	report["owner_after_restore"]=owner_state()
	check(report.owner_before_pause==report.owner_after_restore,"Existing owner state was not completely restored")
	report["controller_restored"]=scene.camera.global_transform==saved_camera and scene.process_mode==saved_mode and Engine.time_scale==saved_time
	check(report.controller_restored,"Controller state restore failed")
	var after: Dictionary={}
	for path in source_hashes: after[path]=FileAccess.get_sha256(path)
	report["sources_after"]=after
	check(source_hashes==after,"Input source files changed during runtime check")
	report["shutdown"]=scene.source_renderer.shutdown()
	check(report.shutdown.get("status","")=="restored","Renderer shutdown failed")
	report["passed"]=report.failures.is_empty()
	report["strict_validation_passed"]=report.passed
	write_json("color-mips-report.json",report)
	print("COLOR_MIPS_RESULT ",JSON.stringify({"map":slug,"passed":report.passed,"failures":report.failures}))
	candidate_textures.clear();saved_materials.clear();scene.queue_free()
	for i in 6: await process_frame
	quit(0 if report.passed else 1)
