extends Node
## Own the source-derived rendering stack and restore it before changing maps.
## Geometry is untouched. Remaining cross-engine differences are recorded by each adapter.

var report: Dictionary = {}
var film: CompositorEffect
var bloom: CompositorEffect
var distortion: CompositorEffect
var splash_binding: Node
var water_binding: Node
var sh: Node
var transparent_sky: Node
var reflection: Node
var height_fog: Node
var vertex_atmosphere: Node
var water_brdf: Node
var local_lights: RefCounted
var local_cones: RefCounted
var character: RefCounted
var ambient: RefCounted
var birds: RefCounted
var leaf: RefCounted
var atmosphere: Node
var depth_of_field: Node
var separate_translucency: Node
var _scene: Node
var _environment: Environment
var _sun: DirectionalLight3D
var _saved: Dictionary = {}
var _compositor: Compositor
var _viewport: Viewport

func setup(scene: Node, enable_distortion := false, enable_atmosphere := false) -> Dictionary:
	if not _saved.is_empty():
		return {"status":"failed", "reason":"Source renderer already installed; call shutdown before setup."}
	_scene = scene
	var environments: Array[Node] = scene.world.find_children("*", "WorldEnvironment", true, false)
	var suns: Array[Node] = scene.world.find_children("*", "DirectionalLight3D", true, false)
	if environments.is_empty() or suns.is_empty():
		return {"status":"failed", "reason":"Source environment or sun missing"}
	_environment = environments[0].environment
	_sun = suns[0]
	_viewport=scene.get_viewport()
	_saved = {"compositor":scene.camera.compositor, "tonemap":_environment.tonemap_mode,
		"exposure":_environment.tonemap_exposure, "glow":_environment.glow_enabled,
		"sun_energy":_sun.light_energy, "sun_unit":scene.environment_driver.sun_energy_per_source_unit,
		"msaa":_viewport.msaa_3d,"screen_aa":_viewport.screen_space_aa,"taa":_viewport.use_taa,"mipmap_bias":_viewport.texture_mipmap_bias}
	# Source DefaultEngine.ini selects FXAA. Keep effective mip bias unchanged:
	# Godot implicitly subtracts .25 for FXAA, and .5 for TAA.
	var effective_bias: float=_viewport.texture_mipmap_bias-(0.25 if _viewport.screen_space_aa==Viewport.SCREEN_SPACE_AA_FXAA else 0.0)-(0.5 if _viewport.use_taa else 0.0)
	_viewport.msaa_3d=Viewport.MSAA_DISABLED
	_viewport.use_taa=false
	_viewport.screen_space_aa=Viewport.SCREEN_SPACE_AA_FXAA
	_viewport.texture_mipmap_bias=effective_bias+0.25
	film = load("res://native_film_candidate/original_native_film.gd").new()
	if "--source-film-analytic" in OS.get_cmdline_user_args():
		film.set_diagnostic_film_mode(0)
	var vignette_policy := resolve_source_vignette(environments[0].get_meta("ue_postprocess", []))
	film.set_source_vignette_intensity(float(vignette_policy.intensity))
	bloom = load("res://native_bloom_candidate/original_native_bloom.gd").new()
	# Main-map IntoHouseTrigger6 does not override BloomIntensity. S5's .5 is unrelated.
	bloom.set_source_intensities(5.0, 5.0)
	bloom.set_source_postprocess_quality(3)
	_compositor = Compositor.new()
	_compositor.compositor_effects = [bloom, film]
	scene.camera.compositor = _compositor
	_environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	_environment.tonemap_exposure = 1.0
	_environment.glow_enabled = false
	scene.environment_driver.sun_energy_per_source_unit = 1.0 / PI
	var source_sun: Dictionary = _sun.get_meta("ue_properties", {})
	_sun.light_energy = float(source_sun.get("Intensity", 30.0)) / PI
	report = {"status":"installing", "map":scene.slug, "bloom_intensities":[5.0,5.0],
		"bloom_quality_assumption":3, "distortion_requested":enable_distortion, "vignette":vignette_policy}
	character = load("res://source_lighting_candidate/original_character_surface_adapter.gd").new()
	report["character"] = character.apply(scene.player.sprite, _find_lightfunction_material(scene.world))
	ambient = load("res://source_ambient_candidate/original_ambient_surface_adapter.gd").new()
	report["ambient"] = ambient.apply(scene, scene.slug, _find_lightfunction_material(scene.world))
	birds = load("res://source_bird_candidate/source_bird_material_adapter.gd").new()
	report["birds"] = birds.apply(scene, scene.slug, _find_lightfunction_material(scene.world))
	leaf = load("res://source_leaf_candidate/source_leaf_adapter.gd").new()
	report["leaf"] = leaf.install(scene.world, _find_lightfunction_material(scene.world))
	sh = load("res://sh9_candidate/source_sh9_adapter.gd").new()
	sh.restore_on_exit_tree = false # This owner unwinds cone/fog/SH in shutdown().
	add_child(sh)
	report["sh"] = sh.install(scene, "res://sh9_candidate/"+scene.slug+"-source-sh9.json", {"include_wind":true})
	sh.attach_house_driver(scene.house_driver)
	local_lights = load("res://source_lighting_candidate/original_local_light_calibration.gd").new()
	report["local_lights"] = local_lights.apply(scene.world, true, true)
	height_fog = load("res://source_lighting_candidate/source_height_fog_adapter.gd").new()
	add_child(height_fog)
	report["height_fog"] = height_fog.install(scene, _environment, "res://source_lighting_candidate/"+scene.slug+"-height-fog.json", {})
	height_fog.attach_house_driver(scene.house_driver)
	local_cones = load("res://source_lighting_candidate/original_local_cone_adapter.gd").new()
	report["local_cones"] = local_cones.apply(scene)
	transparent_sky = load("res://source_transparent_sky_candidate/source_transparent_sky_adapter.gd").new()
	transparent_sky.restore_on_exit_tree = false
	add_child(transparent_sky)
	report["transparent_sky"] = transparent_sky.install(scene, "res://sh9_candidate/"+scene.slug+"-source-sh9.json", {})
	transparent_sky.attach_house_driver(scene.house_driver)
	reflection = load("res://source_reflection_candidate/source_reflection_adapter.gd").new()
	reflection.restore_on_exit_tree = false
	add_child(reflection)
	report["reflection"] = reflection.install(scene, _environment,
		"res://source_reflection_candidate/"+scene.slug+"-source-scene-capture.res", "res://sh9_candidate/"+scene.slug+"-source-sh9.json")
	reflection.attach_house_driver(scene.house_driver)
	if enable_distortion:
		distortion = load("res://native_distortion_candidate/original_native_distortion.gd").new()
		splash_binding = load("res://native_distortion_candidate/source_splash_binding.gd").new()
		add_child(splash_binding)
		splash_binding.configure(scene.world, distortion)
		water_binding = load("res://source_water_distortion_candidate/source_water_binding.gd").new()
		add_child(water_binding)
		report["water_distortion"] = water_binding.configure(scene, distortion)
		_compositor.compositor_effects = [distortion, bloom, film]
	if enable_atmosphere:
		var sky_policy: Dictionary=load("res://source_atmosphere_candidate/source_sky_height_fog_policy.gd").resolve(_environment)
		report["sky_height_fog_policy"]=sky_policy
		if sky_policy.status!="applied":
			var rollback := shutdown()
			report.status="unsupported"
			report["reason"]=sky_policy.reason
			report["rollback"]=rollback
			return report
		atmosphere = load("res://source_atmosphere_candidate/source_atmosphere_adapter.gd").new()
		add_child(atmosphere)
		report["atmosphere"] = atmosphere.install(scene.camera,
			"res://source_atmosphere_candidate/"+scene.slug+"-atmosphere.json",
			"res://source_lighting_candidate/"+scene.slug+"-height-fog.json",{
				"sky_input_has_height_fog":sky_policy.sky_input_has_height_fog,"sky_input_policy":sky_policy})
		atmosphere.attach_house_driver(scene.house_driver)
	depth_of_field = load("res://source_hdr_dof_candidate/source_hdr_dof_adapter.gd").new()
	add_child(depth_of_field)
	report["depth_of_field"] = depth_of_field.install(scene.camera, "res://source_dof_candidate/source-dof.json")
	depth_of_field.attach_house_driver(scene.house_driver)
	separate_translucency = load("res://source_separate_translucency/separate_adapter.gd").new()
	add_child(separate_translucency)
	report["separate_translucency"] = separate_translucency.install(scene)
	# No opt-in flag: no candidate resource is loaded or Water shader modified.
	if "--source-water-brdf" in OS.get_cmdline_user_args():
		if not enable_atmosphere:
			report["water_brdf"]={"status":"not_installed","error":"Candidate requires current source atmosphere stack"}
		else:
			var candidate_mode := 2
			for argument in OS.get_cmdline_user_args():
				if argument.begins_with("--source-water-brdf-mode="): candidate_mode=clampi(int(argument.trim_prefix("--source-water-brdf-mode=")),0,3)
			water_brdf=load("res://source_water_brdf_candidate/source_water_brdf_adapter.gd").new()
			water_brdf.restore_on_exit_tree=false
			add_child(water_brdf)
			report["water_brdf"]=water_brdf.install(scene,{"mode":candidate_mode})
			if report.water_brdf.has("error"):
				water_brdf.queue_free();water_brdf=null
	if enable_atmosphere:
		# Last water-shader owner: transparent sky and all earlier adapters are installed.
		vertex_atmosphere=load(get_script().resource_path.get_base_dir().path_join("../source_vertex_atmosphere_candidate/source_vertex_atmosphere_adapter.gd")).new()
		vertex_atmosphere.restore_on_exit_tree=false
		add_child(vertex_atmosphere)
		var water_targets := _vertex_atmosphere_targets(scene.world,scene.slug)
		if water_targets.has("error"):
			report["vertex_atmosphere"]=water_targets
		else:
			report["vertex_atmosphere"]=vertex_atmosphere.install(water_targets.materials,
				"res://source_atmosphere_candidate/"+scene.slug+"-atmosphere.json",
				{"camera":scene.camera,"source_map":scene.slug,"native_evidence":"youxian-frame1987-v4-water-ocean"})
		if report.vertex_atmosphere.has("error"):
			# No partial shader mutations are committed on install failure. Retain HeightFog.
			report["vertex_atmosphere_fallback"]=str(report.vertex_atmosphere.error)
			if is_instance_valid(water_brdf):
				report["water_brdf_rollback"]=water_brdf.restore()
				if report.water_brdf_rollback.errors.is_empty():
					water_brdf.queue_free();water_brdf=null
		else:
			report["vertex_atmosphere_enabled"]=vertex_atmosphere.set_enabled(true,true)
	scene.house_driver.house_state_changed.connect(_on_house_state)
	_on_house_state(scene.house_driver.is_in_house)
	if is_instance_valid(water_brdf):
		var brdf_runtime: Dictionary=water_brdf.refresh_runtime_policy()
		print("SOURCE_WATER_BRDF_READY ",JSON.stringify({"map":scene.slug,"effective_mode":brdf_runtime.effective_mode,"reason":brdf_runtime.reason}))
	report.status = "installed"
	print("SOURCE_RENDERER_READY ", JSON.stringify({"map":scene.slug,"sh_materials":report.sh.get("bound",0),"fog_materials":report.height_fog.get("bound",0),"cone_materials":report.local_cones.get("bound",0),"distortion":enable_distortion}))
	return report

static func resolve_source_vignette(volumes: Variant) -> Dictionary:
	# Cooked records omit inherited defaults. Only these two audited native
	# classes inherit enabled=true and BlendWeight=1 from APostProcessVolume.
	# Shipping EXE: base ctor 0x1433017e0; JH ctor 0x140f6d6c0 preserves both.
	var result := {"status":"unsupported", "policy":"single_enabled_unbound_full_weight",
		"intensity":0.0, "source_value":null, "reason":"", "defaulted_fields":[]}
	if not volumes is Array:
		result.reason = "PostProcess metadata is not an Array"
		return result
	if volumes.size() != 1:
		result.reason = "Expected exactly one PostProcess volume; blending is not implemented"
		return result
	if not volumes[0] is Dictionary:
		result.reason = "PostProcess volume is not a Dictionary"
		return result
	var volume: Dictionary = volumes[0]
	result["volume"] = volume.get("name", "")
	var native_class: Variant = volume.get("class", "")
	if native_class not in ["/Script/JH.JHPostProcessVolume", "/Script/Engine.PostProcessVolume"]:
		result.reason = "PostProcess class defaults have not been audited"
		return result
	var properties: Variant = volume.get("properties")
	if not properties is Dictionary:
		result.reason = "PostProcess properties are missing or malformed"
		return result
	var settings: Variant = properties.get("Settings")
	if not settings is Dictionary:
		result.reason = "PostProcess Settings are missing or malformed"
		return result
	var value: Variant = settings.get("VignetteIntensity")
	result.source_value = str(value) if value is float and not is_finite(value) else value
	var enabled: Variant = properties.get("bEnabled", true)
	if not properties.has("bEnabled"): result.defaulted_fields.append("bEnabled")
	if not enabled is bool or not enabled:
		result.reason = "PostProcess volume is disabled or bEnabled is malformed"
		return result
	var unbound: Variant = properties.get("bUnbound")
	if not unbound is bool or not unbound:
		result.reason = "bUnbound must be explicitly true; bounded-volume blending is not implemented"
		return result
	var weight: Variant = properties.get("BlendWeight", 1.0)
	if not properties.has("BlendWeight"): result.defaulted_fields.append("BlendWeight")
	if not (weight is int or weight is float) or not is_finite(float(weight)) or float(weight) != 1.0:
		result.reason = "Only a finite full BlendWeight of 1 is supported"
		return result
	var override: Variant = settings.get("bOverride_VignetteIntensity")
	if not override is bool or not override:
		result.reason = "VignetteIntensity override is missing, disabled or malformed"
		return result
	if not (value is int or value is float) or not is_finite(float(value)) or float(value) < 0.0 or float(value) > 1.0:
		result.reason = "VignetteIntensity must be a finite number in [0,1]"
		return result
	result.status = "applied"
	result.intensity = float(value)
	result.reason = ""
	result["defaults_evidence"] = "Shipping base ctor 0x1433017e0 and JH ctor 0x140f6d6c0"
	return result

func _on_house_state(inside: bool) -> void:
	if is_instance_valid(vertex_atmosphere) and not vertex_atmosphere.report.is_empty():
		report["vertex_atmosphere_sun"]=vertex_atmosphere.set_source_sun_intensity(3.0 if inside else vertex_atmosphere.source_sun_intensity())
	film.set_source_indoor(inside)
	bloom.set_source_indoor(inside)
	if character != null and character.material != null:
		character.material.set_shader_parameter("source_lf_sun_enabled", not inside)
	if ambient != null: ambient.set_sun_enabled(not inside)
	if birds != null: birds.set_sun_enabled(not inside)
	if leaf != null: leaf.set_sun_enabled(not inside)

func _find_lightfunction_material(node: Node) -> ShaderMaterial:
	var materials: Array[Material] = []
	if node is GeometryInstance3D and node.material_override != null:
		materials.append(node.material_override)
	elif node is MeshInstance3D and node.mesh != null:
		for i in node.mesh.get_surface_count(): materials.append(node.get_active_material(i))
	elif node is MultiMeshInstance3D and node.multimesh != null and node.multimesh.mesh != null:
		for i in node.multimesh.mesh.get_surface_count(): materials.append(node.multimesh.mesh.surface_get_material(i))
	for material in materials:
		if material is ShaderMaterial:
			var count: Variant = material.get_shader_parameter("source_lf_count")
			if count is int and count > 0: return material
	for child in node.get_children():
		var found := _find_lightfunction_material(child)
		if found != null: return found
	return null

func shutdown() -> Dictionary:
	if _saved.is_empty(): return {"status":"already_stopped"}
	# A later water owner must unwind before even house state/signals change.
	if is_instance_valid(vertex_atmosphere):
		var owner_errors: Array=vertex_atmosphere._owner_errors(true)
		if not owner_errors.is_empty(): return {"status":"restore_blocked","vertex_atmosphere":{"restored":0,"errors":owner_errors}}
	elif is_instance_valid(water_brdf) and not water_brdf.owns_top_shader():
		return {"status":"restore_blocked","water_brdf":{"errors":["Later shader owner must restore first"]}}
	# Flush the house's cached exterior state before restoring the renderer baseline.
	if is_instance_valid(_scene) and is_instance_valid(_scene.house_driver):
		_scene.house_driver.reset_outdoors()
		if _scene.house_driver.house_state_changed.is_connected(_on_house_state):
			_scene.house_driver.house_state_changed.disconnect(_on_house_state)
	var restored := {"status":"restored"}
	if is_instance_valid(vertex_atmosphere):
		restored["vertex_atmosphere"]=vertex_atmosphere.restore()
		if not restored.vertex_atmosphere.errors.is_empty():
			restored.status="restore_blocked"
			return restored
	if is_instance_valid(water_brdf):
		restored["water_brdf"]=water_brdf.restore()
		if not restored.water_brdf.errors.is_empty():
			restored.status="restore_blocked"
			return restored
	if is_instance_valid(separate_translucency): restored["separate_translucency"] = separate_translucency.restore()
	if is_instance_valid(depth_of_field): restored["depth_of_field"] = depth_of_field.restore()
	if is_instance_valid(atmosphere): restored["atmosphere"] = atmosphere.restore()
	if is_instance_valid(reflection): restored["reflection"] = reflection.restore()
	if is_instance_valid(transparent_sky): restored["transparent_sky"] = transparent_sky.restore()
	if local_cones != null: restored["local_cones"] = local_cones.restore()
	if is_instance_valid(height_fog): restored["height_fog"] = height_fog.restore()
	if local_lights != null: local_lights.restore()
	if is_instance_valid(sh): restored["sh"] = sh.restore()
	if leaf != null: restored["leaf"] = leaf.restore()
	if birds != null: restored["birds"] = birds.restore()
	if ambient != null: restored["ambient"] = ambient.restore()
	if character != null: character.restore()
	if is_instance_valid(_scene) and is_instance_valid(_scene.camera):
		_scene.camera.compositor = _saved.compositor
	if is_instance_valid(_scene) and is_instance_valid(_scene.environment_driver):
		_scene.environment_driver.sun_energy_per_source_unit = _saved.sun_unit
	if is_instance_valid(_sun): _sun.light_energy = _saved.sun_energy
	if is_instance_valid(_viewport):
		_viewport.msaa_3d=_saved.msaa
		_viewport.screen_space_aa=_saved.screen_aa
		_viewport.use_taa=_saved.taa
		_viewport.texture_mipmap_bias=_saved.mipmap_bias
	if _environment != null:
		_environment.tonemap_mode = _saved.tonemap
		_environment.tonemap_exposure = _saved.exposure
		_environment.glow_enabled = _saved.glow
	if is_instance_valid(water_binding):
		water_binding.shutdown()
	if is_instance_valid(splash_binding):
		splash_binding.set_process(false)
		splash_binding.effect = null
	_compositor = null
	distortion = null
	bloom = null
	film = null
	vertex_atmosphere = null
	water_brdf = null
	separate_translucency = null
	reflection = null
	transparent_sky = null
	local_cones = null
	local_lights = null
	character = null
	ambient = null
	birds = null
	leaf = null
	_saved.clear()
	return restored

func _vertex_atmosphere_targets(world: Node, slug: String) -> Dictionary:
	if slug not in ["wuming","youxian"]: return {"error":"Unaudited source map"}
	var source_shaders := {
		"res://shaders/original_water_approx.gdshader":"8a3910a8c3555298e3bb7defb6ae2f270868b5b5678b2c47fe447de4706f1aa0",
		"res://shaders/original_ocean_approx.gdshader":"27dd125524621e579362826abda384a8383abe6c3820920497079fcafb49170b"}
	for path in source_shaders:
		var source_bytes := FileAccess.get_file_as_bytes(path)
		var source_text := source_bytes.get_string_from_utf8()
		if source_text.to_utf8_buffer()!=source_bytes: return {"error":"Recovered water shader changed; review vertex-atmosphere policy"}
		var source_code := source_text.replace("\r\n","\n")
		if source_code.contains("\r") or source_code.sha256_text()!=source_shaders[path]: return {"error":"Recovered water shader changed; review vertex-atmosphere policy"}
	var materials: Array=[]
	var seen: Dictionary={}
	var counts := {"Water":0,"Ocean":0}
	for draw in world.find_children("*","MeshInstance3D",true,false):
		if draw.mesh==null: continue
		var families: Dictionary={}
		for surface in draw.mesh.get_surface_count():
			var material: Material=draw.material_override if draw.material_override!=null else draw.get_active_material(surface)
			if not material is ShaderMaterial or material.shader==null: continue
			var code: String=material.shader.code
			var family := ""
			if code.begins_with("// Water_Material math recovered from original DXBC"): family="Water"
			if code.begins_with("// Material expressions recovered from original M_Ocean DXBC"): family="Ocean"
			if family.is_empty(): continue
			families[family]=true
			if not seen.has(material.get_instance_id()):
				seen[material.get_instance_id()]=true
				materials.append(material)
		for family in families: counts[family]+=1
	if counts.Water!=1 or counts.Ocean!=(81 if slug=="wuming" else 14):
		return {"error":"Water draw inventory differs from audited source maps","counts":counts}
	return {"materials":materials,"counts":counts}

func _exit_tree() -> void:
	shutdown()
