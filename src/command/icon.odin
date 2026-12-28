package command

import "core:fmt"
import "core:math"
import "../engine"

// The icon of a game on a phone. Android cuts it to the shape that each phone likes, a circle or a square with round corners, out of
// two layers that are bigger than what is seen. A picture that fills its square goes in the one at the back and fills that shape;
// a drawing with nothing around it goes in front, as big as it can be without being cut, over a colour (`icon_background`).

@(private = "file")
LAYER :: 432 // pixels per side: 108 dp, at four per dp
@(private = "file")
SEEN :: 288 // what can be seen of it, in the middle: 72 dp
@(private = "file")
SAFE :: 264 // no phone cuts what is inside of a circle this wide: 66 dp

// The layer that this picture goes in: `whole` = the one at the back. (In the temp allocator.)
icon_layer :: proc(p: engine.Picture) -> (layer: []u8, whole: bool) {
	square := engine.picture_square(p, SEEN)
	full := 0
	for i := 3; i < len(square); i += 4 { if square[i] >= 250 { full += 1 } }
	layer = make([]u8, LAYER * LAYER * 4, context.temp_allocator)
	whole = full * 10 >= SEEN * SEEN * 9 // with its corners cut it still fills it
	EDGE :: (LAYER - SEEN) / 2
	if whole { // what it does not reach is painted like what is nearest to it, on the way to the middle
		seen :: proc(square: []u8, x, y: int) -> []u8 {
			if x < 0 || y < 0 || x >= SEEN || y >= SEEN { return nil }
			c := square[(y * SEEN + x) * 4:][:4]
			return c[3] >= 250 ? c : nil
		}
		for y in 0 ..< LAYER {
			for x in 0 ..< LAYER {
				c := seen(square, x - EDGE, y - EDGE)
				if c == nil {
					dx, dy := LAYER / 2 - x, LAYER / 2 - y
					far := max(abs(dx), abs(dy), 1)
					out := max(EDGE - x, EDGE - y, x - EDGE - SEEN + 1, y - EDGE - SEEN + 1, 1) // nothing before that is of the picture
					for i in out ..= far {
						c = seen(square, x + dx * i / far - EDGE, y + dy * i / far - EDGE)
						if c != nil { break }
					}
				}
				if c != nil { copy(layer[(y * LAYER + x) * 4:], c) }
			}
		}
		return
	}
	// the circle that has all the drawing inside
	x0, y0, x1, y1 := p.w, p.h, -1, -1
	for y in 0 ..< p.h { for x in 0 ..< p.w { if p.pixels[(y * p.w + x) * 4 + 3] > 8 { x0, y0, x1, y1 = min(x0, x), min(y0, y), max(x1, x), max(y1, y) } } }
	if x1 < 0 { return } // there is nothing to see
	middle := [2]f64{f64(x0 + x1 + 1) / 2, f64(y0 + y1 + 1) / 2}
	most: f64
	for y in y0 ..= y1 {
		for x in x0 ..= x1 {
			if p.pixels[(y * p.w + x) * 4 + 3] <= 8 { continue }
			away := [2]f64{abs(f64(x) + 0.5 - middle.x) + 0.5, abs(f64(y) + 0.5 - middle.y) + 0.5} // its farthest corner
			most = max(most, away.x * away.x + away.y * away.y)
		}
	}
	k := SAFE / 2 / math.sqrt(most)
	wide := [2]int{max(int(f64(p.w) * k), 1), max(int(f64(p.h) * k), 1)}
	engine.picture_put(layer, LAYER, p, {int(LAYER / 2 - middle.x * k + 0.5), int(LAYER / 2 - middle.y * k + 0.5)}, wide)
	return
}

// Leaves the icon among the resources of a game: `res`, which has to be there. back: "#rrggbb".
@(private)
icon_write :: proc(res: string, p: engine.Picture, back: string) -> bool {
	OLD :: 192 // the one of before, a picture and nothing else: for the programs that do not know about layers
	engine.write_file(fmt.tprintf("%s/mipmap-xxxhdpi/ic_launcher.png", res), engine.png_of(engine.picture_square(p, OLD), OLD, OLD)) or_return
	layer, whole := icon_layer(p)
	engine.write_file(fmt.tprintf("%s/mipmap-xxxhdpi/ic_layer.png", res), engine.png_of(layer, LAYER, LAYER)) or_return
	engine.write_file(fmt.tprintf("%s/values/icon.xml", res), transmute([]byte)fmt.tprintf("<resources><color name=\"icon_background\">%s</color></resources>\n", back)) or_return
	text := fmt.tprintf(`<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="%s" />
    <foreground android:drawable="%s" />
</adaptive-icon>
`, whole ? "@mipmap/ic_layer" : "@color/icon_background", whole ? "@android:color/transparent" : "@mipmap/ic_layer")
	return engine.write_file(fmt.tprintf("%s/mipmap-anydpi-v26/ic_launcher.xml", res), transmute([]byte)text)
}
