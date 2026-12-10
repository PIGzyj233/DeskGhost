extends Node3D

const WindowHitRegion := preload("res://scripts/window_hit_region.gd")

const COMPACT_WINDOW_SIZE := Vector2i(360, 440)
const WIDE_WINDOW_SIZE := Vector2i(480, 440)
const LOOK_RANGE_X_PX := 420.0
const LOOK_RANGE_Y_PX := 320.0
const SCREEN_MARGIN_PX := 24
const SNAP_BOTTOM_THRESHOLD_PX := 28
const FRAME_MARGIN_PX := 16.0
const HUD_BOTTOM_RESERVE_PX := 66.0
const HIT_REGION_INTERVAL := 1.0 / 20.0
const IDLE_BOB_AMPLITUDE := 0.018
const IDLE_BOB_SPEED := 2.1
const ORBIT_DRAG_THRESHOLD_PX := 6.0
const ORBIT_SENSITIVITY_DEG_PER_PX := 0.55
const MIN_ELEVATION_DEG := -45.0
const MAX_ELEVATION_DEG := 75.0
const HUD_AUTO_HIDE_DELAY_SEC := 4.0
const HUD_FADE_SPEED := 3.8
const MENU_REOPEN_GUARD_MSEC := 180
const MOBILE_LOGICAL_SIZE := Vector2i(412, 915)
const MOBILE_LANDSCAPE_LOGICAL_SIZE := Vector2i(915, 560)
const MOBILE_ORBIT_THRESHOLD_PX := 10.0
const MOBILE_ORBIT_SENSITIVITY_DEG_PER_PX := 0.52
const MOBILE_TOUCH_LOOK_HOLD_SEC := 2.6
const MOBILE_MIN_CAMERA_DIST := 0.45
const MOBILE_DOCK_HEIGHT_PX := 58.0
const MOBILE_DOCK_BOTTOM_GAP_PX := 18.0
const MOBILE_MODE_LABELS := {
	"idle": "待机",
	"sing": "唱歌",
	"keyboard": "电子琴",
	"drums": "架子鼓",
}

@onready var _world_env: WorldEnvironment = $WorldEnvironment
@onready var _camera: Camera3D = $Camera3D
@onready var _camera_home: Transform3D = _camera.transform
@onready var _key_light: DirectionalLight3D = $KeyLight
@onready var _key_light_home_basis: Basis = _key_light.basis
@onready var _fill_light: DirectionalLight3D = $FillLight
@onready var _fill_light_home_basis: Basis = _fill_light.basis
@onready var _pet_pivot: Node3D = $PetPivot
@onready var _model_root: Node3D = $PetPivot/ModelRoot
@onready var _click_listener: GlobalClickListener = $ClickListener
@onready var _hud_layer: CanvasLayer = $HudLayer
@onready var _vfx_layer: ClickVfxLayer = $HudLayer/RootControl/VfxLayer
@onready var _hud_bar: HBoxContainer = $HudLayer/RootControl/HudBar
@onready var _counter_panel: PanelContainer = $HudLayer/RootControl/HudBar/CounterPanel
@onready var _tier_icon: TextureRect = $HudLayer/RootControl/HudBar/CounterPanel/Stack/ContentMargin/Row/TierIcon
@onready var _status_jewel: Panel = $HudLayer/RootControl/HudBar/CounterPanel/Stack/ContentMargin/Row/StatusJewel
@onready var _metric_label: Label = $HudLayer/RootControl/HudBar/CounterPanel/Stack/ContentMargin/Row/MetricLabel
@onready var _progress_track: Panel = $HudLayer/RootControl/HudBar/CounterPanel/Stack/ProgressMargin/ProgressTrack
@onready var _progress_fill: Panel = $HudLayer/RootControl/HudBar/CounterPanel/Stack/ProgressMargin/ProgressTrack/ProgressFill
@onready var _menu_button: Button = $HudLayer/RootControl/HudBar/MenuButton
@onready var _toast_label: Label = $HudLayer/RootControl/ToastLabel
@onready var _stage_panel: StagePanel = $StagePanel
@onready var _file_dialog: FileDialog = $VrmFileDialog

var _store := ClickStore.new()
var _animator := PetAnimator.new()
var _pet_stage: PetStage = null
var _current_model: Node3D = null
var _model_bounds := AABB(Vector3(-0.4, 0.12, -0.4), Vector3(0.8, 1.4, 0.8))
var _pill_style: StyleBoxFlat = null
var _jewel_style: StyleBoxFlat = null
var _progress_fill_style: StyleBoxFlat = null
var _menu_btn_normal: StyleBoxFlat = null
var _menu_btn_hover: StyleBoxFlat = null
var _toast_style: StyleBoxFlat = null
var _tray_icon: StatusIndicator = null
var _hit_region := WindowHitRegion.new()
var _hit_region_remaining := 0.0
var _hit_region_pending := false
var _owns_state := false
var _quiet := false

var _dragging := false
var _drag_offset := Vector2i.ZERO
var _right_pressed := false
var _orbiting := false
var _right_press_mouse := Vector2i.ZERO
var _orbit_last_mouse := Vector2i.ZERO
var _current_model_key: String = ClickStore.DEFAULT_MODEL_KEY
var _current_view_angle := Vector2.ZERO
var _idle_time := 0.0
var _counter_pulse := 0.0
var _toast_remaining := 0.0
var _last_date_key := ""
var _date_check_accum := 0.0
var _current_tier_index := 0
var _display_accent: Color = StageTheme.TIERS[0]["accent"] as Color
var _hook_state := "starting"
var _hook_message := ""
var _pill_hovered := false
var _hud_idle_sec := 0.0
var _panel_hidden_msec := -1000
var _is_mobile := false
var _mobile_backdrop_ready := false
var _mobile_mode_dock: PanelContainer = null
var _mobile_dock_style: StyleBoxFlat = null
var _mobile_mode_buttons: Dictionary = {}
var _mobile_mode_labels: Dictionary = {}
var _touches: Dictionary = {}
var _touch_tap_active := false
var _touch_orbiting := false
var _pinching := false
var _touch_press_pos := Vector2.ZERO
var _touch_last_pos := Vector2.ZERO
var _pinch_start_dist := 1.0
var _pinch_start_scale := 1.0
var _touch_look_target := Vector2.ZERO
var _touch_look_remaining := 0.0


func _ready() -> void:
	_is_mobile = _is_mobile or OS.has_feature("android") or OS.has_feature("ios")
	Engine.max_fps = 60
	_configure_window()
	_hud_layer.hide()
	if not _is_mobile:
		_hit_region.clear(get_window())
	_click_listener.instance_decided.connect(_on_instance_decided)
	_click_listener.show_requested.connect(_restore_pet)
	_click_listener.click_received.connect(_on_global_click)
	_click_listener.key_pressed.connect(_on_global_key)
	_click_listener.status_changed.connect(_on_hook_status_changed)
	_click_listener.start()


func _on_instance_decided(is_owner: bool) -> void:
	if not is_owner:
		get_tree().quit()
		return
	_owns_state = true
	_setup_hud_theme()
	_hud_layer.show()

	_pet_stage = PetStage.new()
	add_child(_pet_stage)

	_store.load_state()
	_last_date_key = ClickStore.today_key()
	_current_tier_index = StageTheme.get_tier_index(_store.get_today_count())
	_display_accent = StageTheme.get_tier_info(_current_tier_index)["accent"] as Color
	_layout_window(_store.stage_mode, false)
	_setup_stage_panel()
	if _is_mobile:
		_setup_mobile_controls()
	else:
		_setup_tray_icon()
	_apply_runtime_preferences()
	_refresh_counter_ui()
	_apply_accent_colors(_display_accent)

	if not _is_mobile:
		_file_dialog.file_selected.connect(_on_vrm_file_selected)
		get_window().files_dropped.connect(_on_files_dropped)
	get_window().focus_exited.connect(_finish_pointer_actions)

	_load_initial_model()
	if _is_mobile:
		_layout_mobile_hud()
		_fit_camera()
		_show_toast("轻点互动 · 拖动旋转 · 双指缩放", 3.4)
	_queue_hit_region()


func _process(delta: float) -> void:
	if not _owns_state:
		return
	_store.tick_autosave(Time.get_ticks_msec())
	if _tray_icon != null and get_window().mode == Window.MODE_MINIMIZED:
		# Keep the desktop pet in the tray instead of leaving a minimized taskbar window.
		_set_quiet(true)
		get_window().mode = Window.MODE_WINDOWED
	if _quiet:
		return
	_idle_time += delta
	_counter_pulse = maxf(0.0, _counter_pulse - delta * 8.0)
	if _touch_look_remaining > 0.0:
		_touch_look_remaining = maxf(0.0, _touch_look_remaining - delta)
		if _touch_look_remaining <= 0.0:
			_touch_look_target = Vector2.ZERO

	var is_wide_instrument := _animator.mode == "keyboard" or _animator.mode == "drums"
	_pet_pivot.position.y = sin(_idle_time * IDLE_BOB_SPEED) * IDLE_BOB_AMPLITUDE * (0.45 if is_wide_instrument else 1.0)
	_pet_pivot.scale = Vector3.ONE

	_animator.update(delta, _compute_look_target())
	if _pet_stage != null:
		_pet_stage.update(delta)

	if _counter_pulse > 0.0:
		var pulse_scale := 1.0 + sin(_counter_pulse * PI) * 0.10
		_metric_label.pivot_offset = (_metric_label.size * 0.5).round()
		_metric_label.scale = Vector2(pulse_scale, pulse_scale)
	elif _metric_label.scale != Vector2.ONE:
		_metric_label.scale = Vector2.ONE

	var target_accent := StageTheme.get_tier_info(_current_tier_index)["accent"] as Color
	if not _display_accent.is_equal_approx(target_accent):
		_display_accent = _display_accent.lerp(target_accent, clampf(delta * 5.0, 0.0, 1.0))
		_apply_accent_colors(_display_accent)

	_update_hud_auto_hide(delta)

	if _dragging:
		get_window().position = DisplayServer.mouse_get_position() - _drag_offset
	if _right_pressed:
		var mouse_now := DisplayServer.mouse_get_position()
		if not _orbiting and Vector2(mouse_now - _right_press_mouse).length() >= ORBIT_DRAG_THRESHOLD_PX:
			_orbiting = true
			_orbit_last_mouse = mouse_now
		elif _orbiting and mouse_now != _orbit_last_mouse:
			var delta_px := Vector2(mouse_now - _orbit_last_mouse)
			_orbit_last_mouse = mouse_now
			var next_angle := _current_view_angle + Vector2(
				-delta_px.x * ORBIT_SENSITIVITY_DEG_PER_PX,
				delta_px.y * ORBIT_SENSITIVITY_DEG_PER_PX
			)
			set_view_angle(next_angle, false)

	if _toast_remaining > 0.0:
		_toast_remaining -= delta
		if _toast_remaining <= 0.0:
			_toast_label.visible = false
			_queue_hit_region()

	_date_check_accum += delta
	if _date_check_accum >= 1.0:
		_date_check_accum = 0.0
		var now_key := ClickStore.today_key()
		if now_key != _last_date_key:
			_last_date_key = now_key
			_current_tier_index = StageTheme.get_tier_index(_store.get_today_count())
			_refresh_counter_ui()

	_hit_region_remaining -= delta
	if _hit_region_remaining <= 0.0:
		_queue_hit_region()


func _input(event: InputEvent) -> void:
	if _is_mobile or not _owns_state or _quiet:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if not _right_pressed and _store.drag_enabled and not _is_point_on_menu_button(mb.position):
					_dragging = true
					_drag_offset = DisplayServer.mouse_get_position() - get_window().position
			else:
				_finish_drag()
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				if _dragging:
					return
				if _is_point_on_hud(mb.position):
					_open_stage_panel_at(DisplayServer.mouse_get_position())
				else:
					_right_pressed = true
					_orbiting = false
					_right_press_mouse = DisplayServer.mouse_get_position()
					_orbit_last_mouse = _right_press_mouse
			elif _right_pressed:
				var was_orbiting := _orbiting
				_finish_orbit()
				if not was_orbiting:
					_open_stage_panel_at(DisplayServer.mouse_get_position())
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_set_zoom(_store.model_scale + 0.08, false)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_set_zoom(_store.model_scale - 0.08, false)


func _unhandled_input(event: InputEvent) -> void:
	if not _is_mobile or not _owns_state or _quiet or _stage_panel.visible:
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			if _touches.is_empty() and _is_point_on_mobile_ui(touch.position):
				return
			_touches[touch.index] = touch.position
			if _touches.size() == 1:
				_touch_tap_active = true
				_touch_orbiting = false
				_pinching = false
				_touch_press_pos = touch.position
				_touch_last_pos = touch.position
			elif _touches.size() == 2:
				if _touch_orbiting:
					_commit_view_angle()
					_touch_orbiting = false
				_touch_tap_active = false
				_pinching = true
				var pts := _touches.values()
				_pinch_start_dist = maxf(1.0, (pts[0] as Vector2).distance_to(pts[1] as Vector2))
				_pinch_start_scale = _store.model_scale
			else:
				_touch_tap_active = false
		else:
			if not _touches.has(touch.index):
				return
			_touches.erase(touch.index)
			if _touches.is_empty():
				if _touch_tap_active and not _touch_orbiting:
					_set_touch_look(touch.position)
					_on_global_click("L")
				elif _touch_orbiting:
					_commit_view_angle()
				elif _pinching:
					_store.flush()
				_touch_tap_active = false
				_touch_orbiting = false
				_pinching = false
			elif _touches.size() == 1:
				if _pinching:
					_pinching = false
					_store.flush()
				_touch_last_pos = _touches.values()[0] as Vector2
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if not _touches.has(drag.index):
			return
		_touches[drag.index] = drag.position
		if _touches.size() == 1:
			if not _touch_orbiting and drag.position.distance_to(_touch_press_pos) >= MOBILE_ORBIT_THRESHOLD_PX:
				_touch_orbiting = true
				_touch_tap_active = false
				_touch_last_pos = drag.position
			elif _touch_orbiting:
				var delta_px := drag.position - _touch_last_pos
				_touch_last_pos = drag.position
				var next_angle := _current_view_angle + Vector2(
					-delta_px.x * MOBILE_ORBIT_SENSITIVITY_DEG_PER_PX,
					delta_px.y * MOBILE_ORBIT_SENSITIVITY_DEG_PER_PX
				)
				set_view_angle(next_angle, false)
		elif _touches.size() >= 2:
			var pts := _touches.values()
			var dist := (pts[0] as Vector2).distance_to(pts[1] as Vector2)
			_pinching = true
			_set_zoom(_pinch_start_scale * (dist / _pinch_start_dist), false)


func _is_point_on_mobile_ui(viewport_pos: Vector2) -> bool:
	if _is_point_on_hud(viewport_pos):
		return true
	return _mobile_mode_dock != null and _mobile_mode_dock.visible \
		and _mobile_mode_dock.get_global_rect().has_point(viewport_pos)


func _is_point_on_hud(viewport_pos: Vector2) -> bool:
	return _hud_bar.visible and _hud_bar.modulate.a > 0.05 and _hud_bar.get_global_rect().has_point(viewport_pos)


func _is_point_on_menu_button(viewport_pos: Vector2) -> bool:
	return _hud_bar.visible and _menu_button.visible and _hud_bar.modulate.a > 0.05 \
		and _menu_button.get_global_rect().has_point(viewport_pos)


func _finish_pointer_actions() -> void:
	_finish_drag()
	_finish_orbit()
	_finish_touch_actions()


func _finish_touch_actions() -> void:
	if _touch_orbiting:
		_commit_view_angle()
	elif _pinching:
		_store.flush()
	_touches.clear()
	_touch_tap_active = false
	_touch_orbiting = false
	_pinching = false


func _commit_view_angle() -> void:
	_store.set_view_angle(_current_model_key, _animator.mode, _current_view_angle, true)
	if not _store.has_view_angle(_current_model_key, _animator.mode):
		_current_view_angle = Vector2.ZERO
		_fit_camera()
	if _stage_panel.visible:
		_sync_stage_panel()
	_queue_hit_region()


func _finish_drag() -> void:
	if not _dragging:
		return
	_dragging = false
	var prev_size := get_window().size
	_layout_window(_animator.mode, true)
	if get_window().size != prev_size:
		_fit_camera()
	_store.set_window_position(get_window().position)
	_queue_hit_region()


func _finish_orbit() -> void:
	if not _right_pressed:
		return
	var was_orbiting := _orbiting
	_right_pressed = false
	_orbiting = false
	if was_orbiting:
		_store.set_view_angle(_current_model_key, _animator.mode, _current_view_angle, true)
		if not _store.has_view_angle(_current_model_key, _animator.mode):
			_current_view_angle = Vector2.ZERO
			_fit_camera()
		if _stage_panel.visible:
			_sync_stage_panel()
		_queue_hit_region()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_shutdown()
		get_tree().quit()
	elif what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_finish_touch_actions()
		if _owns_state:
			_store.flush()
	elif what == NOTIFICATION_WM_GO_BACK_REQUEST and _is_mobile:
		if _stage_panel.visible:
			_stage_panel.hide()
		else:
			_shutdown()
			get_tree().quit()


func _exit_tree() -> void:
	_shutdown()


func _shutdown() -> void:
	if _owns_state:
		_finish_orbit()
		_store.flush()
		_owns_state = false
	if _click_listener != null:
		_click_listener.stop()


func _configure_window() -> void:
	var win := get_window()
	if _is_mobile:
		win.transparent_bg = false
		win.transparent = false
		win.borderless = false
		win.always_on_top = false
		win.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
		win.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
		_sync_mobile_content_scale()
		if not get_viewport().size_changed.is_connected(_on_mobile_viewport_resized):
			get_viewport().size_changed.connect(_on_mobile_viewport_resized)
		_setup_mobile_backdrop()
		return
	win.transparent_bg = true
	win.transparent = true
	win.borderless = true
	win.always_on_top = true
	win.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	win.content_scale_size = Vector2i.ZERO
	var wid := win.get_window_id()
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_TRANSPARENT, true, wid)
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true, wid)
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_ALWAYS_ON_TOP, true, wid)


func _setup_mobile_backdrop() -> void:
	if _mobile_backdrop_ready:
		return
	_mobile_backdrop_ready = true
	var env := _world_env.environment.duplicate() as Environment
	var sky_mat := ProceduralSkyMaterial.new()
	var horizon := Color(0.168, 0.206, 0.308, 1.0)
	sky_mat.sky_top_color = Color(0.105, 0.132, 0.212, 1.0)
	sky_mat.sky_horizon_color = horizon
	sky_mat.ground_horizon_color = horizon
	sky_mat.ground_bottom_color = Color(0.082, 0.102, 0.164, 1.0)
	sky_mat.sky_curve = 0.28
	sky_mat.ground_curve = 0.22
	sky_mat.sun_angle_max = 0.0
	var sky := Sky.new()
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	_world_env.environment = env

	var grad := Gradient.new()
	grad.colors = PackedColorArray([Color(0.03, 0.04, 0.08, 0.44), Color(0.03, 0.04, 0.08, 0.0)])
	grad.offsets = PackedFloat32Array([0.0, 1.0])
	var grad_tex := GradientTexture2D.new()
	grad_tex.gradient = grad
	grad_tex.fill = GradientTexture2D.FILL_RADIAL
	grad_tex.fill_from = Vector2(0.5, 0.5)
	grad_tex.fill_to = Vector2(0.5, 0.0)
	grad_tex.width = 128
	grad_tex.height = 128
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.albedo_texture = grad_tex
	var disc := MeshInstance3D.new()
	disc.name = "MobileFloorShadow"
	var plane := PlaneMesh.new()
	plane.size = Vector2(2.6, 2.6)
	disc.mesh = plane
	disc.material_override = mat
	disc.position = Vector3(0.0, VrmLoader.STAGE_FLOOR_Y - 0.004, 0.10)
	add_child(disc)


func _setup_mobile_controls() -> void:
	_mobile_mode_dock = PanelContainer.new()
	_mobile_mode_dock.name = "MobileModeDock"
	_mobile_dock_style = StageTheme.make_box(StageTheme.PILL_BG, 18, StageTheme.RIM_BASE, 1, 6, 5)
	_mobile_dock_style.shadow_color = Color(0.0, 0.0, 0.0, 0.26)
	_mobile_dock_style.shadow_size = 8
	_mobile_dock_style.shadow_offset = Vector2(0, 3)
	_mobile_mode_dock.add_theme_stylebox_override("panel", _mobile_dock_style)
	_mobile_mode_dock.anchor_left = 0.5
	_mobile_mode_dock.anchor_right = 0.5
	_mobile_mode_dock.anchor_top = 1.0
	_mobile_mode_dock.anchor_bottom = 1.0
	_mobile_mode_dock.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_mobile_mode_dock.grow_vertical = Control.GROW_DIRECTION_BEGIN

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	for entry in StageTheme.STAGE_MODES:
		var mode := str(entry["mode"])
		var btn := Button.new()
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(0, 48)
		btn.focus_mode = Control.FOCUS_NONE
		btn.pressed.connect(func() -> void: set_stage_mode(mode, true))

		var stack := VBoxContainer.new()
		stack.set_anchors_preset(Control.PRESET_FULL_RECT)
		stack.alignment = BoxContainer.ALIGNMENT_CENTER
		stack.add_theme_constant_override("separation", 2)
		stack.mouse_filter = Control.MOUSE_FILTER_IGNORE

		var icon := TextureRect.new()
		icon.texture = StageTheme.load_icon(str(entry["icon"]))
		icon.custom_minimum_size = Vector2(22, 22)
		icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		stack.add_child(icon)

		var lbl := Label.new()
		lbl.text = str(MOBILE_MODE_LABELS.get(mode, entry["label"]))
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lbl.add_theme_font_override("font", StageTheme.make_sans_font(500))
		lbl.add_theme_font_size_override("font_size", 11)
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		stack.add_child(lbl)

		btn.add_child(stack)
		row.add_child(btn)
		_mobile_mode_buttons[mode] = btn
		_mobile_mode_labels[mode] = lbl

	_mobile_mode_dock.add_child(row)
	$HudLayer/RootControl.add_child(_mobile_mode_dock)
	_counter_panel.custom_minimum_size.y = 38.0
	_menu_button.custom_minimum_size = Vector2(38.0, 38.0)


func _get_mobile_bottom_inset_px() -> float:
	if not _is_mobile:
		return 0.0
	var win_size := Vector2(get_window().size)
	var canvas := _get_canvas_size()
	if win_size.y <= 0.0 or canvas.y <= 0.0:
		return 0.0
	var safe := DisplayServer.get_display_safe_area()
	if not safe.has_area():
		return 0.0
	var bottom_phys := maxf(0.0, win_size.y - float(safe.end.y))
	return clampf(bottom_phys * (canvas.y / win_size.y), 0.0, 96.0)


func _get_bottom_reserve_px() -> float:
	if not _is_mobile:
		return HUD_BOTTOM_RESERVE_PX
	return _get_mobile_bottom_inset_px() + MOBILE_DOCK_BOTTOM_GAP_PX + MOBILE_DOCK_HEIGHT_PX + 72.0


func _layout_mobile_hud() -> void:
	if not _is_mobile or _mobile_mode_dock == null:
		return
	var canvas := _get_canvas_size()
	var inset := _get_mobile_bottom_inset_px()
	var dock_w := clampf(canvas.x - 32.0, 280.0, 372.0)
	var dock_bottom := -(inset + MOBILE_DOCK_BOTTOM_GAP_PX)
	_mobile_mode_dock.offset_left = -dock_w * 0.5
	_mobile_mode_dock.offset_right = dock_w * 0.5
	_mobile_mode_dock.offset_top = dock_bottom - MOBILE_DOCK_HEIGHT_PX
	_mobile_mode_dock.offset_bottom = dock_bottom

	var hud_bottom := dock_bottom - MOBILE_DOCK_HEIGHT_PX - 10.0
	_hud_bar.offset_top = hud_bottom - 38.0
	_hud_bar.offset_bottom = hud_bottom

	var toast_bottom := hud_bottom - 38.0 - 10.0
	_toast_label.offset_left = -140.0
	_toast_label.offset_right = 140.0
	_toast_label.offset_top = toast_bottom - 28.0
	_toast_label.offset_bottom = toast_bottom


func _refresh_mobile_mode_dock(accent: Color) -> void:
	if _mobile_mode_dock == null:
		return
	var rim := StageTheme.RIM_BASE.lerp(Color(accent.r, accent.g, accent.b, 0.44), 0.55)
	_mobile_dock_style.border_color = rim
	var active_mode := _animator.mode if _current_model != null else _store.stage_mode
	for entry in StageTheme.STAGE_MODES:
		var m := str(entry["mode"])
		var active := m == active_mode
		var btn := _mobile_mode_buttons[m] as Button
		var lbl := _mobile_mode_labels[m] as Label
		var bg := StageTheme.CARD_BG.lerp(accent, 0.24) if active else Color(0.0, 0.0, 0.0, 0.0)
		var border := Color(accent.r, accent.g, accent.b, 0.80) if active else Color(0.0, 0.0, 0.0, 0.0)
		btn.add_theme_stylebox_override("normal", StageTheme.make_box(bg, 12, border, 1 if active else 0, 4, 4))
		btn.add_theme_stylebox_override("hover", StageTheme.make_box(bg, 12, border, 1 if active else 0, 4, 4))
		btn.add_theme_stylebox_override("pressed", StageTheme.make_box(StageTheme.CARD_BG.lerp(accent, 0.16), 12, border, 1 if active else 0, 4, 4))
		lbl.add_theme_color_override("font_color", StageTheme.TEXT_PRIMARY if active else StageTheme.TEXT_SECONDARY)


func _sync_mobile_content_scale() -> void:
	var win := get_window()
	var target := MOBILE_LANDSCAPE_LOGICAL_SIZE if win.size.x > win.size.y else MOBILE_LOGICAL_SIZE
	if win.content_scale_size != target:
		win.content_scale_size = target


func _on_mobile_viewport_resized() -> void:
	if not _is_mobile:
		return
	_sync_mobile_content_scale()
	_layout_mobile_hud()
	if _owns_state:
		_fit_camera()
		if _stage_panel.visible:
			_stage_panel.popup_mobile(_get_canvas_size())


func _get_canvas_size() -> Vector2:
	var vp_size := get_viewport().get_visible_rect().size
	if vp_size.x > 0.0 and vp_size.y > 0.0:
		return vp_size
	return Vector2(get_window().size)


func _set_touch_look(viewport_pos: Vector2) -> void:
	var head_world := _animator.get_head_world_position()
	if _camera.is_position_behind(head_world):
		_touch_look_target = Vector2.ZERO
		return
	var canvas := _get_canvas_size()
	var head_vp := _camera.unproject_position(head_world)
	var delta := viewport_pos - head_vp
	var range_x := maxf(140.0, canvas.x * 0.45)
	var range_y := maxf(160.0, canvas.y * 0.30)
	var model_fwd := Vector2(_model_root.global_basis.z.x, _model_root.global_basis.z.z)
	var cam_dir := Vector2(_camera.global_basis.z.x, _camera.global_basis.z.z)
	var facing := 1.0
	if model_fwd.length_squared() > 0.0001 and cam_dir.length_squared() > 0.0001:
		facing = model_fwd.normalized().dot(cam_dir.normalized())
	_touch_look_target = Vector2((delta.x / range_x) * facing, delta.y / range_y)
	_touch_look_remaining = MOBILE_TOUCH_LOOK_HOLD_SEC


func _setup_hud_theme() -> void:
	_pill_style = StageTheme.make_box(StageTheme.PILL_BG, 18, StageTheme.RIM_BASE, 1)
	_pill_style.shadow_color = Color(0.0, 0.0, 0.0, 0.24)
	_pill_style.shadow_size = 5
	_pill_style.shadow_offset = Vector2(0, 2)
	_counter_panel.add_theme_stylebox_override("panel", _pill_style)
	_counter_panel.mouse_entered.connect(func() -> void:
		_pill_hovered = true
		_pill_style.bg_color = StageTheme.PILL_BG_HOVER
	)
	_counter_panel.mouse_exited.connect(func() -> void:
		_pill_hovered = false
		_pill_style.bg_color = StageTheme.PILL_BG
	)

	_jewel_style = StageTheme.make_box(StageTheme.STATUS_STARTING, 3)
	_status_jewel.add_theme_stylebox_override("panel", _jewel_style)

	_metric_label.add_theme_font_override("font", StageTheme.make_sans_font(600))
	_metric_label.add_theme_font_size_override("font_size", 14)
	_metric_label.add_theme_color_override("font_color", StageTheme.TEXT_PRIMARY)
	_metric_label.add_theme_constant_override("shadow_outline_size", 1)
	_metric_label.add_theme_constant_override("shadow_offset_y", 1)
	_metric_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.38))

	_progress_track.add_theme_stylebox_override("panel", StageTheme.make_box(Color(1.0, 1.0, 1.0, 0.14), 1))
	_progress_fill_style = StageTheme.make_box(_display_accent, 1)
	_progress_fill.add_theme_stylebox_override("panel", _progress_fill_style)

	_menu_btn_normal = StageTheme.make_box(StageTheme.PILL_BG, 18, StageTheme.RIM_BASE, 1, 8, 8)
	_menu_btn_normal.shadow_color = Color(0.0, 0.0, 0.0, 0.24)
	_menu_btn_normal.shadow_size = 5
	_menu_btn_normal.shadow_offset = Vector2(0, 2)
	_menu_btn_hover = StageTheme.make_box(StageTheme.PILL_BG_HOVER, 18, StageTheme.RIM_BASE, 1, 8, 8)
	_menu_btn_hover.shadow_color = Color(0.0, 0.0, 0.0, 0.28)
	_menu_btn_hover.shadow_size = 6
	_menu_btn_hover.shadow_offset = Vector2(0, 2)
	var pressed_style := StageTheme.make_box(StageTheme.PILL_BG_PRESSED, 18, StageTheme.RIM_BASE, 1, 9, 9)
	_menu_button.add_theme_stylebox_override("normal", _menu_btn_normal)
	_menu_button.add_theme_stylebox_override("hover", _menu_btn_hover)
	_menu_button.add_theme_stylebox_override("pressed", pressed_style)
	_menu_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var menu_tex := StageTheme.load_icon(StageTheme.MENU_ICON_PATH, 20)
	if menu_tex != null:
		_menu_button.icon = menu_tex
		_menu_button.text = ""
	else:
		_menu_button.text = "≡"
		_menu_button.add_theme_font_size_override("font_size", 16)
	_menu_button.pressed.connect(_on_menu_button_pressed)

	_toast_style = StageTheme.make_box(StageTheme.TOAST_BG, 12, StageTheme.RIM_BASE, 1, 14, 5)
	_toast_label.add_theme_font_override("font", StageTheme.make_sans_font(500))
	_toast_label.add_theme_font_size_override("font_size", 12)
	_toast_label.add_theme_color_override("font_color", StageTheme.TEXT_PRIMARY)
	_toast_label.add_theme_stylebox_override("normal", _toast_style)


func _setup_stage_panel() -> void:
	_stage_panel.set_mobile_mode(_is_mobile)
	_stage_panel.popup_hide.connect(func() -> void:
		_panel_hidden_msec = Time.get_ticks_msec()
		_hud_idle_sec = 0.0
	)
	_stage_panel.stage_mode_selected.connect(func(mode: String) -> void: set_stage_mode(mode, true))
	_stage_panel.scale_changed.connect(func(val: float, immediate: bool) -> void: _set_zoom(val, immediate))
	_stage_panel.fps_selected.connect(func(fps: int) -> void:
		_store.set_target_fps(fps)
		_apply_runtime_preferences()
		_sync_stage_panel()
	)
	_stage_panel.always_on_top_toggled.connect(func(enabled: bool) -> void:
		_store.set_always_on_top(enabled)
		_apply_runtime_preferences()
		_sync_stage_panel()
	)
	_stage_panel.drag_enabled_toggled.connect(func(enabled: bool) -> void:
		_store.set_drag_enabled(enabled)
		_apply_runtime_preferences()
		_sync_stage_panel()
	)
	_stage_panel.show_effects_toggled.connect(func(enabled: bool) -> void:
		_store.set_show_effects(enabled)
		_apply_runtime_preferences()
		_sync_stage_panel()
	)
	_stage_panel.count_all_buttons_toggled.connect(func(enabled: bool) -> void:
		_store.set_count_all_buttons(enabled)
		_sync_stage_panel()
		_show_toast("统计范围：左 / 右 / 中键" if enabled else "统计范围：仅左键")
	)
	_stage_panel.snap_to_bottom_toggled.connect(func(enabled: bool) -> void:
		_store.set_snap_to_bottom(enabled)
		if enabled and not _quiet:
			_layout_window(_animator.mode, true)
			_store.set_window_position(get_window().position)
			_queue_hit_region()
		_sync_stage_panel()
	)
	_stage_panel.auto_hide_counter_toggled.connect(func(enabled: bool) -> void:
		_store.set_auto_hide_counter(enabled)
		_apply_runtime_preferences()
		_sync_stage_panel()
	)
	_stage_panel.auto_start_toggled.connect(func(enabled: bool) -> void:
		var ok := GlobalClickListener.set_autostart_enabled(enabled)
		_sync_stage_panel()
		if ok:
			_show_toast("已开启开机自启动" if enabled else "已关闭开机自启动")
		else:
			_show_toast("无法更新开机自启动设置", 3.5, StageTheme.STATUS_ERROR)
	)
	_stage_panel.load_vrm_requested.connect(func() -> void: _file_dialog.popup_centered_ratio(0.6))
	_stage_panel.reset_view_angle_requested.connect(_reset_current_view_angle)
	_stage_panel.reset_today_requested.connect(func() -> void:
		_store.reset_today()
		_current_tier_index = 0
		_refresh_counter_ui()
		_show_toast("今日计数已归零")
	)
	_stage_panel.toggle_quiet_requested.connect(func() -> void: _set_quiet(not _quiet))
	_stage_panel.open_data_dir_requested.connect(func() -> void: OS.shell_open(ProjectSettings.globalize_path("user://")))
	_stage_panel.quit_requested.connect(func() -> void:
		_shutdown()
		get_tree().quit()
	)


func _apply_runtime_preferences() -> void:
	Engine.max_fps = _store.target_fps
	if _is_mobile:
		if not _store.show_effects:
			_vfx_layer.clear_all()
		_hud_bar.visible = true
		_hud_bar.modulate.a = 1.0
		return
	var win := get_window()
	win.always_on_top = _store.always_on_top
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_ALWAYS_ON_TOP, _store.always_on_top, win.get_window_id())
	if not _store.drag_enabled:
		_finish_drag()
	if not _store.show_effects:
		_vfx_layer.clear_all()
		_queue_hit_region()
	if not _store.auto_hide_counter:
		_hud_idle_sec = 0.0
		_hud_bar.visible = true
		_hud_bar.modulate.a = 1.0
		_queue_hit_region()
	else:
		_hud_idle_sec = 0.0


func _apply_accent_colors(accent: Color) -> void:
	var rim := StageTheme.RIM_BASE.lerp(Color(accent.r, accent.g, accent.b, 0.44), 0.55)
	_pill_style.border_color = rim
	_pill_style.bg_color = StageTheme.PILL_BG_HOVER if _pill_hovered else StageTheme.PILL_BG
	_menu_btn_normal.border_color = rim
	_menu_btn_hover.border_color = Color(accent.r, accent.g, accent.b, 0.72)
	_progress_fill_style.bg_color = accent
	if _hook_state == "ready":
		_jewel_style.bg_color = accent
	elif _hook_state == "error":
		_jewel_style.bg_color = StageTheme.STATUS_ERROR
	else:
		_jewel_style.bg_color = StageTheme.STATUS_STARTING
	_refresh_mobile_mode_dock(accent)


func _update_hud_auto_hide(delta: float) -> void:
	if _is_mobile or not _store.auto_hide_counter:
		return
	var reveal := _stage_panel.visible or _dragging
	if not reveal:
		var vp_size := get_viewport().get_visible_rect().size
		var win := get_window()
		if vp_size.x > 0.0 and vp_size.y > 0.0:
			var dpi_ratio := Vector2(win.size) / vp_size
			var local_mouse := Vector2(DisplayServer.mouse_get_position() - win.position) / dpi_ratio
			var hover_zone := Rect2(Vector2(20.0, 20.0), vp_size - Vector2(40.0, 12.0))
			reveal = hover_zone.has_point(local_mouse)
	if reveal:
		_hud_idle_sec = 0.0
	else:
		_hud_idle_sec += delta
	var target_alpha := 1.0 if _hud_idle_sec < HUD_AUTO_HIDE_DELAY_SEC else 0.0
	var was_visible := _hud_bar.visible
	var next_alpha := move_toward(_hud_bar.modulate.a, target_alpha, delta * HUD_FADE_SPEED)
	_hud_bar.modulate.a = next_alpha
	_hud_bar.visible = next_alpha > 0.005
	if was_visible != _hud_bar.visible:
		_queue_hit_region()


func _setup_tray_icon() -> void:
	if not DisplayServer.has_feature(DisplayServer.FEATURE_STATUS_INDICATOR):
		return
	_tray_icon = StatusIndicator.new()
	_tray_icon.tooltip = "DeskGhost · 小云演出台"
	var tray_px := clampi(roundi(16.0 * maxf(1.0, DisplayServer.screen_get_scale(DisplayServer.get_primary_screen()))), 16, 64)
	var icon_tex := StageTheme.load_icon(StageTheme.TRAY_ICON_PATH, tray_px)
	if icon_tex != null:
		_tray_icon.icon = icon_tex
	_tray_icon.pressed.connect(_on_tray_pressed)
	add_child(_tray_icon)


func _on_tray_pressed(button: int, screen_pos: Vector2i) -> void:
	if _quiet and button == MOUSE_BUTTON_LEFT:
		_restore_pet()
	else:
		_open_stage_panel_at(screen_pos)


func _on_menu_button_pressed() -> void:
	if _stage_panel.visible:
		_stage_panel.hide()
		return
	if Time.get_ticks_msec() - _panel_hidden_msec < MENU_REOPEN_GUARD_MSEC:
		return
	if _is_mobile:
		_sync_stage_panel()
		_stage_panel.popup_mobile(_get_canvas_size())
		return
	var vp_size := get_viewport().get_visible_rect().size
	var win := get_window()
	if vp_size.x <= 0.0 or vp_size.y <= 0.0:
		_open_stage_panel_at(DisplayServer.mouse_get_position())
		return
	var dpi_ratio := Vector2(win.size) / vp_size
	var rect := _menu_button.get_global_rect()
	var screen_rect := Rect2i(
		win.position + Vector2i((rect.position * dpi_ratio).round()),
		Vector2i((rect.size * dpi_ratio).round())
	)
	_open_stage_panel_near(screen_rect)


func _open_stage_panel_at(screen_pos: Vector2i) -> void:
	_open_stage_panel_near(Rect2i(screen_pos, Vector2i.ONE))


func _open_stage_panel_near(anchor_rect: Rect2i) -> void:
	_sync_stage_panel()
	_stage_panel.popup_near(anchor_rect)


func _sync_stage_panel() -> void:
	_stage_panel.sync_state({
		"today": _store.get_today_count(),
		"total": _store.total,
		"stage_mode": _store.stage_mode,
		"model_scale": _store.model_scale,
		"target_fps": _store.target_fps,
		"always_on_top": _store.always_on_top,
		"drag_enabled": _store.drag_enabled,
		"show_effects": _store.show_effects,
		"count_all_buttons": _store.count_all_buttons,
		"snap_to_bottom": _store.snap_to_bottom,
		"auto_hide_counter": _store.auto_hide_counter,
		"auto_start": GlobalClickListener.is_autostart_enabled(),
		"has_view_angle": _store.has_view_angle(_current_model_key, _animator.mode),
		"has_tray": _tray_icon != null,
		"quiet": _quiet,
		"hook_state": _hook_state,
	})


func _set_quiet(enabled: bool) -> void:
	if not _owns_state or _tray_icon == null or _quiet == enabled:
		return
	_quiet = enabled
	_dragging = false
	_finish_orbit()
	_counter_pulse = 0.0
	_toast_remaining = 0.0
	_toast_label.hide()
	_vfx_layer.clear_all()
	_pet_pivot.visible = not enabled
	_pet_pivot.process_mode = Node.PROCESS_MODE_DISABLED if enabled else Node.PROCESS_MODE_INHERIT
	_pet_stage.visible = not enabled
	_hud_layer.visible = not enabled
	get_window().disable_3d = enabled
	if enabled:
		_tray_icon.tooltip = "DeskGhost 安静模式 · 左键恢复"
		_hit_region.clear(get_window())
	else:
		_tray_icon.tooltip = "DeskGhost · 小云演出台"
		_hud_idle_sec = 0.0
		_hud_bar.visible = true
		_hud_bar.modulate.a = 1.0
		_refresh_counter_ui()
		_queue_hit_region()
	if _stage_panel.visible:
		_sync_stage_panel()


func _restore_pet() -> void:
	if not _owns_state:
		return
	_set_quiet(false)
	if get_window().mode == Window.MODE_MINIMIZED:
		get_window().mode = Window.MODE_WINDOWED


func set_stage_mode(mode: String, persist: bool = true) -> void:
	_finish_orbit()
	var target := mode if ClickStore.VALID_STAGE_MODES.has(mode) else "idle"
	_layout_window(target, true)
	_animator.set_mode(target)
	if _pet_stage != null:
		var prop_err := _pet_stage.set_mode(target)
		_model_root.transform = _pet_stage.get_performer_transform()
		if not prop_err.is_empty():
			_show_toast(prop_err, 3.5)
	_current_view_angle = _clamp_view_angle(target, _store.get_view_angle(_current_model_key, target))
	_fit_camera()
	if persist:
		if not _is_mobile:
			_store.set_window_position(get_window().position)
		_store.set_stage_mode(target)
	_refresh_counter_ui()
	_queue_hit_region()


func set_view_angle(angle_deg: Vector2, persist: bool = false) -> void:
	_current_view_angle = _clamp_view_angle(_animator.mode, angle_deg)
	_fit_camera()
	if persist:
		_store.set_view_angle(_current_model_key, _animator.mode, _current_view_angle, true)
		if not _store.has_view_angle(_current_model_key, _animator.mode):
			_current_view_angle = Vector2.ZERO
			_fit_camera()
		if _stage_panel.visible:
			_sync_stage_panel()
		_queue_hit_region()


func _reset_current_view_angle() -> void:
	_finish_orbit()
	_current_view_angle = Vector2.ZERO
	_store.reset_view_angle(_current_model_key, _animator.mode)
	_fit_camera()
	if _stage_panel.visible:
		_sync_stage_panel()
	_queue_hit_region()
	_show_toast("已重置当前场景角度")


func _load_initial_model() -> void:
	if not _store.last_vrm_path.is_empty():
		var saved_res := VrmLoader.load_vrm(_store.last_vrm_path)
		if saved_res["node"] != null:
			_mount_model(saved_res["node"] as Node3D, _store.last_vrm_path)
			return
		_show_toast("上次模型加载失败，尝试默认模型", 3.5)

	var bundled := VrmLoader.find_first_bundled_vrm()
	if not bundled.is_empty():
		var bundled_res := VrmLoader.load_vrm(bundled)
		if bundled_res["node"] != null:
			_mount_model(bundled_res["node"] as Node3D, bundled)
			return
		_show_toast(str(bundled_res["error"]) + "，已切换占位模型", 4.0)

	_mount_placeholder()


func _on_vrm_file_selected(path: String) -> void:
	_try_switch_vrm(path)


func _on_files_dropped(files: PackedStringArray) -> void:
	if files.is_empty():
		return
	_try_switch_vrm(files[0])


func _try_switch_vrm(path: String) -> void:
	var result := VrmLoader.load_vrm(path)
	if result["node"] == null:
		_show_toast(str(result["error"]), 3.5)
		return
	_mount_model(result["node"] as Node3D, path)
	_store.set_last_vrm_path(path)
	_show_toast("已加载: " + path.get_file(), 2.5)


func _mount_placeholder() -> void:
	var pet := PlaceholderPet.new()
	pet.position.y = VrmLoader.STAGE_FLOOR_Y
	_mount_model(pet, "")


func _mount_model(model: Node3D, model_path: String = "") -> void:
	_finish_orbit()
	if _current_model != null:
		_model_root.remove_child(_current_model)
		_current_model.queue_free()
	_current_model = model
	_current_model_key = ClickStore.normalize_model_key(model_path)
	_model_root.add_child(model)
	VrmLoader.refresh_skeleton_pose(model)
	_animator.bind(model, _store.stage_mode)
	if _pet_stage != null:
		_pet_stage.rebind_skeleton(VrmLoader.find_skeleton(model))
		var prop_err := _pet_stage.set_mode(_store.stage_mode)
		_model_root.transform = _pet_stage.get_performer_transform()
		if not prop_err.is_empty():
			_show_toast(prop_err, 3.5)
	if model.has_meta(&"local_bounds"):
		_model_bounds = model.get_meta(&"local_bounds") as AABB
	else:
		_model_bounds = VrmLoader.compute_local_bounds(model)
	_current_view_angle = _clamp_view_angle(_animator.mode, _store.get_view_angle(_current_model_key, _animator.mode))
	_fit_camera()
	_refresh_counter_ui()
	_queue_hit_region()


func _set_zoom(value: float, immediate: bool = false) -> void:
	_store.set_model_scale(value)
	_layout_window(_animator.mode, true)
	_fit_camera()
	if not _is_mobile:
		_store.set_window_position(get_window().position)
	if immediate:
		_store.flush()
	if _stage_panel.visible:
		_sync_stage_panel()
	_queue_hit_region()


func _layout_window(mode: String, preserve_bottom: bool) -> void:
	if _is_mobile:
		return
	var base_size := WIDE_WINDOW_SIZE if (mode == "keyboard" or mode == "drums") else COMPACT_WINDOW_SIZE
	var win := get_window()
	var old_rect := Rect2i(win.position, win.size)
	var saved_position := _store.window_position != Vector2i(-1, -1)
	if not preserve_bottom and saved_position:
		old_rect.position = _store.window_position
	var screen := _find_screen_for_rect(old_rect)
	var usable := DisplayServer.screen_get_usable_rect(screen)
	var zoom := _store.model_scale
	if usable.has_area():
		var screen_scale := Vector2(usable.size) / Vector2(base_size)
		zoom = minf(zoom, minf(screen_scale.x, screen_scale.y))
	var target := Vector2i((Vector2(base_size) * zoom).round())
	if old_rect.size != target:
		win.size = target
	if not usable.has_area():
		return
	var position := old_rect.position
	if preserve_bottom:
		var resize := old_rect.size - target
		position += Vector2i(resize.x / 2, resize.y)
	elif not saved_position or not usable.intersects(old_rect):
		position = usable.end - target - Vector2i.ONE * SCREEN_MARGIN_PX
	position = position.clamp(usable.position, usable.end - target)
	if preserve_bottom and _store.snap_to_bottom and (usable.end.y - (position.y + target.y)) <= SNAP_BOTTOM_THRESHOLD_PX:
		position.y = usable.end.y - target.y
	win.position = position


func _find_screen_for_rect(rect: Rect2i) -> int:
	var best := DisplayServer.get_primary_screen()
	var best_area := 0
	for screen_idx in range(DisplayServer.get_screen_count()):
		var usable := DisplayServer.screen_get_usable_rect(screen_idx)
		var area := usable.intersection(rect).get_area()
		if area > best_area:
			best_area = area
			best = screen_idx
	return best


func _get_base_camera_pose(mode: String) -> Dictionary:
	if mode == "keyboard":
		return {
			"position": _camera_home.origin + Vector3(0.0, 0.72, 0.0),
			"focus": Vector3(0.0, 0.60, 0.08),
		}
	if mode == "drums":
		var focus := Vector3(0.0, 0.65, 0.27)
		# View the whole kit from the floor-tom side so the bass drum clears the boots.
		var pos := focus + (_camera_home.origin - focus).rotated(Vector3.UP, deg_to_rad(-50.0))
		pos.y += 0.42
		return {"position": pos, "focus": focus}
	var forward := -_camera_home.basis.z
	var dist := -_camera_home.origin.z / forward.z
	return {
		"position": _camera_home.origin,
		"focus": _camera_home.origin + forward * dist,
	}


func _clamp_view_angle(mode: String, raw_angle: Vector2) -> Vector2:
	var base := _get_base_camera_pose(mode)
	var base_offset := (base["position"] as Vector3) - (base["focus"] as Vector3)
	var base_horiz := Vector2(base_offset.x, base_offset.z).length()
	var base_elev_deg := rad_to_deg(atan2(base_offset.y, base_horiz))
	var clamped_elev_deg := clampf(base_elev_deg + raw_angle.y, MIN_ELEVATION_DEG, MAX_ELEVATION_DEG)
	return Vector2(wrapf(raw_angle.x, -180.0, 180.0), clamped_elev_deg - base_elev_deg)


func _fit_camera() -> void:
	# Fit the character and active floor prop above the counter in the logical canvas.
	var base := _get_base_camera_pose(_animator.mode)
	var focus := base["focus"] as Vector3
	var base_offset := (base["position"] as Vector3) - focus
	var radius := base_offset.length()
	var base_horiz := Vector2(base_offset.x, base_offset.z).length()
	var base_yaw := atan2(base_offset.x, base_offset.z)
	var base_elev := atan2(base_offset.y, base_horiz)
	var target_yaw := base_yaw + deg_to_rad(_current_view_angle.x)
	var target_elev := clampf(
		base_elev + deg_to_rad(_current_view_angle.y),
		deg_to_rad(MIN_ELEVATION_DEG),
		deg_to_rad(MAX_ELEVATION_DEG)
	)
	var cos_elev := cos(target_elev)
	_camera.position = focus + Vector3(
		sin(target_yaw) * cos_elev,
		sin(target_elev),
		cos(target_yaw) * cos_elev
	) * radius
	_camera.look_at(focus, Vector3.UP)
	var light_yaw := Basis(Vector3.UP, deg_to_rad(_current_view_angle.x))
	_key_light.basis = light_yaw * _key_light_home_basis
	_fill_light.basis = light_yaw * _fill_light_home_basis
	var canvas := _get_canvas_size()
	if canvas.x <= 0.0 or canvas.y <= 0.0:
		return
	var frustum := tan(deg_to_rad(_camera.fov * 0.5))
	var half_view := canvas * 0.5
	var stage_bottom := maxf(half_view.y + 16.0, canvas.y - _get_bottom_reserve_px())
	var limits := Vector3(
		frustum * maxf(16.0, half_view.x - FRAME_MARGIN_PX) / half_view.y,
		frustum * maxf(16.0, half_view.y - FRAME_MARGIN_PX) / half_view.y,
		frustum * (stage_bottom - half_view.y) / half_view.y
	)
	var model_space := _camera.global_transform.affine_inverse() * _model_root.global_transform
	var retreat := _frame_retreat(_model_bounds, model_space, limits)
	var floor_info := _pet_stage.get_floor_prop_bounds()
	if bool(floor_info["valid"]):
		var prop_space := _camera.global_transform.affine_inverse() * _pet_stage.global_transform
		retreat = maxf(retreat, _frame_retreat(floor_info["aabb"] as AABB, prop_space, limits))
	_camera.position += _camera.basis.z * retreat
	if _is_mobile:
		var offset := _camera.position - focus
		var dist := maxf(MOBILE_MIN_CAMERA_DIST, offset.length() / clampf(_store.model_scale, ClickStore.MIN_SCALE, ClickStore.MAX_SCALE))
		if offset.length_squared() > 0.0001:
			_camera.position = focus + offset.normalized() * dist


static func _frame_retreat(bounds: AABB, to_camera: Transform3D, limits: Vector3) -> float:
	var retreat := 0.0
	for i in range(8):
		var p := to_camera * bounds.get_endpoint(i)
		var vertical_limit := limits.y if p.y >= 0.0 else limits.z
		var depth := maxf(absf(p.x) / limits.x, absf(p.y) / vertical_limit)
		retreat = maxf(retreat, p.z + depth)
	return retreat


func _compute_look_target() -> Vector2:
	if _is_mobile:
		return _touch_look_target if _touch_look_remaining > 0.0 else Vector2.ZERO
	var vp_size := get_viewport().get_visible_rect().size
	if vp_size.x <= 0.0 or vp_size.y <= 0.0:
		return Vector2.ZERO
	var head_world := _animator.get_head_world_position()
	if _camera.is_position_behind(head_world):
		return Vector2.ZERO
	var win := get_window()
	var head_vp := _camera.unproject_position(head_world)
	var dpi_ratio := Vector2(win.size) / vp_size
	var head_screen := Vector2(win.position) + head_vp * dpi_ratio
	var mouse_screen := Vector2(DisplayServer.mouse_get_position())
	var delta := mouse_screen - head_screen
	var model_fwd := Vector2(_model_root.global_basis.z.x, _model_root.global_basis.z.z)
	var cam_dir := Vector2(_camera.global_basis.z.x, _camera.global_basis.z.z)
	var facing := 1.0
	if model_fwd.length_squared() > 0.0001 and cam_dir.length_squared() > 0.0001:
		facing = model_fwd.normalized().dot(cam_dir.normalized())
	return Vector2((delta.x / LOOK_RANGE_X_PX) * facing, delta.y / LOOK_RANGE_Y_PX)


func _compute_vfx_anchor(canvas_size: Vector2) -> Vector2:
	var head_world := _animator.get_head_world_position()
	if _camera.is_position_behind(head_world):
		return Vector2(canvas_size.x * 0.5, canvas_size.y * 0.34)
	return _camera.unproject_position(head_world) + Vector2(0.0, -8.0)


func _on_global_click(button_code: String) -> void:
	if not _owns_state or not _store.record_click(button_code):
		return
	var now_key := ClickStore.today_key()
	if now_key != _last_date_key:
		_last_date_key = now_key
		_current_tier_index = 0
	var today := _store.get_today_count()
	var next_tier := StageTheme.get_tier_index(today)
	var leveled_up := next_tier > _current_tier_index
	_current_tier_index = next_tier
	if _quiet:
		if _stage_panel.visible:
			_sync_stage_panel()
		return
	_refresh_counter_ui()
	_counter_pulse = 1.0
	_animator.trigger_click(button_code)
	if _pet_stage != null:
		_pet_stage.trigger_click()
	if _current_model != null and _current_model.has_method("on_click_tap"):
		_current_model.call("on_click_tap")
	if _store.show_effects:
		var canvas := _get_canvas_size()
		var anchor := _compute_vfx_anchor(canvas)
		_vfx_layer.spawn_click(anchor, canvas, _animator.mode, _current_tier_index)
		if leveled_up:
			_vfx_layer.spawn_tier_up(anchor, canvas, _current_tier_index)
	if leveled_up:
		var tier := StageTheme.get_tier_info(_current_tier_index)
		_show_toast("解锁今日阶段 · " + str(tier["title"]), 3.2, tier["accent"] as Color)


func _on_global_key() -> void:
	if not _owns_state or _quiet or (_animator.mode != "keyboard" and _animator.mode != "drums"):
		return
	_animator.trigger_click("K")
	if _pet_stage != null:
		_pet_stage.trigger_click()


func _on_hook_status_changed(ready: bool, message: String) -> void:
	if not _owns_state:
		if DisplayServer.get_name() == "headless":
			push_error(message)
		else:
			OS.alert(message, "DeskGhost 启动失败")
		get_tree().quit(1)
		return
	_hook_state = "ready" if ready else "error"
	_hook_message = message
	_apply_accent_colors(_display_accent)
	_refresh_counter_tooltip()
	if not ready and not message.is_empty():
		_show_toast(message, 4.5, StageTheme.STATUS_ERROR)
	if _stage_panel.visible:
		_sync_stage_panel()


func _refresh_counter_ui() -> void:
	var today := _store.get_today_count()
	var mode := _animator.mode if _current_model != null else _store.stage_mode
	var metric := StageTheme.get_metric_word(mode)
	var tier := StageTheme.get_tier_info(_current_tier_index)
	_tier_icon.texture = StageTheme.load_icon(str(tier["icon"]), 20)
	_tier_icon.visible = _tier_icon.texture != null
	_metric_label.text = "%s +%s" % [metric, StageTheme.format_int(today)]
	var seg_progress := StageTheme.get_tier_segment_progress(today)
	_progress_fill.anchor_right = seg_progress
	_progress_fill.visible = seg_progress > 0.001
	_refresh_counter_tooltip()
	_refresh_mobile_mode_dock(_display_accent)
	if _stage_panel.visible:
		_sync_stage_panel()


func _refresh_counter_tooltip() -> void:
	var today := _store.get_today_count()
	var mode := _animator.mode if _current_model != null else _store.stage_mode
	var metric := StageTheme.get_metric_word(mode)
	var tier := StageTheme.get_tier_info(_current_tier_index)
	var status_line := "监听中"
	if _hook_state == "starting":
		status_line = "正在启动全局点击监听…"
	elif _hook_state == "error":
		status_line = _hook_message if not _hook_message.is_empty() else "全局点击监听已断开"
	var tier_line := "阶段：%s" % str(tier["title"])
	if _current_tier_index < StageTheme.TIERS.size() - 1:
		var next_tier := StageTheme.get_tier_info(_current_tier_index + 1)
		var remain := int(next_tier["threshold"]) - today
		tier_line += "（还差 %s 解锁「%s」）" % [StageTheme.format_int(remain), str(next_tier["title"])]
	else:
		tier_line += "（今日已满阶）"
	_counter_panel.tooltip_text = "今日%s +%s · 累计 %s\n%s\n%s | 左键拖动 · 右键拖动旋转 · 滚轮缩放 · 右键轻点控制台" % [
		metric,
		StageTheme.format_int(today),
		StageTheme.format_int(_store.total),
		tier_line,
		status_line,
	]


func _show_toast(message: String, duration: float = 2.5, accent: Color = StageTheme.RIM_BASE) -> void:
	_toast_style.border_color = StageTheme.RIM_BASE.lerp(Color(accent.r, accent.g, accent.b, 0.65), 0.65)
	_toast_label.text = message
	_toast_label.visible = true
	_toast_remaining = duration
	_queue_hit_region()


func _queue_hit_region() -> void:
	if _is_mobile or _quiet or _hit_region_pending or not is_inside_tree() or DisplayServer.get_name() == "headless":
		return
	_hit_region_pending = true
	_hit_region_remaining = HIT_REGION_INTERVAL
	RenderingServer.frame_post_draw.connect(_refresh_hit_region, CONNECT_ONE_SHOT)


func _refresh_hit_region() -> void:
	_hit_region_pending = false
	if _owns_state and not _quiet:
		_hit_region.refresh(get_window())
