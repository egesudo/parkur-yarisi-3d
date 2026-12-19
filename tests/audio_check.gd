extends SceneTree
## Sound sanity checks: every synthesised sound has signal and no clipping, the crowd loop has no
## seam, and in a race footsteps/gun/crowd actually play.

var fails := 0


func check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		fails += 1


func _initialize() -> void:
	await process_frame
	var sfx = root.get_node("Sfx")
	var t0 := Time.get_ticks_usec()
	sfx._build_streams()
	print("synthesis: %.0f ms" % ((Time.get_ticks_usec() - t0) / 1000.0))
	for id in sfx.streams:
		var w: AudioStreamWAV = sfx.streams[id]
		var n := w.data.size() / 2
		var peak := 0.0
		var sq := 0.0
		for i in n:
			var v := w.data.decode_s16(i * 2) / 32000.0
			peak = maxf(peak, absf(v))
			sq += v * v
		var rms := sqrt(sq / n)
		check(peak > 0.15 and peak < 0.999 and rms > 0.01, "%-10s %.2f s  peak %.2f  rms %.3f" % [id, float(n) / 22050.0, peak, rms])
	var c: AudioStreamWAV = sfx.streams.crowd
	var nc := c.data.size() / 2
	var seam := absf(c.data.decode_s16(0) - c.data.decode_s16((nc - 1) * 2)) / 32000.0
	check(seam < 0.25, "crowd loop seam step %.3f" % seam)

	var scene: Node = load("res://scenes/levels/stadium.tscn").instantiate()
	var mgr: RaceManager = scene.get_node("RaceManager")
	mgr.play_intro = false
	mgr.all_ai = true
	root.add_child(scene)
	var played_3d := 0
	var gun := false
	var last_i: int = sfx._i3
	for f in Engine.physics_ticks_per_second * 9:
		await physics_frame
		played_3d += posmod(sfx._i3 - last_i, sfx.POOL_3D)
		last_i = sfx._i3
		for p in sfx._p2:
			if p.playing and p.stream == sfx.streams.gun:
				gun = true
	check(gun, "starting gun played")
	check(played_3d > 40 and played_3d < 400, "3D one-shots started in 6 s of racing: %d" % played_3d)
	check(sfx._crowd.playing and sfx._excite > 0.3, "crowd playing, excitement %.2f" % sfx._excite)
	var starts := [0]
	mgr.perfect_start.connect(func(_r): starts[0] += 1)
	mgr.all_ai = false
	mgr.hit_stop(0.05)
	check(is_equal_approx(Engine.time_scale, 0.05), "hit-stop slows time")
	for f in 30:
		await process_frame
	mgr.all_ai = true
	check(Engine.time_scale == 1.0, "hit-stop ends by itself")
	check(scene.get_tree().get_nodes_in_group(&"race_manager").size() == 1 and Engine.time_scale == 1.0, "time scale normal")
	print("=== audio: %s ===" % ("all passed" if fails == 0 else "%d failed" % fails))
	quit(fails)
