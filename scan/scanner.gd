extends RefCounted

const REPORT := "user://perf_probe_gpu_candidates.json"
const Catalog = preload("source_catalog.gd")
const Candidates = preload("candidates.gd")
const BobRule = preload("bob_rule.gd")
const CycleRule = preload("cycle_rule.gd")
const RopeRule = preload("rope_rule.gd")
const PanoramaRule = preload("panorama_rule.gd")
const ParticleRule = preload("particle_rule.gd")
const ImageRule = preload("image_rule.gd")
const AppendTargets = preload("append_targets.gd")
const PatchOutput = preload("patch_output.gd")
const REFRESH_MSEC := 30000

var _catalog := Catalog.new()
var _patch_output := PatchOutput.new()
var status := "waiting for HOOD's mod list"
var _signature := ""
var _next_refresh := 0
var _worker: Thread
var _cancel_lock := Mutex.new()
var _cancelled := false


func sample(loader: Node) -> void:
	if _worker != null:
		if not _worker.is_alive():
			var result: Dictionary = _worker.wait_to_finish()
			_worker = null
			if not result.is_empty():
				_finish_scan(result, loader)
		return
	if loader == null or not loader.has_method(&"is_hood_loader") or not loader.has_method(&"list"):
		return
	var now := Time.get_ticks_msec()
	if now < _next_refresh:
		return
	_next_refresh = now + REFRESH_MSEC
	var mods := _catalog._mod_sources(loader.call(&"list"))
	var steamapps := OS.get_executable_path().get_base_dir().get_base_dir().get_base_dir()
	var workshop_root := steamapps.path_join(Catalog.WORKSHOP_DIR) if steamapps.get_file().to_lower() == "steamapps" else ""
	if _signature.is_empty():
		status = "scanning installed mods and Workshop downloads"
	_worker = Thread.new()
	if _worker.start(_scan.bind(mods, workshop_root, _signature), Thread.PRIORITY_LOW) != OK:
		_worker = null
		_signature = ""
		status = "could not start the source scan"


func stop() -> void:
	if _worker != null:
		_cancel_lock.lock()
		_cancelled = true
		_cancel_lock.unlock()
		_worker.wait_to_finish()
		_worker = null


func _scan(mods: Array[Dictionary], workshop_root: String, previous: String) -> Dictionary:
	_catalog.cancelled = _is_cancelled
	var downloads := _catalog._add_cached_workshop(mods, workshop_root)
	var signature := JSON.stringify([mods, downloads])
	if signature == previous or _is_cancelled():
		return {}
	var candidates := Candidates.new()
	var rules := [BobRule.new(), CycleRule.new(), RopeRule.new(), PanoramaRule.new(), ParticleRule.new(), ImageRule.new()]
	var append_targets := AppendTargets.new()
	var declarations := RegEx.create_from_string("(?m)^(?:static[\\t ]+)?func[\\t ]+([A-Za-z_][A-Za-z_0-9]*)[\\t ]*\\(")
	var literals := RegEx.create_from_string("(?s)\"\"\".*?\"\"\"|'''.*?'''|\"(?:\\\\.|[^\"\\\\])*\"|'(?:\\\\.|[^'\\\\])*'|#[^\\n]*")
	var loops := RegEx.create_from_string("^[\\t ]*(?:for|while)[\\t ]+")
	var calls := RegEx.create_from_string("(?<![.\\w])(?:self\\.)?([A-Za-z_][A-Za-z_0-9]*)\\s*\\(")
	var gameplay := RegEx.create_from_string("\\b(?:move_and_slide|move_and_collide|apply_force|apply_impulse|intersect_ray|intersect_shape|rpc|rpc_id|queue_free|add_child)\\s*\\(")
	var items: Array[Dictionary] = []
	var summaries: Array[Dictionary] = []
	var plans: Array[Dictionary] = []
	var pending: Array[Dictionary] = []
	for mod: Dictionary in mods:
		if _is_cancelled():
			return {}
		var summary := {"mod": mod.id, "version": mod.version, "source": mod.source,
			"running": mod.running, "gd_scripts": 0, "shaders": 0, "skipped_sources": 0, "limited": false,
			"candidates": 0, "automatic_matches": 0}
		var files := _catalog._read_sources(mod, summary)
		var routes: Variant = null
		for file: String in files:
			if _is_cancelled():
				return {}
			summary.gd_scripts += 1
			var clean := candidates.without_literals(files[file], literals)
			var findings := candidates.inspect(clean, mod.id, file, declarations, loops, calls, gameplay)
			summary.candidates += findings.size()
			for finding: Dictionary in findings:
				finding["patch_status"] = "review"
				finding["patch_reason"] = "function includes scene or gameplay changes" if finding.requires_gameplay_review \
					else "no verified rewrite for this source pattern"
			items.append_array(findings)
			for rule: RefCounted in rules:
				var matches: Variant = rule.recognize(files[file], clean, mod, file)
				for plan: Dictionary in (matches if matches is Array else [matches]):
					if plan.is_empty():
						continue
					if plan.script.is_empty():
						if routes == null:
							routes = append_targets.find(mod)
						plan.script = routes.get(file, "")
					if plan.script.is_empty():
						var reason := "fragment target could not be resolved"
						pending.append(_describe(plan).merged({"reason": reason}))
						_mark_findings(findings, plan, "pending", reason)
					elif not mod.running:
						var reason := "target mod is not running"
						pending.append(_describe(plan).merged({"reason": reason}))
						_mark_findings(findings, plan, "pending", reason)
					else:
						plans.append(plan)
						_mark_findings(findings, plan, "matched", plan.rule)
					summary.automatic_matches += 1
		summaries.append(summary)
	items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.priority != b.priority:
			return a.priority > b.priority
		return "%s/%s/%08d" % [a.mod, a.file, a.line] < "%s/%s/%08d" % [b.mod, b.file, b.line])
	plans.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return "%s/%s/%08d/%s" % [a.mod, a.file, a.line, a.rule] < "%s/%s/%08d/%s" % [b.mod, b.file, b.line, b.rule])
	return {"schema": 5, "mods": summaries, "workshop_downloads": downloads, "candidates": items,
		"plans": plans, "pending_matches": pending, "_signature": signature}


func _mark_findings(findings: Array[Dictionary], plan: Dictionary, state: String, reason: String) -> void:
	for finding: Dictionary in findings:
		if finding.function == plan.function:
			finding["patch_status"] = state
			finding["patch_reason"] = reason


func _is_cancelled() -> bool:
	_cancel_lock.lock()
	var value := _cancelled
	_cancel_lock.unlock()
	return value


func _finish_scan(report: Dictionary, loader: Node) -> void:
	_signature = report._signature
	report.erase("_signature")
	var plans: Array = report.plans
	report.erase("plans")
	var generation := _patch_output.write(plans)
	var matches: Array[Dictionary] = []
	for index in plans.size():
		var plan: Dictionary = plans[index]
		matches.append(_describe(plan).merged({"within_patch_limit": index < PatchOutput.MAX_PATCHES}))
	report["automatic_matches"] = matches
	report["patch_generation"] = generation
	report["companion"] = _companion_status(loader)
	if not PatchOutput.write_atomic(REPORT, JSON.stringify(report, "\t") + "\n", REPORT + ".tmp"):
		status = "could not write the GPU candidate report"
		return
	status = "%d mods (%d Workshop) | %d candidates | %s" % [
		report.mods.size(), report.workshop_downloads.size(), report.candidates.size(), generation,
	]
	if not report.pending_matches.is_empty():
		status += " | %d pending" % report.pending_matches.size()
	if not report.companion.is_empty():
		status += " (%s)" % report.companion
	print("[Probe GPU scan] ", status, " | ", ProjectSettings.globalize_path(REPORT))
	for row: Dictionary in report.candidates.slice(0, 5):
		print("[Probe GPU scan] ", row.mod, "/", row.file, ":", row.line, " ", row.category, " | ", row.cadence)


func _describe(plan: Dictionary) -> Dictionary:
	return {"mod": plan.mod, "file": plan.file, "function": plan.function,
		"line": plan.line, "rule": plan.rule, "target": plan.script}


func _companion_status(loader: Node) -> String:
	var handle := FileAccess.open(PatchOutput.MANIFEST, FileAccess.READ)
	if handle == null or handle.get_length() > 1024 * 1024:
		return ""
	var manifest: Variant = JSON.parse_string(handle.get_as_text())
	if not manifest is Dictionary or manifest.get("generated_by") != "perf_probe":
		return ""
	var patches: Variant = manifest.get("patches")
	if not patches is Array or patches.is_empty() or not manifest.get("version") is String:
		return ""
	if loader == null or not loader.has_method(&"mod"):
		return "generated"
	var loaded: Dictionary = loader.call(&"mod", PatchOutput.ID)
	var version := String(loaded.get("loaded_version", ""))
	var expected := String(manifest.version).replace("+", ".")
	if version.replace("+", ".") == expected:
		return "companion loaded"
	return "restart to reload companion" if not version.is_empty() else "enable companion and restart"
