extends SceneTree
## Headless policy test. Parses candidate, then exercises its exact guard prefix.
## Only the file-read expression is injected with bytes read from real shaders.
const CANDIDATE_SHA := "23a7ffec86193c0e8242ce0a0ed26c17ce43ce37564c16ee2c64807d8f79a442"
const PREFIX_SHA := "5e44cf381237cf9e59c4607d76360e2547d3eeb0ab007dcff573ed23bc5c95ec"
const PATHS := ["res://shaders/original_water_approx.gdshader","res://shaders/original_ocean_approx.gdshader"]
const REJECT := "Recovered water shader changed; review vertex-atmosphere policy"
var candidate_path := ""
var output := ""
var failures: Array[String]=[]
var cases: Array=[]
var probe: RefCounted

func _initialize() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--guard-candidate="): candidate_path=argument.trim_prefix("--guard-candidate=")
		if argument.begins_with("--guard-policy-out="): output=argument.trim_prefix("--guard-policy-out=")
	call_deferred("run")

func check(condition: bool, message: String) -> void:
	if not condition: failures.append(message)

func digest(bytes: PackedByteArray) -> String:
	var hash := HashingContext.new();hash.start(HashingContext.HASH_SHA256);hash.update(bytes)
	return hash.finish().hex_encode()

func exercise(name: String, fixtures: Dictionary, accept: bool, slug := "wuming") -> void:
	probe.set("fixture_bytes",fixtures)
	var result: Dictionary=probe.call("_vertex_atmosphere_targets",null,slug)
	var expected: Dictionary={"accepted":true} if accept else {"error":REJECT if slug=="wuming" else "Unaudited source map"}
	check(result==expected,name+": unexpected guard result "+JSON.stringify(result))
	cases.append({"name":name,"expected_accept":accept,"result":result,"fixture_sha256":{PATHS[0]:digest(fixtures[PATHS[0]]),PATHS[1]:digest(fixtures[PATHS[1]])}})

func run() -> void:
	if candidate_path.is_empty() or output.is_empty() or not output.is_absolute_path() or FileAccess.file_exists(output):
		push_error("Requires --guard-candidate and fresh absolute --guard-policy-out");quit(2);return
	var candidate_raw := FileAccess.get_file_as_bytes(candidate_path)
	check(digest(candidate_raw)==CANDIDATE_SHA,"Candidate SHA differs from reviewed bytes")
	var candidate := candidate_raw.get_string_from_utf8()
	var start := candidate.find("func _vertex_atmosphere_targets(")
	var end := candidate.find("\tvar materials: Array=[]",start)
	if start<0 or end<start:
		push_error("Candidate guard bounds absent");quit(2);return
	var prefix := candidate.substr(start,end-start)
	check(prefix.sha256_text()==PREFIX_SHA,"Extracted guard prefix SHA differs")
	check(prefix.count("FileAccess.get_file_as_bytes(path)")==1,"Expected one file-read injection point")
	var full_script := GDScript.new();full_script.source_code=candidate
	check(full_script.reload()==OK,"Complete candidate GDScript parse failed")
	var instrumented := "extends RefCounted\nvar fixture_bytes: Dictionary={}\nfunc read_fixture(path: String) -> PackedByteArray:\n\treturn fixture_bytes[path]\n"+prefix.replace("FileAccess.get_file_as_bytes(path)","read_fixture(path)")+"\treturn {\"accepted\":true}\n"
	var guard_script := GDScript.new();guard_script.source_code=instrumented
	if guard_script.reload()!=OK:
		push_error("Guard harness GDScript parse failed");quit(2);return
	probe=guard_script.new()
	var actual: Dictionary={};var canonical: Dictionary={};var before: Dictionary={}
	for path in PATHS:
		var raw := FileAccess.get_file_as_bytes(path)
		check(not raw.is_empty(),"Production shader absent "+path)
		actual[path]=raw;before[path]=digest(raw)
		canonical[path]=raw.get_string_from_utf8().replace("\r\n","\n").to_utf8_buffer()
	exercise("actual-production-files",actual,true)
	for water_crlf in [false,true]:
		for ocean_crlf in [false,true]:
			var variants: Dictionary={}
			for index in PATHS.size():
				var text: String=canonical[PATHS[index]].get_string_from_utf8()
				if (water_crlf if index==0 else ocean_crlf): text=text.replace("\n","\r\n")
				variants[PATHS[index]]=text.to_utf8_buffer()
			exercise("newline-combination-water-%s-ocean-%s" % ["CRLF" if water_crlf else "LF","CRLF" if ocean_crlf else "LF"],variants,true)
	for path in PATHS:
		var original: String=canonical[path].get_string_from_utf8()
		for mutation in ["content","bare-CR","trailing-space","BOM","missing-final-LF"]:
			var text := original
			match mutation:
				"content": text += "// unexpected content\n"
				"bare-CR": text += "\r"
				"trailing-space": text += " "
				"BOM": text=String.chr(0xfeff)+text
				"missing-final-LF":
					check(text.ends_with("\n"),"Baseline missing final LF "+path)
					text=text.trim_suffix("\n")
			var variants := canonical.duplicate()
			variants[path]=text.to_utf8_buffer()
			exercise(path.get_file()+" "+mutation,variants,false)
	for path in PATHS:
		var variants := canonical.duplicate()
		var bytes: PackedByteArray=canonical[path].duplicate()
		bytes.append(0)
		variants[path]=bytes
		exercise(path.get_file()+" appended-NUL",variants,false)
	exercise("unaudited-map",canonical,false,"other-map")
	var after: Dictionary={}
	for path in PATHS: after[path]=FileAccess.get_sha256(path)
	check(before==after,"Production shader files changed during test")
	check(FileAccess.get_sha256(candidate_path)==CANDIDATE_SHA,"Candidate changed during test")
	check(cases.size()==18,"Expected eighteen policy cases")
	var report := {"schema":"shader_guard_lf_crlf_policy_v1","engine":Engine.get_version_info(),"executable":OS.get_executable_path(),"executable_sha256":FileAccess.get_sha256(OS.get_executable_path()),
		"backend":{"driver":RenderingServer.get_current_rendering_driver_name(),"method":RenderingServer.get_current_rendering_method()},
		"candidate_sha256":digest(candidate_raw),"prefix_sha256":prefix.sha256_text(),"instrumented_sha256":instrumented.sha256_text(),
		"sources_before":before,"sources_after":after,"cases":cases,"failures":failures,"passed":failures.is_empty(),
		"scope":"Parses complete reviewed candidate and exercises its exact guard prefix; only file reads are replaced by real-shader byte fixtures. No rendering, geometry, scene load, production writes, or GPU descriptor validation. Remaining renderer behavior requires root production runtime tests."}
	var file := FileAccess.open(output,FileAccess.WRITE)
	if file==null: push_error("Cannot open guard policy report");quit(2);return
	file.store_string(JSON.stringify(report,"\t"));file.flush()
	var error := file.get_error();file.close()
	if error!=OK: push_error("Cannot persist guard policy report");quit(2);return
	print("SHADER_GUARD_POLICY ",JSON.stringify({"passed":report.passed,"cases":cases.size(),"failures":failures}))
	quit(0 if report.passed else 1)
