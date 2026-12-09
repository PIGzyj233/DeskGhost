extends Node3D

const WindowHitRegion := preload("res://scripts/window_hit_region.gd")

enum MenuId {
	LOAD_VRM = 1,
	TOGGLE_ALL_BUTTONS = 2,
	RESET_SCALE = 3,
	RESET_TODAY = 4,
	OPEN_DATA_DIR = 5,
	QUIT = 6,
	TOGGLE_QUIET = 7,
	RESET_VIEW_ANGLE = 8,
	MODE_IDLE = 10,
	MODE_SING = 11,
	MODE_KEYBOARD = 12,
	MODE_DRUMS = 13,
}

const STAGE_MENU_ITEMS := [
	{"id": MenuId.MODE_IDLE, "mode": "idle", "label": "待机"},
	{"id": MenuId.MODE_SING, "mode": "sing", "label": "手持唱歌"},
	{"id": MenuId.MODE_KEYBOARD, "mode": "keyboard", "label": "弹电子琴"},
	{"id": MenuId.MODE_DRUMS, "mode": "drums", "label": "打架子鼓"},
]

const COMPACT_WINDOW_SIZE := Vector2i(360, 440)
const WIDE_WINDOW_SIZE := Vector2i(480, 440)
const LOOK_RANGE_X_PX := 420.0
const LOOK_RANGE_Y_PX := 320.0
const SCREEN_MARGIN_PX := 24
const FRAME_MARGIN_PX := 16.0
const STAGE_BOTTOM_PX := 360.0
const HIT_REGION_INTERVAL := 1.0 / 20.0
const IDLE_BOB_AMPLITUDE := 0.018
const IDLE_BOB_SPEED := 2.1
const ORBIT_DRAG_THRESHOLD_PX := 6.0
const ORBIT_SENSITIVITY_DEG_PER_PX := 0.55
const MIN_ELEVATION_DEG := -45.0
const MAX_ELEVATION_DEG := 75.0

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
@onready var _counter_panel: PanelContainer = $HudLayer/RootControl/CounterPanel
@onready var _status_dot: Panel = $HudLayer/RootControl/CounterPanel/Row/StatusDot
@onready var _today_value: Label = $HudLayer/RootControl/CounterPanel/Row/TodayBox/TodayValue
@onready var _total_value: Label = $HudLayer/RootControl/CounterPanel/Row/TotalBox/TotalValue
@onready var _toast_label: Label = $HudLayer/RootControl/ToastLabel
@onready var _context_menu: PopupMenu = $ContextMenu
@onready var _file_dialog: FileDialog = $VrmFileDialog

var _store := ClickStore.new()
var _animator := PetAnimator.new()
var _pet_stage: PetStage = null
var _current_model: Node3D = null
var _model_bounds := AABB(Vector3(-0.4, 0.12, -0.4), Vector3(0.8, 1.4, 0.8))
var _dot_style := StyleBoxFlat.new()
var _tray_icon: StatusIndicator = null
var _hit_region := WindowHitRegion.new()
var _hit_region_remaining := 0.0
var _hit_region_pending := false
var _owns_state := false
var _quiet := false

var _dragging: bool = false
var _drag_offset := Vector2i.ZERO
var _right_pressed: bool = false
var _orbiting: bool = false
var _right_press_mouse := Vector2i.ZERO
var _orbit_last_mouse := Vector2i.ZERO
var _current_model_key: String = ClickStore.DEFAULT_MODEL_KEY
var _current_view_angle := Vector2.ZERO
var _idle_time: float = 0.0
var _counter_pulse: float = 0.0
var _toast_remaining: float = 0.0
var _last_date_key: String = ""
var _date_check_accum: float = 0.0


func _ready() -> void:
	Engine.max_fps = 60
	_configure_window()
	_hud_layer.hide()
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
	_hud_layer.show()
	_setup_status_dot()

	_pet_stage = PetStage.new()
	add_child(_pet_stage)

	_store.load_state()
	_last_date_key = ClickStore.today_key()
	_layout_window(_store.stage_mode, false)
	_refresh_counter_labels()

	_setup_context_menu()
	_setup_tray_icon()
	_file_dialog.file_selected.connect(_on_vrm_file_selected)
	get_window().files_dropped.connect(_on_files_dropped)
	get_window().focus_exited.connect(_finish_pointer_actions)

	_load_initial_model()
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

	var is_wide_instrument := _animator.mode == "keyboard" or _animator.mode == "drums"
	_pet_pivot.position.y = sin(_idle_time * IDLE_BOB_SPEED) * IDLE_BOB_AMPLITUDE * (0.45 if is_wide_instrument else 1.0)
	_pet_pivot.scale = Vector3.ONE

	_animator.update(delta, _compute_look_target())
	if _pet_stage != null:
		_pet_stage.update(delta)

	var pulse_scale := 1.0 + sin(_counter_pulse * PI) * 0.14
	_today_value.pivot_offset = _today_value.size * 0.5
	_today_value.scale = Vector2(pulse_scale, pulse_scale)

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
			_refresh_counter_labels()

	_hit_region_remaining -= delta
	if _hit_region_remaining <= 0.0:
		_queue_hit_region()


func _input(event: InputEvent) -> void:
	if not _owns_state or _quiet:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if not _right_pressed:
					_dragging = true
					_drag_offset = DisplayServer.mouse_get_position() - get_window().position
			else:
				_finish_drag()
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				if _dragging:
					return
				if _is_point_on_hud(mb.position):
					_open_context_menu_at(DisplayServer.mouse_get_position())
				else:
					_right_pressed = true
					_orbiting = false
					_right_press_mouse = DisplayServer.mouse_get_position()
					_orbit_last_mouse = _right_press_mouse
			elif _right_pressed:
				var was_orbiting := _orbiting
				_finish_orbit()
				if not was_orbiting:
					_open_context_menu_at(DisplayServer.mouse_get_position())
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_set_zoom(_store.model_scale + 0.08)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_set_zoom(_store.model_scale - 0.08)


func _is_point_on_hud(viewport_pos: Vector2) -> bool:
	return _counter_panel.visible and _counter_panel.get_global_rect().has_point(viewport_pos)


func _finish_pointer_actions() -> void:
	_finish_drag()
	_finish_orbit()


func _finish_drag() -> void:
	if not _dragging:
		return
	_dragging = false
	_layout_window(_animator.mode, true)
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
		_queue_hit_region()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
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
	win.transparent_bg = true
	win.transparent = true
	win.borderless = true
	win.always_on_top = true
	win.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	win.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	var wid := win.get_window_id()
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_TRANSPARENT, true, wid)
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true, wid)
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_ALWAYS_ON_TOP, true, wid)


func _setup_status_dot() -> void:
	_dot_style.bg_color = Color(0.95, 0.72, 0.25, 1.0)
	_dot_style.set_corner_radius_all(4)
	_status_dot.add_theme_stylebox_override("panel", _dot_style)
	_counter_panel.tooltip_text = "正在启动全局点击监听… | 左键拖动 · 右键拖动旋转 · 滚轮缩放 · 右键轻点菜单"


func _setup_context_menu() -> void:
	_context_menu.clear()
	for entry in STAGE_MENU_ITEMS:
		_context_menu.add_radio_check_item(str(entry["label"]), int(entry["id"]))
	_update_stage_menu_checks()
	_context_menu.add_separator()
	_context_menu.add_item("加载 .vrm 模型…", MenuId.LOAD_VRM)
	_context_menu.add_separator()
	_context_menu.add_check_item("统计全部鼠标键（左/右/中）", MenuId.TOGGLE_ALL_BUTTONS)
	var toggle_idx := _context_menu.get_item_index(MenuId.TOGGLE_ALL_BUTTONS)
	_context_menu.set_item_checked(toggle_idx, _store.count_all_buttons)
	_context_menu.add_item("重置缩放 (100%)", MenuId.RESET_SCALE)
	_context_menu.add_item("重置当前角度", MenuId.RESET_VIEW_ANGLE)
	_context_menu.add_item("归零今日计数", MenuId.RESET_TODAY)
	_context_menu.add_separator()
	if DisplayServer.has_feature(DisplayServer.FEATURE_STATUS_INDICATOR):
		_context_menu.add_item("安静模式", MenuId.TOGGLE_QUIET)
	_context_menu.add_item("打开数据目录", MenuId.OPEN_DATA_DIR)
	_context_menu.add_item("退出", MenuId.QUIT)
	_context_menu.id_pressed.connect(_on_menu_item_selected)


func _setup_tray_icon() -> void:
	if not DisplayServer.has_feature(DisplayServer.FEATURE_STATUS_INDICATOR):
		return
	_tray_icon = StatusIndicator.new()
	_tray_icon.tooltip = "VRM 桌面宠物（点击计数）"
	var icon_tex := load("res://icon.svg")
	if icon_tex is Texture2D:
		_tray_icon.icon = icon_tex as Texture2D
	_tray_icon.pressed.connect(_on_tray_pressed)
	add_child(_tray_icon)


func _on_tray_pressed(button: int, screen_pos: Vector2i) -> void:
	if _quiet and button == MOUSE_BUTTON_LEFT:
		_restore_pet()
	else:
		_open_context_menu_at(screen_pos)


func _set_quiet(enabled: bool) -> void:
	if not _owns_state or _tray_icon == null or _quiet == enabled:
		return
	_quiet = enabled
	_dragging = false
	_finish_orbit()
	_counter_pulse = 0.0
	_toast_remaining = 0.0
	_toast_label.hide()
	_pet_pivot.visible = not enabled
	_pet_pivot.process_mode = Node.PROCESS_MODE_DISABLED if enabled else Node.PROCESS_MODE_INHERIT
	_pet_stage.visible = not enabled
	_hud_layer.visible = not enabled
	get_window().disable_3d = enabled
	var menu_index := _context_menu.get_item_index(MenuId.TOGGLE_QUIET)
	if enabled:
		_context_menu.set_item_text(menu_index, "恢复桌宠")
		_tray_icon.tooltip = "DeskGhost 安静模式 · 左键恢复"
		_hit_region.clear(get_window())
	else:
		_context_menu.set_item_text(menu_index, "安静模式")
		_tray_icon.tooltip = "VRM 桌面宠物（点击计数）"
		_refresh_counter_labels()
		_queue_hit_region()


func _restore_pet() -> void:
	if not _owns_state:
		return
	_set_quiet(false)
	if get_window().mode == Window.MODE_MINIMIZED:
		get_window().mode = Window.MODE_WINDOWED


func _open_context_menu_at(screen_pos: Vector2i) -> void:
	_update_stage_menu_checks()
	var toggle_idx := _context_menu.get_item_index(MenuId.TOGGLE_ALL_BUTTONS)
	_context_menu.set_item_checked(toggle_idx, _store.count_all_buttons)
	var reset_angle_idx := _context_menu.get_item_index(MenuId.RESET_VIEW_ANGLE)
	if reset_angle_idx >= 0:
		_context_menu.set_item_disabled(reset_angle_idx, not _store.has_view_angle(_current_model_key, _animator.mode))
	_context_menu.reset_size()
	_context_menu.position = screen_pos
	_context_menu.popup()


func _update_stage_menu_checks() -> void:
	for entry in STAGE_MENU_ITEMS:
		var idx := _context_menu.get_item_index(int(entry["id"]))
		if idx >= 0:
			_context_menu.set_item_checked(idx, str(entry["mode"]) == _store.stage_mode)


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
		_store.set_window_position(get_window().position)
		_store.set_stage_mode(target)
	_update_stage_menu_checks()
	_queue_hit_region()


func set_view_angle(angle_deg: Vector2, persist: bool = false) -> void:
	_current_view_angle = _clamp_view_angle(_animator.mode, angle_deg)
	_fit_camera()
	if persist:
		_store.set_view_angle(_current_model_key, _animator.mode, _current_view_angle, true)
		if not _store.has_view_angle(_current_model_key, _animator.mode):
			_current_view_angle = Vector2.ZERO
			_fit_camera()
		_queue_hit_region()


func _reset_current_view_angle() -> void:
	_finish_orbit()
	_current_view_angle = Vector2.ZERO
	_store.reset_view_angle(_current_model_key, _animator.mode)
	_fit_camera()
	_queue_hit_region()
	_show_toast("已重置当前场景角度")


func _on_menu_item_selected(id: int) -> void:
	match id:
		MenuId.MODE_IDLE:
			set_stage_mode("idle")
		MenuId.MODE_SING:
			set_stage_mode("sing")
		MenuId.MODE_KEYBOARD:
			set_stage_mode("keyboard")
		MenuId.MODE_DRUMS:
			set_stage_mode("drums")
		MenuId.LOAD_VRM:
			_file_dialog.popup_centered_ratio(0.6)
		MenuId.TOGGLE_ALL_BUTTONS:
			_store.set_count_all_buttons(not _store.count_all_buttons)
			_show_toast("已切换为：统计左/右/中键" if _store.count_all_buttons else "已切换为：仅统计左键")
		MenuId.RESET_SCALE:
			_set_zoom(1.0)
		MenuId.RESET_VIEW_ANGLE:
			_reset_current_view_angle()
		MenuId.RESET_TODAY:
			_store.reset_today()
			_refresh_counter_labels()
			_show_toast("今日计数已归零")
		MenuId.OPEN_DATA_DIR:
			OS.shell_open(ProjectSettings.globalize_path("user://"))
		MenuId.TOGGLE_QUIET:
			_set_quiet(not _quiet)
		MenuId.QUIT:
			_shutdown()
			get_tree().quit()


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
	_queue_hit_region()


func _set_zoom(value: float) -> void:
	_store.set_model_scale(value)
	_layout_window(_animator.mode, true)
	_store.set_window_position(get_window().position)
	_queue_hit_region()


func _layout_window(mode: String, preserve_bottom: bool) -> void:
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
	win.content_scale_size = base_size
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
	win.position = position.clamp(usable.position, usable.end - target)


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
	var canvas := Vector2(get_window().content_scale_size)
	var frustum := tan(deg_to_rad(_camera.fov * 0.5))
	var half_view := canvas * 0.5
	var limits := Vector3(
		frustum * (half_view.x - FRAME_MARGIN_PX) / half_view.y,
		frustum * (half_view.y - FRAME_MARGIN_PX) / half_view.y,
		frustum * (STAGE_BOTTOM_PX - half_view.y) / half_view.y
	)
	var model_space := _camera.global_transform.affine_inverse() * _model_root.global_transform
	var retreat := _frame_retreat(_model_bounds, model_space, limits)
	var floor_info := _pet_stage.get_floor_prop_bounds()
	if bool(floor_info["valid"]):
		var prop_space := _camera.global_transform.affine_inverse() * _pet_stage.global_transform
		retreat = maxf(retreat, _frame_retreat(floor_info["aabb"] as AABB, prop_space, limits))
	_camera.position += _camera.basis.z * retreat


static func _frame_retreat(bounds: AABB, to_camera: Transform3D, limits: Vector3) -> float:
	var retreat := 0.0
	for i in range(8):
		var p := to_camera * bounds.get_endpoint(i)
		var vertical_limit := limits.y if p.y >= 0.0 else limits.z
		var depth := maxf(absf(p.x) / limits.x, absf(p.y) / vertical_limit)
		retreat = maxf(retreat, p.z + depth)
	return retreat


func _compute_look_target() -> Vector2:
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


func _on_global_click(button_code: String) -> void:
	if not _owns_state or not _store.record_click(button_code):
		return
	if _quiet:
		return
	_last_date_key = ClickStore.today_key()
	_refresh_counter_labels()
	_counter_pulse = 1.0
	_animator.trigger_click(button_code)
	if _pet_stage != null:
		_pet_stage.trigger_click()
	if _current_model != null and _current_model.has_method("on_click_tap"):
		_current_model.call("on_click_tap")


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
	if ready:
		_dot_style.bg_color = Color(0.29, 0.87, 0.50, 1.0)
		_counter_panel.tooltip_text = "全局点击监听已就绪 | 左键拖动 · 右键拖动旋转 · 滚轮缩放 · 右键轻点菜单"
	else:
		_dot_style.bg_color = Color(0.97, 0.44, 0.44, 1.0)
		_counter_panel.tooltip_text = message
		if not message.is_empty():
			_show_toast(message, 4.5)


func _refresh_counter_labels() -> void:
	_today_value.text = _format_int(_store.get_today_count())
	_total_value.text = _format_int(_store.total)


static func _format_int(value: int) -> String:
	var s := str(maxi(0, value))
	var out := ""
	var count := 0
	for i in range(s.length() - 1, -1, -1):
		if count > 0 and count % 3 == 0:
			out = "," + out
		out = s[i] + out
		count += 1
	return out


func _show_toast(message: String, duration: float = 2.5) -> void:
	_toast_label.text = message
	_toast_label.visible = true
	_toast_remaining = duration
	_queue_hit_region()


func _queue_hit_region() -> void:
	if _quiet or _hit_region_pending or not is_inside_tree() or DisplayServer.get_name() == "headless":
		return
	_hit_region_pending = true
	_hit_region_remaining = HIT_REGION_INTERVAL
	RenderingServer.frame_post_draw.connect(_refresh_hit_region, CONNECT_ONE_SHOT)


func _refresh_hit_region() -> void:
	_hit_region_pending = false
	if _owns_state and not _quiet:
		_hit_region.refresh(get_window())
