class_name ClickStore
extends RefCounted

const STATE_PATH := "user://state.json"
const SAVE_DEBOUNCE_MSEC := 2000
const MIN_SCALE := 0.5
const MAX_SCALE := 2.0
const VALID_STAGE_MODES := ["idle", "sing", "keyboard", "drums"]

var total: int = 0
var daily: Dictionary = {}
var last_vrm_path: String = ""
var count_all_buttons: bool = true
var window_position: Vector2i = Vector2i(-1, -1)
var model_scale: float = 1.0
var stage_mode: String = "idle"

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

	daily.clear()
	var raw_daily: Variant = data.get("daily", {})
	if typeof(raw_daily) == TYPE_DICTIONARY:
		for k in (raw_daily as Dictionary).keys():
			daily[str(k)] = maxi(0, int(raw_daily[k]))

	var raw_pos: Variant = data.get("window_position", null)
	if typeof(raw_pos) == TYPE_ARRAY and (raw_pos as Array).size() == 2:
		window_position = Vector2i(int(raw_pos[0]), int(raw_pos[1]))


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
	var payload := {
		"total": total,
		"daily": daily,
		"last_vrm_path": last_vrm_path,
		"count_all_buttons": count_all_buttons,
		"window_position": [window_position.x, window_position.y],
		"model_scale": snappedf(model_scale, 0.01),
		"stage_mode": stage_mode,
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
