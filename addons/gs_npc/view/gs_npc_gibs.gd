class_name GSNpcGibs
extends RefCounted

## What a severed limb looks like: the limb's own triangles as a tumbling body, a raw stump on what is left, and blood.
## Drawn only; the server decides what came off ([GSNpcLimbs]). The limb is cut out of the model by vertex weight,
## not by scaling bones on a copy, which leaves stretched slivers; the skinned body hides it by collapsing its root bone.

## The default cap; the live one is [member GSNpcGore.max_gibs].
const MAX_GIBS := GSNpcGore.DEFAULT_MAX_GIBS
const GROUP := &"gs_npc_gibs"

static var _mesh_cache: Dictionary = {}
## A whole mesh's id and the bone collapsed -> the mesh that cut leaves, or null when it drops nothing.
static var _collapse_cache: Dictionary = {}
const COLLAPSE_CACHE_MAX := 256
const PRISTINE := &"gs_npc_pristine_mesh"
const COLLAPSED := &"gs_npc_collapsed_bones"
const STUMP_PREFIX := "Stump_"
const WOUND_PREFIX := "Wound_"
const WOUND_GROUP := &"gs_npc_wounds"
const POOL_SECONDS := 25.0

static var _blob_mat: StandardMaterial3D = null
static var _blob_mesh: SphereMesh = null
static var _pool_mat: StandardMaterial3D = null
static var _pool_mesh: CylinderMesh = null


static func drawn() -> bool:
	return DisplayServer.get_name() != "headless"


## Bone indices of [param root] and everything below it.
static func subtree(sk: Skeleton3D, root: int) -> Dictionary:
	var out := {root: true}
	var grew := true
	while grew:
		grew = false
		for i in sk.get_bone_count():
			if not out.has(i) and out.has(sk.get_bone_parent(i)):
				out[i] = true
				grew = true
	return out


## Vertices of one surface as the skeleton currently poses them.
static func skinned(sk: Skeleton3D, mi: MeshInstance3D, arrays: Array) -> PackedVector3Array:
	return GSSimNpcLimbs.skinned(sk, mi, arrays)


## Collapses [param root]'s bone and drops every triangle of the drawn body the collapse would drag into a sheet
## (its longest edge grows past [param grow] times and by a visible amount). Each body gets its own mesh copy,
## so the shared resource stays whole.
static func collapse_bone(sk: Skeleton3D, model: Node, root: int, grow := 2.0) -> void:
	GSSimNpcLimbs.collapse_bone(sk, model, root, grow, _collapse_cache)


## The direction a limb runs from its joint: away from its parent (the way [method spawn_gib] faces its cut), else toward its first child.
static func limb_axis(sk: Skeleton3D, root: int) -> Vector3:
	return GSSimNpcLimbs.limb_axis(sk, root)


## The limb's triangles in skeleton space, centred on its joint, or null when it has none.
static func limb_mesh(sk: Skeleton3D, model: Node, root: int, key: String) -> ArrayMesh:
	return GSSimNpcLimbs.limb_mesh(sk, model, root, key, _mesh_cache)


static func world_of(view: Node) -> Node:
	var tree := view.get_tree()
	return tree.current_scene if tree.current_scene != null else tree.root


static func flesh_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.42, 0.03, 0.05)
	m.roughness = 0.22
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.emission_enabled = true
	m.emission = Color(0.25, 0.0, 0.02)
	return m


static func bone_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.86, 0.82, 0.7)
	m.roughness = 0.6
	return m


static var _streak_mesh: CapsuleMesh


static func blood(burst: bool, dir: Vector3, style := GSNpcGore.STYLE_GENERIC) -> CPUParticles3D:
	return GSSimNpcLimbs.blood(burst, dir, style)


## Spawns the limb as a body in the world, at [param joint_world], and returns it (null headless or with
## nothing to draw).
static func spawn_gib(sk: Skeleton3D, model: Node, key: String, root: int, limb: StringName, d: Dictionary, joint_world: Vector3, impulse: Vector3) -> Node3D:
	return GSSimNpcLimbs.spawn_gib(sk, model, key, root, limb, d, joint_world, impulse)


## A raw cut on the part left behind, riding the parent bone: a flat-capped collar of flesh facing along the
## limb, a ring of pale muscle, a bone disc with a dark marrow dot, and a drip for a few seconds.
static func add_stump(sk: Skeleton3D, root: int, d: Dictionary, drip_blood := true) -> Node3D:
	return GSSimNpcLimbs.add_stump(sk, root, d, drip_blood)


## Radius of a cut face for a limb whose region is [param d]: wide enough to read as a wound from across a room.
static func stump_radius(d: Dictionary) -> float:
	return clampf(float(d.get("radius", 0.3)) * 0.55, 0.07, 0.2)


## The cut itself at the origin, facing [param dir]: a ragged, closed collar of torn flesh behind a torn face, a
## ring of pale muscle, an uneven bone disc with a dark marrow pit. Meshes are shared by variant and scaled.
static func cut_face(r: float, dir: Vector3) -> Node3D:
	return GSSimNpcLimbs.cut_face(r, dir)


const CAP_VARIANTS := 4
const CAP_SEGMENTS := 16
static var _cap_meshes: Dictionary = {}


static func _cap_part(variant: int, part: String, mat: Material, at: Vector3) -> MeshInstance3D:
	var key := "%d/%s" % [variant, part]
	if not _cap_meshes.has(key):
		_cap_meshes[key] = _build_cap(variant, part)
	var mi := MeshInstance3D.new()
	mi.mesh = _cap_meshes[key]
	mi.material_override = mat
	mi.position = at
	return mi


## One part of a unit-radius cut: a torn outline (radius jittered per segment) filled as a fan, so there is no
## hole and no perfect circle. The collar is the wall dropping from the face, closed at the bottom.
static func _build_cap(variant: int, part: String) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7919 * (variant + 1)
	var scale_of := {"collar": 1.0, "face": 1.0, "muscle": 0.8, "bone": 0.32, "marrow": 0.13}
	var jitter := {"collar": 0.16, "face": 0.16, "muscle": 0.12, "bone": 0.1, "marrow": 0.0}
	var base: float = scale_of[part]
	var j: float = jitter[part]
	var ring := PackedVector3Array()
	var outer := PackedFloat32Array()
	# The outline of the face is shared by all parts of a variant so the layers sit inside each other.
	var rng_face := RandomNumberGenerator.new()
	rng_face.seed = 104729 * (variant + 1)
	for i in CAP_SEGMENTS:
		outer.append(1.0 + rng_face.randf_range(-0.16, 0.16))
	for i in CAP_SEGMENTS:
		var ang := TAU * float(i) / CAP_SEGMENTS
		var rad := base * (outer[i] if part != "bone" and part != "marrow" else 1.0 + rng.randf_range(-j, j))
		if part == "muscle":
			rad = base * outer[i] * (1.0 + rng.randf_range(-j, j) * 0.5)
		ring.append(Vector3(cos(ang) * rad, 0.0, sin(ang) * rad))
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var idx := PackedInt32Array()
	if part == "collar":
		var depth := 1.5
		for i in CAP_SEGMENTS:
			var p := ring[i]
			verts.append(p)
			norms.append(Vector3(p.x, 0.0, p.z).normalized())
			verts.append(Vector3(p.x * 0.85, -depth, p.z * 0.85))
			norms.append(Vector3(p.x, 0.0, p.z).normalized())
		for i in CAP_SEGMENTS:
			var n := (i + 1) % CAP_SEGMENTS
			idx.append_array([i * 2, n * 2, i * 2 + 1, n * 2, n * 2 + 1, i * 2 + 1])
		# Closed at the far end so a thrown gib is solid from any side.
		var c := verts.size()
		verts.append(Vector3(0.0, -depth, 0.0))
		norms.append(Vector3.DOWN)
		for i in CAP_SEGMENTS:
			idx.append_array([c, i * 2 + 1, ((i + 1) % CAP_SEGMENTS) * 2 + 1])
	else:
		var wob := 0.04 if part == "face" else 0.0
		verts.append(Vector3(0.0, wob, 0.0))
		norms.append(Vector3.UP)
		for i in CAP_SEGMENTS:
			var p := ring[i]
			p.y = rng.randf_range(-wob, wob) if part == "face" else 0.0
			verts.append(p)
			norms.append(Vector3.UP)
		for i in CAP_SEGMENTS:
			idx.append_array([0, 1 + (i + 1) % CAP_SEGMENTS, 1 + i])
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


static func muscle_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.72, 0.2, 0.2)
	m.roughness = 0.35
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


static func marrow_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.3, 0.02, 0.03)
	m.roughness = 0.3
	return m


## Takes a limb off a drawn body: throws it as a gib, collapses its root bone and covers the cut. Returns the
## joint in world space, or `Vector3.INF` when the limb names no bone. [param key] names the cached limb mesh
## (definition id plus limb).
static func sever(sk: Skeleton3D, model: Node, key: String, limb: StringName, d: Dictionary, impulse: Vector3, silent := false) -> Vector3:
	return GSSimNpcLimbs.cut(sk, model, key, limb, d, impulse, silent)


## Cuts each limb of [param defs] once on a warm body under the loading cover, so a kind's first kill finds gib mesh and collapse cached
## (else 19-27 ms in its frame on staging02). [param key_prefix] is the one [method sever] passes ("<prefix>/<limb>"). The body is whole
## again after; an unbaked cut (a later second limb, a cleared cache) still runs in its frame. Returns the limbs baked.
static func prebake(sk: Skeleton3D, model: Node, key_prefix: String, defs: Dictionary) -> int:
	var earlier: Array = sk.get_meta(COLLAPSED, []) if sk != null else []
	if sk == null or model == null or not earlier.is_empty():
		return 0
	var baked := 0
	for limb: Variant in defs:
		var bones: Array = (defs[limb] as Dictionary).get("bones", []) if defs[limb] is Dictionary else []
		var root := sk.find_bone(String(bones[0])) if not bones.is_empty() else -1
		if root < 0:
			continue
		limb_mesh(sk, model, root, "%s/%s" % [key_prefix, limb])  # perf-lint: allow string_build once per limb, under the loading cover
		collapse_bone(sk, model, root)
		restore(sk, model)
		baked += 1
	return baked


static func live_free(n: Node) -> void:
	if n != null:
		n.queue_free()


## Undoes every [method sever] on [param sk]: bones back to full scale, the drawn meshes whole, stumps gone.
## [param model] limits the mesh restore to that scene (default: the skeleton's siblings under its parent).
static func restore(sk: Skeleton3D, model: Node = null) -> void:
	for b in sk.get_meta(COLLAPSED, []):
		sk.set_bone_pose_scale(int(b), Vector3.ONE)
	sk.remove_meta(COLLAPSED)
	for c in sk.get_children():
		if c is BoneAttachment3D and (String(c.name).begins_with(STUMP_PREFIX) or String(c.name).begins_with(WOUND_PREFIX)):
			sk.remove_child(c)
			c.queue_free()
	var scope: Node = model if model != null else (sk.owner if sk.owner != null else sk.get_parent())
	if scope == null:
		return
	for m in scope.find_children("*", "MeshInstance3D", true, false):
		if m.has_meta(PRISTINE):
			m.mesh = m.get_meta(PRISTINE)
			m.remove_meta(PRISTINE)


## Timer callbacks hold a WeakRef: a lambda capturing the node itself logs "Lambda capture was freed" when the node is gone first.
static func _make_room(tree: SceneTree) -> void:
	if GSNpcGore.max_wounds <= 0:
		return
	var live := tree.get_nodes_in_group(WOUND_GROUP)
	while live.size() >= GSNpcGore.max_wounds and not live.is_empty():
		var oldest := live[0] as Node
		live.remove_at(0)
		oldest.get_parent().remove_child(oldest)
		oldest.queue_free()


## A wet mark on the body where it was hit, riding the nearest bone. Pooled and capped; null headless, with gore
## off, or when no bone is near. [param world_point] is on or near the surface.
static func add_wound(sk: Skeleton3D, world_point: Vector3, size := 0.09) -> Node3D:
	if not drawn() or not GSNpcGore.wounds_enabled() or sk == null or not sk.is_inside_tree():
		return null
	var local := sk.global_transform.affine_inverse() * world_point
	var best := -1
	var best_d := INF
	var gone: Array = sk.get_meta(COLLAPSED, [])
	for i in sk.get_bone_count():
		if gone.has(i):
			continue
		var gap := sk.get_bone_global_pose(i).origin.distance_squared_to(local)
		if gap < best_d:
			best_d = gap
			best = i
	if best < 0:
		return null
	_make_room(sk.get_tree())
	if _blob_mat == null:
		_blob_mat = StandardMaterial3D.new()
		_blob_mat.albedo_color = Color(0.32, 0.01, 0.03)
		_blob_mat.roughness = 0.15
		_blob_mesh = SphereMesh.new()
		_blob_mesh.radius = 1.0
		_blob_mesh.height = 2.0
		_blob_mesh.radial_segments = 8
		_blob_mesh.rings = 4
		_blob_mesh.material = _blob_mat
	var att := BoneAttachment3D.new()
	att.name = "%s%d" % [WOUND_PREFIX, best]
	att.add_to_group(WOUND_GROUP)
	sk.add_child(att)
	att.bone_idx = best
	var mark := MeshInstance3D.new()
	mark.mesh = _blob_mesh
	var bone_local := sk.get_bone_global_pose(best).affine_inverse() * local
	var out := bone_local.normalized() if bone_local.length() > 0.001 else Vector3.UP
	var up := Vector3.UP if absf(out.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
	var basis := Basis.looking_at(out, up) * Basis.from_scale(Vector3(size, size * 0.8, size * 0.22))
	mark.transform = Transform3D(basis, bone_local)
	att.add_child(mark)
	return att


## A pool of blood on the floor at [param at] (a crawling body's trail): flat, shared mesh and material, capped
## with the wound marks and gone after [constant POOL_SECONDS]. Null headless or with gore off.
static func add_pool(tree: SceneTree, at: Vector3, radius := 0.22) -> Node3D:
	if not drawn() or not GSNpcGore.wounds_enabled() or tree == null:
		return null
	_make_room(tree)
	if _pool_mat == null:
		_pool_mat = StandardMaterial3D.new()
		_pool_mat.albedo_color = Color(0.28, 0.0, 0.02)
		_pool_mat.roughness = 0.1
		_pool_mesh = CylinderMesh.new()
		_pool_mesh.top_radius = 1.0
		_pool_mesh.bottom_radius = 1.0
		_pool_mesh.height = 0.004
		_pool_mesh.radial_segments = 10
		_pool_mesh.rings = 1
		_pool_mesh.material = _pool_mat
	var pool := MeshInstance3D.new()
	pool.mesh = _pool_mesh
	pool.add_to_group(WOUND_GROUP)
	pool.scale = Vector3(radius, 1.0, radius * 0.8)
	pool.rotation.y = randf() * TAU
	pool.position = at + Vector3(0.0, 0.012, 0.0)
	pool.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	(tree.current_scene if tree.current_scene != null else tree.root).add_child(pool)
	tree.create_timer(POOL_SECONDS).timeout.connect(pool.queue_free)
	return pool
