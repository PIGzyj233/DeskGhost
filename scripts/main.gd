extends Node3D

enum MenuId {
	LOAD_VRM = 1,
	TOGGLE_ALL_BUTTONS = 2,
	RESET_SCALE = 3,
	RESET_TODAY = 4,
	OPEN_DATA_DIR = 5,
	QUIT = 6,
}

const PET_PADDING_PX := 26.0
const HUD_PADDING_PX := 10.0
const SCREEN_MARGIN_PX := 24
const IDLE_BOB_AMPLITUDE := 0.018
const IDLE_BOB_SPEED := 2.1
const CLICK_HOP_HEIGHT := 0.055
const CLICK_SQUASH := 0.075

@onready var _camera: Camera3D = $Camera3D
@onready var _pet_pivot: Node3D = $PetPivot
@onready var _model_root: Node3D = $PetPivot/ModelRoot
@onready var _click_listener: GlobalClickListener = $ClickListener
@onready var _counter_panel: PanelContainer = $HudLayer/RootControl/CounterPanel
@onready var _status_dot: Panel = $HudLayer/RootControl/CounterPanel/Row/StatusDot
@onready var _today_value: Label = $HudLayer/RootControl/CounterPanel/Row/TodayBox/TodayValue
@onready var _total_value: Label = $HudLayer/RootControl/CounterPanel/Row/TotalBox/TotalValue
@onready var _toast_label: Label = $HudLayer/RootControl/ToastLabel
@onready var _context_menu: PopupMenu = $ContextMenu
@onready var _file_dialog: FileDialog = $VrmFileDialog

var _store := ClickStore.new()
var _current_model: Node3D = null
var _model_bounds := AABB(Vector3(-0.4, 0.12, -0.4), Vector3(0.8, 1.4, 0.8))
var _dot_style := StyleBoxFlat.new()
var _tray_icon: StatusIndicator = null

var _dragging: bool = false
var _drag_offset := Vector2i.ZERO
var _idle_time: float = 0.0
var _bounce: float = 0.0
var _counter_pulse: float = 0.0
var _toast_remaining: float = 0.0
var _last_date_key: String = ""
var _date_check_accum: float = 0.0
var _last_passthrough_key := ""


func _ready() -> void:
	Engine.max_fps = 60
	_configure_window()
	_setup_status_dot()

	_store.load_state()
	_last_date_key = ClickStore.today_key()
	_apply_window_position()
	_apply_model_scale()
	_refresh_counter_labels()

	_setup_context_menu()
	_setup_tray_icon()
	_file_dialog.file_selected.connect(_on_vrm_file_selected)
	get_window().files_dropped.connect(_on_files_dropped)

	_click_listener.click_received.connect(_on_global_click)
	_click_listener.status_changed.connect(_on_hook_status_changed)
	_click_listener.start()

	_load_initial_model()
	call_deferred("_update_mouse_passthrough", true)


func _process(delta: float) -> void:
	_idle_time += delta
	_bounce = maxf(0.0, _bounce - delta * 6.5)
	_counter_pulse = maxf(0.0, _counter_pulse - delta * 8.0)

	var bob := sin(_idle_time * IDLE_BOB_SPEED) * IDLE_BOB_AMPLITUDE
	var hop := sin(_bounce * PI) * CLICK_HOP_HEIGHT
	var stretch := sin(_bounce * PI * 2.0) * CLICK_SQUASH * _bounce
	_pet_pivot.position.y = bob + hop
	_pet_pivot.scale = Vector3(1.0 - stretch * 0.6, 1.0 + stretch, 1.0 - stretch * 0.6)

	var pulse_scale := 1.0 + sin(_counter_pulse * PI) * 0.14
	_today_value.pivot_offset = _today_value.size * 0.5
	_today_value.scale = Vector2(pulse_scale, pulse_scale)

	if _dragging:
		get_window().position = DisplayServer.mouse_get_position() - _drag_offset

	if _toast_remaining > 0.0:
		_toast_remaining -= delta
		if _toast_remaining <= 0.0:
			_toast_label.visible = false
			_update_mouse_passthrough(true)

	_date_check_accum += delta
	if _date_check_accum >= 1.0:
		_date_check_accum = 0.0
		var now_key := ClickStore.today_key()
		if now_key != _last_date_key:
			_last_date_key = now_key
			_refresh_counter_labels()

	_store.tick_autosave(Time.get_ticks_msec())
	_update_mouse_passthrough(false)


func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_dragging = true
				_drag_offset = DisplayServer.mouse_get_position() - get_window().position
			elif _dragging:
				_dragging = false
				_store.set_window_position(get_window().position)
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			_open_context_menu_at(DisplayServer.mouse_get_position())
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_store.set_model_scale(_store.model_scale + 0.08)
			_apply_model_scale()
			_update_mouse_passthrough(true)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_store.set_model_scale(_store.model_scale - 0.08)
			_apply_model_scale()
			_update_mouse_passthrough(true)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_shutdown()
		get_tree().quit()


func _exit_tree() -> void:
	_shutdown()


func _shutdown() -> void:
	if _click_listener != null:
		_click_listener.stop()
	_store.flush()


func _configure_window() -> void:
	var win := get_window()
	win.transparent_bg = true
	win.transparent = true
	win.borderless = true
	win.always_on_top = true
	var wid := win.get_window_id()
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_TRANSPARENT, true, wid)
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true, wid)
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_ALWAYS_ON_TOP, true, wid)


func _setup_status_dot() -> void:
	_dot_style.bg_color = Color(0.95, 0.72, 0.25, 1.0)
	_dot_style.set_corner_radius_all(4)
	_status_dot.add_theme_stylebox_override("panel", _dot_style)
	_counter_panel.tooltip_text = "正在启动全局点击监听… | 左键拖动 · 滚轮缩放 · 右键菜单"


func _setup_context_menu() -> void:
	_context_menu.clear()
	_context_menu.add_item("加载 .vrm 模型…", MenuId.LOAD_VRM)
	_context_menu.add_separator()
	_context_menu.add_check_item("统计全部鼠标键（左/右/中）", MenuId.TOGGLE_ALL_BUTTONS)
	var toggle_idx := _context_menu.get_item_index(MenuId.TOGGLE_ALL_BUTTONS)
	_context_menu.set_item_checked(toggle_idx, _store.count_all_buttons)
	_context_menu.add_item("重置缩放 (100%)", MenuId.RESET_SCALE)
	_context_menu.add_item("归零今日计数", MenuId.RESET_TODAY)
	_context_menu.add_separator()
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
	_tray_icon.pressed.connect(func(_btn: int, pos: Vector2i) -> void:
		_open_context_menu_at(pos)
	)
	add_child(_tray_icon)


func _open_context_menu_at(screen_pos: Vector2i) -> void:
	var toggle_idx := _context_menu.get_item_index(MenuId.TOGGLE_ALL_BUTTONS)
	_context_menu.set_item_checked(toggle_idx, _store.count_all_buttons)
	_context_menu.reset_size()
	_context_menu.position = screen_pos
	_context_menu.popup()


func _on_menu_item_selected(id: int) -> void:
	match id:
		MenuId.LOAD_VRM:
			_file_dialog.popup_centered_ratio(0.6)
		MenuId.TOGGLE_ALL_BUTTONS:
			_store.set_count_all_buttons(not _store.count_all_buttons)
			_show_toast("已切换为：统计左/右/中键" if _store.count_all_buttons else "已切换为：仅统计左键")
		MenuId.RESET_SCALE:
			_store.set_model_scale(1.0)
			_apply_model_scale()
			_update_mouse_passthrough(true)
		MenuId.RESET_TODAY:
			_store.reset_today()
			_refresh_counter_labels()
			_show_toast("今日计数已归零")
		MenuId.OPEN_DATA_DIR:
			OS.shell_open(ProjectSettings.globalize_path("user://"))
		MenuId.QUIT:
			_shutdown()
			get_tree().quit()


func _load_initial_model() -> void:
	if not _store.last_vrm_path.is_empty():
		var saved_res := VrmLoader.load_vrm(_store.last_vrm_path)
		if saved_res["node"] != null:
			_mount_model(saved_res["node"] as Node3D)
			return
		_show_toast("上次模型加载失败，尝试默认模型", 3.5)

	var bundled := VrmLoader.find_first_bundled_vrm()
	if not bundled.is_empty():
		var bundled_res := VrmLoader.load_vrm(bundled)
		if bundled_res["node"] != null:
			_mount_model(bundled_res["node"] as Node3D)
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
	_mount_model(result["node"] as Node3D)
	_store.set_last_vrm_path(path)
	_show_toast("已加载: " + path.get_file(), 2.5)


func _mount_placeholder() -> void:
	var pet := PlaceholderPet.new()
	pet.position.y = VrmLoader.STAGE_FLOOR_Y
	_mount_model(pet)
	pet.set_meta(&"local_bounds", AABB(Vector3(-0.52, 0.14, -0.48), Vector3(1.04, 1.48, 0.96)))
	_model_bounds = pet.get_meta(&"local_bounds") as AABB


func _mount_model(model: Node3D) -> void:
	if _current_model != null:
		_model_root.remove_child(_current_model)
		_current_model.queue_free()
	_current_model = model
	_model_root.add_child(model)
	VrmLoader.refresh_skeleton_pose(model)
	if model.has_meta(&"local_bounds"):
		_model_bounds = model.get_meta(&"local_bounds") as AABB
	else:
		_model_bounds = VrmLoader.compute_local_bounds(model)
	_update_mouse_passthrough(true)


func _apply_model_scale() -> void:
	_model_root.scale = Vector3.ONE * _store.model_scale


func _apply_window_position() -> void:
	var win := get_window()
	if _store.window_position != Vector2i(-1, -1) and _is_position_visible(_store.window_position, win.size):
		win.position = _store.window_position
		return
	var usable := DisplayServer.screen_get_usable_rect(DisplayServer.get_primary_screen())
	win.position = Vector2i(
		usable.position.x + usable.size.x - win.size.x - SCREEN_MARGIN_PX,
		usable.position.y + usable.size.y - win.size.y - SCREEN_MARGIN_PX
	)


func _is_position_visible(pos: Vector2i, win_size: Vector2i) -> bool:
	var probe := Rect2i(pos, win_size).grow(-60)
	for screen_idx in range(DisplayServer.get_screen_count()):
		if DisplayServer.screen_get_usable_rect(screen_idx).intersects(probe):
			return true
	return false


func _on_global_click(button_code: String) -> void:
	if not _store.record_click(button_code):
		return
	_last_date_key = ClickStore.today_key()
	_refresh_counter_labels()
	_bounce = 1.0
	_counter_pulse = 1.0
	if _current_model != null and _current_model.has_method("on_click_tap"):
		_current_model.call("on_click_tap")


func _on_hook_status_changed(ready: bool, message: String) -> void:
	if ready:
		_dot_style.bg_color = Color(0.29, 0.87, 0.50, 1.0)
		_counter_panel.tooltip_text = "全局点击监听已就绪 | 左键拖动 · 滚轮缩放 · 右键菜单"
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
	_update_mouse_passthrough(true)


func _update_mouse_passthrough(force: bool) -> void:
	var vp_size := get_viewport().get_visible_rect().size
	if vp_size.x <= 0.0 or vp_size.y <= 0.0:
		return

	var hud_rect := _counter_panel.get_global_rect().grow(HUD_PADDING_PX)
	if _toast_label.visible:
		hud_rect = hud_rect.merge(_toast_label.get_global_rect().grow(6.0))
	hud_rect = _clamp_rect(hud_rect, vp_size)

	var pet_rect := _project_model_rect().grow(PET_PADDING_PX)
	pet_rect = _clamp_rect(pet_rect, vp_size)

	# Keep a single continuous stepped polygon spanning pet and counter pill.
	var key := "%d,%d,%d,%d|%d,%d,%d,%d" % [
		int(pet_rect.position.x / 4.0), int(pet_rect.position.y / 4.0),
		int(pet_rect.end.x / 4.0), int(pet_rect.end.y / 4.0),
		int(hud_rect.position.x / 4.0), int(hud_rect.position.y / 4.0),
		int(hud_rect.end.x / 4.0), int(hud_rect.end.y / 4.0),
	]
	if not force and key == _last_passthrough_key:
		return
	_last_passthrough_key = key

	var join_y := minf(pet_rect.end.y, hud_rect.position.y)
	var polygon := PackedVector2Array([
		Vector2(pet_rect.position.x, pet_rect.position.y),
		Vector2(pet_rect.end.x, pet_rect.position.y),
		Vector2(pet_rect.end.x, join_y),
		Vector2(hud_rect.end.x, join_y),
		Vector2(hud_rect.end.x, hud_rect.end.y),
		Vector2(hud_rect.position.x, hud_rect.end.y),
		Vector2(hud_rect.position.x, join_y),
		Vector2(pet_rect.position.x, join_y),
	])
	DisplayServer.window_set_mouse_passthrough(polygon, get_window().get_window_id())


func _project_model_rect() -> Rect2:
	var xform := _model_root.global_transform
	var min_pt := Vector2(INF, INF)
	var max_pt := Vector2(-INF, -INF)
	var any_in_front := false
	for i in range(8):
		var world_corner := xform * _model_bounds.get_endpoint(i)
		if _camera.is_position_behind(world_corner):
			continue
		any_in_front = true
		var screen_pt := _camera.unproject_position(world_corner)
		min_pt.x = minf(min_pt.x, screen_pt.x)
		min_pt.y = minf(min_pt.y, screen_pt.y)
		max_pt.x = maxf(max_pt.x, screen_pt.x)
		max_pt.y = maxf(max_pt.y, screen_pt.y)
	if not any_in_front:
		return Rect2(Vector2(70, 40), Vector2(220, 320))
	return Rect2(min_pt, (max_pt - min_pt).max(Vector2(60, 60)))


static func _clamp_rect(rect: Rect2, bounds: Vector2) -> Rect2:
	var x0 := clampf(rect.position.x, 0.0, bounds.x)
	var y0 := clampf(rect.position.y, 0.0, bounds.y)
	var x1 := clampf(rect.end.x, x0, bounds.x)
	var y1 := clampf(rect.end.y, y0, bounds.y)
	return Rect2(x0, y0, x1 - x0, y1 - y0)
