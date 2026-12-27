# GameSpice NPC

**What an NPC is.** A catalogue of definitions, spawning with a population budget, health and damage, a perception layer that commits to a target, and navigation generated from the constants a code-built map was drawn from. 3D and 2D (the XZ plane).

Also requires **GameSpice Profile** (`GSProfileSet`, `GSProfile`, `GSProfileRuntime`, split from GameSpice Core): link `addons/gs_profile` next to `addons/gs_core`.

Read the family [CLAUDE.md](../../CLAUDE.md) first; this file is only what is specific to NPCs. How one decides is gs-npc-ai; population and pacing are gs-npc-ai-director.

**Depends on GameSpice Core and nothing else.** Not GameSpice Net, GameSpice Combat or GameSpice Map: each is a seam a host wires up, and naming any of them would make this addon fail to parse in a project that does not have it.

Profiles: `GSNpcProfiles` (the `npc` kind) offers `profile_schemas()`, so gs-core's `tools/profile_check.gd` (gs-ci `profiles: true`) validates a repo's `cfg/**/npc/*.yml` with no `--schema` script (API 4).

## Read before

| Read | Before |
| --- | --- |
| [docs/runtime.md](docs/runtime.md) | definitions and brains, authority and replication, perception, the limits, death and reclaim, unbinding, 2D, what is deliberately not here |
| [docs/navigation.md](docs/navigation.md) | the builder, smoothing, filters, partial paths, cover, indexing at scale |
| [docs/history.md](docs/history.md) | the bugs, and how each looked |

## Layout

| Path | What |
| --- | --- |
| `addons/gs_npc/core/` | `GSNpcDef` (one kind, checkable without loading a scene), `GSNpcCatalogue` (JSON an operator edits), `GSNpcLimits` (a `GSConfig`), `GSNpcInstance` (one NPC in the world) |
| `addons/gs_npc/runtime/` | `GSNpcSpawner` (the node a game adds: spawn, sense, think, hurt, reclaim), `GSNpcSenses`, `GSNpcBrain` (extended by path) |
| `addons/gs_npc/nav/` | `GSNpcNavData` (points, areas, flags, cover, digest), `GSNpcNavBuilder`, `GSNpcNavFilter`, `GSNpcNavGraph` (A*, smoothing, partial paths; helpers `GSNpcNavLine` straight-walk and cut edges, `GSNpcNavSmooth` smoothing and leg memo, `GSNpcNavIndex` builder cell lookups), `GSNpcPath`, `GSNpcNavEdits` (manual edits in `user://nav_edits/<map>.json`), `GSNpcNavTools` (the `nav_*` verbs), `GSNpcNavPrune` (prune against physics: nudge, ledge columns, loose joins, `required` bridges) |
| `addons/gs_npc/view/` | `GSNpcGibs`: cuts a severed limb out of a skinned mesh, stump and blood (drawn only); `prebake` caches a body's limb cuts under a loading cover |
| `addons/gs_npc/runtime/gs_npc_limbs.gd` | `GSNpcLimbs`: shootable limbs on a body (regions from bones, health, `mask()` for `GSNpcNetSync.limb_specs()`, `speed_scale()`); tuned by `limbs:` in `cfg/addons/gs-npc/*.yml` |
| `addons/gs_npc/runtime/gs_npc_hover.gd` | `GSNpcHover`: a jetpack as a state machine (lift, cruise, hover, land, fuel, disable) that returns the velocity to move at; holds no node and does no pathing |
| `addons/gs_npc/core/gs_npc_gore.gd` | `GSNpcGore`: the process-wide gore dial (`level` 0 off, 1 stumps, 2 gibs and spray, 3 softer limbs and heavier spray; `max_gibs`). A game maps its cvars `gore_level` / `gore_max_gibs` / `gore_max_wounds` onto it; level 0 makes every limb call a no-op. **Replication design**: no gore level crosses the wire. The server's `level` decides whether a limb comes off, which reaches clients as the limb mask; `view_cap` is the player's own ceiling (their `gore` setting) and only trims what a machine draws (`drawn_level()`), so a client can never show more than the server allowed. `GSNpcGibs.add_wound` / `add_pool` draw pooled wound marks and floor blood, client-only, capped by `max_wounds` |
| `addons/gs_npc/net/` | `GSNpcNetSync`: what replicates, as strings; never names GameSpice Net |
| `fixtures/` | bodies (3D and 2D) and brains for the suite, written the pack-safe way |
| `examples/npc_selftest.tscn` | the suite |

## Running and testing

- Link `addons/gs_core` once ([development setup](../../docs/development-setup.md)), then the family's two steps ([family CLAUDE.md](../../CLAUDE.md#validating-anything)) and `timeout 120 godot --headless --path . res://examples/npc_selftest.tscn`. Exits non-zero on failure.
- The games that run NPCs (game-fatal-contact, game-airdrift, game-playlot, game-zombie-zone, game-hungario in 2D) are where most of this addon's bugs were found; run the ones a change touches.

## Rules that bite

**Definitions and runtime**

- A brain is named by PATH in the definition and extends by path, never `class_name`: a mounted pack's globals do not register. [runtime](docs/runtime.md#an-npc-is-a-definition-not-a-scene)
- NPCs are server-authoritative and never predicted. Never write a received position onto something this machine simulates (`GSNpcNetSync.apply`). [runtime](docs/runtime.md#server-authoritative-and-not-predicted)
- `face(d)` is `look_at(position + d)`; `yaw_of` is `rotation.y`. Change one and the round-trip check must still pass. [runtime](docs/runtime.md#face-and-facing-agree)
- Perception commits: `switch_ratio` 0.6, `commitment_grace` 3 s from the last sighting, a perceived rival ends the grace, hearing before sight. [runtime](docs/runtime.md#perception-commits-and-that-is-the-whole-class)
- Sight lines start at `eye_height`, never the feet. [runtime](docs/runtime.md#perception-commits-and-that-is-the-whole-class)
- Seed choices from `npc.seed`, never `instance_id` or `get_instance_id()`: the object id moves when anything else is allocated first. `instance_id` stays the identity. [runtime](docs/runtime.md#an-npcs-seed-is-per-spawn-never-its-object-id)
- Stagger keys on dictionary position, never instance id. [runtime](docs/runtime.md#perception-commits-and-that-is-the-whole-class)
- `engaged_at` (busy; refreshed every pass) is not `target_since` (reaction clock; set on change only). [runtime](docs/runtime.md#engaged_at-and-target_since-are-different-questions)
- `sight_scale` scales sight only, never hearing. [runtime](docs/runtime.md#sight_scale-is-per-npc-the-definitions-range-per-kind)
- `require_navigable_spawn` with no nav data allows every spawn; judging a spawn uses `nearest_point()`, never `snap()`. [runtime](docs/runtime.md#the-limits-and-why-each-one-exists)
- `died` is a kill, `removed` is any departure. [runtime](docs/runtime.md#dying-and-being-reclaimed-are-not-the-same-event)
- The spawner `unbind()`s every brain on `remove()` and on its own `NOTIFICATION_PREDELETE` (not `_exit_tree`); a brain subclass drops what it built in `_npc_unbound()`. [runtime](docs/runtime.md#a-brain-and-its-npc-point-at-each-other-so-the-spawner-lets-go-of-both)
- 2D is `Vector3(x, 0, y)`; `two_dimensional` is one flag; `spawn`/`spawn_2d` refuse the wrong body and free it; a 2D definition sets `require_line_of_sight = false`. [runtime](docs/runtime.md#2d-a-2d-world-is-the-xz-plane)

**Navigation**

- Nav data is generated from the map's constants and checked by `source_digest` in the game's suite; a drifted navmesh is an NPC in a wall. [navigation](docs/navigation.md#generated-from-the-maps-constants-not-baked)
- Builder: height gap over half a spacing is not a neighbour; stairs of steps need `add_link()`; neighbours reach 1.5 spacings; "the same place" is by distance. [navigation](docs/navigation.md#the-builder)
- `can_walk_straight` asks connectivity (edges the builder drew), never proximity. [navigation](docs/navigation.md#smoothing-because-a-grid-can-only-turn-eight-ways)
- Filters apply to the start point too; flags are per kind (`nav_exclude_flags`), costs per area. [navigation](docs/navigation.md#areas-and-flags-because-passable-is-two-questions)
- A partial path never has the goal appended; a finished partial path waits for its interval; unreachable goals are answered from the component labels. [navigation](docs/navigation.md#partial-paths-because-standing-still-is-not-an-answer)
- Indexed lookups must return the brute-force scan's answer, ties included (lowest index wins). [navigation](docs/navigation.md#at-scale)
- `find_path` searches with `AStar3D` (one per filter signature); the script A* is the reference (`use_native_search = false`) and must find paths as short. Under it, `GSNpcNavNativeSearch` (gs-sim `GSSimNavSearch`) answers `get_id_path`'s exact ids from a copy hung on the `AStar3D`; whatever changes the `AStar3D` after `prepare` (a weight) must reach the copy (`sync_weight`). [navigation](docs/navigation.md#at-scale)
- `can_walk_straight` probes no wider than 0.75 spacings; a stuck follower calls `GSNpcPath.go_rough` for unsmoothed corners; `smooth_horizon` limits smoothing to a path's head. [navigation](docs/navigation.md#at-scale)
- `can_walk_straight` answers natively (gs-sim `GSSimNavLine`) only for the filter bound by `find_paths` or the leg memo; the snapshot hangs on that filter's `AStar3D`, so a subclass that drops `_native` calls `_unbind_line()`. The script walk is the specification. [navigation](docs/navigation.md#at-scale)
- `count_near_each` must equal `npcs_near(point, radius).size()` per point, to the bit: gs-sim `GSSimCrowdGrid.count_within` widens the f32 squared distance to f64 as Godot does; `GSNpcProximity.count_within` is the specification, `GSNpcProximity.native` the switch.
- The spawner holds what it loads; a host calls `warm()` at map load. `face()` skips a non-finite or immovable position. [runtime](docs/runtime.md#a-kinds-resources-are-loaded-once-and-held)
- `PackedInt32Array` in a dictionary or array is a copy; append through a local and write it back. [history](docs/history.md)

## Where a game plugs in

| To change | Where |
| --- | --- |
| What an NPC is | `GSNpcDef` in a `GSNpcCatalogue` |
| An NPC in a 2D world | `GSNpcSpawner.spawn_2d`, plus `two_dimensional`. See game-hungario |
| How one decides | `GSNpcBrain` subclass, named by path in the definition |
| How many there may be | `GSNpcLimits`, layered like every `GSConfig` |
| What an NPC can perceive | `GSNpcSenses.switch_ratio` / `commitment_grace`, and the per-definition sight, hearing and `eye_height` |
| Whether steers move together, native | `GSNpcSpawner.steering.enabled` (off): [runtime](docs/runtime.md#steers-can-move-together) |
| What it perceives | `GSNpcSpawner.set_candidates`: id, position, faction, loudness; from rows or a node group, `GSNpcPrey` with no object per player: [runtime](docs/runtime.md#perception-commits-and-that-is-the-whole-class) |
| Where it may stand | `GSNpcNavData`, generated by `GSNpcNavBuilder` from the map's constants |
| What one area of the map costs to cross | `GSNpcNavFilter.set_area_cost`, per NPC |
| What one kind of NPC cannot traverse | `GSNpcDef.nav_exclude_flags` |
| Whether paths are smoothed or may stop short | `GSNpcSpawner.smooth_paths` / `allow_partial_paths` |
| Whether repaths run on worker threads | `GSNpcSpawner.path_workers`, from GameSpice Server's `npc_workers()` (`sv_threads_npc`); 0 is inline. `deferred_paths` answers a tick later at any count, so 0 and N workers give the same run. [navigation](docs/navigation.md#at-scale) |
| Where cover is | `GSNpcNavBuilder.generate_cover` / `cover_range`, or `GSNpcNavData.add_cover` from a generator that has the geometry |
| Where NPCs are added | `GSNpcSpawner.world_ref`, a `GSNodeRef` |
| What replicates | `GSNpcNetSync.specs()`, resolved by the game's bridge |
| What an NPC's choices are seeded from | `GSNpcSpawner.seed_base` (the session) and `seed_source` (the game's own number, e.g. its entity id) |
| Who a kill belongs to | the `by` on `damage()` / `report_death()` |

Deliberately not here: decisions (gs-npc-ai), a population director, animation, attacks and damage types (gs-combat), flying and swimming, crowd avoidance, dynamic obstacles, sniper spots. [runtime](docs/runtime.md#deliberately-not-here), [navigation](docs/navigation.md#not-here)
