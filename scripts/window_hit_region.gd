extends RefCounted

const SAMPLE_SCALE := 3
const MAX_GRID_DIM := 160.0
const EDGE_MARGIN := 2

var _last_mask := PackedByteArray()
var _last_size := Vector2i.ZERO
var _mask := BitMap.new()


func refresh(window: Window) -> void:
	var image := window.get_texture().get_image()
	if image == null or image.is_empty():
		return
	# Cap the mask resolution so cost and edge padding stay bounded when enlarged.
	var win_size := Vector2(window.size)
	if win_size.x <= 0.0 or win_size.y <= 0.0:
		return
	var divisor := maxf(float(SAMPLE_SCALE), maxf(win_size.x, win_size.y) / MAX_GRID_DIM)
	var grid := Vector2i((win_size / divisor).round()).maxi(1)
	while image.get_width() >= grid.x * 2 and image.get_height() >= grid.y * 2:
		image.shrink_x2()
	image.resize(grid.x, grid.y, Image.INTERPOLATE_BILINEAR)
	var scan_rect := image.get_used_rect().grow(EDGE_MARGIN).intersection(Rect2i(Vector2i.ZERO, grid))
	_mask.create_from_image_alpha(image, 0.0)
	_mask.grow_mask(EDGE_MARGIN, scan_rect)
	var bytes := _mask.convert_to_image().get_data()
	if window.size == _last_size and bytes == _last_mask:
		return
	_last_size = window.size
	_last_mask = bytes
	var polygon := PackedVector2Array([Vector2.ZERO])
	var ratio := Vector2(window.size) / Vector2(grid)
	for y in range(scan_rect.position.y, scan_rect.end.y):
		var offset := y * grid.x
		var start := -1
		for x in range(scan_rect.position.x, scan_rect.end.x + 1):
			if x < scan_rect.end.x and bytes[offset + x] != 0:
				if start == -1:
					start = x
			elif start != -1:
				_append_span(polygon, Vector2i(start, y), x, ratio)
				start = -1
	_set_region(window, polygon)


func clear(window: Window) -> void:
	_last_size = Vector2i.ZERO
	_last_mask.clear()
	_set_region(window, PackedVector2Array())


static func _append_span(polygon: PackedVector2Array, start: Vector2i, right: int, ratio: Vector2) -> void:
	var top_left := (Vector2(start) * ratio).round()
	var bottom_right := (Vector2(right, start.y + 1) * ratio).round()
	# Windows fills this path even-odd. Each trip to a span is retraced so the
	# bridge contributes no clickable area between islands or across holes.
	var row_origin := Vector2(0.0, top_left.y)
	polygon.append(row_origin)
	polygon.append(top_left)
	polygon.append(Vector2(bottom_right.x, top_left.y))
	polygon.append(bottom_right)
	polygon.append(Vector2(top_left.x, bottom_right.y))
	polygon.append(top_left)
	polygon.append(row_origin)


static func _set_region(window: Window, polygon: PackedVector2Array) -> void:
	if polygon.size() < 3:
		# An empty array would make the whole window capture the mouse.
		polygon = PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])
	DisplayServer.window_set_mouse_passthrough(polygon, window.get_window_id())
