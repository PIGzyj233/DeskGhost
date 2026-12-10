class_name GlobalClickListener
extends Node

signal click_received(button_code: String)
signal key_pressed()
signal status_changed(ready: bool, message: String)
signal instance_decided(is_owner: bool)
signal show_requested()

var is_hook_ready: bool = false

var _pid: int = -1
var _stdio: FileAccess = null
var _stderr: FileAccess = null
var _thread: Thread = null
var _mutex := Mutex.new()
var _pending_buttons: PackedStringArray = PackedStringArray()
var _pending_keys: int = 0
var _stopping: bool = false
var _pending_status_update: bool = false
var _pending_ready: bool = false
var _pending_status_msg: String = ""
var _pending_instance := ""
var _pending_show := false


func start() -> void:
	if OS.has_feature("android") or OS.has_feature("ios"):
		instance_decided.emit(true)
		_emit_status(true, "")
		return
	if not OS.has_feature("windows"):
		instance_decided.emit(true)
		_emit_status(false, "全局点击统计仅支持 Windows")
		return
	var exe_path := resolve_hook_executable()
	if exe_path.is_empty():
		_emit_status(false, "未找到 native/GlobalClickHook.exe")
		return

	var state_dir := ProjectSettings.globalize_path("user://").simplify_path().to_lower()
	var hwnd := 0
	if DisplayServer.has_feature(DisplayServer.FEATURE_STATUS_INDICATOR):
		hwnd = DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, get_window().get_window_id())
	var args := PackedStringArray([str(OS.get_process_id()), state_dir.sha256_text(), str(hwnd)])
	# Blocking mode is safe here because _stdio is read strictly on the worker thread.
	var pipe := OS.execute_with_pipe(exe_path, args, true)
	if pipe.is_empty():
		_emit_status(false, "无法启动全局点击监听进程")
		return

	_pid = int(pipe.get("pid", -1))
	_stdio = pipe.get("stdio", null)
	_stderr = pipe.get("stderr", null)
	if _pid <= 0 or _stdio == null:
		_emit_status(false, "全局点击监听管道初始化失败")
		stop()
		return

	_stopping = false
	_thread = Thread.new()
	var err := _thread.start(_reader_loop)
	if err != OK:
		_emit_status(false, "监听读取线程启动失败")
		stop()


func stop() -> void:
	_mutex.lock()
	_stopping = true
	_mutex.unlock()
	if _pid > 0:
		if OS.is_process_running(_pid):
			OS.kill(_pid)
		_pid = -1
	if _thread != null and _thread.is_started():
		_thread.wait_to_finish()
	_thread = null
	if _stdio != null:
		_stdio.close()
		_stdio = null
	if _stderr != null:
		_stderr.close()
		_stderr = null
	is_hook_ready = false


func _process(_delta: float) -> void:
	var batch: PackedStringArray
	var key_count := 0
	var has_status := false
	var ready_val := false
	var msg_val := ""
	var instance := ""
	var show := false

	_mutex.lock()
	if not _pending_buttons.is_empty():
		batch = _pending_buttons.duplicate()
		_pending_buttons.clear()
	if _pending_keys > 0:
		key_count = _pending_keys
		_pending_keys = 0
	if _pending_status_update:
		has_status = true
		ready_val = _pending_ready
		msg_val = _pending_status_msg
		_pending_status_update = false
	instance = _pending_instance
	_pending_instance = ""
	show = _pending_show
	_pending_show = false
	_mutex.unlock()

	if not instance.is_empty():
		instance_decided.emit(instance == "OWNER")
		if instance == "DUPLICATE":
			return
	if show:
		show_requested.emit()
	if has_status:
		_emit_status(ready_val, msg_val)
	for button_code in batch:
		click_received.emit(button_code)
	for _i in range(mini(key_count, 2)):
		key_pressed.emit()


func _exit_tree() -> void:
	stop()


func _reader_loop() -> void:
	while true:
		var line := _stdio.get_line()
		if line.is_empty():
			var err := _stdio.get_error()
			if err != OK or _stdio.eof_reached():
				break
			continue
		var token := line.strip_edges()
		if token == "OWNER" or token == "DUPLICATE":
			_mutex.lock()
			_pending_instance = token
			_mutex.unlock()
			if token == "DUPLICATE":
				return
		elif token == "SHOW":
			_mutex.lock()
			_pending_show = true
			_mutex.unlock()
		elif token == "READY":
			_queue_status(true, "")
		elif token == "HOOK_FAILED":
			_queue_status(false, "无法安装全局鼠标监听")
		elif token == "L" or token == "R" or token == "M":
			_mutex.lock()
			_pending_buttons.append(token)
			_mutex.unlock()
		elif token == "K":
			_mutex.lock()
			_pending_keys += 1
			_mutex.unlock()

	_mutex.lock()
	var stopping := _stopping
	_mutex.unlock()
	if not stopping:
		_queue_status(false, "全局点击监听已断开")


func _queue_status(ready: bool, message: String) -> void:
	_mutex.lock()
	_pending_status_update = true
	_pending_ready = ready
	_pending_status_msg = message
	_mutex.unlock()


func _emit_status(ready: bool, message: String) -> void:
	is_hook_ready = ready
	status_changed.emit(ready, message)


static func resolve_hook_executable() -> String:
	var candidates := PackedStringArray([
		OS.get_executable_path().get_base_dir().path_join("native/GlobalClickHook.exe"),
		ProjectSettings.globalize_path("res://native/GlobalClickHook.exe"),
	])
	for path in candidates:
		if FileAccess.file_exists(path):
			return path
	return ""


static func get_autostart_command() -> String:
	var exe := OS.get_executable_path().replace("/", "\\")
	if OS.has_feature("standalone"):
		return "\"%s\"" % exe
	var proj := ProjectSettings.globalize_path("res://").simplify_path().replace("/", "\\").trim_suffix("\\")
	return "\"%s\" --path \"%s\"" % [exe, proj]


static func is_autostart_enabled() -> bool:
	if not OS.has_feature("windows"):
		return false
	var exe_path := resolve_hook_executable()
	if exe_path.is_empty():
		return false
	var output: Array = []
	if OS.execute(exe_path, PackedStringArray(["--get-autostart"]), output) != OK or output.is_empty():
		return false
	return str(output[0]).strip_edges() == "1"


static func set_autostart_enabled(enabled: bool) -> bool:
	if not OS.has_feature("windows"):
		return false
	var exe_path := resolve_hook_executable()
	if exe_path.is_empty():
		return false
	var args := PackedStringArray(["--set-autostart", get_autostart_command()]) if enabled \
		else PackedStringArray(["--clear-autostart"])
	return OS.execute(exe_path, args) == OK
