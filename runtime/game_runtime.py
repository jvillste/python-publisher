"""Python-side runtime helpers for the game publishing page.

This module is embedded into index.html by build.py and executed once
inside Pyodide when the page loads.  It defines ``run_game``, which the
page calls to start or restart a game, and the ``input`` function and
``audio`` objects that every game receives in its namespace.

The JavaScript module ``js`` must provide:

- ``js.gamePrompt(promptText)`` which asks the player for one line and
  returns the answer, or ``None`` when the input dialog was closed.
- ``js.gameScreen`` which draws on the canvas and manages event
  handlers (clear, circle, rect, line, text, blit, setOnMouseClick,
  setOnMouseMove, setOnKeyPress, setOnFrame, width, height).
- ``js.gameAudio`` which plays synthesized sounds with its play method
  (frequency, duration, attack, decay, sustain, release, volume) and
  the sound files of the game folder with playFile and stopFiles.
"""

import linecache
import traceback

import js

try:
    from pyodide.ffi import create_proxy, jsnull
except ImportError:
    jsnull = None

    def create_proxy(value):
        """Fallback for running outside Pyodide (used by the tests)."""
        return value


def _wrap_handler(handler):
    """Keep a Python event handler alive while JavaScript holds on to it."""
    if handler is None:
        return None
    return create_proxy(handler)


def game_input(prompt_text=""):
    """Ask the player for one line of input (replaces builtin input)."""
    answer = js.gamePrompt(prompt_text)
    if answer is None or answer is jsnull:
        raise EOFError("the input was cancelled")
    return answer


# The image and sound files in the folder of the running game, filled
# in by run_game.  Blit and play_file check their argument against
# this set so that a misspelled file name fails with a clear message.
ASSET_NAMES = frozenset()

# The blending modes that blit understands, ordered from the plain
# opaque drawing to the ones that combine the picture and the canvas.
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


def _require_asset(asset_name):
    """Raise ValueError when the game folder has no such asset."""
    if asset_name not in ASSET_NAMES:
        known = ", ".join(sorted(ASSET_NAMES)) or "none"
        raise ValueError(
            f"the game folder has no asset called {asset_name!r} "
            f"(it has: {known})"
        )


def _python_list(values):
    """Turn a JavaScript array (or None) into a plain Python list."""
    if values is None:
        return []
    if hasattr(values, "to_py"):
        return values.to_py()
    return list(values)


class Screen:
    """Draw on the game canvas and react to player and animation events.

    A ready instance is available to every game as ``screen``.  Colors
    are CSS color strings, for example "#ff8800", "red" or "white".
    """

    @property
    def width(self):
        """Canvas width in pixels."""
        return js.gameScreen.width

    @property
    def height(self):
        """Canvas height in pixels."""
        return js.gameScreen.height

    def clear(self, color="#000000"):
        """Fill the whole canvas with color."""
        js.gameScreen.clear(color)

    def circle(self, x, y, radius, color="#ffffff"):
        """Draw a filled circle with center (x, y)."""
        js.gameScreen.circle(x, y, radius, color)

    def rect(self, x, y, width, height, color="#ffffff"):
        """Draw a filled rectangle with top left corner (x, y)."""
        js.gameScreen.rect(x, y, width, height, color)

    def line(self, x1, y1, x2, y2, color="#ffffff", width=2):
        """Draw a line from (x1, y1) to (x2, y2)."""
        js.gameScreen.line(x1, y1, x2, y2, color, width)

    def text(self, x, y, content, color="#ffffff", size=16):
        """Draw text with top left corner (x, y)."""
        js.gameScreen.text(x, y, content, color, size)

    def blit(self, image, x, y, width, height, angle=0.0, alpha=1.0,
             blend="normal"):
        """Draw one image asset of the game folder on the canvas.

        The picture is centered at (x, y), scaled to width x height (use
        different widths and heights to stretch it out of shape), turned
        by angle degrees clockwise and drawn with the opacity alpha
        (0..1).  blend is one of BLEND_MODES: "normal" draws the image
        over the canvas, "add" brightens, "multiply" darkens, and
        "screen", "overlay", "lighten", "darken" and "difference"
        combine the picture with what is already on the canvas.
        """
        _require_asset(image)
        if blend not in BLEND_MODES:
            raise ValueError(
                f"unknown blending mode {blend!r}; use one of "
                f"{', '.join(BLEND_MODES)}"
            )
        js.gameScreen.blit(
            image, x, y, width, height, float(angle), float(alpha), blend
        )

    def on_mouse_click(self, handler):
        """Call handler(x, y) when the player clicks the canvas.

        Pass None to remove the handler.
        """
        js.gameScreen.setOnMouseClick(_wrap_handler(handler))

    def on_mouse_move(self, handler):
        """Call handler(x, y) whenever the mouse moves over the canvas.

        Pass None to remove the handler.
        """
        js.gameScreen.setOnMouseMove(_wrap_handler(handler))

    def on_key_press(self, handler):
        """Call handler(key) when the player presses a key.

        key is a keyboard key name such as "a", " ", "Enter" or
        "ArrowLeft".  Pass None to remove the handler.
        """
        js.gameScreen.setOnKeyPress(_wrap_handler(handler))

    def on_frame(self, handler):
        """Call handler(time_ms) for every animation frame.

        time_ms is the current time in milliseconds.  Pass None to stop
        the animation loop.
        """
        js.gameScreen.setOnFrame(_wrap_handler(handler))


SCREEN = Screen()


class Audio:
    """Play short synthesized sounds.

    A ready instance is available to every game as ``audio``.  Every
    sound is a sawtooth oscillator whose volume follows an ADSR
    envelope: the volume rises from silence during the attack, falls to
    the sustain level during the decay, holds there and finally fades to
    silence during the release.  All durations are in seconds.
    """

    def play(self, frequency=440.0, duration=0.5, attack=0.01, decay=0.1,
             sustain=0.6, release=0.2, volume=0.5):
        """Play one note.

        frequency is the pitch in Hz, duration the total length in
        seconds, attack, decay and release the envelope segment lengths
        in seconds, sustain the envelope level (0..1) that the decay
        lands on and volume the peak loudness (0..1).
        """
        js.gameAudio.play(
            float(frequency),
            float(duration),
            float(attack),
            float(decay),
            float(sustain),
            float(release),
            float(volume),
        )

    def play_file(self, filename, loop=False, volume=1.0):
        """Play one sound file of the game folder.

        filename is the name of an audio file next to the game.  With
        loop=True the file keeps playing until stop_files is called or
        the game is restarted.  volume is the playback loudness (0..1).
        """
        _require_asset(filename)
        js.gameAudio.playFile(filename, bool(loop), float(volume))

    def stop_files(self):
        """Stop every sound file that this game started."""
        js.gameAudio.stopFiles()


AUDIO = Audio()


def _game_traceback(exception, filename):
    """Format a traceback showing only frames from the game file."""
    summary = traceback.StackSummary.extract(traceback.walk_tb(exception.__traceback__))
    frames = [frame for frame in summary if frame.filename == filename]
    if not frames:
        frames = list(summary)
    body = ""
    for frame in frames:
        body += 'File "{}", line {}, in {}\n'.format(
            frame.filename, frame.lineno, frame.name
        )
        if frame.line:
            body += "    " + frame.line.strip() + "\n"
    return "Traceback (most recent call last):\n" + body + repr(exception)


def run_game(source, filename, asset_names=None):
    """Run one game in a fresh namespace and return (status, message).

    status is "finished", "stopped" or "error".  message is empty for
    "finished" and describes why the game stopped or failed otherwise.
    asset_names lists the files in the game folder, so that screen.blit
    and audio.play_file can reject names that do not exist.
    """
    global ASSET_NAMES
    ASSET_NAMES = frozenset(_python_list(asset_names))
    namespace = {
        "__name__": "__main__",
        "__file__": filename,
        "input": game_input,
        "screen": SCREEN,
        "audio": AUDIO,
    }
    linecache.cache[filename] = (
        len(source),
        None,
        source.splitlines(keepends=True),
        filename,
    )
    try:
        exec(compile(source, filename, "exec"), namespace)
    except EOFError:
        return ("stopped", "Game stopped.")
    except SystemExit:
        return ("finished", "")
    except BaseException as exception:
        return ("error", _game_traceback(exception, filename))
    return ("finished", "")
