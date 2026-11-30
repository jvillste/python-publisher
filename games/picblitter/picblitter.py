# Title: Picblitter

"""Picture and sound demo.

The music loops while one picture is turned, stretched out of
proportion and carried around the canvas.  The same picture fades
through different opacities, leaving a trail of add-blended ghosts, and
the strip at the bottom repeats it once with every blending mode the
``screen.blit`` call understands.
"""

import math

MUSIC = "bloodlust.mp3"
PICTURE = "extreme-demon.webp"

BLEND_MODES = (
    "normal",
    "add",
    "multiply",
    "screen",
    "overlay",
    "lighten",
    "darken",
    "difference",
)

BAND_COLORS = ("#1d4ed8", "#047857", "#b91c1c", "#a16207")

# audio.play_file(MUSIC, loop=True, volume=0.4)


def big_picture_pose(time_s, lag=0.0):
    """Return (x, y, width, height, angle) of the big picture.

    lag looks at the pose the picture had lag seconds ago, which is how
    the fading trail of ghosts behind it is made.
    """
    moment = time_s - lag
    x = screen.width / 2 + math.sin(moment * 0.9) * 150
    y = screen.height / 2 + math.sin(moment * 1.4) * (screen.height - 200) / 2
    angle = moment * 30
    width = 230 * (1 + 0.35 * math.sin(moment * 1.1))
    height = 160 * (1 + 0.4 * math.sin(moment * 1.7 + 0.5))
    return x, y, width, height, angle


def draw_big_picture(time_s):
    """Draw the moving picture with its ghost trail and return its opacity."""
    # Ten ghosts, each one a little older, further along the trail and
    # fainter than the one before it.
    ghost_count = 10
    ghosts = [
        (big_picture_pose(time_s, 0.12 * (index + 1)), 0.35 * (1 - (1 / ghost_count)) ** index)
        for index in range(ghost_count)
    ]

    blend_mode = "normal"

    for (x, y, width, height, angle), opacity in ghosts:
        screen.blit(PICTURE, x, y, width, height, angle, opacity, blend_mode)
    x, y, width, height, angle = big_picture_pose(time_s)
    opacity = 0.25 + 0.75 * math.sin(time_s * 1.9) ** 2
    screen.blit(PICTURE, x, y, width, height, angle, opacity, blend_mode)
    return opacity


def draw_blending_strip():
    """Draw the picture once with every blending mode over color bands."""
    band_width = screen.width / len(BAND_COLORS)
    for index, color in enumerate(BAND_COLORS):
        screen.rect(index * band_width, 300, band_width, 100, color)
    step = screen.width / len(BLEND_MODES)
    for index, blend in enumerate(BLEND_MODES):
        x = step * (index + 0.5)
        screen.blit(PICTURE, x, 330, 58, 46, 0, 0.9, blend)
        screen.text(x - 26, 362, blend, "#ffffff", 10)


def draw(time_ms):
    time_s = time_ms / 1000
    screen.clear("#0b0b16")
    # draw_blending_strip()
    for index in range(10):
        draw_big_picture(time_s - 2 * index)

    # screen.text(
    #     10, 10, "screen.blit: turned, unevenly scaled and moved", "#e2e8f0", 14
    # )
    # screen.text(
    #     10, 30, f"opacity {opacity:.2f} over an add-blended ghost trail",
    #     "#94a3b8", 12,
    # )
    # screen.text(
    #     10, 286, "the same picture with every blending mode:", "#cbd5e1", 12
    # )


screen.on_frame(draw)
