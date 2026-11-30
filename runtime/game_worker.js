"use strict";
/* Web worker that executes the games.

   The page sends {type: "init", sab, runtimePy, indexURL} once, then
   {type: "run", source, filename, assetNames} to start a Python game,
   {type: "run-odin", wasmBase64, filename, width, height} to start an
   Odin game, {type: "event", ...} for canvas events,
   {type: "frame", time} for animation frames,
   {type: "sound", ...} for a synthesized sound, {type: "samples",
   samples, sampleRate} for a sound the game generated itself as an
   array of samples in the -1..1 range, {type: "file-sound", ...} for
   a sound file of the game folder and {type: "stop-files"} to stop
   those files again.

   Draw calls are collected and sent to the page as one {type: "draws",
   draws, frameDone} message per animation frame, so a game can draw
   hundreds of shapes without paying for one message per shape.  A frame
   batch also acknowledges the frame, which keeps the page from queueing
   frames faster than the worker can render them.

   Python input() and Odin console.input() work the same way: the prompt
   is published with an {type: "input"} message and the game blocks on
   the shared control word until the page writes the answer into the
   shared buffer (state 2) or cancels the request (state 3, which the
   Python runtime turns into EOFError and the Odin runtime into a
   ("", false) answer).

   Shared buffer layout: control words 0 = state, 1 = answer length,
   answer bytes from byte 32.  States: 0 idle, 1 wants input, 2 answer
   written, 3 cancelled.

   Odin games arrive as precompiled WebAssembly modules that import
   their screen, sound and input services from the env module and print
   through the odin_env module (which the js_wasm32 target of the Odin
   compiler uses for stdout, stderr, random bytes and math). */

const TEXT_ENCODER = new TextEncoder();
const TEXT_DECODER = new TextDecoder();
const ANSWER_OFFSET = 32;

/* Special key codes that the page translates from event.key strings;
   must match the Key_* constants in runtime/odin/screen/screen.odin. */
const ODIN_SPECIAL_KEYS = {
  Enter: 13,
  Escape: 27,
  Backspace: 8,
  Tab: 9,
  Delete: 46,
  ArrowLeft: 1000,
  ArrowUp: 1001,
  ArrowRight: 1002,
  ArrowDown: 1003,
  Home: 1036,
  End: 1035,
  PageUp: 1033,
  PageDown: 1034,
  Insert: 1045,
};

function keyToOdinCode(key) {
  if (Object.prototype.hasOwnProperty.call(ODIN_SPECIAL_KEYS, key)) {
    return ODIN_SPECIAL_KEYS[key];
  }
  if (key.length === 1) return key.codePointAt(0);
  return -1;
}

function odinColor(color) {
  return "#" + (color & 0xffffff).toString(16).padStart(6, "0");
}

function decodeBase64(base64) {
  const binary = atob(base64);
  const bytes = new Uint8Array(binary.length);
  for (let index = 0; index < binary.length; index += 1) {
    bytes[index] = binary.charCodeAt(index);
  }
  return bytes;
}

let pyodide = null;
let runGameFunction = null;
let control = null;
let answerArea = null;

/* The running Odin game instance, if any. */
let odinInstance = null;
/* Output bytes that the Odin runtime has written without a newline yet
   (odin_env.write delivers text in chunks, terminal lines are complete). */
let odinOutputBuffer = "";
/* Draw commands collected since the last message to the page.  Sending
   one batch per frame instead of one message per shape keeps the
   channel between the worker and the canvas cheap. */
let pendingDraws = [];

const handlers = {
  onMouseClick: null,
  onMouseMove: null,
  onKeyPress: null,
  onFrame: null,
};

function callHandler(handler, ...args) {
  if (!handler) return;
  try {
    handler(...args);
  } catch (error) {
    postMessage({ type: "output", className: "error", text: String(error.message ?? error) });
  }
}

function releaseHandler(handler) {
  try {
    if (handler && typeof handler.destroy === "function") handler.destroy();
  } catch (error) {
    /* already destroyed */
  }
}

function clearHandlers() {
  for (const key of Object.keys(handlers)) {
    releaseHandler(handlers[key]);
    handlers[key] = null;
  }
  postMessage({ type: "frames", active: false });
  postMessage({ type: "keyevents", active: false });
  pendingDraws = [];
}

function odinReset() {
  odinInstance = null;
  odinOutputBuffer = "";
  pendingDraws = [];
}

/* Call one of the exported event bridges of the Odin game. */
function callOdinBridge(name, ...args) {
  if (!odinInstance) return;
  const bridge = odinInstance.exports[name];
  if (!bridge) return;
  try {
    bridge(...args);
  } catch (error) {
    finishOdinGame("error", describeOdinTrap(error));
  }
}

function describeOdinTrap(error) {
  const lines = [];
  if (odinOutputBuffer) {
    lines.push(odinOutputBuffer);
    odinOutputBuffer = "";
  }
  lines.push(String(error.message ?? error));
  return lines.join("\n");
}

function queueDraw(name, args) {
  pendingDraws.push([name, args]);
}

/* Send the collected draw commands to the page.  A frame always sends a
   batch, even an empty one, so that the page knows the frame is done and
   can ask for the next one without piling frames up in the worker. */
function flushDraws(frameDone = false) {
  if (pendingDraws.length === 0 && !frameDone) return;
  const draws = pendingDraws;
  pendingDraws = [];
  postMessage({ type: "draws", draws, frameDone });
}

/* Called from Python through the screen object of the game runtime. */
const gameScreen = {
  width: 600,
  height: 400,
  clear(color) { queueDraw("clear", [color]); },
  circle(x, y, radius, color) { queueDraw("circle", [x, y, radius, color]); },
  rect(x, y, width, height, color) { queueDraw("rect", [x, y, width, height, color]); },
  line(x1, y1, x2, y2, color, lineWidth) { queueDraw("line", [x1, y1, x2, y2, color, lineWidth]); },
  text(x, y, content, color, size) { queueDraw("text", [x, y, content, color, size]); },
  blit(image, x, y, width, height, angle, alpha, blend) {
    queueDraw("blit", [image, x, y, width, height, angle, alpha, blend]);
  },
  setOnMouseClick(handler) { handlers.onMouseClick = handler; },
  setOnMouseMove(handler) { handlers.onMouseMove = handler; },
  setOnKeyPress(handler) {
    handlers.onKeyPress = handler;
    postMessage({ type: "keyevents", active: handler !== null });
  },
  setOnFrame(handler) {
    handlers.onFrame = handler;
    postMessage({ type: "frames", active: handler !== null });
  },
};
globalThis.gameScreen = gameScreen;

/* Called from Python through the audio object of the game runtime. */
const gameAudio = {
  play(frequency, duration, attack, decay, sustain, release, volume) {
    postMessage({ type: "sound", frequency, duration, attack, decay, sustain, release, volume });
  },
  playFile(filename, loop, volume) {
    postMessage({ type: "file-sound", filename, loop, volume });
  },
  stopFiles() {
    postMessage({ type: "stop-files" });
  },
};
globalThis.gameAudio = gameAudio;

/* Called from Python (game_input in the runtime) for every input() call. */
function gamePrompt(promptText) {
  postMessage({ type: "input", prompt: promptText });
  return waitForAnswer();
}
globalThis.gamePrompt = gamePrompt;

/* Wait until the page writes an answer into the shared buffer (or
   cancels the request) and return the answer, or null when cancelled. */
function waitForAnswer() {
  Atomics.store(control, 0, 1);
  Atomics.notify(control, 0);
  while (Atomics.load(control, 0) === 1) {
    Atomics.wait(control, 0, 1);
  }
  const state = Atomics.load(control, 0);
  Atomics.store(control, 0, 0);
  if (state === 3) return null;
  const length = Atomics.load(control, 1);
  const received = new Uint8Array(length);
  received.set(new Uint8Array(answerArea.buffer, ANSWER_OFFSET, length));
  return TEXT_DECODER.decode(received);
}

/* The env module of an Odin game: screen drawing and blocking input. */
function createOdinEnv(width, height) {
  return {
    host_clear(color) { queueDraw("clear", [odinColor(color)]); },
    host_circle(x, y, radius, color) { queueDraw("circle", [x, y, radius, odinColor(color)]); },
    host_rect(x, y, rectWidth, rectHeight, color) { queueDraw("rect", [x, y, rectWidth, rectHeight, odinColor(color)]); },
    host_line(x1, y1, x2, y2, color, lineWidth) { queueDraw("line", [x1, y1, x2, y2, odinColor(color), lineWidth]); },
    host_text(x, y, contentPointer, contentLength, color, size) {
      queueDraw("text", [x, y, odinReadString(contentPointer, contentLength), odinColor(color), size]);
    },
    host_blit(imagePointer, imageLength, x, y, blitWidth, blitHeight, angle, alpha, blendPointer, blendLength) {
      queueDraw("blit", [odinReadString(imagePointer, imageLength), x, y, blitWidth, blitHeight, angle, alpha, odinReadString(blendPointer, blendLength)]);
    },
    host_blit_pixels(pixelsPointer, pixelCount, framebufferWidth, framebufferHeight, x, y, blitWidth, blitHeight, angle, alpha, blendPointer, blendLength) {
      const expectedPixels = framebufferWidth * framebufferHeight;
      if (expectedPixels <= 0 || pixelCount < expectedPixels) return;
      /* The game reuses its pixel buffer on the next frame, so copy
         the framebuffer before queueing the draw. */
      const pixels = new Uint8ClampedArray(
        odinInstance.exports.memory.buffer, pixelsPointer, expectedPixels * 4
      );
      queueDraw("blit-pixels", [
        new Uint8ClampedArray(pixels),
        framebufferWidth, framebufferHeight,
        x, y, blitWidth, blitHeight, angle, alpha,
        odinReadString(blendPointer, blendLength),
      ]);
    },
    host_width() { return width; },
    host_height() { return height; },
    host_set_frames(active) { postMessage({ type: "frames", active: active !== 0 }); },
    host_set_key_events(active) { postMessage({ type: "keyevents", active: active !== 0 }); },
    host_set_mouse_click() { /* click events are always forwarded */ },
    host_set_mouse_move() { /* mouse move events are always forwarded */ },
    host_play_samples(samplesPointer, sampleCount, sampleRate) {
      const samples = new Float32Array(odinInstance.exports.memory.buffer, samplesPointer, sampleCount);
      postMessage({ type: "samples", samples: Array.from(samples), sampleRate });
    },
    host_play_file(filenamePointer, filenameLength, loop, volume) {
      postMessage({ type: "file-sound", filename: odinReadString(filenamePointer, filenameLength), loop: loop !== 0, volume });
    },
    host_input(promptPointer, promptLength, answerPointer, answerCapacity) {
      const promptText = odinReadString(promptPointer, promptLength);
      postMessage({ type: "input", prompt: promptText });
      const answer = waitForAnswer();
      if (answer === null) return -1;
      const bytes = TEXT_ENCODER.encode(answer);
      const clipped = bytes.subarray(0, Math.min(answerCapacity, bytes.length));
      const memory = new Uint8Array(odinInstance.exports.memory.buffer);
      memory.set(clipped, answerPointer);
      return clipped.length;
    },
  };
}

/* The odin_env module: stdout, stderr, random bytes and the math
   functions of the compiler runtime of the js_wasm32 target.  Output is
   buffered until a newline so that the terminal shows whole lines like
   with Python games. */
function createOdinEnvModule() {
  return {
    write(fileDescriptor, pointer, length) {
      if (length <= 0) return;
      const chunk = odinReadString(pointer, length);
      const className = fileDescriptor === 2 ? "error" : "output";
      odinOutputBuffer += chunk;
      let newlineAt = odinOutputBuffer.indexOf("\n");
      while (newlineAt !== -1) {
        const line = odinOutputBuffer.slice(0, newlineAt);
        odinOutputBuffer = odinOutputBuffer.slice(newlineAt + 1);
        if (line) postMessage({ type: "output", className, text: line });
        newlineAt = odinOutputBuffer.indexOf("\n");
      }
    },
    rand_bytes(pointer, length) {
      const memory = new Uint8Array(odinInstance.exports.memory.buffer);
      crypto.getRandomValues(memory.subarray(pointer, pointer + length));
    },
    /* The js_wasm32 math package calls these host functions. */
    sin(angle) { return Math.sin(angle); },
    cos(angle) { return Math.cos(angle); },
    pow(base, power) { return Math.pow(base, power); },
    fmuladd(first, second, third) { return first * second + third; },
    ln(value) { return Math.log(value); },
    exp(value) { return Math.exp(value); },
  };
}

function odinReadString(pointer, length) {
  if (length <= 0) return "";
  const bytes = new Uint8Array(odinInstance.exports.memory.buffer, pointer, length);
  return TEXT_DECODER.decode(bytes);
}

function finishOdinGame(status, message) {
  if (odinOutputBuffer) {
    postMessage({ type: "output", className: "output", text: odinOutputBuffer });
    odinOutputBuffer = "";
  }
  postMessage({ type: "done", status, message });
  /* A finished game keeps its instance: event-driven games register
     their handlers and return, and the handlers must keep working.  A
     crashed game is dead — drop the instance. */
  if (status === "error") odinReset();
}

async function runOdinGame(message) {
  const wasmBytes = decodeBase64(message.wasmBase64);
  const module = await WebAssembly.compile(wasmBytes);
  odinInstance = await WebAssembly.instantiate(module, {
    env: createOdinEnv(message.width, message.height),
    odin_env: createOdinEnvModule(),
  });
  try {
    odinInstance.exports._start();
  } catch (error) {
    flushDraws();
    finishOdinGame("error", describeOdinTrap(error));
    return;
  }
  flushDraws();
  finishOdinGame("finished", "");
}

async function start(init) {
  control = new Int32Array(init.sab, 0, 8);
  answerArea = new Uint8Array(init.sab);
  /* Pyodide requires module workers, so this file is created with
     {type: "module"} and loads the ES module build. */
  const pyodideModule = await import(init.indexURL + "pyodide.mjs");
  pyodide = await pyodideModule.loadPyodide({ indexURL: init.indexURL });
  pyodide.setStdout({ batched: (line) => postMessage({ type: "output", className: "output", text: line }) });
  pyodide.setStderr({ batched: (line) => postMessage({ type: "output", className: "error", text: line }) });
  await pyodide.runPythonAsync(init.runtimePy);
  runGameFunction = pyodide.globals.get("run_game");
  postMessage({ type: "ready" });
}

self.onmessage = (event) => {
  const message = event.data;
  if (message.type === "init") {
    start(message).catch((error) => {
      postMessage({ type: "load-failed", text: String(error.message ?? error) });
    });
    return;
  }
  if (message.type === "run") {
    odinReset();
    clearHandlers();
    const result = runGameFunction(message.source, message.filename, message.assetNames);
    const [status, text] = result.toJs();
    result.destroy();
    flushDraws();
    postMessage({ type: "done", status: status, message: text });
    return;
  }
  if (message.type === "run-odin") {
    clearHandlers();
    runOdinGame(message).catch((error) => {
      finishOdinGame("error", String(error.message ?? error));
    });
    return;
  }
  if (message.type === "event") {
    if (message.kind === "click") {
      callHandler(handlers.onMouseClick, message.x, message.y);
      callOdinBridge("screen_mouse_click", message.x, message.y);
    }
    if (message.kind === "move") {
      callHandler(handlers.onMouseMove, message.x, message.y);
      callOdinBridge("screen_mouse_move", message.x, message.y);
    }
    if (message.kind === "key") {
      callHandler(handlers.onKeyPress, message.key);
      callOdinBridge("screen_key_press", keyToOdinCode(message.key));
    }
    flushDraws();
    return;
  }
  if (message.type === "frame") {
    if (odinInstance) callOdinBridge("screen_frame", message.time);
    else callHandler(handlers.onFrame, message.time);
    flushDraws(true);
  }
};
