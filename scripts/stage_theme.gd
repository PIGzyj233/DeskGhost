class_name StageTheme
extends RefCounted

const PANEL_BG := Color(0.102, 0.118, 0.168, 0.90)
const HEADER_BG := Color(0.075, 0.088, 0.128, 0.94)
const CARD_BG := Color(0.150, 0.172, 0.236, 0.72)
const CARD_BG_SUBTLE := Color(0.132, 0.152, 0.212, 0.56)
const CARD_BG_HOVER := Color(0.176, 0.202, 0.276, 0.78)
const PILL_BG := Color(0.106, 0.124, 0.176, 0.80)
const PILL_BG_HOVER := Color(0.146, 0.168, 0.234, 0.88)
const PILL_BG_PRESSED := Color(0.086, 0.102, 0.148, 0.92)
const TOAST_BG := Color(0.102, 0.118, 0.170, 0.90)
const SEGMENT_TRACK_BG := Color(0.078, 0.092, 0.134, 0.76)

const RIM_BASE := Color(0.92, 0.95, 1.0, 0.18)
const RIM_SOFT := Color(0.92, 0.95, 1.0, 0.10)
const DARK_INK := Color(0.098, 0.110, 0.152, 0.98)
const TEXT_PRIMARY := Color(0.976, 0.968, 0.958, 0.98)
const TEXT_SECONDARY := Color(0.77, 0.81, 0.90, 0.88)
const TEXT_MUTED := Color(0.62, 0.67, 0.78, 0.68)
const DANGER_TEXT := Color(0.98, 0.56, 0.58, 0.96)

const STATUS_STARTING := Color(0.95, 0.75, 0.34, 1.0)
const STATUS_READY := Color(0.45, 0.88, 0.68, 1.0)
const STATUS_ERROR := Color(0.96, 0.45, 0.48, 1.0)

const ALLOWED_FPS := [30, 45, 60]
const TRAY_ICON_PATH := "res://assets/branding/app_icon.png"
const MENU_ICON_PATH := "res://assets/ui/icon_menu.png"
const HEADER_ORNAMENT_PATH := "res://assets/ui/ornament_header.png"
const VFX_ICON_PATHS := [
	"res://assets/ui/vfx_note_single.png",
	"res://assets/ui/vfx_note_double.png",
	"res://assets/ui/vfx_star_mint.png",
	"res://assets/ui/vfx_spark_gold.png",
]

const STAGE_MODES := [
	{"mode": "idle", "label": "待机", "metric": "余音", "icon": "res://assets/ui/mode_idle.png"},
	{"mode": "sing", "label": "手持唱歌", "metric": "余音", "icon": "res://assets/ui/mode_sing.png"},
	{"mode": "keyboard", "label": "弹电子琴", "metric": "旋律", "icon": "res://assets/ui/mode_keyboard.png"},
	{"mode": "drums", "label": "打架子鼓", "metric": "节拍", "icon": "res://assets/ui/mode_drums.png"},
]

const TIERS := [
	{
		"threshold": 0,
		"title": "晨雾微吟",
		"accent": Color(0.788, 0.820, 0.863, 1.0),
		"glow": Color(0.910, 0.941, 0.992, 0.55),
		"icon": "res://assets/ui/tier_0_cloud_bell.png",
		"vfx": [0],
	},
	{
		"threshold": 800,
		"title": "微光开麦",
		"accent": Color(0.969, 0.604, 0.753, 1.0),
		"glow": Color(0.969, 0.604, 0.753, 0.65),
		"icon": "res://assets/ui/tier_1_pink_mic.png",
		"vfx": [0, 1],
	},
	{
		"threshold": 2000,
		"title": "星河合弦",
		"accent": Color(0.682, 0.886, 0.980, 1.0),
		"glow": Color(0.682, 0.886, 0.980, 0.68),
		"icon": "res://assets/ui/tier_2_star_chord.png",
		"vfx": [0, 1, 2],
	},
	{
		"threshold": 3800,
		"title": "霓虹共鸣",
		"accent": Color(0.435, 0.784, 0.773, 1.0),
		"glow": Color(0.435, 0.784, 0.773, 0.70),
		"icon": "res://assets/ui/tier_3_glow_wand.png",
		"vfx": [1, 2, 3],
	},
	{
		"threshold": 6000,
		"title": "安可星穹",
		"accent": Color(0.933, 0.827, 0.604, 1.0),
		"glow": Color(0.933, 0.827, 0.604, 0.78),
		"icon": "res://assets/ui/tier_4_encore_vinyl.png",
		"vfx": [0, 1, 2, 3],
	},
]

const OPENTYPE_WGHT_TAG := 2003265652
const BUNDLED_SERIF_FONT_PATH := "res://assets/fonts/NotoSerifSC-UI.ttf"
const BUNDLED_SANS_FONT_PATH := "res://assets/fonts/NotoSansSC-UI.ttf"

static var _base_font_cache: Dictionary = {}
static var _serif_cache: Dictionary = {}
static var _sans_cache: Dictionary = {}
static var _icon_cache: Dictionary = {}


static func _configure_font_raster(font: Font) -> void:
	font.set("antialiasing", TextServer.FONT_ANTIALIASING_GRAY)
	font.set("hinting", TextServer.HINTING_NORMAL)
	font.set("subpixel_positioning", TextServer.SUBPIXEL_POSITIONING_DISABLED)


static func _wrap_font(base: Font, weight: int, fallbacks: Array[Font] = []) -> FontVariation:
	var varied := FontVariation.new()
	varied.base_font = base
	var variations := base.get_supported_variation_list()
	if variations.has(OPENTYPE_WGHT_TAG):
		var axis := variations[OPENTYPE_WGHT_TAG] as Vector3i
		varied.variation_opentype = {OPENTYPE_WGHT_TAG: clampi(weight, axis.x, axis.y)}
	if not fallbacks.is_empty():
		varied.fallbacks = fallbacks
	return varied


static func _load_bundled_font(path: String) -> FontFile:
	if _base_font_cache.has(path):
		return _base_font_cache[path] as FontFile
	var font: FontFile = null
	if ResourceLoader.exists(path):
		var loaded := load(path)
		if loaded is FontFile:
			font = loaded as FontFile
			_configure_font_raster(font)
	_base_font_cache[path] = font
	return font


static func _make_font(
	bundled_path: String,
	fallback_families: PackedStringArray,
	weight: int,
	extra_fallback: Font = null
) -> Font:
	var sys_base := SystemFont.new()
	sys_base.font_names = fallback_families
	sys_base.font_weight = weight
	_configure_font_raster(sys_base)
	var sys_font := _wrap_font(sys_base, weight)
	var bundled := _load_bundled_font(bundled_path)
	if bundled == null:
		return sys_font
	var chain: Array[Font] = []
	if extra_fallback != null:
		chain.append(extra_fallback)
	chain.append(sys_font)
	return _wrap_font(bundled, weight, chain)


static func make_serif_font(weight: int = 500) -> Font:
	if _serif_cache.has(weight):
		return _serif_cache[weight] as Font
	var font := _make_font(
		BUNDLED_SERIF_FONT_PATH,
		PackedStringArray([
			"Noto Serif SC",
			"Noto Serif CJK SC",
			"Source Han Serif SC",
			"Georgia",
			"STSong",
			"SimSun",
			"Microsoft YaHei UI",
			"serif",
		]),
		weight,
		make_sans_font(weight)
	)
	_serif_cache[weight] = font
	return font


static func make_sans_font(weight: int = 400) -> Font:
	if _sans_cache.has(weight):
		return _sans_cache[weight] as Font
	var font := _make_font(
		BUNDLED_SANS_FONT_PATH,
		PackedStringArray([
			"Noto Sans SC",
			"Noto Sans CJK SC",
			"Source Han Sans SC",
			"Microsoft YaHei UI",
			"Segoe UI",
			"sans-serif",
		]),
		weight
	)
	_sans_cache[weight] = font
	return font


static func load_icon(path: String, max_px: int = 0) -> Texture2D:
	var cache_key := "%s@%d" % [path, max_px] if max_px > 0 else path
	if _icon_cache.has(cache_key):
		return _icon_cache[cache_key] as Texture2D
	var tex: Texture2D = null
	if max_px > 0:
		var source := load_icon(path, 0)
		if source != null:
			var img := source.get_image()
			if img != null and not img.is_empty():
				var longest := maxi(img.get_width(), img.get_height())
				if longest > max_px:
					var scale := float(max_px) / float(longest)
					var w := maxi(1, roundi(img.get_width() * scale))
					var h := maxi(1, roundi(img.get_height() * scale))
					img.resize(w, h, Image.INTERPOLATE_LANCZOS)
					tex = ImageTexture.create_from_image(img)
			if tex == null:
				tex = source
	elif ResourceLoader.exists(path):
		var loaded := load(path)
		if loaded is Texture2D:
			tex = loaded as Texture2D
	_icon_cache[cache_key] = tex
	return tex


static func get_mode_info(mode: String) -> Dictionary:
	for entry in STAGE_MODES:
		if str(entry["mode"]) == mode:
			return entry
	return STAGE_MODES[0]


static func get_metric_word(mode: String) -> String:
	return str(get_mode_info(mode)["metric"])


static func get_tier_index(count: int) -> int:
	var safe_count := maxi(0, count)
	var result := 0
	for i in range(TIERS.size()):
		if safe_count >= int(TIERS[i]["threshold"]):
			result = i
	return result


static func get_tier_info(tier_index: int) -> Dictionary:
	return TIERS[clampi(tier_index, 0, TIERS.size() - 1)]


static func get_track_progress(count: int) -> float:
	var safe_count := maxi(0, count)
	var segments := TIERS.size() - 1
	if segments <= 0:
		return 1.0
	var max_threshold := int(TIERS[segments]["threshold"])
	if safe_count >= max_threshold:
		return 1.0
	for i in range(segments):
		var low := int(TIERS[i]["threshold"])
		var high := int(TIERS[i + 1]["threshold"])
		if safe_count < high:
			var frac := float(safe_count - low) / float(maxi(1, high - low))
			return (float(i) + clampf(frac, 0.0, 1.0)) / float(segments)
	return 1.0


static func get_tier_segment_progress(count: int) -> float:
	var safe_count := maxi(0, count)
	var idx := get_tier_index(safe_count)
	if idx >= TIERS.size() - 1:
		return 1.0
	var low := int(TIERS[idx]["threshold"])
	var high := int(TIERS[idx + 1]["threshold"])
	return clampf(float(safe_count - low) / float(maxi(1, high - low)), 0.0, 1.0)


static func sanitize_fps(value: int) -> int:
	return value if ALLOWED_FPS.has(value) else 60


static func format_int(value: int) -> String:
	var s := str(maxi(0, value))
	var out := ""
	var count := 0
	for i in range(s.length() - 1, -1, -1):
		if count > 0 and count % 3 == 0:
			out = "," + out
		out = s[i] + out
		count += 1
	return out


static func make_box(
	bg: Color,
	radius: int,
	border_color: Color = Color(0.0, 0.0, 0.0, 0.0),
	border_width: int = 0,
	pad_h: float = 0.0,
	pad_v: float = 0.0
) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.set_corner_radius_all(radius)
	box.border_color = border_color
	box.set_border_width_all(border_width)
	box.content_margin_left = pad_h
	box.content_margin_right = pad_h
	box.content_margin_top = pad_v
	box.content_margin_bottom = pad_v
	box.anti_aliasing = true
	box.anti_aliasing_size = 0.8
	return box


static func make_top_rounded_box(
	bg: Color,
	radius: int,
	bottom_border: Color = Color(0.0, 0.0, 0.0, 0.0),
	pad_h: float = 0.0,
	pad_v: float = 0.0
) -> StyleBoxFlat:
	var box := make_box(bg, 0, bottom_border, 0, pad_h, pad_v)
	box.corner_radius_top_left = radius
	box.corner_radius_top_right = radius
	box.border_width_bottom = 1 if bottom_border.a > 0.0 else 0
	return box
