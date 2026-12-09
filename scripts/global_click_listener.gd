class_name GlobalClickListener
extends Node

signal click_received(button_code: String)
signal key_pressed()
signal status_changed(ready: bool, message: String)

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


func start() -> void:
	if not OS.has_feature("windows"):
		_emit_status(false, "全局点击统计仅支持 Windows")
		return
	var exe_path := _resolve_hook_executable()
	if exe_path.is_empty():
		_emit_status(false, "未找到 native/GlobalClickHook.exe")
		return

	var args := PackedStringArray([str(OS.get_process_id())])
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
	_stopping = true
	if _pid > 0:
		OS.kill(_pid)
		_pid = -1
	if _stdio != null:
		_stdio.close()
		_stdio = null
	if _stderr != null:
		_stderr.close()
		_stderr = null
	if _thread != null and _thread.is_started():
		_thread.wait_to_finish()
	_thread = null
	is_hook_ready = false


func _process(_delta: float) -> void:
	var batch: PackedStringArray
	var key_count := 0
	var has_status := false
	var ready_val := false
	var msg_val := ""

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
	_mutex.unlock()

	if has_status:
		_emit_status(ready_val, msg_val)
	for button_code in batch:
		click_received.emit(button_code)
	for _i in range(mini(key_count, 2)):
		key_pressed.emit()


func _exit_tree() -> void:
	stop()


func _reader_loop() -> void:
	while not _stopping and _stdio != null:
		var line := _stdio.get_line()
		if line.is_empty():
			var err := _stdio.get_error()
			if err != OK or _stdio.eof_reached():
				break
			continue
		var token := line.strip_edges()
		if token == "READY":
			_queue_status(true, "")
		elif token == "L" or token == "R" or token == "M":
			_mutex.lock()
			_pending_buttons.append(token)
			_mutex.unlock()
		elif token == "K":
			_mutex.lock()
			_pending_keys += 1
			_mutex.unlock()

	if not _stopping:
		var err_detail := "全局点击监听已断开"
		if _stderr != null and _stderr.get_length() > 0:
			var raw_err := _stderr.get_as_text().strip_edges()
			if not raw_err.is_empty():
				err_detail = "点击监听异常: " + raw_err
		_queue_status(false, err_detail)


func _queue_status(ready: bool, message: String) -> void:
	_mutex.lock()
	_pending_status_update = true
	_pending_ready = ready
	_pending_status_msg = message
	_mutex.unlock()


func _emit_status(ready: bool, message: String) -> void:
	is_hook_ready = ready
	status_changed.emit(ready, message)


func _resolve_hook_executable() -> String:
	var candidates := PackedStringArray([
		OS.get_executable_path().get_base_dir().path_join("native/GlobalClickHook.exe"),
		ProjectSettings.globalize_path("res://native/GlobalClickHook.exe"),
	])
	for path in candidates:
		if FileAccess.file_exists(path):
			return path
	return ""
