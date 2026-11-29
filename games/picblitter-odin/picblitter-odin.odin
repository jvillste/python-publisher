// Title: Picblitter (Odin)

// Picture and sound demo.
//
// The music loops while one picture is turned, stretched out of
// proportion and carried around the canvas.  The same picture fades
// through different opacities, leaving a trail of fading ghosts, and the
// strip at the bottom can repeat it once with every blending mode the
// screen.blit call understands.
package main

import "core:math"
import audio "lib:audio"
import screen "lib:screen"

MUSIC :: "bloodlust.mp3"
PICTURE :: "extreme-demon.webp"

BLEND_MODES := [?]string{
	"normal",
	"add",
	"multiply",
	"screen",
	"overlay",
	"lighten",
	"darken",
	"difference",
}

BAND_COLORS := [?]u32{0x1d4ed8, 0x047857, 0xb91c1c, 0xa16207}

Pose :: struct {
	x, y, width, height, angle: f32,
}

// big_picture_pose returns the pose of the big picture.  Lag looks at the
// pose the picture had lag seconds ago, which is how the fading trail of
// ghosts behind it is made.
big_picture_pose :: proc(time_s: f32, lag: f32 = 0) -> Pose {
	moment := time_s - lag
	canvas_width := f32(screen.width())
	canvas_height := f32(screen.height())
	return {
		x = canvas_width / 2 + math.sin(moment * 0.9) * 150,
		y = canvas_height / 2 + math.sin(moment * 1.4) * (canvas_height - 200) / 2,
		angle = moment * 30,
		width = 230 * (1 + 0.35 * math.sin(moment * 1.1)),
		height = 160 * (1 + 0.4 * math.sin(moment * 1.7 + 0.5)),
	}
}

// draw_big_picture draws the moving picture with its ghost trail and returns
// its opacity.
draw_big_picture :: proc(time_s: f32) -> f32 {
	// Ten ghosts, each one a little older, further along the trail and
	// fainter than the one before it.
	ghost_opacity := f32(0.35)
	for index in 0 ..< 10 {
		pose := big_picture_pose(time_s, 0.12 * f32(index + 1))
		screen.blit(PICTURE, pose.x, pose.y, pose.width, pose.height, pose.angle, ghost_opacity, "normal")
		ghost_opacity *= 0.82
	}
	pose := big_picture_pose(time_s)
	opacity := 0.25 + 0.75 * math.sin(time_s * 1.9) * math.sin(time_s * 1.9)
	screen.blit(PICTURE, pose.x, pose.y, pose.width, pose.height, pose.angle, opacity, "normal")
	return opacity
}

// draw_blending_strip draws the picture once with every blending mode over
// color bands.
draw_blending_strip :: proc() {
	band_width := f32(screen.width()) / f32(len(BAND_COLORS))
	for color, index in BAND_COLORS {
		screen.rect(i32(f32(index) * band_width), 300, i32(band_width), 100, color)
	}
	step := f32(screen.width()) / f32(len(BLEND_MODES))
	for blend, index in BLEND_MODES {
		x := step * (f32(index) + 0.5)
		screen.blit(PICTURE, x, 330, 58, 46, 0, 0.9, blend)
		screen.text(i32(x - 26), 362, blend, 0xffffff, 10)
	}
}

draw :: proc(time_ms: i32) {
	time_s := f32(time_ms) / 1000
	screen.clear(0x0b0b16)
	// draw_blending_strip()
	for index in 0 ..< 10 {
		draw_big_picture(time_s - 2 * f32(index))
	}
}

main :: proc() {
	audio.play_file(MUSIC, loop = true, volume = 0.4)
	screen.on_frame(draw)
}
