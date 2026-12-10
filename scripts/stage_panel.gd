class_name StagePanel
extends PopupPanel

signal stage_mode_selected(mode: String)
signal scale_changed(value: float, immediate: bool)
signal fps_selected(fps: int)
signal always_on_top_toggled(enabled: bool)
signal drag_enabled_toggled(enabled: bool)
signal show_effects_toggled(enabled: bool)
signal count_all_buttons_toggled(enabled: bool)
signal snap_to_bottom_toggled(enabled: bool)
signal auto_hide_counter_toggled(enabled: bool)
signal auto_start_toggled(enabled: bool)
signal load_vrm_requested()
signal reset_view_angle_requested()
signal reset_today_requested()
signal toggle_quiet_requested()
signal open_data_dir_requested()
signal quit_requested()

const PANEL_WIDTH := 424.0
const SCREEN_PADDING_PX := 12
const ANCHOR_GAP_PX := 10


class MilestoneRail:
	extends Control

	var progress: float = 0.0
	var active_tier: int = 0
	var accent: Color = Color(0.788, 0.820, 0.863, 1.0)
	var glow: Color = Color(0.910, 0.941, 0.992, 0.55)

	func _init() -> void:
		custom_minimum_size = Vector2(0, 16)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var count := StageTheme.TIERS.size()
		if count < 2 or size.x <= 4.0:
			return
		var cy := size.y * 0.5
		var start_x := size.x * (0.5 / float(count))
		var end_x := size.x * ((float(count) - 0.5) / float(count))
		var fill_x := lerpf(start_x, end_x, clampf(progress, 0.0, 1.0))

		var track_color := Color(1.0, 1.0, 1.0, 0.14)
		draw_circle(Vector2(start_x, cy), 1.5, track_color)
		draw_circle(Vector2(end_x, cy), 1.5, track_color)
		draw_line(Vector2(start_x, cy), Vector2(end_x, cy), track_color, 3.0, true)

		if fill_x > start_x + 0.5:
			var glow_col := Color(glow.r, glow.g, glow.b, 0.34)
			draw_line(Vector2(start_x, cy), Vector2(fill_x, cy), glow_col, 6.5, true)
			draw_circle(Vector2(start_x, cy), 1.5, accent)
			draw_line(Vector2(start_x, cy), Vector2(fill_x, cy), accent, 3.0, true)

		for i in range(count):
			var nx := size.x * ((float(i) + 0.5) / float(count))
			var center := Vector2(nx, cy)
			if i == active_tier:
				draw_circle(center, 6.8, Color(glow.r, glow.g, glow.b, 0.34))
				draw_circle(center, 4.4, accent)
				draw_circle(center, 1.8, StageTheme.TEXT_PRIMARY)
			elif i < active_tier:
				draw_circle(center, 3.5, accent)
			else:
				draw_circle(center, 3.2, Color(0.22, 0.25, 0.33, 0.96))
				draw_circle(center, 1.5, Color(1.0, 1.0, 1.0, 0.24))


var _card: PanelContainer = null
var _card_style: StyleBoxFlat = null
var _header_icon: TextureRect = null
var _status_dot_style: StyleBoxFlat = null
var _status_label: Label = null
var _section_bars: Array[ColorRect] = []

var _stat_card_style: StyleBoxFlat = null
var _stat_caption: Label = null
var _stat_value: Label = null
var _stat_total: Label = null
var _stat_tier_pill: Label = null
var _stat_tier_style: StyleBoxFlat = null

var _tier_tags: Array[Label] = []
var _tier_tag_styles: Array[StyleBoxFlat] = []
var _tier_frames: Array[PanelContainer] = []
var _tier_icons: Array[TextureRect] = []
var _tier_numbers: Array[Label] = []
var _tier_columns: Array[VBoxContainer] = []
var _rail: MilestoneRail = null

var _mode_buttons: Dictionary = {} # mode -> Button
var _mode_labels: Dictionary = {} # mode -> Label
var _scale_slider: HSlider = null
var _scale_fill_style: StyleBoxFlat = null
var _scale_value_btn: Button = null
var _fps_buttons: Dictionary = {} # int -> Button
var _toggle_pairs: Dictionary = {} # key -> {"off": Button, "on": Button}

var _reset_angle_btn: Button = null
var _load_vrm_btn: Button = null
var _open_data_dir_btn: Button = null
var _quiet_btn: Button = null
var _footer_buttons: Array[Button] = []
var _stat_card: PanelContainer = null
var _settings_heading_label: Label = null
var _scale_label: Label = null
var _toggles_grid: GridContainer = null
var _toggle_strips: Dictionary = {} # key -> PanelContainer
var _mobile_mode := false
var _syncing := false
var _last_accent := StageTheme.RIM_BASE


func _ready() -> void:
	set_process(false)
	borderless = true
	transparent = true
	transparent_bg = true
	wrap_controls = true
	add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	_build_ui()


func set_mobile_mode(enabled: bool) -> void:
	_mobile_mode = enabled
	if _card == null:
		return
	_settings_heading_label.text = "画面设置" if enabled else "桌宠设置"
	_scale_label.text = "角色缩放" if enabled else "组件尺寸"
	_toggles_grid.columns = 1 if enabled else 2
	for key in ["always_on_top", "drag_enabled", "count_all_buttons", "snap_to_bottom", "auto_hide_counter", "auto_start"]:
		if _toggle_strips.has(key):
			(_toggle_strips[key] as Control).visible = not enabled
	_load_vrm_btn.visible = not enabled
	_open_data_dir_btn.visible = not enabled
	_stat_card.custom_minimum_size = Vector2(94, 92) if enabled else Vector2(104, 98)
	var frame_px := 40 if enabled else 46
	var icon_px := 30 if enabled else 36
	for i in range(_tier_frames.size()):
		_tier_frames[i].custom_minimum_size = Vector2(frame_px, frame_px)
		_tier_icons[i].custom_minimum_size = Vector2(icon_px, icon_px)
	for btn in _footer_buttons:
		btn.custom_minimum_size.y = 32.0 if enabled else 0.0


func popup_mobile(viewport_size: Vector2) -> void:
	var max_w := maxf(280.0, viewport_size.x - 24.0)
	_card.custom_minimum_size.x = minf(max_w, PANEL_WIDTH)
	reset_size()
	var panel_size := Vector2i(
		mini(size.x, roundi(max_w)),
		mini(size.y, maxi(200, roundi(viewport_size.y - 24.0)))
	)
	var origin := Vector2i(((viewport_size - Vector2(panel_size)) * 0.5).round()).maxi(12)
	popup(Rect2i(origin, panel_size))


func popup_near(anchor_rect: Rect2i) -> void:
	set_flag(Window.FLAG_TRANSPARENT, true)
	set_flag(Window.FLAG_BORDERLESS, true)
	reset_size()
	var panel_size := size
	var screen := _find_screen(anchor_rect)
	var usable := DisplayServer.screen_get_usable_rect(screen)
	var pos := Vector2i(
		anchor_rect.position.x + anchor_rect.size.x - panel_size.x,
		anchor_rect.position.y - panel_size.y - ANCHOR_GAP_PX
	)
	if usable.has_area():
		if pos.y < usable.position.y + SCREEN_PADDING_PX:
			pos.y = anchor_rect.end.y + ANCHOR_GAP_PX
		var min_pos := usable.position + Vector2i.ONE * SCREEN_PADDING_PX
		var max_pos := usable.end - panel_size - Vector2i.ONE * SCREEN_PADDING_PX
		if max_pos.x < min_pos.x:
			max_pos.x = min_pos.x
		if max_pos.y < min_pos.y:
			max_pos.y = min_pos.y
		pos = pos.clamp(min_pos, max_pos)
	position = pos
	popup()


func sync_state(state: Dictionary) -> void:
	if _card == null:
		return
	_syncing = true

	var today := maxi(0, int(state.get("today", 0)))
	var total := maxi(0, int(state.get("total", 0)))
	var mode := str(state.get("stage_mode", "idle"))
	var tier_idx := StageTheme.get_tier_index(today)
	var tier := StageTheme.get_tier_info(tier_idx)
	var accent := tier["accent"] as Color
	var glow := tier["glow"] as Color
	_last_accent = accent

	_card_style.border_color = StageTheme.RIM_BASE.lerp(Color(accent.r, accent.g, accent.b, 0.34), 0.45)
	_header_icon.texture = StageTheme.load_icon(str(tier["icon"]))
	_header_icon.visible = _header_icon.texture != null
	for bar in _section_bars:
		bar.color = accent

	var hook_state := str(state.get("hook_state", "starting"))
	if hook_state == "ready":
		_status_dot_style.bg_color = StageTheme.STATUS_READY
		_status_label.text = "触控互动" if _mobile_mode else "监听中"
		_status_label.add_theme_color_override("font_color", StageTheme.TEXT_SECONDARY)
	elif hook_state == "error":
		_status_dot_style.bg_color = StageTheme.STATUS_ERROR
		_status_label.text = "已断开"
		_status_label.add_theme_color_override("font_color", StageTheme.DANGER_TEXT)
	else:
		_status_dot_style.bg_color = StageTheme.STATUS_STARTING
		_status_label.text = "启动中"
		_status_label.add_theme_color_override("font_color", StageTheme.TEXT_SECONDARY)

	_stat_card_style.border_color = Color(accent.r, accent.g, accent.b, 0.28)
	_stat_caption.text = "今日" + StageTheme.get_metric_word(mode)
	var formatted_today := "+" + StageTheme.format_int(today)
	_stat_value.text = formatted_today
	_stat_value.add_theme_font_size_override("font_size", 19 if formatted_today.length() >= 7 else 24)
	_stat_total.text = "累计 " + StageTheme.format_int(total)
	_stat_tier_pill.text = str(tier["title"])
	_stat_tier_pill.add_theme_color_override("font_color", accent.lerp(StageTheme.TEXT_PRIMARY, 0.25))
	_stat_tier_style.bg_color = Color(accent.r, accent.g, accent.b, 0.16)
	_stat_tier_style.border_color = Color(accent.r, accent.g, accent.b, 0.34)

	for i in range(StageTheme.TIERS.size()):
		var info: Dictionary = StageTheme.TIERS[i]
		var threshold := int(info["threshold"])
		var t_accent := info["accent"] as Color
		var is_active := i == tier_idx
		var reached := i <= tier_idx

		_tier_tags[i].modulate.a = 1.0 if is_active else 0.0
		_tier_tag_styles[i].bg_color = Color(t_accent.r, t_accent.g, t_accent.b, 0.94)
		var frame_bg := StageTheme.CARD_BG.lerp(t_accent, 0.18) if is_active else (
			StageTheme.CARD_BG_SUBTLE if reached else Color(0.11, 0.13, 0.18, 0.44)
		)
		var frame_border := t_accent if is_active else (
			Color(t_accent.r, t_accent.g, t_accent.b, 0.36) if reached else StageTheme.RIM_SOFT
		)
		_tier_frames[i].add_theme_stylebox_override(
			"panel",
			StageTheme.make_box(frame_bg, 12, frame_border, 2 if is_active else 1)
		)
		_tier_icons[i].modulate = Color(1.0, 1.0, 1.0, 1.0) if reached else Color(0.76, 0.80, 0.88, 0.36)
		_tier_numbers[i].add_theme_color_override(
			"font_color",
			t_accent if is_active else (StageTheme.TEXT_SECONDARY if reached else StageTheme.TEXT_MUTED)
		)
		var tip := "%s（今日 ≥ %s）" % [str(info["title"]), StageTheme.format_int(threshold)]
		if is_active:
			tip += "\n当前所在阶段"
		elif reached:
			tip += "\n今日已点亮"
		else:
			tip += "\n还差 %s 次点击解锁" % StageTheme.format_int(threshold - today)
		_tier_columns[i].tooltip_text = tip
		_tier_frames[i].tooltip_text = tip

	_rail.progress = StageTheme.get_track_progress(today)
	_rail.active_tier = tier_idx
	_rail.accent = accent
	_rail.glow = glow
	_rail.queue_redraw()

	for entry in StageTheme.STAGE_MODES:
		var m := str(entry["mode"])
		var active := m == mode
		var btn := _mode_buttons[m] as Button
		var lbl := _mode_labels[m] as Label
		var bg := StageTheme.CARD_BG.lerp(accent, 0.20) if active else StageTheme.CARD_BG_SUBTLE
		var border := Color(accent.r, accent.g, accent.b, 0.86) if active else StageTheme.RIM_SOFT
		btn.add_theme_stylebox_override("normal", StageTheme.make_box(bg, 11, border, 1, 6, 7))
		btn.add_theme_stylebox_override("hover", StageTheme.make_box(bg.lerp(Color.WHITE, 0.06), 11, border, 1, 6, 7))
		btn.add_theme_stylebox_override("pressed", StageTheme.make_box(bg.darkened(0.08), 11, border, 1, 6, 7))
		lbl.add_theme_color_override("font_color", StageTheme.TEXT_PRIMARY if active else StageTheme.TEXT_SECONDARY)

	var scale_val := float(state.get("model_scale", 1.0))
	_scale_slider.value = scale_val
	_scale_fill_style.bg_color = accent
	_scale_value_btn.text = "×%.2f" % scale_val

	var fps_val := StageTheme.sanitize_fps(int(state.get("target_fps", 60)))
	for raw_fps in StageTheme.ALLOWED_FPS:
		var fps := int(raw_fps)
		_style_segment_button(_fps_buttons[fps] as Button, fps == fps_val, accent)

	_update_toggle_visual("always_on_top", bool(state.get("always_on_top", true)), accent)
	_update_toggle_visual("drag_enabled", bool(state.get("drag_enabled", true)), accent)
	_update_toggle_visual("show_effects", bool(state.get("show_effects", true)), accent)
	_update_toggle_visual("count_all_buttons", bool(state.get("count_all_buttons", true)), accent)
	_update_toggle_visual("snap_to_bottom", bool(state.get("snap_to_bottom", false)), accent)
	_update_toggle_visual("auto_hide_counter", bool(state.get("auto_hide_counter", false)), accent)
	if _toggle_pairs.has("auto_start"):
		_update_toggle_visual("auto_start", bool(state.get("auto_start", false)), accent)

	_reset_angle_btn.disabled = not bool(state.get("has_view_angle", false))
	var has_tray := bool(state.get("has_tray", false))
	_quiet_btn.visible = has_tray
	_quiet_btn.text = "恢复桌宠" if bool(state.get("quiet", false)) else "安静模式"

	_syncing = false


func _build_ui() -> void:
	_card = PanelContainer.new()
	_card.custom_minimum_size = Vector2(PANEL_WIDTH, 0)
	_card_style = StageTheme.make_box(StageTheme.PANEL_BG, 18, StageTheme.RIM_BASE, 1)
	_card.add_theme_stylebox_override("panel", _card_style)
	add_child(_card)

	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 0)
	_card.add_child(outer)

	outer.add_child(_build_header())

	var body_margin := MarginContainer.new()
	body_margin.add_theme_constant_override("margin_left", 16)
	body_margin.add_theme_constant_override("margin_right", 16)
	body_margin.add_theme_constant_override("margin_top", 12)
	body_margin.add_theme_constant_override("margin_bottom", 12)
	outer.add_child(body_margin)

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 12)
	body_margin.add_child(body)

	body.add_child(_build_section_header("今日声光之路"))
	body.add_child(_build_progress_section())
	body.add_child(_build_section_header("演出模式"))
	body.add_child(_build_mode_row())
	var settings_header := _build_section_header("桌宠设置")
	_settings_heading_label = settings_header.get_child(0) as Label
	body.add_child(settings_header)
	body.add_child(_build_settings_section())
	body.add_child(_build_footer())


func _build_header() -> Control:
	var header := PanelContainer.new()
	header.custom_minimum_size = Vector2(0, 42)
	header.clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW
	header.add_theme_stylebox_override(
		"panel",
		StageTheme.make_top_rounded_box(StageTheme.HEADER_BG, 17, StageTheme.RIM_SOFT)
	)

	var overlay := Control.new()
	overlay.custom_minimum_size = Vector2(0, 42)
	overlay.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(overlay)

	var ornament_tex := StageTheme.load_icon(StageTheme.HEADER_ORNAMENT_PATH)
	if ornament_tex != null:
		var ornament := TextureRect.new()
		ornament.texture = ornament_tex
		ornament.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ornament.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ornament.anchor_left = 1.0
		ornament.anchor_right = 1.0
		ornament.anchor_top = 0.0
		ornament.anchor_bottom = 1.0
		ornament.offset_left = -168.0
		ornament.offset_right = -40.0
		ornament.offset_top = 2.0
		ornament.offset_bottom = -2.0
		ornament.modulate = Color(1.0, 1.0, 1.0, 0.56)
		ornament.mouse_filter = Control.MOUSE_FILTER_IGNORE
		overlay.add_child(ornament)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_right", 10)
	overlay.add_child(margin)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	margin.add_child(row)

	_header_icon = TextureRect.new()
	_header_icon.custom_minimum_size = Vector2(20, 20)
	_header_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_header_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_header_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_header_icon)

	var title := Label.new()
	title.text = "小云 · 演出台"
	title.add_theme_font_override("font", StageTheme.make_serif_font(600))
	title.add_theme_font_size_override("font_size", 14)
	title.add_theme_color_override("font_color", StageTheme.TEXT_PRIMARY)
	row.add_child(title)

	var status_chip := PanelContainer.new()
	status_chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	status_chip.add_theme_stylebox_override(
		"panel",
		StageTheme.make_box(Color(1.0, 1.0, 1.0, 0.06), 9, StageTheme.RIM_SOFT, 1, 7, 2)
	)
	var status_row := HBoxContainer.new()
	status_row.add_theme_constant_override("separation", 5)
	var dot := Panel.new()
	dot.custom_minimum_size = Vector2(6, 6)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_status_dot_style = StageTheme.make_box(StageTheme.STATUS_STARTING, 3)
	dot.add_theme_stylebox_override("panel", _status_dot_style)
	status_row.add_child(dot)

	_status_label = Label.new()
	_status_label.text = "启动中"
	_status_label.add_theme_font_override("font", StageTheme.make_sans_font(400))
	_status_label.add_theme_font_size_override("font_size", 10)
	_status_label.add_theme_color_override("font_color", StageTheme.TEXT_SECONDARY)
	status_row.add_child(_status_label)
	status_chip.add_child(status_row)
	row.add_child(status_chip)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)

	var close_btn := Button.new()
	close_btn.text = "×"
	close_btn.custom_minimum_size = Vector2(26, 26)
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	close_btn.add_theme_font_override("font", StageTheme.make_sans_font(400))
	close_btn.add_theme_font_size_override("font_size", 16)
	close_btn.add_theme_color_override("font_color", StageTheme.TEXT_SECONDARY)
	close_btn.add_theme_color_override("font_hover_color", StageTheme.TEXT_PRIMARY)
	close_btn.add_theme_stylebox_override("normal", StageTheme.make_box(Color(0, 0, 0, 0), 8))
	close_btn.add_theme_stylebox_override("hover", StageTheme.make_box(Color(1, 1, 1, 0.12), 8))
	close_btn.add_theme_stylebox_override("pressed", StageTheme.make_box(Color(1, 1, 1, 0.18), 8))
	close_btn.pressed.connect(hide)
	row.add_child(close_btn)
	return header


func _build_section_header(text: String) -> VBoxContainer:
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", 4)

	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_override("font", StageTheme.make_serif_font(600))
	lbl.add_theme_font_size_override("font_size", 13)
	lbl.add_theme_color_override("font_color", StageTheme.TEXT_PRIMARY)
	wrap.add_child(lbl)

	var line_stack := Control.new()
	line_stack.custom_minimum_size = Vector2(0, 2)
	line_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var base_line := ColorRect.new()
	base_line.color = StageTheme.RIM_SOFT
	base_line.anchor_left = 0.0
	base_line.anchor_right = 1.0
	base_line.anchor_top = 0.5
	base_line.anchor_bottom = 0.5
	base_line.offset_top = 0.0
	base_line.offset_bottom = 1.0
	line_stack.add_child(base_line)

	var accent_bar := ColorRect.new()
	accent_bar.color = StageTheme.TIERS[0]["accent"] as Color
	accent_bar.offset_left = 0.0
	accent_bar.offset_right = 56.0
	accent_bar.offset_top = 0.0
	accent_bar.offset_bottom = 2.0
	line_stack.add_child(accent_bar)
	_section_bars.append(accent_bar)

	wrap.add_child(line_stack)
	return wrap


func _build_progress_section() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.alignment = BoxContainer.ALIGNMENT_CENTER

	_stat_card = PanelContainer.new()
	_stat_card.custom_minimum_size = Vector2(104, 98)
	_stat_card_style = StageTheme.make_box(StageTheme.CARD_BG, 14, StageTheme.RIM_BASE, 1, 8, 8)
	_stat_card.add_theme_stylebox_override("panel", _stat_card_style)

	var stat_col := VBoxContainer.new()
	stat_col.alignment = BoxContainer.ALIGNMENT_CENTER
	stat_col.add_theme_constant_override("separation", 2)

	_stat_caption = Label.new()
	_stat_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_stat_caption.add_theme_font_override("font", StageTheme.make_sans_font(400))
	_stat_caption.add_theme_font_size_override("font_size", 11)
	_stat_caption.add_theme_color_override("font_color", StageTheme.TEXT_SECONDARY)
	stat_col.add_child(_stat_caption)

	_stat_value = Label.new()
	_stat_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_stat_value.add_theme_font_override("font", StageTheme.make_serif_font(600))
	_stat_value.add_theme_font_size_override("font_size", 24)
	_stat_value.add_theme_color_override("font_color", StageTheme.TEXT_PRIMARY)
	stat_col.add_child(_stat_value)

	_stat_total = Label.new()
	_stat_total.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_stat_total.add_theme_font_override("font", StageTheme.make_sans_font(400))
	_stat_total.add_theme_font_size_override("font_size", 10)
	_stat_total.add_theme_color_override("font_color", StageTheme.TEXT_MUTED)
	stat_col.add_child(_stat_total)

	var tier_gap := Control.new()
	tier_gap.custom_minimum_size = Vector2(0, 4)
	stat_col.add_child(tier_gap)

	_stat_tier_pill = Label.new()
	_stat_tier_pill.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_stat_tier_pill.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_stat_tier_pill.add_theme_font_override("font", StageTheme.make_sans_font(500))
	_stat_tier_pill.add_theme_font_size_override("font_size", 10)
	_stat_tier_style = StageTheme.make_box(Color(1, 1, 1, 0.12), 8, StageTheme.RIM_SOFT, 1, 7, 1)
	_stat_tier_pill.add_theme_stylebox_override("normal", _stat_tier_style)
	stat_col.add_child(_stat_tier_pill)

	_stat_card.add_child(stat_col)
	row.add_child(_stat_card)

	var track_col := VBoxContainer.new()
	track_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	track_col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	track_col.add_theme_constant_override("separation", 3)

	# Keep zero column separation so badge centers align exactly with MilestoneRail dots.
	var badges_row := HBoxContainer.new()
	badges_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	badges_row.add_theme_constant_override("separation", 0)

	var nums_row := HBoxContainer.new()
	nums_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nums_row.add_theme_constant_override("separation", 0)

	for info in StageTheme.TIERS:
		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_theme_constant_override("separation", 4)
		col.alignment = BoxContainer.ALIGNMENT_CENTER

		var tag := Label.new()
		tag.text = "当前"
		tag.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		tag.add_theme_font_override("font", StageTheme.make_sans_font(600))
		tag.add_theme_font_size_override("font_size", 9)
		tag.add_theme_color_override("font_color", StageTheme.DARK_INK)
		var tag_style := StageTheme.make_box(info["accent"] as Color, 6, Color(0, 0, 0, 0), 0, 6, 1)
		tag.add_theme_stylebox_override("normal", tag_style)
		col.add_child(tag)
		_tier_tags.append(tag)
		_tier_tag_styles.append(tag_style)

		var frame := PanelContainer.new()
		frame.custom_minimum_size = Vector2(46, 46)
		frame.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		var icon := TextureRect.new()
		icon.texture = StageTheme.load_icon(str(info["icon"]))
		icon.custom_minimum_size = Vector2(36, 36)
		icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		frame.add_child(icon)
		col.add_child(frame)

		badges_row.add_child(col)
		_tier_columns.append(col)
		_tier_frames.append(frame)
		_tier_icons.append(icon)

		var num := Label.new()
		num.text = str(int(info["threshold"]))
		num.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		num.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		num.add_theme_font_override("font", StageTheme.make_serif_font(500))
		num.add_theme_font_size_override("font_size", 10)
		nums_row.add_child(num)
		_tier_numbers.append(num)

	_rail = MilestoneRail.new()
	track_col.add_child(badges_row)
	track_col.add_child(_rail)
	track_col.add_child(nums_row)
	row.add_child(track_col)
	return row


func _build_mode_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	for entry in StageTheme.STAGE_MODES:
		var mode := str(entry["mode"])
		var btn := Button.new()
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(0, 60)
		btn.focus_mode = Control.FOCUS_NONE
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		btn.pressed.connect(func() -> void: stage_mode_selected.emit(mode))

		var stack := VBoxContainer.new()
		stack.set_anchors_preset(Control.PRESET_FULL_RECT)
		stack.alignment = BoxContainer.ALIGNMENT_CENTER
		stack.add_theme_constant_override("separation", 3)
		stack.mouse_filter = Control.MOUSE_FILTER_IGNORE

		var icon := TextureRect.new()
		icon.texture = StageTheme.load_icon(str(entry["icon"]))
		icon.custom_minimum_size = Vector2(28, 28)
		icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		stack.add_child(icon)

		var lbl := Label.new()
		lbl.text = str(entry["label"])
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lbl.add_theme_font_override("font", StageTheme.make_sans_font(500))
		lbl.add_theme_font_size_override("font_size", 11)
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		stack.add_child(lbl)

		btn.add_child(stack)
		row.add_child(btn)
		_mode_buttons[mode] = btn
		_mode_labels[mode] = lbl
	return row


func _build_settings_section() -> VBoxContainer:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 7)

	# Row 1: component scale slider
	var scale_strip := _make_setting_strip()
	var scale_row := HBoxContainer.new()
	scale_row.add_theme_constant_override("separation", 12)
	_scale_label = _make_setting_label("组件尺寸")
	scale_row.add_child(_scale_label)

	_scale_slider = HSlider.new()
	_scale_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scale_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_scale_slider.min_value = ClickStore.MIN_SCALE
	_scale_slider.max_value = ClickStore.MAX_SCALE
	_scale_slider.step = 0.02
	_scale_slider.focus_mode = Control.FOCUS_NONE
	_scale_slider.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var track_style := StageTheme.make_box(Color(1, 1, 1, 0.14), 2)
	track_style.content_margin_top = 2.0
	track_style.content_margin_bottom = 2.0
	_scale_fill_style = StageTheme.make_box(StageTheme.TIERS[0]["accent"] as Color, 2)
	_scale_fill_style.content_margin_top = 2.0
	_scale_fill_style.content_margin_bottom = 2.0
	var grabber := _make_circle_texture(13, StageTheme.TEXT_PRIMARY)
	var grabber_hi := _make_circle_texture(15, Color.WHITE)
	_scale_slider.add_theme_stylebox_override("slider", track_style)
	_scale_slider.add_theme_stylebox_override("grabber_area", _scale_fill_style)
	_scale_slider.add_theme_stylebox_override("grabber_area_highlight", _scale_fill_style)
	_scale_slider.add_theme_icon_override("grabber", grabber)
	_scale_slider.add_theme_icon_override("grabber_highlight", grabber_hi)
	_scale_slider.value_changed.connect(func(val: float) -> void:
		_scale_value_btn.text = "×%.2f" % val
		if not _syncing:
			scale_changed.emit(val, false)
	)
	scale_row.add_child(_scale_slider)

	_scale_value_btn = Button.new()
	_scale_value_btn.text = "×1.00"
	_scale_value_btn.custom_minimum_size = Vector2(48, 22)
	_scale_value_btn.focus_mode = Control.FOCUS_NONE
	_scale_value_btn.tooltip_text = "点击重置为 100%"
	_scale_value_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_scale_value_btn.add_theme_font_override("font", StageTheme.make_sans_font(500))
	_scale_value_btn.add_theme_font_size_override("font_size", 11)
	_scale_value_btn.add_theme_color_override("font_color", StageTheme.TEXT_PRIMARY)
	_scale_value_btn.add_theme_stylebox_override("normal", StageTheme.make_box(StageTheme.SEGMENT_TRACK_BG, 7, StageTheme.RIM_SOFT, 1, 4, 1))
	_scale_value_btn.add_theme_stylebox_override("hover", StageTheme.make_box(StageTheme.CARD_BG_HOVER, 7, StageTheme.RIM_BASE, 1, 4, 1))
	_scale_value_btn.add_theme_stylebox_override("pressed", StageTheme.make_box(StageTheme.PILL_BG_PRESSED, 7, StageTheme.RIM_BASE, 1, 4, 1))
	_scale_value_btn.pressed.connect(func() -> void: scale_changed.emit(1.0, true))
	scale_row.add_child(_scale_value_btn)
	scale_strip.add_child(scale_row)
	col.add_child(scale_strip)

	# Row 2: FPS segmented selector
	var fps_strip := _make_setting_strip()
	var fps_row := HBoxContainer.new()
	fps_row.add_child(_make_setting_label("帧率上限"))
	var fps_spacer := Control.new()
	fps_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fps_row.add_child(fps_spacer)

	var fps_group := PanelContainer.new()
	fps_group.add_theme_stylebox_override("panel", StageTheme.make_box(StageTheme.SEGMENT_TRACK_BG, 8, StageTheme.RIM_SOFT, 1, 2, 2))
	var fps_hbox := HBoxContainer.new()
	fps_hbox.add_theme_constant_override("separation", 2)
	for raw_fps in StageTheme.ALLOWED_FPS:
		var fps := int(raw_fps)
		var btn := _make_segment_button("%d FPS" % fps, 52)
		btn.pressed.connect(func() -> void: fps_selected.emit(fps))
		fps_hbox.add_child(btn)
		_fps_buttons[fps] = btn
	fps_group.add_child(fps_hbox)
	fps_row.add_child(fps_group)
	fps_strip.add_child(fps_row)
	col.add_child(fps_strip)

	# Rows 3-5: 2x3 binary switches
	_toggles_grid = GridContainer.new()
	_toggles_grid.columns = 2
	_toggles_grid.add_theme_constant_override("h_separation", 8)
	_toggles_grid.add_theme_constant_override("v_separation", 7)
	_toggles_grid.add_child(_build_toggle_strip("always_on_top", "窗口置顶", always_on_top_toggled))
	_toggles_grid.add_child(_build_toggle_strip("drag_enabled", "允许拖动", drag_enabled_toggled))
	_toggles_grid.add_child(_build_toggle_strip("show_effects", "飘字特效", show_effects_toggled))
	_toggles_grid.add_child(_build_toggle_strip("count_all_buttons", "统计全鼠标键", count_all_buttons_toggled))
	_toggles_grid.add_child(_build_toggle_strip("snap_to_bottom", "吸附底边", snap_to_bottom_toggled))
	_toggles_grid.add_child(_build_toggle_strip("auto_hide_counter", "自动隐藏计数", auto_hide_counter_toggled))
	col.add_child(_toggles_grid)
	if OS.has_feature("windows"):
		col.add_child(_build_toggle_strip("auto_start", "开机自启动", auto_start_toggled))
	return col


func _build_toggle_strip(key: String, label_text: String, target_signal: Signal) -> PanelContainer:
	var strip := _make_setting_strip()
	strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.add_child(_make_setting_label(label_text))

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)

	var track := PanelContainer.new()
	track.add_theme_stylebox_override("panel", StageTheme.make_box(StageTheme.SEGMENT_TRACK_BG, 7, StageTheme.RIM_SOFT, 1, 2, 2))
	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 2)
	var off_btn := _make_segment_button("关", 28)
	var on_btn := _make_segment_button("开", 28)
	off_btn.pressed.connect(func() -> void: target_signal.emit(false))
	on_btn.pressed.connect(func() -> void: target_signal.emit(true))
	hbox.add_child(off_btn)
	hbox.add_child(on_btn)
	track.add_child(hbox)
	row.add_child(track)
	strip.add_child(row)
	_toggle_pairs[key] = {"off": off_btn, "on": on_btn}
	_toggle_strips[key] = strip
	return strip


func _build_footer() -> VBoxContainer:
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", 8)

	var sep := ColorRect.new()
	sep.custom_minimum_size = Vector2(0, 1)
	sep.color = StageTheme.RIM_SOFT
	wrap.add_child(sep)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 4)

	_load_vrm_btn = _make_footer_button("更换 .vrm", func() -> void:
		hide()
		load_vrm_requested.emit()
	)
	_reset_angle_btn = _make_footer_button("重置角度", func() -> void: reset_view_angle_requested.emit())
	var reset_today_btn := _make_footer_button("归零今日", func() -> void: reset_today_requested.emit())
	_quiet_btn = _make_footer_button("安静模式", func() -> void:
		hide()
		toggle_quiet_requested.emit()
	)
	_open_data_dir_btn = _make_footer_button("数据目录", func() -> void: open_data_dir_requested.emit())
	var quit_btn := _make_footer_button("退出", func() -> void: quit_requested.emit(), true)
	_footer_buttons = [_load_vrm_btn, _reset_angle_btn, reset_today_btn, _quiet_btn, _open_data_dir_btn, quit_btn]
	for btn in _footer_buttons:
		row.add_child(btn)

	wrap.add_child(row)
	return wrap


func _update_toggle_visual(key: String, enabled: bool, accent: Color) -> void:
	var pair := _toggle_pairs[key] as Dictionary
	_style_segment_button(pair["off"] as Button, not enabled, StageTheme.TEXT_SECONDARY, true)
	_style_segment_button(pair["on"] as Button, enabled, accent, false)


func _style_segment_button(btn: Button, active: bool, accent: Color, neutral_active: bool = false) -> void:
	if active:
		var bg := Color(1.0, 1.0, 1.0, 0.16) if neutral_active else Color(accent.r, accent.g, accent.b, 0.88)
		var fg := StageTheme.TEXT_PRIMARY if neutral_active else StageTheme.DARK_INK
		btn.add_theme_stylebox_override("normal", StageTheme.make_box(bg, 5, Color(0, 0, 0, 0), 0, 4, 1))
		btn.add_theme_stylebox_override("hover", StageTheme.make_box(bg, 5, Color(0, 0, 0, 0), 0, 4, 1))
		btn.add_theme_stylebox_override("pressed", StageTheme.make_box(bg, 5, Color(0, 0, 0, 0), 0, 4, 1))
		btn.add_theme_color_override("font_color", fg)
		btn.add_theme_color_override("font_hover_color", fg)
	else:
		btn.add_theme_stylebox_override("normal", StageTheme.make_box(Color(0, 0, 0, 0), 5, Color(0, 0, 0, 0), 0, 4, 1))
		btn.add_theme_stylebox_override("hover", StageTheme.make_box(Color(1, 1, 1, 0.08), 5, Color(0, 0, 0, 0), 0, 4, 1))
		btn.add_theme_stylebox_override("pressed", StageTheme.make_box(Color(1, 1, 1, 0.12), 5, Color(0, 0, 0, 0), 0, 4, 1))
		btn.add_theme_color_override("font_color", StageTheme.TEXT_MUTED)
		btn.add_theme_color_override("font_hover_color", StageTheme.TEXT_PRIMARY)


static func _make_setting_strip() -> PanelContainer:
	var strip := PanelContainer.new()
	strip.custom_minimum_size = Vector2(0, 32)
	strip.add_theme_stylebox_override(
		"panel",
		StageTheme.make_box(StageTheme.CARD_BG_SUBTLE, 9, StageTheme.RIM_SOFT, 1, 10, 4)
	)
	return strip


static func _make_setting_label(text: String) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lbl.add_theme_font_override("font", StageTheme.make_sans_font(400))
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.add_theme_color_override("font_color", StageTheme.TEXT_SECONDARY)
	return lbl


static func _make_segment_button(text: String, min_w: float) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(min_w, 20)
	btn.focus_mode = Control.FOCUS_NONE
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.add_theme_font_override("font", StageTheme.make_sans_font(500))
	btn.add_theme_font_size_override("font_size", 10)
	return btn


static func _make_footer_button(text: String, on_pressed: Callable, danger: bool = false) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.focus_mode = Control.FOCUS_NONE
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.add_theme_font_override("font", StageTheme.make_sans_font(400))
	btn.add_theme_font_size_override("font_size", 11)
	btn.add_theme_color_override("font_color", StageTheme.TEXT_SECONDARY)
	btn.add_theme_color_override("font_hover_color", StageTheme.DANGER_TEXT if danger else StageTheme.TEXT_PRIMARY)
	btn.add_theme_color_override("font_disabled_color", Color(0.55, 0.60, 0.70, 0.35))
	btn.add_theme_stylebox_override("normal", StageTheme.make_box(Color(0, 0, 0, 0), 6, Color(0, 0, 0, 0), 0, 6, 3))
	var hover_bg := Color(0.96, 0.38, 0.42, 0.16) if danger else Color(1, 1, 1, 0.09)
	btn.add_theme_stylebox_override("hover", StageTheme.make_box(hover_bg, 6, Color(0, 0, 0, 0), 0, 6, 3))
	btn.add_theme_stylebox_override("pressed", StageTheme.make_box(hover_bg, 6, Color(0, 0, 0, 0), 0, 6, 3))
	btn.add_theme_stylebox_override("disabled", StageTheme.make_box(Color(0, 0, 0, 0), 6, Color(0, 0, 0, 0), 0, 6, 3))
	btn.pressed.connect(on_pressed)
	return btn


static func _make_circle_texture(diameter: int, fill: Color) -> ImageTexture:
	var scale := 2
	var size_px := diameter * scale
	var img := Image.create(size_px, size_px, false, Image.FORMAT_RGBA8)
	var center := (float(size_px) - 1.0) * 0.5
	var radius := float(size_px) * 0.46
	for y in range(size_px):
		for x in range(size_px):
			var d := Vector2(float(x) - center, float(y) - center).length()
			var alpha := clampf(radius + 0.9 - d, 0.0, 1.0)
			img.set_pixel(x, y, Color(fill.r, fill.g, fill.b, fill.a * alpha))
	img.resize(diameter, diameter, Image.INTERPOLATE_LANCZOS)
	return ImageTexture.create_from_image(img)


static func _find_screen(rect: Rect2i) -> int:
	var best := DisplayServer.get_primary_screen()
	var best_area := 0
	var probe := rect.grow(1)
	for i in range(DisplayServer.get_screen_count()):
		var usable := DisplayServer.screen_get_usable_rect(i)
		var area := usable.intersection(probe).get_area()
		if area > best_area:
			best_area = area
			best = i
	return best
