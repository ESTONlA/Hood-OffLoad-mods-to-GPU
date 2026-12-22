extends Node
# Perf Probe: every EVERY seconds, what a frame costs and what's in the world, on screen (top left)
# and in godot.log as a "[Probe]" line. Engine CPU and GPU samples are independent.

const EVERY := 5.0

var _left := EVERY
var _last_sample_us := 0
var _previous_probe_ms := 0.0
var _light_left := 0.0
var _lights := 0
var _shadowed := 0
var _light_scan_ms := 0.0
var _light_sample_us := 0
var _was_active := false
var _warm_until := 0
var _scan_stack: Array[int] = []
var _scan_running := false
var _scan_lights := 0
var _scan_shadows := 0
var _scan_cost := 0
var _scan_mods: Dictionary = {}
var _mod_snapshot: Dictionary = {}
var _slice_peak := 0.0
var _slice_total := 0.0
var _api_previous: Dictionary = {}
var _api_at := 0
var _api_totals: Dictionary = {}
const API_KEY := &"hood_perf_probe_v1"
const GPU_SCAN := preload("res://mods/perf_probe/scan/scanner.gd")
const BASE_GAME := preload("res://mods/perf_probe/base_game/companion.gd")
const SCAN_BUDGET_US := 500
var _gpu_scan := GPU_SCAN.new()
var _base_game := BASE_GAME.new()

var _session_frames := 0
var _session_ms := 0.0
var _session_peak := 0.0
var _session_slow := 0
var _session_severe := 0
var _session_windows := 0
var _session_stutter_windows := 0
var _window_slow := 0
var _session_classes: Dictionary = {}
var _version_cache: Dictionary = {}
var _mod_log_age := 0
var _scan_bodies := 0
var _body_snapshot := 0

var _label: Label
var _cost_previous: Dictionary = {}
var _cost_at: int = 0
var _frames: Array[float] = []
var _last_frame_us := 0
var _previous_npcs: Dictionary = {}
var _previous_cars: Dictionary = {}
var _had_population := false
var _measured_views: Array[RID] = []


func _ready() -> void:
	# Observe pause transitions so the first frame back doesn't include time paused.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_base_game.install()
	if not Engine.has_meta(&"hood_probe_queries"):
		Engine.set_meta(&"hood_probe_queries", {})
	Engine.set_meta(API_KEY, Callable(self, "_record_cost"))
	_last_sample_us = Time.get_ticks_usec()
	var layer := CanvasLayer.new()
	layer.layer = 120
	add_child(layer)
	_label = Label.new()
	_label.position = Vector2(8, 8)
	_label.add_theme_font_size_override("font_size", 14)
	_label.add_theme_constant_override("outline_size", 4)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	layer.add_child(_label)


func _process(delta: float) -> void:
	var player := UIManager.local_player as Player
	var now_us := Time.get_ticks_usec()
	var active := is_instance_valid(player) and not get_tree().paused
	if active != _was_active:
		if _was_active:
			_session_summary()
		_frames.clear()
		_last_frame_us = 0
		_had_population = false
		_previous_npcs.clear()
		_previous_cars.clear()
		_left = EVERY
		_last_sample_us = now_us
		_light_left = 0.0
		_was_active = active
		_warm_until = now_us + 10000000 if active else 0
		_scan_running = false
		_scan_stack.clear()
		_light_sample_us = 0
		_lights = 0
		_shadowed = 0
		_body_snapshot = 0
		_slice_peak = 0.0
		_slice_total = 0.0
		_mod_snapshot.clear()
		_cost_previous.clear()
		_api_previous.clear()
	if active and now_us >= _warm_until and _last_frame_us >= _warm_until and _last_frame_us > 0 and _frames.size() < 10000:
		var frame_ms := float(now_us - _last_frame_us) / 1000.0
		_frames.append(frame_ms)
		_session_frames += 1
		_session_ms += frame_ms
		_session_peak = maxf(_session_peak, frame_ms)
		if frame_ms > 33.33:
			_session_slow += 1
		if frame_ms > 50.0:
			_session_severe += 1
			_window_slow += 1
	_last_frame_us = now_us if active else 0
	_left -= delta
	_light_left -= delta
	if _light_left <= 0.0 and not _scan_running:
		_begin_scan()
	if _scan_running:
		_scan_slice()
	if _left > 0.0:
		return
	_left = EVERY
	var sample_started := Time.get_ticks_usec()
	var elapsed := float(sample_started - _last_sample_us) / 1000000.0
	_last_sample_us = sample_started
	var world: Viewport = player.camera.get_viewport() if is_instance_valid(player) and is_instance_valid(player.camera) else get_viewport()
	var views: Array[RID] = [get_viewport().get_viewport_rid()]
	if world != get_viewport():
		views.append(world.get_viewport_rid())
	if views != _measured_views:
		for rid: RID in views:
			RenderingServer.viewport_set_measure_render_time(rid, true)
		_measured_views = views
	var fps := Performance.get_monitor(Performance.TIME_FPS)
	var process := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	var physics := Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	var render_cpu := RenderingServer.get_frame_setup_time_cpu()
	var gpu := 0.0
	for rid: RID in views:
		render_cpu += RenderingServer.viewport_get_measured_render_time_cpu(rid)
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(rid)
	var text := "fps %d | frame %.1f ms | cpu: process %.1f, physics %.1f, render %.1f | gpu %.1f ms\n" % [
		fps, 1000.0 / maxf(fps, 1.0), process, physics, render_cpu, gpu]
	text += "draws %d | prims %.2fM | objects %d | nodes %d | engine-reported active 3D physics objects %d\n" % [
		Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1000000.0,
		Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
		Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
		Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS)]
	text += "npcs %d | cars %d | lights %d (%d with shadows) | window %s, 3D at %s" % [
		get_tree().get_node_count_in_group(Npc.GROUP), get_tree().get_node_count_in_group(Vehicle.GROUP),
		_lights, _shadowed, get_window().size, Vector2i(world.get_visible_rect().size)]
	text += "\nphase: " + (("warm-up" if now_us < _warm_until else "player-present") if active else "menu/paused")
	if active and now_us >= _warm_until:
		var hint := _bottleneck(fps, process, physics, gpu)
		text += "\n" + _detail(player)
		text += " | bottleneck hint: " + hint
		text += " | >50ms frames this window: %d" % _window_slow
		_session_windows += 1
		if _window_slow >= 2:
			_session_stutter_windows += 1
			text += " (repeated slow frames)"
		_window_slow = 0
		_session_classes[hint] = int(_session_classes.get(hint, 0)) + 1
	text += " | scene collision bodies (snapshot): %d" % _body_snapshot
	var api_costs := _sample_api()
	if not api_costs.is_empty():
		text += "\nAPI reported costs (ms/s): " + api_costs
	var costs := _sample_costs()
	if not costs.is_empty():
		text += "\ninstrumented costs (ms/s): " + costs
	var loader := get_node_or_null(^"/root/HoodModLoader")
	_gpu_scan.sample(loader)
	text += "\nGPU source scan: " + _gpu_scan.status
	text += "\nBase game performance: " + _base_game.status(loader)
	if Engine.has_meta(&"hood_probe_queries"):
		var stats: Dictionary = Engine.get_meta(&"hood_probe_queries")
		var parts := PackedStringArray()
		for key in stats:
			parts.append("%s=%d" % [key, int(stats[key])])
		if not parts.is_empty():
			text += "\nqueries (sample totals): " + ", ".join(parts)
		stats.clear()
	text += "\nwindow %.2fs | scene snapshot %s | scan slices total %.2fms peak %.2fms | previous probe sample %.2fms" % [elapsed, ("pending" if _light_sample_us == 0 else "age %.1fs, scan %.2fms" % [float(Time.get_ticks_usec() - _light_sample_us) / 1000000.0, _light_scan_ms]), _slice_total, _slice_peak, _previous_probe_ms]
	_slice_total = 0.0
	_slice_peak = 0.0
	var sample_ms := float(Time.get_ticks_usec() - sample_started) / 1000.0
	text += "\nprobe sample %.2fms (excludes overlay/log output)" % sample_ms
	_label.text = text
	print("[Probe] ", text.replace("\n", " || "))
	_previous_probe_ms = float(Time.get_ticks_usec() - sample_started) / 1000.0


# Read existing cumulative microsecond counters without resetting other consumers.
func _sample_costs() -> String:
	var now := Time.get_ticks_usec()
	var elapsed := float(now - _cost_at) / 1000000.0
	var next: Dictionary = {}
	var rows: Array = []
	for node: Node in get_tree().get_nodes_in_group(&"mod_cost"):
		var id := node.get_instance_id()
		var raw: Variant = node.get(&"cost_us")
		if not raw is int:
			continue
		var total := int(raw)
		next[id] = total
		if _cost_previous.has(id) and total >= int(_cost_previous[id]) and elapsed > 0.0:
			rows.append([String(node.name), float(total - int(_cost_previous[id])) / 1000.0 / elapsed])
	_cost_previous = next
	_cost_at = now
	rows.sort_custom(func(a, b): return a[1] > b[1])
	var parts := PackedStringArray()
	for row in rows:
		parts.append("%s %.2f" % [row[0], row[1]])
	return ", ".join(parts)


func _detail(player: Player) -> String:
	var near := 0
	var mid := 0
	var far := 0
	var patrol := 0
	var dealer := 0
	var police := 0
	var gang := 0
	var npcs: Dictionary = {}
	var cars: Dictionary = {}
	for n: Node in get_tree().get_nodes_in_group(Npc.GROUP):
		npcs[n.get_instance_id()] = true
		if n is Node3D:
			var d := player.global_position.distance_squared_to((n as Node3D).global_position)
			if d < 900.0:
				near += 1
			elif d < 3600.0:
				mid += 1
			else:
				far += 1
		if n.has_meta(&"gang_patrol"):
			patrol += 1
		if n.has_meta(&"bi_dealer_npc"):
			dealer += 1
		if n.is_in_group(&"police"):
			police += 1
		if n is GangNpc:
			gang += 1
	for n: Node in get_tree().get_nodes_in_group(Vehicle.GROUP):
		cars[n.get_instance_id()] = true
	var churn := "baseline"
	if _had_population:
		churn = "NPC +%d/-%d cars +%d/-%d" % [_difference(npcs, _previous_npcs), _difference(_previous_npcs, npcs), _difference(cars, _previous_cars), _difference(_previous_cars, cars)]
	_previous_npcs = npcs
	_previous_cars = cars
	_had_population = true
	var timing := "frame baseline"
	if not _frames.is_empty():
		_frames.sort()
		var total := 0.0
		var count := _frames.size()
		var tail := maxi(1, ceili(count * 0.01))
		var slow := 0.0
		var over33 := 0
		var over50 := 0
		var over100 := 0
		for ms: float in _frames:
			total += ms
			if ms > 33.33:
				over33 += 1
			if ms > 50.0:
				over50 += 1
			if ms > 100.0:
				over100 += 1
		for i in range(count - tail, count):
			slow += _frames[i]
		timing = "frames %d mean %.2fms p99 %.2fms 1%% low %.1f fps" % [count, total / count, _frames[mini(count - 1, ceili(count * 0.99) - 1)], 1000.0 * tail / maxf(slow, 0.001)]
		timing += " | p95 %.2fms max %.2fms | slow frames >33/50/100ms %d/%d/%d" % [_frames[mini(count - 1, ceili(count * 0.95) - 1)], _frames[count - 1], over33, over50, over100]
	_frames.clear()
	return "%s | NPC distance <30/30-60/60+ %d/%d/%d | patrol %d dealer %d police %d gang %d | sampled churn %s" % [timing, near, mid, far, patrol, dealer, police, gang, churn]

func _difference(a: Dictionary, b: Dictionary) -> int:
	var count := 0
	for id in a:
		if not b.has(id):
			count += 1
	return count

# Optional public API: report exclusive elapsed microseconds, not cumulative totals.
func _record_cost(mod_id: String, elapsed_us: int) -> void:
	if mod_id.is_empty() or mod_id.length() > 128 or elapsed_us < 0:
		return
	if not _api_totals.has(mod_id) and _api_totals.size() >= 256:
		return
	_api_totals[mod_id] = int(_api_totals.get(mod_id, 0)) + elapsed_us

func _sample_api() -> String:
	var now := Time.get_ticks_usec()
	var seconds := float(now - _api_at) / 1000000.0
	var parts := PackedStringArray()
	for id in _api_totals:
		if _api_previous.has(id) and seconds > 0.0:
			parts.append("%s %.2f" % [id, float(int(_api_totals[id]) - int(_api_previous[id])) / 1000.0 / seconds])
	_api_previous = _api_totals.duplicate()
	_api_at = now
	return ", ".join(parts)

func _begin_scan() -> void:
	_scan_stack.clear()
	_scan_stack.append(get_tree().root.get_instance_id())
	_scan_lights = 0
	_scan_shadows = 0
	_scan_bodies = 0
	_scan_cost = 0
	_scan_mods.clear()
	_scan_running = true

func _scan_slice() -> void:
	var started := Time.get_ticks_usec()
	while not _scan_stack.is_empty():
		var id: int = _scan_stack.pop_back()
		var node := instance_from_id(id) as Node
		if is_instance_valid(node) and node.is_inside_tree():
			for child: Node in node.get_children(true):
				_scan_stack.append(child.get_instance_id())
			if node is Light3D and not node is DirectionalLight3D:
				var light := node as Light3D
				if light.is_visible_in_tree():
					_scan_lights += 1
					if light.shadow_enabled:
						_scan_shadows += 1
			if node is PhysicsBody3D:
				_scan_bodies += 1
			var script: Script = node.get_script() as Script
			if script != null:
				var path := script.resource_path
				if path.begins_with("res://mods/"):
					var owner_id := path.get_slice("/", 3)
					if not owner_id.is_empty():
						var counts: Array = _scan_mods.get(owner_id, [0, 0, 0])
						counts[0] += 1
						if node.can_process() and node.is_processing():
							counts[1] += 1
						if node.can_process() and node.is_physics_processing():
							counts[2] += 1
						_scan_mods[owner_id] = counts
		if Time.get_ticks_usec() - started >= SCAN_BUDGET_US:
			break
	var spent := Time.get_ticks_usec() - started
	_scan_cost += spent
	_slice_total += float(spent) / 1000.0
	_slice_peak = maxf(_slice_peak, float(spent) / 1000.0)
	if _scan_stack.is_empty():
		_scan_running = false
		_light_left = 30.0
		_lights = _scan_lights
		_shadowed = _scan_shadows
		_body_snapshot = _scan_bodies
		_light_scan_ms = float(_scan_cost) / 1000.0
		_light_sample_us = Time.get_ticks_usec()
		var parts := PackedStringArray()
		for owner_id in _scan_mods:
			var counts: Array = _scan_mods[owner_id]
			var previous: Array = _mod_snapshot.get(owner_id, counts)
			var version := str(_version_cache.get(owner_id, "unknown"))
			var manifest := "res://mods/%s/mod.json" % owner_id
			if not _version_cache.has(owner_id) and FileAccess.file_exists(manifest):
				var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(manifest))
				if data is Dictionary:
					version = str(data.get("version", "unknown"))
			_version_cache[owner_id] = version
			parts.append("%s v%s nodes=%d change=%d process=%d physics=%d" % [owner_id, version, counts[0], counts[0] - previous[0], counts[1], counts[2]])
		for owner_id in _mod_snapshot:
			if not _scan_mods.has(owner_id):
				parts.append("%s no longer observed" % owner_id)
		var changed := _mod_snapshot.size() != _scan_mods.size()
		for owner_id in _scan_mods:
			if not _mod_snapshot.has(owner_id):
				changed = true
		_mod_snapshot = _scan_mods.duplicate(true)
		_mod_log_age += 1
		if changed or _mod_log_age >= 4:
			_mod_log_age = 0
			print("[Probe Mods] observed script owners (activity, not CPU cost): ", "; ".join(parts))

# Timings are independent engine snapshots, not additive or proof of causation.
func _bottleneck(fps: float, cpu: float, physics: float, gpu: float) -> String:
	var frame := 1000.0 / maxf(fps, 1.0)
	if gpu <= 0.0:
		return "GPU timing unavailable"
	var cpu_hint := maxf(cpu, physics)
	if gpu >= frame * 0.75 and gpu > cpu_hint * 1.25:
		return "GPU pressure"
	if cpu_hint >= frame * 0.75 and cpu_hint > gpu * 1.25:
		return "CPU pressure"
	return "mixed or inconclusive"

func _session_summary() -> void:
	if _session_frames > 0:
		print("[Probe Summary] frames %d | measured %.1fs | mean %.2fms | peak %.2fms | >33ms %d | >50ms %d | repeated slow windows %d/%d | hints %s" % [_session_frames, _session_ms / 1000.0, _session_ms / _session_frames, _session_peak, _session_slow, _session_severe, _session_stutter_windows, _session_windows, str(_session_classes)])
	_session_frames = 0
	_session_ms = 0.0
	_session_peak = 0.0
	_session_slow = 0
	_session_severe = 0
	_session_windows = 0
	_session_stutter_windows = 0
	_window_slow = 0
	_session_classes.clear()

func _exit_tree() -> void:
	_gpu_scan.stop()
	_session_summary()
	if Engine.has_meta(API_KEY):
		Engine.remove_meta(API_KEY)
	if Engine.has_meta(&"hood_probe_queries"):
		Engine.remove_meta(&"hood_probe_queries")
