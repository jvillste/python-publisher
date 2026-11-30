// Title: Flame demo
//
// The classic fire effect.  A low-resolution heat buffer burns along its
// bottom edge, and rising heat is bent by a slowly drifting Perlin-noise
// wind and cooled on its way up.  The heat values are painted through a
// fire palette into an RGBA framebuffer, which is then blitted over the
// whole canvas so the chunky pixels grow into a full-size fire.
package main

import "core:math"
import screen "lib:screen"

// The fire is simulated at this low resolution and scaled up when it is
// blitted, which is what gives the effect its classic demo look.
FIRE_WIDTH :: 240
FIRE_HEIGHT :: 160
PIXEL_COUNT :: FIRE_WIDTH * FIRE_HEIGHT

MAX_HEAT :: 255
// How much heat a flame can lose while it rises through one row.
COOLING :: 4

// Perlin noise shapes the wind that bends the flames and the slowly
// wandering hot spots along the burning bottom edge.
WIND_NOISE_SCALE :: 0.035
WIND_NOISE_SPEED :: 0.35
WIND_STRENGTH :: 2.5
BOTTOM_NOISE_SCALE :: 0.02
BOTTOM_NOISE_SPEED :: 0.22
NOISE_DRIFT_SPEED :: 0.05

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

PERMUTATION_SIZE :: 256
permutation: [PERMUTATION_SIZE * 2]u8

GRADIENT_DIRECTIONS := [?][2]f32{
	{1, 1}, {-1, 1}, {1, -1}, {-1, -1},
	{1, 0}, {-1, 0}, {0, 1}, {0, -1},
}

// A small xorshift generator keeps the demo self-contained: the flame
// does not need high-quality randomness, only enough flicker.
random_state: u32 = 0x9e3779b9

random_u32 :: proc() -> u32 {
	random_state ~= random_state << 13
	random_state ~= random_state >> 17
	random_state ~= random_state << 5
	return random_state
}

fade :: proc(value: f32) -> f32 {
	return value * value * value * (value * (value * 6 - 15) + 10)
}

lerp :: proc(from, to, amount: f32) -> f32 {
	return from + (to - from) * amount
}

gradient :: proc(hash: u8, x, y: f32) -> f32 {
	direction := GRADIENT_DIRECTIONS[int(hash & 7)]
	return direction[0] * x + direction[1] * y
}

// perlin_noise returns smooth two-dimensional Perlin noise.  Nearby
// points get similar values, and the result stays roughly between -1
// and 1.
perlin_noise :: proc(x, y: f32) -> f32 {
	base_x := math.floor(x)
	base_y := math.floor(y)
	cell_x := int(base_x) & (PERMUTATION_SIZE - 1)
	cell_y := int(base_y) & (PERMUTATION_SIZE - 1)
	local_x := x - base_x
	local_y := y - base_y

	lower_left := permutation[int(permutation[cell_x]) + cell_y]
	lower_right := permutation[int(permutation[cell_x + 1]) + cell_y]
	upper_left := permutation[int(permutation[cell_x]) + cell_y + 1]
	upper_right := permutation[int(permutation[cell_x + 1]) + cell_y + 1]

	fade_x := fade(local_x)
	fade_y := fade(local_y)
	lower := lerp(
		gradient(lower_left, local_x, local_y),
		gradient(lower_right, local_x - 1, local_y),
		fade_x,
	)
	upper := lerp(
		gradient(upper_left, local_x, local_y - 1),
		gradient(upper_right, local_x - 1, local_y - 1),
		fade_x,
	)
	return lerp(lower, upper, fade_y)
}

// build_noise shuffles the permutation table that Perlin noise uses.
build_noise :: proc() {
	for index in 0 ..< PERMUTATION_SIZE {
		permutation[index] = u8(index)
	}
	for index := PERMUTATION_SIZE - 1; index > 0; index -= 1 {
		other := int(random_u32() % u32(index + 1))
		permutation[index], permutation[other] = permutation[other], permutation[index]
	}
	for index in 0 ..< PERMUTATION_SIZE {
		permutation[index + PERMUTATION_SIZE] = permutation[index]
	}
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

// seed_bottom_row refills the burning edge with fresh heat.  Slow Perlin
// noise makes hot and cool stretches wander along the edge, and a few
// random notches split the flame into separate tongues.
seed_bottom_row :: proc(time_seconds: f32) {
	bottom := (FIRE_HEIGHT - 1) * FIRE_WIDTH
	for x in 0 ..< FIRE_WIDTH {
		glow := clamp(
			perlin_noise(
				f32(x) * BOTTOM_NOISE_SCALE + time_seconds * NOISE_DRIFT_SPEED,
				time_seconds * BOTTOM_NOISE_SPEED,
			),
			-1,
			1,
		)
		if random_u32() % 16 == 0 {
			heat[bottom + x] = u8(random_u32() % 64)
		} else {
			base := 110 + i32((glow + 1) * 55)
			heat[bottom + x] = u8(clamp(base + i32(random_u32() % 50), 0, MAX_HEAT))
		}
	}
}

// update_heat moves the fire upwards.  Every pixel takes the average of
// the three pixels below it, shifted sideways by the Perlin-noise wind,
// and loses a little heat on the way.  The rows are updated from the
// bottom edge up, so each row reads the flames that have just risen into
// the row below it.
update_heat :: proc(time_seconds: f32) {
	seed_bottom_row(time_seconds)
	for offset in 0 ..< FIRE_HEIGHT - 1 {
		y := FIRE_HEIGHT - 2 - offset
		row := y * FIRE_WIDTH
		below := (y + 1) * FIRE_WIDTH
		for x in 0 ..< FIRE_WIDTH {
			wind := clamp(
				perlin_noise(
					f32(x) * WIND_NOISE_SCALE + time_seconds * NOISE_DRIFT_SPEED,
					f32(y) * WIND_NOISE_SCALE + time_seconds * WIND_NOISE_SPEED,
				),
				-1,
				1,
			)
			shift := int(math.round(wind * WIND_STRENGTH))
			roll := random_u32() % 32
			if roll == 0 {
				shift -= 1
			} else if roll == 1 {
				shift += 1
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
	update_heat(f32(time_ms) / 1000.0)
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
	build_noise()
	draw(0)
	screen.on_frame(draw)
}
