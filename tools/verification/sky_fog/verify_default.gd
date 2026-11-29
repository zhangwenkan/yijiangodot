extends "res://scripts/verify_source_reflection_house.gd"
## Actual deployed default stack. Uses real set_inside; does not walk a doorway.
var _source_paths: Array[String]=[
    "res://scripts/worlds.gd","res://scripts/original_environment.gd","res://scripts/original_source_renderer.gd",
    "res://scripts/original_house.gd","res://scripts/verify_source_reflection_house.gd",
    "res://source_atmosphere_candidate/source_sky_height_fog_policy.gd",
    "res://source_atmosphere_candidate/source_atmosphere_adapter.gd",
    "res://source_atmosphere_candidate/source_atmosphere_effect.gd",
    "res://source_atmosphere_candidate/source_atmosphere_compute.glsl.txt",
    "res://source_reflection_candidate/source_reflection_adapter.gd",
    "res://source_reflection_candidate/source_reflection_sky.gdshader",
    "res://sh9_candidate/source_sh9_adapter.gd",
    "res://source_transparent_sky_candidate/source_transparent_sky_adapter.gd",
    "res://sky_capture_candidate/capture_source_sky.gd",
    "res://native_film_candidate/original_native_film.gd",
    "res://source_vertex_atmosphere_candidate/source_vertex_atmosphere_adapter.gd",
    "res://source_vertex_atmosphere_candidate/source_vertex_atmosphere.gdshaderinc"
]

func _initialize() -> void:
    for arg: String in OS.get_cmdline_user_args():
        if arg.begins_with("--production-sky-out="): out=arg.trim_prefix("--production-sky-out=")
    call_deferred("run")

func check(condition: bool,message: String) -> void:
    if not condition: report.failures.append(message)

func save_report() -> void:
    var file := FileAccess.open(out.path_join("production-sky-default-report.json"),FileAccess.WRITE)
    if file==null: push_error("Cannot save production default report"); return
    file.store_string(JSON.stringify(report,"\t"))
    file.close()

func source_hashes() -> Dictionary:
    var paths: Array[String]=_source_paths.duplicate()
    paths.append(get_script().resource_path)
    for slug: String in ["wuming","youxian"]:
        paths.append("res://source_reflection_candidate/"+slug+"-source-scene-capture.res")
        paths.append("res://sh9_candidate/"+slug+"-source-sh9.json")
        paths.append("res://source_atmosphere_candidate/"+slug+"-atmosphere.json")
        paths.append("res://source_lighting_candidate/"+slug+"-height-fog.json")
    var hashes := {}
    for path: String in paths:
        var digest := FileAccess.get_sha256(path)
        check(digest.length()==64,"Missing source hash: "+path)
        hashes[path]=digest
    return hashes

func _pipeline(compositor: Compositor) -> Array:
    var rows: Array=[]
    if compositor==null: return rows
    for effect: CompositorEffect in compositor.compositor_effects:
        rows.append({"id":effect.get_instance_id(),"script":effect.get_script().resource_path if effect.get_script()!=null else "","enabled":effect.enabled,"callback":effect.effect_callback_type})
    return rows

func _collect_failures(value: Variant,context: String) -> void:
    if value is Dictionary:
        if value.has("errors"): check(value.errors.is_empty(),context+": "+str(value.errors))
        if value.has("error"): check(str(value.error).is_empty(),context+": "+str(value.error))
        if value.has("status"): check(str(value.status) not in ["error","failed","conflict","deferred","unsupported"],context+": "+str(value.status))
        for key in value: _collect_failures(value[key],context+"/"+str(key))
    elif value is Array:
        for item in value: _collect_failures(item,context)

func _cache_materials(cache: Dictionary,inside: bool) -> Dictionary:
    var errors: Array[String]=[]
    var expected := PackedVector3Array()
    for coefficients: Array in cache.get("e_over_pi_coefficients",[]):
        if coefficients.size()==3: expected.append(Vector3(float(coefficients[0]),float(coefficients[1]),float(coefficients[2])))
    var gain_array: Array=cache.get("source_skylight_linear_gain",[])
    if expected.size()!=9 or gain_array.size()!=3: return {"errors":["Malformed production SH9 cache"]}
    var gain := Vector3(float(gain_array[0]),float(gain_array[1]),float(gain_array[2]))
    var counts := {"opaque":0,"transparent":0}
    for family: String in counts:
        var saved: Array=scene.source_renderer.sh._saved if family=="opaque" else scene.source_renderer.transparent_sky._saved
        for state: Dictionary in saved:
            var material: ShaderMaterial=state.object if family=="opaque" else state.material
            if not is_instance_valid(material): errors.append(family+" material missing"); continue
            counts[family]+=1
            if material.get_shader_parameter("source_sh9_coefficients")!=expected: errors.append(family+" cache coefficients differ")
            if material.get_shader_parameter("source_sh9_linear_gain")!=gain: errors.append(family+" cache gain differs")
            if material.get_shader_parameter("source_sh9_enabled")!=not inside: errors.append(family+" SH house enable differs")
    if counts.opaque<1 or counts.transparent<1: errors.append("Expected opaque and transparent SH bindings")
    var reflection: Node=scene.source_renderer.reflection
    var material: ShaderMaterial=reflection._candidate_sky.sky_material
    var cube: Cubemap=material.get_shader_parameter("source_scene_capture")
    var cube_path := "res://source_reflection_candidate/"+str(scene.slug)+"-source-scene-capture.res"
    if cube==null or cube!=load(cube_path): errors.append("Default reflection does not bind current map cube")
    if material.get_shader_parameter("source_skylight_linear_gain")!=gain: errors.append("Reflection and SH gain differ")
    if reflection.report.get("shared_capture_manifest_sha256","")!=cache.get("capture_manifest_sha256",""): errors.append("Reflection and SH cache provenance differ")
    return {"errors":errors,"counts":counts,"capture_manifest_sha256":cache.get("capture_manifest_sha256",""),"cube_path":cube_path,"cube_sha256":FileAccess.get_sha256(cube_path),"gain":var_to_str(gain),"coefficients":var_to_str(expected)}

func _check_default(adapter: Node,inside: bool,cache: Dictionary,pipeline: Array) -> Dictionary:
    var result := super._check_phase(adapter,inside)
    var errors: Array=result.errors
    var renderer: Node=scene.source_renderer
    var environment: Environment=renderer._environment
    var policy: Dictionary=load("res://source_atmosphere_candidate/source_sky_height_fog_policy.gd").resolve(environment)
    var installed_policy: Dictionary=renderer.report.get("sky_height_fog_policy",{})
    var effect: CompositorEffect=renderer.atmosphere.effect
    var effect_report: Dictionary=effect.get("report")
    if environment.background_mode!=Environment.BG_COLOR or environment.background_color!=Color.BLACK: errors.append("Default visible background is not BG_COLOR black")
    if policy.get("status","")!="applied" or policy.get("sky_input_has_height_fog",true)!=false: errors.append("Actual environment does not resolve clear sky false")
    if installed_policy.get("status","")!="applied" or installed_policy.get("sky_input_has_height_fog",true)!=false: errors.append("Renderer did not record applied false sky policy")
    if effect.get("_sky_input_has_height_fog")!=false or effect_report.get("sky_input_has_height_fog",true)!=false: errors.append("Production atmosphere does not use false sky-input flag")
    if effect_report.get("sky_input_policy",{})!=installed_policy: errors.append("Renderer policy did not reach atmosphere configure")
    if effect_report.get("status","")!="ready" or int(effect_report.get("frames",0))<1: errors.append("Production atmosphere did not render successfully")
    var source_intensity: float=3.0 if inside else 30.0
    var expected_scale: float=source_intensity/maxf(float(effect.get("_policy").get("sun_intensity",30.0)),0.000001)
    if float(effect.get("_sun_scale"))!=expected_scale: errors.append("Atmosphere house sun scale differs")
    if _pipeline(scene.camera.compositor)!=pipeline: errors.append("Default compositor/order/enabled changed during house transitions")
    if adapter.report.get("fallback_cube_binding_preserved",false)!=true: errors.append("Fallback cube binding missing")
    if adapter.report.get("visible_background_mode",-1)!=Environment.BG_COLOR or adapter.report.get("fallback_cube_visible",true)!=false: errors.append("Reflection background report is inconsistent")
    var vignette: float=renderer.film.get("_vignette_intensity")
    if absf(vignette-0.6499999761581421)>0.0000001: errors.append("Source vignette default changed")
    if bool(renderer.film.get("_inside"))!=inside: errors.append("Film house signal mismatch")
    var cache_check := _cache_materials(cache,inside)
    errors.append_array(cache_check.errors)
    result.merge({"errors":errors,"actual_sky_policy":policy,"installed_sky_policy":installed_policy,
        "background_mode":environment.background_mode,"background_color":var_to_str(environment.background_color),
        "atmosphere":effect_report.duplicate(true),"atmosphere_enabled":effect.enabled,"sun_scale":effect.get("_sun_scale"),
        "vignette":vignette,"film_inside":renderer.film.get("_inside"),"cache":cache_check,"pipeline":_pipeline(scene.camera.compositor)},true)
    return result

func run() -> void:
    if out.is_empty() or DirAccess.dir_exists_absolute(out): push_error("Use fresh --production-sky-out directory"); quit(2); return
    if DirAccess.make_dir_recursive_absolute(out)!=OK: quit(2); return
    report={"schema":"production_sky_default_v1","maps":[],"failures":[],"scope":"Actual deployed default wuming -> youxian -> wuming reload, real house.set_inside signals and shutdown from inside; no doorway-walk, image-equivalence or art-fidelity claim"}
    report.backend={"driver":RenderingServer.get_current_rendering_driver_name(),"method":RenderingServer.get_current_rendering_method()}
    check(report.backend.method=="forward_plus","Requires actual Forward+ runtime; headless is parse-only")
    report.source_before_sha256=source_hashes()
    if not report.failures.is_empty(): save_report(); quit(2); return
    root.size=Vector2i(1280,720)
    scene=load("res://worlds.tscn").instantiate()
    scene.hide_ui=true
    root.add_child(scene)
    while scene.loading or not is_instance_valid(scene.source_renderer) or not is_instance_valid(scene.house_driver): await process_frame
    check(scene.slug=="wuming","Start with --map=wuming for actual default-reload sequence")
    var sequence := ["wuming","youxian","wuming"]
    for index in sequence.size():
        var slug: String=sequence[index]
        if index>0: await scene._load_world(slug)
        scene.tour_finished=true
        scene.player.input_enabled=false
        scene.player.set_review_motion(Vector2.ZERO)
        await settle(32)
        check(scene.slug==slug,"Reload selected wrong map")
        var renderer: Node=scene.source_renderer
        check(renderer.report.get("status","")=="installed",slug+": default renderer not installed")
        if not is_instance_valid(renderer.reflection) or not is_instance_valid(renderer.atmosphere) or renderer.atmosphere.effect==null:
            check(false,slug+": required default adapters missing")
            report.maps.append({"map":slug,"sequence":index,"renderer":renderer.report})
            save_report()
            continue
        var adapter: Node=renderer.reflection
        var environment: Environment=renderer._environment
        var saved: Dictionary=adapter._saved.duplicate()
        var renderer_saved: Dictionary=renderer._saved.duplicate()
        var probe_states: Array=adapter._probes.duplicate()
        var atmosphere_owner: Node=renderer.atmosphere
        var atmosphere_effect: CompositorEffect=atmosphere_owner.effect
        var previous_process: int=scene.process_mode
        var previous_time := Engine.time_scale
        scene.process_mode=Node.PROCESS_MODE_DISABLED
        Engine.time_scale=0.0
        var pipeline := _pipeline(scene.camera.compositor)
        var cache: Dictionary=JSON.parse_string(FileAccess.get_file_as_string("res://sh9_candidate/"+slug+"-source-sh9.json"))
        var entry := {"map":slug,"sequence":index,"reload":index==2,"renderer_id":renderer.get_instance_id(),"phases":[],"pipeline":pipeline,"default_initial_house_state":scene.house_driver.is_in_house}
        check(not scene.house_driver.is_in_house,slug+": startup should be outdoors")
        for phase: Dictionary in [{"name":"outdoor-initial","inside":false},{"name":"indoor-1","inside":true},{"name":"outdoor-1","inside":false},{"name":"indoor-2","inside":true},{"name":"outdoor-2","inside":false}]:
            scene.house_driver.set_inside(phase.inside)
            await settle(16)
            var result := _check_default(adapter,phase.inside,cache,pipeline)
            result.name=phase.name
            entry.phases.append(result)
            check(result.errors.is_empty(),str(index)+" "+slug+" "+phase.name+": "+str(result.errors))
            var filename: String=str(index)+"-"+slug+"-"+phase.name+".png"
            var image: Image=root.get_texture().get_image()
            check(image.save_png(out.path_join(filename))==OK,"PNG save failed "+filename)
            result.png={"file":filename,"sha256":FileAccess.get_sha256(out.path_join(filename)),"width":image.get_width(),"height":image.get_height()}
        scene.house_driver.set_inside(true)
        await settle(16)
        entry.shutdown_from_indoor=renderer.shutdown()
        _collect_failures(entry.shutdown_from_indoor,str(index)+" "+slug+" shutdown")
        var errors: Array[String]=[]
        if entry.shutdown_from_indoor.get("status","")!="restored": errors.append("Renderer did not return restored")
        if scene.house_driver.is_in_house or not scene.environment_driver._house_lighting_cache.is_empty(): errors.append("House/cache not reset during shutdown")
        if not adapter._saved.is_empty() or not renderer._saved.is_empty(): errors.append("Renderer/reflection saved state survived shutdown")
        if atmosphere_owner.effect!=null or atmosphere_owner._target!=null or atmosphere_owner._house!=null or atmosphere_effect.enabled: errors.append("Atmosphere owner/effect not released")
        if scene.camera.compositor!=renderer_saved.compositor: errors.append("Original camera compositor not restored")
        if environment.sky!=saved.sky or environment.ambient_light_energy!=saved.energy or environment.reflected_light_source!=saved.reflection_source: errors.append("Saved reflection environment not restored")
        if environment.background_mode!=Environment.BG_COLOR or environment.background_color!=Color.BLACK: errors.append("Default clear background changed during shutdown")
        for state: Dictionary in probe_states:
            if not is_instance_valid(state.probe) or state.probe.visible!=state.visible: errors.append("Adaptation probe visibility not restored")
        entry.shutdown_assertions={"errors":errors,"house_outdoors":not scene.house_driver.is_in_house,"camera_compositor_restored":scene.camera.compositor==renderer_saved.compositor,"atmosphere_disabled":not atmosphere_effect.enabled}
        check(errors.is_empty(),str(index)+" "+slug+" teardown: "+str(errors))
        scene.process_mode=previous_process
        Engine.time_scale=previous_time
        check(scene.process_mode==previous_process and Engine.time_scale==previous_time,"Controller restoration failed")
        report.maps.append(entry)
        save_report()
    report.source_after_sha256=source_hashes()
    check(report.source_before_sha256==report.source_after_sha256,"Production source/cache changed during verification")
    check(report.maps.size()==3,"Default reload sequence incomplete")
    report.passed=report.failures.is_empty()
    save_report()
    print("PRODUCTION_SKY_DEFAULT ",JSON.stringify({"maps":report.maps.size(),"passed":report.passed,"failures":report.failures}))
    scene.queue_free()
    await settle(8)
    quit(0 if report.passed else 1)
