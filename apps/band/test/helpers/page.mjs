import { createHash } from "node:crypto"
import { readFile } from "node:fs/promises"

export const RUN = "run-0123456789abcdef"
export const SCENE = "scene-0123456789"
export const BYTES = Uint8Array.from([0, 1, 2, 3])
export const DIGEST = createHash("sha256").update(BYTES).digest("hex")
export const ASSET = `nav-${DIGEST.slice(0, 16)}`

// What the page asked the Band for besides showing something.
export function memoryDevice() {
  const screen = [], buzzes = []
  return {
    screen, buzzes,
    brightness: { setKeepScreenOn({ keepScreenOn }) { screen.push(keepScreenOn) } },
    vibrator: { vibrate({ mode }) { buzzes.push(mode) } }
  }
}

export async function loadPage(connection, file = memoryFile(), clock = Date, device = memoryDevice()) {
  const ux = await readFile(new URL("../../src/pages/index/index.ux", import.meta.url), "utf8")
  const script = ux.match(/<script>([\s\S]*?)<\/script>/)[1]
    .replace(/import \w+ from ["']@system\.\w+["']/g, "")
    .replace("export default", "return")
  // The page keeps a timer for as long as it lives. It must not keep a test run alive.
  const setTimer = (callback, delay) => {
    const timer = globalThis.setTimeout(callback, delay)
    timer?.unref?.()
    return timer
  }
  // A test may hand over only the milliseconds.
  const BandDate = typeof clock === "function" ? clock : class extends Date {
    constructor(...values) { super(...(values.length ? values : [clock.now()])) }
    static now() { return clock.now() }
  }
  const component = new Function("interconnect", "file", "brightness", "vibrator", "Date", "setTimeout", script)(
    { instance: typeof connection === "function" ? connection : () => connection },
    file, device.brightness, device.vibrator, BandDate, setTimer
  )
  const page = structuredClone(component.private)
  for (const [name, value] of Object.entries(component)) if (name !== "private") page[name] = value
  page.$nextTick = callback => callback()
  page.onReady()
  return page
}

export function envelope(id, topic, body) {
  return { v: 1, id, src: "ios", type: "message", topic, body }
}

export function prepare(overrides = {}) {
  return {
    runId: RUN, sceneId: SCENE, renderer: "raster", format: "image/png",
    formatVersion: 1, width: 192, height: 490, bytes: BYTES.length,
    sha256: DIGEST, primitives: 0, ...overrides
  }
}

export function preview(overrides = {}) {
  return {
    maneuver: "right", distanceM: 88, street: "Chu Huy Man",
    x: 96, y: 353, heading: 2,
    destinationMode: "visible", destinationX: 96, destinationY: 120,
    ...overrides
  }
}

export function begin(overrides = {}) {
  return {
    asset: ASSET, run: RUN, scene: SCENE, renderer: "raster", format: "image/png",
    mime: "image/png", formatVersion: 1, width: 192, height: 490,
    bytes: BYTES.length, sha256: DIGEST, primitives: 0, ...overrides
  }
}

export function navigation(overrides = {}) {
  return {
    scene: SCENE, seq: 1, x: 96, y: 320, heading: 0,
    maneuver: "straight", distanceM: 100, street: "Road", status: "navigating",
    destinationMode: "hidden", destinationX: 0, destinationY: 0,
    ...overrides
  }
}

export function memoryFile() {
  const storage = new Map()
  const writes = []
  const deletes = []
  return {
    storage, writes, deletes,
    list({ uri, success }) { success({ fileList: [...storage.keys()].filter(key => key.startsWith(uri)).map(uri => ({ uri })) }) },
    access({ uri, success, fail }) { storage.has(uri) ? success() : fail() },
    delete({ uri, success }) { deletes.push(uri); storage.delete(uri); success() },
    writeArrayBuffer({ uri, buffer, position, success }) {
      writes.push({ uri, position, bytes: buffer.length })
      const existing = storage.get(uri) || new Uint8Array(0)
      const output = new Uint8Array(Math.max(existing.length, position + buffer.length))
      output.set(existing)
      output.set(buffer, position)
      storage.set(uri, output)
      success()
    }
  }
}

export async function harness() {
  const sent = []
  const file = memoryFile()
  const connection = {
    getReadyState({ success }) { success({ status: 1 }) },
    send({ data, success }) { sent.push(data); if (success) success() }
  }
  return { page: await loadPage(connection, file), sent, file, connection }
}
