extends SceneTree
## Read-only defaults probe. Creates an empty SubViewport; never sets its cap.
## Root must run with the same Godot executable and project as the capture.
var out := ""

func _initialize() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--viewport-cap-out="): out=argument.trim_prefix("--viewport-cap-out=")
	call_deferred("run")

func run() -> void:
	if out.is_empty() or not out.is_absolute_path() or FileAccess.file_exists(out):
		push_error("Requires fresh absolute --viewport-cap-out=<json>");quit(2);return
	var report := {"schema":"default_viewport_anisotropy_cap_probe_v1",
		"engine":Engine.get_version_info(),"executable":OS.get_executable_path(),
		"executable_sha256":FileAccess.get_sha256(OS.get_executable_path()),
		"project_sha256":FileAccess.get_sha256("res://project.godot"),
		"script_sha256":FileAccess.get_sha256(get_script().resource_path),
		"backend":{"driver":RenderingServer.get_current_rendering_driver_name(),"method":RenderingServer.get_current_rendering_method()},
		"project_cap":ProjectSettings.get_setting_with_override("rendering/textures/default_filters/anisotropic_filtering_level"),
		"root_cap":root.anisotropic_filtering_level,"enum8":Viewport.ANISOTROPY_8X,
		"cap_setters_called":false,"scope":"Constructor/property defaults only. No scene, camera, mesh, material, shader dispatch, capture, or GPU descriptor inspected."}
	var viewport := ClassDB.instantiate("SubViewport") as SubViewport
	if viewport==null:
		push_error("ClassDB could not instantiate SubViewport");quit(2);return
	report["subviewport_before_tree_cap"]=viewport.anisotropic_filtering_level
	root.add_child(viewport)
	report["subviewport_in_tree_cap"]=viewport.anisotropic_filtering_level
	await process_frame
	report["subviewport_after_frame_cap"]=viewport.anisotropic_filtering_level
	root.remove_child(viewport);viewport.free()
	report["project_sha256_after"]=FileAccess.get_sha256("res://project.godot")
	report["root_cap_after"]=root.anisotropic_filtering_level
	report["all_caps_equal_project"]=report.root_cap==report.project_cap and report.subviewport_before_tree_cap==report.project_cap and report.subviewport_in_tree_cap==report.project_cap and report.subviewport_after_frame_cap==report.project_cap
	report["current_production_cap8_confirmed"]=report.all_caps_equal_project and report.project_cap==3 and report.enum8==3
	report["inputs_unchanged"]=report.project_sha256==report.project_sha256_after and report.root_cap==report.root_cap_after
	var file := FileAccess.open(out,FileAccess.WRITE)
	if file==null:
		push_error("Cannot open viewport cap probe output");quit(2);return
	file.store_string(JSON.stringify(report,"\t"));file.flush()
	var error := file.get_error();file.close()
	if error!=OK:
		push_error("Cannot save viewport cap probe output");quit(2);return
	print("VIEWPORT_CAP_PROBE ",JSON.stringify(report))
	quit(0 if report.inputs_unchanged and report.current_production_cap8_confirmed else 1)
