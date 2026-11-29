extends SceneTree
## Caller-owned headless loader smoke; no scene, drawing, or production writes.
func _initialize() -> void:
	var manifest_path := ""
	var output_path := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--color-mips-manifest="): manifest_path=arg.trim_prefix("--color-mips-manifest=")
		if arg.begins_with("--color-mips-loader-out="): output_path=arg.trim_prefix("--color-mips-loader-out=")
	if manifest_path.is_empty() or output_path.is_empty() or not output_path.is_absolute_path() or FileAccess.file_exists(output_path):
		push_error("Requires --color-mips-manifest and new absolute --color-mips-loader-out");quit(2);return
	var value: Variant=JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
	if not value is Dictionary or not value.get("textures") is Array:
		push_error("Invalid manifest");quit(2);return
	var report := {"schema":"water_color_mips_loader_smoke_v1","manifest":manifest_path,"manifest_sha256":FileAccess.get_sha256(manifest_path),"loader":"ResourceLoader.load(path,Texture2D,CACHE_MODE_IGNORE)","textures":[],"failures":[]}
	for item: Dictionary in value.textures:
		var path: String=str(item.output)
		var row := {"parameter":item.parameter,"path":path,"source_sha256":FileAccess.get_sha256(path),"expected_sha256":item.sha256}
		if row.source_sha256!=str(item.sha256): report.failures.append("DDS SHA differs "+str(item.parameter))
		var texture: Texture2D=ResourceLoader.load(path,"Texture2D",ResourceLoader.CACHE_MODE_IGNORE) as Texture2D
		row["loaded"]=texture!=null
		if texture==null:
			report.failures.append("ResourceLoader failed "+str(item.parameter));report.textures.append(row);continue
		row["texture_class"]=texture.get_class();row["resource_path"]=texture.resource_path
		var image: Image=texture.get_image()
		row["image_available"]=image!=null and not image.is_empty()
		if not row.image_available:
			report.failures.append("get_image failed "+str(item.parameter));report.textures.append(row);continue
		row["format"]=image.get_format();row["compressed"]=image.is_compressed()
		row["size"]=[image.get_width(),image.get_height()];row["mip_count_excluding_base"]=image.get_mipmap_count()
		var payload := FileAccess.get_file_as_bytes(path).slice(128)
		row["payload_exact"]=image.get_data()==payload
		if not row.payload_exact or not image.has_mipmaps() or image.get_mipmap_count()!=10 or image.get_format()!=Image.FORMAT_DXT1:
			report.failures.append("Original 11-level BC1 chain not preserved "+str(item.parameter))
		report.textures.append(row)
	report["passed"]=report.failures.is_empty() and report.textures.size()==11
	var file := FileAccess.open(output_path,FileAccess.WRITE)
	if file==null: push_error("Cannot write loader smoke report");quit(2);return
	file.store_string(JSON.stringify(report,"\t"));file.close()
	print("COLOR_MIPS_LOADER_RESULT ",JSON.stringify(report))
	quit(0 if report.passed else 1)
