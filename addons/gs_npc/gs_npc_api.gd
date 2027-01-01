extends RefCounted

## GameSpice NPC's API level. The rule for bumping it is on [GSAddonApi].
## LEVEL rises for anything new a game could call; OLDEST rises when something callable is
## removed or changes meaning, since older packs no longer compile.

# 1: before this file existed. 2: GSNpcInstance.seed, spawner seed_base/seed_source/seed_for(). 3: GSNpcProfiles, GSNpcDef.from_profile, extra, menu. 4: profile_schemas. 5: GSNpcLimbs, GSNpcGibs, limb_specs. 6: GSNpcInstance.blind_for/blind_until, add_sight_blocker. 7: GSNpcDrive, brain.drive, _npc_driven. 8: GSNpcNavBuilder native passes (gs-sim GSSimNavBuild): native_enabled, is_native, static native_nav.
# 9: GSNpcNavGraph.can_walk_flanked, GSNpcNavLine native walk (gs-sim GSSimNavLine): bind, unbind, is_native, script_walk. 10: GSNpcSpawner.count_near_each; GSNpcProximity (count_within, static native: gs-sim GSSimCrowdGrid.count_within). 11: GSNpcNavData.is_native_index, nearest_point_where in gs-sim (GSSimNavPoints) under npc_native_nav. 12: GSNpcGibs.prebake (a body's limb cuts cached under the loading cover).
# 13: GSNpcNavPieces (a native search's pieces: filtered plans skip unreachable goals). 14: GSNpcNavGraph.reaching, _pieces_reached; GSNpcNavPieces.grouped, groups_of (partial ends read pieces, not rings). 15: GSNpcNavNativeSearch (a filter's AStar3D searched in gs-sim GSSimNavSearch under npc_native_nav). 16: GSNpcSpawner.set_candidate_rows (the candidates as columns, no object per player). 17: GSNpcSenses.update_targets, GSNpcSensesBatch; GSNpcSteering and GSNpcSpawner.steering (a tick's steers moved together: gs-sim GSSimNpcSteer). 18: GSNpcPrey (a game's rows or a node group as the candidates: gs-sim GSSimPrey), 2D bodies in GSNpcSteering. 19: the due NPCs of a perception pass from gs-sim GSSimNpcTurns. 20: GSNpcNavEdits (a map's manual nav edits, saved and replayed: gs-sim GSSimNavEdit) and GSNpcNavTools (the nav_* commands).
# The nav script fallbacks were removed with no level bump: native_enabled, is_native, native_nav (builder), is_native (line), script_walk, is_native_index, use_native_search; gs-sim is required.
# The senses and steering scripts went the same way: GSNpcSensesBatch, GSNpcSenses.rank, rank_many, rank_into, decide, native, native_verify, native_mismatches, GSNpcSteering.native_enabled, script_steered.
# 21: GSNpcNavData.nearest_points (nearest_point for many places in one native query).
# 22: the spawner's tick, candidates, repath answers and reclaim sweep are gs-sim's GSSimNpcSpawnerTick (gs-sim API 381); GSNpcPerception.perceive, take_rows and reclaim, GSNpcPacing.sync and think, GSNpcPathing.answer and GSNpcPrey.first_far went with it.
# 23: GSNpcPrey.targets_within is gs-sim's GSSimPrey.targets_within (gs-sim API 387).
# 24: paths, steps, the drive and the net sync are gs-sim's GSSimNpcPaths, GSSimNpcSteps, GSSimNpcDrive and GSSimNpcSync (gs-sim API 417); GSNpcSteering.add and settle and GSNpcPathing.path_toward and filter_for went with them.
# 25: Gone with the move into GameSpice Sim (needs 1129): the class GSNpcNavSmooth; GSNpcNavGraph.PathAnswer,
#     GSNpcNavLine.can_walk_straight and can_walk_flanked, GSNpcNavNativeSearch.sync_weight, GSNpcNavPieces.share,
#     GSNpcLimbs.is_lethal, GSNpcSenses.asks_per_npc and packed_blockers, GSNpcSpawner.npc_for_node and count_in_faction,
#     GSNpcGibs.subtree, world_of, stump_radius and live_free.
const LEVEL := 25
const OLDEST := 25
