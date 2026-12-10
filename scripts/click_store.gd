class_name ClickStore
extends RefCounted

const STATE_PATH := "user://state.json"
const SAVE_DEBOUNCE_MSEC := 2000
const MIN_SCALE := 0.5
const MAX_SCALE := 2.0
const VALID_STAGE_MODES := ["idle", "sing", "keyboard", "drums"]
const DEFAULT_MODEL_KEY := "placeholder"
const MAX_STORED_PITCH_OFFSET_DEG := 120.0
const ANGLE_EPSILON_DEG := 0.05

var total: int = 0
var daily: Dictionary = {}
var last_vrm_path: String = ""
var count_all_buttons: bool = true
var window_position: Vector2i = Vector2i(-1, -1)
var model_scale: float = 1.0
var stage_mode: String = "idle"
var view_angles: Dictionary = {}
var target_fps: int = 60
var always_on_top: bool = true
var drag_enabled: bool = true
var snap_to_bottom: bool = false
var show_effects: bool = true
var auto_hide_counter: bool = false

var _dirty: bool = false
var _dirty_since_msec: int = 0


static func today_key() -> String:
	var d := Time.get_date_dict_from_system()
	return "%04d-%02d-%02d" % [int(d["year"]), int(d["month"]), int(d["day"])]


func load_state() -> void:
	if not FileAccess.file_exists(STATE_PATH):
		return
	var file := FileAccess.open(STATE_PATH, FileAccess.READ)
	if file == null:
		push_warning("ClickStore: failed to open state file: %s" % FileAccess.get_open_error())
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		push_warning("ClickStore: invalid state JSON, using defaults")
		return

	var data: Dictionary = parsed
	total = maxi(0, int(data.get("total", 0)))
	count_all_buttons = bool(data.get("count_all_buttons", true))
	last_vrm_path = str(data.get("last_vrm_path", ""))
	model_scale = clampf(float(data.get("model_scale", 1.0)), MIN_SCALE, MAX_SCALE)
	var raw_mode := str(data.get("stage_mode", "idle"))
	stage_mode = raw_mode if VALID_STAGE_MODES.has(raw_mode) else "idle"
	target_fps = StageTheme.sanitize_fps(int(data.get("target_fps", 60)))
	always_on_top = bool(data.get("always_on_top", true))
	drag_enabled = bool(data.get("drag_enabled", true))
	snap_to_bottom = bool(data.get("snap_to_bottom", false))
	show_effects = bool(data.get("show_effects", true))
	auto_hide_counter = bool(data.get("auto_hide_counter", false))

	daily.clear()
	var raw_daily: Variant = data.get("daily", {})
	if typeof(raw_daily) == TYPE_DICTIONARY:
		for k in (raw_daily as Dictionary).keys():
			daily[str(k)] = maxi(0, int(raw_daily[k]))

	var raw_pos: Variant = data.get("window_position", null)
	if typeof(raw_pos) == TYPE_ARRAY and (raw_pos as Array).size() == 2:
		window_position = Vector2i(int(raw_pos[0]), int(raw_pos[1]))

	view_angles.clear()
	var raw_angles: Variant = data.get("view_angles", {})
	if typeof(raw_angles) == TYPE_DICTIONARY:
		var angles_dict := raw_angles as Dictionary
		for raw_model_key in angles_dict.keys():
			var trimmed_key := str(raw_model_key).strip_edges()
			if trimmed_key.is_empty():
				continue
			var raw_per_model: Variant = angles_dict[raw_model_key]
			if typeof(raw_per_model) != TYPE_DICTIONARY:
				continue
			var model_key := normalize_model_key(trimmed_key)
			var per_model_dict := raw_per_model as Dictionary
			for raw_stage_key in per_model_dict.keys():
				var mode_key := str(raw_stage_key)
				if not VALID_STAGE_MODES.has(mode_key):
					continue
				var pair: Variant = per_model_dict[raw_stage_key]
				if typeof(pair) != TYPE_ARRAY or (pair as Array).size() != 2:
					continue
				var pair_arr := pair as Array
				var tx := typeof(pair_arr[0])
				var ty := typeof(pair_arr[1])
				if (tx != TYPE_INT and tx != TYPE_FLOAT) or (ty != TYPE_INT and ty != TYPE_FLOAT):
					continue
				var sanitized := _sanitize_view_angle(Vector2(float(pair_arr[0]), float(pair_arr[1])))
				if sanitized == Vector2.ZERO:
					continue
				if not view_angles.has(model_key):
					view_angles[model_key] = {}
				(view_angles[model_key] as Dictionary)[mode_key] = sanitized


static func normalize_model_key(raw_path: String) -> String:
	var trimmed := raw_path.strip_edges()
	if trimmed.is_empty() or trimmed.to_lower() == DEFAULT_MODEL_KEY:
		return DEFAULT_MODEL_KEY
	var resolved := ProjectSettings.globalize_path(trimmed) if (trimmed.begins_with("res://") or trimmed.begins_with("user://")) else trimmed
	var normalized := resolved.replace("\\", "/").simplify_path()
	if OS.has_feature("windows"):
		normalized = normalized.to_lower()
	return normalized


static func _sanitize_view_angle(raw_angle: Vector2) -> Vector2:
	if not is_finite(raw_angle.x) or not is_finite(raw_angle.y):
		return Vector2.ZERO
	var yaw := wrapf(snappedf(raw_angle.x, 0.1), -180.0, 180.0)
	var pitch := clampf(snappedf(raw_angle.y, 0.1), -MAX_STORED_PITCH_OFFSET_DEG, MAX_STORED_PITCH_OFFSET_DEG)
	if absf(yaw) < ANGLE_EPSILON_DEG:
		yaw = 0.0
	if absf(pitch) < ANGLE_EPSILON_DEG:
		pitch = 0.0
	return Vector2(yaw, pitch)


func record_click(button_code: String) -> bool:
	if button_code != "L" and not count_all_buttons:
		return false
	if button_code != "L" and button_code != "R" and button_code != "M":
		return false
	var key := today_key()
	daily[key] = int(daily.get(key, 0)) + 1
	total += 1
	mark_dirty()
	return true


func get_today_count() -> int:
	return int(daily.get(today_key(), 0))


func reset_today() -> void:
	daily[today_key()] = 0
	mark_dirty()
	flush()


func set_last_vrm_path(path: String) -> void:
	if last_vrm_path != path:
		last_vrm_path = path
		mark_dirty()
		flush()


func set_count_all_buttons(enabled: bool) -> void:
	if count_all_buttons != enabled:
		count_all_buttons = enabled
		mark_dirty()
		flush()


func set_window_position(pos: Vector2i) -> void:
	if window_position != pos:
		window_position = pos
		mark_dirty()


func set_model_scale(value: float) -> void:
	var clamped := clampf(value, MIN_SCALE, MAX_SCALE)
	if not is_equal_approx(model_scale, clamped):
		model_scale = clamped
		mark_dirty()


func set_stage_mode(mode: String) -> void:
	var normalized := mode if VALID_STAGE_MODES.has(mode) else "idle"
	if stage_mode != normalized:
		stage_mode = normalized
		mark_dirty()
		flush()


func set_target_fps(fps: int) -> void:
	var sanitized := StageTheme.sanitize_fps(fps)
	if target_fps != sanitized:
		target_fps = sanitized
		mark_dirty()
		flush()


func set_always_on_top(enabled: bool) -> void:
	if always_on_top != enabled:
		always_on_top = enabled
		mark_dirty()
		flush()


func set_drag_enabled(enabled: bool) -> void:
	if drag_enabled != enabled:
		drag_enabled = enabled
		mark_dirty()
		flush()


func set_snap_to_bottom(enabled: bool) -> void:
	if snap_to_bottom != enabled:
		snap_to_bottom = enabled
		mark_dirty()
		flush()


func set_show_effects(enabled: bool) -> void:
	if show_effects != enabled:
		show_effects = enabled
		mark_dirty()
		flush()


func set_auto_hide_counter(enabled: bool) -> void:
	if auto_hide_counter != enabled:
		auto_hide_counter = enabled
		mark_dirty()
		flush()


func get_view_angle(model_key: String, mode: String) -> Vector2:
	if not VALID_STAGE_MODES.has(mode):
		return Vector2.ZERO
	var key := normalize_model_key(model_key)
	var per_model: Variant = view_angles.get(key, null)
	if typeof(per_model) != TYPE_DICTIONARY:
		return Vector2.ZERO
	return (per_model as Dictionary).get(mode, Vector2.ZERO) as Vector2


func has_view_angle(model_key: String, mode: String) -> bool:
	return get_view_angle(model_key, mode) != Vector2.ZERO


func set_view_angle(model_key: String, mode: String, angle_deg: Vector2, immediate: bool = false) -> void:
	if not VALID_STAGE_MODES.has(mode):
		return
	var key := normalize_model_key(model_key)
	var sanitized := _sanitize_view_angle(angle_deg)
	var current := get_view_angle(key, mode)
	if current.is_equal_approx(sanitized):
		if immediate:
			flush()
		return
	if sanitized == Vector2.ZERO:
		var per_model := view_angles[key] as Dictionary
		per_model.erase(mode)
		if per_model.is_empty():
			view_angles.erase(key)
	else:
		if not view_angles.has(key):
			view_angles[key] = {}
		(view_angles[key] as Dictionary)[mode] = sanitized
	mark_dirty()
	if immediate:
		flush()


func reset_view_angle(model_key: String, mode: String) -> bool:
	if not has_view_angle(model_key, mode):
		return false
	set_view_angle(model_key, mode, Vector2.ZERO, true)
	return true


func mark_dirty() -> void:
	if not _dirty:
		_dirty = true
		_dirty_since_msec = Time.get_ticks_msec()


func tick_autosave(now_msec: int) -> void:
	if _dirty and now_msec - _dirty_since_msec >= SAVE_DEBOUNCE_MSEC:
		flush()


func flush() -> void:
	if not _dirty:
		return
	_dirty_since_msec = Time.get_ticks_msec()
	var serialized_angles := {}
	for model_key in view_angles.keys():
		var per_model := view_angles[model_key] as Dictionary
		if per_model.is_empty():
			continue
		var out_modes := {}
		for mode_key in per_model.keys():
			var angle := per_model[mode_key] as Vector2
			out_modes[mode_key] = [snappedf(angle.x, 0.1), snappedf(angle.y, 0.1)]
		if not out_modes.is_empty():
			serialized_angles[model_key] = out_modes
	var payload := {
		"total": total,
		"daily": daily,
		"last_vrm_path": last_vrm_path,
		"count_all_buttons": count_all_buttons,
		"window_position": [window_position.x, window_position.y],
		"model_scale": snappedf(model_scale, 0.01),
		"stage_mode": stage_mode,
		"view_angles": serialized_angles,
		"target_fps": target_fps,
		"always_on_top": always_on_top,
		"drag_enabled": drag_enabled,
		"snap_to_bottom": snap_to_bottom,
		"show_effects": show_effects,
		"auto_hide_counter": auto_hide_counter,
	}
	var tmp_path := STATE_PATH + ".tmp"
	var file := FileAccess.open(tmp_path, FileAccess.WRITE)
	if file == null:
		push_warning("ClickStore: failed to write temp state: %s" % FileAccess.get_open_error())
		return
	var written := file.store_string(JSON.stringify(payload, "\t"))
	file.flush()
	var write_error := file.get_error()
	file.close()
	if not written or write_error != OK:
		push_warning("ClickStore: failed to write temp state: %s" % write_error)
		return

	var tmp_abs := ProjectSettings.globalize_path(tmp_path)
	var dst_abs := ProjectSettings.globalize_path(STATE_PATH)
	var err: int
	if OS.has_feature("windows"):
		# Windows DirAccess unlinks the old file before renaming onto it.
		var hook := GlobalClickListener.resolve_hook_executable()
		err = OS.execute(hook, PackedStringArray(["--replace-state", tmp_abs, dst_abs]))
	else:
		err = DirAccess.rename_absolute(tmp_abs, dst_abs)
	if err == OK:
		_dirty = false
	else:
		push_warning("ClickStore: failed to replace state file: %s" % err)
