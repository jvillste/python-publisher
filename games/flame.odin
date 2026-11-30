// Title: Flame demo
//
// The classic fire effect.  A low-resolution heat buffer burns along its
// bottom edge, the flames rise with a random sideways lick and cool down
// on the way up, and the heat values are painted through a fire palette
// into an RGBA framebuffer.  The framebuffer is then blitted over the
// whole canvas, so the chunky pixels grow into a full-size fire.
package main

import screen "lib:screen"

// The fire is simulated at this low resolution and scaled up when it is
// blitted, which is what gives the effect its classic demo look.
FIRE_WIDTH :: 240
FIRE_HEIGHT :: 160
PIXEL_COUNT :: FIRE_WIDTH * FIRE_HEIGHT

MAX_HEAT :: 255
// How much heat a flame can lose while it rises through one row.
COOLING :: 4

// The framebuffer holds the RGBA pixels that are blitted to the canvas.
// Every heat value is painted into it through the palette below.
Framebuffer :: struct {
	width, height: i32,
	pixels: []screen.Pixel,
}

framebuffer: Framebuffer
heat: [PIXEL_COUNT]u8
framebuffer_pixels: [PIXEL_COUNT]screen.Pixel
palette: [MAX_HEAT + 1]screen.Pixel

// A small xorshift generator keeps the demo self-contained: the flame
// does not need high-quality randomness, only enough flicker.
random_state: u32 = 0x9e3779b9

random_u32 :: proc() -> u32 {
	random_state ~= random_state << 13
	random_state ~= random_state >> 17
	random_state ~= random_state << 5
	return random_state
}

// create_framebuffer returns a framebuffer that draws into the static
// pixel memory of this game.
create_framebuffer :: proc(width, height: i32) -> Framebuffer {
	return {
		width = width,
		height = height,
		pixels = framebuffer_pixels[:],
	}
}

// build_palette fills the heat-to-color table: black, dark red, orange,
// yellow and at last white-hot.  The red channel is allowed to saturate
// first, so the hottest flames turn yellow and white.
build_palette :: proc() {
	for heat_value in 0 ..= MAX_HEAT {
		value := i32(heat_value)
		red := min(value * 3, 255)
		green := min(max(value - 80, 0) * 3, 255)
		blue := min(max(value - 180, 0) * 5, 255)
		palette[heat_value] = {u8(red), u8(green), u8(blue), 255}
	}
}

// seed_bottom_row refills the burning edge with fresh heat.  A few cool
// notches make the flame split into separate tongues.
seed_bottom_row :: proc() {
	bottom := (FIRE_HEIGHT - 1) * FIRE_WIDTH
	for x in 0 ..< FIRE_WIDTH {
		if random_u32() % 16 == 0 {
			heat[bottom + x] = u8(random_u32() % 64)
		} else {
			heat[bottom + x] = u8(120 + random_u32() % 136)
		}
	}
}

// update_heat moves the fire upwards.  Every pixel takes the average of
// the three pixels below it, sometimes shifted sideways, and loses a
// little heat on the way.  The rows are updated from the bottom edge
// up, so each row reads the flames that have just risen into the row
// below it.
update_heat :: proc() {
	seed_bottom_row()
	for offset in 0 ..< FIRE_HEIGHT - 1 {
		y := FIRE_HEIGHT - 2 - offset
		row := y * FIRE_WIDTH
		below := (y + 1) * FIRE_WIDTH
		for x in 0 ..< FIRE_WIDTH {
			shift := 0
			roll := random_u32() % 8
			if roll == 0 {
				shift = -1
			} else if roll == 1 {
				shift = 1
			}
			left := clamp(x + shift - 1, 0, FIRE_WIDTH - 1)
			center := clamp(x + shift, 0, FIRE_WIDTH - 1)
			right := clamp(x + shift + 1, 0, FIRE_WIDTH - 1)
			total := (
				i32(heat[below + left]) +
				i32(heat[below + center]) +
				i32(heat[below + right])
			)
			value := total / 3 - i32(random_u32() % COOLING)
			heat[row + x] = u8(clamp(value, 0, MAX_HEAT))
		}
	}
}

// render_framebuffer paints every heat value into the RGBA framebuffer.
render_framebuffer :: proc() {
	for index in 0 ..< PIXEL_COUNT {
		framebuffer.pixels[index] = palette[heat[index]]
	}
}

// draw updates the fire, paints it and blits the whole framebuffer over
// the canvas.  The framebuffer fills the 600 x 400 canvas because its
// 3:2 shape matches the canvas shape.
draw :: proc(time_ms: i32) {
	update_heat()
	render_framebuffer()
	screen.clear(0x000000)
	screen.blit_pixels(
		framebuffer.pixels,
		framebuffer.width,
		framebuffer.height,
		f32(screen.width()) / 2,
		f32(screen.height()) / 2,
		f32(screen.width()),
		f32(screen.height()),
	)
}

main :: proc() {
	framebuffer = create_framebuffer(FIRE_WIDTH, FIRE_HEIGHT)
	build_palette()
	draw(0)
	screen.on_frame(draw)
}
