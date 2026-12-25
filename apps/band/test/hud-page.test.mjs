import assert from "node:assert/strict"
import { createHash } from "node:crypto"
import { readFile } from "node:fs/promises"
import test from "node:test"
import {
  ASSET, BYTES, RUN, SCENE, begin, envelope, loadPage, memoryDevice, memoryFile, navigation, prepare, preview
} from "./helpers/page.mjs"
import { find, insideCapsule, screen, texts } from "./helpers/screen.mjs"

// The head of a 128 px map piece.
const CELL = Uint8Array.from([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 128, 0, 0, 0, 128, 8, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
const BEAT = 1000
// The route runs straight up from the position marker, 10 px wide.
const ROUTE = { left: 91, right: 101 }

// A page with a phone on a Band whose clock and timers belong to the test.
async function band({ connected = true, device = memoryDevice(), connection = {} } = {}) {
  let now = new Date(2026, 11, 25, 20, 7, 3).getTime(), nextTimer = 1, nextMessage = 1
  const timers = new Map(), sent = []
  const original = [globalThis.setTimeout, globalThis.clearTimeout]
  const BandDate = class extends Date {
    constructor(...values) { super(...(values.length ? values : [now])) }
    static now() { return now }
  }
  globalThis.setTimeout = (callback, delay) => {
    timers.set(nextTimer, { callback, at: now + delay })
    return nextTimer++
  }
  globalThis.clearTimeout = id => timers.delete(id)
  Object.assign(connection, { send({ data, success }) { sent.push(data); if (success) success() } })
  const file = memoryFile()
  const page = await loadPage(connection, file, BandDate, device)
  if (connected) connection.onopen({})
  return {
    page, sent, device, connection, file,
    say(topic, body, id = `i-${nextMessage++}`) {
      connection.onmessage({ data: JSON.stringify(envelope(id, topic, body)) })
      return id
    },
    guide(overrides = {}, hud = {}) {
      return this.say("nav.update", navigation({ scene: "no-map", seq: nextMessage, hud, ...overrides }))
    },
    // Lets the Band's clock run, firing every timer when it is due.
    pass(seconds) {
      const end = now + seconds * 1000
      for (;;) {
        const due = [...timers].filter(([, timer]) => timer.at <= end).sort((a, b) => a[1].at - b[1].at)[0]
        if (!due) break
        timers.delete(due[0])
        now = Math.max(now, due[1].at)
        due[1].callback()
      }
      now = end
    },
    timers: () => timers.size,
    hellos: () => sent.filter(message => message.topic === "system.hello"),
    acknowledged: id => sent.filter(message => message.type === "ack" && message.id === id).length,
    showMap(scene = SCENE) {
      this.say("render.prepare", prepare({ sceneId: scene, preview: preview() }))
      this.say("map.asset.begin", begin({ scene }))
      this.say("map.asset.chunk", { asset: ASSET, run: RUN, scene, offset: 0, data: Buffer.from(BYTES).toString("base64") })
      this.say("map.asset.end", { asset: ASSET, run: RUN, scene })
      page.mapComplete(page.pendingPublication.token)
    },
    close() {
      page.onDestroy();
      [globalThis.setTimeout, globalThis.clearTimeout] = original
    }
  }
}

function bandTest(name, body, options) {
  test(name, async () => {
    const own = await band(typeof options === "function" ? options() : options)
    try { await body(own) } finally { own.close() }
  })
}

// The two signs from left to right or top to bottom: circle, number, number size and colour.
function signs(page) {
  const shown = screen(page)
  return shown.filter(element => element.name === "sign").map(sign => {
    const face = shown.find(element => element.parent === sign)
    const [number, unit] = shown.filter(element => element.parent === face)
    return { ...sign.box, radius: Number.parseFloat(sign.style["border-radius"]), ring: sign.style["background-color"],
      face: face.style["background-color"], inner: Number.parseFloat(face.style.width),
      number: number.text, size: Number.parseFloat(number.style["font-size"]), color: number.style.color, unit: unit?.text }
  })
}

bandTest("guidance, speed and limit are on the screen before any picture", ({ page, guide, ...own }) => {
  assert.deepEqual(texts(page), ["CHỜ LỆNH TỪ IPHONE…", "20:07"])
  const id = own.say("nav.update", navigation({
    scene: "no-map", maneuver: "right", distanceM: 350, street: "Trần Phú",
    hud: { speed: 34, limit: 50, trip: "7 phút · 2,4 km" }
  }))
  assert.equal(own.acknowledged(id), 1)
  assert.deepEqual(texts(page),
    ["ĐANG TẢI BẢN ĐỒ…", "350 m", "Trần Phú", "7 phút · 2,4 km", "50", "34", "km/h", "20:07"])
  assert.equal(find(page, "nav-arrow")[0].source, "/common/maneuver-right.png")
  assert.deepEqual([find(page, "nav-marker"), find(page, "nav-destination")], [[], []],
    "without a picture there is no place to mark")
})

bandTest("a picture appears under guidance that goes on", own => {
  const { page } = own
  own.guide({ maneuver: "right", distanceM: 350, street: "Trần Phú" }, { speed: 34, limit: 50 })
  own.say("render.prepare", prepare({ preview: preview() }))
  own.guide({ maneuver: "right", distanceM: 340, street: "Trần Phú" }, { speed: 35, limit: 50 })
  assert.deepEqual(texts(page), ["ĐANG TẢI BẢN ĐỒ…", "340 m", "Trần Phú", "50", "35", "km/h", "20:07"])
  own.say("render.cancel", { runId: RUN, sceneId: SCENE })
  own.showMap()
  own.guide({ scene: SCENE, seq: 1, maneuver: "right", distanceM: 330, street: "Trần Phú" }, { speed: 36, limit: 50 })
  assert.deepEqual(texts(page), ["330 m", "Trần Phú", "© Vietmap", "50", "36", "km/h", "20:07"])
  assert.equal(find(page, "nav-marker").length, 1)
})

bandTest("both signs are large, stay beside the route and inside the rounded screen", ({ page, ...own }) => {
  for (const size of [undefined, 64]) for (const [limit, speed] of [[50, 34], [120, 118], [5, 0]]) {
    own.guide({}, { limit, speed, ...(size && { size }) })
    const [first, second] = signs(page), expected = size || 80
    for (const sign of [first, second]) {
      assert.deepEqual([sign.width, sign.height, sign.radius], [expected, expected, expected / 2], "a sign is a circle")
      assert.ok(sign.left + sign.width <= ROUTE.left, "a sign must not cover the route")
      const middle = [sign.left + sign.width / 2, sign.top + sign.height / 2]
      for (let angle = 0; angle < 360; angle += 5) {
        const at = angle * Math.PI / 180
        assert.ok(insideCapsule(middle[0] + Math.cos(at) * sign.width / 2, middle[1] + Math.sin(at) * sign.width / 2, 5),
          `a sign of ${expected} px is cut off at ${angle}°`)
      }
      // Bold digits are about 0.6 em wide and 0.72 em high; with the unit below they sit higher.
      const width = sign.number.length * 0.6 * sign.size, height = 0.72 * sign.size
      assert.ok(Math.hypot(width / 2, height / 2) <= sign.inner / 2, `${sign.number} does not fit into ${sign.inner} px`)
    }
    assert.ok(second.top >= first.top + first.height + 2, "the signs must not touch")
    assert.ok(second.top + second.height <= 330, "the signs must stay above the position marker")
    assert.deepEqual([first.number, second.number, first.unit, second.unit], [`${limit}`, `${speed}`, undefined, "km/h"])
  }
  own.guide({}, { limit: 50, speed: 34 })
  for (const sign of signs(page)) assert.ok(sign.size >= 40, "two digits must be readable at a glance")
})

bandTest("a sign alone takes the first place, and none is shown without its value", ({ page, ...own }) => {
  own.guide({}, { limit: 50, speed: 34 })
  const [first] = signs(page)
  own.guide({}, { speed: 34 })
  assert.deepEqual(signs(page).map(sign => [sign.number, sign.left, sign.top]), [["34", first.left, first.top]])
  own.guide({}, { limit: 50 })
  assert.deepEqual(signs(page).map(sign => [sign.number, sign.left, sign.top]), [["50", first.left, first.top]])
  own.guide({}, {})
  assert.deepEqual(signs(page), [])
})

bandTest("only an exceeded limit turns the speed red, and only a road's own limit has a red ring", ({ page, ...own }) => {
  const RED = "#d8232a"
  own.guide({}, { limit: 50, speed: 53 })
  const calm = signs(page)
  assert.ok(calm[1].face !== RED && calm[0].ring !== RED, "nothing is red below the warning")
  assert.deepEqual([calm[0].face, calm[0].color, calm[1].color], ["#ffffff", "#111111", "#ffffff"])
  own.guide({}, { limit: 50, speed: 56, over: true })
  assert.deepEqual([signs(page)[1].face, signs(page)[1].color], [RED, "#ffffff"])
  own.guide({}, { limit: 50, speed: 49, road: true })
  assert.deepEqual([signs(page)[0].ring, signs(page)[1].face], [RED, calm[1].face])
})

bandTest("an unknown or outdated speed shows no number", ({ page, ...own }) => {
  own.guide({}, { limit: 50, speed: -1 })
  assert.equal(signs(page)[1].number, "--")
  own.guide({}, { limit: 50, speed: 56, over: true })
  own.pass(7)
  assert.equal(signs(page)[1].number, "56")
  own.pass(3)
  const [limit, speed] = signs(page)
  assert.deepEqual([limit.number, speed.number], ["50", "--"])
  assert.notEqual(speed.face, "#d8232a", "an outdated speed cannot be too high")
  own.guide({}, { limit: 50, speed: 41 })
  assert.equal(signs(page)[1].number, "41")
})

bandTest("each part of the phone's display data is checked on its own", ({ page, ...own }) => {
  const nonsense = [null, "50", 50.5, -2, 1000, [], {}, true]
  for (const value of nonsense) {
    const id = own.guide({ distanceM: 120 }, { speed: value, limit: 50, size: value, trip: value, notice: value, buzz: value })
    assert.equal(own.acknowledged(id), 1)
    assert.deepEqual(signs(page).map(sign => [sign.number, sign.width]), [["50", 80]], JSON.stringify(value))
    own.guide({ distanceM: 110 }, { speed: 34, limit: value })
    assert.deepEqual(signs(page).map(sign => sign.number), ["34"], JSON.stringify(value))
  }
  own.guide({}, { limit: 0, trip: "x".repeat(49), notice: { text: "" }, buzz: { id: 1, pattern: "slslsls" } })
  own.pass(9)
  assert.deepEqual([signs(page), texts(page).includes("x".repeat(49)), own.device.buzzes], [[], false, []])
  for (const hud of [null, "on", 5, [1]]) {
    const id = own.guide({ distanceM: 100, street: "Không đổi" }, hud)
    assert.equal(own.acknowledged(id), 1)
  }
  assert.ok(!texts(page).includes("Không đổi"), "guidance without a picture needs display data")
})

bandTest("the Band vibrates in the phone's pattern, once for each warning", ({ page, device, ...own }) => {
  own.guide({}, { buzz: { id: 7, pattern: "ls" } })
  assert.deepEqual(device.buzzes, ["long"], "the second one must wait for the first one")
  own.pass(5)
  assert.deepEqual(device.buzzes, ["long", "short"])
  own.guide({}, { buzz: { id: 7, pattern: "ls" } })
  own.pass(5)
  assert.equal(device.buzzes.length, 2, "a repeated warning is the same warning")
  own.guide({}, { buzz: { id: 8, pattern: "ll" } })
  own.pass(5)
  assert.deepEqual(device.buzzes.slice(2), ["long", "long"])
  // The settings let the user feel a warning without a route.
  const id = own.say("nav.status", { status: "test", buzz: { id: 9, pattern: "s" } })
  assert.deepEqual([device.buzzes.slice(4), own.acknowledged(id)], [["short"], 1])
  own.guide({}, { buzz: { id: 10, pattern: "lll" } })
  page.onDestroy()
  own.pass(10)
  assert.equal(device.buzzes.length, 6, "a closed page is silent")
})

bandTest("the screen stays on from the start of the page and for as long as the phone guides", own => {
  const { page, device } = own
  assert.deepEqual(device.screen, [true], "a Band turns its screen off after 5 s, before the first picture arrives")
  page.onShow()
  assert.deepEqual(device.screen, [true, true], "the Band may not have listened before the page was on the screen")
  for (let minute = 0; minute < 30; minute += 1) { own.pass(60); own.guide({}, {}) }
  assert.ok(device.screen.every(on => on))
  assert.ok(device.screen.length >= 25 && device.screen.length <= 40, "asked again now and then, in case the Band forgot")
  own.pass(299)
  assert.ok(device.screen.every(on => on))
  own.pass(2)
  assert.equal(device.screen.at(-1), false, "after five minutes without the phone the Band may sleep")
  const asked = device.screen.length
  own.pass(600)
  assert.equal(device.screen.length, asked, "nothing more is asked for")
  own.guide({}, {})
  assert.equal(device.screen.at(-1), true)
  own.guide({}, { screen: "auto" })
  assert.equal(device.screen.at(-1), false, "the phone's switch")
  own.guide({}, { screen: "on" })
  assert.equal(device.screen.at(-1), true)
  page.onHide()
  assert.equal(device.screen.at(-1), false, "another app must not inherit a lit screen")
  page.onShow()
  assert.equal(device.screen.at(-1), true)
  page.onDestroy()
  assert.equal(device.screen.at(-1), false)
})

bandTest("the phone hears at once that the page was left, and that it is back", own => {
  const acknowledge = () => own.connection.onmessage({ data: { v: 1, id: own.hellos().at(-1).id, src: "ios", type: "ack" } })
  const said = () => own.hellos().map(message => message.body.hidden === true)
  own.page.onShow()
  acknowledge()
  assert.deepEqual(said(), [false], "the first showing is no news")
  own.page.onHide()
  assert.deepEqual(said(), [false, true])
  own.pass(3)
  assert.deepEqual(said(), [false, true, true], "said again until the phone acknowledges it")
  acknowledge()
  own.pass(9)
  assert.equal(own.hellos().length, 3)
  own.page.onShow()
  assert.deepEqual(said().slice(3), [false])
})

bandTest("a page that nobody connects to lets the Band sleep", own => {
  own.pass(119)
  assert.ok(own.device.screen.every(on => on))
  own.pass(2)
  assert.equal(own.device.screen.at(-1), false)
}, { connected: false })

bandTest("arrival and an ended guidance give the screen back soon", own => {
  for (const end of [
    () => own.guide({ maneuver: "arrive", distanceM: 0, status: "arrived" }, {}),
    () => own.say("nav.stop", {})
  ]) {
    own.guide({}, {})
    assert.equal(own.device.screen.at(-1), true)
    end()
    own.pass(8)
    assert.equal(own.device.screen.at(-1), true, "the rider must be able to read it")
    own.pass(25)
    assert.equal(own.device.screen.at(-1), false)
  }
})

bandTest("an ended guidance takes the old map, signs and warnings off the screen", own => {
  const { page } = own
  own.showMap()
  own.guide({ scene: SCENE, seq: 1 }, { limit: 50, speed: 56, over: true, notice: { text: "Camera 300 m" } })
  const id = own.say("nav.stop", {})
  assert.deepEqual([own.acknowledged(id), texts(page)], [1, ["ĐÃ DỪNG DẪN ĐƯỜNG", "20:07"]])
  const cover = find(page, "cover")[0]
  assert.deepEqual([cover.box, /^#[0-9a-f]{6}$/.test(cover.style["background-color"])],
    [{ left: 0, top: 0, width: 192, height: 490 }, true], "nothing may shine through")
  own.say("nav.status", { status: "locating" })
  assert.deepEqual(texts(page), ["ĐANG ĐỊNH VỊ…", "20:07"])
  own.guide({ distanceM: 90, street: "Lê Lợi" }, { limit: 60, speed: 12 })
  assert.deepEqual(texts(page), ["ĐANG TẢI BẢN ĐỒ…", "90 m", "Lê Lợi", "60", "12", "km/h", "20:07"])
  assert.deepEqual(old(page), [], "the picture belongs to another ride")
})

// What is left of a picture on the screen.
function old(page) {
  return screen(page).filter(element => ["map", "stream-cell", "nav-marker", "nav-destination"].includes(element.name)).map(element => element.name)
}

bandTest("the picture of an earlier ride never comes back, however that ride ended", own => {
  const { page, connection } = own
  const arrive = seq => own.guide({ scene: `ride-${ride}`, seq, maneuver: "arrive", distanceM: 0, status: "arrived" }, { limit: 50, speed: 0 })
  const ends = {
    "a stop": () => own.say("nav.stop", {}),
    "a lost phone": () => { connection.onclose({ code: 1000 }); connection.onopen({}) },
    "an arrival": () => { arrive(2); arrive(3) }
  }
  const starts = {
    "guidance": scene => own.guide({ scene: `nav-${scene}` }, { limit: 50, speed: 3 }),
    "a picture on its way": scene => own.say("render.prepare", prepare({ sceneId: `next-${scene}`, preview: preview() }))
  }
  let ride = 0
  for (const [ended, end] of Object.entries(ends)) for (const [begun, start] of Object.entries(starts)) {
    ride += 1
    own.showMap(`ride-${ride}`)
    own.guide({ scene: `ride-${ride}`, seq: 1, destinationMode: "visible", destinationX: 96, destinationY: 120 }, { limit: 50, speed: 30 })
    assert.deepEqual(old(page), ["map", "nav-destination", "nav-marker"])
    end()
    if (ended === "an arrival") assert.deepEqual([old(page), texts(page)[0]], [["map", "nav-marker"], "Đã đến"])
    else assert.equal(find(page, "cover").length, 1)
    start(ride)
    assert.deepEqual([old(page), texts(page)[0]], [[], "ĐANG TẢI BẢN ĐỒ…"], `after ${ended}, begun by ${begun}`)
    if (begun !== "guidance") own.say("render.cancel", { runId: RUN, sceneId: `next-${ride}` })
  }
  own.showMap("last")
  own.guide({ scene: "last", seq: 1 }, {})
  assert.deepEqual(old(page), ["map", "nav-marker"], "the ride's own picture is shown as before")
})

bandTest("a ride that ended without a word to the Band leaves no picture either", own => {
  const { page, connection } = own
  // An automatic test shows no ride and sends no stop. The Band may also miss that the link was lost.
  const ends = { "an automatic test": null, "a lost link": { limit: 50, speed: 30 } }
  const starts = {
    "guidance": scene => own.guide({ scene: `nav-${scene}`, street: "Lê Lợi" }, { limit: 50, speed: 3 }),
    "the first status": () => own.say("nav.status", { status: "locating" })
  }
  let ride = 0
  for (const [ended, hud] of Object.entries(ends)) for (const [begun, start] of Object.entries(starts)) {
    ride += 1
    own.showMap(`ride-${ride}`)
    own.guide({ scene: `ride-${ride}`, seq: 1, street: "Hai Bà Trưng" }, hud)
    assert.deepEqual(old(page), ["map", "nav-marker"])
    connection.onopen({})
    start(ride)
    assert.deepEqual([find(page, "cover").length ? [] : old(page), texts(page)[0]],
      [[], begun === "guidance" ? "ĐANG TẢI BẢN ĐỒ…" : "ĐANG ĐỊNH VỊ…"], `after ${ended}, begun by ${begun}`)
    assert.equal(texts(page).includes("Hai Bà Trưng"), false)
    own.guide({ scene: `nav-${ride}`, seq: 900 + ride, street: "Lê Lợi" }, { limit: 50, speed: 3 })
    assert.deepEqual([old(page), texts(page).includes("Lê Lợi")], [[], true])
  }
})

bandTest("the first picture of a ride stays when an earlier word about the ride comes late", own => {
  own.say("nav.status", { status: "locating" })
  own.guide({ scene: "nav-one", seq: 1 }, { limit: 50, speed: 3 })
  own.showMap()
  own.guide({ scene: "nav-one", seq: 2 }, { limit: 50, speed: 4 })
  assert.ok(old(own.page).includes("map"))
  own.guide({ scene: SCENE, seq: 3 }, { limit: 50, speed: 5 })
  assert.deepEqual(old(own.page), ["map", "nav-marker"])
})

for (const breaks of ["a lost link", "a repeated transfer"]) {
  bandTest(`after ${breaks} a streamed map does not fall back to where it began`, own => {
    const { page, connection, sent } = own
    own.showMap()
    own.say("map.stream.open", { version: 1, scene: SCENE, epoch: "e1" })
    const data = Buffer.from(CELL).toString("base64")
    for (let seq = 1; seq <= 6; seq += 1) {
      own.say("map.stream.view", { epoch: "e1", seq, x: 0, y: seq * 100 })
      for (const cell of sent.filter(message => message.topic === "map.stream.state").at(-1).body.missing) {
        own.say("map.cell.begin", { epoch: "e1", cell, bytes: CELL.length, sha256: createHash("sha256").update(CELL).digest("hex") })
        own.say("map.cell.chunk", { epoch: "e1", cell, offset: 0, data })
        own.say("map.cell.end", { epoch: "e1", cell })
        for (const image of page.streamImages.slice()) page.streamImageComplete(image.key, image.uri, image.token)
      }
    }
    own.guide({ scene: SCENE, seq: 1 }, { limit: 50, speed: 30 })
    const base = () => find(page, "map").map(element => element.style.opacity)
    assert.deepEqual([page.streamVisible, base()], [true, ["0"]], "600 px further than the picture under the pieces")
    if (breaks === "a lost link") { connection.onclose({ code: 1006 }); connection.onopen({}) }
    else {
      own.say("render.prepare", prepare({ sceneId: "scene-next", preview: preview() }))
      own.say("render.reset", { runId: RUN, sceneId: "scene-next" })
    }
    own.guide({ scene: SCENE, seq: 2 }, { limit: 50, speed: 30 })
    assert.deepEqual([base(), texts(page)[0]], [[], "ĐANG TẢI BẢN ĐỒ…"])
    own.showMap("scene-new")
    assert.deepEqual(base(), ["1"], "the next picture is taken as before")
  })
}

bandTest("after an arrival the next ride says at once what it waits for", own => {
  own.showMap()
  own.guide({ scene: SCENE, seq: 1, status: "arrived", maneuver: "arrive" }, { limit: 50, speed: 4 })
  own.say("nav.status", { status: "test", buzz: { id: 1, pattern: "ll" } })
  assert.equal(texts(own.page)[0], "Đã đến", "a trial of the vibration changes nothing")
  own.say("nav.status", { status: "locating" })
  assert.deepEqual(texts(own.page), ["ĐANG ĐỊNH VỊ…", "20:07"])
  own.guide({ scene: "nav-next", distanceM: 90 }, {})
  assert.deepEqual([old(own.page), texts(own.page)], [[], ["ĐANG TẢI BẢN ĐỒ…", "90 m", "Road", "20:07"]])
  own.say("nav.status", { status: "gpsLow" })
  assert.equal(texts(own.page)[1], "90 m", "guidance goes on when only the reason changes")
})

for (const late of [false, true]) {
  bandTest(`a picture that is ready only after the stop${late ? " and the next start" : ""} stays out of the next ride`, own => {
    const { page, file } = own
    own.say("render.prepare", prepare({ preview: preview() }))
    own.say("map.asset.begin", begin())
    own.say("map.asset.chunk", { asset: ASSET, run: RUN, scene: SCENE, offset: 0, data: Buffer.from(BYTES).toString("base64") })
    own.say("map.asset.end", { asset: ASSET, run: RUN, scene: SCENE })
    const { token } = page.pendingPublication
    own.say("nav.stop", {})
    if (!late) page.mapComplete(token)
    assert.deepEqual(texts(page), ["ĐÃ DỪNG DẪN ĐƯỜNG", "20:07"])
    own.guide({ scene: "nav-next", distanceM: 90 }, {})
    if (late) page.mapComplete(token)
    assert.deepEqual([old(page), texts(page)], [[], ["ĐANG TẢI BẢN ĐỒ…", "90 m", "Road", "20:07"]])
    assert.equal(file.storage.size, 0, "its file is gone")
    own.showMap("next")
    assert.deepEqual(old(page), ["map", "nav-destination", "nav-marker"], "the next picture is taken as before")
  })
}

bandTest("a lost phone leaves no guidance behind", own => {
  const { page } = own
  own.showMap()
  own.guide({ scene: SCENE, seq: 1, street: "Lê Lợi" }, { limit: 50, speed: 30 })
  own.connection.onclose({ code: 1000 })
  own.connection.onopen({})
  assert.deepEqual(texts(page), ["CHỜ LỆNH TỪ IPHONE…", "20:07"])
  own.guide({ scene: SCENE, seq: 2, street: "Lê Lợi" }, { limit: 50, speed: 31 })
  assert.ok(texts(page).includes("Lê Lợi") && find(page, "map-frame").length === 1, "the same picture goes on")
})

bandTest("the text view needs no picture and shows everything larger", own => {
  const { page } = own
  const content = [{ maneuver: "left", distanceM: 350, street: "Nguyễn Thị Minh Khai" }, { limit: 50, speed: 34, trip: "7 phút · 2,4 km" }]
  own.guide(content[0], content[1])
  const small = Object.fromEntries(screen(page).filter(element => element.text).map(element => [element.text, Number.parseFloat(element.style["font-size"])]))
  own.guide(content[0], { ...content[1], view: "text" })
  assert.deepEqual(texts(page), ["350 m", "Nguyễn Thị Minh Khai", "7 phút · 2,4 km", "50", "34", "km/h", "20:07"])
  for (const element of screen(page).filter(element => element.text && element.text !== "20:07")) {
    assert.ok(Number.parseFloat(element.style["font-size"]) > small[element.text], `${element.text} is not larger`)
  }
  const [limit, speed] = signs(page)
  assert.ok(limit.width >= 84 && speed.width >= 84 && limit.top === speed.top && speed.left >= limit.left + limit.width + 4)
  for (const sign of [limit, speed]) for (const x of [sign.left, sign.left + sign.width]) assert.ok(insideCapsule(x, sign.top + sign.height / 2, 5))
  const arrow = find(page, "big-arrow")[0]
  assert.equal(arrow.source, "/common/maneuver-left.png")
  assert.ok(arrow.box.top >= limit.top + limit.height && arrow.box.height > 56)
  own.showMap()
  own.guide({ scene: SCENE, seq: 1 }, { view: "text" })
  const order = screen(page).map(element => element.name)
  assert.ok(order.indexOf("text-page") > order.indexOf("nav-marker"), "a leftover picture lies under the text view")
  own.guide({ scene: SCENE, seq: 2 }, { view: "map" })
  assert.deepEqual([find(page, "text-page"), find(page, "panel").length], [[], 1])
})

bandTest("the display for later stages: riding without a route, a notice, larger text, another colour", own => {
  const { page } = own
  own.guide({ distanceM: 0, street: "Trần Phú" }, { free: true, limit: 50, speed: 34, notice: { text: "Camera 300 m", warn: true } })
  assert.deepEqual([find(page, "nav-arrow"), find(page, "nav-distance")], [[], []])
  assert.deepEqual(texts(page), ["ĐANG TẢI BẢN ĐỒ…", "Trần Phú", "50", "34", "km/h", "Camera 300 m", "20:07"])
  const notice = find(page, "notice")[0], second = signs(page)[1]
  assert.ok(notice.box.top >= second.top + second.height + 2 && notice.box.top + notice.box.height <= 330)
  const warned = notice.style["border-color"]
  own.guide({}, { limit: 50, speed: 34, notice: { text: "Sắp tới 40" } })
  assert.notEqual(find(page, "notice")[0].style["border-color"], warned)
  const sizeOf = name => Number.parseFloat(find(page, name)[0].style["font-size"])
  own.guide({ street: "Trần Phú" }, { trip: "7 phút" })
  const normal = [sizeOf("nav-distance"), sizeOf("nav-street")]
  own.guide({ street: "Trần Phú" }, { trip: "7 phút", large: true, color: "#ffd166" })
  assert.ok(sizeOf("nav-distance") > normal[0] && sizeOf("nav-street") > normal[1])
  assert.deepEqual([find(page, "nav-distance")[0].style.color, find(page, "nav-street")[0].style.color], ["#ffd166", "#ffd166"])
  own.guide({}, { color: "red;opacity:0" })
  assert.deepEqual([find(page, "nav-distance")[0].style.color, sizeOf("nav-distance")], ["#ffffff", normal[0]])
})

bandTest("the turn panel leaves the position marker free and fits the rounded end of the screen", own => {
  const { page } = own
  own.showMap()
  const trip = "1 giờ 05 phút · 32,4 km"
  own.guide({ scene: SCENE, seq: 1, distanceM: 1250, street: "Đường Nguyễn Huệ" }, { trip })
  const box = name => find(page, name)[0].box
  const marker = box("nav-marker"), panel = box("panel")
  assert.ok(panel.top >= marker.top + marker.height, "the panel covers the position marker")
  assert.equal(panel.top + panel.height, 490)
  assert.match(find(page, "panel")[0].style["background-color"], /^#[0-9a-f]{6}$/, "the panel must be opaque")
  // The arrow itself is 38 px high in the middle of its 56 px picture.
  assert.ok(box("nav-arrow").left + box("nav-arrow").width <= box("nav-distance").left)
  assert.ok(box("nav-arrow").top + 9 >= panel.top + 4 && box("nav-arrow").top + 47 <= box("nav-street").top + 2)
  // Fonts leave more or less room above their letters. These are the outermost edges of a line with
  // accents and descenders, in letter sizes below the top of its box, in Roboto and in MiSans.
  const names = ["A", "Lê Lợi", "Đường Nguyễn Huệ", "Trần Quý Cáp", "Đường Nguyễn Thị Minh Khai", "Đường Cao tốc Hà Nội - Hải Phòng"]
  for (const street of names) for (const large of [false, true]) for (const [above, below] of [[0.1, 1.14], [0.22, 1.27]]) {
    own.guide({ scene: SCENE, seq: page.navSequence + 1, distanceM: 1250, street }, { trip, large })
    const ink = name => {
      const size = Number.parseFloat(find(page, name)[0].style["font-size"])
      // A distance has neither accents nor descenders.
      return name === "nav-distance" ? [box(name).top + (above + 0.1) * size, box(name).top + (below - 0.2) * size] :
        [box(name).top + above * size, box(name).top + below * size]
    }
    const rows = ["nav-distance", "nav-street", "nav-trip", "attribution"]
    rows.forEach((name, row) => {
      if (row) assert.ok(ink(rows[row - 1])[1] <= ink(name)[0] + 0.5, `${rows[row - 1]} runs into ${name}`)
      // The middle of the box is the middle of the screen, and a letter takes 0.6 of its size at most on average.
      const { left, width } = box(name), { text, style } = find(page, name)[0]
      const half = name === "nav-distance" ? width / 2 : Math.min(width, 0.6 * Number.parseFloat(style["font-size"]) * text.length) / 2
      for (const x of [left + width / 2 - half, left + width / 2 + half])
        assert.ok(insideCapsule(x, ink(name)[1], 3), `${name} of ${street} is cut off by the rounded end`)
    })
  }
  // Five bold characters, the colon narrow, in the middle of a tab that hangs from the upper edge.
  const clock = box("clock"), time = box("clock-text"), size = Number.parseFloat(find(page, "clock-text")[0].style["font-size"])
  const half = 1.4 * size, middle = time.left + time.width / 2
  assert.deepEqual([middle, clock.left + clock.width / 2], [96, 96])
  for (const x of [middle - half, middle + half]) assert.ok(insideCapsule(x, time.top + 0.2 * size, 6), "the clock is cut off")
  assert.ok(time.top + 1.1 * size <= clock.top + clock.height && half * 2 <= clock.width - 10)
  own.guide({ scene: SCENE, seq: 2 }, { limit: 50, speed: 34 })
  assert.ok(signs(page).every(sign => sign.top >= clock.top + clock.height))
})

bandTest("a long street name gets smaller letters instead of losing its end", own => {
  const sizes = ["Lê Lợi", "Nguyễn Văn Linh", "Nguyễn Thị Minh Khai"].map(street => {
    own.guide({ street }, {})
    return Number.parseFloat(find(own.page, "nav-street")[0].style["font-size"])
  })
  assert.ok(sizes[0] > sizes[1] && sizes[1] > sizes[2] && sizes[2] >= 13, `${sizes}`)
  // The provider writes "Đường" before most names. Before a proper name it is the first to go, but "30 Tháng 4"
  // alone would be a date. Dots say that something is missing.
  for (const [street, expected] of [
    ["Đường A", "Đường A"], ["Đường Lê Hồng Phong", "Lê Hồng Phong"], ["Đường Nguyễn Thị Minh Khai", "Nguyễn Thị Minh Khai"],
    ["Đường 30 Tháng 4", "Đường 30 Tháng 4"], ["Đường nội bộ", "Đường nội bộ"], ["Đường tránh Quốc lộ 1A", "tránh Quốc lộ 1A"],
    ["Đường Nam Kỳ Khởi Nghĩa", "Nam Kỳ Khởi Nghĩa"], ["Đường Vành đai 3 - Trên cao", "Vành đai 3 - Trên…"], ["Đường Cao tốc Hà Nội - Hải Phòng", "Cao tốc Hà Nội…"], ["", ""]
  ]) {
    own.guide({ street }, {})
    const shown = find(own.page, "nav-street")[0]
    assert.equal(shown.text || "", expected)
    // Bold letters of street names are on average 0.55 em wide.
    assert.ok(expected.length * 0.55 * Number.parseFloat(shown.style["font-size"]) <= shown.box.width, `${expected} does not fit`)
  }
  // The text view has two lines, which break between words.
  for (const [street, expected] of [
    ["Đường Trần Phú", "Đường Trần Phú"], ["Đường Nguyễn Thị Minh Khai", "Nguyễn Thị Minh Khai"],
    ["Đường 30 Tháng 4", "Đường 30 Tháng 4"], ["Đường tránh Quốc lộ 1A", "Đường tránh Quốc lộ 1A"],
    ["Đường Cao tốc Hà Nội - Hải Phòng", "Cao tốc Hà Nội - Hải Phòng"],
    ["Hẻm 120 Đường Nguyễn Thiện Thuật", "Hẻm 120 Đường Nguyễn Thiện…"]
  ]) {
    own.guide({ street }, { view: "text" })
    const shown = find(own.page, "big-street")[0], room = shown.box.width / (0.62 * Number.parseFloat(shown.style["font-size"]))
    assert.equal(shown.text, expected)
    const lines = expected.split(" ").reduce(([last, ...done], word) =>
      last && last.length + 1 + word.length > room ? [word, last, ...done] : [`${last} ${word}`.trim(), ...done], [""])
    assert.ok(lines.length <= 2, `${lines.reverse().join(" / ")} needs a third line`)
  }
})

bandTest("nothing covers the arrow to a destination outside the map", own => {
  const { page } = own
  own.showMap()
  const corners = [-12, 12].flatMap(dx => [-12, 12].map(dy => [dx, dy]))
  for (let angle = 0; angle < 360; angle += 5) {
    // The phone names the last place on the way to the destination that has room for the whole arrow,
    // in the round ends with 12 px to spare.
    const place = reach => [96 + reach * Math.sin(angle * Math.PI / 180), 353 - reach * Math.cos(angle * Math.PI / 180)].map(Math.round)
    const hasRoom = ([x, y]) => corners.every(([dx, dy]) => insideCapsule(x + dx, y + dy, y + dy < 96 || y + dy > 393 ? 12.5 : 0))
    let reach = 40
    while (hasRoom(place(reach + 1))) reach += 1
    const [x, y] = place(reach)
    own.guide({ scene: SCENE, seq: angle + 1, destinationMode: "edge", destinationX: x, destinationY: y }, { limit: 50, speed: 34 })
    const arrow = find(page, "nav-destination")[0]
    assert.equal(arrow.source, `/common/destination-edge-${Math.round(angle / 45) % 8}.png`, `the arrow for ${angle}° points elsewhere`)
    for (const element of screen(page).filter(element => ["clock", "sign", "panel", "nav-marker"].includes(element.name))) {
      const apart = arrow.box.left >= element.box.left + element.box.width || arrow.box.left + arrow.box.width <= element.box.left ||
        arrow.box.top >= element.box.top + element.box.height || arrow.box.top + arrow.box.height <= element.box.top
      assert.ok(apart, `the ${element.name} covers the arrow for ${angle}°`)
    }
    assert.ok(corners.every(([dx, dy]) => insideCapsule(arrow.box.left + 12 + dx, arrow.box.top + 12 + dy, 0)), `the arrow for ${angle}° is cut off`)
  }
})

bandTest("the phone's present trouble replaces the trip line", own => {
  const { page } = own
  const labels = { gpsLow: "GPS yếu", limitedMap: "Thiếu bản đồ", rerouting: "Đang tìm lại đường" }
  for (const [status, label] of Object.entries(labels)) {
    own.guide({ status }, { trip: "7 phút" })
    assert.deepEqual(find(page, "nav-trip").map(element => element.text), [label])
    own.guide({}, { trip: "7 phút" })
    assert.deepEqual(find(page, "nav-trip").map(element => element.text), ["7 phút"])
  }
  own.guide({ status: "arrived", maneuver: "arrive", distanceM: 12, street: "Chợ Đầm" }, {})
  assert.deepEqual([find(page, "nav-distance")[0].text, find(page, "nav-trip")[0].text], ["Đã đến", "Đã đến nơi"])
})

bandTest("the clock is the Band's own", own => {
  const { page } = own
  assert.equal(find(page, "clock-text")[0].text, "20:07")
  own.pass(60)
  assert.equal(find(page, "clock-text")[0].text, "20:08")
  own.pass(3 * 3600 + 52 * 60)
  assert.equal(find(page, "clock-text")[0].text, "00:00")
})

bandTest("the page tells the phone what it can do until the phone has answered", own => {
  const { page } = own
  own.pass(1)
  const [first] = own.hellos()
  assert.deepEqual([first.body.hud, first.body.build, typeof first.body.page], [1, 40, "string"])
  assert.match(first.body.page, /^[a-z0-9]{1,16}$/)
  own.pass(7)
  assert.ok(own.hellos().length >= 2, "a lost announcement is repeated")
  own.connection.onmessage({ data: { v: 1, id: own.hellos().at(-1).id, src: "ios", type: "ack" } })
  const known = own.hellos().length
  own.pass(30)
  assert.equal(own.hellos().length, known)

  own.say("nav.status", { status: "locating", hello: true })
  assert.equal(own.hellos().length, known + 1, "a phone that has just started asks")
  own.connection.onmessage({ data: { v: 1, id: own.hellos().at(-1).id, src: "ios", type: "ack" } })
  own.connection.onclose({ code: 1000 })
  own.connection.onopen({})
  own.pass(1)
  assert.ok(own.hellos().length > known + 1, "another connection may be another phone app")
  assert.equal(new Set(own.hellos().map(message => message.body.page)).size, 1, "it is still the same page")
  assert.equal(page.connected, true)
})

bandTest("a phone that never answers is not asked for ever", own => {
  own.pass(600)
  assert.ok(own.hellos().length <= 6)
})

test("another start of the page is told apart from the same page", async () => {
  const pages = []
  for (let start = 0; start < 2; start += 1) {
    const own = await band()
    own.pass(start)
    pages.push(own)
    own.close()
  }
  assert.ok(pages.every(own => own.page.pageID))
  const first = await loadPage({ send() {} }, memoryFile(), class extends Date { static now() { return 1000 } })
  const second = await loadPage({ send() {} }, memoryFile(), class extends Date { static now() { return 2000 } })
  assert.notEqual(first.pageID, second.pageID)
  first.onDestroy(); second.onDestroy()
})

bandTest("an update for no picture must be newer than the last one", own => {
  const { page } = own
  own.say("nav.update", navigation({ scene: "no-map", seq: 5, distanceM: 200, hud: {} }))
  own.say("nav.update", navigation({ scene: "no-map", seq: 4, distanceM: 300, hud: {} }))
  assert.equal(find(page, "nav-distance")[0].text, "200 m")
  own.say("nav.update", navigation({ scene: "other", seq: 0, distanceM: 400, hud: {} }))
  assert.equal(find(page, "nav-distance")[0].text, "400 m")
})

bandTest("guidance for the picture before last does not move the marks of the present one", own => {
  const { page } = own
  own.showMap("scene-b")
  own.guide({ scene: "scene-b", seq: 1, destinationMode: "visible", destinationX: 96, destinationY: 120 }, {})
  const marks = find(page, "nav-destination")[0].style
  own.guide({ scene: "scene-a", seq: 90, distanceM: 77, destinationMode: "visible", destinationX: 60, destinationY: 200 }, {})
  assert.equal(find(page, "nav-distance")[0].text, "77 m")
  assert.deepEqual(find(page, "nav-destination")[0].style, marks)
})

bandTest("iPhone build 48, which sends no display data, still gets its map and guidance", own => {
  const { page } = own
  own.say("nav.update", navigation({ distanceM: 60 }))
  assert.deepEqual(texts(page), ["CHỜ LỆNH TỪ IPHONE…", "20:07"], "it cannot guide without a picture")
  own.say("render.prepare", prepare({ preview: preview() }))
  assert.deepEqual(texts(page), ["ĐANG TẢI BẢN ĐỒ…", "88 m", "Chu Huy Man", "20:07"])
  own.say("render.cancel", { runId: RUN, sceneId: SCENE })
  assert.deepEqual(texts(page), ["CHỜ LỆNH TỪ IPHONE…", "20:07"])
  own.showMap()
  own.say("nav.update", navigation({ seq: 1, distanceM: 60, street: "Lê Lợi" }))
  assert.deepEqual(texts(page), ["60 m", "Lê Lợi", "© Vietmap", "20:07"])
  own.pass(200)
  assert.equal(own.device.screen.at(-1), true)
})

bandTest("a package without the two new functions shows the same and never fails", own => {
  own.guide({}, { speed: 60, limit: 50, over: true, buzz: { id: 1, pattern: "ll" } })
  own.pass(400)
  own.page.onHide(); own.page.onShow()
  own.guide({}, { speed: 60, limit: 50, over: true })
  assert.deepEqual(signs(own.page).map(sign => sign.number), ["50", "60"])
}, () => ({ device: { brightness: null, vibrator: null } }))

bandTest("a Band that refuses the two new functions still guides", own => {
  own.guide({}, { speed: 60, limit: 50, over: true, buzz: { id: 1, pattern: "ll" } })
  own.pass(3)
  assert.deepEqual(signs(own.page).map(sign => sign.number), ["50", "60"])
}, () => {
  const refuse = () => { throw new Error("refused") }
  return { device: { brightness: { setKeepScreenOn: refuse }, vibrator: { vibrate: refuse } } }
})

bandTest("the page owns one steady timer and drops it when it closes", own => {
  own.pass(1)
  own.connection.onmessage({ data: { v: 1, id: own.hellos().at(-1).id, src: "ios", type: "ack" } })
  own.pass(BEAT / 1000 * 5)
  assert.equal(own.timers(), 1)
  own.page.onDestroy()
  assert.equal(own.timers(), 0)
})

test("the exact display message that the iPhone sends is understood", async () => {
  const example = (await readFile(new URL("./fixtures/hud-update.json", import.meta.url), "utf8")).trim()
  const swift = new URL("../../../packages/BlueBandKit/Tests/BlueBandMapCoreTests/BandHUDTests.swift", import.meta.url)
  assert.ok((await readFile(swift, "utf8")).includes(`#"${example}"#`), "the iPhone's own test expects another message")
  const literal = JSON.parse(example)
  const own = await band()
  try {
    own.connection.onmessage({ data: JSON.stringify(literal) })
    assert.ok(Buffer.byteLength(JSON.stringify(literal)) <= 1024)
    assert.deepEqual(texts(own.page),
      ["ĐANG TẢI BẢN ĐỒ…", "180 m", "Nguyễn Thị Minh Khai", "12 phút · 4,8 km", "50", "57", "km/h", "20:07"])
    assert.deepEqual([own.device.buzzes, signs(own.page)[1].face], [["long"], "#d8232a"])
  } finally { own.close() }
})
