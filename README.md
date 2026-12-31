[![NPC - GameSpice addon](https://raw.githubusercontent.com/gamespice-platform/npc/main/docs/banner.png)](https://moddingcommunity.com/a/31-gs-npc)

Computer-controlled characters for a Godot 4.7+ game. GameSpice NPC gives you a catalogue of NPC definitions, a population budget that keeps a server alive, perception that sticks to one target instead of flickering between two, and navigation generated from the constants a code-built map was drawn from. It needs only [GameSpice Core](https://github.com/gamespice-platform/core). Part of TMC's open source [**GameSpice**](https://gamespice.net) collection (MIT licence).

> A [GameSpice](https://gamespice.net) addon under MIT, built with Claude Code. The headless suite is `examples/npc_selftest.tscn`. The games in [Zee's Games](https://zeesgames.com) are built on the GameSpice addons and run on live servers, and the ones with bots or monsters use this for them.

## In game

The zombies in [Zombie Zone](https://github.com/zees-games/game-zombie-zone) are GameSpice NPC characters.

![A horde of mixed zombies closing on the team in a shop room](https://raw.githubusercontent.com/zees-games/game-zombie-zone/main/docs/screenshots/horde.png)

## The server owns every NPC

An NPC's position comes from a pathfinder, a steering pass and, for a rigid-body NPC, a physics solver. None of those give the same answer on two machines, so a predicted NPC would be corrected all the time. The server runs every NPC. A client draws what it is told, a few tens of milliseconds in the past.

## What it does

| Feature | State |
| --- | --- |
| NPC definitions and a catalogue (`GSNpcDef`) | Works |
| Spawner with a world budget, per-kind cap and burst cap (`GSNpcSpawner`, `GSNpcLimits`) | Works |
| Perception that sticks to one target | Works |
| Reclaim of NPCs nobody can see (`reclaim_distance`, `reclaim_grace`) | Works |
| Point-graph navigation generated from a code-built map's constants (`GSNpcNavBuilder`) | Works |
| Path smoothing, area costs, flags, partial paths and cover queries | Works |
| Worker threads for brains that can split thinking (`think_workers`) | Works, off by default |
| Server-owned NPCs; clients draw what they are told | By design |

## Install / Getting started

Copy `addons/gs_npc/` and gs-core's `addons/gs_core/` into your project and enable gs-npc under **Project > Project Settings > Plugins**.

```bash
git clone https://github.com/gamespice-platform/npc
cp -r npc/addons/gs_npc your-project/addons/   # then enable the plugin; copy gs_core too
```

## Quick start

```gdscript
var npcs := GSNpcSpawner.new()
npcs.authoritative = true                       # on the server only
npcs.catalogue = catalogue
npcs.limits = GSNpcLimits.new()
npcs.world_ref = GSNodeRef.of_path(^"../World")
add_child(npcs)

# Once per map change:
npcs.set_nav_data(load("res://maps/pg_lobby.nav.tres"))

# Every simulated tick:
npcs.set_candidates(players_as_candidates())    # who the NPCs may notice
npcs.tick(delta)
```

`npcs.candidates()` returns the list last handed in (read only), for code that needs to know who the NPCs can see.

A definition says what one kind of NPC is:

```gdscript
var zombie := GSNpcDef.make(&"zombie", "res://npcs/zombie.tscn")
zombie.brain_script_path = "res://npcs/zombie_brain.gd"   # a file path, not a class name
zombie.faction = &"hostile"
zombie.max_health = 100.0
zombie.sight_range = 30.0
zombie.hearing_range = 12.0
zombie.meta = {"speed": 3.4}
catalogue.add(zombie)
```

A brain says what it does each tick:

```gdscript
extends "res://addons/gs_npc/runtime/gs_npc_brain.gd"

func _npc_think(delta: float) -> void:
    if not npc.has_target():
        return
    steer_along_path(target_position(), tune(&"speed", 3.0), delta)
```

## Population limits

`GSNpcLimits` is a `GSConfig`, so an operator can change it without a rebuild: defaults, JSON file, `GS_NPC_*` environment, `--npc-*` command line.

| Setting | Default | What it does |
| --- | --- | --- |
| `world_budget` | 96 | Most NPCs alive at once, counted in each definition's `cost`. 0 = unlimited. |
| `per_kind_cap` | 24 | Most of any one kind. Stops a director spending the whole budget on the cheapest kind. 0 = unlimited. |
| `spawn_interval` | 0.1 | Seconds between spawns from one spawner. 0 = no wait. |
| `burst_cap` | 12 | Most NPCs one `spawn_group` call may create. Default 12, 0 = unlimited. |
| `reclaim_distance` | 90.0 | Metres beyond which an NPC with no target may be removed. 0 = never. |
| `reclaim_grace` | 8.0 | Seconds an NPC must have gone unseen and un-targeted before it may be removed. |
| `clean_up_on_leave` | true | Remove the NPCs a player owns when that player leaves. |
| `sense_period_ticks` | 4 | Ticks between one NPC's perception passes. 1 = every tick. |
| `sense_candidate_cap` | 32 | Most candidate targets one perception pass considers, nearest first. Default 32, 0 = unlimited. |
| `sense_quiet_mult` | 1 | An NPC with no target senses this many times less often. 1 = off. Keep it at 2 to 4 if used. |
| `require_navigable_spawn` | true | A spawn point must be on the map's navigation data. |
| `spawn_snap_radius` | 4.0 | Metres to search for a navigable spot near a requested point. |
| `think_workers` | 0 | Worker threads for brains that can split thinking. 0 = inline, -1 = automatic. The result is the same either way. |

## Navigation

Maps in this family are built in code from constants, so there is no authored geometry to bake a `NavigationMesh` from. `GSNpcNavBuilder` generates a point graph from the same constants the geometry used. `GSNpcNavData.source_digest` lets a test notice when a map changed but its graph did not.

A game with authored geometry can use Godot's own `NavigationRegion3D` instead. A spawner with no navigation data spawns anywhere, and a brain that owns a `NavigationAgent3D` paths with that.

On top of plain A* the graph adds:

| Feature | What it does |
| --- | --- |
| Smoothing | A grid turns only eight ways, so a path across an open room zigzags. `find_smooth_path` removes corners the world does not have. On by default. |
| Areas | A point can be water, a hazard or a doorway. `GSNpcNavFilter` gives an area a cost, so NPCs walk round a pond and wade only when going round is worse. |
| Flags | Crouch, jump, avoid, door. `GSNpcDef.nav_exclude_flags` lists what one kind of NPC cannot use. |
| Partial paths | An unreachable goal gives the best path toward it, and `GSNpcPath.partial` says so. |
| Cover | The generator records where walls are and which way they face, so a brain can ask where to hide from an enemy. |

```gdscript
var filter := GSNpcNavFilter.new()
filter.set_area_cost(GSNpcNavData.AREA_WATER, 6.0)
graph.filter = filter

var path := graph.find_smooth_path(from, to, 2.0, true)   # smoothed, may be partial
var spot := nav.cover_position_from(npc.position(), enemy_position)
```

## The family

| Addon | Role |
| --- | --- |
| GameSpice NPC | What an NPC is: definitions, budget, perception, navigation. |
| [GameSpice NPC AI](https://github.com/gamespice-platform/npc-ai) | How one decides: behaviour trees, state machines, steering, squads. |
| [GameSpice NPC AI Director](https://github.com/gamespice-platform/npc-ai-director) | Pacing: population and the build-up, peak, fade, relax cycle. |

Each is separate, so a game that wants a catalogue and a budget does not install a decision engine.

## More

[docs/navigation.md](docs/navigation.md), [docs/runtime.md](docs/runtime.md) and [docs/history.md](docs/history.md).

## Testing

```bash
godot --headless --path . --import
timeout 120 godot --headless --path . res://examples/npc_selftest.tscn
```

Exits non-zero on failure.

## Used by

### Zee's Games

Zee's Games is a collection of games I made on GameSpice, for demonstration and for fun. They show what the platform can do, and they run on live servers you can join. Anybody can create games on GameSpice, and each addon is its own repository and can be used separately from the games and from the rest of GameSpice.

These games include it:

- [Fatal Contact](https://zeesgames.com/fatal-contact)
- [Airdrift](https://zeesgames.com/airdrift)
- [Playlot](https://zeesgames.com/playlot)
- [Hungario](https://zeesgames.com/hungario)
- [Zombie Zone](https://zeesgames.com/zombie-zone)
- [Hide n Seek](https://zeesgames.com/hide-n-seek)
- [Prop Hunt](https://zeesgames.com/prop-hunt)
- [Murder Mystery](https://zeesgames.com/murder-mystery)
- [Deathrun](https://zeesgames.com/deathrun)

The whole collection is at [zeesgames.com](https://zeesgames.com).

## Documentation

- [`docs/history.md`](docs/history.md): Bugs worth recognising if they come back.
- [`docs/navigation.md`](docs/navigation.md): Godot's own answer is NavigationRegion3D baking a NavigationMesh from source geometry at edit time.
- [`docs/runtime.md`](docs/runtime.md): A director deciding whether it can afford four more zombies must answer that without loading four scenes, and a spawn menu of eighty entity kinds...

## Status

GameSpice is still a big work in progress and in active development. A lot of it works, but it is not ready yet.

GameSpice and the games built on it are now over 1.5 million lines of code as a whole. There is a lot to it, and that is a big part of why things take time. It is developed by one person right now, [gamemann](https://github.com/gamemann).

Expect rough edges and breaking changes. No dates are promised. Report problems on the [issue tracker](https://github.com/gamespice-platform/npc/issues).

## Licence

MIT. See [LICENSE](LICENSE).
