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
	return GSSimNpcLimbs.cap_material("flesh")


static func bone_material() -> StandardMaterial3D:
	return GSSimNpcLimbs.cap_material("bone")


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
	return GSSimNpcLimbs.cap_mesh(variant, part)


static func muscle_material() -> StandardMaterial3D:
	return GSSimNpcLimbs.cap_material("muscle")


static func marrow_material() -> StandardMaterial3D:
	return GSSimNpcLimbs.cap_material("marrow")


## Takes a limb off a drawn body: throws it as a gib, collapses its root bone and covers the cut. Returns the
## joint in world space, or `Vector3.INF` when the limb names no bone. [param key] names the cached limb mesh
## (definition id plus limb).
static func sever(sk: Skeleton3D, model: Node, key: String, limb: StringName, d: Dictionary, impulse: Vector3, silent := false) -> Vector3:
	return GSSimNpcLimbs.cut(sk, model, key, limb, d, impulse, silent)


## Cuts each limb of [param defs] once on a warm body under the loading cover, so a kind's first kill finds gib mesh and collapse cached
## (else 19-27 ms in its frame on staging02). [param key_prefix] is the one [method sever] passes ("<prefix>/<limb>"). The body is whole
## again after; an unbaked cut (a later second limb, a cleared cache) still runs in its frame. Returns the limbs baked.
static func prebake(sk: Skeleton3D, model: Node, key_prefix: String, defs: Dictionary) -> int:
	if sk == null or model == null:
		return 0
	return GSSimNpcLimbs.prebake_gibs(sk, model, key_prefix, defs, _mesh_cache, _collapse_cache)


static func live_free(n: Node) -> void:
	if n != null:
		n.queue_free()


## Undoes every [method sever] on [param sk]: bones back to full scale, the drawn meshes whole, stumps gone.
## [param model] limits the mesh restore to that scene (default: the skeleton's siblings under its parent).
static func restore(sk: Skeleton3D, model: Node = null) -> void:
	GSSimNpcLimbs.restore_gibs(sk, model)


## A wet mark on the body where it was hit, riding the nearest bone. Pooled and capped; null headless, with gore
## off, or when no bone is near. [param world_point] is on or near the surface.
static func add_wound(sk: Skeleton3D, world_point: Vector3, size := 0.09) -> Node3D:
	return GSSimNpcLimbs.add_wound(sk, world_point, size)


## A pool of blood on the floor at [param at] (a crawling body's trail): flat, shared mesh and material, capped
## with the wound marks and gone after [constant POOL_SECONDS]. Null headless or with gore off.
static func add_pool(tree: SceneTree, at: Vector3, radius := 0.22) -> Node3D:
	return GSSimNpcLimbs.add_pool(tree, at, radius)
