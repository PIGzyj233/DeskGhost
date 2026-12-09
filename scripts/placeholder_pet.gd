class_name PlaceholderPet
extends Node3D

var _left_paw: MeshInstance3D
var _right_paw: MeshInstance3D
var _tap_left: bool = true
var _left_tap: float = 0.0
var _right_tap: float = 0.0
var _base_paw_y: float = 0.44


func _ready() -> void:
	var mat_cream := _toon_mat(Color(0.99, 0.96, 0.92))
	var mat_blush := _toon_mat(Color(0.98, 0.69, 0.75))
	var mat_accent := _toon_mat(Color(0.55, 0.74, 0.97))
	var mat_eye := _toon_mat(Color(0.14, 0.14, 0.20), 0.18)
	var mat_shine := _toon_mat(Color(1.0, 1.0, 1.0), 0.0, true)

	# Body
	var body := _add_capsule(0.32, 0.36, mat_cream, Vector3(0.0, 0.39, 0.0))
	body.scale = Vector3(1.05, 0.95, 0.95)

	# Collar
	var collar_mesh := TorusMesh.new()
	collar_mesh.inner_radius = 0.24
	collar_mesh.outer_radius = 0.31
	collar_mesh.rings = 24
	collar_mesh.ring_segments = 12
	var collar := MeshInstance3D.new()
	collar.mesh = collar_mesh
	collar.material_override = mat_accent
	collar.position = Vector3(0.0, 0.64, 0.01)
	collar.rotation_degrees = Vector3(6.0, 0.0, 0.0)
	add_child(collar)

	# Head
	var head := _add_sphere(0.46, mat_cream, Vector3(0.0, 1.02, 0.0))
	head.scale = Vector3(1.08, 0.95, 0.98)

	# Ears
	for side in [-1.0, 1.0]:
		var ear := _add_cone(0.15, 0.34, mat_cream, Vector3(side * 0.28, 1.43, -0.02))
		ear.rotation_degrees = Vector3(6.0, 0.0, -side * 22.0)
		var inner := _add_cone(0.085, 0.22, mat_blush, Vector3(side * 0.28, 1.42, 0.035))
		inner.rotation_degrees = Vector3(10.0, 0.0, -side * 22.0)

		# Eyes (static; eye tracking intentionally deferred)
		var eye := _add_sphere(0.072, mat_eye, Vector3(side * 0.175, 1.03, 0.415))
		eye.scale = Vector3(0.88, 1.18, 0.55)
		_add_sphere(0.024, mat_shine, Vector3(side * 0.175 - 0.02, 1.06, 0.448))

		# Cheeks
		var cheek := _add_sphere(0.068, mat_blush, Vector3(side * 0.285, 0.94, 0.365))
		cheek.scale = Vector3(1.15, 0.62, 0.35)

	# Tiny nose
	var nose := _add_sphere(0.032, mat_blush, Vector3(0.0, 0.96, 0.448))
	nose.scale = Vector3(1.2, 0.85, 0.7)

	# Paws (alternate tap pulse on global click)
	_left_paw = _add_sphere(0.115, mat_cream, Vector3(-0.27, _base_paw_y, 0.27))
	_left_paw.scale = Vector3(1.0, 0.78, 1.2)
	_right_paw = _add_sphere(0.115, mat_cream, Vector3(0.27, _base_paw_y, 0.27))
	_right_paw.scale = Vector3(1.0, 0.78, 1.2)


func _process(delta: float) -> void:
	_left_tap = maxf(0.0, _left_tap - delta * 8.0)
	_right_tap = maxf(0.0, _right_tap - delta * 8.0)
	_left_paw.position.y = _base_paw_y - sin(_left_tap * PI) * 0.10
	_right_paw.position.y = _base_paw_y - sin(_right_tap * PI) * 0.10


func on_click_tap() -> void:
	if _tap_left:
		_left_tap = 1.0
	else:
		_right_tap = 1.0
	_tap_left = not _tap_left


func _toon_mat(color: Color, roughness: float = 0.88, unshaded: bool = false) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	mat.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
	mat.specular_mode = BaseMaterial3D.SPECULAR_TOON
	if unshaded:
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return mat


func _add_sphere(radius: float, mat: Material, pos: Vector3) -> MeshInstance3D:
	var m := SphereMesh.new()
	m.radius = radius
	m.height = radius * 2.0
	m.radial_segments = 24
	m.rings = 14
	var inst := MeshInstance3D.new()
	inst.mesh = m
	inst.material_override = mat
	inst.position = pos
	add_child(inst)
	return inst


func _add_capsule(radius: float, height: float, mat: Material, pos: Vector3) -> MeshInstance3D:
	var m := CapsuleMesh.new()
	m.radius = radius
	m.height = radius * 2.0 + height
	var inst := MeshInstance3D.new()
	inst.mesh = m
	inst.material_override = mat
	inst.position = pos
	add_child(inst)
	return inst


func _add_cone(radius: float, height: float, mat: Material, pos: Vector3) -> MeshInstance3D:
	var m := CylinderMesh.new()
	m.top_radius = 0.015
	m.bottom_radius = radius
	m.height = height
	m.radial_segments = 18
	var inst := MeshInstance3D.new()
	inst.mesh = m
	inst.material_override = mat
	inst.position = pos
	add_child(inst)
	return inst
