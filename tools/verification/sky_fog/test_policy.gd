extends SceneTree
## Pure classification checks against current production sky and injector.
const POLICY=preload("res://source_atmosphere_candidate/source_sky_height_fog_policy.gd")
var errors: Array[String]=[]
var cases: Array=[]

func _initialize() -> void:
	call_deferred("run")

func record(label: String, environment: Environment, supported: bool, flag: bool=false) -> void:
	var result: Dictionary=POLICY.resolve(environment)
	if (result.get("status","")=="applied")!=supported: errors.append(label+": support differs")
	if supported and result.get("sky_input_has_height_fog")!=flag: errors.append(label+": flag differs")
	if not supported and result.has("sky_input_has_height_fog"): errors.append(label+": unknown input guessed a flag")
	cases.append({"name":label,"result":result,"expected_supported":supported,"expected_flag":flag if supported else null})

func sky(code: String) -> Environment:
	var shader := Shader.new()
	shader.code=code
	var material := ShaderMaterial.new()
	material.shader=shader
	var resource := Sky.new()
	resource.sky_material=material
	var environment := Environment.new()
	environment.sky=resource
	environment.background_mode=Environment.BG_SKY
	return environment

func run() -> void:
	var destination := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--test-report="): destination=arg.trim_prefix("--test-report=")
	if destination.is_empty(): push_error("Expected --test-report=<writable.json>"); quit(2); return
	var known := FileAccess.get_file_as_string("res://source_reflection_candidate/source_reflection_sky.gdshader")
	var source := FileAccess.get_file_as_string("res://shaders/original_source_sky.gdshader")
	if known.is_empty() or source.is_empty(): errors.append("Missing production shaders")
	record("null",null,false)
	var clear := Environment.new()
	clear.background_mode=Environment.BG_COLOR
	clear.background_color=Color.BLACK
	record("black-clear",clear,true,false)
	clear.background_color=Color(0.2,0.3,0.4,1)
	record("nonblack-clear",clear,true,false)
	clear.fog_enabled=true
	record("clear-with-builtin-fog",clear,false)
	clear.fog_enabled=false
	clear.volumetric_fog_enabled=true
	record("clear-with-volumetric-fog",clear,false)
	record("audited-reflection",sky(known),true,false)
	record("comments-and-whitespace",sky("// comment\n"+known.replace("void sky()","void  sky ( )")),true,false)
	var actual := sky(source)
	var original_shader: Shader=actual.sky.sky_material.shader
	var adapter: Node=load("res://source_lighting_candidate/source_height_fog_adapter.gd").new()
	var empty_world := Node3D.new()
	var installed: Dictionary=adapter.install(empty_world,actual,"res://source_lighting_candidate/wuming-height-fog.json",{})
	if not installed.get("sky_bound",false): errors.append("Actual height adapter did not bind sky")
	record("actual-production-height-injection",actual,true,true)
	var injected: String=actual.sky.sky_material.shader.code
	var mutated := injected.replace("source_height_fog_to_godot(source_hf_sky_result,false)","source_height_fog_to_godot(source_hf_sky_result,true)")
	if mutated==injected: errors.append("Height mutation did not change input")
	record("altered-height-shader",sky(mutated),false)
	adapter.restore()
	if actual.sky.sky_material.shader!=original_shader: errors.append("Height adapter did not restore shader")
	empty_world.free()
	adapter.free()
	record("unknown-simple",sky("shader_type sky; void sky(){ COLOR=vec3(0.3); }"),false)
	record("unknown-fog",sky("shader_type sky; void sky(){ COLOR=vec3(0.3); FOG=vec4(0.2); }"),false)
	mutated=known.replace("COLOR = texture(source_open_sky,ue_direction).rgb;","COLOR = texture(source_open_sky,ue_direction).rgb * 2.0;")
	if mutated==known: errors.append("Reflection mutation did not change input")
	record("altered-reflection",sky(mutated),false)
	var missing := Environment.new()
	missing.background_mode=Environment.BG_SKY
	record("missing-sky",missing,false)
	missing.background_mode=Environment.BG_CANVAS
	record("canvas-background",missing,false)
	var fogged := sky(known)
	fogged.fog_enabled=true
	record("reflection-plus-builtin-fog",fogged,false)
	var result := {"cases":cases,"errors":errors,"passed":errors.is_empty(),"scope":"CPU classification using current production inputs and actual height-fog injection/restore; no GPU or art equivalence"}
	var file := FileAccess.open(destination,FileAccess.WRITE)
	if file==null: push_error("Cannot write report"); quit(2); return
	file.store_string(JSON.stringify(result,"\t"))
	file.close()
	print("SKY_FOG_POLICY_TEST ",JSON.stringify({"cases":cases.size(),"passed":result.passed,"errors":errors}))
	quit(0 if result.passed else 1)
