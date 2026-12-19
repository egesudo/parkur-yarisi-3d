extends Node
## Graphics quality presets (autoload "Graphics"). F4 cycles Low -> Medium -> High -> Ultra.
## Applied to the active World3D environment, the viewport and the shadow atlas.
## The choice is saved in user://settings.json (SettingsStore, shared with the other settings).
##
##            shadows   AA          SSAO  SSIL  glow  vol.fog  SDFGI  render scale
##   Low      2048      FXAA        -     -     -     -        -      0.77 (FSR 1)
##   Medium   4096      MSAA 2x     on    -     on    -        -      1.0
##   High     4096      MSAA 4x     on    on    on    -        -      1.0
##   Ultra    8192      MSAA 4x+TAA on    on    on    on       on     1.0
##
## Compatibility renderer (browser / WebGL 2): SSAO, SSIL, volumetric fog, SDFGI, TAA and FSR do
## not exist there, so they are left off; shadows stop at 4096, glow and MSAA still scale with
## the preset, and a browser starts at Medium until the player picks something else (if a race
## then runs slowly, AutoQuality tries Low and keeps it only where it helps).

signal quality_changed(level: int)

enum Quality { LOW, MEDIUM, HIGH, ULTRA }
const NAMES := ["Düşük", "Orta", "Yüksek", "Ultra"]

var quality: int = Quality.HIGH
var _auto: AutoQuality


func _ready() -> void:
	var def := Quality.MEDIUM if OS.has_feature("web") else Quality.HIGH
	quality = roundi(SettingsStore.get_number("graphics", "quality", def, 0, NAMES.size() - 1))
	get_tree().node_added.connect(_on_node_added)
	apply.call_deferred()
	if PerfProbe.args().has("perf"):
		add_child(PerfProbe.new())          # frame-time measurements (off unless asked for)
	if AutoQuality.wanted() and not PerfProbe.args().has("q"):
		_auto = AutoQuality.new()
		add_child(_auto)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("cycle_quality"):
		set_quality((quality + 1) % NAMES.size())


## the player's choice: saved, and ends the automatic one
func set_quality(q: int) -> void:
	if _auto:
		_auto.stop()
	quality = clampi(q, 0, NAMES.size() - 1)
	SettingsStore.put("graphics", "quality", quality)   # the old code rewrote the whole file
	SettingsStore.save()                                 # here and lost the audio settings
	apply()
	quality_changed.emit(quality)


## a quality for this session only (AutoQuality)
func use_quality(q: int) -> void:
	quality = clampi(q, 0, NAMES.size() - 1)
	apply()
	quality_changed.emit(quality)


func _on_node_added(n: Node) -> void:
	if n is WorldEnvironment or n is DirectionalLight3D:
		apply.call_deferred()


func apply() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var vp := get_viewport()
	var q := quality
	var compat := RenderingServer.get_current_rendering_method() == "gl_compatibility"
	vp.msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X, Viewport.MSAA_4X][q]
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if q == Quality.LOW else Viewport.SCREEN_SPACE_AA_DISABLED
	vp.use_taa = q == Quality.ULTRA and not compat
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if q == Quality.LOW and not compat else Viewport.SCALING_3D_MODE_BILINEAR
	vp.scaling_3d_scale = 0.77 if q == Quality.LOW else 1.0
	vp.mesh_lod_threshold = [4.0, 2.0, 1.0, 1.0][q]
	RenderingServer.directional_shadow_atlas_set_size(mini([2048, 4096, 4096, 8192][q], 4096 if compat else 8192), true)
	RenderingServer.directional_soft_shadow_filter_set_quality(
		[RenderingServer.SHADOW_QUALITY_SOFT_VERY_LOW, RenderingServer.SHADOW_QUALITY_SOFT_LOW,
		 RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM, RenderingServer.SHADOW_QUALITY_SOFT_HIGH][q])

	var env: Environment = vp.world_3d.environment if vp.world_3d else null
	if env:
		env.ssao_enabled = q >= Quality.MEDIUM and not compat
		env.ssil_enabled = q >= Quality.HIGH and not compat
		env.glow_enabled = q >= Quality.MEDIUM
		env.volumetric_fog_enabled = q == Quality.ULTRA and not compat
		env.sdfgi_enabled = q == Quality.ULTRA and not compat
	for light in get_tree().get_nodes_in_group(&"sun"):
		if light is DirectionalLight3D:
			light.directional_shadow_max_distance = [70.0, 120.0, 160.0, 220.0][q]
			light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if q == Quality.LOW else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS


func quality_name() -> String:
	return NAMES[quality]
