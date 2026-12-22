extends RefCounted


static func matches(owner: Node, version: String) -> bool:
	var loader := HoodMods.loader()
	var script := owner.get_script() as Script
	if loader == null or script == null:
		return false
	var mod: Dictionary = loader.call(&"mod", script.resource_path.get_slice("/", 3))
	return String(mod.get("loaded_version", "")) == version
