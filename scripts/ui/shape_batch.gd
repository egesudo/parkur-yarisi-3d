class_name ShapeBatch
extends RefCounted
## Collects flat-coloured 2D shapes and draws them with a single draw call. CanvasItem's own
## draw_circle / draw_line / draw_polygon make a separate GPU buffer and draw call per shape; in
## a browser each of those costs dozens of WebGL calls, and the race HUD alone took a third of
## the frame. The methods take the same arguments as CanvasItem's.
##
##   var b := ShapeBatch.new()
##   b.draw_circle(...); b.draw_line(...)
##   b.flush(self)                        # inside _draw

const FEATHER := 1.25                 ## px of fade along antialiased edges (as in the engine)

var _pts := PackedVector2Array()
var _cols := PackedColorArray()
var _idx := PackedInt32Array()


func flush(ci: CanvasItem) -> void:
	if _idx.is_empty():
		return
	RenderingServer.canvas_item_add_triangle_array(ci.get_canvas_item(), _idx, _pts, _cols)
	_pts = PackedVector2Array()
	_cols = PackedColorArray()
	_idx = PackedInt32Array()


func _quad(a: Vector2, b: Vector2, c: Vector2, d: Vector2, ca: Color, cb: Color, cc: Color, cd: Color) -> void:
	var n := _pts.size()
	_pts.append_array([a, b, c, d])
	_cols.append_array([ca, cb, cc, cd])
	_idx.append_array([n, n + 1, n + 2, n, n + 2, n + 3])


func draw_rect(r: Rect2, col: Color, filled := true, width := 1.0) -> void:
	if filled:
		_quad(r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y), col, col, col, col)
		return
	var h := width * 0.5
	draw_rect(Rect2(r.position.x - h, r.position.y - h, r.size.x + width, width), col)
	draw_rect(Rect2(r.position.x - h, r.end.y - h, r.size.x + width, width), col)
	draw_rect(Rect2(r.position.x - h, r.position.y + h, width, r.size.y - width), col)
	draw_rect(Rect2(r.end.x - h, r.position.y + h, width, r.size.y - width), col)


## `cols` = one colour per point, or a single one for all
func draw_polygon(pts: PackedVector2Array, cols: PackedColorArray) -> void:
	var tri := Geometry2D.triangulate_polygon(pts)
	var n := _pts.size()
	_pts.append_array(pts)
	for i in pts.size():
		_cols.append(cols[i] if cols.size() > 1 else cols[0])
	for i in tri:
		_idx.append(n + i)


func draw_colored_polygon(pts: PackedVector2Array, col: Color) -> void:
	draw_polygon(pts, PackedColorArray([col]))


func draw_circle(c: Vector2, rad: float, col: Color) -> void:
	var n := _pts.size()
	var seg := 64 if rad > 20.0 else 28
	_pts.append(c)
	_cols.append(col)
	for i in seg:
		_pts.append(c + Vector2.from_angle(TAU * i / seg) * rad)
		_cols.append(col)
		_idx.append_array([n, n + 1 + i, n + 1 + (i + 1) % seg])


func draw_arc(c: Vector2, rad: float, from: float, to: float, points: int, col: Color, width := 1.0, aa := false) -> void:
	var pts := PackedVector2Array()
	for i in points:
		pts.append(c + Vector2.from_angle(lerpf(from, to, float(i) / (points - 1))) * rad)
	draw_polyline(pts, col, width, aa)


func draw_line(a: Vector2, b: Vector2, col: Color, width := 1.0, aa := false) -> void:
	draw_polyline(PackedVector2Array([a, b]), col, width, aa)


## mitred strip along `pts`; closed when the last point equals the first
func draw_polyline(pts: PackedVector2Array, col: Color, width := 1.0, aa := false) -> void:
	var n := pts.size()
	if n < 2:
		return
	var closed := n > 2 and pts[0].is_equal_approx(pts[n - 1])
	# like the engine: a curve's fade is taken out of its width, a straight line's is added to it
	var h := (width - (FEATHER if aa and n > 2 else 0.0)) * 0.5
	var clear := Color(col, 0.0)
	var off := PackedVector2Array()                  # sideways unit offset per point
	for i in n:
		var d0 := (pts[i] - pts[i - 1]).normalized() if i > 0 else (pts[n - 1] - pts[n - 2]).normalized() if closed else Vector2.ZERO
		var d1 := (pts[i + 1] - pts[i]).normalized() if i < n - 1 else (pts[1] - pts[0]).normalized() if closed else Vector2.ZERO
		var t := (d0 + d1).normalized()
		var side := t.orthogonal()
		off.append(side / maxf(side.dot((d1 if d1 != Vector2.ZERO else d0).orthogonal()), 0.5))
	for i in n - 1:
		var a := pts[i]
		var b := pts[i + 1]
		_quad(a + off[i] * h, b + off[i + 1] * h, b - off[i + 1] * h, a - off[i] * h, col, col, col, col)
		if aa:
			for s: float in [1.0, -1.0]:
				_quad(a + off[i] * h * s, b + off[i + 1] * h * s, b + off[i + 1] * (h + FEATHER) * s, a + off[i] * (h + FEATHER) * s,
					col, col, clear, clear)
	if aa and not closed:
		for e in [[pts[0], off[0], (pts[0] - pts[1]).normalized()], [pts[n - 1], off[n - 1], (pts[n - 1] - pts[n - 2]).normalized()]]:
			var out: Vector2 = e[2] * FEATHER
			_quad(e[0] + e[1] * h, e[0] - e[1] * h, e[0] - e[1] * h + out, e[0] + e[1] * h + out, col, col, clear, clear)
