extends Node
## Source vertex atmosphere; native Youxian frame 1987 Water/Ocean confirmed.
## Wuming uses the same recovered materials; its native active permutation remains inferred.
## Only accepts recovered Water/Ocean whose known vertex-height-fog tail is intact.
var report: Dictionary = {}
var _states: Array[Dictionary] = []
var _textures: Dictionary = {}
var _policy: Dictionary = {}
var _cache: Dictionary = {}
var restore_on_exit_tree := true
var _camera: Camera3D
var _requested_enabled := {"Water":false,"Ocean":false}
var _exposure_state: Dictionary = {}
var _sun_scale := 1.0
var _emissive_normalization := 1.0
const FOG_TAIL := "vec4 source_hf_result = source_hf_vertex_result;\nFOG = source_height_fog_to_godot(source_hf_result,false);"
const FRAGMENT_REPLACEMENT := """
if (source_vatm_enabled) {
    // VertexFog is an alternative to height fog. Preserve nonzero RGB when T=1.
    // Godot multiplies emission by source-derived camera E before its fog composition.
    // T*(C + E*RGB/E) + (1-T)*RGB = T*C + RGB, including T=0 and T=1.
    // No division by T or epsilon opacity. Godot's half-packed FOG still quantizes.
    EMISSION += source_vatm_vertex_fog.rgb / source_vatm_emissive_normalization;
    FOG = vec4(source_vatm_vertex_fog.rgb,1.0-source_vatm_vertex_fog.a);
} else {
    vec4 source_hf_result = source_hf_vertex_result;
    FOG = source_height_fog_to_godot(source_hf_result,false);
}
"""

func install(targets: Array, policy_file: String, options: Dictionary = {}) -> Dictionary:
	if not _states.is_empty(): return {"error":"Already installed"}
	_cache.clear();_textures.clear();_policy.clear();report.clear()
	if options.get("native_evidence","")!="youxian-frame1987-v4-water-ocean":
		return {"error":"Expected audited native Water/Ocean evidence policy"}
	if not options.get("camera") is Camera3D:
		return {"error":"Actual render camera is required for emissive normalization"}
	_camera=options.camera
	_exposure_state=exposure_policy(_camera)
	if _exposure_state.has("error"): return _reject(str(_exposure_state.error))
	_emissive_normalization=float(_exposure_state.emissive_normalization)
	_sun_scale=1.0
	var value: Variant=JSON.parse_string(FileAccess.get_file_as_string(policy_file))
	var policy_error := _validate_policy(value)
	if not policy_error.is_empty(): return _reject(policy_error)
	_policy=value
	if options.get("source_map","")!=_policy.map: return _reject("Scene and atmosphere map differ")
	var prepared := _prepare_textures()
	if prepared.has("error"): return _reject(prepared.error)
	var library_path: String=get_script().resource_path.get_base_dir().path_join("source_vertex_atmosphere.gdshaderinc")
	var library := FileAccess.get_file_as_string(library_path)
	if library.is_empty(): return _reject("Missing vertex library")
	var pending: Array[Dictionary]=[]
	var seen: Dictionary={}
	for target: Variant in targets:
		if not target is ShaderMaterial or target.shader==null: return _reject("Expected ShaderMaterial")
		if seen.has(target.get_instance_id()): continue
		seen[target.get_instance_id()]=true
		var material: ShaderMaterial=target
		var code: String=material.shader.code
		var family := ""
		if code.contains("uniform float source_metallic") and code.contains("uniform sampler2D waves_2_normal"): family="Water"
		if code.contains("float source_fixed_depth(") and code.contains("uniform float fake_spec_intensity"): family="Ocean"
		if family.is_empty() or code.contains("source_vatm_"): return _reject("Unknown family or existing owner")
		var render_modes := RegEx.new()
		render_modes.compile("render_mode[^;]*\\b(unshaded|fog_disabled|skip_vertex_transform)\\b")
		if render_modes.search(code)!=null: return _reject("Candidate requires lit world-coordinate shader with custom fog enabled")
		if code.count(FOG_TAIL)!=1 or code.count("source_hf_vertex_result = source_height_fog(CAMERA_POSITION_WORLD,VERTEX);")!=1:
			return _reject("Expected exact world-coordinate vertex height fog injection")
		if code.count("world_vertex_coords")!=1: return _reject("Expected world vertex coordinates")
		var original: Shader=material.shader
		var replacement: Shader
		if _cache.has(original.get_instance_id()): replacement=_cache[original.get_instance_id()]
		else:
			var edited := code.replace(FOG_TAIL,FRAGMENT_REPLACEMENT)
			# Native Youxian event 18601 / Ocean VS37513 uses cb0[68] = (0,0,0)
			# after PreViewTranslation. This candidate is constrained to that single-eye
			# translated origin, not stereo or the fullscreen WorldCameraOrigin path.
			# Preserve the world-camera ray and radial length after the original WPO.
			var tail := "\nvec3 source_vatm_world_ray_cm = (VERTEX-CAMERA_POSITION_WORLD).xzy*100.0;\nsource_vatm_vertex_fog = source_vatm_source_atm_evaluate(vec3(0.0),source_vatm_world_ray_cm,length(source_vatm_world_ray_cm));\n"
			var vertex_end := _function_end(edited,"vertex")
			if vertex_end<0: return _reject("Missing vertex function")
			edited=edited.insert(vertex_end,tail)
			var entry: int=mini(edited.find("void vertex()"),edited.find("void fragment()"))
			if entry<0: return _reject("Unexpected shader entry signature")
			edited=edited.insert(entry,library+"\n")
			replacement=Shader.new();replacement.code=edited
			_cache[original.get_instance_id()]=replacement
		var parameters: Dictionary={}
		for item in original.get_shader_uniform_list(): parameters[item.name]=material.get_shader_parameter(item.name)
		pending.append({"material":material,"shader":original,"parameters":parameters,"installed":replacement,"family":family})
	if pending.is_empty(): return _reject("No water targets")
	_states=pending
	report={"status":"installed","policy":policy_file,"policy_sha256":FileAccess.get_sha256(policy_file),"library_sha256":FileAccess.get_sha256(library_path),"materials":[],"textures":prepared,"active_permutation":"native-youxian-frame1987-v4" if _policy.map=="youxian" else "shared-material inference; native Wuming draw not yet captured", "exposure_policy":_exposure_state, "source_sun_intensity":float(_policy.sun_intensity),"composition":"replace vertex H with radial old A; EMISSION RGB/camera_E and FOG (RGB,1-T); T*(C+RGB)+(1-T)*RGB = T*C+RGB before half FOG quantization","emissive_normalization":_emissive_normalization,"bound":_states.size()}
	for state: Dictionary in _states:
		state.material.shader=state.installed
		for key in state.parameters: state.material.set_shader_parameter(key,state.parameters[key])
		_bind(state.material)
		report.materials.append({"family":state.family,"id":state.material.get_instance_id(),"before_sha256":state.shader.code.sha256_text(),"after_sha256":state.installed.code.sha256_text(),"priority":state.material.render_priority})
	set_enabled(false,false)
	set_process(true)
	return report

func _reject(message: String) -> Dictionary:
	_cache.clear();_textures.clear();_policy.clear()
	return {"error":message}

func _finite_number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))

func _validate_policy(value: Variant) -> String:
	if not value is Dictionary or value.get("schema","")!="source_atmosphere_v1" or value.get("map","") not in ["wuming","youxian"]:
		return "Expected selected source map atmosphere policy"
	for key in ["sun_intensity","sun_power","fog_power","inverse_density","density_offset","ground_offset_cm","distance_scale","altitude_scale","rayleigh_height_km","start_km","distance_offset_km","sun_half_angle_cos","inscatter_altitude_samples"]:
		if not _finite_number(value.get(key)): return "Missing/nonfinite atmosphere scalar: "+key
	if absf(float(value.inverse_density)-100.00000223517424)>0.00001 or float(value.density_offset)!=0.0:
		return "Atmosphere density differs from audited source maps"
	for key in ["sun_intensity","distance_scale","altitude_scale","rayleigh_height_km","start_km"]:
		if float(value[key])<=0.0: return "Nonpositive atmosphere scalar: "+key
	if float(value.sun_power)<0.0 or float(value.fog_power)<0.0 or absf(float(value.sun_half_angle_cos))>1.0 or float(value.inscatter_altitude_samples)!=2.0:
		return "Atmosphere parameters are outside audited source maps"
	for key in ["sun_rgb_linear","sun_direction_ue","sun_luminance_linear"]:
		if not value.get(key) is Array or value[key].size()!=3: return "Expected three-component atmosphere vector: "+key
		for component: Variant in value[key]:
			if not _finite_number(component): return "Nonfinite atmosphere vector: "+key
	var direction: Array=value.sun_direction_ue
	if Vector3(direction[0],direction[1],direction[2]).length_squared()<=0.0: return "Zero atmosphere sun direction"
	for key in ["disable_sun_disk","disable_ground_scattering"]:
		if not value.get(key) is bool: return "Expected atmosphere render flag: "+key
	if not value.get("textures") is Dictionary: return "Missing atmosphere LUT metadata"
	var expected := {
		"transmittance":{"dimensions":[256,64],"format":"BGRA8","size":65536,"sha256":"de90cf1566e3a4f170ee238137ac5c62fc10a38bedd7f820572838051676bcf0"},
		"irradiance":{"dimensions":[64,16],"format":"BGRA8","size":4096,"sha256":"1ab6117829d457931959b273de81d05ea0f5eae02916b89edc2b57d605f6964d"},
		"inscatter":{"dimensions":[256,128,2],"format":"RGBA16F","size":524288,"sha256":"38aebcaeccc388dd7bff6b5a43fa5462a36ef0d94727b69446e78b300bf0e3f2"}}
	for key in expected:
		var item: Variant=value.textures.get(key)
		if not item is Dictionary or not item.get("path") is String or str(item.path).is_empty(): return "Missing LUT: "+key
		for field in expected[key]:
			if field=="dimensions":
				# JSON numbers are floats. Validate each dimension numerically without
				# truncating fractional values or weakening the exact source dimensions.
				var actual: Variant=item.get(field)
				var required: Array=expected[key][field]
				if not actual is Array or actual.size()!=required.size(): return "LUT metadata differs from audited source: "+key+"/"+field
				for axis: int in required.size():
					var component: Variant=actual[axis]
					if not _finite_number(component) or floorf(float(component))!=float(component) or float(component)!=float(required[axis]):
						return "LUT metadata differs from audited source: "+key+"/"+field
				continue
			if item.get(field)!=expected[key][field]: return "LUT metadata differs from audited source: "+key+"/"+field
	return ""

func _prepare_textures() -> Dictionary:
	var rows: Dictionary={}
	for key: String in ["transmittance","irradiance","inscatter"]:
		var item: Dictionary=_policy.textures[key]
		var path: String=item.path
		if FileAccess.get_sha256(path)!=str(item.sha256): return {"error":"LUT SHA mismatch: "+key}
		var data := FileAccess.get_file_as_bytes(path)
		if data.size()!=int(item.size): return {"error":"LUT length mismatch: "+key}
		var dims: Array=item.dimensions
		if str(item.format)=="BGRA8":
			for i in range(0,data.size(),4):
				var blue: int=data[i];data[i]=data[i+2];data[i+2]=blue
			var image := Image.create_from_data(int(dims[0]),int(dims[1]),false,Image.FORMAT_RGBA8,data)
			if image==null or image.is_empty(): return {"error":"Cannot decode 2D LUT: "+key}
			_textures[key]=ImageTexture.create_from_image(image)
			if _textures[key]==null: return {"error":"Cannot create 2D LUT: "+key}
		else:
			if str(item.format)!="RGBA16F" or dims.size()!=3: return {"error":"Unsupported LUT format"}
			var slices: Array[Image]=[]
			var stride: int=int(dims[0])*int(dims[1])*8
			for z in int(dims[2]): slices.append(Image.create_from_data(int(dims[0]),int(dims[1]),false,Image.FORMAT_RGBAH,data.slice(z*stride,(z+1)*stride)))
			var volume := ImageTexture3D.new()
			var error := volume.create(Image.FORMAT_RGBAH,int(dims[0]),int(dims[1]),int(dims[2]),false,slices)
			if error!=OK: return {"error":"Cannot create 3D LUT"}
			_textures[key]=volume
		rows[key]={"path":path,"source_sha256":FileAccess.get_sha256(path),"dimensions":dims,"format":item.format,"byte_count":data.size()}
	return rows

func _bind(material: ShaderMaterial) -> void:
	material.set_shader_parameter("source_vatm_emissive_normalization",_emissive_normalization)
	for key in _textures: material.set_shader_parameter("source_vatm_atmo_"+str(key),_textures[key])
	material.set_shader_parameter("source_vatm_atmo_settings0",Vector4(_policy.sun_power,_policy.fog_power,_policy.inverse_density,_policy.density_offset))
	material.set_shader_parameter("source_vatm_atmo_settings1",Vector4(_policy.ground_offset_cm,_policy.distance_scale,_policy.altitude_scale,_policy.rayleigh_height_km))
	material.set_shader_parameter("source_vatm_atmo_settings2",Vector4(_policy.start_km,_policy.distance_offset_km,_policy.sun_half_angle_cos,1.0 if bool(_policy.disable_sun_disk) else 0.0))
	var color: Array=_policy.sun_rgb_linear
	material.set_shader_parameter("source_vatm_atmo_sun_color",Vector4(color[0],color[1],color[2],_sun_scale))
	var direction: Array=_policy.sun_direction_ue
	material.set_shader_parameter("source_vatm_atmo_sun_dir",Vector4(direction[0],direction[1],direction[2],_policy.inscatter_altitude_samples))
	var disk: Array=_policy.sun_luminance_linear
	material.set_shader_parameter("source_vatm_atmo_disk",Vector4(disk[0],disk[1],disk[2],1.0 if bool(_policy.disable_ground_scattering) else 0.0))

func _owner_errors(allow_restored := false) -> Array[String]:
	var errors: Array[String]=[]
	for state: Dictionary in _states:
		if not is_instance_valid(state.material): errors.append("material no longer valid");continue
		var expected_shader: Shader=state.shader if allow_restored and bool(state.get("restored",false)) else state.installed
		if state.material.shader!=expected_shader: errors.append("later shader owner must restore first")
	return errors

static func exposure_policy(camera: Camera3D) -> Dictionary:
	# Godot 4.7.2 ed1daf0bf: E=multiplier*normalization. Physical units off => normalization=1.
	# Shared source capture materials currently also use E=1; reject unsupported views.
	if not is_instance_valid(camera): return {"error":"Camera no longer valid"}
	var physical: Variant=ProjectSettings.get_setting_with_override("rendering/lights_and_shadows/use_physical_light_units")
	if not physical is bool or physical: return {"error":"Vertex atmosphere requires physical light units disabled"}
	if not camera.attributes is CameraAttributesPractical: return {"error":"Expected explicit CameraAttributesPractical"}
	var attributes: CameraAttributesPractical=camera.attributes
	var multiplier: float=attributes.exposure_multiplier
	if not is_finite(multiplier) or multiplier!=1.0: return {"error":"Shared main/capture material policy requires finite exposure multiplier 1"}
	if attributes.auto_exposure_enabled: return {"error":"Auto exposure is outside the audited source camera policy"}
	return {"status":"supported","source":"Godot 4.7.2 CPU camera attributes; physical=false => normalization=1", "attributes_id":attributes.get_instance_id(),"physical_light_units":false,"auto_exposure":false,"exposure_multiplier":multiplier,"emissive_normalization":multiplier}

func refresh_exposure_policy() -> Dictionary:
	var current := exposure_policy(_camera)
	var errors := _owner_errors()
	if not errors.is_empty(): return {"errors":errors,"changed":0}
	if current==_exposure_state: return {"errors":[],"changed":0,"policy":current}
	_exposure_state=current
	report["exposure_policy"]=current
	if current.has("error"):
		for state: Dictionary in _states: state.material.set_shader_parameter("source_vatm_enabled",false)
		report["enabled"]={"Water":false,"Ocean":false}
		report["status"]="height-fog-fallback"
		return {"errors":[str(current.error)],"changed":_states.size(),"policy":current}
	_emissive_normalization=float(current.emissive_normalization)
	for state: Dictionary in _states:
		state.material.set_shader_parameter("source_vatm_emissive_normalization",_emissive_normalization)
		state.material.set_shader_parameter("source_vatm_enabled",bool(_requested_enabled[state.family]))
	report["status"]="installed"
	report["enabled"]=_requested_enabled.duplicate()
	return {"errors":[],"changed":_states.size(),"policy":current}

func _process(_delta: float) -> void:
	if not _states.is_empty(): refresh_exposure_policy()

func set_source_sun_intensity(value: float) -> Dictionary:
	if not is_finite(value) or value<0.0: return {"errors":["Source sun must be finite and nonnegative"],"changed":0}
	if _policy.is_empty(): return {"errors":["Not installed"],"changed":0}
	var errors := _owner_errors()
	if not errors.is_empty(): return {"errors":errors,"changed":0}
	_sun_scale=value/float(_policy.sun_intensity)
	var color: Array=_policy.sun_rgb_linear
	for state: Dictionary in _states:
		state.material.set_shader_parameter("source_vatm_atmo_sun_color",Vector4(color[0],color[1],color[2],_sun_scale))
	report["source_sun_intensity"]=value
	report["sun_scale"]=_sun_scale
	return {"errors":[],"changed":_states.size(),"sun_scale":_sun_scale}

func source_sun_intensity() -> float:
	return float(_policy.get("sun_intensity",0.0))

func set_enabled(water: bool, ocean: bool) -> Dictionary:
	var errors := _owner_errors()
	if not errors.is_empty(): return {"errors":errors,"changed":0}
	_requested_enabled={"Water":water,"Ocean":ocean}
	refresh_exposure_policy()
	if _exposure_state.has("error"): return {"errors":[str(_exposure_state.error)],"changed":0}
	for state: Dictionary in _states: state.material.set_shader_parameter("source_vatm_enabled",water if state.family=="Water" else ocean)
	report["enabled"]=_requested_enabled.duplicate()
	return {"errors":[],"changed":_states.size()}

func state_snapshot() -> Array:
	var result: Array=[]
	for state: Dictionary in _states:
		if not is_instance_valid(state.material):
			result.append({"family":state.family,"same_installed_shader":false,"enabled":null,"original_uniforms_preserved":false,"error":"material no longer valid"});continue
		var preserved := true
		for key in state.parameters:
			if state.material.get_shader_parameter(key)!=state.parameters[key]: preserved=false
		result.append({"family":state.family,"same_installed_shader":state.material.shader==state.installed,"enabled":state.material.get_shader_parameter("source_vatm_enabled"),"original_uniforms_preserved":preserved,"sun_color":var_to_str(state.material.get_shader_parameter("source_vatm_atmo_sun_color")),"emissive_normalization":state.material.get_shader_parameter("source_vatm_emissive_normalization")})
	return result

func restore() -> Dictionary:
	# Check every owner before changing any shader. A later owner must unwind first.
	var result := {"restored":0,"errors":_owner_errors(true)}
	if not result.errors.is_empty(): return result
	for state: Dictionary in _states:
		# This owner never changes old uniforms. Lower owners legitimately update them
		# on house transitions; preserve their current values rather than reverting time.
		var current: Dictionary={}
		for key in state.parameters: current[key]=state.material.get_shader_parameter(key)
		state.material.shader=state.shader
		state["restored"]=true
		for key in current:
			state.material.set_shader_parameter(key,current[key])
			if state.material.get_shader_parameter(key)!=current[key]: result.errors.append("uniform restore "+str(key))
		result.restored+=1
	if result.errors.is_empty():
		_states.clear();_cache.clear();_textures.clear();_policy.clear()
		_camera=null;_exposure_state.clear();set_process(false)

	return result

func _function_end(code: String, name: String) -> int:
	var start := code.find("void "+name+"()")
	if start<0: return -1
	var cursor := code.find("{",start)+1
	var depth := 1
	while cursor<code.length() and depth>0:
		if code[cursor]=="{": depth+=1
		elif code[cursor]=="}": depth-=1
		cursor+=1
	return cursor-1 if depth==0 else -1

func _exit_tree() -> void:
	if restore_on_exit_tree: restore()
