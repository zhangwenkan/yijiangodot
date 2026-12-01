extends RefCounted
## Read-only audit for an already loaded production world. Does not instantiate a second scene.
## Call audit(scene.world, scene.slug) after the production map has finished loading.

const SOURCES := {
	"wuming": "LV_WuMinDao_S.PersistentLevel.Water_Blueprint4.waterplane",
	"youxian": "LV_YouXianCun_S.PersistentLevel.Water_Blueprint3.waterplane",
}

static func audit(world: Node, slug: String) -> Dictionary:
	var result := {"schema": "production_water_lod_policy_v1", "map": slug, "failures": [], "water": [], "imported_mesh_count": 0, "checked_non_water_mesh_count": 0, "runtime_added_mesh_count": 0, "missing_imported_meshes": []}
	if not SOURCES.has(slug):
		result.failures.append("Unexpected map: " + slug)
		return result
	var packed: PackedScene = load("res://assets/%s/world.glb" % slug)
	if packed == null:
		result.failures.append("Original imported scene is unavailable")
		return result
	var baseline := {}
	var state := packed.get_state()
	for index in range(state.get_node_count()):
		if str(state.get_node_type(index)) != "MeshInstance3D":
			continue
		var name := str(state.get_node_name(index))
		if baseline.has(name):
			result.failures.append("Duplicate imported mesh name: " + name)
		var row := {"lod_bias": 1.0, "mesh": null, "seen": false}
		for property_index in range(state.get_node_property_count(index)):
			var key := str(state.get_node_property_name(index, property_index))
			if key in ["lod_bias", "mesh"]:
				row[key] = state.get_node_property_value(index, property_index)
		baseline[name] = row
	result.imported_mesh_count = baseline.size()
	var nodes: Array[Node] = [world]
	while not nodes.is_empty():
		var node: Node = nodes.pop_back()
		for child in node.get_children():
			nodes.append(child)
		if not node is MeshInstance3D:
			continue
		var mesh_node := node as MeshInstance3D
		var name := str(mesh_node.name)
		if not baseline.has(name):
			result.runtime_added_mesh_count += 1
			continue
		var original: Dictionary = baseline[name]
		original.seen = true
		var source := str(mesh_node.get_meta("source_name", ""))
		if source == SOURCES[slug]:
			var water := {"node": name, "source_name": source, "lod_bias": mesh_node.lod_bias, "imported_lod_bias": original.lod_bias, "mesh_resource_unchanged": mesh_node.mesh == original.mesh, "mesh_path": "", "base_index_count": 0, "base_triangles": 0}
			if mesh_node.mesh != null:
				water.mesh_path = mesh_node.mesh.resource_path
				for surface in range(mesh_node.mesh.get_surface_count()):
					water.base_index_count += mesh_node.mesh.surface_get_array_index_len(surface)
				water.base_triangles = int(water.base_index_count / 3)
			result.water.append(water)
			if mesh_node.lod_bias != 128.0:
				result.failures.append("Water LOD bias must equal 128")
			if not water.mesh_resource_unchanged:
				result.failures.append("Water imported mesh reference changed")
			if water.base_index_count != 25350:
				result.failures.append("Water expected 25,350 existing base indices")
		else:
			result.checked_non_water_mesh_count += 1
			if mesh_node.lod_bias != float(original.lod_bias):
				result.failures.append("Non-Water LOD bias differs from imported baseline: " + name)
	for name in baseline:
		if not baseline[name].seen:
			result.missing_imported_meshes.append(name)
	if result.water.size() != 1:
		result.failures.append("Expected exactly one source Water instance")
	if not result.missing_imported_meshes.is_empty():
		result.failures.append("Some imported mesh nodes could not be checked")
	result["passed"] = result.failures.is_empty()
	result["scope"] = "Existing imported MeshInstance3D biases compared with PackedScene storage; dynamic mesh nodes counted separately. Water base index count is resource detail, not GPU selected-LOD telemetry. Native 25,350-index draw directly captured only for Youxian."
	return result
