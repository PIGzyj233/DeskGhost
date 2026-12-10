class_name ClickVfxLayer
extends Control

const MAX_POOL := 10
const LIFETIME_SEC := 0.92
const BURST_LIFETIME_SEC := 1.05
const RISE_SPEED_PX := 36.0
const COALESCE_WINDOW_SEC := 0.06
const PAD_TOP := 32.0
const PAD_BOTTOM := 96.0

var _pool: Array[Dictionary] = []
var _rng := RandomNumberGenerator.new()
var _side_sign := -1.0
var _last_click_entry: int = -1


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	_rng.randomize()
	var font := StageTheme.make_sans_font(600)
	for _i in range(MAX_POOL):
		var box := HBoxContainer.new()
		box.visible = false
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.alignment = BoxContainer.ALIGNMENT_CENTER
		box.add_theme_constant_override("separation", 3)

		var icon := TextureRect.new()
		icon.custom_minimum_size = Vector2(16, 16)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(icon)

		var label := Label.new()
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.add_theme_font_override("font", font)
		label.add_theme_font_size_override("font_size", 14)
		label.add_theme_constant_override("outline_size", 3)
		label.add_theme_color_override("font_outline_color", Color(0.08, 0.09, 0.14, 0.90))
		label.add_theme_constant_override("shadow_outline_size", 2)
		label.add_theme_constant_override("shadow_offset_x", 0)
		label.add_theme_constant_override("shadow_offset_y", 1)
		label.add_theme_color_override("font_shadow_color", Color(0.05, 0.06, 0.10, 0.42))
		box.add_child(label)

		add_child(box)
		_pool.append({
			"node": box,
			"icon": icon,
			"label": label,
			"active": false,
			"elapsed": 0.0,
			"duration": LIFETIME_SEC,
			"origin": Vector2.ZERO,
			"drift_x": 0.0,
			"rise_speed": RISE_SPEED_PX,
			"sway_amp": 5.0,
			"sway_phase": 0.0,
			"icon_only": false,
			"amount": 1,
			"metric": "",
		})


func _process(delta: float) -> void:
	for i in range(_pool.size()):
		var entry := _pool[i]
		if not bool(entry["active"]):
			continue
		var elapsed := float(entry["elapsed"]) + delta
		var duration := float(entry["duration"])
		if elapsed >= duration:
			entry["active"] = false
			(entry["node"] as HBoxContainer).visible = false
			if _last_click_entry == i:
				_last_click_entry = -1
			continue
		entry["elapsed"] = elapsed
		_apply_entry_frame(entry)


func spawn_click(anchor_pos: Vector2, canvas_size: Vector2, mode: String, tier_index: int) -> void:
	var metric := StageTheme.get_metric_word(mode)
	if _last_click_entry >= 0 and _last_click_entry < _pool.size():
		var recent := _pool[_last_click_entry]
		if bool(recent["active"]) and not bool(recent["icon_only"]) \
				and float(recent["elapsed"]) <= COALESCE_WINDOW_SEC \
				and str(recent["metric"]) == metric:
			var next_amount := int(recent["amount"]) + 1
			recent["amount"] = next_amount
			recent["elapsed"] = minf(float(recent["elapsed"]), 0.04)
			var recent_label := recent["label"] as Label
			recent_label.text = "%s+%d" % [metric, next_amount]
			(recent["node"] as HBoxContainer).reset_size()
			_apply_entry_frame(recent)
			return

	var tier := StageTheme.get_tier_info(tier_index)
	var accent := tier["accent"] as Color
	var slot := _acquire_slot()
	var entry := _pool[slot]
	var box := entry["node"] as HBoxContainer
	var icon := entry["icon"] as TextureRect
	var label := entry["label"] as Label

	icon.texture = _pick_tier_vfx_texture(tier)
	icon.visible = icon.texture != null
	icon.custom_minimum_size = Vector2(16, 16)
	label.visible = true
	label.text = "%s+1" % metric
	label.add_theme_color_override("font_color", StageTheme.TEXT_PRIMARY.lerp(accent, 0.28))

	box.reset_size()
	var half_w := maxf(34.0, box.get_combined_minimum_size().x * 0.5)
	_side_sign = -_side_sign
	var spread_min := clampf(canvas_size.x * 0.17, 36.0, 120.0)
	var spread_max := clampf(canvas_size.x * 0.23, 52.0, 160.0)
	var raw_x := anchor_pos.x + _side_sign * _rng.randf_range(spread_min, spread_max)
	var raw_y := anchor_pos.y + _rng.randf_range(-44.0, -10.0)
	var min_x := minf(canvas_size.x * 0.5, half_w + 10.0)
	var max_x := maxf(min_x, canvas_size.x - min_x)
	var max_y := maxf(PAD_TOP, canvas_size.y - PAD_BOTTOM)

	entry["active"] = true
	entry["elapsed"] = 0.0
	entry["duration"] = LIFETIME_SEC
	entry["origin"] = Vector2(clampf(raw_x, min_x, max_x), clampf(raw_y, PAD_TOP, max_y))
	entry["drift_x"] = _side_sign * _rng.randf_range(4.0, 12.0)
	entry["rise_speed"] = RISE_SPEED_PX
	entry["sway_amp"] = _rng.randf_range(3.0, 6.0)
	entry["sway_phase"] = _rng.randf_range(0.0, TAU)
	entry["icon_only"] = false
	entry["amount"] = 1
	entry["metric"] = metric
	_last_click_entry = slot

	box.visible = true
	_apply_entry_frame(entry)


func spawn_tier_up(anchor_pos: Vector2, canvas_size: Vector2, tier_index: int) -> void:
	var tier := StageTheme.get_tier_info(tier_index)
	var offsets := [
		Vector2(-94.0, -34.0),
		Vector2(-58.0, -76.0),
		Vector2(58.0, -76.0),
		Vector2(94.0, -34.0),
	]
	for i in range(offsets.size()):
		var slot := _acquire_slot()
		var entry := _pool[slot]
		var box := entry["node"] as HBoxContainer
		var icon := entry["icon"] as TextureRect
		var label := entry["label"] as Label
		var vfx_indices := tier["vfx"] as Array
		var icon_idx := int(vfx_indices[i % vfx_indices.size()])
		icon.texture = StageTheme.load_icon(str(StageTheme.VFX_ICON_PATHS[icon_idx]), 20)
		if icon.texture == null:
			continue
		icon.visible = true
		icon.custom_minimum_size = Vector2(20, 20)
		label.visible = false
		box.reset_size()

		var offset := offsets[i] as Vector2
		var clamped := Vector2(
			clampf(anchor_pos.x + offset.x, 22.0, maxf(22.0, canvas_size.x - 22.0)),
			clampf(anchor_pos.y + offset.y, 26.0, maxf(26.0, canvas_size.y - PAD_BOTTOM))
		)
		entry["active"] = true
		entry["elapsed"] = 0.0
		entry["duration"] = BURST_LIFETIME_SEC
		entry["origin"] = clamped
		entry["drift_x"] = signf(offset.x) * 18.0
		entry["rise_speed"] = 30.0
		entry["sway_amp"] = 3.5
		entry["sway_phase"] = float(i) * 1.1
		entry["icon_only"] = true
		entry["amount"] = 0
		entry["metric"] = ""
		box.visible = true
		_apply_entry_frame(entry)


func clear_all() -> void:
	_last_click_entry = -1
	for entry in _pool:
		entry["active"] = false
		(entry["node"] as HBoxContainer).visible = false


func _acquire_slot() -> int:
	var oldest_idx := 0
	var oldest_ratio := -1.0
	for i in range(_pool.size()):
		if not bool(_pool[i]["active"]):
			return i
		var ratio := float(_pool[i]["elapsed"]) / maxf(0.01, float(_pool[i]["duration"]))
		if ratio > oldest_ratio:
			oldest_ratio = ratio
			oldest_idx = i
	if _last_click_entry == oldest_idx:
		_last_click_entry = -1
	return oldest_idx


func _pick_tier_vfx_texture(tier: Dictionary) -> Texture2D:
	var choices := tier["vfx"] as Array
	var icon_idx := int(choices[_rng.randi_range(0, choices.size() - 1)])
	return StageTheme.load_icon(str(StageTheme.VFX_ICON_PATHS[icon_idx]), 16)


func _apply_entry_frame(entry: Dictionary) -> void:
	var box := entry["node"] as HBoxContainer
	var elapsed := float(entry["elapsed"])
	var duration := float(entry["duration"])
	var t := clampf(elapsed / maxf(0.01, duration), 0.0, 1.0)
	var origin := entry["origin"] as Vector2
	var drift_x := float(entry["drift_x"]) * t
	var sway_x := sin(elapsed * 5.2 + float(entry["sway_phase"])) * float(entry["sway_amp"]) * t
	var rise_y := float(entry["rise_speed"]) * elapsed
	var box_size := box.get_combined_minimum_size()
	box.position = (origin + Vector2(drift_x + sway_x - box_size.x * 0.5, -rise_y - box_size.y * 0.5)).round()
	box.pivot_offset = (box_size * 0.5).round()

	var pop_scale := 1.0
	if t < 0.16:
		pop_scale = lerpf(0.76, 1.06, ease(t / 0.16, 0.45))
	elif t < 0.30:
		pop_scale = lerpf(1.06, 1.0, (t - 0.16) / 0.14)
	box.scale = Vector2(pop_scale, pop_scale)

	var alpha := 1.0
	if t < 0.10:
		alpha = t / 0.10
	elif t > 0.52:
		alpha = 1.0 - ease((t - 0.52) / 0.48, 1.8)
	box.modulate = Color(1.0, 1.0, 1.0, clampf(alpha, 0.0, 1.0))
