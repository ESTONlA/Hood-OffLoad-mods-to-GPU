extends RefCounted


static func matches(owner: Object, version: String) -> bool:
	var script := owner.get_script() as Script
	if script == null:
		return false
	return matches_id(script.resource_path.get_slice("/", 3), version)


static func matches_id(id: String, version: String) -> bool:
	var loader := HoodMods.loader()
	if loader == null:
		return false
	var mod: Dictionary = loader.call(&"mod", id)
	return String(mod.get("loaded_version", "")) == version
