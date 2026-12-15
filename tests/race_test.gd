extends SceneTree
## End-to-end race test: all four runners driven by the AI, headless, fixed timestep.
## Prints progress every 10 simulated seconds and the final standings.
## Run: godot --headless --path . --fixed-fps 120 -s res://tests/race_test.gd [-- res://scenes/levels/<scene>.tscn]
## (default: the main scene)

const LIMIT := 240.0

func _initialize() -> void:
	_go.call_deferred()


func _go() -> void:
	var args := OS.get_cmdline_user_args()
	var path: String = args[0] if args.size() > 0 else ProjectSettings.get_setting("application/run/main_scene")
	print("scene: ", path)
	var rseed := int(args[1]) if args.size() > 1 else -1
	if args.size() > 2:                     # race mode: mixed / 400h
		root.get_node("Settings").race_mode = StringName(args[2])
		print("mode: ", args[2])
	var scene: Node = load(path).instantiate()
	var mgr: RaceManager = scene.get_node("RaceManager")
	mgr.all_ai = true
	mgr.ai_seed = rseed
	mgr.countdown_seconds = 1
	mgr.finish_grace = 1000.0
	root.add_child(scene)
	var t := 0.0
	var next_report := 10.0
	var respawns := {}
	var lane_time := [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]   # bend time per lane (all runners)
	var balls_hit := [0]
	while t < LIMIT and mgr.state != RaceManager.RaceState.RESULTS:
		await physics_frame
		t += 1.0 / Engine.physics_ticks_per_second
		if mgr.runners.size() > 0 and respawns.is_empty():
			for r in mgr.runners:
				respawns[r] = 0
				r.respawned.connect(func():
					respawns[r] += 1
					var a = r.get_node_or_null("AIController")
					print("   %s RESPAWN #%d at race time %.1f s, fell at (%.1f, %.1f, %.1f) cp %d [%s] wp %s" % [r.display_name, respawns[r], mgr.race_time, r.global_position.x, r.global_position.y, r.global_position.z, r.checkpoint_index, a.debug_state if a else "-", str(a._wp_i) if a else "-"]))
				r.obstacle_passed.connect(func(kind, clean):
					if not clean:
						print("   %s hit %s at %.1f m" % [r.display_name, kind, mgr.progress_of(r) * mgr.course.length()]))
				r.stumbled.connect(func(k):
					print("   %s stumbled (%.2f) at %.1f m, state %s" % [r.display_name, k, mgr.progress_of(r) * mgr.course.length(), r.get_node("AIController").debug_state if r.has_node("AIController") else "-"]))
		var trk := mgr.course as StadiumTrack
		if trk and mgr.state == RaceManager.RaceState.RACING:
			for r in mgr.runners:
				if mgr.finish_order.has(r):
					continue
				var s: float = trk.project(r.global_position).x
				var on_bend: bool = fmod(s, trk.total() * 0.5) < trk.bend_length()
				if on_bend:
					lane_time[clampi(trk.lane_of(r.global_position), 1, 8)] += 1.0 / Engine.physics_ticks_per_second
		if t >= next_report:
			next_report += 10.0
			var parts := []
			for r in mgr.runners:
				var ai: AIController = r.get_node_or_null("AIController")
				parts.append("%s %.0f%% pos=(%.0f,%.0f) [%s]" % [r.display_name, mgr.progress_of(r) * 100.0, r.global_position.x, r.global_position.z, ai.debug_state if ai else "-"])
			print("t=%3.0fs  " % t, " | ".join(parts))
	var obs = scene.get_node("Course").get("obstacles")
	if obs:
		var parts := []
		for r in mgr.runners:
			var st: Dictionary = obs.stats.get(r, {"clean": 0, "hit": 0})
			var lai := r.get_node_or_null("AIController") as LaneRacerAI
			parts.append("%s clean %d / hit %d / stumbles %d%s" % [r.display_name, st.clean, st.hit, r.stumble_count,
				(" / lane changes %d / planned errors %d" % [lai.lane_changes, lai.obstacle_errors]) if lai else ""])
		print("obstacles: ", " | ".join(parts))
		var tot := 0.0
		for v in lane_time:
			tot += v
		var lp := []
		for l in range(1, 9):
			lp.append("%d:%2.0f%%" % [l, 100.0 * lane_time[l] / maxf(tot, 0.001)])
		print("bend lane occupancy: ", " ".join(lp))
	print("\n=== standings after %.1f s ===" % t)
	var finished := 0
	for r in mgr.standings():
		var ft = mgr.finish_times.get(r, -1.0)
		if ft >= 0.0:
			finished += 1
		print("  %d. %-9s %s  respawns=%d" % [mgr.position_of(r), r.display_name, ("%.1f s" % ft) if ft >= 0.0 else "DNF (%.0f%%)" % (mgr.progress_of(r) * 100.0), respawns.get(r, 0)])
	print("=== %d/%d finished ===" % [finished, mgr.runners.size()])
	quit(0 if finished == mgr.runners.size() else 1)
