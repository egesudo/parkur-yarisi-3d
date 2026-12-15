class_name Flags
extends RefCounted
## National flags drawn with CanvasItem primitives (no image files, so nothing to download on
## the web build). Simplified at HUD size (~30 x 20 px): proportions and colours are right,
## fine emblems (coats of arms) are left out.

const CODES := ["TR", "DE", "FR", "IT", "ES", "NL", "GB", "US", "JP", "BR", "JM", "NG", "SE", "UA", "PL", "KE", "CN", "CA"]
const NAMES := {
	"TR": "Türkiye", "DE": "Almanya", "FR": "Fransa", "IT": "İtalya", "ES": "İspanya",
	"NL": "Hollanda", "GB": "Birleşik Krallık", "US": "ABD", "JP": "Japonya", "BR": "Brezilya",
	"JM": "Jamaika", "NG": "Nijerya", "SE": "İsveç", "UA": "Ukrayna", "PL": "Polonya",
	"KE": "Kenya", "CN": "Çin", "CA": "Kanada",
}

const RED := Color(0.86, 0.08, 0.14)
const WHITE := Color(0.98, 0.98, 0.98)
const BLUE := Color(0.0, 0.2, 0.55)
const YELLOW := Color(1.0, 0.8, 0.0)
const GREEN := Color(0.0, 0.53, 0.25)
const BLACK := Color(0.05, 0.05, 0.05)


static func is_valid(code: String) -> bool:
	return code in CODES


## Draws flag `code` into rect `r` of canvas item `ci` (unknown codes: a neutral grey flag).
static func draw(ci: CanvasItem, code: String, r: Rect2) -> void:
	var x := r.position.x
	var y := r.position.y
	var w := r.size.x
	var h := r.size.y
	match code:
		"TR":
			ci.draw_rect(r, RED)
			var c := Vector2(x + w * 0.36, y + h * 0.5)
			ci.draw_circle(c, h * 0.25, WHITE)
			ci.draw_circle(c + Vector2(h * 0.06, 0), h * 0.2, RED)
			_star(ci, c + Vector2(h * 0.3, 0), h * 0.12, WHITE, PI)   # one point toward the crescent
		"DE":
			_hstripes(ci, r, [BLACK, RED, YELLOW])
		"FR":
			_vstripes(ci, r, [BLUE, WHITE, RED])
		"IT":
			_vstripes(ci, r, [GREEN, WHITE, RED])
		"ES":
			ci.draw_rect(r, RED)
			ci.draw_rect(Rect2(x, y + h * 0.25, w, h * 0.5), YELLOW)
		"NL":
			_hstripes(ci, r, [RED, WHITE, BLUE])
		"UA":
			_hstripes(ci, r, [Color(0.0, 0.34, 0.72), YELLOW])
		"PL":
			_hstripes(ci, r, [WHITE, RED])
		"NG":
			_vstripes(ci, r, [GREEN, WHITE, GREEN])
		"JP":
			ci.draw_rect(r, WHITE)
			ci.draw_circle(r.get_center(), h * 0.3, RED)
		"SE":
			ci.draw_rect(r, Color(0.0, 0.42, 0.66))
			ci.draw_rect(Rect2(x + w * 0.31, y, w * 0.12, h), YELLOW)
			ci.draw_rect(Rect2(x, y + h * 0.4, w, h * 0.2), YELLOW)
		"CA":
			_vstripes(ci, r, [RED, WHITE, WHITE, RED])
			ci.draw_colored_polygon(PackedVector2Array([
				Vector2(x + w * 0.5, y + h * 0.18), Vector2(x + w * 0.6, y + h * 0.5), Vector2(x + w * 0.54, y + h * 0.62),
				Vector2(x + w * 0.46, y + h * 0.62), Vector2(x + w * 0.4, y + h * 0.5)]), RED)
		"JM":
			ci.draw_rect(r, GREEN)
			ci.draw_colored_polygon(PackedVector2Array([r.position, Vector2(x + w * 0.5, y + h * 0.5), Vector2(x, y + h)]), BLACK)
			ci.draw_colored_polygon(PackedVector2Array([Vector2(x + w, y), Vector2(x + w * 0.5, y + h * 0.5), Vector2(x + w, y + h)]), BLACK)
			ci.draw_line(r.position, r.end, YELLOW, h * 0.16)
			ci.draw_line(Vector2(x, y + h), Vector2(x + w, y), YELLOW, h * 0.16)
		"BR":
			ci.draw_rect(r, Color(0.0, 0.6, 0.24))
			ci.draw_colored_polygon(PackedVector2Array([Vector2(x + w * 0.5, y + h * 0.1), Vector2(x + w * 0.92, y + h * 0.5),
				Vector2(x + w * 0.5, y + h * 0.9), Vector2(x + w * 0.08, y + h * 0.5)]), YELLOW)
			ci.draw_circle(r.get_center(), h * 0.22, Color(0.0, 0.15, 0.5))
		"KE":
			_hstripes(ci, r, [BLACK, WHITE, RED, RED, WHITE, GREEN])
			ci.draw_rect(Rect2(x, y + h * 0.4, w, h * 0.2), RED)
			ci.draw_colored_polygon(PackedVector2Array([Vector2(x + w * 0.5, y + h * 0.12), Vector2(x + w * 0.58, y + h * 0.5),
				Vector2(x + w * 0.5, y + h * 0.88), Vector2(x + w * 0.42, y + h * 0.5)]), RED)
		"CN":
			ci.draw_rect(r, Color(0.87, 0.16, 0.06))
			_star(ci, Vector2(x + w * 0.17, y + h * 0.27), h * 0.16, YELLOW, -PI / 2.0)
			for p in [Vector2(0.33, 0.12), Vector2(0.4, 0.25), Vector2(0.4, 0.42), Vector2(0.33, 0.52)]:
				_star(ci, Vector2(x + w * p.x, y + h * p.y), h * 0.05, YELLOW, -PI / 2.0)
		"US":
			for i in 13:
				ci.draw_rect(Rect2(x, y + h * i / 13.0, w, h / 13.0 + 0.5), RED if i % 2 == 0 else WHITE)
			ci.draw_rect(Rect2(x, y, w * 0.42, h * 7.0 / 13.0), Color(0.1, 0.15, 0.42))
			for i in 3:
				for j in 2:
					ci.draw_circle(Vector2(x + w * (0.07 + 0.14 * i), y + h * (0.13 + 0.26 * j)), h * 0.035, WHITE)
		"GB":
			ci.draw_rect(r, Color(0.0, 0.14, 0.45))
			ci.draw_line(r.position, r.end, WHITE, h * 0.22)
			ci.draw_line(Vector2(x, y + h), Vector2(x + w, y), WHITE, h * 0.22)
			ci.draw_line(r.position, r.end, RED, h * 0.08)
			ci.draw_line(Vector2(x, y + h), Vector2(x + w, y), RED, h * 0.08)
			ci.draw_rect(Rect2(x + w * 0.4, y, w * 0.2, h), WHITE)
			ci.draw_rect(Rect2(x, y + h * 0.33, w, h * 0.34), WHITE)
			ci.draw_rect(Rect2(x + w * 0.45, y, w * 0.1, h), RED)
			ci.draw_rect(Rect2(x, y + h * 0.4, w, h * 0.2), RED)
		_:
			ci.draw_rect(r, Color(0.55, 0.58, 0.62))
	ci.draw_rect(r, Color(0, 0, 0, 0.35), false, 1.0)


static func _hstripes(ci: CanvasItem, r: Rect2, cols: Array) -> void:
	var n := cols.size()
	for i in n:
		ci.draw_rect(Rect2(r.position.x, r.position.y + r.size.y * i / n, r.size.x, r.size.y / n + 0.5), cols[i])


static func _vstripes(ci: CanvasItem, r: Rect2, cols: Array) -> void:
	var n := cols.size()
	for i in n:
		ci.draw_rect(Rect2(r.position.x + r.size.x * i / n, r.position.y, r.size.x / n + 0.5, r.size.y), cols[i])


static func _star(ci: CanvasItem, c: Vector2, rad: float, col: Color, rot: float) -> void:
	var pts := PackedVector2Array()
	for i in 10:
		var a := rot + PI * i / 5.0
		pts.append(c + Vector2(cos(a), sin(a)) * (rad if i % 2 == 0 else rad * 0.4))
	ci.draw_colored_polygon(pts, col)
