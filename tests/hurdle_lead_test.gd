extends SceneTree
## Hurdling technique in a full stadium race (all AI): which leg leads over each barrier.
## With the stride adjustment most clearances must be led by the athlete's stronger leg
## (registry "lead_leg"); the rest are alternate-leg clearances, never a crossed-leg blend.
## Run: godot --headless --path . --fixed-fps 120 -s res://tests/hurdle_lead_test.gd

const LIMIT := 120.0
const MIN_DOMINANT := 0.70

func _initialize() -> void:
	_go.call_deferred()


func _go() -> void:
	var scene: Node = load(ProjectSettings.get_setting("application/run/main_scene")).instantiate()
	var mgr: RaceManager = scene.get_node("RaceManager")
	mgr.all_ai = true
	mgr.countdown_seconds = 1
	mgr.finish_grace = 1000.0
	root.add_child(scene)
	var stats := {}            # runner -> [dominant, other]
	var t := 0.0
	var wired := false
	while t < LIMIT and mgr.state != RaceManager.RaceState.RESULTS:
		await physics_frame
		t += 1.0 / Engine.physics_ticks_per_second
		if not wired and mgr.runners.size() > 0:
			wired = true
			for r: RunnerBody in mgr.runners:
				stats[r] = [0, 0]
		for r: RunnerBody in stats:
			var vis := r.get_node_or_null(^"Visual") as RunnerVisual
			if vis == null:
				for c in r.get_children():
					if c is RunnerVisual:
						vis = c
			if vis == null or not vis.animated:
				continue
			var st: String = vis._anim_state
			var prev: String = vis.get_meta(&"prev_state", "")
			if st != prev:
				vis.set_meta(&"prev_state", st)
				if st == "jump" or st == "jump_r":
					var lead := 1 if st == "jump" else -1
					stats[r][0 if lead == vis.lead_leg else 1] += 1
	var dom := 0
	var tot := 0
	for r: RunnerBody in stats:
		var vis: RunnerVisual = null
		for c in r.get_children():
			if c is RunnerVisual:
				vis = c
		print("  %-9s lead %-5s  stronger leg %d / other %d" % [r.display_name, "left" if vis.lead_leg == 1 else "right", stats[r][0], stats[r][1]])
		dom += stats[r][0]
		tot += stats[r][0] + stats[r][1]
	var frac := float(dom) / maxf(tot, 1)
	var ok := tot >= 40 and frac >= MIN_DOMINANT
	print("=== hurdle lead: %d / %d by the stronger leg (%.0f %%) -> %s ===" % [dom, tot, frac * 100.0, "PASS" if ok else "FAIL"])
	quit(0 if ok else 1)
