extends CompositorEffect
## Finite source Film LUT candidate. Output is DISPLAY-LINEAR sRGB.
## Godot following tonemap must remain LINEAR at exposure=1.
## Runtime builds distinct outdoor and indoor tables from their own source CBs.

const MODE_ANALYTIC := 0
const MODE_GENERATED_LUT := 1
const MODE_CAPTURED_OUTDOOR_LUT := 2
const LUT_SIZE := 32
const LUT_FORMAT := RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
const LUT_USAGE := RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT

var _rd: RenderingDevice
var _shader := RID()
var _pipeline := RID()
var _build_shader := RID()
var _build_pipeline := RID()
var _analytic_shader := RID()
var _analytic_pipeline := RID()
var _outdoor_constants := RID()
var _indoor_constants := RID()
var _outdoor_lut := RID()
var _indoor_lut := RID()
var _captured_lut := RID()
var _linear_sampler := RID()
var _ready := false
var _lut_ready := false
var _fallback_reason := ""
var _asset_root := ""
var _outdoor := PackedByteArray()
var _indoor := PackedByteArray()
var _lock := Mutex.new()
var _inside := false
var _last_inside := false
var _exposure_domain_scale := 1.0
var _vignette_intensity := 0.0
var _diagnostic_film_mode := MODE_GENERATED_LUT
var _status: Dictionary = {"status":"initializing", "effective_mode":-1}

func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	access_resolved_color = true
	_asset_root = get_script().resource_path.get_base_dir().path_join("")
	_outdoor = FileAccess.get_file_as_bytes(_asset_root.path_join("native-film-outdoor.bin"))
	_indoor = FileAccess.get_file_as_bytes(_asset_root.path_join("native-film-indoor.bin"))
	RenderingServer.call_on_render_thread(_initialize_compute)

func set_source_indoor(value: bool) -> void:
	_lock.lock()
	_inside = value
	_lock.unlock()

func set_diagnostic_exposure_domain_scale(value: float) -> void:
	_lock.lock()
	_exposure_domain_scale = maxf(value, 0.0) if is_finite(value) else 1.0
	_lock.unlock()

func set_source_vignette_intensity(value: float) -> void:
	_lock.lock()
	_vignette_intensity = clampf(value, 0.0, 1.0) if is_finite(value) else 0.0
	_lock.unlock()

func set_diagnostic_vignette_intensity(value: float) -> void:
	set_source_vignette_intensity(value)

func set_diagnostic_film_mode(value: int) -> void:
	if value < MODE_ANALYTIC or value > MODE_CAPTURED_OUTDOOR_LUT:
		push_error("Native Film LUT: unsupported diagnostic mode %s" % value)
		return
	_lock.lock()
	_diagnostic_film_mode = value
	_lock.unlock()

func set_diagnostic_captured_outdoor_lut(packed_rgb10: PackedByteArray) -> void:
	# Optional diagnostic data supplied by the harness, never a production asset.
	# Captured outdoor pixels are prohibited for source indoor state.
	if packed_rgb10.size() != LUT_SIZE * LUT_SIZE * LUT_SIZE * 4:
		push_error("Native Film LUT: captured packed table must be exactly 131072 bytes")
		return
	RenderingServer.call_on_render_thread(_install_captured_lut.bind(packed_rgb10.duplicate()))

func get_diagnostic_state() -> Dictionary:
	_lock.lock()
	var result := _status.duplicate(true)
	result["requested_mode"] = _diagnostic_film_mode
	result["inside"] = _inside
	result["exposure_domain_scale"] = _exposure_domain_scale
	result["vignette_intensity"] = _vignette_intensity
	_lock.unlock()
	return result

func diagnostic_lut_readback_on_render_thread(indoor: bool = false, captured: bool = false) -> PackedByteArray:
	# Diagnostic only. Caller must already be on the render thread. No implicit
	# submit/sync is allowed on the global RenderingDevice.
	if _rd == null or not _lut_ready:
		return PackedByteArray()
	var table := _captured_lut if captured else (_indoor_lut if indoor else _outdoor_lut)
	if not table.is_valid():
		return PackedByteArray()
	return _rd.texture_get_data(table, 0)

func _set_status(fields: Dictionary) -> void:
	_lock.lock()
	_status.merge(fields, true)
	_lock.unlock()

func _fail(message: String) -> void:
	_lut_ready = false
	_fallback_reason = message
	if _analytic_pipeline.is_valid() and _outdoor_constants.is_valid() and _indoor_constants.is_valid():
		_ready = true
		_set_status({"status":"analytic_fallback", "effective_mode":MODE_ANALYTIC, "reason":message})
		push_warning("Native Film LUT: " + message + "; rendering established analytic Film fallback")
	else:
		_ready = false
		_set_status({"status":"failed", "reason":message})
		push_error("Native Film LUT: " + message)

func _source_with_includes(filename: String) -> String:
	var code := FileAccess.get_file_as_string(_asset_root.path_join(filename)).replace("#[compute]", "")
	for include_name in ["native_film_core.glslinc", "native_film_color.glslinc"]:
		if not code.contains('#include "' + include_name + '"'):
			continue
		var include_text := FileAccess.get_file_as_string(_asset_root.path_join(include_name))
		if include_text.is_empty():
			return ""
		code = code.replace('#include "' + include_name + '"', include_text)
	return code

func _compile(filename: String) -> RID:
	var code := _source_with_includes(filename)
	if code.is_empty():
		_fail("Missing shader or include: " + filename)
		return RID()
	var source := RDShaderSource.new()
	source.source_compute = code
	var spirv := _rd.shader_compile_spirv_from_source(source)
	var error := spirv.get_stage_compile_error(RenderingDevice.SHADER_STAGE_COMPUTE)
	if not error.is_empty():
		_fail(filename + ": " + error)
		return RID()
	var shader := _rd.shader_create_from_spirv(spirv)
	if not shader.is_valid():
		_fail("Failed to create shader: " + filename)
	return shader

func _make_lut(data: PackedByteArray = PackedByteArray()) -> RID:
	var format := RDTextureFormat.new()
	format.texture_type = RenderingDevice.TEXTURE_TYPE_3D
	format.width = LUT_SIZE
	format.height = LUT_SIZE
	format.depth = LUT_SIZE
	format.mipmaps = 1
	format.array_layers = 1
	format.format = LUT_FORMAT
	format.usage_bits = LUT_USAGE
	var layers: Array[PackedByteArray] = []
	if not data.is_empty():
		layers.append(data)
	return _rd.texture_create(format, RDTextureView.new(), layers)

func _uniform(binding: int, type: int, ids: Array[RID]) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.uniform_type = type
	uniform.binding = binding
	for id in ids:
		uniform.add_id(id)
	return uniform

func _initialize_compute() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		_fail("Requires the RD Forward+ renderer")
		return
	if _outdoor.size() != 1072 or _indoor.size() != 1072:
		_fail("Each indoor/outdoor source CB must contain exactly 1072 bytes")
		return
	for constants_bytes in [_outdoor, _indoor]:
		if constants_bytes.decode_u32(65 * 16 + 8) != 0 or constants_bytes.decode_u32(44 * 16) != 0:
			_fail("This candidate supports source SDR output-device 0 and modern Film only")
			return
	# Establish the old Film pipeline before any optional LUT capability/build step.
	_outdoor_constants = _rd.storage_buffer_create(1072, _outdoor)
	_indoor_constants = _rd.storage_buffer_create(1072, _indoor)
	if not _outdoor_constants.is_valid() or not _indoor_constants.is_valid():
		_fail("Failed to allocate source Film constants")
		return
	_analytic_shader = _compile("original_native_film_analytic.glsl")
	if not _analytic_shader.is_valid():
		return
	_analytic_pipeline = _rd.compute_pipeline_create(_analytic_shader)
	if not _analytic_pipeline.is_valid():
		_fail("Failed to create the established analytic Film pipeline")
		return
	_ready = true
	if not _rd.texture_is_format_supported_for_usage(LUT_FORMAT, LUT_USAGE):
		_fail("RGBA32F 3D storage/sampling/readback usage is unsupported")
		return
	if not _rd.sampler_is_format_supported_for_filter(LUT_FORMAT, RenderingDevice.SAMPLER_FILTER_LINEAR):
		_fail("RGBA32F linear filtering is unsupported; no silent manual interpolation fallback")
		return
	_build_shader = _compile("original_native_film_lut_build.glsl")
	if not _build_shader.is_valid():
		return
	_shader = _compile("original_native_film.glsl")
	if not _shader.is_valid():
		return
	_build_pipeline = _rd.compute_pipeline_create(_build_shader)
	_pipeline = _rd.compute_pipeline_create(_shader)
	_outdoor_lut = _make_lut()
	_indoor_lut = _make_lut()
	var sampler := RDSamplerState.new()
	sampler.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler.mip_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	sampler.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	sampler.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	sampler.repeat_w = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_linear_sampler = _rd.sampler_create(sampler)
	for id in [_build_pipeline, _pipeline, _outdoor_constants, _indoor_constants, _outdoor_lut, _indoor_lut, _linear_sampler]:
		if not id.is_valid():
			_fail("Failed to allocate a LUT rendering resource")
			return
	# Both CBs and tables are distinct. No buffer mutation races with queued builds.
	var commands := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(commands, _build_pipeline)
	for entry in [[_outdoor_lut, _outdoor_constants], [_indoor_lut, _indoor_constants]]:
		var uniforms := UniformSetCacheRD.get_cache(_build_shader, 0, [
			_uniform(0, RenderingDevice.UNIFORM_TYPE_IMAGE, [entry[0]]),
			_uniform(1, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, [entry[1]])])
		if not uniforms.is_valid():
			_rd.compute_list_end()
			_fail("Failed to bind source constants and target for LUT generation")
			return
		_rd.compute_list_bind_uniform_set(commands, uniforms, 0)
		_rd.compute_list_dispatch(commands, 8, 8, 8)
	_rd.compute_list_end()
	# Global RD owns scheduling and transitions from build storage writes to reads.
	_lut_ready = true
	_ready = true
	_set_status({"status":"ready", "tables":"generated separately from source outdoor/indoor CB", "table_size":32,
		"table_format":"RGBA32F holding RGB10 UNORM code/1023", "filter":"hardware linear clamp", "captured_loaded":false})

func _install_captured_lut(packed: PackedByteArray) -> void:
	if _rd == null or not _lut_ready:
		push_error("Native Film LUT: install captured table only after initialization")
		return
	var values := PackedFloat32Array()
	values.resize(LUT_SIZE * LUT_SIZE * LUT_SIZE * 4)
	for index in range(LUT_SIZE * LUT_SIZE * LUT_SIZE):
		var code := packed.decode_u32(index * 4)
		values[index * 4] = float(code & 1023) / 1023.0
		values[index * 4 + 1] = float((code >> 10) & 1023) / 1023.0
		values[index * 4 + 2] = float((code >> 20) & 1023) / 1023.0
		values[index * 4 + 3] = float((code >> 30) & 3) / 3.0
	var replacement := _make_lut(values.to_byte_array())
	if not replacement.is_valid():
		push_error("Native Film LUT: failed to create diagnostic captured table")
		return
	if _captured_lut.is_valid():
		_rd.free_rid(_captured_lut)
	_captured_lut = replacement
	_set_status({"captured_loaded":true})

func _render_callback(callback_type: int, render_data: RenderData) -> void:
	if callback_type != EFFECT_CALLBACK_TYPE_POST_TRANSPARENT or _rd == null or not _ready:
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	if buffers == null:
		return
	var size := buffers.get_internal_size()
	if size.x <= 0 or size.y <= 0:
		return
	_lock.lock()
	var inside := _inside
	var scale_value := _exposure_domain_scale
	var vignette_value := _vignette_intensity
	var mode := _diagnostic_film_mode
	_lock.unlock()
	var reason := ""
	if not _lut_ready:
		mode = MODE_ANALYTIC
		reason = _fallback_reason
	elif mode == MODE_CAPTURED_OUTDOOR_LUT and (inside or not _captured_lut.is_valid()):
		mode = MODE_GENERATED_LUT
		reason = "Captured outdoor LUT prohibited indoors" if inside else "Captured outdoor LUT not installed"
	var constants := _indoor_constants if inside else _outdoor_constants
	var table := _indoor_lut if inside else _outdoor_lut
	if mode == MODE_CAPTURED_OUTDOOR_LUT:
		table = _captured_lut
	_last_inside = inside
	var table_label := "captured_outdoor" if mode == MODE_CAPTURED_OUTDOOR_LUT else ("generated_indoor" if inside else "generated_outdoor")
	if mode == MODE_ANALYTIC:
		table_label = "analytic_indoor" if inside else "analytic_outdoor"
	_set_status({"effective_mode":mode, "reason":reason, "effective_table":table_label})
	var analytic := mode == MODE_ANALYTIC
	var push := PackedByteArray()
	push.resize(16 if analytic else 32)
	push.fill(0)
	push.encode_s32(0, size.x)
	push.encode_s32(4, size.y)
	push.encode_float(8, scale_value)
	push.encode_float(12, vignette_value)
	if not analytic:
		push.encode_s32(16, mode)
	for view in buffers.get_view_count():
		var color := buffers.get_color_layer(view)
		var uniforms: RID
		if analytic:
			uniforms = UniformSetCacheRD.get_cache(_analytic_shader, 0, [
				_uniform(0, RenderingDevice.UNIFORM_TYPE_IMAGE, [color]),
				_uniform(1, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, [constants])])
		else:
			uniforms = UniformSetCacheRD.get_cache(_shader, 0, [
				_uniform(0, RenderingDevice.UNIFORM_TYPE_IMAGE, [color]),
				_uniform(1, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, [_linear_sampler, table]),
				_uniform(2, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, [constants])])
		var commands := _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(commands, _analytic_pipeline if analytic else _pipeline)
		_rd.compute_list_bind_uniform_set(commands, uniforms, 0)
		_rd.compute_list_set_push_constant(commands, push, push.size())
		_rd.compute_list_dispatch(commands, ceili(float(size.x) / 8.0), ceili(float(size.y) / 8.0), 1)
		_rd.compute_list_end()

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd != null:
		# Match established resource teardown: RD defers free until in-flight frames
		# finish. Never enqueue a callable bound to a dying RefCounted object.
		for id in [_outdoor_constants, _indoor_constants, _outdoor_lut, _indoor_lut, _captured_lut, _linear_sampler]:
			if id.is_valid():
				_rd.free_rid(id)
		for id in [_shader, _build_shader, _analytic_shader]:
			if id.is_valid():
				_rd.free_rid(id) # Releases dependent pipeline and cached uniform sets.
