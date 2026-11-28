extends RefCounted
## Resolve the actual visible sky input; never infer unknown shaders from names.
## Audited canonical source fingerprints ignore comments and whitespace only.
const REFLECTION_SKY_SHA256 := "e4fcfe219e27367d8b8d66862cba0fdd49e3447c668690e914780efe23af374b"
const HEIGHT_FOG_SOURCE_SKY_SHA256 := "78051128e360b9c3ba427554c4396e56a6fea447a4f9415ef6610bf9b93157f6"

static func canonical_shader(code: String) -> String:
	var comments := RegEx.new()
	comments.compile("/\\*[\\s\\S]*?\\*/|//[^\\r\\n]*")
	var whitespace := RegEx.new()
	whitespace.compile("\\s+")
	return whitespace.sub(comments.sub(code,"",true),"",true)

static func resolve(environment: Environment) -> Dictionary:
	var result := {"status":"unsupported","policy":"actual_visible_sky_height_fog","reason":"Missing Environment"}
	if environment==null: return result
	result["background_mode"]=environment.background_mode
	result["builtin_fog_enabled"]=environment.fog_enabled
	result["builtin_volumetric_fog_enabled"]=environment.volumetric_fog_enabled
	if environment.fog_enabled or environment.volumetric_fog_enabled:
		result.reason="Built-in fog is active; composition with source height fog has not been audited"
		return result
	if environment.background_mode==Environment.BG_COLOR:
		result.status="applied"
		result.reason="Clear color has not received source shader height fog"
		result["sky_input_has_height_fog"]=false
		return result
	if environment.background_mode!=Environment.BG_SKY:
		result.reason="Only explicit BG_COLOR and audited BG_SKY inputs are supported"
		return result
	if environment.sky==null or not environment.sky.sky_material is ShaderMaterial:
		result.reason="BG_SKY requires an audited ShaderMaterial"
		return result
	var material: ShaderMaterial=environment.sky.sky_material
	if material.shader==null:
		result.reason="Sky ShaderMaterial has no shader"
		return result
	var digest := canonical_shader(material.shader.code).sha256_text()
	result["canonical_shader_sha256"]=digest
	result["shader_resource_path"]=material.shader.resource_path
	if digest==REFLECTION_SKY_SHA256:
		result.status="applied"
		result.reason="Audited reflection sky visible branch has no FOG"
		result["sky_input_has_height_fog"]=false
	elif digest==HEIGHT_FOG_SOURCE_SKY_SHA256:
		result.status="applied"
		result.reason="Audited original source sky with injected analytic source height fog"
		result["sky_input_has_height_fog"]=true
	else:
		result.reason="Unknown sky shader; refusing to assume height-fog composition"
	return result
