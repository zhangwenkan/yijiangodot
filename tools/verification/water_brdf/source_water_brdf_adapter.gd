extends Node
## Diagnostic only. Install after the complete source renderer; restore before it.
var report: Dictionary = {}
var restore_on_exit_tree := true
var _saved: Array[Dictionary] = []
var _house: Node
var _enabled := true
var _mode := 0

func install(scene: Node, options: Dictionary = {}) -> Dictionary:
	if not _saved.is_empty(): return {"error":"Already installed."}
	var renderer: Node = scene.get("source_renderer")
	if not is_instance_valid(renderer): return {"error":"Missing source renderer."}
	var environment: Environment = renderer.get("_environment")
	var camera: Camera3D = scene.get("camera")
	if environment == null or camera == null: return {"error":"Missing camera/environment."}
	if environment.ssao_enabled or environment.ssil_enabled or environment.ssr_enabled or environment.sdfgi_enabled:
		return {"error":"Diagnostic requires existing SSAO/SSIL/SSR/SDFGI disabled; does not alter them."}
	if environment.sky_rotation != Vector3.ZERO: return {"error":"Nonzero sky rotation is outside this raw-cube diagnostic."}
	if bool(ProjectSettings.get_setting("rendering/lights_and_shadows/use_physical_light_units", false)):
		return {"error":"Physical exposure normalization is outside this diagnostic."}
	if camera.attributes != null and (not camera.attributes is CameraAttributesPractical or camera.attributes.exposure_multiplier != 1.0 or camera.attributes.auto_exposure_enabled):
		return {"error":"Expected practical camera exposure multiplier1 and auto exposure off."}
	for kind in ["ReflectionProbe", "VoxelGI", "LightmapGI"]:
		for node in scene.find_children("*",kind,true,false):
			if node is Node3D and node.is_visible_in_tree(): return {"error":"Active "+kind+" would alter custom radiance after the injection."}
	var reflection: Node = renderer.get("reflection")
	var sky_diffuse: Node = renderer.get("transparent_sky")
	if reflection == null or int(reflection.report.get("mode",-1)) != 2:
		return {"error":"Expected current captured-reflection mode2."}
	if sky_diffuse == null or int(sky_diffuse.report.get("mode",-1)) != 1:
		return {"error":"Expected existing source transparent SH9 mode1."}
	var slug: String = scene.get("slug")
	var capture_path := "res://source_reflection_candidate/"+slug+"-source-scene-capture.res"
	var capture: Cubemap = load(capture_path) as Cubemap
	if capture == null or capture.get_width()!=128 or capture.get_layers()!=6 or capture.get_format()!=Image.FORMAT_RGBAH:
		return {"error":"Expected the current 128x128x6 linear half-float scene cube."}
	var coefficient_path := "res://sh9_candidate/"+slug+"-source-sh9.json"
	var coefficients: Variant = JSON.parse_string(FileAccess.get_file_as_string(coefficient_path))
	if not coefficients is Dictionary or coefficients.get("schema","")!="source_sh9_v1" or bool(coefficients.get("gain_applied_to_coefficients",true)):
		return {"error":"Missing untinted source SH9/capture metadata."}
	var gain: Array = coefficients.get("source_skylight_linear_gain",[])
	if gain.size()!=3: return {"error":"Missing source linear gain."}
	var library_root: String = get_script().resource_path.get_base_dir()
	var library := FileAccess.get_file_as_string(library_root.path_join("source_water_brdf.gdshaderinc"))
	var tail := FileAccess.get_file_as_string(library_root.path_join("water_brdf_tail.gdshaderinc"))
	if library.is_empty() or tail.is_empty(): return {"error":"Missing diagnostic shader fragments."}
	var targets: Array[ShaderMaterial] = []
	_scan(scene,targets,{})
	if targets.size()!=1: return {"error":"Expected exactly one existing Water shader material.","found":targets.size()}
	var material := targets[0]
	var original: Shader = material.shader
	var code: String = original.code
	var clean := _without_comments(code)
	for forbidden in ["water_brdf_mode","NORMAL_MAP","BENT_NORMAL_MAP","CLEARCOAT","ambient_light_disabled","specular_occlusion_disabled","unshaded"]:
		if clean.contains(forbidden): return {"error":"Unsupported existing Water feature: "+forbidden}
	var ao_assignment := RegEx.new()
	ao_assignment.compile("\\bAO\\s*=")
	if ao_assignment.search(clean)!=null: return {"error":"Requires unchanged default AO1."}
	if not clean.contains("source_sh9_evaluate") or not clean.contains("source_transparent_sky_mode"):
		return {"error":"Missing current production source SH9 fragment."}
	if not clean.contains("ROUGHNESS = 0.0;") or not clean.contains("SPECULAR = 0.5;"):
		return {"error":"Original Water material contract changed."}
	var span := _fragment_span(clean)
	if span.x<0: return {"error":"No ordinary Water fragment body."}
	var early_return := RegEx.new()
	early_return.compile("\\breturn\\b")
	if early_return.search(clean.substr(span.y,span.z-span.y))!=null: return {"error":"Early fragment return unsupported."}
	var parameters: Dictionary = {}
	var parameter_defaults: Dictionary = {}
	var uniform_list := original.get_shader_uniform_list()
	for item in uniform_list:
		parameters[item.name]=material.get_shader_parameter(item.name)
		parameter_defaults[item.name]=RenderingServer.shader_get_parameter_default(original.get_rid(),item.name)
	var replacement := Shader.new()
	replacement.code=code.insert(span.z,tail).insert(span.x,library+"\n")
	_saved.append({"material":material,"shader":original,"installed":replacement,"parameters":parameters,
		"uniform_list":uniform_list,"parameter_defaults":parameter_defaults})
	material.shader=replacement
	for key in parameters: material.set_shader_parameter(key,parameters[key])
	material.set_shader_parameter("water_brdf_capture",capture)
	material.set_shader_parameter("water_brdf_linear_gain",Vector3(float(gain[0]),float(gain[1]),float(gain[2])))
	_mode=clampi(int(options.get("mode",0)),0,3)
	set_mode(_mode)
	_house=scene.get("house_driver")
	if is_instance_valid(_house) and _house.has_signal("house_state_changed"):
		_house.connect("house_state_changed",Callable(self,"_on_house_state"))
		_on_house_state(bool(_house.get("is_in_house")))
	report={"status":"installed","map":slug,"bound":1,"mode":_mode,"enabled":_enabled,
		"capture":capture_path,"coefficients":coefficient_path,"capture_manifest_sha256":coefficients.capture_manifest_sha256,
		"before_shader_sha256":code.sha256_text(),"after_shader_sha256":replacement.code.sha256_text(),
		"parameters_preserved":parameters.size(),"geometry_changed":false,"source_fragment_preserved_as_prefix":true,
		"normal_foam_alpha_albedo_metallic_roughness_light_fog_unchanged":true,
		"modes":{"0":"production baseline","1":"same raw cube, existing Godot DFG","2":"same raw cube, source EnvBRDFApprox, existing Godot occlusion","3":"environment reflection off only"},
		"limits":["Diagnostic only; not a production repair or complete native reflection implementation.",
			"Mode1 versus2 isolates BRDF/precision under matched cube and Godot occlusion; modes0/1 also differ in convolution.",
			"Source tiny post-reflection multiplier, native sky prefilter/probes, native runtime capture and TLV are not installed.",
			"Source EnvBRDFApprox NoV is saturated0..1; Godot DFG uses minimum0.0001.",
			"The actual GPU DFG LUT has not been extracted. CPU does not claim a measured Godot percentage.",
			"Diagnostic needs default exposure normalization1; fog/alpha/bloom/film retain the production chain."]}
	return report

func save_evidence(directory: String) -> Dictionary:
	## Text/metadata only: never serializes textures, materials or geometry assets.
	if _saved.size()!=1: return {"error":"Evidence requires exactly one installed Water material."}
	var state: Dictionary=_saved[0]
	if not is_instance_valid(state.material) or state.material.shader!=state.installed:
		return {"error":"Installed Water shader is no longer the active owner."}
	if DirAccess.make_dir_recursive_absolute(directory)!=OK:
		return {"error":"Cannot create evidence directory: "+directory}
	var rows: Array[Dictionary]=[]
	for item in state.uniform_list:
		var key: String=str(item.name)
		var observed: Variant=state.parameters[key]
		var declared: Variant=state.parameter_defaults[key]
		rows.append({"name":key,"uniform_metadata":item,
			"material_get_shader_parameter":_describe_value(observed),
			"declared_shader_default":_describe_value(declared),
			"summary_value":_describe_value(declared if observed==null else observed),
			"summary_source":"declared_shader_default" if observed==null else "material_get_shader_parameter",
			"null_default_limit":"If both are null, backend fallback texture/global state is not recovered by this summary." if observed==null and declared==null else ""})
	var uniform_evidence := {"schema":"water_brdf_original_uniforms_v2","count":rows.size(),
		"material":_describe_value(state.material),"original_shader":_describe_value(state.shader),
		"parameters":rows,"extra_capture":_describe_value(state.material.get_shader_parameter("water_brdf_capture")),
		"extra_linear_gain":_describe_value(state.material.get_shader_parameter("water_brdf_linear_gain")),
		"scope":"Snapshot taken before shader replacement. Null material values and declared defaults are recorded separately; no binary asset copies."}
	var artifacts: Dictionary={}
	for entry in [{"key":"original_shader","file":"original-water.gdshader","text":state.shader.code},
		{"key":"assembled_shader","file":"assembled-water-brdf.gdshader","text":state.installed.code},
		{"key":"original_uniforms","file":"original-water-uniforms.json","text":JSON.stringify(uniform_evidence,"\t")}]:
		var path: String=directory.path_join(entry.file)
		var handle := FileAccess.open(path,FileAccess.WRITE)
		if handle==null: return {"error":"Cannot write evidence: "+path}
		handle.store_string(entry.text)
		handle.close()
		artifacts[entry.key]={"path":path,"sha256":FileAccess.get_sha256(path),"bytes":entry.text.to_utf8_buffer().size()}
	return {"schema":"water_brdf_shader_evidence_v2","artifacts":artifacts,"original_uniform_count":rows.size()}

func _describe_value(value: Variant) -> Dictionary:
	var result := {"variant_type":type_string(typeof(value))}
	if value==null:
		result["value"]=null
	elif value is Resource:
		result["class"]=value.get_class()
		result["resource_path"]=value.resource_path
		result["resource_name"]=value.resource_name
		if value is Texture2D:
			result["width"]=value.get_width()
			result["height"]=value.get_height()
		elif value is TextureLayered:
			result["width"]=value.get_width()
			result["height"]=value.get_height()
			result["layers"]=value.get_layers()
			result["format"]=value.get_format()
		if value is Shader: result["code_sha256"]=value.code.sha256_text()
	elif value is bool or value is int or value is float or value is String or value is StringName:
		result["value"]=value
	else:
		result["value_string"]=var_to_str(value)
	return result

func _scan(node: Node, targets: Array[ShaderMaterial], seen: Dictionary) -> void:
	if node is GeometryInstance3D:
		_consider(node.material_override,targets,seen)
		_consider(node.material_overlay,targets,seen)
	if node is MeshInstance3D and node.mesh!=null and node.material_override==null:
		for surface in node.mesh.get_surface_count(): _consider(node.get_active_material(surface),targets,seen)
	if node is MultiMeshInstance3D and node.multimesh!=null and node.multimesh.mesh!=null and node.material_override==null:
		for surface in node.multimesh.mesh.get_surface_count(): _consider(node.multimesh.mesh.surface_get_material(surface),targets,seen)
	for child in node.get_children(): _scan(child,targets,seen)

func _consider(material: Material, targets: Array[ShaderMaterial], seen: Dictionary) -> void:
	if material==null or seen.has(material.get_instance_id()): return
	seen[material.get_instance_id()]=true
	_consider(material.next_pass,targets,seen)
	if material is ShaderMaterial and material.shader!=null and material.shader.code.contains("uniform float source_metallic") and material.shader.code.contains("uniform sampler2D waves_2_normal"):
		targets.append(material)

func _without_comments(code: String) -> String:
	var regex := RegEx.new()
	regex.compile("(?s)/\\*.*?\\*/|//[^\\n]*")
	var clean := code
	var matches := regex.search_all(code)
	for i in range(matches.size()-1,-1,-1):
		var found: RegExMatch=matches[i]
		var blank := ""
		for character in found.get_string(): blank += "\n" if character=="\n" else " "
		clean=clean.substr(0,found.get_start())+blank+clean.substr(found.get_end())
	return clean

func _fragment_span(clean: String) -> Vector3i:
	var regex := RegEx.new()
	regex.compile("void\\s+fragment\\s*\\(\\s*\\)\\s*\\{")
	var found := regex.search(clean)
	if found==null: return Vector3i(-1,-1,-1)
	var cursor := found.get_end()
	var depth := 1
	while cursor<clean.length() and depth>0:
		if clean[cursor]=="{": depth+=1
		elif clean[cursor]=="}": depth-=1
		cursor+=1
	return Vector3i(found.get_start(),found.get_end(),cursor-1) if depth==0 else Vector3i(-1,-1,-1)

func set_mode(mode: int) -> void:
	_mode=clampi(mode,0,3)
	for state in _saved:
		if is_instance_valid(state.material): state.material.set_shader_parameter("water_brdf_mode",_mode)
	report["mode"]=_mode

func _on_house_state(inside: bool) -> void:
	_enabled=not inside
	for state in _saved:
		if is_instance_valid(state.material): state.material.set_shader_parameter("water_brdf_enabled",_enabled)
	report["enabled"]=_enabled

func restore() -> Dictionary:
	var errors: Array[String]=[]
	var remaining: Array[Dictionary]=[]
	var restored := 0
	for state in _saved:
		if not is_instance_valid(state.material): continue
		if state.material.shader!=state.installed:
			errors.append("Another shader owner must restore before the BRDF diagnostic.")
			remaining.append(state)
			continue
		state.material.shader=state.shader
		for key in state.parameters:
			state.material.set_shader_parameter(key,state.parameters[key])
			if state.material.get_shader_parameter(key)!=state.parameters[key]: errors.append("Restore mismatch: "+str(key))
		restored+=1
	_saved=remaining
	if remaining.is_empty() and is_instance_valid(_house):
		if _house.is_connected("house_state_changed",Callable(self,"_on_house_state")):
			_house.disconnect("house_state_changed",Callable(self,"_on_house_state"))
		_house=null
	return {"restored":restored,"errors":errors}

func _exit_tree() -> void:
	if restore_on_exit_tree and not _saved.is_empty(): restore()
