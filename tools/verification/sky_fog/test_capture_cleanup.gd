extends SceneTree
## CPU-only: exercise the production cleanup method without constructing READER.
var failures: Array[String]=[]
var cases: Array=[]

func _initialize() -> void:
    call_deferred("run")

func check(condition: bool,message: String) -> void:
    if not condition: failures.append(message)

func test_cleanup(parented: bool) -> void:
    var capture: Node=load("res://sky_capture_candidate/capture_source_sky.gd").new()
    root.add_child(capture)
    var target := Node3D.new()
    root.add_child(target)
    target.visible=false
    target.set_process(false)
    target.set_physics_process(false)
    var viewport := SubViewport.new()
    viewport.render_target_update_mode=SubViewport.UPDATE_DISABLED
    capture.add_child(viewport)
    var camera := Camera3D.new()
    camera.environment=Environment.new()
    camera.attributes=CameraAttributesPractical.new()
    if parented: viewport.add_child(camera)
    var camera_id := camera.get_instance_id()
    var viewport_id := viewport.get_instance_id()
    capture.set("_viewport",viewport)
    capture.set("_camera",camera)
    capture.get("_saved").append_array([
        {"object":target,"property":&"visible","value":true},
        {"object":target,"method":"set_process","value":true},
        {"object":target,"method":"set_physics_process","value":true}
    ])
    capture.set("_saved_time_scale",0.75)
    capture.set("_time_frozen",true)
    Engine.time_scale=0.0
    capture.call("_cleanup")
    var label := "parented-success-path" if parented else "unparented-policy-configure-failure"
    var immediate_camera_valid := is_instance_id_valid(camera_id)
    if parented:
        check(immediate_camera_valid,label+": parented camera freed outside viewport ownership")
    else:
        check(not immediate_camera_valid,label+": detached camera leaked")
    check(viewport.is_queued_for_deletion(),label+": viewport not queued for deletion")
    check(capture.get("_camera")==null and capture.get("_viewport")==null and capture.get("_reader")==null,label+": cleanup retained capture pointers")
    check(target.visible and target.is_processing() and target.is_physics_processing(),label+": scene flags were not restored")
    check(Engine.time_scale==0.75 and capture.get("_time_frozen")==false,label+": time state not restored")
    var detail: Dictionary=capture.get("report")
    check(detail.get("restored_scene_state",false) and detail.get("time_scale_restored",false),label+": report does not confirm restoration")
    check(detail.get("restoration",{}).get("errors",["missing"]).is_empty(),label+": restoration contains errors")
    check(capture.get("_saved").is_empty(),label+": saved mutation entries remain")
    await process_frame
    await process_frame
    check(not is_instance_id_valid(camera_id),label+": camera survived queue flush")
    check(not is_instance_id_valid(viewport_id),label+": viewport survived queue flush")
    cases.append({"name":label,"camera_valid_immediately":immediate_camera_valid,"camera_released_after_flush":not is_instance_id_valid(camera_id),"viewport_released_after_flush":not is_instance_id_valid(viewport_id),"restoration":detail.duplicate(true)})
    capture.free()
    target.free()

func run() -> void:
    var original_time := Engine.time_scale
    await test_cleanup(false)
    await test_cleanup(true)
    Engine.time_scale=original_time
    var source_path := "res://sky_capture_candidate/capture_source_sky.gd"
    var result := {"schema":"capture_cleanup_cpu_v1","source_sha256":FileAccess.get_sha256(source_path),"driver":RenderingServer.get_current_rendering_driver_name(),"method":RenderingServer.get_current_rendering_method(),"cases":cases,"errors":failures,"passed":failures.is_empty(),"scope":"Production _cleanup with simulated detached/parented Camera3D and viewport; no READER construction, capture() call, shader dispatch or GPU run; actual unknown-sky Forward+ rejection remains a separate runtime test"}
    var destination := ""
    for arg in OS.get_cmdline_user_args():
        if arg.begins_with("--test-report="): destination=arg.trim_prefix("--test-report=")
    if destination.is_empty(): push_error("Expected --test-report=<writable.json>"); quit(2); return
    var file := FileAccess.open(destination,FileAccess.WRITE)
    file.store_string(JSON.stringify(result,"\t"))
    file.close()
    print("CAPTURE_CLEANUP_CPU ",JSON.stringify({"cases":cases.size(),"passed":result.passed,"errors":failures}))
    quit(0 if result.passed else 1)
