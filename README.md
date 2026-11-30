# Python & Odin game arcade

A small publishing system for programming students' games. It generates a
single self-contained `index.html` that runs the games right in the
browser: Python games run with [Pyodide](https://pyodide.org) (CPython
compiled to WebAssembly) and Odin games run as precompiled
[Odin](https://odin-lang.org) WebAssembly modules. No installation is
needed on the player's machine.

## Using the page

- **Select a game** from the list on the left. The game starts immediately.
- **Restart** a game with the *Run / Restart* button (or by picking the game
  again).
- **Read the source code** of the selected game on the *Source code* tab.
- Text games `print` into the terminal and ask for commands with `input()`
  (Python) or `console.input()` (Odin); the answer is typed into the **text
  box under the terminal** and sent with Enter (or the Send button). Every
  prompt and answer is echoed into the terminal so the whole conversation
  stays readable there.
- Graphical games draw on the canvas next to the terminal.
- Games can **play sounds**. When a game plays one, it is synthesized in
  the browser as a saw wave shaped by an ADSR volume envelope.

### How the page is opened

The text-box input needs the page to be **cross-origin isolated** — that is
what makes blocking `input()` possible: the game runs in a web worker and
waits on a `SharedArrayBuffer` while you type. Browsers only allow this when
the page is served with two response headers, so:

- Serve the page with the included `serve.py`:

  ```sh
  python3 serve.py            # then open http://localhost:8000
  ```

- Any other web server works too if it sends
  `Cross-Origin-Opener-Policy: same-origin` and
  `Cross-Origin-Embedder-Policy: require-corp`.

- Opening `index.html` straight from disk still works, but then the games
  fall back to asking for answers with popup dialogs and the Stop button is
  unavailable; the page shows a note about this.

## Files

| File | Purpose |
| --- | --- |
| `build.py` | Generates `index.html` from the template and the games directory. |
| `template.html` | Page layout, styles and JavaScript runtime (terminal, canvas, Pyodide loader, Odin module loader). |
| `runtime/game_runtime.py` | Python glue embedded into the page: the `input`, `screen` and `audio` APIs and the game runner. |
| `runtime/game_worker.js` | Web worker that executes the games when the page is cross-origin isolated. |
| `runtime/odin/` | Odin runtime packages (`screen`, `console`, `audio`) that every Odin game imports. |
| `serve.py` | Tiny development server that sends the headers the text-box input needs. |
| `games/*.py`, `games/*.odin` | The published games. Every such file becomes a game. |
| `games/<name>/` | A game with images or sounds of its own: the folder holds the game file and its assets. |
| `games/picblitter/` | The Python picture and music example: one image with every blending mode, and a looping MP3. |
| `games/picblitter-odin/` | The same picture and music demo written in Odin. |
| `index.html` | Generated — do not edit by hand. |
| `test_build.py`, `test_runtime.py`, `test_odin.py` | Unit tests (`python3 -m unittest`). |

## Publishing a new game

1. Drop the game into `games/`, e.g. `games/varastopeli.py` or
   `games/varastopeli.odin`. A game that uses pictures or sound files
   lives in a folder of its own, e.g. `games/picblitter/picblitter.py`
   or `games/picblitter-odin/picblitter-odin.odin`, with the assets as
   its neighbours.
2. Add a title as the first line (otherwise the file name is used):

   ```python
   # Title: Varastopeli
   ```

3. Rebuild the page:

   ```sh
   python3 build.py
   ```

   (`python3 build.py games index.html` shows the defaults; both arguments
   can be overridden.)

The build embeds the sources into `index.html`, so the finished page needs
nothing else — it can be mailed to students or dropped on any web space.

## Writing text adventure games

A game is an ordinary Python script. It is executed with `input` and
`print` available; there is no need to import anything:

```python
paikka = "olkkari"
while True:
    vastaus = input("anna komento: ")
    if vastaus == "keittiöön":
        paikka = "keittiö"
    print("olet paikassa", paikka)
```

Each run of a game gets a fresh namespace, so games cannot affect each other.
Errors in a game are shown as a traceback in the terminal, and only the
frames from the game file are included.

When the game calls `input()`, the page highlights the question in the
terminal and waits for the answer in the text box; the game is paused until
then. The runtime stops a game with `EOFError` (raised automatically when
Stop is pressed), which is also what an endless game exits with.

## Writing graphical games

Games that use graphics instead of text commands receive a ready `screen`
object in their namespace. Colors are CSS color strings such as `"red"` or
`"#facc15"`. Graphics games are event driven: they register callbacks and
return, and the callbacks keep firing until the game is restarted.

| Call | Meaning |
| --- | --- |
| `screen.width`, `screen.height` | Canvas size in pixels (600 × 400). |
| `screen.clear(color)` | Fill the whole canvas. |
| `screen.circle(x, y, radius, color)` | Filled circle. |
| `screen.rect(x, y, width, height, color)` | Filled rectangle, top left corner (x, y). |
| `screen.line(x1, y1, x2, y2, color, width=2)` | Line segment. |
| `screen.text(x, y, content, color, size=16)` | Text, top left corner (x, y). |
| `screen.on_mouse_click(handler)` | Call `handler(x, y)` on click. |
| `screen.on_mouse_move(handler)` | Call `handler(x, y)` on mouse move. |
| `screen.on_key_press(handler)` | Call `handler(key)` on key press; `key` is for example `"a"`, `" "` or `"ArrowLeft"`. |
| `screen.on_frame(handler)` | Call `handler(time_ms)` on every animation frame (~60 per second). |

Pass `None` to any `on_*` call to remove the handler. `games/klikkipeli.py`
is a complete example: a ball bounces around the canvas (`on_frame`), and
clicking it scores a point (`on_mouse_click`).

```python
paikka = [300, 200]

def klikkaus(x, y):
    screen.clear("black")
    screen.circle(x, y, 10, "yellow")

screen.on_mouse_click(klikkaus)
screen.clear("black")
```

## Making sounds

Games can play short synthesized sounds. Every sound is a sawtooth
oscillator whose volume follows an **ADSR envelope**: the volume rises from
silence during the *attack*, falls to the *sustain* level during the *decay*,
holds there and finally fades to silence during the *release*. All durations
are in seconds.

Python games receive a ready `audio` object in their namespace:

```python
audio.play(220, 0.4)                     # a plain short 220 Hz note
audio.play(220, 0.4, 0.02, 0.1, 0.5, 0.25, 0.7)
```

| Parameter | Meaning |
| --- | --- |
| `frequency` | Pitch in Hz (default 440). |
| `duration` | Total length in seconds (default 0.5). |
| `attack` | Time from silence to full volume in seconds (default 0.01). |
| `decay` | Time from full volume down to the sustain level in seconds (default 0.1). |
| `sustain` | The envelope level the decay lands on, 0–1 (default 0.6). |
| `release` | Time of the final fade-out to silence in seconds (default 0.2). |
| `volume` | Peak loudness, 0–1 (default 0.5). |

Odin games import the `audio` package, which has the same parameters with
the same defaults:

```odin
import audio "lib:audio"

audio.play(220, 0.4, 0.02, 0.1, 0.5, 0.25, 0.7)
```

An Odin game can also synthesize the samples itself and play the whole
buffer with `audio.play_samples(samples, sample_rate)`: `samples` is a
`[]f32` in the -1..1 range, one value per `sample_rate`-th of a second
(the page copies the buffer before playing, so it can be reused).
`games/saw_sound.odin` is a complete example: it fills a buffer with a
saw-wave note shaped by an ADSR envelope, plays that same buffer on a
timer and draws its envelope and waveform plots from the same samples.

Browsers only allow sound after the player has interacted with the page,
so the first click or key press unlocks it.

## Pictures and sound files

A game that uses pictures or sound files lives in a folder of its own.
The build embeds every image and sound file next to the game into the
page, so the finished page still needs nothing else. `games/picblitter/`
and `games/picblitter-odin/` are complete examples: they draw
`extreme-demon.webp` in many ways and keep `bloodlust.mp3` next to the
game.

The `screen.blit` call draws one image file of the game folder onto the
canvas:

```python
screen.blit("extreme-demon.webp", 300, 150, 240, 180, 30, 0.8, "add")
```

Odin games call the same procedure with the picture name as a string:

```odin
import screen "lib:screen"

screen.blit("extreme-demon.webp", 300, 150, 240, 180, 30, 0.8, "add")
```

| Parameter | Meaning |
| --- | --- |
| `image` | File name of the picture in the game folder. |
| `x`, `y` | Center of the picture on the canvas. |
| `width`, `height` | Size of the picture on the canvas. Give different values to stretch it out of shape. |
| `angle` | Rotation in degrees, clockwise (default 0). |
| `alpha` | Opacity 0–1, where 0 is invisible and 1 is fully opaque (default 1). |
| `blend` | How the picture combines with the canvas (default `"normal"`). |

`screen.blit` blends the picture with whatever is already on the canvas.
The blending modes are:

| Mode | Effect |
| --- | --- |
| `normal` | Draw the picture over the canvas, respecting its opacity. |
| `add` | Add the picture to the canvas: brightens, good for glows and trails. |
| `multiply` | Multiply picture and canvas: darkens, like a colored shadow. |
| `screen` | The opposite of multiply: lightens. |
| `overlay` | Multiply in the dark areas and screen in the light ones. |
| `lighten`, `darken` | Keep the lighter or the darker of the two. |
| `difference` | The absolute difference of picture and canvas. |

Transparency is the `alpha` parameter; combine it with a blending mode to
fade a picture in and out. A picture that is drawn many times with
decreasing opacity and the `add` mode leaves a trail, as in the example.

The `audio` object plays sound files of the game folder too:

```python
audio.play_file("bloodlust.mp3", loop=True, volume=0.4)
audio.stop_files()
```

Odin games use the same call with Odin keywords:

```odin
import audio "lib:audio"

audio.play_file("bloodlust.mp3", loop = true, volume = 0.4)
```

`play_file` starts one sound (the same file can sound several times at
once), `loop=True` keeps it going until `stop_files()` or a restart, and
`volume` is the playback loudness, 0–1. The music is stopped
automatically when another game is started or the game is restarted with
the Stop button.

The embedded images may be `.png`, `.jpg`, `.jpeg`, `.gif` or `.webp`,
and the sounds `.mp3`, `.ogg` or `.wav`. Other files in the folder are
ignored. Remember that every asset is embedded, so a large MP3 makes
`index.html` large as well; this matters when mailing the page to
students.

## Writing Odin games

An Odin game is an ordinary Odin package that is compiled to WebAssembly at
build time. The game defines `main :: proc() {}` and imports the runtime
packages from `runtime/odin`:

```odin
// Title: Moikka
package main

import screen "lib:screen"
import console "lib:console"

main :: proc() {
	console.println("Hei maailma!")
	vastaus, kunnossa := console.input("nimesi: ")
	if kunnossa do console.println("Moi", vastaus)
}
```

`console.print` / `console.println` write into the terminal (like Python's
`print`), and `console.input(prompt)` returns `(answer, ok)`; `ok` is false
when the player pressed Stop, which is when the game should exit its loop
instead of waiting forever.

Graphical Odin games use the `screen` package, which mirrors the Python
`screen` object. Colors are packed integers, `0xRRGGBB`, instead of CSS
strings (for example `0xfacc15` instead of `"#facc15"`), and key press
handlers receive a key code instead of a key name:

| Call | Meaning |
| --- | --- |
| `screen.width()`, `screen.height()` | Canvas size in pixels (600 × 400). |
| `screen.clear(color)` | Fill the whole canvas. |
| `screen.circle(x, y, radius, color)` | Filled circle. |
| `screen.rect(x, y, width, height, color)` | Filled rectangle, top left corner (x, y). |
| `screen.line(x1, y1, x2, y2, color, width = 2)` | Line segment. |
| `screen.text(x, y, content, color, size = 16)` | Text, top left corner (x, y). |
| `screen.blit(image, x, y, width, height, angle = 0, alpha = 1, blend = "normal")` | Draw an image of the game folder. |
| `screen.blit_pixels(pixels, framebuffer_width, framebuffer_height, x, y, width, height, angle = 0, alpha = 1, blend = "normal")` | Draw an RGBA framebuffer (`[]screen.Pixel`), scaled and blended like an image. |
| `screen.on_mouse_click(handler)` | Call `handler(x, y)` on click. |
| `screen.on_mouse_move(handler)` | Call `handler(x, y)` on mouse move. |
| `screen.on_key_press(handler)` | Call `handler(key_code)` on key press. |
| `screen.on_frame(handler)` | Call `handler(time_ms)` on every animation frame. |

The handlers are plain procedures, for example `update :: proc(time_ms: i32)`.]

Key codes: single-character keys arrive as their Unicode code point
(for example `' '` is 32), and special keys use the constants in the
`screen` package: `Key_Enter`, `Key_Escape`, `Key_Backspace`, `Key_Tab`,
`Key_Delete`, `Key_Arrow_Left`, `Key_Arrow_Up`, `Key_Arrow_Right`,
`Key_Arrow_Down`, `Key_Home`, `Key_End`, `Key_Page_Up`, `Key_Page_Down` and
`Key_Insert`.

`games/demo_odin.odin` (a bouncing ball), `games/saw_sound.odin` (a repeating
synthesized sound with its visualizations), `games/flame.odin` (the classic
fire effect with Perlin-noise wind drawn into an RGBA framebuffer),
`games/seikkailu_odin.odin`
(the text adventure of `games/game.py` rewritten in Odin) and
`games/picblitter-odin/picblitter-odin.odin` (the picture and music demo of
`games/picblitter/` rewritten in Odin) are complete examples.

### Building Odin games needs the Odin compiler

Compiling an `.odin` game needs the `odin` compiler (with the WebAssembly
linker `lld` and, for the smallest binaries, the `wasm-opt` tool from
binaryen) on the machine that runs `build.py`. Without them the build
fails with a clear error and the page is not regenerated; the players
themselves still need nothing but a browser. Missing optimization tools
are only a size concern — the build falls back to unoptimized output.

## Limitations to be aware of

- Text-box input (and the Stop button) require serving the page with
  cross-origin isolation headers, as described above; otherwise the page
  falls back to popup dialogs.
- A game that loops forever without ever calling `input()` cannot be
  interrupted gently; pressing Stop rebuilds the Python runtime, which takes
  a few seconds.
- The games are embedded at build time; editing a `.py` file requires
  running `python3 build.py` again — or keeping `python3 build.py
  --watch` running, which also reloads the open page automatically.
- Image and sound files are embedded too, so assets make the page
  larger.

## Developing a game

The page accepts the game to run as a query string argument, for example
`http://localhost:8000/index.html?game=klikkipeli.py`. The game is
selected and started automatically when the page loads, so the usual
development cycle is:

1. Open the page with `?game=<your game>.py` once (clicking a game in the
   list also puts `?game=<file>` into the address).
2. Edit the game source.
3. Run `python3 build.py`.
4. Refresh the browser tab — the same game starts with the new source.

### No-refresh development with `--watch`

`python3 build.py --watch` stays running and rebuilds `index.html` a
fraction of a second after a source file changes. The open page notices
the new build on its own (it polls for a fresh copy once a second and
compares build stamps) and reloads itself, so step 4 above disappears:

```sh
python3 serve.py &            # terminal 1: serve with the right headers
python3 build.py --watch      # terminal 2: rebuild on every save
# open http://localhost:8000/index.html?game=klikkipeli.py
# → edit the game, save, and the page restarts it with the new source
```

The stamp lives in every generated page, so the automatic reload works
for any server that does not cache aggressively (the included `serve.py`
sends `Cache-Control: no-store`). When the page is opened from disk
there is nothing to poll, so there the page still waits for a manual
refresh. A build that fails (for example a game with a syntax error)
keeps the previous page on disk and the watch keeps running.

The file name in the query is matched case-insensitively, with or without
the `.py` or `.odin` suffix, and any leading directory is ignored, so
`?game=Klikki` also works. If no game matches, the page loads without
running anything and says so in the header.

### Full screen mode

The *⤢ Full screen* button in the sidebar (or `&fullscreen=1` in the
address) hides everything but the canvas and scales the graphics to fill
the browser tab while keeping its 600 × 400 aspect ratio — no stretching,
letterboxing keeps the proportions. Click *Exit full screen*, the button
in the top left corner of the canvas, or press Escape to return to the
normal layout. The state lives in the URL, so refreshing a full screen
game — including the automatic reload after a rebuild — stays full
screen:

```sh
http://localhost:8000/index.html?game=klikkipeli&fullscreen=1
```

Text games keep their answer box visible, floating over the bottom of
the full screen canvas, so `input()` games remain playable there too.

## Tests

```sh
python3 -m unittest test_build test_runtime test_odin
```

`test_runtime.py` runs the exact Python code that is embedded into the page
against a fake `js` module, so the game runner, the `input` dialog bridge,
the `screen` facade and the `audio` facade are tested without a browser.

`test_odin.py` compiles the example Odin games and executes them in Node.js
worker threads with the same import interface that the page uses, so the
printing, the blocking input protocol (including Stop) and the screen
bridges are tested without a browser. Both test modules are skipped
automatically when the tools they need are missing.