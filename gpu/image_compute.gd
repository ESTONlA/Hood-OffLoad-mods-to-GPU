extends RefCounted

const Kernel = preload("image_kernel.gd")
const MAX_PIXELS := 1024 * 1024
const GROUP_SIZE := 64

static var _device: RenderingDevice
static var _shader: RID
static var _pipeline: RID
static var _attempted := false


static func tint(image: Image, color: Color) -> bool:
	if image == null or not Vector4(color.r, color.g, color.b, color.a).is_finite():
		return false
	var region := Rect2i(Vector2i.ZERO, image.get_size())
	return _run(image, 0, region, Vector4(color.r, color.g, color.b, 0.0))


static func remap(image: Image, region: Rect2i, from: Vector3, spread: Vector3, to_spread: Vector3, to: Vector3) -> bool:
	if not from.is_finite() or not spread.is_finite() \
			or is_zero_approx(spread.x) or is_zero_approx(spread.y) or is_zero_approx(spread.z) \
			or not to_spread.is_finite() or not to.is_finite():
		return false
	return _run(image, 1, region, _vec4(from), _vec4(spread), _vec4(to_spread), _vec4(to))


static func radial(image: Image, color: Color, threshold: float, boost: float, edge := Vector2(1.0, 0.0)) -> bool:
	if image == null or not Vector4(color.r, color.g, color.b, color.a).is_finite() \
			or not is_finite(threshold) or not is_finite(boost) or boost < 0.0 or not edge.is_finite():
		return false
	return _run(image, 2, Rect2i(Vector2i.ZERO, image.get_size()), Vector4(threshold, boost, 0.0, 0.0),
		Vector4(color.r, color.g, color.b, 0.0), Vector4(edge.x, edge.y, 0.0, 0.0))


static func board(image: Image, radii: Vector4, rings: Vector4, styling: Vector2, palette: Array[Color]) -> bool:
	if image == null or palette.size() != 5 or not radii.is_finite() or not rings.is_finite() or not styling.is_finite() \
			or radii.x <= 0.0 or radii.w <= 0.0:
		return false
	return _run(image, 3, Rect2i(Vector2i.ZERO, image.get_size()), radii, rings,
		Vector4(styling.x, styling.y, 0.0, 0.0), Vector4.ZERO, palette)


static func style_icon(image: Image, ammo: bool, style: Vector3, boost: Vector2) -> bool:
	if image == null or not style.is_finite() or not boost.is_finite() \
			or style.x < 0.0 or style.x > 1.0 or style.y < 0.0 or style.z < 0.0 or style.y + style.z > 1.0 \
			or boost.x < 0.0 or boost.y < 0.0:
		return false
	return _run(image, 4, Rect2i(Vector2i.ZERO, image.get_size()), Vector4(float(ammo), style.x, style.y, style.z),
		Vector4(boost.x, boost.y, 0.0, 0.0))


static func _run(image: Image, mode: int, region: Rect2i, a: Vector4, b := Vector4.ZERO,
		c := Vector4.ZERO, d := Vector4.ZERO, palette: Array[Color] = []) -> bool:
	if not Thread.is_main_thread() or image == null or image.is_empty() or image.get_format() != Image.FORMAT_RGBA8:
		return false
	var dimensions := image.get_size()
	var count := dimensions.x * dimensions.y
	var area := region.size.x * region.size.y
	if count > MAX_PIXELS or area < 768 or not Rect2i(Vector2i.ZERO, dimensions).encloses(region):
		return false
	if not _setup():
		return false
	var data := image.get_data()
	var upload := data
	if mode == 4:
		upload = data.duplicate()
		upload.append_array(data)
	var buffer := _device.storage_buffer_create(upload.size(), upload)
	if not buffer.is_valid():
		return false
	var binding := RDUniform.new()
	binding.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	binding.binding = 0
	binding.add_id(buffer)
	var uniforms := _device.uniform_set_create([binding], _shader, 0)
	if not uniforms.is_valid():
		_device.free_rid(buffer)
		return false
	var params := PackedInt32Array([dimensions.x, dimensions.y, mode, count,
		region.position.x, region.position.y, region.end.x, region.end.y]).to_byte_array()
	params.append_array(PackedFloat32Array([a.x, a.y, a.z, a.w, b.x, b.y, b.z, b.w,
		c.x, c.y, c.z, c.w, d.x, d.y, d.z, d.w]).to_byte_array())
	params.resize(128)
	if mode == 4:
		params.encode_u32(116, data.size() >> 2)
	for index in palette.size():
		var color := palette[index]
		params.encode_u32(96 + 4 * index, int(clampf(color.r, 0.0, 1.0) * 255.0)
			| (int(clampf(color.g, 0.0, 1.0) * 255.0) << 8)
			| (int(clampf(color.b, 0.0, 1.0) * 255.0) << 16)
			| (int(clampf(color.a, 0.0, 1.0) * 255.0) << 24))
	var list := _device.compute_list_begin()
	_device.compute_list_bind_compute_pipeline(list, _pipeline)
	_device.compute_list_bind_uniform_set(list, uniforms, 0)
	_device.compute_list_set_push_constant(list, params, params.size())
	_device.compute_list_dispatch(list, ceili(float(count) / GROUP_SIZE), 1, 1)
	_device.compute_list_end()
	_device.submit()
	_device.sync()
	var result := _device.buffer_get_data(buffer, 0, data.size())
	_device.free_rid(uniforms)
	_device.free_rid(buffer)
	if result.size() != data.size():
		return false
	image.set_data(dimensions.x, dimensions.y, image.has_mipmaps(), Image.FORMAT_RGBA8, result)
	return true


static func _setup() -> bool:
	if _attempted:
		return _pipeline.is_valid()
	if not Thread.is_main_thread() or DisplayServer.get_name() == "headless" or RenderingServer.get_rendering_device() == null:
		return false
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return false
	_attempted = true
	_device = RenderingServer.create_local_rendering_device()
	if _device == null:
		return false
	var source := RDShaderSource.new()
	source.source_compute = Kernel.CODE
	var spirv := _device.shader_compile_spirv_from_source(source)
	if spirv != null and spirv.get_stage_compile_error(RenderingDevice.SHADER_STAGE_COMPUTE).is_empty():
		_shader = _device.shader_create_from_spirv(spirv)
		if _shader.is_valid():
			_pipeline = _device.compute_pipeline_create(_shader)
	if not _pipeline.is_valid():
		_shutdown()
		return false
	tree.root.tree_exiting.connect(_shutdown, CONNECT_ONE_SHOT)
	return true


static func _shutdown() -> void:
	if _pipeline.is_valid():
		_device.free_rid(_pipeline)
	if _shader.is_valid():
		_device.free_rid(_shader)
	_device.free()
	_device = null
	_pipeline = RID()
	_shader = RID()


static func _vec4(value: Vector3) -> Vector4:
	return Vector4(value.x, value.y, value.z, 0.0)
